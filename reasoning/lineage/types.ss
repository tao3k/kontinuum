;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Yuanxu POO scope contract for `Reasoning.lineage` (Lineage Abstraction Layer).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/long-horizon-coordinator make-long-horizon-coordinator))

(export LineageCoordinatorType
        LineageSummaryType
        LineageScopeType)

(define-type (LineageCoordinatorType @ Type.)
  .element?: vector?)

(define-type (LineageSummaryType @ Type.)
  .element?: s64vector?)

(define-type LineageScopeType
  (.cc (Record make-long-horizon-coordinator:
               [(.cc Function. inputs: [] outputs: [LineageCoordinatorType])]
               lh-coord-epoch:
               [(.cc Function. inputs: [LineageCoordinatorType] outputs: [Integer])]
               lh-coord-summary:
               [(.cc Function. inputs: [LineageCoordinatorType] outputs: [LineageSummaryType])]
               make-lh-resumable-runtime:
               [(.cc Function. inputs: [] outputs: [LineageCoordinatorType])])
       identity: 'reasoning-lineage/scope
       sealed: #t))
