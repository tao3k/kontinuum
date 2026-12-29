;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/unified-org-fold-memory
;;;
;;; Thin Decoupled Facade (`<= 60` LOC) Re-Exporting Boundary L1 (`org-fold-atomic-store`),
;;; Boundary L3/L4 (`org-fold-lineage-router`), and Boundary L4/L5
;;; (`org-fold-kv-unfold-projector`). Zero monolithic logic!

(import (only-in :clan/poo/object .def)
        "./org-fold-atomic-store.ss"
        "./org-fold-lineage-router.ss"
        "./org-fold-kv-unfold-projector.ss")

(export
  UnifiedOrgFoldMemory.
  (import: "./org-fold-atomic-store.ss")
  (import: "./org-fold-lineage-router.ss")
  (import: "./org-fold-kv-unfold-projector.ss"))

(declare (block) (standard-bindings) (extended-bindings))

(.def UnifiedOrgFoldMemory.
  feature-name:                    'unified-org-fold-memory
  decoupled-l1-l4-l5-facade?:      #t
  lossless-l0-l1-l2-hierarchy?:    #t
  atomic-verbatim-block-conserved?: #t
  micro-graphar-hot-cold-split?:   #t
  shannon-idf-1hop-graph-routing?: #t
  corpus-wide-closed-world?:       #t
  emuu-kv-prefix-conserving?:      #t
  agm-tombstone-scrubbed?:         #t
  zero-nl-phrase-hardcoding?:      #t
  zero-regex?:                     #t)
