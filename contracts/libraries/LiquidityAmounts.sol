// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity ^0.8.28;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

library LiquidityAmounts {
    uint256 internal constant Q96 = 2 ** 96;

    function toUint128(uint256 x) private pure returns (uint128 y) {
        require(x <= type(uint128).max, "overflow");
        y = uint128(x);
    }

    function getLiquidityForAmount0(uint160 sqrtA, uint160 sqrtB, uint256 amount0) internal pure returns (uint128) {
        if (sqrtA > sqrtB) (sqrtA, sqrtB) = (sqrtB, sqrtA);
        if (sqrtA == 0) return 0;
        uint256 intermediate = Math.mulDiv(sqrtA, sqrtB, Q96);
        return toUint128(Math.mulDiv(amount0, intermediate, uint256(sqrtB) - uint256(sqrtA)));
    }

    function getLiquidityForAmount1(uint160 sqrtA, uint160 sqrtB, uint256 amount1) internal pure returns (uint128) {
        if (sqrtA > sqrtB) (sqrtA, sqrtB) = (sqrtB, sqrtA);
        return toUint128(Math.mulDiv(amount1, Q96, uint256(sqrtB) - uint256(sqrtA)));
    }

    function getLiquidityForAmounts(
        uint160 sqrtPriceX96,
        uint160 sqrtA,
        uint160 sqrtB,
        uint256 amount0,
        uint256 amount1
    ) internal pure returns (uint128 liquidity) {
        if (sqrtA > sqrtB) (sqrtA, sqrtB) = (sqrtB, sqrtA);
        if (sqrtPriceX96 <= sqrtA) {
            liquidity = getLiquidityForAmount0(sqrtA, sqrtB, amount0);
        } else if (sqrtPriceX96 < sqrtB) {
            uint128 liq0 = getLiquidityForAmount0(sqrtPriceX96, sqrtB, amount0);
            uint128 liq1 = getLiquidityForAmount1(sqrtA, sqrtPriceX96, amount1);
            liquidity = liq0 < liq1 ? liq0 : liq1;
        } else {
            liquidity = getLiquidityForAmount1(sqrtA, sqrtB, amount1);
        }
    }
}
