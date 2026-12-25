;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export PiecewiseGraphCaptureCacheProof)

(.def PiecewiseGraphCaptureCacheProof
  identity: 'piecewise-graph-capture-cache
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.piecewise-graph-capture-cache)
  core:
  (.o admissions: (.o)
      scope-contract: PiecewiseGraphCaptureCacheProofScopeType
      exports:
      (.o descriptor: impl.PiecewiseGraphCaptureCacheDescriptor))
  features: (.o))
