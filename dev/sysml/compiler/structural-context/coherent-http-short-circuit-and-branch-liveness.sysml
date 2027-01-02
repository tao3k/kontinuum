// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXI (Wave-14, Defect M23a-M23d):
// Coherent HTTP Short-Circuit Config-Epoch Binding, Dirty-Cone Install Guard,
// Output-Constraint Firewall & Wave-Scoped Speculative Branch Cold-Miss Liveness.

package CoherentHttpShortCircuitAndBranchLiveness {
    private import ScalarValues::*;

    requirement def CoherentServingLeaseContract {
        doc /* REQ-CHBL-1..4: Wave-scoped speculative branch cold-miss liveness,
             * dirty-cone & stale-world-epoch install rejection, semantic vs
             * resource-only config-policy-epoch binding, output-constraint
             * SpecComplete firewall, and single 128B immortal still slab. */
        attribute zeroBranchPoolStarvation : Boolean;
        attribute zeroDirtyInstallPoisons : Boolean;
        attribute zeroConfigStaleHits : Boolean;
        attribute zeroConstraintViolations : Boolean;
        attribute singleStillTelemetrySlab : Boolean;
        require constraint {
            zeroBranchPoolStarvation and
            zeroDirtyInstallPoisons and
            zeroConfigStaleHits and
            zeroConstraintViolations and
            singleStillTelemetrySlab
        }
    }

    part def CoherentServingLeaseGovernor {
        doc /* Zero-C11-FFI Std.Algorithms Engine #29 (+coherent-serving-lease-governor):
             * Pillar-1 128B immortal still u64vector slab governing M8 wave leases,
             * M9 dirty-cone install fences, and M22 semantic config-policy epochs. */
        attribute slabWords : Integer = 16;
        attribute slabBytes : Integer = 128;
        attribute maxSpecBranches : Integer = 8;
        attribute zeroC11Ffi : Boolean = true;
    }

    part def CoherentPostBandwidthHttpPlane {
        doc /* Unified PostBandwidthLiveBridge + EpistemicShortCircuitAdapter +
             * DraftProvider closing Defects M23a-M23d without expanding the
             * sealed 5-route OpenAI HTTP surface. */
        part leaseGovernor : CoherentServingLeaseGovernor;
        attribute sealedRouteCount : Integer = 5;
        attribute zeroGpuWakeupOnHit : Boolean = true;
        attribute zeroDramBytesOnHit : Boolean = true;
    }

    verification def VerifyCoherentHttpShortCircuitAndBranchLiveness {
        subject plane : CoherentPostBandwidthHttpPlane;
        requirement chblContract : CoherentServingLeaseContract;
        attribute leanProofTheorems : Integer = 12;
        attribute quintTraceSteps : Integer = 100000;
        attribute zeroSorry : Boolean = true;
    }
}
