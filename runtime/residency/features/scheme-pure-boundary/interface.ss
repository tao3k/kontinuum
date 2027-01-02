;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +scheme-pure-boundary)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuSchemePureBoundaryFeatureContract)
        (only-in "./objects.ss" EnableEmmuSchemePureBoundary))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuSchemePureBoundary
  contract: EmmuSchemePureBoundaryFeatureContract)
