/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Server.HttpPlane
  Feature:   ServeBootConfigPlan

  Unbounded universal mechanization of Kontinuum's unified POO production
  server boot configuration planner (`server/http-plane/serve-boot-config.ss`),
  coupled boot-time preflight (`doctor`), read-only dry-run boot planning,
  and deduplicated OpenAI `/v1/models` live catalog union.

  Built directly on `tao3k/lean-poo` (`LeanPoo.Prototype.SlotSpec`,
  `LeanPoo.Prototype.C3`, `LeanPoo.Prototype.RecordDescription`,
  `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Invalidation`, and
  `LeanPoo.Functional.ComponentPublication`).
  Strictly unbounded universal proofs — bounded multi-actor concurrent boot,
  HTTP reader, and hot-reload interleavings live separately in
  `dev/proofs/quint/serve_boot_config_plan_spec.qnt`.

  Zero `sorry`, zero custom axioms.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.Server.HttpPlane.ServeBootConfigPlan

open LeanPoo.Prototype
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## 1. Four-Layer Boot Precedence (`SlotSpec` + `C3`) -/

/-- Canonical four-layer server boot inheritance graph:
    `cli-env < config-dir < workload-preset < base-defaults`. -/
def bootLayerHierarchy : List (String × List String) :=
  [ ("base-defaults",   [])
  , ("workload-preset", ["base-defaults"])
  , ("config-dir",      ["workload-preset"])
  , ("cli-env",         ["config-dir"]) ]

#guard (LeanPoo.Prototype.C3.linearize bootLayerHierarchy "cli-env").toOption ==
  some ["cli-env", "config-dir", "workload-preset", "base-defaults"]

inductive BootLayerOrigin where
  | cliEnv
  | configDir
  | workloadPreset
  | baseDefaults
  deriving DecidableEq, Repr

/-- Lift an optional boot-layer slot override into an open `LeanPoo.Prototype.Method`. -/
def optBootMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

/-- Compose the four server boot layers with precedence
    `cliEnv > configDir > workloadPreset > baseDefaults`. -/
def composeBootLayerMethod
    (cliOpt dirOpt presetOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optBootMethod cliOpt)
    (Method.compose (optBootMethod dirOpt)
      (Method.compose (optBootMethod presetOpt) baseSpec.toMethod))

/-- Exact winning provenance layer for any boot parameter slot. -/
def resolveBootOrigin
    (cliOpt dirOpt presetOpt : Option (SlotSpec Self α)) : BootLayerOrigin :=
  match cliOpt with
  | some _ => .cliEnv
  | none =>
    match dirOpt with
    | some _ => .configDir
    | none =>
      match presetOpt with
      | some _ => .workloadPreset
      | none   => .baseDefaults

/-- Universal Theorem: An explicit CLI/env constant strictly wins over config-dir,
    workload preset, and base defaults with `.cliEnv` provenance. -/
theorem bootPrecedence_cli_constant_wins
    (v : α)
    (dirOpt presetOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeBootLayerMethod (some (.constant v)) dirOpt presetOpt baseSpec self fallback = v ∧
    resolveBootOrigin (some (.constant v)) dirOpt presetOpt = .cliEnv := by
  exact ⟨rfl, rfl⟩

/-- Universal Theorem: When CLI/env omits a slot, a `<config-dir>` constant wins
    over workload preset and base defaults with `.configDir` provenance. -/
theorem bootPrecedence_dir_over_preset
    (v : α)
    (presetOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeBootLayerMethod (Self := Self) (α := α) none (some (.constant v)) presetOpt baseSpec self fallback = v ∧
    resolveBootOrigin (Self := Self) (α := α) none (some (.constant v)) presetOpt = .configDir := by
  exact ⟨rfl, rfl⟩

/-- Universal Theorem: When CLI/env and `<config-dir>` omit a slot, a `WorkloadPreset.`
    `$computed(self, super)` modifier receives the base default as `super` and
    attributes `.workloadPreset` provenance. -/
theorem bootPrecedence_preset_computed_over_base
    (modifier : Self → Next α → α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeBootLayerMethod (Self := Self) (α := α) none none (some (.computed modifier)) baseSpec self fallback =
      modifier self (fun _ => baseSpec.toMethod self fallback) ∧
    resolveBootOrigin (Self := Self) (α := α) none none (some (.computed modifier)) = .workloadPreset := by
  exact ⟨rfl, rfl⟩

/-- Universal Theorem: When all three upper layers omit a slot, `Method.compose_identity_left`
    reduces the boot composition identically to `baseSpec.toMethod` with `.baseDefaults`. -/
theorem bootPrecedence_base_identity_fallback
    (baseSpec : SlotSpec Self α) :
    composeBootLayerMethod (Self := Self) (α := α) none none none baseSpec = baseSpec.toMethod ∧
    resolveBootOrigin (Self := Self) (α := α) none none none = .baseDefaults := by
  constructor
  · simp [composeBootLayerMethod, optBootMethod, Method.compose_identity_left]
  · rfl

/-! ## 2. Unbounded Boot State, Cold-Slot Frame & RecordDescription -/

inductive BootSlot where
  | port
  | maxSeqLen
  | maxBatch
  | tokensPerBlock
  | prefillChunk
  | modelDir
  | presetId
  | activeModelId
  | coldBackend
  deriving DecidableEq, Repr

def BootSlot.isCold : BootSlot → Bool
  | .coldBackend => true
  | _            => false

@[reducible] def BootSlotVal : BootSlot → Type
  | .port           => Nat
  | .maxSeqLen      => Nat
  | .maxBatch       => Nat
  | .tokensPerBlock => Nat
  | .prefillChunk   => Nat
  | .modelDir       => String
  | .presetId       => String
  | .activeModelId  => String
  | .coldBackend    => String

abbrev BootState := LeanPoo.Proof.State BootSlot BootSlotVal
abbrev BootPatch := LeanPoo.Proof.Patch BootSlot BootSlotVal

def BootPatch.noop : BootPatch where
  apply := id
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldBootPatches (ps : List BootPatch) : BootPatch :=
  ps.foldl Patch.then BootPatch.noop

def HotBootPatch (p : BootPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldl_hotBootPatch
    (acc : BootPatch) (ps : List BootPatch)
    (hAcc : HotBootPatch acc)
    (hAll : ∀ p ∈ ps, HotBootPatch p) :
    HotBootPatch (ps.foldl Patch.then acc) := by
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

/-- Universal Unbounded Cold-Slot Preservation (`LeanPoo.Proof.Patch.frame`):
    Applying ANY arbitrary-length list of hot boot overrides preserves every
    cold slot (`coldBackend`) bit-for-bit. -/
theorem unbounded_hotBootOverrides_preserve_cold_slots
    (ps : List BootPatch)
    (hHot : ∀ p ∈ ps, HotBootPatch p)
    (st : BootState)
    (slot : BootSlot)
    (hCold : slot.isCold = true) :
    (foldBootPatches ps).apply st slot = st slot := by
  have hAllHot : HotBootPatch (foldBootPatches ps) :=
    foldl_hotBootPatch BootPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldBootPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def boundedNatDesc (name : String) (lo hi : Nat) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (lo ≤ n ∧ n ≤ hi)
    display := toString }

def nonEmptyStrDesc (name : String) : Descriptor String :=
  { name := name
    accepts := fun s => decide (s.length > 0)
    display := id }

/-- Single-source `LeanPoo.Prototype.RecordDescription` for the production server
    boot plan record. -/
def serveBootDescription : RecordDescription BootSlot BootSlotVal :=
  { name := "KontinuumServeBootPlan"
    keys :=
      [ .port, .maxSeqLen, .maxBatch, .tokensPerBlock, .prefillChunk
      , .modelDir, .presetId, .activeModelId, .coldBackend ]
    label := fun
      | .port           => "port"
      | .maxSeqLen      => "max-seq-len"
      | .maxBatch       => "max-batch"
      | .tokensPerBlock => "tokens-per-block"
      | .prefillChunk   => "prefill-chunk"
      | .modelDir       => "model-dir"
      | .presetId       => "preset-id"
      | .activeModelId  => "active-model-id"
      | .coldBackend    => "cold-backend"
    field := fun
      | .port           => boundedNatDesc "port[1..65535]" 1 65535
      | .maxSeqLen      => boundedNatDesc "seq-len[64..262144]" 64 262144
      | .maxBatch       => boundedNatDesc "batch[1..256]" 1 256
      | .tokensPerBlock => boundedNatDesc "tpb[16..128]" 16 128
      | .prefillChunk   => boundedNatDesc "prefill[16..4096]" 16 4096
      | .modelDir       => nonEmptyStrDesc "model-dir"
      | .presetId       => Descriptor.top (α := String) "preset-id" id
      | .activeModelId  => nonEmptyStrDesc "active-model-id"
      | .coldBackend    => nonEmptyStrDesc "cold-backend" }

/-- Universal Theorem (`RecordDescription.set_preserves_accepts` & `set_lookup_other`):
    Updating `.port` to ANY valid TCP port in `[1, 65535]` preserves overall boot
    record validity and leaves EVERY other slot untouched. -/
theorem bootDesc_port_update_preserves_validity_and_other_slots
    (rec : Record BootSlot BootSlotVal)
    (p : Nat)
    (hAcc : serveBootDescription.accepts rec = true)
    (hLo : 1 ≤ p) (hHi : p ≤ 65535)
    (other : BootSlot) (hNe : other ≠ .port) :
    (serveBootDescription.set rec .port p).map
        serveBootDescription.accepts = .ok true ∧
    (serveBootDescription.set rec .port p).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : serveBootDescription.keys.any
      (fun candidate => decide (candidate = BootSlot.port)) = true := by
    decide
  have hField : (serveBootDescription.field .port).accepts p = true := by
    simp [serveBootDescription, boundedNatDesc, hLo, hHi]
  exact ⟨
    RecordDescription.set_preserves_accepts
      serveBootDescription rec .port p hAcc hDecl hField,
    RecordDescription.set_lookup_other
      serveBootDescription rec .port other p hNe hDecl hField
  ⟩

/-! ## 3. Selective Boot Obligation Recertification (`LeanPoo.Proof.Invalidation`) -/

/-- `LeanPoo.Proof.Obligation` enforcing bounded batch concurrency (`maxBatch > 0`)
    and prefill chunk alignment (`prefillChunk ≤ maxSeqLen`). -/
def oblServeBatchAndChunkEnvelope : Obligation BootSlot BootSlotVal where
  dependencies := [.maxBatch, .prefillChunk, .maxSeqLen]
  holds := fun st => st .maxBatch > 0 ∧ st .prefillChunk ≤ st .maxSeqLen
  stable := by
    intro before after hAgree hHolds
    have hB := hAgree .maxBatch (by simp)
    have hC := hAgree .prefillChunk (by simp)
    have hS := hAgree .maxSeqLen (by simp)
    rw [← hB, ← hC, ← hS]
    exact hHolds

/-- Concrete boot patch updating only `.port` (disjoint from batch/chunk envelope). -/
def portOnlyBootPatch (newPort : Nat) : BootPatch where
  apply := fun st k => match k with
    | .port => newPort
    | other => st other
  touched := [.port]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

/-- Universal Theorem (`LeanPoo.Proof.Invalidation.closePending`):
    Patching `.port` NEVER invalidates `oblServeBatchAndChunkEnvelope`, so
    selective recertification keeps its certificate intact with zero re-checks. -/
theorem portOnlyBootPatch_preserves_batch_obligation_certificate
    (st : BootState) (newPort : Nat)
    (hHold : oblServeBatchAndChunkEnvelope.holds st) :
    oblServeBatchAndChunkEnvelope.holds ((portOnlyBootPatch newPort).apply st) := by
  apply oblServeBatchAndChunkEnvelope.stable st ((portOnlyBootPatch newPort).apply st)
  · intro k hk
    simp [oblServeBatchAndChunkEnvelope] at hk
    rcases hk with rfl | rfl | rfl <;> rfl
  · exact hHold

/-! ## 4. Universal Fail-Closed Boot Preflight & Dry-Run Isolation (`ComponentPublication`) -/

structure BootObligationCheck where
  name : String
  check : BootState → Bool

/-- Evaluate an arbitrary finite list of coupled cross-domain `doctor` checks. -/
def allBootDoctorChecksHold (obs : List BootObligationCheck) (st : BootState) : Bool :=
  obs.all (fun o => o.check st)

/-- Fail-closed boot publication via `LeanPoo.Functional.ComponentPublication.installChecked`. -/
def admitBootWithDoctor
    [DecidableEq Snapshot] [DecidableEq Digest]
    (obs : List BootObligationCheck)
    (expectedHead currentHead candidateHead : Snapshot)
    (expectedDigest liveDigest : Digest)
    (candState : BootState) : Result Snapshot :=
  installChecked expectedHead currentHead candidateHead expectedDigest liveDigest
    (allBootDoctorChecksHold obs candState)

/-- Read-only dry-run boot planner: evaluates the exact coupled `doctor` checks
    without mutating the live snapshot. -/
def dryRunBootEvaluate
    (obs : List BootObligationCheck)
    (liveHead : Snapshot)
    (candState : BootState) : Bool × Snapshot :=
  (allBootDoctorChecksHold obs candState, liveHead)

/-- Universal Theorem: If ANY coupled obligation in an arbitrary-length `doctor`
    list fails on `candState`, `admitBootWithDoctor` refuses admission (`accepted = false`,
    `head = currentHead`) — hardware arena allocation is universally unreachable. -/
theorem bootDoctor_rejects_any_failed_obligation
    [DecidableEq Snapshot] [DecidableEq Digest]
    (obs : List BootObligationCheck)
    (expectedHead currentHead candidateHead : Snapshot)
    (expectedDigest liveDigest : Digest)
    (candState : BootState)
    (o : BootObligationCheck)
    (hMem : o ∈ obs)
    (hFail : o.check candState = false) :
    admitBootWithDoctor obs expectedHead currentHead candidateHead expectedDigest liveDigest candState =
      ⟨currentHead, false⟩ := by
  have hFalse : allBootDoctorChecksHold obs candState = false := by
    unfold allBootDoctorChecksHold
    cases h : obs.all (fun x => x.check candState) with
    | false => rfl
    | true =>
        have hT := List.all_eq_true.mp h o hMem
        rw [hFail] at hT
        cases hT
  simp [admitBootWithDoctor, hFalse, installChecked,
        LeanPoo.Functional.ComponentPublication.refused]

/-- Universal Theorem: An accepted boot admission certifies head equality,
    content-addressed digest equality, AND every coupled `doctor` check. -/
theorem bootDoctor_accepted_certifies_all_checks
    [DecidableEq Snapshot] [DecidableEq Digest]
    (obs : List BootObligationCheck)
    (expectedHead currentHead candidateHead : Snapshot)
    (expectedDigest liveDigest : Digest)
    (candState : BootState)
    (hAcc : (admitBootWithDoctor obs expectedHead currentHead candidateHead
              expectedDigest liveDigest candState).accepted = true) :
    (admitBootWithDoctor obs expectedHead currentHead candidateHead
      expectedDigest liveDigest candState).head = candidateHead ∧
    expectedDigest = liveDigest ∧
    (∀ o ∈ obs, o.check candState = true) := by
  obtain ⟨hHead, _hEq, hCert, hDig⟩ :=
    LeanPoo.Functional.ComponentPublication.checked_accepted
      expectedHead currentHead candidateHead expectedDigest liveDigest
      (allBootDoctorChecksHold obs candState) hAcc
  refine ⟨hHead, hDig, ?_⟩
  exact List.all_eq_true.mp hCert

/-- Universal Theorem: Dry-run boot evaluation never mutates the live head. -/
theorem dryRunBootEvaluate_preserves_live_head
    (obs : List BootObligationCheck)
    (liveHead : Snapshot)
    (candState : BootState) :
    (dryRunBootEvaluate obs liveHead candState).2 = liveHead := rfl

/-! ## 5. Universal `/v1/models` Live Catalog Union Uniqueness -/

/-- Deduplicate an arbitrary-length list of model IDs while preserving first-seen order. -/
def dedupModelIds : List String → List String
  | []      => []
  | x :: xs => x :: (dedupModelIds xs).filter (fun y => y != x)

/-- Canonical `/v1/models` ID list: active loaded model first, followed by every
    distinct active `Runtime.config` `ModelProfile.` ID. -/
def modelsCatalogUnion (loadedModel : String) (catalogIds : List String) : List String :=
  dedupModelIds (loadedModel :: catalogIds)

private theorem mem_dedupModelIds_iff (xs : List String) (m : String) :
    m ∈ dedupModelIds xs ↔ m ∈ xs := by
  induction xs with
  | nil => simp [dedupModelIds]
  | cons x tl ih =>
    simp only [dedupModelIds, List.mem_cons, List.mem_filter, bne_iff_ne, ne_eq, ih]
    constructor
    · intro h
      rcases h with rfl | ⟨hIn, _⟩
      · exact Or.inl rfl
      · exact Or.inr hIn
    · intro h
      by_cases hEq : m = x
      · exact Or.inl hEq
      · rcases h with hMx | hIn
        · exact absurd hMx hEq
        · exact Or.inr ⟨hIn, hEq⟩

private theorem nodup_filter_strings (p : String → Bool) (xs : List String)
    (hNd : xs.Nodup) : (xs.filter p).Nodup := by
  induction xs with
  | nil => simp
  | cons x tl ih =>
    rw [List.nodup_cons] at hNd
    simp only [List.filter_cons]
    cases hp : p x with
    | false => exact ih hNd.2
    | true =>
      simp only [↓reduceIte, List.nodup_cons]
      refine ⟨?_, ih hNd.2⟩
      intro hMem
      exact hNd.1 (List.mem_filter.mp hMem).1

private theorem dedupModelIds_nodup (xs : List String) :
    (dedupModelIds xs).Nodup := by
  induction xs with
  | nil => simp [dedupModelIds]
  | cons x tl ih =>
    simp only [dedupModelIds, List.nodup_cons]
    refine ⟨?_, nodup_filter_strings (fun y => y != x) (dedupModelIds tl) ih⟩
    intro hMem
    have hFilt := List.mem_filter.mp hMem
    have hNe : x ≠ x := by simpa [bne_iff_ne] using hFilt.2
    exact hNe rfl

/-- Universal Theorem: For ANY loaded model ID `m` and ANY arbitrary-length
    `Runtime.config` catalog list `xs`, `modelsCatalogUnion m xs`:
    (a) always contains the loaded model `m`,
    (b) contains every catalog model ID in `xs`, and
    (c) never emits duplicate model entries (`List.Nodup`). -/
theorem modelsCatalogUnion_complete_and_unique
    (loadedModel : String) (catalogIds : List String) :
    loadedModel ∈ modelsCatalogUnion loadedModel catalogIds ∧
    (∀ c ∈ catalogIds, c ∈ modelsCatalogUnion loadedModel catalogIds) ∧
    (modelsCatalogUnion loadedModel catalogIds).Nodup := by
  refine ⟨?_, ?_, ?_⟩
  · exact (mem_dedupModelIds_iff (loadedModel :: catalogIds) loadedModel).mpr
      (List.mem_cons_self ..)
  · intro c hc
    exact (mem_dedupModelIds_iff (loadedModel :: catalogIds) c).mpr
      (List.mem_cons_of_mem loadedModel hc)
  · exact dedupModelIds_nodup (loadedModel :: catalogIds)

end Kontinuum.Server.HttpPlane.ServeBootConfigPlan
