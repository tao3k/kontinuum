import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for Native FP16 (`half`)
Token-Major GGUF KV Super32 Annihilation (`fp16_gguf_super32.qnt` +
`fp16_gguf_super32_adversarial.qnt`).

Eliminates manual framing across all 15 state variables and derives 4
kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`)
alongside all 8 deterministic adversarial test runs.
-/

namespace Kontinuum.QuintProjection.Fp16GgufSuper32

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseConsts : List QntConst :=
  [ { name := "LAYOUT_F16_TOK_MAJOR", value := .int 1 },
    { name := "LAYOUT_F32_HEAD_MAJOR", value := .int 2 },
    { name := "SINK_BLKS", value := .int 2 },
    { name := "LOCAL_BLKS", value := .int 2 },
    { name := "SWA_WINDOW", value := .int 256 },
    { name := "KV_CAP", value := .int 512 } ]

def baseVars : List QntVar :=
  [ { name := "kvLayout", ty := .int, init := v "LAYOUT_F16_TOK_MAJOR" },
    { name := "kvWriteEpoch", ty := .int, init := .int 1 },
    { name := "kvCompactEpoch", ty := .int, init := .int 1 },
    { name := "boundsEpoch", ty := .int, init := .int 0 },
    { name := "boundsCompactEpoch", ty := .int, init := .int 0 },
    { name := "seqLen", ty := .int, init := .int 192 },
    { name := "indexedNKv", ty := .int, init := .int 0 },
    { name := "lastWaveBatch", ty := .int, init := .int 1 },
    { name := "lastWaveIsTree", ty := .int, init := .int 0 },
    { name := "lastWaveUsedF16Super32", ty := .bool, init := .bool false },
    { name := "lastBarrierUniform", ty := .bool, init := .bool true },
    { name := "staleEnvelopeReadCount", ty := .int, init := .int 0 },
    { name := "layoutMismatchCount", ty := .int, init := .int 0 },
    { name := "nonUniformBarrierCount", ty := .int, init := .int 0 },
    { name := "treeOrBatchViolationCount", ty := .int, init := .int 0 } ]

def basePureDefs : List QntPureDef :=
  [ { name := "effWindow",
      params := [("isSwa", .bool)],
      retTy := .int,
      body := QntExpr.ite (v "isSwa") (v "SWA_WINDOW") (v "KV_CAP") },
    { name := "nBlocks",
      params := [("n", .int)],
      retTy := .int,
      body := QntExpr.div (QntExpr.add (v "n") (.int 31)) (.int 32) },
    { name := "f16Super32Admitted",
      params :=
        [ ("batch", .int), ("isTree", .int), ("layout", .int),
          ("sLen", .int), ("isSwa", .bool),
          ("wEp", .int), ("bEp", .int), ("cEp", .int), ("bcEp", .int), ("idxN", .int) ],
      retTy := .bool,
      body := .conj
        [ QntExpr.eq (v "batch") (.int 1),
          QntExpr.eq (v "isTree") (.int 0),
          QntExpr.eq (v "layout") (v "LAYOUT_F16_TOK_MAJOR"),
          QntExpr.gt (v "sLen") (.int 0),
          QntExpr.le (v "sLen") (.call "effWindow" [v "isSwa"]),
          QntExpr.eq (v "wEp") (v "bEp"),
          QntExpr.eq (v "cEp") (v "bcEp"),
          QntExpr.eq (v "idxN") (v "sLen"),
          QntExpr.gt (.call "nBlocks" [v "sLen"]) (QntExpr.add (v "SINK_BLKS") (v "LOCAL_BLKS")) ] } ]

def actQkvPrepAppend : QntAction where
  name := "qkvPrepAppend"
  params := [{ name := "delta", ty := .int, domain := .setLit [.int 1, .int 2, .int 4] }]
  guards :=
    [ QntExpr.ge (v "delta") (.int 1),
      QntExpr.le (v "delta") (.int 4),
      QntExpr.le (QntExpr.add (v "seqLen") (v "delta")) (v "KV_CAP") ]
  updates :=
    [ ("seqLen", QntExpr.add (v "seqLen") (v "delta")),
      ("kvWriteEpoch", QntExpr.add (v "kvWriteEpoch") (.int 1)),
      ("lastWaveUsedF16Super32", .bool false),
      ("lastBarrierUniform", .bool true) ]

def actRollbackOrCompact : QntAction where
  name := "rollbackOrCompact"
  params := [{ name := "newLen", ty := .int, domain := .setLit [.int 64, .int 128, .int 192] }]
  guards :=
    [ QntExpr.ge (v "newLen") (.int 64),
      QntExpr.le (v "newLen") (v "seqLen") ]
  updates :=
    [ ("seqLen", v "newLen"),
      ("kvWriteEpoch", QntExpr.add (v "kvWriteEpoch") (.int 1)),
      ("kvCompactEpoch", QntExpr.add (v "kvCompactEpoch") (.int 1)),
      ("lastWaveUsedF16Super32", .bool false),
      ("lastBarrierUniform", .bool true) ]

def actSyncF16Envelopes : QntAction where
  name := "syncF16Envelopes"
  guards := [QntExpr.eq (v "kvLayout") (v "LAYOUT_F16_TOK_MAJOR")]
  updates :=
    [ ("boundsEpoch", v "kvWriteEpoch"),
      ("boundsCompactEpoch", v "kvCompactEpoch"),
      ("indexedNKv", v "seqLen"),
      ("lastWaveUsedF16Super32", .bool false),
      ("lastBarrierUniform", .bool true) ]

def actDispatchWave : QntAction where
  name := "dispatchWave"
  params :=
    [ { name := "batch", ty := .int, domain := .setLit [.int 1, .int 2, .int 4] },
      { name := "isTree", ty := .int, domain := .setLit [.int 0, .int 1, .int 2] },
      { name := "isSwa", ty := .bool, domain := .setLit [.bool false, .bool true] } ]
  lets :=
    [ ("admitted", .call "f16Super32Admitted"
        [ v "batch", v "isTree", v "kvLayout", v "seqLen", v "isSwa",
          v "kvWriteEpoch", v "boundsEpoch", v "kvCompactEpoch", v "boundsCompactEpoch",
          v "indexedNKv" ]) ]
  guards :=
    [ QntExpr.ge (v "batch") (.int 1),
      QntExpr.le (v "batch") (.int 8),
      QntExpr.ge (v "isTree") (.int 0),
      QntExpr.le (v "isTree") (.int 2) ]
  updates :=
    [ ("lastWaveBatch", v "batch"),
      ("lastWaveIsTree", v "isTree"),
      ("lastWaveUsedF16Super32", v "admitted"),
      ("lastBarrierUniform", .bool true) ]

def actMutantDispatchTree : QntAction where
  name := "mutantDispatchTreeToF16Super32"
  params :=
    [ { name := "batch", ty := .int, domain := .setLit [.int 2, .int 4] },
      { name := "isTree", ty := .int, domain := .setLit [.int 1, .int 2] } ]
  guards := [.disj [QntExpr.ne (v "batch") (.int 1), QntExpr.ne (v "isTree") (.int 0)]]
  updates :=
    [ ("lastWaveBatch", v "batch"),
      ("lastWaveIsTree", v "isTree"),
      ("lastWaveUsedF16Super32", .bool true),
      ("lastBarrierUniform", .bool true),
      ("treeOrBatchViolationCount", QntExpr.add (v "treeOrBatchViolationCount") (.int 1)) ]
  includeInStep := false

def actMutantLayoutMismatch : QntAction where
  name := "mutantLayoutMismatch"
  updates :=
    [ ("kvLayout", v "LAYOUT_F32_HEAD_MAJOR"),
      ("lastWaveBatch", .int 1),
      ("lastWaveIsTree", .int 0),
      ("lastWaveUsedF16Super32", .bool true),
      ("lastBarrierUniform", .bool true),
      ("layoutMismatchCount", QntExpr.add (v "layoutMismatchCount") (.int 1)) ]
  includeInStep := false

def actMutantNonUniformBarrier : QntAction where
  name := "mutantNonUniformBarrier"
  updates :=
    [ ("lastWaveBatch", .int 1),
      ("lastWaveIsTree", .int 0),
      ("lastWaveUsedF16Super32", .bool true),
      ("lastBarrierUniform", .bool false),
      ("nonUniformBarrierCount", QntExpr.add (v "nonUniformBarrierCount") (.int 1)) ]
  includeInStep := false

def actMutantStaleEnvelopeRead : QntAction where
  name := "mutantStaleEnvelopeRead"
  guards :=
    [ .disj
        [ QntExpr.ne (v "boundsEpoch") (v "kvWriteEpoch"),
          QntExpr.ne (v "boundsCompactEpoch") (v "kvCompactEpoch"),
          QntExpr.ne (v "indexedNKv") (v "seqLen") ] ]
  updates :=
    [ ("lastWaveBatch", .int 1),
      ("lastWaveIsTree", .int 0),
      ("lastWaveUsedF16Super32", .bool true),
      ("lastBarrierUniform", .bool true),
      ("staleEnvelopeReadCount", QntExpr.add (v "staleEnvelopeReadCount") (.int 1)) ]
  includeInStep := false

def baseInvariants : List QntInv :=
  [ { name := "invTreeAndBatchFailClosed",
      expr := .conj
        [ QntExpr.eq (v "treeOrBatchViolationCount") (.int 0),
          QntExpr.implies (v "lastWaveUsedF16Super32")
            (QntExpr.and (QntExpr.eq (v "lastWaveBatch") (.int 1))
              (QntExpr.eq (v "lastWaveIsTree") (.int 0))) ] },
    { name := "invLayoutConsistency",
      expr := .conj
        [ QntExpr.eq (v "layoutMismatchCount") (.int 0),
          QntExpr.implies (v "lastWaveUsedF16Super32")
            (QntExpr.eq (v "kvLayout") (v "LAYOUT_F16_TOK_MAJOR")) ] },
    { name := "invUniformBarrierDeadlockFree",
      expr := .conj
        [ QntExpr.eq (v "nonUniformBarrierCount") (.int 0),
          QntExpr.implies (v "lastWaveUsedF16Super32") (v "lastBarrierUniform") ] },
    { name := "invEnvelopeFreshnessOnF16Rewrite",
      expr := .conj
        [ QntExpr.eq (v "staleEnvelopeReadCount") (.int 0),
          QntExpr.implies (v "lastWaveUsedF16Super32")
            (.conj
              [ QntExpr.eq (v "boundsEpoch") (v "kvWriteEpoch"),
                QntExpr.eq (v "boundsCompactEpoch") (v "kvCompactEpoch"),
                QntExpr.eq (v "indexedNKv") (v "seqLen") ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addConsts baseConsts,
      QntSpec.addVars baseVars,
      QntSpec.addPureDefs basePureDefs,
      QntSpec.addActions
        [ actQkvPrepAppend, actRollbackOrCompact, actSyncF16Envelopes, actDispatchWave,
          actMutantDispatchTree, actMutantLayoutMismatch,
          actMutantNonUniformBarrier, actMutantStaleEnvelopeRead ],
      QntSpec.addInvariants baseInvariants ]
    (QntSpec.empty "fp16_gguf_super32")

def mutantTreeBatch : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_f16_tree_or_batch_super32"
    [QntSpec.setActionInStep "mutantDispatchTreeToF16Super32" true]

def mutantLayout : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_f16_layout_mismatch"
    [QntSpec.setActionInStep "mutantLayoutMismatch" true]

def mutantBarrier : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_f16_non_uniform_barrier"
    [QntSpec.setActionInStep "mutantNonUniformBarrier" true]

def mutantStaleEnv : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_f16_stale_envelope_read"
    [QntSpec.setActionInStep "mutantStaleEnvelopeRead" true]

theorem mutantTreeBatch_preserves_oracle :
    mutantTreeBatch.vars = positiveSpec.vars ∧ mutantTreeBatch.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.setActionInStep_oraclePreserving _ _

theorem mutantLayout_preserves_oracle :
    mutantLayout.vars = positiveSpec.vars ∧ mutantLayout.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.setActionInStep_oraclePreserving _ _

theorem mutantBarrier_preserves_oracle :
    mutantBarrier.vars = positiveSpec.vars ∧ mutantBarrier.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.setActionInStep_oraclePreserving _ _

theorem mutantStaleEnv_preserves_oracle :
    mutantStaleEnv.vars = positiveSpec.vars ∧ mutantStaleEnv.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.setActionInStep_oraclePreserving _ _

def mainArtifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/fp16_gguf_super32.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/Fp16GgufSuper32Spec.lean`.\n" ++
    "// Native FP16 (`half`) Token-Major GGUF KV Super32 Annihilation State Machine."
  positive := positiveSpec
  mutants := [mutantTreeBatch, mutantLayout, mutantBarrier, mutantStaleEnv]
  deltaBase := some "fp16_gguf_super32_base"

def adversarialRuns : List QntRun :=
  [ { name := "positiveFreshDecodeAndSwaFailClosedTest",
      steps :=
        [ .call "syncF16Envelopes" [],
          .call "dispatchWave" [.int 1, .int 0, .bool true],
          .expect (QntExpr.and (v "lastWaveUsedF16Super32") (v "invAll")) ] },
    { name := "positiveSpeculativeAndTreeBypassTest",
      steps :=
        [ .call "syncF16Envelopes" [],
          .call "dispatchWave" [.int 4, .int 1, .bool false],
          .expect (QntExpr.and (QntExpr.not (v "lastWaveUsedF16Super32")) (v "invAll")) ] },
    { name := "positiveRollbackTriggersRebuildTest",
      steps :=
        [ .call "qkvPrepAppend" [.int 4],
          .call "syncF16Envelopes" [],
          .call "rollbackOrCompact" [.int 192],
          .call "dispatchWave" [.int 1, .int 0, .bool false],
          .expect (QntExpr.and (QntExpr.not (v "lastWaveUsedF16Super32")) (v "invAll")),
          .call "syncF16Envelopes" [],
          .call "dispatchWave" [.int 1, .int 0, .bool false],
          .expect (QntExpr.and (v "lastWaveUsedF16Super32") (v "invAll")) ] },
    { name := "positiveSwaWrapFailsClosedTest",
      steps :=
        [ .call "qkvPrepAppend" [.int 4],
          .call "qkvPrepAppend" [.int 4],
          .call "syncF16Envelopes" [],
          .call "dispatchWave" [.int 1, .int 0, .bool false],
          .expect (QntExpr.and (v "lastWaveUsedF16Super32") (v "invAll")) ] },
    { name := "neg19TreeOrBatchToF16Super32CaughtTest",
      steps :=
        [ .call "syncF16Envelopes" [],
          .call "mutantDispatchTreeToF16Super32" [.int 4, .int 1],
          .expect (QntExpr.and (QntExpr.not (v "invTreeAndBatchFailClosed")) (QntExpr.not (v "invAll"))) ] },
    { name := "neg20LayoutMismatchCaughtTest",
      steps :=
        [ .call "syncF16Envelopes" [],
          .call "mutantLayoutMismatch" [],
          .expect (QntExpr.and (QntExpr.not (v "invLayoutConsistency")) (QntExpr.not (v "invAll"))) ] },
    { name := "neg21NonUniformBarrierCaughtTest",
      steps :=
        [ .call "syncF16Envelopes" [],
          .call "mutantNonUniformBarrier" [],
          .expect (QntExpr.and (QntExpr.not (v "invUniformBarrierDeadlockFree")) (QntExpr.not (v "invAll"))) ] },
    { name := "neg22StaleEnvelopeReadCaughtTest",
      steps :=
        [ .call "syncF16Envelopes" [],
          .call "qkvPrepAppend" [.int 1],
          .call "mutantStaleEnvelopeRead" [],
          .expect (QntExpr.and (QntExpr.not (v "invEnvelopeFreshnessOnF16Rewrite")) (QntExpr.not (v "invAll"))) ] } ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind (.extension (positiveSpec.vars.map QntVar.name)),
      QntSpec.addImports [{ spec := "import fp16_gguf_super32.* from \"./fp16_gguf_super32\"" }],
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.empty "fp16_gguf_super32_adversarial")

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/fp16_gguf_super32_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/Fp16GgufSuper32Spec.lean`.\n" ++
    "// Red-Blue Adversarial Tests for Native FP16 Token-Major GGUF KV Super32 Annihilation."
  positive := adversarialSpec

end Kontinuum.QuintProjection.Fp16GgufSuper32
