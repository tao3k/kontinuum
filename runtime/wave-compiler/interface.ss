;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical independent `Runtime.wave-compiler` Yuanxu DI Module Interface (`ADR-0097`).
;;; Quantized GEMM, heterogeneous CPU-GPU FFN, vocab-head, and GDN chunk compilers
;;; compose explicitly as `+feature` extensions under `./features/`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export WaveCompiler
        (import: "types.ss")
        (import: "objects.ss"))

(.def WaveCompiler
  identity: 'wave-compiler
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.wave-compiler
          kontinuum.cap.int-matmul
          kontinuum.cap.heterogeneous-graph)
  core: (.o admissions: (.o)
            scope-contract: WaveCompilerScopeType
            exports: WaveCompilerExports.)
  features: '(int-matmul
              heterogeneous-glu
              mixed-quant
              vocab-head
              gdn-chunk
              dynamic-pipeline
              kernel-staging))
