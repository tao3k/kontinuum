// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package InRamRooflineAndFastPathArchitecture {
  requirement def AR1_HardwareRooflineBgt1Necessity {
    doc /* On bandwidth-limited UMA silicon (e.g., Apple M2 Pro 200 GB/s),
         * B=1 throughput is bounded by BW / active_bytes_per_pass (< 100 tok/s
         * for 2.3 GB active MoE). Exceeding 100 tok/s requires B>1 multi-token
         * verification (>= 2 accepted tokens/pass) on top of 0-miss Single-CB. */
  }

  requirement def AR2_InRamVsOverRamZeroChurnBifurcation {
    doc /* Models fitting within totalRam*sharePct/100 and availRam - osHeadroom
         * with pressure=0 and swapouts=0 MUST run in InRamFullResident mode:
         * <=3 monolithic zero-copy slabs/layer, 0 per-expert bit-62 handles,
         * 0 Tier-1 misses, 0 Tier-2 staging copies, 0 reconcile mutations.
         * Over-RAM or tight-headroom models MUST stay in OverRamWindowed mode. */
  }

  requirement def AR3_GpuNativePrefillSingleCbGroupedGemm {
    doc /* InRamFullResident Prefill (B>=2, including 4K/8K chunks) MUST run
         * all layers in 1 Command Buffer with 0 per-layer CPU syncs, 0 micro-waves,
         * 0 staging copies, via GPU bucket coalescing + simdgroup_matrix 8x8
         * Grouped MoE GEMM. */
  }

  requirement def AR4_ZeroRollbackBgt1AndLinearPleAdmission {
    doc /* InRamFullResident B=2..16 verification guarantees missFlag=0 and
         * rollbackCount=0. Linear B>1 verification MUST NOT be blanket-blocked
         * by coarse PLE flags when linear PLE gather is exact. */
  }

  requirement def AR5_KmslDualStampAndFailClosedFastPathContract {
    doc /* .kmsl cache validation MUST verify source stamp, executable binary
         * stamp, and required gated-kernel manifest. Under FastPathHardContract,
         * any PSO/layout/gated-kernel miss MUST fail closed (0 silent 10x fallbacks). */
  }

  requirement def AR6_ThinBlindActuatorPureSchemeCore {
    doc /* Strided GPU address hydration and all residency/scheduling logic MUST
         * remain 100% pure Gerbil Scheme over existing thin blind actuator
         * primitives (0 new C/FFI functions, 0 new actuator bit-flags). */
  }

  part def InRamRooflineArchitectureConstitution {
    attribute leanProof   = "dev/proofs/lean/InferenceContextSystem/InRamRooflineAndFastPathArchitectureSafety.lean";
    attribute quintSpec   = "dev/proofs/quint/in_ram_roofline_and_fast_path_architecture_spec.qnt";
    attribute attackTrace = "dev/proofs/attacks/in-ram-roofline-and-fast-path-architecture-attack.json";
    attribute maxFfiAdditions = 0;
  }
}
