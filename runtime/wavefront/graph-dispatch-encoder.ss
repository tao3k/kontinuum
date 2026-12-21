;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme 6-Backend-Agnostic GPU Dispatch-Tape Encoder (`blind-device-tape-actuator`).
;;; ZERO Metal/CUDA/C-FFI imports: packs 256B `kont_gpu_dispatch_t` POD records driven
;;; by POO `DispatchPolicy.` (`graph-dispatch-spec.ss` + `unified-wave-compiler.ss`).
(import :std/sync/concurrent
        (only-in :clan/poo/object .def .o .@ .+ .call object-revision object-%state)
        (only-in :clan/poo/object/state make-object-state object-state-revision depend-on-state! invalidate-state!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/lease/dispatch-residency-governor
                 DefaultDispatchPolicy. dispatch-residency-tape-cache-evict?
                 derive-adaptive-dispatch-policy default-dispatch-residency-governor)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure fp-gdn-narrow-linear-admissible? fp-lmhead-row-offset)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy lmhead-shortlist-amx-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-gqa-vgrp-admissible?
                 wavefront-gqa-regshare-queries-per-tg
                 wavefront-gqa-regshare-admissible?)
        "graph-dispatch-spec.ss" "unified-wave-compiler.ss")

(export +gpu-disp-bytes+ +gpu-disp-tg+ +gpu-disp-threads+ +gpu-disp-indirect+ +gpu-disp-blit-copy+ +gpu-disp-blit-zero+
        +gpu-buf-scratch+ +gpu-buf-weight+ +gpu-buf-none+ +gpu-op-meta-u32s+ DispatchPolicy. (struct-out graph-tape-encoder)
        new-graph-tape-encoder graph-tape-set-policy! graph-tape-adapt-residency! graph-tape-invalidate-library! graph-tape-invalidate-tapes! graph-tape-cache-stats
        graph-tape-set-shortlist! graph-tape-clear-shortlist! graph-tape-set-op-rewriter! graph-tape-clear-op-rewriter! graph-tape-set-rewriter-subtag! graph-tape-clear-rewriter-subtag! graph-tape-rewriter-subtags
        graph-tape-set-post-op-hook! graph-tape-clear-post-op-hook! graph-tape-set-pre-submit-hook! graph-tape-clear-pre-submit-hook! graph-tape-run-pre-submit!
        graph-tape-set-range-submit-hook! graph-tape-clear-range-submit-hook! graph-tape-has-range-submit-hook?
        graph-tape-set-oopp-moe-hook! graph-tape-clear-oopp-moe-hook! graph-tape-oopp-moe-hook graph-tape-append-raw-tape!
        graph-tape-set-moe-rho-buf! graph-tape-clear-moe-rho-buf! graph-tape-set-moe-verify-count! graph-tape-clear-moe-verify-count! graph-tape-reset-wave-cursor!
        graph-tape-set-oopp-kv-hooks! graph-tape-oopp-compacted? graph-tape-patch-oopp-kv-pos! graph-tape-begin-oopp-wave! graph-tape-emit-oopp-tg! graph-tape-encode-oopp-op! graph-tape-encode-oopp-rmsnorm-override! graph-tape-submit-oopp-wave!
        graph-tape-encode-range! graph-tape-compile-or-patch-range! graph-tape-submit-range-raw! graph-tape-submit-range!)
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

(def (%sync-poo-caches! (enc : graph-tape-encoder))
  (let* ((lrev (object-state-revision (graph-tape-encoder-lib-state enc)))
         (trev (object-state-revision (graph-tape-encoder-tape-state enc)))
         (pol  (graph-tape-encoder-policy enc)) (panc (graph-tape-encoder-policy-anchor enc))
         (prev (fx+ (object-revision pol) (object-revision panc))))
    (unless (fx= lrev (graph-tape-encoder-seen-lib-rev enc))
      (hash-clear! (graph-tape-encoder-pso-cache enc)) (hash-clear! (graph-tape-encoder-tape-cache enc))
      (set! (graph-tape-encoder-seen-lib-rev enc) lrev) (set! (graph-tape-encoder-seen-tape-rev enc) trev)
      (set! (graph-tape-encoder-seen-policy-rev enc) prev) (set! (graph-tape-encoder-policy-snap enc) (snapshot-dispatch-policy pol))
      (set! (graph-tape-encoder-lib-invals enc) (fx+ (graph-tape-encoder-lib-invals enc) 1)))
    (unless (and (fx= trev (graph-tape-encoder-seen-tape-rev enc)) (fx= prev (graph-tape-encoder-seen-policy-rev enc)))
      (hash-clear! (graph-tape-encoder-tape-cache enc)) (set! (graph-tape-encoder-seen-tape-rev enc) trev)
      (set! (graph-tape-encoder-seen-policy-rev enc) prev) (set! (graph-tape-encoder-policy-snap enc) (snapshot-dispatch-policy pol))
      (set! (graph-tape-encoder-policy-invals enc) (fx+ (graph-tape-encoder-policy-invals enc) 1)))))

(def (graph-tape-invalidate-library! (enc : graph-tape-encoder))
  (invalidate-state! 'shader-library (graph-tape-encoder-lib-state enc) (lambda (_o _s) (void)) (lambda (_o) (void))) (%sync-poo-caches! enc))
(def (graph-tape-invalidate-tapes! (enc : graph-tape-encoder))
  (invalidate-state! 'compiled-tapes (graph-tape-encoder-tape-state enc) (lambda (_o _s) (void)) (lambda (_o) (void))) (%sync-poo-caches! enc))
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
  (.o hits: (graph-tape-encoder-cache-hits enc) misses: (graph-tape-encoder-cache-misses enc) policy-invalidations: (graph-tape-encoder-policy-invals enc) lib-invalidations: (graph-tape-encoder-lib-invals enc) lib-rev: (object-state-revision (graph-tape-encoder-lib-state enc)) tape-rev: (object-state-revision (graph-tape-encoder-tape-state enc)) policy-rev: (object-revision (graph-tape-encoder-policy enc)) cached-tapes: (hash-length (graph-tape-encoder-tape-cache enc)) cached-psos: (hash-length (graph-tape-encoder-pso-cache enc))))

(def (graph-tape-set-shortlist! (enc : graph-tape-encoder) (buf-id : :fixnum) (v-short : :fixnum)) (set! (graph-tape-encoder-shortlist-buf-id enc) buf-id) (set! (graph-tape-encoder-shortlist-len enc) (fxmax 0 v-short)))
(def (graph-tape-clear-shortlist! (enc : graph-tape-encoder)) (set! (graph-tape-encoder-shortlist-buf-id enc) -1) (set! (graph-tape-encoder-shortlist-len enc) 0))
(def (graph-tape-set-op-rewriter! (enc : graph-tape-encoder) tag fn) (set! (graph-tape-encoder-op-rewriter enc) (cons tag fn)))
(def (graph-tape-clear-op-rewriter! (enc : graph-tape-encoder)) (set! (graph-tape-encoder-op-rewriter enc) #f))
(def (graph-tape-set-post-op-hook! (enc : graph-tape-encoder) tag fn) (set! (graph-tape-encoder-post-op-hook enc) (cons tag fn)))
(def (graph-tape-clear-post-op-hook! (enc : graph-tape-encoder)) (set! (graph-tape-encoder-post-op-hook enc) #f))
(def +graph-tape-range-hooks+ (make-concurrent-table 16 eq? eq?-hash))
(def (graph-tape-set-range-submit-hook! (enc : graph-tape-encoder) fn) (concurrent-table-set! +graph-tape-range-hooks+ enc fn))
(def (graph-tape-clear-range-submit-hook! (enc : graph-tape-encoder)) (concurrent-table-delete! +graph-tape-range-hooks+ enc))
(def (graph-tape-has-range-submit-hook? (enc : graph-tape-encoder)) (if (concurrent-table-ref +graph-tape-range-hooks+ enc #f) #t #f))
(def +graph-tape-oopp-moe-hooks+ (make-concurrent-table 16 eq? eq?-hash))
(def (graph-tape-set-oopp-moe-hook! (enc : graph-tape-encoder) fn) (concurrent-table-set! +graph-tape-oopp-moe-hooks+ enc fn))
(def (graph-tape-clear-oopp-moe-hook! (enc : graph-tape-encoder)) (concurrent-table-delete! +graph-tape-oopp-moe-hooks+ enc))
(def (graph-tape-oopp-moe-hook (enc : graph-tape-encoder)) (concurrent-table-ref +graph-tape-oopp-moe-hooks+ enc #f))
(def +graph-tape-rewriter-subtags+ (make-concurrent-table 16 eq? eq?-hash)) (def (graph-tape-rewriter-subtags (enc : graph-tape-encoder)) (concurrent-table-ref +graph-tape-rewriter-subtags+ enc #f)) (def (graph-tape-set-rewriter-subtag! (enc : graph-tape-encoder) key val) (let* ((cur (concurrent-table-ref +graph-tape-rewriter-subtags+ enc '())) (nxt (let lp ((xs cur) (seen? #f) (acc '())) (if (null? xs) (reverse (if seen? acc (cons (cons key val) acc))) (if (eq? (caar xs) key) (lp (cdr xs) #t (cons (cons key val) acc)) (lp (cdr xs) seen? (cons (car xs) acc))))))) (concurrent-table-set! +graph-tape-rewriter-subtags+ enc nxt))) (def (graph-tape-clear-rewriter-subtag! (enc : graph-tape-encoder) key) (let* ((cur (concurrent-table-ref +graph-tape-rewriter-subtags+ enc #f)) (nxt (and (pair? cur) (let lp ((xs cur) (acc '())) (if (null? xs) (reverse acc) (lp (cdr xs) (if (eq? (caar xs) key) acc (cons (car xs) acc)))))))) (if (pair? nxt) (concurrent-table-set! +graph-tape-rewriter-subtags+ enc nxt) (concurrent-table-delete! +graph-tape-rewriter-subtags+ enc))))
(def (graph-tape-set-pre-submit-hook! (enc : graph-tape-encoder) tag fn) (set! (graph-tape-encoder-pre-submit-hook enc) (cons tag fn)))
(def (graph-tape-clear-pre-submit-hook! (enc : graph-tape-encoder)) (set! (graph-tape-encoder-pre-submit-hook enc) #f))
(def (graph-tape-run-pre-submit! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum)) (let ((psh (graph-tape-encoder-pre-submit-hook enc))) (when psh ((cdr psh) enc op-start op-end B pos0 run-lm? akb))))
(def (graph-tape-set-moe-rho-buf! (enc : graph-tape-encoder) (buf-id : :fixnum)) (unless (fx= (graph-tape-encoder-moe-rho-buf-id enc) buf-id) (set! (graph-tape-encoder-moe-rho-buf-id enc) buf-id) (graph-tape-invalidate-tapes! enc)))
(def (graph-tape-clear-moe-rho-buf! (enc : graph-tape-encoder)) (when (fx>= (graph-tape-encoder-moe-rho-buf-id enc) 0) (set! (graph-tape-encoder-moe-rho-buf-id enc) -1) (graph-tape-invalidate-tapes! enc)))
(def (graph-tape-set-moe-verify-count! (enc : graph-tape-encoder) (v-cnt : :fixnum) (drops-buf-id : :fixnum := -1))
  (set! (graph-tape-encoder-moe-verify-count enc) (fxmax 0 v-cnt)) (set! (graph-tape-encoder-moe-confine-buf-id enc) drops-buf-id))
(def (graph-tape-clear-moe-verify-count! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-moe-verify-count enc) 0) (set! (graph-tape-encoder-moe-confine-buf-id enc) -1))
(def (graph-tape-set-oopp-kv-hooks! (enc : graph-tape-encoder) kv-pos-fn compacted-fn attn-lidx-fn)
  (set! (graph-tape-encoder-oopp-kv-pos-fn enc) kv-pos-fn) (set! (graph-tape-encoder-oopp-compacted-fn enc) compacted-fn) (set! (graph-tape-encoder-oopp-attn-lidx-fn enc) attn-lidx-fn))
(def (graph-tape-reset-wave-cursor! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-last-E enc) 256) (set! (graph-tape-encoder-last-k enc) 8) (set! (graph-tape-encoder-last-tw-buf enc) #xFFFFFFFF)
  (set! (graph-tape-encoder-gdn-idx enc) 0) (set! (graph-tape-encoder-moe-router-seen enc) 0) (set! (graph-tape-encoder-moe-confine-seen enc) 0) (set! (graph-tape-encoder-last-glu-out-buf enc) -1) (set! (graph-tape-encoder-last-lm-nb enc) 0))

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

(def (%emit-rec! (enc : graph-tape-encoder) kind pso gx gy gz bx by bz bufs imms (indir-buf 0) (indir-off 0))
  (let ((base (%ensure-tape-slot! enc)) (u (graph-tape-encoder-tape-u8 enc)))
    (%put-u32! u base kind) (%put-u32! u (fx+ base 4) pso)
    (%put-u32! u (fx+ base 8) gx) (%put-u32! u (fx+ base 12) gy) (%put-u32! u (fx+ base 16) gz)
    (%put-u32! u (fx+ base 20) bx) (%put-u32! u (fx+ base 24) by) (%put-u32! u (fx+ base 28) bz)
    (%put-u32! u (fx+ base 32) indir-buf) (%put-u32! u (fx+ base 36) indir-off)
    (let lp ((xs bufs) (j 0))
      (if (null? xs) (u8vector-set! u (fx+ base 40) j)
        (let* ((it (car xs)) (bo (if (pair? (cddr it)) (caddr it) 0)))
          (%put-u32! u (fx+ base 44 (fx* j 4)) (cadr it))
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
(def (%emit-blit-batch! enc col src-h dst-h B stride)
  (let ((nb (fx* B stride)))
    (when (fx> nb 0)
      (tape-patch-record-batch-mul! col (fx+ (%emit-rec! enc +gpu-disp-blit-copy+ 0 nb 0 0 0 0 0 (list (list 0 src-h 0) (list 1 dst-h 0)) '()) 8) stride))))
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

;; Pure-Scheme 23-Opcode Parametric Dispatch Encoder (ZERO POO `.@` lookups per op!).
;; `gdn-ro-mode`: 0=write, 1=ro-linear, 2=ro-tree.
(def (%encode-one-op! (enc : graph-tape-encoder) (ps : dispatch-policy-snapshot)
                      (col : tape-patch-collector) (op : :u32vector)
                      (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean)
                      (active-topk : :fixnum) (expert-budget : :fixnum)
                      (gdn-ro-mode : :fixnum) (oopp-rope? #f) (oopp-router-imms #f))
  (let* ((kind (u32vector-ref op 0))
         (b0 (u32vector-ref op 1)) (b1 (u32vector-ref op 2)) (b2 (u32vector-ref op 3))
         (b3 (u32vector-ref op 4)) (b4 (u32vector-ref op 5)) (b5 (u32vector-ref op 6))
         (w0 (u32vector-ref op 9)) (w1 (u32vector-ref op 10))
         (w2 (u32vector-ref op 11)) (w3 (u32vector-ref op 12))
         (t0 (u32vector-ref op 17))
         (u0 (u32vector-ref op 25)) (u1 (u32vector-ref op 26)) (u2 (u32vector-ref op 27))
         (u3 (u32vector-ref op 28)) (u4 (u32vector-ref op 29)) (u5 (u32vector-ref op 30)) (u6 (u32vector-ref op 31))
         (f0 (u32vector-ref op 33)) (f1 (u32vector-ref op 34)) (s0 (u32vector-ref op 37))
         (mv4-max (dispatch-policy-snapshot-mv4-max ps)) (mv8-max (dispatch-policy-snapshot-mv8-max ps))
         (wb-mode (dispatch-policy-snapshot-wide-batch-mode ps))
         (spec? (dispatch-policy-snapshot-use-spec-quant? ps)) (sxh? (dispatch-policy-snapshot-use-sxhalf? ps)))
    (case kind
      ((0) ;; EMBED
       (let* ((H u0) (ns (if (> u1 0) u1 1)) (tt (if (%has-w? w0) t0 0))
              (base (%emit-th! enc (%pso enc 1 "mg_embed_gather_b") H B 1 256 1 1
                               `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%rt-slot enc 0))) `((3 ,B) (4 ,H) (5 ,tt) (6 ,ns) (7 ,f0)))))
         (tape-patch-record-batch-mul! col (fx+ base 12) 1) (tape-patch-record-batch-mul! col (fx+ base 176) 1)))
      ((1) ;; RMSNORM
       (%emit-gxb-tg! enc col (%pso enc 1 "mg_rmsnorm_b") B 256 `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1)))
                      `((3 ,u0) (4 ,f0) (5 ,(if (%has-w? w0) 1 0)))))
      ((2) ;; RMSNORM_ADD
       (%emit-gxb-tg! enc col (%pso enc 1 "mg_rmsnorm_add_b") B 256 `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1))) `((3 ,u0) (4 ,f0))))
      ((3) ;; MERGE_NORM_SCALE
       (%emit-gxb-tg! enc col (%pso enc 1 "mg_merge_norm_scale_b") B 256
                      `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w0)) (3 ,(%h-weight w1)) (4 ,(%h-scratch b2)))
                      `((5 ,u0) (6 ,f0) (7 ,(if (%has-w? w1) 1 0)))))
      ((21) ;; RESIDUAL_ADD
       (let ((base (%emit-th! enc (%pso enc 0 "mg_residual_add") (* u0 B) 1 1 256 1 1 `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1))) `((2 ,(* u0 B)) (3 ,f0)))))
         (tape-patch-record-batch-mul! col (fx+ base 8) u0) (tape-patch-record-batch-mul! col (fx+ base 176) u0)))
      ((22) ;; BROADCAST_CONCAT
       (let ((H u0) (ns (if (> u1 0) u1 1)) (ord u2) (bufs `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2)))))
         (cond
           ((= ord 2)
            (let ((base (%emit-btg! enc col (%pso enc 1 "mg_pair_concat_b") (%ceil-div (* B (+ u0 u1)) 128) 1 128 bufs `((3 ,u0) (4 ,u1) (5 ,B)) 184)))
              (tape-patch-record-batch-ceil-div! col (fx+ base 8) (+ u0 u1) 128)))
           ((and (> B 1) (%pso enc 1 "mg_broadcast_concat_b"))
            => (lambda (pid)
                 (let ((base (%emit-btg! enc col pid (%ceil-div (* B ns 2 H) 128) 1 128 bufs `((3 ,H) (4 ,ns) (5 ,ord) (6 ,B)) 188)))
                   (tape-patch-record-batch-ceil-div! col (fx+ base 8) (* ns 2 H) 128))))
           (else (%emit-th! enc (%pso enc 0 "mg_broadcast_concat") (* ns 2 H) 1 1 256 1 1 bufs `((3 ,H) (4 ,ns) (5 ,ord)))))))
      ((4) ;; LINEAR
       (let* ((N u0) (K u1) (add-y u2) (mult (if (> u3 0) u3 1)) (eff-B (* B mult))
              (tt (if (%has-w? w0) t0 0)) (rpt (if (memv tt '(2 6 8 12 13 14)) 16 4))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1))))
              (imms `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y) (7 ,tt)))
              (sp   (and spec? (not (and (> eff-B mv4-max) (eq? wb-mode 'amx))) (spec-qmm-plan tt eff-B sxh? N K)))
              (sp-p (and sp (%pso enc 1 (plan-name sp))))
              (pk16? (and sp-p (string-prefix? "mg_qmm_pk_m64_f16_" (plan-name sp))))
              (ffn-dn? (and pk16? (fx= b0 (graph-tape-encoder-last-glu-out-buf enc))
                            (fx= K (graph-tape-encoder-last-glu-n enc))
                            (not (prefill-audit-exact?)) (fx> *ffn-sparse-bps* 0))))
         (set! (graph-tape-encoder-last-glu-out-buf enc) -1)
         (when (and (> mult 1) (not (dyadic-class? mult))) (tape-patch-collector-mark-non-dyadic! col))
         (cond
           (sp-p
            (%emit-btg! enc col sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                        (if pk16? (append bufs `((7 ,(%rt-slot enc 8) 65536))) bufs)
                        (if pk16? `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y) (8 ,(if ffn-dn? *ffn-sparse-bps* 0)))
                          `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y)))
                        184 (plan-tm sp) mult))
           ((and (= tt 0) (> eff-B 1) (<= N 64) (%pso enc 1 "mg_qmm_f32_narrow_b"))
            => (lambda (pid) (%emit-btg! enc col pid (%ceil-div N 4) (%ceil-div eff-B 4) 128 bufs `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y)) 184 4 mult)))
           ((and (= tt 0) (= eff-B 1) (<= N 128) (%pso enc 1 "mg_gemv_f32_fast"))
            => (lambda (pid) (%emit-tg! enc pid N 1 1 128 1 1 bufs `((3 ,N) (4 ,K) (5 ,add-y)))))
           ((= eff-B 1) (%emit-tg! enc (%pso enc 0 (spec-gemv-b1-name tt)) (%ceil-div N rpt) 1 1 128 1 1 bufs `((3 ,N) (4 ,K) (5 ,add-y))))
           (else
            (let* ((bm16? (<= N (dispatch-policy-snapshot-amx-bm16-max-n ps))) (tm (if bm16? 16 32))
                   (pid (%pso enc 1 "mg_qmm_amx" (if bm16? 5 0) 1 tt 1 (if bm16? 1 0))))
              (%emit-btg! enc col pid (%ceil-div N 64) (%ceil-div eff-B tm) 128 bufs `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y)) 184 tm mult))))))
      ((5) ;; GLU_LINEAR
       (let* ((N u0) (K u1) (act u2) (tt (if (%has-w? w0) t0 2))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1))))
              (imms `((4 ,N) (5 ,K) (6 ,B) (7 ,act) (8 ,tt)))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-glu-plan tt B sxh? N K)))
              (sp-p (and sp (%pso enc 1 (plan-name sp))))
              (pk16? (and sp-p (string-prefix? "mg_glu_pk_m64_f16_" (plan-name sp))))
              (emit-e? (and pk16? (not run-lm?) (not (prefill-audit-exact?)) (fx> *ffn-sparse-bps* 0) (fx<= B 2048) (fx<= N 16320))))
         (when emit-e?
           (let ((zpid (%pso enc 1 "mg_oopp_zero_u32_b")) (nw (fx* (%ceil-div B 64) 256)))
             (when zpid (%emit-tg! enc zpid (%ceil-div nw 256) 1 1 256 1 1 `((0 ,(%rt-slot enc 8) 65536)) `((1 ,nw)))))
           (set! (graph-tape-encoder-last-glu-out-buf enc) b1)
           (set! (graph-tape-encoder-last-glu-n enc) N))
         (cond
           (sp-p (%emit-btg! enc col sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                             (if pk16? (append bufs `((8 ,(%rt-slot enc 8) 65536))) bufs)
                             (if pk16? `((4 ,N) (5 ,K) (6 ,B) (7 ,act) (9 ,(if emit-e? 1 0))) `((4 ,N) (5 ,K) (6 ,B) (7 ,act)))
                             184 (plan-tm sp)))
           ((and (= B 1) (memv tt '(2 8 12 13)))
            (let ((nm (case tt ((8) "mg_glu_q8_0") ((12) "mg_glu_q4_k") ((13) "mg_glu_q5_k") (else "mg_glu_q4_0"))))
              (%emit-tg! enc (%pso enc 0 nm) (%ceil-div N 16) 1 1 128 1 1 bufs `((4 ,N) (5 ,K) (6 ,act)))))
           (else (%emit-btg! enc col (%pso enc 1 "mg_glu_amx" 1 1 tt 0 0) (%ceil-div N 64) (%ceil-div B 16) 128
                             bufs `((4 ,N) (5 ,K) (6 ,B) (7 ,act)) 184 16)))))
      ((6) ;; QKV_PREP
       (let* ((rot (if (> u3 0) u3 u2)) (kv-cap u4) (qfl (if oopp-rope? (bitwise-ior u5 32) u5))
              (base (%emit-btg! enc col (%pso enc 1 "mg_qkv_prep_b") (+ u0 u1) B 256
                                `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                                  (3 ,(%h-weight w0)) (4 ,(%h-weight w1)) (5 ,(%h-weight w2))
                                  (6 ,(%h-scratch b3)) (7 ,(%h-scratch b4)) (10 ,(%rt-slot enc 1))
                                  (11 ,(%rt-slot enc 8) 16384))
                                `((8 ,u0 ,u1 ,u2 ,rot ,pos0 0 ,qfl ,f0 ,f1) (9 ,kv-cap)) 0 -1)))
         (tape-patch-record-pos! col (fx+ base 192))))
      ((7) ;; GQA_ATTN — Q-Tiled Epistemic Super32 AMX (Prefill B>=33) + Tree/CB/Decode GQA (run-lm? or B<=32)
       (let* ((ep (and (not run-lm?) (fx>= B 33) (epistemic-attn-dispatch-plan u0 u1 u2 u5 u6 B)))
              (ep-pid (and ep (%pso enc 1 (car ep)))))
         (if ep-pid
           (let* ((br (cadr ep)) (sb (caddr ep)) (lb (cadddr ep)) (rest (cddddr ep))
                  (rlo (car rest)) (rhi (cadr rest)) (eflg (caddr rest)) (thb (cadddr rest))
                  (s32-b (if (and (fx> u6 0) (fx= u5 0) (fx< b4 #x0FFFFFFF)) (%h-scratch b4) (%h-scratch b1)))
                  (epi-b (if (fx< b5 #x0FFFFFFF) (%h-scratch b5) (%rt-slot enc 3))))
             (when (and (fx> u6 0) (fx= u5 0) (fx< b4 #x0FFFFFFF))
               (let ((sp (%pso enc 1 "mg_kv_super32_summarize_b")))
                 (when sp
                   (let ((sb0 (%emit-btg! enc col sp u1 (%ceil-div B 32) 128
                                          `((0 ,(%h-scratch b1)) (1 ,s32-b))
                                          `((2 ,u1 ,u2 ,pos0 ,B ,u3 ,u6)) 188 32)))
                     (tape-patch-record-pos! col (fx+ sb0 184))))))
             (let ((ab0 (%emit-btg! enc col ep-pid u0 (%ceil-div B br) 256
                                    `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                                      (3 ,(%h-scratch b3)) (4 ,s32-b) (5 ,epi-b))
                                    `((6 ,u0 ,u1 ,u2 ,u5 ,pos0 ,B ,u3 ,u4 ,f0 ,sb ,lb ,rlo ,rhi ,eflg ,thb ,u6))
                                    196 br)))
               (tape-patch-record-pos! col (fx+ ab0 192))))
           (let* ((gsize (if (fx> u1 0) (fxquotient u0 u1) 1))
                  (rsh-m (wavefront-gqa-regshare-queries-per-tg u2))
                  (rsh  (and (wavefront-gqa-regshare-admissible? u1 gsize B u2) (fx> u1 0) (fx> rsh-m 0)
                             (case u2 ((128) (%pso enc 1 "mg_gqa_rsh_d128_b")) ((256) (%pso enc 1 "mg_gqa_rsh_d256_b")) ((512) (%pso enc 1 "mg_gqa_rsh_d512_b")) (else #f))))
                  (vgrp (and (not rsh) (wavefront-gqa-vgrp-admissible? B gsize u2) (fx> u1 0)
                             (case u2 ((128) (%pso enc 1 "mg_gqa_vgrp_d128_b")) ((256) (%pso enc 1 "mg_gqa_vgrp_d256_b")) ((512) (%pso enc 1 "mg_gqa_vgrp_d512_b")) (else #f))))
                  (abufs `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2)) (3 ,(%h-scratch b3)) (5 ,(%rt-slot enc 1))))
                  (base (cond
                          (rsh
                           (%emit-btg! enc col rsh u1 (%ceil-div (fx* gsize B) rsh-m) 256 abufs `((4 ,u0 ,u1 ,u2 ,u5 ,(+ pos0 1) ,u3 ,u4 ,f0) (6 ,(fx* gsize B))) 208 rsh-m gsize))
                          (vgrp
                           (%emit-btg! enc col vgrp u1 (%ceil-div (fx* gsize B) 8) 256 abufs `((4 ,u0 ,u1 ,u2 ,u5 ,(+ pos0 1) ,u3 ,u4 ,f0) (6 ,(fx* gsize B))) 208 8 gsize))
                          (else
                           (let ((vp (case u2 ((128) (%pso enc 1 "mg_gqa_attn_d128_b")) ((256) (%pso enc 1 "mg_gqa_attn_d256_b")) ((512) (%pso enc 1 "mg_gqa_attn_d512_b")) (else #f))))
                             (%emit-btg! enc col (or vp (%pso enc 1 "mg_gqa_attn_b")) u0 B (if vp 256 128) abufs `((4 ,u0 ,u1 ,u2 ,u5 ,(+ pos0 1) ,u3 ,u4 ,f0)) 0 -1))))))
             (tape-patch-record-pos-plus-one! col (fx+ base 192))))))
      ((8) ;; ROUTER_TOPK
       (let* ((H u0) (E u1) (K u2) (flags u3)
              (eff-k (if (and (> active-topk 0) (< active-topk K)) active-topk K))
              (log-off (bitwise-and (+ (* B H 4) 255) (bitwise-not 255)))
              (rp `(,H ,E ,K ,flags ,f0)) (mtmp (%rt-slot enc 3))
              (has-norm? (not (fx= (bitwise-and flags 1) 0)))
              (p1 (and (<= B 2) (%pso enc 1 "mg_router_proj_b1")))
              (pa (and (>= B 16) (= (bitwise-and H 31) 0) (%pso enc 1 "mg_router_proj_amx_b")))
              (hr-buf (if has-norm? mtmp (%h-scratch b0))))
         (set! (graph-tape-encoder-last-E enc) E)
         (set! (graph-tape-encoder-last-k enc) eff-k)
         (set! (graph-tape-encoder-last-tw-buf enc) b2)
         (when has-norm?
           (%emit-gxb-tg! enc col (%pso enc 1 "mg_router_norm_b") B 256
                          `((0 ,(%h-scratch b0)) (1 ,(%h-weight w1)) (2 ,mtmp 0)) `((3 . ,rp))))
         (let ((bp (cond
                     (p1
                      (%emit-btg! enc col p1 (%ceil-div E 2) B 64
                                  `((0 ,hr-buf 0) (1 ,(%h-weight w0)) (2 ,(%h-weight w3)) (3 ,mtmp ,log-off) (4 ,(%h-scratch b3)))
                                  `((5 . ,rp)) 0 -1))
                     (pa
                      (%emit-btg! enc col pa (%ceil-div E 32) (%ceil-div B 32) 128
                                  `((0 ,hr-buf 0) (1 ,(%h-weight w0)) (2 ,(%h-weight w3)) (3 ,mtmp ,log-off) (4 ,(%h-scratch b3)))
                                  `((5 . ,rp) (6 ,B)) 196 32))
                     (else
                      (%emit-btg! enc col (%pso enc 1 "mg_router_proj_b") (%ceil-div E 4) (%ceil-div B 8) 128
                                  `((0 ,hr-buf 0) (1 ,(%h-weight w0)) (2 ,(%h-weight w3)) (3 ,mtmp ,log-off) (4 ,(%h-scratch b3)))
                                  `((5 . ,rp) (6 ,B)) 196 8)))))
           (tape-patch-record-batch-align! col (fx+ bp 104) (* H 4) 256))
         (let* ((rbuf (graph-tape-encoder-moe-rho-buf-id enc))
                (opid (and oopp-router-imms (%pso enc 1 "mg_router_sel_oopp_b")))
                (mpid (and (not opid) (fx>= rbuf 0) (fx< eff-k K) (%pso enc 1 "mg_router_sel_mass_b")))
                (bs (cond
                      (opid
                       (%emit-gxb-tg! enc col opid B 32
                                      `((0 ,mtmp ,log-off) (1 ,(%h-weight w2))
                                        (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%rt-slot enc 8)))
                                      `((5 . ,rp) (6 ,eff-k . ,oopp-router-imms))))
                      (mpid
                       (let ((rst (if (fx= (graph-tape-encoder-moe-router-seen enc) 0) 1 0)))
                         (set! (graph-tape-encoder-moe-router-seen enc) (fx+ (graph-tape-encoder-moe-router-seen enc) 1))
                         (%emit-gxb-tg! enc col mpid B 32
                                        `((0 ,mtmp ,log-off) (1 ,(%h-weight w2))
                                          (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch rbuf)))
                                        `((5 . ,rp) (6 ,eff-k) (7 ,rst)))))
                      (else
                       (%emit-gxb-tg! enc col (%pso enc 1 "mg_router_sel_b") B 32
                                      `((0 ,mtmp ,log-off) (1 ,(%h-weight w2))
                                        (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)))
                                      `((4 . ,rp) (5 ,eff-k)))))))
           (tape-patch-record-batch-align! col (fx+ bs 92) (* H 4) 256))))
      ((9) ;; MOE_GU
       (let* ((H u0) (ff-e u1) (lk (graph-tape-encoder-last-k enc)) (eff-k (if (> lk 0) lk u2))
              (act u3) (le (graph-tape-encoder-last-E enc)) (E (if (> le 0) le 256))
              (split? (%has-w? w1)) (tt (if (%has-w? w0) t0 23)) (max-q (if (= B 1) 1 2))
              (vc (graph-tape-encoder-moe-verify-count enc)) (conf? (and (fx> vc 0) (fx< vc B))))
         (when (or conf? (and split? (fx= tt 23) (or (fx= B 3) (fx= B 4)))) (tape-patch-collector-mark-non-dyadic! col))
         (cond
           ((and (= B 1) (= expert-budget 0) (not split?) (= tt 2))
            (let ((f1 (%pso enc 1 "mg_moe_gu_b1_q4_0")))
              (if f1
                (%emit-tg! enc f1 (%ceil-div ff-e 4) eff-k 1 64 1 1 `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))) `((4 ,H) (5 ,ff-e) (6 ,act)))
                (%emit-tg! enc (%pso enc 0 "mg_moe_gu_fused_q4_0") (%ceil-div ff-e 16) eff-k 1 128 1 1 `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))) `((4 ,H) (5 ,ff-e) (6 ,act))))))
           ((and (not conf?) (<= B 3) (= expert-budget 0) split? (= tt 23) (%pso enc 1 "mg_moe_gu_b1_iq4xs"))
            => (lambda (fi) (%emit-btg! enc col fi (%ceil-div ff-e 4) (* B eff-k) 64 `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1)) (4 ,(%h-scratch b2))) `((5 ,H) (6 ,ff-e) (7 ,act) (8 ,eff-k)) 0 -1 eff-k)))
           ((and (= B 1) (= expert-budget 0) split? (memv tt '(8 12 13 23)))
            (%emit-tg! enc (%pso enc 0 (case tt ((8) "mg_moe_gu_split_q8_0") ((12) "mg_moe_gu_split_q4_k") ((13) "mg_moe_gu_split_q5_k") (else "mg_moe_gu_split_iq4xs"))) (%ceil-div ff-e 16) eff-k 1 128 1 1 `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1)) (4 ,(%h-scratch b2))) `((5 ,H) (6 ,ff-e) (7 ,act))))
           (else
            (let* ((bkt (%rt-slot enc 2)) (pln (%rt-slot enc 1)) (twb (%h-scratch (graph-tape-encoder-last-tw-buf enc)))
                   (cm1-nm (and spec? sxh? (not (eq? wb-mode 'amx)) (spec-moe-gu-camx-name split? tt B ff-e H)))
                   (pk16-gu? (and cm1-nm (string-prefix? "mg_moe_gu_pk_f16_" cm1-nm) (%pso enc 1 cm1-nm)))
                   (all-amx? (and pk16-gu? (not run-lm?) (fx>= B 33) (not (prefill-audit-exact?))))
                   (eb-arg   (if all-amx? (bitwise-ior expert-budget #x80000000) expert-budget)))
              (when conf?
                (let* ((cpid (%pso enc 1 "mg_moe_confine_lookahead_b"))
                       (cbuf (graph-tape-encoder-moe-confine-buf-id enc))
                       (rst  (if (fx= (graph-tape-encoder-moe-confine-seen enc) 0) 1 0)))
                  (when (and cpid (fx>= cbuf 0))
                    (set! (graph-tape-encoder-moe-confine-seen enc) (fx+ (graph-tape-encoder-moe-confine-seen enc) 1))
                    (%emit-tg! enc cpid 1 1 1 32 1 1 `((0 ,(%h-scratch b1)) (1 ,twb) (2 ,(%h-scratch cbuf)))
                               `((3 ,B) (4 ,eff-k) (5 ,E) (6 ,vc) (7 ,rst))))))
              (%emit-btg! enc col (%pso enc 1 "mg_moe_coalesce_buckets") 1 1 32
                          `((0 ,(%h-scratch b1)) (1 ,bkt) (7 ,twb) (9 ,pln))
                          `((2 ,B) (3 ,eff-k) (4 ,E) (5 ,ff-e) (6 ,H) (8 ,eb-arg)) 176)
              (when (and all-amx? (fx> *moe-dn-mass-bps* 0))
                (let ((zpid (%pso enc 1 "mg_oopp_zero_u32_b")))
                  (when zpid (%emit-tg! enc zpid 64 1 1 256 1 1 `((0 ,(%rt-slot enc 8) 98304)) '((1 16384))))))
              (do ((q (if all-amx? 1 0) (fx+ q 1))) ((fx= q max-q))
                (let* ((fast-nm  (and (= q 0) spec? (spec-moe-gu-fast-name split? tt)))
                       (fast-pid (and fast-nm (%pso enc 1 fast-nm)))
                       (cm-nm    (and (= q 1) cm1-nm))
                       (cm-pid   (and cm-nm (%pso enc 1 cm-nm)))
                       (pk-gu?   (and cm-pid (string-prefix? "mg_moe_gu_pk_" cm-nm)))
                       (f16-gu?  (and cm-pid (string-prefix? "mg_moe_gu_pk_f16_" cm-nm)))
                       (sx-nm    (and (not cm-pid) (= q 1) spec? sxh? (<= B 8) (not (eq? wb-mode 'amx)) (spec-moe-gu-sx-name split? tt)))
                       (sx-pid   (and sx-nm (%pso enc 1 sx-nm)))
                       (pid (or fast-pid cm-pid sx-pid
                                (%pso enc 1 (if split?
                                              (if (= q 0) "mg_moe_gu_c1_iq4xs" "mg_moe_gu_amx_iq4xs")
                                              (if (= q 0) "mg_moe_gu_c1_q4_0"  "mg_moe_gu_amx_q4_0")))))
                       (tg (if (or sx-pid pk-gu?) 256 128)) (ioff (cond ((= q 0) 0) (pk-gu? 48) (else 24)))
                       (em-e (if (and f16-gu? all-amx? (fx> *moe-dn-mass-bps* 0)) 1 0)))
                  (if (not split?)
                    (%emit-indir! enc pid bkt ioff tg 1 1
                                  (append `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,bkt) (3 ,(%h-scratch b2)))
                                          (if f16-gu? `((8 ,(%rt-slot enc 8) 98304)) '()))
                                  (append `((4 ,H) (5 ,ff-e) (6 ,eff-k) (7 ,act)) (if f16-gu? `((9 ,em-e)) '())))
                    (%emit-indir! enc pid bkt ioff tg 1 1
                                  (append `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,bkt) (4 ,(%h-scratch b2)))
                                          (if f16-gu? `((9 ,(%rt-slot enc 8) 98304)) '()))
                                  (append `((5 ,H) (6 ,ff-e) (7 ,eff-k) (8 ,act)) (if f16-gu? `((10 ,em-e)) '())))))))))))
      ((10) ;; MOE_DOWN_ACC
       (let* ((H u0) (ff-e u1) (lk (graph-tape-encoder-last-k enc))
              (eff-k (if (> lk 0) lk u2)) (tt (if (%has-w? w0) t0 2)) (max-q (if (= B 1) 1 2))
              (vc (graph-tape-encoder-moe-verify-count enc)) (conf? (and (fx> vc 0) (fx< vc B))))
         (when (or conf? (and (fx= tt 12) (or (fx= B 3) (fx= B 4)))) (tape-patch-collector-mark-non-dyadic! col))
         (cond
           ((and (not conf?) (<= B 3) (= expert-budget 0) (= tt 12) (%pso enc 1 "mg_moe_dn_b1_q4_k"))
            => (lambda (fq4k) (%emit-btg! enc col fq4k (%ceil-div H 4) B 64 `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3))) `((5 ,H) (6 ,ff-e) (7 ,eff-k)) 0 -1)))
           ((and (= B 1) (= expert-budget 0) (= tt 2) (fx<= eff-k 8) (%pso enc 1 "mg_moe_down_b1_q4_0"))
            => (lambda (fd) (%emit-tg! enc fd (%ceil-div H 4) 1 1 256 1 1 `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3))) `((5 ,H) (6 ,ff-e) (7 ,eff-k)))))
           ((and (= B 1) (= expert-budget 0) (memv tt '(2 8 12 13 14)))
            (%emit-tg! enc (%pso enc 0 (case tt ((8) "mg_moe_down_q8_0") ((12) "mg_moe_down_q4_k") ((13) "mg_moe_down_q5_k") ((14) "mg_moe_down_q6_k") (else "mg_moe_down_q4_0")))
                       (%ceil-div H 16) 1 1 128 1 1
                       `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                       `((5 ,H) (6 ,ff-e) (7 ,eff-k))))
           (else
            (let* ((bkt (%rt-slot enc 2)) (mtmp (%rt-slot enc 3))
                   (cm1-nm (and spec? sxh? (not (eq? wb-mode 'amx)) (spec-moe-dn-camx-name tt B H ff-e)))
                   (f16-dn? (and cm1-nm (string-prefix? "mg_moe_dn_pk_f16_" cm1-nm) (%pso enc 1 cm1-nm)))
                   (all-amx? (and f16-dn? (not run-lm?) (fx>= B 33) (not (prefill-audit-exact?)))))
              (do ((q (if all-amx? 1 0) (fx+ q 1))) ((fx= q max-q))
                (let* ((fast-nm  (and (= q 0) spec? (spec-moe-dn-fast-name tt)))
                       (fast-pid (and fast-nm (%pso enc 1 fast-nm)))
                       (cm-nm    (and (= q 1) cm1-nm))
                       (cm-pid   (and cm-nm (%pso enc 1 cm-nm)))
                       (pk-dn?   (and cm-pid (string-prefix? "mg_moe_dn_pk_" cm-nm)))
                       (pk16-dn? (and cm-pid (string-prefix? "mg_moe_dn_pk_f16_" cm-nm)))
                       (sx-nm    (and (not cm-pid) (= q 1) spec? sxh? (<= B 8) (not (eq? wb-mode 'amx)) (spec-moe-dn-sx-name tt)))
                       (sx-pid   (and sx-nm (%pso enc 1 sx-nm)))
                       (pid (or fast-pid cm-pid sx-pid (%pso enc 1 (if (= q 0) "mg_moe_dn_c1" "mg_moe_dn_amx") (+ 3 q) 1 tt 0 0)))
                       (tg (if (or sx-pid pk-dn?) 256 128)) (ioff (if (= q 0) 12 36))
                       (mbps (if (and pk16-dn? all-amx?) *moe-dn-mass-bps* 0)))
                  (%emit-indir! enc pid bkt ioff tg 1 1
                                (append `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,bkt) (3 ,mtmp))
                                        (if pk16-dn? `((7 ,(%rt-slot enc 8) 98304)) '()))
                                (append `((4 ,H) (5 ,ff-e) (6 ,eff-k)) (if pk16-dn? `((8 ,mbps)) '())))))
              (let* ((red-h? (and f16-dn? (%pso enc 1 "mg_moe_down_reduce_h")))
                     (br (%emit-th! enc (or red-h? (%pso enc 1 "mg_moe_down_reduce"))
                                    (if red-h? (%ceil-div H 4) H) B 1 256 1 1
                                    `((0 ,mtmp) (1 ,(%h-scratch b2)) (2 ,(%h-scratch b3)))
                                    `((3 ,H) (4 ,eff-k) (5 ,B)))))
                (tape-patch-record-batch-mul! col (fx+ br 12) 1)
                (tape-patch-record-batch-mul! col (fx+ br 184) 1)))))))
      ((11) ;; SHEXP_DOWN_ADD
       (let* ((tt (if (%has-w? w0) t0 8))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-shexp-down-plan tt B sxh? u0 u1)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           (sp-p (%emit-btg! enc col sp-p (%ceil-div u0 (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                             bufs `((4 ,u0) (5 ,u1) (6 ,B)) 184 (plan-tm sp)))
           ((and (= B 1) (memv tt '(8 13 14)))
            (%emit-tg! enc (%pso enc 0 (case tt ((13) "mg_shexp_down_add_q5_k") ((14) "mg_shexp_down_add_q6_k") (else "mg_shexp_down_add_q8_0")))
                       (%ceil-div u0 16) 1 1 128 1 1 bufs `((4 ,u0) (5 ,u1))))
           ((and (<= B mv4-max) (%pso enc 1 "mg_shexp_down_add_sb_tt"))
            (%emit-btg! enc col (%pso enc 1 "mg_shexp_down_add_sb_tt") (%ceil-div u0 16) 1 128 bufs `((4 ,u0) (5 ,u1) (6 ,B) (7 ,tt)) 184))
           ((= tt 8) (%emit-btg! enc col (%pso enc 1 "mg_shexp_down_add_b_q8_0") (%ceil-div u0 64) (%ceil-div B 32) 128 bufs `((4 ,u0) (5 ,u1) (6 ,B)) 184 32))
           (else (%emit-btg! enc col (%pso enc 1 "mg_shexp_down_add_b_tt") (%ceil-div u0 64) (%ceil-div B 32) 128 bufs `((4 ,u0) (5 ,u1) (6 ,B) (7 ,tt)) 184 32)))))
      ((12) ;; HC_GROUP_RMSNORM
       (%emit-btg! enc col (%pso enc 1 "mg_hc_group_rmsnorm_b") u1 B 256
                   `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1)))
                   `((3 ,u0) (4 ,u1) (5 ,f0)) 0 -1))
      ((13) ;; HC_DOWN_INJECT
       (let* ((N u0) (CH u1) (LR u2) (tt (if (%has-w? w0) t0 8))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-hc-down-plan tt B sxh? N CH)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           ((and (= B 1) (= tt 13))
            (%emit-tg! enc (%pso enc 0 "mg_hc_down_inject_q5_k") (%ceil-div N 4) 1 1 128 1 1
                       bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,f0))))
           (sp-p (%emit-btg! enc col sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                             bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0)) 188 (plan-tm sp)))
           ((and (<= B mv4-max) (= tt 8) (%pso enc 1 "mg_hc_down_sb_q8_0"))
            (%emit-btg! enc col (%pso enc 1 "mg_hc_down_sb_q8_0") (%ceil-div N 16) 1 128 bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0)) 188))
           ((and (<= B mv4-max) (%pso enc 1 "mg_hc_down_sb_tt"))
            (%emit-btg! enc col (%pso enc 1 "mg_hc_down_sb_tt") (%ceil-div N 16) 1 128 bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0) (9 ,tt)) 188))
           ((= tt 8) (%emit-btg! enc col (%pso enc 1 "mg_hc_down_inject_b_q8_0") (%ceil-div N 16) (%ceil-div B 16) 128 bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0)) 188 16))
           (else (%emit-btg! enc col (%pso enc 1 "mg_hc_down_inject_b_tt") (%ceil-div N 16) (%ceil-div B 16) 128 bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0) (9 ,tt)) 188 16)))))
      ((14) ;; HC_UP_MIX
       (let* ((H u0) (LR u1) (ns u2) (tt (if (%has-w? w0) t0 14))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-hc-up-plan tt B sxh? H LR)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           (sp-p (%emit-btg! enc col sp-p (%ceil-div H (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                             bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B)) 188 (plan-tm sp)))
           ((and (<= B mv4-max) (%pso enc 1 "mg_hc_up_mix_sb"))
            (%emit-btg! enc col (%pso enc 1 "mg_hc_up_mix_sb") (%ceil-div H 16) 1 128
                        bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B) (8 ,tt)) 188))
           (else (%emit-btg! enc col (%pso enc 1 "mg_hc_up_mix_b") (%ceil-div H 64) (%ceil-div B 32) 128
                             bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B) (8 ,tt)) 188 32)))))
      ((15) ;; HC_POST_INJECT
       (let ((base (%emit-th! enc (%pso enc 1 "mg_hc_post_inject_b") u0 B 1 256 1 1
                              `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))) `((3 ,u0) (4 ,u1) (5 ,B)))))
         (tape-patch-record-batch-mul! col (fx+ base 12) 1) (tape-patch-record-batch-mul! col (fx+ base 184) 1)))
      ((16) ;; PLE_GATE_CONV
       (let ((p-prep (and (fx>= B 32) (%pso enc 1 "mg_ple_gate_prep_b")))
             (p-fir  (and (fx>= B 32) (%pso enc 1 "mg_ple_conv_fir_b")))
             (p-com  (and (fx>= B 32) (%pso enc 1 "mg_ple_conv_hist_commit_b"))))
         (if (and p-prep p-fir p-com)
           (begin
             (%emit-btg! enc col p-prep u1 B 256
                         `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                           (3 ,(%h-weight w0)) (4 ,(%h-weight w1)) (5 ,(%h-weight w2)))
                         `((6 ,u0) (7 ,u1) (8 ,B) (9 ,f0)) 184 -1)
             (let ((bfir (%emit-btg! enc col p-fir u1 B 256
                                     `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w3)) (3 ,(%h-scratch b3)))
                                     `((4 ,u0) (5 ,pos0) (6 ,u1) (7 ,u2) (8 ,B) (9 ,(u32vector-ref op 20))) 192 -1)))
               (tape-patch-record-pos! col (fx+ bfir 180)))
             (let ((bcom (%emit-btg! enc col p-com u1 1 256
                                     `((0 ,(%h-scratch b1)) (1 ,(%h-scratch b3)))
                                     `((2 ,u0) (3 ,pos0) (4 ,u1) (5 ,u2) (6 ,B)) 192 0)))
               (tape-patch-record-pos! col (fx+ bcom 180))))
           (let ((base (%emit-btg! enc col (%pso enc 1 "mg_ple_gate_and_conv_b") u1 1 256
                                   `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                                     (3 ,(%h-weight w0)) (4 ,(%h-weight w1)) (5 ,(%h-weight w2)) (6 ,(%h-weight w3)) (7 ,(%h-scratch b3)))
                                   `((8 ,u0) (9 ,pos0) (10 ,u1) (11 ,u2) (12 ,B) (13 ,f0) (14 ,(u32vector-ref op 20))) 192)))
             (tape-patch-record-pos! col (fx+ base 180))))))
      ((17) ;; GDN_CONV_SILU (`ro-flag`: 0=write, 1=ro-linear, 3=ro-tree)
       (let* ((ro-flag (cond ((= gdn-ro-mode 2) 3) ((= gdn-ro-mode 1) 1) (else 0)))
              (base (%emit-th! enc (%pso enc 1 "mg_gdn_conv1d_silu_b") u0 1 1 256 1 1
                               `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w0)) (6 ,(%rt-slot enc 1)))
                               `((3 ,u0) (4 ,(quotient s0 4)) (5 ,B) (7 ,ro-flag)))))
         (tape-patch-record-batch-mul! col (fx+ base 184) 1)))
      ((18) ;; GDN_L2NORM_QK
       (%emit-btg! enc col (%pso enc 1 "mg_gdn_l2norm_qk_b") (* 2 u0) B 128
                   `((0 ,(%h-scratch b0))) `((1 ,u0) (2 ,u1) (3 ,(quotient s0 4)) (4 ,f0)) 0 -1))
      ((19) ;; GDN_RECURRENCE (`gate_act`: bit1=ro, bit2=tree-wy)
       (let* ((nk u0) (nv u1) (dk u2)
              (ro-ok? (and (<= B (dispatch-policy-snapshot-gdn-readonly-max-b ps)) (= dk 128)))
              (ga (cond ((and (= gdn-ro-mode 2) ro-ok?) (bitwise-ior u3 6)) ((and (= gdn-ro-mode 1) ro-ok?) (bitwise-ior u3 2)) (else u3)))
              (wide? (= dk (dispatch-policy-snapshot-gdn-wide-tg-dk ps)))
              (b1-pid   (and (= B 1) (= gdn-ro-mode 0) (= dk 128) (%pso enc 1 "mg_gdn_recurrence_b1")))
              (nlin-pid (and (fp-gdn-narrow-linear-admissible? B gdn-ro-mode dk) (%pso enc 1 "mg_gdn_recurrence_narrow_b")))
              (ntre-pid (and (> B 1) (<= B 8) (= gdn-ro-mode 2) ro-ok? (%pso enc 1 "mg_gdn_recurrence_tree_narrow_b")))
              (c16-pid  (and wide? (= gdn-ro-mode 0) (>= B 32) (%pso enc 1 "mg_gdn_recurrence_c16_b")))
              (bufs `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w0)) (3 ,(%h-weight w1))
                      (4 ,(%h-weight w2)) (5 ,(%h-scratch b2)) (6 ,(%h-scratch b3)))))
         (cond
           (b1-pid   (%emit-tg! enc b1-pid nv 1 1 512 1 1 bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,ga) (11 ,f0))))
           (nlin-pid (%emit-btg! enc col nlin-pid nv 1 512 bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0)) 188))
           (ntre-pid (%emit-btg! enc col ntre-pid nv 1 512 (append bufs `((13 ,(%rt-slot enc 1)))) `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0)) 188))
           (c16-pid
             (%emit-btg! enc col c16-pid nv 4 256
                         (append bufs `((13 ,(%rt-slot enc 1)))) `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0)) 188)
             (%emit-btg! enc col (%pso enc 1 "mg_gdn_rmsnorm_gate_b") nv B 128
                         `((0 ,(%h-scratch b0)) (1 ,(%h-weight w2)) (2 ,(%h-scratch b3))) `((3 ,nk) (4 ,nv) (5 ,ga) (6 ,f0)) 0 -1))
           (else
             (%emit-btg! enc col (%pso enc 1 "mg_gdn_recurrence_b") nv (if wide? 2 1) (if wide? 512 128)
                         (append bufs `((13 ,(%rt-slot enc 1)))) `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0)) 188)
             (when wide? (%emit-btg! enc col (%pso enc 1 "mg_gdn_rmsnorm_gate_b") nv B 128
                                     `((0 ,(%h-scratch b0)) (1 ,(%h-weight w2)) (2 ,(%h-scratch b3))) `((3 ,nk) (4 ,nv) (5 ,ga) (6 ,f0)) 0 -1))))))
      ((20) ;; LM_HEAD_ARGMAX (`FP-1a` rule: zero-waste tail-only row slice `[lm-off .. B-1]`)
       (set! (graph-tape-encoder-last-lm-nb enc) 0)
       (when run-lm?
         (let* ((V u0) (H u1) (tt (if (%has-w? w0) t0 14))
                (lm-off (fp-lmhead-row-offset B)) (lmB (fx- B lm-off)) (x-off (fx* lm-off H 4)) (o-off (fx* lm-off 4))
                (_nd    (when (fx> lm-off 0) (tape-patch-collector-mark-non-dyadic! col)))
                (sl-buf (graph-tape-encoder-shortlist-buf-id enc)) (sl-len (graph-tape-encoder-shortlist-len enc))
                (sl-amx-pid (and (lmhead-shortlist-amx-admissible?
                                   (dispatch-policy-snapshot-enable-shortlist? ps) sl-buf sl-len V tt H lmB)
                                 (%pso enc 1 (if (fx= tt 14)
                                               "mg_lmhead_shortlist_r1_pk_v8_f16_q6_k"
                                               "mg_lmhead_shortlist_r1_pk_v8_f16_q4_0"))))
                (sl-pid (and (not sl-amx-pid) (dispatch-policy-snapshot-enable-shortlist? ps) (>= sl-buf 0) (> sl-len 0) (<= sl-len V) (%pso enc 1 "mg_lmhead_shortlist")))
                (red-bufs `((0 ,(%h-scratch b2)) (1 ,(%h-scratch b3)) (2 ,(%h-scratch b4) ,o-off) (3 ,(%h-scratch b5) ,o-off)))
                (emit-red! (lambda (nb b1?)
                             (set! (graph-tape-encoder-last-lm-nb enc) nb)
                             (if b1? (%emit-tg! enc (%pso enc 0 "mg_argmax_reduce") 1 1 1 256 1 1 red-bufs `((4 ,nb)))
                               (%emit-gxb-tg! enc col (%pso enc 1 "mg_argmax_reduce_b") lmB 256 red-bufs `((4 ,nb))))))
                (std-bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch b2)) (3 ,(%h-scratch b3))))
                (lm-sp   (and spec? (<= lmB (dispatch-policy-snapshot-lm-spec-max-batch ps))
                              (not (and (> lmB mv4-max) (eq? wb-mode 'amx)))
                              (let ((p (spec-lmhead-q6k-plan tt lmB sxh? V H)))
                                (and p (not (and (= tt 2) (>= lmB 3) (string-prefix? "mg_lmhead_spec_" (plan-name p)))) p))))
                (lm-sp-p (and lm-sp (%pso enc 1 (plan-name lm-sp)))))
           (cond
             (sl-amx-pid (let ((nb (%ceil-div sl-len 64)))
                           (%emit-btg! enc col sl-amx-pid nb (%ceil-div lmB 8) 256
                                       `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch sl-buf)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                                       `((5 ,sl-len) (6 ,H) (7 ,lmB) (8 ,f0) (9 ,nb)) 184 8) (emit-red! nb #f)))
             (sl-pid (let ((nb (%ceil-div sl-len 16)))
                       (%emit-btg! enc col sl-pid nb (%ceil-div lmB 4) 128
                                   `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch sl-buf)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                                   `((5 ,sl-len) (6 ,V) (7 ,H) (8 ,lmB) (9 ,f0) (10 ,nb) (11 ,tt)) 188 4) (emit-red! nb #f)))
             (lm-sp-p (let ((nb (%ceil-div V (plan-rpt lm-sp))))
                        (%emit-btg! enc col lm-sp-p nb (plan-gy lm-sp) (plan-tg lm-sp) std-bufs `((4 ,V) (5 ,H) (6 ,lmB) (7 ,f0) (8 ,nb)) 184 (plan-tm lm-sp)) (emit-red! nb #f)))
             ((= lmB 1) (let ((nb (%ceil-div V 16)))
                          (%emit-tg! enc (%pso enc 0 "mg_lmhead_project") nb 1 1 128 1 1
                                     `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                                     `((5 ,V) (6 ,H) (7 ,tt) (8 ,f0) (9 0))) (emit-red! nb #t)))
             ((and (= tt 14) (dispatch-policy-snapshot-lm-q6k-nr2? ps) (<= lmB mv8-max) (%pso enc 1 "mg_lmhead_q6k_nr2"))
              => (lambda (pid) (let ((nb (%ceil-div V 8))) (%emit-btg! enc col pid nb 1 128 std-bufs `((4 ,V) (5 ,H) (6 ,lmB) (7 ,f0) (8 ,nb)) 184) (emit-red! nb #f))))
             (else
              (let* ((nb (%ceil-div V 64)) (bm16? (<= lmB (dispatch-policy-snapshot-lm-amx-bm16-max-b ps))) (tm (if bm16? 16 32))
                     (pid (%pso enc 1 "mg_lmhead_amx" (if bm16? 6 2) 1 tt 1 (if bm16? 1 0))))
                (%emit-btg! enc col pid nb (%ceil-div lmB tm) 128 std-bufs `((4 ,V) (5 ,H) (6 ,lmB) (7 ,f0) (8 ,nb)) 184 tm)
                (emit-red! nb #f)))))))
      (else (void)))))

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
             ;; Layer-0 PLE (`op k=16`) prepends 1 logical `pos0` patch ahead of the `na` attention `qkv_prep` ops.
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

;; Direct single-CB OOPP wave emission primitives for `oopp-wave-planner.ss`.
(def (graph-tape-begin-oopp-wave! (enc : graph-tape-encoder))
  (%sync-poo-caches! enc) (set! (graph-tape-encoder-tape-len enc) 0)
  (tape-patch-collector-reset! (graph-tape-encoder-patch-col enc)) (graph-tape-reset-wave-cursor! enc))
(def (graph-tape-emit-oopp-tg! (enc : graph-tape-encoder) fn-name gx gy bx bufs-spec imms)
  (let ((pid (%pso enc 1 fn-name))
        (bufs (map (lambda (s)
                     (let ((slot (car s)) (kind (cadr s)) (id (caddr s)) (off (if (pair? (cdddr s)) (cadddr s) 0)))
                       (list slot (case kind ((scratch) (%h-scratch id)) ((weight) (%h-weight id))
                                        ((rt) (%rt-slot enc id)) (else +gpu-buf-none+)) off)))
                   bufs-spec)))
    (when pid (%emit-tg! enc pid gx gy 1 bx 1 1 bufs imms))))
(def (graph-tape-encode-oopp-op! (enc : graph-tape-encoder) (op-i : :fixnum)
                                 (B : :fixnum) (pos0 : :fixnum) (oopp-rope? #f) (router-imms #f))
  (let* ((op (%get-op enc op-i))
         (ph (graph-tape-encoder-post-op-hook enc)))
    (%encode-one-op! enc (graph-tape-encoder-policy-snap enc) (graph-tape-encoder-patch-col enc)
                     op B pos0 #f 0 0 0 oopp-rope? router-imms)
    (when ph
      ((cdr ph) op-i op B
                (lambda (pso gx gy gz bx by bz bufs imms . _extra) (%emit-tg! enc pso gx gy gz bx by bz bufs imms))
                (lambda () (void))))))
(def (graph-tape-encode-oopp-rmsnorm-override! (enc : graph-tape-encoder) (op-i : :fixnum) (src-buf : :fixnum) (B : :fixnum))
  (let ((op (%get-op enc op-i)))
    (%emit-tg! enc (%pso enc 1 "mg_rmsnorm_b") B 1 1 256 1 1
               `((0 ,(%h-scratch src-buf)) (1 ,(%h-weight (u32vector-ref op 9))) (2 ,(%h-scratch (u32vector-ref op 2))))
               `((3 ,(u32vector-ref op 25)) (4 ,(u32vector-ref op 33)) (5 ,(if (%has-w? (u32vector-ref op 9)) 1 0))))))
(def (graph-tape-append-raw-tape! (enc : graph-tape-encoder) (src : :u8vector) (nd : :fixnum))
  (when (fx> nd 0) (let* ((len (graph-tape-encoder-tape-len enc)) (need (fx+ len nd))) (when (fx> need (graph-tape-encoder-tape-cap enc)) (let* ((nc (let lp ((c (graph-tape-encoder-tape-cap enc))) (if (fx>= c need) c (lp (fx* c 2))))) (nu (make-u8vector (fx* nc +gpu-disp-bytes+) 0))) (subu8vector-move! (graph-tape-encoder-tape-u8 enc) 0 (fx* len +gpu-disp-bytes+) nu 0) (set! (graph-tape-encoder-tape-u8 enc) nu) (set! (graph-tape-encoder-tape-cap enc) nc))) (subu8vector-move! src 0 (fx* nd +gpu-disp-bytes+) (graph-tape-encoder-tape-u8 enc) (fx* len +gpu-disp-bytes+)) (set! (graph-tape-encoder-tape-len enc) need))))
(def (graph-tape-submit-oopp-wave! (enc : graph-tape-encoder))
  ((graph-tape-encoder-submit-tape-fn enc) (graph-tape-encoder-tape-u8 enc) (graph-tape-encoder-tape-len enc) 0))

;; Encode ops `[op-start, op-end)` into `enc`'s reusable 256B-aligned POD tape.
(def (graph-tape-encode-range! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
                               (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum))
  (let* ((ws (graph-tape-encoder-ws4 enc)) (_ ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-rec? (not (fx= (u32vector-ref ws 0) 0))) (gdn-ro-mode (u32vector-ref ws 1))
         (n-recur-gdn (u32vector-ref ws 2)) (has-ple-snap? (not (fx= (u32vector-ref ws 3) 0)))
         (active-topk (bitwise-and akb #xFF)) (expert-budget (bitwise-and (arithmetic-shift akb -8) #xFF))
         (nops (graph-tape-encoder-n-ops enc)) (ps (graph-tape-encoder-policy-snap enc))
         (col (graph-tape-encoder-patch-col enc)) (comp? (%enc-oopp-compacted? enc))
         (lkv (and comp? (let ((fn (graph-tape-encoder-oopp-kv-pos-fn enc))) (and fn (fn)))))
         (alidx (and comp? (let ((fn (graph-tape-encoder-oopp-attn-lidx-fn enc))) (and fn (fn)))))
         (qkv-i 0) (att-i 0))
    (set! (graph-tape-encoder-tape-len enc) 0) (set! (graph-tape-encoder-active-topk enc) active-topk) (tape-patch-collector-reset! col)
    (unless (policy-snapshot-dyadic-compatible? ps) (tape-patch-collector-mark-non-dyadic! col))
    (when (fx= op-start 0)
      (graph-tape-reset-wave-cursor! enc)
      (cond ((fx> gdn-ro-mode 0) (when has-ple-snap? (%emit-snap-rec! enc #t)))
            (save-rec? (%emit-snap-rec! enc #f))))
    (let ((rw-fn   (let ((rw (graph-tape-encoder-op-rewriter enc))) (and rw (cdr rw))))
          (post-fn (let ((ph (graph-tape-encoder-post-op-hook enc))) (and ph (cdr ph))))
          (emit-t  (lambda (pso gx gy gz bx by bz bufs imms . bp) (let ((base (%emit-tg! enc pso gx gy gz bx by bz bufs imms))) (when (pair? bp) (tape-patch-record-batch-ceil-div! col (fx+ base 8) (car bp) (cadr bp)) (tape-patch-record-batch-mul! col (fx+ base (caddr bp)) 1)) base)))
          (ndy!    (lambda () (tape-patch-collector-mark-non-dyadic! col))))
      (let lp ((i op-start))
        (when (fx< i op-end)
          (let* ((op   (%get-op enc i))
                 (k0   (u32vector-ref op 0))
                 (lm-ok? (or (not (fx= k0 20))
                             (and run-lm?
                                  (not (and (dispatch-policy-snapshot-enable-shortlist? ps)
                                            (fx>= (graph-tape-encoder-shortlist-buf-id enc) 0)
                                            (fx> (graph-tape-encoder-shortlist-len enc) 0)))))))
            (when save-rec?
              (cond
                ((and (fx= k0 16) has-ple-snap?)
                 (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op 1)) (%rt-vec-slot enc 6 0) B (u32vector-ref op 37))
                 (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op 2)) (%rt-vec-slot enc 6 1) B (u32vector-ref op 38))
                 (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op 3)) (%rt-vec-slot enc 6 2) B (u32vector-ref op 39)))
                ((fx= k0 17)
                 (let ((gi (let glp ((j 0) (c 0)) (if (fx>= j i) c (glp (fx+ j 1) (if (fx= (u32vector-ref (%get-op enc j) 0) 17) (fx+ c 1) c))))))
                   (when (fx< gi n-recur-gdn)
                     (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op 1)) (%rt-vec-slot enc 4 gi) B (u32vector-ref op 37))
                     (when (fx< (fx+ i 2) nops)
                       (let ((op2 (%get-op enc (fx+ i 2))))
                         (when (fx= (u32vector-ref op2 0) 19)
                           (%emit-blit-batch! enc col (%h-scratch (u32vector-ref op2 2)) (%rt-vec-slot enc 5 gi) B (u32vector-ref op2 38))))))))))
            (let* ((b-rev0 (tape-patch-collector-batch-rev col))
                   (rw-n (if (and rw-fn lm-ok?) (rw-fn i op B emit-t (fx- op-end i)) 0)))
              (if (fx> rw-n 0)
                (begin
                  ;; Fail-closed default: mark non-dyadic ONLY if the `op-rewriter` did NOT
                  ;; register explicit batch patches (`B > 1` dyadic-safe rewriters such as
                  ;; `CertifiedSuper32` + `CertifiedMimoSplitK` stay 100% dyadic tape-cached!).
                  (when (and (fx> B 1) (eq? (tape-patch-collector-batch-rev col) b-rev0))
                    (ndy!))
                  (when post-fn
                    (do ((j i (fx+ j 1))) ((fx>= j (fx+ i rw-n)))
                      (post-fn j (%get-op enc j) B emit-t ndy!)))
                  (lp (fx+ i rw-n)))
                (let* ((eff-pos (cond
                                  ((and comp? lkv alidx (fx= k0 6) (fx< qkv-i (vector-length alidx)))
                                   (let ((p (u32vector-ref lkv (vector-ref alidx qkv-i)))) (set! qkv-i (fx+ qkv-i 1)) p))
                                  ((and comp? lkv alidx (fx= k0 7) (fx< att-i (vector-length alidx)))
                                   (let ((p (u32vector-ref lkv (vector-ref alidx att-i)))) (set! att-i (fx+ att-i 1)) p))
                                  (else pos0))))
                  (%encode-one-op! enc ps col op B eff-pos run-lm? active-topk expert-budget gdn-ro-mode comp?)
                  (when post-fn (post-fn i op B emit-t ndy!))
                  (lp (fx+ i 1)))))))))
    (graph-tape-encoder-tape-len enc)))

(def (graph-tape-compile-or-patch-range! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
                                         (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean) (akb : :fixnum))
  (%sync-poo-caches! enc)
  (let* ((ws (graph-tape-encoder-ws4 enc)) (_ ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-r (u32vector-ref ws 0)) (gdn-ro (u32vector-ref ws 1))
         (ps (graph-tape-encoder-policy-snap enc)) (comp? (%enc-oopp-compacted? enc)))
    (if (not (dispatch-policy-snapshot-enable-tape-cache? ps))
      (let ((nd (graph-tape-encode-range! enc op-start op-end B pos0 run-lm? akb)))
        (values (graph-tape-encoder-tape-u8 enc) nd save-r))
      (begin
        (when (fx= op-start 0) (graph-tape-reset-wave-cursor! enc))
        (let* ((b-cls  (if (and (fx>= B 1) (fx<= B +uwc-max-hardware-batch+)) (dyadic-batch-class B) B))
               ;; Shortlist buffer/length ONLY affect op 20 (`LM_HEAD_ARGMAX`) when `run-lm? = #t`;
               ;; masking them on body sub-ranges (`run-lm? = #f`) eliminates 30-40 spurious misses
               ;; across every shortlist transition.
               (sl-b   (if run-lm? (graph-tape-encoder-shortlist-buf-id enc) -1))
               (sl-l   (if run-lm? (graph-tape-encoder-shortlist-len enc) 0))
               (tokb   (%rt-slot enc 0)) (mtmp (%rt-slot enc 3)) (gdn0 (if (fx= op-start 0) 0 (graph-tape-encoder-gdn-idx enc)))
               (rh-b   (graph-tape-encoder-moe-rho-buf-id enc))
               (vc-tag (let ((vc (graph-tape-encoder-moe-verify-count enc)))
                         (if (and (fx> vc 0) (fx< vc B)) (cons vc (graph-tape-encoder-moe-confine-buf-id enc)) #f)))
               (rw-tag (let ((rw (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc)) (st (concurrent-table-ref +graph-tape-rewriter-subtags+ enc #f)))
                         (and (or rw ph st) (if st (vector (and rw (car rw)) (and ph (car ph)) st) (cons (and rw (car rw)) (and ph (car ph)))))))
               (lm-tag (if run-lm? (fp-lmhead-row-offset B) 0))
               (dkey   (list 'dyadic op-start op-end b-cls run-lm? akb sl-b sl-l save-r gdn-ro tokb mtmp gdn0 rh-b vc-tag rw-tag (prefill-audit-exact?) comp? lm-tag))
               (ekey   (list 'exact  op-start op-end B     run-lm? akb sl-b sl-l save-r gdn-ro tokb mtmp gdn0 rh-b vc-tag rw-tag (prefill-audit-exact?) comp? lm-tag))
               (ht     (graph-tape-encoder-tape-cache enc)) (hit (or (hash-get ht dkey) (hash-get ht ekey))))
          (if hit
            (begin
              (set! (graph-tape-encoder-cache-hits enc) (fx+ (graph-tape-encoder-cache-hits enc) 1))
              (apply-tape-template-patches! hit pos0 B)
              (when comp?
                (%enc-patch-oopp-kv-pos! enc (compiled-tape-template-tape-u8 hit)
                                         (compiled-tape-template-pos0-offs hit)
                                         (compiled-tape-template-pos0p1-offs hit)))
              (set! (graph-tape-encoder-last-E enc) (compiled-tape-template-end-E hit))
              (set! (graph-tape-encoder-last-k enc) (compiled-tape-template-end-k hit))
              (set! (graph-tape-encoder-last-tw-buf enc) (compiled-tape-template-end-tw-buf hit))
              (set! (graph-tape-encoder-gdn-idx enc) (compiled-tape-template-end-gdn hit))
              (when (fx> (compiled-tape-template-end-lm-nb hit) 0)
                (set! (graph-tape-encoder-last-lm-nb enc) (compiled-tape-template-end-lm-nb hit)))
              (values (compiled-tape-template-tape-u8 hit) (compiled-tape-template-n-dispatches hit) save-r))
            (let* ((nd (graph-tape-encode-range! enc op-start op-end B pos0 run-lm? akb))
                   (nb (fx* nd +gpu-disp-bytes+)) (cp (make-u8vector nb 0)))
              (set! (graph-tape-encoder-cache-misses enc) (fx+ (graph-tape-encoder-cache-misses enc) 1))
              (subu8vector-move! (graph-tape-encoder-tape-u8 enc) 0 nb cp 0)
              (let-values (((p0-vec p1-vec bt-vec non-dyadic?)
                            (tape-patch-collector-freeze (graph-tape-encoder-patch-col enc))))
                (let ((tpl (make-compiled-tape-template
                             cp nd p0-vec p1-vec bt-vec B
                             (graph-tape-encoder-last-E enc) (graph-tape-encoder-last-k enc)
                             (graph-tape-encoder-last-tw-buf enc) (graph-tape-encoder-gdn-idx enc)
                             (graph-tape-encoder-last-lm-nb enc))))
                  (let ((max-tc (:- (.@ (graph-tape-encoder-policy enc) tape-cache-max-entries) :fixnum)))
                    (when (dispatch-residency-tape-cache-evict? (hash-length ht) max-tc)
                      (hash-clear! ht) (.call (default-dispatch-residency-governor) record-tape-eviction!)))
                  (hash-put! ht (if non-dyadic? ekey dkey) tpl)
                  (values cp nd save-r))))))))))

(def (graph-tape-submit-range-raw! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum) (run-lmhead : :fixnum) (akb : :fixnum))
  (let-values (((tape nd save-r) (graph-tape-compile-or-patch-range! enc op-start op-end B pos0 (not (fx= run-lmhead 0)) akb)))
    ((graph-tape-encoder-submit-tape-fn enc) tape nd (if (and (not (fx= save-r 0)) (fx= op-end (graph-tape-encoder-n-ops enc))) 1 0))))
(def (graph-tape-submit-range! (enc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum) (run-lmhead : :fixnum) (akb : :fixnum))
  (let ((lm? (not (fx= run-lmhead 0))) (rh (concurrent-table-ref +graph-tape-range-hooks+ enc #f)))
    (graph-tape-run-pre-submit! enc op-start op-end B pos0 lm? akb)
    (if rh (rh enc op-start op-end B pos0 run-lmhead akb) (graph-tape-submit-range-raw! enc op-start op-end B pos0 run-lmhead akb))))
