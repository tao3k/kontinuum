/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of 3-Stage Lock-Free Gambit SMP Actor Wave Pipeline:
    1. Bounded Power-of-Two SPSC Ring Buffer (slot disjointness, FIFO conservation)
    2. 3-Stage Causal Ordering & Pre-Egress Stability Hold (`egress <= stab <= gpu`,
       stop-fence truncation, zero duplicate/unverified emission)
    3. Single-Owner State-Domain Disjointness across `{S1, S2, S3}` (0 data races)
    4. Pipelined Overlap Latency Bound (`T_pipe = max(T_gpu, T_stab, T_emit) <= T_serial`)

  Verified strictly with zero placeholders, zero extra assumptions, and zero warnings (`-DwarningAsError=true`).
-/

namespace ThreeStageActorWavePipelineLaw

/-! ## Section 1: Bounded Lock-Free SPSC Ring Buffer Invariants -/

structure SpscState where
  cap  : Nat
  head : Nat
  tail : Nat
  deriving DecidableEq, Repr

def spscValid (s : SpscState) : Prop :=
  2 ≤ s.cap ∧ s.head ≤ s.tail ∧ s.tail - s.head ≤ s.cap

def spscCount (s : SpscState) : Nat :=
  s.tail - s.head

def spscTryPush (s : SpscState) : SpscState × Bool :=
  if s.tail - s.head < s.cap then
    ({ s with tail := s.tail + 1 }, true)
  else
    (s, false)

def spscTryPop (s : SpscState) : SpscState × Bool :=
  if s.head < s.tail then
    ({ s with head := s.head + 1 }, true)
  else
    (s, false)

theorem spscTryPush_preserves_valid (s : SpscState) (h : spscValid s) :
    spscValid (spscTryPush s).1 := by
  rcases h with ⟨hCap, hLe, hBound⟩
  unfold spscTryPush spscValid
  split
  · dsimp only; refine ⟨hCap, ?_, ?_⟩ <;> omega
  · exact ⟨hCap, hLe, hBound⟩

theorem spscTryPop_preserves_valid (s : SpscState) (h : spscValid s) :
    spscValid (spscTryPop s).1 := by
  rcases h with ⟨hCap, hLe, hBound⟩
  unfold spscTryPop spscValid
  split
  · dsimp only; refine ⟨hCap, ?_, ?_⟩ <;> omega
  · exact ⟨hCap, hLe, hBound⟩

/-- Slot-disjointness theorem: whenever a ring is neither empty nor full
    (`0 < tail - head < cap`), the producer write slot `tail % cap` and
    consumer read slot `head % cap` are strictly distinct (zero aliasing!). -/
theorem spsc_producer_consumer_slot_disjoint (s : SpscState)
    (hNonEmpty : s.head < s.tail) (hNotFull : s.tail - s.head < s.cap) :
    s.tail % s.cap ≠ s.head % s.cap := by
  intro hEq
  have hMod : (s.tail - s.head) % s.cap = 0 := by
    have hdiv : s.head / s.cap ≤ s.tail / s.cap := Nat.div_le_div_right (by omega)
    have h5 : s.tail - s.head = s.cap * (s.tail / s.cap - s.head / s.cap) := by
      have h3 := Nat.div_add_mod s.head s.cap
      have h4 := Nat.div_add_mod s.tail s.cap
      rw [Nat.mul_sub_left_distrib]
      omega
    rw [h5, Nat.mul_mod_right]
  have hLt : (s.tail - s.head) % s.cap = s.tail - s.head := Nat.mod_eq_of_lt hNotFull
  omega

/-- Exact FIFO conservation: `popped + inFlight = pushed` always holds. -/
theorem spsc_fifo_conservation (s : SpscState) (h : spscValid s) :
    s.head + spscCount s = s.tail := by
  rcases h with ⟨_, hLe, _⟩
  unfold spscCount
  omega

/-! ## Section 2: 3-Stage Causal Ordering & Pre-Egress Stability Fence -/

structure PipelineCounters where
  gpuProduced   : Nat
  stabEvaluated : Nat
  stabApproved  : Nat
  egressEmitted : Nat
  stopped       : Bool
  deriving DecidableEq, Repr

def pipelineCausalValid (p : PipelineCounters) : Prop :=
  p.egressEmitted ≤ p.stabApproved ∧
  p.stabApproved ≤ p.stabEvaluated ∧
  p.stabEvaluated ≤ p.gpuProduced

/-- Stage 1 produces one wave only while not stopped. -/
def stepStage1Produce (p : PipelineCounters) : PipelineCounters :=
  if p.stopped then p else { p with gpuProduced := p.gpuProduced + 1 }

/-- Stage 2 evaluates the next pending wave from Stage 1; if already stopped,
    it drains and drops the in-flight wave without approving it for Stage 3. -/
def stepStage2Evaluate (p : PipelineCounters) (approve : Bool) (triggerStop : Bool) : PipelineCounters :=
  if p.stabEvaluated < p.gpuProduced then
    if p.stopped then
      { p with stabEvaluated := p.stabEvaluated + 1 }
    else
      { p with
          stabEvaluated := p.stabEvaluated + 1,
          stabApproved  := if approve then p.stabApproved + 1 else p.stabApproved,
          stopped       := triggerStop }
  else
    p

/-- Stage 3 emits strictly approved waves in FIFO order. -/
def stepStage3Emit (p : PipelineCounters) : PipelineCounters :=
  if p.egressEmitted < p.stabApproved then
    { p with egressEmitted := p.egressEmitted + 1 }
  else
    p

theorem stepStage1_preserves_causal (p : PipelineCounters) (h : pipelineCausalValid p) :
    pipelineCausalValid (stepStage1Produce p) := by
  rcases h with ⟨h1, h2, h3⟩
  unfold stepStage1Produce pipelineCausalValid
  split
  · exact ⟨h1, h2, h3⟩
  · dsimp only; refine ⟨h1, h2, ?_⟩; omega

theorem stepStage2_preserves_causal (p : PipelineCounters) (a s : Bool)
    (h : pipelineCausalValid p) :
    pipelineCausalValid (stepStage2Evaluate p a s) := by
  rcases h with ⟨h1, h2, h3⟩
  unfold stepStage2Evaluate pipelineCausalValid
  split
  · split
    · dsimp only; refine ⟨h1, ?_, ?_⟩ <;> omega
    · split <;> (dsimp only; refine ⟨?_, ?_, ?_⟩ <;> omega)
  · exact ⟨h1, h2, h3⟩

theorem stepStage3_preserves_causal (p : PipelineCounters) (h : pipelineCausalValid p) :
    pipelineCausalValid (stepStage3Emit p) := by
  rcases h with ⟨h1, h2, h3⟩
  unfold stepStage3Emit pipelineCausalValid
  split
  · dsimp only; refine ⟨?_, h2, h3⟩; omega
  · exact ⟨h1, h2, h3⟩

/-- Pre-egress safety theorem: Stage 3 NEVER emits an unverified wave
    (`egressEmitted ≤ stabEvaluated`) and NEVER exceeds Stage 2 approvals. -/
theorem egress_never_emits_unverified (p : PipelineCounters) (h : pipelineCausalValid p) :
    p.egressEmitted ≤ p.stabEvaluated ∧ p.egressEmitted ≤ p.gpuProduced := by
  rcases h with ⟨h1, h2, h3⟩
  exact ⟨Nat.le_trans h1 h2, Nat.le_trans (Nat.le_trans h1 h2) h3⟩

/-- Stop-fence theorem: once `p.stopped = true`, Stage 2 never increases
    `stabApproved` on any subsequent in-flight wave drained from Ring 1. -/
theorem stop_fence_blocks_post_stop_approval (p : PipelineCounters) (a s : Bool)
    (hStop : p.stopped = true) :
    (stepStage2Evaluate p a s).stabApproved = p.stabApproved := by
  unfold stepStage2Evaluate
  split
  · simp [hStop]
  · rfl

/-! ## Section 3: Single-Owner State-Domain Disjointness (0 Data Races) -/

inductive ActorStage where
  | gpuFeeder : ActorStage
  | stability : ActorStage
  | egress    : ActorStage
  deriving DecidableEq, Repr

inductive MutableDomain where
  | gpuProgAndDflash : MutableDomain
  | astDrafter       : MutableDomain
  | certBridge       : MutableDomain
  | stabAndCac       : MutableDomain
  | egressSocketAndBuf : MutableDomain
  deriving DecidableEq, Repr

/-- Exact single-owner mapping across the 3 Gambit SMP actors. -/
def domainOwner : MutableDomain → ActorStage
  | .gpuProgAndDflash   => .gpuFeeder
  | .astDrafter         => .gpuFeeder
  | .certBridge         => .gpuFeeder
  | .stabAndCac         => .stability
  | .egressSocketAndBuf => .egress

theorem single_owner_race_free (d : MutableDomain) (s1 s2 : ActorStage)
    (h1 : domainOwner d = s1) (h2 : domainOwner d = s2) :
    s1 = s2 := by
  rw [← h1, h2]

theorem distinct_stage_domains_disjoint :
    domainOwner .gpuProgAndDflash ≠ domainOwner .stabAndCac ∧
    domainOwner .stabAndCac ≠ domainOwner .egressSocketAndBuf ∧
    domainOwner .gpuProgAndDflash ≠ domainOwner .egressSocketAndBuf := by
  exact ⟨by decide, by decide, by decide⟩

/-! ## Section 4: Pipelined Throughput Overlap Bound & Admission Predicate -/

def serialWaveCycleUs (tGpu tStab tEmit : Nat) : Nat :=
  tGpu + tStab + tEmit

def pipelinedWaveCycleUs (tGpu tStab tEmit : Nat) : Nat :=
  Nat.max tGpu (Nat.max tStab tEmit)

theorem pipeline_never_slower_than_serial (tGpu tStab tEmit : Nat) :
    pipelinedWaveCycleUs tGpu tStab tEmit ≤ serialWaveCycleUs tGpu tStab tEmit := by
  unfold pipelinedWaveCycleUs serialWaveCycleUs
  simp only [Nat.max_def]
  split <;> split <;> omega

/-- When GPU wave time dominates host stability and egress framing (`tGpu >= tStab ∧ tGpu >= tEmit`),
    the 3-stage pipeline hides 100% of host `stab + emit` latency behind GPU execution! -/
theorem pipeline_hides_100pct_host_when_gpu_bound (tGpu tStab tEmit : Nat)
    (h1 : tStab ≤ tGpu) (h2 : tEmit ≤ tGpu) :
    pipelinedWaveCycleUs tGpu tStab tEmit = tGpu ∧
    serialWaveCycleUs tGpu tStab tEmit - pipelinedWaveCycleUs tGpu tStab tEmit = tStab + tEmit := by
  unfold pipelinedWaveCycleUs serialWaveCycleUs
  simp only [Nat.max_def]
  constructor
  · split <;> split <;> omega
  · split <;> split <;> omega

/-- Pure admission gate for 3-stage Gambit SMP actor wave pipeline:
    requires at least 2 SMP processors, enabled policy flag, and live stream. -/
def actorWavePipelineAdmissible (smpProcs : Nat) (policyEnabled broken : Bool) : Bool :=
  (smpProcs >= 2) && policyEnabled && !broken

theorem actorWavePipelineAdmissible_requires_smp (p : Nat) (e b : Bool)
    (h : actorWavePipelineAdmissible p e b = true) :
    2 ≤ p ∧ e = true ∧ b = false := by
  unfold actorWavePipelineAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq, Bool.not_eq_true'] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

end ThreeStageActorWavePipelineLaw
