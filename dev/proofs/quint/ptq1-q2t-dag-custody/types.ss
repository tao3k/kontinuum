;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export Ptq1Q2tDagCustodyDescriptorType
        Ptq1Q2tDagCustodyProofScopeType)

(define-type (Ptq1Q2tDagCustodyDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'ptq1-q2t-dag-custody)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type Ptq1Q2tDagCustodyProofScopeType
  (.cc (Record descriptor: [Ptq1Q2tDagCustodyDescriptorType])
       identity: 'ptq1-q2t-dag-custody/scope
       sealed: #t))
