;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceContext
;;; Module:    `runtime/inference-context/types.ss`
;;;
;;; Sealed `:clan/poo/type` contracts and immutable algebraic structures for
;;; Kontinuum's standalone Inference Context System (RFC-0006, Laws 5 & 6).
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO hardcoded window caps.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Symbol String List Object)
        (only-in :clan/poo/number Integer Real))

(export
  ;; Core OrgContext × C4 × MVCC × QSBR structures
  (struct-out org-span-descriptor)
  (struct-out org-context-atom)
  (struct-out org-gql-edge)
  (struct-out org-context-snapshot)
  (struct-out org-ingest-outcome)
  ;; Structural KV-Hit Lattice & OrgGqlJumpMaterializer structures
  (struct-out pyramidal-envelope)
  (struct-out gdn-affine-monoid)
  (struct-out kv-numerical-witness)
  (struct-out gql-jump-query)
  (struct-out gql-jump-plan)
  (struct-out structural-kv-hit-decision)
  (struct-out hot-r1-trigger-proposal)
  (struct-out hardware-context-budget)
  ;; Sealed POO element types & scope contract
  OrgSpanDescriptorType
  OrgContextAtomType
  OrgGqlEdgeType
  OrgContextSnapshotType
  OrgIngestOutcomeType
  PyramidalEnvelopeType
  GdnAffineMonoidType
  KvNumericalWitnessType
  GqlJumpQueryType
  GqlJumpPlanType
  StructuralKvHitDecisionType
  HotR1TriggerProposalType
  HardwareContextBudgetType
  InferenceContextScopeType)

(defstruct org-span-descriptor
  ((label             : :string)
   (byte-start        : :fixnum)
   (byte-end          : :fixnum)
   (discourse-intact? : :boolean)
   (rel-kind          : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#org-span-descriptor)

(defstruct org-context-atom
  ((id                  : :string)
   (stratum             : :fixnum)   ;; 0=Anchor immutable, 1=Mutable cone, 2=Ephemeral
   (c4-rank             : :fixnum)
   (parents             : :list)
   (byte-start          : :fixnum)
   (byte-end            : :fixnum)
   (raw-text            : :string)   ;; 100% lossless source payload (zero lossy compression)
   (content-hash        : :integer)
   (bpe-seam-certified? : :boolean)
   (discourse-intact?   : :boolean)
   (plugin-id           : :symbol)
   (slab-id             : :string)
   (version             : :fixnum)
   (birth-epoch         : :fixnum)
   (envelope-min        : :list)
   (envelope-max        : :list)
   (envelope-centroid   : :list)
   (envelope-radius     : :real)
   (envelope-radial-max : :real))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#org-context-atom)

(defstruct org-gql-edge
  ((src        : :string)
   (dst        : :string)
   (rel-kind   : :symbol)
   (fact-epoch : :fixnum)
   (provenance : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#org-gql-edge)

(defstruct org-context-snapshot
  ((cut-id               : :string)
   (epoch                : :fixnum)
   (min-valid-epoch      : :fixnum)
   (atoms                : :list)
   (edges                : :list)
   (retired-slabs        : :list)
   (active-reader-epochs : :list)
   (reclaimed-slabs      : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#org-context-snapshot)

(defstruct org-ingest-outcome
  ((ok?         : :boolean)
   (reason      : :symbol)
   (snapshot    : org-context-snapshot)
   (added-ids   : :list)
   (total-bytes : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#org-ingest-outcome)

(defstruct pyramidal-envelope
  ((k-min      : :list)
   (k-max      : :list)
   (centroid   : :list)
   (radius     : :real)
   (radial-max : :real))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#pyramidal-envelope)

(defstruct gdn-affine-monoid
  ((m-coeff : :real)
   (b-bias  : :real))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#gdn-affine-monoid)

(defstruct kv-numerical-witness
  ((gql-text-matched?   : :boolean)
   (same-model-weights? : :boolean)
   (same-context-cut?   : :boolean)
   (same-c4-origin?     : :boolean)
   (bpe-seam-certified? : :boolean)
   (discourse-intact?   : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#kv-numerical-witness)

(defstruct gql-jump-query
  ((seed-ids       : :list)
   (rel-filter     : :symbol)
   (max-hops       : :fixnum)
   (semantic-query : :list)
   (fast-q-norm    : :real)
   (wake-threshold : :real)
   (routing-track  : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#gql-jump-query)

(defstruct gql-jump-plan
  ((symbolic-ids      : :list)
   (semantic-wake-ids : :list)
   (mounted-ids       : :list)
   (writeback-edges   : :list)
   (updated-snapshot  : org-context-snapshot))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#gql-jump-plan)

(defstruct structural-kv-hit-decision
  ((admitted?        : :boolean)
   (hit-mode         : :symbol)
   (reason           : :symbol)
   (hit-tokens       : :fixnum)
   (recompute-tokens : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#structural-kv-hit-decision)

(defstruct hot-r1-trigger-proposal
  ((high-surprisal?        : :boolean)
   (repair-choices         : :fixnum)
   (src-id                 : :string)
   (dst-id                 : :string)
   (rel-kind               : :symbol)
   (ascent-consistent?     : :boolean)
   (side-channel-isolated? : :boolean)
   (semantic-backbone-cost : :fixnum)
   (estimated-saved-work   : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#hot-r1-trigger-proposal)

(defstruct hardware-context-budget
  ((profile-id  : :symbol)
   (w-swa       : :fixnum)
   (top-m-cap   : :fixnum)
   (tier1-pages : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#hardware-context-budget)

(define-type (OrgSpanDescriptorType @ Type.)       .element?: org-span-descriptor?)
(define-type (OrgContextAtomType @ Type.)          .element?: org-context-atom?)
(define-type (OrgGqlEdgeType @ Type.)              .element?: org-gql-edge?)
(define-type (OrgContextSnapshotType @ Type.)      .element?: org-context-snapshot?)
(define-type (OrgIngestOutcomeType @ Type.)        .element?: org-ingest-outcome?)
(define-type (PyramidalEnvelopeType @ Type.)       .element?: pyramidal-envelope?)
(define-type (GdnAffineMonoidType @ Type.)         .element?: gdn-affine-monoid?)
(define-type (KvNumericalWitnessType @ Type.)      .element?: kv-numerical-witness?)
(define-type (GqlJumpQueryType @ Type.)            .element?: gql-jump-query?)
(define-type (GqlJumpPlanType @ Type.)             .element?: gql-jump-plan?)
(define-type (StructuralKvHitDecisionType @ Type.) .element?: structural-kv-hit-decision?)
(define-type (HotR1TriggerProposalType @ Type.)    .element?: hot-r1-trigger-proposal?)
(define-type (HardwareContextBudgetType @ Type.)   .element?: hardware-context-budget?)

(define-type InferenceContextScopeType
  (.cc (Record make-empty-org-context-snapshot: [(.cc Function. inputs: [String] outputs: [OrgContextSnapshotType])]
               org-snapshot-find-atom: [(.cc Function. inputs: [OrgContextSnapshotType String] outputs: [Object])]
               org-snapshot-atom-count: [(.cc Function. inputs: [OrgContextSnapshotType] outputs: [Integer])]
               org-snapshot-total-bytes: [(.cc Function. inputs: [OrgContextSnapshotType] outputs: [Integer])]
               org-snapshot-edge-count: [(.cc Function. inputs: [OrgContextSnapshotType] outputs: [Integer])]
               org-snapshot-scc-zero?: [(.cc Function. inputs: [OrgContextSnapshotType] outputs: [Bool])]
               org-snapshot-has-edge?: [(.cc Function. inputs: [OrgContextSnapshotType String String Symbol] outputs: [Bool])]
               org-context-add-atom: [(.cc Function. inputs: [OrgContextSnapshotType OrgContextAtomType] outputs: [Object])]
               org-context-extend-causal-branch: [(.cc Function. inputs: [OrgContextSnapshotType String String Integer String Symbol] outputs: [Object])]
               org-context-add-certified-edge: [(.cc Function. inputs: [OrgContextSnapshotType String String Symbol Integer Symbol] outputs: [Object])]
               org-context-retract-epoch: [(.cc Function. inputs: [OrgContextSnapshotType] outputs: [OrgContextSnapshotType])]
               org-context-mvcc-commit: [(.cc Function. inputs: [OrgContextSnapshotType String String] outputs: [Object])]
               org-context-pin-reader-epoch: [(.cc Function. inputs: [OrgContextSnapshotType Integer] outputs: [OrgContextSnapshotType])]
               org-context-release-reader-epoch: [(.cc Function. inputs: [OrgContextSnapshotType Integer] outputs: [OrgContextSnapshotType])]
               org-context-qsbr-can-reclaim?: [(.cc Function. inputs: [Integer List] outputs: [Bool])]
               org-context-qsbr-reclaim-slab: [(.cc Function. inputs: [OrgContextSnapshotType String] outputs: [Object])]
               OrgContextIrEngine.: [Object])
       identity: 'runtime/inference-context/scope
       sealed: #t))
