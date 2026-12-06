# CLAUDE.md

Contract that swaps tokens through the Uniswap V3 `SwapRouter` (exact input, exact output, multi-hop) and never keeps tokens. Takes precedence over the parent folder `CLAUDE.md`.

## Scope

Origin: course exercise `Bloque26` (`UniswapV3Swap`), hardened with the shared best practices. No owner and no rescue function, on purpose (see `SECURITY.md`). The price limit is fixed to 0. Optional extension ideas (real slippage from a quoter or TWAP) are in the local `PLAN.md` and need the owner's request.

## Commands

```bash
forge build && forge test                    # 50 tests; the 5 fork tests are skipped without a fork
FOUNDRY_PROFILE=ci forge test                # exhaustive fuzz and invariants
forge test --match-path "test/fork/*" --fork-url https://ethereum-rpc.publicnode.com   # optional fork tests
forge fmt --check
forge coverage --no-match-coverage "script|test" --report summary
forge snapshot --check                       # run `forge snapshot` after intentional gas changes
slither . --exclude-dependencies --config-file slither.config.json --fail-low   # needs a venv
forge script script/LocalDeploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast   # needs anvil
```

`forge` lives in `~/.foundry/bin` and may not be on the PATH.

## Architecture

- `src/UniswapV3Swap.sol`: `swapExactInputSingle`, `swapExactOutputSingle`, `swapExactInputMultihop`. Each pulls the input (`_pullAndApprove`), calls the router and refunds the unspent input (`_refundUnspent`). Every function takes a `deadline` and requires a non-zero limit.
- `script/Deploy.s.sol` reads `SWAP_ROUTER` and `PRIVATE_KEY` from the environment; `script/LocalDeploy.s.sol` deploys mocks on Anvil.

## Tests

- `test/helpers/Fixture.sol`: shared setup (three tokens, mock router, funded user).
- `test/unit/`, `test/fuzz/`, `test/invariant/` (handler with ghost variables), `test/fork/` (optional, skipped without a fork). Naming: `test_`, `test_RevertWhen_`, `testFuzz_`, `invariant_`.
- `test/mocks/`: `MockSwapRouter` reproduces the real router rules (deadline, minimum, maximum) with a 2:1 rate; `MockUSDT`, `MockFeeToken` and `MockReentrantToken` model the awkward tokens.

## Conventions

- Custom errors, no `require` with strings. `SafeERC20`, `ReentrancyGuard` and Checks-Effects-Interactions.
- Slither silences are inline, with the reason. No global detector exclusion.
- No commit or push without the owner's approval. Push right after each commit. No `Co-Authored-By` lines.
- Never claim an audit. Real keys only in `.env` (ignored). The keys used in `LocalDeploy` are Anvil's public development keys.
- When an issue is fixed or found, update `SECURITY.md` in the same step.
- The mentoring walkthrough of the contract is left for the end of the work.
