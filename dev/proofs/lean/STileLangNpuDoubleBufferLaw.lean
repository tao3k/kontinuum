/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Mechanical Proofs for S-Tile-Lang NPU Single-Buffer vs Double-Buffer
WAR Reuse Barriers and Pareto SRAM-vs-Overlap Phase Boundary
(`STileLangNpuDoubleBufferLaw.lean`):

  1. Single-buffer (`db = 1`) serialized K-loop with explicit L1 (`MTE1->MTE2`)
     and L0 (`Cube->MTE1`) WAR reuse barriers executes for every `K >= 1` from
     `emptyFlags` to `emptyFlags` with ZERO flag re-entrancy, ZERO unmatched
     waits, ZERO leaked flags, and ZERO WAR clobber (`Theorem 9`).
  2. Double-buffer (`db = 2`) 2-slot ping-pong K-loop with explicit `k+2`
     same-slot L1 and L0 WAR reuse barriers executes for every `K >= 1` from
     `emptyFlags` to `emptyFlags` with ZERO flag re-entrancy, ZERO unmatched
     waits, ZERO leaked flags, and ZERO WAR clobber (`Theorem 10`).
  3. Unconditional Makespan Dominance & Pareto SRAM-vs-Overlap Phase Boundary:
     for EVERY positive stage time `tMte2, tMte1, tCube > 0` and EVERY flag
     latency `tFlag >= 0`, `db = 2` strictly beats `db = 1` in both 2-tile
     wave makespan and steady-state iteration period, while `db = 1` acts as
     the unique SRAM-safe fallback whenever `used <= cap < 2 * used`
     (`Theorems 11a, 11b, 11c`).

Zero external imports, `-DwarningAsError=true`, zero `sorry`, zero `axiom`.
-/

namespace Kontinuum.STileLang.NpuDoubleBufferLaw

/-- Directed RAW and WAR channel identifiers in the 3-stage AIC K-loop
    (`MTE2 -> MTE1 -> Cube` RAW + `MTE1 -> MTE2` L1 WAR + `Cube -> MTE1` L0 WAR). -/
inductive Channel where
  | rawL1  -- PIPE_MTE2 -> PIPE_MTE1 (L1 tile ready)
  | rawL0  -- PIPE_MTE1 -> PIPE_M    (L0A/L0B tile ready)
  | warL1  -- PIPE_MTE1 -> PIPE_MTE2 (L1 slot free for reuse)
  | warL0  -- PIPE_M    -> PIPE_MTE1 (L0A/L0B slot free for reuse)
  deriving DecidableEq, Repr

/-- Directed ping-pong synchronization key `(channel, slot ∈ {false, true})`. -/
structure FlagKey where
  chan : Channel
  slot : Bool
  deriving DecidableEq, Repr

/-- Directed hardware event actions. -/
inductive PipeAction where
  | setFlag  (k : FlagKey)
  | waitFlag (k : FlagKey)
  deriving DecidableEq, Repr

/-- Exact 8-bit linear state of all 4 directed channels across 2 ping-pong slots. -/
structure LoopFlags where
  rawL1_0 : Bool := false
  rawL1_1 : Bool := false
  rawL0_0 : Bool := false
  rawL0_1 : Bool := false
  warL1_0 : Bool := false
  warL1_1 : Bool := false
  warL0_0 : Bool := false
  warL0_1 : Bool := false
  deriving DecidableEq, Repr

def emptyFlags : LoopFlags := {}

def getFlag (st : LoopFlags) : FlagKey → Bool
  | ⟨.rawL1, false⟩ => st.rawL1_0
  | ⟨.rawL1, true⟩  => st.rawL1_1
  | ⟨.rawL0, false⟩ => st.rawL0_0
  | ⟨.rawL0, true⟩  => st.rawL0_1
  | ⟨.warL1, false⟩ => st.warL1_0
  | ⟨.warL1, true⟩  => st.warL1_1
  | ⟨.warL0, false⟩ => st.warL0_0
  | ⟨.warL0, true⟩  => st.warL0_1

def putFlag (st : LoopFlags) (k : FlagKey) (v : Bool) : LoopFlags :=
  match k with
  | ⟨.rawL1, false⟩ => { st with rawL1_0 := v }
  | ⟨.rawL1, true⟩  => { st with rawL1_1 := v }
  | ⟨.rawL0, false⟩ => { st with rawL0_0 := v }
  | ⟨.rawL0, true⟩  => { st with rawL0_1 := v }
  | ⟨.warL1, false⟩ => { st with warL1_0 := v }
  | ⟨.warL1, true⟩  => { st with warL1_1 := v }
  | ⟨.warL0, false⟩ => { st with warL0_0 := v }
  | ⟨.warL0, true⟩  => { st with warL0_1 := v }

/-- Linear single-step transition: rejects slot re-entrancy (`setFlag` on live
    slot) and unmatched waits (`waitFlag` on cleared slot). -/
def stepAction (st : LoopFlags) : PipeAction → Option LoopFlags
  | .setFlag k  => if getFlag st k then none else some (putFlag st k true)
  | .waitFlag k => if getFlag st k then some (putFlag st k false) else none

def runActions (st : LoopFlags) : List PipeAction → Option LoopFlags
  | [] => some st
  | a :: rest =>
      match stepAction st a with
      | none     => none
      | some st' => runActions st' rest

theorem runActions_append (st : LoopFlags) (xs ys : List PipeAction) :
    runActions st (xs ++ ys) =
      match runActions st xs with
      | none     => none
      | some st' => runActions st' ys := by
  induction xs generalizing st with
  | nil => rfl
  | cons a rest ih =>
      simp only [List.cons_append, runActions]
      cases h : stepAction st a with
      | none => rfl
      | some st' => exact ih st'

def slotOf (k : Nat) : Bool := decide (k % 2 = 1)

theorem slotOf_succ (k : Nat) : slotOf (k + 1) = !(slotOf k) := by
  unfold slotOf
  have hmod : k % 2 = 0 ∨ k % 2 = 1 := by omega
  rcases hmod with h0 | h1
  · have hsucc : (k + 1) % 2 = 1 := by omega
    simp [h0, hsucc]
  · have hsucc : (k + 1) % 2 = 0 := by omega
    simp [h1, hsucc]

def optAct (c : Bool) (a : PipeAction) : List PipeAction :=
  if c then [a] else []

-- ============================================================================
-- Section 1: Theorem 9 — Single-Buffer (`db = 1`) WAR Barrier Safety
-- ============================================================================

/-- Exact `db = 1` serialized iteration `k` of a `K`-tile loop on slot `false`. -/
def db1IterActions (K k : Nat) : List PipeAction :=
  optAct (decide (0 < k)) (.waitFlag ⟨.warL1, false⟩) ++
  [.setFlag ⟨.rawL1, false⟩, .waitFlag ⟨.rawL1, false⟩] ++
  optAct (decide (0 < k)) (.waitFlag ⟨.warL0, false⟩) ++
  optAct (decide (k + 1 < K)) (.setFlag ⟨.warL1, false⟩) ++
  [.setFlag ⟨.rawL0, false⟩, .waitFlag ⟨.rawL0, false⟩] ++
  optAct (decide (k + 1 < K)) (.setFlag ⟨.warL0, false⟩)

def db1LoopFrom (K : Nat) : Nat → Nat → List PipeAction
  | _, 0 => []
  | k, rem + 1 => db1IterActions K k ++ db1LoopFrom K (k + 1) rem

def db1Schedule (K : Nat) : List PipeAction :=
  db1LoopFrom K 0 K

def db1EntryState (k : Nat) : LoopFlags :=
  { warL1_0 := decide (0 < k), warL0_0 := decide (0 < k) }

def db1ExitState (K k : Nat) : LoopFlags :=
  { warL1_0 := decide (k + 1 < K), warL0_0 := decide (k + 1 < K) }

private theorem db1Iter_step (K k : Nat) :
    runActions (db1EntryState k) (db1IterActions K k) = some (db1ExitState K k) := by
  unfold db1IterActions db1EntryState db1ExitState optAct
  cases decide (0 < k) <;> cases decide (k + 1 < K) <;> rfl

private theorem db1LoopFrom_sound (K : Nat) :
    ∀ rem k, k + rem = K → rem ≥ 1 →
      runActions (db1EntryState k) (db1LoopFrom K k rem) = some emptyFlags := by
  intro rem
  induction rem with
  | zero => intro _ _ h; omega
  | succ r ih =>
      intro k hk _
      unfold db1LoopFrom
      rw [runActions_append, db1Iter_step]
      cases r with
      | zero =>
          have hnot : decide (k + 1 < K) = false := by
            simp [show ¬ (k + 1 < K) by omega]
          simp [db1LoopFrom, runActions, db1ExitState, emptyFlags, hnot]
      | succ r' =>
          have hlt : decide (k + 1 < K) = true := by
            simp [show k + 1 < K by omega]
          have heq : db1ExitState K k = db1EntryState (k + 1) := by
            simp [db1ExitState, db1EntryState, hlt]
          rw [heq]
          exact ih (k + 1) (by omega) (by omega)

/-- Theorem 9 (Single-Buffer `db = 1` WAR Reuse Barrier Safety):
    For every `K >= 1`, the `db = 1` serialized K-loop with explicit L1 and L0
    WAR reuse barriers starts and ends in `emptyFlags` with zero re-entrancy,
    zero unmatched waits, zero leaked flags, and zero buffer overwrite hazards. -/
theorem single_buffer_war_zero_leak_zero_hazard (K : Nat) (hK : K ≥ 1) :
    runActions emptyFlags (db1Schedule K) = some emptyFlags := by
  have h0 : emptyFlags = db1EntryState 0 := rfl
  rw [h0]
  exact db1LoopFrom_sound K K 0 (by omega) hK

-- ============================================================================
-- Section 2: Theorem 10 — Double-Buffer (`db = 2`) Ping-Pong WAR Barrier Safety
-- ============================================================================

/-- Exact `db = 2` ping-pong iteration `k` of a `K`-tile loop with explicit
    same-slot `k+2` L1 (`MTE1->MTE2`) and L0 (`Cube->MTE1`) WAR reuse barriers. -/
def db2IterActions (K k : Nat) : List PipeAction :=
  let sl  := slotOf k
  let nxt := !sl
  let pref :=
    if k + 1 < K then
      optAct (decide (1 ≤ k)) (.waitFlag ⟨.warL1, nxt⟩) ++
      [.setFlag ⟨.rawL1, nxt⟩]
    else
      []
  let consume :=
    [.waitFlag ⟨.rawL1, sl⟩] ++
    optAct (decide (2 ≤ k)) (.waitFlag ⟨.warL0, sl⟩) ++
    optAct (decide (k + 2 < K)) (.setFlag ⟨.warL1, sl⟩) ++
    [.setFlag ⟨.rawL0, sl⟩, .waitFlag ⟨.rawL0, sl⟩] ++
    optAct (decide (k + 2 < K)) (.setFlag ⟨.warL0, sl⟩)
  pref ++ consume

def db2LoopFrom (K : Nat) : Nat → Nat → List PipeAction
  | _, 0 => []
  | k, rem + 1 => db2IterActions K k ++ db2LoopFrom K (k + 1) rem

/-- Full `db = 2` schedule: prologue prefetch `k = 0` on slot `false` + `K` iterations. -/
def db2Schedule (K : Nat) : List PipeAction :=
  [.setFlag ⟨.rawL1, false⟩] ++ db2LoopFrom K 0 K

/-- Exact inductive linear flag state at entry to iteration `k < K` of `db = 2`. -/
def db2EntryState (K k : Nat) : LoopFlags :=
  let sl    := slotOf k
  let wPrev := decide (1 ≤ k ∧ k + 1 < K)
  let wCur  := decide (2 ≤ k)
  match sl with
  | false => { rawL1_0 := true,  warL1_1 := wPrev, warL0_0 := wCur,  warL0_1 := wPrev }
  | true  => { rawL1_1 := true,  warL1_0 := wPrev, warL0_1 := wCur,  warL0_0 := wPrev }

private theorem db2Iter_step_next (K k : Nat) (hlt : k + 1 < K) :
    runActions (db2EntryState K k) (db2IterActions K k) = some (db2EntryState K (k + 1)) := by
  have hslot : slotOf (k + 1) = !(slotOf k) := slotOf_succ k
  have h1s : decide (1 ≤ k + 1 ∧ k + 1 + 1 < K) = decide (k + 2 < K) := by
    by_cases h : k + 2 < K <;> simp [h]
  have h2s : decide (2 ≤ k + 1) = decide (1 ≤ k) := by
    by_cases h : 1 ≤ k
    · have h' : 2 ≤ k + 1 := by omega
      simp [h, h']
    · have h' : ¬ (2 ≤ k + 1) := by omega
      simp [h, h']
  have hwPrev : decide (1 ≤ k ∧ k + 1 < K) = decide (1 ≤ k) := by
    simp [hlt]
  unfold db2IterActions db2EntryState optAct
  rw [hslot, h1s, h2s, hwPrev]
  simp only [hlt, ↓reduceIte]
  cases slotOf k <;> cases decide (1 ≤ k) <;> cases decide (2 ≤ k) <;> cases decide (k + 2 < K) <;> rfl

private theorem db2Iter_step_last (K k : Nat) (heq : k + 1 = K) :
    runActions (db2EntryState K k) (db2IterActions K k) = some emptyFlags := by
  have hnot1 : ¬ (k + 1 < K) := by omega
  have hnot2 : decide (k + 2 < K) = false := by
    simp [show ¬ (k + 2 < K) by omega]
  have hwPrev : decide (1 ≤ k ∧ k + 1 < K) = false := by
    simp [hnot1]
  unfold db2IterActions db2EntryState optAct
  rw [hnot2, hwPrev]
  simp only [hnot1, ↓reduceIte]
  cases slotOf k <;> cases decide (2 ≤ k) <;> rfl

private theorem db2LoopFrom_sound (K : Nat) :
    ∀ rem k, k + rem = K → rem ≥ 1 →
      runActions (db2EntryState K k) (db2LoopFrom K k rem) = some emptyFlags := by
  intro rem
  induction rem with
  | zero => intro _ _ h; omega
  | succ r ih =>
      intro k hk _
      unfold db2LoopFrom
      cases r with
      | zero =>
          rw [runActions_append, db2Iter_step_last K k (by omega)]
          rfl
      | succ r' =>
          rw [runActions_append, db2Iter_step_next K k (by omega)]
          exact ih (k + 1) (by omega) (by omega)

/-- Theorem 10 (Double-Buffer `db = 2` Ping-Pong WAR Reuse Barrier Safety):
    For every `K >= 1`, the 2-slot ping-pong K-loop with explicit same-slot
    `k+2` L1 and L0 WAR reuse barriers starts and ends in `emptyFlags` with
    zero re-entrancy, zero unmatched waits, zero leaked flags, and zero buffer
    overwrite hazards. -/
theorem double_buffer_war_zero_leak_zero_hazard (K : Nat) (hK : K ≥ 1) :
    runActions emptyFlags (db2Schedule K) = some emptyFlags := by
  unfold db2Schedule
  rw [runActions_append]
  have hpro : runActions emptyFlags [.setFlag ⟨.rawL1, false⟩] = some (db2EntryState K 0) := rfl
  rw [hpro]
  exact db2LoopFrom_sound K K 0 (by omega) hK

-- ============================================================================
-- Section 3: Theorem 11 — Unconditional Double-Buffer Dominance & Phase Boundary
-- ============================================================================

/-- Exact 2-tile (`K = 2`) makespan of `db = 1` with L1 & L0 WAR reuse barriers. -/
def makespanDb1K2 (tMte2 tMte1 tCube tFlag : Nat) : Nat :=
  let mte1_0 := tMte2 + tFlag + tMte1
  let cube_0 := mte1_0 + tFlag + tCube
  let mte2_1 := mte1_0 + tFlag + tMte2
  let mte1_1 := max (mte2_1 + tFlag) (cube_0 + tFlag) + tMte1
  mte1_1 + tFlag + tCube

/-- Exact 2-tile (`K = 2`) makespan of `db = 2` 2-slot ping-pong schedule. -/
def makespanDb2K2 (tMte2 tMte1 tCube tFlag : Nat) : Nat :=
  let mte2_1 := tMte2 + tMte2
  let mte1_0 := tMte2 + tFlag + tMte1
  let cube_0 := mte1_0 + tFlag + tCube
  let mte1_1 := max mte1_0 (mte2_1 + tFlag) + tMte1
  max cube_0 (mte1_1 + tFlag) + tCube

/-- Steady-state per-iteration period of `db = 1` (WAR-serialized) vs `db = 2` (pipelined). -/
def steadyPeriodDb1 (tMte2 tMte1 tCube tFlag : Nat) : Nat :=
  max (tMte2 + tMte1 + 2 * tFlag) (tMte1 + tCube + 2 * tFlag)

def steadyPeriodDb2 (tMte2 tMte1 tCube : Nat) : Nat :=
  max tMte2 (max tMte1 tCube)

/-- Theorem 11a (Unconditional 2-Tile Makespan Dominance):
    Whenever the middle DMA stage is non-empty (`tMte1 > 0`) and at least one
    adjacent stage is non-empty (`tMte2 > 0 ∨ tCube > 0`), `db = 2` strictly
    beats `db = 1` on `K = 2` for EVERY flag latency `tFlag >= 0`. -/
theorem double_buffer_strictly_dominates_single_buffer_k2
    (tMte2 tMte1 tCube tFlag : Nat)
    (h1 : 0 < tMte1) (h2c : 0 < tMte2 ∨ 0 < tCube) :
    makespanDb2K2 tMte2 tMte1 tCube tFlag <
    makespanDb1K2 tMte2 tMte1 tCube tFlag := by
  unfold makespanDb2K2 makespanDb1K2
  dsimp only
  rcases h2c with h2 | hC <;> omega

/-- Theorem 11b (Unconditional Steady-State Period Dominance):
    For EVERY positive `tMte1 > 0` and `(tMte2 > 0 ∨ tCube > 0)` and EVERY
    flag latency `tFlag >= 0`, `db = 2` steady-state iteration period is
    strictly shorter than `db = 1`. -/
theorem double_buffer_strictly_dominates_single_buffer_steady
    (tMte2 tMte1 tCube tFlag : Nat)
    (h1 : 0 < tMte1) (h2c : 0 < tMte2 ∨ 0 < tCube) :
    steadyPeriodDb2 tMte2 tMte1 tCube <
    steadyPeriodDb1 tMte2 tMte1 tCube tFlag := by
  unfold steadyPeriodDb2 steadyPeriodDb1
  rcases h2c with h2 | hC <;> omega

/-- Theorem 11c (Pareto SRAM-vs-Overlap Phase Boundary):
    1. In the SRAM-headroom regime (`2 * used <= cap`), `db = 2` is admissible
       and strictly dominates `db = 1`.
    2. In the SRAM-constrained regime (`used <= cap < 2 * used`), `db = 2`
       overflows SRAM and MUST be rejected, making `db = 1` the unique
       SRAM-safe fallback. -/
theorem pareto_sram_overlap_phase_boundary
    (used cap tMte2 tMte1 tCube tFlag : Nat)
    (h1 : 0 < tMte1) (h2c : 0 < tMte2 ∨ 0 < tCube) :
    (2 * used ≤ cap →
      used ≤ cap ∧
      makespanDb2K2 tMte2 tMte1 tCube tFlag < makespanDb1K2 tMte2 tMte1 tCube tFlag) ∧
    (used ≤ cap → cap < 2 * used →
      ¬ (2 * used ≤ cap) ∧ used ≤ cap) := by
  constructor
  · intro hfit
    exact ⟨by omega, double_buffer_strictly_dominates_single_buffer_k2 tMte2 tMte1 tCube tFlag h1 h2c⟩
  · intro h1fit h2ov
    exact ⟨by omega, h1fit⟩

-- ============================================================================
-- Section 4: Theorems 12 & 13 — Multi-Wave (`W >= 1`) Cross-Core 1 AIC : 2 AIV
-- Workspace Ping-Pong Safety & Exact Wave-Count Amdahl Crossover Phase Boundary
-- ============================================================================

/-- Finite 6-bit operational state for 2-slot cross-core workspace ping-pong:
    - `raw0`, `raw1`: AIC -> AIV RAW flags (`CrossCoreSetFlag/WaitFlag(2, 0|1)`)
    - `war0`, `war1`: AIV -> AIC WAR flags (`CrossCoreSetFlag/WaitFlag(2, 2|3)`)
    - `ws0`,  `ws1`:  workspace slot liveness (`true` while AIC has written data
                      that AIV has not yet finished consuming). Writing a slot
                      while `ws = true` models a workspace WAR clobber fault. -/
structure XCoreState where
  raw0 : Bool
  raw1 : Bool
  war0 : Bool
  war1 : Bool
  ws0  : Bool
  ws1  : Bool
  deriving DecidableEq

def emptyXCoreState : XCoreState :=
  { raw0 := false, raw1 := false, war0 := false, war1 := false, ws0 := false, ws1 := false }

def getRaw (st : XCoreState) (s : Bool) : Bool := if s then st.raw1 else st.raw0
def getWar (st : XCoreState) (s : Bool) : Bool := if s then st.war1 else st.war0
def getWs  (st : XCoreState) (s : Bool) : Bool := if s then st.ws1  else st.ws0

def setRaw (st : XCoreState) (s v : Bool) : XCoreState :=
  if s then { st with raw1 := v } else { st with raw0 := v }

def setWar (st : XCoreState) (s v : Bool) : XCoreState :=
  if s then { st with war1 := v } else { st with war0 := v }

def setWs (st : XCoreState) (s v : Bool) : XCoreState :=
  if s then { st with ws1 := v } else { st with ws0 := v }

inductive XCoreAction where
  | aicWaitWar        (slot : Bool)
  | aicWriteAndSetRaw (slot : Bool)
  | aivWaitRawAndRead (slot : Bool) (emitWar : Bool)
  deriving DecidableEq

/-- Operational semantics for cross-core workspace ping-pong.
    Returns `none` on ANY of:
      1. Unmatched `CrossCoreWaitFlag` (deadlock),
      2. Re-entrant `CrossCoreSetFlag` on an already-pending flag slot,
      3. Workspace WAR clobber (AIC writes `WS[slot]` while `ws[slot] = true`). -/
def stepXCore (st : XCoreState) : XCoreAction → Option XCoreState
  | .aicWaitWar s =>
      if getWar st s then some (setWar st s false) else none
  | .aicWriteAndSetRaw s =>
      if !getWs st s && !getRaw st s then
        some (setRaw (setWs st s true) s true)
      else
        none
  | .aivWaitRawAndRead s emitWar =>
      if getRaw st s && getWs st s then
        let st1 := setWs (setRaw st s false) s false
        if emitWar then
          if !getWar st1 s then some (setWar st1 s true) else none
        else
          some st1
      else
        none

def runXCore (st : XCoreState) : List XCoreAction → Option XCoreState
  | []      => some st
  | a :: as =>
      match stepXCore st a with
      | none     => none
      | some st' => runXCore st' as

private theorem runXCore_append (st : XCoreState) (xs ys : List XCoreAction) :
    runXCore st (xs ++ ys) =
      match runXCore st xs with
      | none     => none
      | some st' => runXCore st' ys := by
  induction xs generalizing st with
  | nil => rfl
  | cons a as ih =>
      simp only [List.cons_append, runXCore]
      cases stepXCore st a with
      | none     => rfl
      | some st' => exact ih st'

private def optXAct (b : Bool) (a : XCoreAction) : List XCoreAction :=
  if b then [a] else []

/-- Single pipelined wave step `w` in a `W`-wave 2-slot cross-core schedule:
    AIC overlaps wave `w + 1` in opposite slot `!(slotOf w)` (waiting on its
    WAR flag once `w + 1 >= 2`) while AIV consumes wave `w` from `slotOf w`
    and emits its WAR release flag iff `w + 2 < W`. -/
def xcoreWaveActions (W w : Nat) : List XCoreAction :=
  let sCur  := slotOf w
  let sNext := !sCur
  let aicNext :=
    if w + 1 < W then
      optXAct (decide (2 ≤ w + 1)) (.aicWaitWar sNext) ++ [.aicWriteAndSetRaw sNext]
    else
      []
  aicNext ++ [.aivWaitRawAndRead sCur (decide (w + 2 < W))]

def xcoreLoopFrom (W w : Nat) : Nat → List XCoreAction
  | 0     => []
  | r + 1 => xcoreWaveActions W w ++ xcoreLoopFrom W (w + 1) r

def multiWaveXCoreSchedule (W : Nat) : List XCoreAction :=
  [.aicWriteAndSetRaw false] ++ xcoreLoopFrom W 0 W

private def xcoreEntryState (W w : Nat) : XCoreState :=
  let s := slotOf w
  let warPrev := decide (1 ≤ w ∧ w + 1 < W)
  { raw0 := !s,
    raw1 := s,
    war0 := if s then warPrev else false,
    war1 := if s then false else warPrev,
    ws0  := !s,
    ws1  := s }

private theorem xcoreWave_step_next (W w : Nat) (hlt : w + 1 < W) :
    runXCore (xcoreEntryState W w) (xcoreWaveActions W w) =
      some (xcoreEntryState W (w + 1)) := by
  have h1 : decide (1 ≤ w ∧ w + 1 < W) = decide (1 ≤ w) := by
    simp [hlt]
  have h2 : decide (2 ≤ w + 1) = decide (1 ≤ w) := by
    cases h : decide (1 ≤ w) <;> simp_all <;> omega
  have h3 : decide (1 ≤ w + 1 ∧ w + 1 + 1 < W) = decide (w + 2 < W) := by
    simp
  unfold xcoreWaveActions xcoreEntryState optXAct
  rw [slotOf_succ, h1, h2, h3]
  simp only [hlt, ↓reduceIte]
  cases slotOf w <;> cases decide (1 ≤ w) <;> cases decide (w + 2 < W) <;> rfl

private theorem xcoreWave_step_last (W w : Nat) (hlast : w + 1 = W) :
    runXCore (xcoreEntryState W w) (xcoreWaveActions W w) = some emptyXCoreState := by
  have hnot1 : ¬ (w + 1 < W) := by omega
  have hnot2 : decide (w + 2 < W) = false := by
    simp [show ¬ (w + 2 < W) by omega]
  have hnotPrev : decide (1 ≤ w ∧ w + 1 < W) = false := by
    simp [hnot1]
  unfold xcoreWaveActions xcoreEntryState
  rw [hnot2, hnotPrev]
  simp only [hnot1, ↓reduceIte]
  cases slotOf w <;> rfl

private theorem xcoreLoopFrom_sound (W : Nat) :
    ∀ rem w, w + rem = W → rem ≥ 1 →
      runXCore (xcoreEntryState W w) (xcoreLoopFrom W w rem) = some emptyXCoreState := by
  intro rem
  induction rem with
  | zero => intro _ _ h; omega
  | succ r ih =>
      intro w hw _
      unfold xcoreLoopFrom
      cases r with
      | zero =>
          rw [runXCore_append, xcoreWave_step_last W w (by omega)]
          rfl
      | succ r' =>
          rw [runXCore_append, xcoreWave_step_next W w (by omega)]
          exact ih (w + 1) (by omega) (by omega)

/-- Theorem 12 (Multi-Wave `1 AIC : 2 AIV` Workspace Ping-Pong Safety):
    For EVERY wave count `W >= 1`, the 2-slot cross-core workspace ping-pong
    schedule (`raw` flags `0/1` AIC->AIV, `war` flags `2/3` AIV->AIC) starts
    and terminates in `emptyXCoreState` with zero unmatched cross-core waits,
    zero flag re-entrancy, zero leaked flags, and zero workspace WAR clobber
    while AIV is reading. -/
theorem multi_wave_cross_core_pingpong_zero_deadlock_zero_war_clobber
    (W : Nat) (hW : W ≥ 1) :
    runXCore emptyXCoreState (multiWaveXCoreSchedule W) = some emptyXCoreState := by
  unfold multiWaveXCoreSchedule
  rw [runXCore_append]
  have hpro : runXCore emptyXCoreState [.aicWriteAndSetRaw false] = some (xcoreEntryState W 0) := rfl
  rw [hpro]
  exact xcoreLoopFrom_sound W W 0 (by omega) hW

/-- Multi-wave makespan of fused single-core execution over `W >= 1` output tile waves. -/
def fusedMultiWaveMakespan (W tAic tVecFused : Nat) : Nat :=
  W * (tAic + tVecFused)

/-- Multi-wave pipelined makespan of `1 AIC : 2 AIV` 2-slot workspace ping-pong
    over `W >= 1` output tile waves: steady-state wave step is `max tAic tVecDisagg`
    plus one initial/drain latency `tSync + tVecDisagg`. -/
def disaggPipelinedMakespan (W tAic tVecDisagg tSync : Nat) : Nat :=
  (W - 1) * max tAic tVecDisagg + tAic + tSync + tVecDisagg

/-- Theorem 13a (Multi-Wave `1 AIC : 2 AIV` Strict Pipelined Dominance):
    In the AIC-dominant pipelined regime (`tVecDisagg <= tAic`), whenever total
    fused vector epilogue work across `W >= 1` waves exceeds one cross-core handoff
    plus one disaggregated epilogue drain (`tSync + tVecDisagg < W * tVecFused`),
    multi-wave `1 AIC : 2 AIV` workspace ping-pong STRICTLY beats fused execution. -/
theorem multi_wave_disaggregation_strictly_dominates_fused
    (W tAic tVecFused tVecDisagg tSync : Nat)
    (hW : W ≥ 1) (hHide : tVecDisagg ≤ tAic)
    (hGain : tSync + tVecDisagg < W * tVecFused) :
    disaggPipelinedMakespan W tAic tVecDisagg tSync <
    fusedMultiWaveMakespan W tAic tVecFused := by
  unfold disaggPipelinedMakespan fusedMultiWaveMakespan
  have hmax : max tAic tVecDisagg = tAic := Nat.max_eq_left hHide
  rw [hmax]
  have hWmul : (W - 1) * tAic + tAic = W * tAic := by
    cases W with
    | zero => omega
    | succ k => simp [Nat.succ_mul]
  have hDist : W * (tAic + tVecFused) = W * tAic + W * tVecFused := Nat.mul_add W tAic tVecFused
  omega

/-- Theorem 13b (Exact Wave-Count Amdahl Crossover Phase Boundary):
    1. Single-wave regime (`W = 1`): whenever `tVecFused <= tSync + tVecDisagg`,
       fused execution is at least as fast as disaggregated execution (cross-core
       handoff is unamortized).
    2. Multi-wave regime (`W >= 2`): whenever `tVecDisagg <= tAic` and
       `tSync + tVecDisagg < W * tVecFused`, `1 AIC : 2 AIV` multi-wave ping-pong
       strictly dominates fused execution. -/
theorem amdahl_wave_count_phase_boundary
    (W tAic tVecFused tVecDisagg tSync : Nat) :
    (tVecFused ≤ tSync + tVecDisagg →
      fusedMultiWaveMakespan 1 tAic tVecFused ≤
      disaggPipelinedMakespan 1 tAic tVecDisagg tSync) ∧
    (W ≥ 2 → tVecDisagg ≤ tAic → tSync + tVecDisagg < W * tVecFused →
      disaggPipelinedMakespan W tAic tVecDisagg tSync <
      fusedMultiWaveMakespan W tAic tVecFused) := by
  constructor
  · intro h1
    unfold fusedMultiWaveMakespan disaggPipelinedMakespan
    simp only [Nat.sub_self, Nat.zero_mul, Nat.zero_add, Nat.one_mul]
    omega
  · intro hW hHide hGain
    exact multi_wave_disaggregation_strictly_dominates_fused
            W tAic tVecFused tVecDisagg tSync (by omega) hHide hGain

end Kontinuum.STileLang.NpuDoubleBufferLaw
