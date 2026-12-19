;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level POO Module & C4 Mixin Assembler for `Runtime.DynamicalStability`
;;; (`runtime/dynamical-stability/objects.ss`, `ADS-1..ADS-9`).
;;;
;;; Zero-Overhead Opt-In Design (`ADS-9`):
;;;   - Standard models NEVER mix `EnableDynamicalStability` and pay `0` runtime overhead.
;;;   - Abliterated / uncensored or high-risk hybrid-GDN profiles mix
;;;     `(EnableDynamicalStability inherited budget)` via native `:clan/poo/object`
;;;     C4 linearization, gating admission fail-closed via `ADS-8` before attaching
;;;     all 5 orthogonal stability capabilities.

(import (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/runtime/dynamical-stability/types
        :tao3k/kontinuum/runtime/dynamical-stability/features/budget-envelope/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/phase-governor/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/speculative-loop-veto/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/novelty-conservation/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/scoped-endorser/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/wavefront-bridge/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/cjk-stability/objects)

(declare (block) (standard-bindings) (extended-bindings))

(export
  DynamicalStabilityModule.
  EnableDynamicalStability)

(.def DynamicalStabilityModule.
  feature-name:                'dynamical-stability
  implementation-name:         'ads1-9-poo-native-dynamical-stability-runtime
  budget-prototype:            DynamicStabilityBudget.
  phase-governor:              PhaseGovernor.
  speculative-veto:            SpeculativeLoopVeto.
  antiloop-drafter:            AntiLoopSuffixDrafter.
  novelty-conservation:        StratifiedNoveltyPolicy.
  scoped-endorser:             ScopedEpistemicEndorser.
  wavefront-bridge:            DynamicalStabilityWavefrontBridge.
  cjk-stability:               CjkStability.
  cjk-stability-policy:        CjkStabilityPolicy.
  admissible-budget?:          admissible-dynamic-stability-budget?
  apply-budget:                apply-dynamic-stability-budget
  validate-budget!:            validate-dynamic-stability-budget!
  decorate-drafter:            EnableAntiLoopSpeculativeVeto
  decorate-eviction:           EnableNoveltyConservation
  decorate-endorser:           EnableScopedEpistemicEndorser
  create-bridge:               create-stability-wavefront-bridge)

;; C4-linearized POO opt-in assembler (`ADS-8` fail-closed admission gate + `ADS-1..9`).
;; Decorates any serving/session POO prototype `inherited` without modifying `std/`.
(def (EnableDynamicalStability
       (inherited :~ object?)
       (budget : dynamic-stability-budget := (proto->dynamic-stability-budget DynamicStabilityBudget.)))
  (let ((valid-b (validate-dynamic-stability-budget! budget)))
    (.o (:: self inherited)
        (dynamical-stability-enabled? := #t)
        (dynamical-stability-budget   := valid-b)
        (dynamical-stability-module   := DynamicalStabilityModule.)
        (create-stability-bridge :=
          (lambda (initial-cursor:  (initial-cursor 0)
                   rollback-port!:  (rollback-port! #f)
                   span-mask-port!: (span-mask-port! #f))
            (create-stability-wavefront-bridge
              budget: valid-b
              initial-cursor: initial-cursor
              rollback-port!: rollback-port!
              span-mask-port!: span-mask-port!)))
        (wrap-drafter  := EnableAntiLoopSpeculativeVeto)
        (wrap-eviction :=
          (lambda (ev-proto (policy :~ object? := StratifiedNoveltyPolicy.))
            (EnableNoveltyConservation ev-proto valid-b policy)))
        (wrap-endorser := EnableScopedEpistemicEndorser)
        (cjk-stability := CjkStabilityExports)
        (create-cjk-observer :=
          (lambda (policy: (policy (proto->cjk-stability-policy CjkStabilityPolicy.))
                   tok-flags-fn: (tok-flags-fn #f))
            (create-cjk-stability-observer policy: policy tok-flags-fn: tok-flags-fn))))))
