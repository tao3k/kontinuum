;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Fp8BlockscaleCudaAsyncMoeProof)

(.def Fp8BlockscaleCudaAsyncMoeProof
  identity: 'fp8-blockscale-cuda-async-moe
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.fp8-blockscale-cuda-async-moe)
  core:
  (.o admissions: (.o)
      scope-contract: Fp8BlockscaleCudaAsyncMoeProofScopeType
      exports:
      (.o descriptor: impl.Fp8BlockscaleCudaAsyncMoeDescriptor))
  features: (.o))
