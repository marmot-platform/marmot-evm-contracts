// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @dev Integer bonding curve: T(0, 8888 USDC) = T(0, 59 SOL).
/// tokensOut = mulDiv(K59 * SCALE, quoteIn * 1e18, startNum * endNum)
library BondingCurveMath {
    using Math for uint256;

    uint256 internal constant K59 = 15_312_246_400_000_000; // 29_200_000_000 * 8888 * 59
    uint256 internal constant B_NUM = 226_644; // 25.5 * 8888
    uint256 internal constant LAM_DEN = 59;
    uint256 internal constant WAD = 1e18;

    function tokensOut(uint256 startQuote, uint256 quoteIn, uint8 quoteDecimals) internal pure returns (uint256) {
        if (quoteIn == 0) return 0;
        uint256 scale = 10 ** uint256(quoteDecimals);
        uint256 startNum = startQuote * LAM_DEN + B_NUM * scale;
        uint256 endNum = (startQuote + quoteIn) * LAM_DEN + B_NUM * scale;
        return Math.mulDiv(K59 * scale, quoteIn * WAD, startNum * endNum);
    }

    function quoteOut(uint256 endQuote, uint256 tokenIn, uint8 quoteDecimals) internal pure returns (uint256) {
        if (tokenIn == 0) return 0;
        uint256 scale = 10 ** uint256(quoteDecimals);
        uint256 endNum = endQuote * LAM_DEN + B_NUM * scale;
        uint256 den = K59 * WAD * scale + tokenIn * LAM_DEN * endNum;
        return Math.mulDiv(tokenIn, endNum * endNum, den);
    }

    function splitBuyValue(uint256 quoteIn, uint256 reserveQuote, uint256 graduationQuote, uint16 feeBps)
        internal
        pure
        returns (uint256 curveIn, uint256 fee, uint256 refund, bool graduates)
    {
        curveIn = Math.mulDiv(quoteIn, 10_000, 10_000 + uint256(feeBps));
        if (curveIn + reserveQuote > graduationQuote) {
            curveIn = graduationQuote - reserveQuote;
        }
        fee = Math.mulDiv(curveIn, feeBps, 10_000);
        refund = quoteIn - curveIn - fee;
        graduates = reserveQuote + curveIn == graduationQuote;
    }
}
