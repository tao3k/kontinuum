// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesPlatformsAppleSiliconProSafety {
  requirement def AppleSiliconProMachineSealAndLutSafety {
    doc /* profiles/platforms/apple-silicon-pro.ss enforces load-time JSON
         * machine-spec validation, eager materialization of C3-MRO concrete
         * machine slices, O(1) calibration factor LUT lookup, and op-catalog
         * sealing. */
  }

  part def AppleSiliconProMachine {
    attribute sourcePath : String = "profiles/platforms/apple-silicon-pro.ss";
    attribute leanProof  : String = "dev/proofs/lean/ContinuationDecisionDemand.lean";
    attribute quintSpec  : String = "dev/proofs/quint/profiles_platforms_apple_silicon_pro_safety_spec.qnt";
  }
}
