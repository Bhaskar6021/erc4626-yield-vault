// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

interface IMockLendingProtocol {
    function deposit(uint256 amount) external;

    function withdraw(uint256 amount) external returns (uint256);

    function totalAssets() external view returns (uint256);

    function maxWithdraw() external view returns (uint256);
}
