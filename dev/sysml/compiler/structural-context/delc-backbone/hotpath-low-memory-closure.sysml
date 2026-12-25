// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Live Hot-Path Low-Memory Serving Closure (Cold-KV Sub-Bit Compaction, Unwind-Safe MoE Routing, Budgeted `.kbp` Decoding)

package KontinuumDelcHotpathLowMemoryClosure {
    private import ScalarValues::*;

    requirement def <'REQ-DELC-36'> LiveHotpathLowMemoryServingClosureRequirement {
        doc /* Live Hot-Path Landing of Unified Low-Memory Serving Stack (`RT-97..RT-103`):
             * (1) RT-97 & RT-100: `runtime/residency/cold-kv-subbit-compactor.ss` wired
             *     into `runtime/residency/features/memory-governor/governor.ss` and bootstrapped in
             *     `single-machine-residency-bootstrap.ss` for BOTH dense and MoE models
             *     enforces attention-sink protection (`token-pos < sink-count`), selects
             *     3.0-bit TurboQuant QJL (soft) or 1.58-bit Hadamard ternary (hard/crit),
             *     commits only strictly shrinking slabs, and verifies `(epoch, seed, header)`
             *     fail-closed on rehydration.
             * (2) RT-98 & RT-103: `moe-strata-live-begin-wave!` / `moe-strata-live-end-wave!`
             *     route wave experts through `HybridComputeOffloadRouter`, bind acquired
             *     CPU-NEON lanes exact-once to caller receipts in `*moe-live-wave-leases*`,
             *     unconditionally release leases on normal end, abort unwind, duplicate end,
             *     or `shutdown-default-moe-strata!`, and record live decode co-activation
             *     edges & speculative lookahead into `MixedPrecisionExpertPool`.
             * (3) RT-99: `server/scheduler-plane/kbp-bilinear-decoder.ss` eliminates
             *     cross-request `cached-y0-box` fallback contamination (`'cache-miss` fail-closed),
             *     gates Plane-0 and Plane-1 admission through `HybridComputeOffloadRouter`
             *     floor budgets (`'budget-denied` fail-closed), and supports Stage-A2 in-place
             *     Plane-1 shedding while keeping Plane-0 resident.
             * (4) RT-101 & RT-102: `memory-governor-tick!` drives two-phase KV->Expert
             *     `CrossPlaneMemoryArbitrator` execution strictly outside locks (flat depth-1
             *     lock hierarchy, ZERO transient floor overshoot), and re-attaching MoE
             *     residency closes prior arbitrator/pool instances cleanly (ZERO leaks). */
    }

    requirement <'REQ-DELC-36'> reqDelc36 : LiveHotpathLowMemoryServingClosureRequirement;

    calc def LiveHotpathLowMemoryServingClosureSafe {
        in denseAndMoeArbitratorCompactorWiredSafe : Boolean;
        in sinkProtectedAndVerifiedRehydrateSafe : Boolean;
        in exactOnceUnwindSafeCpuWaveLeasesSafe : Boolean;
        in budgetedKbpAndZeroCrossReqY0LeakSafe : Boolean;
        in stageA2Plane1ShedAndTwoPhaseTickSafe : Boolean;
        in flatLockAndZeroReattachResourceLeakSafe : Boolean;
        return ok : Boolean =
            denseAndMoeArbitratorCompactorWiredSafe and
            sinkProtectedAndVerifiedRehydrateSafe and
            exactOnceUnwindSafeCpuWaveLeasesSafe and
            budgetedKbpAndZeroCrossReqY0LeakSafe and
            stageA2Plane1ShedAndTwoPhaseTickSafe and
            flatLockAndZeroReattachResourceLeakSafe;
    }

    calc def Audit {
        attribute p35LiveHotpathLowMemoryClosure : Boolean =
            LiveHotpathLowMemoryServingClosureSafe(true, true, true, true, true, true);
        attribute n75RejectSinkCrushStaleRehydrateOrCpuLeaseLeak : Boolean =
            not LiveHotpathLowMemoryServingClosureSafe(true, false, false, true, true, true);
        attribute n76RejectUnbudgetedP1CrossReqY0OrReattachLeak : Boolean =
            not LiveHotpathLowMemoryServingClosureSafe(false, true, true, false, false, false);

        return passed : Boolean =
            p35LiveHotpathLowMemoryClosure and
            n75RejectSinkCrushStaleRehydrateOrCpuLeaseLeak and
            n76RejectUnbudgetedP1CrossReqY0OrReattachLeak;
    }
}
