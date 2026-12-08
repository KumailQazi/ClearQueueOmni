# ClearQueue Omni

> **Keeperless Cross-Chain FIFO Withdrawal Queue & Just-In-Time (JIT) Liquidity Settler**  
> Built for the **Reactive Omni Buildathon** — **Every Second Counts** Track

**Networks:** Base Sepolia (`84532`, 200ms blocks) ↔ Unichain Sepolia (`1301`, 1s blocks) ↔ Reactive Lasna (`5318007`, ~1s CometBFT finality)  
**YouTube Demo Video (< 3 min):** https://youtu.be/QAiHCplob9I (`2m 58s`, 1080p — also saved at [`demoVideo/clearqueue-omni-demo.mp4`](demoVideo/clearqueue-omni-demo.mp4))  
**GitHub Repository:** https://github.com/KumailQazi/ClearQueueOmni  
**Submission Guide:** [`SUBMISSION.md`](SUBMISSION.md)  
**Topics / Tags:** `reactive-network` · `reactive-omni` · `defi` · `cross-chain` · `base-sepolia` · `unichain` · `solidity` · `foundry` · `fifo-queue` · `zero-keeper`

---

## 1. The Problem & Solution

### The Problem

When DeFi lending pools (Aave, Morpho, Euler) or yield vaults hit **100% utilization** during market volatility, depositors cannot withdraw until borrowers repay or new LPs deposit:

- **Manual Retry Gas Wars:** Users spam failed transactions racing for small repayments as they trickle in.
- **Centralized Keeper Bots:** Protocols rely on off-chain cron/keeper servers, introducing polling latency, infra cost, and single points of failure.
- **Head-of-Line (HoL) Blocking:** Without partial-fill FIFO accounting, one large exit request stalls dozens of smaller LPs behind it.

### Our Solution: ClearQueue Omni

An autonomous, trustless **FIFO Withdrawal Queue & JIT Backstop Settler** powered natively by **Reactive Omni** (`reactive-lib-omni` on `0x8888...8888`):

1. **Strict FIFO + Partial Fills:** `requestWithdraw()` pays immediately when liquid and the queue is empty; otherwise it enqueues deterministically (`head` → `tail`) and supports partial fills so liquidity is never stranded.
2. **Sub-Second Keeperless Settlement:** `CrossChainQueueSettler` on Reactive Lasna subscribes to `WithdrawQueued`, `Repay`, `Deposit`, `LiquidityAdded`, and `BatchSettled` across Base Sepolia and Unichain Sepolia, dispatching authenticated callbacks in **693–1,877 ms**.
3. **Bounded Gas + Anti-Drift:** Callbacks are capped at `DEFAULT_BATCH = 8` (`MAX_BATCH = 20`, `CALLBACK_GAS_LIMIT = 750,000`), and `BatchSettled` syncs `pendingQueueEstimate` directly from the vault's authoritative remaining queue count.
4. **Base Sepolia 200ms Compliance:** All timestamps and ordering strictly use `block.timestamp` (never `block.number`).

---

## 2. Engineering Architecture & Workflows

### A. Cross-Chain System Architecture

```mermaid
flowchart LR
    U[LP / Borrower] -->|deposit / borrow / repay / requestWithdraw| VA["FifoLiquidityVault.sol<br/>Base Sepolia (84532 · 200ms)"]
    U -->|deposit / borrow / repay / requestWithdraw| VB["FifoLiquidityVault.sol<br/>Unichain Sepolia (1301 · 1s)"]

    VA -->|Events: WithdrawQueued, Repay, Deposit, BatchSettled| SYS["Reactive Omni SYSTEM<br/>0x8888...8888 (Lasna 5318007)"]
    VB -->|Events: WithdrawQueued, Repay, Deposit, BatchSettled| SYS

    SYS -->|"onlySystem: react LogRecord"| RSC["CrossChainQueueSettler.sol<br/>Reactive Lasna ~1s finality"]
    RSC -->|requestCallbackV_1_0| SYS

    SYS -->|deliverCallback| PXA["Omni Callback Proxy<br/>0x476F...3585 (Base Sepolia)"]
    SYS -->|deliverCallback| PXB["Omni Callback Proxy<br/>0x775c...66C1 (Unichain Sepolia)"]

    PXA -->|settleQueue / commitBackstopAndSettle| VA
    PXB -->|settleQueue / commitBackstopAndSettle| VB
```

### B. End-to-End Cross-Chain Sequence Flow

```mermaid
sequenceDiagram
    autonumber
    participant LP as LP / Depositor
    participant Vault as FifoLiquidityVault (Base Sepolia)
    participant Lasna as CrossChainQueueSettler (Lasna 5318007)
    participant Proxy as Omni Callback Proxy (0x476F...3585)

    LP->>Vault: requestWithdraw(10 mUSDC) at 100% utilization
    Vault-->>Vault: Enqueue FIFO entry (head..tail, block.timestamp)
    Vault-->>Lasna: Emit WithdrawQueued(queueId, LP, 10 mUSDC, ts)
    Lasna->>Lasna: react() validates origin vault & increments queue estimate
    Lasna->>Proxy: SYSTEM.requestCallbackV_1_0(commitBackstopAndSettle)
    Proxy->>Vault: deliverCallback(authorizedSettler, 10 mUSDC, batch=8)
    Vault-->>Vault: Verify onlyServiceProvider + authorizedSettler
    Vault->>LP: Unlock JIT backstop & safeTransfer 10 mUSDC (CEI)
    Vault-->>Lasna: Emit QueueSettled + BatchSettled(1, remaining=0)
```

### C. FIFO Queue & Partial-Fill State Machine

```mermaid
stateDiagram-v2
    [*] --> ImmediateExit: Liquid and queue empty
    [*] --> QueuedFIFO: 100% utilization or queue non-empty
    QueuedFIFO --> PartialFill: Partial liquidity arrives
    PartialFill --> Settled: Subsequent repay fills remaining
    QueuedFIFO --> Settled: Full liquidity available
    QueuedFIFO --> ContinuationBatch: Batch cap 8 reached with items left
    ContinuationBatch --> Settled: BatchSettled triggers next callback
    ImmediateExit --> [*]
    Settled --> [*]
```

---

## 3. Live Testnet Deployments & Verified Full-Loop Proof

### Deployed Contract Addresses

| Network | Chain ID | Contract | Address |
| :--- | :---: | :--- | :--- |
| **Base Sepolia** | `84532` | `MockUSDC` | `0x3Eb34351A82864D6fD14E8D7193B7Ef61653ccE8` |
| **Base Sepolia** | `84532` | `FifoLiquidityVault` | `0xC77aB7BBF0ED0797d1B0CF31b5898C2345B50048` |
| **Unichain Sepolia** | `1301` | `MockUSDC` | `0xdc4b8Cb5879Bf3660E84D34cdec14DA23739507c` |
| **Unichain Sepolia** | `1301` | `FifoLiquidityVault` | `0x3AafE9bA53cE04b9629d0675bEe49574afcB22E0` |
| **Reactive Lasna** | `5318007` | `CrossChainQueueSettler` | `0x05F53986e4391159a29FbF6448945d36e6C15721` |

### Verified Full-Loop Transaction Hashes (Base Sepolia ↔ Reactive Lasna)

- **Origin (`WithdrawQueued` at 100% utilization on Base Sepolia):**  
  `0xbfaf66960ae61f72c28055afaac27d573aa533d73d2c2a5519c6edb490c15f99`
- **Destination Callback (`deliverCallback` via Omni Proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585`):**  
  `0x71850dc8d680d929459864c8ec4b7dee3f99baf6512e4eb9527c9dd0ab2f0b1a`

### Measured Live Latency (`benchmarks/latency-report.json` — 11 Consecutive Live Loops)

| Metric | Measured Latency | Sample Callback Tx Hash |
| :--- | :---: | :--- |
| **Min** | **693 ms** | `0xeacdeb5fa8fe87c593bd1d6558c56b1114d0d44443147b6d63170e2b3d1111b6` |
| **p50 (Median)** | **1,379 ms** | `0xcb9537fe667c44f92bca44945472978174159a7e076e03996f784df24312318e` |
| **p95 / Max** | **1,877 ms** | `0x956b5c7b9a154e4536d6b3320a1e55eb8679745298e34977cac0196dd906df00` |

---

## 4. Business Use Cases & Verified Test Suite (`80/80` Passing)

| Test Suite | Tests | Coverage |
| :--- | :---: | :--- |
| `test/BusinessUseCases.t.sol` | **4 / 4** | `UC1` Lending 100% util FIFO + partial fill · `UC2` Treasury/RWA T+0 JIT backstop and timelocked Reactive settler authorization · `UC3` 25-solver multi-batch settlement · `UC4` Base Sepolia 200ms `block.timestamp` safety |
| `test/FifoLiquidityVault.t.sol` | **9 / 9** | Immediate exit, strict FIFO, backstop unlock, borrower/debt enforcement, queue cancellation, settler timelock, 256-run fuzz conservation |
| `test/CrossChainQueueSettler.t.sol` | **4 / 4** | `WithdrawQueued` + `Repay` callbacks, `BatchSettled` queue sync, single-decrement `QueueCancelled` estimate sync, `Unknown origin vault` revert |
| `test/FifoLiquidityVaultRemediatedTest.t.sol` | **33 / 33** | Post-audit borrower authorization, independent borrower debt, queue cancellation, and settler timelock |
| `test/FifoLiquidityVaultBackstopCapTest.t.sol` | **30 / 30** | Dynamic cap calculations, owner configuration, funding boundaries, and queue/unlock integration |

The full suite passes 80/80 tests on the feature branch. The historical
remediation test output is available at:

- [`engineering/FifoLiquidityVaultRemediatedTest.results.log`](engineering/FifoLiquidityVaultRemediatedTest.results.log)
- [`engineering/forge-test-results.log`](engineering/forge-test-results.log)
- [`engineering/test-results-summary.md`](engineering/test-results-summary.md)

---

## 5. Quick Start

### 1. Run Foundry Tests

```bash
# Run the full suite including post-audit remediations
forge test -vvv
```

### 2. Deploy Contracts

Copy `.env.example` to `.env`, set `PRIVATE_KEY`, load env vars (`set -a && source .env && set +a`), and deploy:

```bash
# Base Sepolia (84532)
CALLBACK_PROXY=$BASE_SEPOLIA_CALLBACK_PROXY forge script script/DeployVault.s.sol --rpc-url $BASE_SEPOLIA_RPC_URL --broadcast

# Unichain Sepolia (1301)
CALLBACK_PROXY=$UNICHAIN_SEPOLIA_CALLBACK_PROXY forge script script/DeployVault.s.sol --rpc-url $UNICHAIN_SEPOLIA_RPC_URL --broadcast

# Reactive Lasna (5318007) — after setting BASE_VAULT_ADDRESS & UNICHAIN_VAULT_ADDRESS in .env
forge script script/DeploySettler.s.sol --rpc-url $REACTIVE_LASNA_RPC_URL --with-gas-price 105gwei --broadcast
```

The vaults initially authorize the deployer because the Reactive settler address
is not known until `DeploySettler.s.sol` runs. The callback payload's first
address is injected with the calling Reactive settler's address, so callbacks
will revert until the timelocked authorization is executed. Copy the settler's
printed address into `REACTIVE_SETTLER_ADDRESS`, then propose it on both
destination vaults:

```bash
cast send "$BASE_VAULT_ADDRESS" "setAuthorizedSettler(address)" "$REACTIVE_SETTLER_ADDRESS" \
  --rpc-url "$BASE_SEPOLIA_RPC_URL" --private-key "$PRIVATE_KEY"
cast send "$UNICHAIN_VAULT_ADDRESS" "setAuthorizedSettler(address)" "$REACTIVE_SETTLER_ADDRESS" \
  --rpc-url "$UNICHAIN_SEPOLIA_RPC_URL" --private-key "$PRIVATE_KEY"
```

Wait more than two days, then execute both updates before relying on callbacks:

```bash
cast send "$BASE_VAULT_ADDRESS" "executeAuthorizedSettlerUpdate()" \
  --rpc-url "$BASE_SEPOLIA_RPC_URL" --private-key "$PRIVATE_KEY"
cast send "$UNICHAIN_VAULT_ADDRESS" "executeAuthorizedSettlerUpdate()" \
  --rpc-url "$UNICHAIN_SEPOLIA_RPC_URL" --private-key "$PRIVATE_KEY"
```

### 3. Run Live Latency Benchmark

```bash
cd scripts && npm install && npm run benchmark
```

### 4. Run Telemetry UI

```bash
cd web && npm install && npm run dev
```
