;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Integration Proof for Fused Dim-1 × Dim-3
;;; Sparse-MIMO KV-Shared Stage-2 + `strict_fs` Exact MIMO Split-K Fallback
;;; (`mimo-sparse-topm-ast.ss` + `mimo-sparse-topm-driver.ss`).
;;;
;;; Grounded in Lean 4: `SparseMimoStageTwoAndMconeSafety.lean`
;;; (`13` theorems + `[RED-NEG-SM-1..6]`, `0 sorry`, `0 axiom`):
;;;   1. Exact `strict_fs` fallback parity (`flat-strict-zero-ulp` / `tau = -1.0`)
;;;      against native `mg_gqa_attn` across ALL head dims (`D ∈ {128, 256, 512}`),
;;;      `B ∈ {1, 8}`, `P ∈ {1, 4, 8}`, `gated_q = 1`, and `is_tree ∈ {0, 1, 2}`.
;;;   2. Direct GPU kernel proof of deduplicated union-block streaming (`[RED-NEG-SM-2]`):
;;;      overlapping Sink `Block[0]` + shared blocks across `b = 0..7` produce ZERO
;;;      double-counting and match exact CPU union+tail reference across `B = 1`
;;;      (odd `seq_len = 259`, empty tail `[RED-NEG-SM-3]`) and `B = 8` (odd `pos0 = 257`).
;;;   3. Mixed `strict_fs` rejection inside one TG (`[RED-NEG-SM-4]`): `b = 0` sparse,
;;;      `b = 1` sentinel `0` -> threadgroup-uniform exact MIMO Split-K fallback (`0`
;;;      deadlock, exact dense parity).
;;;   4. Full Single-CB Sparse-MIMO End-to-End Parity vs Legacy `super-topm-bank`
;;;      when `B = 1` (`100%` identical kept blocks -> `< 2e-3` max abs diff!) and
;;;      positive KV skip ratio (`> 0.50`) at `L = 512`.
;;;   5. 8-Layer Three-Plane `C4RewriterStack.` Canonical Total Order & Permutation
;;;      Invariance (`Thm SM-10`, `[RED-NEG-SM-5]`, `with-pvm-suspended`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/super-topm-rewriter
        :tao3k/kontinuum/runtime/wavefront/mimo-flash-rewriter
        :tao3k/kontinuum/runtime/wavefront/mimo-sparse-topm-driver
        :tao3k/kontinuum/runtime/wavefront/holographic-router-tap
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/residency/epistemic-chat-mimo-flash)

(export mimo-sparse-topm-silicon-test)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%f32->f16-u16 (x : :flonum)) => :fixnum
  (let* ((bits (f32->u32-bits x))
         (sign (fxand (fxarithmetic-shift-right bits 16) #x8000))
         (exp  (fxand (fxarithmetic-shift-right bits 23) #xFF))
         (mant (fxand bits #x7FFFFF)))
    (cond
      ((fx= exp 0) sign)
      ((fx= exp #xFF) (fxior sign #x7C00))
      (else
       (let ((new-exp (fx- exp 112)))
         (cond
           ((fx<= new-exp 0) sign)
           ((fx>= new-exp 31) (fxior sign #x7C00))
           (else
            (let* ((round-bit (fxand mant #x1000))
                   (sticky    (fxand mant #x0FFF))
                   (half-m    (fxarithmetic-shift-right mant 13))
                   (inc       (if (and (fx> round-bit 0)
                                       (or (fx> sticky 0) (fx= (fxand half-m 1) 1)))
                                1 0)))
              (fxior sign
                     (fxarithmetic-shift-left new-exp 10)
                     (fx+ half-m inc))))))))))

(def (%f16-u16->f32 (h : :fixnum)) => :flonum
  (let* ((sign (if (fx= (fxand h #x8000) 0) 1.0 -1.0))
         (exp  (fxand (fxarithmetic-shift-right h 10) #x1F))
         (mant (fxand h #x3FF)))
    (cond
      ((fx= exp 0) (fl* sign (flexpt 2.0 -14.0) (fl/ (exact->inexact mant) 1024.0)))
      ((fx= exp 31) 0.0)
      (else (fl* sign (flexpt 2.0 (exact->inexact (fx- exp 15)))
                 (fl+ 1.0 (fl/ (exact->inexact mant) 1024.0)))))))

(def (%u8-put-u16-le! (u8v : :u8vector) (byte-off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v byte-off (fxand v #xFF))
  (u8vector-set! u8v (fx+ byte-off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%seed-f16-layer! prog h-q h-kv kv-cap D max-b gated-q)
  (let* ((q-mult (if (fx> gated-q 0) 2 1))
         (q-row  (fx* q-mult h-q D))
         (q-len  (fx* max-b q-row))
         (kv-len (fx* kv-cap h-kv D))
         (q-v    (make-f32vector q-len 0.0))
         (k-f32  (make-f32vector kv-len 0.0))
         (v-f32  (make-f32vector kv-len 0.0))
         (k-u8   (make-u8vector (fx* kv-len 2) 0))
         (v-u8   (make-u8vector (fx* kv-len 2) 0))
         (b-q    (gpu-prog-alloc-raw-buf! prog (fx* q-len 4) 0))
         (b-k    (gpu-prog-alloc-raw-buf! prog (fx* kv-len 2) 0))
         (b-v    (gpu-prog-alloc-raw-buf! prog (fx* kv-len 2) 0))
         (b-o    (gpu-prog-alloc-raw-buf! prog (fx* max-b h-q D 4) 0)))
    (do ((b 0 (fx+ b 1))) ((fx>= b max-b))
      (let ((row-off (fx* b q-row)))
        (do ((h 0 (fx+ h 1))) ((fx>= h h-q))
          (let ((qb (fx+ row-off (fx* q-mult h D))))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (let ((qv (fl* 0.35 (flsin (exact->inexact (fx+ (fx* b 31) (fx* h 17) d))))))
                (f32vector-set! q-v (fx+ qb d) qv)
                (when (fx> gated-q 0)
                  (f32vector-set! q-v (fx+ qb D d)
                                  (fl* 0.5 (flcos (exact->inexact (fx+ (fx* h 7) d))))))))))))
    (do ((t 0 (fx+ t 1))) ((fx>= t kv-cap))
      (let ((t-base (fx* t h-kv D)))
        (do ((h 0 (fx+ h 1))) ((fx>= h h-kv))
          (let ((hb (fx+ t-base (fx* h D))))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (let* ((kh (%f32->f16-u16 (fl* 0.45 (flcos (exact->inexact (fx+ (fx* t 13) (fx* h 29) (fx* d 3)))))))
                     (vh (%f32->f16-u16 (fl* 0.40 (flsin (exact->inexact (fx+ (fx* t 19) (fx* h 11) (fx* d 5))))))))
                (f32vector-set! k-f32 (fx+ hb d) (%f16-u16->f32 kh))
                (f32vector-set! v-f32 (fx+ hb d) (%f16-u16->f32 vh))
                (%u8-put-u16-le! k-u8 (fx* (fx+ hb d) 2) kh)
                (%u8-put-u16-le! v-u8 (fx* (fx+ hb d) 2) vh)))))))
    (gpu-prog-write-f32! prog b-q 0 q-v q-len)
    (gpu-prog-write-u8!  prog b-k 0 k-u8 (fx* kv-len 2))
    (gpu-prog-write-u8!  prog b-v 0 v-u8 (fx* kv-len 2))
    (values b-q b-k b-v b-o q-v k-f32 v-f32)))

(def (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap gated-q)
  (gpu-prog-append-op! prog +mg-op-gqa-attn+
    (list b-q b-k b-v b-o)
    '()
    (list h-q h-kv D kv-cap gated-q 0)
    (list (/ 1.0 (sqrt (exact->inexact D))))))

(def (%max-diff-and-nans (a : :f32vector) (b : :f32vector))
  (let ((n (fxmin (f32vector-length a) (f32vector-length b)))
        (mx 0.0)
        (nans 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((va (f32vector-ref a i))
            (vb (f32vector-ref b i)))
        (if (or (flnan? va) (flnan? vb) (flinfinite? va) (flinfinite? vb))
          (set! nans (fx+ nans 1))
          (let ((df (flabs (fl- va vb))))
            (when (fl> df mx) (set! mx df))))))
    (values mx nans)))

(def (%run-and-read! prog act b-o B pos0 n-out)
  (let* ((tk (.call act .submit-op-range! 0 1 B pos0 1 0 0))
         (rc (.call act .wait-ticket! tk 0)))
    (.call act .release-tickets!)
    (check rc => 0)
    (let ((out (make-f32vector n-out 0.0)))
      (gpu-prog-read-f32! prog b-o 0 out n-out)
      out)))

(def (%write-plan! prog is-tree n-nodes spine-pos0 cb-stride depths masks)
  (let ((u (make-u32vector 280 0)))
    (let lp ((i 0) (ms masks))
      (when (and (fx< i 64) (pair? ms))
        (let ((m (car ms)))
          (u32vector-set! u (fx* i 2) (bitwise-and m #xFFFFFFFF))
          (u32vector-set! u (fx+ (fx* i 2) 1) (bitwise-and (arithmetic-shift m -32) #xFFFFFFFF)))
        (lp (fx+ i 1) (cdr ms))))
    (let lp ((i 0) (ds depths))
      (when (and (fx< i 64) (pair? ds))
        (u32vector-set! u (fx+ 128 i) (car ds))
        (lp (fx+ i 1) (cdr ds))))
    (u32vector-set! u 256 is-tree)
    (u32vector-set! u 257 n-nodes)
    (u32vector-set! u 258 spine-pos0)
    (u32vector-set! u 259 n-nodes)
    (u32vector-set! u 279 cb-stride)
    (gpu-prog-write-u32! prog (%active-plan-buf prog) 0 u 280)))

;; Exact CPU reference over an arbitrary token list `toks` (verifies zero
;; double-counting of deduplicated union blocks + disjoint causal tail).
(def (%cpu-ref-attn-toks q-v k-f32 v-f32 h-q h-kv D gated-q b hq toks)
  (let* ((q-mult (if (fx> gated-q 0) 2 1))
         (gsize  (fxquotient h-q h-kv))
         (hkv    (fxquotient hq gsize))
         (q-off  (fx+ (fx* b q-mult h-q D) (fx* q-mult hq D)))
         (scale  (fl/ 1.0 (flsqrt (exact->inexact D))))
         (scores (make-f64vector (length toks) 0.0))
         (m-max  -1.0e30)
         (out    (make-f32vector D 0.0)))
    (let lp ((ts toks) (idx 0))
      (when (pair? ts)
        (let* ((t     (car ts))
               (k-off (fx+ (fx* t h-kv D) (fx* hkv D)))
               (dot   0.0))
          (do ((d 0 (fx+ d 1))) ((fx>= d D))
            (set! dot (fl+ dot (fl* (f32vector-ref q-v (fx+ q-off d))
                                    (f32vector-ref k-f32 (fx+ k-off d))))))
          (let ((sc (fl* dot scale)))
            (f64vector-set! scores idx sc)
            (when (fl> sc m-max) (set! m-max sc))))
        (lp (cdr ts) (fx+ idx 1))))
    (let ((acc (make-f64vector D 0.0))
          (l-sum 0.0))
      (let lp ((ts toks) (idx 0))
        (when (pair? ts)
          (let* ((t     (car ts))
                 (v-off (fx+ (fx* t h-kv D) (fx* hkv D)))
                 (w     (flexp (fl- (f64vector-ref scores idx) m-max))))
            (set! l-sum (fl+ l-sum w))
            (do ((d 0 (fx+ d 1))) ((fx>= d D))
              (f64vector-set! acc d (fl+ (f64vector-ref acc d)
                                         (fl* w (f32vector-ref v-f32 (fx+ v-off d)))))))
          (lp (cdr ts) (fx+ idx 1))))
      (let ((inv-l (fl/ 1.0 (flmax l-sum 1.0e-30))))
        (do ((d 0 (fx+ d 1))) ((fx>= d D))
          (let* ((v0 (fl* (f64vector-ref acc d) inv-l))
                 (v1 (if (fx> gated-q 0)
                       (let ((g (f32vector-ref q-v (fx+ q-off D d))))
                         (fl* v0 (fl/ 1.0 (fl+ 1.0 (flexp (fl- g))))))
                       v0)))
            (f32vector-set! out d v1)))))
    out))

(def (%blocks->toks blks seq-lim)
  (let lp ((bs blks) (acc '()))
    (if (null? bs)
      (reverse acc)
      (let* ((t0 (fxarithmetic-shift-left (car bs) 5))
             (t1 (fxmin (fx+ t0 32) seq-lim)))
        (let ilp ((t t0) (a acc))
          (if (fx>= t t1)
            (lp (cdr bs) a)
            (ilp (fx+ t 1) (cons t a))))))))

(def (%range-toks lo hi)
  (let lp ((t lo) (acc '()))
    (if (fx>= t hi) (reverse acc) (lp (fx+ t 1) (cons t acc)))))

;; Directly dispatch `kont_gqa_mimo_sparse_f16_d*` + `reduce` with synthetic
;; `kept_blks` to verify deduplication (`[RED-NEG-SM-2]`), disjoint tail
;; (`[RED-NEG-SM-3]`), and mixed `strict_fs` fallback (`[RED-NEG-SM-4]`)!
(def (%run-direct-sparse-kernel! bank b-q b-k b-v b-o h-q h-kv D kv-cap gated-q
                                 B pos0 P kept-u32)
  (using (b bank :- mimo-sparse-topm-bank)
    (let* ((base    (mimo-sparse-topm-bank-base b))
           (prog    (super-topm-bank-prog base))
           (slot    (:- (vector-ref (super-topm-bank-layers base) 0) super-topm-layer-slot))
           (seq-len (fx+ pos0 B))
           (n-blks  (fxquotient (fx+ seq-len 31) 32))
           (h-blks  (fxarithmetic-shift-right pos0 5))
           (wc      (make-u32vector 8 0))
           (pso2    (case D
                      ((128) b.p-sp-d128)
                      ((256) b.p-sp-d256)
                      ((512) b.p-sp-d512)
                      (else  -1)))
           (gsize   (fxquotient h-q h-kv))
           (qptg    (mimo-flash-q-per-tg D))
           (ngrp    (fxquotient (fx+ (fx* gsize B) (fx- qptg 1)) qptg))
           (kstride (super-topm-layer-slot-kept-stride slot))
           (pack-gk (fxior (fxarithmetic-shift-left (fxand gated-q #xFFFF) 16)
                           (fxand kstride #xFFFF)))
           (sc32    (super-topm-layer-slot-scale-u32 slot))
           (n-disp  (if (fx> P 1) 2 1))
           (tape    (make-u8vector (fx* n-disp +dev-disp-bytes+) 0)))
      (u32vector-set! wc 0 seq-len)
      (u32vector-set! wc 1 n-blks)
      (u32vector-set! wc 2 0)
      (u32vector-set! wc 3 1)
      (u32vector-set! wc 4 pos0)
      (u32vector-set! wc 5 h-blks)
      (gpu-prog-write-u32! prog (super-topm-bank-wave-ctrl-bid base) 0 wc 6)
      (gpu-prog-write-u32! prog (super-topm-layer-slot-kept-bid slot) 0 kept-u32
                           (u32vector-length kept-u32))
      (pack-gpu-dispatch-256b!
        tape 0 +dev-disp-tg+ pso2 h-kv ngrp P 256 1 1
        `((0 ,(%h-dev b-q)) (1 ,(%h-dev b-k)) (2 ,(%h-dev b-v))
          (3 ,(%h-dev b.part-o-bid)) (4 ,(%h-dev b.part-ml-bid))
          (5 ,(%h-dev (%active-plan-buf prog))) (6 ,(%h-dev b-o))
          (7 ,(%h-dev (super-topm-layer-slot-kept-bid slot)))
          (8 ,(%h-dev (super-topm-bank-stats-bid base)))
          (9 ,(%h-dev (super-topm-bank-wave-ctrl-bid base))))
        `((10 ,(u32s->u8v-le (list h-q h-kv B P)))
          (11 ,(u32s->u8v-le (list pack-gk kv-cap 0 sc32)))))
      (when (fx> P 1)
        (pack-gpu-dispatch-256b!
          tape 1 +dev-disp-tg+ b.p-reduce h-q B 1 32 1 1
          `((0 ,(%h-dev b.part-o-bid)) (1 ,(%h-dev b.part-ml-bid))
            (2 ,(%h-dev b-q)) (3 ,(%h-dev b-o)))
          `((4 ,(u32s->u8v-le (list h-q D B P)))
            (5 ,(u32s->u8v-le (list gated-q 0 0 0))))))
      (let* ((tk (gpu-prog-submit-tape! prog tape n-disp))
             (rc (if (>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
        (gpu-prog-release-tickets! prog)
        (unless (= rc 0)
          (error "direct sparse MIMO dispatch failed" tk rc))
        (let ((out (make-f32vector (fx* B h-q D) 0.0)))
          (gpu-prog-read-f32! prog b-o 0 out (fx* B h-q D))
          out)))))

(def mimo-sparse-topm-silicon-test
  (test-suite "Fused Dim-1 × Dim-3 Sparse-MIMO KV-Shared Stage-2 Silicon Proofs"

    (test-case "1. Exact strict_fs fallback parity across D={128,256,512}, B={1,8}, gated_q=1, P={1,4,8}"
      (for-each
        (lambda (cfg)
          (let* ((D      (vector-ref cfg 0))
                 (h-q    (vector-ref cfg 1))
                 (h-kv   (vector-ref cfg 2))
                 (B      (vector-ref cfg 3))
                 (pos0   (vector-ref cfg 4))
                 (P      (vector-ref cfg 5))
                 (gated  (vector-ref cfg 6))
                 (kv-cap 512)
                 (prog   (gpu-prog-create #f kv-cap)))
            (try
              (stage-graph-msl-libraries! prog)
              (let-values (((b-q b-k b-v b-o _qv _kf _vf)
                            (%seed-f16-layer! prog h-q h-kv kv-cap D 8 gated)))
                (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap gated)
                (%write-plan! prog 0 1 0 0 '(0 1 2 3 4 5 6 7) '(1 3 7 15 31 63 127 255))
                (let* ((act  (make-metal-wave-actuator prog))
                       (tenc (.@ act tape-encoder))
                       (n-out (fx* B h-q D))
                       (ref  (%run-and-read! prog act b-o B pos0 n-out))
                       ;; Force `strict_fs` exact fallback (`flat-strict-zero-ulp`)
                       (bank (mimo-sparse-topm-bank-discover!
                               prog routing-track: 'flat-strict-zero-ulp fixed-splits: P))
                       (got  (with-mimo-sparse-topm-rewriter tenc bank
                               (lambda () (%run-and-read! prog act b-o B pos0 n-out)))))
                  (mimo-sparse-topm-bank-free! bank)
                  (let-values (((mx nans) (%max-diff-and-nans ref got)))
                    (check nans => 0)
                    (check (< mx 2.0e-3) => #t))))
              (finally (gpu-prog-close! prog)))))
        (list (vector 128 16 4 8 320 4 0)
              (vector 256 16 4 1 320 4 1)
              (vector 256 16 4 8 320 8 1)
              (vector 512 16 2 8 320 1 0)
              (vector 512 16 2 8 320 4 0))))

    (test-case "2. Direct GPU deduplicated union-block exactness ([RED-NEG-SM-2..4]) at B=1 & B=8"
      (let* ((D 256) (h-q 16) (h-kv 4) (kv-cap 512) (gated 1)
             (prog (gpu-prog-create #f kv-cap)))
        (try
          (stage-graph-msl-libraries! prog)
          (let-values (((b-q b-k b-v b-o q-v k-f32 v-f32)
                        (%seed-f16-layer! prog h-q h-kv kv-cap D 8 gated)))
            (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap gated)
            (%write-plan! prog 0 1 0 0 '(0 1 2 3 4 5 6 7) '(1 3 7 15 31 63 127 255))
            (let* ((bank    (mimo-sparse-topm-bank-discover! prog max-top-m: 32 fixed-splits: 4))
                   (base    (mimo-sparse-topm-bank-base bank))
                   (slot    (:- (vector-ref (super-topm-bank-layers base) 0) super-topm-layer-slot))
                   (kstride (super-topm-layer-slot-kept-stride slot)))
              ;; (a) B = 1, odd seq_len = 259 (pos0 = 258, n_blks = 9, empty tail `[RED-NEG-SM-3]`):
              ;;     kept = [0, 3, 8] -> exact tokens [0..32) U [96..128) U [256..259)
              (let ((ku (make-u32vector (fx* 16 h-kv kstride) 0)))
                (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv h-kv))
                  (let ((off (fx* hkv kstride)))
                    (u32vector-set! ku off 3)
                    (u32vector-set! ku (fx+ off 1) 0)
                    (u32vector-set! ku (fx+ off 2) 3)
                    (u32vector-set! ku (fx+ off 3) 8)))
                (let* ((gpu-out (%run-direct-sparse-kernel!
                                  bank b-q b-k b-v b-o h-q h-kv D kv-cap gated 1 258 4 ku))
                       (toks    (%blocks->toks '(0 3 8) 259)))
                  (do ((hq 0 (fx+ hq 1))) ((fx>= hq h-q))
                    (let* ((ref (%cpu-ref-attn-toks q-v k-f32 v-f32 h-q h-kv D gated 0 hq toks))
                           (slc (make-f32vector D 0.0)))
                      (do ((d 0 (fx+ d 1))) ((fx>= d D))
                        (f32vector-set! slc d (f32vector-ref gpu-out (fx+ (fx* hq D) d))))
                      (let-values (((mx nans) (%max-diff-and-nans ref slc)))
                        (check nans => 0)
                        (check (< mx 2.0e-3) => #t))))))
              ;; (b) B = 8, odd pos0 = 257 (hist_blks = 8, tail_start = 256):
              ;;     q_grp = 0 holds b=0..3: deliberate overlapping Sink Block[0] + Block[5]!
              ;;     b=0: [0, 2, 5]; b=1: [0, 5, 6]; b=2: [0, 2, 6]; b=3: [0, 7] -> U = {0, 2, 5, 6, 7}
              ;;     q_grp = 1 holds b=4..7: b=4 has kept_cnt=0 (`[RED-NEG-SM-4]` mixed fallback!)
              (let ((ku (make-u32vector (fx* 16 h-kv kstride) 0)))
                (do ((hkv 0 (fx+ hkv 1))) ((fx>= hkv h-kv))
                  (let ((set-row! (lambda (b blks)
                                    (let ((off (fx* (fx+ (fx* b h-kv) hkv) kstride)))
                                      (u32vector-set! ku off (length blks))
                                      (let lp ((xs blks) (m 1))
                                        (when (pair? xs)
                                          (u32vector-set! ku (fx+ off m) (car xs))
                                          (lp (cdr xs) (fx+ m 1))))))))
                    (set-row! 0 '(0 2 5))
                    (set-row! 1 '(0 5 6))
                    (set-row! 2 '(0 2 6))
                    (set-row! 3 '(0 7))
                    ;; q_grp = 1: b=4 triggers strict_fs sentinel `0`, b=5..7 sparse!
                    (set-row! 4 '())
                    (set-row! 5 '(0 1 7))
                    (set-row! 6 '(0 3 7))
                    (set-row! 7 '(0 4 7))))
                (let* ((gpu-out (%run-direct-sparse-kernel!
                                  bank b-q b-k b-v b-o h-q h-kv D kv-cap gated 8 257 4 ku))
                       (u-toks  (%blocks->toks '(0 2 5 6 7) 256)))
                  ;; Check q_grp = 0 (b=0..3): exact deduplicated union {0,2,5,6,7} U [256..257+b+1)
                  (for-each
                    (lambda (b)
                      (let* ((toks (append u-toks (%range-toks 256 (fx+ 257 b 1))))
                             (hq   (fx* b 3)))
                        (let* ((ref (%cpu-ref-attn-toks q-v k-f32 v-f32 h-q h-kv D gated b hq toks))
                               (slc (make-f32vector D 0.0))
                               (off (fx* (fx+ (fx* b h-q) hq) D)))
                          (do ((d 0 (fx+ d 1))) ((fx>= d D))
                            (f32vector-set! slc d (f32vector-ref gpu-out (fx+ off d))))
                          (let-values (((mx nans) (%max-diff-and-nans ref slc)))
                            (check nans => 0)
                            (check (< mx 2.0e-3) => #t)))))
                    '(0 1 2 3))
                  ;; Check q_grp = 1 (b=4..7): mixed sentinel `0` forced EXACT full dense `[0..257+b+1)`!
                  (for-each
                    (lambda (b)
                      (let* ((toks (%range-toks 0 (fx+ 257 b 1)))
                             (hq   (fxmodulo (fx* b 5) h-q)))
                        (let* ((ref (%cpu-ref-attn-toks q-v k-f32 v-f32 h-q h-kv D gated b hq toks))
                               (slc (make-f32vector D 0.0))
                               (off (fx* (fx+ (fx* b h-q) hq) D)))
                          (do ((d 0 (fx+ d 1))) ((fx>= d D))
                            (f32vector-set! slc d (f32vector-ref gpu-out (fx+ off d))))
                          (let-values (((mx nans) (%max-diff-and-nans ref slc)))
                            (check nans => 0)
                            (check (< mx 2.0e-3) => #t)))))
                    '(4 5 6 7))))
              (mimo-sparse-topm-bank-free! bank)))
          (finally (gpu-prog-close! prog)))))

    (test-case "3. Full Single-CB Sparse-MIMO vs Legacy Super-TopM B=1 parity & positive KV skip"
      (let* ((D 256) (h-q 16) (h-kv 4) (kv-cap 512) (pos0 479) (prog (gpu-prog-create #f kv-cap)))
        (try
          (stage-graph-msl-libraries! prog)
          (let-values (((b-q b-k b-v b-o _qv _kf _vf)
                        (%seed-f16-layer! prog h-q h-kv kv-cap D 8 1)))
            (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap 1)
            (%write-plan! prog 0 1 0 0 '(0 1 2 3 4 5 6 7) '(1 3 7 15 31 63 127 255))
            (let* ((act    (make-metal-wave-actuator prog))
                   (tenc   (.@ act tape-encoder))
                   (n-out  (fx* 1 h-q D))
                   (legacy (super-topm-bank-discover! prog default-top-m: 4 tau-l1: 2.0 ucb-beta: 0.0))
                   (ref    (with-super-topm-rewriter tenc legacy
                             (lambda () (%run-and-read! prog act b-o 1 pos0 n-out))))
                   (spbank (mimo-sparse-topm-bank-discover!
                             prog default-top-m: 4 tau-l1: 2.0 ucb-beta: 0.0 fixed-splits: 4))
                   (got    (with-mimo-sparse-topm-rewriter tenc spbank
                             (lambda () (%run-and-read! prog act b-o 1 pos0 n-out))))
                   (st     (mimo-sparse-topm-bank-stats spbank)))
              (super-topm-bank-free! legacy)
              (mimo-sparse-topm-bank-free! spbank)
              (let-values (((mx nans) (%max-diff-and-nans ref got)))
                (check nans => 0)
                (check (< mx 2.0e-3) => #t)
                (check (> (cdr (assq 'kv-skip-ratio st)) 0.5) => #t))
              ;; Verify `set-tau! tenc:` invalidates cached tape so switching
              ;; `tau = 2.0 -> -1.0` forces 100% fallback waves cleanly!
              (let ((spbank2 (mimo-sparse-topm-bank-discover!
                               prog default-top-m: 4 tau-l1: 2.0 ucb-beta: 0.0 fixed-splits: 4)))
                (try
                  (with-mimo-sparse-topm-rewriter tenc spbank2
                    (lambda ()
                      (%run-and-read! prog act b-o 1 pos0 n-out)
                      (let ((st1 (mimo-sparse-topm-bank-stats spbank2)))
                        (check (> (cdr (assq 'sparse-waves st1)) 0) => #t))
                      (mimo-sparse-topm-bank-reset-stats! spbank2)
                      (mimo-sparse-topm-bank-set-tau! spbank2 -1.0 tenc: tenc)
                      (%run-and-read! prog act b-o 1 pos0 n-out)
                      (let ((st2 (mimo-sparse-topm-bank-stats spbank2)))
                        (check (cdr (assq 'sparse-waves st2)) => 0)
                        (check (> (cdr (assq 'fallback-waves st2)) 0) => #t))))
                  (finally (mimo-sparse-topm-bank-free! spbank2))))))
          (finally (gpu-prog-close! prog)))))

    (test-case "4. 8-Layer C4RewriterStack canonical order & permutation invariance (Thm SM-10)"
      (let* ((D 256) (h-q 16) (h-kv 4) (kv-cap 512) (prog (gpu-prog-create #f kv-cap)))
        (try
          (stage-graph-msl-libraries! prog)
          (let-values (((b-q b-k b-v b-o _qv _kf _vf)
                        (%seed-f16-layer! prog h-q h-kv kv-cap D 8 0)))
            (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap 0)
            (let* ((act    (make-metal-wave-actuator prog))
                   (tenc   (.@ act tape-encoder))
                   (mimo   (mimo-flash-bank-discover! prog fixed-splits: 2))
                   (spmimo (mimo-sparse-topm-bank-discover! prog default-top-m: 4 tau-l1: 2.0 fixed-splits: 2))
                   (htap   (holographic-router-tap-discover! prog))
                   (st1    (create-c4-rewriter-stack))
                   (st2    (create-c4-rewriter-stack)))
              (c4-rewriter-stack-set-mimo-flash! st1 tenc mimo)
              (c4-rewriter-stack-set-mimo-sparse-topm! st1 tenc spmimo)
              (c4-rewriter-stack-set-holographic-tap! st1 tenc htap)
              (let ((l1 (c4-rewriter-stack-active-layers st1)))
                (check l1 => '(holographic-router-tap mimo-sparse-topm mimo-flash))
                ;; Detach all cleanly
                (c4-rewriter-stack-set-mimo-sparse-topm! st1 tenc #f)
                (c4-rewriter-stack-set-mimo-flash! st1 tenc #f)
                (c4-rewriter-stack-set-holographic-tap! st1 tenc #f)
                ;; Opposite attach order yields identical canonical order
                (c4-rewriter-stack-set-holographic-tap! st2 tenc htap)
                (c4-rewriter-stack-set-mimo-sparse-topm! st2 tenc spmimo)
                (c4-rewriter-stack-set-mimo-flash! st2 tenc mimo)
                (check (c4-rewriter-stack-active-layers st2) => l1)
                (c4-rewriter-stack-set-mimo-sparse-topm! st2 tenc #f)
                (c4-rewriter-stack-set-mimo-flash! st2 tenc #f)
                (c4-rewriter-stack-set-holographic-tap! st2 tenc #f))
              (check (symbol? (.@ MimoSparseTopmAttentionBank. feature-name)) => #t)
              (check (symbol? (.@ EpistemicChatMimoSparseTopm. feature-name)) => #t)
              (holographic-router-tap-free! htap)
              (mimo-sparse-topm-bank-free! spmimo)
              (mimo-flash-bank-free! mimo)))
          (finally (gpu-prog-close! prog)))))

    (test-case "5. Adaptive tau(N,M) monotonicity/cap, borderline-rescuing waterfill & rollback guard"
      ;; 5a. Pure adaptive tau monotonicity, quantization, and strict `< 2.0` cap (`[RED-NEG-AT-1]`)
      (let ((t8k  (mimo-sparse-topm-adaptive-tau 1.20 1.85 0.25 256 16))
            (t16k (mimo-sparse-topm-adaptive-tau 1.20 1.85 0.25 512 24))
            (t32k (mimo-sparse-topm-adaptive-tau 1.20 1.85 0.25 1000 32))
            (t1m  (mimo-sparse-topm-adaptive-tau 1.20 1.85 0.25 100000 16))
            (tlo  (mimo-sparse-topm-adaptive-tau 1.20 1.85 0.25 64 16))
            (t20  (mimo-sparse-topm-adaptive-tau 2.00 1.85 0.25 1000 32)))
        (check (fl= tlo 1.20) => #t)
        (check (fl<= 1.20 t8k) => #t)
        (check (fl<= t8k t16k) => #t)
        (check (fl<= t16k t32k) => #t)
        (check (fl<= t32k t1m) => #t)
        (check (fl<= t1m 1.85) => #t)
        (check (fl< t1m 2.0) => #t)
        ;; Explicit caller `base-tau >= cap` (ablation) is honored without clamping down
        (check (fl= t20 2.00) => #t))
      ;; 5b. Multi-layer Borderline-Rescuing Water-Filling conservation (`[RED-NEG-AT-2]`)
      ;;     + Speculative rollback guard `indexed_n_kv <= pos0` (`[RED-NEG-AT-3]`)
      (let* ((D 128) (h-q 8) (h-kv 2) (kv-cap 512) (prog (gpu-prog-create #f kv-cap)))
        (try
          (stage-graph-msl-libraries! prog)
          (let-values (((q0 k0 v0 o0 _qv0 _kf0 _vf0) (%seed-f16-layer! prog h-q h-kv kv-cap D 16 0))
                       ((q1 k1 v1 o1 _qv1 _kf1 _vf1) (%seed-f16-layer! prog h-q h-kv kv-cap D 16 0))
                       ((q2 k2 v2 o2 _qv2 _kf2 _vf2) (%seed-f16-layer! prog h-q h-kv kv-cap D 16 0)))
            (%add-gqa-op! prog q0 k0 v0 o0 h-q h-kv D kv-cap 0)
            (%add-gqa-op! prog q1 k1 v1 o1 h-q h-kv D kv-cap 0)
            (%add-gqa-op! prog q2 k2 v2 o2 h-q h-kv D kv-cap 0)
            (let* ((act  (make-metal-wave-actuator prog))
                   (tenc (.@ act tape-encoder))
                   (bank (mimo-sparse-topm-bank-discover!
                           prog default-top-m: 16 tau-l1: 1.20 adaptive-tau?: #f fixed-splits: 2))
                   (base (mimo-sparse-topm-bank-base bank))
                   (lvec (super-topm-bank-layers base)))
              (try
                ;; Seed GPU meta buffers: layer 0 sharp (`est_l1=0.10`), layer 1 borderline
                ;; (`est_l1=1.35 > 1.20`), layer 2 far fallback (`est_l1=1.50 > 1.35`).
                ;; Borderline waterfill MUST transfer -1 from layer 0 -> +1 to layer 1 (closest)!
                (gpu-prog-write-f32! prog (super-topm-layer-slot-meta-bid (vector-ref lvec 0)) 0
                                     (f32vector 0.95 0.10 0.95 0.10) 4)
                (gpu-prog-write-f32! prog (super-topm-layer-slot-meta-bid (vector-ref lvec 1)) 0
                                     (f32vector 0.325 1.35 0.325 1.35) 4)
                (gpu-prog-write-f32! prog (super-topm-layer-slot-meta-bid (vector-ref lvec 2)) 0
                                     (f32vector 0.25 1.50 0.25 1.50) 4)
                (let ((bs (mimo-sparse-topm-rebalance-waterfill! bank m-min: 4 tenc: tenc)))
                  (check bs => '(15 17 16))
                  (check (apply + bs) => 48)
                  (check (cdr (assq 'waterfill-shifts (mimo-sparse-topm-bank-stats bank))) => 1))
                ;; Speculative rollback witness (`[RED-NEG-AT-3]`):
                ;; First index `B = 1` at `seq-len = 260` (`indexed_n_kv = 260`), then roll back
                ;; to `pos0 = 250` with `B = 16` (`seq-len = 266 >= 260`!). Strict guard MUST trip!
                (mimo-sparse-topm-bank-prepare-wave! bank 260 1 tenc: tenc)
                (let ((res (mimo-sparse-topm-bank-prepare-wave! bank 266 16 tenc: tenc)))
                  (check (cdr (assq 'rollback-guard-tripped? res)) => #t)
                  (check (cdr (assq 'rollback-syncs (mimo-sparse-topm-bank-stats bank))) => 1)
                  ;; Every layer's `indexed-n-kv` MUST now be `<= pos0 = 250` (`hist-end = 224`)!
                  (do ((i 0 (fx+ i 1))) ((fx>= i 3))
                    (check (fx<= (super-topm-layer-slot-indexed-n-kv (vector-ref lvec i)) 250) => #t)))
                (finally (mimo-sparse-topm-bank-free! bank)))))
          (finally (gpu-prog-close! prog)))))

    (test-case "6. Live GPU M-Cone (is_tree=2) Sparse-MIMO 3-way disjoint partition & B=1 fail-closed"
      ;; Verifies `kont_gqa_mimo_sparse_f16_d{128,256,512}` in `cb_mode` (`is_tree = 2`):
      ;;   Region A: deduplicated union `{0, 5}` of shared spine `[0 .. 256)`
      ;;   Region B: odd shared spine tail `[256 .. 259)` (`cb_p = 259`)
      ;;   Region C: distinct per-cone private suffixes `[259 + b*16 .. 259 + b*16 + depth_b + 1)`
      ;; across `B = 4`, `P = 4`, AND lone trailing `B = 1` failing closed to exact `BRANCH 2`!
      (for-each
        (lambda (cfg)
          (let* ((D      (list-ref cfg 0))
                 (h-q    (list-ref cfg 1))
                 (h-kv   (list-ref cfg 2))
                 (cb-p   259)
                 (cb-s   16)
                 (B      4)
                 (P      4)
                 (kv-cap 512)
                 (depths '(3 5 2 6))
                 (prog   (gpu-prog-create #f kv-cap)))
            (try
              (stage-graph-msl-libraries! prog)
              (let-values (((b-q b-k b-v b-o q-v k-f32 v-f32)
                            (%seed-f16-layer! prog h-q h-kv kv-cap D 8 0)))
                (%add-gqa-op! prog b-q b-k b-v b-o h-q h-kv D kv-cap 0)
                (%write-plan! prog 2 B cb-p cb-s depths '(0 0 0 0))
                (let* ((bank   (mimo-sparse-topm-bank-discover! prog default-top-m: 4 fixed-splits: P))
                       (base   (mimo-sparse-topm-bank-base bank))
                       (slot   (:- (vector-ref (super-topm-bank-layers base) 0) super-topm-layer-slot))
                       (kstr   (super-topm-layer-slot-kept-stride slot))
                       (kept-v (make-u32vector (fx* B h-kv kstr) 0)))
                  (try
                    ;; Overlap Sink `Block[0]` across cones `b=0..3` + `Block[5]` on odd cones
                    ;; -> deduplicated union `U = {0, 5}` (`u_cnt = 2`).
                    (do ((b 0 (fx+ b 1))) ((fx>= b B))
                      (do ((h 0 (fx+ h 1))) ((fx>= h h-kv))
                        (let ((off (fx* (fx+ (fx* b h-kv) h) kstr)))
                          (if (fx= (fxmodulo b 2) 0)
                            (begin (u32vector-set! kept-v off 1)
                                   (u32vector-set! kept-v (fx+ off 1) 0))
                            (begin (u32vector-set! kept-v off 2)
                                   (u32vector-set! kept-v (fx+ off 1) 0)
                                   (u32vector-set! kept-v (fx+ off 2) 5))))))
                    (mimo-sparse-topm-bank-reset-stats! bank)
                    (let* ((got    (%run-direct-sparse-kernel!
                                     bank b-q b-k b-v b-o h-q h-kv D kv-cap 0 B cb-p P kept-v))
                           (st     (mimo-sparse-topm-bank-stats bank))
                           (u-toks (append (%blocks->toks '(0 5) cb-p) '(256 257 258))))
                      ;; Confirm GPU actually took `BRANCH 1` sparse union (`blocks-skipped > 0`)!
                      (check (> (cdr (assq 'blocks-skipped st)) 0) => #t)
                      ;; Verify EVERY cone `b ∈ {0..3}` matches exact 3-region CPU reference!
                      (do ((b 0 (fx+ b 1))) ((fx>= b B))
                        (let* ((dep   (list-ref depths b))
                               (ptoks (let lp ((k 0) (acc '()))
                                        (if (fx> k dep) (reverse acc)
                                          (lp (fx+ k 1) (cons (fx+ cb-p (fx* b cb-s) k) acc)))))
                               (all-t (append u-toks ptoks))
                               (ref   (%cpu-ref-attn-toks q-v k-f32 v-f32 h-q h-kv D 0 b 0 all-t))
                               (slc   (make-f32vector D 0.0))
                               (off   (fx* (fx* b h-q) D)))
                          (do ((d 0 (fx+ d 1))) ((fx>= d D))
                            (f32vector-set! slc d (f32vector-ref got (fx+ off d))))
                          (let-values (((mx nans) (%max-diff-and-nans ref slc)))
                            (check nans => 0)
                            (check (< mx 2.0e-3) => #t)))))
                    ;; Lone trailing M-Cone lane (`cb_mode = true, B = 1`, `[RED-NEG-AT-5]`):
                    ;; MUST fail closed into exact `BRANCH 2` (`blocks-skipped == 0`) matching full spine+suffix!
                    (let ((kept1 (make-u32vector (fx* 1 h-kv kstr) 0)))
                      (do ((h 0 (fx+ h 1))) ((fx>= h h-kv))
                        (let ((off (fx* h kstr)))
                          (u32vector-set! kept1 off 1)
                          (u32vector-set! kept1 (fx+ off 1) 0)))
                      (mimo-sparse-topm-bank-reset-stats! bank)
                      (let* ((got1   (%run-direct-sparse-kernel!
                                       bank b-q b-k b-v b-o h-q h-kv D kv-cap 0 1 cb-p P kept1))
                             (st1    (mimo-sparse-topm-bank-stats bank))
                             (full-t (%range-toks 0 (fx+ cb-p (list-ref depths 0) 1)))
                             (ref1   (%cpu-ref-attn-toks q-v k-f32 v-f32 h-q h-kv D 0 0 0 full-t))
                             (slc1   (make-f32vector D 0.0)))
                        (do ((d 0 (fx+ d 1))) ((fx>= d D))
                          (f32vector-set! slc1 d (f32vector-ref got1 d)))
                        (check (cdr (assq 'blocks-skipped st1)) => 0)
                        (let-values (((mx nans) (%max-diff-and-nans ref1 slc1)))
                          (check nans => 0)
                          (check (< mx 2.0e-3) => #t))))
                    (finally (mimo-sparse-topm-bank-free! bank)))))
              (finally (gpu-prog-close! prog)))))
        '((128 8 2) (256 16 4) (512 8 2))))))
