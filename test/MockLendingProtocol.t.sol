// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {MockStrategy} from "../src/mocks/MockStrategy.sol";
import {MockLendingProtocol} from "../src/mocks/MockLendingProtocol.sol";
import {MockUSDC} from "../src/mocks/MockUSDC.sol";
import {YieldVault} from "../src/YieldVault.sol";

import {ZeroAmount, InsufficientAllocatedBalance} from "../src/libraries/Errors.sol";

contract MockLendingProtocolTest is Test {
    MockUSDC public usdc;
    YieldVault public vaultContract;
    MockStrategy public strategyContract;
    MockLendingProtocol public protocol;

    address public immutable OWNER = address(this);

    address public tommy;
    address public billy;
    address public vision;

    function setUp() public {
        tommy = makeAddr("tommy");
        billy = makeAddr("billy");
        vision = makeAddr("vision");

        usdc = new MockUSDC(100_000_000e6);

        uint256 strategyNonce = uint256(vm.getNonce(OWNER)) + 2;
        address predictedStrategy = vm.computeCreateAddress(OWNER, strategyNonce);
        protocol = new MockLendingProtocol(address(usdc), OWNER, predictedStrategy);
        vaultContract = new YieldVault(IERC20(address(usdc)), "YieldVault", "YV");
        strategyContract = new MockStrategy(address(vaultContract), address(protocol), OWNER);

        vm.prank(OWNER);
        vaultContract.setStrategy(address(strategyContract));

        // funding all the test participants.
        usdc.mint(vision, 5000e6);
        usdc.mint(billy, 2500e6);
        usdc.mint(tommy, 2200e6);

        //approve the vault to spend all the users token on behalf of them
        vm.prank(vision);
        usdc.approve(address(vaultContract), type(uint256).max);

        vm.prank(tommy);
        usdc.approve(address(vaultContract), type(uint256).max);

        vm.prank(billy);
        usdc.approve(address(vaultContract), type(uint256).max);
    }

    function _depositToVaultAndStrategy(uint256 depositAmount, uint256 strategyDeposit) internal {
        vm.prank(vision);
        vaultContract.deposit(depositAmount, vision);

        vm.startPrank(address(vaultContract));
        usdc.transfer(address(strategyContract), strategyDeposit);
        strategyContract.deposit(strategyDeposit);
        vm.stopPrank();
    }

    function testFuzz_repeatedDepositToProtocol(uint256[5] memory amounts) public {
        uint256 strategyDeposit = 3500e6;
        _depositToVaultAndStrategy(4000e6, strategyDeposit);
        uint256 expectedTotal = 0;

        for (uint256 i = 0; i < amounts.length; i++) {
            uint256 availableBalance = usdc.balanceOf(address(strategyContract));
            uint256 selectedAmount = bound(amounts[i], 0, availableBalance);

            if (selectedAmount == 0) {
                vm.expectRevert(ZeroAmount.selector);
                vm.prank(address(strategyContract));
                protocol.deposit(selectedAmount);
            } else {
                uint256 beforeBalance = protocol.totalInvestedAssets();
                vm.prank(address(strategyContract));
                usdc.transfer(address(protocol), selectedAmount);
                vm.prank(address(strategyContract));
                protocol.deposit(selectedAmount);
                uint256 afterBalance = protocol.totalInvestedAssets();

                expectedTotal += selectedAmount;
                assertEq(afterBalance, beforeBalance + selectedAmount);
            }
        }
        assertEq(expectedTotal, protocol.totalAssets());
        assertEq(strategyContract.totalIdleAssets(), strategyDeposit);
        assertGt(strategyContract.totalAssets(), strategyDeposit);

        assertEq(usdc.balanceOf(address(strategyContract)) + protocol.totalAssets(), strategyDeposit);
    }

    function testFuzz_repeatedWithdrawFromProtocol(uint256[5] memory amounts) public {
        uint256 strategyDeposit = 3500e6;
        _depositToVaultAndStrategy(4000e6, strategyDeposit);
        uint256 protocolDeposit = 3000e6;
        strategyContract.fundAllocationToProtocol(protocolDeposit);

        uint256 expectedTotal = 0;

        for (uint256 i = 0; i < amounts.length; i++) {
            uint256 availableProtocolBalance = protocol.totalAssets();
            uint256 selectedAmount = bound(amounts[i], 0, availableProtocolBalance);

            if (selectedAmount == 0) {
                vm.expectRevert(ZeroAmount.selector);
                vm.prank(address(strategyContract));
                protocol.withdraw(selectedAmount);
            } else {
                uint256 beforeAssets = protocol.totalInvestedAssets();
                vm.prank(address(strategyContract));
                protocol.withdraw(selectedAmount);

                expectedTotal += selectedAmount;
                uint256 afterAssets = protocol.totalInvestedAssets();

                assertEq(beforeAssets - selectedAmount, afterAssets);
            }
        }
        uint256 revertAmount = 6000e6;
        vm.expectRevert(
            abi.encodeWithSelector(InsufficientAllocatedBalance.selector, protocol.totalAssets(), revertAmount)
        );
        vm.prank(address(strategyContract));
        protocol.withdraw(revertAmount);

        assertEq(expectedTotal, protocolDeposit - protocol.totalAssets());
        assertEq(strategyContract.totalIdleAssets(), strategyDeposit - protocolDeposit);
        assertEq(usdc.balanceOf(address(strategyContract)) + usdc.balanceOf(address(protocol)), strategyDeposit);
    }

    function test_profitAndLossAccountingCheck() public {
        uint256 strategyDeposit = 3500e6;
        _depositToVaultAndStrategy(4000e6, strategyDeposit);
        uint256 protocolDeposit = 3000e6;
        strategyContract.fundAllocationToProtocol(protocolDeposit);

        for (uint256 i = 0; i < 10; i++) {
            uint256 magnitude = vm.randomUint(1, 98);
            bool positive = vm.randomUint(0, 1) == 1;
            int256 percentageChange = positive ? int256(magnitude) : -int256(magnitude);

            uint256 currentAssets = protocol.totalInvestedAssets();
            uint256 actualBalance = usdc.balanceOf(address(protocol));

            uint256 change = currentAssets * magnitude / 100;
            uint256 expectedAssets = positive ? currentAssets + change : currentAssets - change;

            protocol.simulateAssetValueChange(percentageChange);

            assertEq(protocol.totalInvestedAssets(), expectedAssets);
            assertEq(usdc.balanceOf(address(protocol)), actualBalance);
        }
    }
}
