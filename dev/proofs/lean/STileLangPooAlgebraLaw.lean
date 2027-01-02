/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Mechanical Proofs for S-Tile-Lang POO Architecture Algebra & Multi-Wave
Attention Super-Tiles (`STileLangPooAlgebraLaw`):
  - **Theorem 16a** (`orthogonal_mixin_composition_preserves_safety_invariants`):
    Any policy mixin whose owned-slot domain is disjoint from `SafetySlot`
    preserves ALL safety invariants under `.mix` composition.
  - **Theorem 16b** (`orthogonal_policy_mixins_commute`):
    Any two policy mixins with disjoint slot domains commute identically under
    `.mix` (`mix m1 (mix m2 base) = mix m2 (mix m1 base)`), certifying order-free
    orthogonal assembly (`BufferPolicy × CoreTopology × QuantPrologue × Epilogue`).
  - **Theorem 16c** (`cc_physics_override_sound_fail_closed`):
    `.cc` L1 Dynamic Config overrides preserve `NpuPhysicsWellFormed` for EVERY
    arbitrary override payload (non-positive overrides fall back fail-closed to base).
  - **Theorem 16d** (`simt_vs_bulk_pipe_lowering_contract_isolation`):
    Splitting `TileLoweringBase` into `SimtTileLoweringBase` and
    `BulkPipeTileLoweringBase` guarantees ZERO SIMT `warp-size` leakage into
    NPU Bulk-Pipe contracts and ZERO `PIPE_ALL` leakage into portable Bulk-Tile IR.
  - **Theorem 17a** (`multi_wave_two_pass_attention_pingpong_zero_deadlock_zero_war`):
    For EVERY wave count `W >= 1`, the 2-pass bidirectional Attention cross-core
    ping-pong (`AIC_QK <-> AIV_OnlineSoftmax <-> AIC_PV`, 2-slot `WS_scores[0..1]`
    and `WS_probs[0..1]`, 8 directed flags `qkRaw/qkWar/pvRaw/pvWar`) starts and
    terminates in empty state with zero deadlock, zero re-entrancy, zero leaks,
    and zero WAR clobber on both score and probability workspaces.
  - **Theorem 17b** (`online_softmax_block_merge_associative_exact`):
    Exact algebraic associativity of Flash Online-Softmax running-max /
    rescaled-denominator block merging `(m1, l1) ⊕ (m2, l2)` in exact scaled
    integer arithmetic (zero floating-point axioms).

Zero external imports (Lean 4 core only), `-DwarningAsError=true`,
0 `sorry`, 0 `axiom`.
-/

namespace Kontinuum.STileLang.PooAlgebraLaw

/-! ### Part 1: POO Mixin Orthogonality, Commutativity & Safety Preservation -/

inductive SlotKey where
  -- Safety-owned slots (immutable under policy mixins)
  | accumPrec
  | forbidPipeAll
  | fractalAlign
  | zeroVendorLeak
  -- Orthogonal policy axes (composed freely via `.mix`)
  | doubleBuffer
  | coreTopology
  | quantBits
  | epilogueOp
  deriving DecidableEq, Repr

def isSafetySlot : SlotKey → Bool
  | .accumPrec      => true
  | .forbidPipeAll  => true
  | .fractalAlign   => true
  | .zeroVendorLeak => true
  | _               => false

abbrev PooObject := SlotKey → Nat
abbrev PooMixin  := SlotKey → Option Nat

def mixApply (m : PooMixin) (base : PooObject) : PooObject :=
  fun k => match m k with
    | some v => v
    | none   => base k

def safetyInvariantsHold (obj : PooObject) : Prop :=
  obj .accumPrec = 32 ∧
  obj .forbidPipeAll = 1 ∧
  obj .fractalAlign = 512 ∧
  obj .zeroVendorLeak = 1

def mixinRespectsSafety (m : PooMixin) : Prop :=
  ∀ k, isSafetySlot k = true → m k = none

def mixinsDisjoint (m1 m2 : PooMixin) : Prop :=
  ∀ k, m1 k = none ∨ m2 k = none

/-- **Theorem 16a (POO Mixin Safety Preservation)**: Composing any policy mixin
    whose owned slots are disjoint from `SafetySlot` preserves all safety
    invariants identically. -/
theorem orthogonal_mixin_composition_preserves_safety_invariants
    (base : PooObject) (m : PooMixin)
    (hsafe : safetyInvariantsHold base)
    (horth : mixinRespectsSafety m) :
    safetyInvariantsHold (mixApply m base) := by
  rcases hsafe with ⟨h1, h2, h3, h4⟩
  refine ⟨?_, ?_, ?_, ?_⟩
  · simp [mixApply, horth .accumPrec rfl, h1]
  · simp [mixApply, horth .forbidPipeAll rfl, h2]
  · simp [mixApply, horth .fractalAlign rfl, h3]
  · simp [mixApply, horth .zeroVendorLeak rfl, h4]

/-- **Theorem 16b (Orthogonal Policy Mixin Commutativity)**: Any two policy
    mixins with disjoint owned-slot domains commute identically under `.mix`. -/
theorem orthogonal_policy_mixins_commute
    (base : PooObject) (m1 m2 : PooMixin)
    (hdisj : mixinsDisjoint m1 m2) :
    mixApply m1 (mixApply m2 base) = mixApply m2 (mixApply m1 base) := by
  funext k
  unfold mixApply
  rcases hdisj k with h1 | h2
  · rw [h1]
  · rw [h2]

/-! ### Part 2: `.cc` L1 Dynamic Config Override Soundness (Fail-Closed) -/

structure NpuPhysicsParams where
  hbmBw     : Nat
  l2Bw      : Nat
  l1Bw      : Nat
  ubBw      : Nat
  cubeOps   : Nat
  vecOps    : Nat
  aivRatio  : Nat
  ubCap     : Nat
  l1Cap     : Nat
  l0aCap    : Nat
  l0bCap    : Nat
  l0cCap    : Nat
  deriving DecidableEq, Repr

def NpuPhysicsWellFormed (p : NpuPhysicsParams) : Prop :=
  0 < p.hbmBw ∧ 0 < p.l2Bw ∧ 0 < p.l1Bw ∧ 0 < p.ubBw ∧
  0 < p.cubeOps ∧ 0 < p.vecOps ∧ 1 ≤ p.aivRatio ∧
  0 < p.ubCap ∧ 0 < p.l1Cap ∧ 0 < p.l0aCap ∧ 0 < p.l0bCap ∧ 0 < p.l0cCap

def posOr (cand base : Nat) : Nat :=
  if 0 < cand then cand else base

def ccOverridePhysics (base ov : NpuPhysicsParams) : NpuPhysicsParams :=
  { hbmBw    := posOr ov.hbmBw    base.hbmBw,
    l2Bw     := posOr ov.l2Bw     base.l2Bw,
    l1Bw     := posOr ov.l1Bw     base.l1Bw,
    ubBw     := posOr ov.ubBw     base.ubBw,
    cubeOps  := posOr ov.cubeOps  base.cubeOps,
    vecOps   := posOr ov.vecOps   base.vecOps,
    aivRatio := if 1 ≤ ov.aivRatio then ov.aivRatio else base.aivRatio,
    ubCap    := posOr ov.ubCap    base.ubCap,
    l1Cap    := posOr ov.l1Cap    base.l1Cap,
    l0aCap   := posOr ov.l0aCap   base.l0aCap,
    l0bCap   := posOr ov.l0bCap   base.l0bCap,
    l0cCap   := posOr ov.l0cCap   base.l0cCap }

private theorem posOr_pos {c b : Nat} (hb : 0 < b) : 0 < posOr c b := by
  unfold posOr
  split <;> omega

/-- **Theorem 16c (`.cc` Override Soundness)**: For EVERY well-formed base
    physics prototype and EVERY arbitrary override payload, `ccOverridePhysics`
    produces a strictly well-formed physics profile. -/
theorem cc_physics_override_sound_fail_closed
    (base ov : NpuPhysicsParams)
    (hbase : NpuPhysicsWellFormed base) :
    NpuPhysicsWellFormed (ccOverridePhysics base ov) := by
  rcases hbase with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
  refine ⟨posOr_pos h1, posOr_pos h2, posOr_pos h3, posOr_pos h4,
          posOr_pos h5, posOr_pos h6, ?_,
          posOr_pos h8, posOr_pos h9, posOr_pos h10, posOr_pos h11, posOr_pos h12⟩
  dsimp [ccOverridePhysics]
  split <;> omega

/-! ### Part 3: SIMT vs Bulk-Pipe Lowering Contract Isolation -/

inductive ExecutionModel where
  | simt
  | npuBulkPipe
  deriving DecidableEq, Repr

structure LoweringContract where
  model          : ExecutionModel
  hasWarpSize    : Bool
  hasPipeFlags   : Bool
  hasCube16      : Bool
  emitsPipeAll   : Bool
  deriving DecidableEq, Repr

def validSimtContract (c : LoweringContract) : Prop :=
  c.model = .simt ∧ c.hasWarpSize = true ∧ c.emitsPipeAll = false

def validBulkPipeContract (c : LoweringContract) : Prop :=
  c.model = .npuBulkPipe ∧ c.hasWarpSize = false ∧
  c.hasPipeFlags = true ∧ c.hasCube16 = true ∧ c.emitsPipeAll = false

/-- **Theorem 16d (SIMT / Bulk-Pipe Contract Isolation)**: The SIMT and
    NPU Bulk-Pipe lowering contracts are strictly disjoint (`hasWarpSize` never
    leaks into NPU Bulk-Pipe, and `PIPE_ALL` is forbidden in both). -/
theorem simt_vs_bulk_pipe_lowering_contract_isolation (c : LoweringContract) :
    ¬ (validSimtContract c ∧ validBulkPipeContract c) ∧
    (validBulkPipeContract c → c.hasWarpSize = false ∧ c.emitsPipeAll = false) := by
  constructor
  · intro ⟨hS, hB⟩
    have h1 := hS.1
    have h2 := hB.1
    rw [h1] at h2
    cases h2
  · intro hB
    exact ⟨hB.2.1, hB.2.2.2.2⟩

/-! ### Part 4: Multi-Wave 2-Pass Attention Cross-Core Ping-Pong Safety -/

/-- 12-bit operational state of the 2-pass Attention cross-core ping-pong:
    `AIC_QK -> WS_scores[0..1] -> AIV_OnlineSoftmax -> WS_probs[0..1] -> AIC_PV`. -/
structure AttnPipeState where
  qkRaw0 : Bool
  qkRaw1 : Bool
  qkWar0 : Bool
  qkWar1 : Bool
  pvRaw0 : Bool
  pvRaw1 : Bool
  pvWar0 : Bool
  pvWar1 : Bool
  scWs0  : Bool
  scWs1  : Bool
  prWs0  : Bool
  prWs1  : Bool
  deriving DecidableEq, Repr

def emptyAttnState : AttnPipeState :=
  { qkRaw0 := false, qkRaw1 := false, qkWar0 := false, qkWar1 := false,
    pvRaw0 := false, pvRaw1 := false, pvWar0 := false, pvWar1 := false,
    scWs0  := false, scWs1  := false, prWs0  := false, prWs1  := false }

def attnWarState (w0 w1 : Bool) : AttnPipeState :=
  { emptyAttnState with
    qkWar0 := w0, qkWar1 := w1,
    pvWar0 := w0, pvWar1 := w1 }

inductive AttnAction where
  | aicWaitQkWar  (s : Bool)
  | aicWriteScWs  (s : Bool)
  | aicSetQkRaw   (s : Bool)
  | aivWaitQkRaw  (s : Bool)
  | aivReadScWs   (s : Bool)
  | aivSetQkWar   (s : Bool)
  | aivWaitPvWar  (s : Bool)
  | aivWritePrWs  (s : Bool)
  | aivSetPvRaw   (s : Bool)
  | aicWaitPvRaw  (s : Bool)
  | aicReadPrWs   (s : Bool)
  | aicSetPvWar   (s : Bool)
  deriving DecidableEq, Repr

def stepAttn (st : AttnPipeState) (a : AttnAction) : Option AttnPipeState :=
  match a with
  | .aicWaitQkWar false => if st.qkWar0  then some { st with qkWar0 := false } else none
  | .aicWaitQkWar true  => if st.qkWar1  then some { st with qkWar1 := false } else none
  | .aicWriteScWs false => if !st.scWs0  then some { st with scWs0  := true  } else none
  | .aicWriteScWs true  => if !st.scWs1  then some { st with scWs1  := true  } else none
  | .aicSetQkRaw  false => if !st.qkRaw0 then some { st with qkRaw0 := true  } else none
  | .aicSetQkRaw  true  => if !st.qkRaw1 then some { st with qkRaw1 := true  } else none
  | .aivWaitQkRaw false => if st.qkRaw0  then some { st with qkRaw0 := false } else none
  | .aivWaitQkRaw true  => if st.qkRaw1  then some { st with qkRaw1 := false } else none
  | .aivReadScWs  false => if st.scWs0   then some { st with scWs0  := false } else none
  | .aivReadScWs  true  => if st.scWs1   then some { st with scWs1  := false } else none
  | .aivSetQkWar  false => if !st.qkWar0 then some { st with qkWar0 := true  } else none
  | .aivSetQkWar  true  => if !st.qkWar1 then some { st with qkWar1 := true  } else none
  | .aivWaitPvWar false => if st.pvWar0  then some { st with pvWar0 := false } else none
  | .aivWaitPvWar true  => if st.pvWar1  then some { st with pvWar1 := false } else none
  | .aivWritePrWs false => if !st.prWs0  then some { st with prWs0  := true  } else none
  | .aivWritePrWs true  => if !st.prWs1  then some { st with prWs1  := true  } else none
  | .aivSetPvRaw  false => if !st.pvRaw0 then some { st with pvRaw0 := true  } else none
  | .aivSetPvRaw  true  => if !st.pvRaw1 then some { st with pvRaw1 := true  } else none
  | .aicWaitPvRaw false => if st.pvRaw0  then some { st with pvRaw0 := false } else none
  | .aicWaitPvRaw true  => if st.pvRaw1  then some { st with pvRaw1 := false } else none
  | .aicReadPrWs  false => if st.prWs0   then some { st with prWs0  := false } else none
  | .aicReadPrWs  true  => if st.prWs1   then some { st with prWs1  := false } else none
  | .aicSetPvWar  false => if !st.pvWar0 then some { st with pvWar0 := true  } else none
  | .aicSetPvWar  true  => if !st.pvWar1 then some { st with pvWar1 := true  } else none

def runAttn (st : AttnPipeState) : List AttnAction → Option AttnPipeState
  | [] => some st
  | a :: as => match stepAttn st a with | none => none | some st' => runAttn st' as

private theorem runAttn_append (st st1 : AttnPipeState) (xs ys : List AttnAction)
    (h1 : runAttn st xs = some st1) :
    runAttn st (xs ++ ys) = runAttn st1 ys := by
  induction xs generalizing st with
  | nil => simp only [List.nil_append, runAttn] at h1 ⊢; cases h1; rfl
  | cons a as ih =>
      simp only [List.cons_append, runAttn] at h1 ⊢
      cases hs : stepAttn st a with
      | none => rw [hs] at h1; cases h1
      | some st' => rw [hs] at h1; exact ih st' h1

def attnWaveActions (i W : Nat) : List AttnAction :=
  let s : Bool := decide (i % 2 = 1)
  let needWar : Bool := decide (2 ≤ i)
  let emitWar : Bool := decide (i + 2 < W)
  (if needWar then [.aicWaitQkWar s] else []) ++
  [.aicWriteScWs s, .aicSetQkRaw s,
   .aivWaitQkRaw s, .aivReadScWs s] ++
  (if emitWar then [.aivSetQkWar s] else []) ++
  (if needWar then [.aivWaitPvWar s] else []) ++
  [.aivWritePrWs s, .aivSetPvRaw s,
   .aicWaitPvRaw s, .aicReadPrWs s] ++
  (if emitWar then [.aicSetPvWar s] else [])

def attnScheduleFrom : Nat → Nat → Nat → List AttnAction
  | _, 0, _ => []
  | i, n + 1, W => attnWaveActions i W ++ attnScheduleFrom (i + 1) n W

def attnSchedule (W : Nat) : List AttnAction := attnScheduleFrom 0 W W

private def aSlot0 (k W : Nat) : Bool :=
  if k % 2 = 0 then decide (1 ≤ k ∧ k < W) else decide (1 ≤ k ∧ k + 1 < W)

private def aSlot1 (k W : Nat) : Bool :=
  if k % 2 = 1 then decide (2 ≤ k ∧ k < W) else decide (2 ≤ k ∧ k + 1 < W)

private theorem attnWave_even (i W : Nat) (w0 w1 : Bool)
    (he : i % 2 = 0) (hp : w0 = decide (2 ≤ i)) :
    runAttn (attnWarState w0 w1) (attnWaveActions i W) =
      some (attnWarState (decide (i + 2 < W)) w1) := by
  have hs : decide (i % 2 = 1) = false := by simp [he]
  unfold attnWaveActions; rw [hs]; subst hp
  cases decide (2 ≤ i) <;> cases decide (i + 2 < W) <;> cases w1 <;> rfl

private theorem attnWave_odd (i W : Nat) (w0 w1 : Bool)
    (ho : i % 2 = 1) (hp : w1 = decide (2 ≤ i)) :
    runAttn (attnWarState w0 w1) (attnWaveActions i W) =
      some (attnWarState w0 (decide (i + 2 < W))) := by
  have hs : decide (i % 2 = 1) = true := by simp [ho]
  unfold attnWaveActions; rw [hs]; subst hp
  cases decide (2 ≤ i) <;> cases decide (i + 2 < W) <;> cases w0 <;> rfl

private theorem attnScheduleFrom_inv (i n W : Nat) (hb : i + n ≤ W) :
    runAttn (attnWarState (aSlot0 i W) (aSlot1 i W)) (attnScheduleFrom i n W) =
      some (attnWarState (aSlot0 (i + n) W) (aSlot1 (i + n) W)) := by
  induction n generalizing i with
  | zero => simp [attnScheduleFrom, runAttn]
  | succ m ih =>
      unfold attnScheduleFrom
      by_cases he : i % 2 = 0
      · have hp : aSlot0 i W = decide (2 ≤ i) := by
          unfold aSlot0; simp only [he, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr; simp only [decide_eq_true_eq]; omega
        have hstep := attnWave_even i W (aSlot0 i W) (aSlot1 i W) he hp
        have h1ne0 : ¬ (i + 1) % 2 = 0 := by omega
        have h1odd : (i + 1) % 2 = 1 := by omega
        have h0ne1 : ¬ i % 2 = 1 := by omega
        have hs0 : decide (i + 2 < W) = aSlot0 (i + 1) W := by
          unfold aSlot0; simp only [h1ne0, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr; simp only [decide_eq_true_eq]; omega
        have hs1 : aSlot1 i W = aSlot1 (i + 1) W := by
          unfold aSlot1; simp only [h0ne1, h1odd, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr; simp only [decide_eq_true_eq]; omega
        rw [runAttn_append _ _ _ _ hstep, hs0, hs1]
        have hrec := ih (i + 1) (by omega)
        have hidx : i + 1 + m = i + (m + 1) := by omega
        rw [hidx] at hrec; exact hrec
      · have ho : i % 2 = 1 := by omega
        have hp : aSlot1 i W = decide (2 ≤ i) := by
          unfold aSlot1; simp only [ho, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr; simp only [decide_eq_true_eq]; omega
        have hstep := attnWave_odd i W (aSlot0 i W) (aSlot1 i W) ho hp
        have h1ev : (i + 1) % 2 = 0 := by omega
        have h1ne1 : ¬ (i + 1) % 2 = 1 := by omega
        have hs0 : aSlot0 i W = aSlot0 (i + 1) W := by
          unfold aSlot0; simp only [he, h1ev, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr; simp only [decide_eq_true_eq]; omega
        have hs1 : decide (i + 2 < W) = aSlot1 (i + 1) W := by
          unfold aSlot1; simp only [h1ne1, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr; simp only [decide_eq_true_eq]; omega
        rw [runAttn_append _ _ _ _ hstep, hs0, hs1]
        have hrec := ih (i + 1) (by omega)
        have hidx : i + 1 + m = i + (m + 1) := by omega
        rw [hidx] at hrec; exact hrec

/-- **Theorem 17a (Multi-Wave 2-Pass Attention Ping-Pong Safety)**:
    For EVERY wave count `W >= 1`, the 2-pass `AIC_QK <-> AIV_OnlineSoftmax <-> AIC_PV`
    ping-pong schedule starts and terminates in `emptyAttnState` with zero
    deadlock, zero re-entrancy, and zero WAR clobber on `WS_scores` & `WS_probs`. -/
theorem multi_wave_two_pass_attention_pingpong_zero_deadlock_zero_war
    (W : Nat) (_hW : 1 ≤ W) :
    runAttn emptyAttnState (attnSchedule W) = some emptyAttnState := by
  have h0 : attnWarState (aSlot0 0 W) (aSlot1 0 W) = emptyAttnState := by
    simp [attnWarState, aSlot0, aSlot1, emptyAttnState]
  have hW' : attnWarState (aSlot0 W W) (aSlot1 W W) = emptyAttnState := by
    have hs0 : aSlot0 W W = false := by unfold aSlot0; split <;> simp <;> omega
    have hs1 : aSlot1 W W = false := by unfold aSlot1; split <;> simp <;> omega
    simp [attnWarState, hs0, hs1, emptyAttnState]
  have hmain := attnScheduleFrom_inv 0 W W (by omega)
  simp only [Nat.zero_add] at hmain
  rw [h0, hW'] at hmain
  exact hmain

/-! ### Part 5: Online-Softmax Running-Max & Rescaling Monoid Associativity -/

/-- Exact log-base-`B` scaled Online-Softmax block summary `(maxScore, scaledSum, scaledNum)`
    where `scaledSum` and `scaledNum` are shifted relative to `maxScore` by integer
    powers of a positive radix `B` (`B >= 1`, modeling `exp(m - m')` exactly without
    floating-point axioms). -/
structure OnlineSoftmaxBlock where
  m : Nat
  l : Nat
  o : Nat
  deriving DecidableEq, Repr

def scalePow (B d x : Nat) : Nat := x * (B ^ d)

def mergeOnlineSoftmax (B : Nat) (a b : OnlineSoftmaxBlock) : OnlineSoftmaxBlock :=
  let mNew := Nat.max a.m b.m
  let sa := B ^ (mNew - a.m)
  let sb := B ^ (mNew - b.m)
  { m := mNew,
    l := a.l * sa + b.l * sb,
    o := a.o * sa + b.o * sb }

private theorem pow_add_sub {B x y z : Nat} (hxy : x ≤ y) (hyz : y ≤ z) :
    B ^ (y - x) * B ^ (z - y) = B ^ (z - x) := by
  rw [← Nat.pow_add]
  congr 1
  omega

/-- **Theorem 17b (Online-Softmax Block-Merge Associativity)**:
    Splitting a K/V sequence across arbitrary multi-wave super-tiles and merging
    running `(m, l, o)` blocks is algebraically associative (`(a ⊕ b) ⊕ c = a ⊕ (b ⊕ c)`). -/
theorem online_softmax_block_merge_associative_exact
    (B : Nat) (a b c : OnlineSoftmaxBlock) :
    mergeOnlineSoftmax B (mergeOnlineSoftmax B a b) c =
      mergeOnlineSoftmax B a (mergeOnlineSoftmax B b c) := by
  unfold mergeOnlineSoftmax
  dsimp only
  have hm : Nat.max (Nat.max a.m b.m) c.m = Nat.max a.m (Nat.max b.m c.m) :=
    Nat.max_assoc a.m b.m c.m
  have ha_ab : a.m ≤ Nat.max a.m b.m := Nat.le_max_left _ _
  have hb_ab : b.m ≤ Nat.max a.m b.m := Nat.le_max_right _ _
  have hab_abc : Nat.max a.m b.m ≤ Nat.max (Nat.max a.m b.m) c.m := Nat.le_max_left _ _
  have hb_bc : b.m ≤ Nat.max b.m c.m := Nat.le_max_left _ _
  have hc_bc : c.m ≤ Nat.max b.m c.m := Nat.le_max_right _ _
  have hbc_abc : Nat.max b.m c.m ≤ Nat.max a.m (Nat.max b.m c.m) := Nat.le_max_right _ _
  have hpa := pow_add_sub (B := B) ha_ab hab_abc
  have hpb1 := pow_add_sub (B := B) hb_ab hab_abc
  have hpb2 := pow_add_sub (B := B) hb_bc hbc_abc
  have hpc := pow_add_sub (B := B) hc_bc hbc_abc
  rw [hm] at hpa hpb1
  congr 1
  · simp only [Nat.add_mul, Nat.mul_assoc, hm, hpa, hpb1, hpb2, hpc, Nat.add_assoc]
  · simp only [Nat.add_mul, Nat.mul_assoc, hm, hpa, hpb1, hpb2, hpc, Nat.add_assoc]

end Kontinuum.STileLang.PooAlgebraLaw
