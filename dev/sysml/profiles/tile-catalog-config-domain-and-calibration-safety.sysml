// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileCatalogConfigDomainAndCalibrationSafety {
  private import ScalarValues::*;

  requirement def SramAndPathSafetyReq {
    doc /* TileCatalog enforces 256B-aligned SRAM ceilings in [8192, 65536], safe non-empty profile and platform IDs, and traversal-free catalog-bundle-dir strings. */
  }

  requirement def CalibrationAndFirewallSealsReq {
    doc /* Calibration factors stay finite in [0.25, 4.0], drift-threshold-bps stays in [10100, 30000], and digest-seal/turn-pin/zero-eval remain strictly true. */
  }

  part def TileCatalogConfigModule {
    attribute sourcePath : String = "profiles/config/tile-catalog.ss";
    attribute minSramBytes : Integer = 8192;
    attribute maxSramBytes : Integer = 65536;
  }
}
