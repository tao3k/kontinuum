// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumOnlineTreePruning {
    private import ScalarValues::*;
    private import Kontinuum::*;
    private import KontinuumRequirements::*;

    part def OnlineTreeOrchestrator {
        doc /* Modular Server.http-gateway orchestrator (`server/http-gateway/tree-orchestrator.ss`) executing `POST /v1/tree/generate` over shared C11 COW Radix-TTL slabs and `:std/sync/nursery` `parallel-map`. */
        attribute stopOnFirstAccept : Boolean;
        attribute targetAccepts : Integer;
        attribute liveCowSlabsAfterTeardown : Integer;
    }

    part def FirstAcceptCancelGate {
        doc /* Lock-free `:std/sync/atomic` `AtomicFxBox` CAS gate (`0 -> 1`) electing a unique winner to broadcast `req-cancel!` to all sibling branches and wake the Metal scheduler loop. */
        attribute acceptedCount : Integer;
        attribute cancelTriggered : Boolean;
    }

    part def RadixReleaseGuard {
        doc /* Concurrency-safe session teardown in `sweep-expired-sessions!` (`server/http-gateway/scheduler-loop.ss`) invoking `kont_radix_release` (`csrc/kontinuum_scheduler.c`) only when no peer active session shares `phash`. */
        attribute sharedByPeerSession : Boolean;
        attribute radixEntryReleased : Boolean;
    }

    part def MultiLevelTreeSearch {
        doc /* Recursive depth >= 2 continuation-tree beam search (`server/http-gateway/tree-search.ss`, `POST /v1/tree/search`) using hierarchical `parent-session-id` COW inheritance, mid-tree beam pruning, multi-family FlashGQA packing, and bottom-up nested session teardown. */
        attribute searchDepth : Integer;
        attribute beamWidth : Integer;
        attribute subtreesPrunedBeforeExpansion : Integer;
        attribute bottomUpZeroSlabLeak : Boolean;
    }

    part onlineTreeServingBoundary {
        part orchestrator : OnlineTreeOrchestrator;
        part multiLevelSearch : MultiLevelTreeSearch;
        part cancelGate : FirstAcceptCancelGate;
        part radixGuard : RadixReleaseGuard;

        satisfy requirement 'REQ-CONT-COW';
        satisfy requirement 'REQ-CONTROL-ATOMIC-SAFETY';
        satisfy requirement 'REQ-ONLINE-TREE-PRUNING';
    }
}
