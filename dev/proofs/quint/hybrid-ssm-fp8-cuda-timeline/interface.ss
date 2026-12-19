;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export HybridSsmFp8CudaTimelineProof)

(.def HybridSsmFp8CudaTimelineProof
  identity: 'hybrid-ssm-fp8-cuda-timeline
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.hybrid-ssm-fp8-cuda-timeline)
  core:
  (.o admissions: (.o)
      scope-contract: HybridSsmFp8CudaTimelineProofScopeType
      exports:
      (.o descriptor: impl.HybridSsmFp8CudaTimelineDescriptor))
  features: (.o))
