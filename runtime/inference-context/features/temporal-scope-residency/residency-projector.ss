;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Inference Context System Feature Implementation:
;;; `Org × ISO GQL × Lineage × DRed × Ascent Lattice × Dusa Finite-Choice ×
;;; Shannon Entropy-Weighted Non-Uniform Per-Layer Quotas`
;;; (`runtime/inference-context/features/temporal-scope-residency/residency-projector.ss`).
;;;
;;; Architectural Authority:
;;;   - Owned strictly inside `Runtime.InferenceContext` (`+temporal-scope-residency`),
;;;     reusing ICS's native `EpistemicMemoryBeliefReviser.` / `epistemic-org-graph-index`
;;;     / `epistemic-causal-cut-plan` without duplicating Org/GQL extraction outside ICS.
;;;   - Dispatched downward to `runtime/residency/` and `runtime/wavefront/` purely via
;;;     CLOS-MOP (`.defgeneric` / `.defmethod` on `TemporalScopeResidencyProjector.`
;;;     and `EntropyWeightedResidencyProjector.`) + sealed `:clan/poo/type` `Record`s.
;;;   - Strictly ZERO hardcoded domain names, layer indices, or model paths.

(import (only-in :clan/poo/object .def .o .@ .mix object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type validate)
        (only-in :std/string/misc string-split)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/std/lease/entropy-weighted-layer-quota
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/epistemic-collapse-moe-fastpath
                 ect-moe-rebalance-cooldown-ok?
                 ect-moe-default-refine-ok?)
        :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
        :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload
        :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-choice-engine
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-slot-ops
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-expert-scheduler
        "./types.ss")

(export
  TemporalScopeResidencyProjector.
  EntropyWeightedResidencyProjector.
  derive-ics-residency-projector
  ics-residency-extract-causal-edges
  ics-residency-derive-focal-scope-ids
  ics-residency-project-temporal-scopes
  ics-residency-project-bundle
  ics-residency-plan-entropy-layer-caps
  ics-residency-reconcile!
  ics-residency-begin-turn!
  ics-residency-commit-turn!)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. POO Prototype Hierarchy (Base Uniform vs Entropy-Weighted Refinement)
;; ============================================================================

(.def (TemporalScopeResidencyProjector. self [])
  feature-id:            'temporal-scope-residency
  implementation-name:   'ics-temporal-scope-residency-mop-projector
  policy:                PercentageQuotaEnvelopePolicy.
  choice-engine:         TemporalScopeChoiceEngine.
  belief-reviser:        EpistemicMemoryBeliefReviser.
  entropy-rebalance?:    #f
  cross-scope-default?:  #f
  zero-hardcoding?:      #t)

(.def (EntropyWeightedResidencyProjector. @ TemporalScopeResidencyProjector.)
  implementation-name:   'ics-entropy-weighted-temporal-scope-residency-mop-projector
  policy:                EntropyWeightedLayerQuotaPolicy.
  entropy-rebalance?:    #t
  cross-scope-default?:  #t)

(def (derive-ics-residency-projector (base : :t := EntropyWeightedResidencyProjector.)
                                     (overlay : :t := #f))
  (if (and overlay (object? overlay) (not (eq? overlay base)))
    (.mix overlay base)
    base))

;; ============================================================================
;; 2. Pure Org × ISO GQL × Lineage × DRed × Ascent `min`-Lattice Helpers
;; ============================================================================

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key)) (cdar xs))
      (else (lp (cdr xs))))))

(def (%split-id-tokens (s : :string)) => :list
  (let lp ((ps (string-split s #\space)) (acc '()))
    (if (null? ps)
      (reverse acc)
      (let ((t (car ps)))
        (if (fx> (string-length t) 0) (lp (cdr ps) (cons t acc)) (lp (cdr ps) acc))))))

(def (%node-org-closed? (nd : epistemic-org-node)) => :boolean
  (let* ((mode  (epistemic-org-node-epistemic-mode nd))
         (ttype (%prop-ci (epistemic-org-node-props-alist nd) "ORG_TODO_TYPE")))
    (or (eq? mode +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+)
        (and (string? ttype) (string-ci=? ttype "done")))))

(def (%tenant-hash-or-default tenant (fallback-hash : :integer)) => :integer
  (cond
    ((string? tenant) (expert-fnv64-string (:- tenant :string)))
    ((integer? tenant) (:- tenant :integer))
    (else fallback-hash)))

(def (%collect-all-gql-edges (idx : epistemic-org-graph-index)) => :list
  (let ((edges '()))
    (using (ix idx :- epistemic-org-graph-index)
      (hash-for-each
        (lambda (_src eds)
          (for-each
            (lambda (ed)
              (let ((s (epistemic-lateral-edge-src-id (:- ed epistemic-lateral-edge)))
                    (d (epistemic-lateral-edge-dst-id (:- ed epistemic-lateral-edge))))
                (when (and (string? s) (string? d))
                  (set! edges (cons (cons s d) edges)))))
            eds))
        ix.out-adj))
    edges))

(def (%extract-causal-edges (idx : epistemic-org-graph-index))
  (using (ix idx :- epistemic-org-graph-index)
    (let ((root-ht   (make-hash-table))
          (dep-edges '())
          (cfl-edges '()))
      (for-each (lambda (rid) (hash-put! root-ht rid #t)) ix.forest-roots)
      (for-each
        (lambda (root-id)
          (let* ((rk (hash-ref ix.id->rank root-id #f))
                 (nd (and rk (:- (vector-ref ix.nodes-vec (:- rk :fixnum)) epistemic-org-node))))
            (when nd
              (let ((props (epistemic-org-node-props-alist nd)))
                (let ((dep-s (%prop-ci props "DEPENDS_ON")))
                  (when (string? dep-s)
                    (for-each
                      (lambda (target)
                        (when (and (hash-ref root-ht target #f) (not (string=? target root-id)))
                          (set! dep-edges (cons (cons target root-id) dep-edges))))
                      (%split-id-tokens (:- dep-s :string)))))
                (let ((cfl-s (%prop-ci props "CONFLICTS_WITH")))
                  (when (string? cfl-s)
                    (for-each
                      (lambda (target)
                        (when (and (hash-ref root-ht target #f) (not (string=? target root-id)))
                          (set! cfl-edges (cons (cons root-id target) cfl-edges))))
                      (%split-id-tokens (:- cfl-s :string)))))))))
        ix.forest-roots)
      (values (reverse dep-edges) (reverse cfl-edges)))))

(def (%derive-focal-scope-ids (idx : epistemic-org-graph-index) cplan-opt) => :list
  (if (not (epistemic-causal-cut-plan? cplan-opt))
    '()
    (using (ix idx :- epistemic-org-graph-index)
      (let ((focal-ht (make-hash-table)) (out '()))
        (for-each (lambda (id) (hash-put! focal-ht id #t))
                  (epistemic-causal-cut-plan-focal-ids (:- cplan-opt epistemic-causal-cut-plan)))
        (for-each
          (lambda (root-id)
            (let* ((rk        (hash-ref ix.id->rank root-id #f))
                   (sub-ranks (if rk (hash-ref ix.by-subtree root-id (list (:- rk :fixnum))) '()))
                   (sub-ids   (index-ranks->ids idx sub-ranks)))
              (when (let chk ((xs sub-ids))
                      (and (pair? xs) (or (hash-ref focal-ht (car xs) #f) (chk (cdr xs)))))
                (set! out (cons root-id out)))))
          ix.forest-roots)
        (reverse out)))))

(def (%project-temporal-scopes
       reviser choice-engine
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (corpus-epoch : :fixnum)
       (default-demand-slots : :fixnum)
       cplan-opt (external-defeats : :list) turn-ages-ht)
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((rev       (if (pair? external-defeats)
                        (memory-compute-dred-revision-with-external reviser idx ctx external-defeats)
                        (epistemic-memory-compute-dred-revision idx ctx)))
           (req-ten-h (%tenant-hash-or-default (epistemic-mvcc-query-ctx-tenant ctx) 0))
           (focal-ids (if (epistemic-causal-cut-plan? cplan-opt)
                        (epistemic-causal-cut-plan-focal-ids (:- cplan-opt epistemic-causal-cut-plan))
                        '()))
           (prec-list (if (epistemic-causal-cut-plan? cplan-opt)
                        (epistemic-causal-cut-plan-precedence-list (:- cplan-opt epistemic-causal-cut-plan))
                        '()))
           (shad-list (if (epistemic-causal-cut-plan? cplan-opt)
                        (epistemic-causal-cut-plan-shadowed-ids (:- cplan-opt epistemic-causal-cut-plan))
                        '()))
           (hop-ht    (choice-engine-gql-hops choice-engine focal-ids (%collect-all-gql-edges idx)))
           (shad-ht   (make-hash-table))
           (dred-ht   (make-hash-table))
           (rank-ht   (make-hash-table))
           (out       '()))
      (for-each (lambda (id) (hash-put! shad-ht id #t)) shad-list)
      (for-each (lambda (id) (hash-put! dred-ht id #t)) (memory-revision-receipt-all-retired-ids rev))
      (let lp ((xs prec-list) (rk 0))
        (when (pair? xs)
          (unless (hash-key? rank-ht (car xs)) (hash-put! rank-ht (car xs) rk))
          (lp (cdr xs) (fx+ rk 1))))
      (for-each
        (lambda (root-id)
          (let* ((rk (hash-ref ix.id->rank root-id #f))
                 (nd (and rk (:- (vector-ref ix.nodes-vec (:- rk :fixnum)) epistemic-org-node))))
            (when nd
              (let* ((sub-ranks (hash-ref ix.by-subtree root-id (list (:- rk :fixnum))))
                     (sub-ids   (index-ranks->ids idx sub-ranks))
                     (hop       (let lp ((xs sub-ids) (best 2))
                                  (if (null? xs) best
                                    (lp (cdr xs) (fxmin best (hash-ref hop-ht (car xs) 2))))))
                     (is-focal? (fx= hop 0))
                     (c4-rk     (let lp ((xs sub-ids) (best 4))
                                  (if (null? xs) best
                                    (lp (cdr xs) (fxmin best (hash-ref rank-ht (car xs) 4))))))
                     (defeated? (and (hash-ref dred-ht root-id #f) #t))
                     (shadowed? (and (hash-ref shad-ht root-id #f) #t))
                     (closed?   (%node-org-closed? nd))
                     (ten-h     (%tenant-hash-or-default (epistemic-org-node-tenant nd) req-ten-h))
                     (t-age     (cond
                                  (is-focal? 0)
                                  ((and (hash-table? turn-ages-ht) (hash-ref turn-ages-ht root-id #f))
                                   => (lambda (a) (fxmax 0 (:- a :fixnum))))
                                  ((fx= hop 1) 1)
                                  (else 2)))
                     (kind      (cond (is-focal? 'lineage-cut)
                                      ((fx= hop 1) 'gql-neighborhood)
                                      (else 'org-section))))
                (set! out
                  (cons (make-temporal-scope-descriptor
                          root-id kind ten-h corpus-epoch
                          (epistemic-org-node-branch-id nd)
                          (epistemic-org-node-authority nd)
                          hop c4-rk t-age
                          (epistemic-org-node-valid-start nd)
                          (epistemic-org-node-valid-end nd)
                          closed? defeated? shadowed? default-demand-slots
                          (epistemic-org-node-tags nd) sub-ids)
                        out))))))
        ix.forest-roots)
      (values (reverse out) rev))))

;; ============================================================================
;; 3. CLOS-MOP Downward Dispatch Protocol (`.defgeneric` / `.defmethod`)
;; ============================================================================

(.defgeneric ics-residency-extract-causal-edges (projector idx))
(.defgeneric ics-residency-derive-focal-scope-ids (projector idx cplan-opt))
(.defgeneric ics-residency-project-temporal-scopes
  (projector idx ctx corpus-epoch default-demand-slots
   cplan-opt external-defeats turn-ages-ht))
(.defgeneric ics-residency-project-bundle
  (projector idx ctx corpus-epoch default-demand-slots
   cplan-opt external-defeats turn-ages-ht))
(.defgeneric ics-residency-plan-entropy-layer-caps (projector sched))
(.defgeneric ics-residency-reconcile!
  (projector sched idx ctx corpus-epoch
   cplan-opt external-defeats turn-ages-ht prewarm-lead-vt))
(.defgeneric ics-residency-begin-turn!
  (projector sched idx ctx corpus-epoch
   cplan-opt external-defeats turn-ages-ht focal-scope-id prewarm-lead-vt))
(.defgeneric ics-residency-commit-turn! (projector sched focal-scope-ids))

(without-observation
  (lambda ()
    (.defmethod (ics-residency-extract-causal-edges
                  (_projector (prototype TemporalScopeResidencyProjector.)) idx)
      (%extract-causal-edges idx))

    (.defmethod (ics-residency-derive-focal-scope-ids
                  (_projector (prototype TemporalScopeResidencyProjector.)) idx cplan-opt)
      (%derive-focal-scope-ids idx cplan-opt))

    (.defmethod (ics-residency-project-temporal-scopes
                  (projector (prototype TemporalScopeResidencyProjector.))
                  idx ctx corpus-epoch default-demand-slots
                  cplan-opt external-defeats turn-ages-ht)
      (%project-temporal-scopes
        (.@ projector belief-reviser)
        (.@ projector choice-engine)
        idx ctx corpus-epoch default-demand-slots
        cplan-opt external-defeats turn-ages-ht))

    ;; Sealed `Record` projection bundle validated fail-closed against `IcsScopeProjectionContract`.
    (.defmethod (ics-residency-project-bundle
                  (projector (prototype TemporalScopeResidencyProjector.))
                  idx ctx corpus-epoch default-demand-slots
                  cplan-opt external-defeats turn-ages-ht)
      (let-values (((dep-edges cfl-edges) (ics-residency-extract-causal-edges projector idx))
                   ((descs _rev) (ics-residency-project-temporal-scopes
                                   projector idx ctx corpus-epoch default-demand-slots
                                   cplan-opt external-defeats turn-ages-ht)))
        (let* ((focals (ics-residency-derive-focal-scope-ids projector idx cplan-opt))
               (bundle (.o (descriptors := descs)
                           (depends-on-edges := dep-edges)
                           (conflict-edges := cfl-edges)
                           (focal-scope-ids := focals))))
          (validate IcsScopeProjectionContract bundle)
          bundle)))

    (.defmethod (ics-residency-plan-entropy-layer-caps
                  (projector (prototype TemporalScopeResidencyProjector.)) sched)
      (using (s sched :- temporal-scope-scheduler)
        (let-values (((nc _ents _wts wb bb)
                      (temporal-scope-compute-entropy-cap-plan
                        s.drv (.@ projector policy)
                        s.layer-routing-hist-vec s.layer-cold-miss-vec s.initial-budget-bytes)))
          (and (vector? nc)
               (let ((plan (.o (layer-caps := nc) (wired-bytes := wb) (budget-bytes := bb))))
                 (validate IcsLayerRebalancePlanContract plan)
                 plan)))))

    (.defmethod (ics-residency-reconcile!
                  (projector (prototype TemporalScopeResidencyProjector.))
                  sched idx ctx corpus-epoch
                  cplan-opt external-defeats turn-ages-ht prewarm-lead-vt)
      (let* ((pol     (.@ projector policy))
             (ce      (.@ projector choice-engine))
             (drv     (temporal-scope-scheduler-drv sched))
             (pool    (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
             (cap     (pre-wired-pool-state-cap-per-layer pool))
             (dcap    (:- (layer-quota-policy-default-cap pol cap) :fixnum))
             (dyn-cap (fxmax 1 (fx- cap dcap))))
        (unless (eq? (temporal-scope-scheduler-policy sched) pol)
          (temporal-scope-scheduler-set-policy! sched pol choice-engine: ce))
        (let* ((bundle  (ics-residency-project-bundle
                          projector idx ctx corpus-epoch dyn-cap
                          cplan-opt external-defeats turn-ages-ht))
               (descs   (.@ bundle descriptors))
               (dep-e   (.@ bundle depends-on-edges))
               (cfl-e   (.@ bundle conflict-edges))
               (req-ten (%tenant-hash-or-default (epistemic-mvcc-query-ctx-tenant ctx) 0))
               (qvt     (epistemic-mvcc-query-ctx-query-vt ctx)))
          (for-each (lambda (d) (temporal-scope-upsert! sched d)) descs)
          ;; When refined to `EntropyWeightedResidencyProjector.`, perform cooldown-gated
          ;; shrink-before-grow entropy rebalancing & new-scope DefaultCore refinement (Lean 4 `DHT-1`/`DHT-2`)!
          (let ((atv  (temporal-scope-scheduler-anti-thrash-v sched))
                (tseq (temporal-scope-scheduler-turn-seq sched)))
            (when (.@ projector entropy-rebalance?)
              (let* ((min-s (:- (.@ pol min-rebalance-samples) :fixnum))
                     (rhv   (temporal-scope-scheduler-layer-routing-hist-vec sched))
                     (tot-s (let lp ((e 0) (acc 0))
                              (if (fx>= e (s32vector-length (:- (vector-ref rhv 0) :s32vector)))
                                acc
                                (lp (fx+ e 1) (fx+ acc (s32vector-ref (:- (vector-ref rhv 0) :s32vector) e)))))))
                (when (ect-moe-rebalance-cooldown-ok?
                        tot-s (s32vector-ref atv 1) min-s tseq (s32vector-ref atv 0)
                        (temporal-scope-scheduler-rebalance-count sched))
                  (let-values (((ok? _sh _gr _fr _ad) (temporal-scope-rebalance-layer-caps! sched)))
                    (when ok?
                      (s32vector-set! atv 0 tseq)
                      (s32vector-set! atv 1 tot-s))))))
            (when (.@ projector cross-scope-default?)
              (let ((obs-scopes 0))
                (hash-for-each
                  (lambda (_sid ent)
                    (when (fx> (temporal-scope-entry-turns-observed (:- ent temporal-scope-entry)) 0)
                      (set! obs-scopes (fx+ obs-scopes 1))))
                  (temporal-scope-scheduler-scopes-ht sched))
                (when (ect-moe-default-refine-ok?
                        obs-scopes (s32vector-ref atv 2) (:- (.@ pol cross-scope-min-support) :fixnum)
                        tseq (s32vector-ref atv 3))
                  (temporal-scope-refine-default-scope! sched)
                  (s32vector-set! atv 2 obs-scopes)
                  (s32vector-set! atv 3 tseq)))))
          (temporal-scope-reconcile!
            sched req-ten corpus-epoch 0 qvt
            prewarm-lead-vt: prewarm-lead-vt
            depends-on-edges: dep-e
            conflict-edges: cfl-e))))

    (.defmethod (ics-residency-begin-turn!
                  (projector (prototype TemporalScopeResidencyProjector.))
                  sched idx ctx corpus-epoch
                  cplan-opt external-defeats turn-ages-ht focal-scope-id prewarm-lead-vt)
      (let* ((rep   (ics-residency-reconcile!
                      projector sched idx ctx corpus-epoch
                      cplan-opt external-defeats turn-ages-ht prewarm-lead-vt))
             (auto  (if (string? focal-scope-id)
                      focal-scope-id
                      (let ((fids (ics-residency-derive-focal-scope-ids projector idx cplan-opt)))
                        (if (pair? fids) (car fids) #f)))))
        (temporal-scope-begin-turn-capture! sched focal-scope-id: auto)
        rep))

    (.defmethod (ics-residency-commit-turn!
                  (_projector (prototype TemporalScopeResidencyProjector.))
                  sched focal-scope-ids)
      (temporal-scope-commit-turn-footprint! sched focal-scope-ids))))
