# Uniswap V3 Swap Router

[![CI](https://github.com/sergiiogg7/uniswap-v3-swap-router/actions/workflows/test.yml/badge.svg)](https://github.com/sergiiogg7/uniswap-v3-swap-router/actions/workflows/test.yml) ![Solidity](https://img.shields.io/badge/Solidity-0.8.24-363636) ![Foundry](https://img.shields.io/badge/Foundry-1.7.1-orange) ![Tests](https://img.shields.io/badge/tests-55-brightgreen) ![Coverage](https://img.shields.io/badge/coverage-100%25-brightgreen)

A contract that swaps tokens through the Uniswap V3 `SwapRouter`: exact input, exact output and multi-hop routes. It pulls the input from the caller, lets the router consume it and returns whatever was not spent, so **its token balance is zero after every swap**.

> **Status:** educational project based on a course exercise, **not audited** and not meant to hold real funds. Accepted limitations are listed in [`SECURITY.md`](SECURITY.md). Not deployed on a public network.

## What it does

| Function | Use it when | Protection chosen by the caller |
|---|---|---|
| `swapExactInputSingle` | "I sell exactly 1 WETH, give me as much USDC as possible" | `amountOutMinimum`, `deadline` |
| `swapExactOutputSingle` | "I want exactly 2000 USDC, spend as little WETH as possible" | `amountInMaximum`, `deadline` |
| `swapExactInputMultihop` | No direct pool, or a better price through an intermediate token (DAI → USDC → WETH) | `amountOutMinimum`, `deadline` |

The pool is identified by `(tokenIn, tokenOut, fee)`, where `fee` is the tier: `500` (0.05 %), `3000` (0.30 %) or `10000` (1 %). A multi-hop path is `abi.encodePacked(tokenA, fee1, tokenB, fee2, tokenC)`.

## Flow of tokens

```text
 caller                 UniswapV3Swap                 SwapRouter                  Pool
   | approve(swap, in)       |                            |                        |
   |------------------------>|                            |                        |
   | swapExactInputSingle()  |                            |                        |
   |------------------------>| transferFrom(caller, this) |                        |
   |                         | approve(router, in)        |                        |
   |                         |--------------------------->| swap()                 |
   |                         |                            |----------------------->|
   |                         |<---------------------------| pay input from `this`  |
   |<------------------------|---- output tokens go straight to the caller ------->|
   |  unspent input refunded, allowance revoked, SwapExecuted emitted              |
```

## Protections

- **`SafeERC20`**: works with tokens that return nothing, such as USDT (checked on a mainnet fork against the real token).
- **Caller-chosen `deadline`**: the swap reverts if it is mined after that time.
- **Slippage limits are mandatory**: a zero `amountOutMinimum` or `amountInMaximum` reverts, because it would disable the protection.
- **Path validation**: a multi-hop path must be `token (fee token)+`, otherwise `InvalidPath`.
- **Unspent input is returned**: after a partial fill or an exact-output swap, the contract refunds the rest and revokes the allowance.
- **Fee-on-transfer tokens are rejected** (`UnsupportedToken`) instead of being paid with other users' funds.
- **`ReentrancyGuard`** on the three swap functions, and Checks-Effects-Interactions.
- **No owner and no admin functions**, so there is nothing to take over. The price limit (`sqrtPriceLimitX96`) is fixed to 0.

## Build and test

```bash
forge build
forge test                                  # unit, fuzz and invariant tests; fork tests are skipped
FOUNDRY_PROFILE=ci forge test               # exhaustive fuzz and invariants
forge coverage --no-match-coverage "script|test" --report summary
forge fmt --check
forge snapshot --check
```

| Suite | Tests | What it proves |
|---|---|---|
| `test/unit` | 41 | Every function, error, event and edge case, against a mock router that applies the same rules as the real one |
| `test/fuzz` | 5 | The caller always pays exactly what the router consumed; the path and deadline checks hold for any input |
| `test/invariant` | 4 | After any sequence of swaps the contract holds no tokens and no allowance, no token leaks to a third party, and the user always pays the router price |
| `test/fork` | 5 | The same flows against the real Uniswap V3 on Ethereum mainnet, including real USDT. Optional: skipped without a fork |

Line coverage of `src/` is 100 %.

### Fork tests (optional)

```bash
forge test --match-path "test/fork/*" --fork-url https://ethereum-rpc.publicnode.com
```

## Deploy

```bash
cp .env.example .env     # fill RPC_URL, PRIVATE_KEY and SWAP_ROUTER
forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast
```

The contract targets the original `SwapRouter` (its params include `deadline`), not `SwapRouter02`.

### Local demo on Anvil

```bash
anvil
forge script script/LocalDeploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

It deploys three mock tokens, a mock router with a fixed 2:1 rate and the swap contract, and funds Anvil's account 1 with WETH. The keys used are Anvil's public development keys.

## Layout

```text
src/UniswapV3Swap.sol          the contract
script/                        Deploy and LocalDeploy
test/unit|fuzz|invariant|fork  test suites
test/mocks, test/helpers       mock router and tokens (USDT-like, fee-on-transfer, reentrant) and the shared fixture
```
