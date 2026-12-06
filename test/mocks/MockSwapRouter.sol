// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ISwapRouter} from "@uniswap/v3-periphery/contracts/interfaces/ISwapRouter.sol";

/// @notice Stand-in for the Uniswap V3 `SwapRouter` that reproduces its observable rules, for tests only
/// @dev Same checks and revert strings as the real router (deadline, minimum out, maximum in), and the same flow:
///      it pulls the input from `msg.sender` with `transferFrom` and pays the output to `recipient` from its own
///      inventory. The price is a single global rate (`out = in * num / den`). `fillBps` makes exact-input swaps
///      consume only part of the input, like a swap stopped by a price limit.
contract MockSwapRouter {
    using SafeERC20 for IERC20;

    uint256 public rateNumerator = 2;
    uint256 public rateDenominator = 1;
    uint256 public fillBps = 10_000;

    // Last call, for assertions
    uint24 public lastFee;
    address public lastRecipient;
    uint256 public lastDeadline;
    uint256 public lastAmountLimit;
    uint160 public lastSqrtPriceLimitX96;
    bytes public lastPath;

    function setRate(uint256 numerator, uint256 denominator) external {
        rateNumerator = numerator;
        rateDenominator = denominator;
    }

    function setFillBps(uint256 bps) external {
        fillBps = bps;
    }

    function exactInputSingle(ISwapRouter.ExactInputSingleParams calldata p)
        external
        payable
        returns (uint256 amountOut)
    {
        // forge-lint: disable-next-line(block-timestamp)
        require(block.timestamp <= p.deadline, "Transaction too old");
        uint256 consumed = p.amountIn * fillBps / 10_000;
        amountOut = consumed * rateNumerator / rateDenominator;
        require(amountOut >= p.amountOutMinimum, "Too little received");
        IERC20(p.tokenIn).safeTransferFrom(msg.sender, address(this), consumed);
        IERC20(p.tokenOut).safeTransfer(p.recipient, amountOut);
        lastFee = p.fee;
        lastRecipient = p.recipient;
        lastDeadline = p.deadline;
        lastAmountLimit = p.amountOutMinimum;
        lastSqrtPriceLimitX96 = p.sqrtPriceLimitX96;
    }

    function exactOutputSingle(ISwapRouter.ExactOutputSingleParams calldata p)
        external
        payable
        returns (uint256 amountIn)
    {
        // forge-lint: disable-next-line(block-timestamp)
        require(block.timestamp <= p.deadline, "Transaction too old");
        amountIn = (p.amountOut * rateDenominator + rateNumerator - 1) / rateNumerator;
        require(amountIn <= p.amountInMaximum, "Too much requested");
        IERC20(p.tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(p.tokenOut).safeTransfer(p.recipient, p.amountOut);
        lastFee = p.fee;
        lastRecipient = p.recipient;
        lastDeadline = p.deadline;
        lastAmountLimit = p.amountInMaximum;
        lastSqrtPriceLimitX96 = p.sqrtPriceLimitX96;
    }

    function exactInput(ISwapRouter.ExactInputParams calldata p) external payable returns (uint256 amountOut) {
        // forge-lint: disable-next-line(block-timestamp)
        require(block.timestamp <= p.deadline, "Transaction too old");
        address tokenIn = address(bytes20(p.path[:20]));
        address tokenOut = address(bytes20(p.path[p.path.length - 20:]));
        uint256 consumed = p.amountIn * fillBps / 10_000;
        amountOut = consumed * rateNumerator / rateDenominator;
        require(amountOut >= p.amountOutMinimum, "Too little received");
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), consumed);
        IERC20(tokenOut).safeTransfer(p.recipient, amountOut);
        lastRecipient = p.recipient;
        lastDeadline = p.deadline;
        lastAmountLimit = p.amountOutMinimum;
        lastPath = p.path;
    }
}
