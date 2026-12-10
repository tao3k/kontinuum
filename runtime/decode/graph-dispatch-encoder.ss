;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme 6-Backend-Agnostic GPU Dispatch-Tape Encoder (`blind-device-tape-actuator`).
;;; ZERO Metal/CUDA/C-FFI imports: packs 256B `kont_gpu_dispatch_t` POD records driven
;;; by POO `DispatchPolicy.` (`graph-dispatch-spec.ss` specialized zero-spill M=1..8).

(import (only-in :clan/poo/object .def .o .@ .+ .call object-revision object-%state)
        (only-in :clan/poo/object/state
                 make-object-state object-state-revision
                 depend-on-state! invalidate-state!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        (only-in :tao3k/kontinuum/runtime/residency/dispatch-residency-governor
                 DefaultDispatchPolicy.
                 dispatch-residency-tape-cache-evict?
                 derive-adaptive-dispatch-policy
                 default-dispatch-residency-governor)
        "graph-dispatch-spec.ss")

(export
  +gpu-disp-bytes+ +gpu-disp-tg+ +gpu-disp-threads+ +gpu-disp-indirect+
  +gpu-disp-blit-copy+ +gpu-disp-blit-zero+
  +gpu-buf-scratch+ +gpu-buf-weight+ +gpu-buf-none+
  +gpu-op-meta-u32s+
  DispatchPolicy. (struct-out graph-tape-encoder)
  new-graph-tape-encoder graph-tape-set-policy! graph-tape-adapt-residency!
  graph-tape-invalidate-library! graph-tape-invalidate-tapes! graph-tape-cache-stats
  graph-tape-set-shortlist! graph-tape-clear-shortlist! graph-tape-reset-wave-cursor!
  graph-tape-encode-range! graph-tape-submit-range!)

(def +gpu-disp-bytes+ 256)
(def +gpu-disp-tg+ 0) (def +gpu-disp-threads+ 1) (def +gpu-disp-indirect+ 2)
(def +gpu-disp-blit-copy+ 3) (def +gpu-disp-blit-zero+ 4)
(def +gpu-buf-scratch+ #x00000000) (def +gpu-buf-weight+ #x10000000) (def +gpu-buf-none+ #x0FFFFFFF)
(def +gpu-op-meta-u32s+ 40)
(def DispatchPolicy. DefaultDispatchPolicy.)

(defstruct graph-tape-encoder
  (n-ops
   op-cache         ;; vector[n-ops] of u32vector[40]
   read-op-fn       ;; (idx out-u32-40) -> int
   resolve-pso-fn   ;; (lib-slot fn-name spec-kind has-tt tt has-b64 b64) -> pso-id (<0 if absent)
   submit-tape-fn   ;; (tape-u8 n-dispatches mark-recur-saved) -> ticket
   wave-state-fn    ;; (out-u32-4) -> int
   pso-cache        ;; hash-table key -> pso-id (or #f if unavailable)
   tape-u8          ;; reusable u8vector (multiple of 256 bytes)
   tape-cap         ;; capacity in dispatch records
   tape-len         ;; current dispatch count
   tape-cache       ;; hash-table key -> (vector u8 nd pos0-offs pos0p1-offs end-E end-k end-tw end-gdn)
   pos0-patches     ;; temp list of byte offsets storing `pos0` during tape compile
   pos0p1-patches   ;; temp list of byte offsets storing `pos0+1` during tape compile
   policy           ;; POO DispatchPolicy.
   ;; Native `clan/poo/object/state` transitive invalidation (`lib-state` -> `tape-state`).
   lib-state tape-state policy-anchor seen-lib-rev seen-tape-rev seen-policy-rev
   cache-hits cache-misses policy-invals lib-invals
   last-E last-k last-tw-buf gdn-idx ws4
   shortlist-buf-id shortlist-len runtime-bufs-fn)
  transparent: #t
  id: tao3k/kontinuum#graph-tape-encoder)

(def (new-graph-tape-encoder n-ops read-op-fn resolve-pso-fn submit-tape-fn wave-state-fn
                             (policy DispatchPolicy.) (runtime-bufs-fn #f))
  (let* ((init-cap (fxmax 64 (fx* (fxmax 1 n-ops) 4)))
         (lst (make-object-state))
         (tst (make-object-state))
         (p-anc (.+ policy (.o)))
         (p-rev (fx+ (object-revision policy) (object-revision p-anc))))
    ;; Register genuine POO transitive invalidation edge: shader library -> compiled tapes!
    (depend-on-state! lst 'compiled-tapes tst)
    ;; Touch one slot on `p-anc` so POO registers `policy -> p-anc` weak-key dependent edge.
    (.@ p-anc mv4-max-batch)
    (make-graph-tape-encoder
      n-ops
      (make-vector n-ops #f)
      read-op-fn resolve-pso-fn submit-tape-fn wave-state-fn
      (make-hash-table)
      (make-u8vector (fx* init-cap +gpu-disp-bytes+) 0)
      init-cap 0
      (make-hash-table) '() '()
      policy
      lst tst p-anc
      (object-state-revision lst)
      (object-state-revision tst)
      p-rev
      0 0 0 0
      256 8 #xFFFFFFFF 0
      (make-u32vector 4 0)
      -1 0 runtime-bufs-fn)))

;; Single fixnum-comparison POO revision barrier (~50 ns, zero heap alloc on hit!).
(def (%sync-poo-caches! (enc : graph-tape-encoder))
  (let* ((lrev (object-state-revision (graph-tape-encoder-lib-state enc)))
         (trev (object-state-revision (graph-tape-encoder-tape-state enc)))
         (pol  (graph-tape-encoder-policy enc))
         (panc (graph-tape-encoder-policy-anchor enc))
         (prev (fx+ (object-revision pol) (object-revision panc))))
    (unless (fx= lrev (graph-tape-encoder-seen-lib-rev enc))
      (hash-clear! (graph-tape-encoder-pso-cache enc))
      (hash-clear! (graph-tape-encoder-tape-cache enc))
      (set! (graph-tape-encoder-seen-lib-rev enc) lrev)
      (set! (graph-tape-encoder-seen-tape-rev enc) trev)
      (set! (graph-tape-encoder-seen-policy-rev enc) prev)
      (set! (graph-tape-encoder-lib-invals enc) (fx+ (graph-tape-encoder-lib-invals enc) 1)))
    (unless (and (fx= trev (graph-tape-encoder-seen-tape-rev enc))
                 (fx= prev (graph-tape-encoder-seen-policy-rev enc)))
      (hash-clear! (graph-tape-encoder-tape-cache enc))
      (set! (graph-tape-encoder-seen-tape-rev enc) trev)
      (set! (graph-tape-encoder-seen-policy-rev enc) prev)
      (set! (graph-tape-encoder-policy-invals enc) (fx+ (graph-tape-encoder-policy-invals enc) 1)))))

;; Transitively invalidate BOTH PSOs and derived compiled tapes via POO `invalidate-state!`.
(def (graph-tape-invalidate-library! (enc : graph-tape-encoder))
  (invalidate-state! 'shader-library (graph-tape-encoder-lib-state enc)
                     (lambda (_o _s) (void)) (lambda (_o) (void)))
  (%sync-poo-caches! enc))

;; Invalidate only compiled tapes via POO `invalidate-state!` (retains resolved PSOs).
(def (graph-tape-invalidate-tapes! (enc : graph-tape-encoder))
  (invalidate-state! 'compiled-tapes (graph-tape-encoder-tape-state enc)
                     (lambda (_o _s) (void)) (lambda (_o) (void)))
  (%sync-poo-caches! enc))

;; Hot-swap `DispatchPolicy.` prototype, re-anchoring POO descendant & invalidating tapes.
(def (graph-tape-set-policy! (enc : graph-tape-encoder) new-policy)
  (let ((p-anc (.+ new-policy (.o))))
    (.@ p-anc mv4-max-batch)
    (set! (graph-tape-encoder-policy enc) new-policy)
    (set! (graph-tape-encoder-policy-anchor enc) p-anc)
    (graph-tape-invalidate-tapes! enc)))

;; RT-158: Smooth residency-adaptive POO policy swap with automatic tape invalidation.
(def (graph-tape-adapt-residency! (enc : graph-tape-encoder) base-policy
                                  (admitted? : :boolean) (pressure-level : :fixnum))
  (let ((eff (derive-adaptive-dispatch-policy base-policy admitted? pressure-level)))
    (unless (eq? eff (graph-tape-encoder-policy enc))
      (.call (default-dispatch-residency-governor) record-policy-adapt!)
      (graph-tape-set-policy! enc eff))
    eff))

(def (graph-tape-cache-stats (enc : graph-tape-encoder))
  (.o hits:                 (graph-tape-encoder-cache-hits enc)
      misses:               (graph-tape-encoder-cache-misses enc)
      policy-invalidations: (graph-tape-encoder-policy-invals enc)
      lib-invalidations:    (graph-tape-encoder-lib-invals enc)
      lib-rev:              (object-state-revision (graph-tape-encoder-lib-state enc))
      tape-rev:             (object-state-revision (graph-tape-encoder-tape-state enc))
      policy-rev:           (object-revision (graph-tape-encoder-policy enc))
      cached-tapes:         (hash-length (graph-tape-encoder-tape-cache enc))
      cached-psos:          (hash-length (graph-tape-encoder-pso-cache enc))))

(def (graph-tape-set-shortlist! (enc : graph-tape-encoder) (buf-id : :fixnum) (v-short : :fixnum))
  (set! (graph-tape-encoder-shortlist-buf-id enc) buf-id)
  (set! (graph-tape-encoder-shortlist-len enc) (fxmax 0 v-short)))
(def (graph-tape-clear-shortlist! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-shortlist-buf-id enc) -1)
  (set! (graph-tape-encoder-shortlist-len enc) 0))
(def (graph-tape-reset-wave-cursor! (enc : graph-tape-encoder))
  (set! (graph-tape-encoder-last-E enc) 256) (set! (graph-tape-encoder-last-k enc) 8)
  (set! (graph-tape-encoder-last-tw-buf enc) #xFFFFFFFF) (set! (graph-tape-encoder-gdn-idx enc) 0))

;; Little-endian flat POD tape writer (delegated to `Std.Ops`).
(def (%put-u32! (u : :u8vector) (off : :fixnum) v) (u8-put-u32-le! u off v))

(def (%ensure-tape-slot! (enc : graph-tape-encoder))
  (let ((len (graph-tape-encoder-tape-len enc))
        (cap (graph-tape-encoder-tape-cap enc)))
    (when (fx>= len cap)
      (let* ((ncap (fx* cap 2))
             (nu   (make-u8vector (fx* ncap +gpu-disp-bytes+) 0))
             (old  (graph-tape-encoder-tape-u8 enc)))
        (subu8vector-move! old 0 (fx* len +gpu-disp-bytes+) nu 0)
        (set! (graph-tape-encoder-tape-u8 enc) nu)
        (set! (graph-tape-encoder-tape-cap enc) ncap)))
    (let* ((u (graph-tape-encoder-tape-u8 enc))
           (base (fxarithmetic-shift-left len 8)))
      (set! (graph-tape-encoder-tape-len enc) (fx+ len 1))
      ;; Zero header/counts (44 bytes + slot metadata)
      (do ((i 0 (fx+ i 1))) ((fx= i 44)) (u8vector-set! u (fx+ base i) 0))
      base)))

(def (%h-scratch bid) (if (and (integer? bid) (>= bid 0) (< bid #x0FFFFFFF)) (bitwise-ior +gpu-buf-scratch+ bid) +gpu-buf-none+))
(def (%h-weight wid)  (if (and (integer? wid) (>= wid 0) (< wid #x0FFFFFFF)) (bitwise-ior +gpu-buf-weight+ wid) +gpu-buf-none+))

(def (%rt-bufs enc)
  (let ((fn (graph-tape-encoder-runtime-bufs-fn enc)))
    (and fn (fn))))

(def (%rt-slot enc idx)
  (let ((rb (%rt-bufs enc)))
    (if rb (%h-scratch (vector-ref rb idx)) +gpu-buf-none+)))

(def (%rt-vec-slot enc vidx idx)
  (let ((rb (%rt-bufs enc)))
    (if rb
      (let ((v (vector-ref rb vidx)))
        (if (and (vector? v) (< idx (vector-length v))) (%h-scratch (vector-ref v idx)) +gpu-buf-none+))
      +gpu-buf-none+)))

(def (%emit-rec! (enc : graph-tape-encoder) kind pso gx gy gz bx by bz bufs imms
                 (indir-buf 0) (indir-off 0))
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
          (lp (cdr xs) (fx+ j 1) (fx+ io nb)))))))

(def (%emit-tg! enc pso gx gy gz bx by bz bufs imms) (%emit-rec! enc +gpu-disp-tg+ pso gx gy gz bx by bz bufs imms))
(def (%emit-th! enc pso gx gy gz bx by bz bufs imms) (%emit-rec! enc +gpu-disp-threads+ pso gx gy gz bx by bz bufs imms))
(def (%emit-indir! enc pso ibuf ioff bx by bz bufs imms) (%emit-rec! enc +gpu-disp-indirect+ pso 0 0 0 bx by bz bufs imms ibuf ioff))
(def (%emit-blit! enc src-h dst-h nbytes)
  (when (> nbytes 0) (%emit-rec! enc +gpu-disp-blit-copy+ 0 nbytes 0 0 0 0 0 (list (list 0 src-h 0) (list 1 dst-h 0)) '())))

(def (%emit-snap-rec! enc gdn-readonly?)
  (let ((rb (%rt-bufs enc)))
    (when rb
      (for-each
        (lambda (entry)
          (unless (and gdn-readonly? (vector-ref entry 2))
            (%emit-rec! enc +gpu-disp-blit-copy+ 0 0 0 0 0 0 0
                        (list (list 0 (%h-scratch (vector-ref entry 0)) 0)
                              (list 1 (%h-scratch (vector-ref entry 1)) 0)) '())))
        (vector-ref rb 7)))))

(def (%get-op (enc : graph-tape-encoder) (i : :fixnum))
  (let ((c (graph-tape-encoder-op-cache enc)))
    (or (vector-ref c i)
        (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
          ((graph-tape-encoder-read-op-fn enc) i v)
          (vector-set! c i v)
          v))))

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

;; Pure-Scheme 23-Opcode Dispatch Encoder (`gdn-ro-mode`: 0=write, 1=ro-linear, 2=ro-tree).
(def (%encode-one-op! (enc : graph-tape-encoder) (op : :u32vector)
                      (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean)
                      (active-topk : :fixnum) (expert-budget : :fixnum)
                      (gdn-ro-mode : :fixnum))
  (let* ((pol  (graph-tape-encoder-policy enc))
         (kind (u32vector-ref op 0))
         (b0 (u32vector-ref op 1)) (b1 (u32vector-ref op 2)) (b2 (u32vector-ref op 3))
         (b3 (u32vector-ref op 4)) (b4 (u32vector-ref op 5)) (b5 (u32vector-ref op 6))
         (w0 (u32vector-ref op 9)) (w1 (u32vector-ref op 10))
         (w2 (u32vector-ref op 11)) (w3 (u32vector-ref op 12))
         (t0 (u32vector-ref op 17))
         (u0 (u32vector-ref op 25)) (u1 (u32vector-ref op 26)) (u2 (u32vector-ref op 27))
         (u3 (u32vector-ref op 28)) (u4 (u32vector-ref op 29)) (u5 (u32vector-ref op 30))
         (f0 (u32vector-ref op 33)) (f1 (u32vector-ref op 34))
         (s0 (u32vector-ref op 37))
         (mv4-max (.@ pol mv4-max-batch))
         (mv8-max (.@ pol mv8-max-batch))
         (wb-mode (.@ pol wide-batch-mode))
         (lm-mode (.@ pol lm-wide-mode))
         (spec?   (.@ pol use-spec-quant-tiles?))
         (sxh?    (.@ pol use-sxhalf-tiles?)))
    (case kind
      ;; 0: EMBED
      ((0)
       (let ((H u0) (ns (if (> u1 0) u1 1)) (tt (if (%has-w? w0) t0 0)))
         (%emit-th! enc (%pso enc 1 "mg_embed_gather_b") H B 1 256 1 1
                    `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%rt-slot enc 0)))
                    `((3 ,B) (4 ,H) (5 ,tt) (6 ,ns) (7 ,f0)))))
      ;; 1: RMSNORM
      ((1)
       (let ((has-w (if (%has-w? w0) 1 0)))
         (%emit-tg! enc (%pso enc 1 "mg_rmsnorm_b") B 1 1 256 1 1
                    `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1)))
                    `((3 ,u0) (4 ,f0) (5 ,has-w)))))
      ;; 2: RMSNORM_ADD
      ((2)
       (%emit-tg! enc (%pso enc 1 "mg_rmsnorm_add_b") B 1 1 256 1 1
                  `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1)))
                  `((3 ,u0) (4 ,f0))))
      ;; 3: MERGE_NORM_SCALE
      ((3)
       (let ((has-ls (if (%has-w? w1) 1 0)))
         (%emit-tg! enc (%pso enc 1 "mg_merge_norm_scale_b") B 1 1 256 1 1
                    `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1))
                      (2 ,(%h-weight w0)) (3 ,(%h-weight w1)) (4 ,(%h-scratch b2)))
                    `((5 ,u0) (6 ,f0) (7 ,has-ls)))))
      ;; 21: RESIDUAL_ADD
      ((21)
       (%emit-th! enc (%pso enc 0 "mg_residual_add") (* u0 B) 1 1 256 1 1
                  `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)))
                  `((2 ,(* u0 B)) (3 ,f0))))
      ;; 22: BROADCAST_CONCAT (MTP 4-stream concat or ord=2 2D pair-concat `[B,D0]||[B,D1]`)
      ((22)
       (let ((H u0) (ns (if (> u1 0) u1 1)) (ord u2)
             (bufs `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2)))))
         (cond
           ((= ord 2)
            (%emit-tg! enc (%pso enc 1 "mg_pair_concat_b") (%ceil-div (* B (+ u0 u1)) 128) 1 1 128 1 1
                       bufs `((3 ,u0) (4 ,u1) (5 ,B))))
           ((and (> B 1) (%pso enc 1 "mg_broadcast_concat_b"))
            => (lambda (pid)
                 (%emit-tg! enc pid (%ceil-div (* B ns 2 H) 128) 1 1 128 1 1
                            bufs `((3 ,H) (4 ,ns) (5 ,ord) (6 ,B)))))
           (else
            (%emit-th! enc (%pso enc 0 "mg_broadcast_concat") (* ns 2 H) 1 1 256 1 1
                       bufs `((3 ,H) (4 ,ns) (5 ,ord)))))))
      ;; 4: LINEAR — unified roofline tile dispatch (zero-shift / narrow MMA / sX-half / compact MMA).
      ((4)
       (let* ((N u0) (K u1) (add-y u2) (eff-B (* B (if (> u3 0) u3 1)))
              (tt (if (%has-w? w0) t0 0)) (rpt (if (memv tt '(2 8 12 13 14)) 16 4))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1))))
              (imms `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y) (7 ,tt)))
              (sp   (and spec? (not (and (> eff-B mv4-max) (eq? wb-mode 'amx))) (spec-qmm-plan tt eff-B sxh? N K)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           (sp-p
            (%emit-tg! enc sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) 1 (plan-tg sp) 1 1
                       bufs `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y))))
           ((and (= tt 0) (> eff-B 1) (<= N 64) (%pso enc 1 "mg_qmm_f32_narrow_b"))
            => (lambda (pid)
                 (%emit-tg! enc pid (%ceil-div N 4) (%ceil-div eff-B 4) 1 128 1 1
                            bufs `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y)))))
           ((and (= tt 0) (= eff-B 1) (<= N 128) (%pso enc 1 "mg_gemv_f32_fast"))
            => (lambda (pid)
                 (%emit-tg! enc pid N 1 1 128 1 1 bufs `((3 ,N) (4 ,K) (5 ,add-y)))))
           ((= eff-B 1)
            (%emit-tg! enc (%pso enc 0 (spec-gemv-b1-name tt)) (%ceil-div N rpt) 1 1 128 1 1 bufs `((3 ,N) (4 ,K) (5 ,add-y))))
           ((and (<= eff-B mv4-max) (%pso enc 1 "mg_qmm_sb"))
            => (lambda (pid) (%emit-tg! enc pid (%ceil-div N 16) 1 1 128 1 1 bufs imms)))
           ((and (eq? wb-mode 'mv8-nr1) (<= eff-B mv8-max) (memv tt '(2 8)) (%pso enc 1 "mg_qmm_mv8_nr1"))
            => (lambda (pid) (%emit-tg! enc pid (%ceil-div N 4) 1 1 128 1 1 bufs imms)))
           ((and (memq wb-mode '(mv4-2d mv8-nr1)) (<= eff-B mv8-max) (%pso enc 1 "mg_qmm_mv4_2d"))
            => (lambda (pid) (%emit-tg! enc pid (%ceil-div N 16) (%ceil-div eff-B 4) 1 128 1 1 bufs imms)))
           (else
            (let* ((bm16? (<= N (.@ pol amx-bm16-max-n)))
                   (pid (%pso enc 1 "mg_qmm_amx" (if bm16? 5 0) 1 tt 1 (if bm16? 1 0))))
              (%emit-tg! enc pid (%ceil-div N 64) (%ceil-div eff-B (if bm16? 16 32)) 1 128 1 1
                         bufs `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y))))))))
      ;; 5: GLU_LINEAR — unified roofline fused SwiGLU/GeGLU dispatch.
      ((5)
       (let* ((N u0) (K u1) (act u2) (tt (if (%has-w? w0) t0 2))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1))))
              (imms `((4 ,N) (5 ,K) (6 ,B) (7 ,act) (8 ,tt)))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-glu-plan tt B sxh? N K)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           (sp-p
            (%emit-tg! enc sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) 1 (plan-tg sp) 1 1
                       bufs `((4 ,N) (5 ,K) (6 ,B) (7 ,act))))
           ((and (= B 1) (memv tt '(2 8 12 13)))
            (let ((nm (case tt ((8) "mg_glu_q8_0") ((12) "mg_glu_q4_k") ((13) "mg_glu_q5_k") (else "mg_glu_q4_0"))))
              (%emit-tg! enc (%pso enc 0 nm) (%ceil-div N 16) 1 1 128 1 1 bufs `((4 ,N) (5 ,K) (6 ,act)))))
           ((and (<= B mv4-max) (%pso enc 1 "mg_glu_sb"))
            => (lambda (pid) (%emit-tg! enc pid (%ceil-div N 16) 1 1 128 1 1 bufs imms)))
           ((and (eq? wb-mode 'mv8-nr1) (<= B mv8-max) (memv tt '(2 8)) (%pso enc 1 "mg_glu_mv8_nr1"))
            => (lambda (pid) (%emit-tg! enc pid (%ceil-div N 4) 1 1 128 1 1 bufs imms)))
           ((and (memq wb-mode '(mv4-2d mv8-nr1)) (<= B mv8-max) (%pso enc 1 "mg_glu_mv4_2d"))
            => (lambda (pid) (%emit-tg! enc pid (%ceil-div N 16) (%ceil-div B 4) 1 128 1 1 bufs imms)))
           (else
            (%emit-tg! enc (%pso enc 1 "mg_glu_amx" 1 1 tt 0 0)
                       (%ceil-div N 64) (%ceil-div B 16) 1 128 1 1 bufs `((4 ,N) (5 ,K) (6 ,B) (7 ,act)))))))
      ;; 6: QKV_PREP — record `pos0` patch offset (word 4 of slot 8 -> base+176+16)
      ((6)
       (let ((rot (if (> u3 0) u3 u2)) (kv-cap u4)
             (rec-idx (graph-tape-encoder-tape-len enc)))
         (%emit-tg! enc (%pso enc 1 "mg_qkv_prep_b") (+ u0 u1) B 1 256 1 1
                    `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                      (3 ,(%h-weight w0)) (4 ,(%h-weight w1)) (5 ,(%h-weight w2))
                      (6 ,(%h-scratch b3)) (7 ,(%h-scratch b4)) (10 ,(%rt-slot enc 1)))
                    `((8 ,u0 ,u1 ,u2 ,rot ,pos0 0 ,u5 ,f0 ,f1) (9 ,kv-cap)))
         (set! (graph-tape-encoder-pos0-patches enc)
               (cons (fx+ (fxarithmetic-shift-left rec-idx 8) 192)
                     (graph-tape-encoder-pos0-patches enc)))))
      ;; 7: GQA_ATTN — record `pos0+1` patch offset (word 4 of slot 4 -> base+176+16)
      ((7)
       (let* ((rec-idx (graph-tape-encoder-tape-len enc))
              (vp      (case u2
                         ((128) (%pso enc 1 "mg_gqa_attn_d128_b"))
                         ((256) (%pso enc 1 "mg_gqa_attn_d256_b"))
                         ((512) (%pso enc 1 "mg_gqa_attn_d512_b"))
                         (else #f))))
         (%emit-tg! enc (or vp (%pso enc 1 "mg_gqa_attn_b")) u0 B 1 (if vp 256 128) 1 1
                    `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1))
                      (2 ,(%h-scratch b2)) (3 ,(%h-scratch b3)) (5 ,(%rt-slot enc 1)))
                    `((4 ,u0 ,u1 ,u2 0 ,(+ pos0 1) ,u3 ,u4 ,f0)))
         (set! (graph-tape-encoder-pos0p1-patches enc)
               (cons (fx+ (fxarithmetic-shift-left rec-idx 8) 192)
                     (graph-tape-encoder-pos0p1-patches enc)))))
      ;; 8: ROUTER_TOPK
      ((8)
       (let* ((H u0) (E u1) (K u2) (flags u3)
              (eff-k (if (and (> active-topk 0) (< active-topk K)) active-topk K))
              (log-off (bitwise-and (+ (* B H 4) 255) (bitwise-not 255)))
              (rp `(,H ,E ,K ,flags ,f0)) (mtmp (%rt-slot enc 3))
              (has-norm? (not (fx= (bitwise-and flags 1) 0)))
              (p1 (and (<= B 3) (%pso enc 1 "mg_router_proj_b1")))
              (hr-buf (if has-norm? mtmp (%h-scratch b0))))
         (set! (graph-tape-encoder-last-E enc) E)
         (set! (graph-tape-encoder-last-k enc) eff-k)
         (set! (graph-tape-encoder-last-tw-buf enc) b2)
         (when has-norm?
           (%emit-tg! enc (%pso enc 1 "mg_router_norm_b") B 1 1 256 1 1
                      `((0 ,(%h-scratch b0)) (1 ,(%h-weight w1)) (2 ,mtmp 0)) `((3 . ,rp))))
         (if p1
           (%emit-tg! enc p1 (%ceil-div E 2) B 1 64 1 1
                      `((0 ,hr-buf 0) (1 ,(%h-weight w0))
                        (2 ,(%h-weight w3)) (3 ,mtmp ,log-off) (4 ,(%h-scratch b3))) `((5 . ,rp)))
           (%emit-tg! enc (%pso enc 1 "mg_router_proj_b") (%ceil-div E 4) (%ceil-div B 8) 1 128 1 1
                      `((0 ,hr-buf 0) (1 ,(%h-weight w0)) (2 ,(%h-weight w3))
                        (3 ,mtmp ,log-off) (4 ,(%h-scratch b3))) `((5 . ,rp) (6 ,B))))
         (%emit-tg! enc (%pso enc 1 "mg_router_sel_b") B 1 1 32 1 1
                    `((0 ,mtmp ,log-off) (1 ,(%h-weight w2)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)))
                    `((4 . ,rp) (5 ,eff-k)))))
      ;; 9: MOE_GU (B=1 hoisted silicon-ceiling bypass when budget=0, or TG-SRAM coalesce + fast c1/amx)
      ((9)
       (let* ((H u0) (ff-e u1) (lk (graph-tape-encoder-last-k enc)) (eff-k (if (> lk 0) lk u2))
              (act u3) (le (graph-tape-encoder-last-E enc)) (E (if (> le 0) le 256))
              (split? (%has-w? w1)) (tt (if (%has-w? w0) t0 23)) (max-q (if (= B 1) 1 2)))
         (cond
           ((and (= B 1) (= expert-budget 0) (not split?) (= tt 2))
            (%emit-tg! enc (%pso enc 0 "mg_moe_gu_fused_q4_0") (%ceil-div ff-e 16) eff-k 1 128 1 1
                       `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)))
                       `((4 ,H) (5 ,ff-e) (6 ,act))))
           ((and (<= B 3) (= expert-budget 0) split? (= tt 23) (%pso enc 1 "mg_moe_gu_b1_iq4xs"))
            => (lambda (fi)
                 (%emit-tg! enc fi (%ceil-div ff-e 4) (* B eff-k) 1 64 1 1
                            `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1)) (4 ,(%h-scratch b2)))
                            `((5 ,H) (6 ,ff-e) (7 ,act) (8 ,eff-k)))))
           ((and (= B 1) (= expert-budget 0) split? (memv tt '(13 23)))
            (%emit-tg! enc (%pso enc 0 (if (= tt 13) "mg_moe_gu_split_q5_k" "mg_moe_gu_split_iq4xs"))
                       (%ceil-div ff-e 16) eff-k 1 128 1 1
                       `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1)) (4 ,(%h-scratch b2)))
                       `((5 ,H) (6 ,ff-e) (7 ,act))))
           (else
            (let ((bkt (%rt-slot enc 2)) (pln (%rt-slot enc 1)))
              (%emit-tg! enc (%pso enc 1 "mg_moe_coalesce_buckets") 1 1 1 32 1 1
                         `((0 ,(%h-scratch b1)) (1 ,bkt)
                           (7 ,(%h-scratch (graph-tape-encoder-last-tw-buf enc))) (9 ,pln))
                         `((2 ,B) (3 ,eff-k) (4 ,E) (5 ,ff-e) (6 ,H) (8 ,expert-budget)))
              (do ((q 0 (fx+ q 1))) ((fx= q max-q))
                (let* ((fast-nm  (and (= q 0) spec? (spec-moe-gu-fast-name split? tt)))
                       (fast-pid (and fast-nm (%pso enc 1 fast-nm)))
                       (cm-nm    (and (= q 1) spec? sxh? (not (eq? wb-mode 'amx)) (spec-moe-gu-camx-name split? tt B ff-e H)))
                       (cm-pid   (and cm-nm (%pso enc 1 cm-nm)))
                       (sx-nm    (and (not cm-pid) (= q 1) spec? sxh? (<= B 8) (not (eq? wb-mode 'amx)) (spec-moe-gu-sx-name split? tt)))
                       (sx-pid   (and sx-nm (%pso enc 1 sx-nm)))
                       (pid (or fast-pid
                                cm-pid sx-pid
                                (%pso enc 1 (if split?
                                              (if (= q 0) "mg_moe_gu_c1_iq4xs" "mg_moe_gu_amx_iq4xs")
                                              (if (= q 0) "mg_moe_gu_c1_q4_0"  "mg_moe_gu_amx_q4_0")))))
                       (tg (if sx-pid 256 128))
                       (ioff (if (= q 0) 0 24)))
                  (if (not split?)
                    (%emit-indir! enc pid bkt ioff tg 1 1
                                  `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,bkt) (3 ,(%h-scratch b2)))
                                  `((4 ,H) (5 ,ff-e) (6 ,eff-k) (7 ,act)))
                    (%emit-indir! enc pid bkt ioff tg 1 1
                                  `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0))
                                    (3 ,bkt) (4 ,(%h-scratch b2)))
                                  `((5 ,H) (6 ,ff-e) (7 ,eff-k) (8 ,act)))))))))))
      ;; 10: MOE_DOWN_ACC (B=1 direct bypass when budget=0, or fast c1 / sX-half 256t hot buckets)
      ((10)
       (let* ((H u0) (ff-e u1) (lk (graph-tape-encoder-last-k enc))
              (eff-k (if (> lk 0) lk u2)) (tt (if (%has-w? w0) t0 2)) (max-q (if (= B 1) 1 2)))
         (cond
           ((and (<= B 3) (= expert-budget 0) (= tt 12) (%pso enc 1 "mg_moe_dn_b1_q4_k"))
            => (lambda (fast-q4k)
                 (%emit-tg! enc fast-q4k (%ceil-div H 4) B 1 64 1 1
                            `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                            `((5 ,H) (6 ,ff-e) (7 ,eff-k)))))
           ((and (= B 1) (= expert-budget 0) (memv tt '(2 12 13)))
            (%emit-tg! enc (%pso enc 0 (case tt ((12) "mg_moe_down_q4_k") ((13) "mg_moe_down_q5_k") (else "mg_moe_down_q4_0")))
                       (%ceil-div H 16) 1 1 128 1 1
                       `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                       `((5 ,H) (6 ,ff-e) (7 ,eff-k))))
           (else
            (let ((bkt (%rt-slot enc 2)) (mtmp (%rt-slot enc 3)))
              (do ((q 0 (fx+ q 1))) ((fx= q max-q))
                (let* ((fast-nm  (and (= q 0) spec? (spec-moe-dn-fast-name tt)))
                       (fast-pid (and fast-nm (%pso enc 1 fast-nm)))
                       (cm-nm    (and (= q 1) spec? sxh? (not (eq? wb-mode 'amx)) (spec-moe-dn-camx-name tt B H ff-e)))
                       (cm-pid   (and cm-nm (%pso enc 1 cm-nm)))
                       (sx-nm    (and (not cm-pid) (= q 1) spec? sxh? (<= B 8) (not (eq? wb-mode 'amx)) (spec-moe-dn-sx-name tt)))
                       (sx-pid   (and sx-nm (%pso enc 1 sx-nm)))
                       (pid (or fast-pid
                                cm-pid sx-pid
                                (%pso enc 1 (if (= q 0) "mg_moe_dn_c1" "mg_moe_dn_amx") (+ 3 q) 1 tt 0 0)))
                       (tg (if sx-pid 256 128))
                       (ioff (if (= q 0) 12 36)))
                  (%emit-indir! enc pid bkt ioff tg 1 1
                                `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,bkt) (3 ,mtmp))
                                `((4 ,H) (5 ,ff-e) (6 ,eff-k)))))
              (%emit-th! enc (%pso enc 1 "mg_moe_down_reduce") H B 1 256 1 1
                         `((0 ,mtmp) (1 ,(%h-scratch b2)) (2 ,(%h-scratch b3)))
                         `((3 ,H) (4 ,eff-k) (5 ,B))))))))
      ;; 11: SHEXP_DOWN_ADD — B=1 direct / B=2..4 spec / B=5..16 sX-half 256t / AMX.
      ((11)
       (let* ((tt (if (%has-w? w0) t0 8))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-shexp-down-plan tt B sxh? u0 u1)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           (sp-p
            (%emit-tg! enc sp-p (%ceil-div u0 (plan-rpt sp)) (plan-gy sp) 1 (plan-tg sp) 1 1
                       bufs `((4 ,u0) (5 ,u1) (6 ,B))))
           ((and (= B 1) (memv tt '(8 13)))
            (%emit-tg! enc (%pso enc 0 (if (= tt 13) "mg_shexp_down_add_q5_k" "mg_shexp_down_add_q8_0"))
                       (%ceil-div u0 16) 1 1 128 1 1 bufs `((4 ,u0) (5 ,u1))))
           (else
            (%emit-tg! enc (%pso enc 1 "mg_shexp_down_add_b_q8_0") (%ceil-div u0 64) (%ceil-div B 32) 1 128 1 1
                       bufs `((4 ,u0) (5 ,u1) (6 ,B)))))))
      ;; 12: HC_GROUP_RMSNORM
      ((12)
       (%emit-tg! enc (%pso enc 1 "mg_hc_group_rmsnorm_b") u1 B 1 256 1 1
                  `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1)))
                  `((3 ,u0) (4 ,u1) (5 ,f0))))
      ;; 13: HC_DOWN_INJECT — unified roofline dispatch (spec / bank-free sX-half / compact MMA).
      ((13)
       (let* ((N u0) (CH u1) (LR u2) (tt (if (%has-w? w0) t0 8))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-hc-down-plan tt B sxh? N CH)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           ((and (= B 1) (= tt 13))
            (%emit-tg! enc (%pso enc 0 "mg_hc_down_inject_q5_k") (%ceil-div N 4) 1 1 128 1 1
                       bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,f0))))
           (sp-p
            (%emit-tg! enc sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) 1 (plan-tg sp) 1 1
                       bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0))))
           ((and (<= B mv4-max) (%pso enc 1 "mg_hc_down_sb_q8_0"))
            (%emit-tg! enc (%pso enc 1 "mg_hc_down_sb_q8_0") (%ceil-div N 16) 1 1 128 1 1
                       bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0))))
           (else
            (%emit-tg! enc (%pso enc 1 "mg_hc_down_inject_b_q8_0") (%ceil-div N 16) (%ceil-div B 16) 1 128 1 1
                       bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0)))))))
      ;; 14: HC_UP_MIX — unified roofline dispatch (spec / bank-free sX-half / compact MMA).
      ((14)
       (let* ((H u0) (LR u1) (ns u2) (tt (if (%has-w? w0) t0 14))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-hc-up-plan tt B sxh? H LR)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           (sp-p
            (%emit-tg! enc sp-p (%ceil-div H (plan-rpt sp)) (plan-gy sp) 1 (plan-tg sp) 1 1
                       bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B))))
           ((and (<= B mv4-max) (%pso enc 1 "mg_hc_up_mix_sb"))
            (%emit-tg! enc (%pso enc 1 "mg_hc_up_mix_sb") (%ceil-div H 16) 1 1 128 1 1
                       bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B) (8 ,tt))))
           (else
            (%emit-tg! enc (%pso enc 1 "mg_hc_up_mix_b") (%ceil-div H 64) (%ceil-div B 32) 1 128 1 1
                       bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B) (8 ,tt)))))))
      ;; 15: HC_POST_INJECT
      ((15)
       (%emit-th! enc (%pso enc 1 "mg_hc_post_inject_b") u0 B 1 256 1 1
                  `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2)))
                  `((3 ,u0) (4 ,u1) (5 ,B))))
      ;; 16: PLE_GATE_CONV — record `pos0` patch offset (slot 9 = imm offset 4 -> base+176+4)
      ((16)
       (let ((rec-idx (graph-tape-encoder-tape-len enc)))
         (%emit-tg! enc (%pso enc 1 "mg_ple_gate_and_conv_b") u1 1 1 256 1 1
                    `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                      (3 ,(%h-weight w0)) (4 ,(%h-weight w1))
                      (5 ,(%h-weight w2)) (6 ,(%h-weight w3)) (7 ,(%h-scratch b3)))
                    `((8 ,u0) (9 ,pos0) (10 ,u1) (11 ,u2) (12 ,B) (13 ,f0)))
         (set! (graph-tape-encoder-pos0-patches enc)
               (cons (fx+ (fxarithmetic-shift-left rec-idx 8) 180)
                     (graph-tape-encoder-pos0-patches enc)))))
      ;; 17: GDN_CONV_SILU (ro_flag: 0=write, 1=ro-linear, 3=ro-tree)
      ((17)
       (let ((stride-f (quotient s0 4))
             (ro-flag  (cond ((= gdn-ro-mode 2) 3) ((= gdn-ro-mode 1) 1) (else 0))))
         (%emit-th! enc (%pso enc 1 "mg_gdn_conv1d_silu_b") u0 1 1 256 1 1
                    `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w0)) (6 ,(%rt-slot enc 1)))
                    `((3 ,u0) (4 ,stride-f) (5 ,B) (7 ,ro-flag)))))
      ;; 18: GDN_L2NORM_QK
      ((18)
       (let ((stride-f (quotient s0 4)))
         (%emit-tg! enc (%pso enc 1 "mg_gdn_l2norm_qk_b") (* 2 u0) B 1 128 1 1
                    `((0 ,(%h-scratch b0))) `((1 ,u0) (2 ,u1) (3 ,stride-f) (4 ,f0)))))
      ;; 19: GDN_RECURRENCE (`gate_act`: bit1=ro, bit2=tree-wy)
      ((19)
       (let* ((nk u0) (nv u1) (dk u2)
              (ro-ok? (and (<= B (.@ pol gdn-readonly-max-b)) (= dk 128)))
              (ga (cond ((and (= gdn-ro-mode 2) ro-ok?) (bitwise-ior u3 6))
                        ((and (= gdn-ro-mode 1) ro-ok?) (bitwise-ior u3 2))
                        (else u3)))
              (tg (if (= dk (.@ pol gdn-wide-tg-dk)) 512 128))
              (b1-pid (and (= B 1) (= gdn-ro-mode 0) (= dk 128) (%pso enc 1 "mg_gdn_recurrence_b1")))
              (bufs `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w0))
                      (3 ,(%h-weight w1)) (4 ,(%h-weight w2)) (5 ,(%h-scratch b2)) (6 ,(%h-scratch b3)))))
         (if b1-pid
           (%emit-tg! enc b1-pid nv 1 1 512 1 1 bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,ga) (11 ,f0)))
           (%emit-tg! enc (%pso enc 1 "mg_gdn_recurrence_b") nv 1 1 tg 1 1
                      (append bufs `((13 ,(%rt-slot enc 1))))
                      `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0))))))
      ;; 20: LM_HEAD_ARGMAX — 2D Shortlist (B=1..64, 30x-32x!) / B=1 / mv4 / mv4-2d / AMX!
      ((20)
       (when run-lm?
         (let* ((V u0) (H u1) (tt (if (%has-w? w0) t0 14))
                (sl-buf (graph-tape-encoder-shortlist-buf-id enc))
                (sl-len (graph-tape-encoder-shortlist-len enc))
                (sl-pid (and (.@ pol enable-shortlist-lm?)
                             (>= sl-buf 0) (> sl-len 0) (<= sl-len V)
                             (%pso enc 1 "mg_lmhead_shortlist")))
                (red-bufs `((0 ,(%h-scratch b2)) (1 ,(%h-scratch b3))
                            (2 ,(%h-scratch b4)) (3 ,(%h-scratch b5))))
                (emit-red! (lambda (nb b1?)
                             (%emit-tg! enc (%pso enc (if b1? 0 1) (if b1? "mg_argmax_reduce" "mg_argmax_reduce_b"))
                                        (if b1? 1 B) 1 1 256 1 1 red-bufs `((4 ,nb)))))
                (std-bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0))
                            (2 ,(%h-scratch b2)) (3 ,(%h-scratch b3))))
                (lm-sp   (and spec? (<= B (.@ pol lm-spec-max-batch))
                              (not (and (> B mv4-max) (eq? wb-mode 'amx)))
                              (spec-lmhead-q6k-plan tt B sxh? V H)))
                (lm-sp-p (and lm-sp (%pso enc 1 (plan-name lm-sp)))))
           (cond
             (sl-pid
              (let ((nb (%ceil-div sl-len 16)))
                (%emit-tg! enc sl-pid nb (%ceil-div B 4) 1 128 1 1
                           `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch sl-buf))
                             (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                           `((5 ,sl-len) (6 ,V) (7 ,H) (8 ,B) (9 ,f0) (10 ,nb) (11 ,tt)))
                (emit-red! nb #f)))
             (lm-sp-p
              (let ((nb (%ceil-div V (plan-rpt lm-sp))))
                (%emit-tg! enc lm-sp-p nb (plan-gy lm-sp) 1 (plan-tg lm-sp) 1 1 std-bufs `((4 ,V) (5 ,H) (6 ,B) (7 ,f0) (8 ,nb)))
                (emit-red! nb #f)))
             ((= B 1)
              (let ((nb (%ceil-div V 16)))
                (%emit-tg! enc (%pso enc 0 "mg_lmhead_project") nb 1 1 128 1 1
                           `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1))
                             (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                           `((5 ,V) (6 ,H) (7 ,tt) (8 ,f0) (9 0)))
                (emit-red! nb #t)))
             ((and (<= B mv4-max) (%pso enc 1 "mg_lmhead_sb"))
              => (lambda (pid)
                   (let ((nb (%ceil-div V 16)))
                     (%emit-tg! enc pid nb 1 1 128 1 1 std-bufs `((4 ,V) (5 ,H) (6 ,B) (7 ,f0) (8 ,nb) (9 ,tt)))
                     (emit-red! nb #f))))
             ((and (= tt 14) (.@ pol lm-q6k-nr2?) (<= B mv8-max) (%pso enc 1 "mg_lmhead_q6k_nr2"))
              => (lambda (pid)
                   (let ((nb (%ceil-div V 8)))
                     (%emit-tg! enc pid nb 1 1 128 1 1 std-bufs `((4 ,V) (5 ,H) (6 ,B) (7 ,f0) (8 ,nb)))
                     (emit-red! nb #f))))
             ((and (eq? lm-mode 'mv4-2d) (<= B mv8-max) (%pso enc 1 "mg_lmhead_mv4_2d"))
              => (lambda (pid)
                   (let ((nb (%ceil-div V 16)))
                     (%emit-tg! enc pid nb (%ceil-div B 4) 1 128 1 1 std-bufs `((4 ,V) (5 ,H) (6 ,B) (7 ,f0) (8 ,nb) (9 ,tt)))
                     (emit-red! nb #f))))
             (else
              (let* ((nb (%ceil-div V 64))
                     (bm16? (<= B (.@ pol lm-amx-bm16-max-b)))
                     (tm (if bm16? 16 32))
                     (pid (%pso enc 1 "mg_lmhead_amx" (if bm16? 6 2) 1 tt 1 (if bm16? 1 0))))
                (%emit-tg! enc pid nb (%ceil-div B tm) 1 128 1 1 std-bufs `((4 ,V) (5 ,H) (6 ,B) (7 ,f0) (8 ,nb)))
                (emit-red! nb #f)))))))
      (else (void)))))

;; Encode ops `[op-start, op-end)` into `enc`'s reusable 256B-aligned POD tape.
(def (graph-tape-encode-range! (enc : graph-tape-encoder)
                               (op-start : :fixnum) (op-end : :fixnum)
                               (B : :fixnum) (pos0 : :fixnum)
                               (run-lm? : :boolean) (akb : :fixnum))
  (let* ((ws (graph-tape-encoder-ws4 enc))
         (_ ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-rec?    (not (fx= (u32vector-ref ws 0) 0)))
         (gdn-ro-mode  (u32vector-ref ws 1))
         (n-recur-gdn  (u32vector-ref ws 2))
         (has-ple-snap? (not (fx= (u32vector-ref ws 3) 0)))
         (active-topk  (bitwise-and akb #xFF))
         (expert-budget (bitwise-and (arithmetic-shift akb -8) #xFF))
         (nops         (graph-tape-encoder-n-ops enc)))
    (set! (graph-tape-encoder-tape-len enc) 0)
    (set! (graph-tape-encoder-pos0-patches enc) '())
    (set! (graph-tape-encoder-pos0p1-patches enc) '())
    (when (fx= op-start 0) (graph-tape-reset-wave-cursor! enc))
    ;; Zero-Blit Read-Only GDN (`gdn-ro-mode >= 1`): skip ALL `S_all` & `conv_state` blits; only snapshot PLE if present!
    (when (and (fx> gdn-ro-mode 0) has-ple-snap? (fx= op-start 0))
      (%emit-snap-rec! enc #t))
    (do ((i op-start (fx+ i 1))) ((fx>= i op-end))
      (let* ((op (%get-op enc i)) (k (u32vector-ref op 0)))
        (cond
          ((and save-rec? (fx= k 16) has-ple-snap?)
           (%emit-blit! enc (%h-scratch (u32vector-ref op 1)) (%rt-vec-slot enc 6 0) (* B (u32vector-ref op 37)))
           (%emit-blit! enc (%h-scratch (u32vector-ref op 2)) (%rt-vec-slot enc 6 1) (* B (u32vector-ref op 38)))
           (%emit-blit! enc (%h-scratch (u32vector-ref op 3)) (%rt-vec-slot enc 6 2) (* B (u32vector-ref op 39))))
          ((and save-rec? (fx= k 17) (fx< (graph-tape-encoder-gdn-idx enc) n-recur-gdn))
           (let ((gi (graph-tape-encoder-gdn-idx enc)))
             (%emit-blit! enc (%h-scratch (u32vector-ref op 1)) (%rt-vec-slot enc 4 gi) (* B (u32vector-ref op 37)))
             (when (fx< (fx+ i 2) nops)
               (let ((op2 (%get-op enc (fx+ i 2))))
                 (when (fx= (u32vector-ref op2 0) 19)
                   (%emit-blit! enc (%h-scratch (u32vector-ref op2 2)) (%rt-vec-slot enc 5 gi) (* B (u32vector-ref op2 38))))))
             (set! (graph-tape-encoder-gdn-idx enc) (fx+ gi 1)))))
        (%encode-one-op! enc op B pos0 run-lm? active-topk expert-budget gdn-ro-mode)))
    (graph-tape-encoder-tape-len enc)))

(def (%patch-pos-offs! (u : :u8vector) offs val)
  (let lp ((xs offs))
    (when (pair? xs)
      (%put-u32! u (car xs) val)
      (lp (cdr xs)))))

(def (graph-tape-submit-range! (enc : graph-tape-encoder)
                               (op-start : :fixnum) (op-end : :fixnum)
                               (B : :fixnum) (pos0 : :fixnum)
                               (run-lmhead : :fixnum) (akb : :fixnum))
  (%sync-poo-caches! enc)
  (let* ((ws (graph-tape-encoder-ws4 enc))
         (_ ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-r (u32vector-ref ws 0))
         (gdn-ro (u32vector-ref ws 1))
         (run-lm? (not (fx= run-lmhead 0)))
         (mark (if (and (not (fx= save-r 0)) (fx= op-end (graph-tape-encoder-n-ops enc))) 1 0))
         (pol (graph-tape-encoder-policy enc)))
    (if (not (.@ pol enable-tape-cache?))
      (let ((nd (graph-tape-encode-range! enc op-start op-end B pos0 run-lm? akb)))
        ((graph-tape-encoder-submit-tape-fn enc) (graph-tape-encoder-tape-u8 enc) nd mark))
      (begin
        (when (fx= op-start 0) (graph-tape-reset-wave-cursor! enc))
        (let* ((key (list op-start op-end B run-lm? akb
                          (graph-tape-encoder-shortlist-buf-id enc)
                          (graph-tape-encoder-shortlist-len enc)
                          save-r gdn-ro (%rt-slot enc 3)
                          (if (fx= op-start 0) 0 (graph-tape-encoder-gdn-idx enc))))
               (ht  (graph-tape-encoder-tape-cache enc))
               (hit (hash-get ht key)))
          (if hit
            ;; ~1-2 us hot path: POO revision verified, patch ONLY pos0 & pos0+1 in-place!
            (let ((u (vector-ref hit 0))
                  (nd (vector-ref hit 1)))
              (set! (graph-tape-encoder-cache-hits enc)
                    (fx+ (graph-tape-encoder-cache-hits enc) 1))
              (%patch-pos-offs! u (vector-ref hit 2) pos0)
              (%patch-pos-offs! u (vector-ref hit 3) (fx+ pos0 1))
              (set! (graph-tape-encoder-last-E enc) (vector-ref hit 4))
              (set! (graph-tape-encoder-last-k enc) (vector-ref hit 5))
              (set! (graph-tape-encoder-last-tw-buf enc) (vector-ref hit 6))
              (set! (graph-tape-encoder-gdn-idx enc) (vector-ref hit 7))
              ((graph-tape-encoder-submit-tape-fn enc) u nd mark))
            (let* ((nd (graph-tape-encode-range! enc op-start op-end B pos0 run-lm? akb))
                   (nb (fx* nd +gpu-disp-bytes+))
                   (cp (make-u8vector nb 0)))
              (set! (graph-tape-encoder-cache-misses enc)
                    (fx+ (graph-tape-encoder-cache-misses enc) 1))
              (subu8vector-move! (graph-tape-encoder-tape-u8 enc) 0 nb cp 0)
              (let ((max-tc (:- (.@ pol tape-cache-max-entries) :fixnum)))
                (when (dispatch-residency-tape-cache-evict? (hash-length ht) max-tc)
                  (hash-clear! ht)
                  (.call (default-dispatch-residency-governor) record-tape-eviction!)))
              (hash-put! ht key
                (vector cp nd
                        (graph-tape-encoder-pos0-patches enc)
                        (graph-tape-encoder-pos0p1-patches enc)
                        (graph-tape-encoder-last-E enc)
                        (graph-tape-encoder-last-k enc)
                        (graph-tape-encoder-last-tw-buf enc)
                        (graph-tape-encoder-gdn-idx enc)))
              ((graph-tape-encoder-submit-tape-fn enc) cp nd mark))))))))
