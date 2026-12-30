import LeanPoo.Verification.AlgorithmicRefutation
import BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw
import BeyondTransformerEdvm.BidirectionalFederationAndFailoverCadenceLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Post-Harvest Cold-Expert `MADV_DONTNEED` Page-Trim,
Zero-Interference Live Daemon `Tier-1` Verification Admission, Continuous
`Bucket-3` Cadence Health Telemetry, and Multi-Attempt UMA Contention Backoff
Convergence (`dev/proofs/lean/BeyondTransformerEdvm/ColdExpertTrimAndDaemonFederationLaw.lean`).

Covers four mechanized laws (`CHF-1 .. CHF-4`) plus two constructive refutations
via `LeanPoo.Verification.AlgorithmicRefutation.refuteOptimization_disproves`.
Zero `sorry`, zero custom `axiom`.
-/

namespace BeyondTransformerEdvm.ColdExpertTrimAndDaemonFederationLaw

open LeanPoo.Verification
open BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw
open BeyondTransformerEdvm.BidirectionalFederationAndFailoverCadenceLaw

/-! ## `CHF-1`: Post-Harvest Cold-Expert `MADV_DONTNEED` Page-Trim Law -/

/-- Inter-wave clean `mmap` cold-expert `MADV_DONTNEED` page-trim decision:
    - `0` = `no-trim` (non-MoE, active decode wave, invalid caps, or below cadence & soft cap)
    - `1` = `trim-cold-experts-madv-dontneed` (safe inter-wave trim of cold MoE expert pages)
    - `2` = `trim-urgent-all-cold-madv-dontneed` (urgent inter-wave trim under VM pressure or RSS soft cap). -/
def coldExpertTrimAction
    (isMoeReceiver activeDecodeWave : Bool)
    (harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel : Nat) : Nat :=
  if (!isMoeReceiver) || activeDecodeWave ||
     decide (trimCadence = 0) || decide (rssSoftCapMib = 0) then
    0
  else if decide (1 <= vmPressureLevel) || decide (rssSoftCapMib <= rssMib) then
    2
  else if decide (trimCadence <= harvestVerifiesDone) then
    1
  else
    0

/-- `CHF-1a`: Never issue `MADV_DONTNEED` mid-wave during active GPU decode (`action = 0`). -/
theorem cold_trim_never_fires_mid_wave
    (isMoeReceiver : Bool)
    (harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel : Nat) :
    coldExpertTrimAction
      isMoeReceiver true harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel = 0 := by
  simp [coldExpertTrimAction]

/-- `CHF-1b`: Dense (non-MoE) models never fire sparse expert cold-page trim (`action = 0`). -/
theorem cold_trim_never_fires_on_non_moe
    (activeDecodeWave : Bool)
    (harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel : Nat) :
    coldExpertTrimAction
      false activeDecodeWave harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel = 0 := by
  simp [coldExpertTrimAction]

/-- `CHF-1c`: Any idle MoE receiver under kernel VM pressure (`vmPressureLevel >= 1`)
    ALWAYS triggers urgent cold-expert reclamation (`action = 2`). -/
theorem cold_trim_urgent_under_vm_pressure
    (harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel : Nat)
    (hCad : 0 < trimCadence)
    (hCap : 0 < rssSoftCapMib)
    (hPr  : 1 <= vmPressureLevel) :
    coldExpertTrimAction
      true false harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel = 2 := by
  unfold coldExpertTrimAction
  have h1 : decide (trimCadence = 0) = false := decide_eq_false (by omega)
  have h2 : decide (rssSoftCapMib = 0) = false := decide_eq_false (by omega)
  have h3 : decide (1 <= vmPressureLevel) = true := decide_eq_true hPr
  simp [h1, h2, h3]

/-- `CHF-1d`: Any idle MoE receiver at or above `rssSoftCapMib` ALWAYS triggers urgent trim (`action = 2`). -/
theorem cold_trim_urgent_above_soft_cap
    (harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel : Nat)
    (hCad : 0 < trimCadence)
    (hCap : 0 < rssSoftCapMib)
    (hRss : rssSoftCapMib <= rssMib) :
    coldExpertTrimAction
      true false harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel = 2 := by
  unfold coldExpertTrimAction
  have h1 : decide (trimCadence = 0) = false := decide_eq_false (by omega)
  have h2 : decide (rssSoftCapMib = 0) = false := decide_eq_false (by omega)
  have h3 : decide (rssSoftCapMib <= rssMib) = true := decide_eq_true hRss
  simp [h1, h2, h3]

/-- `CHF-1e`: Completing `trimCadence` harvest verifications on an idle MoE receiver
    always triggers reclamation (`action >= 1`). -/
theorem cold_trim_fires_at_harvest_cadence
    (harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel : Nat)
    (hCad : 0 < trimCadence)
    (hCap : 0 < rssSoftCapMib)
    (hDone : trimCadence <= harvestVerifiesDone) :
    1 <= coldExpertTrimAction
      true false harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel := by
  unfold coldExpertTrimAction
  have h1 : decide (trimCadence = 0) = false := decide_eq_false (by omega)
  have h2 : decide (rssSoftCapMib = 0) = false := decide_eq_false (by omega)
  have h3 : decide (trimCadence <= harvestVerifiesDone) = true := decide_eq_true hDone
  simp only [Bool.not_true, h1, h2, Bool.or_false, Bool.false_eq_true, ↓reduceIte, h3]
  split <;> omega

/-! ## `CHF-2`: Zero-Interference Live Daemon `Tier-1` Verification Admission Law -/

/-- Governs background `Bucket-1` epistemic harvest admission inside a live HTTP daemon:
    - `0` = `defer` (daemon shutting down)
    - `1` = `admit-tier0-only` (0-GPU Ascent proofs only; NEVER steal a GPU wave from live users)
    - `2` = `admit-tier1-probe` (daemon quiescent, zero VM pressure, zero inflight GPU slots). -/
def daemonTier1VerifyAdmission
    (shuttingDown tier1ProbeEnabled : Bool)
    (vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots : Nat) : Nat :=
  if shuttingDown then
    0
  else if (!tier1ProbeEnabled) ||
          decide (0 < vmPressureLevel) ||
          decide (maxBgActiveReqs < activeReqs) ||
          decide (0 < inflightGpuSlots) then
    1
  else
    2

/-- `CHF-2a`: Shutdown immediately defers all background federation work (`action = 0`). -/
theorem daemon_tier1_defers_on_shutdown
    (tier1ProbeEnabled : Bool)
    (vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots : Nat) :
    daemonTier1VerifyAdmission
      true tier1ProbeEnabled vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots = 0 := by
  simp [daemonTier1VerifyAdmission]

/-- `CHF-2b`: Active foreground requests above `maxBgActiveReqs` strictly prohibit
    background `Tier-1` GPU probes (`action <= 1`). -/
theorem daemon_tier1_zero_interference_under_active_requests
    (shuttingDown tier1ProbeEnabled : Bool)
    (vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots : Nat)
    (hAct : maxBgActiveReqs < activeReqs) :
    daemonTier1VerifyAdmission
      shuttingDown tier1ProbeEnabled vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots <= 1 := by
  unfold daemonTier1VerifyAdmission
  have hT : decide (maxBgActiveReqs < activeReqs) = true := decide_eq_true hAct
  cases shuttingDown <;> simp [hT]

/-- `CHF-2c`: Any in-flight GPU slot strictly prohibits background `Tier-1` probes (`action <= 1`). -/
theorem daemon_tier1_zero_interference_under_inflight_gpu
    (shuttingDown tier1ProbeEnabled : Bool)
    (vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots : Nat)
    (hInf : 0 < inflightGpuSlots) :
    daemonTier1VerifyAdmission
      shuttingDown tier1ProbeEnabled vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots <= 1 := by
  unfold daemonTier1VerifyAdmission
  have hT : decide (0 < inflightGpuSlots) = true := decide_eq_true hInf
  cases shuttingDown <;> simp [hT]

/-- `CHF-2d`: Any kernel VM pressure (`vmPressureLevel > 0`) prohibits background `Tier-1` probes (`action <= 1`). -/
theorem daemon_tier1_zero_interference_under_vm_pressure
    (shuttingDown tier1ProbeEnabled : Bool)
    (vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots : Nat)
    (hPr : 0 < vmPressureLevel) :
    daemonTier1VerifyAdmission
      shuttingDown tier1ProbeEnabled vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots <= 1 := by
  unfold daemonTier1VerifyAdmission
  have hT : decide (0 < vmPressureLevel) = true := decide_eq_true hPr
  cases shuttingDown <;> simp [hT]

/-- `CHF-2e`: Quiescent healthy daemon with `tier1ProbeEnabled = true` admits online `Tier-1` probing (`action = 2`). -/
theorem daemon_tier1_admits_when_quiescent_and_clean
    (activeReqs maxBgActiveReqs : Nat)
    (hLe : activeReqs <= maxBgActiveReqs) :
    daemonTier1VerifyAdmission false true 0 activeReqs maxBgActiveReqs 0 = 2 := by
  unfold daemonTier1VerifyAdmission
  have hNotGt : ¬ (maxBgActiveReqs < activeReqs) := by omega
  have hF : decide (maxBgActiveReqs < activeReqs) = false := decide_eq_false hNotGt
  simp [hF]

/-! ## `CHF-3`: Continuous `Bucket-3` Cadence Health Telemetry Invariant -/

/-- Pure runtime health predicate for periodic `Bucket-3` cut-set telemetry exposed on `/metrics`:
    returns `true` iff cadence parameters are valid and both current and peak observed tails
    remain bounded by `cutInterval < tailLimit`. -/
def bucket3CadenceTelemetryHealthy
    (cutInterval tailLimit tokensSinceCut maxTailObserved : Nat) : Bool :=
  decide (0 < cutInterval) &&
  decide (cutInterval < tailLimit) &&
  decide (tailLimit <= TAIL_REPLAY_CEIL) &&
  decide (tokensSinceCut <= cutInterval) &&
  decide (maxTailObserved <= cutInterval)

/-- `CHF-3a`: Healthy telemetry guarantees strict failover tail boundedness (`< tailLimit`). -/
theorem bucket3_cadence_healthy_implies_strict_tail_bound
    (cutInterval tailLimit tokensSinceCut maxTailObserved : Nat)
    (hOk : bucket3CadenceTelemetryHealthy cutInterval tailLimit tokensSinceCut maxTailObserved = true) :
    tokensSinceCut < tailLimit ∧ maxTailObserved < tailLimit := by
  unfold bucket3CadenceTelemetryHealthy at hOk
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hOk
  omega

/-- `CHF-3b`: Any token tail exceeding `cutInterval` immediately flips health to `false`. -/
theorem bucket3_cadence_unhealthy_on_tail_breach
    (cutInterval tailLimit tokensSinceCut maxTailObserved : Nat)
    (hBreach : cutInterval < tokensSinceCut) :
    bucket3CadenceTelemetryHealthy cutInterval tailLimit tokensSinceCut maxTailObserved = false := by
  unfold bucket3CadenceTelemetryHealthy
  have hF : decide (tokensSinceCut <= cutInterval) = false := decide_eq_false (by omega)
  simp [hF]

/-- `CHF-3c`: Invalid cadence (`cutInterval >= tailLimit`) fails closed (`false`). -/
theorem bucket3_cadence_unhealthy_on_invalid_interval
    (cutInterval tailLimit tokensSinceCut maxTailObserved : Nat)
    (hBad : tailLimit <= cutInterval) :
    bucket3CadenceTelemetryHealthy cutInterval tailLimit tokensSinceCut maxTailObserved = false := by
  unfold bucket3CadenceTelemetryHealthy
  have hF : decide (cutInterval < tailLimit) = false := decide_eq_false (by omega)
  simp [hF]

/-! ## `CHF-4`: Multi-Attempt UMA Contention Backoff Cumulative Budget & Convergence Law -/

def backoffStepMs (attempt baseMs capMs : Nat) : Nat :=
  let sh := min attempt 16
  min capMs (baseMs * (2 ^ sh))

def backoffSumAux : Nat -> Nat -> Nat -> Nat
  | 0, _, _ => 0
  | n + 1, baseMs, capMs =>
      backoffSumAux n baseMs capMs + backoffStepMs n baseMs capMs

/-- Exact cumulative zero-CPU backoff wait budget across `maxAttempts - 1` retries
    (matching `BFL-3` `bucket3TakeoverLeaseRetryAction` for `attempt = 0 .. maxAttempts - 2`).
    Returns `0` fail-closed on invalid bounds (`maxAttempts <= 1 ∨ maxAttempts > 16 ∨ ...`). -/
def contentionBackoffTotalBudgetMs
    (maxAttempts baseMs capMs : Nat) : Nat :=
  if decide (maxAttempts <= 1) || decide (16 < maxAttempts) ||
     decide (baseMs = 0) || decide (capMs < baseMs) ||
     decide (LEASE_BACKOFF_CAP_LIMIT_MS < capMs) then
    0
  else
    backoffSumAux (maxAttempts - 1) baseMs capMs

theorem backoff_step_le_cap (i baseMs capMs : Nat) :
    backoffStepMs i baseMs capMs <= capMs := by
  unfold backoffStepMs
  exact Nat.min_le_left _ _

theorem backoff_step_ge_base (i baseMs capMs : Nat) (hLe : baseMs <= capMs) :
    baseMs <= backoffStepMs i baseMs capMs := by
  unfold backoffStepMs
  apply Nat.le_min.mpr
  refine ⟨hLe, ?_⟩
  have hPow : 1 <= 2 ^ min i 16 := Nat.one_le_two_pow
  calc baseMs = baseMs * 1 := (Nat.mul_one baseMs).symm
    _ <= baseMs * (2 ^ min i 16) := Nat.mul_le_mul_left baseMs hPow

theorem backoff_sum_upper (n baseMs capMs : Nat) :
    backoffSumAux n baseMs capMs <= n * capMs := by
  induction n with
  | zero => simp [backoffSumAux]
  | succ k ih =>
      unfold backoffSumAux
      have hStep := backoff_step_le_cap k baseMs capMs
      have hMul : (k + 1) * capMs = k * capMs + capMs := Nat.succ_mul k capMs
      omega

theorem backoff_sum_lower (n baseMs capMs : Nat) (hLe : baseMs <= capMs) :
    n * baseMs <= backoffSumAux n baseMs capMs := by
  induction n with
  | zero => simp [backoffSumAux]
  | succ k ih =>
      unfold backoffSumAux
      have hStep := backoff_step_ge_base k baseMs capMs hLe
      have hMul : (k + 1) * baseMs = k * baseMs + baseMs := Nat.succ_mul k baseMs
      omega

/-- `CHF-4a`: Total standby backoff wait is strictly bounded above by `(maxAttempts - 1) * capMs`. -/
theorem contention_backoff_budget_bounded_above
    (maxAttempts baseMs capMs : Nat) :
    contentionBackoffTotalBudgetMs maxAttempts baseMs capMs <= (maxAttempts - 1) * capMs := by
  unfold contentionBackoffTotalBudgetMs
  split
  · omega
  · exact backoff_sum_upper (maxAttempts - 1) baseMs capMs

/-- `CHF-4b`: Under valid retry bounds (`2 <= maxAttempts <= 16`), any transient lease
    release delay `<= (maxAttempts - 1) * baseMs` is strictly covered by the cumulative
    backoff budget without ever bypassing `HostUmaCrossProcessGuard.`. -/
theorem contention_backoff_covers_linear_release_window
    (maxAttempts baseMs capMs releaseDelayMs : Nat)
    (hMinA : 2 <= maxAttempts)
    (hMaxA : maxAttempts <= 16)
    (hBase : 0 < baseMs)
    (hCap  : baseMs <= capMs)
    (hLim  : capMs <= LEASE_BACKOFF_CAP_LIMIT_MS)
    (hDel  : releaseDelayMs <= (maxAttempts - 1) * baseMs) :
    releaseDelayMs <= contentionBackoffTotalBudgetMs maxAttempts baseMs capMs := by
  unfold contentionBackoffTotalBudgetMs
  have h1 : decide (maxAttempts <= 1) = false := decide_eq_false (by omega)
  have h2 : decide (16 < maxAttempts) = false := decide_eq_false (by omega)
  have h3 : decide (baseMs = 0) = false := decide_eq_false (by omega)
  have h4 : decide (capMs < baseMs) = false := decide_eq_false (by omega)
  have h5 : decide (LEASE_BACKOFF_CAP_LIMIT_MS < capMs) = false := decide_eq_false (by omega)
  simp only [h1, h2, h3, h4, h5, Bool.or_self, Bool.false_eq_true, ↓reduceIte]
  have hLo := backoff_sum_lower (maxAttempts - 1) baseMs capMs hCap
  omega

/-! ## Constructive Adversarial Refutations (`refuteOptimization_disproves`) -/

/-- Refutation 1: A naive cold-expert trim policy that ignores `vmPressureLevel >= 1`
    whenever `harvestVerifiesDone < trimCadence` violates `CHF-1c` on live MoE pressure. -/
structure ColdTrimWitnessInput where
  harvestDone : Nat
  trimCadence : Nat
  rssMib      : Nat
  softCapMib  : Nat
  vmPressure  : Nat
  deriving DecidableEq, Repr

def safeColdTrimPolicy (x : ColdTrimWitnessInput) : Nat :=
  coldExpertTrimAction true false x.harvestDone x.trimCadence x.rssMib x.softCapMib x.vmPressure

def pressureBlindColdTrimPolicy (x : ColdTrimWitnessInput) : Nat :=
  if decide (x.trimCadence <= x.harvestDone) then 1 else 0

private def witnessPressureTrim : ColdTrimWitnessInput :=
  { harvestDone := 1, trimCadence := 4, rssMib := 3200, softCapMib := 4096, vmPressure := 1 }

theorem pressure_blind_cold_trim_refuted :
    ¬ (∀ x : ColdTrimWitnessInput,
        decide (pressureBlindColdTrimPolicy x = safeColdTrimPolicy x) = true) :=
  refuteOptimization_disproves
    [witnessPressureTrim]
    safeColdTrimPolicy
    pressureBlindColdTrimPolicy
    (fun _ safe cand => decide (cand = safe))
    witnessPressureTrim
    (by decide)

/-- Refutation 2: An eager daemon harvester that dispatches background `Tier-1` GPU
    verification while foreground user requests are active (`activeReqs = 2`) violates
    `CHF-2b` zero-interference serving safety. -/
structure DaemonTier1WitnessInput where
  vmPressure   : Nat
  activeReqs   : Nat
  maxBgActive  : Nat
  inflightGpu  : Nat
  deriving DecidableEq, Repr

def safeDaemonTier1Policy (x : DaemonTier1WitnessInput) : Nat :=
  daemonTier1VerifyAdmission false true x.vmPressure x.activeReqs x.maxBgActive x.inflightGpu

def eagerInterferingDaemonTier1Policy (_x : DaemonTier1WitnessInput) : Nat := 2

private def witnessActiveUserServing : DaemonTier1WitnessInput :=
  { vmPressure := 0, activeReqs := 2, maxBgActive := 0, inflightGpu := 1 }

theorem interfering_daemon_tier1_probe_refuted :
    ¬ (∀ x : DaemonTier1WitnessInput,
        decide (eagerInterferingDaemonTier1Policy x <= safeDaemonTier1Policy x) = true) :=
  refuteOptimization_disproves
    [witnessActiveUserServing]
    safeDaemonTier1Policy
    eagerInterferingDaemonTier1Policy
    (fun _ safe cand => decide (cand <= safe))
    witnessActiveUserServing
    (by decide)

end BeyondTransformerEdvm.ColdExpertTrimAndDaemonFederationLaw
