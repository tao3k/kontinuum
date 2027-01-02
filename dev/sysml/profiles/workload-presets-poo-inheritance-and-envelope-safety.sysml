// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package WorkloadPresetsPooInheritanceAndEnvelopeSafety {
  requirement def R_WorkloadPresetsEnvelopeAndProjectionSafety {
    doc /* profiles/config/presets.ss must eagerly force all built-in POO
           workload presets, validate serving envelope bounds and thinking
           token discipline, and fail closed on invalid presets or malformed
           expected-digest arguments during bundle projection. */
  }
  part def WorkloadPresetCatalogAndProjector {
    attribute modulePath = "profiles/config/presets.ss";
    attribute proofFile = "dev/proofs/lean/EmmuTieredPyramidRingSafety.lean";
    attribute quintSpec = "dev/proofs/quint/workload_presets_poo_inheritance_and_envelope_safety_spec.qnt";
  }
}
