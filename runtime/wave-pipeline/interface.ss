;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical independent `Runtime.wave-pipeline` Yuanxu DI Module Interface (ADR-0097).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export WavePipeline
        (import: "types.ss")
        (import: "objects.ss"))

(.def WavePipeline
  identity: 'wave-pipeline
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.true-smp-chase-lev)
  core: (.o admissions: (.o)
            scope-contract: WavePipelineScopeType
            exports: WavePipelineExports.)
  features: '())
