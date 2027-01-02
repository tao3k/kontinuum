;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export Ptq1Q2tB1TgLutCustodyDescriptorType
        Ptq1Q2tB1TgLutCustodyProofScopeType)

(define-type (Ptq1Q2tB1TgLutCustodyDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'ptq1-q2t-b1-tglut-custody)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type Ptq1Q2tB1TgLutCustodyProofScopeType
  (make-formal-proof-scope-type
    'ptq1-q2t-b1-tglut-custody/scope
    Ptq1Q2tB1TgLutCustodyDescriptorType))
