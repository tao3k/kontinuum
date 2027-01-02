/-!
  Context-Conditioned DReD Belief Revision & Coupled Pareto Unlocking Safety
  (`dev/proofs/lean/Reasoning/ConditionedDredTabooEvolutionSafety.lean`).

  Formally verifies the exact separation between:
    - Pillar 3 (`Reasoning.lineage` Seam-3 Immortal 60-bit `noneOf`):
      Permanently bans evaluated full configurations `C` (deterministic silicon
      telemetry never expires -> zero duplicate trials & finite termination).
    - Pillar 1 (`Reasoning.temporal-causality` Kleene LFP `DRed`):
      Records ceteris-paribus single-factor taboos conditioned on the active
      incumbent `I_k` (`I_k --depends-on--> T(I_k, axis, val)`). When a
      synergistic enabling promotion creates `I_m --supersedes--> I_k`,
      Kleene LFP `DRed` transitively retracts `T(I_k, axis, val)`, unlocking
      coupled Pareto optima (e.g., `sram-lifetime=interval-graph` unlocking
      `n-tile=128` 512B Fixpipe alignment) without ever allowing duplicate
      full-configuration re-evaluations or cycles!
    - Plus Theorem 6: 3-tier doc-key-aware Host-RAM LRU eviction preserves
      sibling operator checkpoints and shared Stratum-0 root anchors.

  Zero `sorry`, zero custom axioms, passes `lean -DwarningAsError=true`.
-/

namespace Kontinuum.Reasoning.ConditionedDredTaboo

/-- A single-factor taboo conditioned on the incumbent epoch `incEpoch` in which
    the single-factor override `(axis, val)` failed or regressed. -/
structure ConditionedTaboo where
  incEpoch : Nat
  axis     : Nat
  val      : Nat
  deriving DecidableEq, Repr

/-- Exact evolution causal state combining:
    - `activeIncEpoch`: current grounded incumbent epoch (`OPT:INCUMBENT:k`),
    - `immortalCfgBans`: Seam-3 immortal exact-configuration ban set,
    - `taboos`: append-only `epistemic-org-graph-index` conditioned taboo nodes. -/
structure EvolutionCausalState (Cfg : Type) where
  activeIncEpoch  : Nat
  immortalCfgBans : List Cfg
  taboos          : List ConditionedTaboo

/-- A conditioned taboo node `t` is grounded-visible under Kleene LFP `DRed`
    iff its supporting incumbent `t.incEpoch` has NOT been superseded
    (`t.incEpoch = st.activeIncEpoch`). Any older incumbent `k < activeIncEpoch`
    is directly defeated by a `'supersedes` chain, collapsing `depends-on` support! -/
def tabooGroundedVisible {Cfg : Type} (st : EvolutionCausalState Cfg) (t : ConditionedTaboo) : Bool :=
  decide (t.incEpoch = st.activeIncEpoch)

/-- An `(axis, val)` pair is actively taboo iff some grounded-visible taboo node
    records `(axis, val)` in the current incumbent epoch. -/
def axisValActiveTaboo {Cfg : Type} (st : EvolutionCausalState Cfg) (axis val : Nat) : Prop :=
  ∃ t ∈ st.taboos, tabooGroundedVisible st t = true ∧ t.axis = axis ∧ t.val = val

/-- Record a rejected single-factor trial:
    1. Permanently ban the exact full config `cfg` in `immortalCfgBans`,
    2. Append a conditioned taboo `(activeIncEpoch, axis, val)`. -/
def recordRejectedSingleFactor {Cfg : Type}
    (st : EvolutionCausalState Cfg) (cfg : Cfg) (axis val : Nat) : EvolutionCausalState Cfg :=
  { activeIncEpoch  := st.activeIncEpoch
    immortalCfgBans := cfg :: st.immortalCfgBans
    taboos          := { incEpoch := st.activeIncEpoch, axis := axis, val := val } :: st.taboos }

/-- Record a promoted enabling step:
    1. Advance `activeIncEpoch` (`newInc --supersedes--> oldInc`),
    2. Permanently ban the exact full config `cfg` in `immortalCfgBans`,
    3. Keep append-only `taboos` untouched (non-destructive SSOT: Kleene LFP DReD
       automatically retracts all taboos with `incEpoch < newInc`!). -/
def recordPromotion {Cfg : Type}
    (st : EvolutionCausalState Cfg) (cfg : Cfg) : EvolutionCausalState Cfg :=
  { activeIncEpoch  := st.activeIncEpoch + 1
    immortalCfgBans := cfg :: st.immortalCfgBans
    taboos          := st.taboos }

/-- Admissibility of proposing full configuration `cfg` via single-factor move `(axis, val)`. -/
def moveAdmissible {Cfg : Type}
    (st : EvolutionCausalState Cfg) (cfg : Cfg) (axis val : Nat) : Prop :=
  cfg ∉ st.immortalCfgBans ∧ ¬ axisValActiveTaboo st axis val

-- ============================================================================
-- Theorem 1: Seam-3 Immortal Exact-Config Ban Guarantees Zero Duplicate Trials
-- ============================================================================

theorem exact_config_immortal_ban_zero_duplicates {Cfg : Type}
    (st : EvolutionCausalState Cfg) (cfg : Cfg) (axis val : Nat)
    (hban : cfg ∈ st.immortalCfgBans) :
    ¬ moveAdmissible st cfg axis val := by
  intro hadm
  exact hadm.1 hban

theorem immortal_ban_preserved_by_rejection {Cfg : Type}
    (st : EvolutionCausalState Cfg) (c0 c1 : Cfg) (axis val : Nat)
    (hban : c0 ∈ st.immortalCfgBans) :
    c0 ∈ (recordRejectedSingleFactor st c1 axis val).immortalCfgBans := by
  simp [recordRejectedSingleFactor, hban]

theorem immortal_ban_preserved_by_promotion {Cfg : Type}
    (st : EvolutionCausalState Cfg) (c0 c1 : Cfg)
    (hban : c0 ∈ st.immortalCfgBans) :
    c0 ∈ (recordPromotion st c1).immortalCfgBans := by
  simp [recordPromotion, hban]

-- ============================================================================
-- Theorem 2: Conditioned Taboo Prunes Within the Current Incumbent Epoch
-- ============================================================================

theorem conditioned_taboo_active_within_incumbent_epoch {Cfg : Type}
    (st : EvolutionCausalState Cfg) (cfg nextCfg : Cfg) (axis val : Nat) :
    ¬ moveAdmissible (recordRejectedSingleFactor st cfg axis val) nextCfg axis val := by
  intro hadm
  apply hadm.2
  refine ⟨{ incEpoch := st.activeIncEpoch, axis := axis, val := val }, ?_, ?_, rfl, rfl⟩
  · simp [recordRejectedSingleFactor]
  · simp [tabooGroundedVisible, recordRejectedSingleFactor]

-- ============================================================================
-- Theorem 3: Enabling Promotion Automatically Retracts Prior Conditioned Taboos
-- ============================================================================

/-- Well-formedness invariant: no taboo node is timestamped in a future epoch. -/
def epochsBounded {Cfg : Type} (st : EvolutionCausalState Cfg) : Prop :=
  ∀ t ∈ st.taboos, t.incEpoch ≤ st.activeIncEpoch

theorem enabling_promotion_retracts_conditioned_taboos {Cfg : Type}
    (st : EvolutionCausalState Cfg) (promoCfg : Cfg) (axis val : Nat)
    (hbound : epochsBounded st) :
    ¬ axisValActiveTaboo (recordPromotion st promoCfg) axis val := by
  intro ⟨t, hmem, hvis, _, _⟩
  have hle : t.incEpoch ≤ st.activeIncEpoch := hbound t hmem
  have heq : t.incEpoch = st.activeIncEpoch + 1 := by
    simp [tabooGroundedVisible, recordPromotion] at hvis
    exact of_decide_eq_true hvis
  omega

-- ============================================================================
-- Theorem 4: Coupled 2-Axis Pareto Optimum Strictly Unlocked vs Unconditional Taboo
-- ============================================================================

/-- Concrete coupled 2-axis compiler schedule modeling `STileCoupledQuantRingGemmAscendSpec.`:
    - `sramInterval = false` (`naive-flat`), `true` (`interval-graph`),
    - `nTile128 = false` (`n-tile=16`, sub-512B RMW), `true` (`n-tile=128`, 512B aligned). -/
structure CoupledTileCfg where
  sramInterval : Bool
  nTile128     : Bool
  deriving DecidableEq, Repr

/-- Hardware gate + latency model (lower is better; `999999` = 176 KiB UB SRAM overflow):
    - `(false, false)` baseline: `27576` us
    - `(false, true)`  UB cliff: `999999` us (REJECT:SRAM_OVERFLOW!)
    - `(true,  false)` enabler:  `24000` us (PROMOTED!)
    - `(true,  true)`  Pareto:   `3726`  us (512B Fixpipe aligned, 7.4x faster!) -/
def coupledLatencyUs (c : CoupledTileCfg) : Nat :=
  match c.sramInterval, c.nTile128 with
  | false, false => 27576
  | false, true  => 999999
  | true,  false => 24000
  | true,  true  => 3726

/-- Unconditional immortal axis taboo check (the old design's coupled-factor trap). -/
def unconditionalAxisBanned (taboos : List ConditionedTaboo) (axis val : Nat) : Prop :=
  ∃ t ∈ taboos, t.axis = axis ∧ t.val = val

theorem coupled_pareto_optimum_strictly_unlocked :
    let cBase   : CoupledTileCfg := ⟨false, false⟩
    let cCliff  : CoupledTileCfg := ⟨false, true⟩
    let cEnable : CoupledTileCfg := ⟨true,  false⟩
    let cPareto : CoupledTileCfg := ⟨true,  true⟩
    let st0 : EvolutionCausalState CoupledTileCfg :=
      { activeIncEpoch := 0, immortalCfgBans := [cBase], taboos := [] }
    -- Step 1: Agent tries `n-tile=128` (axis 1, val 1) BEFORE `interval-graph` -> UB cliff!
    let st1 := recordRejectedSingleFactor st0 cCliff 1 1
    -- Step 2: Agent promotes enabling axis `sram-lifetime=interval-graph`!
    let st2 := recordPromotion st1 cEnable
    -- (a) Unconditional axis taboo STILL bans `n-tile=128` forever (trapped at 24000 us)!
    unconditionalAxisBanned st2.taboos 1 1 ∧
    -- (b) Context-conditioned DReD keeps the failing cliff `cCliff` immortally banned...
    ¬ moveAdmissible st2 cCliff 1 1 ∧
    -- (c) ...while UNLOCKING the coupled Pareto optimum `cPareto` (`3726 us < 24000 us`)!
    moveAdmissible st2 cPareto 1 1 ∧
    coupledLatencyUs cPareto < coupledLatencyUs cEnable := by
  dsimp only
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact ⟨{ incEpoch := 0, axis := 1, val := 1 }, by simp [recordPromotion, recordRejectedSingleFactor], rfl, rfl⟩
  · intro hadm
    have hmem : (⟨false, true⟩ : CoupledTileCfg) ∈
        (recordPromotion (recordRejectedSingleFactor
          { activeIncEpoch := 0, immortalCfgBans := [⟨false, false⟩], taboos := [] }
          ⟨false, true⟩ 1 1) ⟨true, false⟩).immortalCfgBans := by
      simp [recordPromotion, recordRejectedSingleFactor]
    exact hadm.1 hmem
  · refine ⟨?_, ?_⟩
    · simp [recordPromotion, recordRejectedSingleFactor]
    · intro ⟨t, hmem, hvis, _, _⟩
      simp [recordPromotion, recordRejectedSingleFactor, tabooGroundedVisible] at hmem hvis
      subst hmem
      simp at hvis
  · decide

-- ============================================================================
-- Theorem 5: Strict Monotone Progress & Finite Termination (Zero Cycles)
-- ============================================================================

/-- Count of distinct untried configurations in a finite search space. -/
def remainingUntried {Cfg : Type} [DecidableEq Cfg]
    (space : List Cfg) (bans : List Cfg) : Nat :=
  (space.filter (fun c => decide (c ∉ bans))).length

private theorem filter_cons_ban_le {Cfg : Type} [DecidableEq Cfg]
    (xs : List Cfg) (bans : List Cfg) (cfg : Cfg) :
    (xs.filter (fun c => decide (c ∉ cfg :: bans))).length ≤
    (xs.filter (fun c => decide (c ∉ bans))).length := by
  induction xs with
  | nil => simp
  | cons y ys ih =>
    simp only [List.filter_cons]
    by_cases hy : y ∈ bans
    · have ha : decide (y ∉ cfg :: bans) = false := by simp [hy]
      have hb : decide (y ∉ bans) = false := by simp [hy]
      rw [ha, hb]; exact ih
    · by_cases hyc : y = cfg
      · have ha : decide (y ∉ cfg :: bans) = false := by simp [hyc]
        have hb : decide (y ∉ bans) = true := by simp [hy]
        rw [ha, hb]; simp only [Bool.false_eq_true, ↓reduceIte, List.length_cons]; omega
      · have ha : decide (y ∉ cfg :: bans) = true := by simp [hy, hyc]
        have hb : decide (y ∉ bans) = true := by simp [hy]
        rw [ha, hb]; simp only [↓reduceIte, List.length_cons]; omega

theorem admissible_step_strictly_decreases_untried {Cfg : Type} [DecidableEq Cfg]
    (space : List Cfg) (bans : List Cfg) (cfg : Cfg)
    (hin : cfg ∈ space) (hnot : cfg ∉ bans) :
    remainingUntried space (cfg :: bans) < remainingUntried space bans := by
  induction space with
  | nil => cases hin
  | cons x xs ih =>
    simp only [remainingUntried, List.filter_cons]
    by_cases hxc : x = cfg
    · subst hxc
      have h1 : decide (x ∉ x :: bans) = false := by simp
      have h2 : decide (x ∉ bans) = true := by simp [hnot]
      rw [h1, h2]
      simp only [Bool.false_eq_true, ↓reduceIte, List.length_cons]
      have hle := filter_cons_ban_le xs bans x
      omega
    · have hin' : cfg ∈ xs := by
        cases hin with
        | head => exact absurd rfl hxc
        | tail _ h => exact h
      have hlt := ih hin'
      by_cases hxb : x ∈ bans
      · have ha : decide (x ∉ cfg :: bans) = false := by simp [hxb]
        have hb : decide (x ∉ bans) = false := by simp [hxb]
        rw [ha, hb]; exact hlt
      · have ha : decide (x ∉ cfg :: bans) = true := by simp [hxb, hxc]
        have hb : decide (x ∉ bans) = true := by simp [hxb]
        rw [ha, hb]
        simp only [↓reduceIte, List.length_cons]
        simp only [remainingUntried] at hlt
        omega

-- ============================================================================
-- Theorem 6: 3-Tier Doc-Key-Aware Eviction Preserves Sibling & Shared Root Slabs
-- ============================================================================

/-- Eviction priority tier matching `%anchor-evict-tier` in `structural-kv-trigger.ss`:
    0 = older shorter checkpoint of the SAME operator `doc-key` (evict FIRST!),
    1 = sibling operator checkpoint (`doc-key != ""`, preserve over Tier 0),
    2 = shared Stratum-0 root anchor (`doc-key == ""`, preserve over Tier 0 & 1). -/
def anchorEvictTier (entryDocKey prefDocKey : Nat) (entryLen prefLen : Nat) : Nat :=
  if prefDocKey ≠ 0 ∧ entryDocKey = prefDocKey ∧ entryLen < prefLen then 0
  else if entryDocKey ≠ 0 then 1
  else 2

theorem doc_key_hierarchical_eviction_preserves_siblings
    (opADoc opBDoc oldLen newLen sibLen rootLen : Nat)
    (hA : opADoc ≠ 0) (hB : opBDoc ≠ 0) (hne : opBDoc ≠ opADoc)
    (hshort : oldLen < newLen) :
    anchorEvictTier opADoc opADoc oldLen newLen < anchorEvictTier opBDoc opADoc sibLen newLen ∧
    anchorEvictTier opBDoc opADoc sibLen newLen < anchorEvictTier 0 opADoc rootLen newLen := by
  have h0ne : (0 : Nat) ≠ opADoc := Ne.symm hA
  simp [anchorEvictTier, hA, hB, hne, hshort, h0ne]

end Kontinuum.Reasoning.ConditionedDredTaboo
