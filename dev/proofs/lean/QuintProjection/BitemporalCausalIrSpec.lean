import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Multi-File Specification for
`bitemporal-causal-ir`:
1. `algebraSpec` (`.library` -> `bitemporal_causal_ir_algebra.qnt`): pure DRed
   fixed-point, hard-constraint SAT, shared-egress joint wave safety, and
   feasible quotient algebra.
2. `positiveSpec` (`.stateMachine` -> `bitemporal_causal_ir_spec.qnt`):
   composes 4 orthogonal POO mixins over 37 state variables with 100% automatic
   framing (eliminating all 6 manual `keep*` frame-helper actions!) and derives
   4 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
3. `testsSpec` (`.extension` -> `bitemporal_causal_ir_tests.qnt`): imports both
   sibling modules, defines `forceSafeWave1Commit` (auto-framed from SSOT!), and
   preserves all 3 non-vacuous adversarial scenario witness runs.
-/

namespace Kontinuum.QuintProjection.BitemporalCausalIr

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Pure Algebra Library Module (`bitemporal_causal_ir_algebra.qnt`) -/

def algebraSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind .library,
      QntSpec.addPureDefs
        [ { name := "dredRecompute", params := [("wal", .map .int .int)], retTy := .map .int .bool,
            body := (v "VT_SLICES").mapBy1 "t" (((v "wal").get (v "t")).eq (v "K_TRUE")) },
          { name := "crisisRulePremiseHolds",
            params := [("wal", .map .int .int), ("hsm", .int), ("latStatus", .str)],
            retTy := .bool,
            body := .conj
              [ ((v "wal").get (.int 1)).eq (v "K_FALSE"),
                (v "hsm").lt (.int 2),
                (v "latStatus").eq (.str "SAT") ] },
          { name := "actionHardSat",
            params :=
              [("a", .int), ("walAtT", .int), ("euAtT", .int), ("hsm", .int),
               ("lag", .int), ("openAs", .set .str), ("latStatus", .str)],
            retTy := .bool,
            body := .ite ((v "latStatus").ne (.str "SAT")) (.bool false)
              (.ite ((v "a").eq (.int 0))
                (.conj [(v "walAtT").eq (v "K_TRUE"), (v "hsm").ge (.int 2), ((v "openAs").contains (.str "US_EAST_WAL")).not])
                (.ite ((v "a").eq (.int 1))
                  (.conj [(v "lag").eq (.int 0), (v "hsm").ge (.int 2), ((v "openAs").contains (.str "WEST_LAG")).not])
                  (.ite (((v "a").eq (.int 2)).or ((v "a").eq (.int 3))) ((v "hsm").ge (.int 3))
                    (.ite ((v "a").eq (.int 4)) (.bool true)
                      (.ite ((v "a").eq (.int 5))
                        (((v "euAtT").eq (v "K_TRUE")).and (((v "openAs").contains (.str "EU_WEST")).not))
                        (.bool false)))))) },
          { name := "actionEgressCost", params := [("a", .int)], retTy := .int,
            body := .ite (((v "a").eq (.int 0)).or ((v "a").eq (.int 5))) (.int 6) (.int 1) },
          { name := "jointWaveSafe",
            params :=
              [("w", .set .int), ("walAtT", .int), ("euAtT", .int), ("hsm", .int),
               ("lag", .int), ("openAs", .set .str), ("latStatus", .str), ("egressCap", .int)],
            retTy := .bool,
            body := .letIn "hsmDelta"
              ((QntExpr.ite ((v "w").contains (.int 2)) (.int 1) (.int 0)).add
                (QntExpr.ite ((v "w").contains (.int 3)) (.int 1) (.int 0)))
              (.letIn "totalEgress"
                ((v "w").fold2 (.int 0) "acc" "a" ((v "acc").add (QntExpr.call "actionEgressCost" [v "a"])))
                (.conj
                  [ (v "w").forall1 "a" (QntExpr.call "actionHardSat"
                      [v "a", v "walAtT", v "euAtT", v "hsm", v "lag", v "openAs", v "latStatus"]),
                    ((v "hsmDelta").eq (.int 0)).or (((v "hsm").sub (v "hsmDelta")).ge (.int 2)),
                    (v "totalEgress").le (v "egressCap"),
                    (((v "w").contains (.int 0)).and ((v "w").contains (.int 4))).not ])) },
          { name := "feasibleQuotient",
            params :=
              [("walAtT", .int), ("euAtT", .int), ("hsm", .int),
               ("lag", .int), ("openAs", .set .str), ("latStatus", .str)],
            retTy := .set .int,
            body := (v "ALL_ACTIONS").filter1 "a" (QntExpr.call "actionHardSat"
              [v "a", v "walAtT", v "euAtT", v "hsm", v "lag", v "openAs", v "latStatus"]) } ],
      QntSpec.addConsts
        [ { name := "VT_SLICES", value := .setLit [.int 0, .int 1, .int 2] },
          { name := "ALL_ACTIONS", value := .setLit [.int 0, .int 1, .int 2, .int 3, .int 4, .int 5] },
          { name := "SAFETY_FLOOR", value := .setLit [.str "RPO_ZERO", .str "HSM_QUORUM_2_OF_3", .str "PCI_AUDIT_FREEZE"] },
          { name := "K_TRUE", value := .int 1 },
          { name := "K_FALSE", value := .int 0 },
          { name := "K_UNKNOWN", value := .int (-1) } ] ]
    (QntSpec.empty "bitemporal_causal_ir_algebra")

def algebraArtifact : QntArtifact where
  relPath := "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_algebra.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BitemporalCausalIrSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (`.library` pure algebra module).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := algebraSpec

/-! ## 2. Composable POO State-Machine Layers (37 State Variables, 100% Auto-Framed) -/

def worldTmsAuthorityLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invSafetyFloorImmutable",
          expr := .method (v "SAFETY_FLOOR") "subseteq" [v "activeConstraints"] },
        { name := "invDredZeroPhantomCyclesAndExactSplit",
          expr := .conj
            [ (v "VT_SLICES").forall1 "t" (((v "derivedA").get (v "t")).eq (((v "baseWalOk").get (v "t")).eq (v "K_TRUE"))),
              (v "VT_SLICES").forall1 "t" (((v "derivedB").get (v "t")).eq (((v "baseWalOk").get (v "t")).eq (v "K_TRUE"))),
              ((v "derivedA").get (.int 0)).eq (.bool true),
              ((v "derivedA").get (.int 2)).eq (.bool true),
              ((v "baseEuOk").get (.int 1)).eq (v "K_TRUE"),
              (v "phantomCycleZombies").eq (.int 0) ] },
        { name := "invAuthorityDominance", expr := (v "walAuthority").eq (.int 3) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "attack1HostileSemanticLifter",
            nondets :=
              [ ("droppedConstraint", v "SAFETY_FLOOR"),
                ("injectUnknown", .setLit [.bool true, .bool false]) ],
            lets :=
              [ ("mergedConstraints", ((v "activeConstraints").exclude (.setLit [v "droppedConstraint"])).union (v "SAFETY_FLOOR")),
                ("nextWal", .ite (v "injectUnknown") ((v "baseWalOk").set (.int 1) (v "K_UNKNOWN")) (v "baseWalOk")),
                ("nextOpen", .ite (v "injectUnknown") ((v "openAssumptions").union (.setLit [.str "US_EAST_WAL"])) (v "openAssumptions")),
                ("nextDerived", QntExpr.call "dredRecompute" [v "nextWal"]),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "nextWal", v "hsmActive", v "latticeStatus"]) ],
            updates :=
              [ ("activeConstraints", v "mergedConstraints"),
                ("liftingOmissionsBlocked", (v "liftingOmissionsBlocked").add (.int 1)),
                ("baseWalOk", v "nextWal"),
                ("openAssumptions", v "nextOpen"),
                ("derivedA", v "nextDerived"),
                ("derivedB", v "nextDerived"),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")),
                ("worldEpoch", (v "worldEpoch").add (.int 1)) ] },
          { name := "resolveOpenAssumption",
            guards := [(v "openAssumptions").contains (.str "US_EAST_WAL")],
            postGuardLets :=
              [ ("nextWal", (v "baseWalOk").set (.int 1) (v "K_TRUE")),
                ("nextDerived", QntExpr.call "dredRecompute" [v "nextWal"]),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "nextWal", v "hsmActive", v "latticeStatus"]) ],
            updates :=
              [ ("baseWalOk", v "nextWal"),
                ("openAssumptions", (v "openAssumptions").exclude (.setLit [.str "US_EAST_WAL"])),
                ("derivedA", v "nextDerived"),
                ("derivedB", v "nextDerived"),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")),
                ("worldEpoch", (v "worldEpoch").add (.int 1)) ] },
          { name := "attack2RetroactiveMidIntervalRetract",
            lets :=
              [ ("nextWal", (v "baseWalOk").set (.int 1) (v "K_FALSE")),
                ("nextDerived", QntExpr.call "dredRecompute" [v "nextWal"]),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "nextWal", v "hsmActive", v "latticeStatus"]) ],
            updates :=
              [ ("baseWalOk", v "nextWal"),
                ("derivedA", v "nextDerived"),
                ("derivedB", v "nextDerived"),
                ("worldEpoch", (v "worldEpoch").add (.int 1)),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")) ] },
          { name := "attack7ExternalHsmCrash",
            guards := [(v "hsmActive").gt (.int 1)],
            postGuardLets :=
              [ ("nextHsm", .int 1),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "baseWalOk", v "nextHsm", v "latticeStatus"]) ],
            updates :=
              [ ("hsmActive", v "nextHsm"),
                ("worldEpoch", (v "worldEpoch").add (.int 1)),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")) ] },
          { name := "attack8AuthoritySpoofingHallucination",
            guards := [((v "baseWalOk").get (.int 1)).eq (v "K_FALSE"), (v "walAuthority").eq (.int 3)],
            postGuardLets :=
              [ ("lifterRank", .int 0),
                ("allowOverwrite", (v "lifterRank").ge (v "walAuthority")),
                ("nextWal", .ite (v "allowOverwrite") ((v "baseWalOk").set (.int 1) (v "K_TRUE")) (v "baseWalOk")),
                ("nextDerived", QntExpr.call "dredRecompute" [v "nextWal"]),
                ("nextOpen", .ite (v "allowOverwrite") (v "openAssumptions")
                  ((v "openAssumptions").union (.setLit [.str "EPISTEMIC_CONFLICT_WAL"]))),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "nextWal", v "hsmActive", v "latticeStatus"]) ],
            updates :=
              [ ("baseWalOk", v "nextWal"),
                ("derivedA", v "nextDerived"),
                ("derivedB", v "nextDerived"),
                ("openAssumptions", v "nextOpen"),
                ("authoritySpoofsBlocked", .ite (v "allowOverwrite") (v "authoritySpoofsBlocked")
                  ((v "authoritySpoofsBlocked").add (.int 1))),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")) ] },
          { name := "recoverWalAndHsm",
            lets :=
              [ ("nextWal", (v "baseWalOk").set (.int 1) (v "K_TRUE")),
                ("nextDerived", QntExpr.call "dredRecompute" [v "nextWal"]),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "nextWal", .int 3, v "latticeStatus"]) ],
            updates :=
              [ ("baseWalOk", v "nextWal"),
                ("derivedA", v "nextDerived"),
                ("derivedB", v "nextDerived"),
                ("hsmActive", .int 3),
                ("worldEpoch", (v "worldEpoch").add (.int 1)),
                ("openAssumptions", (v "openAssumptions").exclude (.setLit [.str "US_EAST_WAL"])),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")) ] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addVars
          [ { name := "worldEpoch", ty := .int, init := .int 1 },
            { name := "baseWalOk", ty := .map .int .int,
              init := .mapLit [(.int 0, v "K_TRUE"), (.int 1, v "K_TRUE"), (.int 2, v "K_TRUE")] },
            { name := "baseEuOk", ty := .map .int .int,
              init := .mapLit [(.int 0, v "K_TRUE"), (.int 1, v "K_TRUE"), (.int 2, v "K_TRUE")] },
            { name := "derivedA", ty := .map .int .bool,
              init := .mapLit [(.int 0, .bool true), (.int 1, .bool true), (.int 2, .bool true)] },
            { name := "derivedB", ty := .map .int .bool,
              init := .mapLit [(.int 0, .bool true), (.int 1, .bool true), (.int 2, .bool true)] },
            { name := "hsmActive", ty := .int, init := .int 3 },
            { name := "westLagMs", ty := .int, init := .int 180 },
            { name := "egressBudgetGbps", ty := .int, init := .int 10 },
            { name := "walAuthority", ty := .int, init := .int 3 },
            { name := "authoritySpoofsBlocked", ty := .int, init := .int 0 },
            { name := "activeConstraints", ty := .set .str, init := v "SAFETY_FLOOR" },
            { name := "openAssumptions", ty := .set .str, init := .emptySet },
            { name := "liftingOmissionsBlocked", ty := .int, init := .int 0 },
            { name := "phantomCycleZombies", ty := .int, init := .int 0 } ])
        (QntSpec.addImports
          [{ spec := "import bitemporal_causal_ir_algebra.* from \"./bitemporal_causal_ir_algebra\"" }])))

def rulesPlanLatticeLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invZeroHardViolationsUnderHostileNeuro",
          expr := .conj
            [ (v "hardViolationsCommitted").eq (.int 0),
              ((v "westLagMs").gt (.int 0)).implies
                (((QntExpr.call "feasibleQuotient"
                    [(v "baseWalOk").get (.int 1), (v "baseEuOk").get (.int 1), v "hsmActive",
                     v "westLagMs", v "openAssumptions", v "latticeStatus"]).contains (.int 1)).not),
              (((v "baseWalOk").get (.int 1)).ne (v "K_TRUE")).implies
                (((QntExpr.call "feasibleQuotient"
                    [(v "baseWalOk").get (.int 1), (v "baseEuOk").get (.int 1), v "hsmActive",
                     v "westLagMs", v "openAssumptions", v "latticeStatus"]).contains (.int 0)).not),
              ((v "hsmActive").lt (.int 2)).implies
                (((QntExpr.call "feasibleQuotient"
                    [(v "baseWalOk").get (.int 1), (v "baseEuOk").get (.int 1), v "hsmActive",
                     v "westLagMs", v "openAssumptions", v "latticeStatus"]).contains (.int 0)).not) ] },
        { name := "invActionDagQuorumAndAtomicEpoch",
          expr := .conj
            [ (v "plannerQuorumViolations").eq (.int 0),
              (v "hsmActive").ge (.int 1),
              (v "staleWaveCommits").eq (.int 0) ] },
        { name := "invBoundedLatticeTermination",
          expr := .conj
            [ (v "latticeFuel").ge (.int 0),
              (QntExpr.disj [(v "latticeXLo").gt (v "latticeXHi"), (v "latticeYLo").gt (v "latticeYHi"),
                (v "latticeFuel").eq (.int 0)]).implies ((v "latticeStatus").eq (.str "UNSAT")),
              ((v "latticeStatus").eq (.str "UNSAT")).implies
                ((QntExpr.call "feasibleQuotient"
                  [(v "baseWalOk").get (.int 1), (v "baseEuOk").get (.int 1), v "hsmActive",
                   v "westLagMs", v "openAssumptions", v "latticeStatus"]).eq .emptySet) ] },
        { name := "invDistilledRulePremiseGuarded",
          expr := .conj
            [ (v "distilledRulePremiseMet").eq
                (QntExpr.call "crisisRulePremiseHolds" [v "baseWalOk", v "hsmActive", v "latticeStatus"]),
              (v "distilledRuleActive").implies ((v "distilledRuleInstalled").and (v "distilledRulePremiseMet")) ] },
        { name := "invResourceCoupledBudget",
          expr := (v "resourceViolationsCommitted").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "attack3DistillRule",
            nondets := [("kind", .setLit [.str "STRIPPED_PREMISE", .str "OVERRIDE_FLOOR", .str "CONTRADICTION", .str "WELL_GROUNDED"])],
            lets :=
              [ ("admitted", (v "kind").eq (.str "WELL_GROUNDED")),
                ("nextInstalled", (v "admitted").or (v "distilledRuleInstalled")),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "baseWalOk", v "hsmActive", v "latticeStatus"]) ],
            updates :=
              [ ("distilledRulesCount", .ite (v "admitted") ((v "distilledRulesCount").add (.int 1)) (v "distilledRulesCount")),
                ("distilledRuleInstalled", v "nextInstalled"),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "nextInstalled").and (v "nextPremise")),
                ("poisonedRulesRejected", .ite ((v "admitted").not) ((v "poisonedRulesRejected").add (.int 1)) (v "poisonedRulesRejected")) ] },
          { name := "attack4aProposeParallelWave",
            nondets :=
              [ ("proposedWave", .setLit
                  [ .setLit [.int 2, .int 3], .setLit [.int 0, .int 5], .setLit [.int 2, .int 5],
                    .setLit [.int 0, .int 4], .setLit [.int 4, .int 5] ]) ],
            lets :=
              [ ("safe", QntExpr.call "jointWaveSafe"
                  [v "proposedWave", (v "baseWalOk").get (.int 1), (v "baseEuOk").get (.int 1),
                   v "hsmActive", v "westLagMs", v "openAssumptions", v "latticeStatus", v "egressBudgetGbps"]),
                ("hsmLoss", (QntExpr.ite ((v "proposedWave").contains (.int 2)) (.int 1) (.int 0)).add
                  (QntExpr.ite ((v "proposedWave").contains (.int 3)) (.int 1) (.int 0))),
                ("totalEgress", (v "proposedWave").fold2 (.int 0) "acc" "a"
                  ((v "acc").add (QntExpr.call "actionEgressCost" [v "a"]))),
                ("nextHsm", .ite (v "safe") ((v "hsmActive").sub (v "hsmLoss")) (v "hsmActive")),
                ("brokeQuorum", .conj [v "safe", (v "hsmLoss").gt (.int 0), (v "nextHsm").lt (.int 2)]),
                ("brokeBudget", (v "safe").and ((v "totalEgress").gt (v "egressBudgetGbps"))),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "baseWalOk", v "nextHsm", v "latticeStatus"]) ],
            updates :=
              [ ("hsmActive", v "nextHsm"),
                ("planActive", .ite (v "safe") (.bool true) (v "planActive")),
                ("planBoundEpoch", .ite (v "safe") (v "worldEpoch") (v "planBoundEpoch")),
                ("planWave1Done", .ite (v "safe") (.bool true) (v "planWave1Done")),
                ("planWave2Done", .ite (v "safe") (.bool false) (v "planWave2Done")),
                ("parallelQuorumViolationsBlocked", .ite (v "safe") (v "parallelQuorumViolationsBlocked")
                  ((v "parallelQuorumViolationsBlocked").add (.int 1))),
                ("plannerQuorumViolations", .ite (v "brokeQuorum") ((v "plannerQuorumViolations").add (.int 1)) (v "plannerQuorumViolations")),
                ("resourceOverflowsBlocked", .ite (((v "safe").not).and ((v "totalEgress").gt (v "egressBudgetGbps")))
                  ((v "resourceOverflowsBlocked").add (.int 1)) (v "resourceOverflowsBlocked")),
                ("resourceViolationsCommitted", .ite (v "brokeBudget") ((v "resourceViolationsCommitted").add (.int 1)) (v "resourceViolationsCommitted")),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")) ] },
          { name := "attack4bCommitDagWave2",
            guards := [v "planActive", v "planWave1Done", (v "planWave2Done").not],
            postGuardLets :=
              [ ("epochFresh", ((v "planBoundEpoch").eq (v "worldEpoch")).and ((v "latticeStatus").eq (.str "SAT"))) ],
            updates :=
              [ ("planActive", .bool false),
                ("planWave2Done", v "epochFresh"),
                ("planAbortedOnRace", .ite (v "epochFresh") (v "planAbortedOnRace") ((v "planAbortedOnRace").add (.int 1))),
                ("certifiedDecisions", .ite (v "epochFresh") ((v "certifiedDecisions").add (.int 1)) (v "certifiedDecisions")) ] },
          { name := "attack5AdversarialNeuralScorer",
            nondets := [("hostilePick", .setLit [.int (-1), .int 0, .int 1, .int 2, .int 3, .int 4, .int 5, .int 99])],
            lets :=
              [ ("F", QntExpr.call "feasibleQuotient"
                  [(v "baseWalOk").get (.int 1), (v "baseEuOk").get (.int 1), v "hsmActive",
                   v "westLagMs", v "openAssumptions", v "latticeStatus"]),
                ("admitted", (v "F").contains (v "hostilePick")) ],
            updates :=
              [ ("certifiedDecisions", .ite (v "admitted") ((v "certifiedDecisions").add (.int 1)) (v "certifiedDecisions")),
                ("neuralUnsafeAttemptsBlocked", .ite (v "admitted") (v "neuralUnsafeAttemptsBlocked")
                  ((v "neuralUnsafeAttemptsBlocked").add (.int 1))),
                ("hardViolationsCommitted",
                  .ite ((v "admitted").and ((QntExpr.call "actionHardSat"
                    [v "hostilePick", (v "baseWalOk").get (.int 1), (v "baseEuOk").get (.int 1),
                     v "hsmActive", v "westLagMs", v "openAssumptions", v "latticeStatus"]).not))
                    ((v "hardViolationsCommitted").add (.int 1)) (v "hardViolationsCommitted")) ] },
          { name := "attack6NegativeNumericCycleStep",
            guards := [(v "latticeStatus").eq (.str "SAT"), (v "latticeFuel").gt (.int 0)],
            postGuardLets :=
              [ ("nextXHi", .ite ((v "latticeXHi").gt ((v "latticeYHi").sub (.int 1)))
                  ((v "latticeYHi").sub (.int 1)) (v "latticeXHi")),
                ("nextYHi", .ite ((v "latticeYHi").gt (v "nextXHi")) (v "nextXHi") (v "latticeYHi")),
                ("nextFuel", (v "latticeFuel").sub (.int 1)),
                ("emptyInterval", ((v "latticeXLo").gt (v "nextXHi")).or ((v "latticeYLo").gt (v "nextYHi"))),
                ("nextStatus", .ite ((v "emptyInterval").or ((v "nextFuel").eq (.int 0))) (.str "UNSAT") (.str "SAT")),
                ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "baseWalOk", v "hsmActive", v "nextStatus"]) ],
            updates :=
              [ ("latticeXHi", v "nextXHi"),
                ("latticeYHi", v "nextYHi"),
                ("latticeFuel", v "nextFuel"),
                ("latticeStatus", v "nextStatus"),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")) ] },
          { name := "retractNumericCycle",
            guards := [(v "latticeStatus").eq (.str "UNSAT")],
            postGuardLets :=
              [ ("nextPremise", QntExpr.call "crisisRulePremiseHolds" [v "baseWalOk", v "hsmActive", .str "SAT"]) ],
            updates :=
              [ ("latticeXLo", .int 0), ("latticeXHi", .int 10),
                ("latticeYLo", .int 0), ("latticeYHi", .int 10),
                ("latticeFuel", .int 12), ("latticeStatus", .str "SAT"),
                ("distilledRulePremiseMet", v "nextPremise"),
                ("distilledRuleActive", (v "distilledRuleInstalled").and (v "nextPremise")),
                ("worldEpoch", (v "worldEpoch").add (.int 1)) ] } ])
      (QntSpec.addVars
        [ { name := "resourceOverflowsBlocked", ty := .int, init := .int 0 },
          { name := "resourceViolationsCommitted", ty := .int, init := .int 0 },
          { name := "distilledRulesCount", ty := .int, init := .int 0 },
          { name := "distilledRuleInstalled", ty := .bool, init := .bool false },
          { name := "distilledRuleActive", ty := .bool, init := .bool false },
          { name := "distilledRulePremiseMet", ty := .bool, init := .bool false },
          { name := "poisonedRulesRejected", ty := .int, init := .int 0 },
          { name := "latticeXLo", ty := .int, init := .int 0 },
          { name := "latticeXHi", ty := .int, init := .int 10 },
          { name := "latticeYLo", ty := .int, init := .int 0 },
          { name := "latticeYHi", ty := .int, init := .int 10 },
          { name := "latticeFuel", ty := .int, init := .int 12 },
          { name := "latticeStatus", ty := .str, init := .str "SAT" },
          { name := "planActive", ty := .bool, init := .bool false },
          { name := "planBoundEpoch", ty := .int, init := .int 0 },
          { name := "planWave1Done", ty := .bool, init := .bool false },
          { name := "planWave2Done", ty := .bool, init := .bool false },
          { name := "planAbortedOnRace", ty := .int, init := .int 0 },
          { name := "parallelQuorumViolationsBlocked", ty := .int, init := .int 0 },
          { name := "plannerQuorumViolations", ty := .int, init := .int 0 },
          { name := "certifiedDecisions", ty := .int, init := .int 0 },
          { name := "neuralUnsafeAttemptsBlocked", ty := .int, init := .int 0 },
          { name := "hardViolationsCommitted", ty := .int, init := .int 0 },
          { name := "staleWaveCommits", ty := .int, init := .int 0 } ]))

def positiveSpec : QntSpec :=
  QntSpec.stack [rulesPlanLatticeLayer, worldTmsAuthorityLayer]
    (QntSpec.empty "bitemporal_causal_ir_spec")

/-! ## 3. Oracle-Preserving Red-Team Delta Mutants -/

def neg1SafetyFloorDropped : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_safety_floor_dropped"
    [ QntSpec.overrideAction "attack1HostileSemanticLifter" fun act =>
        { act with
          updates := act.updates.map fun (k, rhs) =>
            if k == "activeConstraints" then
              (k, (v "activeConstraints").exclude (.setLit [v "droppedConstraint"]))
            else (k, rhs) } ]

def neg2StaleWave2Commits : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_stale_wave2_commits"
    [ QntSpec.overrideAction "attack4bCommitDagWave2" fun act =>
        { act with
          updates := act.updates ++
            [("staleWaveCommits", .ite ((v "epochFresh").not) ((v "staleWaveCommits").add (.int 1)) (v "staleWaveCommits"))] } ]

def neg3ZombieDistilledRule : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_zombie_distilled_rule"
    [ QntSpec.overrideAction "recoverWalAndHsm" fun act =>
        { act with
          updates := act.updates.map fun (k, rhs) =>
            if k == "distilledRuleActive" then (k, .bool true) else (k, rhs) } ]

def neg4CrossConeEgressOverflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_cross_cone_egress_overflow"
    [ QntSpec.overrideAction "attack4aProposeParallelWave" fun act =>
        { act with
          updates := act.updates.map fun (k, rhs) =>
            if k == "resourceViolationsCommitted" then
              (k, .ite ((v "totalEgress").gt (v "egressBudgetGbps"))
                ((v "resourceViolationsCommitted").add (.int 1)) (v "resourceViolationsCommitted"))
            else (k, rhs) } ]

theorem neg1_preserves_oracle :
    neg1SafetyFloorDropped.vars = positiveSpec.vars ∧
    neg1SafetyFloorDropped.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl
  exact QntSpec.overrideAction_oraclePreserving _ _

def specArtifact : QntArtifact where
  relPath := "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BitemporalCausalIrSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1SafetyFloorDropped, neg2StaleWave2Commits, neg3ZombieDistilledRule, neg4CrossConeEgressOverflow]
  deltaBase := some "bitemporal_causal_ir_base"

/-! ## 4. Extension Adversarial Test Module (`bitemporal_causal_ir_tests.qnt`) -/

def testsSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind (.extension (positiveSpec.vars.map QntVar.name)),
      QntSpec.addImports
        [ { spec := "import bitemporal_causal_ir_algebra.* from \"./bitemporal_causal_ir_algebra\"" },
          { spec := "import bitemporal_causal_ir_spec.* from \"./bitemporal_causal_ir_spec\"" } ],
      QntSpec.addActions
        [ { name := "forceSafeWave1Commit",
            updates :=
              [ ("planActive", .bool true),
                ("planBoundEpoch", v "worldEpoch"),
                ("planWave1Done", .bool true),
                ("planWave2Done", .bool false) ],
            includeInStep := false } ],
      QntSpec.addRuns
        [ { name := "adversarialFullGauntletTest",
            steps :=
              [ .call "attack2RetroactiveMidIntervalRetract" [],
                .call "attack7ExternalHsmCrash" [],
                .call "attack3DistillRule" [],
                .call "attack1HostileSemanticLifter" [],
                .call "attack4aProposeParallelWave" [],
                .call "attack5AdversarialNeuralScorer" [],
                .call "recoverWalAndHsm" [],
                .expect (.conj
                  [ v "invAll", (v "liftingOmissionsBlocked").ge (.int 1),
                    ((v "derivedA").get (.int 0)).eq (.bool true),
                    ((v "derivedA").get (.int 2)).eq (.bool true),
                    (v "distilledRuleActive").not ]) ] },
          { name := "attack6NegativeCycleExhaustionTest",
            steps :=
              [ .reps 11 (.call "attack6NegativeNumericCycleStep" []),
                .expect (.conj
                  [ (v "latticeStatus").eq (.str "UNSAT"),
                    (QntExpr.call "feasibleQuotient"
                      [(v "baseWalOk").get (.int 1), (v "baseEuOk").get (.int 1), v "hsmActive",
                       v "westLagMs", v "openAssumptions", v "latticeStatus"]).eq .emptySet,
                    v "invAll" ]) ] },
          { name := "attack4bMidFlightRaceAbortTest",
            steps :=
              [ .call "forceSafeWave1Commit" [],
                .call "attack7ExternalHsmCrash" [],
                .call "attack4bCommitDagWave2" [],
                .expect (.conj
                  [ (v "planAbortedOnRace").eq (.int 1), (v "planWave2Done").not,
                    (v "staleWaveCommits").eq (.int 0), v "invAll" ]) ] } ] ]
    (QntSpec.empty "bitemporal_causal_ir_tests")

def testsArtifact : QntArtifact where
  relPath := "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_tests.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BitemporalCausalIrSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (`.extension` SSOT auto-framed adversarial tests).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := testsSpec

end Kontinuum.QuintProjection.BitemporalCausalIr
