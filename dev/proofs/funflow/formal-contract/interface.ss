;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        (prefix-in "types.ss" t.)
        (prefix-in "objects.ss" impl.))
(export FormalFunflowContract)

(.def FormalFunflowContract
  identity: 'formal-contract
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-funflow
          kontinuum.cap.formal-contract)
  core:
  (.o admissions: (.o)
      scope-contract: t.FormalFunflowContractScopeType
      exports:
      (.o FormalProofFunflowType: t.FormalProofFunflowType
          make-formal-proof-scope-type: t.make-formal-proof-scope-type
          make-formal-proof-funflow: impl.make-formal-proof-funflow
          formal-funflow-matches-paths?: impl.formal-funflow-matches-paths?
          formal-funflow-compose-dag: impl.formal-funflow-compose-dag))
  features: (.o))
