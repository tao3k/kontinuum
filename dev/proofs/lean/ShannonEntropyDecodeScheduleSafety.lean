/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal safety proofs for Shannon Predictive Entropy-Governed Decode &
Speculative Scheduling Closure across:
  - `runtime/decode/engine.ss` (`decode-backend` + live `EntropyTreeGovernor.`)
  - `server/speculative-plane/mode-selector.ss` (Maxwell's Demon admission + `+mode-ridge-cap+` excision)
  - `runtime/decode/speculative-draft-engine.ss` (fail-closed rejection of purged `'external`/`'topk-tree` kinds)
  - `dev/check-engineering-checklist.py` (`ENTROPY_DECODE_LEGACY_SHACKLES=0`)
-/

namespace Kontinuum.ShannonEntropyDecodeScheduleSafety

inductive DecodeScheduleSurface where
  | decodeBackendSlot
  | entropyGovernorLoop
  | modeSelectorMaxwell
  | specDraftProviderRegistry
  deriving DecidableEq, Repr

def surfaceIndex : DecodeScheduleSurface → Nat
  | .decodeBackendSlot         => 0
  | .entropyGovernorLoop       => 1
  | .modeSelectorMaxwell       => 2
  | .specDraftProviderRegistry => 3

def allSurfaces : List DecodeScheduleSurface :=
  [ .decodeBackendSlot
  , .entropyGovernorLoop
  , .modeSelectorMaxwell
  , .specDraftProviderRegistry
  ]

theorem surface_cardinality : allSurfaces.length = 4 := rfl

theorem surface_index_injective : ∀ a b : DecodeScheduleSurface,
    surfaceIndex a = surfaceIndex b → a = b := by
  intro a b h
  cases a <;> cases b <;> first | rfl | cases h

/-- Draft provider kinds under the Shannon Predictive Entropy Law.
    Co-resident external draft models (`purgedExternal`) and full-depth serial
    self-spec top-K trees (`purgedTopkTree`) are permanently inadmissible. -/
inductive DraftProviderKind where
  | symbolicDfa
  | lineage
  | mtp
  | endogenous
  | eagle3
  | dflash
  | purgedExternal
  | purgedTopkTree
  deriving DecidableEq, Repr

def admissibleProviderKind : DraftProviderKind → Bool
  | .symbolicDfa    => true
  | .lineage        => true
  | .mtp            => true
  | .endogenous     => true
  | .eagle3         => true
  | .dflash         => true
  | .purgedExternal => false
  | .purgedTopkTree => false

theorem purged_external_rejected :
    admissibleProviderKind .purgedExternal = false := rfl

theorem purged_topk_tree_rejected :
    admissibleProviderKind .purgedTopkTree = false := rfl

theorem endogenous_provider_admitted :
    admissibleProviderKind .endogenous = true := rfl

structure ProviderRegistryState where
  gen : Nat
  activeKind : Option DraftProviderKind
  purgedRegistrations : Nat
  deriving Repr

def registerProvider (st : ProviderRegistryState) (k : DraftProviderKind) :
    ProviderRegistryState :=
  if admissibleProviderKind k then
    { gen := st.gen + 1, activeKind := some k, purgedRegistrations := st.purgedRegistrations }
  else
    st

def registrySafe (st : ProviderRegistryState) : Prop :=
  st.purgedRegistrations = 0 ∧
  (∀ k, st.activeKind = some k → admissibleProviderKind k = true)

theorem register_provider_preserves_safety (st : ProviderRegistryState) (k : DraftProviderKind)
    (hs : registrySafe st) :
    registrySafe (registerProvider st k) := by
  unfold registerProvider registrySafe at *
  cases hk : admissibleProviderKind k
  · simp [hs.1]; exact hs.2
  · simp [hk, hs.1]

/-- Live `decode-backend` slot layout (`8` active slots, `0` reduced-K self-draft slots). -/
structure DecodeBackendLayout where
  activeSlots : Nat
  selfDraftSlots : Nat
  deriving Repr

def canonicalDecodeBackendLayout : DecodeBackendLayout :=
  { activeSlots := 8, selfDraftSlots := 0 }

theorem decode_backend_zero_self_draft_tombstone :
    canonicalDecodeBackendLayout.activeSlots = 8 ∧
    canonicalDecodeBackendLayout.selfDraftSlots = 0 := ⟨rfl, rfl⟩

/-- Live `EntropyTreeGovernor.` BPAT wave accounting inside `decode-engine-run!`. -/
structure EngineGovernorState where
  engineWaves : Nat
  govWavesObserved : Nat
  govAcceptedToks : Nat
  govWaveBytesMilli : Nat
  deriving Repr

def initEngineGovernor : EngineGovernorState :=
  { engineWaves := 0, govWavesObserved := 0, govAcceptedToks := 0, govWaveBytesMilli := 0 }

def observeEngineWave (st : EngineGovernorState) (nAcc : Nat) (waveBytesMilli : Nat) :
    EngineGovernorState :=
  { engineWaves := st.engineWaves + 1
  , govWavesObserved := st.govWavesObserved + 1
  , govAcceptedToks := st.govAcceptedToks + max 1 nAcc
  , govWaveBytesMilli := st.govWaveBytesMilli + max 1 waveBytesMilli
  }

def engineGovernorInvariant (st : EngineGovernorState) : Prop :=
  st.govWavesObserved = st.engineWaves ∧
  st.govAcceptedToks ≥ st.engineWaves ∧
  (st.engineWaves > 0 → st.govWaveBytesMilli > 0)

theorem init_engine_governor_safe : engineGovernorInvariant initEngineGovernor := by
  unfold engineGovernorInvariant initEngineGovernor
  dsimp
  omega

theorem observe_engine_wave_preserves_invariant (st : EngineGovernorState)
    (nAcc waveBytesMilli : Nat) (h : engineGovernorInvariant st) :
    engineGovernorInvariant (observeEngineWave st nAcc waveBytesMilli) := by
  unfold engineGovernorInvariant observeEngineWave at *
  dsimp
  rcases h with ⟨hw, ha, hb⟩
  refine ⟨?_, ?_, ?_⟩
  · omega
  · omega
  · intro _; omega

/-- Integer-scaled (`1000 = 1.0`) Maxwell's Demon observer cost admissibility guard.
    Admits speculative verification iff:
      1. `expectedLMilli > 1000` (`E[L] > 1.0`),
      2. `obsRatioMilli * expectedLMilli ≤ maxObsFracMilli * (expectedLMilli - 1000)`, and
      3. `expectedLMilli > verifyTauMilli + obsRatioMilli` (strict net speedup `> 1.0`). -/
def maxwellObserverAdmissible (obsRatioMilli expectedLMilli verifyTauMilli maxObsFracMilli : Nat) :
    Bool :=
  decide (expectedLMilli > 1000 ∧
          obsRatioMilli * expectedLMilli ≤ maxObsFracMilli * (expectedLMilli - 1000) ∧
          expectedLMilli > verifyTauMilli + obsRatioMilli)

def selectMaxwellGovernedWidth (proposedW obsRatioMilli expectedLMilli verifyTauMilli maxObsFracMilli : Nat) :
    Nat :=
  if proposedW = 0 then 0
  else if obsRatioMilli = 0 then proposedW
  else if maxwellObserverAdmissible obsRatioMilli expectedLMilli verifyTauMilli maxObsFracMilli then proposedW
  else 0

theorem maxwell_violation_forces_zero_spec_width
    (proposedW obsRatioMilli expectedLMilli verifyTauMilli maxObsFracMilli : Nat)
    (hobs : obsRatioMilli > 0)
    (hbad : maxwellObserverAdmissible obsRatioMilli expectedLMilli verifyTauMilli maxObsFracMilli = false) :
    selectMaxwellGovernedWidth proposedW obsRatioMilli expectedLMilli verifyTauMilli maxObsFracMilli = 0 := by
  unfold selectMaxwellGovernedWidth
  split
  · rfl
  · have hne : obsRatioMilli ≠ 0 := by omega
    simp [hne, hbad]

theorem maxwell_admissible_implies_strict_speedup
    (obsRatioMilli expectedLMilli verifyTauMilli maxObsFracMilli : Nat)
    (hadm : maxwellObserverAdmissible obsRatioMilli expectedLMilli verifyTauMilli maxObsFracMilli = true) :
    expectedLMilli > verifyTauMilli + obsRatioMilli ∧ expectedLMilli > 1000 := by
  unfold maxwellObserverAdmissible at hadm
  have h := of_decide_eq_true hadm
  exact ⟨h.2.2, h.1⟩

/-- Cold-probe admission gate (`entropy-governor-admit-cold-probe?`):
    a cold short-match probe (`matchLen ≤ 2`, not hot, not constrained) is rejected
    whenever calibrated `expectedLMilli * 1000 ≤ tauMilli * (1000 + marginEpsMilli)`. -/
def coldProbeAdmissible (hotStreak strongCons : Bool) (matchLen candWidth expectedLMilli tauMilli marginEpsMilli : Nat) :
    Bool :=
  if candWidth ≤ 1 ∨ hotStreak ∨ strongCons ∨ matchLen ≥ 3 then true
  else decide (expectedLMilli * 1000 > tauMilli * (1000 + marginEpsMilli))

theorem negative_roi_cold_probe_rejected
    (matchLen candWidth expectedLMilli tauMilli marginEpsMilli : Nat)
    (hw : candWidth ≥ 2)
    (hm : matchLen ≤ 2)
    (hroi : expectedLMilli * 1000 ≤ tauMilli * (1000 + marginEpsMilli)) :
    coldProbeAdmissible false false matchLen candWidth expectedLMilli tauMilli marginEpsMilli = false := by
  unfold coldProbeAdmissible
  have h1 : ¬ (candWidth ≤ 1) := by omega
  have h2 : ¬ (matchLen ≥ 3) := by omega
  simp [h1, h2]
  omega

/-- Zero-escape closure combining prior checklist gates and `ENTROPY_DECODE_LEGACY_SHACKLES`. -/
structure ChecklistEntropyDecodeClosure where
  priorEscapeCount : Nat
  entropyDecodeLegacyShackles : Nat
  deriving Repr

def entropyDecodeClosurePass (g : ChecklistEntropyDecodeClosure) : Prop :=
  g.priorEscapeCount + g.entropyDecodeLegacyShackles = 0

theorem entropy_decode_closure_pass_iff_both_zero (g : ChecklistEntropyDecodeClosure) :
    entropyDecodeClosurePass g ↔ g.priorEscapeCount = 0 ∧ g.entropyDecodeLegacyShackles = 0 := by
  unfold entropyDecodeClosurePass
  omega

end Kontinuum.ShannonEntropyDecodeScheduleSafety
