# ClearQueue Omni Security Review

## Scope and limitations

This focused review validates the claims in the email about `FifoLiquidityVault`
and the related callback/deployment wiring. It is not a full security audit.
The email's claims were checked against the repository; the sender's identity
and any audit report they offered were not independently verified.

## Findings from the original review

| # | Severity | File | Lines | Finding | Confidence |
|---|----------|------|-------|---------|------------|
| 1 | 🟠 HIGH | `src/FifoLiquidityVault.sol` | 98-110 | At the time of the original review, `borrow` was permissionless and had no borrower-specific debt accounting. A borrower could take available assets and fail to repay; repayments reduced only aggregate `totalBorrowed`. M-01 describes the same root cause. | 9/10 |
| 2 | 🟡 MEDIUM | `src/FifoLiquidityVault.sol` | 145-190 | At the time of the original review, queued withdrawals had no timeout, cancellation, or emergency-exit path. The impact depended on liquidity and callback availability. | 10/10 |
| 3 | ⚪ LOW | `src/FifoLiquidityVault.sol` | 72-74 | At the time of the original review, the owner could change `authorizedSettler` immediately, without a timelock. This was a privileged governance/trust risk, not an unprivileged bypass. | 10/10 |

## Claims not confirmed

- **H-02 (`fundBackstop` can force withdrawals into the queue):** Not supported
  for the configured standard `MockUSDC`. `fundBackstop` increments the reserve
  and transfers the same amount into the vault, so the balance and reserve rise
  together and `availableLiquidity()` is unchanged. The caller can lock their
  own contribution. This conclusion assumes a non-fee, non-rebasing asset.
- **H-02 (`fundBackstop` has no upper bound/access control):** Not a demonstrated
  vulnerability for the configured exact-transfer `MockUSDC`. A successful
  funding call transfers the requested amount into the vault while increasing
  `backstopReserve` by that same amount, leaving `availableLiquidity()`
  unchanged. The caller locks their own contribution. Fee-on-transfer or
  rebasing assets could violate this accounting assumption, but the repository's
  configured token does not have those behaviors; an arbitrary reserve cap or
  access restriction is not justified by this report alone.

## Validation notes

- `repay` does not erase debt without payment: it caps repayment against the
  aggregate debt and transfers the capped amount from the caller.
- No exploit was attempted; the email states that none was attempted.
- Focused Foundry tests were not run because `forge` was unavailable in the
  original review environment.

## Remediation status

- Borrowing is now owner-authorized with a per-borrower debt limit and
  borrower-specific debt tracking. Borrowing is blocked while a FIFO queue has
  pending entries.
- Users can cancel an outstanding withdrawal; cancellation restores the
  remaining deposit share.
- Authorized-settler changes now use a two-day proposal/acceptance timelock
  and can be cancelled by the owner before execution.

## Follow-up validation

| # | Severity | File | Lines | Finding | Confidence |
|---|----------|------|-------|---------|------------|
| 4 | 🟡 MEDIUM | `src/FifoLiquidityVault.sol`, `src/CrossChainQueueSettler.sol` | 271-305; 61-70, 108-113 | Originally, a cancellation emitted both `WithdrawCancelled` and `QueueCancelled`; the settler subscribed to both and could decrement its estimate twice for one cancellation, potentially delaying automatic settlement. This source-level automation/liveness issue is now fixed: cancellation emits only the canonical `QueueCancelled` event, which the settler handles once. | 10/10 |

The regression tests verify that cancelling one of two queued withdrawals
decrements the settler estimate once, and that the vault emits only the
canonical cancellation event. On December 8, 2026, Foundry reported 50/50
tests passing across four suites; the focused remediated suite reported 33/33.

The repository lists deployment addresses and historical broadcasts from
December 3, 2026.

## Remaining integration risk

`DeployVault.run` passes the deployer as the vault's `callbackSender` and
therefore as its initial `authorizedSettler`
(`script/DeployVault.s.sol:18`, `src/FifoLiquidityVault.sol:96-104`). The
settler encodes `address(0)` as the first callback argument
(`src/CrossChainQueueSettler.sol:131-139`), while the Reactive callback
interface documents that the first address argument is populated with the
calling contract address (`lib/reactive-lib-omni/src/interfaces/IReactive.sol:33-34`).
If the provider injects the `CrossChainQueueSettler` address as documented, it
will not equal the deployed vault's `authorizedSettler` (the deployer), and the
callback authorization checks will revert
(`src/FifoLiquidityVault.sol:305-322`). The repository does not include an
end-to-end provider-delivery test, so verify this behavior and configure both
addresses consistently before relying on live callback settlement. This is an
integration/liveness risk, not evidence that an untrusted caller can bypass the
vault's callback authorization.

The reported 50/50 Foundry test result is recorded in repository test artifacts;
it was not independently rerun for this follow-up because `forge` is unavailable
in the review environment.
