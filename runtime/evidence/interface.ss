;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Modules.evidence`.
(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Evidence)

(.def Evidence
  identity: 'evidence
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.causal-evidence
          kontinuum.cap.anti-hallucination-calibration
          kontinuum.cap.zero-thinking-bypass)
  core:
  (.o admissions: (.o)
      scope-contract: EvidenceScopeType
      exports:
      (.o make-producer-digest: impl.make-producer-digest
          producer-digest-equal?: impl.producer-digest-equal?
          make-live-evidence-store: impl.make-live-evidence-store
          evidence-store-count: impl.evidence-store-count
          evidence-store-seal!: impl.evidence-store-seal!
          admissible-causal-tiers: impl.admissible-causal-tiers
          route-causal-query: impl.route-causal-query
          calibrate-context-graph-evidence: impl.calibrate-context-graph-evidence
          evidence-store-execute-or-bypass!: impl.evidence-store-execute-or-bypass!))
  features: (.o))
