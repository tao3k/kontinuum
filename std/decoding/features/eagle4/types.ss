;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdDecodingEagle4FeatureScopeType)

(def StdDecodingEagle4FeatureScopeType
  (make-feature-scope-contract
    'std/decoding/eagle4-feature-scope
    'eagle4
    'std-decoding-eagle4
    'pure-eagle4-scalable-tree-decoding-spec
    required-export-slot: 'Eagle4DecodingProto.))
