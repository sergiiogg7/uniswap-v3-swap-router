// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {UniswapV3Swap} from "../../src/UniswapV3Swap.sol";
import {Fixture} from "../helpers/Fixture.sol";

/// @notice Property tests of `UniswapV3Swap` against `MockSwapRouter` (rate 2:1, so `out = 2 * in`)
contract UniswapV3SwapFuzzTest is Fixture {
    uint256 internal deadline;

    function setUp() public override {
        super.setUp();
        deadline = block.timestamp + 1 hours;
        // The fuzzed amounts go up to 2^96, far above the fixture's default funds
        weth.mint(alice, 1e30);
        dai.mint(alice, 1e30);
    }

    /// @dev For any input and any fill ratio the caller pays exactly what the router consumed
    function testFuzz_ExactInputSpendsOnlyWhatTheRouterConsumes(uint96 amountIn, uint256 fillBps) public {
        amountIn = uint96(bound(amountIn, 10_000, type(uint96).max));
        fillBps = bound(fillBps, 1, 10_000);
        router.setFillBps(fillBps);
        uint256 consumed = uint256(amountIn) * fillBps / 10_000;
        uint256 wethBefore = weth.balanceOf(alice);
        uint256 usdcBefore = usdc.balanceOf(alice);

        vm.prank(alice);
        uint256 amountOut = swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, amountIn, 1, deadline);

        assertEq(amountOut, consumed * 2);
        assertEq(weth.balanceOf(alice), wethBefore - consumed);
        assertEq(usdc.balanceOf(alice), usdcBefore + consumed * 2);
        assertEq(weth.balanceOf(address(swap)), 0);
        assertEq(weth.allowance(address(swap), address(router)), 0);
    }

    /// @dev For any desired output the input is `ceil(out / 2)` and the rest of the maximum is refunded
    function testFuzz_ExactOutputSpendsTheMinimumAndRefundsTheRest(uint96 amountOut, uint96 slack) public {
        amountOut = uint96(bound(amountOut, 1, type(uint96).max));
        uint256 needed = (uint256(amountOut) + 1) / 2;
        uint256 maximum = needed + slack;
        uint256 wethBefore = weth.balanceOf(alice);
        uint256 usdcBefore = usdc.balanceOf(alice);

        vm.prank(alice);
        uint256 amountIn =
            swap.swapExactOutputSingle(address(weth), address(usdc), FEE_MEDIUM, amountOut, maximum, deadline);

        assertEq(amountIn, needed);
        assertEq(weth.balanceOf(alice), wethBefore - needed);
        assertEq(usdc.balanceOf(alice), usdcBefore + amountOut);
        assertEq(weth.balanceOf(address(swap)), 0);
        assertEq(weth.allowance(address(swap), address(router)), 0);
    }

    /// @dev Any path of `token (fee token)+` with 1 to 5 hops is accepted and forwarded unchanged
    function testFuzz_MultihopAcceptsAnyWellFormedPath(uint8 hops, uint24 middleFee, uint96 amountIn) public {
        hops = uint8(bound(hops, 1, 5));
        amountIn = uint96(bound(amountIn, 1, type(uint96).max));
        bytes memory path = abi.encodePacked(address(dai));
        for (uint256 i = 0; i < hops - 1; i++) {
            // forge-lint: disable-next-line(unsafe-typecast)
            path = abi.encodePacked(path, middleFee, address(uint160(0x1000 + i)));
        }
        path = abi.encodePacked(path, FEE_MEDIUM, address(weth));

        vm.expectEmit(true, true, true, true, address(swap));
        emit UniswapV3Swap.SwapExecuted(alice, address(dai), address(weth), amountIn, uint256(amountIn) * 2);
        vm.prank(alice);
        swap.swapExactInputMultihop(path, amountIn, 1, deadline);

        assertEq(router.lastPath(), path);
        assertEq(dai.balanceOf(address(swap)), 0);
    }

    /// @dev Any path whose length is not `20 + 23 * n` (n >= 1) is rejected before touching any token
    function testFuzz_RevertWhen_PathLengthIsInvalid(uint16 length) public {
        length = uint16(bound(length, 0, 400));
        vm.assume(length < 43 || (length - 20) % 23 != 0);
        bytes memory path = new bytes(length);

        vm.expectRevert(UniswapV3Swap.InvalidPath.selector);
        vm.prank(alice);
        swap.swapExactInputMultihop(path, 1e18, 1, deadline);
    }

    /// @dev Any deadline in the past is rejected by the three swap functions
    function testFuzz_RevertWhen_DeadlineIsInThePast(uint256 elapsed) public {
        vm.warp(1_000_000);
        elapsed = bound(elapsed, 1, 1_000_000);
        uint256 pastDeadline = block.timestamp - elapsed;

        vm.startPrank(alice);
        vm.expectRevert(UniswapV3Swap.DeadlineExpired.selector);
        swap.swapExactInputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 1, pastDeadline);
        vm.expectRevert(UniswapV3Swap.DeadlineExpired.selector);
        swap.swapExactOutputSingle(address(weth), address(usdc), FEE_MEDIUM, 1e18, 1e18, pastDeadline);
        vm.expectRevert(UniswapV3Swap.DeadlineExpired.selector);
        swap.swapExactInputMultihop(_defaultPath(), 1e18, 1, pastDeadline);
        vm.stopPrank();
    }
}
