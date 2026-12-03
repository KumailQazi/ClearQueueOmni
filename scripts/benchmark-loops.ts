import 'dotenv/config';
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createPublicClient,
  createWalletClient,
  http,
  parseAbi,
  parseUnits,
} from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { baseSepolia } from 'viem/chains';

const VAULT_ABI = parseAbi([
  'function deposit(uint256 amount) external',
  'function borrow(uint256 amount) external',
  'function repay(uint256 amount) external',
  'function requestWithdraw(uint256 amount) external returns (uint256)',
  'function availableLiquidity() external view returns (uint256)',
  'event QueueSettled(uint256 indexed queueId, address indexed user, uint256 paidAmount, uint256 remainingAmount, uint256 timestamp)',
]);

const ERC20_ABI = parseAbi([
  'function approve(address spender, uint256 amount) external returns (bool)',
]);

interface LoopSample {
  loop: number;
  queueTxHash: string;
  repayTxHash: string;
  settleTxHash: string;
  originTimestampMs: number;
  settledTimestampMs: number;
  latencyMs: number;
}

function percentile(sorted: number[], p: number): number {
  if (sorted.length === 0) return 0;
  const idx = Math.ceil((p / 100) * sorted.length) - 1;
  return sorted[Math.max(0, Math.min(idx, sorted.length - 1))];
}

async function main() {
  const pk = process.env.PRIVATE_KEY as `0x${string}` | undefined;
  const vaultAddress = process.env.BASE_VAULT_ADDRESS as `0x${string}` | undefined;
  const usdcAddress = process.env.BASE_USDC_ADDRESS as `0x${string}` | undefined;
  const rpcUrl = process.env.BASE_SEPOLIA_RPC_URL || 'https://sepolia.base.org';
  const loops = Number(process.env.BENCHMARK_LOOPS || 20);

  if (!pk || !vaultAddress || !usdcAddress) {
    throw new Error('Set PRIVATE_KEY, BASE_VAULT_ADDRESS, and BASE_USDC_ADDRESS in .env');
  }

  const account = privateKeyToAccount(pk);
  const publicClient = createPublicClient({ chain: baseSepolia, transport: http(rpcUrl) });
  const walletClient = createWalletClient({ account, chain: baseSepolia, transport: http(rpcUrl) });
  const unit = parseUnits('10', 6);

  // Ensure approval once
  const approveHash = await walletClient.writeContract({
    address: usdcAddress,
    abi: ERC20_ABI,
    functionName: 'approve',
    args: [vaultAddress, parseUnits('1000000', 6)],
  });
  await publicClient.waitForTransactionReceipt({ hash: approveHash });

  // Drain any residual active liquidity so utilization starts at 100%
  const residual = await publicClient.readContract({
    address: vaultAddress,
    abi: VAULT_ABI,
    functionName: 'availableLiquidity',
  });
  if (residual > 0n) {
    const drainHash = await walletClient.writeContract({
      address: vaultAddress,
      abi: VAULT_ABI,
      functionName: 'borrow',
      args: [residual],
    });
    await publicClient.waitForTransactionReceipt({ hash: drainHash });
  }

  const samples: LoopSample[] = [];

  for (let i = 1; i <= loops; i++) {
    // 1. Ensure 100% utilization before queuing
    const curAvail = await publicClient.readContract({
      address: vaultAddress,
      abi: VAULT_ABI,
      functionName: 'availableLiquidity',
    });
    if (curAvail > 0n) {
      const drainTx = await walletClient.writeContract({
        address: vaultAddress,
        abi: VAULT_ABI,
        functionName: 'borrow',
        args: [curAvail],
      });
      await publicClient.waitForTransactionReceipt({ hash: drainTx });
    }

    const depHash = await walletClient.writeContract({
      address: vaultAddress,
      abi: VAULT_ABI,
      functionName: 'deposit',
      args: [unit],
    });
    await publicClient.waitForTransactionReceipt({ hash: depHash });

    const availAfterDep = await publicClient.readContract({
      address: vaultAddress,
      abi: VAULT_ABI,
      functionName: 'availableLiquidity',
    });
    let borHash: string = depHash;
    if (availAfterDep > 0n) {
      borHash = await walletClient.writeContract({
        address: vaultAddress,
        abi: VAULT_ABI,
        functionName: 'borrow',
        args: [availAfterDep],
      });
      await publicClient.waitForTransactionReceipt({ hash: borHash as `0x${string}` });
    }

    // 2. Queue withdrawal (emits WithdrawQueued -> triggers Reactive Lasna JIT/FIFO callback)
    const startBlock = await publicClient.getBlockNumber();
    const queueHash = await walletClient.writeContract({
      address: vaultAddress,
      abi: VAULT_ABI,
      functionName: 'requestWithdraw',
      args: [unit],
    });
    await publicClient.waitForTransactionReceipt({ hash: queueHash });
    const originTimestampMs = Date.now();

    // 3. Poll for QueueSettled callback on Base Sepolia (200ms blocks)
    let settleTxHash = '';
    let settledTimestampMs = 0;
    const deadlineMs = Date.now() + 30_000;

    while (Date.now() < deadlineMs) {
      const logs = await publicClient.getContractEvents({
        address: vaultAddress,
        abi: VAULT_ABI,
        eventName: 'QueueSettled',
        fromBlock: startBlock,
      });
      if (logs.length > 0) {
        settledTimestampMs = Date.now();
        settleTxHash = logs[logs.length - 1].transactionHash;
        break;
      }
      await new Promise((r) => setTimeout(r, 250));
    }

    if (!settleTxHash) {
      throw new Error(`Loop ${i} timed out waiting for Reactive QueueSettled callback`);
    }

    const latencyMs = settledTimestampMs - originTimestampMs;
    samples.push({
      loop: i,
      queueTxHash: queueHash,
      repayTxHash: borHash,
      settleTxHash,
      originTimestampMs,
      settledTimestampMs,
      latencyMs,
    });
    console.log(`Loop ${i}/${loops}: ${latencyMs} ms | settleTx=${settleTxHash}`);
  }

  const sorted = samples.map((s) => s.latencyMs).sort((a, b) => a - b);
  const report = {
    network: 'Base Sepolia (84532) <-> Reactive Lasna (5318007)',
    loops: samples.length,
    minMs: sorted[0] ?? 0,
    p50Ms: percentile(sorted, 50),
    p95Ms: percentile(sorted, 95),
    maxMs: sorted[sorted.length - 1] ?? 0,
    samples,
  };

  const outDir = resolve(dirname(fileURLToPath(import.meta.url)), '../benchmarks');
  mkdirSync(outDir, { recursive: true });
  writeFileSync(resolve(outDir, 'latency-report.json'), JSON.stringify(report, null, 2));
  console.log('Saved benchmarks/latency-report.json:', {
    minMs: report.minMs,
    p50Ms: report.p50Ms,
    p95Ms: report.p95Ms,
    maxMs: report.maxMs,
  });
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
