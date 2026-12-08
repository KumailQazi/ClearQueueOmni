# ClearQueue Omni Security Review

## Scope and limitations

This focused review validates the claims in the email about `FifoLiquidityVault`
and the related callback/deployment wiring. It is not a full security audit.
The email's claims were checked against the repository; the sender's identity
and any audit report they offered were not independently verified.

## Findings

| # | Severity | File | Lines | Finding | Confidence |
|---|----------|------|-------|---------|------------|
| 1 | 🟠 HIGH | `src/FifoLiquidityVault.sol` | 98-110 | `borrow` is permissionless and transfers available liquidity without collateral, borrower authorization, or borrower-specific debt accounting. A borrower can take available assets and fail to repay; repayments reduce only the aggregate `totalBorrowed`. This also confirms M-01, which is the same root cause rather than a separate exploit. | 9/10 |
| 2 | 🟡 MEDIUM | `src/FifoLiquidityVault.sol` | 145-190 | Queued withdrawals have no timeout, cancellation, or emergency-exit path. A request can remain pending indefinitely if liquidity is not restored or settlement callbacks do not arrive. The absence is confirmed; the impact depends on liquidity and callback availability. | 10/10 |
| 3 | ⚪ LOW | `src/FifoLiquidityVault.sol` | 72-74 | The owner can change `authorizedSettler` immediately, without a timelock. This is a privileged governance/trust risk, not an unprivileged access-control bypass. | 10/10 |

## Claims not confirmed

- **H-02 (`fundBackstop` can force withdrawals into the queue):** Not supported
  for the configured standard `MockUSDC`. `fundBackstop` increments the reserve
  and transfers the same amount into the vault, so the balance and reserve rise
  together and `availableLiquidity()` is unchanged. The caller can lock their
  own contribution. This conclusion assumes a non-fee, non-rebasing asset.
- **Callback payload mismatch:** `CrossChainQueueSettler` encodes
  `address(0)` in the callback payload, while the vault is deployed with the
  deployer as `authorizedSettler`. If the callback provider forwards the
  payload verbatim, settlement would fail its authorization check. The
  repository does not establish how the provider handles this argument, and
  tests do not exercise provider delivery, so this remains an integration risk
  to verify rather than a confirmed finding.

## Validation notes

- `repay` does not erase debt without payment: it caps repayment against the
  aggregate debt and transfers the capped amount from the caller.
- The test suite does not establish that `borrow` is access-controlled, nor
  does it exercise actual callback-provider delivery.
- Focused Foundry tests were not run because `forge` was unavailable in the
  review environment.
- No exploit was attempted; the email states that none was attempted.

## Remediation status

- Borrowing is now owner-authorized with a per-borrower debt limit and
  borrower-specific debt tracking. Borrowing is blocked while a FIFO queue has
  pending entries.
- Users can cancel an outstanding withdrawal; cancellation restores the
  remaining deposit share and updates the Reactive settler's queue estimate.
- Authorized-settler changes now use a two-day proposal/acceptance timelock
  and can be cancelled by the owner before execution.
