-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Lean 4 safety proofs for ADR-0170 (REQ-JPROTO-71..75):
-- Complete Delta-Strata & Delimited-Control Fail-Closed Typed JSON Contract Hardening.
-- Strictly constructive proofs (zero placeholders, zero unchecked assumptions).

namespace DeltaStrataAndDelimitedControlTypedJsonContractHardeningSafety

inductive JsonValue where
  | absent : JsonValue
  | exactInt : Int → JsonValue
  | inexactFloat : Int → JsonValue
  | boolVal : Bool → JsonValue
  | strVal : String → JsonValue
  | nonFinite : JsonValue
  | other : JsonValue
deriving DecidableEq, Repr

inductive FieldResult (α : Type) where
  | ok : α → FieldResult α
  | invalid : FieldResult α
deriving DecidableEq, Repr

def rcOptExactInt (v : JsonValue) (defaultVal minV maxV : Int) : FieldResult Int :=
  match v with
  | .absent => .ok defaultVal
  | .exactInt n => if minV ≤ n ∧ n ≤ maxV then .ok n else .invalid
  | _ => .invalid

def rcOptBool (v : JsonValue) (defaultVal : Bool) : FieldResult Bool :=
  match v with
  | .absent => .ok defaultVal
  | .boolVal b => .ok b
  | _ => .invalid

def rcOptString (v : JsonValue) (defaultVal : String) : FieldResult String :=
  match v with
  | .absent => .ok defaultVal
  | .strVal s => .ok s
  | _ => .invalid

def rcOptFiniteMilli (v : JsonValue) (defaultMilli minM maxM : Int) : FieldResult Int :=
  match v with
  | .absent => .ok defaultMilli
  | .exactInt n =>
      let m := n * 1000
      if minM ≤ m ∧ m ≤ maxM then .ok m else .invalid
  | .inexactFloat m =>
      if minM ≤ m ∧ m ≤ maxM then .ok m else .invalid
  | _ => .invalid

def isInvalid {α : Type} : FieldResult α → Bool
  | .invalid => true
  | .ok _ => false

def dispatchServingWithAuth (tenantValid : Bool) (intRes : FieldResult Int) (boolRes : FieldResult Bool) : Nat :=
  if !tenantValid then 403
  else if isInvalid intRes || isInvalid boolRes then 400
  else 200

def dispatchDeltaStrata (intRes : FieldResult Int) (boolRes : FieldResult Bool) (strRes : FieldResult String) : Nat :=
  if isInvalid intRes || isInvalid boolRes || isInvalid strRes then 400
  else 200

def dispatchSseTemp (tempRes : FieldResult Int) : Nat :=
  if isInvalid tempRes then 400 else 200

def roiDenominatorsSafe (vocabSize activeCands hiddenDim horizonDelta : Int) : Bool :=
  decide (vocabSize ≥ 1 ∧ activeCands ≥ 1 ∧ hiddenDim ≥ 1 ∧ horizonDelta ≥ 1)

def lookaheadOrderSafe (horizonDelta nLayers rank hiddenDim numExperts : Int) : Bool :=
  decide (horizonDelta < nLayers ∧ rank ≤ hiddenDim ∧ rank ≤ numExperts)

def trapRankSafe (rank dSrc dDst : Int) : Bool :=
  decide (rank ≤ dSrc ∧ rank ≤ dDst)

def wavefrontHiddenAligned (hiddenDim : Int) : Bool :=
  decide (hiddenDim ≥ 256 ∧ hiddenDim % 256 = 0)

theorem exactIntAbsentReturnsDefault (d lo hi : Int) :
    rcOptExactInt .absent d lo hi = .ok d := rfl

theorem exactIntInBoundsAccepted (n d lo hi : Int) (hlo : lo ≤ n) (hhi : n ≤ hi) :
    rcOptExactInt (.exactInt n) d lo hi = .ok n := by
  simp [rcOptExactInt, hlo, hhi]

theorem exactIntBelowMinRejected (n d lo hi : Int) (hlt : n < lo) :
    rcOptExactInt (.exactInt n) d lo hi = .invalid := by
  have h : ¬ (lo ≤ n) := by omega
  simp [rcOptExactInt, h]

theorem exactIntAboveMaxRejected (n d lo hi : Int) (hgt : hi < n) :
    rcOptExactInt (.exactInt n) d lo hi = .invalid := by
  have h : ¬ (n ≤ hi) := by omega
  simp [rcOptExactInt, h]

theorem exactIntRejectsJsonFalse (d lo hi : Int) :
    rcOptExactInt (.boolVal false) d lo hi = .invalid := rfl

theorem exactIntRejectsJsonTrue (d lo hi : Int) :
    rcOptExactInt (.boolVal true) d lo hi = .invalid := rfl

theorem exactIntRejectsInexactFloat (m d lo hi : Int) :
    rcOptExactInt (.inexactFloat m) d lo hi = .invalid := rfl

theorem exactIntRejectsString (s : String) (d lo hi : Int) :
    rcOptExactInt (.strVal s) d lo hi = .invalid := rfl

theorem exactIntRejectsNonFinite (d lo hi : Int) :
    rcOptExactInt .nonFinite d lo hi = .invalid := rfl

theorem boolAbsentReturnsDefault (d : Bool) :
    rcOptBool .absent d = .ok d := rfl

theorem boolTrueAccepted (d : Bool) :
    rcOptBool (.boolVal true) d = .ok true := rfl

theorem boolFalseAccepted (d : Bool) :
    rcOptBool (.boolVal false) d = .ok false := rfl

theorem boolRejectsTruthyFalseString (d : Bool) :
    rcOptBool (.strVal "false") d = .invalid := rfl

theorem boolRejectsArbitraryString (s : String) (d : Bool) :
    rcOptBool (.strVal s) d = .invalid := rfl

theorem boolRejectsExactInteger (n : Int) (d : Bool) :
    rcOptBool (.exactInt n) d = .invalid := rfl

theorem boolRejectsOther (d : Bool) :
    rcOptBool .other d = .invalid := rfl

theorem stringAbsentReturnsDefault (d : String) :
    rcOptString .absent d = .ok d := rfl

theorem stringValAccepted (s d : String) :
    rcOptString (.strVal s) d = .ok s := rfl

theorem stringRejectsJsonFalse (d : String) :
    rcOptString (.boolVal false) d = .invalid := rfl

theorem stringRejectsExactInteger (n : Int) (d : String) :
    rcOptString (.exactInt n) d = .invalid := rfl

theorem finiteFloatAbsentReturnsDefault (d lo hi : Int) :
    rcOptFiniteMilli .absent d lo hi = .ok d := rfl

theorem finiteFloatInBoundsAccepted (m d lo hi : Int) (hlo : lo ≤ m) (hhi : m ≤ hi) :
    rcOptFiniteMilli (.inexactFloat m) d lo hi = .ok m := by
  simp [rcOptFiniteMilli, hlo, hhi]

theorem finiteFloatRejectsNonFinite (d lo hi : Int) :
    rcOptFiniteMilli .nonFinite d lo hi = .invalid := rfl

theorem finiteFloatRejectsNegativeBelowZero (m d : Int) (hneg : m < 0) :
    rcOptFiniteMilli (.inexactFloat m) d 0 2000 = .invalid := by
  have h : ¬ (0 ≤ m) := by omega
  simp [rcOptFiniteMilli, h]

theorem finiteFloatRejectsAboveMaxTemp (m d : Int) (hhi : 2000 < m) :
    rcOptFiniteMilli (.inexactFloat m) d 0 2000 = .invalid := by
  have h : ¬ (m ≤ 2000) := by omega
  simp [rcOptFiniteMilli, h]

theorem servingAuthRejectsInvalidTenantBeforeFields (ir : FieldResult Int) (br : FieldResult Bool) :
    dispatchServingWithAuth false ir br = 403 := rfl

theorem servingAuthRejectsInvalidFieldWhenTenantValid (ir : FieldResult Int) (br : FieldResult Bool)
    (hbad : isInvalid ir = true ∨ isInvalid br = true) :
    dispatchServingWithAuth true ir br = 400 := by
  rcases hbad with hi | hb
  · simp [dispatchServingWithAuth, hi]
  · simp [dispatchServingWithAuth, hb]

theorem deltaStrataRejectsAnyInvalidField (ir : FieldResult Int) (br : FieldResult Bool) (sr : FieldResult String)
    (hbad : isInvalid ir = true ∨ isInvalid br = true ∨ isInvalid sr = true) :
    dispatchDeltaStrata ir br sr = 400 := by
  rcases hbad with hi | hb | hs
  · simp [dispatchDeltaStrata, hi]
  · simp [dispatchDeltaStrata, hb]
  · simp [dispatchDeltaStrata, hs]

theorem sseTempRejectsNonFiniteWithFourHundred :
    dispatchSseTemp (rcOptFiniteMilli .nonFinite 0 0 2000) = 400 := rfl

theorem roiPositiveDenominatorBlocksZeroVocab (c h d : Int) :
    roiDenominatorsSafe 0 c h d = false := by
  simp [roiDenominatorsSafe]

end DeltaStrataAndDelimitedControlTypedJsonContractHardeningSafety
