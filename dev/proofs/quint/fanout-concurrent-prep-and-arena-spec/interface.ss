;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FanoutConcurrentPrepArenaSpecProof)

(.def FanoutConcurrentPrepArenaSpecProof
  identity: 'fanout-concurrent-prep-and-arena-spec
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.fanout-concurrent-prep-and-arena-spec)
  core:
  (.o admissions: (.o)
      scope-contract: FanoutConcurrentPrepArenaSpecProofScopeType
      exports:
      (.o descriptor: impl.FanoutConcurrentPrepArenaSpecDescriptor
          funflow: impl.FanoutConcurrentPrepArenaSpecFunflow))
  features: (.o))
