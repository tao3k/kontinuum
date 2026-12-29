;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `(decode +epistemic-annihilation-plane)` (`A5`).

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature
        EpistemicAnnihilationPlaneExports
        EnableEpistemicAnnihilationPlane)

(.def Feature
  identity: 'epistemic-annihilation-plane
  implementation: 'opt-in-super32-cps-mimo-quotient-trace-jit-plane
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.feature.decode
          kontinuum.feature.epistemic-annihilation-plane
          kontinuum.cap.super32-annihilation
          kontinuum.cap.mimo-wave-coalescer
          kontinuum.cap.canonical-quotient-verifier
          kontinuum.cap.epistemic-trace-jit)
  requires: '()
  exports: EpistemicAnnihilationPlaneExports
  refine: EnableEpistemicAnnihilationPlane
  refinement: EnableEpistemicAnnihilationPlane)
