;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SmpSpecCoexecAndCudaLoopedSelectiveProof)

(.def SmpSpecCoexecAndCudaLoopedSelectiveProof
  identity: 'smp-spec-coexec-and-cuda-looped-selective
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.smp-spec-coexec-and-cuda-looped-selective)
  core:
  (.o admissions: (.o)
      scope-contract: SmpSpecCoexecAndCudaLoopedSelectiveProofScopeType
      exports:
      (.o descriptor: impl.SmpSpecCoexecAndCudaLoopedSelectiveDescriptor))
  features: (.o))
