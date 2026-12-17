;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +unified-wave-compiler)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler)

(export DecodeUnifiedWaveCompilerExports
        EnableDecodeUnifiedWaveCompiler)

(def DecodeUnifiedWaveCompilerExports
  (.o (feature := 'decode-unified-wave-compiler)
      (implementation := 'single-authority-parametric-tape-compiler)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/unified-wave-compiler/interface)
      (coordinator := UnifiedWaveCompilerCoordinator.)
      (contract := DecodeUnifiedWaveCompilerContract)
      (summary := unified-wave-compiler-summary)
      (dyadic-batch-class := dyadic-batch-class)
      (dyadic-class? := dyadic-class?)
      (dyadic-class-index := dyadic-class-index)
      (dyadic-class-lower := dyadic-class-lower)
      (plan-prefill-chunks := plan-prefill-chunks)
      (prefill-wave-count := prefill-wave-count)
      (snapshot-policy := snapshot-dispatch-policy)
      (policy-dyadic-compatible? := policy-snapshot-dyadic-compatible?)
      (create-shared-cell := create-shared-encoder-cell)
      (shared-cell-closed? := shared-encoder-cell-closed?)
      (shared-cell-bound? := shared-encoder-cell-bound?)
      (shared-cell-get-or-bind! := shared-encoder-cell-get-or-bind!)
      (shared-cell-record-compile! := shared-encoder-cell-record-compile!)
      (shared-cell-invalidate-policy! := shared-encoder-cell-invalidate-policy!)
      (shared-cell-invalidate-library! := shared-encoder-cell-invalidate-library!)
      (shared-cell-close! := shared-encoder-cell-close!)
      (shared-cell-telemetry := shared-encoder-cell-telemetry)))

(def (EnableDecodeUnifiedWaveCompiler (inherited :~ object?))
  (.o (:: self inherited)
      (unified-wave-compiler := DecodeUnifiedWaveCompilerExports)))
