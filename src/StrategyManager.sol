// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {IStrategy} from "./interfaces/IStrategy.sol";
import {YieldVault} from "./YieldVault.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {InsufficientAllocatedBalance ,ZeroAddress, ZeroAmount} from "./libraries/Errors.sol";


contract StrategyManager is Ownable2Step, ReentrancyGuard {
    YieldVault public immutable vault;

    address[] public registeredStrategies;

    error StrategyNotRegistered(address strategy);
    error StrategyNotActive(address strategy);
    error StrategyAlreadyActive(address strategy);
    error Unauthorized();
    error StrategyAlreadyRegistered(address strategy);
    error StrategyHasAllocatedAssets();

    mapping(address => bool) private isStrategyRegistered;
    mapping(address => bool) private isStrategyActive;
    mapping(address => uint256) public allocatedToStrategies;
    mapping(address => uint256) private strategyIndex;

    modifier onlyVault() {
        if(msg.sender != address(vault)) {
            revert Unauthorized();
        }
        _;
    }
    constructor(address _vault) Ownable(msg.sender) {
        if(_vault == address(0)) revert ZeroAddress();

        vault = YieldVault(_vault);
    }

    function getStrategyAssets(address strategy) public view returns (uint256) {
        if(!isStrategyRegistered[strategy]) revert StrategyNotRegistered(strategy);
        return IStrategy(strategy).totalAssets();
    }

    function totalStrategyAssets() external view returns(uint256) {
        uint256 total = 0;
        for(uint256 i=0; i < registeredStrategies.length; i++) {
            total += getStrategyAssets(registeredStrategies[i]);
        }

        return total;
    }

    function allocateAssetToStrategy(
        address strategy, 
        uint256 amount
    ) public onlyVault nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if(!isStrategyRegistered[strategy]) revert StrategyNotRegistered(strategy);
        if(!isStrategyActive[strategy]) revert StrategyNotActive(strategy);
        
        vault.allocateToStrategy(strategy ,amount);
        allocatedToStrategies[strategy] += amount;
    }
    function deallocateAssetFromStrategy(
        address strategy, 
        uint256 amount
    ) public onlyVault nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if(!isStrategyRegistered[strategy]) revert StrategyNotRegistered(strategy);
        if(amount > allocatedToStrategies[strategy]) {
            revert InsufficientAllocatedBalance(allocatedToStrategies[strategy], amount);
        }

        vault.deallocateFromStrategy(strategy, amount);
        allocatedToStrategies[strategy] -= amount;
    }
    function registerStrategy(address strategy) external onlyOwner {
        if(msg.sender != address(0)) revert ZeroAddress();

        if(isStrategyRegistered[strategy]) {
            revert StrategyAlreadyRegistered(strategy);
        }
        isStrategyRegistered[strategy] = true;
        strategyIndex[strategy] = registeredStrategies.length;
        registeredStrategies.push(strategy);
    }
    function deregisterStrategy(address strategy) external onlyOwner {
        if(!isStrategyRegistered[strategy]) {
            revert StrategyNotRegistered(strategy);
        }
        if(allocatedToStrategies[strategy] > 0) {
            revert StrategyHasAllocatedAssets();
        }
        uint256 indexToRemove = strategyIndex[strategy];
        uint256 lastIndex = registeredStrategies.length - 1;

        if(indexToRemove != lastIndex) {
            address lastStrategy = registeredStrategies[lastIndex];

            registeredStrategies[indexToRemove] = lastStrategy;
            strategyIndex[lastStrategy] = indexToRemove;
        }
        registeredStrategies.pop();
        delete strategyIndex[strategy];

        isStrategyRegistered[strategy] = false;
        isStrategyActive[strategy] = false;
    }

    function activateStrategy(address strategy) external onlyOwner {
        if(!isStrategyRegistered[strategy]) revert StrategyNotRegistered(strategy);

        if(isStrategyActive[strategy]) revert StrategyAlreadyActive(strategy);

        isStrategyActive[strategy] = true;
    }
    function deactivateStrategy(address strategy) external onlyOwner {
        if(!isStrategyRegistered[strategy]) revert StrategyNotRegistered(strategy);

        if(!isStrategyActive[strategy]) revert StrategyNotActive(strategy);

        isStrategyActive[strategy] = false;
    }

}   

// The owner can register a new strategy
// The StrategyManager can activate, deactivate registered strategies according to it's management logic.

