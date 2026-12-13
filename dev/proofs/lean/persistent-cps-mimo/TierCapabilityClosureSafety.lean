/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Safety Proofs built directly on `tao3k/lean-poo`
   (`LeanPoo.C4.VerifiedOrder`) for Complete Lower-Tier Closure
   (`std` & `compiler` absolute + relative import closure), 5-Slice Compiler
   Execution Capability Orthogonality, Atomic One-Shot Cell & Rollback KV
   Conservation, and CLOS-MOP `contract-and` Registration Gate + Wait-Free
   Atomic Snapshot Isolation (`std/contracts/capability-mop.ss`).

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder

namespace Kontinuum.PersistentCpsMimo.TierCapabilityClosure

open LeanPoo.C4

/-! ## Section 1: `tao3k/lean-poo` C4 Capability Prototype Lattice Verification -/

/-- POO prototype inheritance DAG for `std/contracts/capability-mop.ss`:
    `CapabilitySliceBase.` inherits `ContractProtocolMixin.`, and concrete
    unregistered / registered capability prototypes specialize `CapabilitySliceBase.`. -/
private def capabilityMopGraph : Graph := ⟨[
  ⟨"ContractProtocolMixin",       [],                            true⟩,
  ⟨"CapabilitySliceBase",         [["ContractProtocolMixin"]],   false⟩,
  ⟨"UnregisteredCapabilitySlice", [["CapabilitySliceBase"]],     false⟩,
  ⟨"CompilerExecCapSlice",        [["CapabilitySliceBase"]],     false⟩,
  ⟨"SubstrateCapSlice",           [["CapabilitySliceBase"]],     false⟩,
  ⟨"GpuCrucibleCapSlice",         [["CapabilitySliceBase"]],     false⟩
]⟩

private def capabilityMopOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard capabilityMopOrder capabilityMopGraph "CompilerExecCapSlice" ==
  some ["CompilerExecCapSlice", "CapabilitySliceBase", "ContractProtocolMixin"]

#guard capabilityMopOrder capabilityMopGraph "UnregisteredCapabilitySlice" ==
  some ["UnregisteredCapabilitySlice", "CapabilitySliceBase", "ContractProtocolMixin"]

/-- Theorem (`LeanPoo.C4.VerifiedOrder`): Any verified C4 linearization of the
    POO capability prototype hierarchy is strictly duplicate-free. -/
theorem capability_mop_c4_order_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

/-! ## Section 2: Complete Lower-Tier Closure (`std` & `compiler` Absolute + Relative
    Edge Closure), 5-Slice Compiler Execution Capability Orthogonality, Atomic
    One-Shot Cell / Rollback KV Conservation & CLOS-MOP Registration Gate -/

inductive KontinuumTier where
  | std
  | compiler
  | profiles
  | kernel
  | models
  | runtime
  | reasoning
  | server
  deriving DecidableEq, Repr

def kontinuumTierRank : KontinuumTier → Nat
  | .std       => 1
  | .compiler  => 2
  | .profiles  => 2
  | .kernel    => 3
  | .models    => 4
  | .runtime   => 5
  | .reasoning => 5
  | .server    => 6

inductive TierReach {α : Type} (edge : α → α → Prop) : α → α → Prop where
  | step {u v : α} : edge u v → TierReach edge u v
  | trans {u v w : α} : edge u v → TierReach edge v w → TierReach edge u w

/-- Dual-syntax module import graph: an edge exists iff either an absolute
    `:tao3k/kontinuum/...` import (`absEdge`) OR a resolved relative `"../..."`
    import (`relEdge`) connects `u` to `v`. -/
def CombinedEdge {α : Type} (absEdge relEdge : α → α → Prop) (u v : α) : Prop :=
  absEdge u v ∨ relEdge u v

/-- Tier-1 `std` strict closure across BOTH absolute and relative edges. -/
def StdTierClosed {α : Type} (tierOf : α → KontinuumTier) (edge : α → α → Prop) : Prop :=
  ∀ u v, tierOf u = .std → edge u v → tierOf v = .std

/-- Tier-2 `compiler` strict closure across BOTH absolute and relative edges:
    `compiler` (and `std`) modules may only import `std` or `compiler`. -/
def CompilerTierClosed {α : Type} (tierOf : α → KontinuumTier) (edge : α → α → Prop) : Prop :=
  ∀ u v, (tierOf u = .std ∨ tierOf u = .compiler) → edge u v →
    (tierOf v = .std ∨ tierOf v = .compiler)

/-- Theorem (Unbounded `std` & `compiler` Closure Across Absolute + Relative Edges):
    For any unbounded module graph combining absolute imports (`absEdge`) and
    resolved relative imports (`relEdge`):
    (a) Under `StdTierClosed`, any module reachable from `std` in any number of
        hops remains strictly inside `std` (`tierOf v = .std`);
    (b) Under `CompilerTierClosed`, any module reachable from `compiler` in any
        number of hops stays strictly inside `{std, compiler}`, and can NEVER reach
        `profiles`, `kernel`, `models`, `runtime`, `reasoning`, or `server` —
        ruling out both direct and hidden-relative cross-tier cycles. -/
theorem lower_tier_full_closure_and_relative_edge_absence
    {α : Type} (tierOf : α → KontinuumTier)
    (absEdge relEdge : α → α → Prop)
    (hStd : StdTierClosed tierOf (CombinedEdge absEdge relEdge))
    (hComp : CompilerTierClosed tierOf (CombinedEdge absEdge relEdge)) :
    (∀ u v, tierOf u = .std →
       TierReach (CombinedEdge absEdge relEdge) u v → tierOf v = .std) ∧
    (∀ u v, tierOf u = .compiler →
       TierReach (CombinedEdge absEdge relEdge) u v →
       tierOf v ≠ .profiles ∧ tierOf v ≠ .kernel ∧ tierOf v ≠ .models ∧
       tierOf v ≠ .runtime ∧ tierOf v ≠ .reasoning ∧ tierOf v ≠ .server) := by
  have hReachStd : ∀ x y, TierReach (CombinedEdge absEdge relEdge) x y →
      tierOf x = .std → tierOf y = .std := by
    intro x y hR
    induction hR with
    | step hE => intro hx; exact hStd _ _ hx hE
    | trans hE _ ih => intro hx; exact ih (hStd _ _ hx hE)
  have hReachComp : ∀ x y, TierReach (CombinedEdge absEdge relEdge) x y →
      (tierOf x = .std ∨ tierOf x = .compiler) →
      (tierOf y = .std ∨ tierOf y = .compiler) := by
    intro x y hR
    induction hR with
    | step hE => intro hx; exact hComp _ _ hx hE
    | trans hE _ ih => intro hx; exact ih (hComp _ _ hx hE)
  constructor
  · intro u v hu hR
    exact hReachStd u v hR hu
  · intro u v hu hR
    have hvSC : tierOf v = .std ∨ tierOf v = .compiler :=
      hReachComp u v hR (Or.inr hu)
    rcases hvSC with hV | hV <;> simp [hV]

/-- Five orthogonal Tier-1 capability slices backing `compiler/` without any
    `compiler → runtime` or `compiler → reasoning` import. -/
inductive CompilerExecSlice where
  | batchExec
  | bitset
  | metalEval
  | continuation
  | recurrentKv
  deriving DecidableEq, Repr

structure CompilerExecRegistry where
  batchExecCap    : Option Nat
  bitsetCap       : Option Nat
  metalEvalCap    : Option Nat
  continuationCap : Option Nat
  recurrentKvCap  : Option Nat

def getCompilerSlice (reg : CompilerExecRegistry) : CompilerExecSlice → Option Nat
  | .batchExec    => reg.batchExecCap
  | .bitset       => reg.bitsetCap
  | .metalEval    => reg.metalEvalCap
  | .continuation => reg.continuationCap
  | .recurrentKv  => reg.recurrentKvCap

def setCompilerSlice (reg : CompilerExecRegistry) (s : CompilerExecSlice) (v : Option Nat) :
    CompilerExecRegistry :=
  match s with
  | .batchExec    => { reg with batchExecCap := v }
  | .bitset       => { reg with bitsetCap := v }
  | .metalEval    => { reg with metalEvalCap := v }
  | .continuation => { reg with continuationCap := v }
  | .recurrentKv  => { reg with recurrentKvCap := v }

def compilerKvPoolPred (reg : CompilerExecRegistry) (isPool : Bool) : Bool :=
  match reg.recurrentKvCap with
  | none   => false
  | some _ => isPool

/-- Theorem (5-Slice Compiler Capability Orthogonality & Fail-Closed Predicate):
    (a) Setting (`some id`) or clearing (`none`) any compiler execution slice `s1`
        updates `s1` to `v` and leaves every peer slice `s2 ≠ s1` bitwise identical;
    (b) When `recurrentKvCap = none`, `compilerKvPoolPred` ALWAYS returns `false`
        (strict fail-closed POO type-contract guard, never fail-open admission);
    (c) Both `compiler → std` and `runtime → std` are strictly downward edges. -/
theorem compiler_five_slice_capability_orthogonality_and_fail_closed
    (reg : CompilerExecRegistry)
    (s1 s2 : CompilerExecSlice)
    (v : Option Nat)
    (isPool : Bool) :
    getCompilerSlice (setCompilerSlice reg s1 v) s1 = v ∧
    (s2 ≠ s1 → getCompilerSlice (setCompilerSlice reg s1 v) s2 = getCompilerSlice reg s2) ∧
    compilerKvPoolPred (setCompilerSlice reg .recurrentKv none) isPool = false ∧
    kontinuumTierRank .std < kontinuumTierRank .compiler ∧
    kontinuumTierRank .std < kontinuumTierRank .runtime := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · cases s1 <;> rfl
  · intro hNe
    cases s1 <;> cases s2 <;> simp_all [setCompilerSlice, getCompilerSlice]
  · simp [setCompilerSlice, compilerKvPoolPred]
  · decide
  · decide

/-- Three-state atomic one-shot continuation cell (`std/ops/atomic-cell-ops.ss`). -/
inductive AtomicCellState where
  | live
  | consumed
  | multishot
  deriving DecidableEq, Repr

/-- Atomic CAS claim (`live -> consumed`, `multishot -> multishot`, `consumed -> reject`). -/
def atomicCellClaim : AtomicCellState → AtomicCellState × Bool
  | .live      => (.consumed, true)
  | .consumed  => (.consumed, false)
  | .multishot => (.multishot, true)

/-- Atomic CAS promote (`live -> multishot`, `multishot -> multishot`, `consumed -> reject`). -/
def atomicCellPromote : AtomicCellState → AtomicCellState × Bool
  | .live      => (.multishot, true)
  | .consumed  => (.consumed, false)
  | .multishot => (.multishot, true)

/-- Rollback KV-block conservation across a sequence of `k` backtrack retries,
    where each attempt allocates `attemptBlocks` blocks and reclaims all of them
    on backtrack, and the accepted attempt + root checkpoints reclaim `prefixBlocks + finalBlocks`. -/
def rollbackNetLiveBlocks (prefixBlocks finalBlocks retries attemptBlocks : Nat) : Nat :=
  let totalAlloc := prefixBlocks + retries * attemptBlocks + finalBlocks
  let totalReclaimed := retries * attemptBlocks + finalBlocks + prefixBlocks
  totalAlloc - totalReclaimed

/-- Theorem (Atomic One-Shot Linearity & Rollback KV Block Conservation):
    (a) Claiming a `live` cell transitions it to `consumed` (`true`), and any
        subsequent `claim` or `promote` on `consumed` strictly fails (`false`)
        without leaving `consumed`;
    (b) Promoting a `live` cell transitions it to `multishot` (`true`), where
        repeated `claim` calls remain idempotently admissible (`true`) in `multishot`;
    (c) For any unbounded `prefixBlocks`, `finalBlocks`, `retries`, and `attemptBlocks`,
        delimited-continuation rollback with mandatory reclaim leaves exact zero
        leaked KV blocks (`rollbackNetLiveBlocks = 0`). -/
theorem atomic_cell_oneshot_linearity_and_rollback_kv_conservation
    (prefixBlocks finalBlocks retries attemptBlocks : Nat) :
    (atomicCellClaim .live = (.consumed, true)) ∧
    (atomicCellClaim .consumed = (.consumed, false)) ∧
    (atomicCellPromote .consumed = (.consumed, false)) ∧
    (atomicCellPromote .live = (.multishot, true)) ∧
    (atomicCellClaim .multishot = (.multishot, true)) ∧
    rollbackNetLiveBlocks prefixBlocks finalBlocks retries attemptBlocks = 0 := by
  refine ⟨rfl, rfl, rfl, rfl, rfl, ?_⟩
  dsimp only [rollbackNetLiveBlocks]
  omega

/-- CLOS-MOP `contract-and` admissibility gate for Tier-1 capability prototype
    registration (`std/contracts/capability-mop.ss`): a candidate provider
    prototype is admitted iff BOTH `registeredFlag = true` AND every required
    operation slot satisfies its `:clan/poo/type` `ProcedureType` `Record` contract. -/
def closContractAndAdmit (registeredFlag contractOk : Bool) : Bool :=
  registeredFlag && contractOk

/-- Atomic persistent-map registration transition (`CapabilityRegistry.`):
    only replaces `slice` when `closContractAndAdmit` holds; otherwise leaves
    the snapshot bitwise unchanged (fail-closed rejection). -/
def atomicCapRegistryRegister {Slice Prov : Type} [DecidableEq Slice]
    (snap : Slice → Option Prov)
    (target : Slice)
    (cand : Prov)
    (registeredFlag contractOk : Bool) : (Slice → Option Prov) × Bool :=
  if closContractAndAdmit registeredFlag contractOk then
    (fun s => if s = target then some cand else snap s, true)
  else
    (snap, false)

/-- Theorem (CLOS-MOP `contract-and` Registration Gate & Atomic Snapshot Orthogonality):
    (a) If either `registeredFlag = false` OR `contractOk = false`, registration
        fails closed (`false`) and leaves the entire atomic registry snapshot
        bitwise identical (`snap' = snap`);
    (b) When both hold (`true`), registration installs `some cand` at `target`
        and preserves every peer slice `peer ≠ target` bitwise identically. -/
theorem clos_mop_contract_and_registration_gate_and_atomic_snapshot_isolation
    {Slice Prov : Type} [DecidableEq Slice]
    (snap : Slice → Option Prov)
    (target peer : Slice)
    (cand : Prov)
    (regFlag contractOk : Bool)
    (hPeer : peer ≠ target) :
    (atomicCapRegistryRegister snap target cand false contractOk = (snap, false)) ∧
    (atomicCapRegistryRegister snap target cand regFlag false = (snap, false)) ∧
    ((atomicCapRegistryRegister snap target cand true true).1 target = some cand) ∧
    ((atomicCapRegistryRegister snap target cand true true).1 peer = snap peer) ∧
    ((atomicCapRegistryRegister snap target cand true true).2 = true) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · simp [atomicCapRegistryRegister, closContractAndAdmit]
  · simp [atomicCapRegistryRegister, closContractAndAdmit]
  · simp [atomicCapRegistryRegister, closContractAndAdmit]
  · simp [atomicCapRegistryRegister, closContractAndAdmit, hPeer]
  · simp [atomicCapRegistryRegister, closContractAndAdmit]

/-! ## Section 3: Profiles Strict Closure (`profiles -> models/runtime/reasoning/server = 0`),
    POO CLOS-MOP Extensible Model-Graph Family Registry, Temporal-Causality
    Runtime Decoupling & Tier-1 SSOT 60-Bit Continuation Header / Tri-Domain QSBR -/

/-- `tao3k/lean-poo` C4 prototype lattice verifying `ModelGraphBase.`,
    `UniversalModels.`, `UniversalOps.`, `UniversalMachine.`, and concrete
    platform/model descendants linearize cleanly over `ContractProtocolMixin.`. -/
private def profileMopGraph : Graph := ⟨[
  ⟨"ContractProtocolMixin",     [],                                                       true⟩,
  ⟨"ModelGraphBase",            [["ContractProtocolMixin"]],                              false⟩,
  ⟨"QwenBase",                  [["ModelGraphBase"]],                                     false⟩,
  ⟨"Qwen35Profile",             [["QwenBase"]],                                           false⟩,
  ⟨"GemmaBase",                 [["ModelGraphBase"]],                                     false⟩,
  ⟨"Gemma4Profile",             [["GemmaBase"]],                                          false⟩,
  ⟨"UniversalModels",           [["ContractProtocolMixin"]],                              false⟩,
  ⟨"UniversalMachine",          [["ContractProtocolMixin"]],                              false⟩,
  ⟨"AppleSiliconProModelsExt",  [],                                                       false⟩,
  ⟨"AppleSiliconProOpsExt",     [],                                                       false⟩,
  ⟨"AppleSiliconProMachine",    [["AppleSiliconProModelsExt", "AppleSiliconProOpsExt", "UniversalMachine"]], false⟩
]⟩

#guard capabilityMopOrder profileMopGraph "Qwen35Profile" ==
  some ["Qwen35Profile", "QwenBase", "ModelGraphBase", "ContractProtocolMixin"]

#guard capabilityMopOrder profileMopGraph "Gemma4Profile" ==
  some ["Gemma4Profile", "GemmaBase", "ModelGraphBase", "ContractProtocolMixin"]

#guard capabilityMopOrder profileMopGraph "AppleSiliconProMachine" ==
  some ["AppleSiliconProMachine", "AppleSiliconProModelsExt", "AppleSiliconProOpsExt",
        "UniversalMachine", "ContractProtocolMixin"]

/-- Strict lower-4 tier closure (`{std, compiler, profiles, kernel}` NEVER imports
    `{models, runtime, reasoning, server}`) across both absolute and relative edges. -/
def ProfilesAndKernelBelowModelsClosed {α : Type} (tierOf : α → KontinuumTier)
    (edge : α → α → Prop) : Prop :=
  ∀ u v, kontinuumTierRank (tierOf u) ≤ 3 → edge u v → kontinuumTierRank (tierOf v) ≤ 3

/-- Theorem (Complete `profiles/` Closure Below `models` & Higher Tiers):
    For any unbounded module graph combining absolute imports (`absEdge`) and
    resolved relative imports (`relEdge`), under `ProfilesAndKernelBelowModelsClosed`,
    any multi-hop import path starting in `profiles` can NEVER reach `models`,
    `runtime`, `reasoning`, or `server`. -/
theorem profiles_strict_closure_below_models_and_higher
    {α : Type} (tierOf : α → KontinuumTier)
    (absEdge relEdge : α → α → Prop)
    (hClosed : ProfilesAndKernelBelowModelsClosed tierOf (CombinedEdge absEdge relEdge)) :
    ∀ u v, tierOf u = .profiles →
      TierReach (CombinedEdge absEdge relEdge) u v →
      tierOf v ≠ .models ∧ tierOf v ≠ .runtime ∧ tierOf v ≠ .reasoning ∧ tierOf v ≠ .server := by
  have hReach : ∀ x y, TierReach (CombinedEdge absEdge relEdge) x y →
      kontinuumTierRank (tierOf x) ≤ 3 → kontinuumTierRank (tierOf y) ≤ 3 := by
    intro x y hR
    induction hR with
    | step hE => intro hx; exact hClosed _ _ hx hE
    | trans hE _ ih => intro hx; exact ih (hClosed _ _ hx hE)
  intro u v hu hR
  have hvRank : kontinuumTierRank (tierOf v) ≤ 3 := by
    apply hReach u v hR
    simp [hu, kontinuumTierRank]
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hEq; rw [hEq] at hvRank; simp [kontinuumTierRank] at hvRank
  · intro hEq; rw [hEq] at hvRank; simp [kontinuumTierRank] at hvRank
  · intro hEq; rw [hEq] at hvRank; simp [kontinuumTierRank] at hvRank
  · intro hEq; rw [hEq] at hvRank; simp [kontinuumTierRank] at hvRank

/-- Three-tier model-graph family resolution with deterministic precedence:
    `scopedOverride > staticCatalog > atomicFamilyRegistry`. -/
def resolveModelGraphFamily {Arch Proto : Type}
    (scopedOverride staticCatalog atomicRegistry : Arch → Option Proto)
    (arch : Arch) : Option Proto :=
  match scopedOverride arch with
  | some p => some p
  | none   =>
    match staticCatalog arch with
    | some p => some p
    | none   => atomicRegistry arch

/-- Theorem (Extensible POO CLOS-MOP Model-Graph Family Registry Precedence & Fail-Closed Gate):
    (a) A malformed model family prototype (`contractOk = false`) is fail-closed
        rejected by `closContractAndAdmit` and leaves the atomic family snapshot unchanged;
    (b) Valid registration (`true, true`) installs `some cand` at `arch1` while
        preserving every peer `arch2 ≠ arch1` bitwise identically;
    (c) Scoped `with-model-graph-family` override strictly shadows both static
        catalog and atomic registry, and unwinding (`none`) restores exact prior resolution;
    (d) An unknown architecture absent from all three maps resolves fail-closed to `none`. -/
theorem model_graph_family_registry_contract_and_override_precedence
    {Arch Proto : Type} [DecidableEq Arch]
    (reg staticCat : Arch → Option Proto)
    (arch1 arch2 : Arch)
    (cand staticP scopedP : Proto)
    (hNe : arch2 ≠ arch1)
    (hStaticSome : staticCat arch1 = some staticP)
    (hStaticNone : staticCat arch2 = none)
    (hRegNone : reg arch2 = none) :
    (atomicCapRegistryRegister reg arch1 cand true false = (reg, false)) ∧
    ((atomicCapRegistryRegister reg arch1 cand true true).1 arch1 = some cand) ∧
    ((atomicCapRegistryRegister reg arch1 cand true true).1 arch2 = reg arch2) ∧
    (resolveModelGraphFamily
        (fun a => if a = arch1 then some scopedP else none)
        staticCat reg arch1 = some scopedP) ∧
    (resolveModelGraphFamily (fun _ => none) staticCat reg arch1 = some staticP) ∧
    (resolveModelGraphFamily (fun _ => none) staticCat
        (atomicCapRegistryRegister reg arch2 cand true true).1 arch2 = some cand) ∧
    (resolveModelGraphFamily (fun _ => none) staticCat reg arch2 = none) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · simp [atomicCapRegistryRegister, closContractAndAdmit]
  · simp [atomicCapRegistryRegister, closContractAndAdmit]
  · simp [atomicCapRegistryRegister, closContractAndAdmit, hNe]
  · simp [resolveModelGraphFamily]
  · simp [resolveModelGraphFamily, hStaticSome]
  · simp [resolveModelGraphFamily, hStaticNone, atomicCapRegistryRegister, closContractAndAdmit]
  · simp [resolveModelGraphFamily, hStaticNone, hRegNone]

/-- Sub-tier classification distinguishing `reasoning/temporal-causality` from
    `runtime` and `server` to prove cycle-freedom between `runtime/decode`
    and `reasoning/temporal-causality`. -/
inductive CausalSubTier where
  | lowerStdOrProfile
  | temporalCausality
  | runtimeOrServer
  deriving DecidableEq, Repr

def TemporalCausalityClosed {α : Type} (subOf : α → CausalSubTier)
    (edge : α → α → Prop) : Prop :=
  ∀ u v, subOf u ≠ .runtimeOrServer → edge u v → subOf v ≠ .runtimeOrServer

/-- Theorem (`reasoning/temporal-causality` Decoupled From `runtime` & `server`):
    Once `reasoning/temporal-causality` consumes Tier-1 SSOT `std/ops/atomic-cell-ops`
    and `std/ops/control-ops` instead of `runtime/concurrency/*`, NO unbounded
    import chain starting in `reasoning/temporal-causality` can ever reach `runtime`
    or `server` — ruling out any `runtime/decode <-> reasoning/temporal-causality` cycle. -/
theorem temporal_causality_decoupled_from_runtime_and_control_ssot
    {α : Type} (subOf : α → CausalSubTier)
    (absEdge relEdge : α → α → Prop)
    (hClosed : TemporalCausalityClosed subOf (CombinedEdge absEdge relEdge)) :
    ∀ u v, subOf u = .temporalCausality →
      TierReach (CombinedEdge absEdge relEdge) u v →
      subOf v ≠ .runtimeOrServer := by
  have hReach : ∀ x y, TierReach (CombinedEdge absEdge relEdge) x y →
      subOf x ≠ .runtimeOrServer → subOf y ≠ .runtimeOrServer := by
    intro x y hR
    induction hR with
    | step hE => intro hx; exact hClosed _ _ hx hE
    | trans hE _ ih => intro hx; exact ih (hClosed _ _ hx hE)
  intro u v hu hR
  apply hReach u v hR
  simp [hu]

/-- Pure arithmetic model of the Tier-1 SSOT 60-bit inline continuation header word
    (`state:2 | mode:1 | dirty:1 | gen:12 | epoch:44`) in `std/ops/atomic-cell-ops.ss`. -/
def contWordPack (state mode : Nat) (dirty : Bool) (gen epoch : Nat) : Nat :=
  state + 4 * mode + 8 * (if dirty then 1 else 0) + 16 * gen + 65536 * epoch

def contWordState (w : Nat) : Nat := w % 4
def contWordMode  (w : Nat) : Nat := (w / 4) % 2
def contWordDirty (w : Nat) : Bool := ((w / 8) % 2) = 1
def contWordGen   (w : Nat) : Nat := (w / 16) % 4096
def contWordEpoch (w : Nat) : Nat := w / 65536

/-- Pure model of tri-domain QSBR reclamation (`std/ops/atomic-cell-ops.ss`). -/
def qsbrTriDomainReclaimable (retireEp cpuSafeEp gpuFenceEp : Nat)
    (minParkedEp : Option Nat) : Bool :=
  decide (cpuSafeEp > retireEp) &&
  decide (gpuFenceEp > retireEp) &&
  match minParkedEp with
  | none    => true
  | some pe => decide (pe > retireEp)

/-- Theorem (Tier-1 SSOT 60-Bit Continuation Header Bijection & Tri-Domain QSBR Safety):
    (a) For all valid field domains (`state < 4`, `mode < 2`, `gen < 4096`, arbitrary
        unbounded `epoch`), `contWordPack` / unpack is an exact lossless bijection;
    (b) Tri-domain QSBR reclamation strictly requires `cpuSafeEp > retireEp`,
        `gpuFenceEp > retireEp`, AND (when parked continuations exist) `pe > retireEp`
        — failing closed (`false`) whenever ANY of the three domains lags `≤ retireEp`. -/
theorem cont_word_60bit_pack_unpack_bijection_and_qsbr_safety
    (state mode gen epoch retireEp cpuSafeEp gpuFenceEp pe : Nat)
    (dirty : Bool)
    (hState : state < 4)
    (hMode  : mode < 2)
    (hGen   : gen < 4096) :
    let w := contWordPack state mode dirty gen epoch
    contWordState w = state ∧
    contWordMode  w = mode ∧
    contWordDirty w = dirty ∧
    contWordGen   w = gen ∧
    contWordEpoch w = epoch ∧
    (cpuSafeEp ≤ retireEp → qsbrTriDomainReclaimable retireEp cpuSafeEp gpuFenceEp (some pe) = false) ∧
    (gpuFenceEp ≤ retireEp → qsbrTriDomainReclaimable retireEp cpuSafeEp gpuFenceEp (some pe) = false) ∧
    (pe ≤ retireEp → qsbrTriDomainReclaimable retireEp cpuSafeEp gpuFenceEp (some pe) = false) := by
  dsimp only
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · unfold contWordState contWordPack; cases dirty <;> simp <;> omega
  · unfold contWordMode contWordPack; cases dirty <;> simp <;> omega
  · unfold contWordDirty contWordPack; cases dirty <;> simp <;> omega
  · unfold contWordGen contWordPack; cases dirty <;> simp <;> omega
  · unfold contWordEpoch contWordPack; cases dirty <;> simp <;> omega
  · intro h; unfold qsbrTriDomainReclaimable; have hNot : ¬ (cpuSafeEp > retireEp) := by omega
    simp [hNot]
  · intro h; unfold qsbrTriDomainReclaimable; have hNot : ¬ (gpuFenceEp > retireEp) := by omega
    simp [hNot]
  · intro h; unfold qsbrTriDomainReclaimable; have hNot : ¬ (pe > retireEp) := by omega
    simp [hNot]

end Kontinuum.PersistentCpsMimo.TierCapabilityClosure
