// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: dev/sysml/compiler/structural-context/server-core-planes-zero-mutex-closure
// Feature:   ServerCorePlanesZeroMutexClosure

package KontinuumServerCorePlanesZeroMutexClosure {
  private import ScalarValues::*;

  part def ContinuationPlaneZeroMutex {
    attribute rawMutexCount : Integer = 0;
    attribute mutexGuardImports : Integer = 0;
    attribute usesSingleCasBarrier : Boolean = true;
    attribute usesAtomicSwapRegistries : Boolean = true;
  }

  part def EmmuKvTieringPlaneZeroMutex {
    attribute rawMutexCount : Integer = 0;
    attribute mutexGuardImports : Integer = 0;
    attribute usesConcurrentTableUpdate : Boolean = true;
    attribute usesAtomicPolicySnapCas : Boolean = true;
  }

  part def SpeculativePlaneZeroMutex {
    attribute rawMutexCount : Integer = 0;
    attribute mutexGuardImports : Integer = 0;
    attribute perRequestMutexAllocations : Integer = 0;
    attribute externalDraftSingleOwnerActor : Boolean = true;
  }

  part def DelimitedControlZeroMutex {
    attribute rawMutexCount : Integer = 0;
    attribute mutexGuardImports : Integer = 0;
    attribute admissionFifoActor : Boolean = true;
    attribute timelineConcurrentTableCas : Boolean = true;
  }

  requirement def <'REQ-SCPZMC-1'> ContinuationPlaneZeroMutexReq {
    doc /* layer-stream-coherency.ss, bitplane-fastweight-effects.ss, and hole-dag-effects.ss eliminate all 5 raw mutexes via atomic-box swap/CAS registries and single-CAS coalescing barrier state machines. */
  }

  requirement def <'REQ-SCPZMC-2'> EmmuKvTieringPlaneZeroMutexReq {
    doc /* memory-governor-policy.ss, kv-disk-store.ss, moe-strata-cache.ss, graph-kv-serve.ss, and kv-tiering.ss eliminate all 4 raw mutexes and 5 mutex-guard imports via atomic policy CAS, concurrent-table-update!, atomic MoE snapshot + CAS lease alist, and copy-on-write ConcurrentTable sessions. */
  }

  requirement def <'REQ-SCPZMC-3'> SpeculativeAndReqLifecycleZeroMutexReq {
    doc /* spec-wave-cascade.ss, self-spec.ss, spec-prefix-admission.ss, external-draft.ss, serve-record-defs.ss, serve-egress-mailbox.ss, serve-req-lifecycle.ss, and multi-choice.ss eliminate all 7 speculative mutexes plus per-request ev-mutex, fact-inv-mu, and mc-mux. */
  }

  requirement def <'REQ-SCPZMC-4'> DelimitedControlZeroMutexReq {
    doc /* proof-ledger.ss, http-sse.ss, session-timeline-store.ss, and session-timeline-persistence.ss eliminate all 3 raw mutexes via ConcurrentTable proof & timeline CAS and single-owner FIFO admission Actor. */
  }

  requirement def <'REQ-SCPZMC-5'> FiveServerPlanesZeroMutexClosureReq {
    doc /* Five complete server planes (actor-protocol, continuation-plane, emmu-kv-tiering-plane, speculative-plane, delimited-control) maintain zero make-mutex calls and zero :std/sync/mutex-guard imports. */
  }

  requirement def <'REQ-SCPZMC-6'> GlobalSafetyAndBoundaryReq {
    doc /* Preserves SERVER_RAW_SPAWN=0, SERVER_LEGACY_THREAD_RECEIVE=0, PRODUCTION_CONDVAR_CALLS=0, REDUNDANT_SERVER=0, and Actuator Boundary v8. */
  }

  part corePlanesSystem {
    part cont : ContinuationPlaneZeroMutex;
    part kv   : EmmuKvTieringPlaneZeroMutex;
    part spec : SpeculativePlaneZeroMutex;
    part delc : DelimitedControlZeroMutex;
  }

  calc def Audit {
    in contMu : Integer;
    in kvMu   : Integer;
    in specMu : Integer;
    in delcMu : Integer;
    in apMu   : Integer;
    return ok : Boolean =
      (contMu == 0) and (kvMu == 0) and (specMu == 0) and (delcMu == 0) and (apMu == 0);
  }
}
