// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console2} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {UniswapV3Swap} from "../../src/UniswapV3Swap.sol";

/// @title UniswapV3SwapForkTest - Fork tests against real Uniswap V3 on Ethereum mainnet
/// @notice These tests fork mainnet and interact with the real Uniswap V3 contracts. They are optional: without a
///         fork (no `--fork-url`) every test is skipped, so the regular CI does not need an RPC endpoint.
///
/// TO RUN THESE TESTS (pick one):
///
///   1. Using a public RPC (free, no API key needed):
///      forge test --match-path "test/fork/*" --fork-url https://ethereum-rpc.publicnode.com -vvv
///
///   2. Using Alchemy (faster, requires free API key from https://www.alchemy.com):
///      forge test --match-path "test/fork/*" --fork-url https://eth-mainnet.g.alchemy.com/v2/YOUR_KEY -vvv
///
///   3. Using an env variable + foundry.toml [rpc_endpoints]:
///      export MAINNET_RPC_URL="https://eth-mainnet.g.alchemy.com/v2/YOUR_KEY"
///      forge test --match-path "test/fork/*" --fork-url mainnet -vvv
///
contract UniswapV3SwapForkTest is Test {
    // ─── Mainnet Addresses ───────────────────────
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant DAI = 0x6B175474E89094C44Da98b954EedeAC495271d0F;
    address constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7;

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
        // Without a mainnet fork the router has no code: skip every test
        if (SWAP_ROUTER.code.length == 0) vm.skip(true);

        // Deploy our interaction contract
        swapContract = new UniswapV3Swap(SWAP_ROUTER);

        // Fund Alice using deal(): it directly sets the balance in the forked state
        deal(WETH, ALICE, 100e18);
        deal(USDC, ALICE, 500_000e6); // USDC has 6 decimals!
        deal(DAI, ALICE, 500_000e18);
        deal(USDT, ALICE, 500_000e6); // USDT has 6 decimals and returns nothing from transfer/approve
    }

    // ═════════════════════════════════════════════════════════════════════
    // SWAPS
    // ═════════════════════════════════════════════════════════════════════

    /// @notice Exact input single-hop: swap 1 WETH → USDC
    function test_swapExactInputSingle() public {
        uint256 amountIn = 1e18; // 1 WETH

        vm.startPrank(ALICE);
        IERC20(WETH).approve(address(swapContract), amountIn);

        uint256 usdcBefore = IERC20(USDC).balanceOf(ALICE);

        uint256 amountOut =
            swapContract.swapExactInputSingle(WETH, USDC, FEE_MEDIUM, amountIn, 1, block.timestamp + 1 hours);

        uint256 usdcAfter = IERC20(USDC).balanceOf(ALICE);
        vm.stopPrank();

        assertGt(amountOut, 0, "Should receive USDC");
        assertEq(usdcAfter - usdcBefore, amountOut, "Balance should increase by amountOut");
        assertEq(IERC20(WETH).balanceOf(address(swapContract)), 0, "Nothing is left in the contract");
        console2.log("Swapped 1 WETH for", amountOut / 1e6, "USDC");
    }

    /// @notice Exact output single-hop: get exactly 1000 USDC, spend minimum WETH
    function test_swapExactOutputSingle() public {
        uint256 amountOut = 1000e6; // 1000 USDC
        uint256 amountInMax = 5e18; // Willing to spend up to 5 WETH

        vm.startPrank(ALICE);
        IERC20(WETH).approve(address(swapContract), amountInMax);

        uint256 wethBefore = IERC20(WETH).balanceOf(ALICE);

        uint256 amountIn = swapContract.swapExactOutputSingle(
            WETH, USDC, FEE_MEDIUM, amountOut, amountInMax, block.timestamp + 1 hours
        );

        uint256 wethAfter = IERC20(WETH).balanceOf(ALICE);
        vm.stopPrank();

        assertGt(amountIn, 0, "Should spend some WETH");
        assertLe(amountIn, amountInMax, "Should not exceed max input");
        // Alice gets refunded unspent WETH
        assertEq(wethBefore - wethAfter, amountIn, "Should only spend amountIn");
        assertEq(IERC20(USDC).balanceOf(ALICE), 500_000e6 + amountOut, "Should receive exact USDC");
        assertEq(IERC20(WETH).balanceOf(address(swapContract)), 0, "Nothing is left in the contract");
        console2.log("Spent", amountIn, "wei WETH for 1000 USDC");
    }

    /// @notice Multi-hop swap: DAI → USDC → WETH
    function test_swapExactInputMultihop() public {
        uint256 amountIn = 10_000e18; // 10,000 DAI

        // Build the path: DAI → (0.05% pool) → USDC → (0.3% pool) → WETH
        bytes memory path = abi.encodePacked(DAI, FEE_LOW, USDC, FEE_MEDIUM, WETH);

        vm.startPrank(ALICE);
        IERC20(DAI).approve(address(swapContract), amountIn);

        uint256 wethBefore = IERC20(WETH).balanceOf(ALICE);

        uint256 amountOut = swapContract.swapExactInputMultihop(path, amountIn, 1, block.timestamp + 1 hours);

        uint256 wethAfter = IERC20(WETH).balanceOf(ALICE);
        vm.stopPrank();

        assertGt(amountOut, 0, "Should receive WETH");
        assertEq(wethAfter - wethBefore, amountOut, "Balance should increase");
        assertEq(IERC20(DAI).balanceOf(address(swapContract)), 0, "Nothing is left in the contract");
        console2.log("Swapped 10,000 DAI for", amountOut, "wei WETH via multi-hop");
    }

    /// @notice The real USDT returns nothing from `transfer`, `transferFrom` and `approve`: this used to revert
    function test_swapExactInputSingleWithRealUsdt() public {
        uint256 amountIn = 10_000e6; // 10,000 USDT

        vm.startPrank(ALICE);
        // Real USDT does not return a bool, so call it without the typed interface
        (bool ok,) = USDT.call(abi.encodeWithSignature("approve(address,uint256)", address(swapContract), amountIn));
        assertTrue(ok, "USDT approve");

        uint256 wethBefore = IERC20(WETH).balanceOf(ALICE);
        uint256 amountOut =
            swapContract.swapExactInputSingle(USDT, WETH, FEE_MEDIUM, amountIn, 1, block.timestamp + 1 hours);
        vm.stopPrank();

        assertGt(amountOut, 0, "Should receive WETH");
        assertEq(IERC20(WETH).balanceOf(ALICE) - wethBefore, amountOut, "Balance should increase");
        (bool okBalance, bytes memory data) =
            USDT.staticcall(abi.encodeWithSignature("balanceOf(address)", address(swapContract)));
        assertTrue(okBalance, "USDT balanceOf");
        assertEq(abi.decode(data, (uint256)), 0, "Nothing is left in the contract");
        console2.log("Swapped 10,000 real USDT for", amountOut, "wei WETH");
    }

    /// @notice Swap reverts with zero amount
    function test_swapRevertsWithZeroAmount() public {
        vm.prank(ALICE);
        vm.expectRevert(UniswapV3Swap.ZeroAmount.selector);
        swapContract.swapExactInputSingle(WETH, USDC, FEE_MEDIUM, 0, 1, block.timestamp + 1 hours);
    }
}
