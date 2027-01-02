import LeanPoo.Verification.AlgorithmicRefutation
import BeyondTransformerEdvm.ColdExpertTrimAndDaemonFederationLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Async Single-Writer Strided Cold-Expert Trim (`AFG-1`, `AFG-2`),
Unified Multi-GB Delimited-Gateway Pre-GPU Short-Circuit Cascade (`AFG-3`), and
Canonical Single-Step 32-Bit FNV-64 DAG Digest Parity (`AFG-4`)
(`dev/proofs/lean/BeyondTransformerEdvm/AsyncColdTrimAndGatewayFederationLaw.lean`).

Covers four mechanized laws (`AFG-1 .. AFG-4`) plus two constructive refutations
via `LeanPoo.Verification.AlgorithmicRefutation.refuteOptimization_disproves`.
Zero `sorry`, zero custom `axiom`.
-/

namespace BeyondTransformerEdvm.AsyncColdTrimAndGatewayFederationLaw

open LeanPoo.Verification
open BeyondTransformerEdvm.ColdExpertTrimAndDaemonFederationLaw

/-! ## `AFG-1`: Async Single-Writer Cold-Expert Trim Dispatch Mode -/

/-- Decides execution mode for inter-wave cold-expert `MADV_DONTNEED` reclamation:
    - `0` = `no-trim` (base action 0 or invalid)
    - `1` = `sync-normal-trim` (calm pressure, no async prefetch actor attached)
    - `2` = `sync-urgent-trim` (VM pressure `>= 1`, RSS `>= soft_cap`, or base action `2`;
            NEVER deferred to an asynchronous queue)
    - `3` = `async-actor-strided-trim` (calm pressure + single-writer prefetch actor attached;
            `0 ms` critical-path blocking). -/
def coldExpertTrimDispatchMode
    (baseAction : Nat) (hasAsyncActor : Bool)
    (vmPressureLevel rssMib rssSoftCapMib : Nat) : Nat :=
  if decide (baseAction = 0) || decide (2 < baseAction) then
    0
  else if decide (baseAction = 2) ||
          decide (1 <= vmPressureLevel) ||
          (decide (0 < rssSoftCapMib) && decide (rssSoftCapMib <= rssMib)) then
    2
  else if hasAsyncActor then
    3
  else
    1

/-- `AFG-1a`: Never dispatch trim when base `CHF-1` action is `0`. -/
theorem async_trim_never_overrides_no_trim
    (hasAsyncActor : Bool) (vmPressureLevel rssMib rssSoftCapMib : Nat) :
    coldExpertTrimDispatchMode 0 hasAsyncActor vmPressureLevel rssMib rssSoftCapMib = 0 := by
  simp [coldExpertTrimDispatchMode]

/-- `AFG-1b`: Urgent `CHF-1` action (`2`) is NEVER deferred asynchronously (`mode = 2`). -/
theorem async_trim_never_defers_urgent
    (hasAsyncActor : Bool) (vmPressureLevel rssMib rssSoftCapMib : Nat) :
    coldExpertTrimDispatchMode 2 hasAsyncActor vmPressureLevel rssMib rssSoftCapMib = 2 := by
  simp [coldExpertTrimDispatchMode]

/-- `AFG-1c`: Kernel VM pressure (`>= 1`) ALWAYS escalates active trims to synchronous urgent (`mode = 2`). -/
theorem async_trim_escalates_on_vm_pressure
    (baseAction : Nat) (hasAsyncActor : Bool) (vmPressureLevel rssMib rssSoftCapMib : Nat)
    (hActLo : 1 <= baseAction) (hActHi : baseAction <= 2)
    (hPr : 1 <= vmPressureLevel) :
    coldExpertTrimDispatchMode baseAction hasAsyncActor vmPressureLevel rssMib rssSoftCapMib = 2 := by
  unfold coldExpertTrimDispatchMode
  have h1 : decide (baseAction = 0) = false := decide_eq_false (by omega)
  have h2 : decide (2 < baseAction) = false := decide_eq_false (by omega)
  have h3 : decide (1 <= vmPressureLevel) = true := decide_eq_true hPr
  simp [h1, h2, h3]

/-- `AFG-1d`: Crossing `rssSoftCapMib` ALWAYS escalates active trims to synchronous urgent (`mode = 2`). -/
theorem async_trim_escalates_on_soft_cap
    (baseAction : Nat) (hasAsyncActor : Bool) (vmPressureLevel rssMib rssSoftCapMib : Nat)
    (hActLo : 1 <= baseAction) (hActHi : baseAction <= 2)
    (hCap : 0 < rssSoftCapMib) (hRss : rssSoftCapMib <= rssMib) :
    coldExpertTrimDispatchMode baseAction hasAsyncActor vmPressureLevel rssMib rssSoftCapMib = 2 := by
  unfold coldExpertTrimDispatchMode
  have h1 : decide (baseAction = 0) = false := decide_eq_false (by omega)
  have h2 : decide (2 < baseAction) = false := decide_eq_false (by omega)
  have h3 : decide (0 < rssSoftCapMib) = true := decide_eq_true hCap
  have h4 : decide (rssSoftCapMib <= rssMib) = true := decide_eq_true hRss
  simp [h1, h2, h3, h4]

/-- `AFG-1e`: Calm pressure with an attached single-writer prefetch actor dispatches async (`mode = 3`). -/
theorem async_trim_zero_blocking_when_calm
    (rssMib rssSoftCapMib : Nat) (hRss : rssMib < rssSoftCapMib) :
    coldExpertTrimDispatchMode 1 true 0 rssMib rssSoftCapMib = 3 := by
  unfold coldExpertTrimDispatchMode
  have h1 : decide (rssSoftCapMib <= rssMib) = false := decide_eq_false (by omega)
  simp [h1]

/-! ## `AFG-2`: Rotating Cold-Span Stride Window Partition & Completeness -/

/-- Number of MoE expert spans evicted on harvest `epochIdx` under stride `strideK ∈ [1..8]`.
    Urgent trims (`isUrgent = true`) or `strideK <= 1` always evict 100% (`totalSpans`). -/
def coldExpertStrideSelectedCount
    (totalSpans strideK epochIdx : Nat) (isUrgent : Bool) : Nat :=
  if totalSpans = 0 then
    0
  else if isUrgent || decide (strideK <= 1) then
    totalSpans
  else
    let k := min strideK 8
    let phase := epochIdx % k
    (totalSpans / k) + (if phase < totalSpans % k then 1 else 0)

/-- `AFG-2a`: Urgent pressure ALWAYS selects 100% of MoE expert spans. -/
theorem stride_urgent_always_full_coverage
    (totalSpans strideK epochIdx : Nat) :
    coldExpertStrideSelectedCount totalSpans strideK epochIdx true = totalSpans := by
  unfold coldExpertStrideSelectedCount
  by_cases h0 : totalSpans = 0 <;> simp [h0]

/-- `AFG-2b`: Selected span count never exceeds `totalSpans`. -/
theorem stride_bounded_by_total
    (totalSpans strideK epochIdx : Nat) (isUrgent : Bool) :
    coldExpertStrideSelectedCount totalSpans strideK epochIdx isUrgent <= totalSpans := by
  unfold coldExpertStrideSelectedCount
  by_cases h0 : totalSpans = 0
  · simp [h0]
  · by_cases hu : isUrgent || decide (strideK <= 1)
    · simp [h0, hu]
    · simp only [h0, ↓reduceIte, hu, Bool.false_eq_true]
      have hkLo : 2 <= min strideK 8 := by
        have hGt1 : ¬ strideK <= 1 := by
          intro hle
          have : (isUrgent || decide (strideK <= 1)) = true := by simp [hle]
          exact hu this
        omega
      have hDivMod := Nat.div_add_mod totalSpans (min strideK 8)
      have hMulLe : 2 * (totalSpans / min strideK 8) <= min strideK 8 * (totalSpans / min strideK 8) :=
        Nat.mul_le_mul_right _ hkLo
      by_cases hlt : epochIdx % min strideK 8 < totalSpans % min strideK 8
      · simp only [hlt, ↓reduceIte]; omega
      · simp only [hlt, ↓reduceIte]; omega

/-- `AFG-2c`: For `2 <= strideK <= totalSpans`, calm strided trim evicts strictly fewer
    spans than whole-tensor flush, preserving overlapping hot-expert residency. -/
theorem stride_strictly_reduces_calm_evictions
    (totalSpans strideK epochIdx : Nat)
    (hK : 2 <= strideK) (hN : strideK <= totalSpans) :
    coldExpertStrideSelectedCount totalSpans strideK epochIdx false < totalSpans := by
  unfold coldExpertStrideSelectedCount
  have h0 : totalSpans ≠ 0 := by omega
  have hLe1 : decide (strideK <= 1) = false := decide_eq_false (by omega)
  simp only [h0, ↓reduceIte, Bool.false_or, hLe1, Bool.false_eq_true]
  have hkLo : 2 <= min strideK 8 := by omega
  have hkLeN : min strideK 8 <= totalSpans := by omega
  have hDivMod := Nat.div_add_mod totalSpans (min strideK 8)
  have hDivPos : 1 <= totalSpans / min strideK 8 := Nat.div_pos hkLeN (by omega)
  have hMulLe : 2 * (totalSpans / min strideK 8) <= min strideK 8 * (totalSpans / min strideK 8) :=
    Nat.mul_le_mul_right _ hkLo
  split <;> omega

/-- Cumulative spans covered across the first `m` phases of a stride cycle. -/
def strideCycleSum (totalSpans strideK : Nat) : Nat → Nat
  | 0 => 0
  | m + 1 => strideCycleSum totalSpans strideK m +
             coldExpertStrideSelectedCount totalSpans strideK m false

private theorem stride_cycle_sum_formula
    (totalSpans k m : Nat)
    (hN : 0 < totalSpans) (hkLo : 2 <= k) (hkHi : k <= 8) (hm : m <= k) :
    strideCycleSum totalSpans k m = m * (totalSpans / k) + min m (totalSpans % k) := by
  induction m with
  | zero => simp [strideCycleSum]
  | succ p ih =>
    have hp : p <= k := by omega
    have hMod : p % k = p := Nat.mod_eq_of_lt (by omega)
    have hStep : coldExpertStrideSelectedCount totalSpans k p false =
        (totalSpans / k) + (if p < totalSpans % k then 1 else 0) := by
      unfold coldExpertStrideSelectedCount
      have h0 : totalSpans ≠ 0 := by omega
      have hLe1 : decide (k <= 1) = false := decide_eq_false (by omega)
      have hMin : min k 8 = k := Nat.min_eq_left hkHi
      simp [h0, hLe1, hMin, hMod]
    rw [strideCycleSum, ih hp, hStep]
    have hMul : (p + 1) * (totalSpans / k) = p * (totalSpans / k) + (totalSpans / k) :=
      Nat.succ_mul p (totalSpans / k)
    split <;> omega

/-- `AFG-2d`: Across one complete cycle of `k ∈ [2..8]` harvests, every MoE expert span
    is trimmed exactly once (zero orphaned cold spans). -/
theorem stride_full_cycle_partition_exact
    (totalSpans k : Nat) (hN : 0 < totalSpans) (hkLo : 2 <= k) (hkHi : k <= 8) :
    strideCycleSum totalSpans k k = totalSpans := by
  rw [stride_cycle_sum_formula totalSpans k k hN hkLo hkHi (Nat.le_refl k)]
  have hModLt : totalSpans % k < k := Nat.mod_lt totalSpans (by omega)
  have hMin : min k (totalSpans % k) = totalSpans % k := Nat.min_eq_right (by omega)
  rw [hMin]
  exact Nat.div_add_mod totalSpans k

/-! ## `AFG-3`: Unified Multi-GB Delimited-Gateway Pre-GPU Short-Circuit Cascade -/

/-- Unified pre-GPU route decision for `/v1/chat/completions` in `delimited-gateway`:
    - `0` = `gpu-worker-dispatch` (isolated multi-GB GPU worker)
    - `1` = `l0-morphism-gateway-short-circuit` (`0` GPU, local or cross-vocab `Bucket-1` lemma)
    - `2` = `ecc-fwht-l0-short-circuit` (existing single-model ECC FWHT L0 cache)
    - `3` = `waterfill-route` (batch waterfill orchestrator)
    - `4` = `tool-loop-route` (agentic tool loop). -/
def delimitedGatewayPreGpuRoute
    (optOut hasTools isWaterfill hasDefeaters detReq noStopBan l0MorphismHit eccL0Hit : Bool) : Nat :=
  if hasTools then
    4
  else if isWaterfill then
    3
  else if optOut || hasDefeaters || (!detReq) || (!noStopBan) then
    0
  else if l0MorphismHit then
    1
  else if eccL0Hit then
    2
  else
    0

/-- `AFG-3a`: Tool requests always enter the tool loop (`route = 4`). -/
theorem gateway_tools_never_short_circuited
    (optOut isWaterfill hasDefeaters detReq noStopBan l0MorphismHit eccL0Hit : Bool) :
    delimitedGatewayPreGpuRoute
      optOut true isWaterfill hasDefeaters detReq noStopBan l0MorphismHit eccL0Hit = 4 := by
  simp [delimitedGatewayPreGpuRoute]

/-- `AFG-3b`: Explicit opt-out (`epistemic_short_circuit: false`) fails closed to GPU worker (`route = 0`). -/
theorem gateway_opt_out_never_short_circuited
    (hasDefeaters detReq noStopBan l0MorphismHit eccL0Hit : Bool) :
    delimitedGatewayPreGpuRoute
      true false false hasDefeaters detReq noStopBan l0MorphismHit eccL0Hit = 0 := by
  simp [delimitedGatewayPreGpuRoute]

/-- `AFG-3c`: Requests carrying epistemic defeaters fail closed to GPU worker (`route = 0`, zero stale bleed). -/
theorem gateway_defeaters_never_short_circuited
    (optOut detReq noStopBan l0MorphismHit eccL0Hit : Bool) :
    delimitedGatewayPreGpuRoute
      optOut false false true detReq noStopBan l0MorphismHit eccL0Hit = 0 := by
  simp [delimitedGatewayPreGpuRoute]

/-- `AFG-3d`: Non-deterministic requests (`temperature > 0`) fail closed to GPU worker (`route = 0`). -/
theorem gateway_nondet_never_short_circuited
    (optOut hasDefeaters noStopBan l0MorphismHit eccL0Hit : Bool) :
    delimitedGatewayPreGpuRoute
      optOut false false hasDefeaters false noStopBan l0MorphismHit eccL0Hit = 0 := by
  simp [delimitedGatewayPreGpuRoute]

/-- `AFG-3e`: Under full determinism and cleanliness, `(http-plane +l0-morphism-gateway)` hits
    precede legacy ECC L0 and GPU worker dispatch (`route = 1`). -/
theorem gateway_l0_morphism_precedes_ecc_and_gpu (eccL0Hit : Bool) :
    delimitedGatewayPreGpuRoute false false false false true true true eccL0Hit = 1 := by
  simp [delimitedGatewayPreGpuRoute]

/-! ## `AFG-4`: Canonical Single-Step 32-Bit FNV-64 DAG Digest Parity & Admission -/

/-- Canonical single-step 32-bit FNV-1a mixer matching `csrc/core/dag_desc.c::dag_fnv64_mix_u32`,
    `compiler/graph-ir/dag-lowerer.ss::scheme-dag-digest-fnv64`, and
    `std/contracts/platform-catalog-port-capability.ss::dag-desc-compute-digest-fields`. -/
def dagFnv64WordStep (h v : Nat) : Nat :=
  ((Nat.xor h (v % 4294967296)) * 1099511628211) % 18446744073709551616

/-- Fail-closed Compute DAG descriptor digest & custody admission predicate. -/
def dagDescDigestMatchAdmitted
    (loweredDigest computedDigest flags knownMask require0ulpBit fastOnlyMask : Nat)
    (req0 : Bool) : Bool :=
  decide (0 < loweredDigest) &&
  decide (loweredDigest = computedDigest) &&
  decide ((flags &&& knownMask) = flags) &&
  ((!req0) || (decide ((flags &&& require0ulpBit) ≠ 0) &&
               decide ((flags &&& fastOnlyMask) = 0)))

/-- `AFG-4a`: Zero digest is never admitted. -/
theorem dag_digest_zero_never_admitted
    (computedDigest flags knownMask require0ulpBit fastOnlyMask : Nat) (req0 : Bool) :
    dagDescDigestMatchAdmitted 0 computedDigest flags knownMask require0ulpBit fastOnlyMask req0 = false := by
  simp [dagDescDigestMatchAdmitted]

/-- `AFG-4b`: Any digest mismatch fails closed (`false`). -/
theorem dag_digest_mismatch_never_admitted
    (loweredDigest computedDigest flags knownMask require0ulpBit fastOnlyMask : Nat) (req0 : Bool)
    (hNe : loweredDigest ≠ computedDigest) :
    dagDescDigestMatchAdmitted
      loweredDigest computedDigest flags knownMask require0ulpBit fastOnlyMask req0 = false := by
  simp [dagDescDigestMatchAdmitted, hNe]

/-- `AFG-4c`: Under `Audit0ULP` (`req0 = true`), any fast-only flag bit fails closed (`false`). -/
theorem dag_audit_forbids_fast_only_flags
    (loweredDigest computedDigest flags knownMask require0ulpBit fastOnlyMask : Nat)
    (hFast : (flags &&& fastOnlyMask) ≠ 0) :
    dagDescDigestMatchAdmitted
      loweredDigest computedDigest flags knownMask require0ulpBit fastOnlyMask true = false := by
  simp [dagDescDigestMatchAdmitted, hFast]

/-- `AFG-4d`: Canonical non-zero digest match with clean `Audit0ULP` flags is admitted (`true`). -/
theorem dag_valid_audit_metal_admitted
    (digest flags knownMask require0ulpBit fastOnlyMask : Nat)
    (hPos : 0 < digest)
    (hKnown : (flags &&& knownMask) = flags)
    (hReq : (flags &&& require0ulpBit) ≠ 0)
    (hNoFast : (flags &&& fastOnlyMask) = 0) :
    dagDescDigestMatchAdmitted
      digest digest flags knownMask require0ulpBit fastOnlyMask true = true := by
  simp [dagDescDigestMatchAdmitted, hPos, hKnown, hReq, hNoFast]

/-! ## Constructive Adversarial Refutations (`refuteOptimization_disproves`) -/

structure AsyncTrimProbeInput where
  baseAction      : Nat
  hasAsyncActor   : Bool
  vmPressureLevel : Nat
  rssMib          : Nat
  rssSoftCapMib   : Nat
  deriving DecidableEq, Repr

/-- Unsafe optimizer that blindly defers active trims onto the async queue ignoring VM pressure. -/
def pressureBlindAsyncTrim (x : AsyncTrimProbeInput) : Nat :=
  if x.baseAction = 0 || 2 < x.baseAction then 0
  else if x.hasAsyncActor then 3
  else x.baseAction

private def witnessPressureAsyncDeferral : AsyncTrimProbeInput :=
  { baseAction := 1, hasAsyncActor := true, vmPressureLevel := 2, rssMib := 3500, rssSoftCapMib := 3072 }

/-- Refutes deferring cold-expert `MADV_DONTNEED` asynchronously when VM pressure `>= 1`. -/
theorem pressure_blind_async_deferral_refuted :
    ¬ (∀ x : AsyncTrimProbeInput,
        decide (pressureBlindAsyncTrim x =
          coldExpertTrimDispatchMode
            x.baseAction x.hasAsyncActor x.vmPressureLevel x.rssMib x.rssSoftCapMib) = true) :=
  refuteOptimization_disproves
    [witnessPressureAsyncDeferral]
    (fun x => coldExpertTrimDispatchMode
      x.baseAction x.hasAsyncActor x.vmPressureLevel x.rssMib x.rssSoftCapMib)
    pressureBlindAsyncTrim
    (fun _ safe cand => decide (cand = safe))
    witnessPressureAsyncDeferral
    (by decide)

structure GatewayShortCircuitProbeInput where
  optOut        : Bool
  hasTools      : Bool
  isWaterfill   : Bool
  hasDefeaters  : Bool
  detReq        : Bool
  noStopBan     : Bool
  l0MorphismHit : Bool
  eccL0Hit      : Bool
  deriving DecidableEq, Repr

/-- Unsafe router that short-circuits on `l0MorphismHit` without checking defeaters or opt-out. -/
def defeaterBlindGatewayRoute (x : GatewayShortCircuitProbeInput) : Nat :=
  if x.hasTools then 4
  else if x.isWaterfill then 3
  else if x.l0MorphismHit then 1
  else 0

private def witnessDefeaterGatewayBleed : GatewayShortCircuitProbeInput :=
  { optOut := false, hasTools := false, isWaterfill := false, hasDefeaters := true,
    detReq := true, noStopBan := true, l0MorphismHit := true, eccL0Hit := false }

/-- Refutes serving an `L0` short-circuit response when a request carries epistemic defeaters. -/
theorem defeater_blind_gateway_short_circuit_refuted :
    ¬ (∀ x : GatewayShortCircuitProbeInput,
        decide (defeaterBlindGatewayRoute x =
          delimitedGatewayPreGpuRoute
            x.optOut x.hasTools x.isWaterfill x.hasDefeaters
            x.detReq x.noStopBan x.l0MorphismHit x.eccL0Hit) = true) :=
  refuteOptimization_disproves
    [witnessDefeaterGatewayBleed]
    (fun x => delimitedGatewayPreGpuRoute
      x.optOut x.hasTools x.isWaterfill x.hasDefeaters
      x.detReq x.noStopBan x.l0MorphismHit x.eccL0Hit)
    defeaterBlindGatewayRoute
    (fun _ safe cand => decide (cand = safe))
    witnessDefeaterGatewayBleed
    (by decide)

end BeyondTransformerEdvm.AsyncColdTrimAndGatewayFederationLaw
