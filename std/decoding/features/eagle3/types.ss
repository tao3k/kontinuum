;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdDecodingEagle3FeatureScopeType)

(def StdDecodingEagle3FeatureScopeType
  (make-feature-scope-contract
    'std/decoding/eagle3-feature-scope
    'eagle3
    'std-decoding-eagle3
    'pure-eagle3-feature-tree-decoding-spec
    required-export-slot: 'Eagle3DecodingProto.))
