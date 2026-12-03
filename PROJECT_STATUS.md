# ClearQueue Omni — Project Status, Gaps & Remaining Plan

**Snapshot Date:** December 3, 2026 | **Buildathon Deadline:** December 5, 2026

---

## 1. Implemented & Verified
- **Bridge-Free Scope Pivot:** `src/FifoLiquidityVault.sol` (`deposit`, `borrow`, `repay`, `requestWithdraw`, `settleQueue`, `commitBackstopAndSettle`) and `src/CrossChainQueueSettler.sol` (`AbstractReactive` + `react()` + `Callback`), paying from local liquidity + pre-funded `backstopReserve` with zero third-party bridge dependency.
- **Base Sepolia 200ms Rule:** Exclusively uses `block.timestamp` (no `block.number` timers/timeouts).
- **Tests (11/11 Passing):** `forge test -vvv` passed across `test/FifoLiquidityVault.t.sol` (6 tests, 256 fuzz runs), `test/CrossChainQueueSettler.t.sol` (1 test), and `test/BusinessUseCases.t.sol` (4 tests).
- **Deploy & Benchmark Scripts:** `script/DeployVault.s.sol`, `script/DeploySettler.s.sol`, and `scripts/benchmark-loops.ts` (20-loop `viem` latency harness).
- **Frontend & Local Node:** Vite + Wagmi + Viem UI in `web/` (`tsc -b && vite build` passed, dev server at `http://127.0.0.1:5173/`), plus local Anvil node (`127.0.0.1:8545`, Chain ID `31337`) with local contracts deployed.
- **Submission & Demo Kit:** `README.md`, `demo/VIDEO_SCRIPT.md`, `demo/narration.txt`, `demo/narration.m4a`, `demo/run-demo.sh`, `demo/SUBMISSION_CHECKLIST.md`, and `demo/AUDIO_PRODUCTION_GUIDE.md`.

---

## 2. Not Yet Implemented / Pending
1. **Live Testnet Deployments:** Base Sepolia (`84532`), Unichain Sepolia (`1301`), and Reactive Lasna (`5318007`) addresses in `README.md` are still `TBD`.
2. **Destination Callback Proxy Gas Funding:** Fund callback gas reserves on Base Sepolia / Unichain Sepolia in addition to `0.1 lREACT` on Lasna.
3. **20-Loop Live Testnet Latency Run:** `benchmarks/latency-report.json` (`p50`/`p95` ms + `Origin -> Lasna -> Callback` tx hashes) has not been generated against live testnets yet.
4. **Live UI `.env` & Latency Display:** `web/.env` (`VITE_BASE_VAULT_ADDRESS`) is not set yet, and the UI does not yet render `benchmarks/latency-report.json`.
5. **Final `< 3 min` Recorded `.mp4` Video & Public GitHub Push:** Screen recording + audio compositing and `git push` to a public GitHub repo are pending.

---

## 3. Missing Dependencies / Environment Blockers
- **`.env` + Testnet Faucet Funds:** No `.env` file exists yet; requires a funded `PRIVATE_KEY` with **Base Sepolia ETH**, **Unichain Sepolia ETH**, and **Reactive Lasna `lREACT`**.
- **`scripts/node_modules`:** `npm install` has not been run inside `scripts/` yet (required for `npm run benchmark`).
- **`ffmpeg`:** Not installed on this macOS host (only needed for CLI video/audio merging; QuickTime or OBS can record screen + `demo/narration.m4a`).
- **`maya3` (Maya2 Native GPU TTS):** Requires Linux + NVIDIA CUDA 12.8 GPU (not available on macOS; `demo/narration.m4a` was generated via macOS `say` instead).
- **Chrome Remote Debugging (`DevToolsActivePort`):** Not enabled in Chrome, so automated browser verification was skipped.

---

## 4. Remaining Execution Plan (Before Dec 5)
1. **Install benchmark deps & configure `.env`:**
   ```bash
   cd scripts && npm install && cd ..
   cp .env.example .env  # Add your funded PRIVATE_KEY
   ```
2. **Deploy to Base Sepolia, Unichain Sepolia & Reactive Lasna:** Run the commands in `README.md`, then update `.env` with the 5 deployed addresses.
3. **Run 20-Loop Benchmark:** Run `npm run benchmark` in `scripts/` -> copy `p50`/`p95` metrics and 3–5 full-loop tx hashes into `README.md`.
4. **Record & Submit:** Record `< 3 min` video (`./demo/run-demo.sh` + `http://127.0.0.1:5173/` + explorer tx hashes + `demo/narration.m4a`), push repo publicly to GitHub, and submit on DoraHacks using `demo/SUBMISSION_CHECKLIST.md`.
