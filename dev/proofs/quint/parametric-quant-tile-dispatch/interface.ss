;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ParametricQuantTileDispatchProof)

(.def ParametricQuantTileDispatchProof
  identity: 'parametric-quant-tile-dispatch
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.parametric-quant-tile-dispatch)
  core:
  (.o admissions: (.o)
      scope-contract: ParametricQuantTileDispatchProofScopeType
      exports:
      (.o descriptor: impl.ParametricQuantTileDispatchDescriptor))
  features: (.o))
