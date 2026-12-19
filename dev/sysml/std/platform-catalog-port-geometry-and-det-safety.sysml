// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumPlatformCatalogPortGeometryAndDetSafety {
  private import ScalarValues::*;

  part def PlatformCatalogPortGeometryAndDetBoundary {
    attribute sourceModule : String = "std/contracts/platform-catalog-port-capability.ss";
    attribute maxValidKvDtype : Integer = 15;
    attribute minFormatKind : Integer = 0;
    attribute maxFormatKind : Integer = 2;
    attribute minDetFlag : Integer = -1;
    attribute maxDetFlag : Integer = 1;
    attribute rejectNegativeDigestFields : Boolean = true;
  }

  requirement def PlatformCatalogPortGeometryAndDetSafetyReq {
    doc /* Tier-1 PlatformCatalogPortCap must reject out-of-range KV dtypes,
           negative DAG digest fields, out-of-range hermetic format/det codes,
           and fail closed to det-flag -1 on invalid capability responses. */
  }
}
