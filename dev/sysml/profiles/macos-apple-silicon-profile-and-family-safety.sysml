// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MacosAppleSiliconProfileAndFamilySafety {
  private import ScalarValues::*;

  part def AppleSiliconProfileRegistry {
    attribute tileM : Integer;
    attribute tileN : Integer;
    attribute tileK : Integer;
    attribute maxBatch : Integer;
    attribute sramBytes : Integer;
    attribute sramCapBytes : Integer;
    attribute hwMaxSram : Integer;
    attribute qosTierCode : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-PRF-APPLE-01'> MacosAppleSiliconProfileAndFamily {
    doc /* Apple Silicon M2 Pro / M4 Max POO profiles, overlay staged-spec groups,
           and KernelFamilySpec specialization enforce positive tile dims,
           max-batch >= tile-m, 0 <= sram-bytes <= sram-cap-bytes <= 32768 B
           hardware SRAM ceiling, closed TDP QoS tier enum, duplicate-free spec
           groups, and eagerly forced POO prototypes. */
  }
}
