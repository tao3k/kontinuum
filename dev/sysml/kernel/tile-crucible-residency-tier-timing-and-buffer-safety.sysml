// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileCrucibleResidencyTierTimingAndBufferSafety {
  requirement <'REQ-KERNEL-RESIDENCY-TIMING-01'> ResidencyTierTimingAndBufferSafety {
    doc /* kernel/tile-crucible/residency-tier-timing.ss enforces distinct valid cross-tier residency transitions, positive finite latency/bandwidth accounting, silent cross-tier denial, and leak-free unwind-protect staging buffer reclamation. */
  }
}
