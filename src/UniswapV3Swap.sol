// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ISwapRouter} from "@uniswap/v3-periphery/contracts/interfaces/ISwapRouter.sol";

/// @title UniswapV3Swap — Swap examples using the Uniswap V3 Router
/// @author Blockchain Accelerator - Jose Cruz
/// @notice Single-hop (exact input and exact output) and multi-hop swaps on Uniswap V3.
/// @dev Educational project, not audited. The contract never keeps tokens: it pulls the input from the caller,
///      lets the router consume it and returns whatever was not spent, so its balance is zero after every swap.
///      It has no owner and no rescue function: tokens sent to it directly cannot be recovered.
///
/// ══════════════════════════════════════════════════════════════════════════════
/// HOW UNISWAP V3 SWAPS WORK
/// ══════════════════════════════════════════════════════════════════════════════
///
/// Uniswap V3 offers two main swap modes:
///
///   1. Exact Input  — "I want to sell EXACTLY 1 WETH. How much USDC will I get?"
///   2. Exact Output — "I want to buy EXACTLY 2000 USDC. How much WETH will it cost?"
///
/// Both modes can be single-hop (one pool) or multi-hop (multiple pools in sequence).
///
/// FEE TIERS (the fee is part of the pool identity: tokenA, tokenB, fee):
///   - 500   (0.05%) — Stable pairs (USDC/DAI)
///   - 3000  (0.30%) — Standard pairs (WETH/USDC)
///   - 10000 (1.00%) — Exotic pairs
///
/// PROTECTIONS:
///   - `deadline` is chosen by the caller: the swap reverts if it is mined after that time.
///   - `amountOutMinimum` / `amountInMaximum` bound the result and must not be zero.
///   - `sqrtPriceLimitX96` is fixed to 0 (no price limit). A partial fill is still safe: any input the router
///     did not use is returned to the caller.
contract UniswapV3Swap is ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @dev Size in bytes of an address inside a Uniswap path
    uint256 private constant ADDRESS_SIZE = 20;
    /// @dev Size in bytes of one path step after the first token: a fee (3 bytes) followed by a token (20 bytes)
    uint256 private constant PATH_STEP_SIZE = 23;
    /// @dev Shortest valid path: token, fee, token
    uint256 private constant MIN_PATH_LENGTH = ADDRESS_SIZE + PATH_STEP_SIZE;

    /// @notice The Uniswap V3 SwapRouter used for every swap
    /// @dev Uppercase on purpose: Foundry's linter wants SCREAMING_SNAKE_CASE for immutables, Slither wants mixedCase
    // slither-disable-next-line naming-convention
    ISwapRouter public immutable ROUTER;

    /// @notice An address argument was the zero address
    error ZeroAddress();
    /// @notice An amount argument was zero
    error ZeroAmount();
    /// @notice The minimum output or maximum input limit was zero, which would disable slippage protection
    error ZeroAmountLimit();
    /// @notice `tokenIn` and `tokenOut` are the same token
    error IdenticalTokens();
    /// @notice The deadline is already in the past
    error DeadlineExpired();
    /// @notice The multi-hop path is not `token (fee token)+`
    error InvalidPath();
    /// @notice The token delivered less than requested (fee-on-transfer or rebasing token)
    error UnsupportedToken();

    /// @notice Emitted after every successful swap
    /// @param user The caller, who paid the input and received the output
    /// @param tokenIn The token sold
    /// @param tokenOut The token bought
    /// @param amountIn The input actually spent by the router (the unspent part was returned)
    /// @param amountOut The output received by `user`
    event SwapExecuted(
        address indexed user, address indexed tokenIn, address indexed tokenOut, uint256 amountIn, uint256 amountOut
    );

    /// @param _router Address of the Uniswap V3 SwapRouter
    constructor(address _router) {
        if (_router == address(0)) revert ZeroAddress();
        ROUTER = ISwapRouter(_router);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // EXACT INPUT SINGLE — Sell exact amount, get maximum output
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Swap an exact amount of tokenIn for the maximum amount of tokenOut
    /// @dev Flow: caller → approve this contract → this contract approves router → router executes swap.
    ///      Example: "I want to swap exactly 1 WETH for as much USDC as possible".
    /// @param tokenIn The token to sell
    /// @param tokenOut The token to buy
    /// @param fee The pool fee tier (500, 3000 or 10000)
    /// @param amountIn The exact amount of tokenIn to swap
    /// @param amountOutMinimum Minimum tokenOut to accept (slippage protection, must not be zero)
    /// @param deadline Timestamp after which the swap reverts
    /// @return amountOut The amount of tokenOut received
    function swapExactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountIn,
        uint256 amountOutMinimum,
        uint256 deadline
    ) external nonReentrant returns (uint256 amountOut) {
        _validatePair(tokenIn, tokenOut, deadline);
        if (amountIn == 0) revert ZeroAmount();
        if (amountOutMinimum == 0) revert ZeroAmountLimit();

        uint256 balanceBefore = _pullAndApprove(tokenIn, amountIn);

        amountOut = ROUTER.exactInputSingle(
            ISwapRouter.ExactInputSingleParams({
                tokenIn: tokenIn,
                tokenOut: tokenOut,
                fee: fee,
                recipient: msg.sender, // Send output tokens directly to caller
                deadline: deadline,
                amountIn: amountIn,
                amountOutMinimum: amountOutMinimum,
                sqrtPriceLimitX96: 0 // No price limit (accept any price)
            })
        );

        uint256 unspent = _refundUnspent(tokenIn, balanceBefore);
        emit SwapExecuted(msg.sender, tokenIn, tokenOut, amountIn - unspent, amountOut);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // EXACT OUTPUT SINGLE — Buy exact amount, spend minimum input
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Swap the minimum amount of tokenIn for an exact amount of tokenOut
    /// @dev Pulls `amountInMaximum` from the caller and refunds whatever the router did not spend.
    ///      Example: "I want exactly 2000 USDC. Spend at most 1 WETH to get it".
    /// @param tokenIn The token to sell
    /// @param tokenOut The token to buy
    /// @param fee The pool fee tier
    /// @param amountOut The exact amount of tokenOut desired
    /// @param amountInMaximum Maximum tokenIn willing to spend (slippage protection, must not be zero)
    /// @param deadline Timestamp after which the swap reverts
    /// @return amountIn The actual amount of tokenIn spent
    function swapExactOutputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountOut,
        uint256 amountInMaximum,
        uint256 deadline
    ) external nonReentrant returns (uint256 amountIn) {
        _validatePair(tokenIn, tokenOut, deadline);
        if (amountOut == 0) revert ZeroAmount();
        if (amountInMaximum == 0) revert ZeroAmountLimit();

        uint256 balanceBefore = _pullAndApprove(tokenIn, amountInMaximum);

        amountIn = ROUTER.exactOutputSingle(
            ISwapRouter.ExactOutputSingleParams({
                tokenIn: tokenIn,
                tokenOut: tokenOut,
                fee: fee,
                recipient: msg.sender,
                deadline: deadline,
                amountOut: amountOut,
                amountInMaximum: amountInMaximum,
                sqrtPriceLimitX96: 0
            })
        );

        _refundUnspent(tokenIn, balanceBefore);
        emit SwapExecuted(msg.sender, tokenIn, tokenOut, amountIn, amountOut);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // EXACT INPUT MULTI-HOP — Chain multiple pools together
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Multi-hop swap: chain multiple pools for better routing
    /// @dev The path is encoded as `abi.encodePacked(tokenA, fee1, tokenB, fee2, tokenC)`.
    ///      Example: DAI → (0.05% pool) → USDC → (0.3% pool) → WETH
    ///      `path = abi.encodePacked(DAI, uint24(500), USDC, uint24(3000), WETH)`.
    ///      WHY MULTI-HOP? Sometimes there is no direct pool between two tokens, and sometimes routing through an
    ///      intermediate token gives a better price.
    /// @param path The encoded swap path: at least 43 bytes and of the form `token (fee token)+`
    /// @param amountIn The exact amount of the first token to swap
    /// @param amountOutMinimum Minimum of the last token to receive (slippage protection, must not be zero)
    /// @param deadline Timestamp after which the swap reverts
    /// @return amountOut The amount of the final token received
    function swapExactInputMultihop(bytes calldata path, uint256 amountIn, uint256 amountOutMinimum, uint256 deadline)
        external
        nonReentrant
        returns (uint256 amountOut)
    {
        if (path.length < MIN_PATH_LENGTH || (path.length - ADDRESS_SIZE) % PATH_STEP_SIZE != 0) revert InvalidPath();
        address tokenIn = address(bytes20(path[:ADDRESS_SIZE]));
        address tokenOut = address(bytes20(path[path.length - ADDRESS_SIZE:]));
        if (tokenIn == address(0) || tokenOut == address(0)) revert ZeroAddress();
        // The deadline is a caller-chosen limit in seconds, so validator timestamp drift is irrelevant here
        // slither-disable-next-line timestamp
        if (deadline < block.timestamp) revert DeadlineExpired(); // forge-lint: disable-line(block-timestamp)
        if (amountIn == 0) revert ZeroAmount();
        if (amountOutMinimum == 0) revert ZeroAmountLimit();

        uint256 balanceBefore = _pullAndApprove(tokenIn, amountIn);

        amountOut = ROUTER.exactInput(
            ISwapRouter.ExactInputParams({
                path: path,
                recipient: msg.sender,
                deadline: deadline,
                amountIn: amountIn,
                amountOutMinimum: amountOutMinimum
            })
        );

        uint256 unspent = _refundUnspent(tokenIn, balanceBefore);
        emit SwapExecuted(msg.sender, tokenIn, tokenOut, amountIn - unspent, amountOut);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // INTERNAL HELPERS
    // ═══════════════════════════════════════════════════════════════════════

    /// @dev Common checks of the single-hop swaps
    function _validatePair(address tokenIn, address tokenOut, uint256 deadline) private view {
        if (tokenIn == address(0) || tokenOut == address(0)) revert ZeroAddress();
        if (tokenIn == tokenOut) revert IdenticalTokens();
        // The deadline is a caller-chosen limit in seconds, so validator timestamp drift is irrelevant here
        // slither-disable-next-line timestamp
        if (deadline < block.timestamp) revert DeadlineExpired(); // forge-lint: disable-line(block-timestamp)
    }

    /// @dev Pulls `amount` of `token` from the caller and approves the router for exactly that amount.
    ///      Reverts if the contract received less than `amount` (fee-on-transfer tokens).
    /// @return balanceBefore The contract balance of `token` before the pull, used to measure what is left over
    function _pullAndApprove(address token, uint256 amount) private returns (uint256 balanceBefore) {
        balanceBefore = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        if (IERC20(token).balanceOf(address(this)) - balanceBefore != amount) revert UnsupportedToken();
        IERC20(token).forceApprove(address(ROUTER), amount);
    }

    /// @dev Returns to the caller the input the router did not spend and revokes the leftover allowance.
    ///      The allowance is already zero when the router spent everything.
    /// @return unspent The amount refunded
    function _refundUnspent(address token, uint256 balanceBefore) private returns (uint256 unspent) {
        unspent = IERC20(token).balanceOf(address(this)) - balanceBefore;
        if (unspent > 0) {
            IERC20(token).forceApprove(address(ROUTER), 0);
            IERC20(token).safeTransfer(msg.sender, unspent);
        }
    }
}
