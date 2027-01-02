;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/interface
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Jepa)

(.def Jepa
  identity: 'jepa
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.jepa
          kontinuum.cap.jepa-continuation-quotient-world
          kontinuum.cap.jepa-selective-epistemic-discharge
          kontinuum.cap.jepa-duplex-provenance-firewall
          kontinuum.cap.jepa-multi-horizon-action-planner
          kontinuum.cap.jepa-hierarchical-plastic-world
          kontinuum.cap.jepa-speculative-draft-quotient
          kontinuum.cap.jepa-causal-pyramidal-world-memory
          kontinuum.assurance.conformal-risk-semiring)
  core:
  (.o admissions: (.o)
      scope-contract: JepaScopeType
      exports: impl.JepaCoreExports.)
  features: (.o))
