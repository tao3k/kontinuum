// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Active-Subspace Sparse LM-Head, In-Loop Relational
// Pruning & SRFI-226 Multi-Shot Continuation Wavefront (`ADR-0121`, `REQ-SUBW-1..5`).

package KontinuumSubspaceLmHeadWavefront {
    public import ScalarValues::*;

    requirement <'REQ-SUBW-1'> PreGemvActiveSubspaceIntersection {
        doc /* Narrow vocabulary via syntax, AST scope, deny-list ACL, and relational
             * predicates BEFORE launching Q6_K LM-Head GEMV. Reject empty intersection
             * fail-closed (HTTP 422, 0 weight rows loaded). */
        attribute qwenVocabSize     : Integer = 151665;
        attribute qwenHiddenDim     : Integer = 2048;
        attribute q6kSuperblockBytes : Integer = 210;
        attribute qwenRowBytes      : Integer = 1680;
        attribute activeCands       : Integer = 128;
        attribute denseWeightBytes  : Integer = 254797200;
        attribute sparseWeightBytes : Integer = 215040;
        attribute emptyRejectHttp   : Integer = 422;
        attribute newCLines         : Integer = 0;

        require constraint {
            qwenRowBytes * 256 == qwenHiddenDim * q6kSuperblockBytes and
            denseWeightBytes == qwenVocabSize * qwenRowBytes and
            sparseWeightBytes == activeCands * qwenRowBytes and
            sparseWeightBytes * 1000 < denseWeightBytes and
            emptyRejectHttp == 422 and
            newCLines == 0
        }
    }

    requirement <'REQ-SUBW-2'> SparseQ6kAndLoRaCanonicalTopK {
        doc /* Execute ADR-0093 fused RMSNorm->Q8_0 and sparse Q6_K rows strictly on
             * |C| candidates with exact 64-bit tenant-isolated sparse LoRA overlay
             * and deterministic smaller-token-id tie breaking (1W == NW 0-ULP). */
        attribute gemmaVocabSize    : Integer = 262144;
        attribute gemmaHiddenDim    : Integer = 3840;
        attribute gemmaRowBytes     : Integer = 3150;
        attribute activeCands       : Integer = 128;
        attribute lowTenant         : Integer = 42;
        attribute u32Modulus        : Integer = 4294967296;
        attribute hiTenant          : Integer = 4294967338;
        attribute rejectTenantHttp  : Integer = 403;

        require constraint {
            gemmaRowBytes * 256 == gemmaHiddenDim * 210 and
            activeCands * gemmaRowBytes * 2000 < gemmaVocabSize * gemmaRowBytes and
            hiTenant == lowTenant + u32Modulus and
            hiTenant != lowTenant and
            rejectTenantHttp == 403
        }
    }

    requirement <'REQ-SUBW-3'> UnionCoalescedBranchWavefront {
        doc /* Coalesce W in [1, 16] concurrent branches into one deduplicated ascending
             * union U = union_b C_b so Q6_K rows load once per wavefront while each
             * branch only scores tokens belonging to its own legal subspace C_b. */
        attribute minWaveWidth : Integer = 1;
        attribute maxWaveWidth : Integer = 16;
        attribute sampleW      : Integer = 8;
        attribute perBranchC   : Integer = 32;
        attribute sumBranchC   : Integer = 256;
        attribute unionC       : Integer = 96;

        require constraint {
            sampleW >= minWaveWidth and sampleW <= maxWaveWidth and
            sumBranchC == sampleW * perBranchC and
            unionC <= sumBranchC and
            unionC >= perBranchC
        }
    }

    requirement <'REQ-SUBW-4'> MultiShotContinuationOraclePruning {
        doc /* Fork W isolated SRFI-226 continuations via fork-effect-k!, verify each
             * candidate through conjunctive multi-oracle relational/logic predicates
             * (empty oracle list fails closed), and reject total prune with HTTP 422. */
        attribute emptyOracleAdmits : Integer = 0;
        attribute totalPruneHttp    : Integer = 422;
        attribute maxForkWidth      : Integer = 16;

        require constraint {
            emptyOracleAdmits == 0 and
            totalPruneHttp == 422 and
            maxForkWidth == 16
        }
    }

    requirement <'REQ-SUBW-5'> ZeroRollbackGdnWavefrontCommit {
        doc /* Evaluate all speculative drafts against read-only immutable GDN state
             * S_0 (zero COW rollback copy). Commit len = 0 (0-ULP) on total prune,
             * 403, or commit=false; commit len = k in [1, T] only on verified winner. */
        attribute maxGdnChunk       : Integer = 32;
        attribute cowCopyBytes      : Integer = 0;
        attribute prunedCommitLen   : Integer = 0;
        attribute readonlyCommitLen : Integer = 0;

        require constraint {
            maxGdnChunk == 32 and
            cowCopyBytes == 0 and
            prunedCommitLen == 0 and
            readonlyCommitLen == 0
        }
    }

    calc def Audit {
        return ok : Boolean =
            (1680 * 256 == 2048 * 210) and
            (151665 * 1680 == 254797200) and
            (128 * 1680 == 215040) and
            (215040 * 1000 < 254797200) and
            (3150 * 256 == 3840 * 210) and
            (128 * 3150 * 2000 < 262144 * 3150) and
            (42 + 4294967296 != 42) and
            (8 >= 1) and (8 <= 16) and
            (96 <= 8 * 32) and
            (0 == 0) and (422 == 422) and (32 == 32);
    }
}
