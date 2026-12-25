;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export Ptq1RooflineStressRegimeDescriptorType
        Ptq1RooflineStressRegimeProofScopeType)

(define-type (Ptq1RooflineStressRegimeDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'ptq1-roofline-stress-regime)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type Ptq1RooflineStressRegimeProofScopeType
  (.cc (Record descriptor: [Ptq1RooflineStressRegimeDescriptorType])
       identity: 'ptq1-roofline-stress-regime/scope
       sealed: #t))
