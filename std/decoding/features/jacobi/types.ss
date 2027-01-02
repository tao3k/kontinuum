;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdDecodingJacobiFeatureScopeType)

(def StdDecodingJacobiFeatureScopeType
  (make-feature-scope-contract
    'std/decoding/jacobi-feature-scope
    'jacobi
    'std-decoding-jacobi
    'pure-jacobi-fixed-point-decoding-spec
    required-export-slot: 'JacobiDecodingProto.))
