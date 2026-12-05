;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SmpConcurrentPrepArenaSpecProof)

(.def SmpConcurrentPrepArenaSpecProof
  identity: 'smp-concurrent-prep-and-arena-spec
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.smp-concurrent-prep-and-arena-spec)
  core:
  (.o admissions: (.o)
      scope-contract: SmpConcurrentPrepArenaSpecProofScopeType
      exports:
      (.o descriptor: impl.SmpConcurrentPrepArenaSpecDescriptor
          funflow: impl.SmpConcurrentPrepArenaSpecFunflow))
  features: (.o))
