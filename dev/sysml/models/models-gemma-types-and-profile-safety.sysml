// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelsGemmaTypesAndProfileSafety {
  requirement <'REQ-MODELS-GEMMA-TYPES-01'> GemmaTypesAndProfileSafety {
    doc /* models/gemma/types.ss replaces bare Object slots in GemmaScopeType with field-level GemmaBaseProtoType and Gemma4ProfileProtoType backed by load-time immutable O(1) mode hash sets, an O(1) eq-hash canonical Gemma-4 geometry LUT, GDN head divisibility, and exact global+sliding layer count conservation. */
  }
}
