// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerWireMetricsHooksSafety {
  requirement def AscentMetricsHooksAndProviderSafety {
    doc /* server/wire/metrics-hooks.ss enforces compiled 128B still-slab slot
         * isolation, O(1) slot LUT resolution, fail-closed rejection of negative
         * admission counters and non-procedure telemetry providers, and eager
         * concrete collector materialization. */
  }

  part def AscentSchedulerTelemetryCollector {
    attribute sourcePath : String = "server/wire/metrics-hooks.ss";
    attribute leanProof  : String = "dev/proofs/lean/SchemeDagLowering.lean";
    attribute quintSpec  : String = "dev/proofs/quint/server_wire_metrics_hooks_safety_spec.qnt";
  }
}
