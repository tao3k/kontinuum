// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalAtomicCellZeroRawBoxSafety {
  private import ScalarValues::*;

  part def DagEffectsAtomicTelemetryCell {
    doc /* Atomic-box telemetry cells for DAG branch verification, pruning, audit logging, and low-confidence merge aborts in runtime/continuation/features/dag-effects/effects.ss. */
    attribute verifiedCount : Integer;
    attribute prunedCount : Integer;
    attribute abortCount : Integer;
  }

  part def AuxThunkTakeOnceCell {
    doc /* Acquire-release atomic-box-swap! cell in runtime/wavefront/continuation-batch.ss guaranteeing at-most-once execution of the auxiliary decode wave thunk. */
    attribute armed : Boolean;
    attribute executions : Integer;
  }

  part def SeededRngAndBranchAtomicCell {
    doc /* Atomic-box SplitMix64 RNG progression cell in runtime/inference-engine/dtype-bridge.ss and atomic children-box branch counter in server/http-plane/features/cluster-gateway/standard-serving-routes.ss and state-handoff-routes.ss. */
    attribute rngCalls : Integer;
    attribute rngZeroSkipped : Integer;
    attribute childrenBranches : Integer;
  }

  requirement def GlobalZeroRawBoxReq {
    doc /* Zero raw Scheme box, unbox, set-box!, box?, or :box type annotations remain anywhere across all eight production planes. */
    attribute prodRawBoxCreations : Integer = 0;
    attribute prodRawBoxReads : Integer = 0;
    attribute prodRawBoxWrites : Integer = 0;
    attribute prodRawBoxPredicates : Integer = 0;
  }

  part globalAtomicZeroRawBoxPlane {
    part dagTelemetry : DagEffectsAtomicTelemetryCell;
    part auxTakeOnce : AuxThunkTakeOnceCell;
    part rngAndBranch : SeededRngAndBranchAtomicCell;
    satisfy requirement : GlobalZeroRawBoxReq;
  }
}
