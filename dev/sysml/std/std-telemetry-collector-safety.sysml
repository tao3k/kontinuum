// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdTelemetryCollectorSafety {
  requirement def StillSlabTelemetrySaturatingAndExportSafety {
    doc /* std/telemetry/collector.ss enforces eagerly materialized POO schemas
         * and mixins, fail-closed sink capacity and symbol-tag initialization,
         * 60-bit saturating counter/sum accumulation without wraparound, and
         * single-pass zero-alloc Prometheus formatting. */
  }

  part def StillTelemetryCollectorEngine {
    attribute sourcePath : String = "std/telemetry/collector.ss";
    attribute leanProof  : String = "dev/proofs/lean/BlockScaledFp8AndCudaAsyncGroupedMoe.lean";
    attribute quintSpec  : String = "dev/proofs/quint/std_telemetry_collector_safety_spec.qnt";
  }
}
