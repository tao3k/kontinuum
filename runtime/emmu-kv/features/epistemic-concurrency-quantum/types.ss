;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Feature Contract for `(emmu +epistemic-concurrency-quantum)`.

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuEpistemicConcurrencyQuantumFeatureContract)

(define-type (EmmuEpistemicConcurrencyQuantumFeatureContract @ Type.)
  identity: 'emmu/epistemic-concurrency-quantum-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'epistemic-concurrency-quantum)
         (let ((ex (.ref x 'epistemic-concurrency-quantum)))
           (and (object? ex)
                (eq? (.ref ex 'feature) 'epistemic-concurrency-quantum)
                (object? (.ref ex 'engine-proto))
                (procedure? (.ref ex 'create-runtime))
                (procedure? (.ref ex 'commit-orthogonal-tx!))
                (procedure? (.ref ex 'single-flight-join-or-lead!))
                (procedure? (.ref ex 'single-flight-broadcast!))
                (procedure? (.ref ex 'schedule-micro-quantum!))
                (procedure? (.ref ex 'admit-pareto-evolution!))
                (procedure? (.ref ex 'tune-micro-quantum-recert!))
                (procedure? (.ref ex 'route-and-plan-silicon!))
                (procedure? (.ref ex 'metrics)))))))
