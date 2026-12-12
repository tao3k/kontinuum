// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Resident Subspace Q6_K Head-Handle Bank,
// JSON-String-Aware SSE Sanitizer, Hardened Live HTTP/1.1 Loopback Serving &
// Full Zero-Digit Yuanxu Server Subpackage Modularization (`ADR-0127`, `REQ-BANK-1..5`).
// Pure-integer constraints only (zero floating-point division).

package KontinuumResidentSubspaceHeadBank {
    public import ScalarValues::*;

    requirement <'REQ-BANK-1'> TenantIsolatedResidentHeadKeys {
        doc /* Resident ADR-0113 Q6_K head slots are strictly partitioned by u32
             * tenant_domain in [1, 4294967295] with zero cross-tenant sharing,
             * vocab_size in [1, 262144], and hidden_dim in [256, 8192] aligned to 256. */
        attribute tenantMin           : Integer = 1;
        attribute tenantMaxU32        : Integer = 4294967295;
        attribute maxVocabSize        : Integer = 262144;
        attribute minHiddenDim        : Integer = 256;
        attribute maxHiddenDim        : Integer = 8192;
        attribute hiddenAlign         : Integer = 256;
        attribute q6kSuperblockBytes  : Integer = 210;
        attribute maxBankSlotsLimit   : Integer = 64;
        attribute crossTenantAllowed  : Integer = 0;
        attribute rejectBadTenantCode : Integer = 403;
        attribute newCLines           : Integer = 0;

        require constraint {
            tenantMin == 1 and
            tenantMaxU32 == 4294967295 and
            maxVocabSize == 262144 and
            minHiddenDim == 256 and
            maxHiddenDim == 8192 and
            hiddenAlign == 256 and
            q6kSuperblockBytes == 210 and
            maxBankSlotsLimit == 64 and
            crossTenantAllowed == 0 and
            rejectBadTenantCode == 403 and
            newCLines == 0
        }
    }

    requirement <'REQ-BANK-2'> ExclusiveLeaseAndHandleConservation {
        doc /* Exclusive single-owner handle lease (in_use <= 1) prevents C11 mutable
             * scratch-buffer races; only idle slots may be evicted or reaped;
             * opened == active + idle + closed; post-drain active == idle == leaked == 0. */
        attribute maxLeasePerSlot     : Integer = 1;
        attribute sampleMaxSlots      : Integer = 3;
        attribute sampleOpened        : Integer = 5;
        attribute sampleActive        : Integer = 1;
        attribute sampleIdle          : Integer = 1;
        attribute sampleClosed        : Integer = 3;
        attribute postDrainActive     : Integer = 0;
        attribute postDrainIdle       : Integer = 0;
        attribute postDrainLeaked     : Integer = 0;
        attribute evictActiveAllowed  : Integer = 0;
        attribute exhaustedHttpCode   : Integer = 503;

        require constraint {
            maxLeasePerSlot == 1 and
            sampleActive + sampleIdle <= sampleMaxSlots and
            sampleOpened == sampleActive + sampleIdle + sampleClosed and
            postDrainActive == 0 and
            postDrainIdle == 0 and
            postDrainLeaked == 0 and
            evictActiveAllowed == 0 and
            exhaustedHttpCode == 503
        }
    }

    requirement <'REQ-BANK-3'> JsonStringAwareSseSanitizer {
        doc /* Tracks JSON double-quoted strings and backslash escape parity so bare
             * unquoted +nan.0/-nan.0/+inf.0/-inf.0 at value boundaries map to null
             * while quoted string literals remain bit-exact untouched. */
        attribute trackedNonFiniteTokens : Integer = 4;
        attribute bareTokensReplaced     : Integer = 5;
        attribute bareTokensRemaining    : Integer = 0;
        attribute quotedTokensSeen       : Integer = 3;
        attribute quotedTokensCorrupted  : Integer = 0;

        require constraint {
            trackedNonFiniteTokens == 4 and
            bareTokensReplaced == 5 and
            bareTokensRemaining == 0 and
            quotedTokensSeen == 3 and
            quotedTokensCorrupted == 0
        }
    }

    requirement <'REQ-BANK-4'> HardenedLoopbackHttpSseAdapter {
        doc /* Reuses byte-accurate HTTP/1.1 framing with fail-closed 400/403/404/408/413/502/503,
             * rejecting RFC 9112 duplicate Content-Length, Transfer-Encoding smuggling,
             * path traversal (..), control chars, and Island-3 /v1/8d/emmu/* suffix smuggling. */
        attribute maxHeaderBytes        : Integer = 16384;
        attribute maxBodyBytes          : Integer = 1048576;
        attribute maxTargetLen          : Integer = 2048;
        attribute idwrEmmuExactRoutes   : Integer = 9;
        attribute codeBadRequest        : Integer = 400;
        attribute codeForbidden         : Integer = 403;
        attribute codeNotFound          : Integer = 404;
        attribute codeTimeout           : Integer = 408;
        attribute codePayloadTooLarge   : Integer = 413;
        attribute codeBadGateway        : Integer = 502;
        attribute codeUnavailable       : Integer = 503;
        attribute smuggledDispatched    : Integer = 0;

        require constraint {
            maxHeaderBytes == 16384 and
            maxBodyBytes == 1048576 and
            maxTargetLen == 2048 and
            idwrEmmuExactRoutes == 9 and
            codeBadRequest == 400 and
            codeForbidden == 403 and
            codeNotFound == 404 and
            codeTimeout == 408 and
            codePayloadTooLarge == 413 and
            codeBadGateway == 502 and
            codeUnavailable == 503 and
            smuggledDispatched == 0
        }
    }

    requirement <'REQ-BANK-5'> MultiWaveReuseAndZeroDigitServerPlane {
        doc /* Four sequential resumed async waves reuse 1 resident C11 Q6_K head;
             * 8-thread Actor-Fanout contention on max_slots == 2 leaks 0 handles;
             * all 87 flat server/*.ss modules reside inside 8 zero-digit Yuanxu subpackages. */
        attribute sequentialWaves       : Integer = 4;
        attribute coldHeadOpens         : Integer = 1;
        attribute warmHeadHits          : Integer = 3;
        attribute closedAfterDrain      : Integer = 1;
        attribute contentionWorkers     : Integer = 8;
        attribute contentionMaxSlots    : Integer = 2;
        attribute doubleLeaseCount      : Integer = 0;
        attribute leakedHandles         : Integer = 0;
        attribute migratedServerModules : Integer = 87;
        attribute flatLogicRemaining    : Integer = 0;
        attribute targetSubpackages     : Integer = 8;
        attribute digitsInMigratedNames : Integer = 0;

        require constraint {
            sequentialWaves == 4 and
            coldHeadOpens == 1 and
            warmHeadHits == 3 and
            coldHeadOpens + warmHeadHits == sequentialWaves and
            closedAfterDrain == coldHeadOpens and
            contentionWorkers == 8 and
            contentionMaxSlots == 2 and
            doubleLeaseCount == 0 and
            leakedHandles == 0 and
            migratedServerModules == 19 + 15 + 12 + 11 + 9 + 9 + 7 + 5 and
            flatLogicRemaining == 0 and
            targetSubpackages == 8 and
            digitsInMigratedNames == 0
        }
    }

    calc def Audit {
        return ok : Boolean =
            (1 <= 42) and (42 <= 4294967295) and (4294967338 > 4294967295) and
            (256 <= 8192) and (210 > 0) and (64 > 0) and
            (1 + 1 <= 3) and (5 == 1 + 1 + 3) and
            (4 == 4) and (5 > 0) and (3 > 0) and
            (16384 < 1048576) and (2048 < 16384) and (9 == 6 + 3) and
            (1 + 3 == 4) and (2 < 8) and
            (19 + 15 + 12 + 11 + 9 + 9 + 7 + 5 == 87) and (0 == 0);
    }
}
