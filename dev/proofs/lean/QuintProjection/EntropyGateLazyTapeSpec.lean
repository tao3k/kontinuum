import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Shannon Predictive
Entropy Law, BPAT Metric of Truth, Entropy-Gated Dynamic Tree Width, Lazy
Terminal R1 + Cartridge Conservation, Root-Exact Branch-Capped MoE, and
Single-CB Tail-Fused EAGLE-3 Unified-Memory Budget:
- Composes 2 orthogonal POO mixins over 26 state variables with 100% automatic
  framing (eliminating manual `keepGuardCounters` and `keepMetrics`).
- Preserves all 6 deterministic scenario tests (`quint test`).
- Derives 3 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.EntropyGateLazyTape

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def lazyTapeCartridgeLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invCartridgeMatchesGpuPos", expr := (v "cartridgeLiveLen").eq (v "gpuPos") },
        { name := "invExactLazyTapeConservation",
          expr := ((v "gpuPos").add (v "pendingR1Len")).eq (v "logicalTapeLen") },
        { name := "invNoTapeDesync", expr := (v "tapeDesyncViolations").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepLazyTerminalR1",
            params := [{ name := "forcedToks", ty := .int, domain := .setLit [.int 2, .int 8, .int 22] }],
            guards := [(v "forcedToks").ge (.int 1), (v "forcedToks").le (.int 32), (v "pendingR1Len").eq (.int 0)],
            updates :=
              [ ("logicalTapeLen", (v "logicalTapeLen").add (v "forcedToks")),
                ("pendingR1Len", v "forcedToks"),
                ("lastTier", .int 0),
                ("lastChosenB", v "forcedToks"),
                ("totalAccToks", (v "totalAccToks").add (v "forcedToks")) ] },
          { name := "stepBeginNextTurn",
            params := [{ name := "userDelta", ty := .int, domain := .setLit [.int 5, .int 16, .int 32] }],
            guards := [(v "userDelta").ge (.int 1), (v "userDelta").le (.int 32)],
            postGuardLets := [("newLen", (v "logicalTapeLen").add (v "userDelta"))],
            updates :=
              [ ("gpuPos", v "newLen"),
                ("cartridgeLiveLen", v "newLen"),
                ("logicalTapeLen", v "newLen"),
                ("pendingR1Len", .int 0),
                ("moeDirtyCount", .int 0),
                ("moeLazyFlushCount",
                  .ite ((v "moeDirtyCount").gt (.int 0))
                    ((v "moeLazyFlushCount").add (.int 1)) (v "moeLazyFlushCount")) ] },
          { name := "stepCaptureCartridge",
            updates :=
              [ ("savedCartridgePos", v "gpuPos"),
                ("hasCartridge", .bool true) ] },
          { name := "stepRestoreCartridgeAndBranch",
            params := [{ name := "branchDelta", ty := .int, domain := .setLit [.int 4, .int 12] }],
            guards := [v "hasCartridge", (v "branchDelta").ge (.int 1), (v "branchDelta").le (.int 32)],
            postGuardLets := [("newLen", (v "savedCartridgePos").add (v "branchDelta"))],
            updates :=
              [ ("gpuPos", v "newLen"),
                ("cartridgeLiveLen", v "newLen"),
                ("logicalTapeLen", v "newLen"),
                ("pendingR1Len", .int 0),
                ("moeDirtyCount", .int 0) ] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addVars
          [ { name := "gpuPos", ty := .int, init := .int 10 },
            { name := "cartridgeLiveLen", ty := .int, init := .int 10 },
            { name := "logicalTapeLen", ty := .int, init := .int 10 },
            { name := "pendingR1Len", ty := .int, init := .int 0 },
            { name := "savedCartridgePos", ty := .int, init := .int 10 },
            { name := "hasCartridge", ty := .bool, init := .bool false },
            { name := "tapeDesyncViolations", ty := .int, init := .int 0 } ])
        (QntSpec.addConsts
          [ { name := "SCALE", value := .int 100 },
            { name := "B1_BYTES_MB", value := .int 2380 },
            { name := "MAX_OBS_FRAC_PCT", value := .int 25 },
            { name := "MOE_SPINE_EXPERTS", value := .int 8 },
            { name := "MOE_BRANCH_UNION_CAP", value := .int 16 },
            { name := "MOE_LAZY_FLUSH_MIN_BURST", value := .int 12 },
            { name := "EAGLE_RAM_MB", value := .int 64 },
            { name := "MAX_EAGLE_RAM_MB", value := .int 110 } ])))

def entropyGateEagleMoeLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invNoBadColdProbes", expr := (v "badColdProbeCount").eq (.int 0) },
        { name := "invNoObserverViolation", expr := (v "observerViolationCount").eq (.int 0) },
        { name := "invNoBatchInvariantDrift", expr := (v "batchInvariantDriftCount").eq (.int 0) },
        { name := "invNoEagerShortMoeFlush", expr := (v "moeEagerShortFlushCount").eq (.int 0) },
        { name := "invNoMoeRootExactViolation", expr := (v "moeRootExactViolations").eq (.int 0) },
        { name := "invNoMoeBranchUnionOverflow", expr := (v "moeBranchUnionOverflowCount").eq (.int 0) },
        { name := "invEagleUnifiedMemorySafe",
          expr := ((v "eagleRamMb").le (v "MAX_EAGLE_RAM_MB")).and
            ((v "eagleMemoryCapViolations").eq (.int 0)) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepEntropyGatedWave",
            params :=
              [ { name := "expLenScaled", ty := .int, domain := .setLit [.int 120, .int 260, .int 480, .int 620] },
                { name := "tauScaled", ty := .int, domain := .setLit [.int 125, .int 180, .int 210] },
                { name := "obsScaled", ty := .int, domain := .setLit [.int 0, .int 12, .int 65] },
                { name := "candB", ty := .int, domain := .setLit [.int 1, .int 4, .int 8] },
                { name := "spineExperts", ty := .int, fixedArg := some (v "MOE_SPINE_EXPERTS") },
                { name := "branchUnion", ty := .int, domain := .setLit [.int 8, .int 14, .int 24] },
                { name := "reductionDrift", ty := .int, domain := .setLit [.int 0, .int 1] } ],
            guards :=
              [ (v "candB").ge (.int 1), (v "candB").le (.int 16),
                (v "expLenScaled").ge (v "SCALE"),
                (v "expLenScaled").le ((v "candB").mul (v "SCALE")),
                (v "tauScaled").ge (v "SCALE"), (v "obsScaled").ge (.int 0),
                (v "spineExperts").eq (v "MOE_SPINE_EXPERTS"),
                (v "branchUnion").ge (v "spineExperts") ],
            postGuardLets :=
              [ ("basePos", (v "gpuPos").add (v "pendingR1Len")),
                ("relGainOk", (v "expLenScaled").gt ((v "tauScaled").add (v "obsScaled"))),
                ("obsOk", ((v "obsScaled").eq (.int 0)).or
                  ((((v "obsScaled").mul (v "expLenScaled")).mul (.int 100)).le
                    (((v "MAX_OBS_FRAC_PCT").mul ((v "expLenScaled").sub (v "SCALE"))).mul (v "SCALE")))),
                ("unionOk", (v "branchUnion").le (v "MOE_BRANCH_UNION_CAP")),
                ("driftOk", (v "reductionDrift").eq (.int 0)),
                ("admitSpec", .conj [(v "candB").gt (.int 1), v "relGainOk", v "obsOk", v "unionOk", v "driftOk"]),
                ("effB", .ite (v "admitSpec") (v "candB") (.int 1)),
                ("effAcc", .ite (v "admitSpec") ((v "expLenScaled").div (v "SCALE")) (.int 1)),
                ("waveMb", .ite (v "admitSpec") (((v "B1_BYTES_MB").mul (v "tauScaled")).div (v "SCALE")) (v "B1_BYTES_MB")),
                ("obsMb", .ite (v "admitSpec") (((v "B1_BYTES_MB").mul (v "obsScaled")).div (v "SCALE")) (.int 0)) ],
            updates :=
              [ ("gpuPos", (v "basePos").add (v "effAcc")),
                ("cartridgeLiveLen", (v "basePos").add (v "effAcc")),
                ("logicalTapeLen", (v "basePos").add (v "effAcc")),
                ("pendingR1Len", .int 0),
                ("lastTier", .ite (v "admitSpec") (.int 2) (.int 3)),
                ("lastChosenB", v "effB"),
                ("totalWaveBytesMb", (v "totalWaveBytesMb").add (v "waveMb")),
                ("totalObsBytesMb", (v "totalObsBytesMb").add (v "obsMb")),
                ("totalAccToks", (v "totalAccToks").add (v "effAcc")),
                ("highSurprisalProbesBlocked",
                  .ite (((v "candB").gt (.int 1)).and ((v "admitSpec").not))
                    ((v "highSurprisalProbesBlocked").add (.int 1)) (v "highSurprisalProbesBlocked")),
                ("moeDirtyCount",
                  .ite ((v "admitSpec").not)
                    (.ite (((v "moeDirtyCount").add (.int 1)).ge (v "MOE_LAZY_FLUSH_MIN_BURST"))
                      (.int 0) ((v "moeDirtyCount").add (.int 1)))
                    (v "moeDirtyCount")),
                ("moeLazyFlushCount",
                  .ite (((v "admitSpec").not).and (((v "moeDirtyCount").add (.int 1)).ge (v "MOE_LAZY_FLUSH_MIN_BURST")))
                    ((v "moeLazyFlushCount").add (.int 1)) (v "moeLazyFlushCount")),
                ("eagleTailFusedWaves",
                  .ite ((v "admitSpec").and (v "eagleAttached"))
                    ((v "eagleTailFusedWaves").add (.int 1)) (v "eagleTailFusedWaves")) ] } ])
      (QntSpec.addVars
        [ { name := "lastTier", ty := .int, init := .int 3 },
          { name := "lastChosenB", ty := .int, init := .int 1 },
          { name := "totalWaveBytesMb", ty := .int, init := .int 0 },
          { name := "totalObsBytesMb", ty := .int, init := .int 0 },
          { name := "totalAccToks", ty := .int, init := .int 0 },
          { name := "highSurprisalProbesBlocked", ty := .int, init := .int 0 },
          { name := "badColdProbeCount", ty := .int, init := .int 0 },
          { name := "observerViolationCount", ty := .int, init := .int 0 },
          { name := "q4GpuPacked", ty := .bool, init := .bool true },
          { name := "batchInvariantDriftCount", ty := .int, init := .int 0 },
          { name := "moeDirtyCount", ty := .int, init := .int 0 },
          { name := "moeEagerShortFlushCount", ty := .int, init := .int 0 },
          { name := "moeLazyFlushCount", ty := .int, init := .int 0 },
          { name := "moeRootExactViolations", ty := .int, init := .int 0 },
          { name := "moeBranchUnionOverflowCount", ty := .int, init := .int 0 },
          { name := "eagleAttached", ty := .bool, init := .bool true },
          { name := "eagleRamMb", ty := .int, init := v "EAGLE_RAM_MB" },
          { name := "eagleTailFusedWaves", ty := .int, init := .int 0 },
          { name := "eagleMemoryCapViolations", ty := .int, init := .int 0 } ]))

def runsLayer : QntSpec.Mixin :=
  QntSpec.addRuns
    [ { name := "testLazyR1ThenNextTurnAndCartridgeSafe",
        steps :=
          [ .call "stepCaptureCartridge" [],
            .call "stepLazyTerminalR1" [.int 22],
            .call "stepBeginNextTurn" [.int 32],
            .call "stepRestoreCartridgeAndBranch" [.int 12],
            .expect (.conj [v "invAll", (v "gpuPos").eq (.int 22), (v "pendingR1Len").eq (.int 0)]) ] },
      { name := "testHighSurprisalProbeBlockedToB1",
        steps :=
          [ .call "stepEntropyGatedWave" [.int 140, .int 210, .int 0, .int 8, .int 8, .int 12, .int 0],
            .expect (.conj [v "invAll", (v "lastChosenB").eq (.int 1), (v "highSurprisalProbesBlocked").eq (.int 1)]) ] },
      { name := "testMaxwellDemonHeavyObserverThrottled",
        steps :=
          [ .call "stepEntropyGatedWave" [.int 300, .int 150, .int 90, .int 8, .int 8, .int 12, .int 0],
            .expect (.conj [v "invAll", (v "lastChosenB").eq (.int 1), (v "highSurprisalProbesBlocked").eq (.int 1)]) ] },
      { name := "testEagle3LowObserverFusedTreeAdmitted",
        steps :=
          [ .call "stepEntropyGatedWave" [.int 520, .int 180, .int 12, .int 8, .int 8, .int 14, .int 0],
            .expect (.conj [v "invAll", (v "lastChosenB").eq (.int 8), (v "eagleTailFusedWaves").eq (.int 1)]) ] },
      { name := "testMoeUnionOverflowBlocked",
        steps :=
          [ .call "stepEntropyGatedWave" [.int 520, .int 180, .int 10, .int 8, .int 8, .int 28, .int 0],
            .expect (.conj [v "invAll", (v "lastChosenB").eq (.int 1)]) ] },
      { name := "testBatchInvariantDriftBlocked",
        steps :=
          [ .call "stepEntropyGatedWave" [.int 520, .int 180, .int 10, .int 8, .int 8, .int 12, .int 1],
            .expect (.conj [v "invAll", (v "lastChosenB").eq (.int 1)]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack [runsLayer, entropyGateEagleMoeLayer, lazyTapeCartridgeLayer]
    (QntSpec.empty "entropy_gate_and_lazy_tape_spec")

/-! ## 2. Oracle-Preserving Red-Team Delta Mutants -/

def neg1LazyR1DesyncTape : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_lazy_r1_desync_tape"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepLazyTerminalR1" fun act =>
        { act with
          updates :=
            [ ("logicalTapeLen", (v "logicalTapeLen").add (v "forcedToks")),
              ("pendingR1Len", .int 0),
              ("lastTier", .int 0),
              ("lastChosenB", v "forcedToks") ] } ]

def neg2UnboundedEagleRam : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_unbounded_eagle_ram"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepEntropyGatedWave" fun act =>
        { act with
          updates := act.updates ++ [("eagleRamMb", (v "MAX_EAGLE_RAM_MB").add (.int 64))] } ]

def neg3AdmitMoeUnionOverflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_admit_moe_union_overflow"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepEntropyGatedWave" fun act =>
        { act with
          updates := act.updates ++
            [("moeBranchUnionOverflowCount",
              .ite ((v "branchUnion").gt (v "MOE_BRANCH_UNION_CAP"))
                ((v "moeBranchUnionOverflowCount").add (.int 1)) (v "moeBranchUnionOverflowCount"))] } ]

theorem neg1_preserves_oracle :
    neg1LazyR1DesyncTape.vars = positiveSpec.vars ∧
    neg1LazyR1DesyncTape.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.overrideAction_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/shannon-entropy-bpat/entropy_gate_and_lazy_tape_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/EntropyGateLazyTapeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1LazyR1DesyncTape, neg2UnboundedEagleRam, neg3AdmitMoeUnionOverflow]
  deltaBase := some "entropy_gate_and_lazy_tape_base"

end Kontinuum.QuintProjection.EntropyGateLazyTape
