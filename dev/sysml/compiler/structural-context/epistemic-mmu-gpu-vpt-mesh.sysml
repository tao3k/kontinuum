// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-28: Open-Strata Metal 3 GPU Expert Virtual Page Table & Bank-Flipped QSBR Atomic Hot-Swap
//   - REQ-EMMU-29: Single-Pass Multi-Strata Hardware GPU VPT MoE Dispatch & Plane-2/Plane-3 Mesh Binding

package KontinuumEmmuGpuVptMesh {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-28'> openStrataGpuVirtualPageTable : 'KontinuumInvariant' {
        doc /* The Plane-3 GPU Expert Virtual Page Table (`kont_emmu_gpu_vpt_t`)
             * MUST support an open composable set of `N >= 1` physical strata
             * (`MTLBuffer` regions identified by 64-bit hardware `gpuAddress`
             * base and byte length), MUST validate that every published expert
             * PTE `(gate, up, down)` lies strictly within an active stratum
             * span without 64-bit overflow, MUST publish mutations via
             * QSBR-fenced bank rotation so an in-flight GPU command buffer
             * NEVER observes a torn PTE, and MUST block stratum retirement
             * until zero PTEs across all banks reference that stratum and
             * `retire_epoch <= gpu_safe_epoch`. */
    }

    requirement <'REQ-EMMU-29'> singlePassMultiStrataGpuDispatch : 'KontinuumInvariant' {
        doc /* The Plane-3 Metal 3 GPU MoE actuator MUST bind all active open
             * strata resources in a single command encoder pass and resolve
             * heterogeneous expert weights through the active VPT bank without
             * per-expert encoder re-binding, preserving bit-exact output across
             * live O(1) strata migrations, while Plane-2 Gerbil-POO
             * `ComposedStrataMesh.` drives stratum lifecycle and PTE updates
             * solely through `ActuatorPortProto.` under the Plane-2/Plane-3
             * boundary contract. */
    }

    part def GpuVptPteWitness {
        attribute stratumCount : Integer;
        attribute stratumId : Integer;
        attribute stratumActive : Boolean;
        attribute stratumBaseVa : Integer;
        attribute stratumBytes : Integer;
        attribute tensorVa : Integer;
        attribute tensorBytes : Integer;
        attribute bankCount : Integer;
        attribute activeBank : Integer;
        attribute stagingBank : Integer;
        attribute stagingInFlightEpoch : Integer;
        attribute gpuSafeEpoch : Integer;
        attribute pteAdmitted : Boolean;
    }

    part def StratumRetireWitness {
        attribute totalBankRefs : Integer;
        attribute retireEpoch : Integer;
        attribute gpuSafeEpoch : Integer;
        attribute retireAdmitted : Boolean;
    }

    part vptNominalMultiStrataPublish : GpuVptPteWitness {
        // 4 open strata (windowed mmap shard-0, shard-1, KEXB1 hot slab, ephemeral arena)
        attribute :>> stratumCount = 4;
        attribute :>> stratumId = 2;
        attribute :>> stratumActive = true;
        attribute :>> stratumBaseVa = 4294967296;
        attribute :>> stratumBytes = 161218560;
        attribute :>> tensorVa = 4298326016;
        attribute :>> tensorBytes = 1105920;
        attribute :>> bankCount = 2;
        attribute :>> activeBank = 0;
        attribute :>> stagingBank = 1;
        attribute :>> stagingInFlightEpoch = 12;
        attribute :>> gpuSafeEpoch = 14;
        attribute :>> pteAdmitted = true;
    }

    part vptRejectedOutOfBoundsVa : GpuVptPteWitness {
        attribute :>> stratumCount = 4;
        attribute :>> stratumId = 2;
        attribute :>> stratumActive = true;
        attribute :>> stratumBaseVa = 4294967296;
        attribute :>> stratumBytes = 161218560;
        attribute :>> tensorVa = 4456000000;
        attribute :>> tensorBytes = 1105920;
        attribute :>> bankCount = 2;
        attribute :>> activeBank = 0;
        attribute :>> stagingBank = 1;
        attribute :>> stagingInFlightEpoch = 12;
        attribute :>> gpuSafeEpoch = 14;
        attribute :>> pteAdmitted = false;
    }

    part vptRejectedInFlightBankMutation : GpuVptPteWitness {
        attribute :>> stratumCount = 4;
        attribute :>> stratumId = 1;
        attribute :>> stratumActive = true;
        attribute :>> stratumBaseVa = 4294967296;
        attribute :>> stratumBytes = 161218560;
        attribute :>> tensorVa = 4298326016;
        attribute :>> tensorBytes = 1105920;
        attribute :>> bankCount = 2;
        attribute :>> activeBank = 0;
        attribute :>> stagingBank = 1;
        attribute :>> stagingInFlightEpoch = 18;
        attribute :>> gpuSafeEpoch = 14;
        attribute :>> pteAdmitted = false;
    }

    part stratumRetireSafe : StratumRetireWitness {
        attribute :>> totalBankRefs = 0;
        attribute :>> retireEpoch = 20;
        attribute :>> gpuSafeEpoch = 21;
        attribute :>> retireAdmitted = true;
    }

    part stratumRetireBlockedByLiveRefs : StratumRetireWitness {
        attribute :>> totalBankRefs = 3;
        attribute :>> retireEpoch = 20;
        attribute :>> gpuSafeEpoch = 25;
        attribute :>> retireAdmitted = false;
    }

    part stratumRetireBlockedByGpuEpoch : StratumRetireWitness {
        attribute :>> totalBankRefs = 0;
        attribute :>> retireEpoch = 26;
        attribute :>> gpuSafeEpoch = 25;
        attribute :>> retireAdmitted = false;
    }

    calc def PteSafeToPublish {
        in w : GpuVptPteWitness;
        return ok : Boolean =
            (w.stratumCount >= 1) and
            (w.stratumId >= 0) and
            (w.stratumId < w.stratumCount) and
            w.stratumActive and
            (w.tensorBytes > 0) and
            (w.tensorVa >= w.stratumBaseVa) and
            ((w.tensorVa + w.tensorBytes) <= (w.stratumBaseVa + w.stratumBytes)) and
            (w.bankCount >= 2) and
            (w.stagingBank != w.activeBank) and
            (w.stagingInFlightEpoch <= w.gpuSafeEpoch);
    }

    calc def StratumSafeToRetire {
        in w : StratumRetireWitness;
        return ok : Boolean =
            (w.totalBankRefs == 0) and
            (w.retireEpoch <= w.gpuSafeEpoch);
    }

    calc def Audit {
        return ok : Boolean =
            (PteSafeToPublish(vptNominalMultiStrataPublish) == vptNominalMultiStrataPublish.pteAdmitted) and
            (PteSafeToPublish(vptRejectedOutOfBoundsVa) == vptRejectedOutOfBoundsVa.pteAdmitted) and
            (PteSafeToPublish(vptRejectedInFlightBankMutation) == vptRejectedInFlightBankMutation.pteAdmitted) and
            (StratumSafeToRetire(stratumRetireSafe) == stratumRetireSafe.retireAdmitted) and
            (StratumSafeToRetire(stratumRetireBlockedByLiveRefs) == stratumRetireBlockedByLiveRefs.retireAdmitted) and
            (StratumSafeToRetire(stratumRetireBlockedByGpuEpoch) == stratumRetireBlockedByGpuEpoch.retireAdmitted);
    }
}
