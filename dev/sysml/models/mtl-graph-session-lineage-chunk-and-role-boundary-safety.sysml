// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MtlGraphSessionLineageChunkAndRoleBoundarySafety {
  private import ScalarValues::*;

  part def MtlGraphSessionLineageContract {
    attribute slotCap : Integer;
    attribute parentId : Integer;
    attribute epoch : Integer;
    attribute nPrefill : Integer;
    attribute chunkSize : Integer;
    attribute openThinkAfter : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-MODEL-LINEAGE-01'> MtlGraphSessionLineageSafety {
    doc /* MTL-graph session lineage validates session vector structure,
           bounds GDN lineage slot capacity in [1, 64], partitions prefill
           waves into exact <= 64-token contiguous slices, and enforces
           ChatML role-boundary special tokens with non-negative token IDs. */
  }
}
