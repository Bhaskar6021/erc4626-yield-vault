// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

interface IStrategy {
    function deposit(uint256 amount) external;
    function withdraw(uint256 amount) external returns (uint256);

    function maxWithdraw() external view returns (uint256);

    function asset() external view returns (address);
    function vault() external view returns (address);

    function totalAssets() external view returns (uint256);
}
