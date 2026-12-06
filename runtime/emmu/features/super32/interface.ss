;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +super32)` (ADR-0097).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuSuper32FeatureContract)
        (only-in "./objects.ss" EnableEmmuSuper32))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuSuper32
  contract: EmmuSuper32FeatureContract)
