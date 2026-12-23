// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

interface IStrategyManager {
    function allocate(uint256 amount) external;

    function deallocate(uint256 amount) external;

    function totalStrategyAssets() external view returns (uint256);
}
