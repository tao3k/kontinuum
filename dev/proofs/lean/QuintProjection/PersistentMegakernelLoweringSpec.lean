import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Homomorphic `BoundedQuintProjection` (`LeanPoo.Proof.Protocol` + `LeanPoo.Quint`)
for Persistent Megakernel VM Multi-Op Subgraph Lowering, Hardware-Parametric
Resident Occupancy, and Self-Resetting Atomic Work-Stealing Ring Safety.

Unifies:
1. Unbounded Lean 4 `Protocol` safety proof (`megakernel_unbounded_trace_sound`)
   over arbitrary `(computeUnits, kRes, s1Tiles, s2Tiles)` proving resident
   occupancy clamping, strict 3-stage DAG barrier ordering, and dispatch collapse.
2. Bounded Quint state machine (`persistent_megakernel_lowering.qnt`) with 4
   kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`),
   plus companion `.extension` test suite (`persistent_megakernel_lowering_adversarial.qnt`).
-/

namespace Kontinuum.QuintProjection.PersistentMegakernelLowering

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` & Trace Soundness -/

structure MegakernelState where
  computeUnits : Nat
  kRes : Nat
  activeTgs : Nat
  stage0Done : Nat
  totalStage1Tiles : Nat
  stage1Cursor : Nat
  stage1Done : Nat
  totalStage2Tiles : Nat
  stage2Cursor : Nat
  stage2Done : Nat
  exitArrived : Nat
  ctrlResetCount : Nat
  lastOpsCollapsed : Nat
  lastDispatchesEmitted : Nat

inductive MegakernelEffect where
  | launch (ops s1Tiles s2Tiles : Nat) (admitted : Bool)
  | completeStage0
  | stealStage1
  | stealStage2
  | exitWorker

def residentWorkersNat (cu kr maxTiles : Nat) : Nat :=
  let cap := cu * kr
  if maxTiles = 0 then 0 else min cap maxTiles

def megakernelInv (s : MegakernelState) : Prop :=
  s.activeTgs ≤ s.computeUnits * s.kRes ∧
  s.stage1Done ≤ s.totalStage1Tiles ∧
  s.stage2Done ≤ s.totalStage2Tiles ∧
  (s.stage1Done > 0 → s.stage0Done = 1) ∧
  (s.stage2Done > 0 → s.stage0Done = 1 ∧ s.stage1Done = s.totalStage1Tiles) ∧
  (s.exitArrived > 0 →
    s.stage0Done = 1 ∧ s.stage1Done = s.totalStage1Tiles ∧ s.stage2Done = s.totalStage2Tiles) ∧
  (s.lastOpsCollapsed > 0 → s.lastDispatchesEmitted = 1 ∧ s.lastOpsCollapsed ≥ 3)

def megakernelAuth (s : MegakernelState) : MegakernelEffect → Prop
  | .launch ops s1Tiles _ _ => s.activeTgs = 0 ∧ s1Tiles > 0 ∧ ops ≥ 3
  | .completeStage0 => s.activeTgs > 0 ∧ s.stage0Done = 0
  | .stealStage1 =>
      s.activeTgs > 0 ∧ s.stage0Done = 1 ∧ s.stage1Done < s.totalStage1Tiles
  | .stealStage2 =>
      s.activeTgs > 0 ∧ s.stage0Done = 1 ∧
      s.stage1Done = s.totalStage1Tiles ∧ s.stage2Done < s.totalStage2Tiles
  | .exitWorker =>
      s.activeTgs > 0 ∧ s.stage0Done = 1 ∧
      s.stage1Done = s.totalStage1Tiles ∧ s.stage2Done = s.totalStage2Tiles ∧
      s.exitArrived < s.activeTgs

def megakernelNext (s : MegakernelState) : MegakernelEffect → MegakernelState
  | .launch ops s1Tiles s2Tiles admitted =>
      let maxT := max s1Tiles s2Tiles
      let tgs := if admitted then residentWorkersNat s.computeUnits s.kRes maxT else 0
      { s with
        activeTgs := tgs
        stage0Done := 0
        totalStage1Tiles := if admitted then s1Tiles else 0
        stage1Cursor := 0
        stage1Done := 0
        totalStage2Tiles := if admitted then s2Tiles else 0
        stage2Cursor := 0
        stage2Done := 0
        exitArrived := 0
        lastOpsCollapsed := if admitted then ops else 0
        lastDispatchesEmitted := if admitted then 1 else ops }
  | .completeStage0 => { s with stage0Done := 1 }
  | .stealStage1 => { s with stage1Cursor := s.stage1Cursor + 1, stage1Done := s.stage1Done + 1 }
  | .stealStage2 => { s with stage2Cursor := s.stage2Cursor + 1, stage2Done := s.stage2Done + 1 }
  | .exitWorker =>
      let nextExit := s.exitArrived + 1
      if nextExit = s.activeTgs then
        { s with
          activeTgs := 0, stage0Done := 0,
          totalStage1Tiles := 0, stage1Cursor := 0, stage1Done := 0,
          totalStage2Tiles := 0, stage2Cursor := 0, stage2Done := 0,
          exitArrived := 0, ctrlResetCount := s.ctrlResetCount + 1 }
      else
        { s with exitArrived := nextExit }

private theorem residentWorkersNat_le_cap (cu kr maxTiles : Nat) :
    residentWorkersNat cu kr maxTiles ≤ cu * kr := by
  unfold residentWorkersNat
  split
  · exact Nat.zero_le _
  · exact Nat.min_le_left _ _

@[instance_reducible] def megakernelProtocol : Protocol MegakernelState MegakernelEffect where
  inv := megakernelInv
  authorized := megakernelAuth
  transition := fun s e s' => s' = megakernelNext s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hOcc, hS1, hS2, hD1, hD2, hEx, hCol⟩
    cases e with
    | launch ops s1Tiles s2Tiles admitted =>
        rcases hAuth with ⟨_, _, hOps⟩
        cases admitted
        · refine ⟨Nat.zero_le _, Nat.zero_le _, Nat.zero_le _, ?_, ?_, ?_, ?_⟩
          · intro h; cases h
          · intro h; cases h
          · intro h; cases h
          · intro h; cases h
        · refine ⟨residentWorkersNat_le_cap _ _ _, Nat.zero_le _, Nat.zero_le _, ?_, ?_, ?_, ?_⟩
          · intro h; cases h
          · intro h; cases h
          · intro h; cases h
          · intro _; exact ⟨rfl, hOps⟩
    | completeStage0 =>
        refine ⟨hOcc, hS1, hS2, ?_, ?_, ?_, hCol⟩
        · intro _; rfl
        · intro h; exact ⟨rfl, (hD2 h).2⟩
        · intro h; exact ⟨rfl, (hEx h).2.1, (hEx h).2.2⟩
    | stealStage1 =>
        rcases hAuth with ⟨_, hS0, hLt1⟩
        refine ⟨hOcc, Nat.succ_le_of_lt hLt1, hS2, ?_, ?_, ?_, hCol⟩
        · intro _; exact hS0
        · intro h2
          have hEq := (hD2 h2).2
          omega
        · intro hE
          have hEq := (hEx hE).2.1
          omega
    | stealStage2 =>
        rcases hAuth with ⟨_, hS0, hEq1, hLt2⟩
        refine ⟨hOcc, hS1, Nat.succ_le_of_lt hLt2, hD1, ?_, ?_, hCol⟩
        · intro _; exact ⟨hS0, hEq1⟩
        · intro hE
          have hEq := (hEx hE).2.2
          omega
    | exitWorker =>
        rcases hAuth with ⟨_, hS0, hEq1, hEq2, _⟩
        dsimp [megakernelNext]
        split
        · refine ⟨Nat.zero_le _, Nat.zero_le _, Nat.zero_le _, ?_, ?_, ?_, hCol⟩
          · intro h; cases h
          · intro h; cases h
          · intro h; cases h
        · refine ⟨hOcc, hS1, hS2, hD1, hD2, ?_, hCol⟩
          intro _; exact ⟨hS0, hEq1, hEq2⟩

theorem megakernel_unbounded_trace_sound
    {s0 s1 : MegakernelState} {tr : List MegakernelEffect}
    (hInit : megakernelProtocol.inv s0)
    (hTr : AuthorizedTrace megakernelProtocol.toEffectSystem s0 tr s1) :
    megakernelProtocol.inv s1 :=
  megakernelProtocol.trace_sound hInit hTr

/-! ## 2. Bounded `LeanPoo.Quint` Specification & Red-Team Mutants -/

def baseConsts : List QntConst :=
  [ { name := "MAX_POD_BUFS", value := .int 12 },
    { name := "MAX_REGS_PER_THREAD", value := .int 56 },
    { name := "QUANT_Q4_0", value := .int 2 },
    { name := "QUANT_Q8_0", value := .int 8 },
    { name := "KIND_FFN3", value := .int 1 },
    { name := "KIND_FFN4", value := .int 2 },
    { name := "KIND_QKV4", value := .int 3 },
    { name := "KIND_FFN_CHAIN2", value := .int 4 } ]

def baseVars : List QntVar :=
  [ { name := "computeUnits", ty := .int, init := .int 19 },
    { name := "kRes", ty := .int, init := .int 2 },
    { name := "activeTgs", ty := .int, init := .int 0 },
    { name := "stage0Done", ty := .int, init := .int 0 },
    { name := "totalStage1Tiles", ty := .int, init := .int 0 },
    { name := "stage1Cursor", ty := .int, init := .int 0 },
    { name := "stage1Done", ty := .int, init := .int 0 },
    { name := "totalStage2Tiles", ty := .int, init := .int 0 },
    { name := "stage2Cursor", ty := .int, init := .int 0 },
    { name := "stage2Done", ty := .int, init := .int 0 },
    { name := "exitArrived", ty := .int, init := .int 0 },
    { name := "ctrlResetCount", ty := .int, init := .int 0 },
    { name := "lastOpsCollapsed", ty := .int, init := .int 0 },
    { name := "lastDispatchesEmitted", ty := .int, init := .int 0 },
    { name := "occupancyViolationCount", ty := .int, init := .int 0 },
    { name := "regSpillViolationCount", ty := .int, init := .int 0 },
    { name := "chainDtypeViolationCount", ty := .int, init := .int 0 },
    { name := "prematureResetCount", ty := .int, init := .int 0 } ]

def basePureDefs : List QntPureDef :=
  [ { name := "opsConsumed",
      params := [("kind", .int)],
      retTy := .int,
      body :=
        QntExpr.ite (QntExpr.eq (v "kind") (v "KIND_FFN3")) (.int 3)
          (QntExpr.ite (QntExpr.eq (v "kind") (v "KIND_FFN4")) (.int 4)
            (QntExpr.ite (QntExpr.eq (v "kind") (v "KIND_QKV4")) (.int 4) (.int 8))) },
    { name := "bufsRequired",
      params := [("kind", .int)],
      retTy := .int,
      body :=
        QntExpr.ite (QntExpr.eq (v "kind") (v "KIND_FFN3")) (.int 8)
          (QntExpr.ite (QntExpr.eq (v "kind") (v "KIND_FFN4")) (.int 8)
            (QntExpr.ite (QntExpr.eq (v "kind") (v "KIND_QKV4")) (.int 10) (.int 12))) },
    { name := "vmSubgraphAdmitted",
      params :=
        [ ("kind", .int), ("batch", .int), ("hiddenDim", .int), ("ffnDim", .int),
          ("wDtype", .int), ("chainOk", .bool), ("aliasOk", .bool),
          ("cu", .int), ("kr", .int), ("regs", .int) ],
      retTy := .bool,
      body := .conj
        [ QntExpr.eq (v "batch") (.int 1),
          QntExpr.gt (v "hiddenDim") (.int 0),
          QntExpr.eq (QntExpr.mod (v "hiddenDim") (.int 32)) (.int 0),
          QntExpr.gt (v "ffnDim") (.int 0),
          QntExpr.eq (QntExpr.mod (v "ffnDim") (.int 32)) (.int 0),
          QntExpr.eq (v "wDtype") (v "QUANT_Q4_0"),
          v "chainOk",
          v "aliasOk",
          QntExpr.gt (v "cu") (.int 0),
          QntExpr.gt (v "kr") (.int 0),
          QntExpr.le (v "regs") (v "MAX_REGS_PER_THREAD"),
          QntExpr.le (.call "bufsRequired" [v "kind"]) (v "MAX_POD_BUFS") ] },
    { name := "residentWorkers",
      params := [("cu", .int), ("kr", .int), ("maxTiles", .int)],
      retTy := .int,
      body := .letIn "cap" (QntExpr.mul (v "cu") (v "kr"))
        (QntExpr.ite (QntExpr.le (v "maxTiles") (.int 0)) (.int 0)
          (QntExpr.ite (QntExpr.lt (v "cap") (v "maxTiles")) (v "cap") (v "maxTiles"))) } ]

def actLaunch : QntAction where
  name := "launchPersistentSubgraph"
  params :=
    [ { name := "kind", ty := .int },
      { name := "batch", ty := .int },
      { name := "hiddenDim", ty := .int },
      { name := "ffnDim", ty := .int },
      { name := "wDtype", ty := .int },
      { name := "chainOk", ty := .bool },
      { name := "aliasOk", ty := .bool },
      { name := "regs", ty := .int },
      { name := "s1Tiles", ty := .int },
      { name := "s2Tiles", ty := .int } ]
  lets :=
    [ ("ok", .call "vmSubgraphAdmitted"
        [ v "kind", v "batch", v "hiddenDim", v "ffnDim", v "wDtype",
          v "chainOk", v "aliasOk", v "computeUnits", v "kRes", v "regs" ]),
      ("maxT", QntExpr.ite (QntExpr.ge (v "s1Tiles") (v "s2Tiles")) (v "s1Tiles") (v "s2Tiles")),
      ("tgs", QntExpr.ite (v "ok") (.call "residentWorkers" [v "computeUnits", v "kRes", v "maxT"]) (.int 0)) ]
  guards :=
    [ QntExpr.eq (v "activeTgs") (.int 0),
      QntExpr.gt (v "s1Tiles") (.int 0),
      QntExpr.ge (v "s2Tiles") (.int 0) ]
  updates :=
    [ ("activeTgs", v "tgs"),
      ("stage0Done", .int 0),
      ("totalStage1Tiles", QntExpr.ite (v "ok") (v "s1Tiles") (.int 0)),
      ("stage1Cursor", .int 0),
      ("stage1Done", .int 0),
      ("totalStage2Tiles", QntExpr.ite (v "ok") (v "s2Tiles") (.int 0)),
      ("stage2Cursor", .int 0),
      ("stage2Done", .int 0),
      ("exitArrived", .int 0),
      ("lastOpsCollapsed", QntExpr.ite (v "ok") (.call "opsConsumed" [v "kind"]) (.int 0)),
      ("lastDispatchesEmitted", QntExpr.ite (v "ok") (.int 1) (.call "opsConsumed" [v "kind"])) ]
  includeInStep := false

def actCompleteStage0 : QntAction where
  name := "completeStage0Norm"
  guards := [QntExpr.gt (v "activeTgs") (.int 0), QntExpr.eq (v "stage0Done") (.int 0)]
  updates := [("stage0Done", .int 1)]

def actStealStage1 : QntAction where
  name := "stealStage1Tile"
  guards :=
    [ QntExpr.gt (v "activeTgs") (.int 0),
      QntExpr.eq (v "stage0Done") (.int 1),
      QntExpr.lt (v "stage1Cursor") (v "totalStage1Tiles") ]
  updates :=
    [ ("stage1Cursor", QntExpr.add (v "stage1Cursor") (.int 1)),
      ("stage1Done", QntExpr.add (v "stage1Done") (.int 1)) ]

def actStealStage2 : QntAction where
  name := "stealStage2Tile"
  guards :=
    [ QntExpr.gt (v "activeTgs") (.int 0),
      QntExpr.eq (v "stage0Done") (.int 1),
      QntExpr.eq (v "stage1Done") (v "totalStage1Tiles"),
      QntExpr.lt (v "stage2Cursor") (v "totalStage2Tiles") ]
  updates :=
    [ ("stage2Cursor", QntExpr.add (v "stage2Cursor") (.int 1)),
      ("stage2Done", QntExpr.add (v "stage2Done") (.int 1)) ]

def actExitWorker : QntAction where
  name := "exitWorkerAndMaybeSelfReset"
  lets :=
    [ ("nextExit", QntExpr.add (v "exitArrived") (.int 1)),
      ("isLast", QntExpr.eq (v "nextExit") (v "activeTgs")) ]
  guards :=
    [ QntExpr.gt (v "activeTgs") (.int 0),
      QntExpr.eq (v "stage0Done") (.int 1),
      QntExpr.eq (v "stage1Done") (v "totalStage1Tiles"),
      QntExpr.eq (v "stage2Done") (v "totalStage2Tiles"),
      QntExpr.lt (v "exitArrived") (v "activeTgs") ]
  updates :=
    [ ("activeTgs", QntExpr.ite (v "isLast") (.int 0) (v "activeTgs")),
      ("stage0Done", QntExpr.ite (v "isLast") (.int 0) (v "stage0Done")),
      ("totalStage1Tiles", QntExpr.ite (v "isLast") (.int 0) (v "totalStage1Tiles")),
      ("stage1Cursor", QntExpr.ite (v "isLast") (.int 0) (v "stage1Cursor")),
      ("stage1Done", QntExpr.ite (v "isLast") (.int 0) (v "stage1Done")),
      ("totalStage2Tiles", QntExpr.ite (v "isLast") (.int 0) (v "totalStage2Tiles")),
      ("stage2Cursor", QntExpr.ite (v "isLast") (.int 0) (v "stage2Cursor")),
      ("stage2Done", QntExpr.ite (v "isLast") (.int 0) (v "stage2Done")),
      ("exitArrived", QntExpr.ite (v "isLast") (.int 0) (v "nextExit")),
      ("ctrlResetCount", QntExpr.ite (v "isLast") (QntExpr.add (v "ctrlResetCount") (.int 1)) (v "ctrlResetCount")) ]

def launchStepCalls : List QntExpr :=
  [ .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q4_0", .bool true, .bool true, .int 48, .int 512, .int 128],
    .call "launchPersistentSubgraph" [v "KIND_QKV4", .int 1, .int 2048, .int 2048, v "QUANT_Q4_0", .bool true, .bool true, .int 44, .int 192, .int 0],
    .call "launchPersistentSubgraph" [v "KIND_FFN_CHAIN2", .int 1, .int 1024, .int 4096, v "QUANT_Q4_0", .bool true, .bool true, .int 52, .int 256, .int 64],
    .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 2, .int 2048, .int 8192, v "QUANT_Q4_0", .bool true, .bool true, .int 48, .int 512, .int 128],
    .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q8_0", .bool true, .bool true, .int 48, .int 512, .int 128],
    .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q4_0", .bool false, .bool true, .int 48, .int 512, .int 128],
    .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q4_0", .bool true, .bool true, .int 64, .int 512, .int 128] ]

def baseInvariants : List QntInv :=
  [ { name := "invResidentOccupancyBound",
      expr := QntExpr.le (v "activeTgs") (QntExpr.mul (v "computeUnits") (v "kRes")) },
    { name := "invStageDagOrdering",
      expr := .conj
        [ QntExpr.le (v "stage1Done") (v "totalStage1Tiles"),
          QntExpr.le (v "stage2Done") (v "totalStage2Tiles"),
          QntExpr.implies (QntExpr.gt (v "stage1Done") (.int 0)) (QntExpr.eq (v "stage0Done") (.int 1)),
          QntExpr.implies (QntExpr.gt (v "stage2Done") (.int 0))
            (QntExpr.and (QntExpr.eq (v "stage0Done") (.int 1))
              (QntExpr.eq (v "stage1Done") (v "totalStage1Tiles"))),
          QntExpr.implies (QntExpr.gt (v "exitArrived") (.int 0))
            (.conj
              [ QntExpr.eq (v "stage0Done") (.int 1),
                QntExpr.eq (v "stage1Done") (v "totalStage1Tiles"),
                QntExpr.eq (v "stage2Done") (v "totalStage2Tiles") ]) ] },
    { name := "invDispatchCollapse",
      expr := QntExpr.implies (QntExpr.gt (v "lastOpsCollapsed") (.int 0))
        (QntExpr.and (QntExpr.eq (v "lastDispatchesEmitted") (.int 1))
          (QntExpr.ge (v "lastOpsCollapsed") (.int 3))) },
    { name := "invZeroViolations",
      expr := .conj
        [ QntExpr.eq (v "occupancyViolationCount") (.int 0),
          QntExpr.eq (v "regSpillViolationCount") (.int 0),
          QntExpr.eq (v "chainDtypeViolationCount") (.int 0),
          QntExpr.eq (v "prematureResetCount") (.int 0) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addConsts baseConsts,
      QntSpec.addVars baseVars,
      QntSpec.addPureDefs basePureDefs,
      QntSpec.addActions [actLaunch, actCompleteStage0, actStealStage1, actStealStage2, actExitWorker],
      QntSpec.addStepCalls launchStepCalls,
      QntSpec.addInvariants baseInvariants ]
    (QntSpec.empty "persistent_megakernel_lowering")

/-! ## 3. Four Oracle-Preserving Red-Team Delta Mutants -/

def mutantOverOccupancy : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_megakernel_over_occupancy"
    [ QntSpec.replaceActionUpdate "launchPersistentSubgraph" "activeTgs"
        (QntExpr.ite (v "ok") (v "maxT") (.int 0)) ]

def mutantStage1BeforeStage0 : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_megakernel_stage1_before_stage0"
    [ QntSpec.dropActionGuard "stealStage1Tile" 1 ]

def mutantStage2BeforeStage1Done : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_megakernel_stage2_before_stage1_done"
    [ QntSpec.dropActionGuard "stealStage2Tile" 2 ]

def mutantPrematureExitReset : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_megakernel_premature_exit"
    [ QntSpec.dropActionGuard "exitWorkerAndMaybeSelfReset" 2 ]

theorem mutantOverOccupancy_preserves_oracle :
    mutantOverOccupancy.vars = positiveSpec.vars ∧
    mutantOverOccupancy.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantStage1BeforeStage0_preserves_oracle :
    mutantStage1BeforeStage0.vars = positiveSpec.vars ∧
    mutantStage1BeforeStage0.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.dropActionGuard_oraclePreserving _ _

theorem mutantStage2BeforeStage1Done_preserves_oracle :
    mutantStage2BeforeStage1Done.vars = positiveSpec.vars ∧
    mutantStage2BeforeStage1Done.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.dropActionGuard_oraclePreserving _ _

theorem mutantPrematureExitReset_preserves_oracle :
    mutantPrematureExitReset.vars = positiveSpec.vars ∧
    mutantPrematureExitReset.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.dropActionGuard_oraclePreserving _ _

def dualProjection : BoundedQuintProjection MegakernelState MegakernelEffect where
  protocol := megakernelProtocol
  positiveSpec := positiveSpec
  mutants :=
    [ mutantOverOccupancy,
      mutantStage1BeforeStage0,
      mutantStage2BeforeStage1Done,
      mutantPrematureExitReset ]
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentMegakernelLoweringSpec.lean`.\n" ++
    "// Homomorphic `BoundedQuintProjection` for Persistent Megakernel VM Multi-Op Lowering."

theorem dualProjection_unbounded_trace_sound
    {s0 s1 : MegakernelState} {tr : List MegakernelEffect}
    (hInit : dualProjection.protocol.inv s0)
    (hTr : AuthorizedTrace dualProjection.protocol.toEffectSystem s0 tr s1) :
    dualProjection.protocol.inv s1 :=
  dualProjection.trace_sound hInit hTr

def mainArtifact : QntArtifact :=
  dualProjection.toArtifact
    "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_megakernel_lowering.qnt"
    (deltaBase := some "persistent_megakernel_lowering_base")

/-! ## 4. Companion `.extension` Adversarial Test Module -/

def adversarialActions : List QntAction :=
  [ { name := "neg23_OverOccupancyLaunch",
      updates :=
        [ ("activeTgs", QntExpr.add (QntExpr.mul (v "computeUnits") (v "kRes")) (.int 1)),
          ("occupancyViolationCount", QntExpr.add (v "occupancyViolationCount") (.int 1)) ],
      includeInStep := false },
    { name := "neg24_RegisterEnvelopeSpillAdmitted",
      updates := [("regSpillViolationCount", QntExpr.add (v "regSpillViolationCount") (.int 1))],
      includeInStep := false },
    { name := "neg25_BrokenChainOrDtypeAdmitted",
      updates := [("chainDtypeViolationCount", QntExpr.add (v "chainDtypeViolationCount") (.int 1))],
      includeInStep := false },
    { name := "neg26_PrematureCtrlSelfReset",
      guards := [QntExpr.gt (v "activeTgs") (.int 1)],
      updates :=
        [ ("stage0Done", .int 0),
          ("prematureResetCount", QntExpr.add (v "prematureResetCount") (.int 1)),
          ("ctrlResetCount", QntExpr.add (v "ctrlResetCount") (.int 1)) ],
      includeInStep := false } ]

def adversarialRuns : List QntRun :=
  [ { name := "blue_ffn4FullLifecycleTest",
      steps :=
        [ .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q4_0", .bool true, .bool true, .int 48, .int 2, .int 2],
          .expect (.conj
            [ QntExpr.eq (v "activeTgs") (.int 2),
              QntExpr.eq (v "lastOpsCollapsed") (.int 4),
              QntExpr.eq (v "lastDispatchesEmitted") (.int 1),
              v "invAll" ]),
          .call "completeStage0Norm" [],
          .call "stealStage1Tile" [],
          .call "stealStage1Tile" [],
          .call "stealStage2Tile" [],
          .call "stealStage2Tile" [],
          .call "exitWorkerAndMaybeSelfReset" [],
          .call "exitWorkerAndMaybeSelfReset" [],
          .expect (.conj
            [ QntExpr.eq (v "activeTgs") (.int 0),
              QntExpr.eq (v "ctrlResetCount") (.int 1),
              v "invAll" ]) ] },
    { name := "blue_qkv4UnifiedWorkStealingTest",
      steps :=
        [ .call "launchPersistentSubgraph" [v "KIND_QKV4", .int 1, .int 2048, .int 2048, v "QUANT_Q4_0", .bool true, .bool true, .int 44, .int 3, .int 0],
          .expect (.conj
            [ QntExpr.eq (v "activeTgs") (.int 3),
              QntExpr.eq (v "lastOpsCollapsed") (.int 4),
              QntExpr.eq (v "lastDispatchesEmitted") (.int 1),
              v "invAll" ]),
          .call "completeStage0Norm" [],
          .call "stealStage1Tile" [],
          .call "stealStage1Tile" [],
          .call "stealStage1Tile" [],
          .call "exitWorkerAndMaybeSelfReset" [],
          .call "exitWorkerAndMaybeSelfReset" [],
          .call "exitWorkerAndMaybeSelfReset" [],
          .expect (.conj
            [ QntExpr.eq (v "activeTgs") (.int 0),
              QntExpr.eq (v "ctrlResetCount") (.int 1),
              v "invAll" ]) ] },
    { name := "blue_failClosedRejectionTest",
      steps :=
        [ .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 2, .int 2048, .int 8192, v "QUANT_Q4_0", .bool true, .bool true, .int 48, .int 8, .int 4],
          .expect (.conj [QntExpr.eq (v "activeTgs") (.int 0), QntExpr.eq (v "lastOpsCollapsed") (.int 0), v "invAll"]),
          .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q8_0", .bool true, .bool true, .int 48, .int 8, .int 4],
          .expect (QntExpr.and (QntExpr.eq (v "activeTgs") (.int 0)) (v "invAll")),
          .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q4_0", .bool false, .bool true, .int 48, .int 8, .int 4],
          .expect (QntExpr.and (QntExpr.eq (v "activeTgs") (.int 0)) (v "invAll")),
          .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q4_0", .bool true, .bool true, .int 64, .int 8, .int 4],
          .expect (QntExpr.and (QntExpr.eq (v "activeTgs") (.int 0)) (v "invAll")) ] },
    { name := "blue_occupancyClampTest",
      steps :=
        [ .call "launchPersistentSubgraph" [v "KIND_FFN_CHAIN2", .int 1, .int 4096, .int 14336, v "QUANT_Q4_0", .bool true, .bool true, .int 52, .int 896, .int 256],
          .expect (.conj
            [ QntExpr.eq (v "activeTgs") (.int 38),
              QntExpr.eq (v "lastOpsCollapsed") (.int 8),
              v "invAll" ]),
          .call "completeStage0Norm" [] ] },
    { name := "red_neg23_overOccupancyCaughtTest",
      steps :=
        [ .call "neg23_OverOccupancyLaunch" [],
          .expect (QntExpr.and (QntExpr.not (v "invAll")) (QntExpr.not (v "invResidentOccupancyBound"))) ] },
    { name := "red_neg24_regSpillCaughtTest",
      steps :=
        [ .call "neg24_RegisterEnvelopeSpillAdmitted" [],
          .expect (QntExpr.and (QntExpr.not (v "invAll")) (QntExpr.not (v "invZeroViolations"))) ] },
    { name := "red_neg25_chainDtypeCaughtTest",
      steps :=
        [ .call "neg25_BrokenChainOrDtypeAdmitted" [],
          .expect (QntExpr.and (QntExpr.not (v "invAll")) (QntExpr.not (v "invZeroViolations"))) ] },
    { name := "red_neg26_prematureResetCaughtTest",
      steps :=
        [ .call "launchPersistentSubgraph" [v "KIND_FFN4", .int 1, .int 2048, .int 8192, v "QUANT_Q4_0", .bool true, .bool true, .int 48, .int 4, .int 2],
          .call "completeStage0Norm" [],
          .call "neg26_PrematureCtrlSelfReset" [],
          .expect (QntExpr.and (QntExpr.not (v "invAll")) (QntExpr.not (v "invZeroViolations"))) ] } ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind (.extension (positiveSpec.vars.map QntVar.name)),
      QntSpec.addImports [{ spec := "import persistent_megakernel_lowering.* from \"./persistent_megakernel_lowering\"" }],
      QntSpec.addActions adversarialActions,
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.empty "persistent_megakernel_lowering_adversarial")

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_megakernel_lowering_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentMegakernelLoweringSpec.lean`.\n" ++
    "// Red-Blue Adversarial Verification for Persistent Megakernel VM Subgraph Lowering."
  positive := adversarialSpec

end Kontinuum.QuintProjection.PersistentMegakernelLowering
