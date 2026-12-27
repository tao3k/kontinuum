;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Feature Contract for `(emmu +holographic-evolution)`.

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuHolographicEvolutionFeatureContract)

(define-type (EmmuHolographicEvolutionFeatureContract @ Type.)
  identity: 'emmu/holographic-evolution-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'holographic-evolution)
         (let ((ex (.ref x 'holographic-evolution)))
           (and (object? ex)
                (eq? (.ref ex 'feature) 'holographic-evolution)
                (object? (.ref ex 'engine-proto))
                (procedure? (.ref ex 'create-runtime))
                (procedure? (.ref ex 'register-clause-hologram!))
                (procedure? (.ref ex 'resolve-and-coroute!))
                (procedure? (.ref ex 'dred-defeat-sync!))
                (procedure? (.ref ex 'consolidate-and-bump!))
                (procedure? (.ref ex 'propose-superwave-swap!))
                (procedure? (.ref ex 'federated-evolve-superwave!))
                (procedure? (.ref ex 'metrics)))))))
