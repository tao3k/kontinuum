// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesInferenceTypesContractSafety {
  requirement <'REQ-PROFILES-INFERENCE-TYPES-CONTRACT-01'> InferenceTypesContractSafety {
    doc /* profiles/inference/types.ss replaces O(N^2) filter loops with single-pass O(N+M) slot bijection and duplicate-dtype fencing, enforces strict memory watermark and speculation/hardware/concurrency bounds, backs all 6 enum types with O(1) immutable eq? sets, and eagerly materializes POO types for multicore safety. */
  }
}
