;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export Q2tMmapAndPreludeSkipDescriptorType
        Q2tMmapAndPreludeSkipProofScopeType)

(define-type (Q2tMmapAndPreludeSkipDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'q2t-mmap-and-prelude-skip)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type Q2tMmapAndPreludeSkipProofScopeType
  (make-formal-proof-scope-type
    'q2t-mmap-and-prelude-skip/scope
    Q2tMmapAndPreludeSkipDescriptorType))
