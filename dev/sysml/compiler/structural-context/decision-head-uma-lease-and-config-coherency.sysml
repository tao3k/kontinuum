// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXII (Wave-15 / Defect M29a-M29c):
// Decision-Head Metal UMA Exclusive Lease, Watermark/Epoch-Bound Prefix-Anchor
// Safety, and Live Dynamic-Config <-> Probationary-Distiller Coherency.

package DecisionHeadUmaLeaseAndConfigCoherency {
  private import ScalarValues::*;

  part def DecisionHeadUmaLeaseGovernor {
    attribute slabBytes : Integer = 128;
    attribute zeroCffi : Boolean = true;
    attribute exclusiveMountLease : Boolean = true;
    attribute watermarkBoundAnchor : Boolean = true;
  }

  part def CoherentDynamicConfigBridge {
    attribute semanticPurgesDistiller : Boolean = true;
    attribute resourcePreservesWarm : Boolean = true;
    attribute liveHttpPollSync : Boolean = true;
  }

  requirement def <'REQ-DHUC-1'> SemanticDynamicConfigDistillerCoherency {
    doc /* Live Runtime.config sync MUST propagate enable-thinking, fact-projection-mode,
           and gdn-snapshot-slots into TurnQuiescentConfigFence and CoherentServingLeaseSlab,
           and MUST purge probationary L2->L0 distiller candidates whenever policy-epoch advances. */
  }

  requirement def <'REQ-DHUC-2'> ExclusiveMetalUmaMountLease {
    doc /* Mounted Metal decision-head act-buf, command tape, and logits readback MUST be
           governed by an exclusive zero-C/FFI still-slab lease + monotonic generation fence
           spanning zero-copy GPU blits and resident evaluation, ensuring zero UMA clobbers. */
  }

  requirement def <'REQ-DHUC-3'> WatermarkAndEpochBoundPrefixAnchor {
    doc /* Cross-turn M15 GDN decision-head prefix-anchor caches MUST bind (slot-id, slot-epoch,
           world-epoch, policy-epoch) and evict fail-closed whenever slot-id >= soft-slot-limit
           or any bound epoch drifts, ensuring zero draining pins and zero ABA slot restores. */
  }

  requirement def <'REQ-DHUC-4'> ZeroCffiStillSlabBudget {
    doc /* DecisionHeadUmaLeaseGovernor MUST reside in Std.Algorithms with zero C/FFI imports,
           using a single 128B immortal still u64vector slab and O(1) zero-alloc hot gates. */
  }
}
