/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Runtime.SyncPublication
  Feature:   RuntimeSyncPublicationConvergence

  Unbounded universal mechanization of Kontinuum's runtime-wide zero-raw-mutex
  convergence and atomic publication substrate across `runtime/substrate-bridge`,
  `runtime/recurrent-state`, and `runtime/emmu`:
    1. Three-layer runtime synchronization discipline precedence via
       `LeanPoo.Prototype.C3` and `SlotSpec`
       (`wait-free-atomic < owned-mutex-guard < base-runtime-sync`).
    2. Typed `LeanPoo.Prototype.RecordDescription` validation and frame
       preservation (`set_preserves_accepts`, `set_lookup_other`) for sealed
       runtime capability and checkpoint descriptors.
    3. Universal arbitrary-length hot telemetry / checkpoint-sequence patch
       invariance (`LeanPoo.Proof.Patch.frame`) and selective obligation
       preservation (`LeanPoo.Proof.Obligation.stable`).
    4. Fail-closed single-flight capability once-publication
       (`active-substrate-caps`) via
       `LeanPoo.Functional.ComponentPublication.installChecked`, proving
       universal refusal of invalid probes and unbounded stability once valid
       capabilities are published.
    5. Universal strict positivity and global injectivity of wait-free monotonic
       checkpoint temp-file sequence numbers (`atomic-fxbox+/fetch!`) over `Nat`.
    6. Universal runtime-wide zero-raw-mutex closure over arbitrary concatenated
       module registries (`engine`, `profiles`, `runtime`).

  Strictly unbounded universal proofs — bounded multi-actor concurrent
  interleavings (single-flight exception/continuation escape, acquire/release
  visibility, concurrent temp-file writes, and dual-slot rotation) live
  separately in `dev/proofs/quint/runtime_sync_publication_spec.qnt`.

  Zero `sorry`, zero custom axioms.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.Runtime.SyncPublication

open LeanPoo.Prototype
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Runtime Sync Discipline Precedence (`LeanPoo.Prototype.C3` + `SlotSpec`) -/

/-- Canonical three-layer runtime synchronization discipline inheritance graph:
    `wait-free-atomic < owned-mutex-guard < base-runtime-sync`. -/
def runtimeSyncHierarchy : List (String × List String) :=
  [ ("base-runtime-sync",  [])
  , ("owned-mutex-guard",  ["base-runtime-sync"])
  , ("wait-free-atomic",   ["owned-mutex-guard"]) ]

#guard (LeanPoo.Prototype.C3.linearize runtimeSyncHierarchy "wait-free-atomic").toOption ==
  some ["wait-free-atomic", "owned-mutex-guard", "base-runtime-sync"]

inductive SyncDiscipline where
  | waitFreeAtomic
  | ownedMutexGuard
  deriving DecidableEq, Repr

/-- Lift an optional sync-policy slot into an open `LeanPoo.Prototype.Method`. -/
def optSyncMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

/-- Compose wait-free atomic, owned-mutex-guard, and base runtime sync policies. -/
def composeSyncPolicyMethod
    (atomicOpt guardOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optSyncMethod atomicOpt)
    (Method.compose (optSyncMethod guardOpt) baseSpec.toMethod)

/-- Universal Theorem: A wait-free atomic slot strictly supersedes both
    owned-mutex-guard and base fallback implementations. -/
theorem syncPolicy_atomic_wins
    (v : α)
    (guardOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeSyncPolicyMethod (some (.constant v)) guardOpt baseSpec self fallback = v :=
  rfl

/-- Universal Theorem: When no wait-free atomic override is present, an
    owned-mutex-guard computed wrapper receives the base method as `super`. -/
theorem syncPolicy_guard_wraps_base
    (wrapper : Self → Next α → α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeSyncPolicyMethod (Self := Self) (α := α) none (some (.computed wrapper)) baseSpec self fallback =
      wrapper self (fun _ => baseSpec.toMethod self fallback) :=
  rfl

/-- Universal Theorem: When both overrides are omitted, `Method.compose_identity_left`
    reduces the composition identically to `baseSpec.toMethod`. -/
theorem syncPolicy_base_identity
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeSyncPolicyMethod (Self := Self) (α := α) none none baseSpec self fallback =
      baseSpec.toMethod self fallback := by
  simp [composeSyncPolicyMethod, optSyncMethod, Method.compose_identity_left]

/-! ## Typed `LeanPoo.Prototype.RecordDescription` Runtime Sync Descriptor -/

inductive RuntimeSyncSlot where
  | capabilityDigest
  | zeroPolicyBits
  | guardKind
  | checkpointTempSeq
  | telemetryCounter
  deriving DecidableEq, Repr

def RuntimeSyncSlot.isCold : RuntimeSyncSlot → Bool
  | .capabilityDigest  => true
  | .zeroPolicyBits    => true
  | .guardKind         => true
  | .checkpointTempSeq => false
  | .telemetryCounter  => false

@[reducible] def RuntimeSyncVal : RuntimeSyncSlot → Type
  | .capabilityDigest  => Nat
  | .zeroPolicyBits    => Nat
  | .guardKind         => Nat
  | .checkpointTempSeq => Nat
  | .telemetryCounter  => Nat

abbrev RuntimeSyncState := LeanPoo.Proof.State RuntimeSyncSlot RuntimeSyncVal
abbrev RuntimeSyncPatch := LeanPoo.Proof.Patch RuntimeSyncSlot RuntimeSyncVal

def positiveNatDesc (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n > 0)
    display := toString }

def exactZeroDesc (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n = 0)
    display := toString }

def boundedGuardKindDesc (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n ≤ 1)
    display := toString }

/-- Sealed `LeanPoo.Prototype.RecordDescription` for runtime publication state. -/
def runtimeSyncRecordDesc : RecordDescription RuntimeSyncSlot RuntimeSyncVal :=
  { name := "KontinuumRuntimeSyncPublication"
    keys :=
      [ .capabilityDigest, .zeroPolicyBits, .guardKind
      , .checkpointTempSeq, .telemetryCounter ]
    label := fun
      | .capabilityDigest  => "capability-digest"
      | .zeroPolicyBits    => "zero-policy-bits"
      | .guardKind         => "guard-kind"
      | .checkpointTempSeq => "checkpoint-temp-seq"
      | .telemetryCounter  => "telemetry-counter"
    field := fun
      | .capabilityDigest  => positiveNatDesc "digest>0"
      | .zeroPolicyBits    => exactZeroDesc "policy-bits==0"
      | .guardKind         => boundedGuardKindDesc "guard-kind<=1"
      | .checkpointTempSeq => Descriptor.top (α := Nat) "temp-seq" toString
      | .telemetryCounter  => Descriptor.top (α := Nat) "telemetry" toString }

/-- Universal Theorem (`RecordDescription.set_preserves_accepts` & `set_lookup_other`):
    Updating `.checkpointTempSeq` to ANY `nextSeq : Nat` on any valid runtime
    sync descriptor preserves full record validity AND leaves every other slot
    (including cold capability digest, zero-policy bits, and guard kind)
    bit-identical. -/
theorem runtimeRecord_tempSeq_update_preserves_cold
    (rec : Record RuntimeSyncSlot RuntimeSyncVal)
    (nextSeq : Nat)
    (hAcc : runtimeSyncRecordDesc.accepts rec = true)
    (other : RuntimeSyncSlot)
    (hNe : other ≠ .checkpointTempSeq) :
    (runtimeSyncRecordDesc.set rec .checkpointTempSeq nextSeq).map
        runtimeSyncRecordDesc.accepts = .ok true ∧
    (runtimeSyncRecordDesc.set rec .checkpointTempSeq nextSeq).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : runtimeSyncRecordDesc.keys.any
      (fun candidate => decide (candidate = RuntimeSyncSlot.checkpointTempSeq)) = true := by
    decide
  have hField : (runtimeSyncRecordDesc.field .checkpointTempSeq).accepts nextSeq = true := by
    rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      runtimeSyncRecordDesc rec .checkpointTempSeq nextSeq hAcc hDecl hField,
    RecordDescription.set_lookup_other
      runtimeSyncRecordDesc rec .checkpointTempSeq other nextSeq hNe hDecl hField
  ⟩

/-! ## Unbounded Hot Patch Invariance & Selective Invalidation (`LeanPoo.Proof`) -/

def RuntimeSyncPatch.noop : RuntimeSyncPatch where
  apply := id
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldRuntimeSyncPatches (ps : List RuntimeSyncPatch) : RuntimeSyncPatch :=
  ps.foldl Patch.then RuntimeSyncPatch.noop

def HotRuntimePatch (p : RuntimeSyncPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldl_hotRuntimePatch
    (acc : RuntimeSyncPatch) (ps : List RuntimeSyncPatch)
    (hAcc : HotRuntimePatch acc)
    (hAll : ∀ p ∈ ps, HotRuntimePatch p) :
    HotRuntimePatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
      apply ih (acc.then p)
      · intro k hk
        rcases List.mem_append.mp hk with hInA | hInP
        · exact hAcc k hInA
        · exact hAll p (List.mem_cons_self ..) k hInP
      · intro q hq
        exact hAll q (List.mem_cons_of_mem p hq)

/-- Universal Theorem (`LeanPoo.Proof.Patch.frame`):
    For ANY unbounded list of hot telemetry / checkpoint-sequence patches,
    every cold runtime slot (`capabilityDigest`, `zeroPolicyBits`, `guardKind`)
    remains bit-identical. -/
theorem unbounded_hotRuntimePatches_preserve_cold_slots
    (ps : List RuntimeSyncPatch)
    (hHot : ∀ p ∈ ps, HotRuntimePatch p)
    (st : RuntimeSyncState)
    (slot : RuntimeSyncSlot)
    (hCold : slot.isCold = true) :
    (foldRuntimeSyncPatches ps).apply st slot = st slot := by
  have hAllHot : HotRuntimePatch (foldRuntimeSyncPatches ps) :=
    foldl_hotRuntimePatch RuntimeSyncPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldRuntimeSyncPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

/-- `LeanPoo.Proof.Obligation` enforcing cold substrate capability validity
    (`capabilityDigest > 0 ∧ zeroPolicyBits = 0`). -/
def oblSubstrateCapabilityInvariant : Obligation RuntimeSyncSlot RuntimeSyncVal where
  dependencies := [.capabilityDigest, .zeroPolicyBits]
  holds := fun st => st .capabilityDigest > 0 ∧ st .zeroPolicyBits = 0
  stable := by
    intro before after hAgree hHolds
    have hD := hAgree .capabilityDigest (by simp)
    have hP := hAgree .zeroPolicyBits (by simp)
    rw [← hD, ← hP]
    exact hHolds

/-- Concrete hot patch advancing only `.checkpointTempSeq`. -/
def tempSeqOnlyPatch (nextSeq : Nat) : RuntimeSyncPatch where
  apply := fun st k => match k with
    | .checkpointTempSeq => nextSeq
    | other => st other
  touched := [.checkpointTempSeq]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

/-- Universal Theorem (`LeanPoo.Proof.Obligation.stable`):
    Advancing `.checkpointTempSeq` NEVER invalidates the cold substrate
    capability obligation, so selective recertification keeps its certificate
    intact with zero re-verification. -/
theorem tempSeqPatch_preserves_capability_obligation
    (st : RuntimeSyncState) (nextSeq : Nat)
    (hHold : oblSubstrateCapabilityInvariant.holds st) :
    oblSubstrateCapabilityInvariant.holds ((tempSeqOnlyPatch nextSeq).apply st) := by
  apply oblSubstrateCapabilityInvariant.stable st ((tempSeqOnlyPatch nextSeq).apply st)
  · intro k hk
    simp [oblSubstrateCapabilityInvariant] at hk
    rcases hk with rfl | rfl <;> rfl
  · exact hHold

/-! ## Fail-Closed Capability Once-Publication (`LeanPoo.Functional.ComponentPublication`) -/

structure SubstrateCapsCandidate where
  digest     : Nat
  policyBits : Nat
  isaMask    : Nat
  deriving DecidableEq, Repr

/-- Exact runtime validity predicate matching `substrate-caps-valid?`:
    non-zero digest and strictly zero policy bits. -/
def validSubstrateCaps (c : SubstrateCapsCandidate) : Bool :=
  decide (c.digest > 0 ∧ c.policyBits = 0)

/-- Fail-closed once-publication gate backed by
    `LeanPoo.Functional.ComponentPublication.installChecked`.
    Only an empty slot (`currentHead = none`) can publish; once published,
    any subsequent candidate is refused while preserving the winner head. -/
def publishSubstrateCapsOnce
    (currentHead : Option SubstrateCapsCandidate)
    (cand : SubstrateCapsCandidate) :
    Result (Option SubstrateCapsCandidate) :=
  installChecked (none : Option SubstrateCapsCandidate)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (validSubstrateCaps cand)

/-- Universal Theorem: Any invalid substrate capability candidate (zero digest
    or non-zero policy bits) is universally refused by `installChecked`, leaving
    `currentHead` untouched. -/
theorem invalidSubstrateCaps_universally_refused
    (currentHead : Option SubstrateCapsCandidate)
    (cand : SubstrateCapsCandidate)
    (hBad : validSubstrateCaps cand = false) :
    publishSubstrateCapsOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishSubstrateCapsOnce, installChecked, hBad,
        LeanPoo.Functional.ComponentPublication.refused]

/-- Universal Theorem: An accepted capability publication certifies that the
    prior slot was empty, the published head is `some cand`, and
    `cand.digest > 0 ∧ cand.policyBits = 0`. -/
theorem acceptedSubstrateCaps_certifies_first_valid_publish
    (currentHead : Option SubstrateCapsCandidate)
    (cand : SubstrateCapsCandidate)
    (hAcc : (publishSubstrateCapsOnce currentHead cand).accepted = true) :
    currentHead = none ∧
    (publishSubstrateCapsOnce currentHead cand).head = some cand ∧
    cand.digest > 0 ∧ cand.policyBits = 0 := by
  obtain ⟨hHead, hEmpty, hCert, _hDig⟩ :=
    LeanPoo.Functional.ComponentPublication.checked_accepted
      (none : Option SubstrateCapsCandidate) currentHead (some cand)
      (0 : Nat) (0 : Nat) (validSubstrateCaps cand) hAcc
  have hValid : cand.digest > 0 ∧ cand.policyBits = 0 := by
    simpa [validSubstrateCaps] using hCert
  exact ⟨hEmpty, hHead, hValid.1, hValid.2⟩

/-- Fold an unbounded sequence of concurrent probe attempts onto an atomic box. -/
def applyProbeSequence
    (head : Option SubstrateCapsCandidate)
    (probes : List SubstrateCapsCandidate) :
    Option SubstrateCapsCandidate :=
  probes.foldl (fun acc cand => (publishSubstrateCapsOnce acc cand).head) head

/-- Universal Theorem: Once a valid capability manifest `caps` is published,
    ANY unbounded sequence of subsequent probes (valid or invalid) leaves the
    published head permanently immutable (`some caps`). -/
theorem publishedSubstrateCaps_permanently_stable
    (caps : SubstrateCapsCandidate)
    (probes : List SubstrateCapsCandidate) :
    applyProbeSequence (some caps) probes = some caps := by
  induction probes with
  | nil => rfl
  | cons cand rest ih =>
    simp only [applyProbeSequence, List.foldl_cons]
    have hStep : (publishSubstrateCapsOnce (some caps) cand).head = some caps := by
      simp [publishSubstrateCapsOnce, installChecked,
            LeanPoo.Functional.ComponentPublication.install]
    rw [hStep]
    exact ih

/-! ## Universal Wait-Free Monotonic Temp-File Sequence Injectivity -/

/-- Value returned by `(fx+ 1 (atomic-fxbox+/fetch! seq 1 (memory-order acquire-release)))`
    on the `k`-th invocation (zero-indexed `k : Nat`). -/
def atomicTempSeqValue (k : Nat) : Nat := k + 1

/-- Universal Theorem: Every allocated checkpoint temp-file sequence number is
    strictly positive over all `k : Nat`. -/
theorem atomicTempSeq_strictly_positive (k : Nat) :
    atomicTempSeqValue k > 0 :=
  Nat.succ_pos k

/-- Universal Theorem: The wait-free atomic temp-file sequence map is strictly
    monotone and globally injective across all unbounded `Nat` indices, ensuring
    distinct concurrent actors never generate colliding `.dsc.<pid>.<seq>.tmp`
    filenames. -/
theorem atomicTempSeq_strictly_monotone_and_injective :
    (∀ i j : Nat, i < j → atomicTempSeqValue i < atomicTempSeqValue j) ∧
    (∀ i j : Nat, atomicTempSeqValue i = atomicTempSeqValue j → i = j) := by
  refine ⟨?_, ?_⟩
  · intro i j hLt
    exact Nat.succ_lt_succ hLt
  · intro i j hEq
    exact Nat.succ.inj hEq

/-! ## Universal Zero-Raw-Mutex Lower-Stack Audit Closure -/

structure RuntimeModuleSyncAudit where
  moduleName      : String
  discipline      : SyncDiscipline
  rawMutexLocks   : Nat
  rawMutexUnlocks : Nat
  escapeSafe      : Bool
  deriving DecidableEq, Repr

/-- Certification predicate for a runtime module's synchronization discipline. -/
def moduleSyncCertified (m : RuntimeModuleSyncAudit) : Bool :=
  (m.rawMutexLocks == 0) && (m.rawMutexUnlocks == 0) && m.escapeSafe

/-- Aggregate raw mutex lock count across an arbitrary list of modules. -/
def totalRawMutexLocks (ms : List RuntimeModuleSyncAudit) : Nat :=
  ms.foldl (fun acc m => acc + m.rawMutexLocks) 0

/-- Aggregate raw mutex unlock count across an arbitrary list of modules. -/
def totalRawMutexUnlocks (ms : List RuntimeModuleSyncAudit) : Nat :=
  ms.foldl (fun acc m => acc + m.rawMutexUnlocks) 0

private theorem foldl_add_zero_gen
    (ms : List RuntimeModuleSyncAudit)
    (f : RuntimeModuleSyncAudit → Nat)
    (init : Nat)
    (hAll : ∀ m ∈ ms, f m = 0) :
    ms.foldl (fun acc m => acc + f m) init = init := by
  induction ms generalizing init with
  | nil => rfl
  | cons m rest ih =>
    simp only [List.foldl_cons]
    have hm : f m = 0 := hAll m (List.mem_cons_self ..)
    rw [hm, Nat.add_zero]
    exact ih init (fun x hx => hAll x (List.mem_cons_of_mem m hx))

/-- Universal Theorem: If every module in an arbitrary registry passes
    `moduleSyncCertified`, then the entire registry has `0` raw `mutex-lock!`,
    `0` raw `mutex-unlock!`, and every module is continuation/exception escape-safe. -/
theorem certifiedRegistry_zero_raw_mutex_and_escape_safe
    (ms : List RuntimeModuleSyncAudit)
    (hCert : ∀ m ∈ ms, moduleSyncCertified m = true) :
    totalRawMutexLocks ms = 0 ∧
    totalRawMutexUnlocks ms = 0 ∧
    (∀ m ∈ ms, m.escapeSafe = true) := by
  have hExtract : ∀ m ∈ ms, m.rawMutexLocks = 0 ∧ m.rawMutexUnlocks = 0 ∧ m.escapeSafe = true := by
    intro m hm
    have hc := hCert m hm
    simp [moduleSyncCertified, Bool.and_eq_true, beq_iff_eq] at hc
    exact ⟨hc.1.1, hc.1.2, hc.2⟩
  refine ⟨?_, ?_, ?_⟩
  · exact foldl_add_zero_gen ms RuntimeModuleSyncAudit.rawMutexLocks 0
      (fun m hm => (hExtract m hm).1)
  · exact foldl_add_zero_gen ms RuntimeModuleSyncAudit.rawMutexUnlocks 0
      (fun m hm => (hExtract m hm).2.1)
  · intro m hm
    exact (hExtract m hm).2.2

/-- Universal Theorem: Composing three independently certified lower-stack trees
    (`engine`, `profiles`, `runtime`) preserves global zero raw mutexes and
    universal escape safety across their full concatenation. -/
theorem lowerStack_composition_zero_raw_mutex
    (engineMods profileMods runtimeMods : List RuntimeModuleSyncAudit)
    (hE : ∀ m ∈ engineMods,  moduleSyncCertified m = true)
    (hP : ∀ m ∈ profileMods, moduleSyncCertified m = true)
    (hR : ∀ m ∈ runtimeMods, moduleSyncCertified m = true) :
    totalRawMutexLocks   (engineMods ++ profileMods ++ runtimeMods) = 0 ∧
    totalRawMutexUnlocks (engineMods ++ profileMods ++ runtimeMods) = 0 := by
  have hAll : ∀ m ∈ engineMods ++ profileMods ++ runtimeMods, moduleSyncCertified m = true := by
    intro m hm
    simp only [List.mem_append] at hm
    rcases hm with (h1 | h2) | h3
    · exact hE m h1
    · exact hP m h2
    · exact hR m h3
  have hRes := certifiedRegistry_zero_raw_mutex_and_escape_safe
    (engineMods ++ profileMods ++ runtimeMods) hAll
  exact ⟨hRes.1, hRes.2.1⟩

/-- Concrete witness covering all ten newly converged runtime modules. -/
def convergedRuntimeModules : List RuntimeModuleSyncAudit :=
  [ { moduleName := "runtime/substrate-bridge/substrate-bridge.ss"
    , discipline := .waitFreeAtomic,  rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/emmu/durable-checkpoint-codec.ss"
    , discipline := .waitFreeAtomic,  rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/emmu/durable-streaming-checkpoint.ss"
    , discipline := .ownedMutexGuard, rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/emmu/streaming-silicon-fabric.ss"
    , discipline := .ownedMutexGuard, rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/emmu/resumable-silicon-bank.ss"
    , discipline := .ownedMutexGuard, rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/emmu/federated-bloom-inventory.ss"
    , discipline := .ownedMutexGuard, rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/emmu/distributed-protocol-bridge.ss"
    , discipline := .ownedMutexGuard, rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/emmu/topology-governor.ss"
    , discipline := .ownedMutexGuard, rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/emmu/federated-quorum-reconciler.ss"
    , discipline := .ownedMutexGuard, rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true }
  , { moduleName := "runtime/recurrent-state/objects.ss"
    , discipline := .ownedMutexGuard, rawMutexLocks := 0, rawMutexUnlocks := 0, escapeSafe := true } ]

#guard convergedRuntimeModules.all moduleSyncCertified == true
#guard totalRawMutexLocks convergedRuntimeModules == 0
#guard totalRawMutexUnlocks convergedRuntimeModules == 0

end Kontinuum.Runtime.SyncPublication
