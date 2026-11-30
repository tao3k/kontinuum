;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SpeculativeCoexecDfaSamplingProof)

(.def SpeculativeCoexecDfaSamplingProof
  identity: 'speculative-coexec-dfa-sampling
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.speculative-coexec-dfa-sampling)
  core:
  (.o admissions: (.o)
      scope-contract: SpeculativeCoexecDfaSamplingProofScopeType
      exports:
      (.o descriptor: impl.SpeculativeCoexecDfaSamplingDescriptor))
  features: (.o))
