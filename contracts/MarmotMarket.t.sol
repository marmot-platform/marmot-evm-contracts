// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {MarmotFactory} from "./MarmotFactory.sol";
import {IMarmotFactory} from "./interfaces/IMarmotFactory.sol";
import {IMarmotBondingCurve} from "./interfaces/IMarmotBondingCurve.sol";
import {MarmotBondingCurve} from "./MarmotBondingCurve.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockUSDC} from "./mocks/MockUSDC.sol";
import {MockPoolManager} from "./mocks/MockPoolManager.sol";
import {InvalidTradeStatus} from "./errors/MarmotErrors.sol";
import {MarmotHook} from "./MarmotHook.sol";
import {HookMiner} from "./libraries/HookMiner.sol";

contract MarmotMarketTest is Test {
    MarmotFactory factory;
    MockUSDC usdc;
    MockPoolManager pm;
    address user = address(0xA11CE);

    uint256 constant GRAD_IN = 9065760000000000000000;

    function setUp() public {
        usdc = new MockUSDC("USD Coin", "USDC", 18);
        pm = new MockPoolManager();
        address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
        bytes32 initCodeHash =
            keccak256(abi.encodePacked(type(MarmotHook).creationCode, abi.encode(predicted)));
        (bytes32 hookSalt,) = HookMiner.find(predicted, initCodeHash);
        factory = new MarmotFactory(address(this), address(usdc), address(pm), hookSalt);
        usdc.mint(user, 20_000 ether);
        vm.deal(user, 1 ether);
    }

    function _create(uint256 firstBuy, uint256 minOut) internal returns (address token, address curve) {
        bytes32 salt = keccak256("s1");
        (token, curve) = factory.predictAddresses(user, salt);
        vm.startPrank(user);
        usdc.approve(curve, type(uint256).max);
        (token, curve) = factory.createToken(
            IMarmotFactory.CreateParams({
                name: "Marmot",
                symbol: "MAR",
                uri: "https://marmot.example/m",
                salt: salt,
                minTokensOut: minOut,
                firstBuyQuoteIn: firstBuy
            })
        );
        vm.stopPrank();
    }

    function test_create_noFirstBuy() public {
        (address token, address curve) = _create(0, 0);
        assertEq(IERC20(token).totalSupply(), 1_000_000_000 ether);
        assertEq(IERC20(token).balanceOf(curve), 1_000_000_000 ether);
        assertEq(IMarmotBondingCurve(curve).status(), 0);
    }

    function test_8888_doesNotGraduate() public {
        (, address curve) = _create(0, 0);
        vm.startPrank(user);
        usdc.approve(curve, type(uint256).max);
        IMarmotBondingCurve(curve).buy(user, 8888 ether, 0);
        vm.stopPrank();
        assertEq(IMarmotBondingCurve(curve).status(), 0);
    }

    function test_graduate_exactQuoteIn() public {
        (, address curve) = _create(0, 0);
        vm.startPrank(user);
        usdc.approve(curve, type(uint256).max);
        IMarmotBondingCurve(curve).buy(user, GRAD_IN, 0);
        vm.expectRevert(InvalidTradeStatus.selector);
        IMarmotBondingCurve(curve).buy(user, 1 ether, 0);
        vm.stopPrank();
        assertEq(IMarmotBondingCurve(curve).status(), 1);
    }

    function test_buyThenSell() public {
        (, address curve) = _create(0, 0);
        vm.startPrank(user);
        usdc.approve(curve, type(uint256).max);
        uint256 tokens = IMarmotBondingCurve(curve).buy(user, 10 ether, 0);
        assertGt(tokens, 0);
        IERC20 token = IERC20(IMarmotBondingCurve(curve).token());
        token.approve(curve, tokens);
        uint256 quoteNet = IMarmotBondingCurve(curve).sell(tokens, 0, user);
        assertGt(quoteNet, 0);
        vm.stopPrank();
    }

    function test_firstBuyFeeCharged() public {
        (address token, address curve) = _create(1 ether, 0);
        assertGt(IERC20(token).balanceOf(user), 0);
        assertGt(MarmotBondingCurve(payable(curve)).feeAccrued(), 0);
    }

    function test_migrate_afterGraduate() public {
        (, address curve) = _create(0, 0);
        vm.startPrank(user);
        usdc.approve(curve, type(uint256).max);
        IMarmotBondingCurve(curve).buy(user, GRAD_IN, 0);
        vm.stopPrank();
        (bytes32 poolId, uint128 liq) = IMarmotBondingCurve(curve).migrate();
        assertTrue(poolId != bytes32(0));
        assertGt(liq, 0);
        assertEq(IMarmotBondingCurve(curve).status(), 3);
        assertTrue(IMarmotBondingCurve(curve).transfersEnabled());
    }

    function test_pause_blocksBuy() public {
        (, address curve) = _create(0, 0);
        factory.pause();
        vm.startPrank(user);
        usdc.approve(curve, type(uint256).max);
        vm.expectRevert();
        IMarmotBondingCurve(curve).buy(user, 1 ether, 0);
        vm.stopPrank();
    }

    function test_collectFees() public {
        (, address curve) = _create(1 ether, 0);
        uint256 before = usdc.balanceOf(address(this));
        IMarmotBondingCurve(curve).collectFees();
        assertGt(usdc.balanceOf(address(this)), before);
    }
}
