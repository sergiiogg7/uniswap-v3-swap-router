// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {UniswapV3Swap} from "../../src/UniswapV3Swap.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";

/// @title UniswapV3SwapTest - Fork tests against real Uniswap V3 on Ethereum mainnet
/// @notice These tests fork mainnet and interact with the real Uniswap V3 contracts.
///
/// @notice These tests fork mainnet and interact with the real Uniswap V3 contracts.
///
/// TO RUN THESE TESTS (pick one):
///
///   1. Using a public RPC (free, no API key needed):
///      forge test --fork-url https://ethereum-rpc.publicnode.com -vvv
///
///   2. Using Alchemy (faster, requires free API key from https://www.alchemy.com):
///      forge test --fork-url https://eth-mainnet.g.alchemy.com/v2/YOUR_KEY -vvv
///
///   3. Using an env variable + foundry.toml [rpc_endpoints]:
///      export MAINNET_RPC_URL="https://eth-mainnet.g.alchemy.com/v2/YOUR_KEY"
///      forge test --fork-url mainnet -vvv
///
contract UniswapV3SwapTest is Test {
    // ─── Mainnet Addresses ───────────────────────
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant DAI = 0x6B175474E89094C44Da98b954EedeAC495271d0F;

    address constant SWAP_ROUTER = 0xE592427A0AEce92De3Edee1F18E0157C05861564;

    // ─── Fee Tiers ───────────────────────────────
    uint24 constant FEE_LOW = 500; //   0.05%
    uint24 constant FEE_MEDIUM = 3000; // 0.30%

    // ─── Contracts ───────────────────────────────
    UniswapV3Swap swapContract;

    // ─── Actors ──────────────────────────────────
    address ALICE = makeAddr("alice");

    // ─── Setup ───────────────────────────────────
    function setUp() public {
        // Deploy our interaction contracts
        swapContract = new UniswapV3Swap(SWAP_ROUTER);

        // Fund Alice with WETH using deal()
        // deal() directly sets the balance in the forked state
        deal(WETH, ALICE, 100e18);
        deal(USDC, ALICE, 500_000e6); // USDC has 6 decimals!
        deal(DAI, ALICE, 500_000e18);
    }

    // ═════════════════════════════════════════════════════════════════════
    // 1: SWAPS
    // ═════════════════════════════════════════════════════════════════════

    /// @notice Exact input single-hop: swap 1 WETH → USDC
    function test_swapExactInputSingle() public {
        uint256 amountIn = 1e18; // 1 WETH

        vm.startPrank(ALICE);
        IERC20(WETH).approve(address(swapContract), amountIn);

        uint256 usdcBefore = IERC20(USDC).balanceOf(ALICE);

        uint256 amountOut =
            swapContract.swapExactInputSingle(WETH, USDC, FEE_MEDIUM, amountIn, 0);

        uint256 usdcAfter = IERC20(USDC).balanceOf(ALICE);
        vm.stopPrank();

        assertGt(amountOut, 0, "Should receive USDC");
        assertEq(usdcAfter - usdcBefore, amountOut, "Balance should increase by amountOut");
        console2.log("Swapped 1 WETH for", amountOut / 1e6, "USDC");
    }

    /// @notice Exact output single-hop: get exactly 1000 USDC, spend minimum WETH
    function test_swapExactOutputSingle() public {
        uint256 amountOut = 1000e6; // 1000 USDC
        uint256 amountInMax = 5e18; // Willing to spend up to 5 WETH

        vm.startPrank(ALICE);
        IERC20(WETH).approve(address(swapContract), amountInMax);

        uint256 wethBefore = IERC20(WETH).balanceOf(ALICE);

        uint256 amountIn =
            swapContract.swapExactOutputSingle(WETH, USDC, FEE_MEDIUM, amountOut, amountInMax);

        uint256 wethAfter = IERC20(WETH).balanceOf(ALICE);
        vm.stopPrank();

        assertGt(amountIn, 0, "Should spend some WETH");
        assertLe(amountIn, amountInMax, "Should not exceed max input");
        // Alice gets refunded unspent WETH
        assertEq(wethBefore - wethAfter, amountIn, "Should only spend amountIn");
        assertEq(IERC20(USDC).balanceOf(ALICE), 500_000e6 + amountOut, "Should receive exact USDC");
        console2.log("Spent", amountIn, "wei WETH for 1000 USDC");
    }

    /// @notice Multi-hop swap: DAI → USDC → WETH
    function test_swapExactInputMultihop() public {
        uint256 amountIn = 10_000e18; // 10,000 DAI

        // Build the path: DAI → (0.05% pool) → USDC → (0.3% pool) → WETH
        bytes memory path = abi.encodePacked(
            DAI, FEE_LOW, USDC, FEE_MEDIUM, WETH
        );

        vm.startPrank(ALICE);
        IERC20(DAI).approve(address(swapContract), amountIn);

        uint256 wethBefore = IERC20(WETH).balanceOf(ALICE);

        uint256 amountOut = swapContract.swapExactInputMultihop(path, amountIn, 0);

        uint256 wethAfter = IERC20(WETH).balanceOf(ALICE);
        vm.stopPrank();

        assertGt(amountOut, 0, "Should receive WETH");
        assertEq(wethAfter - wethBefore, amountOut, "Balance should increase");
        console2.log("Swapped 10,000 DAI for", amountOut, "wei WETH via multi-hop");
    }

    /// @notice Swap reverts with zero amount
    function test_swapRevertsWithZeroAmount() public {
        vm.prank(ALICE);
        vm.expectRevert(UniswapV3Swap.ZeroAmount.selector);
        swapContract.swapExactInputSingle(WETH, USDC, FEE_MEDIUM, 0, 0);
    }
}
