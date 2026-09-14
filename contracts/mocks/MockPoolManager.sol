// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IUnlockCallback, PoolKey, ModifyLiquidityParams, Currency} from "../interfaces/v4/IPoolManager.sol";

contract MockPoolManager {
    mapping(bytes32 => bool) public initialized;

    error AlreadyInit();

    function unlock(bytes calldata data) external returns (bytes memory) {
        return IUnlockCallback(msg.sender).unlockCallback(data);
    }

    function initialize(PoolKey memory key, uint160) external returns (int24) {
        bytes32 id = keccak256(abi.encode(key));
        if (initialized[id]) revert AlreadyInit();
        initialized[id] = true;
        return 0;
    }

    function modifyLiquidity(PoolKey memory, ModifyLiquidityParams memory, bytes calldata)
        external
        pure
        returns (int256, int256)
    {
        return (0, 0);
    }

    function sync(Currency) external pure {}

    function settle() external payable returns (uint256) {
        return 0;
    }

    function take(Currency, address, uint256) external pure {}
}
