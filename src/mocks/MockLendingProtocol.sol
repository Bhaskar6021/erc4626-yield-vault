// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {ZeroAddress, ZeroAmount, InsufficientAllocatedBalance} from "../libraries/Errors.sol";

contract MockLendingProtocol is ReentrancyGuard, Ownable2Step {
    using SafeERC20 for IERC20;

    IERC20 public immutable assetToken;
    address public strategy; //the authorized MockStrategy
    uint256 public totalInvestedAssets; // this is actually an accounting value.

    //address public availableLiquidity;
    //address public owner;

    error NotStrategy(address caller);
    error InvalidPercentage(int256 integer);

    event DepositedInYielding(address indexed strategy, uint256 amount);
    event WithdrawnFromProtocol(address indexed strategy, uint256 amount);

    modifier onlyStrategy() {
        _onlyStrategy();
        _;
    }

    function _onlyStrategy() internal {
        if (msg.sender != strategy) {
            revert NotStrategy(msg.sender);
        }
    }

    constructor(address assetToken_, address initialOwner, address strategy_) Ownable(initialOwner) {
        if (address(0) == assetToken_) revert ZeroAddress();
        if (address(0) == strategy_) revert ZeroAddress();
        strategy = strategy_;
        assetToken = IERC20(assetToken_);
    }

    function deposit(uint256 amount) external onlyStrategy {
        if (amount == 0) revert ZeroAmount();
        uint256 availableBalance = assetToken.balanceOf(address(this));

        if (availableBalance < totalInvestedAssets + amount) {
            revert InsufficientAllocatedBalance(availableBalance, amount + totalInvestedAssets);
        }
        totalInvestedAssets += amount;
        emit DepositedInYielding(strategy, amount);
    }

    function withdraw(uint256 amount) external nonReentrant onlyStrategy returns (uint256) {
        if (amount == 0) revert ZeroAmount();
        uint256 currentBalance = assetToken.balanceOf(address(this));

        if (currentBalance < amount) revert InsufficientAllocatedBalance(currentBalance, amount);
        if (totalInvestedAssets < amount) revert InsufficientAllocatedBalance(totalInvestedAssets, amount);
        totalInvestedAssets -= amount;
        assetToken.safeTransfer(strategy, amount);
        emit WithdrawnFromProtocol(strategy, amount);
        return amount;
    }

    function totalAssets() external view returns (uint256) {
        return totalInvestedAssets;
    }

    function maxWithdraw() external view returns (uint256) {
        return totalInvestedAssets;
    }

    function simulateAssetValueChange(int256 percentageChange) external onlyOwner {
        if (percentageChange == type(int256).min) revert InvalidPercentage(percentageChange);

        uint256 currentAsset = totalInvestedAssets;

        uint256 change = (currentAsset * uint256(percentageChange < 0 ? -percentageChange : percentageChange)) / 100;

        if (percentageChange > 0) {
            totalInvestedAssets += change;
        } else if (percentageChange < 0) {
            if (change > currentAsset) {
                revert InvalidPercentage(percentageChange);
            }
            totalInvestedAssets -= change;
        }
    }
}

/*
    It is a simplified simulation o fan external lending protocol, such as Aave.

    Responsibilities:
      - Desposit: accept USDC from MockStrategy and records the deposited amount.
      - Withdraw: Returns requested USDC to MockStrategy, subject to available liquidity.
      - Asset valuation: report the current economic value deposited assets.
      - Reports how much USDC can currently be withdrawn.
      - profit/loss simulation.

      ** points to remember, we simulate profit and loss only in accounting.
      and then protocol transfer that profit/loss in the balance.
 */
