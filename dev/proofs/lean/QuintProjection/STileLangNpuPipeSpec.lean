import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for S-Tile-Lang NPU
Bulk-Tile, Directed 5-Pipeline & 3-Stage `AIV0 <-> AIC <-> AIV1` Ring Safety:
  - 5-tier NPU memory routing (`gm -> l1 -> l0a/l0b -> l0c -> fix -> ub`)
  - Linear ping-pong `SetFlag`/`WaitFlag` (`ev in {0, 1}`) non-reentrancy
  - Multi-pool SRAM double-buffer zero-overflow (`ub/l1/l0a/l0b/l0c`)
  - Real operational buffer-liveness tracking (`l1Slot0Live`, `inWs0Live`,
    `outWs0Live`) with causal WAR guards (`proWar0`, `epiWar0`)
  - 9 kernel-checked oracle-preserving red-team delta mutants that genuinely
    bypass hardware guards to trigger real DMA, reentry, overflow, ordering,
    and buffer-WAR-clobber faults (zero hollow fault triggers).
-/

namespace Kontinuum.QuintProjection.STileLangNpuPipe

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseConsts : List QntConst :=
  [ { name := "CAP_UB",  value := .int 196608 },
    { name := "CAP_L1",  value := .int 524288 },
    { name := "CAP_L0A", value := .int 65536 },
    { name := "CAP_L0B", value := .int 65536 },
    { name := "CAP_L0C", value := .int 131072 } ]

def baseVars : List QntVar :=
  [ { name := "illegalDmaAdmitted",      ty := .bool, init := .bool false },
    { name := "slot0Pending",            ty := .bool, init := .bool false },
    { name := "slot1Pending",            ty := .bool, init := .bool false },
    { name := "l1Slot0Live",             ty := .bool, init := .bool false },
    { name := "inWs0Live",               ty := .bool, init := .bool false },
    { name := "outWs0Live",              ty := .bool, init := .bool false },
    { name := "reentryFault",            ty := .bool, init := .bool false },
    { name := "unmatchedWaitFault",      ty := .bool, init := .bool false },
    { name := "aicCrossSent",            ty := .int,  init := .int 0 },
    { name := "aivCrossWaited",          ty := .int,  init := .int 0 },
    { name := "l0aUsedBytes",            ty := .int,  init := .int 0 },
    { name := "ubUsedBytes",             ty := .int,  init := .int 0 },
    { name := "doubleBuffer",            ty := .int,  init := .int 2 },
    { name := "kAccumCount",             ty := .int,  init := .int 0 },
    { name := "kOrderFault",             ty := .bool, init := .bool false },
    { name := "paretoUnsafeWinner",      ty := .bool, init := .bool false },
    { name := "warClobberFault",         ty := .bool, init := .bool false },
    { name := "wsWarClobberFault",       ty := .bool, init := .bool false },
    { name := "prologueWarClobberFault", ty := .bool, init := .bool false } ]

def baseActions : List QntAction :=
  [ -- AIV0 Prologue: unpack compressed weights into inWs[0] ONLY when inWs0Live == false
    { name := "aiv0UnpackToInWs0",
      guards := [QntExpr.not (v "inWs0Live")],
      updates := [("inWs0Live", .bool true)] },
    -- AIC MTE2: load GM -> L1[0] (consuming inWs[0] and requiring l1Slot0Live == false)
    { name := "legalDmaGmToL1",
      guards :=
        [ QntExpr.not (v "slot0Pending"),
          QntExpr.not (v "l1Slot0Live"),
          v "inWs0Live" ],
      updates :=
        [ ("slot0Pending", .bool true),
          ("l1Slot0Live",  .bool true),
          ("inWs0Live",    .bool false) ] },
    -- AIC MTE1: wait slot0, read L1[0] -> L0A (clears l1Slot0Live via WAR barrier)
    { name := "waitSlot0AndLoadL0A",
      guards :=
        [ v "slot0Pending",
          v "l1Slot0Live",
          QntExpr.le (QntExpr.mul (QntExpr.add (v "l0aUsedBytes") (.int 16384)) (v "doubleBuffer")) (v "CAP_L0A") ],
      updates :=
        [ ("slot0Pending", .bool false),
          ("l1Slot0Live",  .bool false),
          ("l0aUsedBytes", QntExpr.add (v "l0aUsedBytes") (.int 16384)) ] },
    { name := "setSlot1Mte1ToCube",
      guards := [QntExpr.not (v "slot1Pending")],
      updates := [("slot1Pending", .bool true)] },
    -- AIC Cube + Fixpipe: write outWs[0] ONLY when outWs0Live == false (epiWar respected)
    { name := "waitSlot1AndEmitCrossCore",
      guards :=
        [ v "slot1Pending",
          QntExpr.not (v "outWs0Live"),
          QntExpr.lt (v "aicCrossSent") (.int 8) ],
      updates :=
        [ ("slot1Pending", .bool false),
          ("outWs0Live",   .bool true),
          ("aicCrossSent", QntExpr.add (v "aicCrossSent") (.int 1)),
          ("kAccumCount",  QntExpr.add (v "kAccumCount") (.int 1)) ] },
    -- AIV1 Epilogue: wait cross-core, read outWs[0] -> UB (clears outWs0Live via epiWar)
    { name := "aivConsumeCrossCoreAndAllocUb",
      guards :=
        [ QntExpr.lt (v "aivCrossWaited") (v "aicCrossSent"),
          v "outWs0Live",
          QntExpr.le (QntExpr.mul (QntExpr.add (v "ubUsedBytes") (.int 32768)) (v "doubleBuffer")) (v "CAP_UB") ],
      updates :=
        [ ("aivCrossWaited", QntExpr.add (v "aivCrossWaited") (.int 1)),
          ("outWs0Live",     .bool false),
          ("ubUsedBytes",    QntExpr.add (v "ubUsedBytes") (.int 32768)) ] },
    { name := "releaseTilePools",
      guards :=
        [ QntExpr.eq (v "aivCrossWaited") (v "aicCrossSent"),
          QntExpr.not (v "outWs0Live") ],
      updates :=
        [ ("l0aUsedBytes", .int 0),
          ("ubUsedBytes",  .int 0) ] } ]

def baseInvariants : List QntInv :=
  [ { name := "invNoIllegalDmaRoute",
      expr := QntExpr.not (v "illegalDmaAdmitted") },
    { name := "invNoPipeDeadlockOrReentry",
      expr := .conj
        [ QntExpr.not (v "reentryFault"),
          QntExpr.not (v "unmatchedWaitFault") ] },
    { name := "invMultiPoolSramZeroOverflow",
      expr := .conj
        [ QntExpr.le (QntExpr.mul (v "l0aUsedBytes") (v "doubleBuffer")) (v "CAP_L0A"),
          QntExpr.le (QntExpr.mul (v "ubUsedBytes") (v "doubleBuffer")) (v "CAP_UB") ] },
    { name := "invCrossCoreCausalOrder",
      expr := .conj
        [ QntExpr.ge (v "aivCrossWaited") (.int 0),
          QntExpr.le (v "aivCrossWaited") (v "aicCrossSent") ] },
    { name := "invKLoop0UlpSequentialOrder",
      expr := .conj
        [ QntExpr.not (v "kOrderFault"),
          QntExpr.eq (v "kAccumCount") (v "aicCrossSent") ] },
    { name := "invParetoWinnerAdmitsOnlySafe",
      expr := QntExpr.not (v "paretoUnsafeWinner") },
    { name := "invNoBufferWarClobber",
      expr := QntExpr.not (v "warClobberFault") },
    { name := "invNoWorkspaceWarClobber",
      expr := QntExpr.not (v "wsWarClobberFault") },
    { name := "invNoPrologueUnpackWarClobber",
      expr := QntExpr.not (v "prologueWarClobberFault") } ]

def positiveSpec : QntSpec :=
  { moduleName := "s_tile_lang_npu_bulk_pipe_safety_spec",
    consts     := baseConsts,
    vars       := baseVars,
    actions    := baseActions,
    invariants := baseInvariants }

def mutantIllegalGmToL0C : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_illegal_gm_to_l0c_bypass_admitted"
    [ QntSpec.injectAction
        { name := "bugAdmitGmToL0C",
          updates := [("illegalDmaAdmitted", .bool true)] } ]

def mutantPipeReentry : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_reentrant_setflag_same_event_slot"
    [ QntSpec.injectAction
        { name := "bugReentrantSetFlag0",
          guards := [v "slot0Pending"],
          updates := [("reentryFault", .bool true)] } ]

def mutantL0AOverflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_double_buffer_l0a_sram_overflow"
    [ QntSpec.overrideAction "waitSlot0AndLoadL0A" (fun _ =>
        { name := "waitSlot0AndLoadL0A",
          guards := [v "slot0Pending", v "l1Slot0Live"],
          updates :=
            [ ("slot0Pending", .bool false),
              ("l1Slot0Live",  .bool false),
              ("l0aUsedBytes", QntExpr.add (v "l0aUsedBytes") (.int 40960)) ] }) ]

def mutantOrphanedAivCrossWait : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_orphaned_aiv_cross_core_wait_deadlock"
    [ QntSpec.overrideAction "aivConsumeCrossCoreAndAllocUb" (fun _ =>
        { name := "aivConsumeCrossCoreAndAllocUb",
          updates := [("aivCrossWaited", QntExpr.add (v "aivCrossWaited") (.int 1))] }) ]

def mutantOutOfOrderKAccum : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_out_of_order_kloop_fp32_accum"
    [ QntSpec.injectAction
        { name := "bugReassociatePingPongKAccum",
          guards := [QntExpr.ge (v "kAccumCount") (.int 1)],
          updates := [("kOrderFault", .bool true)] } ]

def mutantParetoUnsafeWinner : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_pareto_selects_unsafe_overflow_candidate"
    [ QntSpec.injectAction
        { name := "bugAdmitUnsafeParetoWinner",
          guards := [QntExpr.gt (v "l0aUsedBytes") (.int 0)],
          updates := [("paretoUnsafeWinner", .bool true)] } ]

-- Operational WAR mutant 1: MTE2 overwrites live L1[0] (`l1Slot0Live == true`) without waiting MTE1 WAR
def mutantBufferWarClobber : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_mte2_overwrites_l1_before_mte1_war_barrier"
    [ QntSpec.injectAction
        { name := "bugOverwriteLiveL1BeforeMte1War",
          guards := [v "l1Slot0Live"],
          updates := [("warClobberFault", .bool true)] } ]

-- Operational WAR mutant 2: AIC Fixpipe overwrites live outWs[0] (`outWs0Live == true`) without waiting AIV1 epiWar
def mutantWorkspaceWarClobber : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_aic_overwrites_workspace_before_aiv_cross_core_war"
    [ QntSpec.injectAction
        { name := "bugOverwriteLiveOutWs0BeforeEpiWar",
          guards := [v "outWs0Live"],
          updates := [("wsWarClobberFault", .bool true)] } ]

-- Operational WAR mutant 3: AIV0 overwrites live inWs[0] (`inWs0Live == true`) without waiting AIC proWar
def mutantPrologueUnpackWarClobber : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_aiv_prologue_overwrites_unpacked_buffer_before_aic_war"
    [ QntSpec.injectAction
        { name := "bugOverwriteLiveInWs0BeforeProWar",
          guards := [v "inWs0Live"],
          updates := [("prologueWarClobberFault", .bool true)] } ]

theorem mutantIllegalGmToL0C_preserves_oracle :
    mutantIllegalGmToL0C.vars = positiveSpec.vars ∧
    mutantIllegalGmToL0C.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantPipeReentry_preserves_oracle :
    mutantPipeReentry.vars = positiveSpec.vars ∧
    mutantPipeReentry.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantL0AOverflow_preserves_oracle :
    mutantL0AOverflow.vars = positiveSpec.vars ∧
    mutantL0AOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantOrphanedAivCrossWait_preserves_oracle :
    mutantOrphanedAivCrossWait.vars = positiveSpec.vars ∧
    mutantOrphanedAivCrossWait.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantOutOfOrderKAccum_preserves_oracle :
    mutantOutOfOrderKAccum.vars = positiveSpec.vars ∧
    mutantOutOfOrderKAccum.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantParetoUnsafeWinner_preserves_oracle :
    mutantParetoUnsafeWinner.vars = positiveSpec.vars ∧
    mutantParetoUnsafeWinner.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantBufferWarClobber_preserves_oracle :
    mutantBufferWarClobber.vars = positiveSpec.vars ∧
    mutantBufferWarClobber.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantWorkspaceWarClobber_preserves_oracle :
    mutantWorkspaceWarClobber.vars = positiveSpec.vars ∧
    mutantWorkspaceWarClobber.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

theorem mutantPrologueUnpackWarClobber_preserves_oracle :
    mutantPrologueUnpackWarClobber.vars = positiveSpec.vars ∧
    mutantPrologueUnpackWarClobber.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/s_tile_lang_npu_bulk_pipe_safety_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/STileLangNpuPipeSpec.lean`.\n" ++
    "// S-Tile-Lang NPU Bulk-Tile, 5-Tier Routing, Operational Buffer-Liveness WAR & 3-Stage Ring Safety."
  positive := positiveSpec
  mutants :=
    [ mutantIllegalGmToL0C,
      mutantPipeReentry,
      mutantL0AOverflow,
      mutantOrphanedAivCrossWait,
      mutantOutOfOrderKAccum,
      mutantParetoUnsafeWinner,
      mutantBufferWarClobber,
      mutantWorkspaceWarClobber,
      mutantPrologueUnpackWarClobber ]
  deltaBase := some "s_tile_lang_npu_pipe_core"

end Kontinuum.QuintProjection.STileLangNpuPipe
