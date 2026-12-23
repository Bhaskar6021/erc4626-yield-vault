// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {Test} from "forge-std/Test.sol";
import {YieldVault} from "../../src/YieldVault.sol";
import {MockStrategy} from "../../src/mocks/MockStrategy.sol";
import {MockLendingProtocol} from "../../src/mocks/MockLendingProtocol.sol";
import {MockUSDC} from "../../src/mocks/MockUSDC.sol";

contract VaultHandler is Test {
    YieldVault public vaultCon;
    MockUSDC public m_usdc;
    MockStrategy public strategyCon;
    MockLendingProtocol public mockProtocol;

    address[] public actors;

    uint256 internal constant INITIAL_DEPOSIT = 2000e6;

    constructor(YieldVault _vault, MockUSDC _usdc, MockStrategy _strategy, MockLendingProtocol _protocol) {
        vaultCon = _vault;
        m_usdc = _usdc;
        strategyCon = _strategy;
        mockProtocol = _protocol;

        actors.push(makeAddr("alice"));
        actors.push(makeAddr("bob"));
        actors.push(makeAddr("charlie"));

        for (uint256 i = 0; i < actors.length; i++) {
            m_usdc.mint(actors[i], INITIAL_DEPOSIT);
        }
    }

    function deposit(uint256 amount, uint256 actorSeed) external {
        uint256 actorIndex = bound(actorSeed, 0, actors.length - 1);

        address actor = actors[actorIndex];
        uint256 balance = m_usdc.balanceOf(actor);

        if (balance == 0) return;
        amount = bound(amount, 1, balance);

        vm.prank(actor);
        m_usdc.approve(address(vaultCon), type(uint256).max);

        vm.prank(actor);
        vaultCon.deposit(amount, actor);
        vm.stopPrank();
    }

    function withdraw(uint256 amount, uint256 actorSeed) external {
        uint256 actorIndex = bound(actorSeed, 0, actors.length - 1);
        address actor = actors[actorIndex];
        uint256 maxAssets = vaultCon.maxWithdraw(actor);

        if (maxAssets == 0) return;

        amount = bound(amount, 1, maxAssets);

        vm.prank(actor);
        vaultCon.withdraw(amount, actor, actor);
    }

    function allocate(uint256 amount) external {
        if (vaultCon.activeStrategy() == address(0)) return;

        uint256 idleBalance = m_usdc.balanceOf(address(vaultCon));
        if (idleBalance == 0) return;

        amount = bound(amount, 1, idleBalance);

        vm.prank(address(this));
        vaultCon.allocateToStrategy(amount);
    }

    function deallocation(uint256 amount) external {
        uint256 availableBalance = strategyCon.maxWithdraw();

        if (availableBalance == 0) return;

        amount = bound(amount, 1, availableBalance);

        vm.prank(address(this));
        vaultCon.deallocateFromStrategy(amount);
    }

    function emergencyDeallocate() external {
        vm.prank(address(this));
        vaultCon.emergencyDeallocation();
    }

    function allocateStrategyFunds(uint256 amount) external {
        uint256 totalIdleStrategyAssets = m_usdc.balanceOf(address(strategyCon));
        if (totalIdleStrategyAssets == 0) return;
        amount = bound(amount, 1, totalIdleStrategyAssets);

        vm.prank(address(this));
        strategyCon.fundAllocationToProtocol(amount);
    }

    function retrieveProtocolFunds(uint256 amount) external {
        uint256 totalProtocolAssets = m_usdc.balanceOf(address(mockProtocol));
        if (totalProtocolAssets == 0) return;
        amount = bound(amount, 1, totalProtocolAssets);

        vm.prank(address(this));
        strategyCon.withdrawFromProtocol(amount);
    }

    function profitAndLoss(int256 percentageSeed) external {
        int256 boundedPercentage = bound(percentageSeed, -98, 98);

        vm.prank(address(this));
        mockProtocol.simulateAssetValueChange(boundedPercentage);
    }

    function getActorsLength() external view returns (uint256) {
        return actors.length;
    }
}
