;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu Subdomain Declaration: `Reasoning.ascent-think` (ADR-0073 Plane B).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export AscentThink)

(.def AscentThink
  identity: 'ascent-think
  tags: '(kontinuum
          kontinuum.layer.reasoning
          kontinuum.cap.ascent-think-compression
          kontinuum.cap.receipt-choice-elimination)
  core:
  (.o admissions: (.o)
      scope-contract: AscentThinkScopeType
      exports:
      (export-impl-slots impl.
        ascent-deduce-think-state
        ascent-decide-from-receipts
        ascent-think-step-with-effects!
        ascent-extract-clause-facts
        install-live-ascent-think-coprocessor!
        shutdown-live-ascent-think-coprocessor!
        ascent-think-coprocessor-telemetry))
  features: (.o))
