// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: compiler/server-control-planes
// Feature:   compiler-control-plane-sync-convergence
//
// Structural SysML v2 requirements for Kontinuum's five-tree zero-raw-mutex
// convergence across `compiler/`, `server/scheduler-plane/features/continuation-session/`,
// `server/http-plane/features/delimited-gateway/`, `server/actor-protocol/features/epistemic-control/`, and
// `server/scheduler-plane/` (all 15 residual raw-mutex files, 53 raw ops -> 0)
// directly onto native `:std/sync/{atomic,mutex-guard,completion}`.

package KontinuumCompilerControlPlaneSyncConvergence {
  private import ScalarValues::*;

  requirement def LiveEvolutionAtomicHandleAndOwnedAdmissionReq {
    doc /* REQ-CCMS-1: `compiler/evolution/objects.ss` MUST replace all raw
           `mutex-lock!`/`mutex-unlock!` calls in `admit-candidate-envelope!` and
           `epoch-store-recreate-worker!` with native `:std/sync/mutex-guard`
           `with-owned-mutex-wait` so solver faults or continuation escapes never
           leak `s.publish-mutex`, and MUST store `current-handle` in a wait-free
           `:std/sync/atomic` `atomic-box` published with `release` ordering
           before advancing `epoch-counter` so `epoch-store-current` (`acquire`)
           never observes a stale handle for an advanced epoch. */
  }

  requirement def WaitFreeDatalogDclAndContinuationEscapeSafetyReq {
    doc /* REQ-CCMS-2: `compiler/stratum-graph-kv/ascent-engine.ss`,
           `server/scheduler-plane/features/continuation-session/continuation-demand-ascent.ss`, and
           `server/http-plane/features/delimited-gateway/ascent-workflow-planner.ss` MUST replace all
           four unsynchronized bare-`set!` Datalog program caches
           (`%live-c4-datalog-prog`, `%cont-ascent-prog`, `%wf-sched-prog`,
           `%wf-front-prog`) with `:std/sync/atomic` `atomic-box` (`acquire`/`release`)
           plus `with-owned-mutex-wait`, eliminating the `with-catch` continuation-
           escape mutex leak in `continuation-demand-ascent.ss` and converging
           `%live-c4-memo-tbl` onto `with-owned-mutex-wait`. */
  }

  requirement def FastWeightCasOrInvalidationAndSnapshotReq {
    doc /* REQ-CCMS-3: `server/actor-protocol/features/epistemic-control/symbolic-fastweight-store.ss` MUST
           replace its non-atomic read-OR-store on `inv-cone-box` with an atomic
           CAS-OR loop (`atomic-fxbox-compare-and-swap!` `acquire-release`) so
           concurrent cone invalidators never drop bits, MUST publish immutable
           rule vectors via `:std/sync/atomic` `atomic-box` (`acquire`/`release`),
           and MUST guard `st.write-mu` via native `with-owned-mutex-wait`. */
  }

  requirement def ModeSelectorTableAndCondvarOwnedGuardReq {
    doc /* REQ-CCMS-4: `server/scheduler-plane/features/speculative-cascade/mode-selector.ss` MUST serialize
           `get-req-mode-state!`, `cleanup-req-mode-state!`, and
           `reset-mode-selector-stats!` consistently under native
           `with-owned-mutex-wait` (eliminating unlocked concurrent hash-table
           mutation); `server/actor-protocol/features/epistemic-control/multi-choice.ss` and
           `server/scheduler-plane/serve-types.ss` MUST converge queue enqueue
           and condvar wakeups onto `with-owned-mutex-wait` + `%cv-signal!` /
           `%cv-broadcast!`; `server/actor-protocol/features/epistemic-control/dfa-tools.ss` and
           `server/http-plane/features/delimited-gateway/http-sse.ss` MUST guard DFA cache ownership
           transfer and admission serialization via `with-owned-mutex-wait`. */
  }

  requirement def FiveTreeZeroRawMutexAndWaitFreeNonceClosureReq {
    doc /* REQ-CCMS-5: `server/http-plane/features/delimited-gateway/dag-auto-merge.ss`,
           `server/http-plane/features/delimited-gateway/checkpoint.ss`, and
           `server/scheduler-plane/pareto-kdt-governor.ss` MUST allocate atomic
           temp-file nonces via wait-free `:std/sync/atomic` `atomic-fxbox+/fetch!`;
           custom raw lock macros in `pareto-kdt-governor.ss`,
           `epistemic-execution-backbone.ss`, and `post-bandwidth-bridge-state.ss`
           MUST converge directly onto native `with-owned-mutex-wait`, achieving
           strictly zero raw `mutex-lock!` and zero raw `mutex-unlock!` across
           all five trees (`compiler/`, `server/scheduler-plane/features/continuation-session/`,
           `server/http-plane/features/delimited-gateway/`, `server/actor-protocol/features/epistemic-control/`, and
           `server/scheduler-plane/`). */
  }

  requirement def SplitLeanPooAndQuintControlPlaneVerificationReq {
    doc /* REQ-CCMS-6: Unbounded C3 sync precedence, typed RecordDescription
           frames, arbitrary-depth Patch/Obligation invariance, SharedCellRefinement
           single-build DCL refinement, epoch release-before-counter ordering,
           ComponentPublication permanence, unbounded CAS-OR cone-mask lattice
           losslessness, bounded DFA exact-once ownership partitioning, global
           nonce injectivity, and five-tree zero-raw-mutex closure MUST be
           mechanized in Lean 4 on `tao3k/lean-poo`, strictly separated from
           bounded multi-actor concurrent interleavings in Quint. */
  }

  part def CompilerControlPlaneSyncArchitecture {
    attribute namespace : String = "compiler/server-control-planes";
    attribute feature   : String = "compiler-control-plane-sync-convergence";
    attribute leanSpec  : String = "dev/proofs/lean/CompilerControlPlaneSyncSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/compiler_control_plane_sync_spec.qnt";
    attribute fiveTreeRawMutexLocks : Integer = 0;
    attribute fiveTreeRawMutexUnlocks : Integer = 0;
    attribute customFanoutWrapperLayers : Integer = 0;
    attribute convergedFiles : Integer = 15;
    attribute waitFreeAtomicDclCaches : Integer = 4;
    attribute waitFreeAtomicNonceProducers : Integer = 3;
  }

  part compilerControlPlaneSubstrate : CompilerControlPlaneSyncArchitecture;

  requirement reqCcmsLiveEvoAtomic      : LiveEvolutionAtomicHandleAndOwnedAdmissionReq;
  requirement reqCcmsDatalogDclEscape   : WaitFreeDatalogDclAndContinuationEscapeSafetyReq;
  requirement reqCcmsFastWeightCasOr    : FastWeightCasOrInvalidationAndSnapshotReq;
  requirement reqCcmsModeCondvarGuard   : ModeSelectorTableAndCondvarOwnedGuardReq;
  requirement reqCcmsFiveTreeClosure    : FiveTreeZeroRawMutexAndWaitFreeNonceClosureReq;
  requirement reqCcmsSplitFormalProofs  : SplitLeanPooAndQuintControlPlaneVerificationReq;

  satisfy reqCcmsLiveEvoAtomic     by compilerControlPlaneSubstrate;
  satisfy reqCcmsDatalogDclEscape  by compilerControlPlaneSubstrate;
  satisfy reqCcmsFastWeightCasOr   by compilerControlPlaneSubstrate;
  satisfy reqCcmsModeCondvarGuard  by compilerControlPlaneSubstrate;
  satisfy reqCcmsFiveTreeClosure   by compilerControlPlaneSubstrate;
  satisfy reqCcmsSplitFormalProofs by compilerControlPlaneSubstrate;
}
