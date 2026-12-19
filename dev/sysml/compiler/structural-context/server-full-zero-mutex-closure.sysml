/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: SysML.Server.ServerFullZeroMutexClosure
 * Feature:   ServerFullZeroMutexClosure
 *
 * Structural and executable SysML v2 contract for complete eleven-plane
 * zero-mutex closure across all `server/*` planes (`REQ-SFZMC-1..6`).
 */

package KontinuumServerFullZeroMutexClosure {
  private import ScalarValues::*;

  requirement <'REQ-SFZMC-1'> WaitFreeRegistryAndKeyIndex {
    doc /* All fallback tables, trace recorders, observer lists, session/tenant
         * registries, mode tables, and audit caches use wait-free
         * `ConcurrentTable` and atomic CAS indices with zero raw mutexes. */
  }

  requirement <'REQ-SFZMC-2'> WaitFreeAtomicOnceSingletons {
    doc /* Lazy singletons, Datalog caches, supervisor handles, and wavefront
         * scorers publish via `atomic-box-compare-and-swap!` with zero
         * steady-state lock acquisition. */
  }

  requirement <'REQ-SFZMC-3'> LockFreeSnapshotAndAtomicTelemetry {
    doc /* Multi-field framing, gateway, vsync, fast-weight, and lifecycle
         * summaries publish immutable snapshots and `AtomicFxBox` counters. */
  }

  requirement <'REQ-SFZMC-4'> CancellableFifoCompletionGateExclusion {
    doc /* Genuine GPU/IO/transaction serial boundaries use the canonical
         * cancellable CLH FIFO `Completion` gate (`max_active <= 1`,
         * SRFI-226 escape safety, wait-abort handoff liveness). */
  }

  requirement <'REQ-SFZMC-5'> ElevenOfElevenServerPlanesZeroMutex {
    doc /* All eleven `server/*` planes maintain `0` executable `make-mutex`
         * calls, `0` `:std/sync/mutex-guard` imports, and `0` production
         * condition variables. */
  }

  requirement <'REQ-SFZMC-6'> StrictLeanQuintVerificationSeparation {
    doc /* Unbounded algebraic invariants are mechanized on `tao3k/lean-poo`
         * (`ServerFullZeroMutexClosureSafety.lean`); bounded multi-Actor
         * interleavings are verified in `server_full_zero_mutex_spec.qnt`. */
  }

  part def ServerFullZeroMutexAudit {
    attribute actorProtocolMutexes      : Integer = 0;
    attribute continuationPlaneMutexes  : Integer = 0;
    attribute emmuKvTieringMutexes      : Integer = 0;
    attribute speculativePlaneMutexes   : Integer = 0;
    attribute delimitedControlMutexes   : Integer = 0;
    attribute computePlaneMutexes       : Integer = 0;
    attribute idwrMeshMutexes           : Integer = 0;
    attribute epistemicPlaneMutexes     : Integer = 0;
    attribute schedulerPlaneMutexes     : Integer = 0;
    attribute httpPlaneMutexes          : Integer = 0;
    attribute deltaStrataMutexes        : Integer = 0;
    attribute fifoGateMaxActive         : Integer = 1;
    attribute mutexGuardImports         : Integer = 0;
    attribute productionCondvars        : Integer = 0;
  }

  calc def Audit {
    in audit : ServerFullZeroMutexAudit;
    return ok : Boolean =
      audit.actorProtocolMutexes == 0 and
      audit.continuationPlaneMutexes == 0 and
      audit.emmuKvTieringMutexes == 0 and
      audit.speculativePlaneMutexes == 0 and
      audit.delimitedControlMutexes == 0 and
      audit.computePlaneMutexes == 0 and
      audit.idwrMeshMutexes == 0 and
      audit.epistemicPlaneMutexes == 0 and
      audit.schedulerPlaneMutexes == 0 and
      audit.httpPlaneMutexes == 0 and
      audit.deltaStrataMutexes == 0 and
      audit.fifoGateMaxActive == 1 and
      audit.mutexGuardImports == 0 and
      audit.productionCondvars == 0;
  }
}
