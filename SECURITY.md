# Security

## Status

Educational project based on a course exercise. **It has not been audited** by any external party and is not meant to hold real funds. The review described here was done by the author with tests, mutation checks and Slither. It is not deployed on a public network.

## Measures in place

| Measure | Where |
|---|---|
| `SafeERC20` for every transfer and approval (`safeTransferFrom`, `safeTransfer`, `forceApprove`) | `src/UniswapV3Swap.sol` (`_pullAndApprove`, `_refundUnspent`) |
| `ReentrancyGuard` (`nonReentrant`) on the three swap functions | `swapExactInputSingle`, `swapExactOutputSingle`, `swapExactInputMultihop` |
| Caller-chosen `deadline`, validated before any token moves | `_validatePair` and `swapExactInputMultihop` (`DeadlineExpired`) |
| Zero `amountOutMinimum` / `amountInMaximum` rejected | `ZeroAmountLimit` |
| Multi-hop path validation: length `20 + 23 * n` with `n >= 1` | `InvalidPath` |
| Zero addresses and identical tokens rejected | `ZeroAddress`, `IdenticalTokens` |
| Fee-on-transfer tokens rejected by measuring the balance before and after the pull | `UnsupportedToken` |
| Unspent input refunded and the leftover allowance revoked after every swap | `_refundUnspent` |
| Checks-Effects-Interactions: all checks run before the first token moves | every swap function |
| No owner and no admin function | whole contract |
| Custom errors only, no `require` with strings | whole contract |

## Invariants

Checked by `test/invariant/UniswapV3SwapInvariant.t.sol` after random sequences of exact-input, exact-output and multi-hop swaps with random partial fills:

1. **The contract holds zero tokens.** Whatever it pulls, it either spends or returns.
2. **The contract leaves no allowance to the router.**
3. **Tokens are conserved.** They are only ever held by the user, the router or the contract: none leaks to a third party.
4. **The user pays the router price.** At the mock's 2:1 rate the user never receives more than the rate allows and never overpays by more than 1 wei of rounding per swap.

Each one was shown to catch a real error by temporarily mutating the contract: removing the refund breaks 1 and 4, removing the allowance revocation or approving one unit too many breaks 2, and sending the refund to a third address breaks 3.

## Design notes

- The contract is a thin layer over the router: it never prices or routes. The caller picks the tokens, the fee tier and the limits.
- The input is pulled **before** calling the router and the router pulls it from the contract, so the contract is briefly the owner of the caller's tokens inside one transaction. The balance measured before the pull lets it refund exactly what the router did not use, and tokens sent to the contract earlier are never refunded to a caller.
- `sqrtPriceLimitX96` is fixed to 0 (no price limit). A swap stopped early by liquidity would still be safe: the unspent input is returned.
- The event reports the input actually spent, not the amount requested.

## Issues found and their status

Found by reading the original course code. All fixed unless noted.

| # | Issue | Status |
|---|---|---|
| 1 | No `SafeERC20`: tokens that return nothing (USDT) made every call revert | Fixed. Tested with a USDT-like mock and with the real USDT on a mainnet fork |
| 2 | `swapExactInputMultihop` read the first token with `assembly` without checking the path length, and emitted no event | Fixed: `InvalidPath`, no assembly, event added |
| 3 | `deadline = block.timestamp` could never expire, so it protected nothing | Fixed: the caller passes the deadline |
| 4 | Slippage limits could be zero | Fixed for zero. A non-zero but too loose limit is the caller's choice (see below) |
| 5 | Fee-on-transfer tokens: the router would charge the full amount while the contract received less | Fixed: rejected with `UnsupportedToken` |
| 6 | No reentrancy guard | Fixed |
| 7 | Minimal validation (only `ZeroAmount`) | Fixed: zero addresses, identical tokens, zero limits, past deadline |
| 8 | `SwapExecuted` did not index the user and the multi-hop swap emitted nothing | Fixed |
| 9 | Tokens left in the contract could not be recovered | Accepted, see below |

## Accepted limitations

- **A bad non-zero limit is still the caller's responsibility.** The contract forces a limit to exist but cannot know the fair price. Compute it off-chain (for example with Uniswap's quoter) and add your tolerance, or a sandwich attack can take the difference.
- **No rescue function.** Tokens sent directly to the contract cannot be recovered. This is deliberate: an owner and a rescue function would add an admin attack surface to a contract that otherwise has none.
- **Rebasing tokens** that change balances without a transfer are not supported.
- **Only the original `SwapRouter`** (with `deadline` in its params) is supported, not `SwapRouter02`.
- **Fee tier and pool existence** are not validated here: a wrong tier makes the router revert.
- **No price limit** (`sqrtPriceLimitX96 = 0`).

## Static analysis

Slither (`--exclude-dependencies --config-file slither.config.json`) reports 0 findings. Two detectors are silenced inline, each with its reason:

- `timestamp` on the deadline comparison: the deadline is a limit chosen by the caller in seconds, so validator timestamp drift does not matter.
- `naming-convention` on `ROUTER`: Foundry's linter wants SCREAMING_SNAKE_CASE for immutables and Slither wants mixedCase.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting (Security tab, "Report a vulnerability"). Please do not open a public issue for a security problem.
