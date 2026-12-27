;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdDecodingLatentBellmanFeatureScopeType)

(def StdDecodingLatentBellmanFeatureScopeType
  (make-feature-scope-contract
    'std/decoding/latent-bellman-feature-scope
    'latent-bellman
    'std-decoding-latent-bellman
    'bellman-latent-loop-and-dflash-handoff-spec
    required-export-slot: 'LatentBellmanDecodingProto.))
