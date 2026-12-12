// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Contract for Wave-19 (Ceiling XXXVII, Defects M36a-M36e):
// Refcount-Safe Pin-Once Execution-Engine Plan Hot-Swap, CAS-Once Async Ticket
// Lifecycle, Sticky Destroy-Fence, Typed Atomic Engine State & Modularity Closure.

package KontinuumRefcountSafeEngineHotswapAndCasTicket {
  private import ScalarValues::*;

  part def EnginePlanHandle {
    attribute planId : Integer;
    attribute refcount : Integer;
    attribute active : Boolean;
    attribute reclaimed : Boolean;
    attribute dagVersion : Integer;
    attribute bytecodeVersion : Integer;
  }

  part def AsyncExecTicket {
    attribute slotId : Integer;
    attribute planId : Integer;
    attribute statusCode : Integer; // 0=running, 1=ready, 2=awaited (CAS-once)
  }

  part def TypedEngineRuntimeState {
    attribute destroyed : Boolean;
    attribute inflightTickets : Integer;
    attribute plansCreated : Integer;
    attribute plansReclaimed : Integer;
    attribute gpuCmdCount : Integer;
    attribute zeroHashTableMutationRace : Boolean;
    attribute zeroFfiAdded : Boolean;
    attribute fileLineCountUnderEightHundred : Boolean;
  }

  requirement def <'REQ-REHC-1'> PinOnceAtomicPlanAcquireNoToctouUaf {
    doc /* Acquiring the active exec-plan for sync execution or async ticket submission MUST retain its refcount atomically inside plan-mu via CAS-guarded retain (refusing rc <= 0), preventing TOCTOU use-after-free and zombie plan resurrection. */
  }

  requirement def <'REQ-REHC-2'> CasOnceAsyncTicketAwaitNoDoubleRelease {
    doc /* engine-batch-await! MUST transition ticket status to awaited via a single SRFI-230 atomic CAS so competing fan-out Actors decrement inflight and release plan-ref at most once, preserving 3-way plan conservation plansCreated == active + retiredPinned + plansReclaimed. */
  }

  requirement def <'REQ-REHC-3'> StickyDestroyFenceAndAtomicDagBytecodeMerge {
    doc /* engine-destroy! MUST set a sticky idempotent destroyed flag inside plan-mu that fails closed on all subsequent hotswap, DAG/bytecode install, batch-exec, async-submit, and admissibility checks; concurrent DAG and bytecode installs MUST read-modify-swap inside plan-mu with zero lost updates. */
  }

  requirement def <'REQ-REHC-4'> TypedAtomicEngineRuntimeStateZeroHashRace {
    doc /* ExecutionEngineRuntimeState MUST replace unsynchronized mutable hash-tables with a final typed struct backed by SRFI-230 atomic-fxbox counters for wait-free Actor-Fanout lifecycle and telemetry reads. */
  }

  requirement def <'REQ-REHC-5'> ModularityCapTrackedClosMopAndSealedZeroAnyScope {
    doc /* execution-engine.ss MUST split batch/decode contexts into execution-engine-batch.ss so every module stays strictly under 800 lines, use ADR-0203 defmethod/tracked for CLOS-MOP dispatch, and expose lifecycle observability under Zero-Any sealed InferenceEngineScopeType with zero new FFI. */
  }

  part engineSafetyClosure {
    part plan : EnginePlanHandle;
    part ticket : AsyncExecTicket;
    part runtimeState : TypedEngineRuntimeState;

    satisfy requirement reqOne : PinOnceAtomicPlanAcquireNoToctouUaf;
    satisfy requirement reqTwo : CasOnceAsyncTicketAwaitNoDoubleRelease;
    satisfy requirement reqThree : StickyDestroyFenceAndAtomicDagBytecodeMerge;
    satisfy requirement reqFour : TypedAtomicEngineRuntimeStateZeroHashRace;
    satisfy requirement reqFive : ModularityCapTrackedClosMopAndSealedZeroAnyScope;
  }
}
