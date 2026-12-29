;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Feature Interface for `(models/mtl-graph +mcone)`.

(import (only-in :clan/poo/object .def)
        "complete-exports.ss")

(export Feature
        (import: "complete-exports.ss"))

(.def Feature
  requires:        '()
  implied-modules: '()
  refine:          EnableMconeCompleteFeature
  contract:        MconeFeatureContract)
