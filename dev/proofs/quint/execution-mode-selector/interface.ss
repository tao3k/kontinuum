;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ExecutionModeSelectorProof)

(.def ExecutionModeSelectorProof
  identity: 'execution-mode-selector
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.execution-mode-selector)
  core:
  (.o admissions: (.o)
      scope-contract: ExecutionModeSelectorProofScopeType
      exports:
      (.o descriptor: impl.ExecutionModeSelectorDescriptor))
  features: (.o))
