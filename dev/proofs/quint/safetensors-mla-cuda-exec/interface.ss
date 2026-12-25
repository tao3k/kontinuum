;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SafetensorsMlaCudaExecProof)

(.def SafetensorsMlaCudaExecProof
  identity: 'safetensors-mla-cuda-exec
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.safetensors-mla-cuda-exec)
  core:
  (.o admissions: (.o)
      scope-contract: SafetensorsMlaCudaExecProofScopeType
      exports:
      (.o descriptor: impl.SafetensorsMlaCudaExecDescriptor))
  features: (.o))
