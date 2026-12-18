;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature interface for `(residency +idwr-mesh)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature)

(.def Feature
  requires: '(residency/request-cascade
              residency/triple-overlap-scheduler
              residency/idwr-context-folding
              residency/idwr-tape-prewarm
              residency/idwr-natural-fork
              residency/idwr-nodecode-collapse
              residency/idwr-span-stream
              epistemic-collapse/think-oopp
              epistemic-collapse/jacobi-lookahead
              dynamical-stability/wavefront-bridge)
  implied-modules: '()
  refine: EnableResidencyIdwrMesh
  contract: ResidencyIdwrMeshFeatureContract)
