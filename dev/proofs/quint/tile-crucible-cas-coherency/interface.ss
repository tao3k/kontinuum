;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export TileCrucibleCasCoherencyProof)

(.def TileCrucibleCasCoherencyProof
  identity: 'tile-crucible-cas-coherency
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.funflow-formal-cas-skip
          kontinuum.cap.pareto-self-crystallization
          kontinuum.cap.quiescent-catalog-hotswap)
  core:
  (.o admissions: (.o)
      scope-contract: TileCrucibleCasCoherencyProofScopeType
      exports:
      (.o descriptor: impl.TileCrucibleCasCoherencyDescriptor
          funflow: impl.TileCrucibleCasCoherencyFunflow))
  features: (.o))
