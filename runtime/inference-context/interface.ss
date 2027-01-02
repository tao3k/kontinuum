;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Top-Level Yuanxu Runtime Module: `Runtime.InferenceContext`
;;; (RFC-0006 — Scale-Free OrgContext × ISO GQL × ASCENT × EMUU-KV).
;;; Extensible outward via 8 orthogonal zero-bridge features:
;;;   +parser-plugins
;;;   +kv-hit-lattice
;;;   +org-gql-context
;;;   +graphar-sediment
;;;   +temporal-residency
;;;   +pyramidal-index
;;;   +reasoning-causality
;;;   +structural-context-feed

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export InferenceContext)

(.def InferenceContext
  identity: 'inference-context
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.inference-context
          kontinuum.cap.scale-free-org-context
          kontinuum.cap.c4-mvcc)
  core:
  (.o admissions: (.o)
      scope-contract: InferenceContextScopeType
      exports:
      (export-impl-slots impl.
        make-empty-org-context-snapshot
        org-snapshot-find-atom
        org-snapshot-atom-count
        org-snapshot-total-bytes
        org-snapshot-edge-count
        org-snapshot-scc-zero?
        org-snapshot-has-edge?
        org-context-add-atom
        org-context-extend-causal-branch
        org-context-add-certified-edge
        org-context-retract-epoch
        org-context-mvcc-commit
        org-context-pin-reader-epoch
        org-context-release-reader-epoch
        org-context-qsbr-can-reclaim?
        org-context-qsbr-reclaim-slab
        OrgContextIrEngine.))
  features: '(parser-plugins
              kv-hit-lattice
              org-gql-context
              graphar-sediment
              temporal-residency
              pyramidal-index
              reasoning-causality
              structural-context-feed))
