// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Formal Model for Complete Lower-Tier Closure (`std` & `compiler`
// across absolute AND relative imports), CLOS-MOP `contract-and` Capability
// Registration Gate, 5-Slice Orthogonality, Atomic One-Shot Cell Linearity,
// and Rollback KV Conservation (Lean 4 Theorems 62-65).

module lower_tier_state {
  // Architectural tier ranks:
  //   0=std, 1=compiler, 2=profiles, 3=kernel, 4=models, 5=runtime, 6=reasoning, 7=server
  var stdMaxDstRank: int
  var compMaxAbsDstRank: int
  var compMaxRelDstRank: int
  var profMaxDstRank: int
  var kernMaxDstRank: int

  // Five orthogonal compiler capability slices (0=unregistered, >0=provider id)
  var batchExecCap: int
  var bitsetCap: int
  var metalEvalCap: int
  var contCap: int
  var recKvCap: int
  var peerClobbered: bool

  // Fail-closed dispatch, POO predicate & CLOS `contract-and` registration safety
  var unregisteredDispatchOk: bool
  var unregisteredKvPredTrue: bool
  var malformedProviderAdmitted: bool

  // Atomic 3-state one-shot continuation cell (0=live, 1=consumed, 2=multishot)
  var cellState: int
  var illegalDoubleClaim: bool

  // Delimited-continuation rollback KV block conservation
  var liveBlocks: int
  var runComplete: bool
  var leakedOnClose: bool

  def invStdAndCompilerClosed: bool =
    stdMaxDstRank <= 0 and
    compMaxAbsDstRank <= 1 and
    compMaxRelDstRank <= 1 and
    profMaxDstRank <= 4 and
    kernMaxDstRank <= 3

  def invCompilerSliceOrthogonality: bool =
    not(peerClobbered)

  def invFailClosedDispatchAndPred: bool =
    not(unregisteredDispatchOk) and
    not(unregisteredKvPredTrue) and
    not(malformedProviderAdmitted)

  def invOneshotCellLinearity: bool =
    not(illegalDoubleClaim)

  def invRollbackZeroLeak: bool =
    (liveBlocks >= 0) and (not(runComplete) or liveBlocks == 0) and not(leakedOnClose)

  def invAll: bool =
    invStdAndCompilerClosed and
    invCompilerSliceOrthogonality and
    invFailClosedDispatchAndPred and
    invOneshotCellLinearity and
    invRollbackZeroLeak
}

module lower_tier_positive {
  import lower_tier_state.*

  action init = all {
    stdMaxDstRank' = 0,
    compMaxAbsDstRank' = 1,
    compMaxRelDstRank' = 1,
    profMaxDstRank' = 4,
    kernMaxDstRank' = 3,
    batchExecCap' = 0,
    bitsetCap' = 0,
    metalEvalCap' = 0,
    contCap' = 0,
    recKvCap' = 0,
    peerClobbered' = false,
    unregisteredDispatchOk' = false,
    unregisteredKvPredTrue' = false,
    malformedProviderAdmitted' = false,
    cellState' = 0,
    illegalDoubleClaim' = false,
    liveBlocks' = 0,
    runComplete' = false,
    leakedOnClose' = false,
  }

  action regBatchExec(pid: int): bool = all {
    pid > 0,
    batchExecCap' = pid,
    bitsetCap' = bitsetCap,
    metalEvalCap' = metalEvalCap,
    contCap' = contCap,
    recKvCap' = recKvCap,
    peerClobbered' = peerClobbered,
    stdMaxDstRank' = stdMaxDstRank,
    compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank,
    profMaxDstRank' = profMaxDstRank,
    kernMaxDstRank' = kernMaxDstRank,
    unregisteredDispatchOk' = unregisteredDispatchOk,
    unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted,
    cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim,
    liveBlocks' = liveBlocks,
    runComplete' = runComplete,
    leakedOnClose' = leakedOnClose,
  }

  action regRecKv(pid: int): bool = all {
    pid > 0,
    recKvCap' = pid,
    batchExecCap' = batchExecCap,
    bitsetCap' = bitsetCap,
    metalEvalCap' = metalEvalCap,
    contCap' = contCap,
    peerClobbered' = peerClobbered,
    stdMaxDstRank' = stdMaxDstRank,
    compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank,
    profMaxDstRank' = profMaxDstRank,
    kernMaxDstRank' = kernMaxDstRank,
    unregisteredDispatchOk' = unregisteredDispatchOk,
    unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted,
    cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim,
    liveBlocks' = liveBlocks,
    runComplete' = runComplete,
    leakedOnClose' = leakedOnClose,
  }

  action rejectMalformedProvider: bool = all {
    // CLOS `contract-and` gate rejects incomplete prototype; registry snapshot unchanged
    malformedProviderAdmitted' = false,
    batchExecCap' = batchExecCap,
    bitsetCap' = bitsetCap,
    metalEvalCap' = metalEvalCap,
    contCap' = contCap,
    recKvCap' = recKvCap,
    peerClobbered' = peerClobbered,
    stdMaxDstRank' = stdMaxDstRank,
    compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank,
    profMaxDstRank' = profMaxDstRank,
    kernMaxDstRank' = kernMaxDstRank,
    unregisteredDispatchOk' = unregisteredDispatchOk,
    unregisteredKvPredTrue' = unregisteredKvPredTrue,
    cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim,
    liveBlocks' = liveBlocks,
    runComplete' = runComplete,
    leakedOnClose' = leakedOnClose,
  }

  action dispatchAndPredUnregistered: bool = all {
    recKvCap == 0,
    unregisteredDispatchOk' = false,
    unregisteredKvPredTrue' = false,
    malformedProviderAdmitted' = malformedProviderAdmitted,
    stdMaxDstRank' = stdMaxDstRank,
    compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank,
    profMaxDstRank' = profMaxDstRank,
    kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap,
    bitsetCap' = bitsetCap,
    metalEvalCap' = metalEvalCap,
    contCap' = contCap,
    recKvCap' = recKvCap,
    peerClobbered' = peerClobbered,
    cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim,
    liveBlocks' = liveBlocks,
    runComplete' = runComplete,
    leakedOnClose' = leakedOnClose,
  }

  action claimOneshotCell: bool = all {
    cellState' = if (cellState == 0) 1 else cellState,
    illegalDoubleClaim' = illegalDoubleClaim,
    stdMaxDstRank' = stdMaxDstRank,
    compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank,
    profMaxDstRank' = profMaxDstRank,
    kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap,
    bitsetCap' = bitsetCap,
    metalEvalCap' = metalEvalCap,
    contCap' = contCap,
    recKvCap' = recKvCap,
    peerClobbered' = peerClobbered,
    unregisteredDispatchOk' = unregisteredDispatchOk,
    unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted,
    liveBlocks' = liveBlocks,
    runComplete' = runComplete,
    leakedOnClose' = leakedOnClose,
  }

  action promoteOneshotCell: bool = all {
    cellState' = if (cellState == 0) 2 else cellState,
    illegalDoubleClaim' = illegalDoubleClaim,
    stdMaxDstRank' = stdMaxDstRank,
    compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank,
    profMaxDstRank' = profMaxDstRank,
    kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap,
    bitsetCap' = bitsetCap,
    metalEvalCap' = metalEvalCap,
    contCap' = contCap,
    recKvCap' = recKvCap,
    peerClobbered' = peerClobbered,
    unregisteredDispatchOk' = unregisteredDispatchOk,
    unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted,
    liveBlocks' = liveBlocks,
    runComplete' = runComplete,
    leakedOnClose' = leakedOnClose,
  }

  action rollbackTryAndReclaim: bool = all {
    not(runComplete),
    liveBlocks' = liveBlocks,
    runComplete' = true,
    leakedOnClose' = false,
    stdMaxDstRank' = stdMaxDstRank,
    compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank,
    profMaxDstRank' = profMaxDstRank,
    kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap,
    bitsetCap' = bitsetCap,
    metalEvalCap' = metalEvalCap,
    contCap' = contCap,
    recKvCap' = recKvCap,
    peerClobbered' = peerClobbered,
    unregisteredDispatchOk' = unregisteredDispatchOk,
    unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted,
    cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim,
  }

  action step = any {
    regBatchExec(1),
    regRecKv(2),
    rejectMalformedProvider,
    dispatchAndPredUnregistered,
    claimOneshotCell,
    promoteOneshotCell,
    rollbackTryAndReclaim,
  }

  run positiveTraceTest = {
    init
      .then(dispatchAndPredUnregistered)
      .then(rejectMalformedProvider)
      .then(regBatchExec(10))
      .then(regRecKv(20))
      .then(claimOneshotCell)
      .then(claimOneshotCell)
      .then(rollbackTryAndReclaim)
      .expect(invAll)
  }
}

// ── 6 Surgical Single-Fault Negative Mutants ─────────────────────────────

// Mutant 1: hidden relative import `compiler -> ../../reasoning/evolution/atomic.ss`
module neg_hidden_relative_compiler_import {
  import lower_tier_state.*
  action init = all {
    stdMaxDstRank' = 0, compMaxAbsDstRank' = 1, compMaxRelDstRank' = 1,
    profMaxDstRank' = 4, kernMaxDstRank' = 3,
    batchExecCap' = 0, bitsetCap' = 0, metalEvalCap' = 0, contCap' = 0, recKvCap' = 0,
    peerClobbered' = false, unregisteredDispatchOk' = false, unregisteredKvPredTrue' = false,
    malformedProviderAdmitted' = false, cellState' = 0, illegalDoubleClaim' = false,
    liveBlocks' = 0, runComplete' = false, leakedOnClose' = false,
  }
  action step = all {
    compMaxRelDstRank' = 6,
    stdMaxDstRank' = stdMaxDstRank, compMaxAbsDstRank' = compMaxAbsDstRank,
    profMaxDstRank' = profMaxDstRank, kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap, bitsetCap' = bitsetCap, metalEvalCap' = metalEvalCap,
    contCap' = contCap, recKvCap' = recKvCap, peerClobbered' = peerClobbered,
    unregisteredDispatchOk' = unregisteredDispatchOk, unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted, cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim, liveBlocks' = liveBlocks,
    runComplete' = runComplete, leakedOnClose' = leakedOnClose,
  }
}

// Mutant 2: `std` imports `compiler/abi/interface-macro`
module neg_std_imports_compiler_macro {
  import lower_tier_state.*
  action init = all {
    stdMaxDstRank' = 0, compMaxAbsDstRank' = 1, compMaxRelDstRank' = 1,
    profMaxDstRank' = 4, kernMaxDstRank' = 3,
    batchExecCap' = 0, bitsetCap' = 0, metalEvalCap' = 0, contCap' = 0, recKvCap' = 0,
    peerClobbered' = false, unregisteredDispatchOk' = false, unregisteredKvPredTrue' = false,
    malformedProviderAdmitted' = false, cellState' = 0, illegalDoubleClaim' = false,
    liveBlocks' = 0, runComplete' = false, leakedOnClose' = false,
  }
  action step = all {
    stdMaxDstRank' = 1,
    compMaxAbsDstRank' = compMaxAbsDstRank, compMaxRelDstRank' = compMaxRelDstRank,
    profMaxDstRank' = profMaxDstRank, kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap, bitsetCap' = bitsetCap, metalEvalCap' = metalEvalCap,
    contCap' = contCap, recKvCap' = recKvCap, peerClobbered' = peerClobbered,
    unregisteredDispatchOk' = unregisteredDispatchOk, unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted, cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim, liveBlocks' = liveBlocks,
    runComplete' = runComplete, leakedOnClose' = leakedOnClose,
  }
}

// Mutant 3: unregistered `CompilerKvPoolHandleType` predicate fails open (`#t`)
module neg_unregistered_kv_pred_returns_true {
  import lower_tier_state.*
  action init = all {
    stdMaxDstRank' = 0, compMaxAbsDstRank' = 1, compMaxRelDstRank' = 1,
    profMaxDstRank' = 4, kernMaxDstRank' = 3,
    batchExecCap' = 0, bitsetCap' = 0, metalEvalCap' = 0, contCap' = 0, recKvCap' = 0,
    peerClobbered' = false, unregisteredDispatchOk' = false, unregisteredKvPredTrue' = false,
    malformedProviderAdmitted' = false, cellState' = 0, illegalDoubleClaim' = false,
    liveBlocks' = 0, runComplete' = false, leakedOnClose' = false,
  }
  action step = all {
    recKvCap == 0,
    unregisteredKvPredTrue' = true,
    stdMaxDstRank' = stdMaxDstRank, compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank, profMaxDstRank' = profMaxDstRank, kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap, bitsetCap' = bitsetCap, metalEvalCap' = metalEvalCap,
    contCap' = contCap, recKvCap' = recKvCap, peerClobbered' = peerClobbered,
    unregisteredDispatchOk' = unregisteredDispatchOk, malformedProviderAdmitted' = malformedProviderAdmitted,
    cellState' = cellState, illegalDoubleClaim' = illegalDoubleClaim,
    liveBlocks' = liveBlocks, runComplete' = runComplete, leakedOnClose' = leakedOnClose,
  }
}

// Mutant 4: already-consumed one-shot cell admits a second claim
module neg_consumed_oneshot_double_claim {
  import lower_tier_state.*
  action init = all {
    stdMaxDstRank' = 0, compMaxAbsDstRank' = 1, compMaxRelDstRank' = 1,
    profMaxDstRank' = 4, kernMaxDstRank' = 3,
    batchExecCap' = 0, bitsetCap' = 0, metalEvalCap' = 0, contCap' = 0, recKvCap' = 0,
    peerClobbered' = false, unregisteredDispatchOk' = false, unregisteredKvPredTrue' = false,
    malformedProviderAdmitted' = false, cellState' = 1, illegalDoubleClaim' = false,
    liveBlocks' = 0, runComplete' = false, leakedOnClose' = false,
  }
  action step = all {
    cellState == 1,
    illegalDoubleClaim' = true,
    cellState' = cellState,
    stdMaxDstRank' = stdMaxDstRank, compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank, profMaxDstRank' = profMaxDstRank, kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap, bitsetCap' = bitsetCap, metalEvalCap' = metalEvalCap,
    contCap' = contCap, recKvCap' = recKvCap, peerClobbered' = peerClobbered,
    unregisteredDispatchOk' = unregisteredDispatchOk, unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted, liveBlocks' = liveBlocks,
    runComplete' = runComplete, leakedOnClose' = leakedOnClose,
  }
}

// Mutant 5: contract-decoder backtrack skips `state-reclaim!` leaving leaked KV blocks
module neg_rollback_backtrack_skips_reclaim {
  import lower_tier_state.*
  action init = all {
    stdMaxDstRank' = 0, compMaxAbsDstRank' = 1, compMaxRelDstRank' = 1,
    profMaxDstRank' = 4, kernMaxDstRank' = 3,
    batchExecCap' = 0, bitsetCap' = 0, metalEvalCap' = 0, contCap' = 0, recKvCap' = 0,
    peerClobbered' = false, unregisteredDispatchOk' = false, unregisteredKvPredTrue' = false,
    malformedProviderAdmitted' = false, cellState' = 0, illegalDoubleClaim' = false,
    liveBlocks' = 0, runComplete' = false, leakedOnClose' = false,
  }
  action step = all {
    liveBlocks' = liveBlocks + 3,
    runComplete' = true,
    leakedOnClose' = true,
    stdMaxDstRank' = stdMaxDstRank, compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank, profMaxDstRank' = profMaxDstRank, kernMaxDstRank' = kernMaxDstRank,
    batchExecCap' = batchExecCap, bitsetCap' = bitsetCap, metalEvalCap' = metalEvalCap,
    contCap' = contCap, recKvCap' = recKvCap, peerClobbered' = peerClobbered,
    unregisteredDispatchOk' = unregisteredDispatchOk, unregisteredKvPredTrue' = unregisteredKvPredTrue,
    malformedProviderAdmitted' = malformedProviderAdmitted, cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim,
  }
}

// Mutant 6: malformed capability prototype bypasses CLOS `contract-and` registration gate
module neg_malformed_provider_bypasses_contract_and_gate {
  import lower_tier_state.*
  action init = all {
    stdMaxDstRank' = 0, compMaxAbsDstRank' = 1, compMaxRelDstRank' = 1,
    profMaxDstRank' = 4, kernMaxDstRank' = 3,
    batchExecCap' = 0, bitsetCap' = 0, metalEvalCap' = 0, contCap' = 0, recKvCap' = 0,
    peerClobbered' = false, unregisteredDispatchOk' = false, unregisteredKvPredTrue' = false,
    malformedProviderAdmitted' = false, cellState' = 0, illegalDoubleClaim' = false,
    liveBlocks' = 0, runComplete' = false, leakedOnClose' = false,
  }
  action step = all {
    malformedProviderAdmitted' = true,
    batchExecCap' = 99,
    stdMaxDstRank' = stdMaxDstRank, compMaxAbsDstRank' = compMaxAbsDstRank,
    compMaxRelDstRank' = compMaxRelDstRank, profMaxDstRank' = profMaxDstRank, kernMaxDstRank' = kernMaxDstRank,
    bitsetCap' = bitsetCap, metalEvalCap' = metalEvalCap, contCap' = contCap, recKvCap' = recKvCap,
    peerClobbered' = peerClobbered, unregisteredDispatchOk' = unregisteredDispatchOk,
    unregisteredKvPredTrue' = unregisteredKvPredTrue, cellState' = cellState,
    illegalDoubleClaim' = illegalDoubleClaim, liveBlocks' = liveBlocks,
    runComplete' = runComplete, leakedOnClose' = leakedOnClose,
  }
}
