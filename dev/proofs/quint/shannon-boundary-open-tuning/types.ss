;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export ShannonBoundaryOpenTuningDescriptorType
        ShannonBoundaryOpenTuningProofScopeType)

(define-type (ShannonBoundaryOpenTuningDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'shannon-boundary-open-tuning)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type ShannonBoundaryOpenTuningProofScopeType
  (make-formal-proof-scope-type
    'shannon-boundary-open-tuning/scope
    ShannonBoundaryOpenTuningDescriptorType))
