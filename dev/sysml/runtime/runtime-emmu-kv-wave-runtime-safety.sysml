// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvWaveRuntimeSafety {
  requirement <'REQ-RUNTIME-EMMU-KV-WAVE-RUNTIME-01'> RuntimeEmmuKvWaveRuntimeSafety {
    doc /* runtime/emmu-kv/emmu-wave-runtime.ss hardens MTP draft seed extraction against NaN/Inf/bignum crashes, bounds proposed tokens strictly inside [0, vocab_size) stopping cleanly before EOS, validates finite co-execution plans, and pre-interns immutable zero-length vectors to eliminate empty-buffer allocations. */
  }
}
