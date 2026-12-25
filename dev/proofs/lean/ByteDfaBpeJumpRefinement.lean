/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Challenge C2 (ADR-0073 Plane A Adversarial Red-Team):
  Byte-DFA Jump-Forward vs. BPE Non-Uniqueness, Multi-Byte UTF-8 &
  `token_type == 4` Special-Token Aliasing, Token-Singleton Equivalence,
  and Non-Associative `B = L` Batch-Sync 0-ULP Conditions
  (`ByteDfaBpeJumpRefinement.lean`).

  Zero-import standalone Lean 4 suite (auto-discovered by FunFlow DAG,
  verified with `-DwarningAsError=true`, zero `sorry`, zero custom axioms).

  Audited baselines & gap discovered in C0:
    - `ForcedDecodeSpan.lean` (Tier-1) ALREADY correctly demands a unique legal
      token ID across the entire vocabulary (`collect ... = some [id]`).
    - `ADR-0073` §2 Plane A + `Qwen4EscapeVelocitySafety.lean` (Thm 4) regressed
      to claiming byte-level DFA `out_degree == 1` preserves 0-ULP equivalence.
      Theorems 1-3 below formally REFUTE naive byte-level `out_degree == 1` on
      standard BPE, multi-byte CJK UTF-8, and GGUF `token_type == 4` tokens.
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

namespace Kontinuum.Challenge.C2ByteDfaBpeJump

/-! ### 1. Byte-Level DFA, BPE Vocabulary & Masked Greedy Semantics -/

structure ByteDFA where
  step : Nat → Nat → Option Nat

def ByteDFA.runBytes (d : ByteDFA) (q : Nat) : List Nat → Option Nat
  | [] => some q
  | b :: bs =>
    match d.step q b with
    | none => none
    | some q' => d.runBytes q' bs

/-- Byte-level determinism predicate: state `q` has at most one legal outgoing byte. -/
def ByteDFA.byteOutLeOne (d : ByteDFA) (q : Nat) : Prop :=
  ∀ b1 b2 q1 q2, d.step q b1 = some q1 → d.step q b2 = some q2 → b1 = b2 ∧ q1 = q2

/-- Byte-level `out_degree == 1` predicate at state `q`. -/
def ByteDFA.byteOutEqOne (d : ByteDFA) (q : Nat) : Prop :=
  ∃ b q', d.step q b = some q' ∧ ∀ b2 q2, d.step q b2 = some q2 → b2 = b ∧ q2 = q'

structure BpeEntry where
  id        : Nat
  bytes     : List Nat
  isSpecial : Bool := false   -- true for GGUF `token_type == 4` (`<think>`, `<tool_call>`, ...)
  deriving DecidableEq

/-- All vocabulary entries whose byte piece transitions cleanly from DFA state `q`. -/
def legalTokenIds (vocab : List BpeEntry) (d : ByteDFA) (q : Nat) : List Nat :=
  (vocab.filter (fun e => (d.runBytes q e.bytes).isSome)).map BpeEntry.id

/-- Deterministic masked argmax with first-occurrence tie-breaking (strictly `>` updates). -/
def maskedArgmax (score : Nat → Int) : List Nat → Option Nat
  | [] => none
  | t :: ts =>
    some (ts.foldl (fun best cand => if score cand > score best then cand else best) t)

/-! ### 2. Explicit Refutations of Naive Byte-Level `out_degree == 1` -/

/-- Minimal deterministic chain DFA for a fixed byte list `target`:
    state `i` accepts ONLY `target[i]` and transitions to `i + 1`. -/
def chainDfa (target : List Nat) : ByteDFA where
  step q b :=
    match target[q]? with
    | some expected => if b = expected then some (q + 1) else none
    | none => none

private theorem chainDfa_byteOutEqOne (target : List Nat) (q : Nat) (hq : q < target.length) :
    (chainDfa target).byteOutEqOne q := by
  refine ⟨target[q]'hq, q + 1, ?_, ?_⟩
  · simp [chainDfa, List.getElem?_eq_getElem hq]
  · intro b2 q2 hstep
    simp only [chainDfa, List.getElem?_eq_getElem hq] at hstep
    split at hstep
    · rename_i heq; injection hstep with hq'; exact ⟨heq, hq'.symm⟩
    · contradiction

/-- Theorem 1 (Refutation #1 — Standard BPE Sub-Token Splitting):
    Even when EVERY byte state along `"ab"` (`[97, 98]`) has byte-level `out_degree == 1`,
    a BPE vocabulary containing `{0:"a", 1:"b", 2:"ab"}` yields TWO legal tokens `[0, 2]`
    at state `0`. Greedy longest-match Jump-Forward emits `[2]`, whereas serial masked
    argmax emits `[0, 1]` whenever `score(0) > score(2)` — violating 0-ULP! -/
theorem refute_byte_out_degree_one_bpe_split :
    let d := chainDfa [97, 98]
    let vocab : List BpeEntry := [⟨0, [97], false⟩, ⟨1, [98], false⟩, ⟨2, [97, 98], false⟩]
    let score : Nat → Int := fun t => if t = 0 then 10 else if t = 2 then 5 else 1
    d.byteOutEqOne 0 ∧
    d.byteOutEqOne 1 ∧
    legalTokenIds vocab d 0 = [0, 2] ∧
    (legalTokenIds vocab d 0).length = 2 ∧
    maskedArgmax score (legalTokenIds vocab d 0) = some 0 ∧
    maskedArgmax score (legalTokenIds vocab d 1) = some 1 ∧
    ([0, 1] : List Nat) ≠ [2] := by
  refine ⟨chainDfa_byteOutEqOne [97, 98] 0 (by decide),
          chainDfa_byteOutEqOne [97, 98] 1 (by decide),
          by decide, by decide, by decide, by decide, by decide⟩

/-- Theorem 2 (Refutation #2 — Multi-Byte CJK UTF-8 Split Pieces):
    Along the unique 3-byte UTF-8 sequence for U+9F98 (`[0xE9, 0xBE, 0x98]`), every byte
    state has `byteOutEqOne`, yet a BPE vocab with both partial UTF-8 bytes `[0xE9, 0xBE]`
    + `[0x98]` and full scalar `[0xE9, 0xBE, 0x98]` admits 2 distinct legal tokens at `q=0`. -/
theorem refute_partial_multibyte_utf8_byte_jump :
    let d := chainDfa [0xE9, 0xBE, 0x98]
    let vocab : List BpeEntry :=
      [⟨10, [0xE9, 0xBE], false⟩, ⟨11, [0x98], false⟩, ⟨12, [0xE9, 0xBE, 0x98], false⟩]
    d.byteOutEqOne 0 ∧ d.byteOutEqOne 1 ∧ d.byteOutEqOne 2 ∧
    legalTokenIds vocab d 0 = [10, 12] ∧
    (legalTokenIds vocab d 0).length = 2 := by
  refine ⟨chainDfa_byteOutEqOne [0xE9, 0xBE, 0x98] 0 (by decide),
          chainDfa_byteOutEqOne [0xE9, 0xBE, 0x98] 1 (by decide),
          chainDfa_byteOutEqOne [0xE9, 0xBE, 0x98] 2 (by decide),
          by decide, by decide⟩

/-- Theorem 3 (Refutation #3 — GGUF `token_type == 4` Special-Token Aliasing):
    When an atomic user-defined special token (e.g. `<think>` = 248068) shares surface bytes
    with ordinary character tokens, byte-level `out_degree == 1` admits BOTH the special
    token and the literal prefix token, breaking both 0-ULP and chat-template semantics! -/
theorem refute_special_token_type4_aliasing :
    let d := chainDfa [60, 116]  -- abbreviated `<t` surface
    let vocab : List BpeEntry :=
      [⟨0, [60], false⟩, ⟨1, [116], false⟩, ⟨248068, [60, 116], true⟩]
    d.byteOutEqOne 0 ∧ d.byteOutEqOne 1 ∧
    legalTokenIds vocab d 0 = [0, 248068] ∧
    (legalTokenIds vocab d 0).length = 2 := by
  refine ⟨chainDfa_byteOutEqOne [60, 116] 0 (by decide),
          chainDfa_byteOutEqOne [60, 116] 1 (by decide),
          by decide, by decide⟩

/-! ### 3. Exact Necessary & Sufficient Condition: Token-Level Singleton Mask -/

private theorem foldl_argmax_beats_all (score : Nat → Int) (init : Nat) (ts : List Nat) :
    let best := ts.foldl (fun b c => if score c > score b then c else b) init
    score init ≤ score best ∧ ∀ x ∈ ts, score x ≤ score best := by
  induction ts generalizing init with
  | nil => simp
  | cons y ys ih =>
    simp only [List.foldl_cons]
    by_cases hy : score y > score init
    · simp only [hy, ↓reduceIte]
      obtain ⟨h1, h2⟩ := ih y
      refine ⟨by omega, ?_⟩
      intro x hx
      simp only [List.mem_cons] at hx
      rcases hx with rfl | hmem
      · exact h1
      · exact h2 x hmem
    · simp only [hy, ↓reduceIte]
      obtain ⟨h1, h2⟩ := ih init
      refine ⟨h1, ?_⟩
      intro x hx
      simp only [List.mem_cons] at hx
      rcases hx with rfl | hmem
      · omega
      · exact h2 x hmem

/-- Theorem 4 (Exact `↔` Characterization of Model-Independent 0-ULP Forced Emission):
    For any duplicate-free legal token list `legal`, emitting `t*` agrees with
    `maskedArgmax score legal` across ALL possible logit scoring functions `score : Nat → Int`
    IF AND ONLY IF `legal = [t*]` (matches `ForcedDecodeSpan.lean` `collect ... = some [id]`). -/
theorem token_jump_0ulp_iff_singleton (legal : List Nat) (tStar : Nat) (hnd : legal.Nodup) :
    (∀ score : Nat → Int, maskedArgmax score legal = some tStar) ↔ legal = [tStar] := by
  constructor
  · intro hall
    cases legal with
    | nil =>
      have h0 := hall (fun _ => 0)
      simp [maskedArgmax] at h0
    | cons a rest =>
      cases rest with
      | nil =>
        have h0 := hall (fun _ => 0)
        simp [maskedArgmax] at h0
        subst h0; rfl
      | cons b bs =>
        -- Pick an adversarial logit vector scoring the element != tStar strictly higher!
        rw [List.nodup_cons] at hnd
        have hne : a ≠ b := fun heq => hnd.1 (heq ▸ by simp)
        by_cases hat : a = tStar
        · subst hat
          let adv : Nat → Int := fun x => if x = b then 1 else 0
          have heq := hall adv
          simp only [maskedArgmax, Option.some.injEq] at heq
          have hb := (foldl_argmax_beats_all adv a (b :: bs)).2 b (by simp)
          rw [heq] at hb
          simp [adv, hne] at hb
        · let adv : Nat → Int := fun x => if x = a then 1 else 0
          have heq := hall adv
          simp only [maskedArgmax, Option.some.injEq] at heq
          have ha := (foldl_argmax_beats_all adv a (b :: bs)).1
          rw [heq] at ha
          have hna : tStar ≠ a := fun h => hat h.symm
          simp [adv, hna] at ha
  · intro heq score
    subst heq
    simp [maskedArgmax]

/-! ### 4. Exact Sufficient Condition Linking Byte-Unique DFA to Token Singleton -/

def isPrefix (xs ys : List Nat) : Prop := ∃ suf, ys = xs ++ suf

def prefixFreeVocab (vocab : List BpeEntry) : Prop :=
  ∀ e1 ∈ vocab, ∀ e2 ∈ vocab, isPrefix e1.bytes e2.bytes → e1 = e2

private theorem runBytes_byteOutLeOne_prefix_comparable
    (d : ByteDFA) (hDet : ∀ q, d.byteOutLeOne q) :
    ∀ (xs ys : List Nat) (q : Nat),
      (d.runBytes q xs).isSome = true →
      (d.runBytes q ys).isSome = true →
      isPrefix xs ys ∨ isPrefix ys xs
  | [], ys, _, _, _ => Or.inl ⟨ys, by simp⟩
  | xs, [], _, _, _ => Or.inr ⟨xs, by simp⟩
  | x :: xs, y :: ys, q, hx, hy => by
    simp only [ByteDFA.runBytes] at hx hy
    cases hsx : d.step q x with
    | none => simp [hsx] at hx
    | some qx =>
      cases hsy : d.step q y with
      | none => simp [hsy] at hy
      | some qy =>
        obtain ⟨hxy, hqeq⟩ := hDet q x y qx qy hsx hsy
        subst hxy; subst hqeq
        simp only [hsx] at hx
        simp only [hsx] at hy
        rcases runBytes_byteOutLeOne_prefix_comparable d hDet xs ys qx hx hy with
          ⟨s, hs⟩ | ⟨s, hs⟩
        · exact Or.inl ⟨s, by simp [hs]⟩
        · exact Or.inr ⟨s, by simp [hs]⟩

/-- Theorem 5 (Prefix-Free Bridge Theorem):
    If a vocabulary is prefix-free (no active token's byte piece is a prefix of another,
    including duplicate IDs/special aliases) AND the DFA has `byteOutLeOne` everywhere,
    then at EVERY state `q`, `legalTokenIds vocab d q` contains AT MOST ONE token! -/
theorem prefix_free_byte_unique_implies_at_most_one_token
    (vocab : List BpeEntry) (d : ByteDFA) (q : Nat)
    (hnd : vocab.Nodup)
    (hPF : prefixFreeVocab vocab)
    (hDet : ∀ s, d.byteOutLeOne s) :
    (legalTokenIds vocab d q).length ≤ 1 := by
  unfold legalTokenIds
  rw [List.length_map]
  have hfnd : (vocab.filter (fun e => (d.runBytes q e.bytes).isSome)).Nodup := hnd.filter _
  cases hfilt : vocab.filter (fun e => (d.runBytes q e.bytes).isSome) with
  | nil => simp
  | cons e1 rest =>
    cases rest with
    | nil => simp
    | cons e2 _ =>
      have hm1 : e1 ∈ vocab.filter (fun e => (d.runBytes q e.bytes).isSome) := by simp [hfilt]
      have hm2 : e2 ∈ vocab.filter (fun e => (d.runBytes q e.bytes).isSome) := by simp [hfilt]
      rw [List.mem_filter] at hm1 hm2
      have heq : e1 = e2 := by
        rcases runBytes_byteOutLeOne_prefix_comparable d hDet e1.bytes e2.bytes q hm1.2 hm2.2 with
          hp | hp
        · exact hPF e1 hm1.1 e2 hm2.1 hp
        · exact (hPF e2 hm2.1 e1 hm1.1 hp).symm
      rw [hfilt, List.nodup_cons] at hfnd
      exact absurd (by simp [heq]) hfnd.1

/-! ### 5. Multi-Step Forced Span Equivalence (Bridging to `ForcedDecodeSpan.lean`) -/

def serialMaskedDecode
    (stepState : Nat → Nat → Nat)
    (legalAt : Nat → List Nat)
    (scoreAt : Nat → Nat → Int)
    (q : Nat) : Nat → List Nat
  | 0 => []
  | n + 1 =>
    match maskedArgmax (scoreAt q) (legalAt q) with
    | none => []
    | some t => t :: serialMaskedDecode stepState legalAt scoreAt (stepState q t) n

def isSingletonForcedSpan
    (stepState : Nat → Nat → Nat)
    (legalAt : Nat → List Nat) : Nat → List Nat → Prop
  | _, [] => True
  | q, t :: ts => legalAt q = [t] ∧ isSingletonForcedSpan stepState legalAt (stepState q t) ts

/-- Theorem 6 (Inductive Multi-Step 0-ULP Forced-Span Equivalence):
    Any token span verified to have singleton legal masks at every step produces the
    EXACT same token list as `fs.length` steps of serial masked greedy decoding,
    regardless of the neural network's logits `scoreAt`. -/
theorem forced_span_multi_step_exact
    (stepState : Nat → Nat → Nat)
    (legalAt : Nat → List Nat)
    (scoreAt : Nat → Nat → Int)
    (q : Nat) (fs : List Nat)
    (hForced : isSingletonForcedSpan stepState legalAt q fs) :
    serialMaskedDecode stepState legalAt scoreAt q fs.length = fs := by
  induction fs generalizing q with
  | nil => simp [serialMaskedDecode]
  | cons t ts ih =>
    rcases hForced with ⟨hsing, hrest⟩
    simp only [List.length_cons, serialMaskedDecode, hsing, maskedArgmax]
    exact congrArg (t :: ·) (ih (stepState q t) hrest)

/-! ### 6. Non-Associative `B = L` Batch-Sync 0-ULP vs. Parallel-Scan Divergence -/

def serialRecurrence {α β : Type} (upd : α → β → α) (s0 : α) : List β → α
  | [] => s0
  | x :: xs => serialRecurrence upd (upd s0 x) xs

def batchLeftFoldSync {α β : Type} (upd : α → β → α) (s0 : α) (xs : List β) : α :=
  xs.foldl upd s0

/-- Rounded midpoint operator modeling finite-precision floating-point non-associativity. -/
def roundAdd (a b : Int) : Int := (a + b) / 2

/-- Theorem 7 (`B = L` Batch-Sync 0-ULP Condition & Parallel-Scan Refutation):
      1. If `B = L` KV/SSM sync executes the exact same sequential left-fold tree as `L`
         serial `B = 1` steps, final state is bit-identical (`=`) for ANY (even non-associative)
         floating-point operator `upd`.
      2. If `B = L` sync re-associates into a parallel tree/chunk scan (e.g. Blelloch scan
         or reordered AMX reduction), output DIVERGES on finite-precision arithmetic:
         `((0 ⊕ 1) ⊕ 1) ⊕ 2 = 1 ≠ 0 = (0 ⊕ 1) ⊕ (1 ⊕ 2)` (must be barred from `Audit0ULP`!). -/
theorem batch_sync_0ulp_exact_and_nonassoc_refutation :
    (∀ {α β : Type} (upd : α → β → α) (s0 : α) (xs : List β),
      batchLeftFoldSync upd s0 xs = serialRecurrence upd s0 xs) ∧
    (roundAdd (roundAdd (roundAdd 0 1) 1) 2 ≠ roundAdd (roundAdd 0 1) (roundAdd 1 2)) := by
  constructor
  · intro α β upd s0 xs
    induction xs generalizing s0 with
    | nil => rfl
    | cons x rest ih => exact ih (upd s0 x)
  · decide

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

def byteDfaNaiveOutDegreeOneBpeWitness : List BpeEntry × List Nat :=
  ([⟨0, [97], false⟩, ⟨1, [98], false⟩, ⟨2, [97, 98], false⟩], [97, 98])

theorem byte_dfa_naive_out_degree_one_bpe_split_refuted :
    ¬ (∀ x : List BpeEntry × List Nat,
      (fun y => decide (y.2.length ≥ 2)) x = true →
      (legalTokenIds x.1 (chainDfa x.2) 0).length ≤ 1) :=
  refuteCostDomination_disproves [byteDfaNaiveOutDegreeOneBpeWitness]
    (fun y => decide (y.2.length ≥ 2))
    (fun y => (legalTokenIds y.1 (chainDfa y.2) 0).length)
    (fun _ => 1)
    byteDfaNaiveOutDegreeOneBpeWitness rfl

bind_code_contract byteDfaBpeJumpRefinementContract
  entry: byteDfaBpeJumpRefinementEntry
  require_probes: [conformanceProbe "byte-dfa-bpe-jump-refinement:quint-loader-check",
                   goalAttackProbe "byte-dfa-bpe-jump-refinement:goal:byte-dfa-continuation-repair-and-release-corner",
                   goalAttackProbe "byte-dfa-bpe-jump-refinement:goal:byte-dfa-continuation-repair-master-safety",
                   optimizationRefuteProbe "byte-dfa-bpe-jump-refinement:attack:byte-dfa-naive-out-degree-one-bpe-split-counterexample"]
  proves: [refute_byte_out_degree_one_bpe_split,
           refute_partial_multibyte_utf8_byte_jump,
           refute_special_token_type4_aliasing,
           token_jump_0ulp_iff_singleton,
           prefix_free_byte_unique_implies_at_most_one_token,
           forced_span_multi_step_exact,
           byte_dfa_naive_out_degree_one_bpe_split_refuted]

end RealCodeBinding

end Kontinuum.Challenge.C2ByteDfaBpeJump
