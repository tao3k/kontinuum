// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: KontinuumEmmuKvBranchStealTableLifecycle
// Feature: Structural contract for `runtime/emmu-kv/branch-steal-table.ss`
//          speculative branch-steal lease table lifecycle safety, two-step
//          generation-ceiling headroom, four-domain QSBR pin conservation,
//          exact 44-bit epoch / 32-bit result firewalls, local completion,
//          and exact-once atomic destroy scrub.

package KontinuumEmmuKvBranchStealTableLifecycle {
    private import ScalarValues::*;

    requirement def GenerationHeadroomLivenessReq {
        doc /* Every parked lease enforces gen <= parkMaxGen (65533) and every
               claimed lease enforces gen <= claimMaxGen (65534), guaranteeing
               terminal completion, expiry reclaim, and race cancellation can
               never deadlock at maxGen (65535). */
    }

    requirement def QsbrPinConservationReq {
        doc /* localQsbrPins equals the exact count of PARKED slots across all
               transitions and resets deterministically to 0 on destroy scrub. */
    }

    requirement def EpochAndResultFirewallReq {
        doc /* All epoch inputs enforce exact 44-bit unsigned range [0, 2^44 - 1]
               and all result values enforce exact 32-bit unsigned range
               [0, 2^32 - 1] with zero silent modular wraparound. */
    }

    requirement def LocalResumeCompletionSymmetryReq {
        doc /* Locally resumed slots support symmetric completion with dirty,
               generation, epoch, and unsigned result firewalls matching remote
               result acceptance. */
    }

    requirement def ExactOnceAtomicDestroyReq {
        doc /* Exact-once atomic closed-b fence scrubs all lease words and
               payload arrays, zeroes localQsbrPins, enables wait-free
               destroyed? queries, and blocks all post-destroy mutations. */
    }

    part def BranchStealTableSubsystem {
        attribute maxSlots : Integer = 65536;
        attribute parkMaxGen : Integer = 65533;
        attribute claimMaxGen : Integer = 65534;
        attribute maxGen : Integer = 65535;
        attribute epochBits : Integer = 44;
        attribute zeroFfi : Boolean = true;
        attribute zeroAny : Boolean = true;
        attribute zeroClosureHotPathLocking : Boolean = true;

        satisfy requirement headroomLiveness : GenerationHeadroomLivenessReq;
        satisfy requirement qsbrPinConservation : QsbrPinConservationReq;
        satisfy requirement epochResultFirewall : EpochAndResultFirewallReq;
        satisfy requirement localCompletionSymmetry : LocalResumeCompletionSymmetryReq;
        satisfy requirement exactOnceDestroy : ExactOnceAtomicDestroyReq;
    }

    part def BranchStealTableVerificationAnchor {
        attribute leanProof : String = "dev/proofs/lean/EmmuKvBranchStealTableLifecycleSafety.lean";
        attribute quintSpec : String = "dev/proofs/quint/emmu_kv_branch_steal_table_lifecycle_spec.qnt";
        attribute schemeModule : String = "runtime/emmu-kv/branch-steal-table.ss";
        attribute pbtSuite : String = "t/yanxu/Runtime/emmu-kv-branch-steal-table-lifecycle-pbt-test.ss";
        attribute closEngine : String = "BranchStealTableEngine.";
    }
}
