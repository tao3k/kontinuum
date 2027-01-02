;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export DfaLockFreeCasLineageMlaAndFormatBoundsDescriptorType
        DfaLockFreeCasLineageMlaAndFormatBoundsProofScopeType)

(define-type (DfaLockFreeCasLineageMlaAndFormatBoundsDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'dfa-lockfree-cas-lineage-mla-and-format-bounds)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type DfaLockFreeCasLineageMlaAndFormatBoundsProofScopeType
  (make-formal-proof-scope-type
    'dfa-lockfree-cas-lineage-mla-and-format-bounds/scope
    DfaLockFreeCasLineageMlaAndFormatBoundsDescriptorType))
