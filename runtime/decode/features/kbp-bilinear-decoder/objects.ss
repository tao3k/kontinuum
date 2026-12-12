;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +kbp-bilinear-decoder)`.

(import (only-in :clan/poo/object .o object?)
        "./decoder.ss")

(export DecodeKbpBilinearDecoderExports
        EnableDecodeKbpBilinearDecoder)

(def DecodeKbpBilinearDecoderExports
  (.o (feature := 'decode-kbp-bilinear-decoder)
      (implementation := 'decode-progressive-bitplane-and-bilinear-residual-decoder)
      (library := 'tao3k/kontinuum/runtime/decode/features/kbp-bilinear-decoder/interface)
      (kbp-bilinear-decoder-factory-iface := (make-kbp-bilinear-decoder-factory-iface))
      (LiveSubstrateActuatorCollector. := LiveSubstrateActuatorCollector.)
      (reference-full-argmax := kbp-reference-full-argmax)
      (bilinear-eval-plane0 := kbp-bilinear-eval-plane0)
      (bilinear-upgrade-plane1 := kbp-bilinear-upgrade-plane1)
      (make-live-decoder := make-live-kbp-progressive-decoder-iface)
      (make-bilinear-decoder := make-bilinear-kbp-progressive-decoder-iface)
      (decoder-stats := live-kbp-decoder-stats)
      (telemetry-snapshot := live-substrate-telemetry-snapshot)
      (reset-telemetry! := reset-live-substrate-telemetry!)))

(def (EnableDecodeKbpBilinearDecoder (inherited :~ object?))
  (.o (:: self inherited)
      (kbp-bilinear-decoder := DecodeKbpBilinearDecoderExports)))
