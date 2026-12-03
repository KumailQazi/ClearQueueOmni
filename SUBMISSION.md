# DoraHacks Submission — ClearQueue Omni

## Form Fields ("Create a new Build")
- **Name of your Build:** `ClearQueue Omni`
- **Brief description of this Build:** `Keeperless cross-chain FIFO withdrawal queue & JIT liquidity settler on Reactive Omni (693–1,877 ms).`
- **Track:** `Every Second Counts`
- **Tags:** `Reactive Network`, `DeFi`, `Cross-chain`, `Base`, `Unichain`, `Solidity`, `Automation`
- **+ GitHub Repo:** `https://github.com/KumailQazi/ClearQueueOmni`
- **+ Video:** `https://youtu.be/QAiHCplob9I`

---

## GitHub Repo "About" Settings (`https://github.com/KumailQazi/ClearQueueOmni`)
- **Description:** `Keeperless cross-chain FIFO withdrawal queue & JIT liquidity settler on Reactive Omni (693–1,877 ms).`
- **Website:** `https://youtu.be/QAiHCplob9I`
- **Topics:** `reactive-network`, `reactive-omni`, `defi`, `cross-chain`, `base-sepolia`, `unichain`, `solidity`, `foundry`

---

## Markdown Description (Copy ONLY lines below into DoraHacks "Describe your Build" — do NOT include the ```markdown fence)

```markdown
## The Problem
When DeFi lending pools (Aave, Morpho, Euler) or yield vaults hit **100% utilization** during market volatility, depositors cannot withdraw until borrowers repay or new LPs deposit. Today's protocols force users into **manual retry gas wars** or rely on **centralized off-chain keeper bots** (polling lag, infra cost, single points of failure), while large exit requests cause **Head-of-Line (HoL) blocking** for smaller LPs.

## How It Works
**ClearQueue Omni** is an autonomous, keeperless **FIFO Withdrawal Queue & Just-In-Time (JIT) Liquidity Settler** built natively on **Reactive Omni** (`reactive-lib-omni`, `0x8888...8888`, ~1s CometBFT finality):
1. **Queue on 100% Utilization:** `FifoLiquidityVault.sol` on **Base Sepolia (`84532`, 200ms blocks)** and **Unichain Sepolia (`1301`, 1s blocks)** pays immediately when liquid and the queue is empty; otherwise it enqueues withdrawals in strict FIFO order (`head` -> `tail`) using `block.timestamp`.
2. **Sub-Second Event-Driven Settlement:** `CrossChainQueueSettler.sol` on **Reactive Lasna (`5318007`)** subscribes to `WithdrawQueued`, `Repay`, `Deposit`, `LiquidityAdded`, and `BatchSettled` across both chains. The instant liquidity frees up or a queued exit triggers the JIT backstop, Reactive dispatches an authenticated callback (`SYSTEM.requestCallbackV_1_0`) via the Omni Callback Proxy.
3. **Partial Fills & Bounded Gas:** `_settle()` supports partial fills on `head` (zero HoL blocking), caps execution at `DEFAULT_BATCH = 8` (`MAX_BATCH = 20`, `750k` gas limit), and emits a single `BatchSettled` summary event to prevent callback storms and queue drift.

## Key Features
- **Zero Keepers, Zero Polling:** 100% event-driven cross-chain settlement in **693 ms – 1,877 ms**.
- **Strict FIFO + Partial Fills:** Fair first-come-first-served exits without stranding partial repayments.
- **200ms Base Sepolia Compliant:** Exclusively uses `block.timestamp` (zero `block.number` timers).
- **Verified Business Use Cases (`13/13` Foundry Tests):** Lending 100% utilization FIFO, Cross-Chain Treasury/RWA T+0 JIT backstop, 25-solver multi-batch rebalancing, and 200ms timestamp ordering.
- **Live Telemetry UI:** Vite + React + Wagmi + Viem dashboard with `Mint`, `Approve`, `Deposit`, `Borrow`, `Queue Withdraw`, and `Repay`.

## Tech Stack
- **Smart Contracts:** Solidity `0.8.29`, Foundry, `reactive-lib-omni`, OpenZeppelin Contracts (`ReentrancyGuard`, `SafeERC20`, `Ownable`)
- **Latency Harness:** TypeScript, `viem`, `tsx` (`scripts/benchmark-loops.ts`)
- **Frontend:** React, TypeScript, Tailwind CSS v4, `wagmi`, `viem`

## Hackathon Requirements (Live Deployments, Tx Hashes & Latency)
- **Demo Video (< 3 min):** https://youtu.be/QAiHCplob9I
- **GitHub Repository:** https://github.com/KumailQazi/ClearQueueOmni

### Deployed Contract Addresses
- **Base Sepolia `MockUSDC` (`84532`):** `0x3Eb34351A82864D6fD14E8D7193B7Ef61653ccE8`
- **Base Sepolia `FifoLiquidityVault` (`84532`):** `0xC77aB7BBF0ED0797d1B0CF31b5898C2345B50048`
- **Unichain Sepolia `MockUSDC` (`1301`):** `0xdc4b8Cb5879Bf3660E84D34cdec14DA23739507c`
- **Unichain Sepolia `FifoLiquidityVault` (`1301`):** `0x3AafE9bA53cE04b9629d0675bEe49574afcB22E0`
- **Reactive Lasna `CrossChainQueueSettler` (`5318007`):** `0x05F53986e4391159a29FbF6448945d36e6C15721`

### Verified Full-Loop Transaction Hashes (Base Sepolia <-> Reactive Lasna)
- **Origin (`WithdrawQueued` at 100% utilization):** `0xbfaf66960ae61f72c28055afaac27d573aa533d73d2c2a5519c6edb490c15f99`
- **Destination Callback (`deliverCallback` via Omni Proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585`):** `0x71850dc8d680d929459864c8ec4b7dee3f99baf6512e4eb9527c9dd0ab2f0b1a`

### Measured Live Latency (`11` Consecutive Loops, Base Sepolia <-> Reactive Lasna)
- **Min:** `693 ms` (`0xeacdeb5fa8fe87c593bd1d6558c56b1114d0d44443147b6d63170e2b3d1111b6`)
- **p50 (Median):** `1,379 ms` (`0xcb9537fe667c44f92bca44945472978174159a7e076e03996f784df24312318e`)
- **p95 / Max:** `1,877 ms` (`0x956b5c7b9a154e4536d6b3320a1e55eb8679745298e34977cac0196dd906df00`)
```
