;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +kbp-bilinear-decoder)`
;;; (`runtime/epistemic-collapse/features/kbp-bilinear-decoder/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (struct-out kbp-progressive-bitplane-decoder)
  (interface-out KbpBilinearDecoderFactoryIface)
  DecodeKbpBilinearDecoderFeatureContract)

(defstruct kbp-progressive-bitplane-decoder
  ((kbp-pager          : :t)
   (x-f32              : :f32vector)
   (w-msb-f32          : :f32vector)
   (w-lsb-f32          : :f32vector)
   (n-rows             : :fixnum)
   (n-cols             : :fixnum)
   (row-start          : :fixnum)
   (token-vocab        : :vector)
   (plane0-bytes       : :fixnum)
   (plane1-bytes       : :fixnum)
   (cached-y0-box      : :t)       ;; last-resort fallback only when key was evicted
   (y0-cache-mu        : :t)       ;; protects per-request bounded FIFO residual cache
   (y0-cache-map       : :t)       ;; (req-id . step-idx) -> f32vector
   (y0-cache-order-b   : :t)       ;; box of FIFO insertion keys (length <= y0-cache-cap)
   (y0-cache-cap       : :fixnum)  ;; strict upper bound preventing memory leaks
   (y0-cache-evict-b   : :t)       ;; atomic-fxbox FIFO evictions
   (plane0-evals-b     : :t)
   (plane1-skips-b     : :t)
   (plane1-upgrades-b  : :t)
   (plane0-recomp-b    : :t)
   ;; Live floor-budget coupling to `HybridComputeOffloadRouter` + strict cache-miss tracking
   (hybrid-router-b    : :t)
   (slot-layer-b       : :t)
   (slot-expert-b      : :t)
   (p1-denied-b        : :t)
   (cache-miss-b       : :t))
  final: #t)

(interface KbpBilinearDecoderFactoryIface
  (make-pager-decoder kbp-pager x-f32 n-rows n-cols token-vocab row-start plane0-bytes plane1-bytes cache-cap)
  (make-bilinear-decoder w-msb-f32 w-lsb-f32 x-f32 n-rows n-cols token-vocab plane0-bytes plane1-bytes cache-cap)
  (telemetry-snapshot)
  (reset-telemetry!))

(def DecodeKbpBilinearDecoderFeatureContract
  (make-feature-scope-contract
    'decode/kbp-bilinear-decoder-feature
    'kbp-bilinear-decoder
    'decode-kbp-bilinear-decoder
    'decode-progressive-bitplane-and-bilinear-residual-decoder
    required-export-slot: 'kbp-bilinear-decoder-factory-iface))
