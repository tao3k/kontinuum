// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Position-Independent Algebraic GDN State Cartridges
// (`ADR-0120`, `REQ-CART-1..6`, `KontinuumGdnAlgebraicCartridge`).

package KontinuumGdnAlgebraicCartridge {
    public import ScalarValues::*;

    requirement <'REQ-CART-1'> ExactAffineMonoidExtraction {
        doc /* Compile arbitrary-length document D into a position-independent
             * left-affine transition operator M_D = (A_D, B_D) over existing
             * ARM64 NEON ADR-0094 execute-gdn-wy-fused-fanout! with zero new C lines
             * (Pass 1: S_0 = 0 -> B_D; Pass 2: S_0 = I, V = 0 -> A_D). */
        attribute nHeads           : Integer = 32;
        attribute dk               : Integer = 128;
        attribute dv               : Integer = 128;
        attribute maxWyChunkTokens : Integer = 32;
        attribute colSlabsSquare   : Integer = 1;
        attribute colSlabsRect32x16 : Integer = 2;
        attribute newCLines        : Integer = 0;

        require constraint {
            nHeads >= 1 and
            dk >= 16 and dk <= 256 and
            dv >= 16 and dv <= 256 and
            maxWyChunkTokens == 32 and
            colSlabsSquare * dv >= dk and (colSlabsSquare - 1) * dv < dk and
            colSlabsRect32x16 * 16 >= 32 and (colSlabsRect32x16 - 1) * 16 < 32 and
            newCLines == 0
        }
    }

    requirement <'REQ-CART-2'> DualRegimeLowRankWyCrossover {
        doc /* Select exact division-free Low-Rank Chunked-WY factorization
             * (g_final, U_T[L, dk], W_A[L, dk], W_B[L, dv]) strictly when
             * 1 + L * (2 * dk + dv) < dk * (dk + dv) (L <= 85 at dk=dv=128),
             * switching to fixed-size dense (A_D, B_D) for L >= 86. */
        attribute dk               : Integer = 128;
        attribute dv               : Integer = 128;
        attribute denseFloatsHead  : Integer = 32768;
        attribute shortLenL        : Integer = 16;
        attribute shortWyFloats    : Integer = 6145;
        attribute maxWyLen128      : Integer = 85;
        attribute maxWyFloats128   : Integer = 32641;
        attribute minDenseLen128   : Integer = 86;
        attribute minDenseWyFloats : Integer = 33025;
        attribute flopCrossLen128  : Integer = 63;

        require constraint {
            denseFloatsHead == dk * (dk + dv) and
            shortWyFloats == 1 + shortLenL * (2 * dk + dv) and
            shortWyFloats * 5 < denseFloatsHead and
            maxWyFloats128 == 1 + maxWyLen128 * (2 * dk + dv) and
            maxWyFloats128 < denseFloatsHead and
            minDenseWyFloats == 1 + minDenseLen128 * (2 * dk + dv) and
            minDenseWyFloats > denseFloatsHead and
            2 * flopCrossLen128 < dk
        }
    }

    requirement <'REQ-CART-3'> CollisionImmuneAntiForgeryGuard {
        doc /* Enforce exact 64-bit (domain_tag, policy_seal) equality (blocking
             * uint32_t aliasing with HTTP 403), IEEE-754 bit-level FNV-64 seal
             * integrity (HTTP 422 on 1-bit flip), verified element-wise identity
             * on the zero-token fast-path, and 0-ULP readonly mount (commit=false). */
        attribute lowTenant       : Integer = 42;
        attribute u32Modulus      : Integer = 4294967296;
        attribute hiTenant        : Integer = 4294967338;
        attribute rejectTenantHttp : Integer = 403;
        attribute rejectTamperHttp : Integer = 422;
        attribute readonlyMutBytes : Integer = 0;

        require constraint {
            hiTenant == lowTenant + u32Modulus and
            hiTenant != lowTenant and
            rejectTenantHttp == 403 and
            rejectTamperHttp == 422 and
            readonlyMutBytes == 0
        }
    }

    requirement <'REQ-CART-4'> Q8CodecAndDoubleSealedPersistence {
        doc /* Provide row-symmetric Q8_0 cartridge quantization strictly smaller
             * than FP32 for all dk >= 16, dv >= 16 (3.88x cut at dk=dv=128) plus
             * atomic double-sealed cross-PID IEEE-754 hex disk persistence. */
        attribute nHeads        : Integer = 32;
        attribute dk            : Integer = 128;
        attribute dv            : Integer = 128;
        attribute f32LayerBytes : Integer = 4194304;
        attribute q8LayerBytes  : Integer = 1081344;
        attribute missingHttp   : Integer = 404;

        require constraint {
            f32LayerBytes == nHeads * (dk * dk + dk * dv) * 4 and
            q8LayerBytes == nHeads * (dk * dk + dk * dv) + nHeads * (2 * dk) * 4 and
            q8LayerBytes * 3 < f32LayerBytes and
            missingHttp == 404
        }
    }

    requirement <'REQ-CART-5'> ContentAddressedBankAndEffects {
        doc /* Mutex-guarded bank storing atomic modules and FIFO-bounded composed
             * permutations keyed by exact ordered lineage (non-commutative), exposed
             * via SRFI-226 'emmu/mount-cartridge and read/compose HTTP routes. */
        attribute defaultMaxComposed : Integer = 64;
        attribute minMaxComposed     : Integer = 1;
        attribute treeDepth5Modules  : Integer = 3;

        require constraint {
            defaultMaxComposed >= minMaxComposed and
            minMaxComposed == 1 and
            treeDepth5Modules == 3
        }
    }

    requirement <'REQ-CART-6'> HybridStackCouplingEnvelope {
        doc /* For 3:1 hybrid architectures (e.g. 30L GDN + 10L GQA), package all
             * GDN layer cartridges with decoupled GQA AST Spine anchor digests and
             * fail-closed Lipschitz inter-layer drift gating (exact only at 1L). */
        attribute gdnLayers        : Integer = 30;
        attribute gqaLayers        : Integer = 10;
        attribute totalLayers      : Integer = 40;
        attribute singleLayerDrift : Integer = 0;
        attribute maxDriftBps      : Integer = 10000;
        attribute defaultTauBps    : Integer = 1500;

        require constraint {
            gdnLayers + gqaLayers == totalLayers and
            gdnLayers == 3 * gqaLayers and
            singleLayerDrift == 0 and
            defaultTauBps <= maxDriftBps
        }
    }

    calc def Audit {
        return ok : Boolean =
            (1 * 128 >= 128) and (0 * 128 < 128) and
            (2 * 16 >= 32) and (1 * 16 < 32) and
            (1 + 16 * (2 * 128 + 128) == 6145) and
            (6145 * 5 < 32768) and
            (1 + 85 * (2 * 128 + 128) < 32768) and
            (1 + 86 * (2 * 128 + 128) > 32768) and
            (2 * 63 < 128) and
            (42 + 4294967296 != 42) and
            (32 * (128 * 128 + 128 * 128) + 32 * (2 * 128) * 4 == 1081344) and
            (1081344 * 3 < 4194304) and
            (30 + 10 == 40) and
            (30 == 3 * 10);
    }
}
