;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +residual-state)` (ADR-0191).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuResidualStateFeatureContract)
        (only-in "./objects.ss" EnableEmmuResidualState))

(export Feature)

(.def Feature
  requires: '(emmu-kv/upward-compiler)
  implied-modules: '()
  refine: EnableEmmuResidualState
  contract: EmmuResidualStateFeatureContract)
