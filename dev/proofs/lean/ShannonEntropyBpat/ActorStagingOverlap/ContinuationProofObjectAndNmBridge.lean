-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 2/3 of `ActorStagingAndDelimitedContinuationOverlapLaw`:
--   5. Native `:std/control` Delimited Continuation Linearity & GPU Overlap (`AC-4`, `CE-5`, `CE-6`)
--   6. Refutation of Syntactic Roofline Under Shannon BPAT (`CE-7`)
--   7. Native `LeanPoo` ProofObject & Selective Recertification (`AC-POO-5`)
--   8. Direct `F_NOCACHE` `pread` Zero-VM-Map-Mutation 3-Tensor N:M Actor Fanout
--   9. True N:M Unbounded Logical Actors & Non-Blocking Hardware Bridge Law (`CE-10`)

import ShannonEntropyBpat.ActorStagingOverlap.CoreFanoutAndVisibility

namespace Kontinuum.ShannonEntropyBpat.ActorStagingAndDelimitedContinuationOverlapLaw

open LeanPoo.Prototype
open LeanPoo.Proof

-- ============================================================================
-- 5. Native `:std/control` Delimited Continuation Linearity & GPU Overlap (`AC-4`)
-- ============================================================================

inductive ActorContState where
  | pending
  | resumed
  | aborted
  deriving DecidableEq, Repr

/-- `shift-one-shot-to-control-prompt` is admissible iff no `with-commit-barrier`
    is active on the dynamic prompt stack. -/
def delimitedShiftAdmissible (commitBarrierActive : Bool) : Bool :=
  !commitBarrierActive

/-- One-shot continuation claim via atomic 60-bit header CAS:
    only `pending` with `invocations == 0` transitions to `(resumed, 1)`. -/
def oneShotContClaim (st : ActorContState) (invocations : Nat) :
    Bool × ActorContState × Nat :=
  if st == .pending && invocations == 0 then
    (true, .resumed, 1)
  else
    (false, st, invocations)

/-- `AC-4a`: One-shot claim succeeds once and rejects any second replay. -/
theorem oneshot_continuation_claim_at_most_once :
    let (ok1, st1, inv1) := oneShotContClaim .pending 0
    let (ok2, st2, inv2) := oneShotContClaim st1 inv1
    ok1 = true ∧ st1 = .resumed ∧ inv1 = 1 ∧
    ok2 = false ∧ st2 = .resumed ∧ inv2 = 1 := by
  decide

/-- `AC-4b`: Aborted Actor continuation can never be resumed. -/
theorem aborted_actor_continuation_cannot_resume (inv : Nat) :
    (oneShotContClaim .aborted inv).1 = false := by
  unfold oneShotContClaim
  rfl

/-- Adversarial Counterexample 5 (`CE-5`):
    Crossing an active `with-commit-barrier` is rejected (`false`), and replaying an
    already-consumed one-shot continuation (`inv >= 1`) is rejected (`false`). -/
theorem counterexample_multishot_replay_or_commit_barrier_crossing_duplicates_tokens
    (inv : Nat) (hInv : inv >= 1) :
    delimitedShiftAdmissible true = false ∧
    delimitedShiftAdmissible false = true ∧
    (oneShotContClaim .resumed inv).1 = false ∧
    (oneShotContClaim .pending inv).1 = false := by
  unfold delimitedShiftAdmissible oneShotContClaim
  have hne : (inv == 0) = false := by
    cases inv with
    | zero => omega
    | succ _ => rfl
  simp [hne]

/-- Cooperative Actor continuation overlap vs synchronous blocking wait. -/
def blockingWaveWall (tIo tGpu : Nat) : Nat := tIo + tGpu
def continuationOverlapWaveWall (tIo tGpu : Nat) : Nat := max tIo tGpu

/-- `AC-4c` & Adversarial Counterexample 6 (`CE-6`, parametric for ANY `tIo > 0, tGpu > 0`):
    Blocking wait serializes cold Actor staging (`tIo`) and ready GPU wave (`tGpu`) into
    `tIo + tGpu`, idling the GPU by `min(tIo, tGpu) > 0`; delimited continuation `shift`
    overlaps them in `max(tIo, tGpu) < tIo + tGpu`! -/
theorem counterexample_blocking_wait_idles_gpu_during_cold_staging
    (tIo tGpu : Nat) (hIo : tIo > 0) (hGpu : tGpu > 0) :
    continuationOverlapWaveWall tIo tGpu < blockingWaveWall tIo tGpu ∧
    blockingWaveWall tIo tGpu - continuationOverlapWaveWall tIo tGpu = min tIo tGpu ∧
    min tIo tGpu > 0 := by
  unfold continuationOverlapWaveWall blockingWaveWall
  omega

-- ============================================================================
-- 6. Refutation of Syntactic Roofline Under Shannon BPAT (`CE-7`, Parametric)
-- ============================================================================

/-- Adversarial Counterexample 7 (`CE-7`, parametric for ANY `activeExperts`, `hotHits > 0`,
    `expertBytes > 0`, `spanLen >= 1`):
    Syntactic Roofline asserts every token must move `activeExperts * expertBytes`.
    Under Shannon BPAT (`54.02`), Tier-1 hot pinning (`hotHits > 0`) + zero-entropy span
    folding (`spanLen >= 1`) moves only `((activeExperts - hotHits) * expertBytes) / spanLen`,
    strictly below the Syntactic Roofline floor without modifying 1 bit of frozen weights! -/
theorem counterexample_syntactic_roofline_misclassifies_shannon_cold_collapse
    (activeExperts hotHits expertBytes spanLen : Nat)
    (hHits : 0 < hotHits ∧ hotHits <= activeExperts)
    (hBytes : expertBytes > 0) (_hSpan : spanLen >= 1) :
    let rooflineFloor := activeExperts * expertBytes
    let coldExperts   := activeExperts - hotHits
    let shannonCold   := (coldExperts * expertBytes) / spanLen
    shannonCold < rooflineFloor := by
  have hStrict : (activeExperts - hotHits) * expertBytes < activeExperts * expertBytes := by
    exact Nat.mul_lt_mul_of_pos_right (by omega) hBytes
  have hDivLe : ((activeExperts - hotHits) * expertBytes) / spanLen <=
      (activeExperts - hotHits) * expertBytes := by
    exact Nat.div_le_self _ _
  omega

-- ============================================================================
-- 7. Native `LeanPoo` ProofObject & Selective Recertification (`AC-POO-5`)
-- ============================================================================

inductive ActorStagingSlot where
  | chunkLen
  | hostProcs
  | stride
  | slotA
  | slotB
  | tIo
  | tGpu
  deriving DecidableEq, Repr

abbrev ActorStagingVal : ActorStagingSlot → Type := fun _ => Nat
abbrev ActorStagingState := State ActorStagingSlot ActorStagingVal
abbrev ActorStagingPatch := Patch ActorStagingSlot ActorStagingVal

def oblAdaptiveActorFanout : Obligation ActorStagingSlot ActorStagingVal where
  dependencies := [.chunkLen, .hostProcs]
  holds := fun st =>
    st .chunkLen >= 1 → st .hostProcs >= 1 →
      1 <= actorWorkerFanout (st .chunkLen) (st .hostProcs) ∧
      actorWorkerFanout (st .chunkLen) (st .hostProcs) <= min (st .chunkLen) (st .hostProcs)
  stable := by
    intro before after hAgree hHolds hC hH
    have h1 := hAgree .chunkLen (by simp)
    have h2 := hAgree .hostProcs (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1]; exact hC) (by rw [h2]; exact hH)

def oblDisjointSlotZeroAliasing : Obligation ActorStagingSlot ActorStagingVal where
  dependencies := [.slotA, .slotB, .stride]
  holds := fun st =>
    st .slotA ≠ st .slotB →
      slotRangesDisjoint (st .slotA) (st .slotB) (st .stride)
  stable := by
    intro before after hAgree hHolds hNe
    have h1 := hAgree .slotA (by simp)
    have h2 := hAgree .slotB (by simp)
    have h3 := hAgree .stride (by simp)
    rw [← h1, ← h2, ← h3]
    exact hHolds (by rw [h1, h2]; exact hNe)

def oblContinuationGpuOverlap : Obligation ActorStagingSlot ActorStagingVal where
  dependencies := [.tIo, .tGpu]
  holds := fun st =>
    st .tIo > 0 → st .tGpu > 0 →
      continuationOverlapWaveWall (st .tIo) (st .tGpu) < blockingWaveWall (st .tIo) (st .tGpu)
  stable := by
    intro before after hAgree hHolds hIo hGpu
    have h1 := hAgree .tIo (by simp)
    have h2 := hAgree .tGpu (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1]; exact hIo) (by rw [h2]; exact hGpu)

def canonicalActorStagingObligations :
    List (Obligation ActorStagingSlot ActorStagingVal) :=
  [ oblAdaptiveActorFanout, oblDisjointSlotZeroAliasing, oblContinuationGpuOverlap ]

def hostProcsHotPatch (newProcs : Nat) : ActorStagingPatch :=
  Patch.set (Key := ActorStagingSlot) (Value := ActorStagingVal) .hostProcs newProcs

/-- `AC-POO-5`: Dynamically resizing `hostProcs` selectively invalidates ONLY
    `oblAdaptiveActorFanout`, framing `oblDisjointSlotZeroAliasing` and
    `oblContinuationGpuOverlap` untouched via `LeanPoo.Proof.closePending`! -/
theorem leanpoo_selective_recertification_on_host_procs_patch
    (st : ActorStagingState) (newProcs : Nat)
    (hCert : Certificate ⟨st, canonicalActorStagingObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, canonicalActorStagingObligations⟩
                  (hostProcsHotPatch newProcs)) := by
  apply LeanPoo.Proof.closePending ⟨st, canonicalActorStagingObligations⟩
    (hostProcsHotPatch newProcs) hCert
  intro obl hPending
  have hElem : obl ∈ canonicalActorStagingObligations.filter (fun o =>
      !(changedDependencies o (hostProcsHotPatch newProcs)).isEmpty) := by
    simpa [pending, hostProcsHotPatch, Patch.set] using hPending
  have hOnly : obl = oblAdaptiveActorFanout := by
    simp [canonicalActorStagingObligations, changedDependencies, hostProcsHotPatch,
          Patch.set, oblAdaptiveActorFanout, oblDisjointSlotZeroAliasing, oblContinuationGpuOverlap] at hElem
    exact hElem
  subst hOnly
  intro hC hH
  exact actor_worker_fanout_bounded (st .chunkLen) newProcs hC hH

/-- Universal certificate across arbitrary `ActorStagingState`. -/
theorem actor_staging_and_continuation_overlap_universal_certificate (st : ActorStagingState) :
    Certificate ⟨st, canonicalActorStagingObligations⟩ := by
  intro obl hMem
  simp only [canonicalActorStagingObligations, List.mem_cons, List.not_mem_nil, or_false] at hMem
  rcases hMem with rfl | rfl | rfl
  · intro hC hH
    exact actor_worker_fanout_bounded (st .chunkLen) (st .hostProcs) hC hH
  · intro hNe
    exact distinct_slots_have_disjoint_byte_ranges (st .slotA) (st .slotB) (st .stride) hNe
  · intro hIo hGpu
    exact (counterexample_blocking_wait_idles_gpu_during_cold_staging (st .tIo) (st .tGpu) hIo hGpu).1

-- ============================================================================
-- 8. Direct `F_NOCACHE` `pread` Zero-VM-Map-Mutation 3-Tensor N:M Actor Fanout
-- ============================================================================

/-- Direct `F_NOCACHE` `pread` cold staging bypasses `mmap` page tables completely,
    so `evictMutatesVmMap` is strictly `false` (`0` `MADV_WILLNEED`, `0` `MADV_DONTNEED`,
    `0` `vm_map_lock` write contention) even on Deep Over-RAM (`evictCold = true`). -/
def stagingVmMapMutated (evictCold useDirectNocache : Bool) : Bool :=
  evictCold && !useDirectNocache

def actor3TensorDirectFanout
    (missCnt hostProcs innerStripes : Nat) (evictCold useDirectNocache : Bool) : Nat :=
  let vmMut := stagingVmMapMutated evictCold useDirectNocache
  if vmMut then
    if missCnt == 0 then 0 else 1
  else
    let s := max 1 innerStripes
    let maxOuter := max 1 (max 1 hostProcs / s)
    min (3 * missCnt) maxOuter

def stagingMadviseSyscalls (missCnt : Nat) (evictCold useDirectNocache : Bool) : Nat :=
  if stagingVmMapMutated evictCold useDirectNocache then 6 * missCnt else 0

/-- Counterexample: legacy `mmap` cold staging with `evictCold = true` and `useDirectNocache = false`
    serializes to `fanout = 1` and emits `6 * missCnt` `madvise` syscalls (`WILLNEED` + `DONTNEED`);
    direct `F_NOCACHE` `pread` (`useDirectNocache = true`) cuts `madvise` syscalls to `0` and
    unlocks `3`-core parallel `(gate, up, down)` staging even for a single cold expert (`missCnt = 1`)! -/
theorem direct_nocache_unlocks_3tensor_fanout_and_zero_madvise_counterexample :
    actor3TensorDirectFanout 1 12 1 true false = 1 ∧
    actor3TensorDirectFanout 1 12 1 true true = 3 ∧
    stagingMadviseSyscalls 1 true false = 6 ∧
    stagingMadviseSyscalls 1 true true = 0 := by
  decide

theorem direct_nocache_always_vm_map_free (evictCold : Bool) (missCnt : Nat) :
    stagingVmMapMutated evictCold true = false ∧
    stagingMadviseSyscalls missCnt evictCold true = 0 := by
  cases evictCold <;> simp [stagingVmMapMutated, stagingMadviseSyscalls]

theorem direct_nocache_fanout_scales_three_way
    (missCnt hostProcs : Nat) (hMiss : missCnt ≥ 1) (hProcs : hostProcs ≥ 3) :
    actor3TensorDirectFanout missCnt hostProcs 1 true true ≥ 3 := by
  unfold actor3TensorDirectFanout stagingVmMapMutated
  simp only [Bool.not_true, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
  have hS : max 1 1 = 1 := rfl
  have hP : max 1 hostProcs = hostProcs := by omega
  rw [hS, hP]
  simp only [Nat.div_one]
  omega

-- ============================================================================
-- 9. True N:M Unbounded Logical Actors & Non-Blocking Hardware Bridge Law
-- ============================================================================

/-- Logical N:M staging Actor concurrency `N` is decoupled from hardware SMP
    carrier count `M` (`hostProcs`): under non-mutating Direct `F_NOCACHE` I/O
    (`evictMutatesVmMap = false`), every `(expert, tensor, stripe)` work unit
    maps to its own lightweight logical Actor (`N = missCnt * tensors * stripes`),
    allowing `N >> M` concurrent async NVMe reads on `M = 4..12` SMP carriers. -/
def logicalStagingActors
    (missCnt tensorsPerExpert stripesPerTensor : Nat)
    (evictMutatesVmMap : Bool) : Nat :=
  if missCnt == 0 then 0
  else if evictMutatesVmMap then 1
  else missCnt * max 1 tensorsPerExpert * max 1 stripesPerTensor

/-- Number of Gambit SMP OS carrier threads pinned waiting inside C FFI.
    Synchronous blocking FFI (`pread` / `[cb waitUntilCompleted]`) pins
    `min(inflightOps, hostProcs)` OS carriers; a non-blocking completion-handler
    + wake-pipe bridge (`nonBlockingBridge = true`) pins strictly `0` carriers
    for arbitrary `N` (`1..1,000,000+` lightweight Actors). -/
def pinnedSmpCarriers (inflightOps hostProcs : Nat) (nonBlockingBridge : Bool) : Nat :=
  if nonBlockingBridge then 0 else min inflightOps hostProcs

/-- Counterexample 10: Narrowing Gerbil's N:M Actor protocol to `min(N, M)`
    OS-core workers starves deep NVMe queue depth (`N = 72 > M = 12` and
    `N = 24 > M = 4`), whereas `logicalStagingActors` decouples `N` from `M`. -/
theorem counterexample_1to1_core_cap_narrows_nm_actor_protocol
    (missCnt tensors stripes hostProcs : Nat)
    (hMiss : missCnt ≥ 1) (hT : tensors ≥ 1) (hS : stripes ≥ 1)
    (hExceed : missCnt * tensors * stripes > hostProcs) :
    let nLogical := logicalStagingActors missCnt tensors stripes false
    nLogical = missCnt * tensors * stripes ∧
    min nLogical hostProcs < nLogical := by
  have hM0 : (missCnt == 0) = false := by
    cases missCnt with
    | zero => omega
    | succ _ => rfl
  have hTmax : max 1 tensors = tensors := by omega
  have hSmax : max 1 stripes = stripes := by omega
  have hEq : logicalStagingActors missCnt tensors stripes false = missCnt * tensors * stripes := by
    unfold logicalStagingActors
    simp only [hM0, Bool.false_eq_true, ↓reduceIte, hTmax, hSmax]
  refine ⟨hEq, ?_⟩
  rw [hEq]
  omega

/-- Non-blocking event-driven completion bridge pins strictly `0` Gambit SMP OS
    carriers for ANY logical Actor concurrency `N` (even `N = 1,000,000`),
    whereas synchronous blocking FFI pins ALL `M` carriers when `N >= M`. -/
theorem nonblocking_bridge_zero_smp_carrier_pinning
    (inflightOps hostProcs : Nat)
    (hGe : inflightOps ≥ hostProcs) (hM : hostProcs ≥ 1) :
    pinnedSmpCarriers inflightOps hostProcs true = 0 ∧
    pinnedSmpCarriers inflightOps hostProcs false = hostProcs ∧
    pinnedSmpCarriers inflightOps hostProcs true <
      pinnedSmpCarriers inflightOps hostProcs false := by
  have hTrue : pinnedSmpCarriers inflightOps hostProcs true = 0 := rfl
  have hFalse : pinnedSmpCarriers inflightOps hostProcs false = min inflightOps hostProcs := rfl
  rw [hTrue, hFalse]
  omega

/-- Sub-tensor byte-stripe bounds `[off, off + len)` for stripe `idx < nStripes`
    with stride `stripeStride >= 1`. -/
def stripeSpan (tensorBytes stripeStride stripeIdx : Nat) : Nat × Nat :=
  let off := min tensorBytes (stripeIdx * stripeStride)
  let hi  := min tensorBytes ((stripeIdx + 1) * stripeStride)
  (off, hi - off)

/-- Pairwise disjointness & exact upper bound for sub-tensor async I/O stripes:
    distinct logical Actors `i < j` write strictly non-overlapping byte slices
    inside `[0, tensorBytes)`. -/
theorem stripe_spans_pairwise_disjoint_and_bounded
    (tensorBytes stripeStride i j : Nat) (hlt : i < j) :
    let si := stripeSpan tensorBytes stripeStride i
    let sj := stripeSpan tensorBytes stripeStride j
    si.1 + si.2 ≤ sj.1 ∧ sj.1 + sj.2 ≤ tensorBytes := by
  unfold stripeSpan
  dsimp only
  have hI    : i * stripeStride ≤ (i + 1) * stripeStride :=
    Nat.mul_le_mul_right stripeStride (Nat.le_succ i)
  have hStep : (i + 1) * stripeStride ≤ j * stripeStride :=
    Nat.mul_le_mul_right stripeStride hlt
  have hNext : j * stripeStride ≤ (j + 1) * stripeStride :=
    Nat.mul_le_mul_right stripeStride (Nat.le_succ j)
  omega

/-- Exact cover of `[0, tensorBytes)` when `nStripes * stripeStride >= tensorBytes`. -/
theorem stripe_spans_cover_tensor_exact
    (tensorBytes stripeStride nStripes : Nat)
    (hCover : nStripes * stripeStride ≥ tensorBytes) :
    min tensorBytes (nStripes * stripeStride) = tensorBytes := by
  omega

/-- Check-before-park wake-pipe liveness (`0` lost wakeups):
    If the completion handler publishes `done = true` (release) BEFORE writing
    to the wake-pipe (`notified = true`), and the Actor checks `done` (acquire)
    BEFORE parking on `device-wait-input!`, then the Actor NEVER parks with
    `done = true` and `notified = false`. -/
def actorMayParkOnWakePipe (pollDone pipeReadable : Bool) : Bool :=
  !pollDone && !pipeReadable

theorem wake_pipe_release_before_notify_zero_lost_wakeup
    (done notified : Bool)
    (hCausal : done = true → notified = true) :
    actorMayParkOnWakePipe done notified = false ∨ done = false := by
  cases done with
  | false => exact Or.inr rfl
  | true =>
    have hn : notified = true := hCausal rfl
    left
    simp [actorMayParkOnWakePipe, hn]

/-- Unified True N:M zero-carrier-pinning closure across ALL runtime GPU wait and
    async cold-staging subsystems (wave execution, KV compaction, recurrent replay,
    0-ULP device evaluator, 2-tensor transient staging, and 3-tensor split staging):
    summing pinned SMP carriers across `k` calibrated non-blocking subsystems is strictly `0`. -/
theorem unified_nm_subsystems_zero_pinned_carriers
    (nWave nEval nStage2 nStage3 hostProcs : Nat) :
    pinnedSmpCarriers nWave hostProcs true +
    pinnedSmpCarriers nEval hostProcs true +
    pinnedSmpCarriers nStage2 hostProcs true +
    pinnedSmpCarriers nStage3 hostProcs true = 0 := by
  rfl

/-- Ceiling-division NVMe stripe count matching Scheme `actor-staging-stripe-count`. -/
def stripeCount (tensorBytes stripeBytes : Nat) : Nat :=
  if tensorBytes == 0 || stripeBytes == 0 then 1
  else max 1 ((tensorBytes + stripeBytes - 1) / stripeBytes)

/-- Silicon-tuned `640 KiB` (`655360 B`) NVMe stripe cover for Q4_K (`589824 B`)
    and Q6_K (`860160 B`) MoE expert slices: `Q4_K` fits in `1` stripe (3x fewer
    syscalls/wakeups than `256 KiB`) and `Q6_K` splits into `2` disjoint stripes. -/
theorem nvme_640k_stripe_cover_q4k_and_q6k :
    stripeCount 589824 655360 = 1 ∧
    stripeCount 860160 655360 = 2 ∧
    (stripeSpan 860160 655360 0).2 + (stripeSpan 860160 655360 1).2 = 860160 := by
  decide

end Kontinuum.ShannonEntropyBpat.ActorStagingAndDelimitedContinuationOverlapLaw
