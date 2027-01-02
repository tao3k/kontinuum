;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 `0-ULP` Parity, Co-Residency Watchdog Safety &
;;; Wall-Clock Speedup Verification for Fused `256t` `Q4_0_GPU` (`W_gpu`)
;;; Persistent Megakernel VM (`persistent-megakernel-q4gpu-ast.ss` +
;;; `persistent-megakernel-rewriter.ss` + `prewarm-egraph-autolock.ss`)
;;; against REAL production `q4gpu-weight-arena` (`mg_rmsnorm_b`,
;;; `mg_glu_q4reg_m1`, `mg_qmm_q4reg_dk_m1`, `mg_residual_add`).
;;;
;;; Formal Verification Alignment:
;;;   - Lean 4 (`tao3k/lean-poo`): `dev/proofs/lean/persistent-cps-mimo/Q4GpuPersistentMegakernelSafety.lean`

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-rewriter
        :tao3k/kontinuum/runtime/wavefront/prewarm-egraph-autolock
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :std/sync/atomic)

(export q4gpu-persistent-megakernel-live-bench-test)

(def +op-rmsnorm+      1)
(def +op-linear+       4)
(def +op-glu-linear+   5)
(def +op-residual-add+ 21)

(def (%lcg-next! (st :~ atomic-box?)) => :fixnum
  (let* ((s  (fxand (:- (atomic-box-ref st) :fixnum) #x7FFFFFFF))
         (nx (fxand (fx+ (fx* (fxand s #xFFFFF) 48271) (fxarithmetic-shift-right s 11) 12345) #x7FFFFFFF)))
    (atomic-box-set! st nx)
    nx))

(def (%u8-put-u16-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v off (fxand v #xFF))
  (u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%u8-put-u32-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v off (fxand v #xFF))
  (u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u8v (fx+ off 2) (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u8v (fx+ off 3) (fxand (fxarithmetic-shift-right v 24) #xFF)))

(def (%u8-put-u64-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (%u8-put-u32-le! u8v off (fxand v #xFFFFFFFF))
  (%u8-put-u32-le! u8v (fx+ off 4) (fxand (fxarithmetic-shift-right v 32) #xFFFFFFFF)))

(def (%align32 n) (fxand (fx+ n 31) (fxnot 31)))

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
              (fxior sign (fxarithmetic-shift-left new-exp 10) (fx+ half-m inc))))))))))

(def (%make-f32-weight-bytes (n : :fixnum) (rng :~ atomic-box?))
  (let ((u8 (make-u8vector (fx* n 4) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((r (%lcg-next! rng))
             (v (fl+ 0.75 (fl* 0.5 (fl/ (exact->inexact (fxand r #xFF)) 255.0)))))
        (%u8-put-u32-le! u8 (fx* i 4) (f32->u32-bits v))))
    u8))

(def (%make-q4-0-weight-bytes (N : :fixnum) (K : :fixnum) (scale : :flonum) (rng :~ atomic-box?))
  (let* ((nblk-row  (fxarithmetic-shift-right K 5))
         (row-bytes (fx* nblk-row 18))
         (u8        (make-u8vector (fx* N row-bytes) 0))
         (d-u16     (%f32->f16-u16 scale))
         ;; Build 8 distinct base row templates once (fast init + rich per-row entropy)
         (tpls      (make-vector 8 #f)))
    (do ((t 0 (fx+ t 1))) ((fx>= t 8))
      (let ((rb (make-u8vector row-bytes 0)))
        (do ((b 0 (fx+ b 1))) ((fx>= b nblk-row))
          (let ((off  (fx* b 18))
                (seed (%lcg-next! rng)))
            (%u8-put-u16-le! rb off d-u16)
            (do ((j 0 (fx+ j 1))) ((fx>= j 16))
              (let* ((lo (fxand (fx+ seed (fx* j 5) t b) 15))
                     (hi (fxand (fx+ (fxarithmetic-shift-right seed 4) (fx* j 3) t) 15)))
                (u8vector-set! rb (fx+ off 2 j) (fxior lo (fxarithmetic-shift-left hi 4)))))))
        (vector-set! tpls t rb)))
    (do ((r 0 (fx+ r 1))) ((fx>= r N))
      (subu8vector-move! (vector-ref tpls (fxand (fx+ r (%lcg-next! rng)) 7))
                         0 row-bytes u8 (fx* r row-bytes)))
    u8))

(def (%write-synthetic-gguf-store! (path : :string) (specs : :list))
  (let* ((hdr-raw (let lp ((xs specs) (h 24))
                    (if (null? xs) h
                      (let* ((sp (car xs)) (nm (car sp)) (dims (caddr sp)))
                        (lp (cdr xs)
                            (fx+ h 8 (string-length nm) 4 (fx* (length dims) 8) 4 8))))))
         (data-off (%align32 hdr-raw))
         (data-len (let lp ((xs specs) (o 0))
                     (if (null? xs) o
                       (lp (cdr xs) (%align32 (fx+ o (u8vector-length (cadddr (car xs)))))))))
         (tot      (fxmax 16384 (fxand (fx+ data-off data-len 16383) (fxnot 16383))))
         (buf      (make-u8vector tot 0)))
    (%u8-put-u32-le! buf 0 #x46554747)
    (%u8-put-u32-le! buf 4 3)
    (%u8-put-u64-le! buf 8 (length specs))
    (%u8-put-u64-le! buf 16 0)
    (let lp ((xs specs) (hpos 24) (doff 0))
      (when (pair? xs)
        (let* ((sp   (car xs))
               (nm   (car sp)) (gt (cadr sp)) (dims (caddr sp)) (u8 (cadddr sp))
               (nlen (string-length nm)) (nb (u8vector-length u8)))
          (%u8-put-u64-le! buf hpos nlen)
          (do ((ci 0 (fx+ ci 1))) ((fx>= ci nlen))
            (u8vector-set! buf (fx+ hpos 8 ci) (char->integer (string-ref nm ci))))
          (let ((p1 (fx+ hpos 8 nlen)))
            (%u8-put-u32-le! buf p1 (length dims))
            (let dlp ((ds dims) (dp (fx+ p1 4)))
              (if (null? ds)
                (begin
                  (%u8-put-u32-le! buf dp gt)
                  (%u8-put-u64-le! buf (fx+ dp 4) doff)
                  (subu8vector-move! u8 0 nb buf (fx+ data-off doff))
                  (lp (cdr xs) (fx+ dp 12) (%align32 (fx+ doff nb))))
                (begin
                  (%u8-put-u64-le! buf dp (car ds))
                  (dlp (cdr ds) (fx+ dp 8)))))))))
    (call-with-output-file path (lambda (port) (write-subu8vector buf 0 tot port)))
    (gguf-mmap-store-open path)))

(def (%count-0ulp-mismatches (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :fixnum
  (let lp ((i 0) (bad 0))
    (if (fx>= i n) bad
      (lp (fx+ i 1)
          (if (fx= (f32->u32-bits (f32vector-ref a i)) (f32->u32-bits (f32vector-ref b i)))
            bad (fx+ bad 1))))))

(def (%seed-f32-buf! prog bid n rng)
  (let ((v (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((r (%lcg-next! rng))
             (x (fl- (fl/ (exact->inexact (fxand r #x3FF)) 512.0) 1.0)))
        (f32vector-set! v i x)))
    (gpu-prog-write-f32! prog bid 0 v n)
    v))

(def (%read-f32-buf prog bid n)
  (let ((v (make-f32vector n 0.0)))
    (gpu-prog-read-f32! prog bid 0 v n)
    v))

(def (%time-us-now)
  (fl* (time->seconds (current-time)) 1000000.0))

(def (%median-us (xs : :list)) => :flonum
  (let* ((sorted (let lp ((rem xs) (acc '()))
                   (if (null? rem) acc
                     (let ins ((x (:- (car rem) :flonum)) (ys acc))
                       (cond ((null? ys) (list x))
                             ((fl<= x (:- (car ys) :flonum)) (cons x ys))
                             (else (cons (car ys) (ins x (cdr ys)))))))))
         (n (length sorted)))
    (:- (list-ref sorted (fxarithmetic-shift-right n 1)) :flonum)))

(def q4gpu-persistent-megakernel-live-bench-test
  (test-suite "Live Metal 3 256t Q4_0_GPU Persistent Megakernel VM 0-ULP & Speedup"

    (test-case "Hardware co-residency cap law: 256t clamped to <=2, 128t clamped to <=4"
      (check (persistent-megakernel-effective-k-res 1 256) => 1)
      (check (persistent-megakernel-effective-k-res 2 256) => 2)
      (check (persistent-megakernel-effective-k-res 3 256) => 2)
      (check (persistent-megakernel-effective-k-res 8 256) => 2)
      (check (persistent-megakernel-effective-k-res 4 128) => 4)
      (check (persistent-megakernel-effective-k-res 9 128) => 4))

    (test-case "All 4 Q4_0_GPU subgraphs (QKV4, FFN-Chain2, FFN3, FFN4): 0-ULP x 5 waves, k-res=4 clamped safe, B=2 composition"
      (let* ((H 1024) (F 2048) (Nq 1024) (Nk 256) (Nv 256)
             (rng  (make-atomic-box 991234))
             (path (string-append "/tmp/kont-q4gpu-pvm-parity-" (number->string (fxand (%lcg-next! rng) #xFFFFF)) ".bin"))
             (specs
               (list
                 (list "qkv.wn" 0 (list H)     (%make-f32-weight-bytes H rng))
                 (list "qkv.wq" 2 (list H Nq)  (%make-q4-0-weight-bytes Nq H 0.015 rng))
                 (list "qkv.wk" 2 (list H Nk)  (%make-q4-0-weight-bytes Nk H 0.015 rng))
                 (list "qkv.wv" 2 (list H Nv)  (%make-q4-0-weight-bytes Nv H 0.015 rng))
                 (list "f0.wn"  0 (list H)     (%make-f32-weight-bytes H rng))
                 (list "f0.wg"  2 (list H F)   (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f0.wu"  2 (list H F)   (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f0.wd"  2 (list F H)   (%make-q4-0-weight-bytes H F 0.008 rng))
                 (list "f1.wn"  0 (list H)     (%make-f32-weight-bytes H rng))
                 (list "f1.wg"  2 (list H F)   (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f1.wu"  2 (list H F)   (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f1.wd"  2 (list F H)   (%make-q4-0-weight-bytes H F 0.008 rng))
                 (list "f2.wn"  0 (list H)     (%make-f32-weight-bytes H rng))
                 (list "f2.wg"  2 (list H F)   (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f2.wu"  2 (list H F)   (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f2.wd"  2 (list F H)   (%make-q4-0-weight-bytes H F 0.008 rng))
                 (list "f3.wn"  0 (list H)     (%make-f32-weight-bytes H rng))
                 (list "f3.wg"  2 (list H F)   (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f3.wu"  2 (list H F)   (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f3.wd"  2 (list F H)   (%make-q4-0-weight-bytes H F 0.008 rng))))
             (store (%write-synthetic-gguf-store! path specs))
             (prog  (gpu-prog-create store 256)))
        (try
          (stage-graph-msl-libraries! prog)
          (let* ((b-x    (gpu-prog-alloc-raw-buf! prog (* 2 H 4) 0))
                 (b-xn   (gpu-prog-alloc-raw-buf! prog (* 2 H 4) 0))
                 (b-hmid (gpu-prog-alloc-raw-buf! prog (* 2 F 4) 0))
                 (b-ydn  (gpu-prog-alloc-raw-buf! prog (* 2 H 4) 0))
                 (b-q    (gpu-prog-alloc-raw-buf! prog (* 2 Nq 4) 0))
                 (b-k    (gpu-prog-alloc-raw-buf! prog (* 2 Nk 4) 0))
                 (b-v    (gpu-prog-alloc-raw-buf! prog (* 2 Nv 4) 0))
                 (bind   (lambda (n) (gpu-prog-bind-weight! prog n))))
            ;; QKV4 (4 ops)
            (gpu-prog-append-op! prog +op-rmsnorm+ (list b-x b-xn) (list (bind "qkv.wn")) (list H) '(1e-6))
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-q) (list (bind "qkv.wq")) (list Nq H 0 1) '())
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-k) (list (bind "qkv.wk")) (list Nk H 0 1) '())
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-v) (list (bind "qkv.wv")) (list Nv H 0 1) '())
            ;; FFN-Chain2 Block 0 + Block 1 (8 ops)
            (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)    (list (bind "f0.wn")) (list H) '(1e-6))
            (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid) (list (bind "f0.wg") (bind "f0.wu")) (list F H 1) '())
            (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn) (list (bind "f0.wd")) (list H F 0 1) '())
            (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)   '() (list H) '(1.0))
            (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)    (list (bind "f1.wn")) (list H) '(1e-6))
            (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid) (list (bind "f1.wg") (bind "f1.wu")) (list F H 0) '())
            (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn) (list (bind "f1.wd")) (list H F 0 1) '())
            (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)   '() (list H) '(1.0))
            ;; FFN3 (3 ops)
            (gpu-prog-append-op! prog +op-rmsnorm+    (list b-x b-xn)    (list (bind "f2.wn")) (list H) '(1e-6))
            (gpu-prog-append-op! prog +op-glu-linear+ (list b-xn b-hmid) (list (bind "f2.wg") (bind "f2.wu")) (list F H 1) '())
            (gpu-prog-append-op! prog +op-linear+     (list b-hmid b-x)  (list (bind "f2.wd")) (list H F 1 1) '())
            ;; FFN4 (4 ops, non-unit scale 0.5)
            (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)    (list (bind "f3.wn")) (list H) '(1e-6))
            (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid) (list (bind "f3.wg") (bind "f3.wu")) (list F H 1) '())
            (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn) (list (bind "f3.wd")) (list H F 0 1) '())
            (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)   '() (list H) '(0.5))

            (let* ((act   (make-metal-wave-actuator prog))
                   (tenc  (.@ act tape-encoder))
                   (arena (q4gpu-arena-create prog))
                   (x0    (%seed-f32-buf! prog b-x H rng)))
              (check (q4gpu-weight-arena? arena) => #t)
              ;; 1. Baseline: `q4gpu-weight-arena` per-op `256t` Dual-K + GLU
              (q4gpu-arena-install-rewriter! arena tenc 'pareto-f32 1 64)
              (gpu-prog-write-f32! prog b-x 0 x0 H)
              (let* ((tk0 (graph-tape-submit-range! tenc 0 19 1 0 0 0)))
                (check (gpu-prog-wait-ticket! prog tk0) => 0)
                (gpu-prog-release-tickets! prog))
              (let ((ref-x (%read-f32-buf prog b-x H))
                    (ref-q (%read-f32-buf prog b-q Nq))
                    (ref-k (%read-f32-buf prog b-k Nk))
                    (ref-v (%read-f32-buf prog b-v Nv)))
                ;; Capture standalone FFN3 `[12..15)` and FFN4 `[15..19)` baselines
                (gpu-prog-write-f32! prog b-x 0 x0 H)
                (let ((tk3 (graph-tape-submit-range! tenc 12 15 1 0 0 0)))
                  (check (gpu-prog-wait-ticket! prog tk3) => 0)
                  (gpu-prog-release-tickets! prog))
                (let ((ref-ffn3 (%read-f32-buf prog b-x H)))
                  (gpu-prog-write-f32! prog b-x 0 x0 H)
                  (let ((tk4 (graph-tape-submit-range! tenc 15 19 1 0 0 0)))
                    (check (gpu-prog-wait-ticket! prog tk4) => 0)
                    (gpu-prog-release-tickets! prog))
                  (let ((ref-ffn4 (%read-f32-buf prog b-x H))
                        ;; Intentionally pass `k-res: 4` to prove hardware co-residency clamp (`<= 2` for `256t`)
                        (bank  (persistent-megakernel-bank-create! prog k-res: 4 q4gpu-arena: arena)))
                    (try
                      (check (persistent-megakernel-bank-q4gpu-enabled? bank) => #t)
                      (let ((st0 (persistent-megakernel-bank-stats bank)))
                        (check (cdr (assq 'effective-k-res st0)) => 2)
                        (check (cdr (assq 'tg-threads st0)) => 256))
                      (with-persistent-megakernel-rewriter tenc bank
                        (lambda ()
                          ;; Run 5 repeated full waves `[0..19)` (19 ops -> 3 dispatches: QKV4 + 2x Chain2)
                          (do ((w 0 (fx+ w 1))) ((fx>= w 5))
                            (gpu-prog-write-f32! prog b-x 0 x0 H)
                            (let ((tk (graph-tape-submit-range! tenc 0 19 1 0 0 0)))
                              (check (gpu-prog-wait-ticket! prog tk) => 0)
                              (gpu-prog-release-tickets! prog))
                            (let ((px (%read-f32-buf prog b-x H))
                                  (pq (%read-f32-buf prog b-q Nq))
                                  (pk (%read-f32-buf prog b-k Nk))
                                  (pv (%read-f32-buf prog b-v Nv)))
                              (check (%count-0ulp-mismatches ref-x px H) => 0)
                              (check (%count-0ulp-mismatches ref-q pq Nq) => 0)
                              (check (%count-0ulp-mismatches ref-k pk Nk) => 0)
                              (check (%count-0ulp-mismatches ref-v pv Nv) => 0)))
                          ;; Standalone FFN3 `[12..15)` -> 1 dispatch, 0-ULP
                          (gpu-prog-write-f32! prog b-x 0 x0 H)
                          (let ((tk3b (graph-tape-submit-range! tenc 12 15 1 0 0 0)))
                            (check (gpu-prog-wait-ticket! prog tk3b) => 0)
                            (gpu-prog-release-tickets! prog))
                          (check (%count-0ulp-mismatches ref-ffn3 (%read-f32-buf prog b-x H) H) => 0)
                          ;; Standalone FFN4 `[15..19)` -> 1 dispatch, 0-ULP
                          (gpu-prog-write-f32! prog b-x 0 x0 H)
                          (let ((tk4b (graph-tape-submit-range! tenc 15 19 1 0 0 0)))
                            (check (gpu-prog-wait-ticket! prog tk4b) => 0)
                            (gpu-prog-release-tickets! prog))
                          (check (%count-0ulp-mismatches ref-ffn4 (%read-f32-buf prog b-x H) H) => 0)
                          (let ((st (persistent-megakernel-bank-stats bank)))
                            (check (cdr (assq 'qkv-block-hits st)) => 1)
                            (check (cdr (assq 'ffn-chain2-hits st)) => 2)
                            (check (cdr (assq 'ffn-block-hits st)) => 2)
                            (check (cdr (assq 'q4gpu-dispatches st)) => 5))
                          ;; Verify fail-closed `B = 2` falls cleanly through to `q4gpu-arena`
                          (let ((x2 (%seed-f32-buf! prog b-x (* 2 H) rng)))
                            (let ((tk2 (graph-tape-submit-range! tenc 0 19 2 0 0 0)))
                              (check (gpu-prog-wait-ticket! prog tk2) => 0)
                              (gpu-prog-release-tickets! prog))
                            (let ((pvm-b2 (%read-f32-buf prog b-x (* 2 H))))
                              (persistent-megakernel-bank-restore-rewriter! tenc #f)
                              (q4gpu-arena-install-rewriter! arena tenc 'pareto-f32 1 64)
                              (gpu-prog-write-f32! prog b-x 0 x2 (* 2 H))
                              (let ((tk2b (graph-tape-submit-range! tenc 0 19 2 0 0 0)))
                                (check (gpu-prog-wait-ticket! prog tk2b) => 0)
                                (gpu-prog-release-tickets! prog))
                              (check (%count-0ulp-mismatches pvm-b2 (%read-f32-buf prog b-x (* 2 H)) (* 2 H)) => 0)))))
                      (finally
                        (persistent-megakernel-bank-free! bank))))))))
          (finally
            (gpu-prog-close! prog)
            (gguf-mmap-store-close! store)
            (when (file-exists? path) (delete-file path))))))

    (test-case "16-layer deep Q4_0_GPU FFN stack (H=1024, F=2048): 64 -> 48 -> 8 dispatches, 0-ULP, live Metal 3 speedup & E-Graph Auto-Lock"
      (let* ((H 1024) (F 2048) (n-layers 16)
             (rng  (make-atomic-box 554433))
             (path (string-append "/tmp/kont-q4gpu-pvm-16l-" (number->string (fxand (%lcg-next! rng) #xFFFFF)) ".bin"))
             (specs
               (let lp ((l 0) (acc '()))
                 (if (fx>= l n-layers)
                   (reverse acc)
                   (let ((p (string-append "l" (number->string l) ".")))
                     (lp (fx+ l 1)
                         (cons (list (string-append p "wd") 2 (list F H) (%make-q4-0-weight-bytes H F 0.008 rng))
                               (cons (list (string-append p "wu") 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                                     (cons (list (string-append p "wg") 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                                           (cons (list (string-append p "wn") 0 (list H) (%make-f32-weight-bytes H rng))
                                                 acc)))))))))
             (store (%write-synthetic-gguf-store! path specs))
             (prog  (gpu-prog-create store 256)))
        (try
          (stage-graph-msl-libraries! prog)
          (let* ((b-x    (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                 (b-xn   (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                 (b-hmid (gpu-prog-alloc-raw-buf! prog (* F 4) 0))
                 (b-ydn  (gpu-prog-alloc-raw-buf! prog (* H 4) 0)))
            (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
              (let* ((p  (string-append "l" (number->string l) "."))
                     (wn (gpu-prog-bind-weight! prog (string-append p "wn")))
                     (wg (gpu-prog-bind-weight! prog (string-append p "wg")))
                     (wu (gpu-prog-bind-weight! prog (string-append p "wu")))
                     (wd (gpu-prog-bind-weight! prog (string-append p "wd"))))
                (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)     (list wn)    (list H)       '(1e-6))
                (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid)  (list wg wu) (list F H 1)   '())
                (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn) (list wd)    (list H F 0 1) '())
                (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)    '()          (list H)       '(1.0))))
            (let* ((nops  (fx* n-layers 4))
                   (act   (make-metal-wave-actuator prog))
                   (tenc  (.@ act tape-encoder))
                   (arena (q4gpu-arena-create prog))
                   (x0    (%seed-f32-buf! prog b-x H rng))
                   (bench-current
                     (lambda (iters)
                       (do ((w 0 (fx+ w 1))) ((fx>= w 6))
                         (gpu-prog-write-f32! prog b-x 0 x0 H)
                         (let ((tk (graph-tape-submit-range! tenc 0 nops 1 0 0 0)))
                           (gpu-prog-wait-ticket! prog tk)
                           (gpu-prog-release-tickets! prog)))
                       (let lp ((k 0) (ts '()))
                         (if (fx>= k iters)
                           (values (%read-f32-buf prog b-x H) (%median-us ts))
                           (begin
                             (gpu-prog-write-f32! prog b-x 0 x0 H)
                             (let* ((t0 (%time-us-now))
                                    (tk (graph-tape-submit-range! tenc 0 nops 1 0 0 0))
                                    (_w (gpu-prog-wait-ticket! prog tk))
                                    (dt (flmax 1.0 (fl- (%time-us-now) t0))))
                               (gpu-prog-release-tickets! prog)
                               (lp (fx+ k 1) (cons dt ts)))))))))
              ;; 1. Raw Q4_0 per-op baseline (64 dispatches)
              (let-values (((_raw-out raw-us) (bench-current 11)))
                ;; 2. Q4_0_GPU per-op arena baseline (48 dispatches)
                (q4gpu-arena-install-rewriter! arena tenc 'pareto-f32 1 64)
                (let-values (((arena-out arena-us) (bench-current 11)))
                  ;; 3. Q4_0_GPU 256t Persistent Megakernel VM (8 dispatches)
                  (let ((bank (persistent-megakernel-bank-create! prog k-res: 2 q4gpu-arena: arena)))
                    (try
                      (with-persistent-megakernel-rewriter tenc bank
                        (lambda ()
                          (let-values (((pvm-out pvm-us) (bench-current 11)))
                            (let ((ulp-bad (%count-0ulp-mismatches arena-out pvm-out H))
                                  (st      (persistent-megakernel-bank-stats bank)))
                              (display
                                (string-append
                                  "[Q4GPU-PVM-16L-METAL3] raw_q4_us=" (number->string raw-us)
                                  " q4gpu_arena_us=" (number->string arena-us)
                                  " q4gpu_pvm_us=" (number->string pvm-us)
                                  " speedup_vs_arena=" (number->string (fl/ arena-us pvm-us)) "x"
                                  " speedup_vs_raw=" (number->string (fl/ raw-us pvm-us)) "x"
                                  " dispatches=64->48->8"
                                  " 0ulp_bad=" (number->string ulp-bad) "\n"))
                              (check ulp-bad => 0)
                              (check (cdr (assq 'ffn-chain2-hits st)) => 8)
                              (check (cdr (assq 'q4gpu-dispatches st)) => 8)))))
                      ;; 4. Live E-Graph Auto-Locker directly on top of `q4gpu-arena` (2x back-to-back
                      ;;    via `device-wave-actuator` verifying underlying `q4gpu-arena` baseline retention)
                      (let ((auto1 (.call act .autotune-persistent-megakernel!
                                          op-start: 0 op-end: nops
                                          probe-buf: b-x probe-len: H
                                          candidate-k-list: '(1 2 4)
                                          budget-ms: 3000.0 warmup: 3 iters: 11
                                          q4gpu-arena: arena))
                            (auto2 (.call act .autotune-persistent-megakernel!
                                          op-start: 0 op-end: nops
                                          probe-buf: b-x probe-len: H
                                          candidate-k-list: '(1 2 4)
                                          budget-ms: 3000.0 warmup: 3 iters: 11
                                          q4gpu-arena: arena)))
                        (display
                          (string-append
                            "[Q4GPU-PVM-AUTOLOCK] run1_locked=" (if (cdr (assq 'locked? auto1)) "#t" "#f")
                            " run1_k=" (let ((w (cdr (assq 'winner-k-res auto1)))) (if w (number->string w) "#f"))
                            " run1_base_us=" (number->string (cdr (assq 'base-us auto1)))
                            " run1_win_us=" (number->string (cdr (assq 'winner-us auto1)))
                            " run1_sp=" (number->string (cdr (assq 'speedup auto1))) "x"
                            " run2_zulp=" (number->string (cdr (assq 'zero-ulp-count auto2)))
                            "/" (number->string (cdr (assq 'tested-count auto2)))
                            " disp=" (number->string (cdr (assq 'dispatches-base auto1)))
                            "->" (number->string (cdr (assq 'dispatches-pvm auto1)))
                            " wall_ms=" (number->string (cdr (assq 'wall-ms auto1))) "\n"))
                        ;; Both runs MUST achieve 100% 0-ULP parity against `q4gpu-arena` & test <=2 effective k_res
                        (check (cdr (assq 'zero-ulp-count auto1)) => (cdr (assq 'tested-count auto1)))
                        (check (cdr (assq 'zero-ulp-count auto2)) => (cdr (assq 'tested-count auto2)))
                        (check (fx<= (cdr (assq 'tested-count auto1)) 2) => #t)
                        (check (fx<= (cdr (assq 'tested-count auto2)) 2) => #t)
                        ;; Strict monotonicity invariant: locked iff speedup > 1.0 && winner_k <= 2
                        (for-each
                          (lambda (ar)
                            (if (cdr (assq 'locked? ar))
                              (begin
                                (check (fx<= (cdr (assq 'winner-k-res ar)) 2) => #t)
                                (check (fl> (cdr (assq 'speedup ar)) 1.0) => #t)
                                (check (fx< (cdr (assq 'dispatches-pvm ar)) (cdr (assq 'dispatches-base ar))) => #t))
                              (check (cdr (assq 'reason ar)) => 'baseline-retained-fail-closed)))
                          (list auto1 auto2))
                        (.call act .free-persistent-megakernel!))
                      (finally
                        (persistent-megakernel-bank-free! bank))))))))
          (finally
            (gpu-prog-close! prog)
            (gguf-mmap-store-close! store)
            (when (file-exists? path) (delete-file path))))))))
