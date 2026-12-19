import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

/-!
  Active Epistemic DRAM Fabric — Unbounded Mechanized Safety Proofs
  (`dev/proofs/lean/ActiveDramFabricSafety.lean`, `REQ-DELC-38`, `RT-104..RT-110`).

  Strict Non-Overlapping Division of Labor:
    - Lean 4 (THIS FILE, built directly on `tao3k/lean-poo`) owns ALL UNBOUNDED
      algebraic, inductive, and C4-linearization theorems across arbitrary head
      counts, slab counts, layer depths, budgets, and generations.
    - Quint + Apalache BMC (`dev/proofs/quint/active_dram_fabric_spec.qnt`) owns
      ONLY bounded concurrent protocol interleavings (ping-pong producer/consumer
      races, deferred CoW reclaim under active readers, ABA landmark compaction
      races, duplicate release latches, and close-drain).
-/

namespace Kontinuum.ActiveDramFabricSafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ### 1. C4 Precedence Linearization of Active DRAM Policy Lattice (`LeanPoo.C4.VerifiedOrder`) -/

private def activeDramPolicyGraph : Graph := ⟨[
  ⟨"DramFloorPolicy",    [],                                         true⟩,
  ⟨"SparsePageIn",       [["DramFloorPolicy"]],                      false⟩,
  ⟨"SubbitCompactDram",  [["DramFloorPolicy"]],                      false⟩,
  ⟨"PingPongNvmeStream", [["DramFloorPolicy"]],                      false⟩,
  ⟨"DramDirectSparse",   [["SparsePageIn", "SubbitCompactDram"]],    false⟩,
  ⟨"ActiveDramFabric",   [["DramDirectSparse", "PingPongNvmeStream"]], false⟩
]⟩

private def dramPolicyOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard dramPolicyOrder activeDramPolicyGraph "ActiveDramFabric" ==
  some ["ActiveDramFabric", "DramDirectSparse", "SparsePageIn",
        "SubbitCompactDram", "PingPongNvmeStream", "DramFloorPolicy"]

/-- Theorem 1 (`LeanPoo.C4.VerifiedOrder`): Any verified C4 linearization of the
    Active DRAM policy lattice is strictly duplicate-free. -/
theorem active_dram_c4_order_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

/-! ### 2. RT-104: Exact Pure-Scheme DRAM Pool Config Preservation -/

def dramPoolMaxFree (enabled : Bool) (desiredCap : Nat) : Nat :=
  if enabled then desiredCap else 0

theorem rt104_enabled_preserves_full_cap (cap : Nat) :
    dramPoolMaxFree true cap = cap := rfl

theorem rt104_disabled_zeroes_pool (cap : Nat) :
    dramPoolMaxFree false cap = 0 := rfl

/-! ### 3. RT-105: Floor-Governed DRAM Cap & Hard Total Budget Conservation -/

def effectiveDramCapBlocks (baseCap floorBytes slabBytes : Nat) : Nat :=
  if floorBytes > 0 then
    min baseCap (max 4 (floorBytes / max 1 slabBytes))
  else
    baseCap

theorem rt105_floor_cap_never_exceeds_base (baseCap floorBytes slabBytes : Nat) :
    effectiveDramCapBlocks baseCap floorBytes slabBytes ≤ baseCap := by
  unfold effectiveDramCapBlocks
  split
  · exact Nat.min_le_left _ _
  · exact Nat.le_refl _

theorem rt105_floor_cap_respects_floor_above_sink_min
    (baseCap floorBytes slabBytes : Nat)
    (hFloor : floorBytes > 0)
    (hMin : 4 ≤ floorBytes / max 1 slabBytes) :
    effectiveDramCapBlocks baseCap floorBytes slabBytes ≤ floorBytes / max 1 slabBytes := by
  unfold effectiveDramCapBlocks
  simp only [hFloor, ↓reduceIte]
  have hmx : max 4 (floorBytes / max 1 slabBytes) = floorBytes / max 1 slabBytes :=
    Nat.max_eq_right hMin
  rw [hmx]
  exact Nat.min_le_right _ _

structure DramFloorState where
  floorBudget : Nat
  slabBytes   : Nat
  indexBytes  : Nat
  dbBankBytes : Nat
  deriving Repr, DecidableEq

def DramFloorState.totalUsed (s : DramFloorState) : Nat :=
  s.slabBytes + s.indexBytes + 2 * s.dbBankBytes

def DramFloorState.withinFloor (s : DramFloorState) : Prop :=
  s.totalUsed ≤ s.floorBudget

def admitSlab (s : DramFloorState) (addSlab addIdx : Nat) : DramFloorState :=
  if s.totalUsed + addSlab + addIdx ≤ s.floorBudget then
    { s with slabBytes := s.slabBytes + addSlab, indexBytes := s.indexBytes + addIdx }
  else
    s

theorem rt105_admit_slab_preserves_floor
    (s : DramFloorState) (addSlab addIdx : Nat)
    (hwf : s.withinFloor) :
    (admitSlab s addSlab addIdx).withinFloor := by
  unfold admitSlab DramFloorState.withinFloor DramFloorState.totalUsed at *
  split
  · rename_i hle
    dsimp only
    omega
  · exact hwf

/-! ### 4. RT-106: Active DRAM Copy-Elimination & Sparse Dominance -/

inductive DramRoute where
  | dramDirectLse
  | sparsePageIn
  deriving Repr, DecidableEq

def routeHbmCopySlabs (route : DramRoute) (sparseK : Nat) : Nat :=
  match route with
  | .dramDirectLse => 0
  | .sparsePageIn  => sparseK

theorem rt106_dram_direct_zero_hbm_copies (sparseK : Nat) :
    routeHbmCopySlabs .dramDirectLse sparseK = 0 := rfl

theorem rt106_active_dram_never_exceeds_total
    (route : DramRoute) (sparseK totalSlabs : Nat) (hLe : sparseK ≤ totalSlabs) :
    routeHbmCopySlabs route sparseK ≤ totalSlabs := by
  cases route
  · simp [routeHbmCopySlabs]
  · simp [routeHbmCopySlabs, hLe]

theorem rt106_saved_copies_monotone
    (sparseK totalSlabs : Nat) (_hLe : sparseK ≤ totalSlabs) :
    totalSlabs - routeHbmCopySlabs .sparsePageIn sparseK ≤
    totalSlabs - routeHbmCopySlabs .dramDirectLse sparseK := by
  simp [routeHbmCopySlabs]

/-! ### 5. RT-107: Unbounded Ada-KV Sink-Floor Conservation Across Arbitrary H Heads -/

def sumList : List Nat → Nat
  | []      => 0
  | x :: xs => x + sumList xs

def allocStep (effSink nPages : Nat) : List Nat → Nat → List Nat
  | [], _ => []
  | w :: ws, rem =>
    let add := min rem (min (nPages - effSink) w)
    (effSink + add) :: allocStep effSink nPages ws (rem - add)

theorem rt107_every_head_preserves_sink_floor_and_page_cap
    (effSink nPages : Nat) (hSink : effSink ≤ nPages) :
    ∀ (ws : List Nat) (rem : Nat) (b : Nat),
      b ∈ allocStep effSink nPages ws rem → effSink ≤ b ∧ b ≤ nPages := by
  intro ws
  induction ws with
  | nil =>
    intro rem b hb
    simp [allocStep] at hb
  | cons w rest ih =>
    intro rem b hb
    simp only [allocStep, List.mem_cons] at hb
    cases hb with
    | inl hEq =>
      subst hEq
      omega
    | inr hMem =>
      exact ih (rem - min rem (min (nPages - effSink) w)) b hMem

theorem rt107_total_head_budgets_conserved
    (effSink nPages : Nat) :
    ∀ (ws : List Nat) (rem : Nat),
      sumList (allocStep effSink nPages ws rem) ≤ ws.length * effSink + rem := by
  intro ws
  induction ws with
  | nil =>
    intro rem
    simp [allocStep, sumList]
  | cons w rest ih =>
    intro rem
    simp only [allocStep, sumList, List.length_cons]
    have hrest := ih (rem - min rem (min (nPages - effSink) w))
    have hadd : min rem (min (nPages - effSink) w) ≤ rem := Nat.min_le_left _ _
    have hmul : (rest.length + 1) * effSink = rest.length * effSink + effSink := by
      rw [Nat.add_mul, Nat.one_mul]
    omega

theorem rt107_budget_exact_bound_above_floor
    (effSink nPages totalBudget : Nat) (ws : List Nat)
    (hBudget : ws.length * effSink ≤ totalBudget) :
    sumList (allocStep effSink nPages ws (totalBudget - ws.length * effSink)) ≤ totalBudget := by
  have h := rt107_total_head_budgets_conserved effSink nPages ws (totalBudget - ws.length * effSink)
  omega

/-! ### 6. RT-108: Double-Buffered Ping-Pong Constant O(1) Memory Across Arbitrary Depth L -/

def pingPongResidentBytes (_layerDepth : Nat) (bankBytes : Nat) : Nat :=
  2 * bankBytes

theorem rt108_ping_pong_memory_independent_of_depth (l1 l2 bankBytes : Nat) :
    pingPongResidentBytes l1 bankBytes = pingPongResidentBytes l2 bankBytes := rfl

/-! ### 7. RT-109 & RT-110: Monotonic ABA Generation Fence, CoW Reclaim & `LeanPoo.Proof.{Patch,Batch}` -/

theorem rt109_slab_gen_bump_rejects_stale_landmark (gen epoch : Nat) :
    (gen + 1, epoch) ≠ (gen, epoch) := by
  intro h
  have h1 : gen + 1 = gen := congrArg Prod.fst h
  omega

theorem rt109_codec_epoch_bump_rejects_stale_landmark (gen epoch : Nat) :
    (gen, epoch + 1) ≠ (gen, epoch) := by
  intro h
  have h2 : epoch + 1 = epoch := congrArg Prod.snd h
  omega

def canReclaimCowSlab (cowRefs activeReaders : Nat) : Bool :=
  (cowRefs == 0) && (activeReaders == 0)

theorem rt110_cow_reclaim_forbids_active_readers (cowRefs activeReaders : Nat)
    (hAct : activeReaders > 0) :
    canReclaimCowSlab cowRefs activeReaders = false := by
  unfold canReclaimCowSlab
  have hne : (activeReaders == 0) = false := by
    cases activeReaders with
    | zero => omega
    | succ _ => rfl
  simp [hne]

inductive DramFabricSlot where
  | sinkCount
  | floorBudgetBytes
  | slabBytes
  | compactedSlabs
  | pingPongBankGen
deriving DecidableEq

def dramFabricSlotType : DramFabricSlot → Type
  | .sinkCount        => Nat
  | .floorBudgetBytes => Nat
  | .slabBytes        => Nat
  | .compactedSlabs   => Nat
  | .pingPongBankGen  => Nat

def dramCompactionPatch (newSlabBytes newCompacted newBankGen : Nat) :
    Patch DramFabricSlot dramFabricSlotType :=
  Patch.setMany
    [⟨DramFabricSlot.slabBytes, newSlabBytes⟩,
     ⟨DramFabricSlot.compactedSlabs, newCompacted⟩,
     ⟨DramFabricSlot.pingPongBankGen, newBankGen⟩]

/-- Theorem 16 (`LeanPoo.Proof.Patch`): Live DRAM compaction and ping-pong staging
    updates leave `sinkCount` and `floorBudgetBytes` strictly invariant (`frame`). -/
theorem rt110_dram_compaction_preserves_sink_and_floor_frame
    (st : State DramFabricSlot dramFabricSlotType)
    (newSlabBytes newCompacted newBankGen : Nat) :
    (dramCompactionPatch newSlabBytes newCompacted newBankGen).apply st .sinkCount =
      st .sinkCount ∧
    (dramCompactionPatch newSlabBytes newCompacted newBankGen).apply st .floorBudgetBytes =
      st .floorBudgetBytes := by
  have ht := Patch.setMany_touched
    (updates := ([⟨DramFabricSlot.slabBytes, newSlabBytes⟩,
                  ⟨DramFabricSlot.compactedSlabs, newCompacted⟩,
                  ⟨DramFabricSlot.pingPongBankGen, newBankGen⟩] : List (Sigma dramFabricSlotType)))
  constructor
  · apply (dramCompactionPatch newSlabBytes newCompacted newBankGen).frame
    unfold dramCompactionPatch
    rw [ht]
    simp
  · apply (dramCompactionPatch newSlabBytes newCompacted newBankGen).frame
    unfold dramCompactionPatch
    rw [ht]
    simp

/-- Theorem 17 (`LeanPoo.Proof.Batch`): Arbitrary sequences of Active DRAM patches
    compose associatively with stepwise `append`. -/
theorem rt110_dram_batch_composeAll
    (obj : ProofObject DramFabricSlot dramFabricSlotType)
    (patches : List (Patch DramFabricSlot dramFabricSlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

/-! ## Code-Bound LeanPoo Contract for `compiler/graph-ir/dag-lowerer.ss` -/

def computeDagAdmissible (audit0Ulp fastOnlyInjected : Bool)
    (gen unfused fused saved : Nat) : Bool :=
  (!(audit0Ulp && fastOnlyInjected)) &&
  decide (gen ≥ 1) &&
  decide (unfused ≥ 1 ∧ fused ≥ 1 ∧ fused ≤ unfused) &&
  decide (saved = unfused - fused)

theorem computeDagCustodyAndCountsFailClosed :
    computeDagAdmissible true false 1 52 40 12 = true ∧
    computeDagAdmissible false true 2 60 44 16 = true ∧
    computeDagAdmissible true true 1 52 40 12 = false ∧
    computeDagAdmissible true false 0 52 40 12 = false ∧
    computeDagAdmissible false false 2 52 60 0 = false ∧
    computeDagAdmissible false false 2 52 40 99 = false := by
  decide

private def buggyDagStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (1, 0, false) => [("compileValidDag", (2, 12, false))]
  | (2, 12, false) => [("buggy_admit_audit0ulp_q8_override_or_zero_generation", (0, 99, true))]
  | _ => []

private def buggyDagSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 0, false))
    [(1, 0, false), (2, 12, false), (0, 99, true)]
    buggyDagStep

theorem backwardSearchRefutesComputeDagBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyDagSys [(0, 99, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (1, 0, false)
          , steps := [("compileValidDag", (2, 12, false)),
                      ("buggy_admit_audit0ulp_q8_override_or_zero_generation", (0, 99, true))] },
          by native_decide, rfl⟩

private def fixedDagStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (1, 0, false) => [("compileValidDag", (2, 12, false))]
  | (2, 12, false) => [("rejectCustodyOrCountViolation", (2, 12, false))]
  | _ => []

private def fixedDagSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 0, false))
    [(1, 0, false), (2, 12, false), (0, 99, true)]
    fixedDagStep

theorem backwardSearchFixedComputeDagExhausts :
    (LeanPoo.Verification.backwardSearch fixedDagSys [(0, 99, true)] 6 32).isRefuted = false :=
  rfl

private def exportedComputeDagAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyDagSys [(0, 99, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("lastGeneration", Lean.Json.num s.1),
           ("lastSavedDispatches", Lean.Json.num s.2.1),
           ("unsafeDag", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedComputeDagAttackJson).isOk == true
#guard (exportedComputeDagAttackJson.splitOn "buggy_admit_audit0ulp_q8_override_or_zero_generation").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  computeDagFusionAndAuditCustodySafetyEntry
  proves: [rt104_enabled_preserves_full_cap,
           rt105_floor_cap_never_exceeds_base,
           computeDagCustodyAndCountsFailClosed,
           backwardSearchRefutesComputeDagBypass,
           backwardSearchFixedComputeDagExhausts]

end Kontinuum.ActiveDramFabricSafety
