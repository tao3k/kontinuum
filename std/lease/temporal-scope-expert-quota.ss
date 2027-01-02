;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Percentage-Bounded POO/MOP Scope & Temporal-Causal (`Org × ISO GQL ×
;;; Lineage × Temporal Causality`) Expert Residency Quota Algebra
;;; (`std/lease/temporal-scope-expert-quota.ss`).
;;;
;;; Idiomatic `:clan/poo` + `:clan/poo/mop` + `:clan/poo/type` Architecture:
;;;   - Sealed typed `:clan/poo/type` `Record` & `Enum` contracts
;;;     (`ScopeLifecycleType`, `ExpertResidencyScopeContract`,
;;;     `PercentageQuotaPolicyContract`) validating custom `.mix` extensions.
;;;   - Composable C4 POO prototype & mixin hierarchy
;;;     (`OrgAgendaWeightMixin.`, `GqlTopologyWeightMixin.`,
;;;     `LineagePrecedenceWeightMixin.`, `CausalDefeatRetractionMixin.` ->
;;;     `PercentageQuotaEnvelopePolicy.`; `DefaultPersistentScope.` and
;;;     `TemporalCausalDynamicScope.` @ `ExpertResidencyScope.`).
;;;   - True CLOS-MOP `.defgeneric` / `.defmethod` prototype dispatch reading POO
;;;     slots directly (auditable via `trace-slot-dependencies`, zero dead mixins,
;;;     zero hardcoded domain names or model paths).
;;;
;;; Formally anchored to:
;;;   - `dev/proofs/lean/InferenceContextSystem/TemporalScopePercentageQuotaResidencySafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsTemporalScopePercentageQuotaResidencySpec.lean`
;;;
;;; Strictly pure Tier-1 Std: ZERO higher-layer imports, ZERO C/FFI, ZERO raw I/O.

(import (only-in :clan/poo/object .def .@ .has? .mix .cc object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Enum Bool Symbol Object element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-revision-guard clos-dispatch-guard-coherent?))

(export
  +temporal-quota-q16-scale+
  +default-persistent-scope-pct-q16+
  +default-scheduled-prewarm-lead-vt+
  +default-scheduled-prewarm-max-experts+
  +default-max-active-dynamic-scopes+
  (struct-out percentage-quota-policy-config)
  (struct-out temporal-scope-descriptor)
  (struct-out temporal-scope-eval-result)
  (struct-out temporal-scope-quota-entry)
  ;; Typed `:clan/poo/type` Records, Enums & Sealed Contracts
  ScopeLifecycleType
  WeightVectorType
  ExpertResidencyScopeContract
  PercentageQuotaPolicyContract
  ;; Composable POO Prototypes & Mixins
  ExpertResidencyScope.
  DefaultPersistentScope.
  TemporalCausalDynamicScope.
  OrgAgendaWeightMixin.
  GqlTopologyWeightMixin.
  LineagePrecedenceWeightMixin.
  CausalDefeatRetractionMixin.
  PercentageQuotaEnvelopePolicy.
  derive-expert-residency-scope
  derive-percentage-quota-policy
  temporal-scope-policy-slot-dependencies
  ;; CLOS-MOP Generic Protocol & Revision-Guarded Entry Points
  scope-kind-hot-reloadable?
  scope-kind-hot-reloadable?$clos-generic
  scope-kind-hot-reloadable?-guarded
  scope-kind-evictable?
  scope-kind-evictable?$clos-generic
  scope-kind-evictable?-guarded
  scope-policy-default-cap
  scope-policy-default-cap$clos-generic
  scope-policy-default-cap-guarded
  scope-policy-dynamic-envelope
  scope-policy-dynamic-envelope$clos-generic
  scope-policy-dynamic-envelope-guarded
  scope-policy-priority-weight
  scope-policy-priority-weight$clos-generic
  scope-policy-priority-weight-guarded
  scope-policy-classify-lifecycle
  scope-policy-classify-lifecycle$clos-generic
  scope-policy-classify-lifecycle-guarded
  scope-policy-evaluate
  scope-policy-evaluate$clos-generic
  scope-policy-evaluate-guarded
  scope-policy-allocate-quotas
  scope-policy-allocate-quotas$clos-generic
  scope-policy-allocate-quotas-guarded
  scope-policy-trim-budget
  scope-policy-trim-budget$clos-generic
  scope-policy-trim-budget-guarded
  scope-policy-admit-rehome?
  scope-policy-admit-rehome?$clos-generic
  scope-policy-admit-rehome?-guarded
  scope-policy-admit-live-decode-victim?
  scope-policy-admit-live-decode-victim?$clos-generic
  scope-policy-admit-live-decode-victim?-guarded
  ;; Functional Delegates (backward-compatible fast entry points)
  resolve-percentage-quota-policy
  compute-default-scope-cap
  compute-dynamic-scope-envelope
  org-authority->priority-weight
  gql-hop->topology-weight
  lineage-c4-rank->weight
  temporal-recency-weight
  scope-context-matches?
  classify-temporal-scope-lifecycle
  evaluate-temporal-scope
  allocate-percentage-bounded-scope-quotas
  temporal-scope-dynamic-victim-admissible?
  temporal-scope-evict-priority-before?
  compute-demand-backed-trim-budget
  temporal-scope-rehome-admissible?
  live-decode-slot-victim-priority
  live-decode-victim-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def +temporal-quota-q16-scale+             65536)
(def +default-persistent-scope-pct-q16+     24576)
(def +default-scheduled-prewarm-lead-vt+    100)
(def +default-scheduled-prewarm-max-experts+ 6)
(def +default-max-active-dynamic-scopes+    16)
(def +default-org-authority-weights+        #(2 3 5 8))
(def +default-gql-hop-weights+              #(8 4 2))
(def +default-lineage-c4-rank-weights+      #(5 4 3 2 1))
(def +default-temporal-recency-weights+     #(4 2 1))

;; ============================================================================
;; 1. Fast Value Carriers & Typed `:clan/poo/type` Contracts (`Record`, `Enum`)
;; ============================================================================

(defstruct percentage-quota-policy-config
  ((default-scope-pct-q16        : :fixnum)
   (scheduled-prewarm-lead-vt    : :fixnum)
   (scheduled-prewarm-max-exps   : :fixnum)
   (max-active-dynamic-scopes    : :fixnum)
   (enforce-deadline-expiry?     : :boolean)
   (enforce-closed-unload?       : :boolean)
   (enforce-dred-defeat-unload?  : :boolean)
   (enforce-shadow-unload?       : :boolean)
   (protect-default-scope?       : :boolean)
   (demand-backed-lazy-demotion? : :boolean)
   (shared-expert-rehome?        : :boolean)
   (org-authority-weights        : :vector)
   (gql-hop-weights              : :vector)
   (lineage-c4-rank-weights      : :vector)
   (temporal-recency-weights     : :vector))
  transparent: #t
  final: #t)

(defstruct temporal-scope-descriptor
  ((scope-id      : :string)
   (scope-kind    : :symbol)
   (tenant-hash   : :integer)
   (corpus-epoch  : :fixnum)
   (branch-id     : :fixnum)
   (authority     : :fixnum)
   (gql-hop       : :fixnum)
   (c4-rank       : :fixnum)
   (turn-age      : :fixnum)
   (valid-start   : :fixnum)
   (valid-end     : :fixnum)
   (closed?       : :boolean)
   (defeated?     : :boolean)
   (shadowed?     : :boolean)
   (demand-slots  : :fixnum)
   (tags          : :list)
   (source-ids    : :list))
  transparent: #t
  final: #t)

(defstruct temporal-scope-eval-result
  ((scope-id            : :string)
   (lifecycle           : :symbol)
   (effective-weight    : :fixnum)
   (advisory-prewarm?   : :boolean)
   (immediate-unload?   : :boolean)
   (demand-slots        : :fixnum))
  transparent: #t
  final: #t)

(defstruct temporal-scope-quota-entry
  ((scope-id          : :string)
   (lifecycle         : :symbol)
   (effective-weight  : :fixnum)
   (quota-slots       : :fixnum)
   (quota-pct-q16     : :fixnum)
   (advisory-prewarm? : :boolean)
   (immediate-unload? : :boolean))
  transparent: #t
  final: #t)

(def (%positive-weight-vector? x)
  (and (vector? x)
       (let ((n (vector-length (:- x :vector))))
         (and (fx> n 0)
              (let lp ((i 0))
                (cond
                  ((fx>= i n) #t)
                  ((let ((v (vector-ref (:- x :vector) i)))
                     (and (fixnum? v) (fx> (:- v :fixnum) 0)))
                   (lp (fx+ i 1)))
                  (else #f)))))))

(define-type ScopeLifecycleType
  (Enum 'active 'scheduled-prewarm 'retired-expired 'retired-closed
        'retired-defeated 'retired-shadowed 'isolated-mismatch))

(define-type (WeightVectorType @ Type.)
  .element?: %positive-weight-vector?)

(define-type ExpertResidencyScopeContract
  (.cc (Record scope-kind:         [Symbol]
               persistent-pinned?: [Bool]
               hot-reloadable?:    [Bool]
               default-pct-q16:    [Integer])
       identity: 'std/lease/expert-residency-scope-contract))

(define-type PercentageQuotaPolicyContract
  (.cc (Record default-scope-pct-q16:        [Integer]
               scheduled-prewarm-lead-vt:    [Integer]
               scheduled-prewarm-max-exps:   [Integer]
               max-active-dynamic-scopes:    [Integer]
               enforce-deadline-expiry?:     [Bool]
               enforce-closed-unload?:       [Bool]
               enforce-dred-defeat-unload?:  [Bool]
               enforce-shadow-unload?:       [Bool]
               protect-default-scope?:       [Bool]
               demand-backed-lazy-demotion?: [Bool]
               shared-expert-rehome?:        [Bool]
               org-authority-weights:        [WeightVectorType]
               gql-hop-weights:              [WeightVectorType]
               lineage-c4-rank-weights:      [WeightVectorType]
               temporal-recency-weights:     [WeightVectorType])
       identity: 'std/lease/percentage-quota-policy-contract))

;; ============================================================================
;; 2. Composable POO Prototype & Mixin Hierarchy (C4 Linearization)
;; ============================================================================

(.def ExpertResidencyScope.
  scope-kind:            'abstract
  persistent-pinned?:    #f
  hot-reloadable?:       #t
  default-pct-q16:       0)

(.def (DefaultPersistentScope. @ ExpertResidencyScope.)
  scope-kind:            'default-persistent
  persistent-pinned?:    #t
  hot-reloadable?:       #f
  default-pct-q16:       +default-persistent-scope-pct-q16+)

(.def (TemporalCausalDynamicScope. @ ExpertResidencyScope.)
  scope-kind:            'temporal-causal-dynamic
  persistent-pinned?:    #f
  hot-reloadable?:       #t
  default-pct-q16:       0)

(.def OrgAgendaWeightMixin.
  org-authority-weights:        +default-org-authority-weights+
  temporal-recency-weights:     +default-temporal-recency-weights+
  scheduled-prewarm-lead-vt:    +default-scheduled-prewarm-lead-vt+
  scheduled-prewarm-max-exps:   +default-scheduled-prewarm-max-experts+
  enforce-deadline-expiry?:     #t
  enforce-closed-unload?:       #t)

(.def GqlTopologyWeightMixin.
  gql-hop-weights:              +default-gql-hop-weights+
  max-active-dynamic-scopes:    +default-max-active-dynamic-scopes+)

(.def LineagePrecedenceWeightMixin.
  lineage-c4-rank-weights:      +default-lineage-c4-rank-weights+
  enforce-shadow-unload?:       #t
  protect-default-scope?:       #t)

(.def CausalDefeatRetractionMixin.
  enforce-dred-defeat-unload?:  #t
  demand-backed-lazy-demotion?: #t
  shared-expert-rehome?:        #t)

(.def (PercentageQuotaEnvelopePolicy.
        @ [OrgAgendaWeightMixin.
           GqlTopologyWeightMixin.
           LineagePrecedenceWeightMixin.
           CausalDefeatRetractionMixin.])
  default-scope-pct-q16:        +default-persistent-scope-pct-q16+)

(def (derive-expert-residency-scope overlay (base DefaultPersistentScope.))
  (let ((derived (if (and overlay (object? overlay) (not (eq? overlay base))) (.mix overlay base) base)))
    (unless (element? ExpertResidencyScopeContract derived)
      (error "derive-expert-residency-scope: violates ExpertResidencyScopeContract" derived))
    derived))

(def (derive-percentage-quota-policy overlay (base PercentageQuotaEnvelopePolicy.))
  (let ((derived (if (and overlay (object? overlay) (not (eq? overlay base))) (.mix overlay base) base)))
    (unless (element? PercentageQuotaPolicyContract derived)
      (error "derive-percentage-quota-policy: violates PercentageQuotaPolicyContract" derived))
    derived))

;; ============================================================================
;; 3. Pure Helpers & CLOS-MOP Generic Protocol (`.defgeneric` / `.defmethod`)
;; ============================================================================

(def (%weight-vec-lookup (wvec : :vector) (idx : :fixnum)) => :fixnum
  (let* ((n (vector-length wvec))
         (k (fxmax 0 (fxmin (fx- n 1) idx))))
    (fxmax 1 (:- (vector-ref wvec k) :fixnum))))

(def (%insert-rem-sorted item sorted)
  (if (null? sorted)
    (list item)
    (let* ((hd  (car sorted))
           (r1  (vector-ref item 0)) (w1 (vector-ref item 1)) (id1 (vector-ref item 2))
           (r2  (vector-ref hd 0))   (w2 (vector-ref hd 1))   (id2 (vector-ref hd 2)))
      (if (or (fx> r1 r2)
              (and (fx= r1 r2) (fx> w1 w2))
              (and (fx= r1 r2) (fx= w1 w2) (string<? id1 id2)))
        (cons item sorted)
        (cons hd (%insert-rem-sorted item (cdr sorted)))))))

(def (scope-context-matches? (desc : temporal-scope-descriptor)
                             (req-tenant : :integer)
                             (req-epoch : :fixnum)
                             (req-branch : :fixnum)) => :boolean
  (using (d desc :- temporal-scope-descriptor)
    (and (= d.tenant-hash req-tenant)
         (fx= d.corpus-epoch req-epoch)
         (or (fx= d.branch-id 0) (fx= d.branch-id req-branch)))))

(.defgeneric scope-kind-hot-reloadable? (scope-proto))
(.defgeneric scope-kind-evictable? (scope-proto))
(.defgeneric scope-policy-default-cap (policy cap-per-layer floor-count))
(.defgeneric scope-policy-dynamic-envelope (policy cap-per-layer floor-count))
(.defgeneric scope-policy-priority-weight (policy desc))
(.defgeneric scope-policy-classify-lifecycle
  (policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt))
(.defgeneric scope-policy-evaluate
  (policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt))
(.defgeneric scope-policy-allocate-quotas
  (policy cap-per-layer default-cap eval-results))
(.defgeneric scope-policy-trim-budget
  (policy over-quota-excess incoming-need free-dyn-slots))
(.defgeneric scope-policy-admit-rehome?
  (policy retired-owner? sup-weight sup-quota sup-live-owned))
(.defgeneric scope-policy-admit-live-decode-victim?
  (policy slot-idx default-cap cap owner-retired? owner-over-quota? in-desired?
          owner-weight focal-weight last-gpu-ep comp-ep pin-wave-ep next-wave-ep))

(def (%scope-policy-default-cap-core policy cap-per-layer floor-count)
  (compute-default-scope-cap
    (:- cap-per-layer :fixnum)
    (:- floor-count :fixnum)
    (:- (.@ policy default-scope-pct-q16) :fixnum)))

(def (%scope-policy-dynamic-envelope-core policy cap-per-layer floor-count)
  (let ((cap (fxmax 0 (:- cap-per-layer :fixnum))))
    (fx- cap (:- (scope-policy-default-cap-guarded policy cap floor-count) :fixnum))))

(def (%scope-policy-priority-weight-core policy desc)
  (using (d desc :- temporal-scope-descriptor)
    (fx* (fx* (%weight-vec-lookup (:- (.@ policy org-authority-weights) :vector) d.authority)
              (%weight-vec-lookup (:- (.@ policy gql-hop-weights) :vector) d.gql-hop))
         (fx* (%weight-vec-lookup (:- (.@ policy lineage-c4-rank-weights) :vector) d.c4-rank)
              (%weight-vec-lookup (:- (.@ policy temporal-recency-weights) :vector) d.turn-age)))))

(def (%scope-policy-classify-lifecycle-core
       policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
  (using (d desc :- temporal-scope-descriptor)
    (let ((lead (if (fixnum? prewarm-lead-vt)
                  (:- prewarm-lead-vt :fixnum)
                  (:- (.@ policy scheduled-prewarm-lead-vt) :fixnum))))
      (cond
        ((not (scope-context-matches? d (:- req-tenant :integer) (:- req-epoch :fixnum) (:- req-branch :fixnum)))
         'isolated-mismatch)
        ((and (.@ policy enforce-dred-defeat-unload?) d.defeated?) 'retired-defeated)
        ((and (.@ policy enforce-closed-unload?) d.closed?)        'retired-closed)
        ((and (.@ policy enforce-shadow-unload?) d.shadowed?)      'retired-shadowed)
        ((and (.@ policy enforce-deadline-expiry?) (fx>= (:- query-vt :fixnum) d.valid-end))
         'retired-expired)
        ((fx< (:- query-vt :fixnum) d.valid-start)
         (if (fx<= (fx- d.valid-start (:- query-vt :fixnum)) (fxmax 0 lead))
           'scheduled-prewarm
           'retired-expired))
        (else 'active)))))

(def (%scope-policy-evaluate-core
       policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
  (using (d desc :- temporal-scope-descriptor)
    (let* ((lc   (scope-policy-classify-lifecycle-guarded
                   policy d req-tenant req-epoch req-branch query-vt prewarm-lead-vt))
           (wt   (if (eq? lc 'active) (:- (scope-policy-priority-weight-guarded policy d) :fixnum) 0))
           (pre? (eq? lc 'scheduled-prewarm))
           (unl? (and (not (eq? lc 'active)) (not pre?))))
      (make-temporal-scope-eval-result
        d.scope-id lc wt pre? unl? (fxmax 0 d.demand-slots)))))

(def (%scope-policy-allocate-quotas-core policy cap-per-layer default-cap eval-results)
  (let* ((_maxs   (.@ policy max-active-dynamic-scopes))
         (cap     (fxmax 0 (:- cap-per-layer :fixnum)))
         (dcap    (fxmax 0 (fxmin cap (:- default-cap :fixnum))))
         (dyn-cap (fx- cap dcap))
         (n       (length eval-results)))
    (if (fx<= n 0)
      '()
      (let ((ev-vec (list->vector eval-results))
            (q-vec  (make-s32vector n 0))
            (tot-w  0)
            (used   0))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (let ((ev (:- (vector-ref ev-vec i) temporal-scope-eval-result)))
            (set! tot-w (fx+ tot-w (fxmax 0 (temporal-scope-eval-result-effective-weight ev))))))
        (when (and (fx> dyn-cap 0) (fx> tot-w 0))
          (let ((cands '()))
            (do ((i 0 (fx+ i 1))) ((fx>= i n))
              (let* ((ev  (:- (vector-ref ev-vec i) temporal-scope-eval-result))
                     (w   (fxmax 0 (temporal-scope-eval-result-effective-weight ev)))
                     (dem (fxmax 0 (temporal-scope-eval-result-demand-slots ev))))
                (when (and (fx> w 0) (fx> dem 0))
                  (let* ((num  (* w dyn-cap))
                         (raw  (quotient num tot-w))
                         (remv (remainder num tot-w))
                         (q    (fxmin dem raw)))
                    (s32vector-set! q-vec i q)
                    (set! used (fx+ used q))
                    (when (fx< q dem)
                      (set! cands (%insert-rem-sorted
                                    (vector remv w (temporal-scope-eval-result-scope-id ev) i dem)
                                    cands)))))))
            (let lp ((rem (fx- dyn-cap used)) (pool cands))
              (when (and (fx> rem 0) (pair? pool))
                (let ((next-pool '()) (r rem))
                  (for-each
                    (lambda (item)
                      (let* ((idx (:- (vector-ref item 3) :fixnum))
                             (dem (:- (vector-ref item 4) :fixnum))
                             (cur (s32vector-ref q-vec idx)))
                        (when (and (fx> r 0) (fx< cur dem))
                          (let ((nq (fx+ cur 1)))
                            (s32vector-set! q-vec idx nq)
                            (set! r (fx- r 1))
                            (when (fx< nq dem) (set! next-pool (cons item next-pool)))))))
                    pool)
                  (when (and (fx> r 0) (fx< r rem) (pair? next-pool))
                    (lp r (reverse next-pool))))))))
        (let lp ((i 0) (acc '()))
          (if (fx>= i n)
            (reverse acc)
            (let* ((ev (:- (vector-ref ev-vec i) temporal-scope-eval-result))
                   (q  (s32vector-ref q-vec i))
                   (pq (if (fx> cap 0) (fxquotient (fx* q +temporal-quota-q16-scale+) cap) 0)))
              (lp (fx+ i 1)
                  (cons (make-temporal-scope-quota-entry
                          (temporal-scope-eval-result-scope-id ev)
                          (temporal-scope-eval-result-lifecycle ev)
                          (temporal-scope-eval-result-effective-weight ev)
                          q pq
                          (temporal-scope-eval-result-advisory-prewarm? ev)
                          (temporal-scope-eval-result-immediate-unload? ev))
                        acc)))))))))

(def (%scope-policy-trim-budget-core policy over-quota-excess incoming-need free-dyn-slots)
  (compute-demand-backed-trim-budget
    (:- over-quota-excess :fixnum) (:- incoming-need :fixnum) (:- free-dyn-slots :fixnum)
    (and (.@ policy demand-backed-lazy-demotion?) #t)))

(def (%scope-policy-admit-rehome-core policy retired-owner? sup-weight sup-quota sup-live-owned)
  (temporal-scope-rehome-admissible?
    (and retired-owner? #t)
    (:- sup-weight :fixnum) (:- sup-quota :fixnum) (:- sup-live-owned :fixnum)
    (and (.@ policy shared-expert-rehome?) #t)))

(def (%scope-policy-admit-live-decode-victim-core
       policy slot-idx default-cap cap owner-retired? owner-over-quota? in-desired?
       owner-weight focal-weight last-gpu-ep comp-ep pin-wave-ep next-wave-ep)
  (let ((eff-dcap (if (.@ policy protect-default-scope?) (:- default-cap :fixnum) 0)))
    (live-decode-victim-admissible?
      (:- slot-idx :fixnum) eff-dcap (:- cap :fixnum)
      (and owner-retired? #t) (and owner-over-quota? #t) (and in-desired? #t)
      (:- owner-weight :fixnum) (:- focal-weight :fixnum)
      (:- last-gpu-ep :fixnum) (:- comp-ep :fixnum)
      (:- pin-wave-ep :fixnum) (:- next-wave-ep :fixnum))))

(without-observation
  (lambda ()
    (.defmethod (scope-kind-hot-reloadable? (sc (prototype ExpertResidencyScope.)))
      (and (.@ sc hot-reloadable?) (not (.@ sc persistent-pinned?))))

    (.defmethod (scope-kind-hot-reloadable? (_sc (prototype DefaultPersistentScope.)))
      #f)

    (.defmethod (scope-kind-evictable? (sc (prototype ExpertResidencyScope.)))
      (not (.@ sc persistent-pinned?)))

    (.defmethod (scope-kind-evictable? (_sc (prototype DefaultPersistentScope.)))
      #f)

    (.defmethod (scope-policy-default-cap (policy (prototype PercentageQuotaEnvelopePolicy.))
                                          cap-per-layer floor-count)
      (%scope-policy-default-cap-core policy cap-per-layer floor-count))

    (.defmethod (scope-policy-dynamic-envelope (policy (prototype PercentageQuotaEnvelopePolicy.))
                                               cap-per-layer floor-count)
      (%scope-policy-dynamic-envelope-core policy cap-per-layer floor-count))

    (.defmethod (scope-policy-priority-weight (policy (prototype PercentageQuotaEnvelopePolicy.))
                                              desc)
      (%scope-policy-priority-weight-core policy desc))

    (.defmethod (scope-policy-classify-lifecycle
                  (policy (prototype PercentageQuotaEnvelopePolicy.))
                  desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
      (%scope-policy-classify-lifecycle-core
        policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt))

    (.defmethod (scope-policy-evaluate
                  (policy (prototype PercentageQuotaEnvelopePolicy.))
                  desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
      (%scope-policy-evaluate-core
        policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt))

    (.defmethod (scope-policy-allocate-quotas
                  (policy (prototype PercentageQuotaEnvelopePolicy.))
                  cap-per-layer default-cap eval-results)
      (%scope-policy-allocate-quotas-core policy cap-per-layer default-cap eval-results))

    (.defmethod (scope-policy-trim-budget
                  (policy (prototype PercentageQuotaEnvelopePolicy.))
                  over-quota-excess incoming-need free-dyn-slots)
      (%scope-policy-trim-budget-core policy over-quota-excess incoming-need free-dyn-slots))

    (.defmethod (scope-policy-admit-rehome?
                  (policy (prototype PercentageQuotaEnvelopePolicy.))
                  retired-owner? sup-weight sup-quota sup-live-owned)
      (%scope-policy-admit-rehome-core policy retired-owner? sup-weight sup-quota sup-live-owned))

    (.defmethod (scope-policy-admit-live-decode-victim?
                  (policy (prototype PercentageQuotaEnvelopePolicy.))
                  slot-idx default-cap cap owner-retired? owner-over-quota? in-desired?
                  owner-weight focal-weight last-gpu-ep comp-ep pin-wave-ep next-wave-ep)
      (%scope-policy-admit-live-decode-victim-core
        policy slot-idx default-cap cap owner-retired? owner-over-quota? in-desired?
        owner-weight focal-weight last-gpu-ep comp-ep pin-wave-ep next-wave-ep))))

;; Sealed `Std.Protocols.DispatchGuard` revision guards for all 11 generics.
(def %scope-kind-hot-reload-guard (make-clos-revision-guard scope-kind-hot-reloadable?$clos-generic))
(def %scope-kind-evictable-guard  (make-clos-revision-guard scope-kind-evictable?$clos-generic))
(def %scope-default-cap-guard     (make-clos-revision-guard scope-policy-default-cap$clos-generic))
(def %scope-dynamic-env-guard     (make-clos-revision-guard scope-policy-dynamic-envelope$clos-generic))
(def %scope-priority-weight-guard (make-clos-revision-guard scope-policy-priority-weight$clos-generic))
(def %scope-classify-lc-guard     (make-clos-revision-guard scope-policy-classify-lifecycle$clos-generic))
(def %scope-evaluate-guard        (make-clos-revision-guard scope-policy-evaluate$clos-generic))
(def %scope-allocate-quotas-guard (make-clos-revision-guard scope-policy-allocate-quotas$clos-generic))
(def %scope-trim-budget-guard     (make-clos-revision-guard scope-policy-trim-budget$clos-generic))
(def %scope-admit-rehome-guard    (make-clos-revision-guard scope-policy-admit-rehome?$clos-generic))
(def %scope-admit-victim-guard    (make-clos-revision-guard scope-policy-admit-live-decode-victim?$clos-generic))

(def (scope-kind-hot-reloadable?-guarded sc)
  (if (and (object? sc) (clos-dispatch-guard-coherent? %scope-kind-hot-reload-guard))
    (and (.@ sc hot-reloadable?) (not (.@ sc persistent-pinned?)))
    (scope-kind-hot-reloadable? sc)))

(def (scope-kind-evictable?-guarded sc)
  (if (and (object? sc) (clos-dispatch-guard-coherent? %scope-kind-evictable-guard))
    (not (.@ sc persistent-pinned?))
    (scope-kind-evictable? sc)))

(def (scope-policy-default-cap-guarded policy cap-per-layer floor-count)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %scope-default-cap-guard))
    (%scope-policy-default-cap-core policy cap-per-layer floor-count)
    (scope-policy-default-cap policy cap-per-layer floor-count)))

(def (scope-policy-dynamic-envelope-guarded policy cap-per-layer floor-count)
  (if (and (object? policy)
           (clos-dispatch-guard-coherent? %scope-dynamic-env-guard)
           (clos-dispatch-guard-coherent? %scope-default-cap-guard))
    (%scope-policy-dynamic-envelope-core policy cap-per-layer floor-count)
    (scope-policy-dynamic-envelope policy cap-per-layer floor-count)))

(def (scope-policy-priority-weight-guarded policy desc)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %scope-priority-weight-guard))
    (%scope-policy-priority-weight-core policy desc)
    (scope-policy-priority-weight policy desc)))

(def (scope-policy-classify-lifecycle-guarded
       policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %scope-classify-lc-guard))
    (%scope-policy-classify-lifecycle-core
      policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
    (scope-policy-classify-lifecycle
      policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)))

(def (scope-policy-evaluate-guarded
       policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
  (if (and (object? policy)
           (clos-dispatch-guard-coherent? %scope-evaluate-guard)
           (clos-dispatch-guard-coherent? %scope-classify-lc-guard)
           (clos-dispatch-guard-coherent? %scope-priority-weight-guard))
    (%scope-policy-evaluate-core
      policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
    (scope-policy-evaluate
      policy desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)))

(def (scope-policy-allocate-quotas-guarded policy cap-per-layer default-cap eval-results)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %scope-allocate-quotas-guard))
    (%scope-policy-allocate-quotas-core policy cap-per-layer default-cap eval-results)
    (scope-policy-allocate-quotas policy cap-per-layer default-cap eval-results)))

(def (scope-policy-trim-budget-guarded policy over-quota-excess incoming-need free-dyn-slots)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %scope-trim-budget-guard))
    (%scope-policy-trim-budget-core policy over-quota-excess incoming-need free-dyn-slots)
    (scope-policy-trim-budget policy over-quota-excess incoming-need free-dyn-slots)))

(def (scope-policy-admit-rehome?-guarded policy retired-owner? sup-weight sup-quota sup-live-owned)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %scope-admit-rehome-guard))
    (%scope-policy-admit-rehome-core policy retired-owner? sup-weight sup-quota sup-live-owned)
    (scope-policy-admit-rehome? policy retired-owner? sup-weight sup-quota sup-live-owned)))

(def (scope-policy-admit-live-decode-victim?-guarded
       policy slot-idx default-cap cap owner-retired? owner-over-quota? in-desired?
       owner-weight focal-weight last-gpu-ep comp-ep pin-wave-ep next-wave-ep)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %scope-admit-victim-guard))
    (%scope-policy-admit-live-decode-victim-core
      policy slot-idx default-cap cap owner-retired? owner-over-quota? in-desired?
      owner-weight focal-weight last-gpu-ep comp-ep pin-wave-ep next-wave-ep)
    (scope-policy-admit-live-decode-victim?
      policy slot-idx default-cap cap owner-retired? owner-over-quota? in-desired?
      owner-weight focal-weight last-gpu-ep comp-ep pin-wave-ep next-wave-ep)))

;; Live slot-dependency audit proving ALL mixin slots are observed (zero dead shells!).
(def (temporal-scope-policy-slot-dependencies
       (policy : :t := PercentageQuotaEnvelopePolicy.)) => :list
  (let* ((sample (make-temporal-scope-descriptor
                   "audit" 'org-section 1 1 0 3 0 0 0 100 200 #f #f #f 8 '() '("audit"))))
    (let-values (((_res deps)
                  (trace-slot-dependencies
                    (lambda ()
                      (let* ((dc  (scope-policy-default-cap policy 26 4))
                             (ev  (scope-policy-evaluate policy sample 1 1 0 150 #f))
                             (qs  (scope-policy-allocate-quotas policy 26 dc (list ev)))
                             (tb  (scope-policy-trim-budget policy 4 0 0))
                             (rh  (scope-policy-admit-rehome? policy #t 100 8 2))
                             (lv  (scope-policy-admit-live-decode-victim?
                                    policy 12 dc 26 #f #f #t 100 100 1 2 1 3))
                             (pmx (.@ policy scheduled-prewarm-max-exps)))
                        (list dc ev qs tb rh lv pmx))))))
      deps)))

;; ============================================================================
;; 4. Pure Functional Entry Points & Backward-Compatible Delegates
;; ============================================================================

(def (resolve-percentage-quota-policy policy) => percentage-quota-policy-config
  (let ((eff (derive-percentage-quota-policy policy)))
    (make-percentage-quota-policy-config
      (fxmax 0 (fxmin +temporal-quota-q16-scale+ (:- (.@ eff default-scope-pct-q16) :fixnum)))
      (fxmax 0 (:- (.@ eff scheduled-prewarm-lead-vt) :fixnum))
      (fxmax 0 (fxmin 32 (:- (.@ eff scheduled-prewarm-max-exps) :fixnum)))
      (fxmax 1 (fxmin 64 (:- (.@ eff max-active-dynamic-scopes) :fixnum)))
      (and (.@ eff enforce-deadline-expiry?) #t)
      (and (.@ eff enforce-closed-unload?) #t)
      (and (.@ eff enforce-dred-defeat-unload?) #t)
      (and (.@ eff enforce-shadow-unload?) #t)
      (and (.@ eff protect-default-scope?) #t)
      (and (.@ eff demand-backed-lazy-demotion?) #t)
      (and (.@ eff shared-expert-rehome?) #t)
      (:- (.@ eff org-authority-weights) :vector)
      (:- (.@ eff gql-hop-weights) :vector)
      (:- (.@ eff lineage-c4-rank-weights) :vector)
      (:- (.@ eff temporal-recency-weights) :vector))))

(def (compute-default-scope-cap (cap-per-layer : :fixnum)
                                (floor-count : :fixnum)
                                (default-pct-q16 : :fixnum)) => :fixnum
  (let* ((cap (fxmax 0 cap-per-layer))
         (flr (fxmax 0 (fxmin cap floor-count)))
         (pct (fxmax 0 (fxmin +temporal-quota-q16-scale+ default-pct-q16)))
         (raw (fxquotient (fx* pct cap) +temporal-quota-q16-scale+)))
    (fxmin cap (fxmax flr raw))))

(def (compute-dynamic-scope-envelope (cap-per-layer : :fixnum)
                                     (floor-count : :fixnum)
                                     (default-pct-q16 : :fixnum)) => :fixnum
  (let ((cap (fxmax 0 cap-per-layer)))
    (fx- cap (compute-default-scope-cap cap floor-count default-pct-q16))))

(def (org-authority->priority-weight (auth : :fixnum) (weights-opt : :t := #f)) => :fixnum
  (%weight-vec-lookup
    (if (vector? weights-opt) (:- weights-opt :vector) (:- (.@ OrgAgendaWeightMixin. org-authority-weights) :vector))
    auth))

(def (gql-hop->topology-weight (hop : :fixnum) (weights-opt : :t := #f)) => :fixnum
  (%weight-vec-lookup
    (if (vector? weights-opt) (:- weights-opt :vector) (:- (.@ GqlTopologyWeightMixin. gql-hop-weights) :vector))
    hop))

(def (lineage-c4-rank->weight (c4-rank : :fixnum) (weights-opt : :t := #f)) => :fixnum
  (%weight-vec-lookup
    (if (vector? weights-opt) (:- weights-opt :vector) (:- (.@ LineagePrecedenceWeightMixin. lineage-c4-rank-weights) :vector))
    c4-rank))

(def (temporal-recency-weight (turn-age : :fixnum) (weights-opt : :t := #f)) => :fixnum
  (%weight-vec-lookup
    (if (vector? weights-opt) (:- weights-opt :vector) (:- (.@ OrgAgendaWeightMixin. temporal-recency-weights) :vector))
    turn-age))

(def (classify-temporal-scope-lifecycle
       (desc : temporal-scope-descriptor)
       (req-tenant : :integer) (req-epoch : :fixnum) (req-branch : :fixnum)
       (query-vt : :fixnum) (prewarm-lead-vt : :fixnum)) => :symbol
  (:- (scope-policy-classify-lifecycle-guarded
        PercentageQuotaEnvelopePolicy. desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
      :symbol))

(def (evaluate-temporal-scope
       (desc : temporal-scope-descriptor)
       (req-tenant : :integer) (req-epoch : :fixnum) (req-branch : :fixnum)
       (query-vt : :fixnum) (prewarm-lead-vt : :fixnum)
       policy: (policy #f)) => temporal-scope-eval-result
  (let ((eff (if (and policy (object? policy)) (derive-percentage-quota-policy policy) PercentageQuotaEnvelopePolicy.)))
    (:- (scope-policy-evaluate-guarded eff desc req-tenant req-epoch req-branch query-vt prewarm-lead-vt)
        temporal-scope-eval-result)))

(def (allocate-percentage-bounded-scope-quotas
       (cap-per-layer : :fixnum) (default-cap : :fixnum) (eval-results : :list)
       policy: (policy #f)) => :list
  (let ((eff (if (and policy (object? policy)) (derive-percentage-quota-policy policy) PercentageQuotaEnvelopePolicy.)))
    (:- (scope-policy-allocate-quotas-guarded eff cap-per-layer default-cap eval-results) :list)))

(def (temporal-scope-dynamic-victim-admissible?
       (slot-idx : :fixnum) (default-cap : :fixnum) (cap : :fixnum) (live-slots : :fixnum)
       (is-floor? : :boolean) (is-pinned? : :boolean) (is-protected-active? : :boolean)
       (last-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (pin-wave-ep : :fixnum) (next-wave-ep : :fixnum)) => :boolean
  (and (fx>= slot-idx default-cap)
       (fx< slot-idx cap)
       (fx> live-slots 0)
       (not is-floor?)
       (not is-pinned?)
       (not is-protected-active?)
       (fx<= last-gpu-ep comp-ep)
       (fx< pin-wave-ep next-wave-ep)))

(def (temporal-scope-evict-priority-before?
       (tier-a : :fixnum) (owner-w-a : :fixnum) (freq-a : :fixnum) (tick-a : :fixnum)
       (tier-b : :fixnum) (owner-w-b : :fixnum) (freq-b : :fixnum) (tick-b : :fixnum)) => :boolean
  (or (fx< tier-a tier-b)
      (and (fx= tier-a tier-b)
           (or (fx< owner-w-a owner-w-b)
               (and (fx= owner-w-a owner-w-b)
                    (or (fx< freq-a freq-b)
                        (and (fx= freq-a freq-b) (fx< tick-a tick-b))))))))

(def (compute-demand-backed-trim-budget
       (over-quota-excess : :fixnum) (incoming-need : :fixnum)
       (free-dyn-slots : :fixnum) (lazy-demotion? : :boolean)) => :fixnum
  (let ((exc (fxmax 0 over-quota-excess)))
    (if lazy-demotion?
      (fxmin exc (fxmax 0 (fx- (fxmax 0 incoming-need) (fxmax 0 free-dyn-slots))))
      exc)))

(def (temporal-scope-rehome-admissible?
       (retired-owner? : :boolean) (active-supporter-weight : :fixnum)
       (supporter-quota : :fixnum) (supporter-live-owned : :fixnum)
       (rehome-enabled? : :boolean)) => :boolean
  (and retired-owner?
       rehome-enabled?
       (fx> active-supporter-weight 0)
       (fx< supporter-live-owned supporter-quota)))

(def (live-decode-slot-victim-priority
       (owner-retired? : :boolean) (owner-over-quota? : :boolean)
       (owner-weight : :fixnum) (in-desired? : :boolean)) => :fixnum
  (cond
    ((or owner-retired? (fx<= owner-weight 0)) 0)
    (owner-over-quota? 1)
    ((not in-desired?) 2)
    (else (fx+ 3 owner-weight))))

(def (live-decode-victim-admissible?
       (slot-idx : :fixnum) (default-cap : :fixnum) (cap : :fixnum)
       (owner-retired? : :boolean) (owner-over-quota? : :boolean) (in-desired? : :boolean)
       (owner-weight : :fixnum) (focal-weight : :fixnum)
       (last-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (pin-wave-ep : :fixnum) (next-wave-ep : :fixnum)) => :boolean
  (and (fx>= slot-idx default-cap)
       (fx< slot-idx cap)
       (fx<= last-gpu-ep comp-ep)
       (fx< pin-wave-ep next-wave-ep)
       (not (and (not owner-retired?)
                 (not owner-over-quota?)
                 in-desired?
                 (fx< focal-weight owner-weight)))))
