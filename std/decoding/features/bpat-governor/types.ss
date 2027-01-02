;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdDecodingBpatGovernorFeatureScopeType)

(def StdDecodingBpatGovernorFeatureScopeType
  (make-feature-scope-contract
    'std/decoding/bpat-governor-feature-scope
    'bpat-governor
    'std-decoding-bpat-governor
    'shannon-bpat-renewal-reward-governor
    required-export-slot: 'BpatGovernorDecodingProto.))
