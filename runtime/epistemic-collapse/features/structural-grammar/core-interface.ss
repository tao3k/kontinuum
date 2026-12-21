;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lightweight Yuanxu Feature declaration for `(decode +structured-ir-core)` (`SG-7`).
;;; Exposes ONLY core POO `:gerbil-parser` Typed Structured IR, `StructuredIrPackRegistry.`,
;;; `AdaptiveKvGrammarSynthesizer.`, and `StreamingAstDrafter.` — ZERO experimental
;;; `thought-graph-*` research module imports.

(import (only-in :clan/poo/object .def)
        (only-in "./core-ir.ss"
                 StructuredIrCoreFeatureContract
                 EnableStructuredIrCore))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableStructuredIrCore
  contract: StructuredIrCoreFeatureContract)
