// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IMarmotFactory} from "./interfaces/IMarmotFactory.sol";
import {IMarmotBondingCurve} from "./interfaces/IMarmotBondingCurve.sol";
import {PoolKey, ModifyLiquidityParams, Currency} from "./interfaces/v4/IPoolManager.sol";
import {UnauthorizedInitialize, UnauthorizedAddLiquidity, V4ConfigInvalid} from "./errors/MarmotErrors.sol";
import {HookMiner} from "./libraries/HookMiner.sol";

contract MarmotHook {
    uint160 public constant FLAGS = HookMiner.FLAGS;

    address public immutable factory;

    constructor(address factory_) {
        factory = factory_;
        if (uint160(address(this)) & HookMiner.FLAG_MASK != HookMiner.FLAGS) revert V4ConfigInvalid();
    }

    function beforeInitialize(address sender, PoolKey calldata key, uint160) external returns (bytes4) {
        if (!IMarmotFactory(factory).isCurve(sender)) revert UnauthorizedInitialize();
        if (address(key.hooks) != address(this)) revert UnauthorizedInitialize();
        address token = IMarmotBondingCurve(sender).token();
        address quote = IMarmotFactory(factory).quoteToken();
        address c0 = Currency.unwrap(key.currency0);
        address c1 = Currency.unwrap(key.currency1);
        bool pairOk = (c0 == quote && c1 == token) || (c0 == token && c1 == quote);
        if (!pairOk) revert UnauthorizedInitialize();
        return this.beforeInitialize.selector;
    }

    function beforeAddLiquidity(
        address sender,
        PoolKey calldata key,
        ModifyLiquidityParams calldata,
        bytes calldata
    ) external returns (bytes4) {
        if (address(key.hooks) != address(this)) revert UnauthorizedAddLiquidity();
        if (IMarmotFactory(factory).isCurve(sender)) {
            uint8 st = IMarmotBondingCurve(sender).status();
            if (st != 2 && st != 3) revert UnauthorizedAddLiquidity();
            return this.beforeAddLiquidity.selector;
        }
        address quote = IMarmotFactory(factory).quoteToken();
        address c0 = Currency.unwrap(key.currency0);
        address tok = c0 == quote ? Currency.unwrap(key.currency1) : c0;
        address curve = IMarmotFactory(factory).getCurve(tok);
        if (curve == address(0) || IMarmotBondingCurve(curve).status() != 3) {
            revert UnauthorizedAddLiquidity();
        }
        return this.beforeAddLiquidity.selector;
    }
}
