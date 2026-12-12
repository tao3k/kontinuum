;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export ContainerSafetyCudaLineageAndFanoutC4DescriptorType
        ContainerSafetyCudaLineageAndFanoutC4ProofScopeType)

(define-type (ContainerSafetyCudaLineageAndFanoutC4DescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'container-safety-cuda-lineage-and-fanout-c4)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type ContainerSafetyCudaLineageAndFanoutC4ProofScopeType
  (make-formal-proof-scope-type
    'container-safety-cuda-lineage-and-fanout-c4/scope
    ContainerSafetyCudaLineageAndFanoutC4DescriptorType))
