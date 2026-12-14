import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Homomorphic `BoundedQuintProjection` (`LeanPoo.Proof.Protocol` + `LeanPoo.Quint`)
for Live-Silicon Prewarm In-Process E-Graph Top-3 PSO Auto-Locking on
Cold-Resident Weights.

Unifies:
1. Unbounded Lean 4 `Protocol` safety proof (`prewarm_unbounded_trace_sound`),
   proving zero weight-digest mutation, caller `progPos` preservation, bounded
   probe count & wall-clock budget, fail-closed `0-ULP` + strict speedup lock
   admission, and zero leaked rewriter across arbitrary finite traces.
2. Bounded Quint state machine (`prewarm_egraph_autolock.qnt`) with 4
   kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`),
   plus companion adversarial test module (`prewarm_egraph_autolock_adversarial.qnt`).
-/

namespace Kontinuum.QuintProjection.PrewarmEgraphAutoLock

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Model & Trace Soundness -/

structure PrewarmState where
  computeUnits : Nat
  maxResidentTgs : Nat
  maxRegs : Nat
  maxSram : Nat
  maxK : Nat
  budgetMs : Nat
  weightDigest : Nat
  initWeightDigest : Nat
  progPos : Nat
  initProgPos : Nat
  rewriterInstalled : Bool
  locked : Bool
  lockedKRes : Nat
  lockedUs : Nat
  lockedZeroUlp : Bool
  baseUs : Nat
  testedCount : Nat
  elapsedMs : Nat
  prewarmActive : Bool

inductive PrewarmEffect where
  | beginPrewarm
  | probeCandidate (kRes regs sram : Nat) (zeroUlp : Bool) (candUs probeMs : Nat)
  | finishPrewarm
  | hardwareInvalidate

def hwAdmissibleB (s : PrewarmState) (kRes regs sram : Nat) : Bool :=
  (kRes > 0) && (kRes * s.computeUnits ≤ s.maxResidentTgs) &&
  (regs ≤ s.maxRegs) && (sram ≤ s.maxSram)

def prewarmInv (s : PrewarmState) : Prop :=
  s.weightDigest = s.initWeightDigest ∧
  s.progPos = s.initProgPos ∧
  s.testedCount ≤ s.maxK ∧
  s.elapsedMs ≤ s.budgetMs ∧
  (s.locked = true →
    s.lockedZeroUlp = true ∧
    s.lockedKRes > 0 ∧
    s.lockedKRes * s.computeUnits ≤ s.maxResidentTgs ∧
    s.lockedUs > 0 ∧
    s.lockedUs < s.baseUs) ∧
  (s.prewarmActive = false → s.rewriterInstalled = s.locked)

def prewarmAuth (s : PrewarmState) : PrewarmEffect → Prop
  | .beginPrewarm => s.prewarmActive = false
  | .probeCandidate _ _ _ _ _ probeMs =>
      s.prewarmActive = true ∧
      s.testedCount < s.maxK ∧
      probeMs > 0 ∧
      s.elapsedMs + probeMs ≤ s.budgetMs
  | .finishPrewarm => s.prewarmActive = true
  | .hardwareInvalidate => s.prewarmActive = false

def prewarmNext (s : PrewarmState) : PrewarmEffect → PrewarmState
  | .beginPrewarm =>
      { s with
        prewarmActive := true
        testedCount := 0
        elapsedMs := 0
        locked := false
        lockedKRes := 0
        lockedUs := 0
        lockedZeroUlp := true }
  | .probeCandidate kRes regs sram zeroUlp candUs probeMs =>
      let admit := hwAdmissibleB s kRes regs sram && zeroUlp && (candUs > 0) && (candUs < s.baseUs)
      let better := admit && (!s.locked || candUs < s.lockedUs)
      { s with
        testedCount := s.testedCount + 1
        elapsedMs := s.elapsedMs + probeMs
        locked := if better then true else s.locked
        lockedKRes := if better then kRes else s.lockedKRes
        lockedUs := if better then candUs else s.lockedUs
        lockedZeroUlp := if better then zeroUlp else s.lockedZeroUlp
        rewriterInstalled := if better then true else s.rewriterInstalled }
  | .finishPrewarm =>
      { s with
        prewarmActive := false
        rewriterInstalled := s.locked
        progPos := s.initProgPos }
  | .hardwareInvalidate =>
      { s with
        locked := false
        lockedKRes := 0
        lockedUs := 0
        lockedZeroUlp := true
        rewriterInstalled := false
        testedCount := 0
        elapsedMs := 0
        prewarmActive := false }

@[instance_reducible] def prewarmProtocol : Protocol PrewarmState PrewarmEffect where
  inv := prewarmInv
  authorized := prewarmAuth
  transition := fun s e s' => s' = prewarmNext s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hW, hP, hK, hE, hLock, hRew⟩
    cases e with
    | beginPrewarm =>
        refine ⟨hW, hP, Nat.zero_le _, Nat.zero_le _, ?_, ?_⟩
        · intro hF; cases hF
        · intro hF; cases hF
    | probeCandidate kRes regs sram zeroUlp candUs probeMs =>
        rcases hAuth with ⟨hAct, hLtK, _, hLeB⟩
        dsimp [prewarmNext]
        refine ⟨hW, hP, Nat.succ_le_of_lt hLtK, hLeB, ?_, ?_⟩
        · intro hLk
          cases hBet : (hwAdmissibleB s kRes regs sram && zeroUlp && decide (candUs > 0) &&
            decide (candUs < s.baseUs) && (!s.locked || decide (candUs < s.lockedUs)))
          · simp [hBet] at hLk ⊢
            exact hLock hLk
          · have hAdm := (Bool.and_eq_true _ _).mp hBet |>.1
            have h1 := (Bool.and_eq_true _ _).mp hAdm
            have h2 := (Bool.and_eq_true _ _).mp h1.1
            have h3 := (Bool.and_eq_true _ _).mp h2.1
            have hHw : hwAdmissibleB s kRes regs sram = true := h3.1
            have hZ : zeroUlp = true := h3.2
            have hGt0 : candUs > 0 := of_decide_eq_true h2.2
            have hLtBase : candUs < s.baseUs := of_decide_eq_true h1.2
            have hHw1 := (Bool.and_eq_true _ _).mp hHw
            have hHw2 := (Bool.and_eq_true _ _).mp hHw1.1
            have hHw3 := (Bool.and_eq_true _ _).mp hHw2.1
            have hKPos : kRes > 0 := of_decide_eq_true hHw3.1
            have hOcc : kRes * s.computeUnits ≤ s.maxResidentTgs := of_decide_eq_true hHw3.2
            simp [hZ, hKPos, hOcc, hGt0, hLtBase]
        · intro hNotAct
          rw [hAct] at hNotAct
          cases hNotAct
    | finishPrewarm =>
        refine ⟨hW, rfl, hK, hE, hLock, ?_⟩
        intro _; rfl
    | hardwareInvalidate =>
        refine ⟨hW, hP, Nat.zero_le _, Nat.zero_le _, ?_, ?_⟩
        · intro hF; cases hF
        · intro _; rfl

/-- Unbounded Lean 4 trace soundness theorem for the Prewarm E-Graph Auto-Lock
protocol (valid for arbitrary hardware profiles and probe counts). -/
theorem prewarm_unbounded_trace_sound
    {s0 s1 : PrewarmState} {tr : List PrewarmEffect}
    (hInit : prewarmProtocol.inv s0)
    (hTr : AuthorizedTrace prewarmProtocol.toEffectSystem s0 tr s1) :
    prewarmProtocol.inv s1 :=
  prewarmProtocol.trace_sound hInit hTr

/-! ## 2. Bounded `LeanPoo.Quint` Positive Prototype & Derived Red-Team Mutants -/

def baseConsts : List QntConst :=
  [ { name := "COMPUTE_UNITS", value := .int 19 },
    { name := "MAX_RESIDENT_TGS", value := .int 95 },
    { name := "MAX_REGS", value := .int 56 },
    { name := "MAX_SRAM", value := .int 32768 },
    { name := "MAX_K", value := .int 3 },
    { name := "BUDGET_MS", value := .int 3000 } ]

def baseVars : List QntVar :=
  [ { name := "weightDigest", ty := .int, init := .int 987654321 },
    { name := "initWeightDigest", ty := .int, init := .int 987654321 },
    { name := "progPos", ty := .int, init := .int 42 },
    { name := "initProgPos", ty := .int, init := .int 42 },
    { name := "rewriterInstalled", ty := .bool, init := .bool false },
    { name := "locked", ty := .bool, init := .bool false },
    { name := "lockedKRes", ty := .int, init := .int 0 },
    { name := "lockedUs", ty := .int, init := .int 0 },
    { name := "lockedZeroUlp", ty := .bool, init := .bool true },
    { name := "baseUs", ty := .int, init := .int 1600 },
    { name := "testedCount", ty := .int, init := .int 0 },
    { name := "elapsedMs", ty := .int, init := .int 0 },
    { name := "prewarmActive", ty := .bool, init := .bool false } ]

def basePureDefs : List QntPureDef :=
  [ { name := "hwAdmissible",
      params := [("kRes", .int), ("regs", .int), ("sram", .int)],
      retTy := .bool,
      body := .conj
        [ QntExpr.gt (v "kRes") (.int 0),
          QntExpr.le (QntExpr.mul (v "kRes") (v "COMPUTE_UNITS")) (v "MAX_RESIDENT_TGS"),
          QntExpr.le (v "regs") (v "MAX_REGS"),
          QntExpr.le (v "sram") (v "MAX_SRAM") ] } ]

def actBeginPrewarm : QntAction where
  name := "beginPrewarm"
  guards := [QntExpr.not (v "prewarmActive")]
  updates :=
    [ ("prewarmActive", .bool true),
      ("testedCount", .int 0),
      ("elapsedMs", .int 0),
      ("locked", .bool false),
      ("lockedKRes", .int 0),
      ("lockedUs", .int 0),
      ("lockedZeroUlp", .bool true) ]

def actProbeCandidate : QntAction where
  name := "probeCandidate"
  params :=
    [ { name := "kRes", ty := .int },
      { name := "regs", ty := .int },
      { name := "sram", ty := .int },
      { name := "zeroUlp", ty := .bool },
      { name := "candUs", ty := .int },
      { name := "probeMs", ty := .int } ]
  guards :=
    [ v "prewarmActive",
      QntExpr.lt (v "testedCount") (v "MAX_K"),
      QntExpr.gt (v "probeMs") (.int 0),
      QntExpr.le (QntExpr.add (v "elapsedMs") (v "probeMs")) (v "BUDGET_MS") ]
  postGuardLets :=
    [ ("admit", .conj
        [ .call "hwAdmissible" [v "kRes", v "regs", v "sram"],
          v "zeroUlp",
          QntExpr.gt (v "candUs") (.int 0),
          QntExpr.lt (v "candUs") (v "baseUs") ]),
      ("better", .conj
        [ v "admit",
          .disj [QntExpr.not (v "locked"), QntExpr.lt (v "candUs") (v "lockedUs")] ]) ]
  updates :=
    [ ("testedCount", QntExpr.add (v "testedCount") (.int 1)),
      ("elapsedMs", QntExpr.add (v "elapsedMs") (v "probeMs")),
      ("locked", QntExpr.ite (v "better") (.bool true) (v "locked")),
      ("lockedKRes", QntExpr.ite (v "better") (v "kRes") (v "lockedKRes")),
      ("lockedUs", QntExpr.ite (v "better") (v "candUs") (v "lockedUs")),
      ("lockedZeroUlp", QntExpr.ite (v "better") (v "zeroUlp") (v "lockedZeroUlp")),
      ("rewriterInstalled", QntExpr.ite (v "better") (.bool true) (v "rewriterInstalled")) ]
  includeInStep := false

def actFinishPrewarm : QntAction where
  name := "finishPrewarm"
  guards := [v "prewarmActive"]
  updates :=
    [ ("prewarmActive", .bool false),
      ("rewriterInstalled", v "locked"),
      ("progPos", v "initProgPos") ]

def actHardwareInvalidate : QntAction where
  name := "hardwareInvalidate"
  guards := [QntExpr.not (v "prewarmActive")]
  updates :=
    [ ("locked", .bool false),
      ("lockedKRes", .int 0),
      ("lockedUs", .int 0),
      ("lockedZeroUlp", .bool true),
      ("rewriterInstalled", .bool false),
      ("testedCount", .int 0),
      ("elapsedMs", .int 0),
      ("prewarmActive", .bool false) ]

def probeStepCalls : List QntExpr :=
  [ .call "probeCandidate" [.int 2, .int 44, .int 16384, .bool true, .int 1380, .int 420],
    .call "probeCandidate" [.int 3, .int 44, .int 16384, .bool true, .int 1210, .int 410],
    .call "probeCandidate" [.int 4, .int 44, .int 16384, .bool true, .int 1290, .int 400],
    .call "probeCandidate" [.int 3, .int 44, .int 16384, .bool false, .int 900, .int 350],
    .call "probeCandidate" [.int 3, .int 44, .int 16384, .bool true, .int 1950, .int 350],
    .call "probeCandidate" [.int 8, .int 44, .int 16384, .bool true, .int 1050, .int 350],
    .call "probeCandidate" [.int 3, .int 64, .int 16384, .bool true, .int 1050, .int 350] ]

def baseInvariants : List QntInv :=
  [ { name := "invZeroWeightMutation",
      expr := QntExpr.eq (v "weightDigest") (v "initWeightDigest") },
    { name := "invProgPosPreserved",
      expr := QntExpr.eq (v "progPos") (v "initProgPos") },
    { name := "invBoundedBudgetAndK",
      expr := .conj
        [ QntExpr.le (v "testedCount") (v "MAX_K"),
          QntExpr.le (v "elapsedMs") (v "BUDGET_MS") ] },
    { name := "invLockedStrictZeroUlpAndFaster",
      expr := .disj
        [ QntExpr.not (v "locked"),
          .conj
            [ v "lockedZeroUlp",
              QntExpr.gt (v "lockedKRes") (.int 0),
              QntExpr.le (QntExpr.mul (v "lockedKRes") (v "COMPUTE_UNITS")) (v "MAX_RESIDENT_TGS"),
              QntExpr.gt (v "lockedUs") (.int 0),
              QntExpr.lt (v "lockedUs") (v "baseUs") ] ] },
    { name := "invNoLeakedRewriterOnFailClose",
      expr := .disj [v "prewarmActive", QntExpr.eq (v "rewriterInstalled") (v "locked")] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addConsts baseConsts,
      QntSpec.addVars baseVars,
      QntSpec.addPureDefs basePureDefs,
      QntSpec.addActions [actBeginPrewarm, actProbeCandidate, actFinishPrewarm, actHardwareInvalidate],
      QntSpec.addStepCalls probeStepCalls,
      QntSpec.addInvariants baseInvariants ]
    (QntSpec.empty "prewarm_egraph_autolock")

/-! ## 3. Four Oracle-Preserving Red-Team Delta Mutants (`[NEG 27..30]`) -/

def mutantOneUlpAdmitted : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_prewarm_admits_one_ulp"
    [ QntSpec.overrideAction "probeCandidate" fun a =>
        { a with
          postGuardLets :=
            [ ("admit", .conj
                [ .call "hwAdmissible" [v "kRes", v "regs", v "sram"],
                  QntExpr.gt (v "candUs") (.int 0),
                  QntExpr.lt (v "candUs") (v "baseUs") ]),
              ("better", .conj
                [ v "admit",
                  .disj [QntExpr.not (v "locked"), QntExpr.lt (v "candUs") (v "lockedUs")] ]) ] } ]

def mutantSlowerAdmitted : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_prewarm_admits_slower"
    [ QntSpec.overrideAction "probeCandidate" fun a =>
        { a with
          postGuardLets :=
            [ ("admit", .conj
                [ .call "hwAdmissible" [v "kRes", v "regs", v "sram"],
                  v "zeroUlp",
                  QntExpr.gt (v "candUs") (.int 0) ]),
              ("better", .conj
                [ v "admit",
                  .disj [QntExpr.not (v "locked"), QntExpr.lt (v "candUs") (v "lockedUs")] ]) ] } ]

def mutantOccupancyOverflowAdmitted : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_prewarm_admits_occupancy_overflow"
    [ QntSpec.overrideAction "probeCandidate" fun a =>
        { a with
          postGuardLets :=
            [ ("admit", .conj
                [ v "zeroUlp",
                  QntExpr.gt (v "candUs") (.int 0),
                  QntExpr.lt (v "candUs") (v "baseUs") ]),
              ("better", .conj
                [ v "admit",
                  .disj [QntExpr.not (v "locked"), QntExpr.lt (v "candUs") (v "lockedUs")] ]) ] } ]

def mutantProgPosLeakOnFinish : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_prewarm_leaks_prog_pos"
    [ QntSpec.replaceActionUpdate "finishPrewarm" "progPos"
        (QntExpr.add (v "initProgPos") (.int 1)) ]

theorem mutantOneUlpAdmitted_preserves_oracle :
    mutantOneUlpAdmitted.vars = positiveSpec.vars ∧
    mutantOneUlpAdmitted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantSlowerAdmitted_preserves_oracle :
    mutantSlowerAdmitted.vars = positiveSpec.vars ∧
    mutantSlowerAdmitted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantOccupancyOverflowAdmitted_preserves_oracle :
    mutantOccupancyOverflowAdmitted.vars = positiveSpec.vars ∧
    mutantOccupancyOverflowAdmitted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantProgPosLeakOnFinish_preserves_oracle :
    mutantProgPosLeakOnFinish.vars = positiveSpec.vars ∧
    mutantProgPosLeakOnFinish.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

def dualProjection : BoundedQuintProjection PrewarmState PrewarmEffect where
  protocol := prewarmProtocol
  positiveSpec := positiveSpec
  mutants :=
    [ mutantOneUlpAdmitted,
      mutantSlowerAdmitted,
      mutantOccupancyOverflowAdmitted,
      mutantProgPosLeakOnFinish ]
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PrewarmEgraphAutoLockSpec.lean`.\n" ++
    "// Homomorphic `BoundedQuintProjection` (`LeanPoo.Proof.Protocol` + `LeanPoo.Quint`)\n" ++
    "// for Live-Silicon Prewarm In-Process E-Graph Top-3 PSO Auto-Locking."

theorem dualProjection_unbounded_trace_sound
    {s0 s1 : PrewarmState} {tr : List PrewarmEffect}
    (hInit : dualProjection.protocol.inv s0)
    (hTr : AuthorizedTrace dualProjection.protocol.toEffectSystem s0 tr s1) :
    dualProjection.protocol.inv s1 :=
  dualProjection.trace_sound hInit hTr

def mainArtifact : QntArtifact :=
  dualProjection.toArtifact
    "dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock.qnt"
    (deltaBase := some "prewarm_egraph_autolock_base")

/-! ## 4. Companion `.extension` Adversarial Test Module -/

def adversarialActions : List QntAction :=
  [ { name := "bugLockOneUlpCandidate",
      guards := [v "prewarmActive"],
      updates :=
        [ ("testedCount", QntExpr.add (v "testedCount") (.int 1)),
          ("elapsedMs", QntExpr.add (v "elapsedMs") (.int 400)),
          ("locked", .bool true),
          ("lockedKRes", .int 3),
          ("lockedUs", .int 900),
          ("lockedZeroUlp", .bool false),
          ("rewriterInstalled", .bool true) ],
      includeInStep := false },
    { name := "bugLockSlowerCandidate",
      guards := [v "prewarmActive"],
      updates :=
        [ ("testedCount", QntExpr.add (v "testedCount") (.int 1)),
          ("elapsedMs", QntExpr.add (v "elapsedMs") (.int 400)),
          ("locked", .bool true),
          ("lockedKRes", .int 2),
          ("lockedUs", .int 1950),
          ("lockedZeroUlp", .bool true),
          ("rewriterInstalled", .bool true) ],
      includeInStep := false },
    { name := "bugLockOccupancyOverflow",
      guards := [v "prewarmActive"],
      updates :=
        [ ("testedCount", QntExpr.add (v "testedCount") (.int 1)),
          ("elapsedMs", QntExpr.add (v "elapsedMs") (.int 400)),
          ("locked", .bool true),
          ("lockedKRes", .int 8),
          ("lockedUs", .int 1050),
          ("lockedZeroUlp", .bool true),
          ("rewriterInstalled", .bool true) ],
      includeInStep := false },
    { name := "bugLeakProgPosOnExit",
      guards := [v "prewarmActive"],
      updates :=
        [ ("prewarmActive", .bool false),
          ("progPos", QntExpr.add (v "initProgPos") (.int 1)),
          ("rewriterInstalled", v "locked") ],
      includeInStep := false } ]

def adversarialRuns : List QntRun :=
  [ { name := "neg27OneUlpCaughtTest",
      steps :=
        [ .call "beginPrewarm" [],
          .call "bugLockOneUlpCandidate" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "neg28SlowerCandidateCaughtTest",
      steps :=
        [ .call "beginPrewarm" [],
          .call "bugLockSlowerCandidate" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "neg29OccupancyOverflowCaughtTest",
      steps :=
        [ .call "beginPrewarm" [],
          .call "bugLockOccupancyOverflow" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "neg30ProgPosLeakCaughtTest",
      steps :=
        [ .call "beginPrewarm" [],
          .call "bugLeakProgPosOnExit" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "positiveTop3AutoLockTest",
      steps :=
        [ .call "beginPrewarm" [],
          .call "probeCandidate" [.int 2, .int 44, .int 16384, .bool true, .int 1380, .int 420],
          .call "probeCandidate" [.int 3, .int 44, .int 16384, .bool false, .int 900, .int 350],
          .call "probeCandidate" [.int 3, .int 44, .int 16384, .bool true, .int 1210, .int 410],
          .call "finishPrewarm" [],
          .expect (.conj
            [ v "invAll",
              v "locked",
              QntExpr.eq (v "lockedKRes") (.int 3),
              QntExpr.eq (v "lockedUs") (.int 1210),
              QntExpr.eq (v "progPos") (.int 42) ]) ] },
    { name := "positiveFailClosedWhenAllSlowerTest",
      steps :=
        [ .call "beginPrewarm" [],
          .call "probeCandidate" [.int 2, .int 44, .int 16384, .bool true, .int 1950, .int 420],
          .call "probeCandidate" [.int 3, .int 44, .int 16384, .bool false, .int 900, .int 350],
          .call "finishPrewarm" [],
          .expect (.conj
            [ v "invAll",
              QntExpr.not (v "locked"),
              QntExpr.not (v "rewriterInstalled"),
              QntExpr.eq (v "progPos") (.int 42) ]) ] } ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind (.extension (positiveSpec.vars.map QntVar.name)),
      QntSpec.addImports [{ spec := "import prewarm_egraph_autolock.* from \"./prewarm_egraph_autolock\"" }],
      QntSpec.addActions adversarialActions,
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.empty "prewarm_egraph_autolock_adversarial")

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PrewarmEgraphAutoLockSpec.lean`.\n" ++
    "// Red-Team Adversarial Tests for Prewarm E-Graph Top-3 PSO Auto-Locking."
  positive := adversarialSpec

end Kontinuum.QuintProjection.PrewarmEgraphAutoLock
