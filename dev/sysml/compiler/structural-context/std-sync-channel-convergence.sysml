// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Std.SyncChannelConvergence
// Feature:   StdSyncChannelConvergence
//
// Structural SysML v2 requirements for Kontinuum's standard-library
// zero-raw-mutex convergence, lock-free overlap Actor channel/completion
// protocol, and wait-free atomic protocol-bundle snapshot registry across
// `std/algorithms/` and `std/contracts/` (bringing the entire non-server
// foundational stack — `engine/`, `profiles/`, `runtime/`, and `std/` — to
// strictly zero raw `mutex-lock!` and `mutex-unlock!` calls).

package StdSyncChannelConvergence {
  private import ScalarValues::*;

  requirement def LockFreeOverlapChannelCompletionReq {
    doc /* REQ-SSCC-1: `std/algorithms/latent-micro-propagator.ss` MUST replace
           its hand-rolled raw mutex and dual condition-variable overlap loop
           with native `:std/sync/channel` (FIFO request queue), per-handle
           one-shot `:std/sync/completion` (`completion-try-post!` /
           `completion-try-error!` / `completion-wait!`), and
           `with-owned-mutex-wait` lifecycle serialization so worker proposal
           exceptions or continuation escapes never deadlock joiners, pipelined
           launches never alias results, and closing drains all queued handles. */
  }

  requirement def WaitFreeProtocolBundleSnapshotReq {
    doc /* REQ-SSCC-2: `std/contracts/protocols.ss` MUST replace raw
           `mutex-lock!` + continuation-unsafe `with-catch` in
           `activate-contract-bundle-once!` and locked reads in
           `contract-bundle-activated?` with an immutable `:std/sync/atomic`
           `atomic-box` snapshot (`acquire`/`release`) plus escape-safe
           `with-owned-mutex-wait` write serialization, guaranteeing wait-free
           reads, fail-closed idempotent activation, and zero lock leaks on
           `call/cc` escape. */
  }

  requirement def UnconditionalAtomicTlbSeqlockReq {
    doc /* REQ-SSCC-3: `std/algorithms/epistemic-tlb-slab.ss` MUST import
           native `:std/sync/atomic` unconditionally for `atomic-fxbox` seqlock
           cells and remove the legacy raw-mutex `%FallbackSeqCell` fallback. */
  }

  requirement def WaitFreePackstoreNonceAndOwnedGuardsReq {
    doc /* REQ-SSCC-4: `std/algorithms/epistemic-slab-packstore.ss` and
           `std/algorithms/content-packstore.ss` MUST allocate temp-file nonces
           via wait-free `:std/sync/atomic` (`atomic-fxbox+/fetch!` with
           acquire-release ordering), and `content-packstore.ss`,
           `epistemic-decision-packstore.ss`, `residency-vm.ss`,
           `epistemic-state-algebra.ss`, and `epistemic-fabric-governor.ss`
           MUST converge all store critical sections directly onto native
           `:std/sync/mutex-guard` (`with-owned-mutex-wait`). */
  }

  requirement def FoundationalStackZeroRawMutexClosureReq {
    doc /* REQ-SSCC-5: Across the entire non-server foundational stack
           (`engine/`, `profiles/`, `runtime/`, and `std/`), static audit MUST
           certify strictly zero raw `mutex-lock!` and zero raw `mutex-unlock!`
           calls with zero custom fan-out wrapper layer. */
  }

  requirement def SplitLeanPooAndQuintStdSyncVerificationReq {
    doc /* REQ-SSCC-6: Unbounded C3 four-tier sync precedence, RecordDescription
           frames, Patch/Obligation stability, bundle snapshot monotonicity and
           `List.Nodup` purity, `ComponentPublication` once-install, FIFO
           completion bijection, and foundational-stack audit closure MUST be
           mechanized in Lean 4 on `tao3k/lean-poo`
           (`StdSyncChannelConvergenceSafety.lean`), while bounded multi-actor
           concurrent interleavings (pipelined fault/escape drain, racing
           bundle activators, store-directory escape unwind) MUST be explored
           separately in Quint (`std_sync_channel_convergence_spec.qnt`). */
  }

  part def StdSyncChannelSubstrate {
    attribute namespace : String = "Std.SyncChannelConvergence";
    attribute feature   : String = "StdSyncChannelConvergence";
    attribute leanSpec  : String = "dev/proofs/lean/StdSyncChannelConvergenceSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/std_sync_channel_convergence_spec.qnt";
    attribute implRoot  : String = "std/";
  }

  part stdSyncSubstrate : StdSyncChannelSubstrate;

  requirement reqSsccOverlapChannel      : LockFreeOverlapChannelCompletionReq;
  requirement reqSsccBundleSnapshot      : WaitFreeProtocolBundleSnapshotReq;
  requirement reqSsccAtomicTlbSeqlock    : UnconditionalAtomicTlbSeqlockReq;
  requirement reqSsccPackstoreGuards     : WaitFreePackstoreNonceAndOwnedGuardsReq;
  requirement reqSsccZeroRawMutexClosure : FoundationalStackZeroRawMutexClosureReq;
  requirement reqSsccSplitFormalProofs   : SplitLeanPooAndQuintStdSyncVerificationReq;

  satisfy reqSsccOverlapChannel      by stdSyncSubstrate;
  satisfy reqSsccBundleSnapshot      by stdSyncSubstrate;
  satisfy reqSsccAtomicTlbSeqlock    by stdSyncSubstrate;
  satisfy reqSsccPackstoreGuards     by stdSyncSubstrate;
  satisfy reqSsccZeroRawMutexClosure by stdSyncSubstrate;
  satisfy reqSsccSplitFormalProofs   by stdSyncSubstrate;
}
