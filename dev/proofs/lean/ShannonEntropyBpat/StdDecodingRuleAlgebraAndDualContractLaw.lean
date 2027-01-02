/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of `Std.Decoding` Declarative POO Macro Syntax & Rule Algebra:
    1. Dual-Layer POO Contract Isolation (`tunable` with `[lo, hi]` hard clamp vs
       `sealed` invariants strictly hidden from exported tunable schemas)
    2. Compile-Time Purity Firewall Soundness (rejects GPU/FFI/mutex/upward tokens)
    3. Single-Authority Gate-Chain Determinism, Short-Circuit Precedence & Zero Double-Charge
    4. Multi-Drafter Declarative Arbitration (hard-escape dominance, paid-prefetch
       preservation, bounded disjoint sibling grafting)
    5. Multi-Evaluator Semantic Equivalence (`DirectFastEvaluator` == `ExplainTraceEvaluator`)
-/

namespace ShannonEntropyBpat.StdDecodingRuleAlgebraAndDualContractLaw

/-- Section 1: Dual-Layer POO Parameter Contract (`tunable` vs `sealed`). -/
inductive ParamVisibility where
  | tunable : ParamVisibility
  | sealed  : ParamVisibility
  deriving DecidableEq, Repr

structure ParamSpec where
  paramId : Nat
  vis     : ParamVisibility
  defaultVal : Int
  lo      : Int
  hi      : Int
  deriving DecidableEq, Repr

def paramSpecValid (p : ParamSpec) : Bool :=
  (p.lo ≤ p.defaultVal) && (p.defaultVal ≤ p.hi)

/-- Hard fail-closed clamp for any externally supplied tunable override. -/
def clampTunable (v lo hi : Int) : Int :=
  if v < lo then lo
  else if v > hi then hi
  else v

theorem clampTunable_in_bounds (v lo hi : Int) (hOrd : lo ≤ hi) :
    lo ≤ clampTunable v lo hi ∧ clampTunable v lo hi ≤ hi := by
  unfold clampTunable
  split
  · omega
  · split <;> omega

theorem clampTunable_preserves_valid (v lo hi : Int) (hLo : lo ≤ v) (hHi : v ≤ hi) :
    clampTunable v lo hi = v := by
  unfold clampTunable
  split
  · omega
  · split <;> omega

/-- Exported tunable schema strictly filters out all `sealed` parameters. -/
def exportTunableSchema (ps : List ParamSpec) : List ParamSpec :=
  ps.filter (fun p => p.vis == .tunable)

theorem exportTunableSchema_hides_all_sealed (ps : List ParamSpec) (p : ParamSpec)
    (hMem : p ∈ exportTunableSchema ps) :
    p.vis = .tunable ∧ p.vis ≠ .sealed := by
  unfold exportTunableSchema at hMem
  rw [List.mem_filter] at hMem
  have hT : p.vis = .tunable := by
    cases hVis : p.vis <;> simp [hVis] at hMem ⊢
  constructor
  · exact hT
  · rw [hT]; decide

/-- Override resolution: `sealed` parameters ALWAYS ignore external override maps
    and return their internal default; `tunable` parameters clamp strictly into `[lo, hi]`. -/
def resolveParam (p : ParamSpec) (overrideOpt : Option Int) : Int :=
  match p.vis, overrideOpt with
  | .sealed, _ => p.defaultVal
  | .tunable, none => clampTunable p.defaultVal p.lo p.hi
  | .tunable, some v => clampTunable v p.lo p.hi

theorem sealed_param_immutable (p : ParamSpec) (ov : Option Int)
    (hSealed : p.vis = .sealed) :
    resolveParam p ov = p.defaultVal := by
  simp [resolveParam, hSealed]

theorem tunable_param_always_bounded (p : ParamSpec) (ov : Option Int)
    (hOrd : p.lo ≤ p.hi) (hTun : p.vis = .tunable) :
    p.lo ≤ resolveParam p ov ∧ resolveParam p ov ≤ p.hi := by
  cases ov with
  | none =>
    simp only [resolveParam, hTun]
    exact clampTunable_in_bounds p.defaultVal p.lo p.hi hOrd
  | some v =>
    simp only [resolveParam, hTun]
    exact clampTunable_in_bounds v p.lo p.hi hOrd

/-- Section 2: Compile-Time Purity Firewall Soundness. -/
def firewallAccepts (isForbidden : Nat -> Bool) (tokens : List Nat) : Bool :=
  tokens.all (fun t => !(isForbidden t))

theorem firewall_rejects_any_forbidden (isForbidden : Nat -> Bool) (tokens : List Nat)
    (t : Nat) (hIn : t ∈ tokens) (hBad : isForbidden t = true) :
    firewallAccepts isForbidden tokens = false := by
  unfold firewallAccepts
  cases hAll : tokens.all (fun x => !(isForbidden x)) with
  | false => rfl
  | true =>
    rw [List.all_eq_true] at hAll
    have hOk := hAll t hIn
    simp [hBad] at hOk

/-- Section 3: Single-Authority Gate-Chain Determinism & Multi-Evaluator Equivalence. -/
structure GateRule (α : Type) where
  pred   : α -> Bool
  allow  : Bool
  reason : Nat

/-- Direct fast evaluator (returns only `allow : Bool`). -/
def evalGateFast {α : Type} (rules : List (GateRule α)) (defaultAllow : Bool) (x : α) : Bool :=
  match rules with
  | [] => defaultAllow
  | r :: rs => if r.pred x then r.allow else evalGateFast rs defaultAllow x

/-- Explain trace evaluator (returns `(allow, matchedReason)`). -/
def evalGateExplain {α : Type} (rules : List (GateRule α)) (defaultAllow : Bool) (defaultReason : Nat) (x : α) :
    Bool × Nat :=
  match rules with
  | [] => (defaultAllow, defaultReason)
  | r :: rs => if r.pred x then (r.allow, r.reason) else evalGateExplain rs defaultAllow defaultReason x

theorem gate_fast_explain_exact_equiv {α : Type}
    (rules : List (GateRule α)) (defaultAllow : Bool) (defaultReason : Nat) (x : α) :
    (evalGateExplain rules defaultAllow defaultReason x).1 = evalGateFast rules defaultAllow x := by
  induction rules with
  | nil => rfl
  | cons r rs ih =>
    simp only [evalGateExplain, evalGateFast]
    split
    · rfl
    · exact ih

/-- Single-authority cooldown accounting: rejecting a wave increments AT MOST ONE
    authority counter (`innerCd` OR `roiSkip`, never both on the same unverified block). -/
def singleAuthorityCharge (inramStrided verified : Bool) : Bool × Bool :=
  if verified then (false, true)
  else if inramStrided then (true, false)
  else (false, true)

theorem single_authority_never_double_charges (inramStrided verified : Bool) :
    let ch := singleAuthorityCharge inramStrided verified
    ¬(ch.1 = true ∧ ch.2 = true) := by
  cases inramStrided <;> cases verified <;> decide

/-- Section 4: Multi-Drafter Declarative Arbitration Law. -/
inductive DraftSource where
  | none | softGrammar | streamingAst | dflash | eagle4 | suffix
  deriving DecidableEq, Repr

structure ArbiterInput where
  hardEsc    : Bool
  dfCap      : Nat
  dfOn       : Bool
  dfPfHit    : Bool
  dfAdmitted : Bool
  gramLen    : Nat
  astLen     : Nat
  smin       : Nat
  auxGraftN  : Nat

def auxPreemptAllowed (auxLen dfCap : Nat) (dfOn dfPfHit : Bool) : Bool :=
  !(dfOn && dfPfHit && (auxLen < dfCap))

def arbitrateWave (inp : ArbiterInput) : DraftSource × Nat :=
  if inp.hardEsc then
    (.none, 1)
  else if (inp.gramLen ≥ 6) && auxPreemptAllowed inp.gramLen inp.dfCap inp.dfOn inp.dfPfHit then
    (.softGrammar, Nat.min inp.gramLen inp.dfCap)
  else if (inp.astLen ≥ Nat.max 6 inp.smin) && auxPreemptAllowed inp.astLen inp.dfCap inp.dfOn inp.dfPfHit then
    (.streamingAst, Nat.min inp.astLen inp.dfCap)
  else if inp.dfOn && inp.dfAdmitted then
    (.dflash, Nat.min inp.dfCap (Nat.max 1 inp.auxGraftN))
  else
    (.none, 1)

theorem hard_escape_dominates_arbitration (inp : ArbiterInput) (hEsc : inp.hardEsc = true) :
    arbitrateWave inp = (.none, 1) := by
  simp [arbitrateWave, hEsc]

theorem paid_prefetch_blocks_subcap_preemption (inp : ArbiterInput)
    (hNoEsc : inp.hardEsc = false)
    (hDfOn : inp.dfOn = true)
    (hPf : inp.dfPfHit = true)
    (hAdm : inp.dfAdmitted = true)
    (hGramLt : inp.gramLen < inp.dfCap)
    (hAstLt : inp.astLen < inp.dfCap) :
    (arbitrateWave inp).1 = .dflash := by
  unfold arbitrateWave auxPreemptAllowed
  simp [hNoEsc, hDfOn, hPf, hAdm, hGramLt, hAstLt]

theorem arbitrateWave_width_within_cap (inp : ArbiterInput) (hCap : 1 ≤ inp.dfCap) :
    (arbitrateWave inp).2 ≤ inp.dfCap := by
  unfold arbitrateWave
  split
  · exact hCap
  · split
    · exact Nat.min_le_right _ _
    · split
      · exact Nat.min_le_right _ _
      · split
        · exact Nat.min_le_left _ _
        · exact hCap

end ShannonEntropyBpat.StdDecodingRuleAlgebraAndDualContractLaw
