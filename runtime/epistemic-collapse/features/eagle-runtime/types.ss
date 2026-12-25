;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export EagleRuntimeFeatureScopeType)

(def EagleRuntimeFeatureScopeType
  (make-feature-scope-contract
    'runtime/epistemic-collapse/eagle-runtime-feature-scope
    'eagle-runtime
    'epistemic-collapse-eagle-runtime
    'silicon-eagle3-eagle4-tree-draft-runtime-adapter
    required-export-slot: 'Eagle4DecodingProto.))
