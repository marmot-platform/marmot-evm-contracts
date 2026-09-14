// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {BondingCurveMath} from "./libraries/BondingCurveMath.sol";

contract MarmotMathTest is Test {
    uint256 constant T_0_1 = 298014513763494484837335;
    uint256 constant T_0_100 = 29052903671445184651540539;
    uint256 constant T_100_1 = 283086043589765498732335;
    uint256 constant T_0_8888 = 799535909038171481610395637;
    uint256 constant REMAINING = 200464090961828518389604363;

    function test_tokensOut_q18_lockedVectors() public pure {
        assertEq(BondingCurveMath.tokensOut(0, 1 ether, 18), T_0_1);
        assertEq(BondingCurveMath.tokensOut(0, 100 ether, 18), T_0_100);
        assertEq(BondingCurveMath.tokensOut(100 ether, 1 ether, 18), T_100_1);
        assertEq(BondingCurveMath.tokensOut(0, 8888 ether, 18), T_0_8888);
        assertEq(1_000_000_000 ether - T_0_8888, REMAINING);
    }

    function test_tokensOut_q6_matches_q18() public pure {
        assertEq(BondingCurveMath.tokensOut(0, 1e6, 6), T_0_1);
        assertEq(BondingCurveMath.tokensOut(0, 100e6, 6), T_0_100);
        assertEq(BondingCurveMath.tokensOut(100e6, 1e6, 6), T_100_1);
        assertEq(BondingCurveMath.tokensOut(0, 8_888_000_000, 6), T_0_8888);
    }

    function test_splitBuy_1USDC_200bps() public pure {
        (uint256 curveIn, uint256 fee, uint256 refund, bool graduates) =
            BondingCurveMath.splitBuyValue(1 ether, 0, 8888 ether, 200);
        assertEq(curveIn, 980392156862745098);
        assertEq(fee, 19607843137254901);
        assertEq(refund, 1);
        assertFalse(graduates);
    }

    function test_splitBuy_8888_doesNotGraduate() public pure {
        (uint256 curveIn, uint256 fee, uint256 refund, bool graduates) =
            BondingCurveMath.splitBuyValue(8888 ether, 0, 8888 ether, 200);
        assertEq(curveIn, 8713725490196078431372);
        assertEq(fee, 174274509803921568627);
        assertEq(refund, 1);
        assertFalse(graduates);
    }

    function test_splitBuy_9065_76_graduates() public pure {
        uint256 quoteIn = 9065760000000000000000;
        (uint256 curveIn, uint256 fee, uint256 refund, bool graduates) =
            BondingCurveMath.splitBuyValue(quoteIn, 0, 8888 ether, 200);
        assertEq(curveIn, 8888 ether);
        assertEq(fee, 177760000000000000000);
        assertEq(refund, 0);
        assertTrue(graduates);
    }

    function test_splitBuy_q6_graduates() public pure {
        (uint256 curveIn, uint256 fee, uint256 refund, bool graduates) =
            BondingCurveMath.splitBuyValue(9065760000, 0, 8_888_000_000, 200);
        assertEq(curveIn, 8_888_000_000);
        assertEq(fee, 177760000);
        assertEq(refund, 0);
        assertTrue(graduates);
    }

    function testFuzz_roundtrip(uint128 startRaw, uint64 dinRaw) public pure {
        uint256 start = uint256(startRaw) % (8888 ether);
        uint256 din = uint256(dinRaw) % (100 ether);
        if (din == 0) din = 1;
        if (start + din > 8888 ether) {
            din = 8888 ether - start;
            if (din == 0) return;
        }
        uint256 t = BondingCurveMath.tokensOut(start, din, 18);
        if (t == 0) return;
        uint256 back = BondingCurveMath.quoteOut(start + din, t, 18);
        assertLe(back, din);
        assertGe(back + 2, din);
    }
}
