;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export StateAwarePrefixBoundaryProof)

(.def StateAwarePrefixBoundaryProof
  identity: 'state-aware-prefix-boundary
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.state-aware-prefix-boundary)
  core:
  (.o admissions: (.o)
      scope-contract: StateAwarePrefixBoundaryProofScopeType
      exports:
      (.o descriptor: impl.StateAwarePrefixBoundaryDescriptor))
  features: (.o))
