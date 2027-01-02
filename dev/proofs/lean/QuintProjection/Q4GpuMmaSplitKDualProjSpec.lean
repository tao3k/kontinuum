import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Ping-Pong 1-Barrier
`Q4_0_GPU` MMA, 2D Batch-Tiling (`B <= 64`), Certified MoE Sparse ROI, `K = 1`
Dual-N `BN=64` + Narrow Register-Resident GDN, Deterministic Split-K, Dual-K
`Reg m1`, Single-Dispatch Dual-Matrix Projection, Per-Row MoE Spine-Subset
Confinement, and `K = 1` Intra-Request `M-Cone` Execution:
- Composes 3 orthogonal POO mixins over 18 state variables with 100% automatic
  framing (eliminating manual `keepK1Violations` and `keepPpState`).
- Preserves all 25 deterministic positive & red-team scenario tests (`quint test`).
- Derives 4 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.Q4GpuMmaSplitKDualProj

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def q4PingPong2dLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invQ4PingPongParetoSafe",
          expr := .conj
            [ (v "ppSramBytes").le (.int 32768),
              (v "ppSlotRaceViolations").eq (.int 0),
              (v "ppBarrierPerIterMax").le (.int 1),
              (v "ppLmScratchOverflowViolations").eq (.int 0),
              (v "ppCrossoverRegSpillViolations").eq (.int 0) ] },
        { name := "invQ4BatchTile2dAndMoeSparseRoiSafe",
          expr := ((v "batchTile2dOobViolations").eq (.int 0)).and
            ((v "moeSparseRoiDefectCount").eq (.int 0)) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepQ4PingPongParetoDispatch",
            params :=
              [ { name := "B", ty := .int, domain := .setLit [.int 1, .int 2, .int 4, .int 8, .int 16, .int 32, .int 64] },
                { name := "hasMoe", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "denseBytesMb", ty := .int, domain := .setLit [.int 1100, .int 2254, .int 5200] },
                { name := "kp", ty := .int, domain := .setLit [.int 0, .int 1, .int 39, .int 143] },
                { name := "V", ty := .int, fixedArg := some (.int 248320) } ],
            guards :=
              [ (v "B").ge (.int 1), (v "B").le (.int 64),
                (v "denseBytesMb").ge (.int 1), (v "denseBytesMb").le (.int 6000),
                (v "kp").ge (.int 0), (v "kp").le (.int 144), (v "V").ge (.int 1024) ],
            postGuardLets :=
              [ ("admitArena", (v "denseBytesMb").le (.int 4608)),
                ("curSlot", (v "kp").mod (.int 2)),
                ("nxtSlot", ((v "kp").add (.int 1)).mod (.int 2)),
                ("sramB", .ite ((v "B").le (.int 2)) (.int 0) (.ite ((v "B").le (.int 4)) (.int 2048) (.int 11392))),
                ("barPerIter", .ite ((v "B").le (.int 4)) (.int 0) (.int 1)),
                ("gy2d", .ite ((v "B").le (.int 16)) (.int 1) (((v "B").add (.int 15)).div (.int 16))),
                ("lmBlks", ((v "V").add (.int 31)).div (.int 32)),
                ("maxBlks", ((v "V").add (.int 3)).div (.int 4)) ],
            updates :=
              [ ("lastChosenB", v "B"),
                ("q4GpuPacked", v "admitArena"),
                ("ppSramBytes", .ite (v "admitArena") (v "sramB") (.int 0)),
                ("ppSlotRaceViolations", .ite ((v "curSlot").eq (v "nxtSlot"))
                  ((v "ppSlotRaceViolations").add (.int 1)) (v "ppSlotRaceViolations")),
                ("ppBarrierPerIterMax", v "barPerIter"),
                ("ppLmScratchOverflowViolations", .ite ((v "lmBlks").gt (v "maxBlks"))
                  ((v "ppLmScratchOverflowViolations").add (.int 1)) (v "ppLmScratchOverflowViolations")),
                ("ppMoeDenseAdmitted", .ite ((v "admitArena").and (v "hasMoe")) (.bool true) (v "ppMoeDenseAdmitted")),
                ("batchTile2dOobViolations", .ite (((v "gy2d").mul (.int 16)).lt (v "B"))
                  ((v "batchTile2dOobViolations").add (.int 1)) (v "batchTile2dOobViolations")) ] },
          { name := "redMutantUnsafeQ4PingPong",
            params :=
              [ { name := "sramBytes", ty := .int, fixedArg := some (.int 36864) },
                { name := "sameSlotWrite", ty := .bool, fixedArg := some (.bool true) },
                { name := "barPerIter", ty := .int, fixedArg := some (.int 2) },
                { name := "useRegLmM4Spill", ty := .bool, fixedArg := some (.bool false) } ],
            updates :=
              [ ("lastChosenB", .int 8),
                ("ppSramBytes", v "sramBytes"),
                ("ppSlotRaceViolations", .ite (v "sameSlotWrite")
                  ((v "ppSlotRaceViolations").add (.int 1)) (v "ppSlotRaceViolations")),
                ("ppBarrierPerIterMax", v "barPerIter"),
                ("ppCrossoverRegSpillViolations", .ite (v "useRegLmM4Spill")
                  ((v "ppCrossoverRegSpillViolations").add (.int 1)) (v "ppCrossoverRegSpillViolations")) ],
            includeInStep := false },
          { name := "redMutantUnsafe2dTilingOrMoeRoi",
            params :=
              [ { name := "B", ty := .int, fixedArg := some (.int 32) },
                { name := "gyUsed", ty := .int, fixedArg := some (.int 1) },
                { name := "omitReverifySteps", ty := .bool, fixedArg := some (.bool true) } ],
            updates :=
              [ ("lastChosenB", v "B"),
                ("batchTile2dOobViolations", .ite (((v "gyUsed").mul (.int 16)).lt (v "B"))
                  ((v "batchTile2dOobViolations").add (.int 1)) (v "batchTile2dOobViolations")),
                ("moeSparseRoiDefectCount", .ite (v "omitReverifySteps")
                  ((v "moeSparseRoiDefectCount").add (.int 1)) (v "moeSparseRoiDefectCount")) ],
            includeInStep := false } ])
      (QntSpec.addVars
        [ { name := "lastChosenB", ty := .int, init := .int 1 },
          { name := "q4GpuPacked", ty := .bool, init := .bool true },
          { name := "ppSramBytes", ty := .int, init := .int 0 },
          { name := "ppSlotRaceViolations", ty := .int, init := .int 0 },
          { name := "ppBarrierPerIterMax", ty := .int, init := .int 1 },
          { name := "ppLmScratchOverflowViolations", ty := .int, init := .int 0 },
          { name := "ppMoeDenseAdmitted", ty := .bool, init := .bool false },
          { name := "ppCrossoverRegSpillViolations", ty := .int, init := .int 0 },
          { name := "batchTile2dOobViolations", ty := .int, init := .int 0 },
          { name := "moeSparseRoiDefectCount", ty := .int, init := .int 0 } ]))

def k1DualKSplitKDualProjLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invK1DualK128AndMoeParetoSafe",
          expr := ((v "dualK128PartitionViolations").eq (.int 0)).and
            ((v "moeMidBatchRegSpillViolations").eq (.int 0)) },
        { name := "invNarrowGdnRegisterSafety", expr := (v "narrowGdnTreeWriteViolations").eq (.int 0) },
        { name := "invDeterministicSplitKSafe", expr := (v "splitKViolations").eq (.int 0) },
        { name := "invDualKRegM1AndB34SplitKSafe", expr := (v "dualKRegM1Violations").eq (.int 0) },
        { name := "invK1DualQ4GpuSingleDispatchSafe", expr := (v "dualProjViolations").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepK1DualK128AndNarrowGdnRunway",
            params :=
              [ { name := "B", ty := .int, domain := .setLit [.int 1, .int 2, .int 4, .int 8, .int 16] },
                { name := "nt32", ty := .int, domain := .setLit [.int 3, .int 40, .int 44, .int 143, .int 144] },
                { name := "hasMoe", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "gdnRoMode", ty := .int, domain := .setLit [.int 0, .int 1, .int 2] } ],
            guards :=
              [ (v "B").ge (.int 1), (v "B").le (.int 64), (v "nt32").ge (.int 1),
                (v "gdnRoMode").ge (.int 0), (v "gdnRoMode").le (.int 2) ],
            postGuardLets :=
              [ ("nGrid", ((v "nt32").add (.int 1)).div (.int 2)),
                ("coveredTiles", .ite (((v "nt32").mod (.int 2)).eq (.int 0))
                  ((v "nGrid").mul (.int 2)) (((v "nGrid").mul (.int 2)).sub (.int 1))),
                ("kPartBad", (v "coveredTiles").ne (v "nt32")),
                ("moeAdmitQ4", ((v "B").eq (.int 1)).or ((v "B").ge (.int 5))),
                ("useQ4", ((v "hasMoe").not).or (v "moeAdmitQ4")),
                ("moeSpillBad", .conj [v "hasMoe", v "useQ4", (v "B").ge (.int 2), (v "B").le (.int 4)]),
                ("narrowWriteS", (v "gdnRoMode").eq (.int 0)),
                ("treeMutBad", ((v "gdnRoMode").eq (.int 2)).and (v "narrowWriteS")) ],
            updates :=
              [ ("lastChosenB", v "B"),
                ("ppSramBytes", .ite ((v "B").le (.int 8)) (.int 10304) (.int 11392)),
                ("ppMoeDenseAdmitted", .ite ((v "hasMoe").and (v "useQ4")) (.bool true) (v "ppMoeDenseAdmitted")),
                ("dualK128PartitionViolations", .ite (v "kPartBad")
                  ((v "dualK128PartitionViolations").add (.int 1)) (v "dualK128PartitionViolations")),
                ("narrowGdnTreeWriteViolations", .ite (v "treeMutBad")
                  ((v "narrowGdnTreeWriteViolations").add (.int 1)) (v "narrowGdnTreeWriteViolations")),
                ("moeMidBatchRegSpillViolations", .ite (v "moeSpillBad")
                  ((v "moeMidBatchRegSpillViolations").add (.int 1)) (v "moeMidBatchRegSpillViolations")) ] },
          { name := "redMutantUnsafeK1Runway",
            params :=
              [ { name := "dropOddTail", ty := .bool, fixedArg := some (.bool true) },
                { name := "treeWritesState", ty := .bool, fixedArg := some (.bool false) },
                { name := "moeForcesRegM4", ty := .bool, fixedArg := some (.bool false) } ],
            updates :=
              [ ("dualK128PartitionViolations", .ite (v "dropOddTail")
                  ((v "dualK128PartitionViolations").add (.int 1)) (v "dualK128PartitionViolations")),
                ("narrowGdnTreeWriteViolations", .ite (v "treeWritesState")
                  ((v "narrowGdnTreeWriteViolations").add (.int 1)) (v "narrowGdnTreeWriteViolations")),
                ("moeMidBatchRegSpillViolations", .ite (v "moeForcesRegM4")
                  ((v "moeMidBatchRegSpillViolations").add (.int 1)) (v "moeMidBatchRegSpillViolations")) ],
            includeInStep := false },
          { name := "stepDeterministicSplitKDispatch",
            params :=
              [ { name := "B", ty := .int, domain := .setLit [.int 5, .int 8, .int 16] },
                { name := "N", ty := .int, domain := .setLit [.int 1024, .int 2560, .int 4096] },
                { name := "nk64", ty := .int, domain := .setLit [.int 40, .int 64, .int 144] },
                { name := "S", ty := .int, domain := .setLit [.int 2, .int 4] },
                { name := "scratchBytes", ty := .int, fixedArg := some (.int 1048576) } ],
            guards :=
              [ (v "B").ge (.int 5), (v "B").le (.int 16),
                (v "N").ge (.int 64), (v "N").le (.int 4096), (v "nk64").ge (.int 1) ],
            postGuardLets :=
              [ ("validS", ((v "S").eq (.int 2)).or ((v "S").eq (.int 4))),
                ("zeroSlice", ((v "validS").not).or ((v "nk64").lt (v "S"))),
                ("needBytes", (((v "S").mul (v "B")).mul (v "N")).mul (.int 4)),
                ("scrBad", ((v "needBytes").gt (v "scratchBytes")).or ((v "needBytes").gt (.int 1048576))),
                ("bad", (v "zeroSlice").or (v "scrBad")) ],
            updates :=
              [ ("lastChosenB", v "B"),
                ("ppSramBytes", .ite ((v "B").le (.int 8)) (.int 10304) (.int 11392)),
                ("splitKViolations", .ite (v "bad") ((v "splitKViolations").add (.int 1)) (v "splitKViolations")) ] },
          { name := "stepDualKRegM1AndB34SplitK",
            params :=
              [ { name := "nk64", ty := .int, domain := .setLit [.int 1, .int 40, .int 44, .int 64, .int 143, .int 144] },
                { name := "dropOddTile", ty := .bool, fixedArg := some (.bool false) },
                { name := "B", ty := .int, domain := .setLit [.int 1, .int 3, .int 4] },
                { name := "S", ty := .int, domain := .setLit [.int 2, .int 4] },
                { name := "N", ty := .int, fixedArg := some (.int 2560) },
                { name := "scratchBytes", ty := .int, fixedArg := some (.int 1048576) } ],
            guards :=
              [ (v "nk64").ge (.int 1), (v "B").ge (.int 1), (v "B").le (.int 8),
                ((v "S").eq (.int 2)).or ((v "S").eq (.int 4)),
                (v "N").ge (.int 64), (v "N").le (.int 4096) ],
            postGuardLets :=
              [ ("covered", .ite ((v "dropOddTile").and (((v "nk64").mod (.int 2)).eq (.int 1)))
                  ((v "nk64").sub (.int 1)) (v "nk64")),
                ("kMiss", (v "covered").ne (v "nk64")),
                ("needScr", .ite (((v "B").ge (.int 3)).and ((v "B").le (.int 4)))
                  ((((v "S").mul (v "B")).mul (v "N")).mul (.int 4)) (.int 0)),
                ("scrOob", ((v "needScr").gt (v "scratchBytes")).or ((v "needScr").gt (.int 1048576))),
                ("bad", (v "kMiss").or (v "scrOob")) ],
            updates :=
              [ ("lastChosenB", v "B"),
                ("dualKRegM1Violations", .ite (v "bad")
                  ((v "dualKRegM1Violations").add (.int 1)) (v "dualKRegM1Violations")) ] },
          { name := "stepK1DualQ4GpuSingleDispatch",
            params :=
              [ { name := "N0", ty := .int, fixedArg := some (.int 1024) },
                { name := "N1", ty := .int, fixedArg := some (.int 1024) },
                { name := "gx", ty := .int, domain := .setLit [.int 0, .int 15, .int 16, .int 31] },
                { name := "useDisjointOffset", ty := .bool, fixedArg := some (.bool true) } ],
            guards := [(v "N0").ge (.int 64), (v "N1").ge (.int 64), (v "gx").ge (.int 0)],
            postGuardLets :=
              [ ("gx0", ((v "N0").add (.int 63)).div (.int 64)),
                ("gx1", ((v "N1").add (.int 63)).div (.int 64)),
                ("bad", ((v "gx").ge ((v "gx0").add (v "gx1"))).or ((v "useDisjointOffset").not)) ],
            updates :=
              [ ("dualProjViolations", .ite (v "bad")
                  ((v "dualProjViolations").add (.int 1)) (v "dualProjViolations")) ] } ])
      (QntSpec.addVars
        [ { name := "dualK128PartitionViolations", ty := .int, init := .int 0 },
          { name := "narrowGdnTreeWriteViolations", ty := .int, init := .int 0 },
          { name := "moeMidBatchRegSpillViolations", ty := .int, init := .int 0 },
          { name := "splitKViolations", ty := .int, init := .int 0 },
          { name := "dualKRegM1Violations", ty := .int, init := .int 0 },
          { name := "dualProjViolations", ty := .int, init := .int 0 } ]))

def moeConfinementAndK1MconeLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invMoePerRowConfinementSafe", expr := (v "spineConfineViolations").eq (.int 0) },
        { name := "invK1IntraRequestMconeSafe", expr := (v "k1MconeViolations").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepMoePerRowConfinement",
            params :=
              [ { name := "B", ty := .int, domain := .setLit [.int 4, .int 8, .int 16] },
                { name := "vc", ty := .int, fixedArg := some (.int 1) },
                { name := "rowB", ty := .int, domain := .setLit [.int 0, .int 1, .int 3] },
                { name := "bufU32Len", ty := .int, fixedArg := some (.int 129) },
                { name := "rootDrop", ty := .bool, fixedArg := some (.bool false) },
                { name := "extraMoeBytes", ty := .int, fixedArg := some (.int 0) } ],
            guards :=
              [ (v "B").ge (.int 1), (v "B").le (.int 64),
                (v "vc").ge (.int 1), (v "vc").le (v "B"),
                (v "rowB").ge (.int 0), (v "rowB").lt (v "B") ],
            postGuardLets :=
              [ ("idxDrop", (QntExpr.int 1).add (v "rowB")),
                ("idxMass", (QntExpr.int 65).add (v "rowB")),
                ("bufOob", .disj [(v "idxDrop").ge (v "bufU32Len"), (v "idxMass").ge (v "bufU32Len"),
                  (v "idxDrop").eq (v "idxMass")]),
                ("rootViol", ((v "rowB").lt (v "vc")).and (v "rootDrop")),
                ("bad", .disj [v "bufOob", v "rootViol", (v "extraMoeBytes").gt (.int 0)]) ],
            updates :=
              [ ("lastChosenB", v "B"),
                ("spineConfineViolations", .ite (v "bad")
                  ((v "spineConfineViolations").add (.int 1)) (v "spineConfineViolations")) ] },
          { name := "stepK1IntraRequestMconeWave",
            params :=
              [ { name := "W", ty := .int, domain := .setLit [.int 2, .int 4, .int 8] },
                { name := "hasRecurrent", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "coneOverlap", ty := .bool, fixedArg := some (.bool false) },
                { name := "extraWeightBytes", ty := .int, fixedArg := some (.int 0) },
                { name := "soloParityOk", ty := .bool, fixedArg := some (.bool true) } ],
            guards := [(v "W").ge (.int 1), (v "W").le (.int 16)],
            postGuardLets :=
              [ ("laneCap", .ite (v "hasRecurrent") (.int 8) (.int 16)),
                ("bad", .disj [v "coneOverlap", (v "W").gt (v "laneCap"),
                  (v "extraWeightBytes").gt (.int 0), (v "soloParityOk").not]) ],
            updates :=
              [ ("lastChosenB", v "W"),
                ("k1MconeViolations", .ite (v "bad")
                  ((v "k1MconeViolations").add (.int 1)) (v "k1MconeViolations")) ] } ])
      (QntSpec.addVars
        [ { name := "spineConfineViolations", ty := .int, init := .int 0 },
          { name := "k1MconeViolations", ty := .int, init := .int 0 } ]))

def runsLayer : QntSpec.Mixin :=
  QntSpec.addRuns
    [ { name := "testQ4PingPongDenseAndMoeBackboneAdmitted",
        steps :=
          [ .call "stepQ4PingPongParetoDispatch" [.int 8, .bool false, .int 2254, .int 39, .int 248320],
            .call "stepQ4PingPongParetoDispatch" [.int 16, .bool true, .int 1150, .int 143, .int 262144],
            .expect (.conj [v "invAll", (v "ppSramBytes").eq (.int 11392), v "ppMoeDenseAdmitted"]) ] },
      { name := "testNegMutantQ4PingPongSlotRaceCaught",
        steps :=
          [ .call "redMutantUnsafeQ4PingPong" [.int 11392, .bool true, .int 1, .bool false],
            .expect (.conj [(v "invQ4PingPongParetoSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantQ4PingPongSramOverflowCaught",
        steps :=
          [ .call "redMutantUnsafeQ4PingPong" [.int 36864, .bool false, .int 2, .bool false],
            .expect (.conj [(v "invQ4PingPongParetoSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantQ4RegLmHeadM4SpillCaught",
        steps :=
          [ .call "redMutantUnsafeQ4PingPong" [.int 2048, .bool false, .int 1, .bool true],
            .expect (.conj [(v "invQ4PingPongParetoSafe").not, (v "invAll").not]) ] },
      { name := "test2dQ4TileAtB32Admitted",
        steps :=
          [ .call "stepQ4PingPongParetoDispatch" [.int 32, .bool true, .int 883, .int 44, .int 262144],
            .expect (.conj [v "invAll", (v "lastChosenB").eq (.int 32)]) ] },
      { name := "testNegMutantQ4Tile1dOverflowAtB32Caught",
        steps :=
          [ .call "redMutantUnsafe2dTilingOrMoeRoi" [.int 32, .int 1, .bool false],
            .expect (.conj [(v "invQ4BatchTile2dAndMoeSparseRoiSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantMoeRoiMissingReverifyStepsCaught",
        steps :=
          [ .call "redMutantUnsafe2dTilingOrMoeRoi" [.int 16, .int 1, .bool true],
            .expect (.conj [(v "invQ4BatchTile2dAndMoeSparseRoiSafe").not, (v "invAll").not]) ] },
      { name := "testK1DualK128AndNarrowGdnRunwayAdmitted",
        steps :=
          [ .call "stepK1DualK128AndNarrowGdnRunway" [.int 1, .int 44, .bool true, .int 0],
            .call "stepK1DualK128AndNarrowGdnRunway" [.int 4, .int 44, .bool true, .int 0],
            .call "stepK1DualK128AndNarrowGdnRunway" [.int 8, .int 143, .bool false, .int 2],
            .call "stepK1DualK128AndNarrowGdnRunway" [.int 16, .int 144, .bool false, .int 0],
            .expect (.conj [v "invAll", v "ppMoeDenseAdmitted", (v "ppSramBytes").eq (.int 11392)]) ] },
      { name := "testNegMutantDualK128OddTailDropCaught",
        steps :=
          [ .call "redMutantUnsafeK1Runway" [.bool true, .bool false, .bool false],
            .expect (.conj [(v "invK1DualK128AndMoeParetoSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantNarrowGdnTreeMutatesStateCaught",
        steps :=
          [ .call "redMutantUnsafeK1Runway" [.bool false, .bool true, .bool false],
            .expect (.conj [(v "invNarrowGdnRegisterSafety").not, (v "invAll").not]) ] },
      { name := "testNegMutantMoeMidBatchQ4RegSpillCaught",
        steps :=
          [ .call "redMutantUnsafeK1Runway" [.bool false, .bool false, .bool true],
            .expect (.conj [(v "invK1DualK128AndMoeParetoSafe").not, (v "invAll").not]) ] },
      { name := "testDeterministicSplitKAdmitted",
        steps :=
          [ .call "stepDeterministicSplitKDispatch" [.int 8, .int 2560, .int 144, .int 4, .int 1048576],
            .call "stepDeterministicSplitKDispatch" [.int 16, .int 2560, .int 64, .int 4, .int 1048576],
            .call "stepDeterministicSplitKDispatch" [.int 8, .int 1024, .int 40, .int 4, .int 1048576],
            .expect (.conj [v "invAll", v "invDeterministicSplitKSafe"]) ] },
      { name := "testNegMutantSplitKScratchOverflowCaught",
        steps :=
          [ .call "stepDeterministicSplitKDispatch" [.int 16, .int 4096, .int 144, .int 4, .int 524288],
            .expect (.conj [(v "invDeterministicSplitKSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantSplitKZeroSliceCaught",
        steps :=
          [ .call "stepDeterministicSplitKDispatch" [.int 8, .int 2560, .int 2, .int 4, .int 1048576],
            .expect (.conj [(v "invDeterministicSplitKSafe").not, (v "invAll").not]) ] },
      { name := "testDualKRegM1AndB34SplitKAdmitted",
        steps :=
          [ .call "stepDualKRegM1AndB34SplitK" [.int 143, .bool false, .int 1, .int 4, .int 2560, .int 1048576],
            .call "stepDualKRegM1AndB34SplitK" [.int 144, .bool false, .int 4, .int 4, .int 2560, .int 1048576],
            .call "stepDualKRegM1AndB34SplitK" [.int 64, .bool false, .int 3, .int 4, .int 2560, .int 1048576],
            .expect (.conj [v "invAll", v "invDualKRegM1AndB34SplitKSafe"]) ] },
      { name := "testNegMutantDualKRegM1DropsOddKTileCaught",
        steps :=
          [ .call "stepDualKRegM1AndB34SplitK" [.int 143, .bool true, .int 1, .int 4, .int 2560, .int 1048576],
            .expect (.conj [(v "invDualKRegM1AndB34SplitKSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantB4SplitKScratchOverflowCaught",
        steps :=
          [ .call "stepDualKRegM1AndB34SplitK" [.int 144, .bool false, .int 4, .int 4, .int 4096, .int 131072],
            .expect (.conj [(v "invDualKRegM1AndB34SplitKSafe").not, (v "invAll").not]) ] },
      { name := "testK1DualQ4GpuSingleDispatchAdmitted",
        steps :=
          [ .call "stepK1DualQ4GpuSingleDispatch" [.int 8192, .int 4096, .int 191, .bool true],
            .call "stepK1DualQ4GpuSingleDispatch" [.int 1024, .int 1024, .int 31, .bool true],
            .expect (.conj [v "invAll", v "invK1DualQ4GpuSingleDispatchSafe"]) ] },
      { name := "testNegMutantDualQ4GpuOutputAliasCaught",
        steps :=
          [ .call "stepK1DualQ4GpuSingleDispatch" [.int 8192, .int 4096, .int 128, .bool false],
            .expect (.conj [(v "invK1DualQ4GpuSingleDispatchSafe").not, (v "invAll").not]) ] },
      { name := "testMoePerRowConfinementAdmitted",
        steps :=
          [ .call "stepMoePerRowConfinement" [.int 8, .int 1, .int 0, .int 129, .bool false, .int 0],
            .call "stepMoePerRowConfinement" [.int 16, .int 1, .int 15, .int 129, .bool false, .int 0],
            .expect (.conj [v "invAll", v "invMoePerRowConfinementSafe"]) ] },
      { name := "testNegMutantMoeDropsRootSpineCaught",
        steps :=
          [ .call "stepMoePerRowConfinement" [.int 8, .int 1, .int 0, .int 129, .bool true, .int 0],
            .expect (.conj [(v "invMoePerRowConfinementSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantMoeLegacy16BBufferOobCaught",
        steps :=
          [ .call "stepMoePerRowConfinement" [.int 8, .int 1, .int 7, .int 4, .bool false, .int 0],
            .expect (.conj [(v "invMoePerRowConfinementSafe").not, (v "invAll").not]) ] },
      { name := "testK1IntraRequestMconeWaveAdmitted",
        steps :=
          [ .call "stepK1IntraRequestMconeWave" [.int 8, .bool true, .bool false, .int 0, .bool true],
            .call "stepK1IntraRequestMconeWave" [.int 16, .bool false, .bool false, .int 0, .bool true],
            .expect (.conj [v "invAll", v "invK1IntraRequestMconeSafe"]) ] },
      { name := "testNegMutantK1MconeConeOverlapCaught",
        steps :=
          [ .call "stepK1IntraRequestMconeWave" [.int 4, .bool true, .bool true, .int 0, .bool true],
            .expect (.conj [(v "invK1IntraRequestMconeSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantK1MconeBankedGdnCapOverflowCaught",
        steps :=
          [ .call "stepK1IntraRequestMconeWave" [.int 16, .bool true, .bool false, .int 0, .bool true],
            .expect (.conj [(v "invK1IntraRequestMconeSafe").not, (v "invAll").not]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack [runsLayer, moeConfinementAndK1MconeLayer, k1DualKSplitKDualProjLayer, q4PingPong2dLayer]
    (QntSpec.empty "q4gpu_mma_splitk_and_dual_proj_spec")

/-! ## 2. Oracle-Preserving Red-Team Delta Mutants -/

def neg1PingPongSramOverflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_pingpong_sram_overflow"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "redMutantUnsafeQ4PingPong" true ]

def neg2K1OddTailDrop : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_k1_odd_tail_drop"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "redMutantUnsafeK1Runway" true ]

def neg3MoeDropsRootSpine : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_moe_drops_root_spine"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepMoePerRowConfinement" fun act =>
        { act with
          params := act.params.map fun p =>
            if p.name == "rootDrop" then { p with fixedArg := some (.bool true) } else p } ]

def neg4K1MconeConeOverlap : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_k1_mcone_cone_overlap"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepK1IntraRequestMconeWave" fun act =>
        { act with
          params := act.params.map fun p =>
            if p.name == "coneOverlap" then { p with fixedArg := some (.bool true) } else p } ]

theorem neg1_preserves_oracle :
    neg1PingPongSramOverflow.vars = positiveSpec.vars ∧
    neg1PingPongSramOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.setActionInStep_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/shannon-entropy-bpat/q4gpu_mma_splitk_and_dual_proj_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/Q4GpuMmaSplitKDualProjSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1PingPongSramOverflow, neg2K1OddTailDrop, neg3MoeDropsRootSpine, neg4K1MconeConeOverlap]
  deltaBase := some "q4gpu_mma_splitk_and_dual_proj_base"

end Kontinuum.QuintProjection.Q4GpuMmaSplitKDualProj
