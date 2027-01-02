;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdDecodingConceptQuotientFeatureScopeType)

(def StdDecodingConceptQuotientFeatureScopeType
  (make-feature-scope-contract
    'std/decoding/concept-quotient-feature-scope
    'concept-quotient
    'std-decoding-concept-quotient
    'multi-rate-concept-manifold-and-vocab-quotient-spec
    required-export-slot: 'ConceptQuotientDecodingProto.))
