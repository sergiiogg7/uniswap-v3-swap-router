// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {UniswapV3Swap} from "../../src/UniswapV3Swap.sol";
import {Fixture} from "../helpers/Fixture.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockSwapRouter} from "../mocks/MockSwapRouter.sol";

/// @notice Random swaps of every kind, with random fill ratios, executed by the funded user
/// @dev Ghost variables add up, over all swaps, what the user paid and received (measured from its balances)
contract InvSwapHandler is Test {
    UniswapV3Swap public immutable SWAP;
    MockSwapRouter public immutable ROUTER;
    address public immutable USER;
    MockERC20 public immutable TOKEN_A;
    MockERC20 public immutable TOKEN_B;
    MockERC20 public immutable TOKEN_C;

    uint256 public ghostSwaps;
    uint256 public ghostSpent;
    uint256 public ghostReceived;

    constructor(UniswapV3Swap swap_, MockSwapRouter router_, address user_, MockERC20 a_, MockERC20 b_, MockERC20 c_) {
        SWAP = swap_;
        ROUTER = router_;
        USER = user_;
        TOKEN_A = a_;
        TOKEN_B = b_;
        TOKEN_C = c_;
    }

    function exactInput(uint256 amountIn, uint256 fillBps, uint256 pair) external {
        amountIn = bound(amountIn, 10_000, 1e24);
        ROUTER.setFillBps(bound(fillBps, 1, 10_000));
        (MockERC20 tokenIn, MockERC20 tokenOut) = _pair(pair);
        (uint256 inBefore, uint256 outBefore) = _balances(tokenIn, tokenOut);

        vm.prank(USER);
        SWAP.swapExactInputSingle(address(tokenIn), address(tokenOut), 3000, amountIn, 1, block.timestamp);

        _track(tokenIn, tokenOut, inBefore, outBefore);
    }

    function exactOutput(uint256 amountOut, uint256 slack, uint256 pair) external {
        amountOut = bound(amountOut, 1, 1e24);
        slack = bound(slack, 0, 1e24);
        (MockERC20 tokenIn, MockERC20 tokenOut) = _pair(pair);
        (uint256 inBefore, uint256 outBefore) = _balances(tokenIn, tokenOut);

        vm.prank(USER);
        SWAP.swapExactOutputSingle(
            address(tokenIn), address(tokenOut), 3000, amountOut, (amountOut + 1) / 2 + slack, block.timestamp
        );

        _track(tokenIn, tokenOut, inBefore, outBefore);
    }

    function multihop(uint256 amountIn, uint256 fillBps, uint256 pair) external {
        amountIn = bound(amountIn, 10_000, 1e24);
        ROUTER.setFillBps(bound(fillBps, 1, 10_000));
        (MockERC20 tokenIn, MockERC20 tokenOut) = _pair(pair);
        (uint256 inBefore, uint256 outBefore) = _balances(tokenIn, tokenOut);
        bytes memory path =
            abi.encodePacked(address(tokenIn), uint24(500), address(TOKEN_C), uint24(3000), address(tokenOut));

        vm.prank(USER);
        SWAP.swapExactInputMultihop(path, amountIn, 1, block.timestamp);

        _track(tokenIn, tokenOut, inBefore, outBefore);
    }

    function _pair(uint256 seed) private view returns (MockERC20, MockERC20) {
        return seed % 2 == 0 ? (TOKEN_A, TOKEN_B) : (TOKEN_B, TOKEN_A);
    }

    function _balances(MockERC20 tokenIn, MockERC20 tokenOut) private view returns (uint256, uint256) {
        return (tokenIn.balanceOf(USER), tokenOut.balanceOf(USER));
    }

    function _track(MockERC20 tokenIn, MockERC20 tokenOut, uint256 inBefore, uint256 outBefore) private {
        ghostSwaps++;
        ghostSpent += inBefore - tokenIn.balanceOf(USER);
        ghostReceived += tokenOut.balanceOf(USER) - outBefore;
    }
}

/// @notice Invariants of `UniswapV3Swap`: it never keeps tokens or allowances, and the user always pays the price
contract UniswapV3SwapInvariantTest is Fixture {
    InvSwapHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new InvSwapHandler(swap, router, alice, weth, usdc, dai);
        targetContract(address(handler));
    }

    /// @dev The swap contract holds zero tokens after any sequence of swaps
    function invariant_SwapContractHoldsNoTokens() public view {
        assertEq(weth.balanceOf(address(swap)), 0);
        assertEq(usdc.balanceOf(address(swap)), 0);
        assertEq(dai.balanceOf(address(swap)), 0);
    }

    /// @dev The swap contract leaves no allowance to the router after any sequence of swaps
    function invariant_NoResidualAllowanceToRouter() public view {
        assertEq(weth.allowance(address(swap), address(router)), 0);
        assertEq(usdc.allowance(address(swap), address(router)), 0);
        assertEq(dai.allowance(address(swap), address(router)), 0);
    }

    /// @dev Tokens are conserved: they are only ever held by the user, the router or the swap contract
    function invariant_TokensAreConserved() public view {
        MockERC20[3] memory tokens = [weth, usdc, dai];
        for (uint256 i = 0; i < tokens.length; i++) {
            assertEq(
                tokens[i].balanceOf(alice) + tokens[i].balanceOf(address(router)) + tokens[i].balanceOf(address(swap)),
                tokens[i].totalSupply()
            );
        }
    }

    /// @dev At the 2:1 rate the user pays at least half of what it receives and at most 1 wei more per swap (rounding)
    function invariant_UserPaysTheRouterPrice() public view {
        uint256 doubleSpent = 2 * handler.ghostSpent();
        uint256 received = handler.ghostReceived();
        assertGe(doubleSpent, received, "the user never receives more than the rate allows");
        assertLe(doubleSpent - received, handler.ghostSwaps(), "the user never overpays more than the rounding");
    }
}
