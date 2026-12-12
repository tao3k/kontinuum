// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/actor-protocol
// Feature:   actor-protocol-sync-convergence
//
// Structural SysML v2 requirements for Kontinuum's `server/actor-protocol/`
// zero-raw-mutex convergence onto native `:std/sync/{atomic,completion,mutex-guard,threads}`
// (bringing all 11 residual raw-mutex files across `server/actor-protocol/` from
// 61 raw mutex ops to strictly zero, alongside the zero-raw-mutex foundational stack).

package KontinuumActorProtocolSyncConvergence {
  private import ScalarValues::*;

  requirement def MeshActorCompletionAndDetachedGroupReq {
    doc /* REQ-APSC-1: `server/actor-protocol/idwr-mesh-actor.ss` MUST replace its
           hand-rolled mutex/condvar `%make-reply-cell` with native lock-free
           one-shot `:std/sync/completion` (`completion-try-post!`,
           `completion-try-error!`, `completion-wait!`), converge queue push, pop,
           and same-scope/same-domain coalescing onto `:std/sync/mutex-guard`
           (`with-owned-mutex-wait`, `%cv-wait-relock!`, `%cv-signal!`), spawn the
           persistent mesh Actor in a detached `:std/sync/threads` thread group so
           enclosing `with-nursery` exit cannot terminate it, drain pending waiter
           completions on stop/exit, and allocate clang temp nonces via wait-free
           `:std/sync/atomic` `atomic-fxbox+/fetch!`. */
  }

  requirement def AscentWaitFreeDclAndCdclSnapshotReq {
    doc /* REQ-APSC-2: `server/actor-protocol/idwr-ascent-mesh.ss` MUST eliminate
           unsynchronized bare-`set!` double-checked locking on `%dred-prog`,
           `%cdcl-prog`, and `%tx-dag-prog` using wait-free `:std/sync/atomic`
           `atomic-box` (`acquire`/`release`) publication plus
           `with-owned-mutex-wait` build serialization, and MUST upgrade
           `cdcl-clause-store` to wait-free `acquire` immutable snapshot reads
           (`cdcl-store-conflicts`, `cdcl-store-count`) with continuation-safe
           `with-owned-mutex-wait` deduplicating writes. */
  }

  requirement def PeerTxAndSlabStageOwnedCondvarGuardReq {
    doc /* REQ-APSC-3: `server/actor-protocol/ensemble-peer-tx.ss` MUST remove its
           custom `%with-tx-mu` wrapper and converge Dekker sleep/wake and
           exact-once `tx-inflight == 0` close drain onto native
           `:std/sync/mutex-guard` (`with-owned-mutex-wait`, `%cv-wait-relock!`,
           `%cv-signal!`, `%cv-broadcast!`) with detached thread-group Actor
           ownership; `server/actor-protocol/pd-slab-stage.ss` MUST replace raw
           unguarded timed mutex/condvar waits in `pd-slab-stage-take!` with
           `with-owned-mutex-wait` + `%cv-wait-relock!` so timeout, interrupt, or
           `call/cc` escape never leaks `e.mu` or orphans staged slabs. */
  }

  requirement def SemanticRepairEscapeSafeCompletionReq {
    doc /* REQ-APSC-4: `server/actor-protocol/semantic-repair-actor.ss` MUST
           replace all raw scheduler wakeup locks (`vm-unregister-active!`,
           `enqueue-scheduler-exclusive!`, `enqueue-scheduler-wave-quantum!`)
           with native `with-owned-mutex-wait` + `%cv-signal!`/`%cv-broadcast!`,
           and MUST guard drained exclusive/wave thunk execution with
           `unwind-protect` completion error posting so a `call/cc` or delimited
           prompt escape never deadlocks callers in `completion-wait!`. */
  }

  requirement def ActorProtocolPlaneZeroRawMutexClosureReq {
    doc /* REQ-APSC-5: All six remaining temp-nonce files in
           `server/actor-protocol/` (`idwr-actor-amb.ss`, `idwr-nested-triplane.ss`,
           `idwr-formal-oracles.ss`, `idwr-scheme-emmu-scope.ss`,
           `idwr-triplane-tx.ss`, `idwr-markov-moe-mesh.ss`) MUST converge onto
           wait-free `:std/sync/atomic` `atomic-fxbox+/fetch!`, achieving strictly
           zero raw `mutex-lock!` and zero raw `mutex-unlock!` across the entire
           `server/actor-protocol/` tree with zero custom fan-out wrapper layer. */
  }

  requirement def SplitLeanPooAndQuintActorProtocolVerificationReq {
    doc /* REQ-APSC-6: Unbounded C3 sync precedence, typed RecordDescription
           frames, arbitrary-depth Patch/Obligation invariance, SharedCellRefinement
           single-build DCL refinement, CDCL `List.Nodup` monotonicity and
           `ComponentPublication.installChecked` permanence, coalescing domain
           homogeneity, global nonce injectivity, and plane-wide zero-raw-mutex
           closure MUST be mechanized in Lean 4 on `tao3k/lean-poo`, strictly
           separated from bounded multi-actor concurrent interleavings in Quint. */
  }

  part def ActorProtocolSyncConvergenceArchitecture {
    attribute namespace : String = "server/actor-protocol";
    attribute feature   : String = "actor-protocol-sync-convergence";
    attribute leanSpec  : String = "dev/proofs/lean/ActorProtocolSyncConvergenceSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/actor_protocol_sync_convergence_spec.qnt";
    attribute implRoot  : String = "server/actor-protocol/";
    attribute planeRawMutexLocks : Integer = 0;
    attribute planeRawMutexUnlocks : Integer = 0;
    attribute customFanoutWrapperLayers : Integer = 0;
    attribute convergedFiles : Integer = 11;
    attribute waitFreeAtomicDclCaches : Integer = 3;
    attribute waitFreeAtomicNonceProducers : Integer = 7;
  }

  part actorProtocolSubstrate : ActorProtocolSyncConvergenceArchitecture;

  requirement reqApscMeshCompletion    : MeshActorCompletionAndDetachedGroupReq;
  requirement reqApscAscentDclCdcl     : AscentWaitFreeDclAndCdclSnapshotReq;
  requirement reqApscPeerTxSlabCvGuard : PeerTxAndSlabStageOwnedCondvarGuardReq;
  requirement reqApscRepairEscapeCompl : SemanticRepairEscapeSafeCompletionReq;
  requirement reqApscPlaneZeroRawMutex : ActorProtocolPlaneZeroRawMutexClosureReq;
  requirement reqApscSplitFormalProofs : SplitLeanPooAndQuintActorProtocolVerificationReq;

  satisfy reqApscMeshCompletion    by actorProtocolSubstrate;
  satisfy reqApscAscentDclCdcl     by actorProtocolSubstrate;
  satisfy reqApscPeerTxSlabCvGuard by actorProtocolSubstrate;
  satisfy reqApscRepairEscapeCompl by actorProtocolSubstrate;
  satisfy reqApscPlaneZeroRawMutex by actorProtocolSubstrate;
  satisfy reqApscSplitFormalProofs by actorProtocolSubstrate;
}
