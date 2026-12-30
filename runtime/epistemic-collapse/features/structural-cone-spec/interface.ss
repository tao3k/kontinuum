;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature descriptor for `(decode +structural-cone-spec)`.

(import (only-in :clan/poo/object .def .o)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss" "./objects.ss"))

(.def Feature
  name: 'structural-cone-spec
  requires: '(epistemic-collapse/serving-regime-mop epistemic-collapse/structural-grammar epistemic-collapse/jacobi-lookahead)
  scope-contract: DecodeStructuralConeSpecFeatureContract
  exports:
  (.o structural-cone-spec: StructuralConeSpecFeatureExports.))
