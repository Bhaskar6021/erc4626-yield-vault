// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {MockStrategy} from "../src/mocks/MockStrategy.sol";
import {MockLendingProtocol} from "../src/mocks/MockLendingProtocol.sol";
import {MockUSDC} from "../src/mocks/MockUSDC.sol";
import {YieldVault} from "../src/YieldVault.sol";
import {InsufficientAllocatedBalance, ZeroAmount} from "../src/libraries/Errors.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

contract MockStrategyTest is Test {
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

    //============ Safely Deployed with consistent relation ==========
    function test_SafelyDeployed() public {
        assertEq(address(vaultContract), address(strategyContract.vaultContract()));
        assertEq(address(strategyContract), address(protocol.strategy()));
        assertEq(address(strategyContract), address(vaultContract.activeStrategy()));

        assertEq(usdc.balanceOf(address(vaultContract)), 0);
        assertEq(usdc.balanceOf(address(strategyContract)), 0);
        assertEq(usdc.balanceOf(address(protocol)), 0);

        assertEq(strategyContract.owner(), OWNER);
    }

    //=========Interface==========
    function test_Interface_Consistent() public {
        assertEq(strategyContract.asset(), address(usdc));
        // some functions of interfaces, like maxWithdraw and totalAssets,
        // are zero at this level which checked in earlier test.
    }

    function testFuzz_RepeatedDeposits(uint256[5] memory amounts) public {
        uint256 depositAmount = 4000e6;
        vm.prank(vision);
        vaultContract.deposit(depositAmount, vision);

        uint256 initialVaultBalance = usdc.balanceOf(address(vaultContract));
        uint256 expectedTotal = 0e6;

        for (uint256 i = 0; i < amounts.length; i++) {
            uint256 selectedAmount = bound(amounts[i], 0, usdc.balanceOf(address(vaultContract)));

            if (selectedAmount == 0) {
                vm.expectRevert(ZeroAmount.selector);
                vm.prank(address(vaultContract));
                strategyContract.deposit(selectedAmount);
            } else {
                uint256 beforeBalance = usdc.balanceOf(address(strategyContract));

                vm.expectRevert(
                    abi.encodeWithSelector(
                        InsufficientAllocatedBalance.selector,
                        beforeBalance,
                        strategyContract.totalIdleAssets() + selectedAmount
                    )
                );
                vm.prank(address(vaultContract));
                strategyContract.deposit(selectedAmount);

                vm.prank(address(vaultContract));
                usdc.transfer(address(strategyContract), selectedAmount);
                vm.prank(address(vaultContract));
                strategyContract.deposit(selectedAmount);
                uint256 afterBalance = usdc.balanceOf(address(strategyContract));

                expectedTotal += selectedAmount;
                assertEq(beforeBalance + selectedAmount, afterBalance);
            }
        }
        assertEq(expectedTotal, strategyContract.totalIdleAssets());
        uint256 currentVaultBalance = usdc.balanceOf(address(vaultContract));
        assertEq(initialVaultBalance - currentVaultBalance, expectedTotal);

        vm.expectRevert(abi.encodeWithSelector(MockStrategy.NotVault.selector, address(this)));
        strategyContract.deposit(100e6);
    }

    function testFuzz_Repeated_Withdraw(uint256[5] memory amounts) public {
        uint256 depositAmount = 4000e6;
        vm.prank(vision);
        vaultContract.deposit(depositAmount, vision);

        uint256 strategyDeposit = 3500e6;

        vm.startPrank(address(vaultContract));
        usdc.transfer(address(strategyContract), strategyDeposit);
        strategyContract.deposit(strategyDeposit);
        vm.stopPrank();

        uint256 initialStrategyBalance = usdc.balanceOf(address(strategyContract));
        uint256 totalFuzzWithdrawn = 0e6;

        for (uint256 i = 0; i < amounts.length; i++) {
            uint256 selectedAmount = bound(amounts[i], 0, usdc.balanceOf(address(strategyContract)));

            if (selectedAmount == 0) {
                vm.expectRevert(ZeroAmount.selector);
                vm.prank(address(vaultContract));
                strategyContract.withdraw(selectedAmount);
            } else {
                uint256 balanceBefore = usdc.balanceOf(address(strategyContract));
                vm.prank(address(vaultContract));
                strategyContract.withdraw(selectedAmount);
                uint256 afterBalance = usdc.balanceOf(address(strategyContract));

                totalFuzzWithdrawn += selectedAmount;
                assertEq(balanceBefore, selectedAmount + afterBalance);
            }
        }
        assertEq(initialStrategyBalance, totalFuzzWithdrawn + strategyContract.totalIdleAssets());
        assertEq(depositAmount, usdc.balanceOf(address(strategyContract)) + usdc.balanceOf(address(vaultContract)));
        vm.expectRevert(abi.encodeWithSelector(MockStrategy.NotVault.selector, address(this)));
        strategyContract.withdraw(100e6);
    }

    function testFuzz_RepeatedFundAllocationToProtocol(uint256[5] memory amounts) public {
        uint256 initialIdleAssets = 3500e6;
        _depositToVaultAndStrategy(4000e6, initialIdleAssets);

        uint256 totalAllocated = 0;

        for (uint256 i = 0; i < amounts.length; i++) {
            uint256 idleAssets = strategyContract.totalIdleAssets();
            uint256 selectedAmount = bound(amounts[i], 0, idleAssets);

            if (selectedAmount == 0) {
                vm.expectRevert(ZeroAmount.selector);
                strategyContract.fundAllocationToProtocol(selectedAmount);
            } else {
                uint256 strategyBalanceBefore = usdc.balanceOf(address(strategyContract));
                uint256 protocolBalanceBefore = usdc.balanceOf(address(protocol));

                strategyContract.fundAllocationToProtocol(selectedAmount);

                totalAllocated += selectedAmount;
                assertEq(strategyContract.totalIdleAssets(), idleAssets - selectedAmount);
                assertEq(protocolBalanceBefore + selectedAmount, usdc.balanceOf(address(protocol)));
                assertEq(strategyBalanceBefore - selectedAmount, strategyContract.totalIdleAssets());
            }
        }

        assertEq(initialIdleAssets, totalAllocated + strategyContract.totalIdleAssets());
        assertEq(totalAllocated, usdc.balanceOf(address(protocol)));
        assertEq(totalAllocated, protocol.totalAssets());
    }

    function test_RevertFundAllocationToProtocol() public {
        uint256 initialIdleAssets = 3500e6;
        _depositToVaultAndStrategy(4000e6, initialIdleAssets);

        vm.expectRevert(
            abi.encodeWithSelector(InsufficientAllocatedBalance.selector, initialIdleAssets, initialIdleAssets + 1)
        );
        strategyContract.fundAllocationToProtocol(initialIdleAssets + 1);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, billy));
        vm.prank(billy);
        strategyContract.fundAllocationToProtocol(100e6);
    }

    function testFuzz_RepeatedWithdrawFromProtocol(uint256[5] memory amounts) public {
        uint256 initialProtocolAssets = 3500e6;
        _depositToVaultAndStrategy(4000e6, initialProtocolAssets);
        strategyContract.fundAllocationToProtocol(initialProtocolAssets);

        uint256 totalWithdrawn = 0;

        for (uint256 i = 0; i < amounts.length; i++) {
            uint256 investedAssets = protocol.totalAssets();
            uint256 selectedAmount = bound(amounts[i], 0, investedAssets);

            if (selectedAmount == 0) {
                vm.expectRevert(ZeroAmount.selector);
                strategyContract.withdrawFromProtocol(selectedAmount);
            } else {
                uint256 idleAssetsBefore = strategyContract.totalIdleAssets();
                uint256 strategyBalanceBefore = usdc.balanceOf(address(strategyContract));
                uint256 protocolBalanceBefore = usdc.balanceOf(address(protocol));

                strategyContract.withdrawFromProtocol(selectedAmount);

                totalWithdrawn += selectedAmount;
                assertEq(strategyContract.totalIdleAssets(), idleAssetsBefore + selectedAmount);
                assertEq(usdc.balanceOf(address(strategyContract)), strategyBalanceBefore + selectedAmount);
                assertEq(usdc.balanceOf(address(protocol)), protocolBalanceBefore - selectedAmount);
                assertEq(protocol.totalAssets(), investedAssets - selectedAmount);
            }
        }

        assertEq(initialProtocolAssets, totalWithdrawn + protocol.totalAssets());
        assertEq(totalWithdrawn, strategyContract.totalIdleAssets());
        assertEq(totalWithdrawn, usdc.balanceOf(address(strategyContract)));
    }

    function test_RevertWithdrawFromProtocol() public {
        uint256 initialProtocolAssets = 3500e6;
        _depositToVaultAndStrategy(4000e6, initialProtocolAssets);
        strategyContract.fundAllocationToProtocol(initialProtocolAssets);

        vm.expectRevert(
            abi.encodeWithSelector(
                InsufficientAllocatedBalance.selector, initialProtocolAssets, initialProtocolAssets + 1
            )
        );
        strategyContract.withdrawFromProtocol(initialProtocolAssets + 1);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, billy));
        vm.prank(billy);
        strategyContract.withdrawFromProtocol(100e6);
    }

    function test_totalAssetsAccountingCheck() public {
        uint256 strategyDeposit = 3500e6;
        _depositToVaultAndStrategy(4000e6, strategyDeposit);

        uint256 protocolInitialLoad = 2546e6;
        strategyContract.fundAllocationToProtocol(protocolInitialLoad);

        assertEq(strategyContract.totalAssets(), strategyContract.totalIdleAssets() + protocol.totalAssets());
        assertEq(
            strategyContract.totalAssets(),
            usdc.balanceOf(address(strategyContract)) + usdc.balanceOf(address(protocol))
        );
    }
}
