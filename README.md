# ERC-4626 Yield Vault

> I built this Foundry project to learn ERC-20 and ERC-4626 mechanics through a small, mock-based vault system.

The goal of this project is to better understand the ERC-20 and ERC-4626 functions and properties along with share/asset accounting, liquidity management and cross-contract state consistency.

---

## Table of Contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Core Components](#core-components)
- [How It Works](#how-it-works)
- [Key Design Decisions](#key-design-decisions)
- [Security Considerations](#security-considerations)
- [Testing](#testing)
- [Gas Analysis](#gas-analysis)
- [Project Structure](#project-structure)
- [Getting Started](#getting-started)
- [Known Limitations](#known-limitations)
- [Future Development](#future-development)
- [License](#license)

---

## Overview

This project explores the architecture and accounting mechanics of an yield-bearing ERC-4626 vault. It uses MockUSDC as the underlying asset, which moves between vault to mock lending protocol through a MockStrategy. The mock protocol only simulates the profit-loss using a function that changes valuation only in accounting no effect on actual asset. 

The V1 system uses MockUSDC, a vault, a mock strategy, and a mock lending protocol. The mock protocol can simulate profit and loss through accounting-only valuation changes; its actual USDC balance does not change. The goal is to understand and test how the contracts interact, rather than implement real yield or integrate with a live DeFi protocol.

I am using unit, fuzz, and invariant tests to verify behavior across the contracts.





### Project Objectives

- ERC-20 vault accounting.
- Users receive redeemable shares after investing their assets. 
- Strategy based asset allocation to a MockLendingProtocol.
- Cross-contract liquidity management.
- A function to reflect profit/loss behaviour and accounting updated accordingly without changing the asset.
- Testing across multiple contracts and their functions, where the invariants stay true and the system behaves as expected 

---

## Architecture

```mermaid
flowchart TD
    User[User] -->|Deposit / Withdraw| Vault[YieldVault]
    Vault -.-> |Vault Share| User
    Vault -->|Allocate / Retrieve| Strategy[MockStrategy]
    Strategy -->|Deposit / Withdraw| Protocol[MockLendingProtocol]
    Protocol -->|Synthetic P/L| Protocol
    USDC[MockUSDC] -.->|Underlying Asset| Vault
    USDC -.-> Strategy
    USDC -.-> Protocol
    
```

### Contract Interaction

 - **User -> Vault:** User only interacts with the vault to deposit assets and mint or receives share and later can also withdraw/redeem later at time.

 - **Vault -> Strategy:** The vault has the permission to allocate/deallocate the asset to strategy.  The vault transfers allocated USDC to the strategy, and the strategy records those assets as idle.

 - **MockStrategy -> MockLendingProtocol:** The strategy owner can then allocate idle USDC to the mock lending protocol or withdraw invested USDC back from it.

 - **MockLendingProtocol – Profit/Loss Simulation:** MockLendingProtocol has a mechinism with a  percentage change amount variable to simulate profit-loss behaviour that reflects on the accounting state variable not the real balance in protocol contract. The permission of that function call belongs to the protocol owner.

 - **Emergency Deallocation:** The vault itself can for an emergency deallocation to extract all the idle assets lying across strategy and protocol since design assume 100% of assets lying across contracts are immediately redeemable.


---

## Core Components

### 1. YieldVault

- Users deposits their MockUSDC assets though `deposit()` function and receives vault shares that can be used to calculate asset returned through `withdraw()` and `redeem()` function. User can also use `mint()` function to buy certain amount of vault share with their MockUSDC at a conversion rate of that moment.
- Owner of the vault can invest assets in a single active strategy(this case only *MockStrategy*) and also deallocate assets from strategy using functions like `allocateToStrategy()` and `deallocateFromStrategy()`.
- This contract also provides mechanism to set and change strategy using `setStrategy()` function after deployment and the authority belongs to the owner of the vault.
-  To protect a certain scenario where owner can simply renounce ownership without first transfering administrative power to another owner, i override `renounceOwnership()` and make it revert every time it is called, to prevent the asset to stuck in strategy and protocol forever.
- `deposit()` and `mint()` uses `whenNotPaused` modifier to stop user from investing further money to vault in a scenario of sudden security compromise in vault, this controller also belongs to the owner. Owner could still transfer ownership to a new owner.
- The vault reports idle + strategy assets through `totalAssets()` function and informs about liquidity-aware withdrawal limits.
- The vault has 3 decimal share overriding `decimalsOffset()`, which affects the ERC-4626 share/asset conversion and donation/inflation resistence to some extent.


### 2. MockStrategy

- MockStrategy receives MockUSDC through `deposit()` function which increments the state variable idle asset real transfer happens in vault's `allocateToStrategy()`.
- `withdraw()` function is shortfall aware. The transfer happens in this function and idle asset accounting decrements before transfer to handle reentrancy, even though it is already bounded to only-vault calling.
- `maxWithdraw()` only exposes balance available in idle in strategy.
- `totalAssets()` accounts strategy idle assets and also assets that allocated in protocol.
- Strategy have mechanism like `fundAllocationToProtocol()` and `withdrawFromProtocol()` to allocate and withdraw fund from protocol. In reality the design expresses that it is an all-or-nothing withdraw from protocol. 
- All the MockUSDC transfer happens using safeERC20 mechanism.
- Vault controlls depsit/withdraw and strategy owner controls transfer and withdraw assets to protocol.


### 3. MockLendingProtocol

- Since the protocol contract's main job is to simulate profit-loss and update it on the state variable totalInvestedAsset. This never alters the real USDC balance of protocol
- Only owner of the protocol can call `simulateAssetValueChange()`, which is decided while deploying the contract.
- Protocol accepts MockUSDC through `deposit()` function and update its state variable. 
- Protocol again transfers the asset back to strategy using safeTransfer by calling `withdraw()` function. 
- Authority call deposit/withdraw belongs to strategy.

### 4. MockUSDC

- This contract supplies the test USDC moved between the vault, strategy, and
  mock lending protocol.
- `MockUSDC` is the ERC-20 token used as the vault's underlying asset.
- `mint()` function has no access  restriction, designed specifically to mint it for testing suit to allocate real token to test users. 
- `decimals()` function override and returns 6;  

---

## How It Works

### User deposits MockUSDC:
    - Vault receives assets.
    - ERC-4626 conversion calculates shares.
    - Vault records/mints shares.
### Vault owner allocates:
    - Vault transfers USDC to strategy.
    - Strategy records the received amount as idle.
### Strategy owner funds protocol:
    - Strategy transfers idle USDC to protocol.
    - Protocol records invested assets.
### Withdrawal:
    - Vault uses idle vault liquidity or retrieves a shortfall from strategy.
    - Strategy uses idle funds or protocol withdrawal as needed.
    - Shares/assets are processed through ERC-4626 logic.


---

## Key Design Decisions

- ERC-4626 standard was chosen for this particular design philosophy because, it is build for this kind of design.
- Openzeppelin's library like Pausable, Owner2Step, ReentrancyGuard, reduced the hustle of handling security part.
- Decimal offset was overriden because of handling Donation-attack.
- A single MockStrategy to test whether state-transitions can be understood easily and write test on it easily.
- maxWithdraw and maxRedeem like functions are purly idle asset aware, for better handling withdraw mechanism.
- For being accurate about the emited event of a transactions, specifically checked for real balance change.


---

## Security Considerations

- ReentrancyGuard is used in functions where there is any external happened.
- Most of the important functions uses access modifier like onlyOwner or onlyStrategy.
- Users will be prevented from further investing MockUSDC to vault in case of a security situation.
- Strategy can't be replaced while it holds some assets.
- In this particular design the mock mechanism, believes all assets are immediately withdrawable, and invariant test proves that cross-state accounting is always consistent.
---

## Testing

The tests use normal unit tests for specific behavior and reverts, fuzz tests for different amounts and edge cases, and invariant tests for relationships that should remain true after many actions.

### Test Suites

| Test File                   | Purpose                                                    |
| --------------------------- | ---------------------------------------------------------- |
| `YieldVault.t.sol`          | Unit, revert, fuzz, and interaction tests for deposits, withdrawals, strategy allocation/deallocation, pausing, ownership, and liquidity-aware limits. |
| `MockStrategy.t.sol`        | Deployment/interface checks and repeated deposit, withdrawal, protocol-allocation, protocol-withdrawal, revert, and strategy asset-accounting tests. |
| `MockLendingProtocol.t.sol` | Protocol deposit/withdrawal accounting and simulated profit/loss accounting tests, including checks that valuation changes do not move the protocol's actual USDC balance. |
| `VaultInvariant.t.sol`      | Stateful invariant tests for share accounting, asset accounting, and withdrawal safety. `VaultHandler.sol` sequences vault, strategy, protocol, and profit/loss actions between invariant checks. |

### Invariant Testing

`VaultHandler.sol` performs bounded vault, strategy, protocol, and profit/loss actions. The invariant tests then check the system state after groups of those actions.

- `invariant_shareAccounting` checks that the vault's total share supply matches the shares held by handler actors.
- `invariant_assetAccounting` checks the vault, strategy, and protocol balances and reported strategy/protocol assets stay consistent.
- `invariant_WithdrawalSafety` checks that withdrawal and redemption limits do not exceed actor shares or entitled assets.

The last invariant campaign used 256 runs and 500 calls per run, for 128,000 calls total. No invariant failure was found in that run.

---

## Gas Analysis

The report covers vault/strategy/protocol operations and notable handler execution costs.

See [GAS_REPORT_v1.md](./docs/GAS_REPORT_v1.md) for the detailed analysis.

---

## Project Structure

```text
ERC-4626 Tokenized Yield Vault/
├── docs/
│   └── GAS_REPORT_v1.md
├── lib/
├── script/
├── src/
│   ├── interfaces/
│   │   ├── IMockLendingProtocol.sol
│   │   ├── IStrategy.sol
│   │   └── IStrategyManager.sol
│   ├── libraries/
│   │   └── Errors.sol
│   ├── mocks/
│   │   ├── MockLendingProtocol.sol
│   │   ├── MockStrategy.sol
│   │   └── MockUSDC.sol
│   └── YieldVault.sol
├── test/
│   ├── invariant/
│   │   ├── VaultHandler.sol
│   │   └── VaultInvariant.t.sol
│   ├── MockLendingProtocol.t.sol
│   ├── MockStrategy.t.sol
│   └── YieldVault.t.sol
├── .github/
├── .gitmodules
├── .gitignore
├── foundry.lock
├── foundry.toml
├── gas-report_v1.txt
├── LISCENSE
└── README.md
```

---

## Getting Started

### Prerequisites

- Git
- Foundry, including `forge`
- Internet access when cloning the repository or downloading dependencies

The project uses Solidity `^0.8.36`. Foundry can download a compatible Solidity compiler when needed.

No RPC URL, private key, wallet, or live-network deployment is required to build or run the local tests.

### Installation

```bash
git clone --recurse-submodules  <YOUR_REPOSITORY_URL>
cd ERC-4626-Tokenized-Yield-Vault
git submodule update --init --recursive
```

### Build

```bash
forge build
```

### Run Tests

```bash
forge test
```

### Run Tests with Gas Report

```bash
forge test --gas-report > gas-report_v1.txt
```
---

## Known Limitations

- Underlying assets are mock not real world token like USDT or equivalent.
- The lending protocol is also a mock rather than any real lending protocol like Aave.
- Profit/Loss are not real, they are just a check mechanism to simulate the behaviour.
- The entire mock section was designed after the vault, to actually test whether vault can participate working with basic functions of this kind of DeFi apps.

---

## Future Development

- The first change in v2 will be an addition of a Strategy manager.
- Strategy architecture will have more functionality and multiple strategies.
- Hoping for integrating a real yield and liquidity handling.
- More Ethereum standards will be used likely e.g. EIP-712.

---

## License

MIT — see [LICENSE](./LICENSE).

This project also uses OpenZeppelin Contracts and forge-std. Those projects
remain under their respective licenses.