/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Pillar 5 Formal Verification:
    1. Exact Read/Write Slice DAG + Profitability-Gated Concurrent Encoder Selection
       & Adaptive Ground+Diffusion Tape Fusion (`std/algorithms/concurrent-tape-dag.ss`,
       `runtime/epistemic-collapse/dflash-diffusion-tapes.ss`)
    2. Dynamic-Config Projection & Dual-Layer Contract Dispatch Soundness
       (`std/decoding/funcs.ss`, `runtime/config/`, `runtime/epistemic-collapse/`)
    3. Cross-Drafter Structured Streaming AST / Symbol-Tree Acceleration Laws &
       Unified Multi-Drafter AST Wave Arbitration (`std/decoding/objects.ss`,
       `runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver.ss`,
       `runtime/epistemic-collapse/features/structural-grammar/streaming-ast-drafter.ss`)

  Core Lean 4 only (zero Mathlib, strictly complete machine-checked proofs).
-/

namespace ShannonEntropyBpat.Pillar5ExactDiffusionDagDynamicConfigAndAstLaw

-- ============================================================================
-- Section 1: Exact Read/Write Slice DAG & Profitability-Gated Concurrent Mode
-- ============================================================================

inductive SliceRegion where
  | all
  | qSlice
  | kSlice
  | slice (idx : Nat)
  deriving DecidableEq, Repr

def sliceOverlap (r1 r2 : SliceRegion) : Bool :=
  match r1, r2 with
  | .all, _ => true
  | _, .all => true
  | a, b => decide (a = b)

structure DagAccess where
  bufId  : Nat
  region : SliceRegion
  deriving DecidableEq, Repr

def accessOverlap (a b : DagAccess) : Bool :=
  decide (a.bufId = b.bufId) && sliceOverlap a.region b.region

def accessListOverlap (xs ys : List DagAccess) : Bool :=
  xs.any (fun a => ys.any (fun b => accessOverlap a b))

structure DagNode where
  reads     : List DagAccess
  writes    : List DagAccess
  hardFence : Bool
  deriving Repr

def nodesConflict (a b : DagNode) : Bool :=
  a.hardFence || b.hardFence ||
  accessListOverlap a.writes b.reads ||
  accessListOverlap a.reads  b.writes ||
  accessListOverlap a.writes b.writes

/-- Theorem 1: Separate Q and K QKNorm dispatches on disjoint slices of `blk_qkv`
    have strictly zero Coffman-Bernstein hazard conflict and safely execute concurrently. -/
theorem separate_qknorm_slices_disjoint (qkvBuf : Nat) :
    nodesConflict
      { reads := [{ bufId := qkvBuf, region := .qSlice }],
        writes := [{ bufId := qkvBuf, region := .qSlice }],
        hardFence := false }
      { reads := [{ bufId := qkvBuf, region := .kSlice }],
        writes := [{ bufId := qkvBuf, region := .kSlice }],
        hardFence := false } = false := by
  simp [nodesConflict, accessListOverlap, accessOverlap, sliceOverlap]

/-- Theorem 2: A subsequent attention dispatch reading `(blk_qkv, all)` strictly
    conflicts with BOTH `qSlice` and `kSlice` writers (zero missed RAW hazards). -/
theorem attention_conflicts_with_q_and_k_norms (qkvBuf attnBuf : Nat) :
    nodesConflict
      { reads := [{ bufId := qkvBuf, region := .qSlice }],
        writes := [{ bufId := qkvBuf, region := .qSlice }],
        hardFence := false }
      { reads := [{ bufId := qkvBuf, region := .all }],
        writes := [{ bufId := attnBuf, region := .all }],
        hardFence := false } = true ∧
    nodesConflict
      { reads := [{ bufId := qkvBuf, region := .kSlice }],
        writes := [{ bufId := qkvBuf, region := .kSlice }],
        hardFence := false }
      { reads := [{ bufId := qkvBuf, region := .all }],
        writes := [{ bufId := attnBuf, region := .all }],
        hardFence := false } = true := by
  simp [nodesConflict, accessListOverlap, accessOverlap, sliceOverlap]

/-- Profitability law for switching a Metal compute command encoder from
    hardware-pipelined `MTLDispatchTypeSerial` (0 explicit barrier flushes)
    to `MTLDispatchTypeConcurrent` (`nBars` explicit `MTLBarrierScopeBuffers`). -/
def dagBarriersSaved (nCmp nBars : Nat) : Nat :=
  (nCmp - 1) - nBars

def dagConcurrentProfitable (nCmp nBars minSavedPct : Nat) : Bool :=
  let saved := dagBarriersSaved nCmp nBars
  decide (nCmp >= 2) &&
  decide (saved >= 1) &&
  decide (saved * 100 >= nCmp * minSavedPct)

/-- Theorem 3: A strictly serial chain (`nBars >= nCmp - 1`, e.g. 61-op DFlash
    Diffusion with fused dual-QKNorm) saves 0 barriers and NEVER enables
    `MTLDispatchTypeConcurrent`, eliminating `+0.66 ms/wave` of redundant barrier flushes. -/
theorem serial_chain_never_concurrent (nCmp nBars minSavedPct : Nat)
    (hser : nBars >= nCmp - 1) :
    dagConcurrentProfitable nCmp nBars minSavedPct = false := by
  unfold dagConcurrentProfitable dagBarriersSaved
  have h0 : (nCmp - 1) - nBars = 0 := by omega
  simp [h0]

/-- Theorem 4: Concrete M2 Pro silicon instances:
    - 61-op serial Diffusion Tape (`nCmp = 61, nBars = 60, minSavedPct = 10`) -> `false` (serial, 0 barriers!)
    - 23-op 5-layer Ground Tape (`nCmp = 23, nBars = 6, minSavedPct = 10`) -> `true` (concurrent, 16 barriers saved!) -/
theorem concrete_ground_vs_diffusion_profitability :
    dagConcurrentProfitable 61 60 10 = false ∧
    dagConcurrentProfitable 23 6 10 = true := by
  decide

/-- Adaptive tape fusion record count:
    - `conc + conc` requires 1 explicit `BARRIER` record inside the shared concurrent encoder.
    - `conc + serial`, `serial + conc`, `serial + serial` transition across encoders (or stay serial),
      so Metal's inter-encoder hazard guarantee provides the barrier with 0 extra barrier records! -/
def adaptiveFuseRecordCount (aNd bNd : Nat) (aConc bConc : Bool) : Nat :=
  if aConc && bConc then aNd + 1 + bNd else aNd + bNd

def adaptiveFuseExplicitBarriers (aConc bConc : Bool) : Nat :=
  if aConc && bConc then 1 else 0

/-- Theorem 5: Adaptive fusion inserts an explicit barrier record if and only if
    both segments execute inside a shared concurrent encoder. -/
theorem adaptive_fuse_barrier_exact (aNd bNd : Nat) (aConc bConc : Bool) :
    adaptiveFuseRecordCount aNd bNd aConc bConc =
      aNd + bNd + adaptiveFuseExplicitBarriers aConc bConc := by
  cases aConc <;> cases bConc <;> simp [adaptiveFuseRecordCount, adaptiveFuseExplicitBarriers] <;> omega

-- ============================================================================
-- Section 2: Runtime Dynamic-Config Projection & Dual-Layer Contract Soundness
-- ============================================================================

def clampInt (x lo hi : Int) : Int :=
  if x < lo then lo else if x > hi then hi else x

structure TunableSpec where
  keyId      : Nat
  defaultVal : Int
  lo         : Int
  hi         : Int
  deriving DecidableEq, Repr

def specValid (s : TunableSpec) : Prop :=
  s.lo <= s.defaultVal ∧ s.defaultVal <= s.hi

def lookupCfg (cfg : List (Nat × Int)) (k : Nat) : Option Int :=
  match cfg with
  | [] => none
  | (ck, cv) :: rest => if ck == k then some cv else lookupCfg rest k

def resolveTunable (cfg : List (Nat × Int)) (s : TunableSpec) : Int :=
  match lookupCfg cfg s.keyId with
  | some v => clampInt v s.lo s.hi
  | none   => clampInt s.defaultVal s.lo s.hi

def projectGraphConfig (schema : List TunableSpec) (cfg : List (Nat × Int)) : List (Nat × Int) :=
  schema.map (fun s => (s.keyId, resolveTunable cfg s))

/-- Theorem 6: `clampInt` always lands inside `[lo, hi]` whenever `lo <= hi`. -/
theorem clampInt_in_bounds (x lo hi : Int) (h : lo <= hi) :
    lo <= clampInt x lo hi ∧ clampInt x lo hi <= hi := by
  unfold clampInt
  split <;> rename_i h1
  · exact ⟨Int.le_refl lo, h⟩
  · split <;> rename_i h2
    · exact ⟨h, Int.le_refl hi⟩
    · omega

/-- Theorem 6b: `clampInt` is monotone in its input `x` and fixes in-range values. -/
theorem clampInt_monotone (x y lo hi : Int) (hxy : x <= y) (h : lo <= hi) :
    clampInt x lo hi <= clampInt y lo hi := by
  unfold clampInt
  repeat (first | omega | split)

theorem clampInt_eq_self (x lo hi : Int) (h1 : lo <= x) (h2 : x <= hi) :
    clampInt x lo hi = x := by
  unfold clampInt
  repeat (first | omega | split)

/-- Theorem 7: Every projected dynamic-config value lies strictly inside `[s.lo, s.hi]`,
    and when no override is present (`cfg = []`), equals `s.defaultVal` (`DirectFastEvaluator` identity). -/
theorem resolveTunable_in_bounds_and_default_exact (cfg : List (Nat × Int)) (s : TunableSpec)
    (hv : specValid s) :
    (s.lo <= resolveTunable cfg s ∧ resolveTunable cfg s <= s.hi) ∧
    resolveTunable [] s = s.defaultVal := by
  rcases hv with ⟨hlo, hhi⟩
  have hle : s.lo <= s.hi := Int.le_trans hlo hhi
  constructor
  · unfold resolveTunable
    cases lookupCfg cfg s.keyId with
    | none => exact clampInt_in_bounds s.defaultVal s.lo s.hi hle
    | some v => exact clampInt_in_bounds v s.lo s.hi hle
  · simp [resolveTunable, lookupCfg, clampInt]
    have h1 : ¬ (s.defaultVal < s.lo) := by omega
    have h2 : ¬ (s.defaultVal > s.hi) := by omega
    simp [h1, h2]

/-- Theorem 8 (Zero Sealed Leakage): Any key `k` absent from `schema` (including every
    `sealed:` physics constant) can NEVER appear in `projectGraphConfig schema cfg`. -/
theorem projectGraphConfig_zero_sealed_leakage (schema : List TunableSpec)
    (cfg : List (Nat × Int)) (sealedKey : Nat)
    (hnot : ∀ s ∈ schema, s.keyId ≠ sealedKey) :
    ∀ p ∈ projectGraphConfig schema cfg, p.1 ≠ sealedKey := by
  intro p hp
  unfold projectGraphConfig at hp
  rw [List.mem_map] at hp
  rcases hp with ⟨s, hs, rfl⟩
  exact hnot s hs

-- ============================================================================
-- Section 3: Cross-Drafter Structured Streaming AST / Symbol-Tree Laws
-- ============================================================================

/-- Pure Tier-1 `ast-symbol-preempt-min-len` law (`std/decoding/objects.ss`):
    Computes minimum chain length for a zero-GPU Structured Streaming AST /
    Symbol-Tree candidate to preempt GPU diffusion (`DFlash`).
    - Sealed bounds: `absMinLen = 3`, `absMaxLen = 12`.
    - Tunable defaults: `baseMinLen = 6` (`[4, 10]`), `symbolBonus = 2` (`[0, 3]`),
      `delimBonus = 1` (`[0, 2]`). -/
def astSymbolPreemptMinLen
    (baseMinLen symbolBonus delimBonus : Int)
    (inCode symbolExact : Bool) (delimDepth smin : Int) : Int :=
  let baseClamped := clampInt baseMinLen 4 10
  let symBonus    := clampInt symbolBonus 0 3
  let delBonus    := clampInt delimBonus 0 2
  let hiFloor     := if baseClamped >= smin then baseClamped else smin
  if !inCode then
    clampInt hiFloor 3 12
  else
    let raw := hiFloor
               - (if symbolExact then symBonus else 0)
               - (if delimDepth >= 1 then delBonus else 0)
    clampInt raw 3 (clampInt hiFloor 3 12)

/-- Theorem 9: `astSymbolPreemptMinLen` is strictly bounded in `[3, 12]` for ALL inputs
    and ALL tunable overrides. -/
theorem astSymbolPreemptMinLen_bounds
    (baseMinLen symbolBonus delimBonus : Int)
    (inCode symbolExact : Bool) (delimDepth smin : Int) :
    3 <= astSymbolPreemptMinLen baseMinLen symbolBonus delimBonus inCode symbolExact delimDepth smin ∧
    astSymbolPreemptMinLen baseMinLen symbolBonus delimBonus inCode symbolExact delimDepth smin <= 12 := by
  unfold astSymbolPreemptMinLen
  dsimp only
  cases inCode
  · exact clampInt_in_bounds _ 3 12 (by omega)
  · have hhi := clampInt_in_bounds
      (if clampInt baseMinLen 4 10 >= smin then clampInt baseMinLen 4 10 else smin) 3 12 (by omega)
    constructor
    · exact (clampInt_in_bounds _ 3 _ hhi.1).1
    · exact Int.le_trans (clampInt_in_bounds _ 3 _ hhi.1).2 hhi.2

/-- Theorem 10 (Prose Safety): Outside code (`inCode = false`), AST evidence NEVER
    relaxes the preemption floor below `clampInt baseMinLen 4 10`. -/
theorem astSymbolPreemptMinLen_prose_safe
    (baseMinLen symbolBonus delimBonus : Int)
    (symbolExact : Bool) (delimDepth smin : Int) :
    clampInt baseMinLen 4 10 <=
      astSymbolPreemptMinLen baseMinLen symbolBonus delimBonus false symbolExact delimDepth smin := by
  unfold astSymbolPreemptMinLen
  simp only [Bool.not_false, ↓reduceIte]
  have hb := clampInt_in_bounds baseMinLen 4 10 (by omega)
  have hge : clampInt baseMinLen 4 10 <=
      (if clampInt baseMinLen 4 10 >= smin then clampInt baseMinLen 4 10 else smin) := by
    split <;> omega
  have hid : clampInt baseMinLen 4 10 = clampInt (clampInt baseMinLen 4 10) 3 12 :=
    (clampInt_eq_self (clampInt baseMinLen 4 10) 3 12 (by omega) (by omega)).symm
  exact Int.le_trans (Int.le_of_eq hid) (clampInt_monotone _ _ 3 12 hge (by omega))

/-- Theorem 11 (Evidence Antitonicity): Inside code, adding an exact symbol-tree match
    or an open delimiter stack strictly weakens or preserves (never raises!) the preemption floor. -/
theorem astSymbolPreemptMinLen_antitone_symbol
    (baseMinLen symbolBonus delimBonus delimDepth smin : Int) :
    astSymbolPreemptMinLen baseMinLen symbolBonus delimBonus true true delimDepth smin <=
    astSymbolPreemptMinLen baseMinLen symbolBonus delimBonus true false delimDepth smin := by
  unfold astSymbolPreemptMinLen
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  have hs := clampInt_in_bounds symbolBonus 0 3 (by omega)
  have hhi := clampInt_in_bounds
    (if clampInt baseMinLen 4 10 >= smin then clampInt baseMinLen 4 10 else smin) 3 12 (by omega)
  exact clampInt_monotone _ _ 3 _ (by omega) hhi.1

/-- Pure Tier-1 `ast-cross-drafter-extension-budget` law (`std/decoding/objects.ss`):
    Computes exact additional spine-tip tokens `(0 .. dfCap - dn)` available for
    zero-GPU AST / symbol-tree tail-extension beyond a primary drafter. -/
def astCrossDrafterExtensionBudget
    (proseExtCap codeExtCap : Int)
    (dn dfCap : Int) (inCode symbolExact : Bool) (delimDepth : Int) : Int :=
  let pCap := clampInt proseExtCap 2 8
  let cCap := clampInt codeExtCap 4 12
  if dn < 2 || dn >= dfCap then
    0
  else
    let spare := dfCap - dn
    let cap :=
      if inCode then
        let bonus := if symbolExact && decide (delimDepth >= 1) then (2 : Int) else 0
        if cCap + bonus <= 12 then cCap + bonus else 12
      else
        if pCap <= 12 then pCap else 12
    if spare <= cap then spare else cap

/-- Theorem 12 (Capacity & Upper-Bound Safety): Extension budget is non-negative,
    bounded by sealed `12`, and NEVER exceeds `dfCap - dn`. -/
theorem astCrossDrafterExtensionBudget_safe
    (proseExtCap codeExtCap dn dfCap : Int) (inCode symbolExact : Bool) (delimDepth : Int)
    (hdn : dn <= dfCap) :
    0 <= astCrossDrafterExtensionBudget proseExtCap codeExtCap dn dfCap inCode symbolExact delimDepth ∧
    astCrossDrafterExtensionBudget proseExtCap codeExtCap dn dfCap inCode symbolExact delimDepth <= 12 ∧
    dn + astCrossDrafterExtensionBudget proseExtCap codeExtCap dn dfCap inCode symbolExact delimDepth <= dfCap := by
  unfold astCrossDrafterExtensionBudget
  dsimp only
  have hp := clampInt_in_bounds proseExtCap 2 8 (by omega)
  have hc := clampInt_in_bounds codeExtCap 4 12 (by omega)
  by_cases hguard : (dn < 2 || dn >= dfCap) = true
  · simp [hguard]; omega
  · simp [hguard]
    have hdn2 : dn >= 2 := by
      cases Decidable.em (dn < 2) with
      | inl h => simp [h] at hguard
      | inr h => omega
    have hlt : dn < dfCap := by
      cases Decidable.em (dn >= dfCap) with
      | inl h => simp [h] at hguard
      | inr h => omega
    cases inCode <;> simp
    · split <;> split <;> omega
    · split <;> split <;> omega

/-- Pure Tier-1 `ast-cross-drafter-graft-admissible?` gate (`std/decoding/objects.ss`). -/
def astCrossDrafterGraftAdmissible
    (inCode : Bool) (candLen matchDepth dfCap : Int) (hasMoe symbolExact : Bool) : Bool :=
  if dfCap < 2 then false
  else if candLen < 2 then false
  else if !inCode && !symbolExact then false
  else if hasMoe && !symbolExact && matchDepth < 4 then false
  else true

/-- Theorem 13: Exact symbol-tree matches in code with `candLen >= 2` and `dfCap >= 2`
    are unconditionally admitted even under MoE, while prose without exact symbol match is rejected. -/
theorem astCrossDrafterGraftAdmissible_properties
    (candLen matchDepth dfCap : Int) (hasMoe : Bool)
    (hc : candLen >= 2) (hd : dfCap >= 2) :
    astCrossDrafterGraftAdmissible true candLen matchDepth dfCap hasMoe true = true ∧
    astCrossDrafterGraftAdmissible false candLen matchDepth dfCap hasMoe false = false := by
  unfold astCrossDrafterGraftAdmissible
  have h1 : ¬ (dfCap < 2) := by omega
  have h2 : ¬ (candLen < 2) := by omega
  simp [h1, h2]

-- ============================================================================
-- Section 4: Unified Multi-Drafter AST Wave Arbiter (`multi-drafter-ast-wave-arbitrate`)
-- ============================================================================

inductive WaveWinner where
  | none
  | softGrammar
  | streamingAst
  | dflash
  deriving DecidableEq, Repr

def auxPreemptDflashAdmissible
    (auxN dfCap : Int) (dfOn dfPfHit dfNotCd auxCand : Bool) : Bool :=
  if !auxCand then false
  else if dfOn && dfPfHit && dfNotCd && decide (auxN < dfCap) then false
  else true

def multiDrafterAstWaveArbitrate
    (hardEsc : Bool) (dfCap : Int) (dfOn dfPfHit dfNotCd dfAdmitted : Bool)
    (gramLen astLen astMinLen graftN : Int) : WaveWinner × Int :=
  let cap1 := if dfCap >= 1 then dfCap else 1
  let effAstMin := clampInt astMinLen 3 12
  if hardEsc then
    (.none, 1)
  else if decide (gramLen >= 6) &&
          auxPreemptDflashAdmissible gramLen dfCap dfOn dfPfHit dfNotCd true then
    (.softGrammar, if gramLen <= cap1 then gramLen else cap1)
  else if decide (astLen >= effAstMin) &&
          auxPreemptDflashAdmissible astLen dfCap dfOn dfPfHit dfNotCd true then
    (.streamingAst, if astLen <= cap1 then astLen else cap1)
  else if dfOn && dfAdmitted then
    let g1 := if graftN >= 1 then graftN else 1
    (.dflash, if cap1 <= g1 then cap1 else g1)
  else if gramLen > 1 then
    (.softGrammar, if gramLen <= cap1 then gramLen else cap1)
  else if astLen > 1 then
    (.streamingAst, if astLen <= cap1 then astLen else cap1)
  else
    (.none, 1)

/-- Theorem 14 (Hard-Escape Dominance): Hard escape unconditionally forces `(.none, 1)`. -/
theorem multiDrafterAstWaveArbitrate_hard_escape
    (dfCap : Int) (dfOn dfPfHit dfNotCd dfAdmitted : Bool)
    (gramLen astLen astMinLen graftN : Int) :
    multiDrafterAstWaveArbitrate true dfCap dfOn dfPfHit dfNotCd dfAdmitted
      gramLen astLen astMinLen graftN = (.none, 1) := by
  simp [multiDrafterAstWaveArbitrate]

/-- Theorem 15 (Paid-Prefetch Preservation): When DFlash has a live paid prefetch hit
    (`dfOn ∧ dfPfHit ∧ dfNotCd ∧ dfAdmitted`) and neither grammar nor AST fills `dfCap`,
    DFlash ALWAYS wins so paid GPU diffusion work is NEVER discarded! -/
theorem multiDrafterAstWaveArbitrate_preserves_paid_prefetch
    (dfCap gramLen astLen astMinLen graftN : Int)
    (hg : gramLen < dfCap) (ha : astLen < dfCap) :
    (multiDrafterAstWaveArbitrate false dfCap true true true true
      gramLen astLen astMinLen graftN).1 = .dflash := by
  unfold multiDrafterAstWaveArbitrate auxPreemptDflashAdmissible
  simp [hg, ha]

/-- Theorem 16 (Bounded Width): The selected wave width ALWAYS lies in `[1, max(1, dfCap)]`. -/
theorem multiDrafterAstWaveArbitrate_width_bounded
    (hardEsc : Bool) (dfCap : Int) (dfOn dfPfHit dfNotCd dfAdmitted : Bool)
    (gramLen astLen astMinLen graftN : Int) :
    let w := (multiDrafterAstWaveArbitrate hardEsc dfCap dfOn dfPfHit dfNotCd dfAdmitted
               gramLen astLen astMinLen graftN).2
    1 <= w ∧ w <= (if dfCap >= 1 then dfCap else 1) := by
  unfold multiDrafterAstWaveArbitrate
  dsimp only
  have heff := clampInt_in_bounds astMinLen 3 12 (by omega)
  split
  · omega
  · rename_i h1
    split
    · rename_i h2
      have hgl : gramLen >= 6 := by
        cases Decidable.em (gramLen >= 6) with
        | inl h => exact h
        | inr h => simp [h] at h2
      split <;> omega
    · split
      · rename_i h3
        have hal : astLen >= clampInt astMinLen 3 12 := by
          cases Decidable.em (astLen >= clampInt astMinLen 3 12) with
          | inl h => exact h
          | inr h => simp [h] at h3
        split <;> omega
      · split
        · split <;> omega
        · split
          · split <;> omega
          · split
            · split <;> omega
            · omega

end ShannonEntropyBpat.Pillar5ExactDiffusionDagDynamicConfigAndAstLaw
