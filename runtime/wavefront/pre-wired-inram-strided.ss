;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided
;;;
;;; Pure-Scheme In-RAM Zero-Copy Contiguous Strided 1-CB MoE Engine Facade
;;; (`runtime/wavefront/pre-wired-inram-strided.ss`).
;;;
;;; Composes `pre-wired-inram-strided-core.ss` (ctx, hydration, cache keys,
;;; grouped-GEMM 1-CB) with indirect 1-CB compilation/prewarm/submission,
;;; certificate-aware dispatch routing, and inline OOPP prefill emission.
;;; Strictly ZERO C/FFI, ZERO `std/` additions, ZERO model-name hardcodes.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b!)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 current-fused-lmhead-tail-tape)
        (only-in "wavefront-residency-algebra.ss" ect-moe-shannon-k-min)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 inram-prefill-effective-cert-rank)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-tape-concurrent?
                 dag-concurrent-profitable?
                 dag-compile-segmented-concurrent-tape!)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 WavefrontInRamStridedPolicy.
                 wavefront-inram-min-verify-gg-batch
                 wavefront-inram-coal-aware-min-verify-gg-batch
                 wavefront-inram-zero-ulp-coal-ind-admissible?
                 wavefront-inram-asymmetric-row-floors
                 wavefront-inram-speculative-union-cap
                 wavefront-inram-mi-preserving-union-cap-pct
                 wavefront-inram-effective-union-cap-pct
                 wavefront-inram-concurrent-dag-enabled?
                 wavefront-inram-strided-dispatch-mode)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/acceptance-preserving-union-cap-policy
                 acp-spec-union-cap-pct
                 acp-speculative-union-cap
                 acp-resident-spec-floor-q16)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/superwave-roofline-policy
                 superwave-speculative-union-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/hardware-roofline-shannon-policy
                 fp16-amx-speculative-admissible?
                 shannon-roofline-union-cap-pct)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/quad-shuffle-roofline-renewal-policy
                 shannon-hyper-calm-union-cap-pct)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "expert-slab-coalesced-ind.ss"
        "expert-slab-hot-reload.ss"
        "expert-slab-split-ind.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-grouped-gemm-dispatch.ss"
        "pre-wired-inram-strided-core.ss")

(export
  (struct-out pre-wired-inram-strided-ctx)
  inram-recurrent-save-flag
  pre-wired-inram-strided-create!
  pre-wired-inram-strided-prewarm-ind-cache!
  pre-wired-inram-strided-submit-1cb!
  pre-wired-inram-strided-emit-oopp-op!
  pre-wired-inram-strided-close!
  pre-wired-inram-strided-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; Record exact 3-value region DAG descriptors for the 6 Dual-Bucket Coalesced MoE dispatches
;; so `COLD_GU`||`HOT_GU` and `COLD_DN`||`HOT_DN` execute concurrently without false barriers.
(def (%record-coal-moe-dag! (dnodes : :vector) (c0 : :fixnum)
                            (h-ids : :fixnum) (h-tw : :fixnum) (h-hm : :fixnum)
                            (h-ma : :fixnum) (h-ym : :fixnum) (h-wb : :fixnum)
                            (h-mf : :fixnum) (h-cm : :fixnum) (h-bv : :fixnum) (h-yp : :fixnum))
  (vector-set! dnodes c0
    (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-tw 'all)]
                   [(make-dag-access h-wb 'all) (make-dag-access h-bv 'all)
                    (make-dag-access h-cm 'all) (make-dag-access h-mf 'all)] #f))
  (vector-set! dnodes (fx+ c0 1)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                   [(make-dag-access h-ma 'cold)] #f))
  (vector-set! dnodes (fx+ c0 2)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-hm 'all)]
                   [(make-dag-access h-ma 'hot)] #f))
  (vector-set! dnodes (fx+ c0 3)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'cold)]
                   [(make-dag-access h-yp 'cold)] #f))
  (vector-set! dnodes (fx+ c0 4)
    (make-dag-node [(make-dag-access h-cm 'all) (make-dag-access h-ma 'hot)]
                   [(make-dag-access h-yp 'hot)] #f))
  (vector-set! dnodes (fx+ c0 5)
    (make-dag-node [(make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)]
                   [(make-dag-access h-ym 'all)] #f)))

;; Pack 2 direct-indirect MoE dispatches (`GU` + `DN`) for fused or split-GU layouts.
(def (%pack-direct-ind-layer! (u : :u8vector) (cur : :fixnum) (sp? : :boolean)
                              (p-gu : :fixnum) (p-dn : :fixnum)
                              (B : :fixnum) (H : :fixnum) (ff-e : :fixnum) (E : :fixnum) (K : :fixnum)
                              (fl-root : :fixnum) (fl-spec : :fixnum) (mpk : :fixnum)
                              (h-e2g : :fixnum) (h-e2u : :fixnum) (h-e2d : :fixnum)
                              (h-ids : :fixnum) (h-tw : :fixnum) (h-hm : :fixnum)
                              (h-ma : :fixnum) (h-ym : :fixnum) (h-wb : :fixnum) (h-mf : :fixnum)) => :fixnum
  (if sp?
    (pack-gpu-dispatch-256b! u cur +dev-disp-tg+ p-gu (%ceil-div ff-e 4) (fx* B K) 1 64 1 1
      [[0 h-e2g] [1 h-e2u] [2 h-ids] [3 h-tw] [4 h-hm] [5 h-ma] [6 h-wb] [7 h-mf]]
      [[8 H] [9 ff-e] [10 E] [11 K] [12 fl-root] [13 fl-spec] [14 mpk]])
    (pack-gpu-dispatch-256b! u cur +dev-disp-tg+ p-gu (%ceil-div ff-e 4) (fx* B K) 1 64 1 1
      [[0 h-e2g] [1 h-ids] [2 h-tw] [3 h-hm] [4 h-ma] [5 h-wb] [6 h-mf]]
      [[7 H] [8 ff-e] [9 E] [10 K] [11 fl-root] [12 fl-spec] [13 mpk]]))
  (pack-gpu-dispatch-256b! u (fx+ cur 1) +dev-disp-tg+ p-dn (%ceil-div H 4) B 1 256 1 1
    [[0 h-e2d] [1 h-ids] [2 h-ma] [3 h-wb] [4 h-ym] [5 h-mf]]
    [[6 H] [7 ff-e] [8 E] [9 K]])
  (fx+ cur 2))

;; Finalize a compiled 1-CB indirect tape: run profitability-gated concurrent DAG
;; barrier elision (`>= 10%` savings) & cache with `+34` tail-fusion record slack.
(def (%ir-count-compute-records (u : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd)
      c
      (let ((k0 (##u8vector-ref u (fxarithmetic-shift-left i 8))))
        (lp (fx+ i 1) (if (or (fx= k0 0) (fx= k0 1) (fx= k0 2)) (fx+ c 1) c))))))

(def (%finalize-ind-cache-entry! (ctx : pre-wired-inram-strided-ctx) (enc : graph-tape-encoder)
                                 ht ckey (u : :u8vector) (dnodes : :vector) (cur : :fixnum)
                                 (p0 : :list) (p1 : :list))
  (def p0v0 (list->u32vector (reverse p0)))
  (def p1v0 (list->u32vector (reverse p1)))
  (def (store-entry! uc nd vp0 vp1)
    (when (or (not (graph-tape-oopp-compacted? enc))
              (graph-tape-patch-oopp-kv-pos! enc uc vp0 vp1))
      (hash-put! ht ckey (vector uc nd vp0 vp1 (graph-tape-encoder-last-lm-nb enc))))
    (values uc nd))
  (if (not (wavefront-inram-concurrent-dag-enabled?))
    (let (uc (make-u8vector (fx* (fx+ cur 34) +dev-disp-bytes+) 0))
      (subu8vector-move! u 0 (fx* cur +dev-disp-bytes+) uc 0)
      (store-entry! uc cur p0v0 p1v0))
    (let ()
      (def nv    (make-vector cur #f))
      (def n-cmp (%ir-count-compute-records u cur))
      (def (par fn items)
        (def v   (list->vector items))
        (def ln  (vector-length v))
        (def out (make-vector ln #f))
        (default-ws-pool-for-each-range! 4 ln
          (lambda (_wid _scratch lo hi)
            (do ((i lo (fx+ i 1))) ((fx>= i hi))
              (vector-set! out i (fn (vector-ref v i))))))
        (vector->list out))
      (do ((k 0 (fx+ k 1))) ((fx>= k cur))
        (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node u k))))
      (let-values (((du8 dnd dp0 dp1 nbars nsav)
                    (dag-compile-segmented-concurrent-tape! u nv p0v0 p1v0 par)))
        (if (dag-concurrent-profitable? n-cmp (fxmax 0 (fx- (fxmax 0 (fx- n-cmp 1)) nsav)) 10)
          (let (uc (make-u8vector (fx* (fx+ dnd 34) +dev-disp-bytes+) 0))
            (subu8vector-move! du8 0 (fx* dnd +dev-disp-bytes+) uc 0)
            (set! (pre-wired-inram-strided-ctx-dag-tapes ctx) (fx+ (pre-wired-inram-strided-ctx-dag-tapes ctx) 1))
            (set! (pre-wired-inram-strided-ctx-dag-bars-emit ctx) (fx+ (pre-wired-inram-strided-ctx-dag-bars-emit ctx) nbars))
            (set! (pre-wired-inram-strided-ctx-dag-bars-saved ctx) (fx+ (pre-wired-inram-strided-ctx-dag-bars-saved ctx) nsav))
            (store-entry! uc dnd dp0 dp1))
          (let (uc (make-u8vector (fx* (fx+ cur 34) +dev-disp-bytes+) 0))
            (subu8vector-move! u 0 (fx* cur +dev-disp-bytes+) uc 0)
            (store-entry! uc cur p0v0 p1v0)))))))

;; Pure CPU-only 1-CB Indirect MoE tape compile/lookup (`ZERO` GPU submits, `ZERO` KV mutations).
(def (%compile-or-lookup-indirect-1cb!
       (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder)
       (stg : pre-wired-transient-staging) (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum)
       (fl-root : :fixnum) (fl-spec : :fixnum) (kmin : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (allow-coal? : :boolean := #t)
       (u-cap : :fixnum := 0)
       (ext-nd : :fixnum := 0)
       (allow-fp16? : :boolean := #f))
  (def prev-st (graph-tape-rewriter-subtags enc))
  (def prev-f16 (and (pair? prev-st) (assq 'fp16-amx prev-st)))
  (dynamic-wind
    (lambda ()
      (if allow-fp16?
        (graph-tape-set-rewriter-subtag! enc 'fp16-amx #t)
        (graph-tape-clear-rewriter-subtag! enc 'fp16-amx)))
    (lambda ()
  (def m    (vector-length lvec))
  (def sp?  (pre-wired-inram-strided-ctx-split-gu? ctx))
  (def su   (and sp? (:- (pre-wired-inram-strided-ctx-stg-up ctx) pre-wired-split-up-staging)))
  (def ts   (and sp? (:- (pre-wired-split-up-staging-ind-table su) expert-slab-split-ind-table)))
  (def tf   (and (not sp?) (:- (pre-wired-transient-staging-ind-table stg) expert-slab-ind-table)))
  (def ckey (and (fx<= ext-nd 32)
                 (%ir-cache-key ctx prog enc (if allow-coal? 'ind-coal 'ind)
                                B op-start op-end lm? akb fl-root fl-spec kmin -1 u-cap)))
  (def ht   (pre-wired-inram-strided-ctx-ind-cache ctx))
  (def ent  (and ckey (hash-get ht ckey)))
  (if ent
    (%ir-cache-hit-values enc ent pos0)
    (let ()
      (def p-gu-v (if sp? (expert-slab-split-ind-table-pso-gu-ind-v ts) (expert-slab-ind-table-pso-gu-ind-v tf)))
      (def p-dn-v (if sp? (expert-slab-split-ind-table-pso-dn-ind-v ts) (expert-slab-ind-table-pso-dn-ind-v tf)))
      (def gbufs  (if sp? (expert-slab-split-ind-table-e2addr-g-bufs ts) (expert-slab-ind-table-e2addr-gu-bufs tf)))
      (def ubufs  (and sp? (expert-slab-split-ind-table-e2addr-u-bufs ts)))
      (def dbufs  (if sp? (expert-slab-split-ind-table-e2addr-d-bufs ts) (expert-slab-ind-table-e2addr-dn-bufs tf)))
      (def wbufs  (if sp? (expert-slab-split-ind-table-eff-w-bufs ts) (expert-slab-ind-table-eff-w-bufs tf)))
      (def h-mf   (%h-dev (if sp? (expert-slab-split-ind-table-miss-flag-buf ts) (expert-slab-ind-table-miss-flag-buf tf))))
      (def lay0   (vector-ref lvec 0))
      (def coal   (and allow-coal? (not sp?) (expert-slab-ind-table-coal-st tf)))
      (def coal?  (and allow-coal? (not sp?) (fx>= B 2)
                       (expert-slab-coal-ind-admissible?
                         coal B (:- (lay-H-fn lay0) :fixnum) (:- (lay-K-fn lay0) :fixnum))))
      (def mnd    (if coal? 6 2))
      (set! (graph-tape-encoder-cache-misses enc) (fx+ (graph-tape-encoder-cache-misses enc) 1))
      (let-values (((segs tot-nd)
                    (let lp ((k 0) (cur-op op-start) (segs '()) (tot-nd 1))
                      (if (fx>= k m)
                        (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op op-end B pos0 lm? akb)))
                          (values (cons (vector 'seg tu8 nd) segs) (fx+ tot-nd nd)))
                        (let* ((lay (vector-ref lvec k))
                               (gu-op (:- (lay-gu-op-fn lay) :fixnum))
                               (mlo (:- (lay-merge-lo-fn lay) :fixnum)))
                          (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
                            (lp (fx+ k 1) mlo
                                (cons (vector 'moe lay) (cons (vector 'seg tu8 nd) segs))
                                (fx+ tot-nd (fx+ nd mnd)))))))))
        (let ((u (%ir-ensure-tape! ctx (fx+ tot-nd 16)))
              (dnodes (make-vector (fx+ tot-nd 16) #f))
              (cur 1) (p0 '()) (p1 '()) (ok-t? (and ckey #t)))
          (pack-gpu-dispatch-256b! u 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
          (vector-set! dnodes 0 (make-dag-node '() '() #t))
      (for-each
        (lambda (it)
          (if (eq? (vector-ref it 0) 'seg)
            (let ((su8 (vector-ref it 1)) (nd (vector-ref it 2)))
              (when (fx> nd 0)
                (let ((boff (fx* cur +dev-disp-bytes+))
                      (snv  (graph-tape-dag-lookup su8)))
                  (subu8vector-move! su8 0 (fx* nd +dev-disp-bytes+) u boff)
                  (do ((j 0 (fx+ j 1))) ((fx>= j nd))
                    (vector-set! dnodes (fx+ cur j)
                      (if (and (vector? snv) (fx< j (vector-length snv)))
                        (vector-ref snv j)
                        (dag-extract-conservative-node su8 j))))
                  (when ok-t?
                    (let-values (((found? np0 np1) (%ir-collect-seg-pos-patches enc su8 boff p0 p1)))
                      (if found? (begin (set! p0 np0) (set! p1 np1)) (set! ok-t? #f))))
                  (set! cur (fx+ cur nd)))))
            (let* ((lay (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum))
                   (H (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                   (E (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum)) (act (:- (lay-act-fn lay) :fixnum))
                   (ek    (if (and (fx> kmin 0) (fx<= kmin K)) kmin K))
                   (mpk   (fxior (fxarithmetic-shift-left li 16) (fxior (fxarithmetic-shift-left (fxand ek 255) 8) (fxand act 255))))
                   (h-hm  (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                   (h-ids (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                   (h-tw  (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                   (h-ma  (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                   (h-ym  (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                   (h-wb  (%h-dev (s32vector-ref wbufs li))))
              (if coal?
                (let* ((cs (:- coal expert-slab-coal-ind-state)) (c0 cur))
                  (set! cur
                    (expert-slab-coal-ind-pack-layer!
                      cs u cur li B H ff-e E K act ek fl-root fl-spec
                      (s32vector-ref gbufs li) (s32vector-ref dbufs li) (s32vector-ref wbufs li) h-mf
                      (:- (lay-b-hm-fn lay) :fixnum) (:- (lay-b-ids-fn lay) :fixnum)
                      (:- (lay-b-w-fn lay) :fixnum) (:- (lay-b-act-fn lay) :fixnum) (:- (lay-b-ym-fn lay) :fixnum)
                      u-cap #f allow-fp16?))
                  (%record-coal-moe-dag! dnodes c0 h-ids h-tw h-hm h-ma h-ym h-wb h-mf
                    (%h-dev (expert-slab-coal-ind-state-coal-meta-buf cs))
                    (%h-dev (expert-slab-coal-ind-state-bk-valid-buf cs))
                    (%h-dev (expert-slab-coal-ind-state-ym-tmp-buf cs))))
                (let (c0 cur)
                  (set! cur
                    (%pack-direct-ind-layer!
                      u cur sp? (s32vector-ref p-gu-v li) (s32vector-ref p-dn-v li)
                      B H ff-e E K fl-root fl-spec mpk
                      (%h-dev (s32vector-ref gbufs li))
                      (if sp? (%h-dev (s32vector-ref ubufs li)) 0)
                      (%h-dev (s32vector-ref dbufs li))
                      h-ids h-tw h-hm h-ma h-ym h-wb h-mf))
                  (vector-set! dnodes c0
                    (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-hm 'all)]
                                   [(make-dag-access h-ma 'all) (make-dag-access h-wb 'all) (make-dag-access h-mf 'all)] #f))
                  (vector-set! dnodes (fx+ c0 1)
                    (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-ma 'all) (make-dag-access h-wb 'all)]
                                   [(make-dag-access h-ym 'all) (make-dag-access h-mf 'all)] #f)))))))
        (reverse segs))
          (if (and ok-t? ckey)
            (%finalize-ind-cache-entry! ctx enc ht ckey u dnodes cur p0 p1)
            (values u cur)))))))
    (lambda ()
      (if prev-f16
        (graph-tape-set-rewriter-subtag! enc 'fp16-amx (cdr prev-f16))
        (graph-tape-clear-rewriter-subtag! enc 'fp16-amx)))))

;; Pure CPU-only `ind-cache` closure (`ZERO` GPU submits, `ZERO` KV mutations):
;; pre-populates 1-CB indirect/coalesced templates across active widths & horizons.
(def (pre-wired-inram-strided-prewarm-ind-cache!
       ctx prog (enc : graph-tape-encoder) stg (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum)
       (widths : :list) (pos-list : :list) (akb : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       lm?: (lm? : :boolean := #t)
       certs-opt: (certs-opt #f)) => :fixnum
  (if (or (not (pre-wired-inram-strided-ctx? ctx))
          (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx))
          (fx<= (vector-length lvec) 0))
    0
    (let ()
      (def c    (:- ctx pre-wired-inram-strided-ctx))
      (def s    (:- stg pre-wired-transient-staging))
      (def sp?  (pre-wired-inram-strided-ctx-split-gu? c))
      (def lay0 (vector-ref lvec 0))
      (def H    (:- (lay-H-fn lay0) :fixnum))
      (def E0   (:- (lay-E-fn lay0) :fixnum))
      (def K    (:- (lay-K-fn lay0) :fixnum))
      (def tf   (and (not sp?) (:- (pre-wired-transient-staging-ind-table s) expert-slab-ind-table)))
      (def n 0)
      (def (cert->floor ck)
        (match ck
          ('bounded-kl 39322)
          ('argmax-invariant 52431)
          (_ +ir-q16-exact+)))
      (def (cert->rank ck)
        (match ck
          ('zero-ulp-exact 2)
          ('argmax-invariant 1)
          (_ 0)))
      (for-each
        (lambda (pos0)
          (for-each
            (lambda (B)
              (when (and (fx>= B 1) (fx<= B 32))
                (let ()
                  (def coal? (and (not sp?) tf
                                  (expert-slab-coal-ind-admissible? (expert-slab-ind-table-coal-st tf) B H K)))
                  (def certs (cond ((pair? certs-opt) certs-opt)
                                   ((or (not lm?) (fx= B 1)) '(zero-ulp-exact))
                                   ((fx> B 16) '(argmax-invariant bounded-kl))
                                   (else '(zero-ulp-exact argmax-invariant bounded-kl))))
                  (for-each
                    (lambda (ck)
                      (let-values (((fl-root fl-spec0 wu?)
                                    (wavefront-inram-asymmetric-row-floors #t ck B (cert->floor ck))))
                        (def ck-rank  (cert->rank ck))
                        (def fl-spec  (acp-resident-spec-floor-q16 #t ck-rank B fl-spec0))
                        (def kmin     (if (fx>= fl-spec 65536) K (ect-moe-shannon-k-min K fl-spec)))
                        (def base-pct (wavefront-inram-effective-union-cap-pct))
                        (def (cap-for armed? h-mb ep-m)
                          (superwave-speculative-union-cap wu? fl-spec B K E0
                            (shannon-hyper-calm-union-cap-pct B ck-rank #t armed? h-mb ep-m base-pct)))
                        (def allow-f16? (fp16-amx-speculative-admissible? ck-rank B #f))
                        (def u-hi (cap-for #f 0 0))
                        (def u-md (cap-for #t 2000 0))
                        (def u-lo (cap-for #t 500 0))
                        (def u-ul (cap-for #t 500 800))
                        (def u-hc (cap-for #t 250 850))
                        (def u-caps (let* ((a [u-hi])
                                           (b (if (memv u-md a) a (cons u-md a)))
                                           (c (if (memv u-lo b) b (cons u-lo b)))
                                           (d (if (memv u-ul c) c (cons u-ul c))))
                                      (if (memv u-hc d) d (cons u-hc d))))
                        (def use-coal-b?
                          (and (not sp?) coal?
                               (if wu?
                                 (or (and (fx>= B 2) (fx<= B 16))
                                     (and (fx> B 16) (fx<= B 32) (fx< fl-spec 65536) (fx> u-hi 0) (fx<= u-hi 40)))
                                 (wavefront-inram-zero-ulp-coal-ind-admissible? coal? B 2))))
                        (for-each
                          (lambda (u-cap)
                            (%compile-or-lookup-indirect-1cb!
                              c prog enc s lvec op-start op-end B pos0 lm? akb fl-root fl-spec kmin
                              lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                              lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                              use-coal-b? u-cap 0 allow-f16?)
                            (set! n (fx+ n 1)))
                          u-caps)))
                    certs))))
            widths))
        pos-list)
      n)))

;; 1-CB Zero-Miss Cached Indirect MoE for `B = 1..16` (certificate-aware Wave-Union + Free-Ride).
(def (%submit-indirect-1cb!
       (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder)
       (stg : pre-wired-transient-staging) (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum)
       (fl-root : :fixnum) (fl-spec : :fixnum) (kmin : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (allow-coal? : :boolean := #t)
       (u-cap : :fixnum := 0)
       (allow-fp16? : :boolean := #f)) => :fixnum
  (def sp?    (pre-wired-inram-strided-ctx-split-gu? ctx))
  (def su     (and sp? (:- (pre-wired-inram-strided-ctx-stg-up ctx) pre-wired-split-up-staging)))
  (def ts     (and sp? (:- (pre-wired-split-up-staging-ind-table su) expert-slab-split-ind-table)))
  (def tf     (and (not sp?) (:- (pre-wired-transient-staging-ind-table stg) expert-slab-ind-table)))
  (def tb     (and (fx>= B 1) (fx<= B 32) (current-fused-lmhead-tail-tape)))
  (def tpair  (and (vector? tb) (not (vector-ref tb 2)) (cons (vector-ref tb 0) (vector-ref tb 1))))
  (def ext-nd (if (pair? tpair) (:- (cdr tpair) :fixnum) 0))
  (let-values (((tape base-nd)
                (%compile-or-lookup-indirect-1cb!
                  ctx prog enc stg lvec op-start op-end B pos0 lm? akb fl-root fl-spec kmin
                  lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                  lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                  allow-coal? u-cap ext-nd allow-fp16?)))
    (def tb-bar (if (and (fx> ext-nd 0)
                         (dag-tape-concurrent? tape base-nd)
                         (dag-tape-concurrent? (car tpair) ext-nd))
                  1 0))
    (def tot-nd (fx+ base-nd (fx+ tb-bar ext-nd)))
    (when (fx> ext-nd 0)
      (when (fx> (fx* tot-nd +dev-disp-bytes+) (u8vector-length tape))
        (let ((nb (%ir-ensure-tape! ctx (fx+ tot-nd 4))))
          (subu8vector-move! tape 0 (fx* base-nd +dev-disp-bytes+) nb 0)
          (set! tape nb)))
      (when (fx> tb-bar 0) (pack-gpu-barrier-256b! tape base-nd))
      (subu8vector-move! (car tpair) 0 (fx* ext-nd +dev-disp-bytes+)
                         tape (fx* (fx+ base-nd tb-bar) +dev-disp-bytes+))
      (vector-set! tb 2 #t))
    (if sp?
      (set! (expert-slab-split-ind-table-fast-1cb-hits ts) (fx+ (expert-slab-split-ind-table-fast-1cb-hits ts) 1))
      (set! (expert-slab-ind-table-fast-1cb-hits tf) (fx+ (expert-slab-ind-table-fast-1cb-hits tf) 1)))
    (set! (pre-wired-inram-strided-ctx-decode-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-decode-1cb ctx) 1))
    (gpu-prog-submit-tape! prog tape tot-nd
      (inram-recurrent-save-flag (and (gpu-program-wave-save-recur-in? prog) #t) op-end (gpu-prog-op-count prog)))))

(def (%gg-layer-ready? (gg : pre-wired-grouped-gemm-ctx) (li : :fixnum)) => :boolean
  (and (fx>= li 0) (fx< li (pre-wired-grouped-gemm-ctx-n-layers gg))
       (fx>= (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-gu-v gg) li) 0)
       (fx>= (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-dn-v gg) li) 0)))

(def (%gg-all-layers-ready? (gg : pre-wired-grouped-gemm-ctx) (lvec : :vector) (lay-idx-fn : :procedure)) => :boolean
  (def m (vector-length lvec))
  (let lp ((k 0))
    (or (fx>= k m)
        (and (%gg-layer-ready? gg (:- (lay-idx-fn (vector-ref lvec k)) :fixnum))
             (lp (fx+ k 1))))))

;; Unified 1-CB entry point for ALL `B >= 1` on In-RAM Zero-Copy Strided MoE.
(def (pre-wired-inram-strided-submit-1cb!
       ctx prog (enc : graph-tape-encoder) stg gg-ctx (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum) (p-redk : :fixnum)
       (ensure-bk-buf! : :procedure) (get-bk-buf : :procedure)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (res-floor-q16 : :fixnum := +ir-q16-exact+)
       (live-h-mbits : :fixnum := -1)
       (live-emp-p-milli : :fixnum := 0))
  (if (or (not (pre-wired-inram-strided-ctx? ctx))
          (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx)))
    #f
    (let ()
      (def c      (:- ctx pre-wired-inram-strided-ctx))
      (def s      (:- stg pre-wired-transient-staging))
      (def gg     (:- gg-ctx pre-wired-grouped-gemm-ctx))
      (def sp?    (pre-wired-inram-strided-ctx-split-gu? c))
      (def lay0   (vector-ref lvec 0))
      (def H      (:- (lay-H-fn lay0) :fixnum))
      (def E0     (:- (lay-E-fn lay0) :fixnum))
      (def K      (:- (lay-K-fn lay0) :fixnum))
      (def need-b (* B K H 4))
      (def raw-rk (cond ((fx>= res-floor-q16 65536) 2) ((fx>= res-floor-q16 52429) 1) (else 0)))
      (def eff-rk (inram-prefill-effective-cert-rank lm? op-end (gpu-prog-op-count prog) raw-rk))
      (def eff-fl (if (fx>= eff-rk 2) +ir-q16-exact+ res-floor-q16))
      (def ck     (cond ((fx>= eff-rk 2) 'zero-ulp-exact) ((fx= eff-rk 1) 'argmax-invariant) (else 'bounded-kl)))
      (def tf     (and (not sp?) (:- (pre-wired-transient-staging-ind-table s) expert-slab-ind-table)))
      (def coal?  (and (not sp?) tf
                       (expert-slab-coal-ind-admissible? (expert-slab-ind-table-coal-st tf) B H K)))
      ;; Keeps `B=1` and Row 0 strictly 0-ULP exact (`fl-root = 65536`) while allowing
      ;; acceptance-preserving Wave-Union (`ACP-1` + `ACP-2`) on resident speculative rows.
      (let-values (((fl-root fl-spec0 wu?) (wavefront-inram-asymmetric-row-floors #t ck B eff-fl)))
        (def ck-rk   (match ck ('zero-ulp-exact 2) ('argmax-invariant 1) (_ 0)))
        (def fl-spec (acp-resident-spec-floor-q16 #t ck-rk B fl-spec0))
        (def kmin    (if (fx>= fl-spec 65536) K (ect-moe-shannon-k-min K fl-spec)))
        (def ad-pct  (shannon-hyper-calm-union-cap-pct
                       B ck-rk #t (fx>= live-h-mbits 0) (fxmax 0 live-h-mbits)
                       (fxmax 0 live-emp-p-milli)
                       (wavefront-inram-effective-union-cap-pct)))
        (def allow-f16? (fp16-amx-speculative-admissible? ck-rk B #f))
        (def u-cap   (superwave-speculative-union-cap wu? fl-spec B K E0 ad-pct))
        (def min-gb (wavefront-inram-coal-aware-min-verify-gg-batch
                      coal? wu? E0 K (:- (.@ WavefrontInRamStridedPolicy. min-verify-grouped-gemm-batch) :fixnum)))
        (def use-coal-b?
          (and (not sp?) coal?
               (if wu?
                 (or (and (fx>= B 2) (fx<= B 16))
                     (and (fx> B 16) (fx<= B 32) (fx< fl-spec 65536) (fx> u-cap 0) (fx<= u-cap 40)))
                 (wavefront-inram-zero-ulp-coal-ind-admissible? coal? B 2))))
        (when (and (not use-coal-b?) (fx>= B min-gb) (> need-b (gpu-program-moe-tmp-bytes prog)))
          (gpu-prog-ensure-moe-tmp-bytes! prog need-b))
        (let* ((tmp-ok? (and (fx>= (gpu-program-moe-tmp-buf prog) 0) (>= (gpu-program-moe-tmp-bytes prog) need-b)))
               (gg-ok?  (and tmp-ok? (%gg-all-layers-ready? gg lvec lay-idx-fn)))
               (mode    (if use-coal-b? 'indirect-1cb (wavefront-inram-strided-dispatch-mode #t B gg-ok? min-gb))))
          (match mode
            ('grouped-gemm-1cb
             (ensure-bk-buf! (fxmax 64 (fx+ (fx* B K) 16)))
             (%submit-grouped-gemm-1cb!
               c prog enc s gg lvec op-start op-end B pos0 lm? akb p-redk (get-bk-buf)
               lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
               lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn))
            ('indirect-1cb
             (%submit-indirect-1cb!
               c prog enc s lvec op-start op-end B pos0 lm? akb fl-root fl-spec kmin
               lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
               lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
               use-coal-b? u-cap allow-f16?))
            (_ #f)))))))

;; Single-CB OOPP prefill inline MoE emitter: appends WGG (or direct-indirect) dispatches onto `enc`.
(def (pre-wired-inram-strided-emit-oopp-op!
       ctx prog (enc : graph-tape-encoder) stg gg-ctx (lays : :vector)
       (l : :fixnum) (op-i : :fixnum) (B : :fixnum) (p-redk : :fixnum)
       (ensure-bk-buf! : :procedure) (get-bk-buf : :procedure)
       (lay-gu-op-fn : :procedure) (lay-dn-op-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)) => :boolean
  (if (or (not (pre-wired-inram-strided-ctx? ctx))
          (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx))
          (fx< l 0) (fx>= l (vector-length lays)))
    #f
    (let ()
      (def lay   (vector-ref lays l))
      (def gu-op (:- (lay-gu-op-fn lay) :fixnum))
      (def dn-op (:- (lay-dn-op-fn lay) :fixnum))
      (cond
        ((fx= op-i dn-op) #t)
        ((not (fx= op-i gu-op)) #f)
        (else
         (let ()
           (def c      (:- ctx pre-wired-inram-strided-ctx))
           (def sp?    (pre-wired-inram-strided-ctx-split-gu? c))
           (def s      (:- stg pre-wired-transient-staging))
           (def su     (and sp? (:- (pre-wired-inram-strided-ctx-stg-up c) pre-wired-split-up-staging)))
           (def ts     (and sp? (:- (pre-wired-split-up-staging-ind-table su) expert-slab-split-ind-table)))
           (def tf     (and (not sp?) (:- (pre-wired-transient-staging-ind-table s) expert-slab-ind-table)))
           (def gg     (:- gg-ctx pre-wired-grouped-gemm-ctx))
           (def H      (:- (lay-H-fn lay) :fixnum))
           (def ff-e   (:- (lay-ffe-fn lay) :fixnum))
           (def E      (:- (lay-E-fn lay) :fixnum))
           (def K      (:- (lay-K-fn lay) :fixnum))
           (def act    (:- (lay-act-fn lay) :fixnum))
           (def need-b (* B K H 4))
           (def min-gb (wavefront-inram-min-verify-gg-batch
                         E K (:- (.@ WavefrontInRamStridedPolicy. min-verify-grouped-gemm-batch) :fixnum)))
           (def tmp    (pre-wired-inram-strided-ctx-tape-u8 c))
           (def cur 0)
           (def tmp-ok? #f)
           (def h-ids   (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
           (def h-tw    (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
           (def h-hm    (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
           (def h-ma    (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
           (def h-ym    (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
           (def h-e2g   (%h-dev (s32vector-ref (if sp? (expert-slab-split-ind-table-e2addr-g-bufs ts) (expert-slab-ind-table-e2addr-gu-bufs tf)) l)))
           (def h-e2u   (if sp? (%h-dev (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs ts) l)) 0))
           (def h-e2d   (%h-dev (s32vector-ref (if sp? (expert-slab-split-ind-table-e2addr-d-bufs ts) (expert-slab-ind-table-e2addr-dn-bufs tf)) l)))
           (when (fx= l 0)
             (pack-gpu-dispatch-256b! tmp cur +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
             (set! cur 1)
             (set! (pre-wired-inram-strided-ctx-prefill-1cb c) (fx+ (pre-wired-inram-strided-ctx-prefill-1cb c) 1)))
           (when (and (fx>= B min-gb) (> need-b (gpu-program-moe-tmp-bytes prog)))
             (gpu-prog-ensure-moe-tmp-bytes! prog need-b))
           (set! tmp-ok? (and (fx>= (gpu-program-moe-tmp-buf prog) 0) (>= (gpu-program-moe-tmp-bytes prog) need-b)))
           (if (and (fx>= B min-gb) tmp-ok? (%gg-layer-ready? gg l))
             (begin
               (ensure-bk-buf! (fxmax 64 (fx+ (fx* B K) 16)))
               (set! cur
                 (%ir-pack-wgg-layer!
                   tmp cur sp? gg s su l B H ff-e E K act p-redk
                   h-e2g h-e2u h-e2d h-ids h-tw h-hm h-ma h-ym
                   (%h-dev (gpu-program-moe-buckets-buf prog))
                   (%h-dev (gpu-program-moe-tmp-buf prog))
                   (%h-dev (get-bk-buf))))
               (set! (pre-wired-grouped-gemm-ctx-waves-count gg) (fx+ (pre-wired-grouped-gemm-ctx-waves-count gg) 1)))
             (let ()
               (def h-wbuf (%h-dev (s32vector-ref (if sp? (expert-slab-split-ind-table-eff-w-bufs ts) (expert-slab-ind-table-eff-w-bufs tf)) l)))
               (def h-mf   (%h-dev (if sp? (expert-slab-split-ind-table-miss-flag-buf ts) (expert-slab-ind-table-miss-flag-buf tf))))
               (def p-gu   (s32vector-ref (if sp? (expert-slab-split-ind-table-pso-gu-ind-v ts) (expert-slab-ind-table-pso-gu-ind-v tf)) l))
               (def p-dn   (s32vector-ref (if sp? (expert-slab-split-ind-table-pso-dn-ind-v ts) (expert-slab-ind-table-pso-dn-ind-v tf)) l))
               (def mpk    (fxior (fxarithmetic-shift-left l 16) (fxior (fxarithmetic-shift-left (fxand K 255) 8) (fxand act 255))))
               (set! cur
                 (%pack-direct-ind-layer!
                   tmp cur sp? p-gu p-dn B H ff-e E K +ir-q16-exact+ +ir-q16-exact+ mpk
                   h-e2g h-e2u h-e2d h-ids h-tw h-hm h-ma h-ym h-wbuf h-mf))))
           (graph-tape-append-raw-tape! enc tmp cur)
           #t))))))
