;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +spine-lda-wavefront)`
;;; (`runtime/wavefront/features/spine-lda-wavefront/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SpineLdaWavefrontIface)
  DecodeSpineLdaWavefrontFeatureContract)

(interface SpineLdaWavefrontIface
  (open-wavefront! pager model-id layers wave max-k max-spine)
  (pin-spine! sw layer-idx eids-u32)
  (migrate-slot! sw layer-idx slot-idx new-eid cooldown-epochs emergency?)
  (run-scheme-planned! sw eids-u32 wts-f32 k-max k-min tau-milli max-cold
                       align-mode release-cold? out-act-f32)
  (run-wavefront! sw eids-u32 wts-f32 k-max k-min tau-milli max-cold
                  align-mode release-cold? out-act-f32)
  (close! sw)
  (l2-drift-milli ref-l2 cand-l2)
  (contract-admitted? anon-bytes copy-bytes peak-mtl-mb lda-drift-milli
                      cos-sim-milli spine-hit-pct scatter-ok layers-executed
                      max-active-big total-nan-inf))

(def DecodeSpineLdaWavefrontFeatureContract
  (make-feature-scope-contract
    'decode/spine-lda-wavefront-feature
    'spine-lda-wavefront
    'decode-spine-lda-wavefront
    'decode-persistent-hot-spine-analytic-l2-lda-wavefront
    required-export-slot: 'spine-lda-wavefront-iface))
