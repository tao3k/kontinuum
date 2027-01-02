// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package InferenceProfileRecordContractAndDecodeSafety {
  private import ScalarValues::*;

  part def ProfileRecordKdtPart {
    attribute ruleCount : Integer;
    attribute packedWords : Integer;
    attribute minB : Integer;
    attribute maxB : Integer;
    attribute maxSramBytes : Integer;
    attribute digestNonZero : Boolean;
  }

  requirement def <R1> ValidatedKdtRuleBoundsBeforePacking {
    doc /* Validate uint32 bounds, 1 <= min-b <= max-b, 1 <= min-n <= max-n, and non-empty kernel-name in pack-kernel-dispatch-rules-u32. */
  }

  requirement def <R2> ConsistentFnv64DigestAndNonNegativeSram {
    doc /* Enforce identical rule validity and uint32 max-sram-bytes in kernel-dispatch-table-digest-fnv64 with non-zero FNV-64 output. */
  }

  part profileKdt : ProfileRecordKdtPart {
    attribute :>> ruleCount = 2;
    attribute :>> packedWords = 16;
    attribute :>> minB = 1;
    attribute :>> maxB = 65536;
    attribute :>> maxSramBytes = 32768;
    attribute :>> digestNonZero = true;
  }
}
