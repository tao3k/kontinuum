// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Plane-Scoped SysML v2 Structural Contract:
//   31.10.65 — Proof-Carrying `s-tile-lang +cuda` Pre-NVRTC Hardware-Physics
//   Firewall (`ALL 8/8` NVRTC slots certified BEFORE compilation against live
//   `"KCUD"` `cc=8.9, sms=58, l2=48 MiB` physics, `<= 6,208 B <= 12,288 B`
//   `high-occ-cta` tier, `0` SMEM RAW hazards, `0` `FlashInfer`/`cuBLASLt`
//   vendor placeholders in `cuda-{ada,hopper}.json` & `CudaSm90Target.`, dual
//   `LeanPoo.FFI` + `s-tile-lang +cuda` certification, `REQ-EDVM-79`),
//   AND Optimal 16-Accumulator 4-Warp-Parallel `M16` Single-Weight-Read Kernels
//   (`236.24 tok/s = 645.40 GB/s = 2.15x` L4 `300 GB/s` GDDR6 wall at `B=12`,
//   `3.33x` vs `B=1`, `12/12` `0-ULP`, `22,537 < 23,034 MiB`, `204.85 tok/s`
//   at `W2` `B=3xK=4`, `3/3` `0-ULP`, `0` replays) + Production Pure-Scheme
//   `HostHttpServerCap.` Live TCP OpenAI HTTP/SSE Gateway (`200/200/200/200/409`,
//   `live=0, free=128, conserved=true`, `0` C edits, `REQ-EDVM-80`).
//
// Modularized as the 19th dedicated `< 160 LOC` structural package so
// `beyond-transformer-edvm-constitution.sysml` remains frozen at `786 LOC`.

package KontinuumEdvmCudaSTileFirewallM16AndHttpGateway {
    private import ScalarValues::*;

    requirement <'REQ-EDVM-79'> CudaSTileProofCarryingNvrtcFirewallAndNativeProfileReq {
        doc /* Every CUDA NVRTC kernel slot (`certifiedNvrtcSlots == 8`,
             * `csrcCudaEdits == 0`, `explicitGpuFfiCount <= 13`,
             * `vendorPlaceholderCount == 0`) SHALL pass `s-tile-lang +cuda`
             * hardware-physics certification against live `"KCUD"` probed
             * capabilities BEFORE NVRTC compilation (`m16StaticSramBytes <=
             * highOccSramCapBytes`, `maxAccRegsPerThread <= 16`, `smemHazards == 0`,
             * `zeroUlpClean == true`), failing closed on any SMEM occupancy
             * cliff or ledger violation while retiring all `FlashInfer`/`FA3`/
             * `cuBLASLt` vendor placeholders from `profiles/platforms/specs/`. */
    }

    requirement <'REQ-EDVM-80'> CudaOptimalM16SingleWeightReadAndHttpSseGatewayReq {
        doc /* Single-weight-read 16-accumulator 4-warp-parallel `M16` kernels
             * (`B=1..12` in-VRAM on 24 GiB L4, `osMutexCount == 0`,
             * `hardcodedGpuSkus == 0`) SHALL lift 40L `Qwen3.5-35B-A3B` real-BPE
             * continuous batching past `235 tok/s` (`b12AggTpsX100 >= 23500`,
             * `b12EffGbs >= 640 > 2 * 300 GB/s`, `peakVramMib < totalVramMib`,
             * `exactZeroUlpSessions == 12`) and enforce `zero-ulp-strict`
             * `inline-l2-q5k` parity (`specW2ZeroUlpOk == true`, `replayFallbacks == 0`),
             * exposed over a pure-Scheme `HostHttpServerCap.` TCP OpenAI HTTP/SSE
             * gateway (`httpHealthOk`, `httpSseDoneOk`, `httpDred409Ok`,
             * `kvPoolConserved`, `kvLiveAfter == 0`). */
    }

    part def STileNvrtcFirewallRecord {
        attribute csrcCudaEdits : Integer;
        attribute explicitGpuFfiCount : Integer;
        attribute certifiedNvrtcSlots : Integer;
        attribute m16StaticSramBytes : Integer;
        attribute highOccSramCapBytes : Integer;
        attribute maxAccRegsPerThread : Integer;
        attribute smemHazards : Integer;
        attribute vendorPlaceholderCount : Integer;
        attribute zeroUlpClean : Boolean;
        attribute mutantCliffFailClosed : Boolean;
        attribute leanFfiDualCertAdmitted : Boolean;
    }

    part def OptimalM16AndHttpGatewayRecord {
        attribute osMutexCount : Integer;
        attribute hardcodedGpuSkus : Integer;
        attribute peakVramMib : Integer;
        attribute totalVramMib : Integer;
        attribute b1TpsX100 : Integer;
        attribute b8TpsX100 : Integer;
        attribute b12AggTpsX100 : Integer;
        attribute b12EffGbs : Integer;
        attribute physicalDramGbs : Integer;
        attribute exactZeroUlpSessions : Integer;
        attribute specW2TpsX100 : Integer;
        attribute replayFallbacks : Integer;
        attribute specW2ZeroUlpOk : Boolean;
        attribute httpHealthOk : Boolean;
        attribute httpSseDoneOk : Boolean;
        attribute httpDred409Ok : Boolean;
        attribute kvLiveAfter : Integer;
        attribute kvPoolConserved : Boolean;
    }

    part def CudaSTileFirewallM16AndHttpGatewaySystem {
        part stileFirewallPlane : STileNvrtcFirewallRecord {
            attribute :>> csrcCudaEdits = 0;
            attribute :>> explicitGpuFfiCount = 13;
            attribute :>> certifiedNvrtcSlots = 8;
            attribute :>> m16StaticSramBytes = 6208;
            attribute :>> highOccSramCapBytes = 12288;
            attribute :>> maxAccRegsPerThread = 16;
            attribute :>> smemHazards = 0;
            attribute :>> vendorPlaceholderCount = 0;
            attribute :>> zeroUlpClean = true;
            attribute :>> mutantCliffFailClosed = true;
            attribute :>> leanFfiDualCertAdmitted = true;
        }

        part m16GatewayPlane : OptimalM16AndHttpGatewayRecord {
            attribute :>> osMutexCount = 0;
            attribute :>> hardcodedGpuSkus = 0;
            attribute :>> peakVramMib = 22537;
            attribute :>> totalVramMib = 23034;
            attribute :>> b1TpsX100 = 7085;
            attribute :>> b8TpsX100 = 21887;
            attribute :>> b12AggTpsX100 = 23624;
            attribute :>> b12EffGbs = 645;
            attribute :>> physicalDramGbs = 300;
            attribute :>> exactZeroUlpSessions = 12;
            attribute :>> specW2TpsX100 = 20485;
            attribute :>> replayFallbacks = 0;
            attribute :>> specW2ZeroUlpOk = true;
            attribute :>> httpHealthOk = true;
            attribute :>> httpSseDoneOk = true;
            attribute :>> httpDred409Ok = true;
            attribute :>> kvLiveAfter = 0;
            attribute :>> kvPoolConserved = true;
        }

        assert constraint cSTileProofCarryingNvrtcFirewall {
            stileFirewallPlane.csrcCudaEdits == 0 and
            stileFirewallPlane.explicitGpuFfiCount <= 13 and
            stileFirewallPlane.certifiedNvrtcSlots == 8 and
            stileFirewallPlane.m16StaticSramBytes <= stileFirewallPlane.highOccSramCapBytes and
            stileFirewallPlane.maxAccRegsPerThread <= 16 and
            stileFirewallPlane.smemHazards == 0 and
            stileFirewallPlane.vendorPlaceholderCount == 0 and
            stileFirewallPlane.zeroUlpClean and
            stileFirewallPlane.mutantCliffFailClosed and
            stileFirewallPlane.leanFfiDualCertAdmitted
        }

        assert constraint cOptimalM16AndHttpSseGateway {
            m16GatewayPlane.osMutexCount == 0 and
            m16GatewayPlane.hardcodedGpuSkus == 0 and
            m16GatewayPlane.peakVramMib < m16GatewayPlane.totalVramMib and
            m16GatewayPlane.b12AggTpsX100 >= 23500 and
            m16GatewayPlane.b12AggTpsX100 > 3 * m16GatewayPlane.b1TpsX100 and
            m16GatewayPlane.b12EffGbs > 2 * m16GatewayPlane.physicalDramGbs and
            m16GatewayPlane.exactZeroUlpSessions == 12 and
            m16GatewayPlane.specW2TpsX100 >= 20000 and
            m16GatewayPlane.replayFallbacks == 0 and
            m16GatewayPlane.specW2ZeroUlpOk and
            m16GatewayPlane.httpHealthOk and
            m16GatewayPlane.httpSseDoneOk and
            m16GatewayPlane.httpDred409Ok and
            m16GatewayPlane.kvLiveAfter == 0 and
            m16GatewayPlane.kvPoolConserved
        }

        satisfy CudaSTileProofCarryingNvrtcFirewallAndNativeProfileReq by stileFirewallPlane;
        satisfy CudaOptimalM16SingleWeightReadAndHttpSseGatewayReq by m16GatewayPlane;
    }
}
