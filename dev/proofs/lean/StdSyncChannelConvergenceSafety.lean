/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Std.SyncChannelConvergence
  Feature:   StdSyncChannelConvergence

  Unbounded universal mechanization of Kontinuum's standard-library zero-raw-mutex
  convergence, lock-free overlap Actor channel/completion protocol, and wait-free
  atomic protocol-bundle snapshot registry across `std/algorithms` and
  `std/contracts`:
    1. Four-tier native synchronization discipline precedence via
       `LeanPoo.Prototype.C3` and `SlotSpec`
       (`wait-free-atomic < lock-free-channel-completion < owned-mutex-guard < base-std-sync`).
    2. Typed `LeanPoo.Prototype.RecordDescription` validation and frame
       preservation (`set_preserves_accepts`, `set_lookup_other`) for sealed
       `Std` synchronization state records.
    3. Universal arbitrary-length hot-slot patch invariance
       (`LeanPoo.Proof.Patch.frame`) and selective obligation stability
       (`LeanPoo.Proof.Obligation.stable`).
    4. Unbounded protocol-bundle registry monotonicity, fail-closed purity on
       failed/aborted composition, universal `List.Nodup` at-most-once
       activation across arbitrary event streams, and fail-closed
       `LeanPoo.Functional.ComponentPublication.installChecked` stability.
    5. Unbounded FIFO overlap-channel + one-shot completion request bijection
       (strict positivity, global `Nat` injectivity, zero pipelined aliasing,
       and exact FIFO drain length preservation over arbitrary queue depths).
    6. Unbounded foundational-stack zero-raw-mutex closure over arbitrary
       concatenated module registries (`engine ++ profiles ++ runtime ++ std`).

  Strictly unbounded universal proofs — bounded multi-actor concurrent
  interleavings (pipelined launcher races, worker exception/`call/cc` escape
  completion wakeup, close-while-queued drain, racing bundle activators, and
  store-directory guard unwind) live separately in
  `dev/proofs/quint/std_sync_channel_convergence_spec.qnt`.

  Zero `sorry`, zero custom axioms.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.Std.SyncChannelConvergence

open LeanPoo.Prototype
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Four-Tier Native Sync Precedence (`LeanPoo.Prototype.C3` + `SlotSpec`) -/

/-- Canonical four-tier standard-library synchronization discipline hierarchy:
    `wait-free-atomic < lock-free-channel-completion < owned-mutex-guard < base-std-sync`. -/
def stdSyncHierarchy : List (String × List String) :=
  [ ("base-std-sync",                [])
  , ("owned-mutex-guard",            ["base-std-sync"])
  , ("lock-free-channel-completion", ["owned-mutex-guard"])
  , ("wait-free-atomic",             ["lock-free-channel-completion"]) ]

#guard (LeanPoo.Prototype.C3.linearize stdSyncHierarchy "wait-free-atomic").toOption ==
  some ["wait-free-atomic", "lock-free-channel-completion", "owned-mutex-guard", "base-std-sync"]

inductive StdSyncPrimitive where
  | waitFreeAtomic
  | lockFreeChannelCompletion
  | ownedMutexGuard
  deriving DecidableEq, Repr

/-- Lift an optional sync-policy slot into an open `LeanPoo.Prototype.Method`. -/
def optStdSyncMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

/-- Compose wait-free atomic, lock-free channel/completion, owned-mutex-guard,
    and base standard-library synchronization policies. -/
def composeStdSyncPolicy
    (atomicOpt channelOpt guardOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optStdSyncMethod atomicOpt)
    (Method.compose (optStdSyncMethod channelOpt)
      (Method.compose (optStdSyncMethod guardOpt) baseSpec.toMethod))

/-- Universal Theorem: A wait-free atomic slot strictly supersedes channel,
    owned-mutex-guard, and base fallback policies. -/
theorem stdSyncPolicy_atomic_wins
    (v : α)
    (channelOpt guardOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeStdSyncPolicy (some (.constant v)) channelOpt guardOpt baseSpec self fallback = v :=
  rfl

/-- Universal Theorem: Without an atomic override, a lock-free channel/completion
    slot strictly supersedes owned-mutex-guard and base fallback policies. -/
theorem stdSyncPolicy_channel_wins_over_guard
    (v : α)
    (guardOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeStdSyncPolicy none (some (.constant v)) guardOpt baseSpec self fallback = v :=
  rfl

/-- Universal Theorem: Without atomic or channel overrides, owned-mutex-guard
    strictly supersedes the base fallback policy. -/
theorem stdSyncPolicy_guard_wins_over_base
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeStdSyncPolicy none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-- Universal Theorem: A computed slot at the channel/completion tier wraps the
    owned-mutex-guard fallback through `super`. -/
theorem stdSyncPolicy_channel_computed_wraps_guard
    (wrapper : Self → Next α → α) (g : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeStdSyncPolicy (Self := Self) (α := α)
      none (some (.computed wrapper)) (some (.constant g)) baseSpec self fallback
      = wrapper self (fun _ => g) :=
  rfl

/-- Universal Theorem: When all three upper tiers are omitted,
    `Method.compose_identity_left` reduces composition identically to `baseSpec.toMethod`. -/
theorem stdSyncPolicy_base_identity
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeStdSyncPolicy (Self := Self) (α := α) none none none baseSpec self fallback =
      baseSpec.toMethod self fallback := by
  simp [composeStdSyncPolicy, optStdSyncMethod, Method.compose_identity_left]

/-! ## Typed `LeanPoo.Prototype.RecordDescription` for `Std` Sync State -/

inductive StdSyncSlot where
  | disciplineCode
  | rawMutexBudget
  | overlapSeq
  | bundleSnapSize
  | tempNonce
  deriving DecidableEq, Repr

def StdSyncSlot.isCold : StdSyncSlot → Bool
  | .disciplineCode => true
  | .rawMutexBudget => true
  | .overlapSeq     => false
  | .bundleSnapSize => false
  | .tempNonce      => false

@[reducible] def StdSyncVal : StdSyncSlot → Type
  | .disciplineCode => Nat
  | .rawMutexBudget => Nat
  | .overlapSeq     => Nat
  | .bundleSnapSize => Nat
  | .tempNonce      => Nat

abbrev StdSyncState := LeanPoo.Proof.State StdSyncSlot StdSyncVal
abbrev StdSyncPatch := LeanPoo.Proof.Patch StdSyncSlot StdSyncVal

def boundedDisciplineDesc (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n ≤ 2)
    display := toString }

def exactZeroBudgetDesc (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n = 0)
    display := toString }

/-- Sealed `LeanPoo.Prototype.RecordDescription` for `Std` sync convergence state. -/
def stdSyncRecordDesc : RecordDescription StdSyncSlot StdSyncVal :=
  { name := "KontinuumStdSyncChannelConvergence"
    keys :=
      [ .disciplineCode, .rawMutexBudget, .overlapSeq, .bundleSnapSize, .tempNonce ]
    label := fun
      | .disciplineCode => "discipline-code"
      | .rawMutexBudget => "raw-mutex-budget"
      | .overlapSeq     => "overlap-seq"
      | .bundleSnapSize => "bundle-snap-size"
      | .tempNonce      => "temp-nonce"
    field := fun
      | .disciplineCode => boundedDisciplineDesc "discipline<=2"
      | .rawMutexBudget => exactZeroBudgetDesc "raw-mutex==0"
      | .overlapSeq     => Descriptor.top (α := Nat) "overlap-seq" toString
      | .bundleSnapSize => Descriptor.top (α := Nat) "bundle-snap-size" toString
      | .tempNonce      => Descriptor.top (α := Nat) "temp-nonce" toString }

/-- Universal Theorem (`RecordDescription.set_preserves_accepts` & `set_lookup_other`):
    Advancing `.overlapSeq` to ANY `nextSeq : Nat` preserves full record validity
    and leaves every other slot (including cold `disciplineCode` and
    `rawMutexBudget`) bit-identical. -/
theorem stdRecord_overlapSeq_update_preserves_cold
    (rec : Record StdSyncSlot StdSyncVal)
    (nextSeq : Nat)
    (hAcc : stdSyncRecordDesc.accepts rec = true)
    (other : StdSyncSlot)
    (hNe : other ≠ .overlapSeq) :
    (stdSyncRecordDesc.set rec .overlapSeq nextSeq).map
        stdSyncRecordDesc.accepts = .ok true ∧
    (stdSyncRecordDesc.set rec .overlapSeq nextSeq).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : stdSyncRecordDesc.keys.any
      (fun candidate => decide (candidate = StdSyncSlot.overlapSeq)) = true := by
    decide
  have hField : (stdSyncRecordDesc.field .overlapSeq).accepts nextSeq = true := by
    rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      stdSyncRecordDesc rec .overlapSeq nextSeq hAcc hDecl hField,
    RecordDescription.set_lookup_other
      stdSyncRecordDesc rec .overlapSeq other nextSeq hNe hDecl hField
  ⟩

/-- Universal Theorem (`RecordDescription.set_preserves_accepts` & `set_lookup_other`):
    Updating `.bundleSnapSize` preserves full record validity and leaves every
    other slot bit-identical. -/
theorem stdRecord_bundleSnapSize_update_preserves_cold
    (rec : Record StdSyncSlot StdSyncVal)
    (nextSize : Nat)
    (hAcc : stdSyncRecordDesc.accepts rec = true)
    (other : StdSyncSlot)
    (hNe : other ≠ .bundleSnapSize) :
    (stdSyncRecordDesc.set rec .bundleSnapSize nextSize).map
        stdSyncRecordDesc.accepts = .ok true ∧
    (stdSyncRecordDesc.set rec .bundleSnapSize nextSize).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : stdSyncRecordDesc.keys.any
      (fun candidate => decide (candidate = StdSyncSlot.bundleSnapSize)) = true := by
    decide
  have hField : (stdSyncRecordDesc.field .bundleSnapSize).accepts nextSize = true := by
    rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      stdSyncRecordDesc rec .bundleSnapSize nextSize hAcc hDecl hField,
    RecordDescription.set_lookup_other
      stdSyncRecordDesc rec .bundleSnapSize other nextSize hNe hDecl hField
  ⟩

/-! ## Unbounded Hot Patch Invariance & Selective Invalidation (`LeanPoo.Proof`) -/

def StdSyncPatch.noop : StdSyncPatch where
  apply := id
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldStdSyncPatches (ps : List StdSyncPatch) : StdSyncPatch :=
  ps.foldl Patch.then StdSyncPatch.noop

def HotStdSyncPatch (p : StdSyncPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldl_hotStdSyncPatch
    (acc : StdSyncPatch) (ps : List StdSyncPatch)
    (hAcc : HotStdSyncPatch acc)
    (hAll : ∀ p ∈ ps, HotStdSyncPatch p) :
    HotStdSyncPatch (ps.foldl Patch.then acc) := by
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
    For ANY unbounded list of hot channel/bundle/nonce patches, every cold
    synchronization invariant slot (`disciplineCode`, `rawMutexBudget`) remains
    bit-identical. -/
theorem unbounded_hotStdSyncPatches_preserve_cold_slots
    (ps : List StdSyncPatch)
    (hHot : ∀ p ∈ ps, HotStdSyncPatch p)
    (st : StdSyncState)
    (slot : StdSyncSlot)
    (hCold : slot.isCold = true) :
    (foldStdSyncPatches ps).apply st slot = st slot := by
  have hAllHot : HotStdSyncPatch (foldStdSyncPatches ps) :=
    foldl_hotStdSyncPatch StdSyncPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldStdSyncPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

/-- `LeanPoo.Proof.Obligation` enforcing cold `Std` sync compliance
    (`disciplineCode ≤ 2 ∧ rawMutexBudget = 0`). -/
def oblStdSyncZeroRawMutex : Obligation StdSyncSlot StdSyncVal where
  dependencies := [.disciplineCode, .rawMutexBudget]
  holds := fun st => st .disciplineCode ≤ 2 ∧ st .rawMutexBudget = 0
  stable := by
    intro before after hAgree hHolds
    have hD := hAgree .disciplineCode (by simp)
    have hB := hAgree .rawMutexBudget (by simp)
    rw [← hD, ← hB]
    exact hHolds

/-- Concrete hot patch advancing only `.overlapSeq` and `.tempNonce`. -/
def overlapAndNonceHotPatch (nextSeq nextNonce : Nat) : StdSyncPatch where
  apply := fun st k => match k with
    | .overlapSeq => nextSeq
    | .tempNonce  => nextNonce
    | other       => st other
  touched := [.overlapSeq, .tempNonce]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

/-- Universal Theorem (`LeanPoo.Proof.Obligation.stable`):
    Advancing `.overlapSeq` and `.tempNonce` NEVER invalidates the cold
    zero-raw-mutex obligation, preserving its certificate with zero re-verification. -/
theorem overlapAndNoncePatch_preserves_obligation
    (st : StdSyncState) (nextSeq nextNonce : Nat)
    (hHold : oblStdSyncZeroRawMutex.holds st) :
    oblStdSyncZeroRawMutex.holds ((overlapAndNonceHotPatch nextSeq nextNonce).apply st) := by
  apply oblStdSyncZeroRawMutex.stable st ((overlapAndNonceHotPatch nextSeq nextNonce).apply st)
  · intro k hk
    simp [oblStdSyncZeroRawMutex] at hk
    rcases hk with rfl | rfl <;> rfl
  · exact hHold

/-! ## Unbounded Protocol-Bundle Snapshot Registry (Monotonicity, Purity & `Nodup`) -/

/-- Outcome of a serialized bundle-composition attempt under `with-owned-mutex-wait`. -/
inductive BundleActivationOutcome where
  | composeSucceeded
  | composeFailedOrEscaped
  deriving DecidableEq, Repr

/-- An activation event targeting a bundle identifier. -/
structure BundleActivationEvent where
  bundleId : String
  outcome  : BundleActivationOutcome
  deriving DecidableEq, Repr

/-- Pure transition of the immutable atomic bundle snapshot list:
    - If `bundleId` is already in `snap`, return `snap` unchanged (idempotent).
    - If `bundleId` is absent and composition succeeds, prepend `bundleId`.
    - If composition throws or escapes via continuation, leave `snap` unchanged
      (fail-closed purity). -/
def stepBundleSnapshot (snap : List String) (ev : BundleActivationEvent) : List String :=
  if ev.bundleId ∈ snap then
    snap
  else
    match ev.outcome with
    | .composeSucceeded       => ev.bundleId :: snap
    | .composeFailedOrEscaped => snap

/-- Fold an arbitrary finite stream of activation events over the snapshot. -/
def runBundleSnapshot (snap : List String) (evs : List BundleActivationEvent) : List String :=
  evs.foldl stepBundleSnapshot snap

/-- Single-step monotonicity: an already-activated bundle stays present. -/
theorem stepBundleSnapshot_monotone (snap : List String) (ev : BundleActivationEvent)
    (b : String) (hMem : b ∈ snap) :
    b ∈ stepBundleSnapshot snap ev := by
  unfold stepBundleSnapshot
  split
  · exact hMem
  · cases ev.outcome with
    | composeSucceeded => exact List.mem_cons_of_mem ev.bundleId hMem
    | composeFailedOrEscaped => exact hMem

/-- Universal Theorem: Once a bundle is published in the immutable atomic snapshot,
    it remains permanently visible across ANY arbitrary future sequence of
    activation, duplicate, or failed events. -/
theorem runBundleSnapshot_monotone (evs : List BundleActivationEvent) :
    ∀ (snap : List String) (b : String), b ∈ snap → b ∈ runBundleSnapshot snap evs := by
  induction evs with
  | nil =>
      intro snap b hMem
      exact hMem
  | cons ev rest ih =>
      intro snap b hMem
      exact ih (stepBundleSnapshot snap ev) b (stepBundleSnapshot_monotone snap ev b hMem)

/-- Universal Theorem: A failed or continuation-escaped composition event NEVER
    mutates the published atomic snapshot (fail-closed purity). -/
theorem stepBundleSnapshot_fail_closed (snap : List String) (b : String) :
    stepBundleSnapshot snap { bundleId := b, outcome := .composeFailedOrEscaped } = snap := by
  unfold stepBundleSnapshot
  split <;> rfl

/-- Single-step `List.Nodup` preservation: no bundle can be inserted twice. -/
theorem stepBundleSnapshot_nodup (snap : List String) (ev : BundleActivationEvent)
    (hNd : snap.Nodup) :
    (stepBundleSnapshot snap ev).Nodup := by
  unfold stepBundleSnapshot
  split
  · exact hNd
  · rename_i hNotMem
    cases ev.outcome with
    | composeSucceeded => exact List.nodup_cons.mpr ⟨hNotMem, hNd⟩
    | composeFailedOrEscaped => exact hNd

/-- Universal Theorem: Across ANY arbitrary finite event stream starting from a
    duplicate-free snapshot, every bundle symbol appears at most once (`List.Nodup`),
    proving unbounded idempotent at-most-once publication. -/
theorem runBundleSnapshot_nodup (evs : List BundleActivationEvent) :
    ∀ (snap : List String), snap.Nodup → (runBundleSnapshot snap evs).Nodup := by
  induction evs with
  | nil =>
      intro snap hNd
      exact hNd
  | cons ev rest ih =>
      intro snap hNd
      exact ih (stepBundleSnapshot snap ev) (stepBundleSnapshot_nodup snap ev hNd)

/-- Universal Theorem: Any bundle present in the final snapshot was either
    already present initially or backed by a `.composeSucceeded` event. -/
theorem runBundleSnapshot_mem_implies_succeeded (evs : List BundleActivationEvent) :
    ∀ (snap : List String) (b : String),
      b ∈ runBundleSnapshot snap evs →
      b ∈ snap ∨ { bundleId := b, outcome := .composeSucceeded } ∈ evs := by
  induction evs with
  | nil =>
      intro snap b hMem
      exact Or.inl hMem
  | cons ev rest ih =>
      intro snap b hMem
      rcases ih (stepBundleSnapshot snap ev) b hMem with hStep | hRest
      · unfold stepBundleSnapshot at hStep
        split at hStep
        · exact Or.inl hStep
        · cases hOut : ev.outcome with
          | composeSucceeded =>
              rw [hOut] at hStep
              rcases List.mem_cons.mp hStep with rfl | hInSnap
              · right
                cases ev
                simp at hOut
                subst hOut
                exact List.mem_cons_self
              · exact Or.inl hInSnap
          | composeFailedOrEscaped =>
              rw [hOut] at hStep
              exact Or.inl hStep
      · exact Or.inr (List.mem_cons_of_mem ev hRest)

/-! ## Fail-Closed Once-Publication via `LeanPoo.Functional.ComponentPublication` -/

/-- Sealed immutable snapshot publication certificate for `ProtocolBundleRegistry.`. -/
structure BundleSnapshotCert where
  activatedCount : Nat
  rawMutexCount  : Nat
  waitFreeRead   : Bool
  deriving DecidableEq, Repr

/-- Exact validity predicate: zero raw mutexes and wait-free read path. -/
def validBundleSnapshotCert (c : BundleSnapshotCert) : Bool :=
  decide (c.rawMutexCount = 0 ∧ c.waitFreeRead = true)

/-- Fail-closed once-publication gate backed by
    `LeanPoo.Functional.ComponentPublication.installChecked`. -/
def publishBundleCertOnce
    (currentHead : Option BundleSnapshotCert)
    (cand : BundleSnapshotCert) :
    Result (Option BundleSnapshotCert) :=
  installChecked (none : Option BundleSnapshotCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (validBundleSnapshotCert cand)

/-- Universal Theorem: Any non-conforming publication candidate is universally
    refused by `installChecked` without modifying `currentHead`. -/
theorem invalidBundleCert_universally_refused
    (currentHead : Option BundleSnapshotCert)
    (cand : BundleSnapshotCert)
    (hBad : validBundleSnapshotCert cand = false) :
    publishBundleCertOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishBundleCertOnce, installChecked, hBad,
        LeanPoo.Functional.ComponentPublication.refused]

/-- Universal Theorem: An accepted publication certifies an empty prior slot,
    zero raw mutexes, and wait-free read compliance. -/
theorem acceptedBundleCert_certifies_first_valid
    (currentHead : Option BundleSnapshotCert)
    (cand : BundleSnapshotCert)
    (hAcc : (publishBundleCertOnce currentHead cand).accepted = true) :
    currentHead = none ∧
    (publishBundleCertOnce currentHead cand).head = some cand ∧
    cand.rawMutexCount = 0 ∧ cand.waitFreeRead = true := by
  obtain ⟨hHead, hEmpty, hCert, _hDig⟩ :=
    LeanPoo.Functional.ComponentPublication.checked_accepted
      (none : Option BundleSnapshotCert) currentHead (some cand)
      (0 : Nat) (0 : Nat) (validBundleSnapshotCert cand) hAcc
  have hValid : cand.rawMutexCount = 0 ∧ cand.waitFreeRead = true := by
    simpa [validBundleSnapshotCert] using hCert
  exact ⟨hEmpty, hHead, hValid.1, hValid.2⟩

/-- Universal Theorem: Once a valid certificate is published (`some winner`),
    ANY unbounded list of subsequent publication attempts preserves `some winner`. -/
theorem publishedBundleCert_permanent
    (winner : BundleSnapshotCert)
    (candidates : List BundleSnapshotCert) :
    candidates.foldl (fun acc cand => (publishBundleCertOnce acc cand).head) (some winner)
      = some winner := by
  induction candidates with
  | nil => rfl
  | cons cand rest ih =>
      have hHead : (publishBundleCertOnce (some winner) cand).head = some winner := by
        simp [publishBundleCertOnce, installChecked,
              LeanPoo.Functional.ComponentPublication.install]
      simp only [List.foldl, hHead]
      exact ih

/-! ## Unbounded Overlap-Channel FIFO & One-Shot Completion Non-Aliasing -/

/-- Monotonic 1-based sequence allocator (`fx+ 1 (atomic-fxbox+/fetch! ...)`). -/
def monotonicSequenceId (priorCount : Nat) : Nat :=
  priorCount + 1

/-- Universal Theorem: Every allocated sequence or temp-file nonce is strictly positive. -/
theorem monotonicSequenceId_pos (k : Nat) :
    0 < monotonicSequenceId k :=
  Nat.succ_pos k

/-- Universal Theorem: Monotonic sequence allocation is globally injective across
    unbounded `Nat` — zero pipelined handle ID collisions and zero temp-path
    collisions. -/
theorem monotonicSequenceId_injective (a b : Nat)
    (hEq : monotonicSequenceId a = monotonicSequenceId b) :
    a = b :=
  Nat.succ.inj hEq

/-- An overlap draft request enqueued on the native `:std/sync/channel`,
    carrying its own dedicated one-shot `:std/sync/completion` token (`reqSeq`). -/
structure OverlapChannelRequest where
  reqSeq : Nat
  maxK   : Nat
  seed   : Nat
  deriving DecidableEq, Repr

/-- Outcome posted to the request's dedicated one-shot `:std/sync/completion`. -/
inductive CompletionResolution where
  | postedValue (seq : Nat) (draftCount : Nat)
  | postedError (seq : Nat)
  deriving DecidableEq, Repr

/-- Every completion resolution tags the exact `reqSeq` of its owning handle. -/
def completionOwnerSeq : CompletionResolution → Nat
  | .postedValue s _ => s
  | .postedError s   => s

/-- Worker resolution function for a single dequeued overlap request: whether
    `propose` succeeds or raises/escapes, the request's own completion is
    resolved with its own `reqSeq` (never aliasing any sibling handle). -/
def resolveOverlapRequest
    (req : OverlapChannelRequest) (faulted : Bool) (draftCount : Nat) :
    CompletionResolution :=
  if faulted then
    .postedError req.reqSeq
  else
    .postedValue req.reqSeq draftCount

/-- Universal Theorem: Resolving an overlap request ALWAYS resolves the exact
    owning `reqSeq` whether the worker succeeds or faults. -/
theorem resolveOverlapRequest_preserves_owner
    (req : OverlapChannelRequest) (faulted : Bool) (draftCount : Nat) :
    completionOwnerSeq (resolveOverlapRequest req faulted draftCount) = req.reqSeq := by
  unfold resolveOverlapRequest
  cases faulted <;> rfl

/-- Universal Theorem: Two distinct pipelined requests allocated at distinct
    monotonic counters can NEVER alias each other's completion resolution,
    regardless of pipeline depth or fault outcomes. -/
theorem pipelined_completions_never_alias
    (i j : Nat) (hNe : i ≠ j)
    (mkA mkB sdA sdB dcA dcB : Nat) (fA fB : Bool) :
    completionOwnerSeq
      (resolveOverlapRequest
        { reqSeq := monotonicSequenceId i, maxK := mkA, seed := sdA } fA dcA) ≠
    completionOwnerSeq
      (resolveOverlapRequest
        { reqSeq := monotonicSequenceId j, maxK := mkB, seed := sdB } fB dcB) := by
  rw [resolveOverlapRequest_preserves_owner, resolveOverlapRequest_preserves_owner]
  intro hEq
  exact hNe (monotonicSequenceId_injective i j hEq)

/-- Draining a closed FIFO channel resolves every enqueued request in exact FIFO
    order before terminating on EOF. -/
def drainOverlapChannel
    (oracle : OverlapChannelRequest → Bool × Nat)
    (queue : List OverlapChannelRequest) : List CompletionResolution :=
  queue.map (fun r => resolveOverlapRequest r (oracle r).1 (oracle r).2)

/-- Universal Theorem: Closing and draining an arbitrarily deep overlap channel
    produces exactly one completion per queued request (zero dropped handles)
    and preserves exact FIFO sequence order. -/
theorem drainOverlapChannel_complete_and_fifo
    (oracle : OverlapChannelRequest → Bool × Nat)
    (queue : List OverlapChannelRequest) :
    (drainOverlapChannel oracle queue).length = queue.length ∧
    (drainOverlapChannel oracle queue).map completionOwnerSeq =
      queue.map OverlapChannelRequest.reqSeq := by
  constructor
  · simp [drainOverlapChannel]
  · induction queue with
    | nil => rfl
    | cons r rest ih =>
        simp only [drainOverlapChannel, List.map_cons, resolveOverlapRequest_preserves_owner]
        exact congrArg (r.reqSeq :: ·) ih

/-! ## Unbounded Foundational-Stack Zero-Raw-Mutex Audit Closure -/

/-- Audit descriptor for a Scheme module in the foundational stack. -/
structure FoundationModuleAudit where
  moduleName     : String
  rawMutexCount  : Nat
  usesNativeSync : Bool
  deriving DecidableEq, Repr

/-- Total raw `mutex-lock!`/`mutex-unlock!` count across an arbitrary registry. -/
def totalRawMutexCount (mods : List FoundationModuleAudit) : Nat :=
  mods.foldl (fun acc m => acc + m.rawMutexCount) 0

private theorem totalRawMutexCount_acc
    (mods : List FoundationModuleAudit) (init : Nat) :
    mods.foldl (fun acc m => acc + m.rawMutexCount) init =
      init + totalRawMutexCount mods := by
  induction mods generalizing init with
  | nil =>
      simp [totalRawMutexCount]
  | cons m rest ih =>
      simp only [totalRawMutexCount, List.foldl]
      rw [ih (init + m.rawMutexCount), ih (0 + m.rawMutexCount)]
      omega

/-- Compositional additivity of raw-mutex audit counts across arbitrary registry
    concatenation. -/
theorem totalRawMutexCount_append (xs ys : List FoundationModuleAudit) :
    totalRawMutexCount (xs ++ ys) = totalRawMutexCount xs + totalRawMutexCount ys := by
  unfold totalRawMutexCount
  rw [List.foldl_append]
  exact totalRawMutexCount_acc ys (totalRawMutexCount xs)

/-- Zero-raw-mutex closure for a single registry whose modules all have `0` raw
    mutex calls. -/
theorem totalRawMutexCount_eq_zero_of_all_zero
    (mods : List FoundationModuleAudit)
    (hZero : ∀ m ∈ mods, m.rawMutexCount = 0) :
    totalRawMutexCount mods = 0 := by
  induction mods with
  | nil => rfl
  | cons m rest ih =>
      have hm : m.rawMutexCount = 0 := hZero m List.mem_cons_self
      have hRest : ∀ x ∈ rest, x.rawMutexCount = 0 :=
        fun x hx => hZero x (List.mem_cons_of_mem m hx)
      have hStep : totalRawMutexCount (m :: rest) =
          m.rawMutexCount + totalRawMutexCount rest := by
        simpa [totalRawMutexCount] using totalRawMutexCount_acc rest m.rawMutexCount
      rw [hStep, hm, ih hRest]

/-- Universal Theorem: When `engine/`, `profiles/`, `runtime/`, and `std/` all
    converge to zero raw mutex calls, the entire non-server foundational stack
    satisfies `totalRawMutexCount = 0` for arbitrary module inventories. -/
theorem foundational_stack_zero_raw_mutex_closure
    (engineMods profileMods runtimeMods stdMods : List FoundationModuleAudit)
    (hEng : ∀ m ∈ engineMods,  m.rawMutexCount = 0)
    (hPro : ∀ m ∈ profileMods, m.rawMutexCount = 0)
    (hRun : ∀ m ∈ runtimeMods, m.rawMutexCount = 0)
    (hStd : ∀ m ∈ stdMods,     m.rawMutexCount = 0) :
    totalRawMutexCount (engineMods ++ profileMods ++ runtimeMods ++ stdMods) = 0 := by
  rw [totalRawMutexCount_append, totalRawMutexCount_append, totalRawMutexCount_append]
  rw [totalRawMutexCount_eq_zero_of_all_zero engineMods hEng,
      totalRawMutexCount_eq_zero_of_all_zero profileMods hPro,
      totalRawMutexCount_eq_zero_of_all_zero runtimeMods hRun,
      totalRawMutexCount_eq_zero_of_all_zero stdMods hStd]

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  stdSyncChannelConvergenceEntry
  proves: [stdRecord_overlapSeq_update_preserves_cold,
           stdRecord_bundleSnapSize_update_preserves_cold,
           unbounded_hotStdSyncPatches_preserve_cold_slots,
           overlapAndNoncePatch_preserves_obligation,
           totalRawMutexCount_append,
           totalRawMutexCount_eq_zero_of_all_zero,
           foundational_stack_zero_raw_mutex_closure]

end Kontinuum.Std.SyncChannelConvergence
