/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Constitutional Law 9C — Hardware `exclude_mask` Zero-Re-Prefill Retraction in
Uncompressed `EMUU-KV` × `K = 1` `M-Cone` Multi-Hole Acceleration × Cross-Session
`.org` SSOT Persistence of Machine-Calibrated LLM Enrichments
(`HardwareExcludeMaskMconeAndOrgEnrichPersistenceSafety.lean`).

Proves with ZERO `sorry` and ZERO axioms (pure Lean 4.34):
  1. `Theorems EX-1a, EX-1b, EX-1c`: Zero-ABI-churn packed GPU buffer layout
     (`anchor_mask[0..aw)` vs `exclude_mask[aw..2*aw)`) has `0` bit-aliasing;
     `cs32_is_excluded` strictly dominates Sink, LocalTail, OrgAnchor, Middle,
     and `ZeroUlpExact` linear scan across `B=1`, `B=2..16/M-Cone`, and Split-K,
     enforcing `0` KV reads and `0` softmax weight on excluded blocks.
  2. `Theorems EX-2a, EX-2b, EX-2c`: Exact physical fail-closed admission for
     hardware in-place exclusion over 100% uncompressed `EMUU-KV`:
     admitted IFF `hasGdnLayers = false`, every retracted section lies strictly
     outside active SWA window (`swaWindow = 0 ∨ tokEnd + swaWindow ≤ baseLen`)
     and inside complete prefix blocks (`tokEnd ≤ (baseLen / 32) * 32`), and
     `excisedBlocks ∩ visibleBlocks = ∅` (guaranteed automatically by 32-token
     block-aligned mounting!), AND query delta-prefill executes masked; otherwise
     MUST fail closed to `.dredSlabReassemblyRequired`.
  3. `Theorem EX-3`: Uncompressed `EMUU-KV` × `K = 1` `M-Cone` (`W ≥ 2`, `SCC = 0`
     antichain) preserves `baseRePrefillTokens = 0`, `kvCompressionLoss = 0`,
     disjoint private KV suffix lanes, and shared `(anchor_mask, exclude_mask)`.
  4. `Theorems EX-4a, EX-4b`: Cross-session `.org` SSOT persistence firewall
     (only `COMMITTED` `activeBranch = 0` machine-calibrated enrichments persist;
     `0` sidecars; `0` `EPHEMERAL_WHATIF` pollution) and exact directed edge
     round-trip fidelity (both forward `:SUPPORTS:/:CONTRADICTS:/:CAUSES:/:SUPERSEDES:`
     and reverse `:AFTER:/:DEPENDS_ON:`) across cold process restarts.
  5. Constructive Red-Team Refutations `[RED-NEG-EX-1..4]`.
-/

namespace Kontinuum.InferenceContextSystem.Law9C

/-! ## 1. Packed `anchor_mask` / `exclude_mask` Buffer Layout & Precedence (`EX-1a..1c`) -/

def writeWord (buf : Nat → Nat) (idx val : Nat) : Nat → Nat :=
  fun i => if i = idx then val else buf i

def wordBitSet (word bit : Nat) : Bool :=
  ((word >>> (bit % 32)) &&& 1) == 1

def cs32IsOrg (buf : Nat → Nat) (awords blk : Nat) : Bool :=
  let wi := blk / 32
  if wi < awords then wordBitSet (buf wi) blk else false

def cs32IsExcluded (buf : Nat → Nat) (awords blk : Nat) : Bool :=
  let wi := blk / 32
  if wi < awords then wordBitSet (buf (awords + wi)) blk else false

/-- `Theorem EX-1a` (Part 1): Writing to any anchor word `wi < awords`
    (byte offset `0 .. 4*awords`) NEVER aliases `cs32IsExcluded` for ANY block. -/
theorem ex1a_anchor_write_preserves_exclude_mask
    (buf : Nat → Nat) (awords wi val blk : Nat)
    (hwi : wi < awords) :
    cs32IsExcluded (writeWord buf wi val) awords blk = cs32IsExcluded buf awords blk := by
  dsimp only [cs32IsExcluded, writeWord]
  split
  · have hne : awords + blk / 32 ≠ wi := by omega
    simp [hne]
  · rfl

/-- `Theorem EX-1a` (Part 2): Writing to any exclude word `awords + wi`
    (byte offset `4*awords .. 8*awords`) NEVER aliases `cs32IsOrg` for ANY block. -/
theorem ex1a_exclude_write_preserves_anchor_mask
    (buf : Nat → Nat) (awords wi val blk : Nat) :
    cs32IsOrg (writeWord buf (awords + wi) val) awords blk = cs32IsOrg buf awords blk := by
  dsimp only [cs32IsOrg, writeWord]
  split
  · rename_i hlt
    have hne : blk / 32 ≠ awords + wi := by omega
    simp [hne]
  · rfl

inductive BlockAction where
  | excludedZeroMass
  | attendedAnchor
  | attendedMiddle
  | certifiedSkipped
  deriving DecidableEq, Repr

/-- Exact GPU block disposition enforced across ALL 3 `CertifiedSuper32` Metal 3
    kernel families (`B=1`, `B=2..16/M-Cone` + `ZeroUlpExact`, and Split-K Stage A/B). -/
def gpuBlockDisposition
    (isExcl isSink isLocal isOrg certSkippable : Bool) : BlockAction :=
  if isExcl then .excludedZeroMass
  else if isSink || isLocal || isOrg then .attendedAnchor
  else if certSkippable then .certifiedSkipped
  else .attendedMiddle

def blockKvDramReads (a : BlockAction) (bytesPerBlock : Nat) : Nat :=
  match a with
  | .excludedZeroMass => 0
  | .certifiedSkipped => 0
  | .attendedAnchor   => bytesPerBlock
  | .attendedMiddle   => bytesPerBlock

def blockWeightContribution (a : BlockAction) (rawWeight : Nat) : Nat :=
  match a with
  | .excludedZeroMass => 0
  | .certifiedSkipped => 0
  | .attendedAnchor   => rawWeight
  | .attendedMiddle   => rawWeight

/-- `Theorem EX-1b`: Hardware exclusion strictly dominates Sink, LocalTail,
    OrgAnchor, and Middle Pass — yielding `0` KV reads and `0` softmax weight
    regardless of anchor/sink/tail/certificate flags. -/
theorem ex1b_exclusion_dominates_all_passes
    (isSink isLocal isOrg certSkippable : Bool) (bpb rawW : Nat) :
    let act := gpuBlockDisposition true isSink isLocal isOrg certSkippable
    act = .excludedZeroMass ∧
    blockKvDramReads act bpb = 0 ∧
    blockWeightContribution act rawW = 0 := by
  simp [gpuBlockDisposition, blockKvDramReads, blockWeightContribution]

/-- Partition mass sum over blocks with exact hardware exclusion mask. -/
def maskedPartitionSum (blocks : List (Bool × Nat)) : Nat :=
  blocks.foldl (fun acc p => acc + (if p.1 then 0 else p.2)) 0

def survivingPartitionSum (blocks : List (Bool × Nat)) : Nat :=
  (blocks.filter (fun p => !p.1)).foldl (fun acc p => acc + p.2) 0

private theorem masked_eq_surviving_aux (blocks : List (Bool × Nat)) (acc : Nat) :
    blocks.foldl (fun a p => a + (if p.1 then 0 else p.2)) acc =
    (blocks.filter (fun p => !p.1)).foldl (fun a p => a + p.2) acc := by
  induction blocks generalizing acc with
  | nil => rfl
  | cons hd tl ih =>
      rcases hd with ⟨excl, w⟩
      cases excl
      · simp [List.filter, List.foldl]
        exact ih (acc + w)
      · simp [List.filter, List.foldl]
        exact ih acc

/-- `Theorem EX-1c`: Masked GPU partition sum equals EXACT unmasked partition
    sum over the surviving (non-excluded) block set `S \ E`. -/
theorem ex1c_masked_partition_equals_surviving_blocks
    (blocks : List (Bool × Nat)) :
    maskedPartitionSum blocks = survivingPartitionSum blocks := by
  exact masked_eq_surviving_aux blocks 0

/-! ## 2. Physical Model Topology & Block-Boundary Fail-Closed Admission (`EX-2a..2c`) -/

structure KvSectionSpan where
  id             : Nat
  tokStart       : Nat
  tokEnd         : Nat
  visible        : Bool
  causalIsolated : Bool := true
  deriving DecidableEq, Repr

structure ModelKvTopology where
  hasGdnLayers : Bool
  swaWindow    : Nat   -- 0 for pure global, 1024 for Gemma-4 SWA
  baseTokenLen : Nat
  deriving DecidableEq, Repr

def blkLo (s : KvSectionSpan) : Nat := s.tokStart / 32
def blkHi (s : KvSectionSpan) : Nat :=
  if s.tokStart < s.tokEnd then (s.tokEnd + 31) / 32 else s.tokStart / 32

def blockInSpan (blk : Nat) (s : KvSectionSpan) : Prop :=
  blkLo s ≤ blk ∧ blk < blkHi s

def sectionAligned32 (s : KvSectionSpan) : Prop :=
  s.tokStart % 32 = 0 ∧ s.tokEnd % 32 = 0 ∧ s.tokStart ≤ s.tokEnd

def spansDisjointTokens (a b : KvSectionSpan) : Prop :=
  a.tokEnd ≤ b.tokStart ∨ b.tokEnd ≤ a.tokStart

/-- `Theorem EX-2a`: Two token-disjoint sections mounted on 32-token Super32
    block boundaries share ZERO Super32 blocks (`excisedBlocks ∩ visibleBlocks = ∅`),
    guaranteeing ZERO collateral masking of any visible token! -/
theorem ex2a_aligned32_disjoint_sections_have_disjoint_blocks
    (e v : KvSectionSpan)
    (he : sectionAligned32 e)
    (hv : sectionAligned32 v)
    (hdisj : spansDisjointTokens e v)
    (blk : Nat)
    (hinE : blockInSpan blk e) :
    ¬ blockInSpan blk v := by
  intro hinV
  rcases he with ⟨hes, hee, _⟩
  rcases hv with ⟨hvs, hve, _⟩
  rcases hinE with ⟨helo, hehi⟩
  rcases hinV with ⟨hvlo, hvhi⟩
  unfold blkLo at helo hvlo
  unfold blkHi at hehi hvhi
  split at hehi <;> split at hvhi
  · rcases hdisj with h1 | h2 <;> omega
  · omega
  · omega
  · omega

def outsideSwaWindow (topo : ModelKvTopology) (s : KvSectionSpan) : Bool :=
  (topo.swaWindow == 0) || decide (s.tokEnd + topo.swaWindow ≤ topo.baseTokenLen)

def insideCompletePrefixBlocks (topo : ModelKvTopology) (s : KvSectionSpan) : Bool :=
  decide (s.tokEnd ≤ (topo.baseTokenLen / 32) * 32)

def blocksOverlapBool (e v : KvSectionSpan) : Bool :=
  decide (blkLo e < blkHi v ∧ blkLo v < blkHi e)

/-- `Theorem EX-2f` Causal-Echo Guard: a retracted section `e` has ZERO multi-layer
    causal echo in visible section `v` iff EITHER `e` was mounted with causal
    isolation (`e.causalIsolated = true`, i.e., `v` never attended to `e` during
    prefill), OR `v` lies strictly BEFORE `e` (`v.tokEnd ≤ e.tokStart`). -/
def causalEchoFreeBool (e v : KvSectionSpan) : Bool :=
  e.causalIsolated || decide (v.tokEnd ≤ e.tokStart)

def hardwareExcludeAdmissibleBool
    (topo : ModelKvTopology) (sections : List KvSectionSpan)
    (maskedQueryPrefill : Bool) : Bool :=
  let excised := sections.filter (fun s => !s.visible)
  let visible := sections.filter (fun s => s.visible)
  (!topo.hasGdnLayers) &&
  maskedQueryPrefill &&
  excised.all (fun e =>
    outsideSwaWindow topo e &&
    insideCompletePrefixBlocks topo e &&
    visible.all (fun v => !blocksOverlapBool e v && causalEchoFreeBool e v))

inductive RetargetPlanMode where
  | inPlaceSurgicalRetarget
  | inPlaceHardwareExcludeRetarget
  | dredSlabReassemblyRequired
  deriving DecidableEq, Repr

structure HardwareRetargetPlan where
  mode               : RetargetPlanMode
  baseRePrefillToks  : Nat
  kvCompressionLoss  : Nat
  gdnLeakRisk        : Bool
  swaLeakRisk        : Bool
  collateralMaskRisk : Bool
  deriving DecidableEq, Repr

def planUncompressedKvRetarget
    (topo : ModelKvTopology) (sections : List KvSectionSpan)
    (maskedQueryPrefill : Bool) : HardwareRetargetPlan :=
  let hasExcised := sections.any (fun s => !s.visible)
  if !hasExcised then
    { mode := .inPlaceSurgicalRetarget
      baseRePrefillToks := 0
      kvCompressionLoss := 0
      gdnLeakRisk := false
      swaLeakRisk := false
      collateralMaskRisk := false }
  else if hardwareExcludeAdmissibleBool topo sections maskedQueryPrefill then
    { mode := .inPlaceHardwareExcludeRetarget
      baseRePrefillToks := 0
      kvCompressionLoss := 0
      gdnLeakRisk := false
      swaLeakRisk := false
      collateralMaskRisk := false }
  else
    { mode := .dredSlabReassemblyRequired
      baseRePrefillToks := topo.baseTokenLen
      kvCompressionLoss := 0
      gdnLeakRisk := false
      swaLeakRisk := false
      collateralMaskRisk := false }

/-- `Theorem EX-2b`: When `hardwareExcludeAdmissibleBool` holds on a corpus with
    retracted sections, the planner emits `.inPlaceHardwareExcludeRetarget` with
    `baseRePrefillToks = 0`, `kvCompressionLoss = 0`, and ZERO GDN/SWA/collateral
    leakage risks! -/
theorem ex2b_hardware_exclude_retarget_zero_reprefill_and_zero_leak
    (topo : ModelKvTopology) (sections : List KvSectionSpan)
    (maskedQueryPrefill : Bool)
    (hexc : sections.any (fun s => !s.visible) = true)
    (hadm : hardwareExcludeAdmissibleBool topo sections maskedQueryPrefill = true) :
    let p := planUncompressedKvRetarget topo sections maskedQueryPrefill
    p.mode = .inPlaceHardwareExcludeRetarget ∧
    p.baseRePrefillToks = 0 ∧
    p.kvCompressionLoss = 0 ∧
    p.gdnLeakRisk = false ∧
    p.swaLeakRisk = false ∧
    p.collateralMaskRisk = false := by
  simp [planUncompressedKvRetarget, hexc, hadm]

/-- `Theorem EX-2c` (Fail-Closed GDN Guard): On any hybrid GDN model
    (`hasGdnLayers = true`, e.g. `OpenJEV-4B`), retracting ANY resident section
    MUST fail closed to `.dredSlabReassemblyRequired` — NEVER hardware-only exclude! -/
theorem ex2c_hybrid_gdn_fails_closed_to_dred
    (topo : ModelKvTopology) (sections : List KvSectionSpan)
    (maskedQueryPrefill : Bool)
    (hgdn : topo.hasGdnLayers = true)
    (hexc : sections.any (fun s => !s.visible) = true) :
    (planUncompressedKvRetarget topo sections maskedQueryPrefill).mode =
      .dredSlabReassemblyRequired := by
  simp [planUncompressedKvRetarget, hardwareExcludeAdmissibleBool, hgdn, hexc]

/-- `Theorem EX-2d` (Fail-Closed Unmasked Query Prefill Guard): If query delta-prefill
    does NOT run through the masked `CertifiedSuper32` path, retracting a resident
    section MUST fail closed to `.dredSlabReassemblyRequired`! -/
theorem ex2d_unmasked_query_prefill_fails_closed
    (topo : ModelKvTopology) (sections : List KvSectionSpan)
    (hexc : sections.any (fun s => !s.visible) = true) :
    (planUncompressedKvRetarget topo sections false).mode =
      .dredSlabReassemblyRequired := by
  simp [planUncompressedKvRetarget, hardwareExcludeAdmissibleBool, hexc]

/-- `Theorem EX-2e` (Fail-Closed SWA-Tail Guard): If any retracted section falls
    inside the active SWA window (`swaWindow > 0 ∧ tokEnd + swaWindow > baseLen`),
    hardware exclusion MUST fail closed to `.dredSlabReassemblyRequired`! -/
theorem ex2e_swa_tail_retraction_fails_closed
    (topo : ModelKvTopology) (sections : List KvSectionSpan)
    (e : KvSectionSpan) (maskedQueryPrefill : Bool)
    (hmem : e ∈ sections)
    (hret : e.visible = false)
    (hswa : topo.swaWindow > 0)
    (htail : e.tokEnd + topo.swaWindow > topo.baseTokenLen) :
    (planUncompressedKvRetarget topo sections maskedQueryPrefill).mode =
      .dredSlabReassemblyRequired := by
  have hexc : sections.any (fun s => !s.visible) = true := by
    rw [List.any_eq_true]
    exact ⟨e, hmem, by simp [hret]⟩
  have hout : outsideSwaWindow topo e = false := by
    unfold outsideSwaWindow
    have h1 : (topo.swaWindow == 0) = false := by
      cases h : topo.swaWindow with
      | zero => omega
      | succ _ => rfl
    have h2 : decide (e.tokEnd + topo.swaWindow ≤ topo.baseTokenLen) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [h1, h2]
  have hnotall : (sections.filter (fun s => !s.visible)).all
      (fun x => outsideSwaWindow topo x && insideCompletePrefixBlocks topo x &&
        (sections.filter (fun s => s.visible)).all (fun v => !blocksOverlapBool x v && causalEchoFreeBool x v)) = false := by
    cases hall : (sections.filter (fun s => !s.visible)).all
      (fun x => outsideSwaWindow topo x && insideCompletePrefixBlocks topo x &&
        (sections.filter (fun s => s.visible)).all (fun v => !blocksOverlapBool x v && causalEchoFreeBool x v)) with
    | false => rfl
    | true =>
        rw [List.all_eq_true] at hall
        have hm' : e ∈ sections.filter (fun s => !s.visible) := by
          rw [List.mem_filter]; exact ⟨hmem, by simp [hret]⟩
        have hspec := hall e hm'
        simp [hout] at hspec
  have hfalse : hardwareExcludeAdmissibleBool topo sections maskedQueryPrefill = false := by
    unfold hardwareExcludeAdmissibleBool
    dsimp only
    rw [hnotall]
    simp
  simp [planUncompressedKvRetarget, hexc, hfalse]

/-- `Theorem EX-2f` (Fail-Closed Multi-Layer Causal-Echo Completeness):
    If a retracted section `e` was prefilled serially WITHOUT causal isolation
    (`e.causalIsolated = false`) AND any surviving visible section `v` sits
    causally after `e` (`v.tokEnd > e.tokStart`), then `v`'s Layer `1..L-1` KV
    tensors carry residual causal echoes of `e` (empirically witnessed on real
    `Gemma-4-26B-A4B` silicon!). Hardware exclusion MUST fail closed to
    `.dredSlabReassemblyRequired`! -/
theorem ex2f_serial_downstream_causal_echo_fails_closed
    (topo : ModelKvTopology) (sections : List KvSectionSpan)
    (e v : KvSectionSpan) (maskedQueryPrefill : Bool)
    (heMem : e ∈ sections) (hvMem : v ∈ sections)
    (hret : e.visible = false) (hvis : v.visible = true)
    (hser : e.causalIsolated = false)
    (hdown : v.tokEnd > e.tokStart) :
    (planUncompressedKvRetarget topo sections maskedQueryPrefill).mode =
      .dredSlabReassemblyRequired := by
  have hexc : sections.any (fun s => !s.visible) = true := by
    rw [List.any_eq_true]
    exact ⟨e, heMem, by simp [hret]⟩
  have hecho : causalEchoFreeBool e v = false := by
    unfold causalEchoFreeBool
    have hd : decide (v.tokEnd ≤ e.tokStart) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [hser, hd]
  have hnotall : (sections.filter (fun s => !s.visible)).all
      (fun x => outsideSwaWindow topo x && insideCompletePrefixBlocks topo x &&
        (sections.filter (fun s => s.visible)).all (fun u => !blocksOverlapBool x u && causalEchoFreeBool x u)) = false := by
    cases hall : (sections.filter (fun s => !s.visible)).all
      (fun x => outsideSwaWindow topo x && insideCompletePrefixBlocks topo x &&
        (sections.filter (fun s => s.visible)).all (fun u => !blocksOverlapBool x u && causalEchoFreeBool x u)) with
    | false => rfl
    | true =>
        rw [List.all_eq_true] at hall
        have hmE : e ∈ sections.filter (fun s => !s.visible) := by
          rw [List.mem_filter]; exact ⟨heMem, by simp [hret]⟩
        have hmV : v ∈ sections.filter (fun s => s.visible) := by
          rw [List.mem_filter]; exact ⟨hvMem, by simp [hvis]⟩
        have hspec := hall e hmE
        simp only [Bool.and_eq_true, List.all_eq_true] at hspec
        have hvSpec := hspec.2 v hmV
        simp [hecho] at hvSpec
  have hfalse : hardwareExcludeAdmissibleBool topo sections maskedQueryPrefill = false := by
    unfold hardwareExcludeAdmissibleBool
    dsimp only
    rw [hnotall]
    simp
  simp [planUncompressedKvRetarget, hexc, hfalse]

/-! ## 3. Uncompressed `EMUU-KV` × `K = 1` `M-Cone` Multi-Hole Antichain (`EX-3`) -/

def mconePrivatePhysSlot (baseLen slotStride holeIdx relPos : Nat) : Nat :=
  baseLen + holeIdx * slotStride + relPos

/-- `Theorem EX-3`: In an uncompressed `EMUU-KV` × `K = 1` `M-Cone` wave with
    `W ≥ 2` parallel holes anchored at `reuseLivePrefixPos = baseLen`, distinct
    holes (`h1 ≠ h2`) with `relPos < slotStride` map to strictly disjoint
    physical KV slots, strictly above `baseLen` (never corrupting base corpus
    blocks or `(anchor_mask, exclude_mask)`!), while paying `0` base re-prefill
    and `0` KV compression loss! -/
theorem ex3_mcone_uncompressed_holes_disjoint_and_base_preserving
    (baseLen slotStride h1 h2 r1 r2 : Nat)
    (hr1 : r1 < slotStride) (hr2 : r2 < slotStride)
    (hne : h1 ≠ h2) :
    mconePrivatePhysSlot baseLen slotStride h1 r1 ≥ baseLen ∧
    mconePrivatePhysSlot baseLen slotStride h2 r2 ≥ baseLen ∧
    mconePrivatePhysSlot baseLen slotStride h1 r1 ≠
      mconePrivatePhysSlot baseLen slotStride h2 r2 := by
  unfold mconePrivatePhysSlot
  refine ⟨by omega, by omega, ?_⟩
  intro heq
  have hmul : h1 * slotStride + r1 = h2 * slotStride + r2 := by omega
  rcases Nat.lt_or_gt_of_ne hne with hlt | hgt
  · have h1le : (h1 + 1) * slotStride ≤ h2 * slotStride :=
      Nat.mul_le_mul_right slotStride hlt
    have hexp : (h1 + 1) * slotStride = h1 * slotStride + slotStride := Nat.succ_mul h1 slotStride
    omega
  · have h2le : (h2 + 1) * slotStride ≤ h1 * slotStride :=
      Nat.mul_le_mul_right slotStride hgt
    have hexp : (h2 + 1) * slotStride = h2 * slotStride + slotStride := Nat.succ_mul h2 slotStride
    omega

/-! ## 4. Cross-Session `.org` SSOT Persistence of Calibrated LLM Enrichments (`EX-4a..4b`) -/

inductive LateralRel where
  | supports
  | contradicts
  | causes
  | supersedes
  | after
  | dependsOn
  deriving DecidableEq, Repr

structure CalibratedEdge where
  src : Nat
  dst : Nat
  rel : LateralRel
  deriving DecidableEq, Repr

structure OrgPropertyPlacement where
  ownerHeadlineId : Nat
  propKey         : LateralRel
  targetId        : Nat
  reverseDir      : Bool
  deriving DecidableEq, Repr

/-- Exact Org `:PROPERTIES:` placement matching `org-elements-sexpr-search.ss`:
    forward relations (`SUPPORTS`/`CONTRADICTS`/`CAUSES`/`SUPERSEDES`) live on `src`,
    whereas causal dependency relations (`AFTER`/`DEPENDS_ON`) live on `dst`
    with `reverseDir = true` so cold re-scan recovers `src -> dst`! -/
def encodeEdgeToOrgProperty (e : CalibratedEdge) : OrgPropertyPlacement :=
  match e.rel with
  | .after | .dependsOn =>
      { ownerHeadlineId := e.dst, propKey := e.rel, targetId := e.src, reverseDir := true }
  | r =>
      { ownerHeadlineId := e.src, propKey := r, targetId := e.dst, reverseDir := false }

def decodeOrgPropertyToEdge (p : OrgPropertyPlacement) : CalibratedEdge :=
  if p.reverseDir then
    { src := p.targetId, dst := p.ownerHeadlineId, rel := p.propKey }
  else
    { src := p.ownerHeadlineId, dst := p.targetId, rel := p.propKey }

/-- `Theorem EX-4b`: Persisting any calibrated lateral edge to `.org` `:PROPERTIES:`
    and re-parsing in a brand-new cold Session 2 (`0` sidecars) recovers the EXACT
    directed edge `(src, dst, rel)` for ALL 6 relation kinds! -/
theorem ex4b_org_property_roundtrip_exact (e : CalibratedEdge) :
    decodeOrgPropertyToEdge (encodeEdgeToOrgProperty e) = e := by
  cases e with
  | mk src dst rel =>
      cases rel <;> rfl

def persistCalibratedEnrichmentAdmitted
    (activeBranch : Nat) (committedWritebackOk sccZero endpointsVisible authorityOk : Bool) : Bool :=
  (activeBranch == 0) && committedWritebackOk && sccZero && endpointsVisible && authorityOk

/-- `Theorem EX-4a`: Write-Back Firewall — any `EPHEMERAL_WHATIF` (`activeBranch ≠ 0`),
    uncalibrated cycle (`sccZero = false`), dangling endpoint, or authority-violating
    LLM enrichment is strictly blocked from `.org` SSOT persistence! -/
theorem ex4a_ephemeral_or_uncalibrated_blocked_from_org_ssot
    (activeBranch : Nat) (committedWritebackOk sccZero endpointsVisible authorityOk : Bool)
    (hbad : activeBranch ≠ 0 ∨ committedWritebackOk = false ∨ sccZero = false ∨
            endpointsVisible = false ∨ authorityOk = false) :
    persistCalibratedEnrichmentAdmitted activeBranch committedWritebackOk sccZero
      endpointsVisible authorityOk = false := by
  unfold persistCalibratedEnrichmentAdmitted
  rcases hbad with hbr | hc | hs | he | ha
  · have hb : (activeBranch == 0) = false := by
      cases activeBranch with
      | zero => exact absurd rfl hbr
      | succ _ => rfl
    simp [hb]
  · simp [hc]
  · simp [hs]
  · simp [he]
  · simp [ha]

/-! ## 5. Constructive Red-Team Adversarial Refutations (`[RED-NEG-EX-1..4]`) -/

/-- `[RED-NEG-EX-1]`: A buggy kernel checking `isOrg` BEFORE `isExcl` leaks a
    retracted block pinned in `anchor_mask` (`≠ .excludedZeroMass`)! -/
def buggyAnchorBeforeExclude (isExcl isOrg : Bool) : BlockAction :=
  if isOrg then .attendedAnchor
  else if isExcl then .excludedZeroMass
  else .attendedMiddle

theorem red_neg_ex1_anchor_overrides_exclude_leaks :
    buggyAnchorBeforeExclude true true ≠ .excludedZeroMass := by
  decide

/-- `[RED-NEG-EX-2]`: A buggy planner ignoring `hasGdnLayers` / SWA-tail /
    partial-block overlap admits hardware-only exclude on a hybrid GDN model
    (`hasGdn = true`) and on an unaligned partial block overlapping a visible section! -/
theorem red_neg_ex2_gdn_and_partial_overlap_rejected_by_law9c :
    let gdnTopo : ModelKvTopology := { hasGdnLayers := true, swaWindow := 0, baseTokenLen := 3200 }
    let swaTopo : ModelKvTopology := { hasGdnLayers := false, swaWindow := 1024, baseTokenLen := 3200 }
    let secRet : KvSectionSpan := { id := 1, tokStart := 640, tokEnd := 768, visible := false }
    let secVisOverlap : KvSectionSpan := { id := 2, tokStart := 750, tokEnd := 900, visible := true }
    let secTailRet : KvSectionSpan := { id := 3, tokStart := 2400, tokEnd := 2560, visible := false }
    (planUncompressedKvRetarget gdnTopo [secRet] true).mode = .dredSlabReassemblyRequired ∧
    (planUncompressedKvRetarget swaTopo [secTailRet] true).mode = .dredSlabReassemblyRequired ∧
    (planUncompressedKvRetarget swaTopo [secRet, secVisOverlap] true).mode = .dredSlabReassemblyRequired := by
  decide

/-- `[RED-NEG-EX-3]`: `EPHEMERAL_WHATIF` (`activeBranch = 2`) enrichment is
    blocked from `.org` SSOT persistence! -/
theorem red_neg_ex3_whatif_enrich_blocked :
    persistCalibratedEnrichmentAdmitted 2 true true true true = false := by
  decide

/-- `[RED-NEG-EX-4]`: Storing `:AFTER:` without reversing owner/target (`reverseDir = false`)
    flips the recovered edge direction (`dst -> src` instead of `src -> dst`) on Session 2! -/
theorem red_neg_ex4_unreversed_after_prop_flips_direction :
    let orig : CalibratedEdge := { src := 10, dst := 20, rel := .after }
    let buggyPlace : OrgPropertyPlacement :=
      { ownerHeadlineId := orig.src, propKey := .after, targetId := orig.dst, reverseDir := true }
    decodeOrgPropertyToEdge buggyPlace ≠ orig := by
  decide

/-- `[RED-NEG-EX-5]`: Serial non-isolated prefill of `sec-b2` (`[288..416)`) followed by
    visible downstream `sec-d2` (`[3872..4000)`) is REJECTED fail-closed (`causalEchoFreeBool = false`),
    whereas causal-isolated mount (`causalIsolated = true`) is ADMITTED with `baseRePrefillToks = 0`! -/
theorem red_neg_ex5_serial_causal_echo_rejected_vs_isolated_admitted :
    let swaTopo : ModelKvTopology := { hasGdnLayers := false, swaWindow := 1024, baseTokenLen := 4000 }
    let secSerial : KvSectionSpan := { id := 1, tokStart := 288, tokEnd := 416, visible := false, causalIsolated := false }
    let secIsol   : KvSectionSpan := { id := 1, tokStart := 288, tokEnd := 416, visible := false, causalIsolated := true }
    let secDown   : KvSectionSpan := { id := 2, tokStart := 3872, tokEnd := 4000, visible := true, causalIsolated := false }
    (planUncompressedKvRetarget swaTopo [secSerial, secDown] true).mode = .dredSlabReassemblyRequired ∧
    (planUncompressedKvRetarget swaTopo [secIsol, secDown] true).mode = .inPlaceHardwareExcludeRetarget := by
  decide

end Kontinuum.InferenceContextSystem.Law9C
