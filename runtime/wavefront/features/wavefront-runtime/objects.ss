;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +wavefront-runtime)`.

(import (only-in :clan/poo/object .o object?)
        "./runtime.ss")

(export DecodeWavefrontRuntimeExports
        EnableDecodeWavefrontRuntime)

(def DecodeWavefrontRuntimeExports
  (.o (feature := 'decode-wavefront-runtime)
      (implementation := 'decode-aot-scheme-moe-wavefront-scheduler-runtime)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/interface)
      (wavefront-runtime-iface := (make-wavefront-runtime-iface))
      (SchemeWavefrontRuntime. := SchemeWavefrontRuntime.)
      (run-wavefront-range! := scheme-run-wavefront-range!)))

(def (EnableDecodeWavefrontRuntime (inherited :~ object?))
  (.o (:: self inherited)
      (wavefront-runtime := DecodeWavefrontRuntimeExports)))
