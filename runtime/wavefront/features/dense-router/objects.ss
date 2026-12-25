;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +dense-router)`.

(import (only-in :clan/poo/object .o object?)
        "./router.ss")

(export DecodeDenseRouterExports
        EnableDecodeDenseRouter)

(def DecodeDenseRouterExports
  (.o (feature := 'decode-dense-router)
      (implementation := 'decode-zero-copy-layer-streaming-dense-router)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/dense-router/interface)
      (dense-router-iface := (make-dense-router-iface))
      (ZeroCopyDenseRouter. := ZeroCopyDenseRouter.)
      (open-from-index! := open-zerocopy-dense-router-from-index!)
      (open! := open-zerocopy-dense-router!)
      (close! := close-zerocopy-dense-router!)
      (run-all! := run-zerocopy-dense-router-all!)
      (contract-admitted? := idwr-zc-dense-router-admitted?)))

(def (EnableDecodeDenseRouter (inherited :~ object?))
  (.o (:: self inherited)
      (dense-router := DecodeDenseRouterExports)))
