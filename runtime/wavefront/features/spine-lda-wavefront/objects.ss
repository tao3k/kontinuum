;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +spine-lda-wavefront)`.

(import (only-in :clan/poo/object .o object?)
        "./wavefront.ss")

(export DecodeSpineLdaWavefrontExports
        EnableDecodeSpineLdaWavefront)

(def DecodeSpineLdaWavefrontExports
  (.o (feature := 'decode-spine-lda-wavefront)
      (implementation := 'decode-persistent-hot-spine-analytic-l2-lda-wavefront)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/interface)
      (spine-lda-wavefront-iface := (make-spine-lda-wavefront-iface))
      (SpineLdaWavefront. := SpineLdaWavefront.)
      (open-wavefront! := open-spine-lda-wavefront!)
      (pin-spine! := pin-layer-spine!)
      (migrate-slot! := migrate-layer-spine-slot!)
      (run-scheme-planned! := run-spine-lda-wavefront-scheme-planned!)
      (run-wavefront! := run-spine-lda-wavefront!)
      (close! := close-spine-lda-wavefront!)
      (l2-drift-milli := l2-drift-milli)
      (contract-admitted? := idwr-spine-lda-admitted?)))

(def (EnableDecodeSpineLdaWavefront (inherited :~ object?))
  (.o (:: self inherited)
      (spine-lda-wavefront := DecodeSpineLdaWavefrontExports)))
