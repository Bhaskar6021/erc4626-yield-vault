// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {YieldVault} from "../../src/YieldVault.sol";
import {MockStrategy} from "../../src/mocks/MockStrategy.sol";
import {MockLendingProtocol} from "../../src/mocks/MockLendingProtocol.sol";
import {MockUSDC} from "../../src/mocks/MockUSDC.sol";
import {VaultHandler} from "./VaultHandler.sol";

contract VaultInvariant is StdInvariant, Test {
    MockUSDC public mUSDC;
    YieldVault public vaultC;
    MockStrategy public strategyM;
    MockLendingProtocol public protocolML;
    VaultHandler public vHandler;
    address public immutable OWNER = address(this);

    constructor() {
        mUSDC = new MockUSDC(1_000_000e6);

        uint256 strategyNonce = uint256(vm.getNonce(OWNER)) + 1;
        address predictedStrategy = vm.computeCreateAddress(OWNER, strategyNonce);
        protocolML = new MockLendingProtocol(address(mUSDC), address(OWNER), predictedStrategy);
        vaultC = new YieldVault(IERC20(address(mUSDC)), "Yield Vault", "yvUSDC");
        strategyM = new MockStrategy(address(vaultC), address(protocolML), address(OWNER));
        vHandler = new VaultHandler(vaultC, mUSDC, strategyM, protocolML);
        vaultC.setStrategy(address(strategyM));
        protocolML.transferOwnership(address(vHandler));
        strategyM.transferOwnership(address(vHandler));
        vaultC.transferOwnership(address(vHandler));

        vm.startPrank(address(vHandler));

        vaultC.acceptOwnership();
        strategyM.acceptOwnership();
        protocolML.acceptOwnership();

        vm.stopPrank();
    }

    function setUp() public {
        targetContract(address(vHandler));
    }

    function invariant_shareAccounting() public view {
        uint256 sumOfSharesActor;
        uint256 noOfActors = vHandler.getActorsLength();
        for (uint256 i = 0; i < noOfActors; i++) {
            sumOfSharesActor += vaultC.balanceOf(vHandler.actors(i));
        }
        assertEq(vaultC.totalSupply(), sumOfSharesActor, "minted shares more or less than actors holding");
    }

    function invariant_assetAccounting() public view {
        uint256 totalAssetHeldByVault = vaultC.totalAssets();

        uint256 idleAssetInVault = mUSDC.balanceOf(address(vaultC));
        uint256 idleAssetInStrategy = mUSDC.balanceOf(address(strategyM));
        uint256 idleAssetInProtocol = mUSDC.balanceOf(address(protocolML));

        uint256 sumOfThree = idleAssetInVault + idleAssetInStrategy + idleAssetInProtocol;

        assertEq(protocolML.totalAssets() + idleAssetInStrategy, strategyM.totalAssets());
        assertEq(totalAssetHeldByVault, sumOfThree);
    }

    function invariant_WithdrawalSafety() public view {
        uint256 noOfActors = vHandler.getActorsLength();
        for (uint256 i = 0; i < noOfActors; i++) {
            uint256 ownedShareByActor = vaultC.balanceOf(vHandler.actors(i));
            assertLe(vaultC.maxRedeem(vHandler.actors(i)), vaultC.balanceOf(vHandler.actors(i)));
            assertLe(vaultC.maxWithdraw(vHandler.actors(i)), vaultC.convertToAssets(ownedShareByActor));
        }
    }
}
