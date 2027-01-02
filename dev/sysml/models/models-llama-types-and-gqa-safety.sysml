// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelsLlamaTypesAndGqaSafety {
  requirement <'REQ-MODELS-LLAMA-TYPES-01'> LlamaTypesAndGqaSafety {
    doc /* models/llama/types.ss replaces bare Object slots in LlamaScopeType with field-level LlamaSpecProtoType and LlamaConcreteSpecProtoType, enforces GQA divisibility and no-QKV-bias/no-QK-norm invariants, and provides O(1) eq-hash KV dtype and canonical geometry lookup tables. */
  }
}
