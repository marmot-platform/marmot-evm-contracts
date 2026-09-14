// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {MarmotTestnetFaucet} from "./MarmotTestnetFaucet.sol";
import {MockUSDC} from "./mocks/MockUSDC.sol";

contract RejectNative {
    receive() external payable {
        revert("no native token");
    }
}

contract MarmotTestnetFaucetTest is Test {
    MockUSDC token;
    MarmotTestnetFaucet faucet;
    address operator = address(0xB0B);
    address user = address(0xA11CE);

    receive() external payable {}

    function setUp() public {
        token = new MockUSDC("Marmot Test USD", "mUSD", 18);
        vm.deal(address(this), 1 ether);
        faucet = new MarmotTestnetFaucet{value: 0.015 ether}(address(token), address(this), operator);
    }

    function test_claimSendsBothAssetsAndRecordsDay() public {
        vm.prank(operator);
        faucet.claim(user);

        assertEq(token.balanceOf(user), 2_000 ether);
        assertEq(user.balance, 0.005 ether);
        assertEq(faucet.lastClaimDay(user), block.timestamp / 1 days);
        assertFalse(faucet.canClaim(user));
    }

    function test_sameWalletCannotClaimTwiceOnSameUtcDay() public {
        vm.prank(operator);
        faucet.claim(user);

        uint256 day = block.timestamp / 1 days;
        vm.expectRevert(abi.encodeWithSelector(MarmotTestnetFaucet.AlreadyClaimed.selector, user, day));
        vm.prank(operator);
        faucet.claim(user);
    }

    function test_walletCanClaimAgainAfterUtcDayChanges() public {
        vm.prank(operator);
        faucet.claim(user);
        vm.warp((block.timestamp / 1 days + 1) * 1 days);

        vm.prank(operator);
        faucet.claim(user);

        assertEq(token.balanceOf(user), 4_000 ether);
        assertEq(user.balance, 0.01 ether);
    }

    function test_onlyOperatorCanClaim() public {
        vm.expectRevert(abi.encodeWithSelector(MarmotTestnetFaucet.NotOperator.selector, address(this)));
        faucet.claim(user);
    }

    function test_nativeFailureRevertsTokenMintAndDailyRecord() public {
        RejectNative rejector = new RejectNative();
        vm.expectRevert(MarmotTestnetFaucet.NativeTransferFailed.selector);
        vm.prank(operator);
        faucet.claim(address(rejector));

        assertEq(token.balanceOf(address(rejector)), 0);
        assertEq(faucet.lastClaimDay(address(rejector)), 0);
    }

    function test_insufficientBalanceRevertsBeforeMint() public {
        MarmotTestnetFaucet empty = new MarmotTestnetFaucet(address(token), address(this), operator);
        vm.expectRevert(
            abi.encodeWithSelector(MarmotTestnetFaucet.InsufficientNativeBalance.selector, 0, 0.005 ether)
        );
        vm.prank(operator);
        empty.claim(user);
        assertEq(token.balanceOf(user), 0);
    }

    function test_ownerCanRotateOperatorAndWithdraw() public {
        address next = address(0xCAFE);
        faucet.setOperator(next);
        assertEq(faucet.operator(), next);

        uint256 before = address(this).balance;
        faucet.withdrawNative(payable(address(this)), 0.005 ether);
        assertEq(address(this).balance, before + 0.005 ether);
    }
}
