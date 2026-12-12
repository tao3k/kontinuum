;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export HybridSsmCowCheckpointProof)

(.def HybridSsmCowCheckpointProof
  identity: 'hybrid-ssm-cow-checkpoint
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.hybrid-ssm-cow-checkpoint)
  core:
  (.o admissions: (.o)
      scope-contract: HybridSsmCowCheckpointProofScopeType
      exports:
      (.o descriptor: impl.HybridSsmCowCheckpointDescriptor))
  features: (.o))
