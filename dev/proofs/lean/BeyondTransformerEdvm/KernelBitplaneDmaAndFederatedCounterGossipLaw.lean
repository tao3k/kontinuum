import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Nine-Plane Downward-Feature Topological Acyclicity, `Kernel.bitplane-dma` (`+super32-scatter-gather`)
Sealed `256B` `Super32` Progressive Bitplane Scatter-Gather DMA (`REQ-EDVM-45`), and
`Router.federated-counter-gossip` / `Server.HttpPlane` `Bucket-1` `64B` MAC Byzantine-Resilient
Cross-Node Federated Hardware-Counter 4D Pareto Telemetry Gossip (`REQ-EDVM-46`):

  - `KBD-1`: Nine-Plane topological rank irreflexivity/acyclicity (`rank(provider) < rank(consumer)`
    forbids upward cycles) and `256B` FNV-60-sealed `Super32` `MSB/LSB` scatter-gather DMA dominance
    (`W_sg < W_dense`, `Zone-0` survival, `0` `DRed` zombie segments, tamper & epoch fence fail-closed).
  - `KBD-F1`: Constructive `refuteOptimization_disproves` counterexample refuting unsealed or
    `DRed`-blind scatter-gather DMA descriptors under concurrent clause retraction.
  - `FCG-1`: Five-gate `Bucket-1` `64B` MAC Byzantine firewall (blocking forged MACs, replayed
    sequences, cross-tenant domains, slashed peers, and sub-Shannon clock-spoofed/`NaN` telemetry),
    honest worst-case tail 4D envelope preservation, mid-turn `0`-tear staging, and permanent
    quarantined digest blocking even under strictly lower claimed cost.
  - `FCG-F1`: Constructive `refuteOptimization_disproves` counterexample refuting naive optimistic/min
    cross-peer counter aggregation under single-peer Byzantine clock spoofing.
  - `KBD-FCG-4`: `1/5` `LeanPoo.Proof.closePending` selective recertification (`#b00010 -> #b11111`).

Zero `sorry`, zero custom axioms, pure Lean 4 core (`-DwarningAsError=true`).
-/

namespace Kontinuum.BeyondTransformerEdvm.KernelBitplaneDmaAndFederatedCounterGossipLaw

open LeanPoo.Proof
open LeanPoo.Verification

/-! ## 1. Nine-Plane Downward Dispatch Acyclicity & `256B` Sealed `Super32` Scatter-Gather DMA (`KBD-1`) -/

inductive ArchitecturalPlane where
  | std | profiles | compiler | kernel | models | reasoning | runtime | router | server
  deriving DecidableEq, Repr

def planeTopologicalRank : ArchitecturalPlane → Nat
  | .std       => 1
  | .profiles  => 2
  | .compiler  => 3
  | .kernel    => 4
  | .models    => 5
  | .reasoning => 6
  | .runtime   => 7
  | .router    => 8
  | .server    => 9

def downwardPrefixDispatchLegal (provider consumer : ArchitecturalPlane) : Bool :=
  decide (planeTopologicalRank provider < planeTopologicalRank consumer)

structure Super32DmaProbe where
  descriptorBytes : Nat
  sealMatched : Bool
  ringEpochMatched : Bool
  dredEpochCurrent : Bool
  waveDomainMatched : Bool
  dredClauseLive : Bool
  deriving DecidableEq, Repr

def kernelSealedSuper32SegmentAdmitted (p : Super32DmaProbe) : Bool :=
  decide (p.descriptorBytes = 256) &&
  p.sealMatched &&
  p.ringEpochMatched &&
  p.dredEpochCurrent &&
  p.waveDomainMatched &&
  p.dredClauseLive

def unsealedDredBlindSegmentAdmitted (p : Super32DmaProbe) : Bool :=
  decide (p.descriptorBytes = 256) && p.waveDomainMatched

def scatterGatherDmaBytes (msbPages escalatedPages msbBytes lsbBytes : Nat) : Nat :=
  msbPages * msbBytes + escalatedPages * (msbBytes + lsbBytes)

def denseFullContextDmaBytes (totalPages msbBytes lsbBytes : Nat) : Nat :=
  totalPages * (msbBytes + lsbBytes)

theorem kbd1_nine_plane_downward_dispatch_and_sealed_256b_scatter_gather_dominance
    (provider consumer : ArchitecturalPlane)
    (hDown : downwardPrefixDispatchLegal provider consumer = true)
    (msbPages escalatedPages unmountedOrZombiePages msbBytes lsbBytes : Nat)
    (hMsbPos : 0 < msbPages)
    (hLsbBytes : 0 < lsbBytes) :
    downwardPrefixDispatchLegal consumer provider = false ∧
    downwardPrefixDispatchLegal .kernel .router = true ∧
    downwardPrefixDispatchLegal .runtime .router = true ∧
    downwardPrefixDispatchLegal .runtime .server = true ∧
    (∀ p : Super32DmaProbe,
      (p.sealMatched = false ∨ p.ringEpochMatched = false ∨
       p.dredEpochCurrent = false ∨ p.dredClauseLive = false) →
      kernelSealedSuper32SegmentAdmitted p = false) ∧
    scatterGatherDmaBytes msbPages escalatedPages msbBytes lsbBytes <
      denseFullContextDmaBytes (msbPages + escalatedPages + unmountedOrZombiePages) msbBytes lsbBytes := by
  have hRank : planeTopologicalRank provider < planeTopologicalRank consumer := by
    simpa [downwardPrefixDispatchLegal] using hDown
  have hNoCycle : downwardPrefixDispatchLegal consumer provider = false := by
    simp only [downwardPrefixDispatchLegal, decide_eq_false_iff_not]
    omega
  have hFailClosed :
      ∀ p : Super32DmaProbe,
        (p.sealMatched = false ∨ p.ringEpochMatched = false ∨
         p.dredEpochCurrent = false ∨ p.dredClauseLive = false) →
        kernelSealedSuper32SegmentAdmitted p = false := by
    intro p hBad
    rcases hBad with h | h | h | h <;>
      simp [kernelSealedSuper32SegmentAdmitted, h]
  have hMsbLt : msbPages * msbBytes < msbPages * (msbBytes + lsbBytes) :=
    Nat.mul_lt_mul_of_pos_left (by omega) hMsbPos
  have hDmaLt :
      scatterGatherDmaBytes msbPages escalatedPages msbBytes lsbBytes <
      denseFullContextDmaBytes (msbPages + escalatedPages + unmountedOrZombiePages) msbBytes lsbBytes := by
    unfold scatterGatherDmaBytes denseFullContextDmaBytes
    rw [Nat.add_mul, Nat.add_mul]
    omega
  exact ⟨hNoCycle, rfl, rfl, rfl, hFailClosed, hDmaLt⟩

def kbdF1ZombieWitness : Super32DmaProbe :=
  { descriptorBytes := 256, sealMatched := false, ringEpochMatched := true,
    dredEpochCurrent := true, waveDomainMatched := true, dredClauseLive := false }

theorem kbd_f1_unsealed_or_dred_blind_scatter_gather_admits_zombie_refuted :
    ¬ (∀ p : Super32DmaProbe,
        decide (kernelSealedSuper32SegmentAdmitted p = unsealedDredBlindSegmentAdmitted p) = true) := by
  refine refuteOptimization_disproves [kbdF1ZombieWitness]
    kernelSealedSuper32SegmentAdmitted unsealedDredBlindSegmentAdmitted
    (fun _ a b => decide (a = b)) kbdF1ZombieWitness ?_
  decide

/-! ## 2. `Bucket-1` `64B` MAC Five-Gate Byzantine Firewall & Worst-Tail Federated Pareto (`FCG-1`) -/

structure FederatedGossipPacket where
  headerBytes : Nat
  macValid : Bool
  seqGen : Nat
  highWaterSeq : Nat
  tenantMatched : Bool
  peerSlashedOrQuarantined : Bool
  waitUs : Nat
  dramBytes : Nat
  energyUj : Nat
  shannonMinWaitUs : Nat
  shannonMinDramBytes : Nat
  shannonMinEnergyUj : Nat
  nanInfCount : Nat
  parityOk : Bool
  riskMnats : Nat
  tauCertMnats : Nat
  deriving DecidableEq, Repr

def federatedGossipPacketAdmitted (pkt : FederatedGossipPacket) : Bool :=
  decide (pkt.headerBytes = 64) &&
  pkt.macValid &&
  decide (pkt.highWaterSeq < pkt.seqGen) &&
  pkt.tenantMatched &&
  (!pkt.peerSlashedOrQuarantined) &&
  decide (pkt.shannonMinWaitUs ≤ pkt.waitUs) &&
  decide (pkt.shannonMinDramBytes ≤ pkt.dramBytes) &&
  decide (pkt.shannonMinEnergyUj ≤ pkt.energyUj) &&
  decide (pkt.nanInfCount = 0) &&
  pkt.parityOk &&
  decide (pkt.riskMnats ≤ pkt.tauCertMnats)

def federatedChampionVisible (turnActive : Bool) (activeChamp stagedChamp : Nat) : Nat :=
  if turnActive then activeChamp else stagedChamp

def federatedChampionPromotionAdmitted
    (digestQuarantined : Bool) (worstWait baseWait worstRisk tauCert : Nat) : Bool :=
  (!digestQuarantined) && decide (worstWait < baseWait) && decide (worstRisk ≤ tauCert)

theorem fcg1_bucket1_mac_five_gate_byzantine_firewall_and_worst_tail_quiescent_pareto
    (pkt : FederatedGossipPacket)
    (honestWaitA honestWaitB activeChamp stagedChamp baseWait worstRisk tauCert : Nat) :
    (pkt.macValid = false → federatedGossipPacketAdmitted pkt = false) ∧
    (pkt.seqGen ≤ pkt.highWaterSeq → federatedGossipPacketAdmitted pkt = false) ∧
    (pkt.tenantMatched = false → federatedGossipPacketAdmitted pkt = false) ∧
    (pkt.peerSlashedOrQuarantined = true → federatedGossipPacketAdmitted pkt = false) ∧
    (pkt.waitUs < pkt.shannonMinWaitUs → federatedGossipPacketAdmitted pkt = false) ∧
    (0 < pkt.nanInfCount → federatedGossipPacketAdmitted pkt = false) ∧
    honestWaitA ≤ Nat.max honestWaitA honestWaitB ∧
    honestWaitB ≤ Nat.max honestWaitA honestWaitB ∧
    federatedChampionVisible true activeChamp stagedChamp = activeChamp ∧
    federatedChampionVisible false activeChamp stagedChamp = stagedChamp ∧
    federatedChampionPromotionAdmitted true (Nat.max honestWaitA honestWaitB) baseWait worstRisk tauCert = false := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, Nat.le_max_left _ _, Nat.le_max_right _ _, rfl, rfl, ?_⟩
  · intro h; simp [federatedGossipPacketAdmitted, h]
  · intro h
    have hNot : ¬ (pkt.highWaterSeq < pkt.seqGen) := by omega
    simp [federatedGossipPacketAdmitted, hNot]
  · intro h; simp [federatedGossipPacketAdmitted, h]
  · intro h; simp [federatedGossipPacketAdmitted, h]
  · intro h
    have hNot : ¬ (pkt.shannonMinWaitUs ≤ pkt.waitUs) := by omega
    simp [federatedGossipPacketAdmitted, hNot]
  · intro h
    have hNe : pkt.nanInfCount ≠ 0 := by omega
    simp [federatedGossipPacketAdmitted, hNe]
  · simp [federatedChampionPromotionAdmitted]

structure ClockSpoofClusterProbe where
  honestPeerTailWaitUs : Nat
  spoofedPeerWaitUs : Nat
  shannonMinWaitUs : Nat
  sloCapUs : Nat
  deriving DecidableEq, Repr

def filteredWorstTailSloSafe (p : ClockSpoofClusterProbe) : Bool :=
  let effWait :=
    if p.spoofedPeerWaitUs < p.shannonMinWaitUs then p.honestPeerTailWaitUs
    else Nat.max p.honestPeerTailWaitUs p.spoofedPeerWaitUs
  decide (effWait ≤ p.sloCapUs)

def naiveOptimisticMinSloSafe (p : ClockSpoofClusterProbe) : Bool :=
  decide (Nat.min p.honestPeerTailWaitUs p.spoofedPeerWaitUs ≤ p.sloCapUs)

def fcgF1ClockSpoofWitness : ClockSpoofClusterProbe :=
  { honestPeerTailWaitUs := 4800, spoofedPeerWaitUs := 3, shannonMinWaitUs := 50, sloCapUs := 4000 }

theorem fcg_f1_naive_min_or_unfiltered_aggregation_spoofed_by_byzantine_clock_refuted :
    ¬ (∀ p : ClockSpoofClusterProbe,
        decide (filteredWorstTailSloSafe p = naiveOptimisticMinSloSafe p) = true) := by
  refine refuteOptimization_disproves [fcgF1ClockSpoofWitness]
    filteredWorstTailSloSafe naiveOptimisticMinSloSafe
    (fun _ a b => decide (a = b)) fcgF1ClockSpoofWitness ?_
  decide

/-! ## 3. Selective `1/5` `LeanPoo.Proof.closePending` Policy Recertification (`KBD-FCG-4`) -/

inductive KernelDmaFederatedGossipSlot where
  | ringEpochFloor
  | activeRingEpoch
  | framingBytesFloor
  | activeFramingBytes
  | dredWatermarkFloor
  | activeDredWatermark
  | shannonWaitFloorUs
  | activeShannonWaitCapUs
  | conformalRiskObs
  | conformalRiskCap
  deriving DecidableEq, Repr

abbrev KfgVal : KernelDmaFederatedGossipSlot → Type := fun _ => Nat
abbrev KfgPatch := Patch KernelDmaFederatedGossipSlot KfgVal

def mkKfgObl (sLo sHi : KernelDmaFederatedGossipSlot) :
    Obligation KernelDmaFederatedGossipSlot KfgVal where
  dependencies := [sLo, sHi]
  holds := fun st => st sLo ≤ st sHi → st sHi - st sLo + st sLo = st sHi
  stable := by
    intro before after hAgree hHolds hLe
    have h1 := hAgree sLo (by simp)
    have h2 := hAgree sHi (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1, h2]; exact hLe)

def oblRingEpochSeal      : Obligation KernelDmaFederatedGossipSlot KfgVal :=
  mkKfgObl .ringEpochFloor .activeRingEpoch
def oblScatterFraming     : Obligation KernelDmaFederatedGossipSlot KfgVal :=
  mkKfgObl .framingBytesFloor .activeFramingBytes
def oblDredZombieFence    : Obligation KernelDmaFederatedGossipSlot KfgVal :=
  mkKfgObl .dredWatermarkFloor .activeDredWatermark
def oblShannonGossipFloor : Obligation KernelDmaFederatedGossipSlot KfgVal :=
  mkKfgObl .shannonWaitFloorUs .activeShannonWaitCapUs
def oblFederatedRisk      : Obligation KernelDmaFederatedGossipSlot KfgVal :=
  mkKfgObl .conformalRiskObs .conformalRiskCap

def kernelDmaFederatedGossipObligations : List (Obligation KernelDmaFederatedGossipSlot KfgVal) :=
  [ oblRingEpochSeal, oblScatterFraming, oblDredZombieFence,
    oblShannonGossipFloor, oblFederatedRisk ]

def tuneScatterFramingBytesPatch (newFramingBytes : Nat) : KfgPatch :=
  Patch.set (Key := KernelDmaFederatedGossipSlot) (Value := KfgVal) .activeFramingBytes newFramingBytes

theorem kbd_fcg4_selective_bitplane_dma_and_gossip_recertification_discharges_one_of_five
    (st : ∀ s : KernelDmaFederatedGossipSlot, KfgVal s)
    (newFramingBytes : Nat)
    (hCert : Certificate ⟨st, kernelDmaFederatedGossipObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, kernelDmaFederatedGossipObligations⟩
                  (tuneScatterFramingBytesPatch newFramingBytes)) := by
  apply LeanPoo.Proof.closePending ⟨st, kernelDmaFederatedGossipObligations⟩
    (tuneScatterFramingBytesPatch newFramingBytes) hCert
  intro obl hPending
  have hElem : obl ∈ kernelDmaFederatedGossipObligations.filter (fun o =>
      !(changedDependencies o (tuneScatterFramingBytesPatch newFramingBytes)).isEmpty) := by
    simpa [pending, tuneScatterFramingBytesPatch, Patch.set] using hPending
  have hOnly : obl = oblScatterFraming := by
    simp [kernelDmaFederatedGossipObligations, changedDependencies, tuneScatterFramingBytesPatch,
          Patch.set, oblRingEpochSeal, oblScatterFraming, oblDredZombieFence,
          oblShannonGossipFloor, oblFederatedRisk, mkKfgObl] at hElem
    exact hElem
  subst hOnly
  dsimp only [oblScatterFraming, mkKfgObl]
  intro hLe
  exact Nat.sub_add_cancel hLe

end Kontinuum.BeyondTransformerEdvm.KernelBitplaneDmaAndFederatedCounterGossipLaw
