# Implementation Plan: Cross-Chain FIFO Withdrawal Queue & JIT Liquidity Settler

- **Track:** Every Second Counts ($2,000 1st / $250 2nd)
- **Target Networks:** Base Sepolia (`84532`, 200ms blocks) <-> Unichain Sepolia (`1301`, 1s blocks) <-> Reactive Lasna (`5318007`, ~1s CometBFT finality)
- **Deadline:** December 5, 2026

---

## 1. Skills & Agents Orchestration

| Phase | Workspace Skills Used | Specialist Agents |
| :--- | :--- | :--- |
| **1. Contracts & Reactive Logic** | `setup-solidity-contracts`, `develop-secure-contracts`, `solidity-security`, `solidity-gas-optimization` | `aevum-contract-engineer` |
| **2. Testing & Security Audit** | `web3-testing`, `solidity-auditor` | `aevum-security-auditor` |
| **3. Live Deployment & Latency Harness** | `viem`, `viem-integration` | `aevum-contract-engineer` |
| **4. Frontend & Telemetry UI** | `wagmi`, `viem`, `tailwind-design-system` | `aevum-frontend-engineer` |
| **5. Docs, Diagrams & Demo** | `design-doc-mermaid`, `documentation-writer`, `maya2-tts` | `hackathon-deliverables-lead` |

---

## 2. System Architecture

```mermaid
flowchart LR
    U[User / Borrower] -->|1. requestWithdraw at 100% util| VA[FifoLiquidityVault<br/>Base Sepolia 84532]
    U -->|2. repay / deposit| VA
    VA -->|Emits Repay / WithdrawQueued| RL[CrossChainQueueSettler<br/>Reactive Lasna 5318007]
    VB[FifoLiquidityVault<br/>Unichain Sepolia 1301] <-->|Cross-chain liquidity & events| RL
    RL -->|3. Callback: settleQueue| VA
    RL -->|4. Callback: JIT rebalance| VB
    LH[Viem Latency Harness<br/>20+ Live Loops] -->|Measures p50 / p95| UI[Next.js + Wagmi Telemetry UI]
```

### Smart Contracts (`contracts/`)
1. **`FifoLiquidityVault.sol`** *(deployed on Base Sepolia & Unichain Sepolia)*
   - Inherits `AbstractCallback` (`reactive-lib`) + OpenZeppelin `ReentrancyGuard`, `Ownable`, `SafeERC20`.
   - **Core state:** `totalAssets`, `totalBorrowed`, FIFO queue (`head`, `tail`, `mapping(uint256 => QueueEntry)`).
   - **Functions:**
     - `deposit(uint256 amount)` / `borrow(uint256 amount)` / `repay(uint256 amount)`
     - `requestWithdraw(uint256 amount)`: pays immediately if `availableLiquidity >= amount`; otherwise appends to FIFO queue and emits `WithdrawQueued(queueId, user, amount, block.timestamp)`.
     - `settleQueue(address rvmId, uint256 maxBatch)` (`authorizedSenderOnly` + `rvmIdOnly`): pops from `head` while `availableLiquidity >= entry.amount`, transfers funds to queued users, and emits `QueueSettled(queueId, user, amount, block.timestamp)`.
   - **Base Sepolia 200ms Rule:** All cooldowns/deadlines strictly use `block.timestamp`, never `block.number`.

2. **`CrossChainQueueSettler.sol`** *(deployed on Reactive Lasna `5318007`)*
   - Inherits `AbstractReactive` (`reactive-lib`).
   - Subscribes to `WithdrawQueued`, `Repay`, `Deposit`, and `LiquidityAdded` on **both** Base Sepolia (`84532`) and Unichain Sepolia (`1301`).
   - Tracks per-chain `pendingQueueCount` and `availableLiquidity` in Reactive state.
   - Inside `react(LogRecord calldata log)`:
     - On `Repay` / `Deposit` / `LiquidityAdded`: if `pendingQueueCount[chainId] > 0`, emits `Callback` targeting `FifoLiquidityVault.settleQueue(...)`.
     - On `WithdrawQueued`: if origin chain is at 100% utilization and sibling chain has excess idle liquidity, emits `Callback` to dispatch JIT liquidity/settlement.

3. **`MockUSDC.sol`** *(testnet ERC-20 with public faucet for reproducible testing)*

---

## 3. Execution Phases

### Phase 1: Foundry Scaffold & Smart Contracts
- Initialize Foundry workspace (`foundry.toml`, `lib/openzeppelin-contracts`, `lib/reactive-lib`).
- Implement `MockUSDC.sol`, `FifoLiquidityVault.sol`, and `CrossChainQueueSettler.sol`.

### Phase 2: Unit, Fuzz, Invariant Tests & Audit
- Write Foundry tests covering:
  - Strict FIFO ordering (`head` -> `tail`, no skipping/double-claim).
  - Partial liquidity handling (stops cleanly when `availableLiquidity < nextEntry.amount`).
  - Callback authentication (`authorizedSenderOnly` + `rvmIdOnly` rejection of unauthorized callers).
  - Fuzz & invariant tests (`totalQueued <= totalDeposits`, queue index monotonicity).
- Run `solidity-auditor` pass to verify zero High/Medium issues.

### Phase 3: Testnet Deployment & 20-Loop Latency Harness
- Deploy `MockUSDC` + `FifoLiquidityVault` to **Base Sepolia** & **Unichain Sepolia**.
- Deploy `CrossChainQueueSettler` to **Reactive Lasna** (`https://lasna-rpc.rnk.dev/`).
- Build a TypeScript `viem` harness (`scripts/benchmark-loops.ts`) that:
  1. Queues withdrawals at 100% utilization.
  2. Triggers `repay()` on Base Sepolia / Unichain Sepolia.
  3. Listens for `QueueSettled` callback and records exact wall-clock & `block.timestamp` delta across **20+ live loops**.
  4. Outputs `benchmarks/latency-report.json` (`min`, `p50`, `p95`, `max`, plus all origin/reactive/callback tx hashes).

### Phase 4: Frontend & Observability Dashboard (`web/`)
- Build clean Next.js/Vite + Tailwind + `wagmi` + `viem` UI:
  - Deposit / Borrow / Repay / Queue Withdraw controls on Base Sepolia & Unichain Sepolia.
  - Live FIFO Queue table (pending vs. settled with explorer links).
  - Measured Latency Card (`p50` / `p95` across 20+ loops) + live event stream.

### Phase 5: DoraHacks Deliverables
- Generate `README.md` with Mermaid architecture diagram, deployed contract addresses, full-loop tx hashes, and setup instructions.
- Write `< 3 min` demo video script & shot list.

---

## 4. Plan Validation (Using `skills.sh` & Security/Testing Skills)

Validated against **`skills.sh`** Web3/DeFi/Security standards (`wshobson/agents:web3-testing`, `pashov/skills:solidity-auditor`, `unboundcompute/security-agent-skills:hunting-defi-economic-and-oracle-flaws`, `omer-metin/skills-for-antigravity:blockchain-defi`, `SkandaBhat/evm-agent-skills`) and local skills (`solidity-security`, `develop-secure-contracts`, `solidity-gas-optimization`):

| Validation Check | Risk Found in Initial Plan | Validated Fix & Guardrail |
| :--- | :--- | :--- |
| **Cross-Chain Bridging Reality** (`blockchain-defi`) | Reactive Network passes event-driven callbacks, **not** native ERC-20 tokens across chains; claiming "JIT rebalance" without a bridge/reserve mechanism would fail execution. | Use a **Cross-Chain Liquidity Credit & Backstop Reserve** model: Vault B on Unichain Sepolia locks idle reserve and emits `LiquidityCommitted`, triggering Reactive Lasna to unlock Vault A's backstop/settlement on Base Sepolia in ~1–2s (zero fake bridging). |
| **Head-of-Line (HoL) Blocking & Gas DoS** (`solidity-gas-optimization`, `solidity-auditor`) | A single huge withdrawal at `head` could block smaller queued withdrawals, or an unbounded `settleQueue` loop could exceed callback gas limits. | Enforce `maxBatch <= 20` per callback, support **partial fills** on `head` so liquidity is never stranded, and re-emit a continuation trigger if `pendingQueueCount > 0`. |
| **Reentrancy & Queue Integrity** (`solidity-security`, `develop-secure-contracts`) | External `safeTransfer` inside a FIFO loop risks reentrancy or state corruption. | Apply **Checks-Effects-Interactions (CEI)**: decrement `entry.amount` / advance `head` *before* `safeTransfer`, guard with `ReentrancyGuard`, and authenticate callbacks via `authorizedSenderOnly` + `rvmIdOnly`. |
| **Base Sepolia 200ms Block Rule** (`web3-testing`) | Using `block.number` for cooldowns/deadlines breaks on Base Sepolia's 200ms blocks. | Strictly use `block.timestamp` for all queue timestamps, cooldowns, and latency measurements. |

---

## 5. Business Use Cases & Validation

| Business Use Case | Target Customer | Value Proposition | Validation (Severity / WTP / 48h Scope) |
| :--- | :--- | :--- | :--- |
| **1. Keeperless Lending Withdrawal Queues** | Lending protocols & curated yield vaults (e.g., Morpho Blue, Euler, Aave markets) | Eliminates manual keeper bots and bank-run UX when utilization hits 100%; guarantees fair **FIFO** exit in ~1–2s the instant borrowers repay. | **High Severity** (real UX pain at 100% util) · **High WTP** (saves infra + retains TVL) · **100% Buildable in 48h** |
| **2. Cross-Chain Treasury & RWA Redemption Desk** | Multi-chain DAOs, stablecoin issuers, RWA vaults | Coordinates T+0 redemptions across Base & Unichain without holding excess idle capital on every chain simultaneously. | **Medium-High Severity** · **High WTP** (capital efficiency) · **Demoable via dual-vault backstop** |
| **3. Market-Maker / Solver Float Rebalancing** | Cross-chain solvers & DEX LPs | Surfaces real-time liquidity bottlenecks and triggers automated settlement/rebalance alerts via Reactive + MCP telemetry. | **Medium Severity** · **Medium WTP** · **Strong telemetry add-on** |
| **4. SaaS / Protocol-as-a-Service Monetization** | DeFi protocol teams (`mcp-commercializer`, `skyward-aeo-seo`) | **Monetization:** 1–5 bps on settled queued volume or flat monthly Reactive callback gas-pool subscription + AEO-optimized docs/SDK for protocol integrators. | **Clear Revenue Path** · Aligns directly with *Usefulness* & *Craft* judging criteria |

---

## 6. Prerequisites Needed Before Deployment
1. **Testnet Gas:** Funded deployer wallet on **Base Sepolia**, **Unichain Sepolia**, and **Reactive Lasna (`lREACT`)** (private keys stored in `.env` and gitignored, never committed).
2. **Tooling Check:** Confirming `forge` (Foundry) and `node`/`pnpm` availability in the shell.
