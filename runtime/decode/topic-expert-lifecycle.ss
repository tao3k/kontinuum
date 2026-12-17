;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-12a..12c`: Pre-Mount Zero-Eviction Cold
;;; Hydration & Departed-Cut Reclamation, Free-Topic Live Chat Worker Automatic
;;; Expand/Remove (`:gerbil-ascent`), and Online Cross-Topic Base-Core Promotion
;;; (`runtime/decode/topic-expert-lifecycle.ss`).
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
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-lazy-loader.ss"
        "lineage-expert-hot-reloader.ss")

(export
  (struct-out topic-footprint-entry)
  (struct-out topic-lifecycle-state)
  topic-lifecycle-for-prog
  topic-lifecycle-pre-mount-hydrate!
  topic-lifecycle-begin-turn!
  topic-lifecycle-commit-turn!
  topic-lifecycle-observe-scope-and-promote!
  topic-lifecycle-promote-from-reloader!
  topic-lifecycle-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +topic-lifecycle-by-drv+ (make-concurrent-table 16 eq? eq?-hash))

(defstruct topic-footprint-entry
  ((tenant-hash    : :integer)
   (slot-id        : :fixnum)
   (corpus-epoch   : :fixnum)
   (topic-hash     : :integer)
   (sig-hashes     : :list)
   (turns-recorded : :fixnum)
   (layer-scores   : :vector)) ;; vector(L) of s32vector(E)
  transparent: #t
  final: #t)

(defstruct topic-lifecycle-state
  ((rel                         : lineage-expert-reloader)
   (policy                      : :t)
   ;; `ND-12a` pre-mount state & telemetry
   (last-plan-digest            : :integer)
   (pre-mount-fires             : :fixnum)
   (pre-mount-reclaims          : :fixnum)
   (pre-mount-free-fills        : :fixnum)
   ;; `ND-12b` free-topic worker state & telemetry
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
   ;; `ND-12c` cross-topic/cross-lineage Base-Core promotion state & telemetry
   (scope-seen-ht               : :t)         ;; ht: scope-key -> vector(L) of ht(eid -> #t)
   (distinct-scope-counts       : :vector)    ;; vector(L) of s32vector(E)
   (stability-scores            : :vector)    ;; vector(L) of s32vector(E)
   (stable-core-promotions      : :fixnum))
  transparent: #t
  final: #t)

(def (%make-layer-vecs (nl : :fixnum) (ne : :fixnum)) => :vector
  (let ((v (make-vector nl #f)))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) v)
      (vector-set! v li (make-s32vector ne 0)))))

(def (%zero-layer-vecs! (v : :vector) (nl : :fixnum) (ne : :fixnum)) => :void
  (do ((li 0 (fx+ li 1))) ((fx>= li nl))
    (let ((sv (:- (vector-ref v li) :s32vector)))
      (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne))
        (s32vector-set! sv ei 0))))
  (void))

(def (%topic-key (ten-h : :integer) (slot-id : :fixnum) (epoch : :fixnum) (th : :integer)) => :string
  (string-append (number->string ten-h) "|" (number->string slot-id) "|"
                 (number->string epoch) "|" (number->string th)))

(def (topic-lifecycle-for-prog prog)
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      #f
      (let* ((r   (:- rel lineage-expert-reloader))
             (drv (lineage-expert-reloader-drv r))
             (cur (concurrent-table-ref +topic-lifecycle-by-drv+ drv #f)))
        (if (topic-lifecycle-state? cur)
          cur
          (let* ((nl (lineage-expert-reloader-n-layers r))
                 (ne (lineage-expert-reloader-n-experts r))
                 (st (make-topic-lifecycle-state
                       r TopicLifecyclePolicy.
                       0 0 0 0
                       (make-hash-table) 0 0 1 0 '() 0 '() 0 0 1 #f
                       0 0 0 0 0
                       (make-hash-table)
                       (%make-layer-vecs nl ne)
                       (%make-layer-vecs nl ne)
                       0)))
            (concurrent-table-set! +topic-lifecycle-by-drv+ drv st)
            st))))))

;; ============================================================================
;; 1. `ND-12a`: Pre-Mount Zero-Eviction Cold Hydration & Departed-Cut Reclaim
;; ============================================================================

;; Aggregate weighted strata into per-layer candidate lists `vector(L)` of `(eid . score)`.
(def (%aggregate-strata-candidates (strata : :list) (nl : :fixnum) (ne : :fixnum)
                                   (min-sc : :fixnum) (max-k : :fixnum)) => :vector
  (let ((out (make-vector nl '()))
        (scv (make-s32vector ne 0)))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) out)
      (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne)) (s32vector-set! scv ei 0))
      (for-each
        (lambda (pr)
          (let* ((ent (:- (car pr) lineage-footprint-entry))
                 (wq  (:- (cdr pr) :fixnum))
                 (lv  (:- (vector-ref (lineage-footprint-entry-layer-scores ent) li) :s32vector)))
            (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne))
              (let ((raw (s32vector-ref lv ei)))
                (when (fx> raw 0)
                  (let ((add (fxmax 1 (fxquotient (fx* raw wq) +nd10-q16-one+))))
                    (s32vector-set! scv ei (fxmin 65535 (fx+ (s32vector-ref scv ei) add)))))))))
        strata)
      (vector-set! out li (expert-extract-top-candidates scv ne min-sc max-k)))))

(def (%plan-ids-digest (epoch : :fixnum) (branch : :fixnum) (ids : :list)) => :integer
  (if (null? ids) 0
    (let lp ((xs ids) (acc (string-append (number->string epoch) ":" (number->string branch))))
      (if (null? xs)
        (expert-fnv64-string acc)
        (let ((s (if (string? (car xs)) (:- (car xs) :string) "")))
          (lp (cdr xs) (string-append acc "|" s)))))))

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
                   (max-fil (fxmin dyn-cap (nd12-lifecycle-config-pre-mount-max-fill-per-layer cfg)))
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
                (if (or (null? strata) (fx<= max-fil 0))
                  (values 0 0)
                  (let* ((cands   (%aggregate-strata-candidates strata nl ne 1 max-fil))
                         (live-v  (pre-wired-transient-staging-layer-live-hot stg))
                         (min-fr  (let lp ((li 0) (mf cap))
                                    (if (fx>= li nl) mf
                                      (lp (fx+ li 1) (fxmin mf (fxmax 0 (fx- cap (s32vector-ref live-v li))))))))
                         ;; Step A: Reclaim departed/defeated dynamic slots via `:gerbil-ascent` ONLY when
                         ;; `external-defeats` is non-empty (defeated lineage purge), NEVER creating empty-slot
                         ;; holes across healthy warm sibling cuts (which use 1-for-1 adaptive swaps).
                         (rec-n   (if (and (pair? external-defeats)
                                           (not (= prev-dg 0))
                                           (not (= prev-dg inc-dg))
                                           (fx> max-rec 0)
                                           (fx< min-fr (fxmin 4 max-fil)))
                                    (let-values (((rem def)
                                                  (expert-unbind-all-layers-ascent!
                                                    drv nl bcap fanc
                                                    (lineage-expert-reloader-active-overlays r)
                                                    #f max-rec protect-eids-vec: cands)))
                                      (set! (lineage-expert-reloader-ascent-arbiter-runs r)
                                        (fx+ (lineage-expert-reloader-ascent-arbiter-runs r) 1))
                                      (set! (lineage-expert-reloader-hot-reload-explicit-removes r)
                                        (fx+ (lineage-expert-reloader-hot-reload-explicit-removes r) rem))
                                      (set! (lineage-expert-reloader-hot-reload-deferred-inflight r)
                                        (fx+ (lineage-expert-reloader-hot-reload-deferred-inflight r) def))
                                      rem)
                                    0))
                         ;; Step B: Zero-eviction free-fill + targeted `MADV_WILLNEED` BEFORE prefill Layer 0!
                         (adm?    (nd12-pre-mount-hydrate-admissible?
                                    #t same? #t #t #t #f stale-in-cut bcap cap
                                    (s32vector-ref live-v 0) (fxmin 1 (fxmax 0 (fx- cap (s32vector-ref live-v 0))))))
                         (fill-n  (if adm?
                                    (expert-fill-free-dynamic-layers! drv nl ne bcap cands max-fil)
                                    0)))
                    (set! ts.pre-mount-fires (fx+ ts.pre-mount-fires 1))
                    (set! ts.pre-mount-reclaims (fx+ ts.pre-mount-reclaims rec-n))
                    (set! ts.pre-mount-free-fills (fx+ ts.pre-mount-free-fills fill-n))
                    (set! (lineage-expert-reloader-hot-reload-free-fills r)
                      (fx+ (lineage-expert-reloader-hot-reload-free-fills r) fill-n))
                    (values rec-n fill-n)))))))))))

;; ============================================================================
;; 2. `ND-12b`: Free-Topic Live Chat Worker Automatic Expand & `:gerbil-ascent` Remove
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
            (let* ((jac-prev (nd12-signature-jaccard-q16 ts.prev-sig-hashes sig))
                   (shift?   (nd12-topic-shift-remove-admissible?
                               ts.prev-topic-hash curr-th saved-lcp-toks jac-prev
                               (nd12-lifecycle-config-topic-shift-jaccard-q16 cfg)
                               (= ts.prev-tenant-hash ten-h)
                               (fx= ts.prev-slot-id slot-id)))
                   (dyn-cap  (fxmax 0 (fx- cap bcap)))
                   (max-rec  (fxmin dyn-cap (nd12-lifecycle-config-pre-mount-max-reclaim-per-layer cfg)))
                   (max-fil  (fxmin dyn-cap (nd12-lifecycle-config-pre-mount-max-fill-per-layer cfg)))
                   ;; Search tenant/slot/epoch-fenced topic footprint registry for exact or neighbor match FIRST
                   ;; so topic-shift `:gerbil-ascent` reclaim scales to recall demand (`max-rec` on recall,
                   ;; `min(4, max-rec)` on unseen cold topic shift to avoid empty-slot holes!).
                   (exact-e  (hash-ref ts.topic-entries (%topic-key ten-h slot-id corpus-epoch curr-th) #f))
                   (match-pr (if (topic-footprint-entry? exact-e)
                               (cons (:- exact-e topic-footprint-entry) +nd12-q16-one+)
                               (let ((best-e #f) (best-j 0))
                                 (hash-for-each
                                   (lambda (_k ent)
                                     (let ((e (:- ent topic-footprint-entry)))
                                       (when (and (= (topic-footprint-entry-tenant-hash e) ten-h)
                                                  (fx= (topic-footprint-entry-slot-id e) slot-id)
                                                  (fx= (topic-footprint-entry-corpus-epoch e) corpus-epoch))
                                         (let ((j (nd12-signature-jaccard-q16 (topic-footprint-entry-sig-hashes e) sig)))
                                           (when (fx> j best-j)
                                             (set! best-j j)
                                             (set! best-e e))))))
                                   ts.topic-entries)
                                 (if (and best-e (fx>= best-j (nd12-lifecycle-config-topic-neighbor-jaccard-q16 cfg)))
                                   (cons best-e best-j)
                                   #f))))
                   (eff-rec  (if (pair? match-pr) max-rec (fxmin 4 max-rec)))
                   (rec-n    (if (and shift? (fx> eff-rec 0))
                               (let-values (((rem _def)
                                             (lineage-expert-reloader-remove-overlay!
                                               prog
                                               (string-append "TOPIC:" (number->string ts.prev-topic-hash))
                                               max-removes-per-layer: eff-rec)))
                                 (set! ts.topic-shift-removes (fx+ ts.topic-shift-removes 1))
                                 (set! ts.topic-shift-reclaimed-slots (fx+ ts.topic-shift-reclaimed-slots rem))
                                 rem)
                               0))
                   (live0    (s32vector-ref (pre-wired-transient-staging-layer-live-hot stg) 0))
                   (recalled? #f)
                   (fill-n    0))
              (when (and (pair? match-pr) (fx> max-fil 0))
                (let* ((me   (:- (car match-pr) topic-footprint-entry))
                       (mj   (:- (cdr match-pr) :fixnum))
                       (ex?  (= (topic-footprint-entry-topic-hash me) curr-th)))
                  (when (nd12-topic-recall-expand-admissible?
                          (topic-footprint-entry-tenant-hash me) ten-h
                          (topic-footprint-entry-slot-id me) slot-id
                          (topic-footprint-entry-corpus-epoch me) corpus-epoch
                          mj (nd12-lifecycle-config-topic-neighbor-jaccard-q16 cfg)
                          ex? bcap cap live0)
                    (let ((cvec (make-vector nl '())))
                      (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                        (vector-set! cvec li
                          (expert-extract-top-candidates
                            (:- (vector-ref (topic-footprint-entry-layer-scores me) li) :s32vector)
                            ne 1 max-fil)))
                      (let-values (((_og ff)
                                    (lineage-expert-reloader-add-overlay!
                                      prog (string-append "TOPIC:" (number->string curr-th))
                                      TopicLifecyclePolicy.
                                      layer-eids-vec: cvec
                                      max-free-per-layer: max-fil)))
                        (set! recalled? #t)
                        (set! fill-n ff)
                        (set! ts.topic-recall-expands (fx+ ts.topic-recall-expands 1))
                        (set! ts.topic-recall-free-fills (fx+ ts.topic-recall-free-fills ff)))))))
              ;; Arm online turn accumulator so prefill+decode waves record footprints for this topic!
              (%zero-layer-vecs! (lineage-expert-reloader-turn-accum-vec r) nl ne)
              (set! (lineage-expert-reloader-turn-active? r) #t)
              (set! (lineage-expert-reloader-turn-waves-observed r) 0)
              (set! ts.active-topic-hash curr-th)
              (set! ts.active-sig-hashes sig)
              (set! ts.active-tenant-hash ten-h)
              (set! ts.active-slot-id slot-id)
              (set! ts.active-corpus-epoch corpus-epoch)
              (set! ts.active-turn-armed? #t)
              (values shift? rec-n recalled? fill-n))))))))

;; ============================================================================
;; 3. `ND-12c`: Online Cross-Topic / Cross-Lineage Base-Core Promotion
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
                (when (fx> (string-length sediment-path) 0)
                  (let ((mdig (if (= model-digest 0)
                                (expert-fnv64-string (pre-wired-expert-slab-driver-gguf-path drv))
                                model-digest))
                        (base-l (let lp ((li 0) (acc '()))
                                  (if (fx>= li nl) (reverse acc)
                                    (let ((slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                                          (lacc  '()))
                                      (do ((s 0 (fx+ s 1))) ((fx>= s bcap))
                                        (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                                               (e  (pre-wired-pool-slot-expert-id sl)))
                                          (when (fx>= e 0)
                                            (set! lacc (cons (cons e (fxmax 4 (pre-wired-pool-slot-freq sl))) lacc)))))
                                      (lp (fx+ li 1) (cons (reverse lacc) acc)))))))
                    (when (expert-sediment-save! sediment-path mdig nl ne #t 0 0 0 (list base-l))
                      (set! (lineage-expert-reloader-sediment-saves r)
                        (fx+ (lineage-expert-reloader-sediment-saves r) 1))))))
              promos)))))))

;; Commit observed free-topic turn footprints & run online cross-topic Base-Core promotion.
;; Returns `(values committed? promoted-slots)`.
(def (topic-lifecycle-commit-turn!
       prog
       (turn-ok? : :boolean)
       sediment-path: (sediment-path : :string := "")
       model-digest:  (model-digest : :integer := 0))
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
            (let* ((nl  (lineage-expert-reloader-n-layers r))
                   (ne  (lineage-expert-reloader-n-experts r))
                   (key (%topic-key ts.active-tenant-hash ts.active-slot-id ts.active-corpus-epoch ts.active-topic-hash))
                   (ent (or (hash-ref ts.topic-entries key #f)
                            (let ((ne-ent (make-topic-footprint-entry
                                            ts.active-tenant-hash ts.active-slot-id ts.active-corpus-epoch
                                            ts.active-topic-hash ts.active-sig-hashes 0 (%make-layer-vecs nl ne))))
                              (hash-put! ts.topic-entries key ne-ent)
                              ne-ent)))
                   (e   (:- ent topic-footprint-entry))
                   (av  (lineage-expert-reloader-turn-accum-vec r))
                   (dv  (topic-footprint-entry-layer-scores e)))
              (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                (let ((src (:- (vector-ref av li) :s32vector))
                      (dst (:- (vector-ref dv li) :s32vector)))
                  (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne))
                    (let ((nv (s32vector-ref src ei)) (ov (s32vector-ref dst ei)))
                      (when (or (fx> nv 0) (fx> ov 0))
                        (s32vector-set! dst ei (fxmin 65535 (fx+ (fxquotient (fx* ov 3) 4) nv))))))))
              (set! (topic-footprint-entry-turns-recorded e) (fx+ (topic-footprint-entry-turns-recorded e) 1))
              (set! ts.prev-tenant-hash ts.active-tenant-hash)
              (set! ts.prev-slot-id ts.active-slot-id)
              (set! ts.prev-corpus-epoch ts.active-corpus-epoch)
              (set! ts.prev-topic-hash ts.active-topic-hash)
              (set! ts.prev-sig-hashes ts.active-sig-hashes)
              (set! ts.topic-commits (fx+ ts.topic-commits 1))
              (let ((promos (topic-lifecycle-observe-scope-and-promote!
                              prog key av sediment-path: sediment-path model-digest: model-digest)))
                (values #t promos)))))))))

(def (topic-lifecycle-promote-from-reloader! prog (scope-key : :string)) => :fixnum
  (let ((rel (lineage-expert-reloader-for-prog prog)))
    (if (not (lineage-expert-reloader? rel))
      0
      (topic-lifecycle-observe-scope-and-promote!
        prog scope-key (lineage-expert-reloader-turn-accum-vec (:- rel lineage-expert-reloader))))))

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
          (nd12-stable-core-promotions   . ,ts.stable-core-promotions))))))
