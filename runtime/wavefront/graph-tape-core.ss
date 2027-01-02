;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core State, POO Cache Lifecycle, Hook Registries, Low-Level 256B POD Record
;;; Emitters, & OOPP KV Patchers for `graph-dispatch-encoder.ss`
;;; (`runtime/wavefront/graph-tape-core.ss`).
;;;
;;; ZERO Metal/CUDA/C-FFI imports: re-exported transparently by `graph-dispatch-encoder.ss`.

(import :std/sync/concurrent
        (only-in :clan/poo/object .o .@ .+ .call object-revision)
        (only-in :clan/poo/object/state make-object-state object-state-revision depend-on-state! invalidate-state!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/lease/dispatch-residency-governor
                 DefaultDispatchPolicy. derive-adaptive-dispatch-policy default-dispatch-residency-governor)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 amx-verify-gqa-pos-tier)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node dag-mutable-device-handle?)
        "graph-dispatch-spec.ss"
        "unified-wave-compiler.ss")

(export
  +gpu-disp-bytes+ +gpu-disp-tg+ +gpu-disp-threads+ +gpu-disp-indirect+ +gpu-disp-blit-copy+ +gpu-disp-blit-zero+
  +gpu-buf-scratch+ +gpu-buf-weight+ +gpu-buf-none+ +gpu-op-meta-u32s+
  DispatchPolicy. *ffn-sparse-bps* *moe-dn-mass-bps*
  (struct-out graph-tape-encoder)
  +graph-tape-range-hooks+ +graph-tape-oopp-moe-hooks+ +graph-tape-rewriter-subtags+
  new-graph-tape-encoder %sync-poo-caches!
  graph-tape-set-policy! graph-tape-adapt-residency!
  graph-tape-invalidate-library! graph-tape-invalidate-tapes! graph-tape-invalidate-b1-tapes! graph-tape-cache-stats
  graph-tape-set-shortlist! graph-tape-set-shortlist-q6kgpu! graph-tape-clear-shortlist!
  graph-tape-shortlist-q4gpu-buf-id graph-tape-shortlist-q4gpu-len
  graph-tape-shortlist-q6kgpu-buf-id graph-tape-shortlist-q6kgpu-len
  graph-tape-set-op-rewriter! graph-tape-clear-op-rewriter!
  current-graph-tape-pos0
  graph-tape-set-rewriter-subtag! graph-tape-clear-rewriter-subtag! graph-tape-rewriter-subtags
  graph-tape-set-post-op-hook! graph-tape-clear-post-op-hook!
  graph-tape-set-pre-submit-hook! graph-tape-clear-pre-submit-hook! graph-tape-run-pre-submit!
  graph-tape-set-range-submit-hook! graph-tape-clear-range-submit-hook! graph-tape-has-range-submit-hook?
  graph-tape-set-oopp-moe-hook! graph-tape-clear-oopp-moe-hook! graph-tape-oopp-moe-hook
  graph-tape-set-moe-rho-buf! graph-tape-clear-moe-rho-buf!
  graph-tape-set-moe-verify-count! graph-tape-clear-moe-verify-count!
  graph-tape-set-oopp-kv-hooks! graph-tape-reset-wave-cursor!
  %put-u32! %ensure-tape-slot! %h-scratch %h-weight %rt-bufs %rt-slot %rt-vec-slot %ple-remap-handle
  %emit-rec! %emit-tg! %emit-th! %emit-indir! %emit-blit!
  %emit-btg! %emit-gxb-tg! %emit-blit-batch! %emit-snap-rec!
  save-recur-compute-copy-admissible?
  %get-op %pso %ceil-div %has-w?
  %enc-oopp-compacted? graph-tape-oopp-compacted?
  %enc-patch-oopp-kv-pos! graph-tape-patch-oopp-kv-pos!
  graph-tape-append-raw-tape!
  graph-tape-dag-reset! graph-tape-dag-set-node!
  graph-tape-dag-freeze! graph-tape-dag-lookup graph-tape-dag-put-meta!
  graph-tape-conc-tpl-lookup graph-tape-conc-tpl-put!
  %clear-enc-dag-meta!)

(def +gpu-disp-bytes+ 256)
(def +gpu-disp-tg+ 0) (def +gpu-disp-threads+ 1) (def +gpu-disp-indirect+ 2)
(def +gpu-disp-blit-copy+ 3) (def +gpu-disp-blit-zero+ 4)
(def +gpu-buf-scratch+ #x00000000) (def +gpu-buf-weight+ #x10000000) (def +gpu-buf-none+ #x0FFFFFFF)
(def +gpu-op-meta-u32s+ 40)
(def DispatchPolicy. DefaultDispatchPolicy.)
(def *ffn-sparse-bps* 0)
(def *moe-dn-mass-bps* 0)

(defstruct graph-tape-encoder
  (n-ops op-cache read-op-fn resolve-pso-fn submit-tape-fn wave-state-fn
   pso-cache tape-u8 tape-cap tape-len tape-cache patch-col
   policy policy-snap
   lib-state tape-state policy-anchor seen-lib-rev seen-tape-rev seen-policy-rev
   cache-hits cache-misses policy-invals lib-invals
   last-E last-k last-tw-buf gdn-idx active-topk ws4
   shortlist-buf-id shortlist-len runtime-bufs-fn
   moe-rho-buf-id moe-router-seen moe-verify-count moe-confine-buf-id moe-confine-seen
   oopp-kv-pos-fn oopp-compacted-fn oopp-attn-lidx-fn last-glu-out-buf last-glu-n op-rewriter post-op-hook pre-submit-hook last-lm-nb)
  transparent: #t
  id: tao3k/kontinuum#graph-tape-encoder)

(def (new-graph-tape-encoder n-ops read-op-fn resolve-pso-fn submit-tape-fn wave-state-fn
                             (policy DispatchPolicy.) (runtime-bufs-fn #f))
  (let* ((init-cap (fxmax 64 (fx* (fxmax 1 n-ops) 4)))
         (lst (make-object-state)) (tst (make-object-state))
         (p-anc (.+ policy (.o)))
         (p-rev (fx+ (object-revision policy) (object-revision p-anc)))
         (psnap (snapshot-dispatch-policy policy)))
    (depend-on-state! lst 'compiled-tapes tst) (.@ p-anc mv4-max-batch)
    (make-graph-tape-encoder
      n-ops (make-vector n-ops #f) read-op-fn resolve-pso-fn submit-tape-fn wave-state-fn
      (make-hash-table) (make-u8vector (fx* init-cap +gpu-disp-bytes+) 0) init-cap 0
      (make-hash-table) (create-tape-patch-collector) policy psnap
      lst tst p-anc (object-state-revision lst) (object-state-revision tst) p-rev
      0 0 0 0 256 8 #xFFFFFFFF 0 0 (make-u32vector 4 0) -1 0 runtime-bufs-fn -1 0 0 -1 0
      #f #f #f -1 0 #f #f #f 0)))

(def +graph-tape-cur-dag-nodes+ (make-concurrent-table 16 eq? eq?-hash))
(def +graph-tape-dag-meta-by-u8+ (make-concurrent-table 64 eq? eq?-hash))
(def +graph-tape-conc-tpl-by-u8+ (make-concurrent-table 64 eq? eq?-hash))

(def (graph-tape-conc-tpl-lookup (u8 : :u8vector))
  (concurrent-table-ref +graph-tape-conc-tpl-by-u8+ u8 #f))

(def (graph-tape-conc-tpl-put! (u8 : :u8vector) entry)
  (concurrent-table-set! +graph-tape-conc-tpl-by-u8+ u8 entry))

(def (graph-tape-dag-reset! (enc : graph-tape-encoder))
  (concurrent-table-set! +graph-tape-cur-dag-nodes+ enc (make-hash-table-eqv)))

(def (graph-tape-dag-set-node! (enc : graph-tape-encoder) (rec-idx : :fixnum) node)
  (let ((ht (concurrent-table-ref +graph-tape-cur-dag-nodes+ enc #f)))
    (when (hash-table? ht)
      (hash-put! ht rec-idx node))))

(def (graph-tape-dag-freeze! (enc : graph-tape-encoder) (u8 : :u8vector) (nd : :fixnum) fallback-fn)
  (let* ((ht  (concurrent-table-ref +graph-tape-cur-dag-nodes+ enc #f))
         (vec (make-vector nd #f)))
    (do ((i 0 (fx+ i 1))) ((fx>= i nd))
      (let ((n (and (hash-table? ht) (hash-get ht i))))
        (vector-set! vec i (or n (fallback-fn u8 i)))))
    (concurrent-table-set! +graph-tape-dag-meta-by-u8+ u8 vec)
    vec))

(def (graph-tape-dag-lookup (u8 : :u8vector))
  (concurrent-table-ref +graph-tape-dag-meta-by-u8+ u8 #f))

(def (graph-tape-dag-put-meta! (u8 : :u8vector) nodes)
  (concurrent-table-set! +graph-tape-dag-meta-by-u8+ u8 nodes))

(def (%clear-enc-dag-meta! (enc : graph-tape-encoder))
  (let ((ht (graph-tape-encoder-tape-cache enc)))
    (hash-for-each
      (lambda (_k tpl)
        (when (compiled-tape-template? tpl)
          (let ((u8 (compiled-tape-template-tape-u8 tpl)))
            (concurrent-table-delete! +graph-tape-dag-meta-by-u8+ u8)
            (concurrent-table-delete! +graph-tape-conc-tpl-by-u8+ u8))))
      ht)))

(def (%sync-poo-caches! (enc : graph-tape-encoder))
  (let* ((lrev (object-state-revision (graph-tape-encoder-lib-state enc)))
         (trev (object-state-revision (graph-tape-encoder-tape-state enc)))
         (pol  (graph-tape-encoder-policy enc)) (panc (graph-tape-encoder-policy-anchor enc))
         (prev (fx+ (object-revision pol) (object-revision panc))))
    (unless (fx= lrev (graph-tape-encoder-seen-lib-rev enc))
      (%clear-enc-dag-meta! enc)
      (hash-clear! (graph-tape-encoder-pso-cache enc)) (hash-clear! (graph-tape-encoder-tape-cache enc))
      (set! (graph-tape-encoder-seen-lib-rev enc) lrev) (set! (graph-tape-encoder-seen-tape-rev enc) trev)
      (set! (graph-tape-encoder-seen-policy-rev enc) prev) (set! (graph-tape-encoder-policy-snap enc) (snapshot-dispatch-policy pol))
      (set! (graph-tape-encoder-lib-invals enc) (fx+ (graph-tape-encoder-lib-invals enc) 1)))
    (unless (and (fx= trev (graph-tape-encoder-seen-tape-rev enc)) (fx= prev (graph-tape-encoder-seen-policy-rev enc)))
      (%clear-enc-dag-meta! enc)
      (hash-clear! (graph-tape-encoder-tape-cache enc)) (set! (graph-tape-encoder-seen-tape-rev enc) trev)
      (set! (graph-tape-encoder-seen-policy-rev enc) prev) (set! (graph-tape-encoder-policy-snap enc) (snapshot-dispatch-policy pol))
      (set! (graph-tape-encoder-policy-invals enc) (fx+ (graph-tape-encoder-policy-invals enc) 1)))))

(def (graph-tape-invalidate-library! (enc : graph-tape-encoder))
  (invalidate-state! 'shader-library (graph-tape-encoder-lib-state enc) (lambda (_o _s) (void)) (lambda (_o) (void))) (%sync-poo-caches! enc))
(def (graph-tape-invalidate-tapes! (enc : graph-tape-encoder))
  (invalidate-state! 'compiled-tapes (graph-tape-encoder-tape-state enc) (lambda (_o _s) (void)) (lambda (_o) (void))) (%sync-poo-caches! enc))
;; Selective `B == 1` tape eviction (`Q6kContiguousBurstZeroModGqaAndB1TapeIsolationLaw.lean` Section 3):
;; evicts ONLY `b-cls == 1` entries (plus their DAG metadata) so `B >= 2` compiled/DAG speculative
;; tapes suffer 0% eviction during `Super32` `B == 1` synchronization.
(def (graph-tape-invalidate-b1-tapes! (enc : graph-tape-encoder))
  (let ((ht (graph-tape-encoder-tape-cache enc))
        (victims '()))
    (hash-for-each
      (lambda (k v)
        (when (and (pair? k) (pair? (cdr k)) (pair? (cddr k)) (pair? (cdddr k))
                   (fixnum? (cadddr k)) (fx= (cadddr k) 1))
          (set! victims (cons (cons k v) victims))))
      ht)
    (for-each
      (lambda (pr)
        (let ((v (cdr pr)))
          (when (compiled-tape-template? v)
            (let ((u8 (compiled-tape-template-tape-u8 v)))
              (concurrent-table-delete! +graph-tape-dag-meta-by-u8+ u8)
              (concurrent-table-delete! +graph-tape-conc-tpl-by-u8+ u8))))
        (hash-remove! ht (car pr)))
      victims)))
(def (graph-tape-set-policy! (enc : graph-tape-encoder) new-policy)
  (let ((p-anc (.+ new-policy (.o))))
    (.@ p-anc mv4-max-batch) (set! (graph-tape-encoder-policy enc) new-policy)
    (set! (graph-tape-encoder-policy-anchor enc) p-anc)
    (set! (graph-tape-encoder-policy-snap enc) (snapshot-dispatch-policy new-policy)) (graph-tape-invalidate-tapes! enc)))

(def (graph-tape-adapt-residency! (enc : graph-tape-encoder) base-policy (admitted? : :boolean) (pressure-level : :fixnum))
  (let ((eff (derive-adaptive-dispatch-policy base-policy admitted? pressure-level)))
    (unless (eq? eff (graph-tape-encoder-policy enc))
      (.call (default-dispatch-residency-governor) record-policy-adapt!) (graph-tape-set-policy! enc eff))
    eff))

(def (graph-tape-cache-stats (enc : graph-tape-encoder))
  (.o hits: (graph-tape-encoder-cache-hits enc) misses: (graph-tape-encoder-cache-misses enc)
      policy-invalidations: (graph-tape-encoder-policy-invals enc) lib-invalidations: (graph-tape-encoder-lib-invals enc)
      lib-rev: (object-state-revision (graph-tape-encoder-lib-state enc))
      tape-rev: (object-state-revision (graph-tape-encoder-tape-state enc))
      policy-rev: (object-revision (graph-tape-encoder-policy enc))
      cached-tapes: (hash-length (graph-tape-encoder-tape-cache enc))
      cached-psos: (hash-length (graph-tape-encoder-pso-cache enc))))

(def +graph-tape-shortlist-q4gpu+ (make-concurrent-table 16 eq? eq?-hash))
(def +graph-tape-shortlist-q6kgpu+ (make-concurrent-table 16 eq? eq?-hash))

(def (graph-tape-shortlist-q4gpu-buf-id (enc : graph-tape-encoder)) => :fixnum
  (let ((p (concurrent-table-ref +graph-tape-shortlist-q4gpu+ enc #f)))
    (if (pair? p) (:- (car p) :fixnum) -1)))

(def (graph-tape-shortlist-q4gpu-len (enc : graph-tape-encoder)) => :fixnum
  (let ((p (concurrent-table-ref +graph-tape-shortlist-q4gpu+ enc #f)))
    (if (pair? p) (:- (cdr p) :fixnum) 0)))

(def (graph-tape-shortlist-q6kgpu-buf-id (enc : graph-tape-encoder)) => :fixnum
  (let ((p (concurrent-table-ref +graph-tape-shortlist-q6kgpu+ enc #f)))
    (if (pair? p) (:- (car p) :fixnum) -1)))

(def (graph-tape-shortlist-q6kgpu-len (enc : graph-tape-encoder)) => :fixnum
  (let ((p (concurrent-table-ref +graph-tape-shortlist-q6kgpu+ enc #f)))
    (if (pair? p) (:- (cdr p) :fixnum) 0)))

(def (graph-tape-set-shortlist! (enc : graph-tape-encoder) (buf-id : :fixnum) (v-short : :fixnum)
                                (q4gpu-buf-id : :fixnum := -1) (q4gpu-len : :fixnum := 0))
  (set! (graph-tape-encoder-shortlist-buf-id enc) buf-id)
  (set! (graph-tape-encoder-shortlist-len enc) (fxmax 0 v-short))
  (concurrent-table-delete! +graph-tape-shortlist-q6kgpu+ enc)
  (if (and (fx>= q4gpu-buf-id 0) (fx> q4gpu-len 0))
    (concurrent-table-set! +graph-tape-shortlist-q4gpu+ enc (cons q4gpu-buf-id q4gpu-len))
    (concurrent-table-delete! +graph-tape-shortlist-q4gpu+ enc)))

(def (graph-tape-set-shortlist-q6kgpu! (enc : graph-tape-encoder) (buf-id : :fixnum) (v-short : :fixnum)
                                       (q6gpu-buf-id : :fixnum := -1) (q6gpu-len : :fixnum := 0))
  (set! (graph-tape-encoder-shortlist-buf-id enc) buf-id)
  (set! (graph-tape-encoder-shortlist-len enc) (fxmax 0 v-short))
  (concurrent-table-delete! +graph-tape-shortlist-q4gpu+ enc)
  (if (and (fx>= q6gpu-buf-id 0) (fx> q6gpu-len 0))
    (concurrent-table-set! +graph-tape-shortlist-q6kgpu+ enc (cons q6gpu-buf-id q6gpu-len))
    (concurrent-table-delete! +graph-tape-shortlist-q6kgpu+ enc)))

(def (graph-tape-clear-shortlist! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-shortlist-buf-id enc) -1)
  (set! (graph-tape-encoder-shortlist-len enc) 0)
  (concurrent-table-delete! +graph-tape-shortlist-q4gpu+ enc)
  (concurrent-table-delete! +graph-tape-shortlist-q6kgpu+ enc))
(def current-graph-tape-pos0 (make-parameter 0))

(def (graph-tape-set-op-rewriter! (enc : graph-tape-encoder) tag fn)
  (set! (graph-tape-encoder-op-rewriter enc) (cons tag fn)))
(def (graph-tape-clear-op-rewriter! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-op-rewriter enc) #f))
(def (graph-tape-set-post-op-hook! (enc : graph-tape-encoder) tag fn)
  (set! (graph-tape-encoder-post-op-hook enc) (cons tag fn)))
(def (graph-tape-clear-post-op-hook! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-post-op-hook enc) #f))

(def +graph-tape-range-hooks+ (make-concurrent-table 16 eq? eq?-hash))
(def (graph-tape-set-range-submit-hook! (enc : graph-tape-encoder) fn) (concurrent-table-set! +graph-tape-range-hooks+ enc fn))
(def (graph-tape-clear-range-submit-hook! (enc : graph-tape-encoder)) (concurrent-table-delete! +graph-tape-range-hooks+ enc))
(def (graph-tape-has-range-submit-hook? (enc : graph-tape-encoder)) (if (concurrent-table-ref +graph-tape-range-hooks+ enc #f) #t #f))

(def +graph-tape-oopp-moe-hooks+ (make-concurrent-table 16 eq? eq?-hash))
(def (graph-tape-set-oopp-moe-hook! (enc : graph-tape-encoder) fn) (concurrent-table-set! +graph-tape-oopp-moe-hooks+ enc fn))
(def (graph-tape-clear-oopp-moe-hook! (enc : graph-tape-encoder)) (concurrent-table-delete! +graph-tape-oopp-moe-hooks+ enc))
(def (graph-tape-oopp-moe-hook (enc : graph-tape-encoder)) (concurrent-table-ref +graph-tape-oopp-moe-hooks+ enc #f))

(def +graph-tape-rewriter-subtags+ (make-concurrent-table 16 eq? eq?-hash))
(def (graph-tape-rewriter-subtags (enc : graph-tape-encoder)) (concurrent-table-ref +graph-tape-rewriter-subtags+ enc #f))
(def (graph-tape-set-rewriter-subtag! (enc : graph-tape-encoder) key val)
  (let* ((cur (concurrent-table-ref +graph-tape-rewriter-subtags+ enc '()))
         (hit (assq key cur)))
    (unless (and hit (equal? (cdr hit) val))
      (let ((nxt (let lp ((xs cur) (seen? #f) (acc '()))
                   (if (null? xs)
                     (reverse (if seen? acc (cons (cons key val) acc)))
                     (if (eq? (caar xs) key)
                       (lp (cdr xs) #t (cons (cons key val) acc))
                       (lp (cdr xs) seen? (cons (car xs) acc)))))))
        (concurrent-table-set! +graph-tape-rewriter-subtags+ enc nxt)))))
(def (graph-tape-clear-rewriter-subtag! (enc : graph-tape-encoder) key)
  (let* ((cur (concurrent-table-ref +graph-tape-rewriter-subtags+ enc #f))
         (nxt (and (pair? cur)
                   (let lp ((xs cur) (acc '()))
                     (if (null? xs) (reverse acc)
                       (lp (cdr xs) (if (eq? (caar xs) key) acc (cons (car xs) acc))))))))
    (if (pair? nxt)
      (concurrent-table-set! +graph-tape-rewriter-subtags+ enc nxt)
      (concurrent-table-delete! +graph-tape-rewriter-subtags+ enc))))

(def (graph-tape-set-pre-submit-hook! (enc : graph-tape-encoder) tag fn)
  (set! (graph-tape-encoder-pre-submit-hook enc) (cons tag fn)))
(def (graph-tape-clear-pre-submit-hook! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-pre-submit-hook enc) #f))
;; Single-authority pre-submit sync (`AmxGqaPrewarmParityAndSiliconTauLaw.lean` Section 1):
;; synchronizes `amx-gqa-tier` subtag identically for live wave submission and
;; compile-only prewarm before invoking any registered pre-submit hook.
(def (graph-tape-run-pre-submit! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
                                 (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum))
  (graph-tape-set-rewriter-subtag! enc 'amx-gqa-tier (amx-verify-gqa-pos-tier B pos0))
  (let ((psh (graph-tape-encoder-pre-submit-hook enc)))
    (when psh ((cdr psh) enc op-start op-end B pos0 run-lm? akb))))

(def (graph-tape-set-moe-rho-buf! (enc : graph-tape-encoder) (buf-id : :fixnum))
  (unless (fx= (graph-tape-encoder-moe-rho-buf-id enc) buf-id)
    (set! (graph-tape-encoder-moe-rho-buf-id enc) buf-id)
    (graph-tape-invalidate-tapes! enc)))
(def (graph-tape-clear-moe-rho-buf! (enc : graph-tape-encoder))
  (when (fx>= (graph-tape-encoder-moe-rho-buf-id enc) 0)
    (set! (graph-tape-encoder-moe-rho-buf-id enc) -1)
    (graph-tape-invalidate-tapes! enc)))
(def (graph-tape-set-moe-verify-count! (enc : graph-tape-encoder) (v-cnt : :fixnum) (drops-buf-id : :fixnum := -1))
  (set! (graph-tape-encoder-moe-verify-count enc) (fxmax 0 v-cnt))
  (set! (graph-tape-encoder-moe-confine-buf-id enc) drops-buf-id))
(def (graph-tape-clear-moe-verify-count! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-moe-verify-count enc) 0)
  (set! (graph-tape-encoder-moe-confine-buf-id enc) -1))
(def (graph-tape-set-oopp-kv-hooks! (enc : graph-tape-encoder) kv-pos-fn compacted-fn attn-lidx-fn)
  (set! (graph-tape-encoder-oopp-kv-pos-fn enc) kv-pos-fn)
  (set! (graph-tape-encoder-oopp-compacted-fn enc) compacted-fn)
  (set! (graph-tape-encoder-oopp-attn-lidx-fn enc) attn-lidx-fn))
(def (graph-tape-reset-wave-cursor! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-last-E enc) 256) (set! (graph-tape-encoder-last-k enc) 8) (set! (graph-tape-encoder-last-tw-buf enc) #xFFFFFFFF)
  (set! (graph-tape-encoder-gdn-idx enc) 0) (set! (graph-tape-encoder-moe-router-seen enc) 0)
  (set! (graph-tape-encoder-moe-confine-seen enc) 0) (set! (graph-tape-encoder-last-glu-out-buf enc) -1)
  (set! (graph-tape-encoder-last-lm-nb enc) 0))

(def (%put-u32! (u : :u8vector) (off : :fixnum) v) (u8-put-u32-le! u off v))
(def (%ensure-tape-slot! (enc : graph-tape-encoder))
  (let ((len (graph-tape-encoder-tape-len enc)) (cap (graph-tape-encoder-tape-cap enc)))
    (when (fx>= len cap)
      (let* ((ncap (fx* cap 2)) (nu (make-u8vector (fx* ncap +gpu-disp-bytes+) 0)))
        (subu8vector-move! (graph-tape-encoder-tape-u8 enc) 0 (fx* len +gpu-disp-bytes+) nu 0)
        (set! (graph-tape-encoder-tape-u8 enc) nu) (set! (graph-tape-encoder-tape-cap enc) ncap)))
    (let* ((u (graph-tape-encoder-tape-u8 enc)) (base (fxarithmetic-shift-left len 8)))
      (set! (graph-tape-encoder-tape-len enc) (fx+ len 1))
      (do ((i 0 (fx+ i 1))) ((fx= i +gpu-disp-bytes+)) (u8vector-set! u (fx+ base i) 0)) base)))

(def (%h-scratch bid) (if (and (integer? bid) (>= bid 0) (< bid #x0FFFFFFF)) (bitwise-ior +gpu-buf-scratch+ bid) +gpu-buf-none+))
(def (%h-weight wid)  (if (and (integer? wid) (>= wid 0) (< wid #x0FFFFFFF)) (bitwise-ior +gpu-buf-weight+ wid) +gpu-buf-none+))
(def (%rt-bufs enc) (let ((fn (graph-tape-encoder-runtime-bufs-fn enc))) (and fn (fn))))
(def (%rt-slot enc idx) (let ((rb (%rt-bufs enc))) (if (and rb (< idx (vector-length rb))) (%h-scratch (vector-ref rb idx)) +gpu-buf-none+)))
(def (%rt-vec-slot enc vidx idx)
  (let ((rb (%rt-bufs enc)))
    (if rb (let ((v (vector-ref rb vidx))) (if (and (vector? v) (< idx (vector-length v))) (%h-scratch (vector-ref v idx)) +gpu-buf-none+)) +gpu-buf-none+)))
(def (%ple-remap-handle enc h)
  (let* ((rb (%rt-bufs enc))
         (pr (and (vector? rb) (fx> (vector-length rb) 9) (vector-ref rb 9))))
    (if (and (pair? pr) (fx= h (%h-scratch (car pr))))
      (%h-scratch (cdr pr))
      h)))

(def (%emit-rec! (enc : graph-tape-encoder) kind pso gx gy gz bx by bz bufs imms (indir-buf 0) (indir-off 0))
  (let* ((base (%ensure-tape-slot! enc)) (u (graph-tape-encoder-tape-u8 enc))
         (rb   (%rt-bufs enc))
         (ppr  (and (vector? rb) (fx> (vector-length rb) 9) (vector-ref rb 9)))
         (p0h  (if (pair? ppr) (%h-scratch (car ppr)) -1))
         (p1h  (if (pair? ppr) (%h-scratch (cdr ppr)) -1)))
    (%put-u32! u base kind) (%put-u32! u (fx+ base 4) pso)
    (%put-u32! u (fx+ base 8) gx) (%put-u32! u (fx+ base 12) gy) (%put-u32! u (fx+ base 16) gz)
    (%put-u32! u (fx+ base 20) bx) (%put-u32! u (fx+ base 24) by) (%put-u32! u (fx+ base 28) bz)
    (%put-u32! u (fx+ base 32) indir-buf) (%put-u32! u (fx+ base 36) indir-off)
    (let lp ((xs bufs) (j 0))
      (if (null? xs) (u8vector-set! u (fx+ base 40) j)
        (let* ((it (car xs)) (bo (if (pair? (cddr it)) (caddr it) 0))
               (bh (let ((h (cadr it))) (if (and (pair? ppr) (fx= h p0h)) p1h h))))
          (%put-u32! u (fx+ base 44 (fx* j 4)) bh)
          (%put-u32! u (fx+ base 92 (fx* j 4)) bo)
          (u8vector-set! u (fx+ base 140 j) (car it))
          (lp (cdr xs) (fx+ j 1)))))
    (let lp ((xs imms) (j 0) (io 0))
      (if (null? xs) (u8vector-set! u (fx+ base 41) j)
        (let* ((it (car xs)) (ws (cdr it)) (nb (fx* (length ws) 4)))
          (u8vector-set! u (fx+ base 152 j) (car it))
          (u8vector-set! u (fx+ base 160 j) io)
          (u8vector-set! u (fx+ base 168 j) nb)
          (let wlp ((r ws) (o io))
            (when (pair? r) (%put-u32! u (fx+ base 176 o) (car r)) (wlp (cdr r) (fx+ o 4))))
          (lp (cdr xs) (fx+ j 1) (fx+ io nb)))))
    base))

(def (%emit-tg! enc pso gx gy gz bx by bz bufs imms) (%emit-rec! enc +gpu-disp-tg+ pso gx gy gz bx by bz bufs imms))
(def (%emit-th! enc pso gx gy gz bx by bz bufs imms) (%emit-rec! enc +gpu-disp-threads+ pso gx gy gz bx by bz bufs imms))
(def (%emit-indir! enc pso ibuf ioff bx by bz bufs imms) (%emit-rec! enc +gpu-disp-indirect+ pso 0 0 0 bx by bz bufs imms ibuf ioff))
(def (%emit-blit! enc src-h dst-h nbytes)
  (when (> nbytes 0) (%emit-rec! enc +gpu-disp-blit-copy+ 0 nbytes 0 0 0 0 0 (list (list 0 src-h 0) (list 1 dst-h 0)) '())))

(def (%emit-btg! enc col pso gx gy bx bufs imms imm-off (gy-div 0) (mult 1))
  (let ((base (%emit-tg! enc pso gx gy 1 bx 1 1 bufs imms)))
    (cond ((fx> gy-div 0) (tape-patch-record-batch-ceil-div! col (fx+ base 12) mult gy-div))
          ((fx= gy-div -1) (tape-patch-record-batch-mul! col (fx+ base 12) mult)))
    (when (fx> imm-off 0) (tape-patch-record-batch-mul! col (fx+ base imm-off) mult)) base))
(def (%emit-gxb-tg! enc col pso gx bx bufs imms)
  (let ((base (%emit-tg! enc pso gx 1 1 bx 1 1 bufs imms))) (tape-patch-record-batch-mul! col (fx+ base 8) 1) base))
;; Pure Lean-bound compute-copy admissibility for `save_recur_in`
;; (`CoupledRateDistortionPhaseTransitionLaw.lean` §4f):
;; every 16-byte-aligned positive row stride executes via `mg_oopp_copy_rows_b`
;; (`+gpu-disp-tg+`), eliminating `2 * nGdn` `MTLBlitCommandEncoder` switches
;; and preserving hardware-indirect `ig_ok` + compact `Plan(m)` suffix resume
;; across all `B in 2..8` speculative waves!
(def (save-recur-compute-copy-admissible? (stride : :fixnum) (has-copy-pso? : :boolean)) => :boolean
  (and (fx> stride 0) (fx= (fxand stride 15) 0) has-copy-pso?))

(def (%emit-blit-batch! enc col src-h dst-h B stride)
  (let ((nb (fx* B stride)))
    (when (fx> nb 0)
      (let ((p-cp (and (fx> stride 0) (fx= (fxand stride 15) 0)
                       (%pso enc 1 "mg_oopp_copy_rows_b"))))
        (if (save-recur-compute-copy-admissible? stride (and p-cp #t))
          (let* ((r0   (graph-tape-encoder-tape-len enc))
                 (base (%emit-tg! enc p-cp B 1 1 256 1 1
                         (list (list 0 src-h 0) (list 1 dst-h 0))
                         (list (list 2 (fxquotient stride 4))))))
            (tape-patch-record-batch-mul! col (fx+ base 8) 1)
            ;; Exact Coffman-Bernstein DAG node (`R:{src-h}, W:{dst-h}, hard-fence?: #f`):
            ;; eliminates 60-96 conservative barriers per Hybrid-GDN/PLE speculative wave
            ;; so `copy_qkv || copy_ba`, `copy_ba || gdn_conv || gdn_l2`, and `copy_h4 || k || v`.
            (graph-tape-dag-set-node! enc r0
              (make-dag-node
                (if (dag-mutable-device-handle? src-h) (list (make-dag-access src-h 'all)) '())
                (if (dag-mutable-device-handle? dst-h) (list (make-dag-access dst-h 'all)) '())
                #f)))
          (tape-patch-record-batch-mul! col (fx+ (%emit-rec! enc +gpu-disp-blit-copy+ 0 nb 0 0 0 0 0 (list (list 0 src-h 0) (list 1 dst-h 0)) '()) 8) stride))))))
(def (%emit-snap-rec! enc gdn-readonly?)
  (let ((rb (%rt-bufs enc)))
    (when rb
      (for-each (lambda (e)
                  (unless (and gdn-readonly? (vector-ref e 2))
                    (%emit-rec! enc +gpu-disp-blit-copy+ 0 0 0 0 0 0 0 (list (list 0 (%h-scratch (vector-ref e 0)) 0) (list 1 (%h-scratch (vector-ref e 1)) 0)) '())))
                (vector-ref rb 7)))))

(def (%get-op (enc : graph-tape-encoder) (i : :fixnum))
  (let ((c (graph-tape-encoder-op-cache enc)))
    (or (vector-ref c i)
        (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
          ((graph-tape-encoder-read-op-fn enc) i v)
          (vector-set! c i v) v))))

(def (%pso (enc : graph-tape-encoder) lib-slot fn-name
           (spec-kind -1) (has-tt 0) (tt 0) (has-b64 0) (b64 0))
  (let* ((ht  (graph-tape-encoder-pso-cache enc))
         (key (list lib-slot fn-name spec-kind has-tt tt has-b64 b64))
         (hit (hash-get ht key)))
    (if (not (eq? hit #f))
      (if (eq? hit 'none) #f hit)
      (let ((id ((graph-tape-encoder-resolve-pso-fn enc)
                 lib-slot fn-name spec-kind has-tt tt has-b64 b64)))
        (if (and (fixnum? id) (fx>= id 0))
          (begin (hash-put! ht key id) id)
          (begin (hash-put! ht key 'none) #f))))))

(def (%ceil-div a b) (quotient (+ a (- b 1)) b))
(def (%has-w? w) (and (>= w 0) (< w #x80000000)))

(def (%enc-oopp-compacted? enc)
  (let ((fn (graph-tape-encoder-oopp-compacted-fn enc))) (and fn (fn))))
(def (graph-tape-oopp-compacted? (enc : graph-tape-encoder)) => :boolean
  (and (%enc-oopp-compacted? enc) #t))
(def (%enc-patch-oopp-kv-pos! enc u p0-offs p1-offs)
  (let* ((lkv-fn (graph-tape-encoder-oopp-kv-pos-fn enc)) (al-fn (graph-tape-encoder-oopp-attn-lidx-fn enc))
         (lkv (and lkv-fn (lkv-fn))) (alidx (and al-fn (al-fn))))
    (when (and lkv alidx)
      (let* ((na     (vector-length alidx))
             (np0    (u32vector-length p0-offs))
             (np1    (u32vector-length p1-offs))
             (p0-off (if (and (fx= np0 (fx+ na 1)) (fx= np1 na)) 1 0))
             (n0     (fxmin (fxmax 0 (fx- np0 p0-off)) na))
             (n1     (fxmin np1 na)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n0))
          (%put-u32! u (u32vector-ref p0-offs (fx+ i p0-off)) (u32vector-ref lkv (vector-ref alidx i))))
        (do ((i 0 (fx+ i 1))) ((fx>= i n1))
          (%put-u32! u (u32vector-ref p1-offs i) (fx+ (u32vector-ref lkv (vector-ref alidx i)) 1)))))))
(def (graph-tape-patch-oopp-kv-pos! (enc : graph-tape-encoder) (u : :u8vector)
                                    (p0-offs : :u32vector) (p1-offs : :u32vector)) => :boolean
  (let* ((lkv-fn (graph-tape-encoder-oopp-kv-pos-fn enc)) (al-fn (graph-tape-encoder-oopp-attn-lidx-fn enc))
         (lkv (and lkv-fn (lkv-fn))) (alidx (and al-fn (al-fn))))
    (if (and lkv alidx
             (let ((na  (vector-length alidx))
                   (np0 (u32vector-length p0-offs))
                   (np1 (u32vector-length p1-offs)))
               (and (fx= np1 na) (or (fx= np0 na) (fx= np0 (fx+ na 1))))))
      (begin (%enc-patch-oopp-kv-pos! enc u p0-offs p1-offs) #t)
      #f)))

(def (graph-tape-append-raw-tape! (enc : graph-tape-encoder) (src : :u8vector) (nd : :fixnum))
  (when (fx> nd 0)
    (let* ((len (graph-tape-encoder-tape-len enc)) (need (fx+ len nd)))
      (when (fx> need (graph-tape-encoder-tape-cap enc))
        (let* ((nc (let lp ((c (graph-tape-encoder-tape-cap enc))) (if (fx>= c need) c (lp (fx* c 2)))))
               (nu (make-u8vector (fx* nc +gpu-disp-bytes+) 0)))
          (subu8vector-move! (graph-tape-encoder-tape-u8 enc) 0 (fx* len +gpu-disp-bytes+) nu 0)
          (set! (graph-tape-encoder-tape-u8 enc) nu) (set! (graph-tape-encoder-tape-cap enc) nc)))
      (subu8vector-move! src 0 (fx* nd +gpu-disp-bytes+) (graph-tape-encoder-tape-u8 enc) (fx* len +gpu-disp-bytes+))
      (set! (graph-tape-encoder-tape-len enc) need))))
