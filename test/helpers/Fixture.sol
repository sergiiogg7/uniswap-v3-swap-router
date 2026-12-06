// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {UniswapV3Swap} from "../../src/UniswapV3Swap.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockSwapRouter} from "../mocks/MockSwapRouter.sol";

/// @notice Shared setup: three tokens, a mock router with inventory, the contract under test and a funded user
abstract contract Fixture is Test {
    uint24 internal constant FEE_LOW = 500;
    uint24 internal constant FEE_MEDIUM = 3000;
    uint256 internal constant USER_FUNDS = 1_000_000e18;
    uint256 internal constant ROUTER_FUNDS = 1e40;

    MockERC20 internal weth;
    MockERC20 internal usdc;
    MockERC20 internal dai;
    MockSwapRouter internal router;
    UniswapV3Swap internal swap;
    address internal alice = makeAddr("alice");

    function setUp() public virtual {
        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        usdc = new MockERC20("USD Coin", "USDC", 6);
        dai = new MockERC20("Dai", "DAI", 18);
        router = new MockSwapRouter();
        swap = new UniswapV3Swap(address(router));

        MockERC20[3] memory tokens = [weth, usdc, dai];
        for (uint256 i = 0; i < tokens.length; i++) {
            tokens[i].mint(alice, USER_FUNDS);
            tokens[i].mint(address(router), ROUTER_FUNDS);
            vm.prank(alice);
            tokens[i].approve(address(swap), type(uint256).max);
        }
    }

    /// @dev Path `DAI -(0.05%)-> USDC -(0.3%)-> WETH`
    function _defaultPath() internal view returns (bytes memory) {
        return abi.encodePacked(address(dai), FEE_LOW, address(usdc), FEE_MEDIUM, address(weth));
    }
}
