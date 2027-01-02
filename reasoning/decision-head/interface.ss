;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Reasoning Interface for `Reasoning.DecisionHead`.
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "decision-head.ss" dh.))
(export DecisionHead (import: "types.ss") (import: "objects.ss"))

(.def DecisionHead
  identity: 'decision-head
  tags: '(kontinuum
          kontinuum.layer.reasoning
          kontinuum.cap.decision-head)
  core:
  (.o admissions: (.o)
      scope-contract: DecisionHeadScopeType
      exports:
      (.o decision-head-kind-valid?:        dh.decision-head-kind-valid?
          decision-head-activation-valid?:  dh.decision-head-activation-valid?
          decision-head-temperature-valid?: dh.decision-head-temperature-valid?
          decision-head-geometry-valid?:    dh.decision-head-geometry-valid?
          decision-head-discover:           dh.decision-head-discover
          decision-head-load:               dh.decision-head-load
          decision-head-info:               dh.decision-head-info
          decision-head-prefix-cache-new:   dh.decision-head-prefix-cache-new
          decision-head-handoff-stats:      dh.decision-head-handoff-stats))
  features: (.o))
