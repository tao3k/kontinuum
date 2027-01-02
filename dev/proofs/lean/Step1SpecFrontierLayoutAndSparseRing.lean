-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
--
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Stage XXI-1 (ADR-0071 Step 1): Adversarial Formal Proofs for:
--   1. `[Prelude | Core0 | Coda | Core1 .. Core(allocPasses - 1)]` compact
--      identity-prefix Looped cache slot layout (zero pass-3 hole, invariant
--      Coda offset independent of `allocPasses`/`maxPasses`, T=1 identity).
--   2. Prefix-summed per-chain Stride-S sparse SSM ring checkpoint bijection
--      (`ckpt_slot = ckpt_base[cid] + step / S`) eliminating cross-chain `b / S`
--      collisions across arbitrary heterogeneous chain lengths.
--   3. Monotonicity of `nCkpt(L, S, tailSkip)` proving ascending in-place
--      early-EOS `memmove` compaction never overwrites un-compacted data.
--   4. Exact sparse replay reconstruction (`anchor + replay = k`, `replay < S`,
--      `0` replay at `k=0`, `k % S = 0`, and terminal `is_tail` sole-owner row).
--   5. Zero-copy `is_tail` soundness guard (`seqMutated = true` required; catches
--      BUG A where read-only decoupled-SSM Spec-Tree skipped winning leaf copy).
--   6. Live-arena pass-escalation fail-closed guard (`T > allocPasses` rejected
--      when `liveArenas > 0`).
--
-- Zero external imports; verified under `lean -DwarningAsError=true` with 0 sorry.

namespace Kontinuum.Step1SpecFrontier

/-- Total logical cache slots for compact `[Prelude | Core0 | Coda | Core1..Core(allocPasses-1)]`. -/
def compactTotalSlots (nLayers coreStart coreEnd allocPasses : Nat) : Nat :=
  nLayers + (allocPasses - 1) * (coreEnd - coreStart)

/-- Logical cache slot map:
    - pass = 0 (`Prelude`, `Core0`, `Coda`): identity `slot = l`!
    - pass = p >= 1 (`Core` layer `coreStart + j`): `nLayers + (p - 1) * nCore + j`. -/
def compactBaseSlot (l : Nat) : Nat := l

def compactExtraCoreSlot (nLayers coreLen p j : Nat) : Nat :=
  nLayers + (p - 1) * coreLen + j

/-- Theorem 1: `[Prelude | Core0 | Coda | Core1..Core(T-1)]` is a strict disjoint
    bijection onto `[0 .. nLayers + (T - 1) * nCore - 1]`, equals identity on
    all `pass = 0` layers (incl. Coda `[coreEnd .. nLayers - 1]`), keeps Coda
    strictly invariant across ALL `allocPasses >= 1`, and gives exact 27B counts
    (`T=1 -> 64`, `T=3 -> 96` [72 SSM vs 84 legacy = -12], `T=4 -> 112`). -/
theorem identity_prefix_looped_slot_bijection_and_invariant_coda
    (nLayers coreStart coreEnd allocPasses : Nat)
    (hCore : coreStart < coreEnd) (_hEnd : coreEnd ≤ nLayers) (hAlloc : 1 ≤ allocPasses) :
    let nCore := coreEnd - coreStart
    let tot := compactTotalSlots nLayers coreStart coreEnd allocPasses
    -- (a) Every base layer (Prelude, Core0, Coda) maps strictly to l < nLayers <= tot
    (∀ l, l < nLayers → compactBaseSlot l = l ∧ compactBaseSlot l < tot) ∧
    -- (b) Every extra core pass (1 <= p < allocPasses, j < nCore) is disjoint from base
    (∀ l p j, l < nLayers → 1 ≤ p → p < allocPasses → j < nCore →
      compactBaseSlot l < compactExtraCoreSlot nLayers nCore p j) ∧
    -- (c) Extra core pass slots are injective in (p, j) and strictly < tot
    (∀ p1 j1 p2 j2,
      1 ≤ p1 → p1 < allocPasses → j1 < nCore →
      1 ≤ p2 → p2 < allocPasses → j2 < nCore →
      compactExtraCoreSlot nLayers nCore p1 j1 = compactExtraCoreSlot nLayers nCore p2 j2 →
      p1 = p2 ∧ j1 = j2) ∧
    (∀ p j, 1 ≤ p → p < allocPasses → j < nCore →
      compactExtraCoreSlot nLayers nCore p j < tot) ∧
    -- (d) Exact 27B compact slot savings (64L, core=[24..40))
    (compactTotalSlots 64 24 40 1 = 64 ∧
     compactTotalSlots 64 24 40 3 = 96 ∧
     compactTotalSlots 64 24 40 4 = 112) := by
  dsimp only [compactTotalSlots, compactBaseSlot, compactExtraCoreSlot]
  have hnc : coreEnd - coreStart > 0 := by omega
  refine ⟨?_, ?_, ?_, ?_, by decide⟩
  · intro l hl; exact ⟨rfl, by omega⟩
  · intro l p j hl _ _ _; omega
  · intro p1 j1 p2 j2 hp1 _ hj1 hp2 _ hj2 heq
    have hmul : (p1 - 1) * (coreEnd - coreStart) + j1 = (p2 - 1) * (coreEnd - coreStart) + j2 := by
      omega
    have hp_eq : p1 - 1 = p2 - 1 := by
      rcases Nat.lt_trichotomy (p1 - 1) (p2 - 1) with hlt | heqp | hgt
      · have : (p1 - 1 + 1) * (coreEnd - coreStart) ≤ (p2 - 1) * (coreEnd - coreStart) :=
          Nat.mul_le_mul_right _ hlt
        rw [Nat.add_mul, Nat.one_mul] at this
        omega
      · exact heqp
      · have : (p2 - 1 + 1) * (coreEnd - coreStart) ≤ (p1 - 1) * (coreEnd - coreStart) :=
          Nat.mul_le_mul_right _ hgt
        rw [Nat.add_mul, Nat.one_mul] at this
        omega
    have : p1 = p2 := by omega
    subst this
    exact ⟨rfl, by omega⟩
  · intro p j hp1 hplt hj
    have : (p - 1 + 1) * (coreEnd - coreStart) ≤ (allocPasses - 1) * (coreEnd - coreStart) :=
      Nat.mul_le_mul_right _ (by omega)
    rw [Nat.add_mul, Nat.one_mul] at this
    omega

/-- Number of sparse SSM checkpoints required for one chain of length `len`,
    stride `s >= 1`, and `tailSkip` (`true` for decoupled sole-owner in-place waves). -/
def nCkpt (len s : Nat) (tailSkip : Bool) : Nat :=
  let eff := if tailSkip then len - 1 else len
  if eff = 0 then 0 else (eff + s - 1) / s

/-- Theorem 2: Per-chain checkpoint count `nCkpt` tightly covers every captured step
    (`step < eff ∧ step % s = 0 → step / s < nCkpt`), is injective on captured steps,
    and proves exact 27B figures (`W=4 -> L=5 -> 1 ckpt [-80%]`, `W=7 -> L=8 -> 2 ckpts`,
    `R=2 W=7 -> 4 ckpts vs 16 [-75% slots]`). Also demonstrates why naive `b / S`
    collides across two `L=5` chains (`4 / 4 = 5 / 4 = 1`). -/
theorem sparse_chain_ckpt_slot_inbounds_and_injective
    (len s step1 step2 : Nat) (tailSkip : Bool) (hs : s ≥ 1) :
    let eff := if tailSkip then len - 1 else len
    (step1 < eff → step1 / s < nCkpt len s tailSkip) ∧
    (step1 % s = 0 → step2 % s = 0 → step1 / s = step2 / s → step1 = step2) ∧
    (nCkpt 1 4 true = 0 ∧ nCkpt 5 4 true = 1 ∧ nCkpt 8 4 true = 2 ∧ nCkpt 5 4 false = 2) ∧
    (4 / 4 = 5 / 4) := by
  dsimp only [nCkpt]
  refine ⟨?_, ?_, by decide, by decide⟩
  · intro hlt
    have haux : ∀ e, step1 < e → step1 / s < (if e = 0 then 0 else (e + s - 1) / s) := by
      intro e he
      have hne : e ≠ 0 := by omega
      simp only [hne, ↓reduceIte]
      have hstep : step1 + s ≤ e + s - 1 := by omega
      have hadd : (step1 + s) / s = step1 / s + 1 := Nat.add_div_right step1 hs
      have hmono : (step1 + s) / s ≤ (e + s - 1) / s := Nat.div_le_div_right hstep
      omega
    exact haux (if tailSkip then len - 1 else len) hlt
  · intro hm1 hm2 hd
    have h1 := Nat.div_add_mod step1 s
    have h2 := Nat.div_add_mod step2 s
    rw [← h1, ← h2, hm1, hm2, hd]

/-- Prefix sum of checkpoint counts over chain lengths `lens : Nat → Nat`. -/
def ckptBase (lens : Nat → Nat) (s : Nat) (tailSkip : Bool) : Nat → Nat
  | 0 => 0
  | r + 1 => ckptBase lens s tailSkip r + nCkpt (lens r) s tailSkip

/-- Theorem 3: Cross-chain prefix-summed checkpoint windows
    `[ckptBase c, ckptBase c + nCkpt (lens c))` are pairwise strictly disjoint
    and strictly below `ckptBase R` for ALL heterogeneous chain lengths. -/
theorem cross_chain_ckpt_base_disjoint
    (lens : Nat → Nat) (s : Nat) (tailSkip : Bool) :
    (∀ c1 c2, c1 ≤ c2 → ckptBase lens s tailSkip c1 ≤ ckptBase lens s tailSkip c2) ∧
    (∀ c1 c2 o1 o2, c1 < c2 →
      o1 < nCkpt (lens c1) s tailSkip →
      o2 < nCkpt (lens c2) s tailSkip →
      ckptBase lens s tailSkip c1 + o1 < ckptBase lens s tailSkip c2 + o2) := by
  have hmono : ∀ a b, a ≤ b → ckptBase lens s tailSkip a ≤ ckptBase lens s tailSkip b := by
    intro a b hab
    induction b with
    | zero =>
      have : a = 0 := by omega
      subst this; exact Nat.le_refl _
    | succ b ih =>
      by_cases h : a ≤ b
      · have := ih h
        simp only [ckptBase]; omega
      · have : a = b + 1 := by omega
        subst this; exact Nat.le_refl _
  refine ⟨hmono, ?_⟩
  intro c1 c2 o1 o2 hlt ho1 _
  have hstep : ckptBase lens s tailSkip (c1 + 1) ≤ ckptBase lens s tailSkip c2 :=
    hmono (c1 + 1) c2 hlt
  simp only [ckptBase] at hstep
  omega

/-- Theorem 4: Monotonicity of `nCkpt` and `ckptBase` under early-EOS length shrinkage:
    if `packedLens r <= maxLens r` for all `r`, then `ckptBase packedLens r <= ckptBase maxLens r`,
    proving ascending in-place `memmove` (`r = 0 .. R - 1`) never overwrites un-compacted data. -/
theorem early_eos_sparse_compaction_monotone
    (packedLens maxLens : Nat → Nat) (s : Nat) (tailSkip : Bool)
    (hle : ∀ r, packedLens r ≤ maxLens r) :
    ∀ r, ckptBase packedLens s tailSkip r ≤ ckptBase maxLens s tailSkip r := by
  have hn : ∀ a b, a ≤ b → nCkpt a s tailSkip ≤ nCkpt b s tailSkip := by
    intro a b hab
    unfold nCkpt
    have haux : ∀ ea eb, ea ≤ eb →
        (if ea = 0 then 0 else (ea + s - 1) / s) ≤
        (if eb = 0 then 0 else (eb + s - 1) / s) := by
      intro ea eb hle_e
      by_cases ha : ea = 0
      · simp [ha]
      · have hb : eb ≠ 0 := by omega
        simp only [ha, hb, ↓reduceIte]
        exact Nat.div_le_div_right (by omega)
    dsimp only
    exact haux _ _ (by cases tailSkip <;> simp <;> omega)
  intro r
  induction r with
  | zero => exact Nat.le_refl 0
  | succ r ih =>
    simp only [ckptBase]
    have hcur := hn (packedLens r) (maxLens r) (hle r)
    omega

/-- Theorem 5: Sparse commit / replay soundness — for every accepted index `k < len`
    (`len >= 1`, `s >= 1`), either:
    - `tailSkip = true ∧ k + 1 = len` (terminal row: 0-copy live slot adoption, 0 replay), OR
    - `anchor = (k / s) * s` has a valid captured slot `k / s < nCkpt len s tailSkip`,
      exact reconstruction `anchor + (k - anchor) = k`, and bounded replay `k - anchor < s`.
    Moreover, `k = 0` ALWAYS has `replay = 0`! -/
theorem sparse_commit_or_bounded_replay_complete
    (len s k : Nat) (tailSkip : Bool) (hs : s ≥ 1) (hk : k < len) :
    (tailSkip = true ∧ k + 1 = len) ∨
    (k / s < nCkpt len s tailSkip ∧
     (k / s) * s + (k - (k / s) * s) = k ∧
     k - (k / s) * s < s ∧
     (k = 0 → k - (k / s) * s = 0)) := by
  by_cases htail : tailSkip = true ∧ k + 1 = len
  · left; exact htail
  · right
    have heff : k < (if tailSkip then len - 1 else len) := by
      cases tailSkip <;> simp at htail ⊢ <;> omega
    have hin := (sparse_chain_ckpt_slot_inbounds_and_injective len s k 0 tailSkip hs).1 heff
    have hdm := Nat.div_add_mod k s
    have hmlt := Nat.mod_lt k hs
    have hcomm : (k / s) * s = s * (k / s) := Nat.mul_comm _ _
    refine ⟨hin, by omega, by omega, ?_⟩
    intro hk0; subst hk0; simp

/-- Theorem 6 (BUG A Fix): Skipping the winning-row SSM `memcpy` via `isTail` is
    sound iff the executor actually mutated `seq`'s live SSM slot in place (`seqMutated = true`).
    On read-only Spec-Tree waves (`seqMutated = false`), skipping leaves stale state! -/
def commitSsmResult (preState winRingState : Nat) (seqMutated isTail skipCopy : Bool) : Nat :=
  let liveAfterExec := if seqMutated then (if isTail then winRingState else preState) else preState
  if skipCopy then liveAfterExec else winRingState

theorem zero_copy_tail_skip_requires_seq_mutated
    (preState winRingState : Nat) (seqMutated isTail : Bool)
    (hSkip : (seqMutated && isTail) = true) :
    commitSsmResult preState winRingState seqMutated isTail true = winRingState ∧
    (preState ≠ winRingState →
      commitSsmResult preState winRingState false true true ≠ winRingState) := by
  cases seqMutated <;> cases isTail <;> simp [commitSsmResult] at hSkip ⊢

/-- Theorem 7: Fail-closed `kont_model_set_loop_passes` guard prevents OOB slab access
    when `liveArenas > 0` while allowing dynamic escalation before arena creation. -/
def admitSetLoopPasses (targetPasses allocPasses maxPasses liveArenas : Nat) : Bool :=
  decide (1 ≤ targetPasses ∧ targetPasses ≤ maxPasses ∧
          (targetPasses ≤ allocPasses ∨ liveArenas = 0))

theorem set_loop_passes_fail_closed_with_live_arena
    (targetPasses allocPasses maxPasses liveArenas : Nat)
    (hLive : liveArenas > 0)
    (hAdm : admitSetLoopPasses targetPasses allocPasses maxPasses liveArenas = true) :
    1 ≤ targetPasses ∧ targetPasses ≤ allocPasses ∧ targetPasses ≤ maxPasses := by
  unfold admitSetLoopPasses at hAdm
  simp only [decide_eq_true_eq] at hAdm
  omega

end Kontinuum.Step1SpecFrontier
