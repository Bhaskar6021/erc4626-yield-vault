// SPDX-License-Identifier: MIT
pragma solidity ^0.8.36;

import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IStrategyManager} from "./interfaces/IStrategyManager.sol";
import {IStrategy} from "./interfaces/IStrategy.sol";



contract YieldVault is ERC4626, ReentrancyGuard, Pausable, Ownable2Step {
    using SafeERC20 for IERC20;

    address public activeStrategyManager;
    
    address public activeStrategy;

    event StrategyManagerUpdated(address indexed previousManager, address indexed newManager);
    event StrategyUpdated(address indexed previousStrategy, address indexed newStrategy);
    event StrategyAllocated(
        address indexed strategy,
        uint256 amount
    );
    event FundReturnedFromStrategy(
        address indexed strategy,
        uint256 amount
    );
    event PartialDeallocation(
        address indexed strategy,
        uint256 requestedAmount,
        uint256 receivedAmount,
        uint256 shortfall
    );

    error RenounceOwnershipDisabled();
    error NotManager(address caller);
    error ZeroAddress();
    error ZeroAmount();
    error ManagerNotSet();
    error StrategyNotSet();
    error SameStrategy();
    error UnexpectedAmountReceived(uint256 expected, uint256 received);
    error AssetMismatch(address vaultAsset, address strategyAsset);
    error InsufficientLiquidity();
    error UnexpectedBalanceChange();
    error InsufficientIdleBalance(uint256 available, uint256 required);
    error InsufficientAllocatedBalance(uint256 available, uint256 required);
    error StrategyHasAssets(uint256 remainingAssets);
    
    
    modifier onlyManager() {
        if(msg.sender != activeStrategyManager) {
            revert NotManager(msg.sender);
        }
        _;
    }

    constructor(
        IERC20 asset_,
        string memory name_,
        string memory symbol_
    ) ERC4626(asset_) 
      ERC20(name_, symbol_)
      Ownable(msg.sender)
    {
        if(address(asset_) == address(0)) revert ZeroAddress();
    }
    
    // TODO: When Aave is implemented, call strategy.deposit(amount)
    // after transfering USDC, so the strategy supplies the fund to Aave.
    // Ensure totalAssets() includes idle USDC and the Aave position value.
    function allocateToStrategy(address strategy, uint256 amount) external onlyManager nonReentrant {
        if(amount == 0) revert ZeroAmount();
        //When multi-strategy Allocation is implemented, replace this
        // with strategy-specific tracking in StratgeyManager.
        activeStrategy = strategy;
        if(activeStrategy == address(0)) revert StrategyNotSet();

        uint256 idleBalance = IERC20(asset()).balanceOf(address(this));

        if(amount > idleBalance) revert InsufficientIdleBalance(idleBalance, amount);
        IERC20(asset()).safeTransfer(activeStrategy, amount);
        emit StrategyAllocated(activeStrategy, amount);
    }
    function deallocateFromStrategy(address strategy,uint256 amount) external onlyManager nonReentrant {
        if(amount == 0) revert ZeroAmount();
        //line 80-81 comment
        activeStrategy = strategy;
        if(activeStrategy == address(0)) revert StrategyNotSet();
        // no need to check for StrategyManagers zero address because the onlyManager modifier ensures that.

        uint256 investedAssets = IStrategy(activeStrategy).totalAssets();

        if(amount > investedAssets) revert InsufficientAllocatedBalance(investedAssets, amount);

        uint256 balanceBefore = IERC20(asset()).balanceOf(address(this));     
        IStrategyManager(activeStrategyManager).deallocate(amount);
        uint256 balanceAfter = IERC20(asset()).balanceOf(address(this));

        if(balanceAfter < balanceBefore) revert UnexpectedBalanceChange();
        uint256 amountReceived = balanceAfter - balanceBefore;

        if(amountReceived > amount) revert UnexpectedAmountReceived(amount, amountReceived);

        // shortfall is simply the amount that wasn't returned to the vault
        // not necessarily permanently lost. it may simply be unavailable to withdraw at this moment.
        uint256 amountShortfall = amount - amountReceived;
        if(amountShortfall > 0) {
            emit PartialDeallocation(activeStrategy, amount, amountReceived, amountShortfall);
        } else {
            emit FundReturnedFromStrategy(activeStrategy, amountReceived);
        }
    }
    function emergencyDeallocation(uint256 amount) 
        external
        onlyOwner
        nonReentrant
    {
        if(amount == 0) revert ZeroAmount();
        if(activeStrategy == address(0)) revert StrategyNotSet();

        uint256 investedAssets = IStrategy(activeStrategy).totalAssets();

        if(amount > investedAssets) revert InsufficientAllocatedBalance(investedAssets, amount);
        
        uint256 vaultBalanceBefore = IERC20(asset()).balanceOf(address(this));
        IStrategy(activeStrategy).withdraw(amount);
        uint256 vaultBalanceAfter = IERC20(asset()).balanceOf(address(this));
        
        if(vaultBalanceAfter < vaultBalanceBefore) revert UnexpectedBalanceChange();

        uint256 amountReceived = vaultBalanceAfter - vaultBalanceBefore;

        if(amountReceived > amount) revert UnexpectedAmountReceived(amount, amountReceived);

        uint256 amountShortfall = amount - amountReceived;
        if(amountShortfall > 0) {
            emit PartialDeallocation(activeStrategy, amount, amountReceived, amountShortfall);
        } else {
            emit FundReturnedFromStrategy(activeStrategy, amountReceived);
        }
    }

    function _withdraw(
        address caller,
        address receiver,
        address owner,
        uint256 assets,
        uint256 shares
    ) internal override {
        uint256 idleBalance = IERC20(asset()).balanceOf(address(this));
        if(idleBalance < assets) {
            uint256 shortfall = assets - idleBalance;
            // call the Strategy directly so must check strategy is set not manager
            if(activeStrategy == address(0)) revert StrategyNotSet(); 
            // retrieve the shortfall directly from the strategy
            IStrategy(activeStrategy).withdraw(shortfall);
        }
        uint256 vaultBalance = IERC20(asset()).balanceOf(address(this));

        if(vaultBalance < assets) revert InsufficientLiquidity(); 

        super._withdraw(caller, receiver, owner, assets, shares);
    }
    function deposit(uint256 assets, address receiver)
        public
        override
        nonReentrant
        whenNotPaused
        returns (uint256)
    {
        return super.deposit(assets, receiver);
    }
    function mint(uint256 shares, address receiver)
        public
        override
        nonReentrant
        whenNotPaused
        returns (uint256)
    {
        return super.mint(shares, receiver);
    }
    function withdraw(
        uint256 assets,
        address receiver,
        address owner
    ) public override nonReentrant returns(uint256 shares) {
        return super.withdraw(assets, receiver, owner);
    }
    function redeem(uint256 shares, address receiver, address owner)
        public
        override
        nonReentrant
        returns(uint256)
    {
        return super.redeem( shares, receiver, owner);
    }
    function maxDeposit(address receiver) public view override returns(uint256) {
        if(paused()) return 0;
        return super.maxDeposit(receiver);
    }
    function maxMint(address receiver) public view override returns(uint256) {
        if(paused()) return 0;
        return super.maxMint(receiver);
    }
    function maxWithdraw(address owner) public view override returns(uint256) {
        uint256 strategyLiquidity = 0;
        if(activeStrategy != address(0)) {
            strategyLiquidity = IStrategy(activeStrategy).maxWithdraw();
        }
        uint256 liquidity = IERC20(asset()).balanceOf(address(this)) + strategyLiquidity;
       
        return liquidity > super.maxWithdraw(owner) ? super.maxWithdraw(owner) : liquidity;
    }
    function maxRedeem(address owner) public view override returns(uint256) {
        uint256 userShare = balanceOf(owner);
        uint256 idleBalance = IERC20(asset()).balanceOf(address(this));

        uint256 strategyLiquidity = 0;
        if(activeStrategy != address(0)) {
            strategyLiquidity = IStrategy(activeStrategy).maxWithdraw();
        }
        uint256 totalLiquidity = idleBalance + strategyLiquidity;

        uint256 liquidityInShares = convertToShares(totalLiquidity);

        return userShare > liquidityInShares ? liquidityInShares : userShare; //smaller of two value

    }

    function totalAssets() public view override returns(uint256) {
        uint256 strategyAssets = 0;
        if(activeStrategyManager != address(0)) {
            strategyAssets = IStrategyManager(activeStrategyManager).totalStrategyAssets();
        }
        return super.totalAssets() + strategyAssets;
    }

    function setStrategyManager(address newManager) external onlyOwner {
        if(newManager == address(0)) revert ZeroAddress();
        address previousManager = activeStrategyManager;
        activeStrategyManager = newManager;
        emit StrategyManagerUpdated(previousManager, newManager);
    }

    function setStrategy(address newStrategy) external onlyOwner {
        if(newStrategy == address(0)) revert ZeroAddress();
        if(newStrategy == activeStrategy) revert SameStrategy();

        address vaultAsset = asset();
        address strategyAsset = IStrategy(newStrategy).asset();

        if(strategyAsset != vaultAsset) revert AssetMismatch( vaultAsset, strategyAsset);

        if(activeStrategy != address(0)) {
            uint256 remainingAssets = IStrategy(activeStrategy).totalAssets();

            if(remainingAssets != 0) revert StrategyHasAssets(remainingAssets);
            // it is not dust tolerant, even a small amount like 1 wei,
            // of remaining assets prevents strategy replacement.
        }
        address previousStrategy = activeStrategy;
        activeStrategy = newStrategy;
        emit StrategyUpdated(previousStrategy, newStrategy);
    }
    function renounceOwnership() public view override onlyOwner {
        revert RenounceOwnershipDisabled();
    }
    
    function pause() external onlyOwner {
        _pause();
    }
    function unpause() external onlyOwner {
        _unpause();
    }
    function _decimalsOffset() internal pure override returns (uint8) {
        return 3;
    }

}

/*
    1. USDT held directly by the YieldVault contract,
    and is considered idle and can be withdrawn by users at any time.
    this is currently the only source of liquidity for the vault, and is not invested in any strategy. 
        location: YieldVault contract address
        access: IERC20(asset()).balanceOf(address(this))

    2. Strategy Total Assets.
        Assets helod or invested in the strategy, and is not necessarily accessible by users.
        including it's position in Aave or other protocols.
        location: activeStrategy contract address
        access: IStrategy(activeStrategy).totalAssets()

    3. Strategy Witdrawable Liquidity.
        Location: 
            Funds the strategy can currently return from it's idle balance 
            or Aave or other protocols position.

        Access: IStrategy(activeStrategy).maxWithdraw() 

        Meaning: Amount the Strategy can return to the vault if requested,
                 and is not necessarily the same as the total assets held by the strategy.

    totalAssets() represents the value managed by the vault,
    including both idle and invested assets.

    these 2 Value may differ beccause assets invested in Aave 
    or other protocols may not be immediately withdrawable, 
    and may require time to be returned to the vault.

    It will eventually support multiple strategies,
    IStrategyManager(activeStrategyManager).totalStrategyAssets() will provide 
    the aggregate strategy value rather than just the one active strategy,
    and will be used in totalAssets() to provide a more accurate representation of the vault's total value.
 */
