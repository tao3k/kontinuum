// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// SRFI-226 One-Shot Delimited Continuations x SRFI-230 Atomics x Zero-GC Immortal Staging Theory

package KontinuumSrfiOneshotAtomicsZeroGcStaging {
    private import ScalarValues::*;

    requirement def <'REQ-USRF-3'> SrfiOneshotLinearDmaAndZeroGcRequirement {
        doc /* SRFI-226 One-Shot Delimited Continuations x SRFI-230 Memory Orders x Gambit Zero-GC:
             * (1) Fabric fiber suspension MUST use Kontinuum's Zero-GC Metacontinuation Engine
             *     (`std/ops/control-ops.ss`: `##continuation-capture`/`graft`/`return`, 3-6 us, 0 GC),
             *     strictly forbidding Gambit `##continuation-frame` (which triggers ~42 ms STW GC);
             * (2) Every in-flight staging bucket slot MUST be tracked as a linear (`clone-fn = #f`)
             *     `continuation-resource` (`continuation-core.ss`) backed by immortal `##still-copy`
             *     or `MAP_SHARED` memory (0 GC relocation, 0 DMA use-after-move); multi-shot clone
             *     of a fiber holding a live DMA slot MUST fail closed (`continuation-clone-error`);
             * (3) Completion handoff between E-core CQ harvest and timeout/Tree-Race cancelers MUST
             *     linearize via SRFI-230 `acq_rel` CAS over the monotonic 3-state one-shot lattice
             *     `{LIVE=0, CONSUMED=1, MULTISHOT=2}` (`invokeWins == 1`, zero double-resume, SATB
             *     `capturedContRef -> pframeFrozen`), with `FrameQuantumBank` harvest `budget <= 32`. */
    }

    requirement <'REQ-USRF-3'> reqUsrf3 : SrfiOneshotLinearDmaAndZeroGcRequirement;

    calc def SrfiOneshotZeroGcSafe {
        in stwGcTriggeredOnResume : Integer;
        in movableHeapDmaPtrs : Integer;
        in linearSlotCloneBypass : Integer;
        in doubleResumeCount : Integer;
        in satbReclaimWhileAliased : Integer;
        in harvestBudget : Integer;
        return ok : Boolean =
            (stwGcTriggeredOnResume == 0) and
            (movableHeapDmaPtrs == 0) and
            (linearSlotCloneBypass == 0) and
            (doubleResumeCount == 0) and
            (satbReclaimWhileAliased == 0) and
            (harvestBudget > 0) and
            (harvestBudget <= 32);
    }

    calc def Audit {
        attribute pUsrfOneshotSafe : Boolean =
            SrfiOneshotZeroGcSafe(0, 0, 0, 0, 0, 32);
        attribute nUsrfRejectStwGcOrMovableDma : Boolean =
            not SrfiOneshotZeroGcSafe(1, 1, 0, 0, 0, 32);
        attribute nUsrfRejectDoubleResumeOrLinearClone : Boolean =
            not SrfiOneshotZeroGcSafe(0, 0, 1, 1, 1, 32);
        return passed : Boolean =
            pUsrfOneshotSafe and
            nUsrfRejectStwGcOrMovableDma and
            nUsrfRejectDoubleResumeOrLinearClone;
    }
}
