;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export LineageTrajectorySpeculatorDescriptorType
        LineageTrajectorySpeculatorProofScopeType)

(define-type (LineageTrajectorySpeculatorDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'lineage-trajectory-speculator)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type LineageTrajectorySpeculatorProofScopeType
  (.cc (Record descriptor: [LineageTrajectorySpeculatorDescriptorType])
       identity: 'lineage-trajectory-speculator/scope
       sealed: #t))
