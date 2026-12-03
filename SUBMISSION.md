# DoraHacks Submission — ClearQueue Omni

## Project Details
- **Project Name:** ClearQueue Omni
- **Tagline:** Keeperless cross-chain FIFO withdrawal queue & JIT liquidity settler settling 100%-utilized DeFi vaults in ~1.3s.
- **Track:** Every Second Counts ($2,000 1st / $250 2nd)
- **Demo Video (< 3 min):** `demoVideo/clearqueue-omni-demo.mp4` (`2m 58s`, 1080p)

---

## Key Judging Pillars
1. **Execution:** Live deployed contracts on Base Sepolia (`84532`), Unichain Sepolia (`1301`), and Reactive Lasna (`5318007`) with funded callback reserves and verified full-loop transaction hashes (`693 ms` min, `1,379 ms` p50, `1,877 ms` p95 across 11 live loops).
2. **Integration:** Built natively on `reactive-lib-omni` (`0x8888...8888`, `onlySystem`, `requestCallbackV_1_0`). `CrossChainQueueSettler` is the core settlement engine—not a bolt-on.
3. **Usefulness:** Solves 100% pool utilization lockups for lending markets (Morpho/Aave/Euler), RWA/Treasury T+0 redemptions, and solver float rebalancing without off-chain keeper bots.
4. **Craft:** `13/13` passing Foundry tests (including 256 fuzz runs & 4 business use-case tests), Wagmi/Viem telemetry UI (`Mint`, `Approve`, `Deposit`, `Borrow`, `Queue Withdraw`, `Repay`), architecture/sequence/state diagrams, and `< 3 min` narrated demo video.

---

## Deployed Addresses
- **Base Sepolia `MockUSDC` (`84532`):** `0x3Eb34351A82864D6fD14E8D7193B7Ef61653ccE8`
- **Base Sepolia `FifoLiquidityVault` (`84532`):** `0xC77aB7BBF0ED0797d1B0CF31b5898C2345B50048`
- **Unichain Sepolia `MockUSDC` (`1301`):** `0xdc4b8Cb5879Bf3660E84D34cdec14DA23739507c`
- **Unichain Sepolia `FifoLiquidityVault` (`1301`):** `0x3AafE9bA53cE04b9629d0675bEe49574afcB22E0`
- **Reactive Lasna `CrossChainQueueSettler` (`5318007`):** `0x05F53986e4391159a29FbF6448945d36e6C15721`

## Verified Full-Loop Transaction Hashes
- **Origin (`WithdrawQueued`):** `0xbfaf66960ae61f72c28055afaac27d573aa533d73d2c2a5519c6edb490c15f99`
- **Callback (`deliverCallback`):** `0x71850dc8d680d929459864c8ec4b7dee3f99baf6512e4eb9527c9dd0ab2f0b1a`
- **Benchmark Callbacks:**
  - `0xeacdeb5fa8fe87c593bd1d6558c56b1114d0d44443147b6d63170e2b3d1111b6` (`693 ms`)
  - `0xcb9537fe667c44f92bca44945472978174159a7e076e03996f784df24312318e` (`1,379 ms` p50)
  - `0x956b5c7b9a154e4536d6b3320a1e55eb8679745298e34977cac0196dd906df00` (`1,877 ms` p95)
