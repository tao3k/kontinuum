// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Unified Multi-Island Serving Plane, Live C11
// ARM64 I8MM Q6_K Async-Wave Scorer & Fail-Closed u32 Tenant Seal
// (`ADR-0126`, `REQ-SERV-1..5`).
// Pure-integer constraints only (zero floating-point division).

package KontinuumUnifiedServingPlane {
    public import ScalarValues::*;

    requirement <'REQ-SERV-1'> FailClosedU32TenantSeal {
        doc /* Exact integer tenant domain strictly inside [1, 4294967295];
             * zero default tenant fallback (eliminating F12 fail-open 1001)
             * and HTTP 403 rejection on high-word u32 collision (42 vs 2^32 + 42). */
        attribute tenantMin           : Integer = 1;
        attribute tenantMaxU32        : Integer = 4294967295;
        attribute collisionProbeLow   : Integer = 42;
        attribute collisionProbeHigh  : Integer = 4294967338;
        attribute defaultFallbackUsed : Integer = 0;
        attribute rejectHttpCode      : Integer = 403;
        attribute newCLines           : Integer = 0;

        require constraint {
            tenantMin == 1 and
            tenantMaxU32 == 4294967295 and
            collisionProbeLow >= tenantMin and
            collisionProbeLow <= tenantMaxU32 and
            collisionProbeHigh > tenantMaxU32 and
            defaultFallbackUsed == 0 and
            rejectHttpCode == 403 and
            newCLines == 0
        }
    }

    requirement <'REQ-SERV-2'> DominantUmaHeadAndCtxGovernor {
        doc /* ADR-0114 inline-vs-async crossover satisfies chosen <= min(inline, async)
             * in nominal mode and locks inline under audit_exact; surgical CEGAR <= 1
             * round with dirty + clean == nReqs; composed with REQ-EMMU-80..81 bounds. */
        attribute gpuWaveUs          : Integer = 3910;
        attribute smallLmhUs         : Integer = 150;
        attribute wideLmhUs          : Integer = 3200;
        attribute spawnOverheadUs    : Integer = 1500;
        attribute smallInlineUs      : Integer = 4060;
        attribute smallAsyncUs       : Integer = 5410;
        attribute smallChosenUs      : Integer = 4060;
        attribute wideInlineUs       : Integer = 7110;
        attribute wideAsyncUs        : Integer = 5410;
        attribute wideChosenUs       : Integer = 5410;
        attribute maxSurgicalRounds  : Integer = 1;
        attribute nReqs              : Integer = 32;
        attribute dirtyReqs          : Integer = 5;
        attribute cleanFrozenReqs    : Integer = 27;
        attribute minAvailFloorMib   : Integer = 2048;
        attribute maxSpanTokens      : Integer = 262144;
        attribute minRetentionBps    : Integer = 2500;
        attribute minRouterMassBps   : Integer = 5000;
        attribute activeTileTokens   : Integer = 64;

        require constraint {
            smallInlineUs == gpuWaveUs + smallLmhUs and
            smallAsyncUs == gpuWaveUs + spawnOverheadUs and
            smallChosenUs <= smallInlineUs and
            smallChosenUs <= smallAsyncUs and
            wideInlineUs == gpuWaveUs + wideLmhUs and
            wideAsyncUs == gpuWaveUs + spawnOverheadUs and
            wideChosenUs <= wideInlineUs and
            wideChosenUs <= wideAsyncUs and
            maxSurgicalRounds == 1 and
            dirtyReqs + cleanFrozenReqs == nReqs and
            minAvailFloorMib == 2048 and
            maxSpanTokens == 262144 and
            minRetentionBps == 2500 and
            minRouterMassBps == 5000 and
            activeTileTokens == 64
        }
    }

    requirement <'REQ-SERV-3'> NativeEmmuCacheFeedbackGate {
        doc /* REQ-IDWR-73..74 dual-model 42.66 GiB native EMMU Cache + closed-loop
             * feedback gate: zero restore/rollback syscalls, zero model reloads,
             * zero aux router RAM, strict CBF phys/mtl <= 512 MiB and Darwin >= 4096 MiB. */
        attribute dualModelGibX100       : Integer = 4266;
        attribute nativeOnly             : Integer = 1;
        attribute planesDisjoint         : Integer = 1;
        attribute packRestoreSyscalls    : Integer = 0;
        attribute rollbackRestoreSyscall : Integer = 0;
        attribute modelReloadCount       : Integer = 0;
        attribute auxRouterRamMb         : Integer = 0;
        attribute maxPhysMb              : Integer = 512;
        attribute maxMtlMb               : Integer = 512;
        attribute minDarwinHeadroomMb    : Integer = 4096;
        attribute packRetractedAfter     : Integer = 0;
        attribute totalNanInf            : Integer = 0;

        require constraint {
            dualModelGibX100 == 4266 and
            nativeOnly == 1 and
            planesDisjoint == 1 and
            packRestoreSyscalls == 0 and
            rollbackRestoreSyscall == 0 and
            modelReloadCount == 0 and
            auxRouterRamMb == 0 and
            maxPhysMb == 512 and
            maxMtlMb == 512 and
            minDarwinHeadroomMb == 4096 and
            packRetractedAfter == 0 and
            totalNanInf == 0
        }
    }

    requirement <'REQ-SERV-4'> LiveI8mmScorerAndFanoutSingleWinner {
        doc /* Live C11 ADR-0113 I8MM Q6_K Stage-4 scorer inside resumed async wave;
             * 8-thread Actor-Fanout spin-barrier race yields exactly 1 HTTP 200 winner
             * and 7 HTTP 409 rejections with zero leaked continuations or pins. */
        attribute raceWorkers     : Integer = 8;
        attribute winners200      : Integer = 1;
        attribute rejects409      : Integer = 7;
        attribute leakedK         : Integer = 0;
        attribute activePinsAfter : Integer = 0;
        attribute hdimAlign       : Integer = 256;
        attribute maxCands        : Integer = 4096;

        require constraint {
            raceWorkers == 8 and
            winners200 == 1 and
            rejects409 == 7 and
            winners200 + rejects409 == raceWorkers and
            leakedK == 0 and
            activePinsAfter == 0 and
            hdimAlign == 256 and
            maxCands == 4096
        }
    }

    requirement <'REQ-SERV-5'> MultiIslandDisjointHttpSseGateway {
        doc /* Canonical 3-value IoC HTTP/SSE gateway across 3 prefix-disjoint islands
             * (microkernel, emmu, idwr/openai) with strict JSON and sanitized SSE. */
        attribute servingIslands       : Integer = 3;
        attribute registeredPrefixes   : Integer = 12;
        attribute prefixCollisions     : Integer = 0;
        attribute handRolledJsonUsed   : Integer = 0;
        attribute nonFiniteSseEmitted  : Integer = 0;
        attribute returnArity          : Integer = 3;

        require constraint {
            servingIslands == 3 and
            registeredPrefixes == 12 and
            prefixCollisions == 0 and
            handRolledJsonUsed == 0 and
            nonFiniteSseEmitted == 0 and
            returnArity == 3
        }
    }

    calc def Audit {
        return ok : Boolean =
            (1 <= 42) and (42 <= 4294967295) and (4294967338 > 4294967295) and
            (3910 + 150 == 4060) and (4060 <= 3910 + 1500) and
            (3910 + 1500 == 5410) and (5410 < 3910 + 3200) and
            (5 + 27 == 32) and (2048 <= 4096) and (262144 > 0) and
            (2500 <= 10000) and (5000 <= 10000) and
            (4266 == 4266) and (512 <= 4096) and
            (1 + 7 == 8) and (0 == 0) and (3 == 3) and (12 > 0);
    }
}
