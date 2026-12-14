import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for:
1. `ActiveDynamicConfigCap.` fail-closed admissibility & `unwind-protect` restore.
2. Tear-free `TunerRegimeSnapshot` CAS publication (zero torn `(curRegime, lastPatch)` reads).
3. Exactly-once atomic `CadenceTeardown` swap (`atomic-box-swap!`).
4. Bounded Okasaki two-list FIFO eviction order (`idwr-mesh`).
5. Repo-wide `TOP_LEVEL_RAW_BOX_GLOBALS=0` hard gate.

Upgrades all 6 historical standalone negative modules into true kernel-checked
oracle-preserving delta mutants sharing the exact positive state schema and `invAll`.
-/

namespace Kontinuum.QuintProjection.ZeroRawBoxAtomicMop

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseVars : List QntVar :=
  [ { name := "cfgHandle", ty := .int, init := .int 0 },
    { name := "cfgInvalidRejected", ty := .bool, init := .bool true },
    { name := "cfgScopedRestored", ty := .bool, init := .bool true },
    { name := "tunerCurRegime", ty := .int, init := .int 0 },
    { name := "tunerLastPatch", ty := .int, init := .int 0 },
    { name := "tunerLastSwapMs", ty := .int, init := .int 0 },
    { name := "tunerStepClock", ty := .int, init := .int 1 },
    { name := "cadenceInstalled", ty := .bool, init := .bool true },
    { name := "cadenceUnregCount", ty := .int, init := .int 0 },
    { name := "cadenceStopCount", ty := .int, init := .int 0 },
    { name := "fifoFront", ty := .list .int, init := .emptyList },
    { name := "fifoBack", ty := .list .int, init := .emptyList },
    { name := "fifoModel", ty := .list .int, init := .emptyList },
    { name := "fifoNextId", ty := .int, init := .int 1 },
    { name := "rawBoxCounts", ty := .list .int,
      init := .listLit [.int 0, .int 0, .int 0, .int 0, .int 0, .int 0, .int 0, .int 0] } ]

def basePureDefs : List QntPureDef :=
  [ { name := "revList",
      params := [("xs", .list .int)],
      retTy := .list .int,
      body := QntExpr.foldl2 (v "xs") .emptyList "acc" "x"
        (QntExpr.concat (.listLit [v "x"]) (v "acc")) },
    { name := "fifoLogical",
      params := [("f", .list .int), ("b", .list .int)],
      retTy := .list .int,
      body := QntExpr.concat (v "f") (.call "revList" [v "b"]) },
    { name := "sumCounts",
      params := [("xs", .list .int)],
      retTy := .int,
      body := QntExpr.foldl2 (v "xs") (.int 0) "acc" "x" (QntExpr.add (v "acc") (v "x")) } ]

def actInstallValidCfg : QntAction where
  name := "installValidCfg"
  params := [{ name := "h", ty := .int, domain := .setLit [.int 1, .int 2, .int 3] }]
  guards := [QntExpr.ge (v "h") (.int 1), QntExpr.le (v "h") (.int 3)]
  updates := [("cfgHandle", v "h")]

def actRejectMalformedCfg : QntAction where
  name := "rejectMalformedCfg"
  updates := [("cfgInvalidRejected", QntExpr.ge (v "cfgHandle") (.int 0))]

def actScopedCfgOverride : QntAction where
  name := "scopedCfgOverride"
  params :=
    [ { name := "h", ty := .int, domain := .setLit [.int 1, .int 2, .int 3] },
      { name := "threw", ty := .bool, domain := .setLit [.bool false, .bool true] } ]
  guards := [QntExpr.ge (v "h") (.int 1), QntExpr.le (v "h") (.int 3)]
  updates := [("cfgScopedRestored", QntExpr.or (v "threw") (QntExpr.not (v "threw")))]

def actTunerAtomicHotswap : QntAction where
  name := "tunerAtomicHotswap"
  params := [{ name := "target", ty := .int, domain := .setLit [.int 0, .int 1, .int 2, .int 3, .int 4] }]
  guards := [QntExpr.ge (v "target") (.int 0), QntExpr.le (v "target") (.int 4)]
  updates :=
    [ ("tunerCurRegime", v "target"),
      ("tunerLastPatch", v "target"),
      ("tunerLastSwapMs", v "tunerStepClock"),
      ("tunerStepClock", QntExpr.add (v "tunerStepClock") (.int 1)) ]

def actCadenceAtomicShutdown : QntAction where
  name := "cadenceAtomicShutdown"
  updates :=
    [ ("cadenceInstalled", .bool false),
      ("cadenceUnregCount",
        QntExpr.ite (v "cadenceInstalled") (QntExpr.add (v "cadenceUnregCount") (.int 1)) (v "cadenceUnregCount")),
      ("cadenceStopCount",
        QntExpr.ite (v "cadenceInstalled") (QntExpr.add (v "cadenceStopCount") (.int 1)) (v "cadenceStopCount")) ]

def actFifoPushBounded : QntAction where
  name := "fifoPushBounded"
  lets :=
    [ ("id", v "fifoNextId"),
      ("curLen", QntExpr.length (v "fifoModel")),
      ("revBack", .call "revList" [v "fifoBack"]),
      ("poppedFront",
        QntExpr.ite (QntExpr.gt (QntExpr.length (v "fifoFront")) (.int 0))
          (QntExpr.slice (v "fifoFront") (.int 1) (QntExpr.length (v "fifoFront")))
          (QntExpr.ite (QntExpr.gt (QntExpr.length (v "revBack")) (.int 0))
            (QntExpr.slice (v "revBack") (.int 1) (QntExpr.length (v "revBack")))
            .emptyList)),
      ("poppedBack",
        QntExpr.ite (QntExpr.gt (QntExpr.length (v "fifoFront")) (.int 0)) (v "fifoBack") .emptyList) ]
  updates :=
    [ ("fifoFront",
        QntExpr.ite (QntExpr.lt (v "curLen") (.int 3)) (v "fifoFront") (v "poppedFront")),
      ("fifoBack",
        QntExpr.ite (QntExpr.lt (v "curLen") (.int 3))
          (QntExpr.concat (.listLit [v "id"]) (v "fifoBack"))
          (QntExpr.concat (.listLit [v "id"]) (v "poppedBack"))),
      ("fifoModel",
        QntExpr.ite (QntExpr.lt (v "curLen") (.int 3))
          (QntExpr.concat (v "fifoModel") (.listLit [v "id"]))
          (QntExpr.concat (QntExpr.slice (v "fifoModel") (.int 1) (v "curLen")) (.listLit [v "id"]))),
      ("fifoNextId", QntExpr.add (v "id") (.int 1)) ]

def baseInvariants : List QntInv :=
  [ { name := "invCfgValid",
      expr := .conj
        [ QntExpr.ge (v "cfgHandle") (.int 0),
          v "cfgInvalidRejected",
          v "cfgScopedRestored" ] },
    { name := "invTunerTearFree",
      expr := QntExpr.eq (v "tunerLastPatch") (v "tunerCurRegime") },
    { name := "invCadenceExactlyOnce",
      expr := .conj
        [ QntExpr.le (v "cadenceUnregCount") (.int 1),
          QntExpr.le (v "cadenceStopCount") (.int 1),
          QntExpr.implies (QntExpr.not (v "cadenceInstalled"))
            (QntExpr.and (QntExpr.eq (v "cadenceUnregCount") (.int 1))
              (QntExpr.eq (v "cadenceStopCount") (.int 1))) ] },
    { name := "invFifoExact",
      expr := QntExpr.and
        (QntExpr.le (QntExpr.length (v "fifoModel")) (.int 3))
        (QntExpr.eq (.call "fifoLogical" [v "fifoFront", v "fifoBack"]) (v "fifoModel")) },
    { name := "invZeroRawBoxes",
      expr := QntExpr.eq (.call "sumCounts" [v "rawBoxCounts"]) (.int 0) } ]

def positiveRuns : List QntRun :=
  [ { name := "positiveLifecycleTest",
      steps :=
        [ .call "installValidCfg" [.int 2],
          .call "scopedCfgOverride" [.int 3, .bool true],
          .call "tunerAtomicHotswap" [.int 3],
          .call "cadenceAtomicShutdown" [],
          .call "cadenceAtomicShutdown" [],
          .call "fifoPushBounded" [],
          .call "fifoPushBounded" [],
          .call "fifoPushBounded" [],
          .call "fifoPushBounded" [],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "cfgHandle") (.int 2),
              QntExpr.eq (v "cadenceStopCount") (.int 1),
              QntExpr.eq (v "fifoModel") (.listLit [.int 2, .int 3, .int 4]) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addVars baseVars,
      QntSpec.addPureDefs basePureDefs,
      QntSpec.addActions
        [ actInstallValidCfg, actRejectMalformedCfg, actScopedCfgOverride,
          actTunerAtomicHotswap, actCadenceAtomicShutdown, actFifoPushBounded ],
      QntSpec.addInvariants baseInvariants,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "zero_raw_box_positive")

/-! ## 6 Oracle-Preserving Red-Team Delta Mutants -/

def mutantMalformedCfg : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_dynamic_config_accepts_malformed_scalar"
    [ QntSpec.overrideAction "installValidCfg" fun a =>
        { a with
          params := [{ name := "h", ty := .int, domain := .setLit [.int (-1), .int 1] }],
          guards := [] } ]

def mutantScopedOverrideLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_dynamic_config_scoped_override_leaks_on_exception"
    [ QntSpec.replaceActionUpdate "scopedCfgOverride" "cfgScopedRestored" (QntExpr.not (v "threw")) ]

def mutantTunerTornRead : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_tuner_non_atomic_torn_regime_and_patch_read"
    [ QntSpec.dropActionUpdate "tunerAtomicHotswap" "tunerLastPatch" ]

def mutantCadenceDoubleStop : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_cadence_teardown_double_invokes_stop_hook"
    [ QntSpec.replaceActionUpdate "cadenceAtomicShutdown" "cadenceStopCount"
        (QntExpr.add (v "cadenceStopCount") (.int 1)) ]

def mutantFifoDropsNewest : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_fifo_eviction_drops_newest_instead_of_oldest"
    [ QntSpec.replaceActionUpdate "fifoPushBounded" "fifoBack"
        (QntExpr.ite (QntExpr.lt (v "curLen") (.int 3))
          (QntExpr.concat (.listLit [v "id"]) (v "fifoBack"))
          (v "fifoBack")) ]

def mutantRawBoxServerLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_raw_box_global_gate_ignores_server_module"
    [ QntSpec.injectAction
        { name := "bugInstallServerRawBox",
          updates := [("rawBoxCounts", .listLit [.int 0, .int 0, .int 0, .int 0, .int 0, .int 0, .int 0, .int 1])] } ]

theorem mutantMalformedCfg_preserves_oracle :
    mutantMalformedCfg.vars = positiveSpec.vars ∧ mutantMalformedCfg.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantScopedOverrideLeak_preserves_oracle :
    mutantScopedOverrideLeak.vars = positiveSpec.vars ∧ mutantScopedOverrideLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantTunerTornRead_preserves_oracle :
    mutantTunerTornRead.vars = positiveSpec.vars ∧ mutantTunerTornRead.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.dropActionUpdate_oraclePreserving _ _

theorem mutantCadenceDoubleStop_preserves_oracle :
    mutantCadenceDoubleStop.vars = positiveSpec.vars ∧ mutantCadenceDoubleStop.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantFifoDropsNewest_preserves_oracle :
    mutantFifoDropsNewest.vars = positiveSpec.vars ∧ mutantFifoDropsNewest.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantRawBoxServerLeak_preserves_oracle :
    mutantRawBoxServerLeak.vars = positiveSpec.vars ∧ mutantRawBoxServerLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/zero_raw_box_and_atomic_mop_negative_mutants.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ZeroRawBoxAtomicMopSpec.lean`.\n" ++
    "// Positive state machine + 6 oracle-preserving red-team delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantMalformedCfg,
      mutantScopedOverrideLeak,
      mutantTunerTornRead,
      mutantCadenceDoubleStop,
      mutantFifoDropsNewest,
      mutantRawBoxServerLeak ]
  deltaBase := some "zero_raw_box_base"

end Kontinuum.QuintProjection.ZeroRawBoxAtomicMop
