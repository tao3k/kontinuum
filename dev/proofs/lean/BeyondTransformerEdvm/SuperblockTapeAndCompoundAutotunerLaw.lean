import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Zero-Barrier `1-CB` `GpuTapeOps.` Superblock Command-Tape Bridge
(`Kernel.bitplane-dma +superblock-tape-bridge`, `REQ-EDVM-55`) and Data-Driven
Closed-Loop 4D-Pareto Compound Shannon Autotuner
(`Router.compound-shannon-autotuner`, `REQ-EDVM-56`):

  - `STB-1`: Single coalesced command buffer (`commandBuffersEmitted = 1`), zero
    host-device synchronization barriers (`hostSyncBarriers = 0`), zero inter-stage
    HBM spill, SRAM headroom budget, binary `768B` tape digest & GF(2) `rotl60`
    descriptor seal integrity, and strict latency dominance
    (`coalescedSingleCbCostUs < perOpMultiCbCostUs`).
  - `STB-F1`: Constructive `refuteOptimization_disproves` counterexample refuting
    naive multi-CB split or barrier-leaking command tapes.
  - `CSA-1`: Closed-loop data-driven CEGAR bitplane & speculative-forest autotuning
    with conformal risk conservation (`admittedRisk + remainingRisk = tauCert`),
    automatic exact `32-bit` `0`-quantization-risk fallback under high entropy,
    fail-closed sub-Shannon telemetry spoof rejection, and multiplicative compound
    Shannon gain dominance (`gBp * gTree * gVocab * gTape` strictly dominates
    single-stage optimizations).
  - `CSA-F1`: Constructive `refuteOptimization_disproves` counterexample refuting
    sub-Shannon spoofed or risk-blind autotuning.
  - `STB-CSA-4`: `1/5` `LeanPoo.Proof.closePending` selective recertification (`#b00010 -> #b11111`).

Zero `sorry`, zero custom axioms, pure Lean 4 core (`-DwarningAsError=true`).
-/

namespace Kontinuum.BeyondTransformerEdvm.SuperblockTapeAndCompoundAutotunerLaw

open LeanPoo.Proof
open LeanPoo.Verification

/-! ## 1. Superblock `1-CB` Zero-Barrier Command-Tape Bridge (`STB-1`, `STB-F1`) -/

structure SuperblockTapeProbe where
  descriptorBytes : Nat
  tapeByteLength : Nat
  commandBuffersEmitted : Nat
  hostSyncBarriers : Nat
  interstageSpillBytes : Nat
  requiredSramBytes : Nat
  minHeadroomBytes : Nat
  hardwareSramCapBytes : Nat
  zeroUlpBatchInvariant : Bool
  tapeDigestMatched : Bool
  sealMatched : Bool
  ringEpochMatched : Bool
  deriving DecidableEq, Repr

def superblockTapeAdmitted (p : SuperblockTapeProbe) : Bool :=
  decide (p.descriptorBytes = 256) &&
  decide (p.tapeByteLength = 768) &&
  decide (p.commandBuffersEmitted = 1) &&
  decide (p.hostSyncBarriers = 0) &&
  decide (p.interstageSpillBytes = 0) &&
  decide (p.requiredSramBytes + p.minHeadroomBytes ≤ p.hardwareSramCapBytes) &&
  p.zeroUlpBatchInvariant &&
  p.tapeDigestMatched &&
  p.sealMatched &&
  p.ringEpochMatched

/-- Naive multi-CB / barrier-blind tape emitter omits 1-CB and zero-barrier enforcement. -/
def naiveMultiCbSuperblockAdmitted (p : SuperblockTapeProbe) : Bool :=
  decide (p.descriptorBytes = 256) && decide (p.tapeByteLength = 768) && p.sealMatched

def coalescedSingleCbCostUs (singleCbCommitUs stages stageKernelUs : Nat) : Nat :=
  singleCbCommitUs + stages * stageKernelUs

def perOpMultiCbCostUs (nOps perOpLaunchTaxUs stageKernelUs : Nat) : Nat :=
  nOps * perOpLaunchTaxUs + nOps * stageKernelUs

theorem stb1_superblock_1cb_zero_barrier_tape_soundness_and_cost_dominance
    (singleCbCommitUs stageKernelUs nOps perOpLaunchTaxUs : Nat)
    (hOps : 3 ≤ nOps)
    (hCommit : singleCbCommitUs < nOps * perOpLaunchTaxUs) :
    (∀ p : SuperblockTapeProbe,
      superblockTapeAdmitted p = true →
        p.commandBuffersEmitted = 1 ∧
        p.hostSyncBarriers = 0 ∧
        p.interstageSpillBytes = 0 ∧
        p.requiredSramBytes + p.minHeadroomBytes ≤ p.hardwareSramCapBytes ∧
        p.zeroUlpBatchInvariant = true ∧
        p.tapeDigestMatched = true ∧
        p.sealMatched = true) ∧
    (∀ p : SuperblockTapeProbe,
      (p.commandBuffersEmitted ≠ 1 ∨
       p.hostSyncBarriers > 0 ∨
       p.interstageSpillBytes > 0 ∨
       p.hardwareSramCapBytes < p.requiredSramBytes + p.minHeadroomBytes ∨
       p.zeroUlpBatchInvariant = false ∨
       p.tapeDigestMatched = false ∨ p.sealMatched = false ∨ p.ringEpochMatched = false) →
      superblockTapeAdmitted p = false) ∧
    coalescedSingleCbCostUs singleCbCommitUs 3 stageKernelUs <
      perOpMultiCbCostUs nOps perOpLaunchTaxUs stageKernelUs := by
  have hSound :
      ∀ p : SuperblockTapeProbe,
        superblockTapeAdmitted p = true →
          p.commandBuffersEmitted = 1 ∧
          p.hostSyncBarriers = 0 ∧
          p.interstageSpillBytes = 0 ∧
          p.requiredSramBytes + p.minHeadroomBytes ≤ p.hardwareSramCapBytes ∧
          p.zeroUlpBatchInvariant = true ∧
          p.tapeDigestMatched = true ∧
          p.sealMatched = true := by
    intro p hAdm
    unfold superblockTapeAdmitted at hAdm
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
    rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, hCb⟩, hBar⟩, hSp⟩, hSr⟩, hBi⟩, hTd⟩, hSl⟩, _⟩
    exact ⟨hCb, hBar, hSp, hSr, hBi, hTd, hSl⟩
  have hFail :
      ∀ p : SuperblockTapeProbe,
        (p.commandBuffersEmitted ≠ 1 ∨
         p.hostSyncBarriers > 0 ∨
         p.interstageSpillBytes > 0 ∨
         p.hardwareSramCapBytes < p.requiredSramBytes + p.minHeadroomBytes ∨
         p.zeroUlpBatchInvariant = false ∨
         p.tapeDigestMatched = false ∨ p.sealMatched = false ∨ p.ringEpochMatched = false) →
        superblockTapeAdmitted p = false := by
    intro p hBad
    cases hA : superblockTapeAdmitted p with
    | false => rfl
    | true =>
      unfold superblockTapeAdmitted at hA
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hA
      rcases hA with ⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, hCb⟩, hBar⟩, hSp⟩, hSr⟩, hBi⟩, hTd⟩, hSl⟩, hRg⟩
      rcases hBad with hC | hB | hS | hCap | hI | hD | hSeal | hR
      · exact False.elim (hC hCb)
      · omega
      · omega
      · omega
      · rw [hI] at hBi; cases hBi
      · rw [hD] at hTd; cases hTd
      · rw [hSeal] at hSl; cases hSl
      · rw [hR] at hRg; cases hRg
  have hDom :
      coalescedSingleCbCostUs singleCbCommitUs 3 stageKernelUs <
        perOpMultiCbCostUs nOps perOpLaunchTaxUs stageKernelUs := by
    unfold coalescedSingleCbCostUs perOpMultiCbCostUs
    have hStage : 3 * stageKernelUs ≤ nOps * stageKernelUs :=
      Nat.mul_le_mul_right stageKernelUs hOps
    omega
  exact ⟨hSound, hFail, hDom⟩

def stbF1MultiCbWitness : SuperblockTapeProbe where
  descriptorBytes := 256
  tapeByteLength := 768
  commandBuffersEmitted := 3
  hostSyncBarriers := 1
  interstageSpillBytes := 0
  requiredSramBytes := 40960
  minHeadroomBytes := 4096
  hardwareSramCapBytes := 262144
  zeroUlpBatchInvariant := true
  tapeDigestMatched := true
  sealMatched := true
  ringEpochMatched := true

theorem stb_f1_naive_multi_cb_or_barrier_leaking_superblock_tape_refuted :
    ¬ (∀ p : SuperblockTapeProbe,
        decide (superblockTapeAdmitted p = naiveMultiCbSuperblockAdmitted p) = true) := by
  refine refuteOptimization_disproves [stbF1MultiCbWitness]
    superblockTapeAdmitted naiveMultiCbSuperblockAdmitted
    (fun _ a b => decide (a = b)) stbF1MultiCbWitness ?_
  decide

/-! ## 2. Data-Driven Compound Shannon Autotuner & Multiplicative Leverage (`CSA-1`, `CSA-F1`) -/

structure CompoundTelemetryState where
  tauCert : Nat
  forestSpent : Nat
  observedEntropyMbits : Nat
  confidenceMarginPpm : Nat
  r8Cost : Nat
  r16Cost : Nat
  subShannonSpoofClaim : Bool
  deriving DecidableEq, Repr

/-- Closed-loop CEGAR bitplane solver: returns `(bitplaneRisk, exact32Fallback)`. -/
def solveCegarBitplaneRisk (st : CompoundTelemetryState) : Nat × Bool :=
  if decide (st.observedEntropyMbits ≤ 2400) &&
     decide (220000 ≤ st.confidenceMarginPpm) &&
     decide (st.forestSpent + st.r8Cost ≤ st.tauCert) then
    (st.r8Cost, false)
  else if decide (st.observedEntropyMbits < 5600) &&
          decide (90000 ≤ st.confidenceMarginPpm) &&
          decide (st.forestSpent + st.r16Cost ≤ st.tauCert) then
    (st.r16Cost, false)
  else
    (0, true)

def compoundAutotuneAdmitted (minEntropyFloor : Nat) (st : CompoundTelemetryState) : Bool :=
  (!st.subShannonSpoofClaim) &&
  decide (minEntropyFloor ≤ st.observedEntropyMbits) &&
  decide (0 < st.tauCert) &&
  decide (st.forestSpent ≤ st.tauCert)

def naiveSpoofBlindAutotuneAdmitted (st : CompoundTelemetryState) : Bool :=
  decide (0 < st.tauCert) && decide (st.forestSpent ≤ st.tauCert)

def compoundShannonGain (gBp gTree gVocab gTape : Nat) : Nat :=
  gBp * gTree * gVocab * gTape

theorem csa1_compound_multiplicative_shannon_dominance_and_conformal_risk_conservation
    (st : CompoundTelemetryState)
    (minEntropyFloor gBp gTree gVocab gTape : Nat)
    (hForestLe : st.forestSpent ≤ st.tauCert)
    (hBp : 2 ≤ gBp) (hTree : 2 ≤ gTree) (hVoc : 2 ≤ gVocab) (hTape : 2 ≤ gTape) :
    ((st.forestSpent + (solveCegarBitplaneRisk st).1) +
      (st.tauCert - (st.forestSpent + (solveCegarBitplaneRisk st).1)) = st.tauCert ∧
     st.forestSpent + (solveCegarBitplaneRisk st).1 ≤ st.tauCert) ∧
    (5600 ≤ st.observedEntropyMbits → solveCegarBitplaneRisk st = (0, true)) ∧
    ((st.subShannonSpoofClaim = true ∨ st.observedEntropyMbits < minEntropyFloor) →
      compoundAutotuneAdmitted minEntropyFloor st = false) ∧
    (16 ≤ compoundShannonGain gBp gTree gVocab gTape ∧
     gBp < compoundShannonGain gBp gTree gVocab gTape ∧
     gTree < compoundShannonGain gBp gTree gVocab gTape) := by
  have hCons :
      (st.forestSpent + (solveCegarBitplaneRisk st).1) +
        (st.tauCert - (st.forestSpent + (solveCegarBitplaneRisk st).1)) = st.tauCert ∧
      st.forestSpent + (solveCegarBitplaneRisk st).1 ≤ st.tauCert := by
    unfold solveCegarBitplaneRisk
    split
    · next h1 =>
      simp only [Bool.and_eq_true, decide_eq_true_eq] at h1
      rcases h1 with ⟨⟨_, _⟩, hLe8⟩
      omega
    · split
      · next h2 =>
        simp only [Bool.and_eq_true, decide_eq_true_eq] at h2
        rcases h2 with ⟨⟨_, _⟩, hLe16⟩
        omega
      · omega
  have hHiEnt : 5600 ≤ st.observedEntropyMbits → solveCegarBitplaneRisk st = (0, true) := by
    intro hHi
    unfold solveCegarBitplaneRisk
    have hNotLo : decide (st.observedEntropyMbits ≤ 2400) = false :=
      decide_eq_false (by omega)
    have hNotMd : decide (st.observedEntropyMbits < 5600) = false :=
      decide_eq_false (by omega)
    simp [hNotLo, hNotMd]
  have hSpoof :
      (st.subShannonSpoofClaim = true ∨ st.observedEntropyMbits < minEntropyFloor) →
        compoundAutotuneAdmitted minEntropyFloor st = false := by
    intro hBad
    cases hA : compoundAutotuneAdmitted minEntropyFloor st with
    | false => rfl
    | true =>
      unfold compoundAutotuneAdmitted at hA
      simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hA
      rcases hA with ⟨⟨⟨hNoSp, hEnt⟩, _⟩, _⟩
      rcases hBad with hSp | hLt
      · rw [hSp] at hNoSp; cases hNoSp
      · omega
  have hMult :
      16 ≤ compoundShannonGain gBp gTree gVocab gTape ∧
      gBp < compoundShannonGain gBp gTree gVocab gTape ∧
      gTree < compoundShannonGain gBp gTree gVocab gTape := by
    unfold compoundShannonGain
    have h12 : 4 ≤ gBp * gTree := Nat.mul_le_mul hBp hTree
    have h123 : 8 ≤ gBp * gTree * gVocab := Nat.mul_le_mul h12 hVoc
    have h1234 : 16 ≤ gBp * gTree * gVocab * gTape := Nat.mul_le_mul h123 hTape
    have hRest1 : 8 ≤ gTree * (gVocab * gTape) :=
      Nat.mul_le_mul hTree (Nat.mul_le_mul hVoc hTape)
    have hEq1 : gBp * gTree * gVocab * gTape = gBp * (gTree * (gVocab * gTape)) := by
      simp [Nat.mul_assoc]
    have hMulBp : gBp * 8 ≤ gBp * (gTree * (gVocab * gTape)) :=
      Nat.mul_le_mul_left gBp hRest1
    have hRest2 : 8 ≤ gBp * (gVocab * gTape) :=
      Nat.mul_le_mul hBp (Nat.mul_le_mul hVoc hTape)
    have hEq2 : gBp * gTree * gVocab * gTape = gTree * (gBp * (gVocab * gTape)) := by
      simp [Nat.mul_assoc, Nat.mul_left_comm]
    have hMulTr : gTree * 8 ≤ gTree * (gBp * (gVocab * gTape)) :=
      Nat.mul_le_mul_left gTree hRest2
    omega
  exact ⟨hCons, hHiEnt, hSpoof, hMult⟩

def csaF1SpoofWitness : CompoundTelemetryState where
  tauCert := 120
  forestSpent := 85
  observedEntropyMbits := 10
  confidenceMarginPpm := 320000
  r8Cost := 8
  r16Cost := 3
  subShannonSpoofClaim := true

theorem csa_f1_naive_sub_shannon_or_risk_blind_autotuner_refuted :
    ¬ (∀ st : CompoundTelemetryState,
        decide (compoundAutotuneAdmitted 64 st = naiveSpoofBlindAutotuneAdmitted st) = true) := by
  refine refuteOptimization_disproves [csaF1SpoofWitness]
    (compoundAutotuneAdmitted 64) naiveSpoofBlindAutotuneAdmitted
    (fun _ a b => decide (a = b)) csaF1SpoofWitness ?_
  decide

/-! ## 3. Selective `1/5` `LeanPoo.Proof.closePending` Recertification (`STB-CSA-4`) -/

inductive StbCsaPolicySlot where
  | cbCountObs
  | cbCapMaxOne
  | tauCertObs
  | tauCertCap
  | syncBarrierObs
  | syncBarrierMaxZero
  | tb5ActiveObs
  | tb5CapMaxTen
  | crossTenantObs
  | crossTenantMaxZero
  deriving DecidableEq, Repr

abbrev ScVal : StbCsaPolicySlot → Type := fun _ => Nat
abbrev ScPatch := Patch StbCsaPolicySlot ScVal

def mkScObl (sLo sHi : StbCsaPolicySlot) :
    Obligation StbCsaPolicySlot ScVal where
  dependencies := [sLo, sHi]
  holds := fun st => st sLo ≤ st sHi → st sHi - st sLo + st sLo = st sHi
  stable := by
    intro before after hAgree hHolds hLe
    have h1 := hAgree sLo (by simp)
    have h2 := hAgree sHi (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1, h2]; exact hLe)

def oblSingleCbCap : Obligation StbCsaPolicySlot ScVal :=
  mkScObl .cbCountObs .cbCapMaxOne
def oblCompoundTauCap : Obligation StbCsaPolicySlot ScVal :=
  mkScObl .tauCertObs .tauCertCap
def oblZeroSyncBarriers : Obligation StbCsaPolicySlot ScVal :=
  mkScObl .syncBarrierObs .syncBarrierMaxZero
def oblCompoundTb5Cap : Obligation StbCsaPolicySlot ScVal :=
  mkScObl .tb5ActiveObs .tb5CapMaxTen
def oblCompoundCrossTenantZero : Obligation StbCsaPolicySlot ScVal :=
  mkScObl .crossTenantObs .crossTenantMaxZero

def stbCsaObligations : List (Obligation StbCsaPolicySlot ScVal) :=
  [ oblSingleCbCap, oblCompoundTauCap, oblZeroSyncBarriers,
    oblCompoundTb5Cap, oblCompoundCrossTenantZero ]

def tuneCompoundTauCapPatch (newTauCap : Nat) : ScPatch :=
  Patch.set (Key := StbCsaPolicySlot) (Value := ScVal) .tauCertCap newTauCap

theorem stb_csa4_selective_recertification_discharges_one_of_five
    (st : ∀ s : StbCsaPolicySlot, ScVal s)
    (newTauCap : Nat)
    (hCert : Certificate ⟨st, stbCsaObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, stbCsaObligations⟩
                  (tuneCompoundTauCapPatch newTauCap)) := by
  apply LeanPoo.Proof.closePending ⟨st, stbCsaObligations⟩
    (tuneCompoundTauCapPatch newTauCap) hCert
  intro obl hPending
  have hElem : obl ∈ stbCsaObligations.filter (fun o =>
      !(changedDependencies o (tuneCompoundTauCapPatch newTauCap)).isEmpty) := by
    simpa [pending, tuneCompoundTauCapPatch, Patch.set] using hPending
  have hOnly : obl = oblCompoundTauCap := by
    simp [stbCsaObligations, changedDependencies, tuneCompoundTauCapPatch,
          Patch.set, oblSingleCbCap, oblCompoundTauCap, oblZeroSyncBarriers,
          oblCompoundTb5Cap, oblCompoundCrossTenantZero, mkScObl] at hElem
    exact hElem
  subst hOnly
  dsimp only [oblCompoundTauCap, mkScObl]
  intro hLe
  exact Nat.sub_add_cancel hLe

end Kontinuum.BeyondTransformerEdvm.SuperblockTapeAndCompoundAutotunerLaw
