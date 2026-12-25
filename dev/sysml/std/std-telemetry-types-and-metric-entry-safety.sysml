// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdTelemetryTypesAndMetricEntrySafety {
  requirement <'REQ-STD-TELEMETRY-TYPES-METRIC-ENTRY-01'> StdTelemetryMetricEntrySafety {
    doc /* std/telemetry/types.ss enforces algebraic metric-entry coherence (non-empty name, non-negative count, zero-count implies zero sum/max/last, positive-count implies max >= last), safe fixnum mean quotient, and single-pass O(1)-key-lookup bitmask validation via +metric-alist-key-bit-table+ for MetricAlistEntryType. */
  }
}
