// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {UniswapV3Swap} from "../../src/UniswapV3Swap.sol";

/// @notice ERC-20 whose `transferFrom` calls back into `UniswapV3Swap` while the swap is in progress, for tests only
contract MockReentrantToken is ERC20 {
    UniswapV3Swap public target;
    address public otherToken;
    bool public attack;

    constructor() ERC20("Reentrant", "RE") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function arm(UniswapV3Swap target_, address otherToken_) external {
        target = target_;
        otherToken = otherToken_;
        attack = true;
    }

    function transferFrom(address from, address to, uint256 value) public override returns (bool) {
        if (attack) {
            attack = false;
            target.swapExactInputSingle(address(this), otherToken, 3000, 1, 1, block.timestamp);
        }
        return super.transferFrom(from, to, value);
    }
}
