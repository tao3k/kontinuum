;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export STileLangRocmFeatureScopeType)

(def STileLangRocmFeatureScopeType
  (make-feature-scope-contract
    'kernel/s-tile-lang/rocm-feature-scope
    'rocm
    's-tile-lang-rocm
    'amd-rocm-hip-wave64-cdna-backend
    required-export-slot: 'RocmBackend.))
