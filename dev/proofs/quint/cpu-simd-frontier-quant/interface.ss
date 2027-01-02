;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export CpuSimdFrontierQuantProof)

(.def CpuSimdFrontierQuantProof
  identity: 'cpu-simd-frontier-quant
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.cpu-simd-frontier-quant)
  core:
  (.o admissions: (.o)
      scope-contract: CpuSimdFrontierQuantProofScopeType
      exports:
      (.o descriptor: impl.CpuSimdFrontierQuantDescriptor))
  features: (.o))
