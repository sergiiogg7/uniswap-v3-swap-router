// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {UniswapV3Swap} from "../../src/UniswapV3Swap.sol";
import {Fixture} from "../helpers/Fixture.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockFeeToken} from "../mocks/MockFeeToken.sol";
import {MockReentrantToken} from "../mocks/MockReentrantToken.sol";
import {MockUSDT} from "../mocks/MockUSDT.sol";

/// @notice Unit tests of `UniswapV3Swap` against `MockSwapRouter` (rate 2:1, so `out = 2 * in`)
contract UniswapV3SwapTest is Fixture {
    uint256 internal deadline;

    function setUp() public override {
        super.setUp();
        deadline = block.timestamp + 1 hours;
    }

    // ─── Constructor ───────────────────────────────

    function test_Constructor_StoresRouter() public view {
        assertEq(address(swap.ROUTER()), address(router));
    }

    function test_RevertWhen_ConstructorRouterIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAddress.selector);
        new UniswapV3Swap(address(0));
    }

    // ─── Exact input, single hop ───────────────────

    function test_SwapExactInputSingle() public {
        uint256 amountIn = 10e18;

        vm.expectEmit(true, true, true, true, address(swap));
        emit UniswapV3Swap.SwapExecuted(alice, address(weth), address(usdc), amountIn, 20e18);
        vm.prank(alice);
        uint256 amountOut = swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, amountIn, 1, deadline);

        assertEq(amountOut, 20e18);
        assertEq(weth.balanceOf(alice), USER_FUNDS - amountIn);
        assertEq(usdc.balanceOf(alice), USER_FUNDS + 20e18);
        assertEq(weth.balanceOf(address(swap)), 0);
        assertEq(weth.allowance(address(swap), address(router)), 0);
    }

    function test_SwapExactInputSingle_PassesParametersToRouter() public {
        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_LOW, 1e18, 7, deadline);

        assertEq(router.lastFee(), FEE_LOW);
        assertEq(router.lastRecipient(), alice);
        assertEq(router.lastDeadline(), deadline);
        assertEq(router.lastAmountLimit(), 7);
        assertEq(router.lastSqrtPriceLimitX96(), 0);
    }

    function test_SwapExactInputSingle_RefundsUnspentInputOnPartialFill() public {
        router.setFillBps(6_000); // the router only consumes 60 % of the input
        uint256 amountIn = 10e18;

        vm.expectEmit(true, true, true, true, address(swap));
        emit UniswapV3Swap.SwapExecuted(alice, address(weth), address(usdc), 6e18, 12e18);
        vm.prank(alice);
        uint256 amountOut = swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, amountIn, 1, deadline);

        assertEq(amountOut, 12e18);
        assertEq(weth.balanceOf(alice), USER_FUNDS - 6e18, "only the consumed input is spent");
        assertEq(weth.balanceOf(address(swap)), 0, "nothing is left in the contract");
        assertEq(weth.allowance(address(swap), address(router)), 0, "the leftover allowance is revoked");
    }

    function test_SwapExactInputSingle_DoesNotRefundTokensDonatedBeforehand() public {
        weth.mint(address(swap), 5e18); // somebody sent tokens straight to the contract

        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 1, deadline);

        assertEq(weth.balanceOf(address(swap)), 5e18, "the donation is neither spent nor handed to the caller");
        assertEq(weth.balanceOf(alice), USER_FUNDS - 1e18);
    }

    function test_SwapExactInputSingle_WorksWithTokenThatReturnsNothing() public {
        MockUSDT usdt = new MockUSDT();
        usdt.mint(alice, 100e6);
        vm.startPrank(alice);
        usdt.approve(address(swap), type(uint256).max);

        uint256 amountOut = swap.swapExactInputSingle(address(usdt), address(weth), FEE_MEDIUM, 100e6, 1, deadline);
        vm.stopPrank();

        assertEq(amountOut, 200e6);
        assertEq(usdt.balanceOf(alice), 0);
        assertEq(usdt.balanceOf(address(swap)), 0);
    }

    function test_SwapExactInputSingle_RefundsTokenThatReturnsNothing() public {
        MockUSDT usdt = new MockUSDT();
        usdt.mint(alice, 100e6);
        router.setFillBps(5_000);
        vm.startPrank(alice);
        usdt.approve(address(swap), type(uint256).max);

        swap.swapExactInputSingle(address(usdt), address(weth), FEE_MEDIUM, 100e6, 1, deadline);
        vm.stopPrank();

        assertEq(usdt.balanceOf(alice), 50e6, "half is refunded");
        assertEq(usdt.allowance(address(swap), address(router)), 0);
    }

    function test_RevertWhen_SwapExactInputSingleAmountInIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAmount.selector);
        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, 0, 1, deadline);
    }

    function test_RevertWhen_SwapExactInputSingleMinimumIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAmountLimit.selector);
        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 0, deadline);
    }

    function test_RevertWhen_SwapExactInputSingleDeadlinePassed() public {
        vm.warp(deadline + 1);
        vm.expectRevert(UniswapV3Swap.DeadlineExpired.selector);
        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 1, deadline);
    }

    function test_SwapExactInputSingle_AcceptsDeadlineEqualToNow() public {
        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 1, block.timestamp);
    }

    function test_RevertWhen_SwapExactInputSingleTokensAreIdentical() public {
        vm.expectRevert(UniswapV3Swap.IdenticalTokens.selector);
        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(weth), FEE_MEDIUM, 1e18, 1, deadline);
    }

    function test_RevertWhen_SwapExactInputSingleTokenInIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAddress.selector);
        vm.prank(alice);
        swap.swapExactInputSingle(address(0), address(usdc), FEE_MEDIUM, 1e18, 1, deadline);
    }

    function test_RevertWhen_SwapExactInputSingleTokenOutIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAddress.selector);
        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(0), FEE_MEDIUM, 1e18, 1, deadline);
    }

    function test_RevertWhen_SwapExactInputSingleOutputBelowMinimum() public {
        vm.expectRevert(bytes("Too little received"));
        vm.prank(alice);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 2e18 + 1, deadline);
    }

    function test_RevertWhen_SwapExactInputSingleCallerHasNotApproved() public {
        address bob = makeAddr("bob");
        weth.mint(bob, 1e18);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(swap), 0, 1e18)
        );
        vm.prank(bob);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 1, deadline);
    }

    function test_RevertWhen_SwapExactInputSingleTokenChargesTransferFee() public {
        MockFeeToken feeToken = new MockFeeToken();
        feeToken.mint(alice, 100e18);
        vm.startPrank(alice);
        feeToken.approve(address(swap), type(uint256).max);

        vm.expectRevert(UniswapV3Swap.UnsupportedToken.selector);
        swap.swapExactInputSingle(address(feeToken), address(usdc), FEE_MEDIUM, 100e18, 1, deadline);
        vm.stopPrank();
    }

    function test_RevertWhen_SwapReenters() public {
        MockReentrantToken evil = new MockReentrantToken();
        evil.mint(alice, 100e18);
        evil.arm(swap, address(usdc));
        vm.startPrank(alice);
        evil.approve(address(swap), type(uint256).max);

        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        swap.swapExactInputSingle(address(evil), address(usdc), FEE_MEDIUM, 100e18, 1, deadline);
        vm.stopPrank();
    }

    // ─── Exact output, single hop ──────────────────

    function test_SwapExactOutputSingle() public {
        vm.expectEmit(true, true, true, true, address(swap));
        emit UniswapV3Swap.SwapExecuted(alice, address(weth), address(usdc), 5e18, 10e18);
        vm.prank(alice);
        uint256 amountIn = swap.swapExactOutputSingle(address(weth), address(usdc), FEE_MEDIUM, 10e18, 8e18, deadline);

        assertEq(amountIn, 5e18);
        assertEq(weth.balanceOf(alice), USER_FUNDS - 5e18, "only the spent input leaves the caller");
        assertEq(usdc.balanceOf(alice), USER_FUNDS + 10e18);
        assertEq(weth.balanceOf(address(swap)), 0, "the excess pulled as maximum is refunded");
        assertEq(weth.allowance(address(swap), address(router)), 0);
    }

    function test_SwapExactOutputSingle_RoundsRequiredInputUp() public {
        vm.prank(alice);
        uint256 amountIn = swap.swapExactOutputSingle(address(weth), address(usdc), FEE_MEDIUM, 3, 10, deadline);

        assertEq(amountIn, 2, "ceil(3 / 2)");
        assertEq(weth.balanceOf(alice), USER_FUNDS - 2);
        assertEq(weth.balanceOf(address(swap)), 0);
    }

    function test_SwapExactOutputSingle_PassesParametersToRouter() public {
        vm.prank(alice);
        swap.swapExactOutputSingle(address(weth), address(usdc), FEE_LOW, 2e18, 3e18, deadline);

        assertEq(router.lastFee(), FEE_LOW);
        assertEq(router.lastRecipient(), alice);
        assertEq(router.lastAmountLimit(), 3e18);
        assertEq(router.lastSqrtPriceLimitX96(), 0);
    }

    function test_RevertWhen_SwapExactOutputSingleNeedsMoreThanMaximum() public {
        vm.expectRevert(bytes("Too much requested"));
        vm.prank(alice);
        swap.swapExactOutputSingle(address(weth), address(usdc), FEE_MEDIUM, 10e18, 5e18 - 1, deadline);
    }

    function test_RevertWhen_SwapExactOutputSingleAmountOutIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAmount.selector);
        vm.prank(alice);
        swap.swapExactOutputSingle(address(weth), address(usdc), FEE_MEDIUM, 0, 1e18, deadline);
    }

    function test_RevertWhen_SwapExactOutputSingleMaximumIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAmountLimit.selector);
        vm.prank(alice);
        swap.swapExactOutputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 0, deadline);
    }

    function test_RevertWhen_SwapExactOutputSingleDeadlinePassed() public {
        vm.warp(deadline + 1);
        vm.expectRevert(UniswapV3Swap.DeadlineExpired.selector);
        vm.prank(alice);
        swap.swapExactOutputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 1e18, deadline);
    }

    function test_RevertWhen_SwapExactOutputSingleTokensAreIdentical() public {
        vm.expectRevert(UniswapV3Swap.IdenticalTokens.selector);
        vm.prank(alice);
        swap.swapExactOutputSingle(address(usdc), address(usdc), FEE_MEDIUM, 1e18, 1e18, deadline);
    }

    function test_RevertWhen_SwapExactOutputSingleTokenInIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAddress.selector);
        vm.prank(alice);
        swap.swapExactOutputSingle(address(0), address(usdc), FEE_MEDIUM, 1e18, 1e18, deadline);
    }

    // ─── Exact input, multi hop ────────────────────

    function test_SwapExactInputMultihop() public {
        bytes memory path = _defaultPath();

        vm.expectEmit(true, true, true, true, address(swap));
        emit UniswapV3Swap.SwapExecuted(alice, address(dai), address(weth), 10e18, 20e18);
        vm.prank(alice);
        uint256 amountOut = swap.swapExactInputMultihop(path, 10e18, 1, deadline);

        assertEq(amountOut, 20e18);
        assertEq(dai.balanceOf(alice), USER_FUNDS - 10e18);
        assertEq(weth.balanceOf(alice), USER_FUNDS + 20e18);
        assertEq(dai.balanceOf(address(swap)), 0);
        assertEq(router.lastPath(), path);
        assertEq(router.lastRecipient(), alice);
        assertEq(router.lastDeadline(), deadline);
    }

    function test_SwapExactInputMultihop_AcceptsSingleHopPath() public {
        bytes memory path = abi.encodePacked(address(dai), FEE_LOW, address(usdc)); // 43 bytes
        assertEq(path.length, 43);

        vm.prank(alice);
        uint256 amountOut = swap.swapExactInputMultihop(path, 1e18, 1, deadline);

        assertEq(amountOut, 2e18);
    }

    function test_SwapExactInputMultihop_RefundsUnspentInputOnPartialFill() public {
        router.setFillBps(2_500);

        vm.expectEmit(true, true, true, true, address(swap));
        emit UniswapV3Swap.SwapExecuted(alice, address(dai), address(weth), 2.5e18, 5e18);
        vm.prank(alice);
        swap.swapExactInputMultihop(_defaultPath(), 10e18, 1, deadline);

        assertEq(dai.balanceOf(alice), USER_FUNDS - 2.5e18);
        assertEq(dai.balanceOf(address(swap)), 0);
        assertEq(dai.allowance(address(swap), address(router)), 0);
    }

    function test_RevertWhen_MultihopPathIsEmpty() public {
        vm.expectRevert(UniswapV3Swap.InvalidPath.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop("", 1e18, 1, deadline);
    }

    function test_RevertWhen_MultihopPathHasOnlyOneToken() public {
        vm.expectRevert(UniswapV3Swap.InvalidPath.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(abi.encodePacked(address(dai)), 1e18, 1, deadline);
    }

    function test_RevertWhen_MultihopPathHasAnExtraByte() public {
        vm.expectRevert(UniswapV3Swap.InvalidPath.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(abi.encodePacked(_defaultPath(), uint8(1)), 1e18, 1, deadline);
    }

    function test_RevertWhen_MultihopPathIsMissingAByte() public {
        bytes memory full = _defaultPath();
        bytes memory path = new bytes(full.length - 1);
        for (uint256 i = 0; i < path.length; i++) {
            path[i] = full[i];
        }
        vm.expectRevert(UniswapV3Swap.InvalidPath.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(path, 1e18, 1, deadline);
    }

    function test_RevertWhen_MultihopTokenInIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAddress.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(abi.encodePacked(address(0), FEE_LOW, address(usdc)), 1e18, 1, deadline);
    }

    function test_RevertWhen_MultihopTokenOutIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAddress.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(abi.encodePacked(address(dai), FEE_LOW, address(0)), 1e18, 1, deadline);
    }

    function test_RevertWhen_MultihopDeadlinePassed() public {
        vm.warp(deadline + 1);
        vm.expectRevert(UniswapV3Swap.DeadlineExpired.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(_defaultPath(), 1e18, 1, deadline);
    }

    function test_RevertWhen_MultihopAmountInIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAmount.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(_defaultPath(), 0, 1, deadline);
    }

    function test_RevertWhen_MultihopMinimumIsZero() public {
        vm.expectRevert(UniswapV3Swap.ZeroAmountLimit.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(_defaultPath(), 1e18, 0, deadline);
    }

    function test_RevertWhen_MultihopOutputBelowMinimum() public {
        vm.expectRevert(bytes("Too little received"));
        vm.prank(alice);
        swap.swapExactInputMultihop(_defaultPath(), 1e18, 2e18 + 1, deadline);
    }
}
