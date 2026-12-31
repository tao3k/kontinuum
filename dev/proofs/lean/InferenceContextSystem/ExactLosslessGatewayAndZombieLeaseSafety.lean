/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Exact-Lossless Gateway Forwarding & Zombie-PID UMA Lease Reclamation:
    1. Exact-Lossless RPC Stream Flag Wire Round-Trip & Legacy Compatibility
       (`full-rt-rpc-client.ss` / `full-rt-rpc.ss` word 12 bit 0).
    2. Exact-Lossless Stability Firewall (`turn-stability-stepper.ss`):
       - Suppresses `bt-fold?` and all structural-skeleton heuristic closes (`c-close?`,
         any `c-stalls`) under `exact-lossless = true`, preventing premature mid-thought
         truncation on enumerated lists, structured Org tables, and `:PROPERTIES:` drawers.
       - Preserves catastrophic unrecoverable collapse escape (`c-hstop?`) and legacy
         default-mode semantics, while bounded budgets remain enforced by `ect-stream-guard`.
    3. Zombie-Aware Cross-Process UMA Lease Reclamation (`host-uma-process-lease.ss`):
       - Treats macOS/Linux zombie (`STAT=Z`/`X`) foreign PIDs as dead even when
         POSIX `kill(pid, 0)` succeeds, guaranteeing stale primary lease reaping
         while preserving live foreign primary mutual exclusion.
-/

namespace ExactLosslessGatewayAndZombieLeaseSafety

def streamFlagExactLossless : Nat := 1

def encodeStreamFlags (exactLossless : Bool) : Nat :=
  if exactLossless then streamFlagExactLossless else 0

def streamFlagsExactLossless (flags : Nat) : Bool :=
  (flags % 2) == 1

theorem exactLosslessFlagRoundTrip (exactLossless : Bool) :
    streamFlagsExactLossless (encodeStreamFlags exactLossless) = exactLossless := by
  cases exactLossless <;> rfl

theorem exactLosslessLegacyZeroCompatible :
    encodeStreamFlags false = 0 ∧ streamFlagsExactLossless 0 = false := by
  exact ⟨rfl, rfl⟩

def stabilityThinkForceCloseAdmissible
    (inThink exactLossless btFold btBndOk cClose cHstop : Bool)
    (cStalls : Nat)
    (hasCloseTok : Bool) : Bool :=
  inThink && hasCloseTok &&
    (if exactLossless then
      cHstop
     else
      btFold || (btBndOk && (cClose || decide (cStalls ≥ 3))) || decide (cStalls ≥ 5))

theorem exactLosslessBlocksAllHeuristicThinkForceClose
    (inThink btFold btBndOk cClose hasCloseTok : Bool)
    (cStalls : Nat) :
    stabilityThinkForceCloseAdmissible inThink true btFold btBndOk cClose false cStalls hasCloseTok = false := by
  unfold stabilityThinkForceCloseAdmissible
  simp

theorem exactLosslessPreservesCatastrophicHardStop
    (btFold btBndOk cClose : Bool)
    (cStalls : Nat) :
    stabilityThinkForceCloseAdmissible true true btFold btBndOk cClose true cStalls true = true := by
  unfold stabilityThinkForceCloseAdmissible
  simp

theorem defaultModeMatchesLegacyClosePredicate
    (inThink btFold btBndOk cClose cHstop hasCloseTok : Bool)
    (cStalls : Nat) :
    stabilityThinkForceCloseAdmissible inThink false btFold btBndOk cClose cHstop cStalls hasCloseTok =
      (inThink && hasCloseTok &&
        (btFold || (btBndOk && (cClose || decide (cStalls ≥ 3))) || decide (cStalls ≥ 5))) := by
  rfl

def pidAliveWithZombieCheck
    (pid selfPid : Nat)
    (killZeroOk isZombie : Bool) : Bool :=
  if pid ≤ 1 then false
  else if pid == selfPid then true
  else killZeroOk && !isZombie

theorem zombieForeignPidIsDead
    (pid selfPid : Nat)
    (killZeroOk : Bool)
    (hForeign : pid ≠ selfPid) :
    pidAliveWithZombieCheck pid selfPid killZeroOk true = false := by
  unfold pidAliveWithZombieCheck
  have hNeq : (pid == selfPid) = false := beq_false_of_ne hForeign
  by_cases hLe : pid ≤ 1
  · simp [hLe]
  · simp [hLe, hNeq]

theorem liveForeignPidRetained
    (pid selfPid : Nat)
    (hGt1 : pid > 1)
    (hForeign : pid ≠ selfPid) :
    pidAliveWithZombieCheck pid selfPid true false = true := by
  unfold pidAliveWithZombieCheck
  have hNotLe : ¬ (pid ≤ 1) := Nat.not_le.mpr hGt1
  have hNeq : (pid == selfPid) = false := beq_false_of_ne hForeign
  simp [hNotLe, hNeq]

def activePrimariesAfterReap (holderPid selfPid : Nat) (killZeroOk isZombie : Bool) : Nat :=
  if pidAliveWithZombieCheck holderPid selfPid killZeroOk isZombie then 1 else 0

theorem reapingZombiePrimaryRestoresAdmissionLiveness
    (holderPid selfPid : Nat)
    (hForeign : holderPid ≠ selfPid) :
    activePrimariesAfterReap holderPid selfPid true true = 0 := by
  unfold activePrimariesAfterReap
  rw [zombieForeignPidIsDead holderPid selfPid true hForeign]
  rfl

theorem livePrimaryPreservesSinglePrimaryExclusion
    (holderPid selfPid : Nat)
    (hGt1 : holderPid > 1)
    (hForeign : holderPid ≠ selfPid) :
    activePrimariesAfterReap holderPid selfPid true false = 1 := by
  unfold activePrimariesAfterReap
  rw [liveForeignPidRetained holderPid selfPid hGt1 hForeign]
  rfl

/-- Circular SWA ring anti-aliasing guard for quiescent post-turn thought excision:
    when `swaSlack > 0`, rewinding `liveLen -> base` by `rollbackLen = liveLen - base`
    is admissible iff `rollbackLen < swaSlack`. Rewinding by `>= swaSlack` would read
    future-overwritten SWA ring slots and corrupt subsequent `mode-0-prefix` turns. -/
def quiescentExcisionSwaSafe (swaSlack rollbackLen : Nat) : Bool :=
  (swaSlack == 0) || (rollbackLen < swaSlack)

theorem quiescentExcisionRejectsSwaRingAliasing
    (swaSlack rollbackLen : Nat)
    (hPos : swaSlack > 0)
    (hAlias : rollbackLen ≥ swaSlack) :
    quiescentExcisionSwaSafe swaSlack rollbackLen = false := by
  unfold quiescentExcisionSwaSafe
  have hNe : (swaSlack == 0) = false := beq_false_of_ne (Nat.ne_of_gt hPos)
  have hNotLt : ¬ (rollbackLen < swaSlack) := Nat.not_lt.mpr hAlias
  simp [hNe, hNotLt]

theorem quiescentExcisionAdmitsStrictSubSlackRollback
    (swaSlack rollbackLen : Nat)
    (hSub : rollbackLen < swaSlack) :
    quiescentExcisionSwaSafe swaSlack rollbackLen = true := by
  unfold quiescentExcisionSwaSafe
  simp [hSub]

end ExactLosslessGatewayAndZombieLeaseSafety
