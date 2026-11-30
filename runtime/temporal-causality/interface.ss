;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Modules.temporal-causality`.
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export TemporalCausality)

(.def TemporalCausality
  identity: 'temporal-causality
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.temporal-causality
          kontinuum.cap.bitemporal-fact-store
          kontinuum.cap.selective-invalidation)
  core:
  (.o admissions: (.o)
      scope-contract: TemporalCausalityScopeType
      exports:
      (.o make-live-fact-store: impl.make-live-fact-store
          fact-store-upsert!: impl.fact-store-upsert!
          fact-store-get: impl.fact-store-get
          fact-store-cone-dirty?: impl.fact-store-cone-dirty?
          temporal-cone-dirty?: impl.temporal-cone-dirty?
          event-invalidates-since?: impl.event-invalidates-since?
          fact-store-commit-write!: impl.fact-store-commit-write!
          fact-store-reset!: impl.fact-store-reset!))
  features: (.o))
