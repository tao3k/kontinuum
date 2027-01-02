// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Positive safety + 5 red-team negative mutants for:
//   - Worker I/O lane completion-post and teardown fault accounting,
//   - Race-cancel loser wakeup fault isolation,
//   - Ordered multi-stage ensemble teardown progression through faults,
//   - Lock-free atomic fetch-add RPC sequence uniqueness,
//   - Eager static POO prototype materialization.

module ConcurrencyLaneFaultAccountingAndAtomicRpcSequencingNegativeMutants {
  pure val MAX_TEARDOWN_STAGE = 6

  var ioSubmitted: int
  var ioCompleted: int
  var ioRejected: int
  var ioInFlight: int
  var ioClosing: bool
  var ioCompletionFaults: int
  var ioObservedPostFaults: int
  var ioTeardownFaults: int
  var supLifecycleFaults: int
  var wakeSent: int
  var wakeFaults: int
  var wakeObservedFaults: int
  var remainingLosers: int
  var wakeAbortedEarly: bool
  var ensembleTeardownStage: int
  var ensembleTeardownFaults: int
  var ensembleTeardownSkipped: bool
  var nextRpcSeq: int
  var issuedRpcSeqs: Set[int]
  var duplicateRpcSeqIssued: bool
  var protoMaterialized: bool

  action init = all {
    ioSubmitted' = 0,
    ioCompleted' = 0,
    ioRejected' = 0,
    ioInFlight' = 0,
    ioClosing' = false,
    ioCompletionFaults' = 0,
    ioObservedPostFaults' = 0,
    ioTeardownFaults' = 0,
    supLifecycleFaults' = 0,
    wakeSent' = 0,
    wakeFaults' = 0,
    wakeObservedFaults' = 0,
    remainingLosers' = 0,
    wakeAbortedEarly' = false,
    ensembleTeardownStage' = 0,
    ensembleTeardownFaults' = 0,
    ensembleTeardownSkipped' = false,
    nextRpcSeq' = 1000,
    issuedRpcSeqs' = Set(),
    duplicateRpcSeqIssued' = false,
    protoMaterialized' = true,
  }

  action ioAdmit = all {
    not(ioClosing),
    ioSubmitted' = ioSubmitted + 1,
    ioInFlight' = ioInFlight + 1,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  action ioComplete(postFailed: bool): bool = all {
    ioInFlight > 0,
    ioSubmitted' = ioSubmitted,
    ioInFlight' = ioInFlight - 1,
    ioCompleted' = ioCompleted + 1,
    ioRejected' = ioRejected,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults + (if (postFailed) 1 else 0),
    ioObservedPostFaults' = ioObservedPostFaults + (if (postFailed) 1 else 0),
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  action ioRejectClosed(postFailed: bool): bool = all {
    ioSubmitted' = ioSubmitted + 1,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected + 1,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults + (if (postFailed) 1 else 0),
    ioObservedPostFaults' = ioObservedPostFaults + (if (postFailed) 1 else 0),
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  action ioTeardown(faulted: bool): bool = all {
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = true,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults + (if (faulted) 1 else 0),
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  action registerLoser = all {
    remainingLosers < 8,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers + 1,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  action wakeNextLoser(faulted: bool): bool = all {
    remainingLosers > 0,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent + (if (faulted) 0 else 1),
    wakeFaults' = wakeFaults + (if (faulted) 1 else 0),
    wakeObservedFaults' = wakeObservedFaults + (if (faulted) 1 else 0),
    remainingLosers' = remainingLosers - 1,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  action ensembleTeardownNext(faulted: bool): bool = all {
    ensembleTeardownStage < MAX_TEARDOWN_STAGE,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage + 1,
    ensembleTeardownFaults' = ensembleTeardownFaults + (if (faulted) 1 else 0),
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  action atomicIssueRpcSeq = all {
    protoMaterialized,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq + 1,
    issuedRpcSeqs' = issuedRpcSeqs.union(Set(nextRpcSeq)),
    duplicateRpcSeqIssued' = (duplicateRpcSeqIssued or issuedRpcSeqs.contains(nextRpcSeq)),
    protoMaterialized' = protoMaterialized,
  }

  action step = any {
    ioAdmit,
    ioComplete(false),
    ioComplete(true),
    ioRejectClosed(false),
    ioRejectClosed(true),
    ioTeardown(false),
    ioTeardown(true),
    registerLoser,
    wakeNextLoser(false),
    wakeNextLoser(true),
    ensembleTeardownNext(false),
    ensembleTeardownNext(true),
    atomicIssueRpcSeq,
  }

  // --- Negative Mutant 1: Silent completion-post fault drop (unaccounted catch) ---
  action mutSilentCompletionFault = all {
    ioSubmitted' = ioSubmitted + 1,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected + 1,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults, // BUG: dropped fault!
    ioObservedPostFaults' = ioObservedPostFaults + 1,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  // --- Negative Mutant 2: Silent wakeup fault drop / early abort losing remaining losers ---
  action mutSilentWakeFaultOrAbort = all {
    remainingLosers > 0,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults, // BUG: dropped wake fault!
    wakeObservedFaults' = wakeObservedFaults + 1,
    remainingLosers' = 0,
    wakeAbortedEarly' = true,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  // --- Negative Mutant 3: Non-atomic unbox/set-box! lost-update RPC sequence collision ---
  action mutNonAtomicDuplicateRpcSeq = all {
    issuedRpcSeqs.size() > 0,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq, // BUG: stale seq re-issued!
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = true,
    protoMaterialized' = protoMaterialized,
  }

  // --- Negative Mutant 4: Aborted / skipped ensemble teardown on stage fault ---
  action mutAbortedEnsembleTeardown = all {
    ensembleTeardownStage < MAX_TEARDOWN_STAGE,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = MAX_TEARDOWN_STAGE,
    ensembleTeardownFaults' = ensembleTeardownFaults + 1,
    ensembleTeardownSkipped' = true, // BUG: skipped downstream resource close!
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = protoMaterialized,
  }

  // --- Negative Mutant 5: Unmaterialized lazy POO prototype served concurrently ---
  action mutLazyProtoServed = all {
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioInFlight' = ioInFlight,
    ioClosing' = ioClosing,
    ioCompletionFaults' = ioCompletionFaults,
    ioObservedPostFaults' = ioObservedPostFaults,
    ioTeardownFaults' = ioTeardownFaults,
    supLifecycleFaults' = supLifecycleFaults,
    wakeSent' = wakeSent,
    wakeFaults' = wakeFaults,
    wakeObservedFaults' = wakeObservedFaults,
    remainingLosers' = remainingLosers,
    wakeAbortedEarly' = wakeAbortedEarly,
    ensembleTeardownStage' = ensembleTeardownStage,
    ensembleTeardownFaults' = ensembleTeardownFaults,
    ensembleTeardownSkipped' = ensembleTeardownSkipped,
    nextRpcSeq' = nextRpcSeq,
    issuedRpcSeqs' = issuedRpcSeqs,
    duplicateRpcSeqIssued' = duplicateRpcSeqIssued,
    protoMaterialized' = false, // BUG: lazy POO prototype not forced at load!
  }

  action stepMut1 = any { step, mutSilentCompletionFault }
  action stepMut2 = any { step, mutSilentWakeFaultOrAbort }
  action stepMut3 = any { step, mutNonAtomicDuplicateRpcSeq }
  action stepMut4 = any { step, mutAbortedEnsembleTeardown }
  action stepMut5 = any { step, mutLazyProtoServed }

  val InvSafe = and {
    ioCompleted + ioRejected + ioInFlight == ioSubmitted,
    ioCompletionFaults == ioObservedPostFaults,
    wakeFaults == wakeObservedFaults,
    not(wakeAbortedEarly),
    ensembleTeardownStage <= MAX_TEARDOWN_STAGE,
    not(ensembleTeardownSkipped),
    not(duplicateRpcSeqIssued),
    issuedRpcSeqs.forall(s => s < nextRpcSeq),
    protoMaterialized,
  }
}
