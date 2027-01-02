// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelsLlamaPrototypesAndGqaSafety {
  requirement <'REQ-MODELS-LLAMA-OBJECTS-01'> LlamaPrototypesAndGqaSafety {
    doc /* models/llama/objects.ss enforces Llama 3/3.1 POO prototype invariants (even head-dim, exact GQA head divisibility, FFN > hidden, interleaved RoPE, no QKV bias/QK-norm), eager force-object materialization, O(1) cached llama31-8b-config, and exact per-token KV cache sizing. */
  }
}
