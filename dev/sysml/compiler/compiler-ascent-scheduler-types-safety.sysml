// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerAscentSchedulerTypesSafety {
  requirement <'REQ-COMPILER-ASCENT-SCHEDULER-TYPES-01'> AscentSchedulerTypesSafety {
    doc /* compiler/ascent-scheduler/types.ss validates EDB deltas in O(1) per relation via load-time immutable eq-hash LUT +ascent-edb-arity-table+ and checks SchedulerPlanAlist, WaveFormationAlist, and AscentBenchmarkAlist in single-pass zero-alloc bitmask loops enforcing exact tuple arities, status/tier bounds, and positive tick counters. */
  }
}
