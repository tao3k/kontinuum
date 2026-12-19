;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +upward-compiler)` (ADR-0191).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuUpwardCompilerFeatureContract)
        (only-in "./objects.ss" EnableEmmuUpwardCompiler))

(export Feature)

(.def Feature
  requires: '(emmu-kv/epistemic-tlb)
  implied-modules: '()
  refine: EnableEmmuUpwardCompiler
  contract: EmmuUpwardCompilerFeatureContract)
