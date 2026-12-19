// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesInferenceOpenjevCompactSafety {
  requirement <'REQ-PROFILES-OPENJEV-COMPACT-01'> OpenjevCompactSafety {
    doc /* profiles/inference/openjev-compact.ss validates all 5 OpenJev transport and decision POO prototypes at load time, enforces the REQ-IDWR-5 Q2T Brier-delta gate, validates aligned dim bounds in plan bytecode emission, and caches compiled plan bytecodes in O(1). */
  }
}
