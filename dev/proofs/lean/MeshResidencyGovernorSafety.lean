/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Algebraic, Monotonicity, C4-Linearization & Patch-Composition Proofs
  for MeshResidencyGovernor (`REQ-DELC-56`, `RT-181..RT-187`).

  Strict Division of Labor:
    - Lean 4 (this file, built directly on `tao3k/lean-poo`): UNBOUNDED algebraic,
      inductive, antitone-contraction, C4-precedence, and `Patch` composition laws
      over arbitrary `Nat`/`Int` parameters.
    - Quint + Apalache BMC (`mesh_residency_governor_spec.qnt`): BOUNDED
      concurrent multi-actor/multi-thread interleavings ONLY (zero duplication).
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.MeshResidencyGovernorSafety

open LeanPoo.C4
open LeanPoo.Proof

inductive MeshMode where
  | zeroGpuMetadataBypass
  | reclaimAndShedOnly
  | failClosedBreakerDeny
  | pressureContractedMesh
  | adaptiveFullMesh
  deriving DecidableEq, Repr

def clampLvl (lvl : Nat) : Nat :=
  if lvl >= 3 then 3 else lvl

def classifyMeshMode (zeroGpu reclaim admitGpu memAdmit : Bool) (lvl : Nat) : MeshMode :=
  if zeroGpu then .zeroGpuMetadataBypass
  else if reclaim then .reclaimAndShedOnly
  else if !admitGpu || !memAdmit || clampLvl lvl >= 3 then .failClosedBreakerDeny
  else if clampLvl lvl >= 1 then .pressureContractedMesh
  else .adaptiveFullMesh

def modeRank : MeshMode → Nat
  | .zeroGpuMetadataBypass  => 5
  | .reclaimAndShedOnly     => 4
  | .failClosedBreakerDeny  => 3
  | .pressureContractedMesh => 2
  | .adaptiveFullMesh       => 1

def dispatchAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && (clampLvl lvl < 3)

-- RT-181: Strictly antitone branch-steal lease contraction (ms) across ALL levels incl. OPEN
def branchLeaseMs (baseMs : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if baseMs == 0 then 0
  else if !admitGpu || !memAdmit || clampLvl lvl >= 3 then
    min (max 1 (min baseMs (baseMs / 4))) 250
  else if clampLvl lvl == 2 then max 1 (min baseMs (baseMs / 4))
  else if clampLvl lvl == 1 then max 1 (baseMs / 2)
  else baseMs

-- RT-182: Antitone triple-overlap P-core worker contraction
def effectivePWorkers (reqPw : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if !admitGpu || !memAdmit || clampLvl lvl >= 2 then 1
  else if clampLvl lvl == 1 then max 1 ((max 1 reqPw) / 2)
  else max 1 reqPw

-- RT-183: Antitone speculative memo draft window contraction
def effectiveDraftW (reqW : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if min 63 reqW == 0 then 0
  else if !admitGpu || !memAdmit || clampLvl lvl >= 3 then 0
  else if clampLvl lvl == 2 then min (min 63 reqW) 4
  else if clampLvl lvl == 1 then min (min 63 reqW) 16
  else min 63 reqW

-- RT-184: Antitone single-flight memo table cap contraction
def effectiveMemoCap (baseCap : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if baseCap == 0 then 0
  else if !admitGpu || !memAdmit || clampLvl lvl >= 3 then 0
  else if clampLvl lvl == 2 then max 1 (baseCap / 4)
  else if clampLvl lvl == 1 then max 1 (baseCap / 2)
  else baseCap

-- RT-185: Antitone off-heap data lane contraction
def effectiveOffheapLanes (wantLanes maxLanes : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if !admitGpu || !memAdmit || clampLvl lvl >= 3 then 0
  else if clampLvl lvl == 2 then 1
  else if clampLvl lvl == 1 then max 1 ((max 1 (min wantLanes (max 1 maxLanes))) / 2)
  else max 1 (min wantLanes (max 1 maxLanes))

-- RT-186: Lineage pool trajectory write admission & speculative (W, B) contraction
def lineagePublishAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && (clampLvl lvl < 2)

def effectiveLineageSpecW (rawW : Int) (admitGpu memAdmit : Bool) (lvl : Nat) : Int :=
  if !admitGpu || !memAdmit || clampLvl lvl >= 3 then 0
  else if rawW < 0 then
    if clampLvl lvl == 2 then 4 else rawW
  else
    Int.ofNat (effectiveDraftW rawW.toNat admitGpu memAdmit lvl)

def effectiveLineageSpecBranches (rawB : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if !admitGpu || !memAdmit || clampLvl lvl >= 2 then 1
  else if clampLvl lvl == 1 then min (max 1 (min 4 rawB)) 2
  else max 1 (min 4 rawB)

-- ============================================================================
-- Theorems 1-6: 5-Mode Lattice Precedence & Fail-Closed Total Dominance
-- ============================================================================

theorem thm01_zero_gpu_bypass_always_top
    (reclaim admitGpu memAdmit : Bool) (lvl : Nat) :
    classifyMeshMode true reclaim admitGpu memAdmit lvl = .zeroGpuMetadataBypass := by
  simp [classifyMeshMode]

theorem thm02_reclaim_always_immune_to_breaker
    (admitGpu memAdmit : Bool) (lvl : Nat) :
    classifyMeshMode false true admitGpu memAdmit lvl = .reclaimAndShedOnly := by
  simp [classifyMeshMode]

theorem thm03_breaker_open_always_fail_closed
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : !admitGpu || !memAdmit || lvl >= 3) :
    classifyMeshMode false false admitGpu memAdmit lvl = .failClosedBreakerDeny := by
  cases admitGpu <;> cases memAdmit <;> simp [classifyMeshMode, clampLvl] at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem thm04_mode_rank_strict_hierarchy :
    modeRank .zeroGpuMetadataBypass > modeRank .reclaimAndShedOnly ∧
    modeRank .reclaimAndShedOnly > modeRank .failClosedBreakerDeny ∧
    modeRank .failClosedBreakerDeny > modeRank .pressureContractedMesh ∧
    modeRank .pressureContractedMesh > modeRank .adaptiveFullMesh := by
  decide

theorem thm05_dispatch_admissible_iff_not_open
    (admitGpu memAdmit : Bool) (lvl : Nat) :
    dispatchAdmissible admitGpu memAdmit lvl = true ↔
      (admitGpu = true ∧ memAdmit = true ∧ lvl < 3) := by
  cases admitGpu <;> cases memAdmit <;> simp [dispatchAdmissible, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm06_healthy_zero_is_adaptive_full :
    classifyMeshMode false false true true 0 = .adaptiveFullMesh := by
  decide

-- ============================================================================
-- Theorems 7-19: Unbounded Antitone Contraction Laws Across RT-181..RT-186
-- ============================================================================

theorem thm07_branch_lease_bounded_by_base
    (baseMs : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) :
    branchLeaseMs baseMs admitGpu memAdmit lvl ≤ baseMs := by
  cases admitGpu <;> cases memAdmit <;> simp [branchLeaseMs, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm08_branch_lease_open_cap
    (baseMs : Nat) (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : !admitGpu || !memAdmit || lvl >= 3) :
    branchLeaseMs baseMs admitGpu memAdmit lvl ≤ 250 := by
  cases admitGpu <;> cases memAdmit <;> simp [branchLeaseMs, clampLvl] at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem thm09_branch_lease_antitone_pressure
    (baseMs l1 l2 : Nat) (h12 : l1 ≤ l2) (hopen : l2 < 3) :
    branchLeaseMs baseMs true true l2 ≤ branchLeaseMs baseMs true true l1 := by
  simp [branchLeaseMs, clampLvl]
  repeat (any_goals (first | split | omega))

theorem thm09b_branch_lease_antitone_pressure_all
    (baseMs l1 l2 : Nat) (h12 : l1 ≤ l2) :
    branchLeaseMs baseMs true true l2 ≤ branchLeaseMs baseMs true true l1 := by
  simp [branchLeaseMs, clampLvl]
  repeat (any_goals (first | split | omega))

theorem thm10_p_workers_ge_one
    (reqPw : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) :
    1 ≤ effectivePWorkers reqPw admitGpu memAdmit lvl := by
  cases admitGpu <;> cases memAdmit <;> simp [effectivePWorkers, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm11_p_workers_serial_under_hard_or_open
    (reqPw : Nat) (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : !admitGpu || !memAdmit || lvl >= 2) :
    effectivePWorkers reqPw admitGpu memAdmit lvl = 1 := by
  cases admitGpu <;> cases memAdmit <;> simp [effectivePWorkers, clampLvl] at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem thm12_p_workers_antitone
    (reqPw l1 l2 : Nat) (h12 : l1 ≤ l2) :
    effectivePWorkers reqPw true true l2 ≤ effectivePWorkers reqPw true true l1 := by
  simp [effectivePWorkers, clampLvl]
  repeat (any_goals (first | split | omega))

theorem thm13_draft_w_zero_under_open
    (reqW : Nat) (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : !admitGpu || !memAdmit || lvl >= 3) :
    effectiveDraftW reqW admitGpu memAdmit lvl = 0 := by
  cases admitGpu <;> cases memAdmit <;> simp [effectiveDraftW, clampLvl] at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem thm14_draft_w_antitone_and_bounded
    (reqW l1 l2 : Nat) (h12 : l1 ≤ l2) :
    effectiveDraftW reqW true true l2 ≤ effectiveDraftW reqW true true l1 ∧
    effectiveDraftW reqW true true l1 ≤ 63 := by
  simp [effectiveDraftW, clampLvl]
  repeat (any_goals (first | split | apply And.intro | omega))

theorem thm15_memo_cap_zero_under_open
    (baseCap : Nat) (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : !admitGpu || !memAdmit || lvl >= 3) :
    effectiveMemoCap baseCap admitGpu memAdmit lvl = 0 := by
  cases admitGpu <;> cases memAdmit <;> simp [effectiveMemoCap, clampLvl] at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem thm16_memo_cap_antitone
    (baseCap l1 l2 : Nat) (h12 : l1 ≤ l2) :
    effectiveMemoCap baseCap true true l2 ≤ effectiveMemoCap baseCap true true l1 := by
  simp [effectiveMemoCap, clampLvl]
  repeat (any_goals (first | split | omega))

theorem thm17_offheap_lanes_zero_under_open_and_antitone
    (wantLanes maxLanes l1 l2 : Nat) (h12 : l1 ≤ l2) :
    effectiveOffheapLanes wantLanes maxLanes false true l1 = 0 ∧
    effectiveOffheapLanes wantLanes maxLanes true false l1 = 0 ∧
    effectiveOffheapLanes wantLanes maxLanes true true l2 ≤
      effectiveOffheapLanes wantLanes maxLanes true true l1 := by
  simp [effectiveOffheapLanes, clampLvl]
  repeat (any_goals (first | split | apply And.intro | omega))

theorem thm18_lineage_publish_blocked_hard_and_open
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : !admitGpu || !memAdmit || lvl >= 2) :
    lineagePublishAdmissible admitGpu memAdmit lvl = false := by
  cases admitGpu <;> cases memAdmit <;> simp [lineagePublishAdmissible, clampLvl] at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem thm19_lineage_spec_collapses_under_open
    (rawW : Int) (rawB : Nat) (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : !admitGpu || !memAdmit || lvl >= 3) :
    effectiveLineageSpecW rawW admitGpu memAdmit lvl = 0 ∧
    effectiveLineageSpecBranches rawB admitGpu memAdmit lvl = 1 := by
  cases admitGpu <;> cases memAdmit <;>
    simp [effectiveLineageSpecW, effectiveLineageSpecBranches, clampLvl] at h ⊢ <;>
    repeat (any_goals (first | split | apply And.intro | omega))

theorem thm20_lineage_spec_branches_antitone
    (rawB l1 l2 : Nat) (h12 : l1 ≤ l2) :
    effectiveLineageSpecBranches rawB true true l2 ≤
      effectiveLineageSpecBranches rawB true true l1 ∧
    1 ≤ effectiveLineageSpecBranches rawB true true l2 := by
  simp [effectiveLineageSpecBranches, clampLvl]
  repeat (any_goals (first | split | apply And.intro | omega))

-- ============================================================================
-- Theorems 21-24: `tao3k/lean-poo` C4 Linearization & Patch Composition
-- ============================================================================

def meshResidencyC4Graph : Graph :=
  ⟨[
    ⟨"DefaultMeshResidencyPolicy", [["MeshResidencyPolicy"]], false⟩,
    ⟨"MeshResidencyPolicy",        [["MeshResidencyBase"]],   false⟩,
    ⟨"MeshResidencyBase",          [],                        true⟩
  ]⟩

theorem thm21_c4_mesh_residency_policy_verified :
    (linearizeVerified meshResidencyC4Graph "DefaultMeshResidencyPolicy").toOption.map (·.output)
      = some ["DefaultMeshResidencyPolicy", "MeshResidencyPolicy", "MeshResidencyBase"] := by
  native_decide

theorem thm22_c4_mesh_residency_policy_head_strict :
    ((linearizeVerified meshResidencyC4Graph "DefaultMeshResidencyPolicy").toOption.bind
      (fun vo => vo.output.head?)) = some "DefaultMeshResidencyPolicy" := by
  native_decide

inductive MeshResidencySlot where
  | branchLeaseMs
  | triplePWorkers
  | specDraftW
  | singleFlightCap
  | offheapLanes
  | lineageSpecW
  deriving Repr, DecidableEq

abbrev MeshResidencySlotType : MeshResidencySlot → Type
  | .branchLeaseMs   => Nat
  | .triplePWorkers  => Nat
  | .specDraftW      => Nat
  | .singleFlightCap => Nat
  | .offheapLanes    => Nat
  | .lineageSpecW    => Nat

abbrev MeshResidencyState := (s : MeshResidencySlot) → MeshResidencySlotType s

def recordMeshResidencyPatch (bl pw dw mc ol lw : Nat) :
    Patch MeshResidencySlot MeshResidencySlotType :=
  Patch.setMany
    [ ⟨.branchLeaseMs, bl⟩
    , ⟨.triplePWorkers, pw⟩
    , ⟨.specDraftW, dw⟩
    , ⟨.singleFlightCap, mc⟩
    , ⟨.offheapLanes, ol⟩
    , ⟨.lineageSpecW, lw⟩ ]

theorem thm23_mesh_patch_exact_unbounded
    (st : MeshResidencyState) (bl pw dw mc ol lw : Nat) :
    let st' := (recordMeshResidencyPatch bl pw dw mc ol lw).apply st
    st' .branchLeaseMs = bl ∧
    st' .triplePWorkers = pw ∧
    st' .specDraftW = dw ∧
    st' .singleFlightCap = mc ∧
    st' .offheapLanes = ol ∧
    st' .lineageSpecW = lw := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordMeshResidencyPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem thm24_mesh_patch_batch_fold_sound
    (obj : ProofObject MeshResidencySlot MeshResidencySlotType)
    (patches : List (Patch MeshResidencySlot MeshResidencySlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

/-! ## Constructive Backward State-Space Refutation of Pre-Fix Antitonicity Bug -/

private def buggyOpenLeaseStep : (Nat × Nat) → List (String × (Nat × Nat))
  | (0, 500) => [("pressure-warn", (1, 250))]
  | (1, 250) => [("pressure-high", (2, 125))]
  | (2, 125) => [("breaker-open-unclamped-inversion", (3, 250))]
  | _ => []

private def buggyOpenLeaseSys : LeanPoo.Verification.BackwardSystem (Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 500))
    [(0, 500), (1, 250), (2, 125), (3, 250)]
    buggyOpenLeaseStep

/-- Constructive Lean refutation proving via `LeanPoo.Verification.backwardSearch`
that the pre-fix unclamped breaker-open transition (`lvl=2, lease=125 -> lvl=3, lease=250`)
violates pressure antitonicity (`s.1 = 3 → s.2 ≤ 125`). -/
theorem thm25_backward_search_refutes_buggy_open_lease_inversion :
    ¬ (∀ s, LeanPoo.Verification.Reachable buggyOpenLeaseSys.isInit buggyOpenLeaseSys.stepRel s →
        (s.1 = 3 → s.2 ≤ 125)) := by
  apply LeanPoo.Verification.backwardSearch_refutes_invariant
    buggyOpenLeaseSys [(3, 250)] (fun s => s.1 = 3 → s.2 ≤ 125)
    6 32 ((32 + 1 + 1) * 16)
    { initial := (0, 500)
      steps := [("pressure-warn", (1, 250)),
                ("pressure-high", (2, 125)),
                ("breaker-open-unclamped-inversion", (3, 250))] }
  · intro s hs hInv
    simp only [List.mem_singleton] at hs
    subst hs
    have hLe := hInv rfl
    omega
  · rfl

private def fixedOpenLeaseStep : (Nat × Nat) → List (String × (Nat × Nat))
  | (0, 500) => [("pressure-warn", (1, 250))]
  | (1, 250) => [("pressure-high", (2, 125))]
  | (2, 125) => [("breaker-open-clamped", (3, 125))]
  | _ => []

private def fixedOpenLeaseSys : LeanPoo.Verification.BackwardSystem (Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 500))
    [(0, 500), (1, 250), (2, 125), (3, 125), (3, 250)]
    fixedOpenLeaseStep

/-- After applying the root-cause fix (`branchLeaseMs`), backward search from the
inverted bad state `(3, 250)` exhausts with zero counterexample. -/
theorem thm26_backward_search_fixed_lease_exhausts :
    (LeanPoo.Verification.backwardSearch fixedOpenLeaseSys [(3, 250)] 6 32).isRefuted = false :=
  rfl

private def exportedMeshAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyOpenLeaseSys [(3, 250)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("pressureLvl", Lean.Json.num s.1),
           ("leaseMs", Lean.Json.num s.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedMeshAttackJson).isOk == true
#guard (exportedMeshAttackJson.splitOn "breaker-open-unclamped-inversion").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  meshResidencyGovernorEntry
  proves: [thm01_zero_gpu_bypass_always_top, thm02_reclaim_always_immune_to_breaker,
           thm03_breaker_open_always_fail_closed, thm07_branch_lease_bounded_by_base,
           thm08_branch_lease_open_cap, thm09b_branch_lease_antitone_pressure_all,
           thm25_backward_search_refutes_buggy_open_lease_inversion,
           thm26_backward_search_fixed_lease_exhausts]

end Kontinuum.MeshResidencyGovernorSafety
