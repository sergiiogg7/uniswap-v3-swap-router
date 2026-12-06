// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {UniswapV3Swap} from "../src/UniswapV3Swap.sol";

/// @notice Deploys `UniswapV3Swap` with the SwapRouter address read from the environment (see `.env.example`)
/// @dev forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast
///      The contract targets the original `SwapRouter` (its params include `deadline`), at
///      0xE592427A0AEce92De3Edee1F18E0157C05861564 on Ethereum mainnet. `SwapRouter02` has different params and is
///      not compatible. Check Uniswap's deployment docs for the address on any other network.
contract Deploy is Script {
    function run() external returns (UniswapV3Swap swap) {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address router = vm.envAddress("SWAP_ROUTER");

        vm.startBroadcast(deployerKey);
        swap = new UniswapV3Swap(router);
        vm.stopBroadcast();

        console.log("UniswapV3Swap", address(swap));
    }
}
