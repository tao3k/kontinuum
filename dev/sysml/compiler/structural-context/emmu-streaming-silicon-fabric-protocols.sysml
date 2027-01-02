// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Formal Structural Contract #39 (ADR-0119):
//   Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric
//   (`KontinuumEmmuStreamingSiliconFabricProtocols`).
//
// Composes ADR-0118 (`DualSiliconBank` + `ResumableWaveRegistry`) with
// ADR-0128 byte-budgeted UMA headroom clamping and commit-barrier monotonic
// SSE streaming (`REQ-SSF-01..06`, 12 formal witnesses).

package KontinuumEmmuStreamingSiliconFabricProtocols {
    private import ScalarValues::*;

    requirement def ReqSsfByteBudgetFailClosed {
        doc /* REQ-SSF-01: Live Mach UMA byte budget never exceeds static cap,
               fails closed to min(staticCap, fallbackCap) on probe error, and
               clamps to 0 whenever umaAvailBytes <= minReserveBytes. */
    }

    requirement def ReqSsfIdleOnlyByteEviction {
        doc /* REQ-SSF-02: Byte-budget eviction never touches active bytes
               (needEvictBytes <= idleBytes) and guarantees post-eviction
               active + (idle - needEvict) + incoming <= effBudget on admission. */
    }

    requirement def ReqSsfCursorMonotonicPartition {
        doc /* REQ-SSF-03: Commit-barrier SSE cursor rejects replay (< committed)
               and ahead (> committed) with 409 and 0 emitted tokens, and
               partitions [0, totalTokens) into contiguous non-overlapping chunks. */
    }

    requirement def ReqSsfMidStreamZeroPinPark {
        doc /* REQ-SSF-04: Mid-stream UMA critical pressure or byte-budget
               exhaustion parks cleanly with pinnedLeases == 0, emitCount == 0,
               and nextCommittedSeq == committedSeq (zero cursor drift). */
    }

    requirement def ReqSsfMidParkFirewallDowngrade {
        doc /* REQ-SSF-05: Mid-park Causal Firewall quarantine forces
               SEG_EMIT_QUARANTINE with effectiveAuditExact == true,
               forceFullRestore == true, and allowEscapeCompaction == false. */
    }

    requirement def ReqSsfStrictTenantAndTtlSeal {
        doc /* REQ-SSF-06: Streaming start/resume enforces non-zero u32 tenant
               ownership (403 on zero/mismatch) and monotonic bounded TTL (410). */
    }

    calc def ValidU32Tenant {
        in tenant : Integer;
        return ok : Boolean = tenant >= 1 and tenant <= 4294967295;
    }

    calc def ByteBudgetFailClosedOk {
        in staticCap : Integer;
        in umaAvail : Integer;
        in minReserve : Integer;
        in probeOk : Boolean;
        in fallbackCap : Integer;
        in effBudget : Integer;
        return ok : Boolean =
            effBudget >= 0 and
            effBudget <= staticCap and
            (if not probeOk ? (effBudget <= fallbackCap)
             else (if umaAvail <= minReserve ? (effBudget == 0)
                   else true));
    }

    calc def ByteEvictionConservedOk {
        in activeBytes : Integer;
        in idleBytes : Integer;
        in incomingBytes : Integer;
        in effBudget : Integer;
        in needEvict : Integer;
        in admitOk : Boolean;
        return ok : Boolean =
            needEvict >= 0 and
            needEvict <= idleBytes and
            (if admitOk ?
                ((activeBytes + (idleBytes - needEvict) + incomingBytes) <= effBudget)
             else
                (needEvict == idleBytes));
    }

    calc def CursorReplayOrAheadBlockedOk {
        in committedSeq : Integer;
        in resumeCursor : Integer;
        in emitCount : Integer;
        in rejected : Boolean;
        return ok : Boolean =
            (resumeCursor < committedSeq or resumeCursor > committedSeq) and
            rejected and emitCount == 0;
    }

    calc def CursorContiguousPartitionOk {
        in committedSeq : Integer;
        in totalTokens : Integer;
        in chunkTokens : Integer;
        in emitStart : Integer;
        in emitEnd : Integer;
        in emitCount : Integer;
        in nextStart : Integer;
        return ok : Boolean =
            committedSeq >= 0 and
            committedSeq < totalTokens and
            emitStart == committedSeq and
            emitCount > 0 and
            emitCount <= chunkTokens and
            emitEnd == committedSeq + emitCount and
            emitEnd <= totalTokens and
            nextStart == emitEnd;
    }

    calc def MidStreamParkSafeOk {
        in committedSeq : Integer;
        in nextSeq : Integer;
        in pinnedLeases : Integer;
        in emitCount : Integer;
        return ok : Boolean =
            pinnedLeases == 0 and emitCount == 0 and nextSeq == committedSeq;
    }

    calc def MidParkFirewallRollbackOk {
        in liveFirewallQuarantined : Boolean;
        in effectiveAuditExact : Boolean;
        in forceFullRestore : Boolean;
        in allowEscapeCompaction : Boolean;
        return ok : Boolean =
            (if liveFirewallQuarantined ?
                (effectiveAuditExact and forceFullRestore and (not allowEscapeCompaction))
             else true);
    }

    calc def Audit {
        // 12 formal witnesses across REQ-SSF-01..06
        attribute w1  : Boolean = ByteBudgetFailClosedOk(268435456, 16000000000, 536870912, true,  67108864, 268435456);
        attribute w2  : Boolean = ByteBudgetFailClosedOk(268435456, 16000000000, 536870912, false, 67108864, 67108864);
        attribute w3  : Boolean = ByteBudgetFailClosedOk(268435456, 268435456,   536870912, true,  67108864, 0);
        attribute w4  : Boolean = ByteEvictionConservedOk(64000000, 128000000, 64000000, 200000000, 56000000, true);
        attribute w5  : Boolean = ByteEvictionConservedOk(180000000, 40000000, 64000000, 200000000, 40000000, false);
        attribute w6  : Boolean = CursorReplayOrAheadBlockedOk(32, 16, 0, true);
        attribute w7  : Boolean = CursorReplayOrAheadBlockedOk(32, 48, 0, true);
        attribute w8  : Boolean = CursorContiguousPartitionOk(0, 64, 16, 0, 16, 16, 16);
        attribute w9  : Boolean = CursorContiguousPartitionOk(48, 64, 24, 48, 64, 16, 64);
        attribute w10 : Boolean = MidStreamParkSafeOk(16, 16, 0, 0);
        attribute w11 : Boolean = MidParkFirewallRollbackOk(true, true, true, false);
        attribute w12 : Boolean = ValidU32Tenant(1001) and (not ValidU32Tenant(0)) and (not ValidU32Tenant(4294967296));
        return ok : Boolean = w1 and w2 and w3 and w4 and w5 and w6 and w7 and w8 and w9 and w10 and w11 and w12;
    }
}
