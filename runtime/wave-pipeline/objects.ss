;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Published Core POO Scope Object for `Runtime.wave-pipeline` DI Module (ADR-0097).

(import (only-in :clan/poo/object .o)
        "dynamic-pipeline.ss")

(export WavePipelineExports.)

(def WavePipelineExports.
  (.o (library := 'tao3k/kontinuum/runtime/wave-pipeline/interface)
      (create-worker-slab-pool := create-worker-slab-pool)
      (dynamic-wave-execute-smp! := dynamic-wave-execute-smp!)
      (dynamic-wave-execute-async! := dynamic-wave-execute-async!)
      (dynamic-wave-await! := dynamic-wave-await!)))
