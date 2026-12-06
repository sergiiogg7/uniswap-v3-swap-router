// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Token that behaves like mainnet USDT: `transfer`, `transferFrom` and `approve` return nothing, and
///         `approve` reverts when changing a non-zero allowance to another non-zero value
/// @dev A call through a plain `IERC20` interface reverts when decoding the missing `bool`; `SafeERC20` handles it.
contract MockUSDT {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 value) external {
        require(value == 0 || allowance[msg.sender][spender] == 0, "USDT: approve from non-zero to non-zero");
        allowance[msg.sender][spender] = value;
    }

    function transfer(address to, uint256 value) external {
        balanceOf[msg.sender] -= value;
        balanceOf[to] += value;
    }

    function transferFrom(address from, address to, uint256 value) external {
        allowance[from][msg.sender] -= value;
        balanceOf[from] -= value;
        balanceOf[to] += value;
    }
}
