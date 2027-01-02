;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Reasoning.evidence`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export Evidence (import: "types.ss") (import: "objects.ss"))

(.def Evidence
  identity: 'evidence
  tags: '(kontinuum
          kontinuum.layer.reasoning
          kontinuum.cap.causal-evidence
          kontinuum.cap.zero-thinking-bypass)
  core:
  (.o admissions: (.o)
      scope-contract: EvidenceScopeType
      exports:
      (export-impl-slots impl.
        make-producer-digest
        producer-digest-equal?
        create-evidence-store
        evidence-store-count
        evidence-store-seal!
        admissible-causal-tiers
        evidence-store-execute-or-bypass!))
  features: (.o))
