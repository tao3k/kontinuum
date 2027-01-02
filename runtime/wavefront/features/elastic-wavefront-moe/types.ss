;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +elastic-wavefront-moe)`
;;; (`runtime/wavefront/features/elastic-wavefront-moe/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ElasticWavefrontMoeIface)
  DecodeElasticWavefrontMoeFeatureContract)

(interface ElasticWavefrontMoeIface
  (open-wavefront! pager label layers wave max-k)
  (close-wavefront! ew)
  (run-wavefront! ew eids-u32 wts-f32 k-max k-min tau-milli release-pages? out-act-f32)
  (cosine-sim-milli a b)
  (contract-admitted? anon-b copy-b peak-mtl-mb amort-x pruned-slots
                      cos-milli layers max-ab nan-inf))

(def DecodeElasticWavefrontMoeFeatureContract
  (make-feature-scope-contract
    'decode/elastic-wavefront-moe-feature
    'elastic-wavefront-moe
    'decode-elastic-wavefront-moe
    'decode-epistemic-elastic-wavefront-moe-engine
    required-export-slot: 'elastic-wavefront-moe-iface))
