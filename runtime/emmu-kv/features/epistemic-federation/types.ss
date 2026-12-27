;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Feature Contract for `(emmu +epistemic-federation)`.

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuEpistemicFederationFeatureContract)

(define-type (EmmuEpistemicFederationFeatureContract @ Type.)
  identity: 'emmu/epistemic-federation-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'epistemic-federation)
         (let ((ex (.ref x 'epistemic-federation)))
           (and (object? ex)
                (eq? (.ref ex 'feature) 'epistemic-federation)
                (object? (.ref ex 'engine-proto))
                (procedure? (.ref ex 'create-runtime))
                (procedure? (.ref ex 'register-envelope-sort!))
                (procedure? (.ref ex 'send-envelope!))
                (procedure? (.ref ex 'receive-and-mount!))
                (procedure? (.ref ex 'snapshot-sigma-cut!))
                (procedure? (.ref ex 'sigkill-hot-takeover!))
                (procedure? (.ref ex 'metrics)))))))
