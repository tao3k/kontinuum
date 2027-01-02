/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.WeightWiringAndAttentionCert
  Feature:   WeightWiringAndAttentionCertSafety

  Unbounded universal safety proofs and kernel-verified `BackwardSearch`
  reverse-thinking refutation for:
    1. Shared read-only weight mapping (`weight-map-shared-admissible?`);
    2. Generation-guarded off-lock `MADV_WILLNEED` PTE pre-wiring
       (`prefetch-slice-admissible?`): NEVER runs during active chat turns,
       NEVER breaches RAM floor + 512 MiB guard, NEVER runs after cancellation;
    3. Zero-UAF session close/swap teardown (`session-close-admissible?`):
       NEVER closes `kont_gpu_device_t` / unmaps `MAP_SHARED` while any
       background wiring thread is active or uncancelled;
    4. Quiescent strict `0-ULP` Certified Super32 attention upgrade
       (`certified-attention-upgrade-admissible?`) for BOTH dense and MoE
       sessions with global FP16 GQA layers;
    5. Bounded read-only in-silicon logit entropy sensor attachment
       (`entropy-sensor-attach-admissible?`, `<= 1024 B`).
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.WeightWiringAndAttentionCert

open LeanPoo.Verification

/-! ## 1. Unbounded Mathematical Models of SSOT Policy -/

def weightMapSharedAdmissible (fileBytes : Nat) (readOnly : Bool) : Bool :=
  readOnly && decide (fileBytes > 0)

def prefetchSliceAdmissible
    (myGen curGen activeTurns availRamMb floorRamMb fileMb sliceOffMb sliceMb : Nat) : Bool :=
  decide (myGen > 0) &&
  decide (myGen = curGen) &&
  decide (activeTurns = 0) &&
  decide (availRamMb > floorRamMb + 512) &&
  decide (fileMb > 0) &&
  decide (sliceMb > 0) &&
  decide (sliceOffMb < fileMb)

def sessionCloseAdmissible (curGen spawnedGen prefetchActive : Nat) : Bool :=
  decide (prefetchActive = 0) &&
  (decide (spawnedGen = 0) || decide (curGen > spawnedGen))

def certifiedAttentionUpgradeAdmissible
    (globalLayers : Nat)
    (certAttached : Bool)
    (activeTurns : Nat)
    (strictZeroUlp : Bool)
    (availRamMb estEnvMb floorRamMb : Nat) : Bool :=
  decide (globalLayers > 0) &&
  (!certAttached) &&
  decide (activeTurns = 0) &&
  strictZeroUlp &&
  decide (availRamMb >= estEnvMb + floorRamMb)

def entropySensorAttachAdmissible
    (hasLmHead sensorAttached : Bool) (observerBytes : Nat) : Bool :=
  hasLmHead && (!sensorAttached) && decide (observerBytes > 0) && decide (observerBytes <= 1024)

/-! ## 2. Unbounded Universal Safety Theorems -/

/-- Theorem WWAC-1: Writable or zero-byte weight files NEVER pass shared mapping admission. -/
theorem invalid_weight_file_never_maps_shared (fileBytes : Nat) :
    weightMapSharedAdmissible fileBytes false = false ∧
    weightMapSharedAdmissible 0 true = false := by
  simp [weightMapSharedAdmissible]

/-- Theorem WWAC-2: Active chat turns NEVER execute background PTE-wiring slices. -/
theorem active_turn_never_runs_prefetch_slice
    (myGen curGen activeTurns availRamMb floorRamMb fileMb sliceOffMb sliceMb : Nat)
    (hTurn : activeTurns > 0) :
    prefetchSliceAdmissible myGen curGen activeTurns availRamMb floorRamMb fileMb sliceOffMb sliceMb = false := by
  have hNe : activeTurns ≠ 0 := Nat.ne_of_gt hTurn
  simp [prefetchSliceAdmissible, hNe]

/-- Theorem WWAC-3: Stale generation after swap/close cancellation NEVER runs a PTE-wiring slice. -/
theorem stale_gen_never_runs_prefetch_slice
    (myGen curGen activeTurns availRamMb floorRamMb fileMb sliceOffMb sliceMb : Nat)
    (hStale : myGen ≠ curGen) :
    prefetchSliceAdmissible myGen curGen activeTurns availRamMb floorRamMb fileMb sliceOffMb sliceMb = false := by
  simp [prefetchSliceAdmissible, hStale]

/-- Theorem WWAC-4: RAM at or below `floorRamMb + 512` NEVER admits a PTE-wiring slice. -/
theorem low_ram_never_runs_prefetch_slice
    (myGen curGen activeTurns availRamMb floorRamMb fileMb sliceOffMb sliceMb : Nat)
    (hLow : availRamMb ≤ floorRamMb + 512) :
    prefetchSliceAdmissible myGen curGen activeTurns availRamMb floorRamMb fileMb sliceOffMb sliceMb = false := by
  have hNotGt : ¬ (availRamMb > floorRamMb + 512) := Nat.not_lt.mpr hLow
  simp [prefetchSliceAdmissible, hNotGt]

/-- Theorem WWAC-5 (Zero-UAF Teardown): Session teardown is IMPOSSIBLE while any background
wiring worker is active (`prefetchActive > 0`) or while an active generation was not cancelled. -/
theorem active_or_uncancelled_prefetch_blocks_session_close
    (curGen spawnedGen prefetchActive : Nat) :
    (prefetchActive > 0 → sessionCloseAdmissible curGen spawnedGen prefetchActive = false) ∧
    (spawnedGen > 0 → curGen ≤ spawnedGen → sessionCloseAdmissible curGen spawnedGen 0 = false) := by
  constructor
  · intro hAct
    have hNe : prefetchActive ≠ 0 := Nat.ne_of_gt hAct
    simp [sessionCloseAdmissible, hNe]
  · intro hSp hLe
    have hNe : spawnedGen ≠ 0 := Nat.ne_of_gt hSp
    have hNotGt : ¬ (curGen > spawnedGen) := Nat.not_lt.mpr hLe
    simp [sessionCloseAdmissible, hNe, hNotGt]

/-- Theorem WWAC-6: Non-zero-ULP certificates or active turns NEVER attach certified Super32 attention. -/
theorem cert_attention_requires_strict_zero_ulp_and_quiescence
    (globalLayers activeTurns availRamMb estEnvMb floorRamMb : Nat)
    (certAttached : Bool) :
    certifiedAttentionUpgradeAdmissible globalLayers certAttached activeTurns false availRamMb estEnvMb floorRamMb = false ∧
    (activeTurns > 0 →
      certifiedAttentionUpgradeAdmissible globalLayers certAttached activeTurns true availRamMb estEnvMb floorRamMb = false) := by
  constructor
  · simp [certifiedAttentionUpgradeAdmissible]
  · intro hAct
    have hNe : activeTurns ≠ 0 := Nat.ne_of_gt hAct
    simp [certifiedAttentionUpgradeAdmissible, hNe]

/-- Theorem WWAC-7: Quiescent dense or MoE sessions with global FP16 GQA layers and RAM headroom
ALWAYS admit strict `0-ULP` certified attention upgrade. -/
theorem quiescent_global_gqa_admits_zero_ulp_cert
    (globalLayers availRamMb estEnvMb floorRamMb : Nat)
    (hG : globalLayers > 0)
    (hRam : availRamMb ≥ estEnvMb + floorRamMb) :
    certifiedAttentionUpgradeAdmissible globalLayers false 0 true availRamMb estEnvMb floorRamMb = true := by
  simp [certifiedAttentionUpgradeAdmissible, hG, hRam]

/-- Theorem WWAC-8: In-silicon logit entropy sensor strictly enforces `<= 1024 B` footprint. -/
theorem entropy_sensor_strictly_bounded
    (hasLmHead sensorAttached : Bool) (observerBytes : Nat)
    (hOver : observerBytes > 1024) :
    entropySensorAttachAdmissible hasLmHead sensorAttached observerBytes = false := by
  have hNotLe : ¬ (observerBytes ≤ 1024) := Nat.not_le.mpr hOver
  simp [entropySensorAttachAdmissible, hNotLe]

/-! ## 3. Kernel-Verified `BackwardSearch` Reverse-Thinking Refutation -/

inductive WiringState where
  | idle
  | convergedSharedWiredCert
  | badUafCloseDuringPrefetch
  | badActiveTurnPrefetchContention
  | badNonZeroUlpCertDowngrade
  | badMapPrivateFaultStorm
  deriving DecidableEq, Repr

inductive WiringAction where
  | legacyCloseWithoutDrain
  | legacyPrefetchDuringTurn
  | legacyAttachApproxCert
  | legacyMapPrivateWeightFile
  | safeSharedMapAndSensor
  | safeGuardedPrefetchSlice
  | safeCancelDrainAndClose
  | safeQuiescentZeroUlpCert
  deriving DecidableEq, Repr

def legacyStepRel : WiringState → WiringAction → WiringState → Prop
  | .idle, .legacyCloseWithoutDrain,    .badUafCloseDuringPrefetch => True
  | .idle, .legacyPrefetchDuringTurn,   .badActiveTurnPrefetchContention => True
  | .idle, .legacyAttachApproxCert,     .badNonZeroUlpCertDowngrade => True
  | .idle, .legacyMapPrivateWeightFile, .badMapPrivateFaultStorm => True
  | _, _, _ => False

def legacyPredecessors : WiringState → List (WiringAction × WiringState)
  | .badUafCloseDuringPrefetch       => [(.legacyCloseWithoutDrain, .idle)]
  | .badActiveTurnPrefetchContention => [(.legacyPrefetchDuringTurn, .idle)]
  | .badNonZeroUlpCertDowngrade      => [(.legacyAttachApproxCert, .idle)]
  | .badMapPrivateFaultStorm         => [(.legacyMapPrivateWeightFile, .idle)]
  | _ => []

def legacyBackwardSys : BackwardSystem WiringState WiringAction where
  isInit := fun s => decide (s = .idle)
  stepRel := legacyStepRel
  predecessors := legacyPredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [legacyPredecessors] at hMem
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial
    · rcases hMem with ⟨rfl, rfl⟩; trivial

def safeStepRel : WiringState → WiringAction → WiringState → Prop
  | .idle, .safeSharedMapAndSensor,   .convergedSharedWiredCert => True
  | .idle, .safeGuardedPrefetchSlice, .convergedSharedWiredCert => True
  | .idle, .safeCancelDrainAndClose,  .convergedSharedWiredCert => True
  | .idle, .safeQuiescentZeroUlpCert, .convergedSharedWiredCert => True
  | _, _, _ => False

def safePredecessors : WiringState → List (WiringAction × WiringState)
  | .convergedSharedWiredCert =>
      [(.safeSharedMapAndSensor, .idle),
       (.safeGuardedPrefetchSlice, .idle),
       (.safeCancelDrainAndClose, .idle),
       (.safeQuiescentZeroUlpCert, .idle)]
  | _ => []

def safeBackwardSys : BackwardSystem WiringState WiringAction where
  isInit := fun s => decide (s = .idle)
  stepRel := safeStepRel
  predecessors := safePredecessors
  pred_sound := by
    intro s a prev hMem
    cases s <;> simp [safePredecessors] at hMem
    rcases hMem with ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩ <;> trivial

/-- Theorem WWAC-9 (Reverse-Thinking Refutation): Kernel `backwardSearch`
constructively synthesizes counterexample `AttackTrace`s reaching BOTH
`badUafCloseDuringPrefetch` and `badMapPrivateFaultStorm` in the legacy system. -/
theorem legacy_wiring_refuted_by_backward_search :
    (∃ tr, backwardSearch legacyBackwardSys [.badUafCloseDuringPrefetch] 4 16 = .refuted tr) ∧
    (∃ tr, backwardSearch legacyBackwardSys [.badMapPrivateFaultStorm] 4 16 = .refuted tr) := by
  exact ⟨⟨{ initial := .idle, steps := [(.legacyCloseWithoutDrain, .badUafCloseDuringPrefetch)] }, rfl⟩,
         ⟨{ initial := .idle, steps := [(.legacyMapPrivateWeightFile, .badMapPrivateFaultStorm)] }, rfl⟩⟩

/-- Theorem WWAC-10 (Safe Exhaustion): Kernel `backwardSearch` exhausts ALL 4 bad
states under the enforced SSOT safe system with ZERO reachable attacks. -/
theorem safe_wiring_exhausts_all_bad_states :
    backwardSearch safeBackwardSys
      [.badUafCloseDuringPrefetch, .badActiveTurnPrefetchContention,
       .badNonZeroUlpCertDowngrade, .badMapPrivateFaultStorm] 4 16 =
    .exhausted 4 := rfl

/-! ## 4. Machine-Audited Refutation Receipt Binding -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract weightWiringAndAttentionCertContract
  entry:  weightWiringAndAttentionCertEntry
  proves: [invalid_weight_file_never_maps_shared,
           active_turn_never_runs_prefetch_slice,
           stale_gen_never_runs_prefetch_slice,
           low_ram_never_runs_prefetch_slice,
           active_or_uncancelled_prefetch_blocks_session_close,
           cert_attention_requires_strict_zero_ulp_and_quiescence,
           quiescent_global_gqa_admits_zero_ulp_cert,
           entropy_sensor_strictly_bounded,
           legacy_wiring_refuted_by_backward_search,
           safe_wiring_exhausts_all_bad_states]

end Kontinuum.WeightWiringAndAttentionCert
