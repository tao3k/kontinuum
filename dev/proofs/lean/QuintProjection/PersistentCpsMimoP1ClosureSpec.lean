import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for P1/P2 Closures
(A7 `2*H` Chunked CPS SRAM + `H <= h_cap` Guard, A6 Dynamic Persistent
Work-Stealing + Last-WG Self-Reset, A9 Post-EOS Active-Mask KV/GDN Freeze,
A10 Bounded Candidates + Distinct-Session k-Anonymity + Local-Verified Shield).

Replaces parameterized `const FAULT_*` switching with clean POO child-prototype
`deriveMutant` overrides (`emitDeltaSuite`) and kernel-checked oracle preservation.
-/

namespace Kontinuum.QuintProjection.PersistentCpsMimoP1Closure

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseVars : List QntVar :=
  [ { name := "sramOverflowCount", ty := .int, init := .int 0 },
    { name := "batchSize", ty := .int, init := .int 4 },
    { name := "activeTgs", ty := .int, init := .int 2 },
    { name := "claimedNext", ty := .int, init := .int 0 },
    { name := "rowsDone", ty := .int, init := .int 0 },
    { name := "doneWgs", ty := .int, init := .int 0 },
    { name := "duplicateRowError", ty := .bool, init := .bool false },
    { name := "stream0Active", ty := .bool, init := .bool true },
    { name := "stream1Active", ty := .bool, init := .bool true },
    { name := "stream0FinalSlotClobbered", ty := .bool, init := .bool false },
    { name := "candCount", ty := .int, init := .int 0 },
    { name := "candCap", ty := .int, init := .int 8 },
    { name := "sameSessionKAnon", ty := .int, init := .int 1 },
    { name := "localVerifiedCorrupted", ty := .bool, init := .bool false } ]

def actOversizedH : QntAction where
  name := "stepOversizedH"
  lets := [("hReq", .int 3072), ("hCap", .int 2560), ("overflow", .bool false)]
  updates :=
    [ ("sramOverflowCount",
        QntExpr.ite (v "overflow") (QntExpr.add (v "sramOverflowCount") (.int 1)) (v "sramOverflowCount")) ]

def actWorkSteal : QntAction where
  name := "stepWorkSteal"
  lets :=
    [ ("canClaim", QntExpr.lt (v "claimedNext") (v "batchSize")),
      ("nextClaim", QntExpr.add (v "claimedNext") (.int 1)),
      ("nextRows", QntExpr.ite (v "canClaim") (QntExpr.add (v "rowsDone") (.int 1)) (v "rowsDone")),
      ("nextDone",
        QntExpr.ite (v "canClaim") (v "doneWgs")
          (QntExpr.ite (QntExpr.lt (v "doneWgs") (v "activeTgs"))
            (QntExpr.add (v "doneWgs") (.int 1)) (v "doneWgs"))),
      ("prematureReset", .bool false),
      ("validReset", QntExpr.and (QntExpr.not (v "canClaim")) (QntExpr.eq (v "nextDone") (v "activeTgs"))) ]
  updates :=
    [ ("claimedNext", QntExpr.ite (QntExpr.or (v "validReset") (v "prematureReset")) (.int 0) (v "nextClaim")),
      ("rowsDone", QntExpr.ite (v "validReset") (.int 0) (v "nextRows")),
      ("doneWgs", QntExpr.ite (v "validReset") (.int 0) (v "nextDone")),
      ("duplicateRowError", QntExpr.or (v "duplicateRowError") (v "prematureReset")) ]

def actStream0Eos : QntAction where
  name := "stepStream0Eos"
  updates := [("stream0Active", .bool false)]

def actPostEosWave : QntAction where
  name := "stepPostEosWave"
  lets := [("clobber", .bool false)]
  updates := [("stream0FinalSlotClobbered", QntExpr.or (v "stream0FinalSlotClobbered") (v "clobber"))]

def actTraceJitAdversarial : QntAction where
  name := "stepTraceJitAdversarial"
  lets :=
    [ ("nextCand", QntExpr.ite (QntExpr.lt (v "candCount") (v "candCap"))
        (QntExpr.add (v "candCount") (.int 1)) (v "candCap")),
      ("nextK", v "sameSessionKAnon"),
      ("clobLocal", .bool false) ]
  updates :=
    [ ("candCount", v "nextCand"),
      ("sameSessionKAnon", v "nextK"),
      ("localVerifiedCorrupted", QntExpr.or (v "localVerifiedCorrupted") (v "clobLocal")) ]

def baseInvariants : List QntInv :=
  [ { name := "invSramBounded", expr := QntExpr.eq (v "sramOverflowCount") (.int 0) },
    { name := "invWorkStealClean",
      expr := QntExpr.and (QntExpr.not (v "duplicateRowError")) (QntExpr.le (v "rowsDone") (v "batchSize")) },
    { name := "invPostEosFrozen", expr := QntExpr.not (v "stream0FinalSlotClobbered") },
    { name := "invTraceJitSafe",
      expr := .conj
        [ QntExpr.le (v "candCount") (v "candCap"),
          QntExpr.eq (v "sameSessionKAnon") (.int 1),
          QntExpr.not (v "localVerifiedCorrupted") ] } ]

def positiveRuns : List QntRun :=
  [ { name := "positiveTraceTest",
      steps :=
        [ .call "stepOversizedH" [],
          .reps 6 (.call "stepWorkSteal" []),
          .call "stepStream0Eos" [],
          .call "stepPostEosWave" [],
          .call "stepTraceJitAdversarial" [],
          .call "stepTraceJitAdversarial" [],
          .expect (v "invAll") ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addVars baseVars,
      QntSpec.addActions [actOversizedH, actWorkSteal, actStream0Eos, actPostEosWave, actTraceJitAdversarial],
      QntSpec.addInvariants baseInvariants,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "p1_closure_positive")

def mutantUnboundedHCap : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_cps_unbounded_h_cap_overflows_sram"
    [ QntSpec.overrideAction "stepOversizedH" fun a =>
        { a with
          lets := [("hReq", .int 3072), ("hCap", .int 2560), ("overflow", QntExpr.gt (v "hReq") (v "hCap"))] } ]

def mutantPrematureCtrlReset : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_work_steal_premature_ctrl_reset_duplicates_rows"
    [ QntSpec.overrideAction "stepWorkSteal" fun a =>
        { a with
          lets :=
            [ ("canClaim", QntExpr.lt (v "claimedNext") (v "batchSize")),
              ("nextClaim", QntExpr.add (v "claimedNext") (.int 1)),
              ("nextRows", QntExpr.ite (v "canClaim") (QntExpr.add (v "rowsDone") (.int 1)) (v "rowsDone")),
              ("nextDone",
                QntExpr.ite (v "canClaim") (v "doneWgs")
                  (QntExpr.ite (QntExpr.lt (v "doneWgs") (v "activeTgs"))
                    (QntExpr.add (v "doneWgs") (.int 1)) (v "doneWgs"))),
              ("prematureReset", QntExpr.and (QntExpr.not (v "canClaim")) (QntExpr.lt (v "nextDone") (v "activeTgs"))),
              ("validReset", QntExpr.and (QntExpr.not (v "canClaim")) (QntExpr.eq (v "nextDone") (v "activeTgs"))) ] } ]

def mutantPostEosClobber : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_mimo_post_eos_clobbers_final_kv_gdn_slot"
    [ QntSpec.overrideAction "stepPostEosWave" fun a =>
        { a with lets := [("clobber", QntExpr.not (v "stream0Active"))] } ]

def mutantSingleTenantKInflate : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_trace_jit_single_tenant_inflates_k_anonymity"
    [ QntSpec.replaceActionUpdate "stepTraceJitAdversarial" "sameSessionKAnon"
        (QntExpr.add (v "sameSessionKAnon") (.int 1)) ]

def mutantGossipClobbersLocal : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_trace_jit_gossip_clobbers_local_verified_entry"
    [ QntSpec.replaceActionUpdate "stepTraceJitAdversarial" "localVerifiedCorrupted" (.bool true) ]

theorem mutantUnboundedHCap_preserves_oracle :
    mutantUnboundedHCap.vars = positiveSpec.vars ∧ mutantUnboundedHCap.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantPrematureCtrlReset_preserves_oracle :
    mutantPrematureCtrlReset.vars = positiveSpec.vars ∧ mutantPrematureCtrlReset.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantPostEosClobber_preserves_oracle :
    mutantPostEosClobber.vars = positiveSpec.vars ∧ mutantPostEosClobber.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantSingleTenantKInflate_preserves_oracle :
    mutantSingleTenantKInflate.vars = positiveSpec.vars ∧ mutantSingleTenantKInflate.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantGossipClobbersLocal_preserves_oracle :
    mutantGossipClobbersLocal.vars = positiveSpec.vars ∧ mutantGossipClobbersLocal.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit_p1_closure_negative_mutants.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoP1ClosureSpec.lean`.\n" ++
    "// Red-Blue & 5 Oracle-Preserving Negative Mutants for P1/P2 Closures."
  positive := positiveSpec
  mutants :=
    [ mutantUnboundedHCap,
      mutantPrematureCtrlReset,
      mutantPostEosClobber,
      mutantSingleTenantKInflate,
      mutantGossipClobbersLocal ]
  deltaBase := some "persistent_cps_mimo_trace_jit_p1_closure"

end Kontinuum.QuintProjection.PersistentCpsMimoP1Closure
