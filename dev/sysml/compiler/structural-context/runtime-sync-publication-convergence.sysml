// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Runtime.SyncPublication
// Feature:   RuntimeSyncPublicationConvergence
//
// Structural SysML v2 requirements for Kontinuum's runtime-wide zero-raw-mutex
// convergence and atomic publication substrate across `runtime/substrate-bridge`,
// `runtime/recurrent-state`, and `runtime/emmu` (bringing `engine/`, `profiles/`,
// and `runtime/` to strictly zero raw `mutex-lock!` and `mutex-unlock!` calls).

package RuntimeSyncPublicationConvergence {
  private import ScalarValues::*;

  requirement def WaitFreeSubstrateCapsPublicationReq {
    doc /* REQ-RSPC-1: `runtime/substrate-bridge/substrate-bridge.ss` MUST
           publish `*cached-substrate-caps-box*` through `:std/sync/atomic`
           acquire/release fences with single-flight `with-owned-mutex-wait`
           initialization so wait-free hot reads never tear and probe failures
           never deadlock the initialization guard. */
  }

  requirement def WaitFreeCheckpointTempSeqReq {
    doc /* REQ-RSPC-2: `runtime/emmu-kv/durable-checkpoint-codec.ss` MUST allocate
           `.dsc.<pid>.<seq>.tmp` sequence numbers via lock-free `:std/sync/atomic`
           (`atomic-fxbox+/fetch!` with acquire-release ordering), eliminating
           `%dsc-tmp-mu` while guaranteeing strictly positive, globally injective
           temp-file paths under concurrent fan-out writers. */
  }

  requirement def EscapeSafeEmmuOwnedMutexGuardsReq {
    doc /* REQ-RSPC-3: All stateful EMMU registries (`durable-streaming-checkpoint.ss`,
           `streaming-silicon-fabric.ss`, `resumable-silicon-bank.ss`,
           `federated-bloom-inventory.ss`, `distributed-protocol-bridge.ss`,
           `topology-governor.ss`, `federated-quorum-reconciler.ss`) MUST replace
           continuation-unsafe `with-catch` and raw `dynamic-wind`/`unwind-protect`
           mutex wrappers directly with Gerbil native `:std/sync/mutex-guard`
           (`with-owned-mutex-wait`) with zero custom fan-out wrapper layer. */
  }

  requirement def RecurrentStateOwnedMutexGuardReq {
    doc /* REQ-RSPC-4: `runtime/recurrent-state/objects.ss` MUST implement
           `with-mutex-lock` directly via native `:std/sync/mutex-guard`
           (`with-owned-mutex-wait`), eliminating the final raw `mutex-lock!`
           and `mutex-unlock!` in `runtime/recurrent-state/`. */
  }

  requirement def LowerStackZeroRawMutexClosureReq {
    doc /* REQ-RSPC-5: Across the entire lower stack (`engine/`, `profiles/`,
           `runtime/`), static audit MUST certify strictly zero raw `mutex-lock!`
           and zero raw `mutex-unlock!` calls, with every synchronized critical
           section converging onto native `:std/sync/atomic` or
           `:std/sync/mutex-guard`. */
  }

  requirement def SplitLeanPooAndQuintVerificationReq {
    doc /* REQ-RSPC-6: Unbounded algebraic, C3 sync precedence, RecordDescription
           frame, Patch/Invalidation, fail-closed once-publication, sequence
           injectivity, and lower-stack audit closure MUST be mechanized in
           Lean 4 on `tao3k/lean-poo` (`RuntimeSyncPublicationSafety.lean`),
           while bounded multi-actor concurrent interleavings (escape recovery,
           acquire/release visibility, dual-slot poison immunity) MUST be
           explored separately in Quint (`runtime_sync_publication_spec.qnt`). */
  }

  part def RuntimeSyncPublicationSubstrate {
    attribute namespace : String = "Runtime.SyncPublication";
    attribute feature   : String = "RuntimeSyncPublicationConvergence";
    attribute leanSpec  : String = "dev/proofs/lean/RuntimeSyncPublicationSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/runtime_sync_publication_spec.qnt";
    attribute implRoot  : String = "runtime/";
  }

  part runtimeSyncSubstrate : RuntimeSyncPublicationSubstrate;

  requirement reqRspcWaitFreeCaps        : WaitFreeSubstrateCapsPublicationReq;
  requirement reqRspcWaitFreeTempSeq     : WaitFreeCheckpointTempSeqReq;
  requirement reqRspcEmmuOwnedGuards     : EscapeSafeEmmuOwnedMutexGuardsReq;
  requirement reqRspcRecurrentStateGuard : RecurrentStateOwnedMutexGuardReq;
  requirement reqRspcZeroRawMutexClosure : LowerStackZeroRawMutexClosureReq;
  requirement reqRspcSplitFormalProofs   : SplitLeanPooAndQuintVerificationReq;

  satisfy reqRspcWaitFreeCaps        by runtimeSyncSubstrate;
  satisfy reqRspcWaitFreeTempSeq     by runtimeSyncSubstrate;
  satisfy reqRspcEmmuOwnedGuards     by runtimeSyncSubstrate;
  satisfy reqRspcRecurrentStateGuard by runtimeSyncSubstrate;
  satisfy reqRspcZeroRawMutexClosure by runtimeSyncSubstrate;
  satisfy reqRspcSplitFormalProofs   by runtimeSyncSubstrate;
}
