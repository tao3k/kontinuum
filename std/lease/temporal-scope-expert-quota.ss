;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Percentage-Bounded POO Scope & Temporal-Causal (`Org × ISO GQL × Lineage ×
;;; Temporal Causality`) Expert Residency Quota Algebra
;;; (`std/lease/temporal-scope-expert-quota.ss`).
;;;
;;; Executable Tier-1 Std SSOT mirroring:
;;;   - `dev/proofs/lean/InferenceContextSystem/TemporalScopePercentageQuotaResidencySafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsTemporalScopePercentageQuotaResidencySpec.lean`
;;;
;;; Strictly pure Tier-1 Std: ZERO higher-layer imports, ZERO C/FFI, ZERO raw I/O,
;;; ZERO raw mutexes, ZERO hardcoded domain or model names.

(import (only-in :clan/poo/object .def .@ .has? .mix))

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
  ExpertResidencyScope.
  DefaultPersistentScope.
  TemporalCausalDynamicScope.
  PercentageQuotaEnvelopePolicy.
  OrgAgendaWeightMixin.
  GqlTopologyWeightMixin.
  LineagePrecedenceWeightMixin.
  CausalDefeatRetractionMixin.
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
  temporal-scope-evict-priority-before?)

(declare (block) (standard-bindings) (extended-bindings))

;; Q16 fixed-point scale (`65536 = 100%`).
(def +temporal-quota-q16-scale+             65536)
;; Default persistent scope share (`~37.5% = 24576 / 65536` of per-layer UMA-safe cap).
(def +default-persistent-scope-pct-q16+     24576)
;; Default Org `SCHEDULED` lookahead lead window (`100` in `YYYYMMDDHHMM` = `1 hour`).
(def +default-scheduled-prewarm-lead-vt+    100)
;; Max advisory `MADV_WILLNEED` experts per layer for `SCHEDULED` lookahead scopes (`0` evictions).
(def +default-scheduled-prewarm-max-experts+ 6)
;; Soft upper bound on concurrent dynamic scopes considered per reconciliation.
(def +default-max-active-dynamic-scopes+    16)

(defstruct percentage-quota-policy-config
  ((default-scope-pct-q16       : :fixnum)
   (scheduled-prewarm-lead-vt   : :fixnum)
   (scheduled-prewarm-max-exps  : :fixnum)
   (max-active-dynamic-scopes   : :fixnum)
   (enforce-deadline-expiry?    : :boolean)
   (enforce-closed-unload?      : :boolean)
   (enforce-dred-defeat-unload? : :boolean)
   (enforce-shadow-unload?      : :boolean)
   (protect-default-scope?      : :boolean))
  transparent: #t
  final: #t)

(defstruct temporal-scope-descriptor
  ((scope-id      : :string)
   (scope-kind    : :symbol)   ;; 'default-persistent | 'org-section | 'gql-neighborhood | 'lineage-cut | 'tag-group | 'dynamic
   (tenant-hash   : :integer)
   (corpus-epoch  : :fixnum)
   (branch-id     : :fixnum)   ;; 0 = committed shared; > 0 = isolated branch
   (authority     : :fixnum)   ;; Org priority lattice: 3=[#A], 2=[#B], 1=[#C], 0=[#D]
   (gql-hop       : :fixnum)   ;; 0=focal, 1=1-hop lateral neighbor, 2+=tag/background
   (c4-rank       : :fixnum)   ;; 0=highest C4 precedence rank
   (turn-age      : :fixnum)   ;; turns elapsed since last focal activation
   (valid-start   : :fixnum)   ;; Org SCHEDULED / VALID_FROM
   (valid-end     : :fixnum)   ;; Org DEADLINE / CLOSED / VALID_TO (half-open)
   (closed?       : :boolean)  ;; Org DONE / CANCELLED / CLOSED
   (defeated?     : :boolean)  ;; Temporal Causality DRed defeated / transitively stale
   (shadowed?     : :boolean)  ;; Lineage :SUPERSEDES: / C4 override shadowed
   (demand-slots  : :fixnum)   ;; desired dynamic slots per layer (0..cap)
   (tags          : :list)     ;; inherited Org :tags: (strings, zero hardcodes)
   (source-ids    : :list))    ;; Org/GQL node IDs grounding this scope
  transparent: #t
  final: #t)

(defstruct temporal-scope-eval-result
  ((scope-id            : :string)
   (lifecycle           : :symbol)   ;; 'active | 'scheduled-prewarm | 'retired-expired | 'retired-closed | 'retired-defeated | 'retired-shadowed | 'isolated-mismatch
   (effective-weight    : :fixnum)   ;; 0 unless 'active
   (advisory-prewarm?   : :boolean)  ;; #t iff 'scheduled-prewarm
   (immediate-unload?   : :boolean)  ;; #t iff retired or isolated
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

;; Declarative C4 POO Prototype Hierarchy (no redundant namespace/type prefixes).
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

(.def PercentageQuotaEnvelopePolicy.
  default-scope-pct-q16:       +default-persistent-scope-pct-q16+
  scheduled-prewarm-lead-vt:   +default-scheduled-prewarm-lead-vt+
  scheduled-prewarm-max-exps:  +default-scheduled-prewarm-max-experts+
  max-active-dynamic-scopes:   +default-max-active-dynamic-scopes+
  enforce-deadline-expiry?:    #t
  enforce-closed-unload?:      #t
  enforce-dred-defeat-unload?: #t
  enforce-shadow-unload?:      #t
  protect-default-scope?:      #t)

(.def (OrgAgendaWeightMixin. @ PercentageQuotaEnvelopePolicy.)
  scheduled-prewarm-lead-vt:   +default-scheduled-prewarm-lead-vt+
  enforce-deadline-expiry?:    #t
  enforce-closed-unload?:      #t)

(.def (GqlTopologyWeightMixin. @ PercentageQuotaEnvelopePolicy.)
  max-active-dynamic-scopes:   +default-max-active-dynamic-scopes+)

(.def (LineagePrecedenceWeightMixin. @ PercentageQuotaEnvelopePolicy.)
  enforce-shadow-unload?:      #t
  protect-default-scope?:      #t)

(.def (CausalDefeatRetractionMixin. @ PercentageQuotaEnvelopePolicy.)
  enforce-dred-defeat-unload?: #t)

(def (resolve-percentage-quota-policy policy) => percentage-quota-policy-config
  (let* ((eff (if (and policy (not (eq? policy PercentageQuotaEnvelopePolicy.)))
                (.mix policy PercentageQuotaEnvelopePolicy.)
                PercentageQuotaEnvelopePolicy.))
         (pct  (if (.has? eff default-scope-pct-q16)
                 (:- (.@ eff default-scope-pct-q16) :fixnum)
                 +default-persistent-scope-pct-q16+))
         (lead (if (.has? eff scheduled-prewarm-lead-vt)
                 (:- (.@ eff scheduled-prewarm-lead-vt) :fixnum)
                 +default-scheduled-prewarm-lead-vt+))
         (pmax (if (.has? eff scheduled-prewarm-max-exps)
                 (:- (.@ eff scheduled-prewarm-max-exps) :fixnum)
                 +default-scheduled-prewarm-max-experts+))
         (smax (if (.has? eff max-active-dynamic-scopes)
                 (:- (.@ eff max-active-dynamic-scopes) :fixnum)
                 +default-max-active-dynamic-scopes+))
         (edl? (if (.has? eff enforce-deadline-expiry?)    (and (.@ eff enforce-deadline-expiry?) #t) #t))
         (ecl? (if (.has? eff enforce-closed-unload?)      (and (.@ eff enforce-closed-unload?) #t) #t))
         (edr? (if (.has? eff enforce-dred-defeat-unload?) (and (.@ eff enforce-dred-defeat-unload?) #t) #t))
         (esh? (if (.has? eff enforce-shadow-unload?)      (and (.@ eff enforce-shadow-unload?) #t) #t))
         (pds? (if (.has? eff protect-default-scope?)      (and (.@ eff protect-default-scope?) #t) #t)))
    (make-percentage-quota-policy-config
      (fxmax 0 (fxmin +temporal-quota-q16-scale+ pct))
      (fxmax 0 lead)
      (fxmax 0 (fxmin 32 pmax))
      (fxmax 1 (fxmin 64 smax))
      edl? ecl? edr? esh? pds?)))

;; Exact non-bloating envelope partition (`DefaultPersistentScope` + `DynamicEnvelope = cap`).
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

;; Pure structural multipliers mirroring Lean 4 proofs (`ZERO` domain hardcoding!).
(def (org-authority->priority-weight (auth : :fixnum)) => :fixnum
  (cond
    ((fx>= auth 3) 8)
    ((fx= auth 2)  5)
    ((fx= auth 1)  3)
    (else          2)))

(def (gql-hop->topology-weight (hop : :fixnum)) => :fixnum
  (cond
    ((fx<= hop 0) 8)
    ((fx= hop 1)  4)
    (else         2)))

(def (lineage-c4-rank->weight (c4-rank : :fixnum)) => :fixnum
  (fxmax 1 (fx- 5 (fxmin 4 (fxmax 0 c4-rank)))))

(def (temporal-recency-weight (turn-age : :fixnum)) => :fixnum
  (cond
    ((fx<= turn-age 0) 4)
    ((fx= turn-age 1)  2)
    (else              1)))

(def (scope-context-matches? (desc : temporal-scope-descriptor)
                             (req-tenant : :integer)
                             (req-epoch : :fixnum)
                             (req-branch : :fixnum)) => :boolean
  (using (d desc :- temporal-scope-descriptor)
    (and (= d.tenant-hash req-tenant)
         (fx= d.corpus-epoch req-epoch)
         (or (fx= d.branch-id 0) (fx= d.branch-id req-branch)))))

(def (classify-temporal-scope-lifecycle
       (desc : temporal-scope-descriptor)
       (req-tenant : :integer)
       (req-epoch : :fixnum)
       (req-branch : :fixnum)
       (query-vt : :fixnum)
       (prewarm-lead-vt : :fixnum)) => :symbol
  (using (d desc :- temporal-scope-descriptor)
    (cond
      ((not (scope-context-matches? d req-tenant req-epoch req-branch)) 'isolated-mismatch)
      (d.defeated? 'retired-defeated)
      (d.closed?   'retired-closed)
      (d.shadowed? 'retired-shadowed)
      ((fx>= query-vt d.valid-end) 'retired-expired)
      ((fx< query-vt d.valid-start)
       (if (fx<= (fx- d.valid-start query-vt) (fxmax 0 prewarm-lead-vt))
         'scheduled-prewarm
         'retired-expired))
      (else 'active))))

(def (evaluate-temporal-scope
       (desc : temporal-scope-descriptor)
       (req-tenant : :integer)
       (req-epoch : :fixnum)
       (req-branch : :fixnum)
       (query-vt : :fixnum)
       (prewarm-lead-vt : :fixnum)) => temporal-scope-eval-result
  (using (d desc :- temporal-scope-descriptor)
    (let* ((lc (classify-temporal-scope-lifecycle d req-tenant req-epoch req-branch query-vt prewarm-lead-vt))
           (wt (if (eq? lc 'active)
                 (fx* (fx* (org-authority->priority-weight d.authority)
                           (gql-hop->topology-weight d.gql-hop))
                      (fx* (lineage-c4-rank->weight d.c4-rank)
                           (temporal-recency-weight d.turn-age)))
                 0))
           (pre? (eq? lc 'scheduled-prewarm))
           (unl? (and (not (eq? lc 'active)) (not pre?))))
      (make-temporal-scope-eval-result
        d.scope-id lc wt pre? unl? (fxmax 0 d.demand-slots)))))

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

;; Exact Non-Bloating Proportional Percentage Quota Allocation:
;;   1. Every zero-weight scope (`retired-*`, `isolated-mismatch`, `scheduled-prewarm`) gets `0`.
;;   2. Base floor allocation `min(demand_i, floor(w_i * dynCap / totalW))` satisfies `sum <= dynCap`.
;;   3. Leftover `rem = dynCap - sum(base)` is redistributed to uncapped active scopes in
;;      descending `(remainder, weight, scope-id)` priority order, stopping at `rem = 0`.
;;   Invariant: `sum(quota_i) <= dynCap` ALWAYS (`defaultCap + sum(quota_i) <= capPerLayer`).
(def (allocate-percentage-bounded-scope-quotas
       (cap-per-layer : :fixnum)
       (default-cap : :fixnum)
       (eval-results : :list)) => :list
  (let* ((cap     (fxmax 0 cap-per-layer))
         (dcap    (fxmax 0 (fxmin cap default-cap)))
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
          ;; Step 1: Floor proportional quota bounded by demand.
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
            ;; Step 2: Multi-pass conserving remainder distribution while `rem > 0` and uncapped scopes exist.
            (let lp ((rem (fx- dyn-cap used)) (pool cands))
              (when (and (fx> rem 0) (pair? pool))
                (let ((next-pool '())
                      (r rem))
                  (for-each
                    (lambda (item)
                      (let* ((idx (:- (vector-ref item 3) :fixnum))
                             (dem (:- (vector-ref item 4) :fixnum))
                             (cur (s32vector-ref q-vec idx)))
                        (when (and (fx> r 0) (fx< cur dem))
                          (let ((nq (fx+ cur 1)))
                            (s32vector-set! q-vec idx nq)
                            (set! r (fx- r 1))
                            (when (fx< nq dem)
                              (set! next-pool (cons item next-pool)))))))
                    pool)
                  (when (and (fx> r 0) (fx< r rem) (pair? next-pool))
                    (lp r (reverse next-pool))))))))
        ;; Emit exact quota entries in input order.
        (let lp ((i 0) (acc '()))
          (if (fx>= i n)
            (reverse acc)
            (let* ((ev (:- (vector-ref ev-vec i) temporal-scope-eval-result))
                   (q  (s32vector-ref q-vec i))
                   (pq (if (fx> cap 0)
                         (fxquotient (fx* q +temporal-quota-q16-scale+) cap)
                         0)))
              (lp (fx+ i 1)
                  (cons (make-temporal-scope-quota-entry
                          (temporal-scope-eval-result-scope-id ev)
                          (temporal-scope-eval-result-lifecycle ev)
                          (temporal-scope-eval-result-effective-weight ev)
                          q pq
                          (temporal-scope-eval-result-advisory-prewarm? ev)
                          (temporal-scope-eval-result-immediate-unload? ev))
                        acc)))))))))

;; Strict dynamic victim admission guard mirroring Lean 4 `dynamicVictimAdmissible`.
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

;; Priority-ordered eviction comparator:
;;   Tier 0: `retracted_cone` (DEADLINE expired / CLOSED / DRed defeated / isolated) FIRST!
;;   Tier 1: over-quota dynamic slot (lowest owner scope weight FIRST, then coldest `(freq, tick)`).
;;   Tier 2: unowned stale dynamic slot (coldest `(freq, tick)`).
(def (temporal-scope-evict-priority-before?
       (tier-a : :fixnum) (owner-w-a : :fixnum) (freq-a : :fixnum) (tick-a : :fixnum)
       (tier-b : :fixnum) (owner-w-b : :fixnum) (freq-b : :fixnum) (tick-b : :fixnum)) => :boolean
  (or (fx< tier-a tier-b)
      (and (fx= tier-a tier-b)
           (or (fx< owner-w-a owner-w-b)
               (and (fx= owner-w-a owner-w-b)
                    (or (fx< freq-a freq-b)
                        (and (fx= freq-a freq-b) (fx< tick-a tick-b))))))))
