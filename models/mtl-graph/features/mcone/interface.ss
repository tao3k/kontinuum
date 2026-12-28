;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `(mtl-graph +mcone)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./func.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss")
        (import: "./func.ss")
        (import: "./objects.ss"))

(.def Feature
  identity: 'mcone
  implementation: 'mcone-speculative-multi-root-search
  tags: '(kontinuum
          kontinuum.layer.models
          kontinuum.feature.mcone
          kontinuum.cap.mcone-speculative-multi-root)
  requires: '()
  implied-modules: '()
  refine: EnableMconeFeature
  contract: MconeFeatureContract
  exports: MconeFeatureExports
  refinement: EnableMconeFeature)
