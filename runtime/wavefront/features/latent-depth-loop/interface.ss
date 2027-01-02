;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Feature Interface for `(wavefront +latent-depth-loop)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./func.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss" "./func.ss" "./objects.ss"))

(.def Feature
  requires:        '()
  implied-modules: '()
  refine:          EnableLatentDepthLoopFeature
  contract:        LatentDepthLoopFeatureContract)
