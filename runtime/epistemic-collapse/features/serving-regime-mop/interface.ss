;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature descriptor for `(decode +serving-regime-mop)`.

(import (only-in :clan/poo/object .def .o)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss" "./objects.ss"))

(.def Feature
  name: 'serving-regime-mop
  requires: '(epistemic-collapse/epistemic-orchestrator)
  scope-contract: DecodeServingRegimeMopFeatureContract
  exports:
  (.o serving-regime-mop: ServingRegimeMopFeatureExports.))
