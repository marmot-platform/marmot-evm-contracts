// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {ReentrancyGuardUpgradeable} from "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {IMarmotFactory} from "./interfaces/IMarmotFactory.sol";
import {IMarmotBondingCurve} from "./interfaces/IMarmotBondingCurve.sol";
import {BondingCurveMath} from "./libraries/BondingCurveMath.sol";
import {TickMath} from "./libraries/TickMath.sol";
import {LiquidityAmounts} from "./libraries/LiquidityAmounts.sol";
import {
    IPoolManager,
    IUnlockCallback,
    PoolKey,
    ModifyLiquidityParams,
    Currency,
    PoolIdLibrary,
    IHooks
} from "./interfaces/v4/IPoolManager.sol";
import {
    ZeroAmount,
    Slippage,
    InvalidTradeStatus,
    NotGraduated,
    PoolAlreadyInitialized,
    V4ConfigInvalid,
    InvalidCaller,
    InvalidSellAmount,
    InvalidQuoteDecimals,
    RescueNotReady,
    NoFee,
    Paused,
    NotMigrated
} from "./errors/MarmotErrors.sol";

contract MarmotBondingCurve is Initializable, ReentrancyGuardUpgradeable, IUnlockCallback, IMarmotBondingCurve {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;

    uint24 internal constant V4_LP_FEE = 10_000;
    int24 internal constant V4_TICK_SPACING = 200;
    uint256 internal constant RESCUE_DELAY = 24 hours;

    address public factory;
    address public token;
    address public creator;
    address public quoteToken;
    address public poolManager;
    address public hook;

    uint256 public reserveQuote;
    uint256 public reserveToken;
    uint256 public feeAccrued;
    uint256 public graduationQuote;
    uint256 public maxSellAmount;
    uint256 public graduatedAt;
    uint16 public feeBps;
    uint8 public quoteDecimals;
    uint8 public status; // 0 Active 1 Graduated 2 Migrating 3 Migrated

    event Trade(
        address indexed trader,
        address indexed token_,
        address indexed curve,
        bool isBuy,
        uint256 quoteAmount,
        uint256 tokenAmount,
        uint256 fee,
        uint256 reserveQuoteAfter,
        uint256 reserveTokenAfter,
        address recipient
    );
    event Graduated(address indexed token_, address indexed curve, uint256 reserveQuote_, uint256 reserveToken_);
    event Migrated(
        address indexed token_,
        address indexed curve,
        bytes32 poolId,
        uint256 quoteToLp,
        uint256 tokenToLp,
        uint128 liquidity,
        uint160 sqrtPriceX96,
        uint256 unusedQuote,
        uint256 unusedToken
    );
    event FeesCollected(address indexed recipient, uint256 amount);

    constructor() {
        _disableInitializers();
    }

    receive() external payable {
        revert();
    }

    function initialize(CurveInit calldata i) external initializer {
        __ReentrancyGuard_init();
        if (msg.sender == address(0)) revert InvalidCaller();
        factory = msg.sender;
        if (i.token == address(0) || i.quoteToken == address(0) || i.poolManager == address(0) || i.hook == address(0)) {
            revert V4ConfigInvalid();
        }
        if (i.quoteDecimals != IERC20Metadata(i.quoteToken).decimals()) revert InvalidQuoteDecimals();
        token = i.token;
        creator = i.creator;
        quoteToken = i.quoteToken;
        poolManager = i.poolManager;
        hook = i.hook;
        graduationQuote = i.graduationQuote;
        maxSellAmount = i.maxSellAmount;
        feeBps = i.feeBps;
        quoteDecimals = i.quoteDecimals;
        reserveToken = IERC20(i.token).balanceOf(address(this));
        if (reserveToken == 0 || reserveToken != IERC20(i.token).totalSupply()) revert InvalidTradeStatus();
        status = 0;
    }

    function transfersEnabled() external view returns (bool) {
        return status == 3;
    }

    function quoteBuy(uint256 quoteIn)
        external
        view
        returns (uint256 curveIn, uint256 fee, uint256 tokensOut_, bool graduates, uint256 refund)
    {
        (curveIn, fee, refund, graduates) =
            BondingCurveMath.splitBuyValue(quoteIn, reserveQuote, graduationQuote, feeBps);
        if (curveIn == 0) return (0, 0, 0, false, quoteIn);
        tokensOut_ = BondingCurveMath.tokensOut(reserveQuote, curveIn, quoteDecimals);
        if (tokensOut_ > reserveToken) tokensOut_ = reserveToken;
    }

    function quoteSell(uint256 tokenIn) external view returns (uint256 quoteGross, uint256 fee, uint256 quoteNet) {
        quoteGross = BondingCurveMath.quoteOut(reserveQuote, tokenIn, quoteDecimals);
        if (quoteGross > reserveQuote) quoteGross = reserveQuote;
        fee = Math.mulDiv(quoteGross, feeBps, 10_000);
        quoteNet = quoteGross - fee;
    }

    function buy(address recipient, uint256 quoteIn, uint256 minTokensOut) external nonReentrant returns (uint256) {
        return _buy(msg.sender, recipient, quoteIn, minTokensOut);
    }

    function buyFor(address payer, address recipient, uint256 quoteIn, uint256 minTokensOut)
        external
        nonReentrant
        returns (uint256)
    {
        if (msg.sender != factory) revert InvalidCaller();
        return _buy(payer, recipient, quoteIn, minTokensOut);
    }

    function sell(uint256 tokenAmount, uint256 minQuoteOut, address recipient)
        external
        nonReentrant
        returns (uint256 quoteNet)
    {
        _requireActiveUnpaused();
        if (tokenAmount == 0) revert ZeroAmount();
        if (tokenAmount > maxSellAmount) revert InvalidSellAmount();

        IERC20(token).safeTransferFrom(msg.sender, address(this), tokenAmount);

        uint256 quoteGross = BondingCurveMath.quoteOut(reserveQuote, tokenAmount, quoteDecimals);
        if (quoteGross > reserveQuote) quoteGross = reserveQuote;
        if (quoteGross == 0) revert ZeroAmount();
        uint256 fee = Math.mulDiv(quoteGross, feeBps, 10_000);
        quoteNet = quoteGross - fee;
        if (quoteNet < minQuoteOut) revert Slippage();

        reserveQuote -= quoteGross;
        reserveToken += tokenAmount;
        feeAccrued += fee;

        IERC20(quoteToken).safeTransfer(recipient, quoteNet);

        emit Trade(
            msg.sender, token, address(this), false, quoteGross, tokenAmount, fee, reserveQuote, reserveToken, recipient
        );
    }

    function migrate() external nonReentrant returns (bytes32 poolId, uint128 liquidity) {
        if (status != 1) revert NotGraduated();
        if (IMarmotFactory(factory).paused()) {
            // pause does not block migrate
        }
        status = 2;
        bytes memory ret = IPoolManager(poolManager).unlock(abi.encode(reserveQuote, reserveToken));
        (poolId, liquidity) = abi.decode(ret, (bytes32, uint128));
    }

    function unlockCallback(bytes calldata data) external override(IUnlockCallback, IMarmotBondingCurve) returns (bytes memory) {
        if (msg.sender != poolManager) revert InvalidCaller();
        if (status != 2) revert InvalidTradeStatus();
        (uint256 quoteLP, uint256 tokenLP) = abi.decode(data, (uint256, uint256));
        if (IERC20(quoteToken).balanceOf(address(this)) < quoteLP + feeAccrued) revert InvalidTradeStatus();

        (address c0, address c1, uint256 amount0, uint256 amount1) = _sortAmounts(quoteLP, tokenLP);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: V4_LP_FEE,
            tickSpacing: V4_TICK_SPACING,
            hooks: IHooks(hook)
        });

        uint160 sqrtPriceX96 = _sqrtPriceX96(amount0, amount1);
        try IPoolManager(poolManager).initialize(key, sqrtPriceX96) {}
        catch {
            revert PoolAlreadyInitialized();
        }

        int24 tickLower = TickMath.minUsableTick(V4_TICK_SPACING);
        int24 tickUpper = TickMath.maxUsableTick(V4_TICK_SPACING);
        uint128 liquidity = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96,
            TickMath.getSqrtRatioAtTick(tickLower),
            TickMath.getSqrtRatioAtTick(tickUpper),
            amount0,
            amount1
        );

        (int256 callerDelta,) = IPoolManager(poolManager).modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: tickLower,
                tickUpper: tickUpper,
                liquidityDelta: int256(uint256(liquidity)),
                salt: bytes32(0)
            }),
            ""
        );

        _settleDelta(c0, c1, callerDelta);

        uint256 unusedQuote = IERC20(quoteToken).balanceOf(address(this)) - feeAccrued;
        uint256 unusedToken = IERC20(token).balanceOf(address(this));

        reserveQuote = 0;
        reserveToken = 0;
        status = 3;

        bytes32 poolId = key.toId();
        emit Migrated(token, address(this), poolId, quoteLP, tokenLP, liquidity, sqrtPriceX96, unusedQuote, unusedToken);
        return abi.encode(poolId, liquidity);
    }

    function collectFees() external nonReentrant returns (uint256 amount) {
        amount = feeAccrued;
        if (amount == 0) revert NoFee();
        feeAccrued = 0;
        address recipient = IMarmotFactory(factory).feeRecipient();
        IERC20(quoteToken).safeTransfer(recipient, amount);
        emit FeesCollected(recipient, amount);
    }

    function collectDust() external nonReentrant {
        if (status != 3) revert NotMigrated();
        address recipient = IMarmotFactory(factory).feeRecipient();
        uint256 q = IERC20(quoteToken).balanceOf(address(this));
        if (q > feeAccrued) {
            IERC20(quoteToken).safeTransfer(recipient, q - feeAccrued);
        }
        uint256 t = IERC20(token).balanceOf(address(this));
        if (t > 0) IERC20(token).safeTransfer(recipient, t);
    }

    function collectForMigration(address to) external nonReentrant {
        if (!IAccessControl(factory).hasRole(IMarmotFactory(factory).MIGRATOR_ROLE(), msg.sender)) {
            revert InvalidCaller();
        }
        _extract(to);
    }

    function rescueFromFactory(address to) external nonReentrant {
        if (msg.sender != factory) revert InvalidCaller();
        if (status != 1 || block.timestamp < graduatedAt + RESCUE_DELAY) revert RescueNotReady();
        _extract(to);
    }

    function _extract(address to) internal {
        if (status != 1) revert NotGraduated();
        uint256 q = reserveQuote;
        uint256 t = reserveToken;
        reserveQuote = 0;
        reserveToken = 0;
        status = 3;
        IERC20(quoteToken).safeTransfer(to, q);
        IERC20(token).safeTransfer(to, t);
    }

    function _buy(address payer, address recipient, uint256 quoteIn, uint256 minTokensOut)
        internal
        returns (uint256 tokensOut_)
    {
        _requireActiveUnpaused();
        if (quoteIn == 0) revert ZeroAmount();

        IERC20(quoteToken).safeTransferFrom(payer, address(this), quoteIn);

        (uint256 curveIn, uint256 fee, uint256 refund, bool graduates) =
            BondingCurveMath.splitBuyValue(quoteIn, reserveQuote, graduationQuote, feeBps);
        if (curveIn == 0) revert ZeroAmount();

        tokensOut_ = BondingCurveMath.tokensOut(reserveQuote, curveIn, quoteDecimals);
        if (tokensOut_ > reserveToken) tokensOut_ = reserveToken;
        if (tokensOut_ < minTokensOut) revert Slippage();

        reserveQuote += curveIn;
        reserveToken -= tokensOut_;
        feeAccrued += fee;

        IERC20(token).safeTransfer(recipient, tokensOut_);
        if (refund > 0) IERC20(quoteToken).safeTransfer(payer, refund);

        emit Trade(payer, token, address(this), true, curveIn, tokensOut_, fee, reserveQuote, reserveToken, recipient);

        if (graduates) {
            status = 1;
            graduatedAt = block.timestamp;
            emit Graduated(token, address(this), reserveQuote, reserveToken);
        }
    }

    function _requireActiveUnpaused() internal view {
        if (status != 0) revert InvalidTradeStatus();
        if (IMarmotFactory(factory).paused()) revert Paused();
    }

    function _sortAmounts(uint256 quoteAmt, uint256 tokenAmt)
        internal
        view
        returns (address c0, address c1, uint256 amount0, uint256 amount1)
    {
        if (quoteToken < token) {
            return (quoteToken, token, quoteAmt, tokenAmt);
        }
        return (token, quoteToken, tokenAmt, quoteAmt);
    }

    function _sqrtPriceX96(uint256 amount0, uint256 amount1) internal pure returns (uint160) {
        if (amount0 == 0 || amount1 == 0) revert ZeroAmount();
        uint256 sqrt0 = Math.sqrt(amount0);
        uint256 sqrt1 = Math.sqrt(amount1);
        return uint160(Math.mulDiv(sqrt1, 2 ** 96, sqrt0));
    }

    function _settleDelta(address c0, address c1, int256 callerDelta) internal {
        int128 d0;
        int128 d1;
        assembly {
            d0 := sar(128, callerDelta)
            d1 := signextend(15, callerDelta)
        }
        _settleCurrency(c0, d0);
        _settleCurrency(c1, d1);
    }

    function _settleCurrency(address currency, int128 delta) internal {
        if (delta < 0) {
            uint256 pay = uint256(uint128(-delta));
            IPoolManager(poolManager).sync(Currency.wrap(currency));
            IERC20(currency).safeTransfer(poolManager, pay);
            IPoolManager(poolManager).settle();
        } else if (delta > 0) {
            IPoolManager(poolManager).take(Currency.wrap(currency), address(this), uint256(uint128(delta)));
        }
    }
}
