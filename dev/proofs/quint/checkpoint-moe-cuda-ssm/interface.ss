;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export CheckpointMoeCudaSsmProof)

(.def CheckpointMoeCudaSsmProof
  identity: 'checkpoint-moe-cuda-ssm
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.checkpoint-moe-cuda-ssm)
  core:
  (.o admissions: (.o)
      scope-contract: CheckpointMoeCudaSsmProofScopeType
      exports:
      (.o descriptor: impl.CheckpointMoeCudaSsmDescriptor))
  features: (.o))
