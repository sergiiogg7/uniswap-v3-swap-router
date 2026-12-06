// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {UniswapV3Swap} from "../src/UniswapV3Swap.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";
import {MockSwapRouter} from "../test/mocks/MockSwapRouter.sol";

/// @notice Deploys on a local Anvil node: three mock tokens, a mock router with inventory (rate 2:1) and the swap
///         contract, and funds Anvil's account 1 with tokens
/// @dev Uses Anvil's PUBLIC development keys. Never use them on a real network.
///      forge script script/LocalDeploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
contract LocalDeploy is Script {
    uint256 internal constant ANVIL_KEY_0 = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    /// @dev Anvil's account 1, the demo user
    address internal constant DEMO_USER = 0x70997970C51812dc3A010C7d01b50e0d17dc79C8;
    uint256 internal constant ROUTER_FUNDS = 1_000_000e18;
    uint256 internal constant USER_FUNDS = 1_000e18;

    function run() external returns (UniswapV3Swap swap, MockSwapRouter router, MockERC20 weth, MockERC20 usdc) {
        vm.startBroadcast(ANVIL_KEY_0);
        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        usdc = new MockERC20("USD Coin", "USDC", 6);
        router = new MockSwapRouter();
        swap = new UniswapV3Swap(address(router));

        weth.mint(DEMO_USER, USER_FUNDS);
        weth.mint(address(router), ROUTER_FUNDS);
        usdc.mint(address(router), ROUTER_FUNDS);
        vm.stopBroadcast();

        console.log("SWAP=%s", address(swap));
        console.log("ROUTER=%s", address(router));
        console.log("WETH=%s", address(weth));
        console.log("USDC=%s", address(usdc));
        console.log("USER=%s", DEMO_USER);
    }
}
