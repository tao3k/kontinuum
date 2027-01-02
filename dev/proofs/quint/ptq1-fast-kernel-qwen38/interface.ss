;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Ptq1FastKernelQwen38Proof)

(.def Ptq1FastKernelQwen38Proof
  identity: 'ptq1-fast-kernel-qwen38
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.ptq1-fast-kernel-qwen38)
  core:
  (.o admissions: (.o)
      scope-contract: Ptq1FastKernelQwen38ProofScopeType
      exports:
      (.o descriptor: impl.Ptq1FastKernelQwen38Descriptor))
  features: (.o))
