// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

interface IMintableTestToken {
    function mint(address to, uint256 amount) external;
}

/// @notice Sepolia-only faucet operated by the Marmot backend.
/// @dev One operator transaction atomically mints the test quote token and
///      sends native test ETH. The per-wallet UTC-day limit is enforced on-chain.
contract MarmotTestnetFaucet is Ownable {
    uint256 public constant TOKEN_AMOUNT = 2_000 ether;
    uint256 public constant ETH_AMOUNT = 0.005 ether;

    IMintableTestToken public immutable token;
    address public operator;
    // Store day+1 so the zero value still means "never claimed" on day zero.
    mapping(address wallet => uint256 utcDayPlusOne) private _lastClaimDayPlusOne;

    error AlreadyClaimed(address wallet, uint256 utcDay);
    error InsufficientNativeBalance(uint256 available, uint256 required);
    error InvalidAddress();
    error NativeTransferFailed();
    error NotOperator(address caller);

    event Claimed(address indexed wallet, uint256 indexed utcDay, uint256 tokenAmount, uint256 nativeAmount);
    event OperatorUpdated(address indexed previousOperator, address indexed newOperator);

    constructor(address token_, address initialOwner, address initialOperator) payable Ownable(initialOwner) {
        if (token_ == address(0) || initialOwner == address(0) || initialOperator == address(0)) {
            revert InvalidAddress();
        }
        token = IMintableTestToken(token_);
        operator = initialOperator;
    }

    function currentDay() public view returns (uint256) {
        return block.timestamp / 1 days;
    }

    function canClaim(address wallet) public view returns (bool) {
        return wallet != address(0) && _lastClaimDayPlusOne[wallet] != currentDay() + 1;
    }

    function lastClaimDay(address wallet) public view returns (uint256) {
        uint256 stored = _lastClaimDayPlusOne[wallet];
        return stored == 0 ? 0 : stored - 1;
    }

    function nextClaimAt(address wallet) external view returns (uint256) {
        uint256 day = currentDay();
        return _lastClaimDayPlusOne[wallet] == day + 1 ? (day + 1) * 1 days : 0;
    }

    function claim(address wallet) external {
        if (msg.sender != operator) revert NotOperator(msg.sender);
        if (wallet == address(0)) revert InvalidAddress();

        uint256 day = currentDay();
        if (_lastClaimDayPlusOne[wallet] == day + 1) revert AlreadyClaimed(wallet, day);
        if (address(this).balance < ETH_AMOUNT) {
            revert InsufficientNativeBalance(address(this).balance, ETH_AMOUNT);
        }

        // Effects first. Any later failure reverts this write and the token mint.
        _lastClaimDayPlusOne[wallet] = day + 1;
        token.mint(wallet, TOKEN_AMOUNT);
        (bool sent,) = payable(wallet).call{value: ETH_AMOUNT}("");
        if (!sent) revert NativeTransferFailed();

        emit Claimed(wallet, day, TOKEN_AMOUNT, ETH_AMOUNT);
    }

    function setOperator(address nextOperator) external onlyOwner {
        if (nextOperator == address(0)) revert InvalidAddress();
        address previous = operator;
        operator = nextOperator;
        emit OperatorUpdated(previous, nextOperator);
    }

    function withdrawNative(address payable to, uint256 amount) external onlyOwner {
        if (to == address(0)) revert InvalidAddress();
        (bool sent,) = to.call{value: amount}("");
        if (!sent) revert NativeTransferFailed();
    }

    receive() external payable {}
}
