;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +dense-router)`
;;; (`runtime/wavefront/features/dense-router/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out DenseRouterIface)
  DecodeDenseRouterFeatureContract)

(interface DenseRouterIface
  (open-from-index! gidx model-id layers)
  (open! gguf-path model-id layers)
  (close! dr)
  (run-all! dr emb-wave-f32 wave-tokens k-max))

(def DecodeDenseRouterFeatureContract
  (make-feature-scope-contract
    'decode/dense-router-feature
    'dense-router
    'decode-dense-router
    'decode-zero-copy-layer-streaming-dense-router
    required-export-slot: 'dense-router-iface))
