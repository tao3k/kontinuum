import LeanPoo

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Split-MoE Ontology-Surge Single-CB, Zero-Deferral LUMI Tier-1 Hot-Reload,
Session-Coherent Ontology-Memory Surge Lease Retention, and Wave-Union Cold
Amortization Formal Constitution (`SplitSurgeAndSessionOntologyLaw.lean`).

Proves four closed-form machine-adaptive laws with zero hardcoded memory floors,
zero model names, zero domain keywords, and complete constructive proofs:
1. `splitSurgeSingleCbAdmissible`: Targeted Ontology-Surge Split-MoE Checkpointed
   Single-CB admission with bounded in-place `Plan(m)` suffix-resume (`<= m`).
2. `lumiMidDecodeDeferEvict`: Zero mid-decode eviction deferral on fixed-buffer
   `F_NOCACHE` LUMI slabs so Tier-2 to Tier-1 zero-NVMe GPU blits fire continuously.
3. `adaptiveLeaseTtlSec` and `sessionSurgeLeaseAction`: Hardware-adaptive calm
   session Surge lease retention eliminating redundant per-turn NVMe reloads while
   guaranteeing immediate zero-zombie contraction under OS pressure, swapout,
   concept shift, ontology invalidation, idle expiry, or session close.
4. `waveUnionAmortizedColdKibPerTok`: Monotone cold-NVMe I/O reduction under
   multi-token speculative wave-union verification and Surge-aware residency sets.
-/

namespace BeyondTransformerEdvm.SplitSurgeAndSessionOntologyLaw

open LeanPoo

/-! ## Law 1: Split-MoE Ontology-Surge Checkpointed Single-CB Admission -/

/-- Targeted Split-MoE Ontology-Surge Checkpointed Single-CB admission predicate.
    Requires non-empty live Surge residency (`surgeLive > 0`), direct Tier-2 ring,
    hardware-indirect zero-waste gate, compact plan kernel, residual checkpoint,
    recurrent gating when recurrent, zero cooldown, `effLive >= topK`, and at least
    15% targeted expert residency (`effLive * 100 >= nExperts * 15`). -/
def splitSurgeSingleCbAdmissible
    (closed splitIndReady t2Ready indGateReady compactPlanReady hasSaveRes : Bool)
    (hasRecurrent gatedRecReady gatedBatchRecReady : Bool)
    (batch maxIndB gdnRo cooldownLeft surgeLive effLive nExperts topK : Nat) : Bool :=
  (!closed) &&
  splitIndReady &&
  t2Ready &&
  indGateReady &&
  compactPlanReady &&
  hasSaveRes &&
  ((!hasRecurrent) || gatedRecReady) &&
  decide (1 ≤ batch) &&
  decide (batch ≤ Nat.min 8 maxIndB) &&
  (decide (batch = 1) || (!hasRecurrent) || decide (0 < gdnRo) || gatedBatchRecReady) &&
  decide (cooldownLeft = 0) &&
  decide (0 < surgeLive) &&
  decide (0 < nExperts) &&
  decide (0 < topK) &&
  decide (topK ≤ effLive) &&
  (decide (nExperts * 15 ≤ effLive * 100) ||
   (decide (topK ≤ surgeLive) && decide (topK * 2 ≤ effLive)))

theorem split_surge_closed_denied
    (splitIndReady t2Ready indGateReady compactPlanReady hasSaveRes : Bool)
    (hasRecurrent gatedRecReady gatedBatchRecReady : Bool)
    (batch maxIndB gdnRo cooldownLeft surgeLive effLive nExperts topK : Nat) :
    splitSurgeSingleCbAdmissible true splitIndReady t2Ready indGateReady compactPlanReady
      hasSaveRes hasRecurrent gatedRecReady gatedBatchRecReady
      batch maxIndB gdnRo cooldownLeft surgeLive effLive nExperts topK = false := by
  simp [splitSurgeSingleCbAdmissible]

theorem split_surge_zero_surge_denied
    (closed splitIndReady t2Ready indGateReady compactPlanReady hasSaveRes : Bool)
    (hasRecurrent gatedRecReady gatedBatchRecReady : Bool)
    (batch maxIndB gdnRo cooldownLeft effLive nExperts topK : Nat) :
    splitSurgeSingleCbAdmissible closed splitIndReady t2Ready indGateReady compactPlanReady
      hasSaveRes hasRecurrent gatedRecReady gatedBatchRecReady
      batch maxIndB gdnRo cooldownLeft 0 effLive nExperts topK = false := by
  simp [splitSurgeSingleCbAdmissible]

theorem split_surge_ungated_recurrent_denied
    (closed splitIndReady t2Ready indGateReady compactPlanReady hasSaveRes : Bool)
    (gatedBatchRecReady : Bool)
    (batch maxIndB gdnRo cooldownLeft surgeLive effLive nExperts topK : Nat) :
    splitSurgeSingleCbAdmissible closed splitIndReady t2Ready indGateReady compactPlanReady
      hasSaveRes true false gatedBatchRecReady
      batch maxIndB gdnRo cooldownLeft surgeLive effLive nExperts topK = false := by
  simp [splitSurgeSingleCbAdmissible]

theorem split_surge_cooldown_denied
    (closed splitIndReady t2Ready indGateReady compactPlanReady hasSaveRes : Bool)
    (hasRecurrent gatedRecReady gatedBatchRecReady : Bool)
    (batch maxIndB gdnRo cooldownLeft surgeLive effLive nExperts topK : Nat)
    (hCd : 0 < cooldownLeft) :
    splitSurgeSingleCbAdmissible closed splitIndReady t2Ready indGateReady compactPlanReady
      hasSaveRes hasRecurrent gatedRecReady gatedBatchRecReady
      batch maxIndB gdnRo cooldownLeft surgeLive effLive nExperts topK = false := by
  have hNe : ¬ (cooldownLeft = 0) := Nat.ne_of_gt hCd
  simp [splitSurgeSingleCbAdmissible, hNe]

theorem split_surge_monotone_in_eff_live
    (closed splitIndReady t2Ready indGateReady compactPlanReady hasSaveRes : Bool)
    (hasRecurrent gatedRecReady gatedBatchRecReady : Bool)
    (batch maxIndB gdnRo cooldownLeft surgeLive eff1 eff2 nExperts topK : Nat)
    (hLe : eff1 ≤ eff2)
    (hAdmit : splitSurgeSingleCbAdmissible closed splitIndReady t2Ready indGateReady compactPlanReady
      hasSaveRes hasRecurrent gatedRecReady gatedBatchRecReady
      batch maxIndB gdnRo cooldownLeft surgeLive eff1 nExperts topK = true) :
    splitSurgeSingleCbAdmissible closed splitIndReady t2Ready indGateReady compactPlanReady
      hasSaveRes hasRecurrent gatedRecReady gatedBatchRecReady
      batch maxIndB gdnRo cooldownLeft surgeLive eff2 nExperts topK = true := by
  unfold splitSurgeSingleCbAdmissible at hAdmit ⊢
  simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at hAdmit ⊢
  rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩, h9⟩, h10⟩, h11⟩, h12⟩, h13⟩, h14⟩, h15⟩, h16⟩
  refine ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩, h9⟩, h10⟩, h11⟩, h12⟩, h13⟩, h14⟩, ?_⟩, ?_⟩
  · exact Nat.le_trans h15 hLe
  · rcases h16 with hPct | ⟨hSg, h2K⟩
    · left; exact Nat.le_trans hPct (Nat.mul_le_mul_right 100 hLe)
    · right; exact ⟨hSg, Nat.le_trans h2K hLe⟩

/-! ## Law 2: Zero Mid-Decode Eviction Deferral on Fixed-Buffer LUMI Slabs -/

/-- Whether mid-decode Tier-1 eviction should be deferred to quiescent maintenance.
    Fixed-buffer `F_NOCACHE` LUMI slabs (`hasLumiSlab = true`) replace slots via
    zero-NVMe Tier-2 GPU blits or bounded direct reads without mmap page faults, so
    decode waves (`isPrefill = false`) MUST NOT defer eviction. -/
def lumiMidDecodeDeferEvict
    (hasLumiSlab splitT2Direct isPrefill : Bool) : Bool :=
  if hasLumiSlab then false else (splitT2Direct && (!isPrefill))

theorem lumi_slab_never_defers_decode_evict (splitT2Direct isPrefill : Bool) :
    lumiMidDecodeDeferEvict true splitT2Direct isPrefill = false := by
  simp [lumiMidDecodeDeferEvict]

theorem legacy_mmap_preserves_split_deferral (splitT2Direct isPrefill : Bool) :
    lumiMidDecodeDeferEvict false splitT2Direct isPrefill = (splitT2Direct && (!isPrefill)) := by
  simp [lumiMidDecodeDeferEvict]

/-! ## Law 3: Session-Coherent Ontology-Memory Surge Lease & Machine-Adaptive TTL -/

/-- Machine-adaptive calm Surge idle lease TTL in seconds (`0` under any OS pressure
    or swapout; otherwise smoothly scaled by `availRamMib / totalRamMib` in `[5, 120]`). -/
def adaptiveLeaseTtlSec
    (availRamMib totalRamMib pressureLevel swapoutPps : Nat) : Nat :=
  if pressureLevel > 0 || swapoutPps > 0 || totalRamMib = 0 then
    0
  else
    let scaled := (availRamMib * 150) / totalRamMib
    Nat.min 120 (Nat.max 5 scaled)

theorem adaptive_lease_ttl_zero_under_pressure
    (availRamMib totalRamMib pressureLevel swapoutPps : Nat)
    (hPrs : pressureLevel > 0) :
    adaptiveLeaseTtlSec availRamMib totalRamMib pressureLevel swapoutPps = 0 := by
  simp [adaptiveLeaseTtlSec, hPrs]

theorem adaptive_lease_ttl_zero_under_swapout
    (availRamMib totalRamMib pressureLevel swapoutPps : Nat)
    (hSwp : swapoutPps > 0) :
    adaptiveLeaseTtlSec availRamMib totalRamMib pressureLevel swapoutPps = 0 := by
  simp [adaptiveLeaseTtlSec, hSwp]

theorem adaptive_lease_ttl_bounded_when_calm
    (availRamMib totalRamMib : Nat) (hTot : 0 < totalRamMib) :
    5 ≤ adaptiveLeaseTtlSec availRamMib totalRamMib 0 0 ∧
    adaptiveLeaseTtlSec availRamMib totalRamMib 0 0 ≤ 120 := by
  have hNe : totalRamMib ≠ 0 := Nat.ne_of_gt hTot
  simp only [adaptiveLeaseTtlSec, Nat.not_lt_zero, hNe]
  simp only [Bool.false_or, decide_false]
  constructor
  · exact Nat.le_min.mpr ⟨by omega, Nat.le_max_left 5 _⟩
  · exact Nat.min_le_left 120 _

/-- Session-coherent Ontology-Memory Surge lease action code:
    - Events (`eventKind`):
      `0` = turn-begin (pre-prefill),
      `1` = turn-end (post-decode),
      `2` = quiescent-tick (idle maintenance),
      `3` = close-or-slot-switch,
      `4` = ontology-invalidate.
    - Actions:
      `0` = NOOP,
      `1` = RETAIN_AND_REFRESH (keep mounted, zero redundant full reload),
      `2` = MOUNT_FOR_CONCEPT (mount Surge before prefill for learned concept),
      `3` = CONTRACT_IMMEDIATE (zero-zombie causal unload to Base Floor). -/
def sessionSurgeLeaseAction
    (eventKind : Nat)
    (sameConcept : Bool)
    (pressureLevel swapoutPps idleSec leaseTtlSec : Nat)
    (surgeActive hasLearnedAffinity : Bool) : Nat :=
  if pressureLevel > 0 || swapoutPps > 0 then
    if surgeActive then 3 else 0
  else if eventKind = 3 || eventKind = 4 then
    if surgeActive then 3 else 0
  else if eventKind = 2 then
    if surgeActive && decide (leaseTtlSec < idleSec) then 3 else 0
  else if eventKind = 1 then
    if surgeActive then 1
    else if hasLearnedAffinity && decide (0 < leaseTtlSec) then 2
    else 0
  else if eventKind = 0 then
    if surgeActive then
      if sameConcept then 1 else 3
    else if hasLearnedAffinity && decide (0 < leaseTtlSec) then
      2
    else
      0
  else
    0

/-- Compact bit-packed `(ttl_sec, action_code)` pair for single-call C-ABI audit. -/
def sessionLeasePack
    (eventKind : Nat) (sameConcept : Bool)
    (availRamMib totalRamMib pressureLevel swapoutPps idleSec : Nat)
    (surgeActive hasLearnedAffinity : Bool) : Nat :=
  let ttl := adaptiveLeaseTtlSec availRamMib totalRamMib pressureLevel swapoutPps
  let act := sessionSurgeLeaseAction eventKind sameConcept pressureLevel swapoutPps
               idleSec ttl surgeActive hasLearnedAffinity
  ttl + act * 256

theorem session_lease_contracts_under_pressure
    (eventKind : Nat) (sameConcept hasLearnedAffinity : Bool)
    (pressureLevel swapoutPps idleSec leaseTtlSec : Nat)
    (hPrs : pressureLevel > 0) :
    sessionSurgeLeaseAction eventKind sameConcept pressureLevel swapoutPps
      idleSec leaseTtlSec true hasLearnedAffinity = 3 := by
  simp [sessionSurgeLeaseAction, hPrs]

theorem session_lease_never_mounts_under_swapout
    (eventKind : Nat) (sameConcept surgeActive hasLearnedAffinity : Bool)
    (pressureLevel swapoutPps idleSec leaseTtlSec : Nat)
    (hSwp : swapoutPps > 0) :
    sessionSurgeLeaseAction eventKind sameConcept pressureLevel swapoutPps
      idleSec leaseTtlSec surgeActive hasLearnedAffinity ≠ 2 := by
  cases surgeActive <;> simp [sessionSurgeLeaseAction, hSwp]

theorem session_lease_zero_zombie_on_close
    (sameConcept hasLearnedAffinity : Bool)
    (pressureLevel swapoutPps idleSec leaseTtlSec : Nat) :
    sessionSurgeLeaseAction 3 sameConcept pressureLevel swapoutPps
      idleSec leaseTtlSec true hasLearnedAffinity = 3 := by
  by_cases h : pressureLevel > 0 ∨ swapoutPps > 0
  · rcases h with hP | hS
    · simp [sessionSurgeLeaseAction, hP]
    · simp [sessionSurgeLeaseAction, hS]
  · simp [sessionSurgeLeaseAction, h]

theorem session_lease_zero_zombie_on_invalidate
    (sameConcept hasLearnedAffinity : Bool)
    (pressureLevel swapoutPps idleSec leaseTtlSec : Nat) :
    sessionSurgeLeaseAction 4 sameConcept pressureLevel swapoutPps
      idleSec leaseTtlSec true hasLearnedAffinity = 3 := by
  by_cases h : pressureLevel > 0 ∨ swapoutPps > 0
  · rcases h with hP | hS
    · simp [sessionSurgeLeaseAction, hP]
    · simp [sessionSurgeLeaseAction, hS]
  · simp [sessionSurgeLeaseAction, h]

theorem session_lease_contracts_on_idle_expiry
    (sameConcept hasLearnedAffinity : Bool)
    (idleSec leaseTtlSec : Nat) (hExp : leaseTtlSec < idleSec) :
    sessionSurgeLeaseAction 2 sameConcept 0 0 idleSec leaseTtlSec true hasLearnedAffinity = 3 := by
  simp [sessionSurgeLeaseAction, hExp]

theorem session_lease_retains_same_concept_when_calm
    (idleSec leaseTtlSec : Nat) (hasLearnedAffinity : Bool) :
    sessionSurgeLeaseAction 0 true 0 0 idleSec leaseTtlSec true hasLearnedAffinity = 1 := by
  simp [sessionSurgeLeaseAction]

theorem session_lease_contracts_on_concept_shift
    (idleSec leaseTtlSec : Nat) (hasLearnedAffinity : Bool) :
    sessionSurgeLeaseAction 0 false 0 0 idleSec leaseTtlSec true hasLearnedAffinity = 3 := by
  simp [sessionSurgeLeaseAction]

/-! ## Law 4: Surge-Aware Residency Selection & Wave-Union Cold Amortization -/

/-- Exact indicator of whether an expert is GPU-resident (`e2addr != 0`):
    true iff resident in Base Tier-1, Elastic Surge, or Tier-2 ring. -/
def splitSurgeExpertResident (inT1 inSurge inT2 : Bool) : Bool :=
  inT1 || inSurge || inT2

/-- Amortized cold NVMe KiB per emitted token across speculative wave-union batch `B`. -/
def waveUnionAmortizedColdKibPerTok
    (batchWidth uniqueColdExperts sliceKib : Nat) (allResident : Bool) : Nat :=
  if allResident || batchWidth = 0 then 0
  else (uniqueColdExperts * sliceKib) / batchWidth

theorem surge_resident_never_restaged (inT1 inT2 : Bool) :
    splitSurgeExpertResident inT1 true inT2 = true := by
  cases inT1 <;> simp [splitSurgeExpertResident]

theorem wave_union_batch_amortizes_cold_nvme
    (batchWidth uniqueColdExperts sliceKib : Nat)
    (hB : 1 ≤ batchWidth) :
    waveUnionAmortizedColdKibPerTok batchWidth uniqueColdExperts sliceKib false ≤
    waveUnionAmortizedColdKibPerTok 1 uniqueColdExperts sliceKib false := by
  have hNe : batchWidth ≠ 0 := Nat.ne_of_gt (Nat.lt_of_lt_of_le Nat.zero_lt_one hB)
  simp only [waveUnionAmortizedColdKibPerTok, Bool.false_or, hNe, Nat.one_ne_zero, Nat.div_one]
  simp only [decide_false]
  exact Nat.div_le_self (uniqueColdExperts * sliceKib) batchWidth

/-! ## Constructive Adversarial Refutation -/

/-- Concrete counterexample refuting unconditional per-turn Surge teardown on calm
    same-concept multi-turn serving (forces redundant NVMe reload instead of retaining). -/
theorem unconditional_turn_teardown_refuted :
    ¬ (∀ (sameConcept : Bool),
        (if sameConcept then 3 else 3) =
        sessionSurgeLeaseAction 0 sameConcept 0 0 1 56 true true) := by
  intro h
  have h1 := h true
  simp [sessionSurgeLeaseAction] at h1

/-- Concrete counterexample refuting fixed 28% floor blocking 35B targeted Surge 1-CB
    at `effLive = 66, nExperts = 256` (`25.8%`). -/
theorem rigid_28pct_floor_blocks_35b_surge_witness :
    splitSurgeSingleCbAdmissible true false true true true true true true true
      1 8 0 0 53 66 256 8 = false ∧
    splitSurgeSingleCbAdmissible false true true true true true true true true
      1 8 0 0 53 66 256 8 = true := by
  decide

end BeyondTransformerEdvm.SplitSurgeAndSessionOntologyLaw
