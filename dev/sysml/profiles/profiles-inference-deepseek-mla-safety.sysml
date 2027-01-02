// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesInferenceDeepseekMlaSafety {
  requirement <'REQ-PROFILES-INFERENCE-DEEPSEEK-MLA-01'> ProfilesInferenceDeepseekMlaSafety {
    doc /* profiles/inference/deepseek-mla.ss eagerly materializes all json-proto and DeepSeek-V3 POO prototypes with force-object, caches immutable lowered descriptors for O(1) lookup, and enforces fail-closed MLA/Sparse-MoE coherence and O(1) eq?-set backend/regime/generation plan validation. */
  }
}
