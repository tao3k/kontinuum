// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesInferenceGemmaFamilySafety {
  requirement <'REQ-PROFILES-GEMMA-FAMILY-01'> GemmaFamilySafety {
    doc /* profiles/inference/gemma-family.ss enforces pre-lowered immutable Google Gemma-4 weight-binding tables, O(1) eq-cached gen-1 WBT and lowered descriptors, eager force-object realization, and fail-closed explicit n-layers/backend/regime/generation validation. */
  }
}
