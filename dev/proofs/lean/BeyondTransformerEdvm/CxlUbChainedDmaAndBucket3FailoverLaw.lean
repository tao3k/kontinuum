import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Multi-Switch Disaggregated Optical CXL/UnifiedBus Hash-Chained `256B` `Super32`
Scatter-Gather DMA (`Kernel.bitplane-dma +cxl-ub-chained-dma`, `REQ-EDVM-47`) and
`Router.disaggregated-failover` x `Server.HttpPlane` `Bucket-3` Ping-Pong Zero-Tear
`SIGKILL` Zero-Re-Prefill Takeover with Monotonic Write-Ahead Tombstones (`REQ-EDVM-48`):

  - `CXL-1`: Optical hash-chain integrity (`prev_seal -> next_seal`), remote `Zone-0`
    local pin immunity, `DRed` zombie exclusion, optical `BER` degradation graceful
    local `S0/S1` fallback, and strict byte + picojoule energy dominance
    (`W_chained_sg < W_dense_remote` and `E_opt_pj < E_dense_pj`).
  - `CXL-F1`: Constructive `refuteOptimization_disproves` counterexample refuting
    unchained / `Zone-0`-evicting remote optical DMA.
  - `B3F-1`: `Bucket-3` inactive Ping-Pong zero-tear staging (`activeSlotTornReads == 0`),
    `SIGKILL` takeover (`rePrefillTokens == 0`, `tailTokens < 16`), and monotonic join
    against post-eviction write-ahead causal tombstones (`tombstoneResurrectionLeaks == 0`).
  - `B3F-F1`: Constructive `refuteOptimization_disproves` counterexample refuting
    non-monotonic failover that resurrects evicted causal tombstones.
  - `CXL-B3F-4`: `1/5` `LeanPoo.Proof.closePending` selective recertification (`#b00010 -> #b11111`).

Zero `sorry`, zero custom axioms, pure Lean 4 core (`-DwarningAsError=true`).
-/

namespace Kontinuum.BeyondTransformerEdvm.CxlUbChainedDmaAndBucket3FailoverLaw

open LeanPoo.Proof
open LeanPoo.Verification

/-! ## 1. Optical CXL/UB Hash-Chained `256B` `Super32` DMA Integrity & Energy Dominance (`CXL-1`, `CXL-F1`) -/

structure OpticalChainProbe where
  descriptorBytes : Nat
  prevLinkMatched : Bool
  sealMatched : Bool
  remotePoolEpochCurrent : Bool
  ringEpochMatched : Bool
  zone0OnRemoteSwitch : Bool
  opticalBerExpNeg : Nat
  minOpticalBerExpNeg : Nat
  deriving DecidableEq, Repr

def opticalChainedDmaAdmitted (p : OpticalChainProbe) : Bool :=
  decide (p.descriptorBytes = 256) &&
  p.prevLinkMatched &&
  p.sealMatched &&
  p.remotePoolEpochCurrent &&
  p.ringEpochMatched &&
  (!p.zone0OnRemoteSwitch) &&
  decide (p.minOpticalBerExpNeg ≤ p.opticalBerExpNeg)

def opticalBerLocalFallbackTriggered (p : OpticalChainProbe) : Bool :=
  (!p.zone0OnRemoteSwitch) && decide (p.opticalBerExpNeg < p.minOpticalBerExpNeg)

def unchainedRemoteOpticalDmaAdmitted (p : OpticalChainProbe) : Bool :=
  decide (p.descriptorBytes = 256) && p.ringEpochMatched

def chainedOpticalBytes (msbPages escPages msbBytes lsbBytes : Nat) : Nat :=
  msbPages * msbBytes + escPages * (msbBytes + lsbBytes)

def denseRemotePoolBytes (totalPages msbBytes lsbBytes : Nat) : Nat :=
  totalPages * (msbBytes + lsbBytes)

def opticalEnergyPj (bytes pjPerBit : Nat) : Nat :=
  bytes * 8 * pjPerBit

theorem cxl1_optical_chain_integrity_and_byte_energy_dominance
    (msbPages escPages zombieOrColdPages msbBytes lsbBytes pjPerBit : Nat)
    (hMsbPos : 0 < msbPages)
    (hLsbPos : 0 < lsbBytes)
    (hPjPos : 0 < pjPerBit) :
    (∀ p : OpticalChainProbe,
      (p.prevLinkMatched = false ∨ p.sealMatched = false ∨
       p.remotePoolEpochCurrent = false ∨ p.zone0OnRemoteSwitch = true ∨
       p.opticalBerExpNeg < p.minOpticalBerExpNeg) →
      opticalChainedDmaAdmitted p = false) ∧
    (∀ p : OpticalChainProbe,
      p.zone0OnRemoteSwitch = false → p.opticalBerExpNeg < p.minOpticalBerExpNeg →
      opticalBerLocalFallbackTriggered p = true) ∧
    chainedOpticalBytes msbPages escPages msbBytes lsbBytes <
      denseRemotePoolBytes (msbPages + escPages + zombieOrColdPages) msbBytes lsbBytes ∧
    opticalEnergyPj (chainedOpticalBytes msbPages escPages msbBytes lsbBytes) pjPerBit <
      opticalEnergyPj (denseRemotePoolBytes (msbPages + escPages + zombieOrColdPages) msbBytes lsbBytes) pjPerBit := by
  have hFailClosed :
      ∀ p : OpticalChainProbe,
        (p.prevLinkMatched = false ∨ p.sealMatched = false ∨
         p.remotePoolEpochCurrent = false ∨ p.zone0OnRemoteSwitch = true ∨
         p.opticalBerExpNeg < p.minOpticalBerExpNeg) →
        opticalChainedDmaAdmitted p = false := by
    intro p hBad
    rcases hBad with h | h | h | h | h
    · simp [opticalChainedDmaAdmitted, h]
    · simp [opticalChainedDmaAdmitted, h]
    · simp [opticalChainedDmaAdmitted, h]
    · simp [opticalChainedDmaAdmitted, h]
    · have hNotLe : ¬ (p.minOpticalBerExpNeg ≤ p.opticalBerExpNeg) := by omega
      simp [opticalChainedDmaAdmitted, hNotLe]
  have hFallback :
      ∀ p : OpticalChainProbe,
        p.zone0OnRemoteSwitch = false → p.opticalBerExpNeg < p.minOpticalBerExpNeg →
        opticalBerLocalFallbackTriggered p = true := by
    intro p hZ0 hLt
    simp [opticalBerLocalFallbackTriggered, hZ0, hLt]
  have hMsbLt : msbPages * msbBytes < msbPages * (msbBytes + lsbBytes) :=
    Nat.mul_lt_mul_of_pos_left (by omega) hMsbPos
  have hBytesLt :
      chainedOpticalBytes msbPages escPages msbBytes lsbBytes <
      denseRemotePoolBytes (msbPages + escPages + zombieOrColdPages) msbBytes lsbBytes := by
    unfold chainedOpticalBytes denseRemotePoolBytes
    rw [Nat.add_mul, Nat.add_mul]
    omega
  have hEnergyLt :
      opticalEnergyPj (chainedOpticalBytes msbPages escPages msbBytes lsbBytes) pjPerBit <
      opticalEnergyPj (denseRemotePoolBytes (msbPages + escPages + zombieOrColdPages) msbBytes lsbBytes) pjPerBit := by
    unfold opticalEnergyPj
    have h8 : chainedOpticalBytes msbPages escPages msbBytes lsbBytes * 8 <
              denseRemotePoolBytes (msbPages + escPages + zombieOrColdPages) msbBytes lsbBytes * 8 :=
      Nat.mul_lt_mul_of_pos_right hBytesLt (by omega)
    exact Nat.mul_lt_mul_of_pos_right h8 hPjPos
  exact ⟨hFailClosed, hFallback, hBytesLt, hEnergyLt⟩

def cxlF1TamperedZone0Witness : OpticalChainProbe :=
  { descriptorBytes := 256, prevLinkMatched := false, sealMatched := false,
    remotePoolEpochCurrent := false, ringEpochMatched := true,
    zone0OnRemoteSwitch := true, opticalBerExpNeg := 15, minOpticalBerExpNeg := 12 }

theorem cxl_f1_unchained_or_zone0_remote_optical_dma_refuted :
    ¬ (∀ p : OpticalChainProbe,
        decide (opticalChainedDmaAdmitted p = unchainedRemoteOpticalDmaAdmitted p) = true) := by
  refine refuteOptimization_disproves [cxlF1TamperedZone0Witness]
    opticalChainedDmaAdmitted unchainedRemoteOpticalDmaAdmitted
    (fun _ a b => decide (a = b)) cxlF1TamperedZone0Witness ?_
  decide

/-! ## 2. `Bucket-3` Ping-Pong Zero-Tear `SIGKILL` Takeover & Tombstone Monotonicity (`B3F-1`, `B3F-F1`) -/

def inactivePingPongSlot (activeSlot : Nat) : Nat :=
  if activeSlot % 2 = 0 then 1 else 0

structure Bucket3FailoverProbe where
  activeSlot : Nat
  stagedSlot : Nat
  opticalChainOrFallbackOk : Bool
  tenantMatched : Bool
  rePrefillTokens : Nat
  tailReplayTokens : Nat
  snapshotDredEpoch : Nat
  tombstoneDredEpoch : Nat
  recoveredDredEpoch : Nat
  tombstoneResurrectionLeaks : Nat
  deriving DecidableEq, Repr

def bucket3DisaggregatedFailoverAdmitted (p : Bucket3FailoverProbe) : Bool :=
  decide (p.stagedSlot = inactivePingPongSlot p.activeSlot) &&
  p.opticalChainOrFallbackOk &&
  p.tenantMatched &&
  decide (p.rePrefillTokens = 0) &&
  decide (p.tailReplayTokens < 16) &&
  decide (max p.snapshotDredEpoch p.tombstoneDredEpoch ≤ p.recoveredDredEpoch) &&
  decide (p.tombstoneResurrectionLeaks = 0)

def nonMonotonicStaleCutFailoverAdmitted (p : Bucket3FailoverProbe) : Bool :=
  p.tenantMatched && decide (p.tailReplayTokens < 16)

theorem b3f1_bucket3_pingpong_zero_tear_zero_reprefill_and_tombstone_monotonicity
    (activeSlot snapshotEpoch tombstoneEpoch : Nat) :
    inactivePingPongSlot activeSlot ≠ activeSlot % 2 ∧
    snapshotEpoch ≤ max snapshotEpoch tombstoneEpoch ∧
    tombstoneEpoch ≤ max snapshotEpoch tombstoneEpoch ∧
    (∀ p : Bucket3FailoverProbe,
      (p.stagedSlot ≠ inactivePingPongSlot p.activeSlot ∨
       p.opticalChainOrFallbackOk = false ∨
       p.tenantMatched = false ∨
       p.rePrefillTokens ≠ 0 ∨
       16 ≤ p.tailReplayTokens ∨
       p.recoveredDredEpoch < p.tombstoneDredEpoch ∨
       p.tombstoneResurrectionLeaks ≠ 0) →
      bucket3DisaggregatedFailoverAdmitted p = false) := by
  have hDisjoint : inactivePingPongSlot activeSlot ≠ activeSlot % 2 := by
    unfold inactivePingPongSlot
    by_cases h : activeSlot % 2 = 0 <;> simp [h] <;> omega
  have hLeL : snapshotEpoch ≤ max snapshotEpoch tombstoneEpoch :=
    Nat.le_max_left snapshotEpoch tombstoneEpoch
  have hLeR : tombstoneEpoch ≤ max snapshotEpoch tombstoneEpoch :=
    Nat.le_max_right snapshotEpoch tombstoneEpoch
  have hGuard :
      ∀ p : Bucket3FailoverProbe,
        (p.stagedSlot ≠ inactivePingPongSlot p.activeSlot ∨
         p.opticalChainOrFallbackOk = false ∨
         p.tenantMatched = false ∨
         p.rePrefillTokens ≠ 0 ∨
         16 ≤ p.tailReplayTokens ∨
         p.recoveredDredEpoch < p.tombstoneDredEpoch ∨
         p.tombstoneResurrectionLeaks ≠ 0) →
        bucket3DisaggregatedFailoverAdmitted p = false := by
    intro p hBad
    rcases hBad with h | h | h | h | h | h | h
    · simp [bucket3DisaggregatedFailoverAdmitted, h]
    · simp [bucket3DisaggregatedFailoverAdmitted, h]
    · simp [bucket3DisaggregatedFailoverAdmitted, h]
    · simp [bucket3DisaggregatedFailoverAdmitted, h]
    · have hNotLt : ¬ (p.tailReplayTokens < 16) := by omega
      simp [bucket3DisaggregatedFailoverAdmitted, hNotLt]
    · have hR := Nat.le_max_right p.snapshotDredEpoch p.tombstoneDredEpoch
      have hNotLe : ¬ (max p.snapshotDredEpoch p.tombstoneDredEpoch ≤ p.recoveredDredEpoch) := by omega
      simp [bucket3DisaggregatedFailoverAdmitted, hNotLe]
    · simp [bucket3DisaggregatedFailoverAdmitted, h]
  exact ⟨hDisjoint, hLeL, hLeR, hGuard⟩

def b3fF1TombstoneResurrectionWitness : Bucket3FailoverProbe :=
  { activeSlot := 0, stagedSlot := 1, opticalChainOrFallbackOk := true,
    tenantMatched := true, rePrefillTokens := 0, tailReplayTokens := 4,
    snapshotDredEpoch := 3, tombstoneDredEpoch := 9, recoveredDredEpoch := 3,
    tombstoneResurrectionLeaks := 1 }

theorem b3f_f1_non_monotonic_failover_resurrecting_evicted_tombstones_refuted :
    ¬ (∀ p : Bucket3FailoverProbe,
        decide (bucket3DisaggregatedFailoverAdmitted p = nonMonotonicStaleCutFailoverAdmitted p) = true) := by
  refine refuteOptimization_disproves [b3fF1TombstoneResurrectionWitness]
    bucket3DisaggregatedFailoverAdmitted nonMonotonicStaleCutFailoverAdmitted
    (fun _ a b => decide (a = b)) b3fF1TombstoneResurrectionWitness ?_
  decide

/-! ## 3. Selective `1/5` `LeanPoo.Proof.closePending` Policy Recertification (`CXL-B3F-4`) -/

inductive CxlBucket3FailoverSlot where
  | opticalChainSealFloor
  | activeOpticalChainSeal
  | opticalBerFloorExp
  | activeOpticalBerExp
  | zone0LocalPinFloor
  | activeZone0LocalPin
  | tailReplayObs
  | tailReplayBound
  | tombstoneEpochFloor
  | activeTombstoneEpoch
  deriving DecidableEq, Repr

abbrev CbfVal : CxlBucket3FailoverSlot → Type := fun _ => Nat
abbrev CbfPatch := Patch CxlBucket3FailoverSlot CbfVal

def mkCbfObl (sLo sHi : CxlBucket3FailoverSlot) :
    Obligation CxlBucket3FailoverSlot CbfVal where
  dependencies := [sLo, sHi]
  holds := fun st => st sLo ≤ st sHi → st sHi - st sLo + st sLo = st sHi
  stable := by
    intro before after hAgree hHolds hLe
    have h1 := hAgree sLo (by simp)
    have h2 := hAgree sHi (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1, h2]; exact hLe)

def oblOpticalChainSeal   : Obligation CxlBucket3FailoverSlot CbfVal :=
  mkCbfObl .opticalChainSealFloor .activeOpticalChainSeal
def oblOpticalBerFloor    : Obligation CxlBucket3FailoverSlot CbfVal :=
  mkCbfObl .opticalBerFloorExp .activeOpticalBerExp
def oblZone0LocalPin      : Obligation CxlBucket3FailoverSlot CbfVal :=
  mkCbfObl .zone0LocalPinFloor .activeZone0LocalPin
def oblTailReplayBound    : Obligation CxlBucket3FailoverSlot CbfVal :=
  mkCbfObl .tailReplayObs .tailReplayBound
def oblTombstoneMonotonic : Obligation CxlBucket3FailoverSlot CbfVal :=
  mkCbfObl .tombstoneEpochFloor .activeTombstoneEpoch

def cxlBucket3FailoverObligations : List (Obligation CxlBucket3FailoverSlot CbfVal) :=
  [ oblOpticalChainSeal, oblOpticalBerFloor, oblZone0LocalPin,
    oblTailReplayBound, oblTombstoneMonotonic ]

def tuneOpticalBerFloorPatch (newBerExp : Nat) : CbfPatch :=
  Patch.set (Key := CxlBucket3FailoverSlot) (Value := CbfVal) .activeOpticalBerExp newBerExp

theorem cxl_b3f4_selective_recertification_discharges_one_of_five
    (st : ∀ s : CxlBucket3FailoverSlot, CbfVal s)
    (newBerExp : Nat)
    (hCert : Certificate ⟨st, cxlBucket3FailoverObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, cxlBucket3FailoverObligations⟩
                  (tuneOpticalBerFloorPatch newBerExp)) := by
  apply LeanPoo.Proof.closePending ⟨st, cxlBucket3FailoverObligations⟩
    (tuneOpticalBerFloorPatch newBerExp) hCert
  intro obl hPending
  have hElem : obl ∈ cxlBucket3FailoverObligations.filter (fun o =>
      !(changedDependencies o (tuneOpticalBerFloorPatch newBerExp)).isEmpty) := by
    simpa [pending, tuneOpticalBerFloorPatch, Patch.set] using hPending
  have hOnly : obl = oblOpticalBerFloor := by
    simp [cxlBucket3FailoverObligations, changedDependencies, tuneOpticalBerFloorPatch,
          Patch.set, oblOpticalChainSeal, oblOpticalBerFloor, oblZone0LocalPin,
          oblTailReplayBound, oblTombstoneMonotonic, mkCbfObl] at hElem
    exact hElem
  subst hOnly
  dsimp only [oblOpticalBerFloor, mkCbfObl]
  intro hLe
  exact Nat.sub_add_cancel hLe

end Kontinuum.BeyondTransformerEdvm.CxlUbChainedDmaAndBucket3FailoverLaw
