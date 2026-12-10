;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Modules.temporal-causality`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.)
        (rename-in "./features/declarative-operator/interface.ss"
                   (Feature DeclarativeOperatorFeature)))
(export TemporalCausality)

(.def TemporalCausality
  identity: 'temporal-causality
  tags: '(kontinuum
          kontinuum.layer.reasoning
          kontinuum.cap.temporal-causality
          kontinuum.cap.bitemporal-fact-store
          kontinuum.cap.selective-invalidation)
  core:
  (.o admissions: (.o)
      scope-contract: TemporalCausalityScopeType
      exports:
      (export-impl-slots impl.
        make-live-fact-store
        fact-store-upsert!
        fact-store-get
        fact-store-cone-dirty?
        temporal-cone-dirty?
        event-invalidates-since?
        fact-store-commit-write!
        fact-store-reset!))
  features: (.o declarative-operator: DeclarativeOperatorFeature))
