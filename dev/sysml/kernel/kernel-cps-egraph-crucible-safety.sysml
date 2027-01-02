// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelCpsEgraphCrucibleSafety {
  requirement <'REQ-KERNEL-CPS-EGRAPH-CRUCIBLE-01'> CpsEgraphCrucibleSafety {
    doc /* kernel/tile-crucible/cps-egraph-silicon-crucible.ss enforces Q4_0 32-element dimension alignment, SRAM budget ceiling, canonical {4,8,16} warp normalization, single-pass 0-ULP E-Graph rewrite partitioning, and fail-closed positive-latency Pareto winner selection. */
  }
}
