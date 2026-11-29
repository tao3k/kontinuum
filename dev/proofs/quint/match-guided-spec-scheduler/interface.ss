;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export MatchGuidedSpecSchedulerProof)

(.def MatchGuidedSpecSchedulerProof
  identity: 'match-guided-spec-scheduler
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.match-guided-spec-scheduler)
  core:
  (.o admissions: (.o)
      scope-contract: MatchGuidedSpecSchedulerProofScopeType
      exports:
      (.o descriptor: impl.MatchGuidedSpecSchedulerDescriptor))
  features: (.o))
