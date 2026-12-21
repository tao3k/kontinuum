;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdDecodingDflashFeatureScopeType)

(def StdDecodingDflashFeatureScopeType
  (make-feature-scope-contract
    'std/decoding/dflash-feature-scope
    'dflash
    'std-decoding-dflash
    'pure-dflash-block-diffusion-decoding-spec
    required-export-slot: 'DflashDecodingProto.))
