// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXIII (M32): Live Profile-Driven DecisionHead HTTP/SSE Integration
// on the Sealed 5-Route OpenAI Server — Structural SysML v2 Specification.

package LiveDecisionHeadServing {
    private import ScalarValues::*;

    part def DecisionHeadHttpAdapter {
        attribute admittedRouteCount : Integer = 5;
        attribute maxSessionCaches : Integer = 8;
        attribute minOptions : Integer = 2;
        attribute maxOptions : Integer = 16;
        attribute leakedSlots : Integer = 0;
        attribute weightReloads : Integer = 0;
    }

    requirement <'REQ-LDHS-1'> SealedFiveRouteDecisionHeadSurface {
        doc /* Live DecisionHead scoring must be served exclusively through the
               sealed 5-route OpenAI surface (/v1/chat/completions and
               /v1/completions for sync JSON and SSE streaming, plus /health and
               /metrics telemetry), introducing zero new HTTP routes. */
    }

    requirement <'REQ-LDHS-2'> FailClosedUnmountedAndCardinalityGuard {
        doc /* Requests carrying decision_request must fail closed with HTTP 400
               when no DecisionHead is mounted (zero overhead for standard models)
               or when option cardinality is outside [2, 16] or schema is invalid. */
    }

    requirement <'REQ-LDHS-3'> BoundedSessionLruAndCleanShutdown {
        doc /* Per-session M29 prefix-anchor caches must enforce a bounded LRU
               capacity (<= 8), releasing evicted M15 GDN slots before pinning new
               sessions and releasing all slots cleanly on graceful shutdown. */
    }

    requirement <'REQ-LDHS-4'> LiveConfigHotReloadZeroWeightReloads {
        doc /* Hot-reloading .data/config/interface.ss during live HTTP serving
               must update active policy (fact-projection-mode, enable-thinking)
               with zero GPU weight reloads and zero active session corruption. */
    }

    part def LiveDecisionHeadServingSystem {
        part adapter : DecisionHeadHttpAdapter;

        satisfy SealedFiveRouteDecisionHeadSurface by adapter;
        satisfy FailClosedUnmountedAndCardinalityGuard by adapter;
        satisfy BoundedSessionLruAndCleanShutdown by adapter;
        satisfy LiveConfigHotReloadZeroWeightReloads by adapter;
    }
}
