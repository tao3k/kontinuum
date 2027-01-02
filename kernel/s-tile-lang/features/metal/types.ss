;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export STileLangMetalFeatureScopeType)

(def STileLangMetalFeatureScopeType
  (make-feature-scope-contract
    'kernel/s-tile-lang/metal-feature-scope
    'metal
    's-tile-lang-metal
    'apple-metal-3-msl-simdgroup-backend
    required-export-slot: 'MetalBackend.))
