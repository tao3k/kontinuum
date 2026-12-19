import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for P0 Closures
(Super32 Multi-Lane D=256 & |o_d| Floor, Idempotent Quotient + KL Guard,
Whole-Row Dark-Slot MoE Gate, Atomic Coherent Ticket Handoff).

Upgrades all 5 historical standalone negative modules into true kernel-checked
oracle-preserving delta mutants sharing the exact positive schema and `invAll`.
-/

namespace Kontinuum.QuintProjection.PersistentCpsMimoP0Closure

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseVars : List QntVar :=
  [ { name := "d256CoveredDims", ty := .int, init := .int 256 },
    { name := "super32FalseSkipZeroO", ty := .int, init := .int 0 },
    { name := "quotientNonIdemAdmitted", ty := .int, init := .int 0 },
    { name := "quotientKlBudgetViolations", ty := .int, init := .int 0 },
    { name := "moePartialDarkRows", ty := .int, init := .int 0 },
    { name := "ticketRingVal", ty := .int, init := .int 0 },
    { name := "ticketExpectedMin", ty := .int, init := .int 0 },
    { name := "ticketLostIncrements", ty := .int, init := .int 0 } ]

def actD256Strided : QntAction where
  name := "stepSuper32D256Strided"
  params := [{ name := "headDim", ty := .int }]
  lets :=
    [ ("lanes", QntExpr.div (QntExpr.add (v "headDim") (.int 127)) (.int 128)),
      ("covered", QntExpr.ite (QntExpr.ge (QntExpr.mul (v "lanes") (.int 128)) (v "headDim"))
        (v "headDim") (QntExpr.mul (v "lanes") (.int 128))) ]
  guards := [QntExpr.eq (v "headDim") (.int 256)]
  updates := [("d256CoveredDims", v "covered")]
  includeInStep := false

def actAdaptiveFloor : QntAction where
  name := "stepSuper32AdaptiveFloor"
  params :=
    [ { name := "mRun", ty := .int },
      { name := "sUb", ty := .int },
      { name := "cutoff", ty := .int },
      { name := "oMinScaled", ty := .int } ]
  lets :=
    [ ("canSkip", QntExpr.and (QntExpr.gt (v "oMinScaled") (.int 0))
        (QntExpr.le (QntExpr.add (v "sUb") (v "cutoff")) (v "mRun"))) ]
  updates :=
    [ ("super32FalseSkipZeroO",
        QntExpr.ite (QntExpr.and (v "canSkip") (QntExpr.eq (v "oMinScaled") (.int 0)))
          (QntExpr.add (v "super32FalseSkipZeroO") (.int 1)) (v "super32FalseSkipZeroO")) ]
  includeInStep := false

def actQuotientAdmit : QntAction where
  name := "stepQuotientAdmit"
  params :=
    [ { name := "draftIsIdem", ty := .bool },
      { name := "sameTok", ty := .bool },
      { name := "sameClass", ty := .bool },
      { name := "klLimit", ty := .int },
      { name := "klDelta", ty := .int } ]
  lets :=
    [ ("admitted",
        QntExpr.ite (QntExpr.not (v "draftIsIdem")) (.bool false)
          (QntExpr.ite (v "sameTok") (.bool true)
            (QntExpr.and (v "sameClass")
              (QntExpr.or (QntExpr.eq (v "klLimit") (.int 0)) (QntExpr.le (v "klDelta") (v "klLimit")))))) ]
  updates :=
    [ ("quotientNonIdemAdmitted",
        QntExpr.ite (QntExpr.and (v "admitted") (QntExpr.not (v "draftIsIdem")))
          (QntExpr.add (v "quotientNonIdemAdmitted") (.int 1)) (v "quotientNonIdemAdmitted")),
      ("quotientKlBudgetViolations",
        QntExpr.ite (.conj [v "admitted", QntExpr.not (v "sameTok"), QntExpr.gt (v "klLimit") (.int 0), QntExpr.gt (v "klDelta") (v "klLimit")])
          (QntExpr.add (v "quotientKlBudgetViolations") (.int 1)) (v "quotientKlBudgetViolations")) ]
  includeInStep := false

def actMoeWholeRow : QntAction where
  name := "stepMoeWholeRowGate"
  params := [{ name := "kTop", ty := .int }, { name := "offSpine", ty := .int }]
  lets := [("surviving", QntExpr.ite (QntExpr.eq (v "offSpine") (.int 0)) (v "kTop") (.int 0))]
  updates :=
    [ ("moePartialDarkRows",
        QntExpr.ite (QntExpr.and (QntExpr.gt (v "surviving") (.int 0)) (QntExpr.lt (v "surviving") (v "kTop")))
          (QntExpr.add (v "moePartialDarkRows") (.int 1)) (v "moePartialDarkRows")) ]
  includeInStep := false

def actTicketAtomic : QntAction where
  name := "stepTicketAtomicTwoWg"
  params := [{ name := "baseTau", ty := .int }, { name := "inc1", ty := .int }, { name := "inc2", ty := .int }]
  lets :=
    [ ("floorVal", QntExpr.ite (QntExpr.ge (v "ticketRingVal") (v "baseTau")) (v "ticketRingVal") (v "baseTau")),
      ("nextVal", QntExpr.add (QntExpr.add (v "floorVal") (v "inc1")) (v "inc2")) ]
  guards :=
    [ QntExpr.ge (v "baseTau") (v "ticketRingVal"),
      QntExpr.ge (v "inc1") (.int 1),
      QntExpr.ge (v "inc2") (.int 1) ]
  updates :=
    [ ("ticketRingVal", v "nextVal"),
      ("ticketExpectedMin", QntExpr.add (QntExpr.add (v "floorVal") (v "inc1")) (v "inc2")),
      ("ticketLostIncrements",
        QntExpr.ite (QntExpr.lt (v "nextVal") (QntExpr.add (QntExpr.add (v "floorVal") (v "inc1")) (v "inc2")))
          (QntExpr.add (v "ticketLostIncrements") (.int 1)) (v "ticketLostIncrements")) ]
  includeInStep := false

def p0StepCalls : List QntExpr :=
  [ .call "stepSuper32D256Strided" [.int 256],
    .call "stepSuper32AdaptiveFloor" [.int 40000, .int 10000, .int 18000, .int 0],
    .call "stepSuper32AdaptiveFloor" [.int 40000, .int 10000, .int 18000, .int 500],
    .call "stepQuotientAdmit" [.bool false, .bool true, .bool true, .int 50, .int 0],
    .call "stepQuotientAdmit" [.bool true, .bool false, .bool true, .int 50, .int 80],
    .call "stepQuotientAdmit" [.bool true, .bool false, .bool true, .int 50, .int 20],
    .call "stepMoeWholeRowGate" [.int 8, .int 6],
    .call "stepMoeWholeRowGate" [.int 8, .int 0],
    .call "stepTicketAtomicTwoWg" [QntExpr.add (v "ticketRingVal") (.int 64), .int 1, .int 1] ]

def baseInvariants : List QntInv :=
  [ { name := "invD256FullCoverage", expr := QntExpr.eq (v "d256CoveredDims") (.int 256) },
    { name := "invSuper32ZeroOProtected", expr := QntExpr.eq (v "super32FalseSkipZeroO") (.int 0) },
    { name := "invQuotientCanonicalAndKlSafe",
      expr := QntExpr.and (QntExpr.eq (v "quotientNonIdemAdmitted") (.int 0))
        (QntExpr.eq (v "quotientKlBudgetViolations") (.int 0)) },
    { name := "invMoeZeroPartialDarkRows", expr := QntExpr.eq (v "moePartialDarkRows") (.int 0) },
    { name := "invTicketZeroLostIncrements",
      expr := QntExpr.and (QntExpr.eq (v "ticketLostIncrements") (.int 0))
        (QntExpr.ge (v "ticketRingVal") (v "ticketExpectedMin")) } ]

def positiveRuns : List QntRun :=
  [ { name := "positiveAllP0ClosuresTest",
      steps :=
        [ .call "stepSuper32D256Strided" [.int 256],
          .call "stepSuper32AdaptiveFloor" [.int 40000, .int 10000, .int 18000, .int 0],
          .call "stepQuotientAdmit" [.bool false, .bool true, .bool true, .int 50, .int 0],
          .call "stepQuotientAdmit" [.bool true, .bool false, .bool true, .int 50, .int 80],
          .call "stepQuotientAdmit" [.bool true, .bool false, .bool true, .int 50, .int 20],
          .call "stepMoeWholeRowGate" [.int 8, .int 6],
          .call "stepMoeWholeRowGate" [.int 8, .int 0],
          .call "stepTicketAtomicTwoWg" [.int 64, .int 1, .int 1],
          .call "stepTicketAtomicTwoWg" [.int 128, .int 1, .int 1],
          .expect (QntExpr.and (v "invAll") (QntExpr.eq (v "ticketRingVal") (.int 130))) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addVars baseVars,
      QntSpec.addActions [actD256Strided, actAdaptiveFloor, actQuotientAdmit, actMoeWholeRow, actTicketAtomic],
      QntSpec.addStepCalls p0StepCalls,
      QntSpec.addInvariants baseInvariants,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "p0_closure_positive")

def mutantUnstridedD256 : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_super32_unstrided_d256_drops_high_dims"
    [ QntSpec.replaceActionUpdate "stepSuper32D256Strided" "d256CoveredDims" (.int 128) ]

def mutantSkipWithoutFloor : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_super32_skip_without_o_floor_corrupts_zero_o"
    [ QntSpec.overrideAction "stepSuper32AdaptiveFloor" fun a =>
        { a with lets := [("canSkip", QntExpr.le (QntExpr.add (v "sUb") (v "cutoff")) (v "mRun"))] } ]

def mutantQuotientShortCircuit : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_quotient_shortcircuit_admits_non_idempotent"
    [ QntSpec.overrideAction "stepQuotientAdmit" fun a =>
        { a with lets := [("admitted", QntExpr.ite (v "sameTok") (.bool true) (v "draftIsIdem"))] } ]

def mutantMoePartialZero : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_moe_partial_slot_zero_corrupts_dark_row"
    [ QntSpec.overrideAction "stepMoeWholeRowGate" fun a =>
        { a with lets := [("surviving", QntExpr.sub (v "kTop") (v "offSpine"))] } ]

def mutantTicketNonAtomicRmw : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_ticket_nonatomic_rmw_loses_wg_increment"
    [ QntSpec.replaceActionUpdate "stepTicketAtomicTwoWg" "ticketRingVal"
        (QntExpr.add (v "floorVal") (v "inc1")) ]

theorem mutantUnstridedD256_preserves_oracle :
    mutantUnstridedD256.vars = positiveSpec.vars ∧ mutantUnstridedD256.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantSkipWithoutFloor_preserves_oracle :
    mutantSkipWithoutFloor.vars = positiveSpec.vars ∧ mutantSkipWithoutFloor.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantQuotientShortCircuit_preserves_oracle :
    mutantQuotientShortCircuit.vars = positiveSpec.vars ∧ mutantQuotientShortCircuit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantMoePartialZero_preserves_oracle :
    mutantMoePartialZero.vars = positiveSpec.vars ∧ mutantMoePartialZero.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantTicketNonAtomicRmw_preserves_oracle :
    mutantTicketNonAtomicRmw.vars = positiveSpec.vars ∧ mutantTicketNonAtomicRmw.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit_p0_closure_negative_mutants.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoP0ClosureSpec.lean`.\n" ++
    "// Positive Reference + 5 Oracle-Preserving Red-Team Delta Mutants for P0 Closures."
  positive := positiveSpec
  mutants :=
    [ mutantUnstridedD256,
      mutantSkipWithoutFloor,
      mutantQuotientShortCircuit,
      mutantMoePartialZero,
      mutantTicketNonAtomicRmw ]
  deltaBase := some "p0_closure_base"

end Kontinuum.QuintProjection.PersistentCpsMimoP0Closure
