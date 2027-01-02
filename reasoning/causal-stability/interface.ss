;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Module Declaration for `Runtime.DynamicalStability` (`ADS-1..ADS-9`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "./features/budget-envelope/objects.ss" be.)
        (prefix-in "./features/phase-governor/objects.ss" pg.)
        (prefix-in "./features/speculative-loop-veto/objects.ss" sv.)
        (prefix-in "./features/novelty-conservation/objects.ss" nc.)
        (prefix-in "./features/scoped-endorser/objects.ss" se.)
        (prefix-in "./features/wavefront-stability/objects.ss" wb.)
        (prefix-in "./features/cjk-stability/objects.ss" cjk.))

(export CausalStability (import: "types.ss") (import: "objects.ss"))

(.def CausalStability
  identity: 'causal-stability
  tags: '(kontinuum
          kontinuum.layer.reasoning
          kontinuum.cap.causal-stability
          kontinuum.cap.dynamical-stability
          kontinuum.cap.ads-anti-attractor)
  core:
  (.o admissions: (.o)
      scope-contract: DynamicalStabilityScopeType
      exports:
      (.o admissible-budget?:        be.admissible-dynamic-stability-budget?
          apply-budget:              be.apply-dynamic-stability-budget
          classify-regime:           pg.classify-stability-regime
          step-governor:             pg.step-stability-governor
          termination-measure:       pg.stability-termination-measure
          closure-trailer:           pg.synthesize-structural-closure-trailer
          admitted-draft-len:        sv.admitted-speculative-draft-len
          stratum-novelty-q10:       nc.stratum-novelty-q10
          scoped-epistemic-admit?:   se.scoped-epistemic-admit?
          enable-dynamical-stability: EnableDynamicalStability
          prototypes: (.o budget:               be.DynamicStabilityBudget.
                          phase-governor:       pg.PhaseGovernor.
                          speculative-veto:     sv.SpeculativeLoopVeto.
                          novelty-conservation: nc.StratifiedNoveltyPolicy.
                          scoped-endorser:      se.ScopedEpistemicEndorser.
                          wavefront-bridge:     wb.DynamicalStabilityWavefrontBridge.
                          cjk-stability:        cjk.CjkStability.
                          module:               DynamicalStabilityModule.)))
  features: '(budget-envelope
              phase-governor
              speculative-loop-veto
              novelty-conservation
              scoped-endorser
              wavefront-stability
              cjk-stability))
