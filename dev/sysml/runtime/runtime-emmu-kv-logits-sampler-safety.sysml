// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvLogitsSamplerSafety {
  requirement <'REQ-RUNTIME-EMMU-KV-LOGITS-SAMPLER-01'> LogitsSamplerSafety {
    doc /* runtime/emmu-kv/logits-sampler.ss enforces fail-closed finite FP64 sampling parameter validation and NaN/Inf-proof bias clamping, eliminates per-token atomic CAS in thread-local top-K tracking with O(1) tail fast-reject, and applies bit-exact FP64 log-sum-exp tail skipping and raw-space stochastic threshold hoisting. */
  }
}
