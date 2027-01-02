;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pre-Mount Zero-Eviction Cold Hydration & Departed-Cut Reclamation, Free-Topic
;;; Live Chat Worker Automatic Expand/Remove (`:gerbil-ascent`), Online Cross-Topic
;;; Base-Core Promotion, Signed Cross-Session Sediment, Causal-Defeat Rectification,
;;; and Bidirectional MRR-Data Exchange (`runtime/wavefront/topic-expert-lifecycle.ss`).
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO new Metal kernels,
;;; ZERO raw mutexes, ZERO top-level mutated globals (`concurrent-table`),
;;; `GLOBAL_SCC = 0`.

(import :std/sync/concurrent
        (only-in :clan/poo/object .mix)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload
        :tao3k/kontinuum/std/lease/expert-base-core-and-ascent-policy
        :tao3k/kontinuum/std/lease/pre-mount-hydration-and-topic-lifecycle
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget
        :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence live-topic-shift-reclaim-admissible?)
        (only-in :tao3k/kontinuum/std/lease/hierarchical-emmu-kv-folding-closure
                 hf-sediment-pre-mount-admissible?)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert.
                 coerce-information-certificate cert-strictness-rank)
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        (only-in "wavefront-residency-algebra.ss" ect-moe-premount-ascent-reclaim-ok?)
        "expert-overlay-loader.ss"
        "expert-residency-handoff.ss"
        "topic-sediment-store.ss"
        "topic-sediment-premount.ss"
        "lineage-expert-hot-reloader.ss"
        "topic-expert-lifecycle-ops.ss")

(export
  (struct-out topic-footprint-entry)
  (struct-out topic-rectification-state)
  (struct-out topic-lifecycle-state)
  topic-lifecycle-for-prog
  topic-lifecycle-pre-mount-hydrate!
  topic-lifecycle-begin-turn!
  topic-lifecycle-commit-turn!
  topic-lifecycle-observe-scope-and-promote!
  topic-lifecycle-promote-from-reloader!
  topic-lifecycle-record-cut-footprint!
  topic-lifecycle-prune-stale-entries!
  topic-lifecycle-hydrate-sediment!
  topic-lifecycle-save-sediment!
  topic-lifecycle-export-sediment-records
  topic-lifecycle-import-sediment-records!
  topic-lifecycle-rectify-defeated!
  topic-lifecycle-apply-certificate!
  topic-lifecycle-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +topic-lifecycle-by-drv+ (make-concurrent-table 16 eq? eq?-hash))

(defstruct topic-lifecycle-state
  ((rel                         : lineage-expert-reloader)
   (policy                      : :t)
   (sediment-policy             : :t)
   ;; Pre-mount hydration state & telemetry
   (last-plan-digest            : :integer)
   (pre-mount-fires             : :fixnum)
   (pre-mount-reclaims          : :fixnum)
   (pre-mount-free-fills        : :fixnum)
   ;; Free-topic worker state & telemetry
   (topic-entries               : :t)         ;; ht: key -> topic-footprint-entry
   (prev-tenant-hash            : :integer)
   (prev-slot-id                : :fixnum)
   (prev-corpus-epoch           : :fixnum)
   (prev-topic-hash             : :integer)
   (prev-sig-hashes             : :list)
   (active-topic-hash           : :integer)
   (active-sig-hashes           : :list)
   (active-tenant-hash          : :integer)
   (active-slot-id              : :fixnum)
   (active-corpus-epoch         : :fixnum)
   (active-turn-armed?          : :boolean)
   (topic-shift-removes         : :fixnum)
   (topic-shift-reclaimed-slots : :fixnum)
   (topic-recall-expands        : :fixnum)
   (topic-recall-free-fills     : :fixnum)
   (topic-commits               : :fixnum)
   ;; Cross-topic/cross-lineage Base-Core promotion state & telemetry
   (scope-seen-ht               : :t)         ;; ht: scope-key -> vector(L) of ht(eid -> #t)
   (distinct-scope-counts       : :vector)    ;; vector(L) of s32vector(E)
   (stability-scores            : :vector)    ;; vector(L) of s32vector(E)
   (stable-core-promotions      : :fixnum)
   ;; Cross-session sediment, temporal decay, cert budget, Markov & rectification telemetry
   (turn-clock                  : :fixnum)
   (topic-transitions           : :t)         ;; ht: topic-key -> ht(next-th -> count)
   (sediment-hydrates           : :fixnum)
   (sediment-saves              : :fixnum)
   (stale-evictions             : :fixnum)
   (markov-prefetches           : :fixnum)
   (markov-advised-slices       : :fixnum)
   (active-cert-rank            : :fixnum)
   (caller-floor-rank           : :fixnum)
   (rect-state                  : topic-rectification-state))
  transparent: #t
  final: #t)

(def (%make-layer-vecs (nl : :fixnum) (ne : :fixnum)) => :vector (topic-sediment-make-layer-vecs nl ne))
(def (%zero-layer-vecs! (v : :vector) (nl : :fixnum) (ne : :fixnum)) => :void
  (topic-lifecycle-zero-layer-vecs! v nl ne))
(def (%topic-key (ten-h : :integer) (slot-id : :fixnum) (epoch : :fixnum) (th : :integer)) => :string
  (topic-sediment-key ten-h slot-id epoch th))

(def (topic-lifecycle-for-prog prog)
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel)) #f
      (let* ((r (:- rel lineage-expert-reloader)) (drv (lineage-expert-reloader-drv r))
             (cur (concurrent-table-ref +topic-lifecycle-by-drv+ drv #f)))
        (if (topic-lifecycle-state? cur) cur
          (let* ((nl (lineage-expert-reloader-n-layers r)) (ne (lineage-expert-reloader-n-experts r))
                 (st (make-topic-lifecycle-state
                       r TopicLifecyclePolicy. TopicSedimentPolicy. 0 0 0 0
                       (make-hash-table) 0 0 1 0 '() 0 '() 0 0 1 #f 0 0 0 0 0
                       (make-hash-table) (%make-layer-vecs nl ne) (%make-layer-vecs nl ne) 0
                       0 (make-hash-table) 0 0 0 0 0 2 0 (make-empty-topic-rectification-state))))
            (concurrent-table-set! +topic-lifecycle-by-drv+ drv st) st))))))

;; ============================================================================
;; 1. Pre-Mount Zero-Eviction Cold Hydration & Departed-Cut Reclaim
;; ============================================================================

(def (%aggregate-strata-candidates (strata : :list) (nl : :fixnum) (ne : :fixnum)
                                   (min-sc : :fixnum) (max-k : :fixnum)) => :vector
  (topic-lifecycle-aggregate-strata-candidates strata nl ne min-sc max-k))

(def (%plan-ids-digest (epoch : :fixnum) (branch : :fixnum) (ids : :list)) => :integer
  (topic-lifecycle-plan-ids-digest epoch branch ids))

;; Fires AFTER causal-cut admission and BEFORE `%ensure-causal-cut-mounted!` runs
;; prefill Layer 0! Reclaims departed-cut dynamic slots via `:gerbil-ascent` (when
;; switching cuts under full dynamic pool) while protecting Base-Core & incoming
;; cut experts, then fills incoming hydrated/semantic experts directly into FREE
;; dynamic slots `[B_base .. C_env - 1]` + targeted `MADV_WILLNEED`!
;; Returns `(values reclaimed-slots free-filled-slots)`.
(def (topic-lifecycle-pre-mount-hydrate!
       prog
       (tenant-domain : :string)
       (corpus-epoch : :fixnum)
       (active-branch : :fixnum)
       (mount-order-ids : :list)
       (focal-ids : :list)
       (precedence-list : :list)
       (shadowed-ids : :list)
       (external-defeats : :list)
       stale-in-cut: (stale-in-cut : :fixnum := 0)
       graph-index:  (graph-index : :t := #f))
  (let ((st (and (current-nd10-lineage-hot-reload-enabled?)
                 (topic-lifecycle-for-prog prog))))
    (if (not (topic-lifecycle-state? st))
      (values 0 0)
      (using (ts st :- topic-lifecycle-state)
        (let* ((r      ts.rel)
               (drv    (lineage-expert-reloader-drv r))
               (pool   (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
               (stg    (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
               (nl     (lineage-expert-reloader-n-layers r))
               (ne     (lineage-expert-reloader-n-experts r))
               (cap    (pre-wired-pool-state-cap-per-layer pool))
               (bcap   (lineage-expert-reloader-base-core-cap r))
               (fanc   (lineage-expert-reloader-base-floor-count r))
               (cfg    (nd12-resolve-lifecycle-config ts.policy))
               (prev-dg ts.last-plan-digest)
               (inc-dg (%plan-ids-digest corpus-epoch active-branch mount-order-ids))
               (same?  (and (not (= inc-dg 0)) (= inc-dg prev-dg)))
               (ten-h  (expert-fnv64-string tenant-domain)))
          (if (or (not (nd12-lifecycle-config-enable-pre-mount-hydrate? cfg))
                  same?
                  (not (fx= stale-in-cut 0))
                  (fx>= bcap cap))
            (values 0 0)
            (let* ((eff-pol (nd10-compose-trigger-policy (lineage-expert-reloader-base-policy r) '()))
                   (clamped (nd10-clamp-hot-reload-policy eff-pol cap nl 'query-decode))
                   (part    (nd11-resolve-base-partition eff-pol cap))
                   (dyn-cap (fxmax 0 (fx- cap bcap)))
                   (max-fil (topic-sediment-headroom-safe-fill-cap drv (fxmin dyn-cap (nd12-lifecycle-config-pre-mount-max-fill-per-layer cfg))))
                   (max-rec (fxmin dyn-cap (nd12-lifecycle-config-pre-mount-max-reclaim-per-layer cfg))))
              (let-values (((strata sem-hit?)
                            (lineage-expert-reloader-collect-strata
                              r ten-h corpus-epoch active-branch 0
                              focal-ids precedence-list shadowed-ids external-defeats
                              stale-in-cut clamped graph-index
                              (nd11-base-partition-semantic-neighbor-w-q16 part))))
                (when sem-hit?
                  (set! (lineage-expert-reloader-semantic-neighbor-hits r)
                    (fx+ (lineage-expert-reloader-semantic-neighbor-hits r) 1)))
                (set! ts.last-plan-digest inc-dg)
                (let-values (((sed-cands sed-cnt)
                              (if (and (fx> max-fil 0)
                                       (or (null? strata)
                                           (and (not (= inc-dg 0))
                                                (hash-key? ts.topic-entries (%topic-key ten-h 1 corpus-epoch inc-dg)))))
                                (topic-sediment-extract-premount-candidates
                                  ts.topic-entries ts.rect-state ten-h 1 corpus-epoch inc-dg
                                  ts.turn-clock nl ne max-fil (nd13-resolve-sediment-config ts.sediment-policy))
                                (values #f 0))))
                  (let* ((use-sed? (and (vector? sed-cands) (fx> sed-cnt 0)))
                         (has-cands? (or use-sed? (pair? strata)))
                         (cands   (cond (use-sed? (:- sed-cands :vector))
                                        ((pair? strata) (%aggregate-strata-candidates strata nl ne 1 (fxmax 1 max-fil)))
                                        (else #f)))
                         (live-v  (pre-wired-transient-staging-layer-live-hot stg))
                         (min-fr  (let lp ((li 0) (mf cap))
                                    (if (fx>= li nl) mf (lp (fx+ li 1) (fxmin mf (fxmax 0 (fx- cap (s32vector-ref live-v li))))))))
                         (do-rec? (ect-moe-premount-ascent-reclaim-ok? prev-dg inc-dg stale-in-cut max-rec min-fr (pair? external-defeats) (pair? shadowed-ids)))
                         (ret-vec (and do-rec? (topic-sediment-collect-defeated-footprints r ten-h corpus-epoch active-branch shadowed-ids external-defeats max-rec)))
                         (eff-rec (if do-rec? (topic-sediment-demand-backed-reclaim-cap drv nl max-rec min-fr cands ret-vec) 0))
                         (rec-n   (if (fx> eff-rec 0)
                                    (let-values (((rem def) (expert-unbind-all-layers-ascent! drv nl bcap fanc (lineage-expert-reloader-active-overlays r) ret-vec eff-rec protect-eids-vec: cands)))
                                      (set! (lineage-expert-reloader-ascent-arbiter-runs r) (fx+ (lineage-expert-reloader-ascent-arbiter-runs r) 1))
                                      (set! (lineage-expert-reloader-hot-reload-explicit-removes r) (fx+ (lineage-expert-reloader-hot-reload-explicit-removes r) rem))
                                      (set! (lineage-expert-reloader-hot-reload-deferred-inflight r) (fx+ (lineage-expert-reloader-hot-reload-deferred-inflight r) def))
                                      rem)
                                    0)))
                    (if (or (not has-cands?) (fx<= max-fil 0))
                      (begin
                        (when (fx> rec-n 0) (set! ts.pre-mount-fires (fx+ ts.pre-mount-fires 1)) (set! ts.pre-mount-reclaims (fx+ ts.pre-mount-reclaims rec-n)))
                        (values rec-n 0))
                      (let* ((l0-live (s32vector-ref live-v 0))
                             (adm?    (if use-sed?
                                        (hf-sediment-pre-mount-admissible? #t #t #t #t (fx> sed-cnt 0) stale-in-cut bcap cap l0-live (fxmin 1 (fxmax 0 (fx- cap l0-live))))
                                        (nd12-pre-mount-hydrate-admissible? #t same? #t #t #t #f stale-in-cut bcap cap l0-live (fxmin 1 (fxmax 0 (fx- cap l0-live))))))
                             (fill-n  (if adm? (expert-fill-free-dynamic-layers! drv nl ne bcap (:- cands :vector) max-fil) 0)))
                        (when (and use-sed? (fx= stale-in-cut 0))
                          (topic-sediment-advise-premount-3tensor! drv nl ne (:- sed-cands :vector) (fxmax 2 max-fil)))
                        (set! ts.pre-mount-fires (fx+ ts.pre-mount-fires 1))
                        (set! ts.pre-mount-reclaims (fx+ ts.pre-mount-reclaims rec-n))
                        (set! ts.pre-mount-free-fills (fx+ ts.pre-mount-free-fills fill-n))
                        (set! (lineage-expert-reloader-hot-reload-free-fills r) (fx+ (lineage-expert-reloader-hot-reload-free-fills r) fill-n))
                        (values rec-n fill-n)))))))))))))

;; ============================================================================
;; 2. Free-Topic Live Chat Worker Automatic Expand & `:gerbil-ascent` Remove
;; ============================================================================

;; Called BEFORE prefill Layer 0 in free-topic chat (`full-rt-worker-handle-stream!`).
;; Returns `(values topic-shifted? reclaimed-slots recalled? free-filled-slots)`.
(def (topic-lifecycle-begin-turn!
       prog
       (prompt-text : :string)
       (saved-lcp-toks : :fixnum)
       tenant-domain: (tenant-domain : :string := "default")
       slot-id:       (slot-id : :fixnum := 1)
       corpus-epoch:  (corpus-epoch : :fixnum := 1))
  (let ((st (and (current-nd10-lineage-hot-reload-enabled?)
                 (topic-lifecycle-for-prog prog))))
    (if (not (topic-lifecycle-state? st))
      (values #f 0 #f 0)
      (using (ts st :- topic-lifecycle-state)
        (let* ((r       ts.rel)
               (drv     (lineage-expert-reloader-drv r))
               (pool    (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
               (stg     (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
               (nl      (lineage-expert-reloader-n-layers r))
               (ne      (lineage-expert-reloader-n-experts r))
               (cap     (pre-wired-pool-state-cap-per-layer pool))
               (bcap    (lineage-expert-reloader-base-core-cap r))
               (cfg     (nd12-resolve-lifecycle-config ts.policy))
               (ten-h   (expert-fnv64-string tenant-domain))
               (sig     (nd12-extract-prompt-signature-hashes prompt-text))
               (curr-th (nd12-signature-primary-topic-hash sig)))
          (if (or (not (nd12-lifecycle-config-enable-free-topic-lifecycle? cfg))
                  (= curr-th 0))
            (values #f 0 #f 0)
            (let* ((sed-cfg  (nd13-resolve-sediment-config ts.sediment-policy))
                   (cert-bud (nd13-resolve-cert-residency-budget ts.sediment-policy ts.caller-floor-rank ts.active-cert-rank))
                   (jac-prev (nd12-signature-jaccard-q16 ts.prev-sig-hashes sig))
                   (shift?   (nd12-topic-shift-remove-admissible?
                               ts.prev-topic-hash curr-th saved-lcp-toks jac-prev
                               (nd12-lifecycle-config-topic-shift-jaccard-q16 cfg)
                               (= ts.prev-tenant-hash ten-h)
                               (fx= ts.prev-slot-id slot-id)))
                   (dyn-cap  (fxmax 0 (fx- cap bcap)))
                   (raw-rec  (fxmin dyn-cap (nd12-lifecycle-config-pre-mount-max-reclaim-per-layer cfg)))
                   (max-rec  (if (fx> raw-rec 0)
                               (fxmax 1 (fxquotient (fx* raw-rec (nd13-cert-residency-budget-reclaim-scale-q16 cert-bud)) +nd13-q16-one+))
                               0))
                   (max-fil  (fxmin dyn-cap (nd12-lifecycle-config-pre-mount-max-fill-per-layer cfg)))
                   (nb-th    (nd12-lifecycle-config-topic-neighbor-jaccard-q16 cfg))
                   (match-pr (topic-lifecycle-find-best-cluster-match
                               ts.topic-entries ts.rect-state ten-h slot-id corpus-epoch
                               curr-th sig ts.turn-clock nl ne sed-cfg nb-th))
                   (canon-th (if (pair? match-pr)
                               (topic-footprint-entry-topic-hash (:- (car match-pr) topic-footprint-entry))
                               curr-th))
                   (cvec     (and (pair? match-pr) (fx> max-fil 0)
                                  (let ((me (:- (car match-pr) topic-footprint-entry))
                                        (v  (make-vector nl '())))
                                    (do ((li 0 (fx+ li 1))) ((fx>= li nl) v)
                                      (vector-set! v li
                                        (expert-extract-top-candidates
                                          (:- (vector-ref (topic-footprint-entry-layer-scores me) li) :s32vector)
                                          ne 1 max-fil))))))
                   (eff-rec  (if (pair? match-pr) max-rec (fxmin 4 max-rec)))
                   (do-shift? (same-cluster-reclaim-admissible? ts.prev-topic-hash canon-th shift? eff-rec))
                   (rec-n    (begin
                               (pre-wired-transient-reset-prefill-hist! stg)
                               (if do-shift?
                                 (let ((rem
                                         (if (live-topic-shift-reclaim-admissible? #t (pre-wired-expert-slab-driver-mass-floor-q16 drv))
                                           (let-values (((rm _def)
                                                         (lineage-expert-reloader-remove-overlay!
                                                           prog (string-append "TOPIC:" (number->string ts.prev-topic-hash))
                                                           protect-eids-vec: cvec max-removes-per-layer: eff-rec)))
                                             rm)
                                           0)))
                                   (expert-apply-shift-dynamic-decay! drv bcap +default-shift-decay-bits+)
                                   (pre-wired-transient-arm-shift-boost! stg +default-shift-boost-waves+)
                                   (when (fx> rem 0)
                                     (set! ts.topic-shift-removes (fx+ ts.topic-shift-removes 1))
                                     (set! ts.topic-shift-reclaimed-slots (fx+ ts.topic-shift-reclaimed-slots rem)))
                                   rem)
                                 (begin
                                   (pre-wired-transient-clear-shift-armed! stg)
                                   0))))
                   (live0    (s32vector-ref (pre-wired-transient-staging-layer-live-hot stg) 0))
                   (recalled? #f)
                   (fill-n    0))
              (when (and (pair? match-pr) cvec)
                (let* ((me   (:- (car match-pr) topic-footprint-entry))
                       (mj   (:- (cdr match-pr) :fixnum))
                       (ex?  (= (topic-footprint-entry-topic-hash me) curr-th)))
                  (when (nd12-topic-recall-expand-admissible?
                          (topic-footprint-entry-tenant-hash me) ten-h
                          (topic-footprint-entry-slot-id me) slot-id
                          (topic-footprint-entry-corpus-epoch me) corpus-epoch
                          mj nb-th ex? bcap cap live0)
                    (let-values (((_og ff)
                                  (lineage-expert-reloader-add-overlay!
                                    prog (string-append "TOPIC:" (number->string canon-th))
                                    TopicLifecyclePolicy.
                                    layer-eids-vec: cvec
                                    max-free-per-layer: max-fil)))
                      (set! recalled? #t)
                      (set! fill-n ff)
                      (set! ts.topic-recall-expands (fx+ ts.topic-recall-expands 1))
                      (set! ts.topic-recall-free-fills (fx+ ts.topic-recall-free-fills ff))))))
              ;; Arm online turn accumulator so prefill+decode waves record footprints for this topic!
              (%zero-layer-vecs! (lineage-expert-reloader-turn-accum-vec r) nl ne)
              (set! (lineage-expert-reloader-turn-active? r) #t)
              (set! (lineage-expert-reloader-turn-waves-observed r) 0)
              (set! ts.active-topic-hash canon-th)
              (set! ts.active-sig-hashes sig)
              (set! ts.active-tenant-hash ten-h)
              (set! ts.active-slot-id slot-id)
              (set! ts.active-corpus-epoch corpus-epoch)
              (set! ts.active-turn-armed? #t)
              (values do-shift? rec-n recalled? fill-n))))))))

;; ============================================================================
;; 3. Online Cross-Topic / Cross-Lineage Base-Core Promotion
;; ============================================================================

;; Record observed hot experts for `scope-key` and promote any non-Base-Core expert
;; appearing across `>= min-promo-scopes` distinct scopes into `[floor .. B_base - 1]`.
;; Returns count of promoted Base-Core slots.
(def (topic-lifecycle-observe-scope-and-promote!
       prog
       (scope-key : :string)
       (turn-accum-vec : :vector)
       sediment-path: (sediment-path : :string := "")
       model-digest:  (model-digest : :integer := 0)) => :fixnum
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st))
      0
      (using (ts st :- topic-lifecycle-state)
        (let* ((r      ts.rel)
               (drv    (lineage-expert-reloader-drv r))
               (pool   (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state))
               (nl     (lineage-expert-reloader-n-layers r))
               (ne     (lineage-expert-reloader-n-experts r))
               (bcap   (lineage-expert-reloader-base-core-cap r))
               (fanc   (lineage-expert-reloader-base-floor-count r))
               (cfg    (nd12-resolve-lifecycle-config ts.policy))
               (min-sc (nd12-lifecycle-config-base-core-promo-min-scopes cfg))
               (promos 0))
          (if (or (not (nd12-lifecycle-config-enable-online-base-promo? cfg))
                  (fx<= bcap fanc)
                  (fx<= (string-length scope-key) 0))
            0
            (let ((seen-vec (or (hash-ref ts.scope-seen-ht scope-key #f)
                                (let ((v (make-vector nl #f)))
                                  (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                                    (vector-set! v li (make-hash-table-eq)))
                                  (hash-put! ts.scope-seen-ht scope-key v)
                                  v))))
              (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                (let* ((src   (:- (vector-ref turn-accum-vec li) :s32vector))
                       (cands (expert-extract-top-candidates src ne 4 (fxmax 4 bcap)))
                       (sht   (vector-ref seen-vec li))
                       (dcnt  (:- (vector-ref ts.distinct-scope-counts li) :s32vector))
                       (stab  (:- (vector-ref ts.stability-scores li) :s32vector))
                       (e2s   (:- (vector-ref (pre-wired-pool-state-e2s-vec pool) li) :s32vector))
                       (lay-p #f))
                  (for-each
                    (lambda (pr)
                      (let ((eid (:- (car pr) :fixnum))
                            (sc  (:- (cdr pr) :fixnum)))
                        (when (and (fx>= eid 0) (fx< eid ne) (fx> sc 0))
                          (unless (hash-ref sht eid #f)
                            (hash-put! sht eid #t)
                            (s32vector-set! dcnt eid (fxmin 65535 (fx+ (s32vector-ref dcnt eid) 1))))
                          (let* ((ns (fxmin 65535 (fx+ (s32vector-ref stab eid) (fxmin 32 sc))))
                                 (ds (s32vector-ref dcnt eid))
                                 (cs (s32vector-ref e2s eid)))
                            (s32vector-set! stab eid ns)
                            (when (and (not lay-p)
                                       (fx>= ds min-sc)
                                       (or (fx< cs 0) (fx>= cs bcap)))
                              (when (expert-promote-base-core-slot!
                                      drv li eid ds min-sc fanc bcap ns stab #t #t)
                                (set! lay-p #t)
                                (set! promos (fx+ promos 1))))))))
                    cands)))
              (when (fx> promos 0)
                (set! ts.stable-core-promotions (fx+ ts.stable-core-promotions promos))
                (topic-lifecycle-save-base-core-sediment!
                  r drv pool nl ne bcap sediment-path model-digest))
              promos)))))))

;; Commit observed free-topic turn footprints, advance temporal-decay clock,
;; record Markov topic transitions, issue zero-eviction next-topic `MADV_WILLNEED`,
;; persist optional signed topic sediment, and run online Base-Core promotion.
;; Returns `(values committed? promoted-slots)`.
(def (topic-lifecycle-commit-turn!
       prog
       (turn-ok? : :boolean)
       sediment-path:       (sediment-path : :string := "")
       topic-sediment-path: (topic-sediment-path : :string := "")
       model-digest:        (model-digest : :integer := 0))
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st))
      (values #f 0)
      (using (ts st :- topic-lifecycle-state)
        (let* ((r      ts.rel)
               (armed? ts.active-turn-armed?)
               (waves  (lineage-expert-reloader-turn-waves-observed r)))
          (set! ts.active-turn-armed? #f)
          (set! (lineage-expert-reloader-turn-active? r) #f)
          (if (or (not armed?) (not turn-ok?) (fx<= waves 0) (= ts.active-topic-hash 0))
            (values #f 0)
            (let* ((drv     (lineage-expert-reloader-drv r))
                   (nl      (lineage-expert-reloader-n-layers r))
                   (ne      (lineage-expert-reloader-n-experts r))
                   (sed-cfg (nd13-resolve-sediment-config ts.sediment-policy))
                   (now-clk (fx+ ts.turn-clock 1))
                   (ten     ts.active-tenant-hash)
                   (sl      ts.active-slot-id)
                   (ep      ts.active-corpus-epoch)
                   (cth     ts.active-topic-hash)
                   (key     (%topic-key ten sl ep cth))
                   (ent     (or (hash-ref ts.topic-entries key #f)
                                (let ((ne-ent (make-topic-footprint-entry
                                                ten sl ep cth ts.active-sig-hashes 0 now-clk
                                                (%make-layer-vecs nl ne)
                                                (topic-rectification-state-rect-epoch ts.rect-state) 0)))
                                  (hash-put! ts.topic-entries key ne-ent)
                                  ne-ent)))
                   (e       (:- ent topic-footprint-entry))
                   (av      (lineage-expert-reloader-turn-accum-vec r))
                   (dv      (topic-footprint-entry-layer-scores e)))
              (set! ts.turn-clock now-clk)
              (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                (let ((src (:- (vector-ref av li) :s32vector))
                      (dst (:- (vector-ref dv li) :s32vector)))
                  (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne))
                    (let ((nv (s32vector-ref src ei)) (ov (s32vector-ref dst ei)))
                      (when (or (fx> nv 0) (fx> ov 0))
                        (s32vector-set! dst ei (fxmin 65535 (fx+ (fxquotient (fx* ov 3) 4) nv))))))))
              (set! (topic-footprint-entry-turns-recorded e) (fx+ (topic-footprint-entry-turns-recorded e) 1))
              (set! (topic-footprint-entry-last-seen-turn e) now-clk)
              (set! (topic-footprint-entry-rect-epoch e) (topic-rectification-state-rect-epoch ts.rect-state))
              (set! (topic-footprint-entry-sig-hashes e)
                (consolidate-cluster-signature-hashes
                  (topic-footprint-entry-sig-hashes e) ts.active-sig-hashes +default-cluster-sig-max-hashes+))
              ;; Record tenant/slot/epoch-fenced Markov transition `prev -> curr`.
              (when (and (= ts.prev-tenant-hash ten)
                         (fx= ts.prev-slot-id sl)
                         (fx= ts.prev-corpus-epoch ep)
                         (markov-transition-admissible?
                           ts.prev-topic-hash cth #t #t #t
                           (topic-rectification-tombstoned? ts.rect-state ten sl ep ts.prev-topic-hash)
                           (topic-rectification-tombstoned? ts.rect-state ten sl ep cth)))
                (topic-sediment-record-transition!
                  ts.topic-transitions (%topic-key ten sl ep ts.prev-topic-hash) cth
                  (nd13-sediment-config-max-transitions sed-cfg)))
              (set! ts.prev-tenant-hash ten)
              (set! ts.prev-slot-id sl)
              (set! ts.prev-corpus-epoch ep)
              (set! ts.prev-topic-hash cth)
              (set! ts.prev-sig-hashes ts.active-sig-hashes)
              (set! ts.topic-commits (fx+ ts.topic-commits 1))
              (topic-lifecycle-prune-stale-entries! prog)
              ;; Zero-eviction post-turn Markov `MADV_WILLNEED` advisory for top-1 predicted next topic.
              (let ((adv (topic-lifecycle-run-markov-prefetch!
                           drv ts.topic-entries ts.topic-transitions ts.rect-state
                           sed-cfg ten sl ep cth key now-clk nl ne)))
                (when (fx> adv 0)
                  (set! ts.markov-prefetches (fx+ ts.markov-prefetches 1))
                  (set! ts.markov-advised-slices (fx+ ts.markov-advised-slices adv))))
              ;; Persist signed cross-session topic clusters + transitions if requested.
              (when (and (nd13-sediment-config-enable-topic-sediment-persist? sed-cfg)
                         (fx> (string-length topic-sediment-path) 0))
                (topic-lifecycle-save-sediment!
                  prog topic-sediment-path ten sl ep model-digest: model-digest))
              (let ((promos (topic-lifecycle-observe-scope-and-promote!
                              prog key av sediment-path: sediment-path model-digest: model-digest)))
                (values #t promos)))))))))

;; 4. Temporal-Decay Pruning, Cross-Session Sediment, Rectification & Cert Budget
(def (%model-digest-or-default (drv : pre-wired-expert-slab-driver) (model-digest : :integer)) => :integer
  (topic-lifecycle-model-digest-or-default drv model-digest))

(def (topic-lifecycle-prune-stale-entries! prog) => :fixnum
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st)) 0
      (using (ts st :- topic-lifecycle-state)
        (let* ((r ts.rel)
               (evc (topic-sediment-prune-table! ts.topic-entries ts.turn-clock
                      (lineage-expert-reloader-n-layers r) (lineage-expert-reloader-n-experts r)
                      (nd13-resolve-sediment-config ts.sediment-policy))))
          (set! ts.stale-evictions (fx+ ts.stale-evictions evc)) evc)))))

(def (topic-lifecycle-save-sediment!
       prog (path : :string) (tenant-hash : :integer) (slot-id : :fixnum) (corpus-epoch : :fixnum)
       model-digest: (model-digest : :integer := 0)) => :boolean
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st)) #f
      (using (ts st :- topic-lifecycle-state)
        (let* ((r ts.rel) (mdig (%model-digest-or-default (lineage-expert-reloader-drv r) model-digest)))
          (if (topic-sediment-save-table! ts.topic-entries ts.topic-transitions path mdig
                (lineage-expert-reloader-n-layers r) (lineage-expert-reloader-n-experts r)
                tenant-hash slot-id corpus-epoch ts.turn-clock
                (nd13-resolve-sediment-config ts.sediment-policy) rect-st-opt: ts.rect-state)
            (begin (set! ts.sediment-saves (fx+ ts.sediment-saves 1)) #t) #f))))))

(def (topic-lifecycle-hydrate-sediment!
       prog (path : :string) tenant-domain: (tenant-domain : :string := "worker-chat")
       slot-id: (slot-id : :fixnum := 1) corpus-epoch: (corpus-epoch : :fixnum := 1)
       model-digest: (model-digest : :integer := 0))
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st)) (values #f 0 0)
      (using (ts st :- topic-lifecycle-state)
        (let* ((r ts.rel) (ten-h (expert-fnv64-string tenant-domain))
               (mdig (%model-digest-or-default (lineage-expert-reloader-drv r) model-digest)))
          (let-values (((ok? nclk h-e h-t pr)
                        (topic-sediment-hydrate-table! ts.topic-entries ts.topic-transitions path mdig
                          (lineage-expert-reloader-n-layers r) (lineage-expert-reloader-n-experts r)
                          ten-h slot-id corpus-epoch ts.turn-clock
                          (nd13-resolve-sediment-config ts.sediment-policy) rect-st-opt: ts.rect-state)))
            (if (not ok?) (values #f 0 0)
              (begin
                (set! ts.turn-clock nclk)
                (set! ts.stale-evictions (fx+ ts.stale-evictions pr))
                (set! ts.sediment-hydrates (fx+ ts.sediment-hydrates 1))
                (set! ts.last-plan-digest 0)
                (values #t h-e h-t)))))))))

(def (topic-lifecycle-export-sediment-records prog model-digest: (model-digest : :integer := 0)) => :list
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st)) '()
      (using (ts st :- topic-lifecycle-state)
        (let* ((r ts.rel) (mdig (%model-digest-or-default (lineage-expert-reloader-drv r) model-digest)))
          (topic-sediment-export-table ts.topic-entries mdig
            (lineage-expert-reloader-n-layers r) (lineage-expert-reloader-n-experts r)
            ts.turn-clock (nd13-resolve-sediment-config ts.sediment-policy)))))))

(def (topic-lifecycle-import-sediment-records!
       prog (records : :list) tenant-domain: (tenant-domain : :string := "worker-chat")
       slot-id: (slot-id : :fixnum := 1) corpus-epoch: (corpus-epoch : :fixnum := 1)
       model-digest: (model-digest : :integer := 0))
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st)) (values 0 0)
      (using (ts st :- topic-lifecycle-state)
        (let* ((r ts.rel) (mdig (%model-digest-or-default (lineage-expert-reloader-drv r) model-digest)))
          (topic-sediment-import-records! ts.topic-entries ts.rect-state mdig
            (lineage-expert-reloader-n-layers r) (lineage-expert-reloader-n-experts r)
            (expert-fnv64-string tenant-domain) slot-id corpus-epoch
            ts.turn-clock (nd13-resolve-sediment-config ts.sediment-policy) records))))))

(def (topic-lifecycle-rectify-defeated!
       prog (defeated-hashes : :list) tenant-domain: (tenant-domain : :string := "worker-chat")
       slot-id: (slot-id : :fixnum := 1) corpus-epoch: (corpus-epoch : :fixnum := 1)
       challenger-auth: (challenger-auth : :fixnum := 10) target-auth: (target-auth : :fixnum := 5)
       witness-valid?: (witness-valid? : :boolean := #t)
       topic-sediment-path: (topic-sediment-path : :string := "") model-digest: (model-digest : :integer := 0))
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st)) (values 0 0 0)
      (using (ts st :- topic-lifecycle-state)
        (let ((ten-h (expert-fnv64-string tenant-domain)))
          (let-values (((adm pe pt)
                        (topic-sediment-rectify-table! ts.topic-entries ts.topic-transitions ts.rect-state
                          ten-h slot-id corpus-epoch ts.turn-clock defeated-hashes
                          challenger-auth target-auth witness-valid?)))
            (when (and (fx> adm 0) (= ts.prev-tenant-hash ten-h)
                       (fx= ts.prev-slot-id slot-id) (fx= ts.prev-corpus-epoch corpus-epoch)
                       (member ts.prev-topic-hash defeated-hashes))
              (set! ts.prev-topic-hash 0))
            (when (and (fx> adm 0) (fx> (string-length topic-sediment-path) 0))
              (topic-lifecycle-save-sediment! prog topic-sediment-path ten-h slot-id corpus-epoch model-digest: model-digest))
            (values adm pe pt)))))))

(def (topic-lifecycle-apply-certificate! prog cert caller-floor: (caller-floor BoundedKlCert.))
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st)) #f
      (using (ts st :- topic-lifecycle-state)
        (let-values (((bud eff-r flr)
                      (topic-lifecycle-apply-cert-budget!
                        (lineage-expert-reloader-drv ts.rel) ts.sediment-policy cert caller-floor)))
          (set! ts.active-cert-rank eff-r)
          (set! ts.caller-floor-rank flr)
          bud)))))

(def (topic-lifecycle-promote-from-reloader! prog (scope-key : :string)) => :fixnum
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel)) 0
      (topic-lifecycle-observe-scope-and-promote!
        prog scope-key (lineage-expert-reloader-turn-accum-vec (:- rel lineage-expert-reloader))))))

(def (topic-lifecycle-record-cut-footprint! prog (tenant-domain : :string) (corpus-epoch : :fixnum) (active-branch : :fixnum) (mount-order-ids : :list)) => :boolean
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st)) #f
      (using (ts st :- topic-lifecycle-state)
        (let* ((r ts.rel) (dg (%plan-ids-digest corpus-epoch active-branch mount-order-ids)))
          (set! ts.turn-clock (fx+ ts.turn-clock 1))
          (topic-sediment-record-cut-footprint!
            ts.topic-entries ts.rect-state (expert-fnv64-string tenant-domain) 1 corpus-epoch dg
            ts.turn-clock (lineage-expert-reloader-turn-accum-vec r)
            (lineage-expert-reloader-n-layers r) (lineage-expert-reloader-n-experts r)
            (nd13-resolve-sediment-config ts.sediment-policy)))))))

(def (topic-lifecycle-stats prog) => :list
  (let ((st (topic-lifecycle-for-prog prog)))
    (if (not (topic-lifecycle-state? st))
      '()
      (using (ts st :- topic-lifecycle-state)
        `((nd12-pre-mount-fires          . ,ts.pre-mount-fires)
          (nd12-pre-mount-reclaims       . ,ts.pre-mount-reclaims)
          (nd12-pre-mount-free-fills     . ,ts.pre-mount-free-fills)
          (nd12-topic-entries            . ,(hash-length ts.topic-entries))
          (nd12-topic-shift-removes      . ,ts.topic-shift-removes)
          (nd12-topic-shift-reclaimed    . ,ts.topic-shift-reclaimed-slots)
          (nd12-topic-recall-expands     . ,ts.topic-recall-expands)
          (nd12-topic-recall-free-fills  . ,ts.topic-recall-free-fills)
          (nd12-topic-commits            . ,ts.topic-commits)
          (nd12-stable-core-promotions   . ,ts.stable-core-promotions)
          (nd13-turn-clock               . ,ts.turn-clock)
          (nd13-sediment-hydrates        . ,ts.sediment-hydrates)
          (nd13-sediment-saves           . ,ts.sediment-saves)
          (nd13-stale-evictions          . ,ts.stale-evictions)
          (nd13-markov-prefetches        . ,ts.markov-prefetches)
          (nd13-markov-advised-slices    . ,ts.markov-advised-slices)
          (nd13-active-cert-rank         . ,ts.active-cert-rank)
          (nd13-caller-floor-rank        . ,ts.caller-floor-rank)
          (rectification-epoch           . ,(topic-rectification-state-rect-epoch ts.rect-state))
          (rectified-tombstones          . ,(hash-length (topic-rectification-state-tombstones ts.rect-state)))
          (rectified-count               . ,(topic-rectification-state-rectified-count ts.rect-state))
          (zombie-rejects                . ,(topic-rectification-state-zombie-rejects ts.rect-state))
          (mrr-imports                   . ,(topic-rectification-state-mrr-imports ts.rect-state))
          (global-min-admissible-turn    . ,(topic-rectification-state-global-min-admissible-turn ts.rect-state)))))))
