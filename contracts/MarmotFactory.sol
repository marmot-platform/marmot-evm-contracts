// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {AccessControlDefaultAdminRules} from "@openzeppelin/contracts/access/extensions/AccessControlDefaultAdminRules.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {IMarmotFactory} from "./interfaces/IMarmotFactory.sol";
import {IMarmotBondingCurve} from "./interfaces/IMarmotBondingCurve.sol";
import {IMarmotToken} from "./interfaces/IMarmotToken.sol";
import {BondingCurveMath} from "./libraries/BondingCurveMath.sol";
import {MarmotToken} from "./MarmotToken.sol";
import {MarmotBondingCurve} from "./MarmotBondingCurve.sol";
import {MarmotHook} from "./MarmotHook.sol";
import {
    MetadataTooLong,
    FeeTooHigh,
    InvalidQuoteDecimals,
    V4ConfigInvalid,
    InvalidParams,
    Paused as PausedError,
    NoFee
} from "./errors/MarmotErrors.sol";

contract MarmotFactory is AccessControlDefaultAdminRules, IMarmotFactory {
    using SafeERC20 for IERC20;
    using Clones for address;

    uint16 public constant MAX_FEE_BPS = 1000;
    uint256 public constant HUMAN_GRADUATION = 8888;
    uint256 public constant DEFAULT_TOTAL_SUPPLY = 1_000_000_000 ether;
    uint256 public constant DEFAULT_MAX_SELL = 50_000_000 ether;

    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    bytes32 public constant FEE_SETTER_ROLE = keccak256("FEE_SETTER_ROLE");
    bytes32 public constant PARAM_SETTER_ROLE = keccak256("PARAM_SETTER_ROLE");
    bytes32 public constant MIGRATOR_ROLE = keccak256("MIGRATOR_ROLE");

    Params private _params;
    address public tokenImplementation;
    address public curveImplementation;
    bool public paused;
    uint256 public tokensCreated;
    uint256 public creationFeeAccrued;

    mapping(address => bool) public isCurve;
    mapping(address => address) public getCurve;

    struct TokenInfo {
        address token;
        address curve;
        address creator;
        string uri;
    }

    mapping(address => TokenInfo) public tokenInfo;

    event TokenCreated(
        address indexed creator,
        address indexed token,
        address indexed curve,
        string name,
        string symbol,
        string uri,
        uint256 totalSupply,
        uint256 curveQuoteIn,
        uint256 tokensBought,
        uint256 fee
    );
    event FeeParamsUpdated(uint16 feeBps, uint256 creationFee);
    event FeeRecipientUpdated(address indexed previous, address indexed current);
    event CurveParamsUpdated(uint256 graduationQuote, uint256 totalSupply, uint256 maxSellAmount);
    event V4AddressesUpdated(address poolManager, address hook);
    event ImplementationsUpdated(address tokenImpl, address curveImpl);
    event GlobalPause(bool paused_);
    event CreationFeesCollected(address indexed recipient, uint256 amount);

    constructor(address admin, address quoteToken_, address poolManager_, bytes32 hookSalt)
        AccessControlDefaultAdminRules(0, admin)
    {
        uint8 dec = IERC20Metadata(quoteToken_).decimals();
        if (dec != 6 && dec != 18) revert InvalidQuoteDecimals();
        if (poolManager_ == address(0) || quoteToken_ == address(0)) revert V4ConfigInvalid();

        address hook_ = address(new MarmotHook{salt: hookSalt}(address(this)));
        tokenImplementation = address(new MarmotToken());
        curveImplementation = address(new MarmotBondingCurve());

        _params = Params({
            graduationQuote: HUMAN_GRADUATION * (10 ** uint256(dec)),
            totalSupply: DEFAULT_TOTAL_SUPPLY,
            maxSellAmount: DEFAULT_MAX_SELL,
            feeBps: 200,
            creationFee: 0,
            feeRecipient: admin,
            quoteToken: quoteToken_,
            poolManager: poolManager_,
            hook: hook_,
            quoteDecimals: dec
        });

        _grantRole(PAUSER_ROLE, admin);
        _grantRole(FEE_SETTER_ROLE, admin);
        _grantRole(PARAM_SETTER_ROLE, admin);
    }

    receive() external payable {
        revert();
    }

    function quoteToken() external view returns (address) {
        return _params.quoteToken;
    }

    function feeRecipient() external view returns (address) {
        return _params.feeRecipient;
    }

    function params() external view returns (Params memory) {
        return _params;
    }

    function predictAddresses(address creator, bytes32 salt) public view returns (address token, address curve) {
        token = tokenImplementation.predictDeterministicAddress(_tokenSalt(creator, salt), address(this));
        curve = curveImplementation.predictDeterministicAddress(_curveSalt(creator, salt), address(this));
    }

    function createToken(CreateParams calldata p) external returns (address token, address curve) {
        if (paused) revert PausedError();
        _validateMeta(p.name, p.symbol, p.uri);

        Params memory gp = _params;
        if (gp.creationFee > 0) {
            IERC20(gp.quoteToken).safeTransferFrom(msg.sender, address(this), gp.creationFee);
            creationFeeAccrued += gp.creationFee;
        }

        bytes32 tSalt = _tokenSalt(msg.sender, p.salt);
        bytes32 cSalt = _curveSalt(msg.sender, p.salt);
        token = tokenImplementation.cloneDeterministic(tSalt);
        curve = curveImplementation.cloneDeterministic(cSalt);

        isCurve[curve] = true;
        getCurve[token] = curve;
        tokenInfo[token] = TokenInfo({token: token, curve: curve, creator: msg.sender, uri: p.uri});
        tokensCreated += 1;

        IMarmotToken(token).initialize(p.name, p.symbol, p.uri, curve, gp.totalSupply);
        IMarmotBondingCurve(curve).initialize(
            IMarmotBondingCurve.CurveInit({
                token: token,
                creator: msg.sender,
                quoteToken: gp.quoteToken,
                poolManager: gp.poolManager,
                hook: gp.hook,
                graduationQuote: gp.graduationQuote,
                maxSellAmount: gp.maxSellAmount,
                feeBps: gp.feeBps,
                quoteDecimals: gp.quoteDecimals
            })
        );

        uint256 bought;
        uint256 fee;
        uint256 curveIn;
        if (p.firstBuyQuoteIn > 0) {
            (curveIn, fee, bought,,) = IMarmotBondingCurve(curve).quoteBuy(p.firstBuyQuoteIn);
            IMarmotBondingCurve(curve).buyFor(msg.sender, msg.sender, p.firstBuyQuoteIn, p.minTokensOut);
        }

        emit TokenCreated(msg.sender, token, curve, p.name, p.symbol, p.uri, gp.totalSupply, curveIn, bought, fee);
    }

    function setFeeParams(uint16 feeBps, uint256 creationFee) external onlyRole(FEE_SETTER_ROLE) {
        if (feeBps > MAX_FEE_BPS) revert FeeTooHigh();
        _params.feeBps = feeBps;
        _params.creationFee = creationFee;
        emit FeeParamsUpdated(feeBps, creationFee);
    }

    function setFeeRecipient(address recipient) external onlyRole(FEE_SETTER_ROLE) {
        if (recipient == address(0)) revert InvalidParams();
        address prev = _params.feeRecipient;
        _params.feeRecipient = recipient;
        emit FeeRecipientUpdated(prev, recipient);
    }

    function setCurveParams(uint256 graduationQuote, uint256 totalSupply, uint256 maxSellAmount)
        external
        onlyRole(PARAM_SETTER_ROLE)
    {
        if (graduationQuote == 0 || totalSupply == 0 || maxSellAmount == 0) revert InvalidParams();
        uint256 sold = BondingCurveMath.tokensOut(0, graduationQuote, _params.quoteDecimals);
        if (sold == 0 || sold >= totalSupply) revert InvalidParams();
        _params.graduationQuote = graduationQuote;
        _params.totalSupply = totalSupply;
        _params.maxSellAmount = maxSellAmount;
        emit CurveParamsUpdated(graduationQuote, totalSupply, maxSellAmount);
    }

    function setV4Addresses(address poolManager_, address hook_) external onlyRole(PARAM_SETTER_ROLE) {
        if (poolManager_ == address(0) || hook_ == address(0)) revert V4ConfigInvalid();
        if (MarmotHook(hook_).factory() != address(this)) revert V4ConfigInvalid();
        _params.poolManager = poolManager_;
        _params.hook = hook_;
        emit V4AddressesUpdated(poolManager_, hook_);
    }

    function setImplementations(address tokenImpl, address curveImpl) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (tokenImpl == address(0) || curveImpl == address(0)) revert InvalidParams();
        tokenImplementation = tokenImpl;
        curveImplementation = curveImpl;
        emit ImplementationsUpdated(tokenImpl, curveImpl);
    }

    function pause() external onlyRole(PAUSER_ROLE) {
        paused = true;
        emit GlobalPause(true);
    }

    function unpause() external onlyRole(PAUSER_ROLE) {
        paused = false;
        emit GlobalPause(false);
    }

    function collectCreationFees() external returns (uint256 amount) {
        amount = creationFeeAccrued;
        if (amount == 0) revert NoFee();
        creationFeeAccrued = 0;
        address recipient = _params.feeRecipient;
        IERC20(_params.quoteToken).safeTransfer(recipient, amount);
        emit CreationFeesCollected(recipient, amount);
    }

    function rescueGraduation(address curve, address to) external onlyRole(DEFAULT_ADMIN_ROLE) {
        IMarmotBondingCurve(curve).rescueFromFactory(to);
    }

    function _tokenSalt(address creator, bytes32 salt) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(creator, salt, uint8(0)));
    }

    function _curveSalt(address creator, bytes32 salt) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(creator, salt, uint8(1)));
    }

    function _validateMeta(string calldata name_, string calldata symbol_, string calldata uri_) internal pure {
        uint256 n = bytes(name_).length;
        uint256 s = bytes(symbol_).length;
        uint256 u = bytes(uri_).length;
        if (n == 0 || n > 32 || s == 0 || s > 16 || u > 256) revert MetadataTooLong();
    }
}
