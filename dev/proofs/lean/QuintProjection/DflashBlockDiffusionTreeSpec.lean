import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Parallel
Single-Pass `DFlash` Block-Diffusion, Native GGUF `MTP` RoPE Synchronization,
Coalesced `FR-Spec` (`hd <= 256`), Cartridge Context-KV Rollback
Synchronization, and Real-Checkpoint Arbitrary `M`-Tap Direct Layout:
- Composes 3 orthogonal POO mixins over 4 state variables with automatic framing.
- Preserves all 10 deterministic positive & red-team scenario tests (`quint test`).
- Derives 3 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.DflashBlockDiffusionTree

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def dflashMtpWaveLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invDflashAndNativeMtpSafe",
          expr := (v "dflashMtpViolations").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepDflashAndNativeMtpWave",
            params :=
              [ { name := "Bd", ty := .int, domain := .setLit [.int 4, .int 8, .int 16] },
                { name := "ctxLen", ty := .int, domain := .setLit [.int 0, .int 64, .int 512] },
                { name := "maxCtx", ty := .int, fixedArg := some (.int 2048) },
                { name := "ramMb", ty := .int, fixedArg := some (.int 64) },
                { name := "lastDrafted", ty := .int, domain := .setLit [.int 0, .int 3, .int 7] },
                { name := "nAcc", ty := .int, domain := .setLit [.int 1, .int 3, .int 4] },
                { name := "syncedBonus", ty := .bool, fixedArg := some (.bool true) } ],
            guards :=
              [ .disj [(v "Bd").eq (.int 4), (v "Bd").eq (.int 8), (v "Bd").eq (.int 16)],
                (v "ctxLen").ge (.int 0), (v "maxCtx").ge (.int 64),
                (v "ramMb").ge (.int 0), (v "lastDrafted").ge (.int 0), (v "nAcc").ge (.int 1) ],
            postGuardLets :=
              [ ("kvOverflow", ((v "ctxLen").add (v "Bd")).gt (v "maxCtx")),
                ("ramOverflow", (v "ramMb").gt (.int 128)),
                ("keep", .ite ((v "nAcc").lt (v "lastDrafted")) (v "nAcc") (v "lastDrafted")),
                ("needsBonus", (v "nAcc").gt (v "keep")),
                ("mtpDrift", (v "needsBonus").and ((v "syncedBonus").not)),
                ("bad", .disj [v "kvOverflow", v "ramOverflow", v "mtpDrift"]) ],
            updates :=
              [ ("lastChosenB", .ite (v "bad") (.int 1) (v "Bd")),
                ("dflashMtpViolations",
                  .ite (v "bad") ((v "dflashMtpViolations").add (.int 1)) (v "dflashMtpViolations")) ] } ])
      (QntSpec.addVars
        [ { name := "lastChosenB", ty := .int, init := .int 1 },
          { name := "dflashMtpViolations", ty := .int, init := .int 0 } ]))

def dflashCoalescedRollbackLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invDflashCoalescedTreeAndRollbackSafe",
          expr := (v "dflashTreeRollbackViolations").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepDflashCoalescedTreeAndCartridgeSync",
            params :=
              [ { name := "Bd", ty := .int, domain := .setLit [.int 4, .int 8, .int 16] },
                { name := "hd", ty := .int, domain := .setLit [.int 64, .int 128, .int 256] },
                { name := "maxBlockThreads", ty := .int, fixedArg := some (.int 256) },
                { name := "ctxBefore", ty := .int, domain := .setLit [.int 128, .int 512] },
                { name := "ckptPos", ty := .int, domain := .setLit [.int 64, .int 256] },
                { name := "rollbackApplied", ty := .bool, fixedArg := some (.bool true) },
                { name := "nAcc", ty := .int, domain := .setLit [.int 1, .int 4, .int 8] },
                { name := "maxCtx", ty := .int, fixedArg := some (.int 2048) } ],
            guards :=
              [ .disj [(v "Bd").eq (.int 4), (v "Bd").eq (.int 8), (v "Bd").eq (.int 16)],
                .disj [(v "hd").eq (.int 64), (v "hd").eq (.int 128), (v "hd").eq (.int 256)],
                (v "maxBlockThreads").ge (.int 64),
                (v "ctxBefore").ge (.int 0), (v "ckptPos").ge (.int 0),
                (v "nAcc").ge (.int 1), (v "maxCtx").ge (.int 64),
                ((v "ckptPos").add (v "Bd")).le (v "maxCtx") ],
            postGuardLets :=
              [ ("hdTrunc", (v "hd").gt (v "maxBlockThreads")),
                ("ctxAfter", .ite (v "rollbackApplied")
                  (.ite ((v "ctxBefore").lt (v "ckptPos")) (v "ctxBefore") (v "ckptPos"))
                  (v "ctxBefore")),
                ("staleRollback", (v "ctxAfter").gt (v "ckptPos")),
                ("avail", ((v "maxCtx").sub (v "Bd")).sub (v "ctxAfter")),
                ("grounded", .ite ((v "nAcc").lt (v "avail")) (v "nAcc") (v "avail")),
                ("kvOob", ((v "grounded").lt (.int 0)).or
                  ((((v "ctxAfter").add (v "grounded")).add (v "Bd")).gt (v "maxCtx"))),
                ("bad", .disj [v "hdTrunc", v "staleRollback", v "kvOob"]) ],
            updates :=
              [ ("lastChosenB", .ite (v "bad") (.int 1) (v "Bd")),
                ("dflashTreeRollbackViolations",
                  .ite (v "bad") ((v "dflashTreeRollbackViolations").add (.int 1))
                    (v "dflashTreeRollbackViolations")) ] } ])
      (QntSpec.addVars
        [ { name := "dflashTreeRollbackViolations", ty := .int, init := .int 0 } ]))

def dflashRealCkptMTapLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invDflashRealCheckpointMTapSlidingSafe",
          expr := (v "dflashRealCkptViolations").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepDflashRealCkptMTapSlidingAndTreePath",
            params :=
              [ { name := "M", ty := .int, domain := .setLit [.int 6, .int 8] },
                { name := "Ld", ty := .int, domain := .setLit [.int 5, .int 6] },
                { name := "Bd", ty := .int, domain := .setLit [.int 8, .int 16] },
                { name := "isSliding", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "applyCausalMask", ty := .bool, fixedArg := some (.bool true) },
                { name := "treeBranchWon", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "useAccNodesGather", ty := .bool, fixedArg := some (.bool true) },
                { name := "ramMb", ty := .int, fixedArg := some (.int 320) },
                { name := "ctxLen", ty := .int, fixedArg := some (.int 256) },
                { name := "nAcc", ty := .int, fixedArg := some (.int 6) },
                { name := "maxCtx", ty := .int, fixedArg := some (.int 2048) } ],
            guards :=
              [ (v "M").ge (.int 1), (v "M").le (.int 8),
                (v "Ld").ge (.int 1), (v "Ld").le (.int 8),
                .disj [(v "Bd").eq (.int 4), (v "Bd").eq (.int 8), (v "Bd").eq (.int 16)],
                (v "ramMb").ge (.int 1), (v "ctxLen").ge (.int 0),
                (v "nAcc").ge (.int 1), (v "maxCtx").ge (.int 64) ],
            postGuardLets :=
              [ ("slidingMaskBad", (v "isSliding").and ((v "applyCausalMask").not)),
                ("treePathStale", (v "treeBranchWon").and ((v "useAccNodesGather").not)),
                ("ramOob", (v "ramMb").gt (.int 384)),
                ("kvOob", (((v "ctxLen").add (v "nAcc")).add (v "Bd")).gt (v "maxCtx")),
                ("bad", .disj [v "slidingMaskBad", v "treePathStale", v "ramOob", v "kvOob"]) ],
            updates :=
              [ ("lastChosenB", .ite (v "bad") (.int 1) (v "Bd")),
                ("dflashRealCkptViolations",
                  .ite (v "bad") ((v "dflashRealCkptViolations").add (.int 1))
                    (v "dflashRealCkptViolations")) ] } ])
      (QntSpec.addVars
        [ { name := "dflashRealCkptViolations", ty := .int, init := .int 0 } ]))

def runsLayer : QntSpec.Mixin :=
  QntSpec.addRuns
    [ { name := "testDflashParallelBlockAndNativeMtpAdmitted",
        steps :=
          [ .call "stepDflashAndNativeMtpWave" [.int 8, .int 128, .int 2048, .int 64, .int 3, .int 4, .bool true],
            .call "stepDflashAndNativeMtpWave" [.int 16, .int 512, .int 2048, .int 96, .int 7, .int 5, .bool true],
            .expect (.conj [v "invAll", v "invDflashAndNativeMtpSafe", (v "lastChosenB").eq (.int 16)]) ] },
      { name := "testNegMutantDflashRamOrKvOverflowCaught",
        steps :=
          [ .call "stepDflashAndNativeMtpWave" [.int 16, .int 2040, .int 2048, .int 64, .int 4, .int 2, .bool true],
            .expect (.conj [(v "invDflashAndNativeMtpSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantNativeMtpRopeDriftCaught",
        steps :=
          [ .call "stepDflashAndNativeMtpWave" [.int 8, .int 64, .int 2048, .int 64, .int 2, .int 3, .bool false],
            .expect (.conj [(v "invDflashAndNativeMtpSafe").not, (v "invAll").not]) ] },
      { name := "testDflashCoalescedHd256AndCartridgeRollbackAdmitted",
        steps :=
          [ .call "stepDflashCoalescedTreeAndCartridgeSync"
              [.int 16, .int 256, .int 256, .int 512, .int 128, .bool true, .int 6, .int 2048],
            .call "stepDflashCoalescedTreeAndCartridgeSync"
              [.int 8, .int 128, .int 256, .int 64, .int 64, .bool true, .int 4, .int 2048],
            .expect (.conj [v "invAll", v "invDflashCoalescedTreeAndRollbackSafe"]) ] },
      { name := "testNegMutantDflashHd256TruncatedAt128Caught",
        steps :=
          [ .call "stepDflashCoalescedTreeAndCartridgeSync"
              [.int 16, .int 256, .int 128, .int 64, .int 64, .bool true, .int 4, .int 2048],
            .expect (.conj [(v "invDflashCoalescedTreeAndRollbackSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantDflashStaleCtxAfterCartridgeRollbackCaught",
        steps :=
          [ .call "stepDflashCoalescedTreeAndCartridgeSync"
              [.int 8, .int 256, .int 256, .int 512, .int 128, .bool false, .int 4, .int 2048],
            .expect (.conj [(v "invDflashCoalescedTreeAndRollbackSafe").not, (v "invAll").not]) ] },
      { name := "testDflashRealCheckpointMTapAndTreePathAdmitted",
        steps :=
          [ .call "stepDflashRealCkptMTapSlidingAndTreePath"
              [.int 6, .int 5, .int 16, .bool true, .bool true, .bool true, .bool true, .int 240, .int 128, .int 6, .int 2048],
            .call "stepDflashRealCkptMTapSlidingAndTreePath"
              [.int 8, .int 6, .int 16, .bool false, .bool true, .bool true, .bool true, .int 340, .int 256, .int 7, .int 2048],
            .expect (.conj [v "invAll", v "invDflashRealCheckpointMTapSlidingSafe"]) ] },
      { name := "testNegMutantDflashSlidingLayerMissingCausalMaskCaught",
        steps :=
          [ .call "stepDflashRealCkptMTapSlidingAndTreePath"
              [.int 8, .int 6, .int 16, .bool true, .bool false, .bool false, .bool true, .int 340, .int 128, .int 4, .int 2048],
            .expect (.conj [(v "invDflashRealCheckpointMTapSlidingSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantDflashTreePathStaleLinearRowGatherCaught",
        steps :=
          [ .call "stepDflashRealCkptMTapSlidingAndTreePath"
              [.int 6, .int 5, .int 16, .bool true, .bool true, .bool true, .bool false, .int 240, .int 128, .int 4, .int 2048],
            .expect (.conj [(v "invDflashRealCheckpointMTapSlidingSafe").not, (v "invAll").not]) ] },
      { name := "testNegMutantDflashRealCkptRamOverflowCaught",
        steps :=
          [ .call "stepDflashRealCkptMTapSlidingAndTreePath"
              [.int 8, .int 6, .int 16, .bool true, .bool true, .bool false, .bool true, .int 512, .int 128, .int 4, .int 2048],
            .expect (.conj [(v "invDflashRealCheckpointMTapSlidingSafe").not, (v "invAll").not]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack [runsLayer, dflashRealCkptMTapLayer, dflashCoalescedRollbackLayer, dflashMtpWaveLayer]
    (QntSpec.empty "dflash_block_diffusion_and_tree_spec")

/-! ## 2. Oracle-Preserving Red-Team Delta Mutants -/

def neg1MtpBonusRopeDrift : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_mtp_bonus_rope_drift"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepDflashAndNativeMtpWave" fun act =>
        { act with
          params := act.params.map fun p =>
            if p.name == "syncedBonus" then { p with fixedArg := some (.bool false) } else p } ]

def neg2StaleCartridgeRollback : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_stale_cartridge_rollback"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepDflashCoalescedTreeAndCartridgeSync" fun act =>
        { act with
          params := act.params.map fun p =>
            if p.name == "rollbackApplied" then { p with fixedArg := some (.bool false) } else p } ]

def neg3SlidingMissingCausalMask : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_sliding_missing_causal_mask"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "stepDflashRealCkptMTapSlidingAndTreePath" fun act =>
        { act with
          params := act.params.map fun p =>
            if p.name == "applyCausalMask" then { p with fixedArg := some (.bool false) } else p } ]

theorem neg1_preserves_oracle :
    neg1MtpBonusRopeDrift.vars = positiveSpec.vars ∧
    neg1MtpBonusRopeDrift.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.overrideAction_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/shannon-entropy-bpat/dflash_block_diffusion_and_tree_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/DflashBlockDiffusionTreeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1MtpBonusRopeDrift, neg2StaleCartridgeRollback, neg3SlidingMissingCausalMask]
  deltaBase := some "dflash_block_diffusion_and_tree_base"

end Kontinuum.QuintProjection.DflashBlockDiffusionTree
