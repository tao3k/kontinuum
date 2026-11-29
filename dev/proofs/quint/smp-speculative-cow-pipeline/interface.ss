;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SmpSpeculativeCowPipelineProof)

(.def SmpSpeculativeCowPipelineProof
  identity: 'smp-speculative-cow-pipeline
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.smp-speculative-cow)
  core:
  (.o admissions: (.o)
      scope-contract: SmpSpeculativeCowPipelineProofScopeType
      exports:
      (.o descriptor: impl.SmpSpeculativeCowPipelineDescriptor))
  features: (.o))
