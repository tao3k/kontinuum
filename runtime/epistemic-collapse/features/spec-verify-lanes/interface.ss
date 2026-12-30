;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature interface for `(decode +spec-verify-lanes)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss" "./objects.ss"))

(.def Feature
  requires: '(epistemic-collapse/sampler-config)
  implied-modules: '()
  refine: EnableDecodeSpecVerifyLanes
  contract: DecodeSpecVerifyLanesFeatureContract)
