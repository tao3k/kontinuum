;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SpeculativeHybridSsmRingProof)

(.def SpeculativeHybridSsmRingProof
  identity: 'speculative-hybrid-ssm-ring
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.speculative-hybrid-ssm-ring)
  core:
  (.o admissions: (.o)
      scope-contract: SpeculativeHybridSsmRingProofScopeType
      exports:
      (.o descriptor: impl.SpeculativeHybridSsmRingDescriptor))
  features: (.o))
