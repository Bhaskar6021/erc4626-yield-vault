// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {Test} from "forge-std/Test.sol";
import {YieldVault} from "../src/YieldVault.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {MockUSDC} from "../src/mocks/MockUSDC.sol";
import {MockStrategy} from "../src/mocks/MockStrategy.sol";
import {MockLendingProtocol} from "../src/mocks/MockLendingProtocol.sol";

contract YieldVaultTest is Test {
    //contracts
    MockUSDC usdc;
    YieldVault vaultContract;
    MockStrategy strategyContract;
    MockLendingProtocol protocol;

    // Test participants
    address owner;
    address alice;
    address bob;

    function setUp() public {
        owner = makeAddr("Bhaskar");
        alice = makeAddr("alice");
        bob = makeAddr("bob");

        usdc = new MockUSDC(100_000_000e6);

        vm.prank(owner);
        vaultContract = new YieldVault(IERC20(address(usdc)), "YieldVault", "YV");
        uint256 strategyNonce = uint256(vm.getNonce(address(this))) + 1;
        address predictedStrategy = vm.computeCreateAddress(address(this), strategyNonce);
        protocol = new MockLendingProtocol(address(usdc), owner, predictedStrategy);

        strategyContract = new MockStrategy(address(vaultContract), address(protocol), owner);

        vm.prank(owner);
        vaultContract.setStrategy(address(strategyContract));

        // funding all the test participants.
        usdc.mint(owner, 2000e6);
        usdc.mint(alice, 1500e6);
        usdc.mint(bob, 1200e6);

        //approve the vault to spend all the users token on behalf of them
        vm.prank(owner);
        usdc.approve(address(vaultContract), type(uint256).max);

        vm.prank(alice);
        usdc.approve(address(vaultContract), type(uint256).max);

        vm.prank(bob);
        usdc.approve(address(vaultContract), type(uint256).max);
    }

    // ============ Happy Paths =============
    function test_Deposit_HappyPath() public {
        uint256 assets = 100e6;
        uint256 aliceAssetsBefore = usdc.balanceOf(alice);
        uint256 vaultAssetsBefore = usdc.balanceOf(address(vaultContract));
        uint256 aliceShareBefore = vaultContract.balanceOf(alice);

        uint256 expectedShares = vaultContract.previewDeposit(assets);

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        assertEq(usdc.balanceOf(alice), aliceAssetsBefore - assets);
        assertEq(vaultContract.balanceOf(alice), aliceShareBefore + expectedShares);
        assertEq(usdc.balanceOf(address(vaultContract)), vaultAssetsBefore + assets);
        assertEq(vaultContract.totalAssets(), assets);
    }

    function test_Mint_HappyPath() public {
        uint256 shares = 100e9;
        uint256 aliceAssetsBefore = usdc.balanceOf(alice);
        uint256 vaultAssetsBefore = usdc.balanceOf(address(vaultContract));
        uint256 aliceShareBefore = vaultContract.balanceOf(alice);

        uint256 expectedAssets = vaultContract.previewMint(shares);

        vm.prank(alice);
        vaultContract.mint(shares, alice);

        assertEq(usdc.balanceOf(alice), aliceAssetsBefore - expectedAssets);
        assertEq(vaultContract.balanceOf(alice), aliceShareBefore + shares);
        assertEq(usdc.balanceOf(address(vaultContract)), vaultAssetsBefore + expectedAssets);
        assertEq(vaultContract.totalAssets(), expectedAssets);
    }

    function test_Withdraw_HappyPath() public {
        uint256 assets = 250e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 aliceAssetsBefore = usdc.balanceOf(alice);
        uint256 vaultAssetsBefore = usdc.balanceOf(address(vaultContract));
        uint256 aliceShareBefore = vaultContract.balanceOf(alice);
        uint256 totalAssetsBefore = vaultContract.totalAssets();

        uint256 withdrawAmount = 120e6;
        uint256 expectedShares = vaultContract.previewWithdraw(withdrawAmount);

        vm.prank(alice);
        vaultContract.withdraw(withdrawAmount, alice, alice);

        assertEq(usdc.balanceOf(alice), aliceAssetsBefore + withdrawAmount);
        assertEq(usdc.balanceOf(address(vaultContract)), vaultAssetsBefore - withdrawAmount);
        assertEq(vaultContract.balanceOf(alice), aliceShareBefore - expectedShares);
        assertEq(vaultContract.totalAssets(), totalAssetsBefore - withdrawAmount);
    }

    function test_Redeem_HappyPath() public {
        uint256 shares = 250e9;

        vm.prank(alice);
        vaultContract.mint(shares, alice);

        uint256 aliceAssetsBefore = usdc.balanceOf(alice);
        uint256 vaultAssetsBefore = usdc.balanceOf(address(vaultContract));
        uint256 aliceShareBefore = vaultContract.balanceOf(alice);
        uint256 totalAssetsBefore = vaultContract.totalAssets();

        uint256 redeemShares = 120e9;
        uint256 expectedAssets = vaultContract.previewRedeem(redeemShares);

        vm.prank(alice);
        vaultContract.redeem(redeemShares, alice, alice);

        assertEq(usdc.balanceOf(alice), aliceAssetsBefore + expectedAssets);
        assertEq(usdc.balanceOf(address(vaultContract)), vaultAssetsBefore - expectedAssets);
        assertEq(vaultContract.balanceOf(alice), aliceShareBefore - redeemShares);
        assertEq(vaultContract.totalAssets(), totalAssetsBefore - expectedAssets);
    }

    // ============ Strategy allocation ===============
    function test_AllocateToStrategy_Success() public {
        uint256 assets = 1000e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 vaultAssetsBefore = usdc.balanceOf(address(vaultContract));
        uint256 strategyAssetsBefore = usdc.balanceOf(address(strategyContract));

        uint256 amountToAllocate = 456e6;

        vm.prank(owner);
        vaultContract.allocateToStrategy(amountToAllocate);

        assertEq(usdc.balanceOf(address(vaultContract)), vaultAssetsBefore - amountToAllocate);
        assertEq(usdc.balanceOf(address(strategyContract)), strategyAssetsBefore + amountToAllocate);
    }

    function test_AllocateToStrategy_ZeroAmount() public {
        uint256 assets = 1000e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 amountToAllocate = 0;

        vm.expectRevert(YieldVault.ZeroAmount.selector);
        vm.prank(owner);
        vaultContract.allocateToStrategy(amountToAllocate);
    }

    function test_AllocateToStrategy_StrategyNotSet() public {
        YieldVault vaultWithoutStrategy = new YieldVault(IERC20(usdc), "Yield Vault", "YV");

        vm.expectRevert(YieldVault.StrategyNotSet.selector);
        vaultWithoutStrategy.allocateToStrategy(5);
    }

    function test_AllocateToStrategy_InsufficientIdleBalance() public {
        uint256 assets = 100e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 vaultIdleAssets = usdc.balanceOf(address(vaultContract));
        uint256 amountToAllo = 202e6;

        vm.expectRevert(
            abi.encodeWithSelector(YieldVault.InsufficientIdleBalance.selector, vaultIdleAssets, amountToAllo)
        );
        vm.prank(owner);
        vaultContract.allocateToStrategy(amountToAllo);
    }

    // ============ Deallocate from Strategy ==================

    function test_DeallocateFromStrategy_Success() public {
        uint256 assets = 500e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 amountToAllocate = 356e6;

        vm.prank(owner);
        vaultContract.allocateToStrategy(amountToAllocate);

        uint256 vaultAssetsBefore = usdc.balanceOf(address(vaultContract));
        uint256 strategyAssetsBefore = usdc.balanceOf(address(strategyContract));

        uint256 amountToDeallocate = 243e6;

        vm.prank(owner);
        vaultContract.deallocateFromStrategy(amountToDeallocate);

        assertEq(usdc.balanceOf(address(vaultContract)), vaultAssetsBefore + amountToDeallocate);
        assertEq(usdc.balanceOf(address(strategyContract)), strategyAssetsBefore - amountToDeallocate);
    }

    function test_DeallocateFromStrategy_InsufficientAllocatedBalance() public {
        uint256 assets = 500e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 amountToAllocate = 328e6;

        vm.prank(owner);
        vaultContract.allocateToStrategy(amountToAllocate);

        uint256 strategyCurrentAssets = usdc.balanceOf(address(strategyContract));

        uint256 amountToDeallocate = 643e6;

        vm.expectRevert(
            abi.encodeWithSelector(
                YieldVault.InsufficientAllocatedBalance.selector, strategyCurrentAssets, amountToDeallocate
            )
        );

        vm.prank(owner);
        vaultContract.deallocateFromStrategy(amountToDeallocate);
    }
    // =========== Set Strategy ============

    function test_SetStrategy_Success() public {
        assertEq(vaultContract.activeStrategy(), address(strategyContract), "Address should match");

        MockStrategy replacementStrategy = new MockStrategy(address(vaultContract), address(protocol), owner);
        vm.prank(owner);

        vaultContract.setStrategy(address(replacementStrategy));
        assertEq(vaultContract.activeStrategy(), address(replacementStrategy));
    }

    function test_SetStrategy_ZeroAddress() public {
        vm.expectRevert(YieldVault.ZeroAddress.selector);
        vm.prank(owner);
        vaultContract.setStrategy(address(0));
    }

    // InvalidStrategy means here the supplied address has no deployed contract code
    // newStrategy.code.length
    function test_SetStrategy_InvalidStrategy() public {
        address notAContract = makeAddr("not-a-contract");

        vm.expectRevert(YieldVault.InvalidStrategy.selector);
        vm.prank(owner);
        vaultContract.setStrategy(notAContract);
    }

    function test_SetStrategy_SameStrategy() public {
        MockStrategy replacementStrategy = new MockStrategy(address(vaultContract), address(protocol), owner);
        vm.prank(owner);
        vaultContract.setStrategy(address(replacementStrategy));

        vm.expectRevert(YieldVault.SameStrategy.selector);

        vm.prank(owner);
        vaultContract.setStrategy(address(replacementStrategy));
    }
    // asset mismatch was not tested

    function test_SetStrategy_StrategyHasAssets() public {
        uint256 assets = 500e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 amountToAllo = 423e6;

        vm.prank(owner);
        vaultContract.allocateToStrategy(amountToAllo);

        MockStrategy replacementStrategy = new MockStrategy(address(vaultContract), address(protocol), owner);
        uint256 strategyCurrentAsset = usdc.balanceOf(address(strategyContract));

        assertEq(strategyCurrentAsset, amountToAllo, "these amounts should match");

        vm.expectRevert(abi.encodeWithSelector(YieldVault.StrategyHasAssets.selector, strategyCurrentAsset));

        vm.prank(owner);
        vaultContract.setStrategy(address(replacementStrategy));
    }

    // ============ Withdrawal And Liquidity Behaviour ================

    function test_Withdraw_RetrieveShortfallFromStrategy() public {
        uint256 assets = 500e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 allocToStrat = 200e6;

        vm.prank(owner);
        vaultContract.allocateToStrategy(allocToStrat);

        uint256 aliceInitialBalance = usdc.balanceOf(alice);
        uint256 initialVaultbalance = usdc.balanceOf(address(vaultContract));
        uint256 initialStrategyBalance = usdc.balanceOf(address(strategyContract));
        uint256 beforeVaultTotalAsset = vaultContract.totalAssets();

        uint256 askingAsset = 321e6;
        vm.prank(alice);
        vaultContract.withdraw(askingAsset, alice, alice);

        uint256 aliceFinalBalance = usdc.balanceOf(alice);
        uint256 finalVaultbalance = usdc.balanceOf(address(vaultContract));
        uint256 finalStrategyBalance = usdc.balanceOf(address(strategyContract));
        uint256 afterVaultTotalAsset = vaultContract.totalAssets();

        uint256 shortFall = askingAsset - initialVaultbalance;
        assertEq(aliceInitialBalance + askingAsset, aliceFinalBalance);
        assertEq(finalVaultbalance, initialVaultbalance + shortFall - askingAsset);
        assertEq(initialStrategyBalance - shortFall, finalStrategyBalance);
        assertEq(afterVaultTotalAsset + askingAsset, beforeVaultTotalAsset);
    }

    function test_MaxWithdraw_RespectsStrategyLiquidity() public {
        uint256 assets = 300e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 allocToStrat = 136e6;

        vm.prank(owner);
        vaultContract.allocateToStrategy(allocToStrat);

        uint256 currentVaultBalance = usdc.balanceOf(address(vaultContract));
        uint256 currentStrategyBalance = usdc.balanceOf(address(strategyContract));
        uint256 vaultTotalAssets = vaultContract.totalAssets();

        assertEq(vaultTotalAssets, currentStrategyBalance + currentVaultBalance, "They should match");
    }
    // ============= Emergency and administrative behaviour ====================

    function test_EmergencyDeallocation_Success() public {
        uint256 assets = 300e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        uint256 allocToStrat = 136e6;

        vm.prank(owner);
        vaultContract.allocateToStrategy(allocToStrat);

        uint256 beforeVaultbalance = usdc.balanceOf(address(vaultContract));
        uint256 availableLiquidityInStrategy = usdc.balanceOf(address(strategyContract));

        vm.prank(owner);
        vaultContract.emergencyDeallocation();

        uint256 afterVaultbalance = usdc.balanceOf(address(vaultContract));
        uint256 strategyBalanceCleaned = usdc.balanceOf(address(strategyContract));

        assertEq(afterVaultbalance - beforeVaultbalance, availableLiquidityInStrategy - strategyBalanceCleaned);
        assertEq(strategyBalanceCleaned, 0, "It should be Zero");
    }

    function test_EmergencyDeallocation_StrategyNotSet() public {
        vm.prank(owner);
        YieldVault onlyVaultNoStrategy = new YieldVault(IERC20(address(usdc)), "Vault no Strategy", "YNV");

        vm.expectRevert(YieldVault.StrategyNotSet.selector);
        vm.prank(owner);
        onlyVaultNoStrategy.emergencyDeallocation();
    }

    function test_EmergencyDeallocation_ZeroWithdrawableAssets() public {
        uint256 assets = 300e6;

        vm.prank(alice);
        vaultContract.deposit(assets, alice);

        vm.expectRevert(YieldVault.ZeroAmount.selector);
        vm.prank(owner);
        vaultContract.emergencyDeallocation();
    }

    function test_OwnerCanPause() public {
        vm.prank(owner);
        vaultContract.pause();
        assertTrue(vaultContract.paused(), "Vault Should be paused");
    }

    function test_OwnerCanUnpause() public {
        vm.prank(owner);
        vaultContract.pause();

        vm.prank(owner);
        vaultContract.unpause();

        assertFalse(vaultContract.paused(), "Vault should be unpaused");
    }

    function test_Deposit_RevertsWhenPaused() public {
        vm.prank(owner);
        vaultContract.pause();

        vm.expectRevert(Pausable.EnforcedPause.selector);

        vm.prank(alice);
        vaultContract.deposit(100e6, alice);
    }

    function test_Mint_RevertsWhenPaused() public {
        vm.prank(owner);
        vaultContract.pause();

        vm.expectRevert(Pausable.EnforcedPause.selector);

        vm.prank(alice);
        vaultContract.mint(100e6, alice);
    }

    function test_RenounceOwnership_reverts() public {
        vm.expectRevert(YieldVault.RenounceOwnershipDisabled.selector);

        vm.prank(owner);
        vaultContract.renounceOwnership();
    }

    // =============== Economic Safety and Behavioural Checks (VVI) =================
    function test_DonationAttack_DoesNotProfit() public {
        uint256 acceptableVictimLoss = 30_000; // 0.03

        uint256 seedDeposit = 1;
        uint256 donation = 100e6;
        uint256 victimDeposit = 86e6;
        uint256 attackerTotalCost = donation + seedDeposit;

        vm.prank(alice);
        uint256 attackerShare = vaultContract.deposit(seedDeposit, alice);

        uint256 totalSupplyBeforeDonation = vaultContract.totalSupply();
        uint256 totalAssetsBeforeDonation = vaultContract.totalAssets();

        vm.prank(alice);
        usdc.transfer(address(vaultContract), donation);

        assertEq(vaultContract.totalSupply(), totalSupplyBeforeDonation);
        assertEq(vaultContract.totalAssets(), totalAssetsBeforeDonation + donation);

        vm.prank(bob);
        uint256 victimShare = vaultContract.deposit(victimDeposit, bob);

        vm.prank(alice);
        uint256 attackerAssetReceived = vaultContract.redeem(attackerShare, alice, alice);
        uint256 attackerLostAsset = attackerTotalCost - attackerAssetReceived;

        vm.prank(bob);
        uint256 victimAssetReceived = vaultContract.redeem(victimShare, bob, bob);
        uint256 victimLoss = victimDeposit - victimAssetReceived;

        assertGe(
            victimAssetReceived, victimDeposit - acceptableVictimLoss, "Victim's loss should be under tolerance limit"
        );
        assertLt(victimLoss, attackerLostAsset, "Victim's loss should be less than attacker's loss");

        assertLt(
            attackerAssetReceived,
            attackerTotalCost - acceptableVictimLoss,
            "Attacker must lose more than tolerance limit"
        );
    }

    function test_FirstDeposit_UserVirtualShare() public {
        uint256 firstDepositAmount = 200e6;
        vm.prank(alice);
        uint256 virtualFirstShareReceived = vaultContract.deposit(firstDepositAmount, alice);

        uint256 expectedShare = vaultContract.previewDeposit(firstDepositAmount);

        assertEq(expectedShare, virtualFirstShareReceived);
    }

    // =============== Fuzz testings =================
    function testFuzz_DonationAttack_DoesNotProfit(uint256 donationInput, uint256 victimDepositInput) public {
        uint256 donation = bound(donationInput, 10e6, 1_000e6);
        uint256 victimDeposit = bound(victimDepositInput, 100e6, 1_000e6);
        uint256 seedDeposit = 1;
        uint256 attackTotalCost = donation + seedDeposit;

        vm.prank(alice);
        uint256 attackerShares = vaultContract.deposit(seedDeposit, alice);

        vm.prank(alice);
        usdc.transfer(address(vaultContract), donation);

        vm.prank(bob);
        uint256 victimShares = vaultContract.deposit(victimDeposit, bob);

        vm.prank(alice);
        uint256 attackerReceived = vaultContract.redeem(attackerShares, alice, alice);

        vm.prank(bob);
        uint256 victimReceived = vaultContract.redeem(victimShares, bob, bob);

        assertLt(attackerReceived, attackTotalCost, "Attacker should lose money");
        assertGt(victimShares, 0, "Victim should receive share");
        assertLe(victimReceived, victimDeposit, "Unexpected!! vimtim made profit");

        uint256 victimLoss = victimDeposit - victimReceived;
        uint256 attackerLoss = attackTotalCost - attackerReceived;

        assertLt(victimLoss, attackerLoss, "Error!! victim can't lose more than attacker");
        assertLe(victimLoss, victimDeposit / 100, "Victim's loss is more than 1% of investment");
    }
}

// the vault deals with 2 different ERC-20 tokens
// 1. Mock USDC(mUSDC) => the underlying asset deposited by users  (asset)
// 2. YieldVault shares (YV) => The ERC-20 shares representing the user's ownership in the vault.

// distinction: the shares are freshly minted ERC-20 tokens representing their proportional
// ownership of the vaults assets
