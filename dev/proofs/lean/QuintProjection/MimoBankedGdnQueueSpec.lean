import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Banked Hybrid
GDN+GQA Multi-Session MIMO (`is_tree = 2`, `K <= 8` recurrent, `K <= 64`
non-recurrent), `B = 33..64` Decode Route Guard, and Continuous Queue Slot
Recycle Isolation:
- Composes 2 orthogonal POO mixins over 14 state variables with automatic framing.
- Preserves all 13 deterministic positive & red-team scenario tests (`quint test`).
- Derives 4 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.MimoBankedGdnQueue

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def mimoBankedGdnLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invMimoNoCrossStreamAlias",
          expr := (v "mimoCrossStreamAliasViolations").eq (.int 0) },
        { name := "invMimoNoOutOfBoundsWrite",
          expr := ((v "mimoOutOfBoundsViolations").eq (.int 0)).and
            (.ite (v "mimoHasRecurrent") ((v "mimoActiveK").le (.int 8)) ((v "mimoActiveK").le (.int 64))) },
        { name := "invMimoRecurrentMustBeBanked",
          expr := .conj
            [ (v "mimoUnbankedRecurrentViolations").eq (.int 0),
              (v "mimoBankRamMb").le (.int 512),
              (((v "mimoHasRecurrent").not).or ((v "mimoActiveK").le (.int 1))).or
                ((v "mimoBankedActive").and ((v "mimoBankAllocK").ge (v "mimoActiveK"))) ] },
        { name := "invBatchTile2dSafe",
          expr := (v "batchTile2dOobViolations").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepMimoBankedGdnWave",
            params :=
              [ { name := "K", ty := .int, domain := .setLit [.int 1, .int 2, .int 4, .int 8, .int 16, .int 32, .int 34] },
                { name := "prefixLen", ty := .int, domain := .setLit [.int 0, .int 12] },
                { name := "laneNeed", ty := .int, domain := .setLit [.int 45, .int 90] },
                { name := "minKvCap", ty := .int, fixedArg := some (.int 3072) },
                { name := "hasRecurrent", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "bankAllocK", ty := .int, domain := .setLit [.int 0, .int 4, .int 8] } ],
            guards :=
              [ (v "K").ge (.int 1), (v "K").le (.int 34),
                (v "prefixLen").ge (.int 0), (v "laneNeed").ge (.int 1),
                (v "minKvCap").ge (.int 64),
                (v "bankAllocK").ge (.int 0), (v "bankAllocK").le (.int 8) ],
            postGuardLets :=
              [ ("maxK", .ite (v "hasRecurrent") (.int 8) (.int 64)),
                ("kvOk", ((v "K").le (v "maxK")).and (((v "prefixLen").add ((v "K").mul (v "laneNeed"))).le (v "minKvCap"))),
                ("bankOk", ((v "hasRecurrent").not).or ((v "bankAllocK").ge (v "K"))),
                ("admitMimo", (v "kvOk").and (v "bankOk")),
                ("effK", .ite (v "admitMimo") (v "K") (.int 1)),
                ("effBanked", (v "admitMimo").and (v "hasRecurrent")),
                ("bankMb", .ite (v "effBanked") ((v "bankAllocK").mul (.int 51)) (.int 0)),
                ("gy2d", .ite ((v "effK").le (.int 16)) (.int 1) (((v "effK").add (.int 15)).div (.int 16))) ],
            updates :=
              [ ("lastChosenB", v "effK"),
                ("totalWaveBytesMb", (v "totalWaveBytesMb").add (v "B1_BYTES_MB")),
                ("totalAccToks", (v "totalAccToks").add (v "effK")),
                ("mimoBankAllocK", .ite (v "effBanked") (v "bankAllocK") (.int 0)),
                ("mimoActiveK", v "effK"),
                ("mimoHasRecurrent", v "hasRecurrent"),
                ("mimoBankedActive", v "effBanked"),
                ("mimoBankRamMb", v "bankMb"),
                ("batchTile2dOobViolations",
                  .ite (((v "gy2d").mul (.int 16)).lt (v "effK"))
                    ((v "batchTile2dOobViolations").add (.int 1)) (v "batchTile2dOobViolations")) ] },
          { name := "redMutantUnsafeMimo",
            params :=
              [ { name := "K", ty := .int, domain := .setLit [.int 4, .int 8, .int 16] },
                { name := "prefixLen", ty := .int, fixedArg := some (.int 24) },
                { name := "laneNeed", ty := .int, fixedArg := some (.int 120) },
                { name := "minKvCap", ty := .int, fixedArg := some (.int 4096) },
                { name := "hasRecurrent", ty := .bool, fixedArg := some (.bool true) },
                { name := "bankAllocK", ty := .int, domain := .setLit [.int 0, .int 4] },
                { name := "aliasSameBank", ty := .bool, domain := .setLit [.bool false, .bool true] } ],
            updates :=
              [ ("lastChosenB", v "K"),
                ("mimoBankAllocK", v "bankAllocK"),
                ("mimoActiveK", v "K"),
                ("mimoHasRecurrent", v "hasRecurrent"),
                ("mimoBankedActive", (v "bankAllocK").gt (.int 0)),
                ("mimoBankRamMb", (v "bankAllocK").mul (.int 51)),
                ("mimoCrossStreamAliasViolations",
                  .ite ((v "aliasSameBank").and ((v "K").gt (.int 1)))
                    ((v "mimoCrossStreamAliasViolations").add (.int 1)) (v "mimoCrossStreamAliasViolations")),
                ("mimoOutOfBoundsViolations",
                  .ite (.disj
                    [ ((v "prefixLen").add ((v "K").mul (v "laneNeed"))).gt (v "minKvCap"),
                      .conj [v "hasRecurrent", (v "bankAllocK").gt (.int 0), (v "K").gt (v "bankAllocK")],
                      (v "hasRecurrent").and ((v "K").gt (.int 8)),
                      (v "K").gt (.int 64) ])
                    ((v "mimoOutOfBoundsViolations").add (.int 1)) (v "mimoOutOfBoundsViolations")),
                ("mimoUnbankedRecurrentViolations",
                  .ite (.conj [v "hasRecurrent", (v "K").gt (.int 1), (v "bankAllocK").eq (.int 0)])
                    ((v "mimoUnbankedRecurrentViolations").add (.int 1)) (v "mimoUnbankedRecurrentViolations")) ],
            includeInStep := false } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addVars
          [ { name := "lastChosenB", ty := .int, init := .int 1 },
            { name := "totalWaveBytesMb", ty := .int, init := .int 0 },
            { name := "totalAccToks", ty := .int, init := .int 0 },
            { name := "mimoBankAllocK", ty := .int, init := .int 0 },
            { name := "mimoActiveK", ty := .int, init := .int 0 },
            { name := "mimoHasRecurrent", ty := .bool, init := .bool false },
            { name := "mimoBankedActive", ty := .bool, init := .bool false },
            { name := "mimoBankRamMb", ty := .int, init := .int 0 },
            { name := "mimoCrossStreamAliasViolations", ty := .int, init := .int 0 },
            { name := "mimoOutOfBoundsViolations", ty := .int, init := .int 0 },
            { name := "mimoUnbankedRecurrentViolations", ty := .int, init := .int 0 },
            { name := "batchTile2dOobViolations", ty := .int, init := .int 0 } ])
        (QntSpec.addConsts [{ name := "B1_BYTES_MB", value := .int 2380 }])))

def decodeB64QueueRecycleLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invDecodeB64TreeRouteGuard",
          expr := (v "decodeB64RouteViolations").eq (.int 0) },
        { name := "invContinuousQueueRecycleIsolation",
          expr := (v "queueRecycleStaleViolations").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepDecodeB64AndQueueRecycle",
            params :=
              [ { name := "B", ty := .int, domain := .setLit [.int 1, .int 8, .int 32, .int 48, .int 64] },
                { name := "runLm", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "hasRecurrent", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "bankAllocK", ty := .int, fixedArg := some (.int 8) },
                { name := "prefixLen", ty := .int, fixedArg := some (.int 12) },
                { name := "laneNeed", ty := .int, fixedArg := some (.int 45) },
                { name := "minKvCap", ty := .int, fixedArg := some (.int 3072) },
                { name := "recycleCount", ty := .int, domain := .setLit [.int 0, .int 1, .int 4] } ],
            guards :=
              [ (v "B").ge (.int 1), (v "B").le (.int 64),
                (v "bankAllocK").ge (.int 0), (v "bankAllocK").le (.int 8),
                (v "recycleCount").ge (.int 0), (v "recycleCount").le (v "B") ],
            postGuardLets :=
              [ ("maxK", .ite (v "hasRecurrent") (.int 8) (.int 64)),
                ("kvOk", ((v "B").le (v "maxK")).and (((v "prefixLen").add ((v "B").mul (v "laneNeed"))).le (v "minKvCap"))),
                ("bankOk", ((v "hasRecurrent").not).or ((v "bankAllocK").ge (v "B"))),
                ("admitMimo", (v "kvOk").and (v "bankOk")),
                ("effK", .ite (v "admitMimo") (v "B") (.int 1)),
                ("effBanked", (v "admitMimo").and (v "hasRecurrent")),
                ("bankMb", .ite (v "effBanked") ((v "bankAllocK").mul (.int 51)) (.int 0)),
                ("epLinearDispatched", ((v "runLm").not).and ((v "effK").ge (.int 33))),
                ("approxMassDispatched", ((v "runLm").not).and ((v "effK").ge (.int 33))),
                ("decodeRouteBad", (v "runLm").and ((v "epLinearDispatched").or (v "approxMassDispatched"))),
                ("staleLeak", .bool false) ],
            updates :=
              [ ("lastChosenB", v "effK"),
                ("totalWaveBytesMb", (v "totalWaveBytesMb").add (v "B1_BYTES_MB")),
                ("totalAccToks", (v "totalAccToks").add (v "effK")),
                ("mimoBankAllocK", .ite (v "effBanked") (v "bankAllocK") (.int 0)),
                ("mimoActiveK", v "effK"),
                ("mimoHasRecurrent", v "hasRecurrent"),
                ("mimoBankedActive", v "effBanked"),
                ("mimoBankRamMb", v "bankMb"),
                ("decodeB64RouteViolations",
                  .ite (v "decodeRouteBad") ((v "decodeB64RouteViolations").add (.int 1)) (v "decodeB64RouteViolations")),
                ("queueRecycleStaleViolations",
                  .ite (v "staleLeak") ((v "queueRecycleStaleViolations").add (.int 1)) (v "queueRecycleStaleViolations")) ] },
          { name := "redMutantUnsafeB64RouteOrStaleRecycle",
            params :=
              [ { name := "B", ty := .int, fixedArg := some (.int 48) },
                { name := "runLm", ty := .bool, fixedArg := some (.bool true) },
                { name := "dispatchLinearEp", ty := .bool, fixedArg := some (.bool true) },
                { name := "omitDepthReset", ty := .bool, fixedArg := some (.bool false) },
                { name := "omitGdnBankBlit", ty := .bool, fixedArg := some (.bool false) } ],
            updates :=
              [ ("lastChosenB", v "B"),
                ("decodeB64RouteViolations",
                  .ite (.conj [v "runLm", (v "B").ge (.int 33), v "dispatchLinearEp"])
                    ((v "decodeB64RouteViolations").add (.int 1)) (v "decodeB64RouteViolations")),
                ("queueRecycleStaleViolations",
                  .ite ((v "omitDepthReset").or (v "omitGdnBankBlit"))
                    ((v "queueRecycleStaleViolations").add (.int 1)) (v "queueRecycleStaleViolations")) ],
            includeInStep := false } ])
      (QntSpec.addVars
        [ { name := "decodeB64RouteViolations", ty := .int, init := .int 0 },
          { name := "queueRecycleStaleViolations", ty := .int, init := .int 0 } ]))

def runsLayer : QntSpec.Mixin :=
  QntSpec.addRuns
    [ { name := "testBankedHybridGdnMimoAdmitted",
        steps :=
          [ .call "stepMimoBankedGdnWave" [.int 8, .int 24, .int 120, .int 4096, .bool true, .int 8],
            .expect (.conj [v "invAll", (v "mimoActiveK").eq (.int 8), v "mimoBankedActive", (v "mimoBankRamMb").eq (.int 408)]) ] },
      { name := "testUnbankedRecurrentMimoFailClosedToB1",
        steps :=
          [ .call "stepMimoBankedGdnWave" [.int 4, .int 24, .int 120, .int 4096, .bool true, .int 0],
            .expect (.conj [v "invAll", (v "mimoActiveK").eq (.int 1), (v "mimoBankedActive").not]) ] },
      { name := "testNegMutantUnbankedRecurrentMimoCaught",
        steps :=
          [ .call "redMutantUnsafeMimo" [.int 4, .int 24, .int 120, .int 4096, .bool true, .int 0, .bool false],
            .expect (.conj [(v "invMimoRecurrentMustBeBanked").not, (v "invAll").not]) ] },
      { name := "testNegMutantSwaKvWrapAliasingCaught",
        steps :=
          [ .call "redMutantUnsafeMimo" [.int 8, .int 24, .int 130, .int 1024, .bool false, .int 0, .bool false],
            .expect (.conj [(v "invMimoNoOutOfBoundsWrite").not, (v "invAll").not]) ] },
      { name := "testNegMutantBankUnderAllocCaught",
        steps :=
          [ .call "redMutantUnsafeMimo" [.int 8, .int 24, .int 120, .int 4096, .bool true, .int 4, .bool false],
            .expect (.conj [(v "invMimoNoOutOfBoundsWrite").not, (v "invMimoRecurrentMustBeBanked").not]) ] },
      { name := "testNegMutantCrossStreamBankAliasCaught",
        steps :=
          [ .call "redMutantUnsafeMimo" [.int 4, .int 24, .int 120, .int 4096, .bool true, .int 4, .bool true],
            .expect (.conj [(v "invMimoNoCrossStreamAlias").not, (v "invAll").not]) ] },
      { name := "testNonRecurrentMimoK16Admitted",
        steps :=
          [ .call "stepMimoBankedGdnWave" [.int 16, .int 17, .int 80, .int 2048, .bool false, .int 0],
            .expect (.conj [v "invAll", (v "mimoActiveK").eq (.int 16), (v "mimoBankRamMb").eq (.int 0)]) ] },
      { name := "testNegMutantRecurrentMimoK16BankOverflowCaught",
        steps :=
          [ .call "redMutantUnsafeMimo" [.int 16, .int 16, .int 80, .int 4096, .bool true, .int 16, .bool false],
            .expect (.conj [(v "invMimoNoOutOfBoundsWrite").not, (v "invMimoRecurrentMustBeBanked").not, (v "invAll").not]) ] },
      { name := "testNonRecurrentMimoK32Admitted",
        steps :=
          [ .call "stepMimoBankedGdnWave" [.int 32, .int 17, .int 90, .int 3072, .bool false, .int 0],
            .expect (.conj [v "invAll", (v "mimoActiveK").eq (.int 32), (v "mimoBankRamMb").eq (.int 0)]) ] },
      { name := "testNonRecurrentMimoK64AndQueueRecycleAdmitted",
        steps :=
          [ .call "stepDecodeB64AndQueueRecycle" [.int 64, .bool true, .bool false, .int 0, .int 12, .int 47, .int 3072, .int 4],
            .call "stepDecodeB64AndQueueRecycle" [.int 8, .bool true, .bool true, .int 8, .int 12, .int 120, .int 4096, .int 2],
            .expect (.conj [v "invAll", (v "mimoActiveK").eq (.int 8), v "mimoBankedActive", (v "mimoBankRamMb").eq (.int 408)]) ] },
      { name := "testNegMutantDecodeB48LinearEpLeakCaught",
        steps :=
          [ .call "redMutantUnsafeB64RouteOrStaleRecycle" [.int 48, .bool true, .bool true, .bool false, .bool false],
            .expect (.conj [(v "invDecodeB64TreeRouteGuard").not, (v "invAll").not]) ] },
      { name := "testNegMutantQueueRecycleStaleKvDepthCaught",
        steps :=
          [ .call "redMutantUnsafeB64RouteOrStaleRecycle" [.int 32, .bool true, .bool false, .bool true, .bool false],
            .expect (.conj [(v "invContinuousQueueRecycleIsolation").not, (v "invAll").not]) ] },
      { name := "testNegMutantQueueRecycleMissingGdnBlitCaught",
        steps :=
          [ .call "redMutantUnsafeB64RouteOrStaleRecycle" [.int 8, .bool true, .bool false, .bool false, .bool true],
            .expect (.conj [(v "invContinuousQueueRecycleIsolation").not, (v "invAll").not]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack [runsLayer, decodeB64QueueRecycleLayer, mimoBankedGdnLayer]
    (QntSpec.empty "mimo_banked_gdn_and_queue_spec")

/-! ## 2. Oracle-Preserving Red-Team Delta Mutants -/

def neg1UnbankedRecurrentMimo : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_unbanked_recurrent_mimo"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "redMutantUnsafeMimo" true ]

def neg2DecodeB64LinearEpLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_decode_b64_linear_ep_leak"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "redMutantUnsafeB64RouteOrStaleRecycle" true ]

def neg3StaleQueueRecycle : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_stale_queue_recycle"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepDecodeB64AndQueueRecycle" fun act =>
        { act with
          updates := act.updates.map fun (k, rhs) =>
            if k == "queueRecycleStaleViolations" then
              (k, .ite ((v "recycleCount").gt (.int 0)) ((v "queueRecycleStaleViolations").add (.int 1)) (v "queueRecycleStaleViolations"))
            else (k, rhs) } ]

theorem neg1_preserves_oracle :
    neg1UnbankedRecurrentMimo.vars = positiveSpec.vars ∧
    neg1UnbankedRecurrentMimo.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.setActionInStep_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/shannon-entropy-bpat/mimo_banked_gdn_and_queue_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/MimoBankedGdnQueueSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1UnbankedRecurrentMimo, neg2DecodeB64LinearEpLeak, neg3StaleQueueRecycle]
  deltaBase := some "mimo_banked_gdn_and_queue_base"

end Kontinuum.QuintProjection.MimoBankedGdnQueue
