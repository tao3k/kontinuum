;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SchemeDagLoweringHotswapProof)

(.def SchemeDagLoweringHotswapProof
  identity: 'scheme-dag-lowering-hotswap
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.scheme-dag-lowering-hotswap)
  core:
  (.o admissions: (.o)
      scope-contract: SchemeDagLoweringHotswapProofScopeType
      exports:
      (.o descriptor: impl.SchemeDagLoweringHotswapDescriptor))
  features: (.o))
