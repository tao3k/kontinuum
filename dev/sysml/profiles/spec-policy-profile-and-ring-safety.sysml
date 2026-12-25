// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package SpecPolicyProfileAndRingSafety {
  private import ScalarValues::*;

  requirement def ZeroRingBudgetFailClosedReq {
    doc /* validate-spec-policy! fails closed when ssm-slot-bytes > 0 and ssm-ring-max-mib <= 0 or ckpts * ssm-slot-bytes exceeds budget. */
  }

  requirement def FinitePriorAndTableShapeReq {
    doc /* validate-spec-policy! verifies finite [0,1] prior weights, non-negative SSM latencies, 9-entry conf-caps, and 13-entry prior tables. */
  }

  requirement def StrictOverlayBooleanTagReq {
    doc /* overlay-spec-policy accepts only inherit, true, or false for boolean override flags and rejects unknown symbols fail-closed. */
  }

  part def SpecProfileModule {
    attribute sourcePath : String = "profiles/inference/spec-profile.ss";
    attribute confCapsLen : Integer = 9;
    attribute priorsLen : Integer = 13;
  }
}
