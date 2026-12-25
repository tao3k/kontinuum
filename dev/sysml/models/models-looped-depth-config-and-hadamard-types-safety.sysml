// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelsLoopedDepthConfigAndHadamardTypesSafety {
  requirement <'REQ-MODELS-LOOPED-DEPTH-01'> LoopedDepthConfigAndHadamardTypesSafety {
    doc /* models/looped-depth/types.ss enforces 0 <= core-start < core-end, 1 <= active-passes <= max-passes, finite non-negative lora-alpha and loop-cd-omega, power-of-two hadamard-block >= 2, and closed loop segment symbols. */
  }
}
