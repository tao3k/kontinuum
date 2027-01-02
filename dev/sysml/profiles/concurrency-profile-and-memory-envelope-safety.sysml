// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ConcurrencyProfileAndMemoryEnvelopeSafety {
  private import ScalarValues::*;

  requirement def SchemaCheckedPatchAlistReq {
    doc /* apply-concurrency-patch-alist and apply-memory-envelope-patch-alist reject malformed entries, unknown slots, duplicate keys, and wrong value types. */
  }

  requirement def MonotonicWatermarkAndFloorReq {
    doc /* validate-memory-envelope-desc enforces soft < hard < crit and bounded max-unified-mb >= 64 MiB (or 0 for unbounded). */
  }

  requirement def ValidatedParallelGateReq {
    doc /* concurrency-policy-should-parallelize? requires positive batch count and a schema-valid concurrency-profile-desc. */
  }

  part def ConcurrencyCoreModule {
    attribute sourcePath : String = "profiles/inference/concurrency-core.ss";
    attribute minBoundedEnvelopeMb : Integer = 64;
    attribute maxWorkers : Integer = 32;
  }
}
