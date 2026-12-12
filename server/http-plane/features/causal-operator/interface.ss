;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Interface: `server/http-plane/features/causal-operator/interface.ss`
;;;
;;; Canonical Yuanxu Feature `(http-plane +causal-operator)`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Feature)

(.def Feature
  identity: '(http-plane +causal-operator)
  parent:   'http-plane
  scope-contract: CausalOperatorScopeType
  exports:
  (.o engine:                                CausalOperatorServingEngine.
      derive-causal-operator-serving-engine: derive-causal-operator-serving-engine
      create-star-root-prefix-pool:          create-star-root-prefix-pool
      star-root-pool-begin-chat-locked!:     star-root-pool-begin-chat-locked!
      star-root-pool-release-all!:           star-root-pool-release-all!
      create-tenant-lineage-registry:        create-tenant-lineage-registry
      tenant-lineage-endorse-and-step!:      tenant-lineage-endorse-and-step!
      tenant-lineage-evict!:                 tenant-lineage-evict!
      parse-domain-schema-json:              parse-domain-schema-json))
