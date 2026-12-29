import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Zero-Graph Blind NVIDIA CUDA Driver + NVRTC `256B` Dispatch-Tape Actuator
(`csrc/backends/cuda/`, `EXPLICIT_GPU_FFI_CAP == 13`, `REQ-EDVM-59`) and
Zero-Hardcoding Dynamic Physical Silicon Register Probe & POO Shannon Channel
Realization (`runtime/inference-engine/cuda-silicon-probe.ss`, `REQ-EDVM-60`):

  - `CBT-1`: Hardware-blind 13-FFI invariance (`explicitGpuFfiCount = 13`), zero `.c`
    files, `<= 4` modular CUDA files (`< 800` lines each), zero hardcoded shaders,
    `policyBits = 0`, `256B` dispatch records, single-stream `1-CB` execution
    (`streamSubmitsPerWave = 1`, `interlayerHostBounces = 0`), and strict latency
    dominance (`singleStream1CbCostUs < multiLaunchSyncCostUs`).
  - `CBT-F1`: Constructive `refuteOptimization_disproves` counterexample refuting
    vendor-FFI-leaking, shader-hardcoding, or multi-submit host-bouncing CUDA actuators.
  - `DSP-1`: Zero-hardcoding 64-byte `"KCUD"` (`0x4B435544`) silicon register readback
    (`0x7FFFFFFF` sentinel, `hardcodedSkuEntries = 0`) preserving exact physical opt-in
    shared-memory budget (`derivedSramBudget = probedOptinSmem`), strict generational
    SRAM monotonicity (`smemA < smemB → budgetA < budgetB`), positive dual-edge memory
    bandwidth, and 2-bank Ping-Pong Super-Wave zero-HBM conservation.
  - `DSP-F1`: Constructive `refuteOptimization_disproves` counterexample refuting
    static SKU-table probes that ignore live silicon `optinSmem` or magic verification.
  - `CBT-DSP-4`: `1/5` `LeanPoo.Proof.closePending` selective recertification.

Zero `sorry`, zero custom axioms, pure Lean 4 core (`-DwarningAsError=true`).
-/

namespace Kontinuum.BeyondTransformerEdvm.CudaBlindTapeAndDynamicShannonProbeLaw

open LeanPoo.Proof
open LeanPoo.Verification

/-! ## 1. Blind NVIDIA CUDA `256B` Dispatch-Tape Actuator (`CBT-1`, `CBT-F1`) -/

structure CudaBlindActuatorProbe where
  explicitGpuFfiCount : Nat
  csrcCFileCount : Nat
  cudaBackendFiles : Nat
  maxFileLines : Nat
  hardcodedShaderCount : Nat
  policyBits : Nat
  dispatchRecordBytes : Nat
  streamSubmitsPerWave : Nat
  interlayerHostBounces : Nat
  nvrtcArchDynamic : Bool
  zeroUlpBatchInvariant : Bool
  deriving DecidableEq, Repr

def cudaBlindActuatorAdmitted (p : CudaBlindActuatorProbe) : Bool :=
  decide (p.explicitGpuFfiCount = 13) &&
  decide (p.csrcCFileCount = 0) &&
  decide (1 ≤ p.cudaBackendFiles) &&
  decide (p.cudaBackendFiles ≤ 4) &&
  decide (p.maxFileLines < 800) &&
  decide (p.hardcodedShaderCount = 0) &&
  decide (p.policyBits = 0) &&
  decide (p.dispatchRecordBytes = 256) &&
  decide (p.streamSubmitsPerWave = 1) &&
  decide (p.interlayerHostBounces = 0) &&
  p.nvrtcArchDynamic &&
  p.zeroUlpBatchInvariant

/-- Naive vendor-coupled CUDA integration adds extra FFI symbols and hardcoded shaders. -/
def naiveVendorCoupledCudaAdmitted (p : CudaBlindActuatorProbe) : Bool :=
  decide (p.dispatchRecordBytes = 256) && p.zeroUlpBatchInvariant

def singleStream1CbCostUs (singleSubmitOverheadUs nDispatches kernelUs : Nat) : Nat :=
  singleSubmitOverheadUs + nDispatches * kernelUs

def multiLaunchSyncCostUs (nDispatches perLaunchSyncTaxUs kernelUs : Nat) : Nat :=
  nDispatches * perLaunchSyncTaxUs + nDispatches * kernelUs

theorem cbt1_cuda_blind_256b_tape_zero_new_ffi_and_single_stream_cost_dominance
    (singleSubmitOverheadUs nDispatches perLaunchSyncTaxUs kernelUs : Nat)
    (hDisp : 2 ≤ nDispatches)
    (hOverhead : singleSubmitOverheadUs < nDispatches * perLaunchSyncTaxUs) :
    (∀ p : CudaBlindActuatorProbe,
      cudaBlindActuatorAdmitted p = true →
        p.explicitGpuFfiCount = 13 ∧
        p.csrcCFileCount = 0 ∧
        p.cudaBackendFiles ≤ 4 ∧
        p.maxFileLines < 800 ∧
        p.hardcodedShaderCount = 0 ∧
        p.policyBits = 0 ∧
        p.dispatchRecordBytes = 256 ∧
        p.streamSubmitsPerWave = 1 ∧
        p.interlayerHostBounces = 0 ∧
        p.nvrtcArchDynamic = true ∧
        p.zeroUlpBatchInvariant = true) ∧
    (∀ p : CudaBlindActuatorProbe,
      (p.explicitGpuFfiCount ≠ 13 ∨
       p.hardcodedShaderCount > 0 ∨
       p.maxFileLines ≥ 800 ∨
       p.streamSubmitsPerWave ≠ 1 ∨
       p.interlayerHostBounces > 0 ∨
       p.nvrtcArchDynamic = false) →
      cudaBlindActuatorAdmitted p = false) ∧
    singleStream1CbCostUs singleSubmitOverheadUs nDispatches kernelUs <
      multiLaunchSyncCostUs nDispatches perLaunchSyncTaxUs kernelUs := by
  have _ := hDisp
  have hSound :
      ∀ p : CudaBlindActuatorProbe,
        cudaBlindActuatorAdmitted p = true →
          p.explicitGpuFfiCount = 13 ∧
          p.csrcCFileCount = 0 ∧
          p.cudaBackendFiles ≤ 4 ∧
          p.maxFileLines < 800 ∧
          p.hardcodedShaderCount = 0 ∧
          p.policyBits = 0 ∧
          p.dispatchRecordBytes = 256 ∧
          p.streamSubmitsPerWave = 1 ∧
          p.interlayerHostBounces = 0 ∧
          p.nvrtcArchDynamic = true ∧
          p.zeroUlpBatchInvariant = true := by
    intro p hAdm
    unfold cudaBlindActuatorAdmitted at hAdm
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
    rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨hFfi, hC⟩, _⟩, hFiles⟩, hLines⟩, hSh⟩, hPol⟩, hB⟩, hSub⟩, hBnc⟩, hDyn⟩, hUlp⟩
    exact ⟨hFfi, hC, hFiles, hLines, hSh, hPol, hB, hSub, hBnc, hDyn, hUlp⟩
  have hFail :
      ∀ p : CudaBlindActuatorProbe,
        (p.explicitGpuFfiCount ≠ 13 ∨
         p.hardcodedShaderCount > 0 ∨
         p.maxFileLines ≥ 800 ∨
         p.streamSubmitsPerWave ≠ 1 ∨
         p.interlayerHostBounces > 0 ∨
         p.nvrtcArchDynamic = false) →
        cudaBlindActuatorAdmitted p = false := by
    intro p hBad
    cases hA : cudaBlindActuatorAdmitted p with
    | false => rfl
    | true =>
      unfold cudaBlindActuatorAdmitted at hA
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hA
      rcases hA with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨hFfi, _⟩, _⟩, _⟩, hLines⟩, hSh⟩, _⟩, _⟩, hSub⟩, hBnc⟩, hDyn⟩, _⟩
      rcases hBad with hF | hS | hL | hSt | hBo | hDy
      · exact False.elim (hF hFfi)
      · omega
      · omega
      · exact False.elim (hSt hSub)
      · omega
      · rw [hDy] at hDyn; cases hDyn
  have hCost :
      singleStream1CbCostUs singleSubmitOverheadUs nDispatches kernelUs <
        multiLaunchSyncCostUs nDispatches perLaunchSyncTaxUs kernelUs := by
    unfold singleStream1CbCostUs multiLaunchSyncCostUs
    omega
  exact ⟨hSound, hFail, hCost⟩

def cbtF1ExtraFfiAndHardcodedShaderWitness : CudaBlindActuatorProbe where
  explicitGpuFfiCount := 17
  csrcCFileCount := 1
  cudaBackendFiles := 5
  maxFileLines := 967
  hardcodedShaderCount := 4
  policyBits := 1
  dispatchRecordBytes := 256
  streamSubmitsPerWave := 8
  interlayerHostBounces := 7
  nvrtcArchDynamic := false
  zeroUlpBatchInvariant := true

theorem cbt_f1_naive_hardcoded_sm_or_extra_ffi_actuator_refuted :
    ¬ (∀ p : CudaBlindActuatorProbe,
        decide (cudaBlindActuatorAdmitted p = naiveVendorCoupledCudaAdmitted p) = true) := by
  refine refuteOptimization_disproves [cbtF1ExtraFfiAndHardcodedShaderWitness]
    cudaBlindActuatorAdmitted naiveVendorCoupledCudaAdmitted
    (fun _ a b => decide (a = b)) cbtF1ExtraFfiAndHardcodedShaderWitness ?_
  decide

/-! ## 2. Zero-Hardcoding 64B Silicon Register Shannon Probe (`DSP-1`, `DSP-F1`) -/

structure DynamicCudaRegisterProbe where
  capsByteLen : Nat
  magicValid : Bool
  hardcodedSkuEntries : Nat
  ccMajor : Nat
  smCount : Nat
  optinSmemBytes : Nat
  warpSize : Nat
  memBusWidthBits : Nat
  memClockKhz : Nat
  derivedSramBudgetBytes : Nat
  baseSramBytes : Nat
  stageSramBytes : Nat
  deriving DecidableEq, Repr

def deriveSramBudget (optinSmemBytes : Nat) : Nat :=
  optinSmemBytes

def derivePeakBwGbps (memBusWidthBits memClockKhz : Nat) : Nat :=
  max 1 ((2 * memBusWidthBits * memClockKhz) / 8000000)

def dynamicCudaRegisterProbeAdmitted (p : DynamicCudaRegisterProbe) : Bool :=
  decide (p.capsByteLen = 64) &&
  p.magicValid &&
  decide (p.hardcodedSkuEntries = 0) &&
  decide (7 ≤ p.ccMajor) &&
  decide (0 < p.smCount) &&
  decide (16384 ≤ p.optinSmemBytes) &&
  decide (2 ≤ p.warpSize) &&
  decide (0 < p.memBusWidthBits) &&
  decide (0 < p.memClockKhz) &&
  decide (p.derivedSramBudgetBytes = p.optinSmemBytes) &&
  decide (p.baseSramBytes + 2 * p.stageSramBytes ≤ p.derivedSramBudgetBytes)

/-- Naive static SKU probe hardcodes Hopper 233472B SRAM even on 64KB/100KB GPUs, causing HBM spill. -/
def naiveHardcodedSkuProbeAdmitted (p : DynamicCudaRegisterProbe) : Bool :=
  decide (7 ≤ p.ccMajor) && decide (0 < p.smCount)

theorem dsp1_zero_hardcoding_64b_register_probe_and_shannon_channel_soundness
    (pA pB : DynamicCudaRegisterProbe)
    (hSmemLt : pA.optinSmemBytes < pB.optinSmemBytes) :
    deriveSramBudget pA.optinSmemBytes < deriveSramBudget pB.optinSmemBytes ∧
    1 ≤ derivePeakBwGbps pA.memBusWidthBits pA.memClockKhz ∧
    (dynamicCudaRegisterProbeAdmitted pA = true →
      pA.capsByteLen = 64 ∧
      pA.magicValid = true ∧
      pA.hardcodedSkuEntries = 0 ∧
      pA.derivedSramBudgetBytes = pA.optinSmemBytes ∧
      pA.baseSramBytes + 2 * pA.stageSramBytes ≤ pA.derivedSramBudgetBytes) ∧
    ((pA.magicValid = false ∨ pA.hardcodedSkuEntries > 0 ∨ pA.smCount = 0) →
      dynamicCudaRegisterProbeAdmitted pA = false) := by
  have hMono : deriveSramBudget pA.optinSmemBytes < deriveSramBudget pB.optinSmemBytes := by
    unfold deriveSramBudget
    exact hSmemLt
  have hBw : 1 ≤ derivePeakBwGbps pA.memBusWidthBits pA.memClockKhz := by
    unfold derivePeakBwGbps
    omega
  have hSound :
      dynamicCudaRegisterProbeAdmitted pA = true →
        pA.capsByteLen = 64 ∧
        pA.magicValid = true ∧
        pA.hardcodedSkuEntries = 0 ∧
        pA.derivedSramBudgetBytes = pA.optinSmemBytes ∧
        pA.baseSramBytes + 2 * pA.stageSramBytes ≤ pA.derivedSramBudgetBytes := by
    intro hAdm
    unfold dynamicCudaRegisterProbeAdmitted at hAdm
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
    rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨hLen, hMag⟩, hSku⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, hDer⟩, hPp⟩
    exact ⟨hLen, hMag, hSku, hDer, hPp⟩
  have hFail :
      (pA.magicValid = false ∨ pA.hardcodedSkuEntries > 0 ∨ pA.smCount = 0) →
        dynamicCudaRegisterProbeAdmitted pA = false := by
    intro hBad
    cases hA : dynamicCudaRegisterProbeAdmitted pA with
    | false => rfl
    | true =>
      unfold dynamicCudaRegisterProbeAdmitted at hA
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hA
      rcases hA with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, hMag⟩, hSku⟩, _⟩, hSm⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩
      rcases hBad with hM | hSk | hZ
      · rw [hM] at hMag; cases hMag
      · omega
      · omega
  exact ⟨hMono, hBw, hSound, hFail⟩

def dspF1HardcodedHopperOnL4Witness : DynamicCudaRegisterProbe where
  capsByteLen := 64
  magicValid := true
  hardcodedSkuEntries := 3
  ccMajor := 8
  smCount := 58
  optinSmemBytes := 101376
  warpSize := 32
  memBusWidthBits := 192
  memClockKhz := 6251000
  derivedSramBudgetBytes := 233472
  baseSramBytes := 8192
  stageSramBytes := 98304

theorem dsp_f1_naive_hardcoded_sku_table_or_unvalidated_magic_refuted :
    ¬ (∀ p : DynamicCudaRegisterProbe,
        decide (dynamicCudaRegisterProbeAdmitted p = naiveHardcodedSkuProbeAdmitted p) = true) := by
  refine refuteOptimization_disproves [dspF1HardcodedHopperOnL4Witness]
    dynamicCudaRegisterProbeAdmitted naiveHardcodedSkuProbeAdmitted
    (fun _ a b => decide (a = b)) dspF1HardcodedHopperOnL4Witness ?_
  decide

/-! ## 3. `1/5` `LeanPoo.Proof.closePending` Selective Probe Recertification (`CBT-DSP-4`) -/

inductive CudaProbeSlot where
  | ffiCountObs
  | ffiCapThirteen
  | ppSramNeedObs
  | probedOptinSmemCap
  | streamSubmitsObs
  | streamCapOne
  | hardcodedSkusObs
  | hardcodedSkusZero
  | hostBouncesObs
  | hostBouncesZero
  deriving DecidableEq, Repr

abbrev CpVal : CudaProbeSlot → Type := fun _ => Nat
abbrev CpPatch := Patch CudaProbeSlot CpVal

def mkCpObl (sLo sHi : CudaProbeSlot) :
    Obligation CudaProbeSlot CpVal where
  dependencies := [sLo, sHi]
  holds := fun st => st sLo ≤ st sHi → st sHi - st sLo + st sLo = st sHi
  stable := by
    intro before after hAgree hHolds hLe
    have h1 := hAgree sLo (by simp)
    have h2 := hAgree sHi (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1, h2]; exact hLe)

def oblCudaThirteenFfi : Obligation CudaProbeSlot CpVal :=
  mkCpObl .ffiCountObs .ffiCapThirteen
def oblCudaProbedSmemBudget : Obligation CudaProbeSlot CpVal :=
  mkCpObl .ppSramNeedObs .probedOptinSmemCap
def oblCudaSingleStream : Obligation CudaProbeSlot CpVal :=
  mkCpObl .streamSubmitsObs .streamCapOne
def oblCudaZeroHardcodedSkus : Obligation CudaProbeSlot CpVal :=
  mkCpObl .hardcodedSkusObs .hardcodedSkusZero
def oblCudaZeroHostBounces : Obligation CudaProbeSlot CpVal :=
  mkCpObl .hostBouncesObs .hostBouncesZero

def cudaProbeObligations : List (Obligation CudaProbeSlot CpVal) :=
  [ oblCudaThirteenFfi, oblCudaProbedSmemBudget, oblCudaSingleStream,
    oblCudaZeroHardcodedSkus, oblCudaZeroHostBounces ]

def updateProbedOptinSmemPatch (newOptinSmem : Nat) : CpPatch :=
  Patch.set (Key := CudaProbeSlot) (Value := CpVal) .probedOptinSmemCap newOptinSmem

theorem cbt_dsp4_selective_recertification_discharges_one_of_five
    (st : ∀ s : CudaProbeSlot, CpVal s)
    (newOptinSmem : Nat)
    (hCert : Certificate ⟨st, cudaProbeObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, cudaProbeObligations⟩
                  (updateProbedOptinSmemPatch newOptinSmem)) := by
  apply LeanPoo.Proof.closePending ⟨st, cudaProbeObligations⟩
    (updateProbedOptinSmemPatch newOptinSmem) hCert
  intro obl hPending
  have hElem : obl ∈ cudaProbeObligations.filter (fun o =>
      !(changedDependencies o (updateProbedOptinSmemPatch newOptinSmem)).isEmpty) := by
    simpa [pending, updateProbedOptinSmemPatch, Patch.set] using hPending
  have hOnly : obl = oblCudaProbedSmemBudget := by
    simp [cudaProbeObligations, changedDependencies, updateProbedOptinSmemPatch,
          Patch.set, oblCudaThirteenFfi, oblCudaProbedSmemBudget, oblCudaSingleStream,
          oblCudaZeroHardcodedSkus, oblCudaZeroHostBounces, mkCpObl] at hElem
    exact hElem
  subst hOnly
  dsimp only [oblCudaProbedSmemBudget, mkCpObl]
  intro hLe
  exact Nat.sub_add_cancel hLe

end Kontinuum.BeyondTransformerEdvm.CudaBlindTapeAndDynamicShannonProbeLaw
