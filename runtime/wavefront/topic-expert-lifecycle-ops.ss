;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Topic-Expert Lifecycle Helpers: Cluster Similarity, Strata
;;; Aggregation, Base-Core Sediment Snapshot, Markov Advisory Prefetch, &
;;; Certificate Residency Budget (`runtime/wavefront/topic-expert-lifecycle-ops.ss`).
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw mutexes.

(import :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload
        :tao3k/kontinuum/std/lease/pre-mount-hydration-and-topic-lifecycle
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget
        :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert. ArgmaxInvariantCert. BoundedKlCert.
                 coerce-information-certificate cert-strictness-rank)
        "pre-wired-transient-staging.ss"
        "pre-wired-expert-slab-driver.ss"
        "expert-overlay-loader.ss"
        "topic-sediment-store.ss"
        "lineage-expert-hot-reloader.ss")

(export
  topic-lifecycle-zero-layer-vecs!
  topic-lifecycle-cluster-sim-q16
  topic-lifecycle-aggregate-strata-candidates
  topic-lifecycle-plan-ids-digest
  topic-lifecycle-model-digest-or-default
  topic-lifecycle-find-best-cluster-match
  topic-lifecycle-save-base-core-sediment!
  topic-lifecycle-run-markov-prefetch!
  topic-lifecycle-apply-cert-budget!)

(declare (block) (standard-bindings) (extended-bindings))

(def (topic-lifecycle-zero-layer-vecs! (v : :vector) (nl : :fixnum) (ne : :fixnum)) => :void
  (do ((li 0 (fx+ li 1))) ((fx>= li nl))
    (let ((sv (:- (vector-ref v li) :s32vector)))
      (do ((ei 0 (fx+ ei 1))) ((fx>= ei ne))
        (s32vector-set! sv ei 0))))
  (void))

;; Scale-invariant IDF-filtered multi-turn cluster similarity (zero hardcoded stopwords).
(def (topic-lifecycle-cluster-sim-q16 (cluster-sig : :list) (query-sig : :list) df-ht (n-clusters : :fixnum)) => :fixnum
  (if (or (null? cluster-sig) (null? query-sig))
    0
    (let ((ht (make-hash-table)) (seen-q (make-hash-table))
          (na 0) (nq 0) (inter 0) (idf? (and df-ht (fx>= n-clusters 2))))
      (for-each
        (lambda (h)
          (when (and (not (and idf? (fx>= (hash-ref df-ht h 0) 2)))
                     (not (hash-ref ht h #f)))
            (hash-put! ht h #t)
            (set! na (fx+ na 1))))
        cluster-sig)
      (for-each
        (lambda (h)
          (when (and (not (and idf? (fx>= (hash-ref df-ht h 0) 2)))
                     (not (hash-ref seen-q h #f)))
            (hash-put! seen-q h #t)
            (set! nq (fx+ nq 1))
            (when (hash-ref ht h #f) (set! inter (fx+ inter 1)))))
        query-sig)
      (let ((u (fx- (fx+ na nq) inter)))
        (fxmax (if (fx> u 0) (nd12-topic-jaccard-q16 inter u) 0)
               (if (and (fx>= inter 5) (fx> nq 0)) (nd12-topic-jaccard-q16 inter nq) 0))))))

;; Aggregate weighted strata into per-layer candidate lists `vector(L)` of `(eid . score)`.
(def (topic-lifecycle-aggregate-strata-candidates (strata : :list) (nl : :fixnum) (ne : :fixnum)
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

(def (topic-lifecycle-plan-ids-digest (epoch : :fixnum) (branch : :fixnum) (ids : :list)) => :integer
  (if (null? ids)
    0
    (let lp ((xs ids) (acc (string-append (number->string epoch) ":" (number->string branch))))
      (if (null? xs)
        (expert-fnv64-string acc)
        (let ((s (if (string? (car xs)) (:- (car xs) :string) "")))
          (lp (cdr xs) (string-append acc "|" s)))))))

(def (topic-lifecycle-model-digest-or-default (drv : pre-wired-expert-slab-driver)
                                              (model-digest : :integer)) => :integer
  (if (= model-digest 0)
    (expert-model-identity-digest (pre-wired-expert-slab-driver-gguf-path drv))
    model-digest))

;; Tenant/slot/epoch-fenced non-expired exact or IDF-filtered cluster lookup.
(def (topic-lifecycle-find-best-cluster-match
       topic-entries (rect-state : topic-rectification-state)
       (ten-h : :integer) (slot-id : :fixnum) (corpus-epoch : :fixnum)
       (curr-th : :integer) (sig : :list) (turn-clock : :fixnum)
       (nl : :fixnum) (ne : :fixnum) sed-cfg (nb-th : :fixnum))
  (let* ((ma (nd13-sediment-config-max-age-turns sed-cfg))
         (hl (nd13-sediment-config-decay-half-life-turns sed-cfg))
         (mds (nd13-sediment-config-min-decayed-score sed-cfg))
         (entry-fresh?
           (lambda (e)
             (let* ((ls   (topic-footprint-entry-last-seen-turn e))
                    (age  (if (fx>= turn-clock ls) (fx- turn-clock ls) (fx+ ma 1)))
                    (peak (topic-sediment-entry-decayed-peak e age hl ma nl ne)))
               (not (nd13-topic-entry-expired? turn-clock ls ma peak mds)))))
         (exact-r (hash-ref topic-entries (topic-sediment-key ten-h slot-id corpus-epoch curr-th) #f))
         (exact-e (and (topic-footprint-entry? exact-r)
                       (not (topic-rectification-tombstoned? rect-state ten-h slot-id corpus-epoch curr-th))
                       (entry-fresh? (:- exact-r topic-footprint-entry))
                       exact-r)))
    (if (topic-footprint-entry? exact-e)
      (cons (:- exact-e topic-footprint-entry) +nd12-q16-one+)
      (let ((df-ht (make-hash-table)) (n-cl 0) (best-e #f) (best-j 0))
        (hash-for-each
          (lambda (_k ent)
            (let* ((e (:- ent topic-footprint-entry)) (th (topic-footprint-entry-topic-hash e)))
              (when (and (= (topic-footprint-entry-tenant-hash e) ten-h)
                         (fx= (topic-footprint-entry-slot-id e) slot-id)
                         (fx= (topic-footprint-entry-corpus-epoch e) corpus-epoch)
                         (not (topic-rectification-tombstoned? rect-state ten-h slot-id corpus-epoch th))
                         (entry-fresh? e))
                (set! n-cl (fx+ n-cl 1))
                (let ((loc (make-hash-table)))
                  (for-each
                    (lambda (h)
                      (unless (hash-ref loc h #f)
                        (hash-put! loc h #t)
                        (hash-put! df-ht h (fx+ (hash-ref df-ht h 0) 1))))
                    (topic-footprint-entry-sig-hashes e))))))
          topic-entries)
        (hash-for-each
          (lambda (_k ent)
            (let* ((e   (:- ent topic-footprint-entry))
                   (th  (topic-footprint-entry-topic-hash e))
                   (tb? (topic-rectification-tombstoned? rect-state ten-h slot-id corpus-epoch th)))
              (when (and (not tb?) (entry-fresh? e))
                (let ((sim (topic-lifecycle-cluster-sim-q16 (topic-footprint-entry-sig-hashes e) sig df-ht n-cl)))
                  (when (and (cluster-continuity-admissible?
                               (topic-footprint-entry-tenant-hash e) ten-h
                               (topic-footprint-entry-slot-id e) slot-id
                               (topic-footprint-entry-corpus-epoch e) corpus-epoch
                               tb? sim nb-th)
                             (fx> sim best-j))
                    (set! best-j sim) (set! best-e e))))))
          topic-entries)
        (if best-e (cons best-e best-j) #f)))))

;; Snapshot promoted Base-Core slots `[0 .. bcap)` and persist sediment file.
(def (topic-lifecycle-save-base-core-sediment!
       (r : lineage-expert-reloader) (drv : pre-wired-expert-slab-driver)
       (pool : pre-wired-pool-state) (nl : :fixnum) (ne : :fixnum) (bcap : :fixnum)
       (sediment-path : :string) (model-digest : :integer)) => :void
  (when (fx> (string-length sediment-path) 0)
    (let ((mdig   (topic-lifecycle-model-digest-or-default drv model-digest))
          (base-l (let lp ((li 0) (acc '()))
                    (if (fx>= li nl)
                      (reverse acc)
                      (let* ((slots (:- (vector-ref (pre-wired-pool-state-layers-vec pool) li) :vector))
                             (lim   (fxmin bcap (vector-length slots)))
                             (lacc  '()))
                        (do ((s 0 (fx+ s 1))) ((fx>= s lim))
                          (let* ((sl (:- (vector-ref slots s) pre-wired-pool-slot))
                                 (e  (pre-wired-pool-slot-expert-id sl)))
                            (when (fx>= e 0)
                              (set! lacc (cons (cons e (fxmax 4 (pre-wired-pool-slot-freq sl))) lacc)))))
                        (lp (fx+ li 1) (cons (reverse lacc) acc)))))))
      (when (expert-sediment-save! sediment-path mdig nl ne #t 0 0 0 (list base-l))
        (set! (lineage-expert-reloader-sediment-saves r)
          (fx+ (lineage-expert-reloader-sediment-saves r) 1)))))
  (void))

;; Zero-eviction post-turn Markov `MADV_WILLNEED` advisory for top-1 predicted next topic.
;; Returns advised slice count (`0` when inadmissible or expired).
(def (topic-lifecycle-run-markov-prefetch!
       (drv : pre-wired-expert-slab-driver) topic-entries topic-transitions
       (rect-state : topic-rectification-state) sed-cfg
       (ten : :integer) (sl : :fixnum) (ep : :fixnum) (cth : :integer)
       (key : :string) (now-clk : :fixnum) (nl : :fixnum) (ne : :fixnum)) => :fixnum
  (if (not (nd13-sediment-config-enable-markov-prefetch? sed-cfg))
    0
    (let-values (((pred-th cnt) (topic-sediment-predict-next topic-transitions key)))
      (if (not (and (not (= pred-th 0)) (fx> cnt 0)
                    (markov-transition-admissible?
                      cth pred-th #t #t #t
                      (topic-rectification-tombstoned? rect-state ten sl ep cth)
                      (topic-rectification-tombstoned? rect-state ten sl ep pred-th))))
        0
        (let ((p-ent (hash-ref topic-entries (topic-sediment-key ten sl ep pred-th) #f)))
          (if (not (topic-footprint-entry? p-ent))
            0
            (let* ((pe   (:- p-ent topic-footprint-entry))
                   (ls   (topic-footprint-entry-last-seen-turn pe))
                   (ma   (nd13-sediment-config-max-age-turns sed-cfg))
                   (hl   (nd13-sediment-config-decay-half-life-turns sed-cfg))
                   (mds  (nd13-sediment-config-min-decayed-score sed-cfg))
                   (age  (if (fx>= now-clk ls) (fx- now-clk ls) (fx+ ma 1)))
                   (pk   (topic-sediment-entry-decayed-peak pe age hl ma nl ne))
                   (exp? (nd13-topic-entry-expired? now-clk ls ma pk mds))
                   (mmp  (nd13-sediment-config-markov-max-prefetch-per-layer sed-cfg)))
              (if (nd13-markov-prefetch-admissible?
                    cth pred-th cnt (nd13-sediment-config-markov-min-trans-count sed-cfg)
                    (fx* 2 (fx* nl mmp)) mmp nl #t #t #t exp?)
                (topic-sediment-advise-cold-candidates!
                  drv nl ne (topic-footprint-entry-layer-scores pe) mmp)
                0))))))))

;; Resolve & apply certificate residency budget to driver + transient staging.
;; Returns `(values bud eff-rank caller-floor-rank)`.
(def (topic-lifecycle-apply-cert-budget!
       (drv : pre-wired-expert-slab-driver) sediment-policy cert caller-floor)
  (let* ((stg   (pre-wired-expert-slab-driver-staging drv))
         (flr   (cert-strictness-rank (coerce-information-certificate caller-floor)))
         (gov   (cert-strictness-rank (coerce-information-certificate cert)))
         (bud   (nd13-resolve-cert-residency-budget sediment-policy flr gov))
         (eff-r (nd13-cert-residency-budget-eff-rank bud))
         (eff-c (cond ((fx>= eff-r 2) ZeroUlpExactCert.)
                      ((fx= eff-r 1) ArgmaxInvariantCert.)
                      (else BoundedKlCert.))))
    (pre-wired-expert-slab-driver-set-certificate! drv eff-c)
    (when (pre-wired-transient-staging? stg)
      (let ((s (:- stg pre-wired-transient-staging)))
        (set! (pre-wired-transient-staging-promote-hyst s) (nd13-cert-residency-budget-promote-hyst bud))
        (set! (pre-wired-transient-staging-prefetch-k s) (nd13-cert-residency-budget-prefetch-k bud))))
    (values bud eff-r flr)))
