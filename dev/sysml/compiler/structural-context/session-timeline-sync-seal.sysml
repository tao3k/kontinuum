/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: Kontinuum.Server.DelimitedControl.SessionTimeline
 * Feature: Modular Session Timeline DAG Store onto Native Gerbil std/sync/mutex-guard & std/sync/atomic, Optimistic Head-CAS TOCTOU Firewall, Field-Bound Continuation Cut Seals, Atomic Nonce Persistence & Closed Lifecycle
 */

package KontinuumSessionTimelineSyncSeal {
  private import ScalarValues::*;

  part def SessionTimelineDagAlgebra {
    attribute activeTurns : Integer;
    attribute branchCount : Integer;
    attribute duplicateTurns : Integer;
    attribute clobberedBranches : Integer;
    attribute tamperAdmissions : Integer;
  }

  part def SessionTimelinePersistenceLayer {
    attribute atomicTmpNonce : Integer;
    attribute diskSaves : Integer;
    attribute diskLoads : Integer;
    attribute sealRejections : Integer;
  }

  part def SessionTimelineConcurrentStore {
    part dagAlgebra : SessionTimelineDagAlgebra;
    part persistence : SessionTimelinePersistenceLayer;
    attribute closed : Boolean;
    attribute mutexHeld : Boolean;
    attribute headRevision : Integer;
    attribute commits : Integer;
    attribute toctouConflicts : Integer;
    attribute postCloseOps : Integer;
  }

  requirement def <'REQ-STSL-1'> NativeMutexGuardAndAtomicNonceRequirement {
    doc /* All session-timeline store critical sections MUST converge directly onto Gerbil native std/sync/mutex-guard (zero raw mutex-lock! sites), and disk persistence temp-file sequencing MUST use wait-free native std/sync/atomic fetch-add. */
  }

  requirement def <'REQ-STSL-2'> OptimisticHeadCasToctouFirewallRequirement {
    doc /* Step, rewind, branch, and merge operations MUST verify pre-decode head signatures and branch non-existence under lock at commit time, failing closed on concurrent divergence with zero duplicate turn indices and zero clobbered branches. */
  }

  requirement def <'REQ-STSL-3'> FieldBoundContinuationCutSealRequirement {
    doc /* Every continuation cut seal check MUST bind all eight sealed tuple fields (version, slot, cursor_tok, tokens, turn_idx, ple_lookups, cert_hash, seed) to the exact top-level alist values before verifying the FNV-1a seal. */
  }

  requirement def <'REQ-STSL-4'> ContiguousTurnAndUniqueBranchIntegrityRequirement {
    doc /* Branch histories accepted on disk save/load or replacement MUST satisfy strictly descending contiguous turn indices (n..1), unique non-empty branch names, and a valid active branch pointer. */
  }

  requirement def <'REQ-STSL-5'> ExactOnceClosedStoreLifecycleRequirement {
    doc /* Closing a SessionTimelineStore MUST be exact-once via native std/sync/atomic CAS, and all mutating or loading operations MUST reject cleanly once closed. */
  }

  requirement def <'REQ-STSL-6'> ModularArchitectureAndTrackedEngineRequirement {
    doc /* The monolithic session-timeline module MUST split into single-responsibility < 600-line modules (session-timeline-dag, session-timeline-persistence, session-timeline-store, session-timeline) registered in build.ss/objects.ss and exposing tracked CLOS-MOP and Std.Pipelines contracts. */
  }

  constraint def SessionTimelineSafetyEnvelope {
    in mutexHeld : Boolean;
    in branchCount : Integer;
    in duplicateTurns : Integer;
    in clobberedBranches : Integer;
    in tamperAdmissions : Integer;
    in postCloseOps : Integer;
    in commits : Integer;
    in headRevision : Integer;
    in atomicTmpNonce : Integer;
    in diskSaves : Integer;

    not mutexHeld and
    branchCount >= 1 and
    duplicateTurns == 0 and
    clobberedBranches == 0 and
    tamperAdmissions == 0 and
    postCloseOps == 0 and
    commits <= headRevision and
    atomicTmpNonce == diskSaves
  }
}
