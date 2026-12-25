;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export CudaBoundedSmemFlashAttnProof)

(.def CudaBoundedSmemFlashAttnProof
  identity: 'cuda-bounded-smem-flash-attn
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.cuda-bounded-smem-flash-attn)
  core:
  (.o admissions: (.o)
      scope-contract: CudaBoundedSmemFlashAttnProofScopeType
      exports:
      (.o descriptor: impl.CudaBoundedSmemFlashAttnDescriptor))
  features: (.o))
