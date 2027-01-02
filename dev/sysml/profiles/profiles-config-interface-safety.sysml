// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesConfigInterfaceSafety {
  requirement def ProfilesConfigInterfaceSealSafety {
    doc /* Profiles.Config top-level POO domain declaration enforces eager multicore
           materialization of nested prototypes, exact 29-export / 4-tag O(1) immutable
           LUTs, and fail-closed unknown export/tag rejection. */
  }
  part def ProfilesConfigInterface {
    attribute sourceModule = "profiles/config/interface.ss";
    attribute quintSpec = "dev/proofs/quint/profiles_config_interface_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/MmapZeroCopyAndDecoupledSsmPool.lean";
    attribute exportCount = 29;
  }
}
