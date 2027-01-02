// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesPlatformsTilePrototypesSafety {
  requirement def SiliconTargetContractAndTileStagingSafety {
    doc /* profiles/platforms/tile-prototypes.ss enforces eagerly materialized
         * POO silicon target contracts, O(1) canonical prototype validation,
         * positive SRAM ceilings, positive tile/dispatch dimensions, and
         * 0-ULP custody across Apple Silicon and CUDA targets. */
  }

  part def SiliconTargetTilePrototypeRegistry {
    attribute sourcePath : String = "profiles/platforms/tile-prototypes.ss";
    attribute leanProof  : String = "dev/proofs/lean/EmmuConvergenceSkipCompactActSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/profiles_platforms_tile_prototypes_safety_spec.qnt";
  }
}
