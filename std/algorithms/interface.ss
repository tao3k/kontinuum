;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Algorithms`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Algorithms)

(.def Algorithms
  identity: 'algorithms
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.smooth-roofline
          kontinuum.cap.csr-graph
          kontinuum.cap.spherical-cone-gumbel
          kontinuum.cap.sherman-morrison-rls)
  core:
  (.o admissions: (.o)
      scope-contract: StdAlgorithmsScopeType
      exports:
      (.o prototypes: (.o smooth-roofline: impl.SmoothRooflineOptimizer.
                          csr-graph: impl.CsrGraphAnalyzerBase.
                          spherical-cone-gumbel: impl.SphericalConeGumbelPruner.
                          sherman-morrison-rls: impl.ShermanMorrisonRlsProjector.)))
  features: '(smooth-roofline
              csr-graph
              spherical-cone-gumbel
              sherman-morrison-rls))
