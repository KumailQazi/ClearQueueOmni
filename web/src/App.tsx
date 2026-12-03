import { useState } from 'react';
import { useAccount, useConnect, useDisconnect, useReadContract, useWriteContract } from 'wagmi';
import { injected } from 'wagmi/connectors';
import { formatUnits, parseAbi, parseUnits } from 'viem';
import { Activity, AlertTriangle, ArrowRightLeft, Clock, Layers, ShieldCheck, Zap } from 'lucide-react';

const VAULT_ABI = parseAbi([
  'function totalDeposits() view returns (uint256)',
  'function totalBorrowed() view returns (uint256)',
  'function totalQueued() view returns (uint256)',
  'function backstopReserve() view returns (uint256)',
  'function availableLiquidity() view returns (uint256)',
  'function pendingQueueCount() view returns (uint256)',
  'function deposit(uint256 amount)',
  'function borrow(uint256 amount)',
  'function repay(uint256 amount)',
  'function requestWithdraw(uint256 amount) returns (uint256)',
]);

const USDC_ABI = parseAbi([
  'function faucet(uint256 amount)',
  'function approve(address spender, uint256 amount) returns (bool)',
  'function allowance(address owner, address spender) view returns (uint256)',
]);

const ZERO_ADDR = '0x0000000000000000000000000000000000000000';
const DEFAULT_VAULT = (import.meta.env.VITE_BASE_VAULT_ADDRESS || ZERO_ADDR) as `0x${string}`;
const DEFAULT_USDC = (import.meta.env.VITE_BASE_USDC_ADDRESS || ZERO_ADDR) as `0x${string}`;
const SUPPORTED_CHAINS = new Set([84532, 1301]);

export default function App() {
  const { address, isConnected, chain } = useAccount();
  const { connect } = useConnect();
  const { disconnect } = useDisconnect();
  const { writeContractAsync } = useWriteContract();
  const [amountInput, setAmountInput] = useState('100');
  const [statusMsg, setStatusMsg] = useState('');

  const isVaultConfigured = DEFAULT_VAULT !== ZERO_ADDR && DEFAULT_USDC !== ZERO_ADDR;
  const isSupportedChain = chain ? SUPPORTED_CHAINS.has(chain.id) : false;
  const canTransact = isConnected && isVaultConfigured && isSupportedChain;

  const { data: deposits } = useReadContract({
    address: DEFAULT_VAULT,
    abi: VAULT_ABI,
    functionName: 'totalDeposits',
    query: { enabled: isVaultConfigured, refetchInterval: 2000 },
  });
  const { data: borrowed } = useReadContract({
    address: DEFAULT_VAULT,
    abi: VAULT_ABI,
    functionName: 'totalBorrowed',
    query: { enabled: isVaultConfigured, refetchInterval: 2000 },
  });
  const { data: queued } = useReadContract({
    address: DEFAULT_VAULT,
    abi: VAULT_ABI,
    functionName: 'totalQueued',
    query: { enabled: isVaultConfigured, refetchInterval: 2000 },
  });
  const { data: queueCount } = useReadContract({
    address: DEFAULT_VAULT,
    abi: VAULT_ABI,
    functionName: 'pendingQueueCount',
    query: { enabled: isVaultConfigured, refetchInterval: 2000 },
  });
  const { data: avail } = useReadContract({
    address: DEFAULT_VAULT,
    abi: VAULT_ABI,
    functionName: 'availableLiquidity',
    query: { enabled: isVaultConfigured, refetchInterval: 2000 },
  });
  const { data: allowance } = useReadContract({
    address: DEFAULT_USDC,
    abi: USDC_ABI,
    functionName: 'allowance',
    args: address ? [address, DEFAULT_VAULT] : undefined,
    query: { enabled: isVaultConfigured && Boolean(address), refetchInterval: 2000 },
  });

  const fmt = (v?: bigint) => (v !== undefined ? Number(formatUnits(v, 6)).toLocaleString() : '0');

  async function runTokenAction(fn: 'faucet' | 'approve') {
    if (!canTransact) return;
    try {
      setStatusMsg(`Submitting ${fn}...`);
      const parsed = parseUnits(amountInput || '0', 6);
      const hash = await writeContractAsync({
        address: DEFAULT_USDC,
        abi: USDC_ABI,
        functionName: fn,
        args: fn === 'faucet' ? [parsed] : [DEFAULT_VAULT, parsed],
      });
      setStatusMsg(`${fn} sent: ${hash}`);
    } catch (err: unknown) {
      setStatusMsg(err instanceof Error ? err.message : 'Transaction failed');
    }
  }

  async function runAction(fn: 'deposit' | 'borrow' | 'repay' | 'requestWithdraw') {
    if (!canTransact) return;
    try {
      const parsed = parseUnits(amountInput || '0', 6);
      if ((fn === 'deposit' || fn === 'repay') && (allowance ?? 0n) < parsed) {
        setStatusMsg('Insufficient mUSDC allowance — click "Approve Vault" first.');
        return;
      }
      setStatusMsg(`Submitting ${fn}...`);
      const hash = await writeContractAsync({
        address: DEFAULT_VAULT,
        abi: VAULT_ABI,
        functionName: fn,
        args: [parsed],
      });
      setStatusMsg(`${fn} sent: ${hash}`);
    } catch (err: unknown) {
      setStatusMsg(err instanceof Error ? err.message : 'Transaction failed');
    }
  }

  return (
    <div className="min-h-screen bg-slate-950 text-slate-100 p-6 md:p-10 max-w-6xl mx-auto">
      <header className="flex flex-col md:flex-row md:items-center md:justify-between gap-4 border-b border-slate-800 pb-6 mb-6">
        <div>
          <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-emerald-500/10 border border-emerald-500/30 text-emerald-400 text-xs font-medium mb-2">
            <Zap className="w-3.5 h-3.5" /> Reactive Omni Buildathon — Every Second Counts
          </div>
          <h1 className="text-3xl font-bold tracking-tight">ClearQueue Omni</h1>
          <p className="text-slate-400 text-sm mt-1">
            Cross-Chain FIFO Withdrawal Queue &amp; JIT Liquidity Settler (Base Sepolia 200ms ↔ Unichain Sepolia 1s ↔ Reactive Lasna)
          </p>
        </div>
        <div>
          {isConnected ? (
            <button
              onClick={() => disconnect()}
              className="px-4 py-2 rounded-lg bg-slate-800 hover:bg-slate-700 text-sm font-medium border border-slate-700"
            >
              {address?.slice(0, 6)}...{address?.slice(-4)} ({chain?.name ?? 'Unsupported'})
            </button>
          ) : (
            <button
              onClick={() => connect({ connector: injected() })}
              className="px-4 py-2 rounded-lg bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-semibold text-sm"
            >
              Connect Wallet
            </button>
          )}
        </div>
      </header>

      {(!isVaultConfigured || (isConnected && !isSupportedChain)) && (
        <div className="mb-6 flex items-center gap-3 rounded-xl bg-amber-500/10 border border-amber-500/30 px-4 py-3 text-sm text-amber-300">
          <AlertTriangle className="w-4 h-4 shrink-0" />
          <span>
            {!isVaultConfigured
              ? 'Set VITE_BASE_VAULT_ADDRESS and VITE_BASE_USDC_ADDRESS in web/.env to enable live transactions.'
              : 'Switch wallet network to Base Sepolia (84532) or Unichain Sepolia (1301).'}
          </span>
        </div>
      )}

      <section className="grid grid-cols-2 md:grid-cols-5 gap-4 mb-8">
        <MetricCard icon={<Layers className="w-4 h-4 text-sky-400" />} label="Total Deposits" value={`$${fmt(deposits)}`} />
        <MetricCard icon={<ArrowRightLeft className="w-4 h-4 text-amber-400" />} label="Total Borrowed" value={`$${fmt(borrowed)}`} />
        <MetricCard icon={<ShieldCheck className="w-4 h-4 text-emerald-400" />} label="Available Liquidity" value={`$${fmt(avail)}`} />
        <MetricCard icon={<Clock className="w-4 h-4 text-rose-400" />} label="Queued Withdrawals" value={`$${fmt(queued)}`} />
        <MetricCard icon={<Activity className="w-4 h-4 text-violet-400" />} label="FIFO Queue Depth" value={String(queueCount ?? 0n)} />
      </section>

      <section className="grid md:grid-cols-2 gap-6 mb-8">
        <div className="rounded-xl bg-slate-900 border border-slate-800 p-6">
          <h2 className="text-lg font-semibold mb-4">Vault &amp; FIFO Queue Actions (mUSDC)</h2>
          <label className="block text-xs text-slate-400 mb-1">Amount (mUSDC)</label>
          <input
            type="number"
            value={amountInput}
            onChange={(e) => setAmountInput(e.target.value)}
            className="w-full rounded-lg bg-slate-950 border border-slate-800 px-3 py-2 text-sm mb-3 focus:outline-none focus:border-emerald-500"
          />
          <div className="grid grid-cols-2 gap-3 mb-3">
            <button
              disabled={!canTransact}
              onClick={() => runTokenAction('faucet')}
              className="py-2 rounded-lg bg-slate-800 hover:bg-slate-700 disabled:opacity-40 text-sm font-medium border border-slate-700"
            >
              Mint Test mUSDC
            </button>
            <button
              disabled={!canTransact}
              onClick={() => runTokenAction('approve')}
              className="py-2 rounded-lg bg-slate-800 hover:bg-slate-700 disabled:opacity-40 text-sm font-medium border border-slate-700"
            >
              Approve Vault
            </button>
          </div>
          <div className="grid grid-cols-2 gap-3">
            <button disabled={!canTransact} onClick={() => runAction('deposit')} className="py-2 rounded-lg bg-sky-600 hover:bg-sky-500 disabled:opacity-40 text-sm font-medium">
              Deposit
            </button>
            <button disabled={!canTransact} onClick={() => runAction('borrow')} className="py-2 rounded-lg bg-amber-600 hover:bg-amber-500 disabled:opacity-40 text-sm font-medium">
              Borrow (Raise Util)
            </button>
            <button disabled={!canTransact} onClick={() => runAction('requestWithdraw')} className="py-2 rounded-lg bg-rose-600 hover:bg-rose-500 disabled:opacity-40 text-sm font-medium">
              Queue Withdraw
            </button>
            <button disabled={!canTransact} onClick={() => runAction('repay')} className="py-2 rounded-lg bg-emerald-600 hover:bg-emerald-500 disabled:opacity-40 text-sm font-medium">
              Repay (Trigger Settler)
            </button>
          </div>
          {statusMsg && <p className="mt-4 text-xs text-slate-300 break-all bg-slate-950 p-3 rounded border border-slate-800">{statusMsg}</p>}
        </div>

        <div className="rounded-xl bg-slate-900 border border-slate-800 p-6">
          <h2 className="text-lg font-semibold mb-3">Reactive Omni Loop Telemetry</h2>
          <ul className="space-y-2 text-sm text-slate-300">
            <li><span className="text-slate-400">Origin / Destination:</span> Base Sepolia (200ms) &amp; Unichain Sepolia (1s)</li>
            <li><span className="text-slate-400">Reactive Network:</span> Lasna Testnet (5318007, ~1s finality)</li>
            <li><span className="text-slate-400">Anti-HoL Protection:</span> Partial-fill FIFO head advancement + 8-item default batch (750k gas cap)</li>
            <li><span className="text-slate-400">Benchmark Harness:</span> Run <code className="text-emerald-400">npm run benchmark</code> in <code className="text-emerald-400">scripts/</code> for 20-loop p50/p95 proof.</li>
          </ul>
        </div>
      </section>
    </div>
  );
}

function MetricCard({ icon, label, value }: { icon: React.ReactNode; label: string; value: string }) {
  return (
    <div className="rounded-xl bg-slate-900 border border-slate-800 p-4">
      <div className="flex items-center gap-2 text-xs text-slate-400 mb-1">
        {icon}
        <span>{label}</span>
      </div>
      <div className="text-xl font-bold">{value}</div>
    </div>
  );
}
