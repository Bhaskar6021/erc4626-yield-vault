// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {YieldVault} from "../YieldVault.sol";
import {IStrategy} from "../interfaces/IStrategy.sol";
import {IMockLendingProtocol} from "../interfaces/IMockLendingProtocol.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ZeroAddress, ZeroAmount, InsufficientAllocatedBalance} from "../libraries/Errors.sol";

contract MockStrategy is IStrategy, ReentrancyGuard, Ownable2Step {
    using SafeERC20 for IERC20;

    YieldVault public immutable vaultContract;
    IMockLendingProtocol public immutable mockProtocol;

    uint256 public totalIdleAssets;
    error NotVault(address caller);
    error UnexpectedBalanceChange();

    event FundsAllocatedToProtocol(address indexed protocol, uint256 amount);
    event FundsWithdrawnFromProtocol(address indexed protocol, uint256 amount);

    constructor(address vault_, address mockProtocol_, address initialOwner) Ownable(initialOwner) {
        if (vault_ == address(0)) revert ZeroAddress();
        if (initialOwner == address(0)) revert ZeroAddress();
        if (mockProtocol_ == address(0)) revert ZeroAddress();
        vaultContract = YieldVault(vault_);
        mockProtocol = IMockLendingProtocol(mockProtocol_);
    }

    //=======Interfaces overriding========
    function asset() public view override returns (address) {
        return vaultContract.asset();
    }

    function vault() public view override returns (address) {
        return address(vaultContract);
    }

    function totalAssets() public view override returns (uint256) {
        return totalIdleAssets + mockProtocol.totalAssets();
    }

    function maxWithdraw() external view override returns (uint256) {
        return totalIdleAssets;
    }

    function deposit(uint256 amount) external override {
        if (msg.sender != address(vaultContract)) revert NotVault(msg.sender);
        if (amount == 0) revert ZeroAmount();

        uint256 currentBalance = IERC20(asset()).balanceOf(address(this));

        if (currentBalance < totalIdleAssets + amount) {
            revert InsufficientAllocatedBalance(currentBalance, totalIdleAssets + amount);
        }
        totalIdleAssets += amount;
    }

    function withdraw(uint256 amount) external override nonReentrant returns (uint256) {
        if (msg.sender != address(vaultContract)) revert NotVault(msg.sender);
        if (amount == 0) revert ZeroAmount();
        if (amount > totalIdleAssets) {
            uint256 shortfall = amount - totalIdleAssets;

            if (shortfall > mockProtocol.maxWithdraw()) {
                revert InsufficientAllocatedBalance(mockProtocol.maxWithdraw(), shortfall);
            }
            uint256 beforeBalance = IERC20(asset()).balanceOf(address(this));
            mockProtocol.withdraw(shortfall);
            uint256 afterBalance = IERC20(asset()).balanceOf(address(this));

            uint256 amountReceived = afterBalance - beforeBalance;

            if (amountReceived != shortfall) {
                revert UnexpectedBalanceChange();
            }

            totalIdleAssets += amountReceived;
        }
        totalIdleAssets -= amount;
        IERC20(asset()).safeTransfer(address(vaultContract), amount);
        return amount;
    }

    //============= Asset Accounting ================

    // ------Protocol Interaction------
    function fundAllocationToProtocol(uint256 amount) external nonReentrant onlyOwner {
        if (amount == 0) revert ZeroAmount();
        if (amount > totalIdleAssets) revert InsufficientAllocatedBalance(totalIdleAssets, amount);

        totalIdleAssets -= amount;
        IERC20(asset()).safeTransfer(address(mockProtocol), amount);
        mockProtocol.deposit(amount);
        emit FundsAllocatedToProtocol(address(mockProtocol), amount);
    }

    function withdrawFromProtocol(uint256 amount) external nonReentrant onlyOwner {
        if (amount == 0) revert ZeroAmount();
        uint256 totalInvestedAssets = mockProtocol.totalAssets();
        if (amount > totalInvestedAssets) revert InsufficientAllocatedBalance(totalInvestedAssets, amount);

        uint256 availableLiquidity = mockProtocol.maxWithdraw();
        if (amount > availableLiquidity) revert InsufficientAllocatedBalance(availableLiquidity, amount);

        uint256 beforeBalance = IERC20(asset()).balanceOf(address(this));
        mockProtocol.withdraw(amount); // // all-or-nothing transfer. later update with real amount withdrawn.
        uint256 afterBalance = IERC20(asset()).balanceOf(address(this));

        if (afterBalance < beforeBalance) revert UnexpectedBalanceChange();

        uint256 amountReceived = afterBalance - beforeBalance;

        if (amountReceived != amount) revert UnexpectedBalanceChange();

        totalIdleAssets += amount;
        emit FundsWithdrawnFromProtocol(address(mockProtocol), amountReceived);
    }
}

/*
In production AaveStrategy will interact with Aave.
MockStrategy will simulate that interactions locally
so we can test the contract without deploying or connecting to aave

1. Accounting and security revieww
  Still to revieww
- Verify idle and invested asset accounting.
- Verify actual token balances against internal accounting.
- Check access control on every external function.
- Revieww reentrancy protection.
- Verify protocol withdrawal amounts against actual USDC received.

2. Strategy withdrawal improvements
  Still to revieww
- Handle insufficient idle liquidity.
- Retrieve the shortfall from MockLendingProtocol.
- Decide how partial protocol withdrawals work.
- Ensure accounting reflects the actual amount returned.
 */