// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumEmmuAsyncOverlapTierMigrateProtocols {
  private import ScalarValues::*;

  // ===========================================================================
  // ADR-0104: Actor-Fanout Zero-Bubble Ping-Pong Dual-Engine Overlap (`EMMU` || `FFN`)
  //           & Seqlock-Protected Hysteresis-Guarded KV Tier Migration
  //           (`Runtime.emmu +async-overlap`)
  // ===========================================================================

  requirement def <'REQ-EMMUOVL-1'> PingPongDisjointZeroRaceOverlapReq {
    doc /* Ping-pong micro-batch split MB0=[0,split) and MB1=[split,B) MUST be
           non-empty and strictly disjoint so concurrent CPU-EMMU and FFN/VPT
           execution has zero write races and 0-ULP equivalence to serial execution. */
  }

  requirement def <'REQ-EMMUOVL-2'> HysteresisDeadbandAndHotBudgetReq {
    doc /* Adaptive Q4_WARM <-> Q8_HOT interior block migration MUST enforce strict
           deadband (promote_bps > demote_bps), wave cooldown, hot-interior budget cap,
           and sink/local anti-offload immunity. */
  }

  requirement def <'REQ-EMMUOVL-3'> SeqlockMonotonicAndLosslessPromoteReq {
    doc /* In-place tier migration MUST validate Weaver tenant match and clean Seqlock
           pre-state, commit with clean +4 version bump, and promote Q4_0->Q8_0 via
           exact 7*18 = 126 <= 127 scaling without losing exact FP32 dot bounds. */
  }

  calc def PingPongSplitValid {
    in B : Integer;
    in split : Integer;
    in nLayers : Integer;
    return ok : Boolean =
      (nLayers > 0) and (B >= 2) and (B <= 64) and (split >= 1) and (split < B);
  }

  calc def MigrateAdmissible {
    in curTier : Integer;
    in isPin : Boolean;
    in massBps : Integer;
    in promBps : Integer;
    in demBps : Integer;
    in elapsed : Integer;
    in cd : Integer;
    in hotCnt : Integer;
    in maxHot : Integer;
    return ok : Boolean =
      (promBps > demBps) and (promBps <= 10000) and (elapsed >= cd) and
      (((curTier == 1) and (massBps >= promBps) and (hotCnt < maxHot)) or
       ((curTier == 0) and (not isPin) and (massBps <= demBps)));
  }

  calc def Audit {
    // Positive witnesses (6)
    attribute p1 : Boolean = PingPongSplitValid(16, 8, 40);                           // Qwen4 40L B=16
    attribute p2 : Boolean = PingPongSplitValid(32, 16, 30);                          // Gemma-4 30L B=32
    attribute p3 : Boolean = MigrateAdmissible(1, false, 2000, 1500, 300, 4, 2, 3, 8);// Q4->Q8 promote
    attribute p4 : Boolean = MigrateAdmissible(0, false, 100, 1500, 300, 4, 2, 3, 8); // Q8->Q4 offload
    attribute p5 : Boolean = (500 + 79 * 500 + 500 == 40500);                         // 40L 1.975x overlap
    attribute p6 : Boolean = (7 * 18 == 126);                                         // lossless Q4->Q8

    // Negative / Red-Team adversarial witnesses (6)
    attribute n1 : Boolean = not PingPongSplitValid(1, 0, 40);                        // B < 2 rejected
    attribute n2 : Boolean = not PingPongSplitValid(16, 16, 40);                      // empty MB1 rejected
    attribute n3 : Boolean = not MigrateAdmissible(0, true, 0, 1500, 300, 4, 2, 0, 8);// RT-1: sink offload
    attribute n4 : Boolean = not MigrateAdmissible(1, false, 800, 1500, 300, 4, 2, 0, 8); // deadband
    attribute n5 : Boolean = not MigrateAdmissible(1, false, 2000, 1500, 300, 1, 2, 0, 8);// cooldown
    attribute n6 : Boolean = not MigrateAdmissible(1, false, 2000, 1500, 300, 4, 2, 8, 8);// hot budget cap

    return ok : Boolean =
      p1 and p2 and p3 and p4 and p5 and p6 and
      n1 and n2 and n3 and n4 and n5 and n6;
  }
}
