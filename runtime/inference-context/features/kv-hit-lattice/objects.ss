;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Objects for `Runtime.InferenceContext` Feature (`+structural-kv-hit-lattice`).
;;; Sole authoritative definitions of `StructuralKvHitLattice.` and `PyramidalSuperBlockIndex.`.

(import (only-in :clan/poo/object .def .o .mix)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-kv-structural-admit)
        "./lattice.ss"
        "./hit-lattice.ss"
        "./pyramidal-index.ss"
        "./thermodynamic-router.ss"
        "./cross-layer-allocator.ss"
        "./selective-fallback-gate.ss"
        "./structural-kv-policy.ss")

(export
  StructuralKvHitLattice.
  PyramidalSuperBlockIndex.
  StructuralKvTriggerPolicy.
  (import: "./structural-kv-policy.ss")
  structural-kv-hit-lattice-feature
  EnableStructuralKvHitLattice)

(.def StructuralKvHitLattice.
  hit-modes: 5
  strict-default-zero-ulp?: #t
  ;; Upstream Lab tenant-isolated 5-mode structural KV admission (Rule 4d)
  admit-tenant-kv: agentic-ai-lab-ai-agentic-context-kv-structural-admit
  ;; Pure algebraic helpers (F1-F5, F10a)
  classify: classify-structural-kv-hit
  certify-kv-witness: org-gql-certify-kv-witness
  merge-envelope: pyramidal-envelope-merge
  envelope-upper-bound: pyramidal-envelope-upper-bound
  compose-gdn-monoid: gdn-monoid-compose
  apply-gdn-monoid: gdn-monoid-apply
  reduce-canonical-c4: distributed-reduce-canonical-c4
  ;; Full f32vector matrix GDN monoid & C4 region-plan evaluators
  star-causal-offset-invariant?: ics-star-causal-offset-invariant?
  admit-cold-slab-codec?: ics-admit-cold-slab-codec?
  classify-region-hit: ics-classify-region-hit
  plan-structural-hits: ics-plan-structural-hits
  plan-causal-diff-hits: ics-plan-causal-diff-hits
  gdn-monoid-identity: ics-gdn-monoid-identity
  gdn-monoid-apply: ics-gdn-monoid-apply
  gdn-monoid-compose: ics-gdn-monoid-compose)

(.def PyramidalSuperBlockIndex.
  level-zero-stride: +ics-default-leaf-stride+
  level-one-fanout: +ics-default-mid-fanout+
  level-two-fanout: +ics-default-top-fanout+
  exact-min-max-envelope?: #t
  hybrid-frequency-split?: #t
  classify-frequency-planes: ics-classify-frequency-planes
  build: ics-build-pyramidal-index
  query-surviving: ics-pyramidal-query-surviving
  verify-zero-false-skip: ics-pyramidal-verify-zero-false-skip
  estimate-three-million-evals: ics-pyramidal-estimate-three-million-evals
  stage-one-mode-admissible?: ics-stage-one-mode-admissible?
  centroid-proxy-score: ics-node-centroid-proxy-score
  hybrid-ucb-score: ics-node-hybrid-ucb-score
  budgeted-anchor-pins: ics-budgeted-anchor-pins
  stage-one-route: ics-pyramidal-stage-one-route
  certify-thermodynamic-route: ics-pyramidal-certify-thermodynamic-route
  project-causal-span-blocks: ics-project-causal-span-blocks
  project-org-snapshot-causal-blocks: ics-project-org-snapshot-causal-blocks
  gqa-agg-mode-admissible?: ics-gqa-agg-mode-admissible?
  gqa-group-max-leaf-scores: ics-gqa-group-max-leaf-scores
  gqa-group-shift-invariant-leaf-scores: ics-gqa-group-shift-invariant-leaf-scores
  allocate-cross-layer-waterfilling: ics-allocate-cross-layer-waterfilling
  stage-one-route-gqa: ics-pyramidal-stage-one-route-gqa
  certify-gqa-group-route: ics-certify-gqa-group-thermodynamic-route
  gpu-topm-sentinel-kept-cnt: ics-gpu-topm-sentinel-kept-cnt
  layer-est-l1-from-scores: ics-layer-est-l1-from-scores
  plan-selective-fallback: ics-plan-selective-fallback-with-recycling
  eval-selective-fallback: ics-eval-selective-fallback-over-snapshots)

(.def structural-kv-hit-lattice-feature
  feature: 'structural-kv-hit-lattice
  implementation: 'five-mode-non-prefix-structural-kv-lattice
  lattice: StructuralKvHitLattice.
  pyramid: PyramidalSuperBlockIndex.
  trigger-policy: StructuralKvTriggerPolicy.)

(def (EnableStructuralKvHitLattice scope)
  (.mix (.o structural-kv-hit-lattice: structural-kv-hit-lattice-feature)
        scope))
