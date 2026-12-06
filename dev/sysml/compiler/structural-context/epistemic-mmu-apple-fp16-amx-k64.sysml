// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-34: Apple Silicon Platform Mixed-Precision FP16-Input / FP32-Acc
//                  K64 Double-Step Bank-Conflict-Free AMX Tile Contract
//   - REQ-EMMU-35: Single-Read Super-Block Pair Decoding & Open Pareto
//                  Split-N (M8/M16) + Split-M (M32/M64 N16) Multi-Strata Dispatch

package KontinuumEmmuAppleFp16AmxK64 {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-34'> appleSiliconFp16InputFp32AccK64TileContract : 'KontinuumInvariant' {
        doc /* The macOS Apple Silicon platform layer (`csrc/include/platform/apple_silicon.h`
             * and `profiles/platforms/macos-apple-silicon.ss`) MUST own the mixed-precision
             * `simdgroup_matrix<half, 8, 8>` A/B + `simdgroup_matrix<float, 8, 8>` FP32
             * accumulator K64 double-step AMX tile contract (`K = 64`, bank-skewed stride
             * `STRIDE = 72` halves = 144 B, threadgroup SRAM `<= 16,384 B` for `>= 2`
             * resident threadgroups per 32 KiB GPU core, zero-extra-SRAM FP32 staging
             * reuse across Split-N `N=32` and Split-M `N=16` layouts), while keeping
             * core VPT headers 100% platform-neutral. */
    }

    requirement <'REQ-EMMU-35'> superblockPairSingleReadAndParetoMStrips : 'KontinuumInvariant' {
        doc /* The Apple Silicon Metal 3 VPT MoE actuator MUST step `K = 64` weights per
             * threadgroup barrier across all open on-chip dtypes (`Q4_0`, `Q2_0_EMMU`,
             * `IQ4_XS`, `Q4_K`), reading shared K-quant nibble bytes once per 64-weight
             * sub-block pair, and MUST select the tightest Pareto M-strip regime
             * (`M8`/`M16` Split-N `N=32`; `M32`/`M64` Split-M `N=16` with 8 threads/row
             * coalesced weight decoding) so every active expert weight tensor is fetched
             * once per wave up to 64 tokens without spilling threadgroup SRAM or
             * regressing FP32 accumulation precision. */
    }

    part def AppleFp16K64RegimeWitness {
        attribute batchTokens : Integer;
        attribute groupCap : Integer;
        attribute tgRows : Integer;
        attribute tileK : Integer;
        attribute sramStrideHalves : Integer;
        attribute sramBytes : Integer;
        attribute sramCapBytes : Integer;
        attribute stageAvailBytes : Integer;
        attribute stageNeedBytes : Integer;
        attribute admitted : Boolean;
    }

    part regimeM8 : AppleFp16K64RegimeWitness {
        // Split-N (N=32): (8 + 64) * 144 + 64 = 10,432 B <= 16,384 B; wg_raw 4,608 B >= 1,024 B
        attribute :>> batchTokens = 8;
        attribute :>> groupCap = 8;
        attribute :>> tgRows = 32;
        attribute :>> tileK = 64;
        attribute :>> sramStrideHalves = 72;
        attribute :>> sramBytes = 10432;
        attribute :>> sramCapBytes = 16384;
        attribute :>> stageAvailBytes = 4608;
        attribute :>> stageNeedBytes = 1024;
        attribute :>> admitted = true;
    }

    part regimeM16 : AppleFp16K64RegimeWitness {
        // Split-N (N=32): (16 + 64) * 144 + 128 = 11,648 B <= 16,384 B; wg_raw 4,608 B >= 2,048 B
        attribute :>> batchTokens = 16;
        attribute :>> groupCap = 16;
        attribute :>> tgRows = 32;
        attribute :>> tileK = 64;
        attribute :>> sramStrideHalves = 72;
        attribute :>> sramBytes = 11648;
        attribute :>> sramCapBytes = 16384;
        attribute :>> stageAvailBytes = 4608;
        attribute :>> stageNeedBytes = 2048;
        attribute :>> admitted = true;
    }

    part regimeM32SplitM : AppleFp16K64RegimeWitness {
        // Split-M (N=16): (32 + 32) * 144 + 256 = 9,472 B <= 16,384 B; x_raw 4,608 B >= 4,096 B
        attribute :>> batchTokens = 32;
        attribute :>> groupCap = 32;
        attribute :>> tgRows = 16;
        attribute :>> tileK = 64;
        attribute :>> sramStrideHalves = 72;
        attribute :>> sramBytes = 9472;
        attribute :>> sramCapBytes = 16384;
        attribute :>> stageAvailBytes = 4608;
        attribute :>> stageNeedBytes = 4096;
        attribute :>> admitted = true;
    }

    part regimeM64SplitM : AppleFp16K64RegimeWitness {
        // Split-M (N=16): (64 + 32) * 144 + 512 = 14,336 B <= 16,384 B; x_raw 9,216 B >= 8,192 B
        attribute :>> batchTokens = 64;
        attribute :>> groupCap = 64;
        attribute :>> tgRows = 16;
        attribute :>> tileK = 64;
        attribute :>> sramStrideHalves = 72;
        attribute :>> sramBytes = 14336;
        attribute :>> sramCapBytes = 16384;
        attribute :>> stageAvailBytes = 9216;
        attribute :>> stageNeedBytes = 8192;
        attribute :>> admitted = true;
    }

    part invalidM128Rejected : AppleFp16K64RegimeWitness {
        // M=128 exceeds 16 KiB SRAM cap (24,064 B)
        attribute :>> batchTokens = 128;
        attribute :>> groupCap = 128;
        attribute :>> tgRows = 16;
        attribute :>> tileK = 64;
        attribute :>> sramStrideHalves = 72;
        attribute :>> sramBytes = 24064;
        attribute :>> sramCapBytes = 16384;
        attribute :>> stageAvailBytes = 18432;
        attribute :>> stageNeedBytes = 16384;
        attribute :>> admitted = false;
    }

    calc def RegimeValid {
        in r : AppleFp16K64RegimeWitness;
        return ok : Boolean =
            ((r.groupCap == 8 or r.groupCap == 16 or r.groupCap == 32 or r.groupCap == 64)
             and (r.tgRows == 16 or r.tgRows == 32)
             and r.tileK == 64
             and r.sramStrideHalves == 72
             and r.sramBytes <= r.sramCapBytes
             and r.stageAvailBytes >= r.stageNeedBytes) == r.admitted;
    }

    calc def Audit {
        return ok : Boolean =
            RegimeValid(regimeM8)
            and RegimeValid(regimeM16)
            and RegimeValid(regimeM32SplitM)
            and RegimeValid(regimeM64SplitM)
            and RegimeValid(invalidM128Rejected)
            and (regimeM32SplitM.sramBytes * 3 <= 32768)
            and (regimeM64SplitM.sramBytes * 2 <= 32768);
    }
}
