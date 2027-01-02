;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export DflashRuntimeFeatureScopeType)

(def DflashRuntimeFeatureScopeType
  (make-feature-scope-contract
    'runtime/epistemic-collapse/dflash-runtime-feature-scope
    'dflash-runtime
    'epistemic-collapse-dflash-runtime
    'silicon-dflash-block-diffusion-runtime-adapter
    required-export-slot: 'DflashDecodingProto.))
