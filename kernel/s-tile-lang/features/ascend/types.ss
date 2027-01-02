;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export STileLangAscendFeatureScopeType)

(def STileLangAscendFeatureScopeType
  (make-feature-scope-contract
    'kernel/s-tile-lang/ascend-feature-scope
    'ascend
    's-tile-lang-ascend
    'huawei-ascend-davinci-dual-simt-and-bulk-pipe-backend
    required-export-slot: 'AscendBackend.))
