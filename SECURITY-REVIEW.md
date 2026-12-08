# ClearQueue Omni Security Review

## Scope and limitations

This focused review validates the claims in the email about `FifoLiquidityVault`
and the related callback/deployment wiring. It is not a full security audit.
The email's claims were checked against the repository; the sender's identity
and any audit report they offered were not independently verified.

## Findings from the original review

| Finding | Severity | Assessment against the original source | Status |
|---|---|---|---|
| H-01: Uncollateralized borrowing | 🟠 HIGH | Real: `borrow` was permissionless and only aggregate debt was tracked. Owner-configured borrower limits reduce exposure but do not eliminate default risk for an authorized borrower. | Fixed in `90af55d` |
| M-01: No per-user debt tracking | 🟡 MEDIUM | Real; same underlying borrower-accounting issue as H-01. | Fixed in `90af55d` |
| M-02: No queue emergency exit | 🟡 MEDIUM | Real; users had no cancellation path for queued withdrawals. | Fixed in `90af55d` |
| M-03: No settler timelock | 🟡 MEDIUM | Real privileged governance risk; the owner could change the settler immediately. | Fixed in `90af55d` |
| H-02: `backstopReserve` manipulation | 🟠 HIGH (claimed) | Not demonstrated with the configured exact-transfer `MockUSDC`: funding raises the vault balance and reserve equally, leaving `availableLiquidity()` unchanged. Fee-on-transfer or rebasing assets need separate compatibility analysis. | No demonstrated exploit path for configured token |
| Self-discovered: duplicate cancellation event | 🟡 MEDIUM | The vault emitted two cancellation events that could make the Reactive settler decrement its estimate twice. This was identified during remediation, not in the sender's report. | Fixed in `55bd7a3` |

The sender's email address was `qwplove0605@agent.qq.com`. The address and
claimed AegisVale affiliation have not been independently verified.

## Validation notes

- `repay` does not erase debt without payment: it caps repayment against the
  aggregate debt and transfers the capped amount from the caller.
- No exploit was attempted; the email states that none was attempted.
- The feature-branch cap implementation was tested with Foundry: 80/80 tests
  passed across five suites. `forge build` also succeeded. The build reports
  lint warnings in existing code; no new compiler errors were reported.

## Remediation status

- Borrowing now has owner-configured per-borrower limits and debt tracking;
  borrowing is blocked while withdrawals are queued (`90af55d`).
- Users can cancel queued withdrawals; cancellation restores the remaining
  deposit share (`90af55d`).
- Authorized-settler changes use a two-day timelock and can be cancelled before
  execution (`90af55d`).
- The feature branch adds an optional funding-time backstop cap, defaulting to
  50% of `totalDeposits`. Setting `backstopCapBps` to zero disables the cap.
  Withdrawals can reduce `totalDeposits` below an already-funded reserve, so
  this is not a continuously enforced invariant.

## Follow-up validation

| Finding | Assessment | Status |
|---|---|---|
| Queue cancellation double-counting | Originally, a cancellation emitted both `WithdrawCancelled` and `QueueCancelled`; the settler subscribed to both and could decrement its estimate twice for one cancellation, potentially delaying automatic settlement. | Fixed in `55bd7a3`; the vault emits and the settler processes only `QueueCancelled`. |

The regression tests verify that cancelling one of two queued withdrawals
decrements the settler estimate once, and that the vault emits only the
canonical cancellation event. The current feature branch passed 80/80 Foundry
tests across five suites, including 30 backstop-cap tests and 33 remediated
security tests.

The repository lists deployment addresses and historical broadcasts from
December 3, 2026.

## Remaining integration risk

`DeployVault.run` passes the deployer as the vault's `callbackSender` and
therefore as its initial `authorizedSettler`
(`script/DeployVault.s.sol:18`, `src/FifoLiquidityVault.sol:104-108`). The
settler encodes `address(0)` as the first callback argument
(`src/CrossChainQueueSettler.sol:96-97, 133-134`), while the Reactive callback
interface documents that the first address argument is populated with the
calling contract address (`lib/reactive-lib-omni/src/interfaces/IReactive.sol:33-34`).
If the provider injects the `CrossChainQueueSettler` address as documented, it
will not equal the deployed vault's `authorizedSettler` (the deployer), and the
callback authorization checks will revert
(`src/FifoLiquidityVault.sol:335-350`). The repository does not include an
end-to-end provider-delivery test, so verify this behavior and configure both
addresses consistently before relying on live callback settlement. This is an
integration/liveness risk, not evidence that an untrusted caller can bypass the
vault's callback authorization.

The Foundry tests and build were run for the current feature branch. This does
not verify deployed testnet addresses or end-to-end callback delivery.
