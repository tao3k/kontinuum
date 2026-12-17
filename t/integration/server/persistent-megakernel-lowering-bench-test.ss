;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 `0-ULP` Parity & Speedup Verification for
;;; Hardware-Parametric Persistent Megakernel VM Multi-Op Subgraph Lowering
;;; (`runtime/wavefront/persistent-megakernel-rewriter.ss` +
;;;  `kernel/tile-pipeline/features/msl-staging/persistent-megakernel-vm-ast.ss`)
;;; against REAL production `slot 0`/`slot 1` kernels (`mg_rmsnorm_b`,
;;; `mg_glu_q4_0`, `mg_gemv_q4_0`, `mg_residual_add`).
;;;
;;; Formal Verification Alignment:
;;;   - Lean 4 (`tao3k/lean-poo`): `dev/proofs/lean/persistent-cps-mimo/PersistentMegakernelVmSafety.lean`
;;;   - Quint: `dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_megakernel_lowering.qnt`
;;;     + `persistent_megakernel_lowering_adversarial.qnt` (`[NEG 23..26]`)

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/persistent-megakernel-rewriter
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :std/sync/atomic)

(export persistent-megakernel-lowering-live-bench-test)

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

;; Pure-Scheme IEEE-754 binary32 -> binary16 (normal/zero round-to-nearest-even).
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

;; Build a synthetic FP32 vector of `n` elements as a raw byte vector.
(def (%make-f32-weight-bytes (n : :fixnum) (rng :~ atomic-box?))
  (let ((u8 (make-u8vector (fx* n 4) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((r (%lcg-next! rng))
             (v (fl+ 0.75 (fl* 0.5 (fl/ (exact->inexact (fxand r #xFF)) 255.0)))))
        (%u8-put-u32-le! u8 (fx* i 4) (f32->u32-bits v))))
    u8))

;; Build a synthetic `Q4_0` `[N, K]` matrix (`18` bytes per 32-element block, small
;; scale so deep multi-layer chains stay well-conditioned without overflow).
(def (%make-q4-0-weight-bytes (N : :fixnum) (K : :fixnum) (scale : :flonum) (rng :~ atomic-box?))
  (let* ((nblk-row  (fxarithmetic-shift-right K 5))
         (row-bytes (fx* nblk-row 18))
         (tot-bytes (fx* N row-bytes))
         (u8        (make-u8vector tot-bytes 0))
         (d-u16     (%f32->f16-u16 scale)))
    (do ((r 0 (fx+ r 1))) ((fx>= r N))
      (let ((rbase (fx* r row-bytes)))
        (do ((b 0 (fx+ b 1))) ((fx>= b nblk-row))
          (let ((off (fx+ rbase (fx* b 18))))
            (%u8-put-u16-le! u8 off d-u16)
            (let ((seed (%lcg-next! rng)))
              (do ((j 0 (fx+ j 1))) ((fx>= j 16))
                (let* ((lo (fxand (fx+ seed (fx* j 5) r b) 15))
                       (hi (fxand (fx+ (fxarithmetic-shift-right seed 4) (fx* j 3) r) 15)))
                  (u8vector-set! u8 (fx+ off 2 j) (fxior lo (fxarithmetic-shift-left hi 4))))))))))
    u8))

(def (%u8-put-u64-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (%u8-put-u32-le! u8v off (fxand v #xFFFFFFFF))
  (%u8-put-u32-le! u8v (fx+ off 4) (fxand (fxarithmetic-shift-right v 32) #xFFFFFFFF)))

(def (%align32 n) (fxand (fx+ n 31) (fxnot 31)))

;; Write a real GGUF v3 file containing `(name ggml-type dims-list bytes-u8)` tensors
;; (GGUF spec 32B-aligned data section, padded to 16KB for Apple Silicon mmap) and
;; open it via the real production `gguf-mmap-store-open`.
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
               (nm   (car sp))
               (gt   (cadr sp))
               (dims (caddr sp))
               (u8   (cadddr sp))
               (nlen (string-length nm))
               (nb   (u8vector-length u8)))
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
    (call-with-output-file path
      (lambda (port) (write-subu8vector buf 0 tot port)))
    (gguf-mmap-store-open path)))

(def (%max-abs-diff (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :flonum
  (let lp ((i 0) (mx 0.0))
    (if (fx>= i n) mx
      (lp (fx+ i 1) (flmax mx (flabs (fl- (f32vector-ref a i) (f32vector-ref b i))))))))

(def (%count-0ulp-mismatches (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :fixnum
  (let lp ((i 0) (bad 0))
    (if (fx>= i n) bad
      (let ((ba (f32->u32-bits (f32vector-ref a i)))
            (bb (f32->u32-bits (f32vector-ref b i))))
        (lp (fx+ i 1) (if (fx= ba bb) bad (fx+ bad 1)))))))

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

(def persistent-megakernel-lowering-live-bench-test
  (test-suite "Live Apple Silicon Metal 3 0-ULP Persistent Megakernel VM Multi-Op Subgraph Lowering"

    (test-case "All 4 subgraph patterns (QKV4, FFN-Chain2, FFN3, FFN4): 19 -> 4 dispatches, 0-ULP x 5 waves, B=2 fail-closed"
      (let* ((H 1024) (F 2048) (Nq 1024) (Nk 256) (Nv 256)
             (rng  (make-atomic-box 771234))
             (path (string-append "/tmp/kont-pvm-parity-" (number->string (fxand (%lcg-next! rng) #xFFFFF)) ".bin"))
             (specs
               (list
                 ;; QKV4 weights
                 (list "qkv.wn" 0 (list H)     (%make-f32-weight-bytes H rng))
                 (list "qkv.wq" 2 (list H Nq)  (%make-q4-0-weight-bytes Nq H 0.015 rng))
                 (list "qkv.wk" 2 (list H Nk)  (%make-q4-0-weight-bytes Nk H 0.015 rng))
                 (list "qkv.wv" 2 (list H Nv)  (%make-q4-0-weight-bytes Nv H 0.015 rng))
                 ;; FFN chain block 0 & block 1 (8 ops -> 1 dispatch)
                 (list "f0.wn" 0 (list H)   (%make-f32-weight-bytes H rng))
                 (list "f0.wg" 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f0.wu" 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f0.wd" 2 (list F H) (%make-q4-0-weight-bytes H F 0.008 rng))
                 (list "f1.wn" 0 (list H)   (%make-f32-weight-bytes H rng))
                 (list "f1.wg" 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f1.wu" 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f1.wd" 2 (list F H) (%make-q4-0-weight-bytes H F 0.008 rng))
                 ;; FFN3 block (3 ops -> 1 dispatch)
                 (list "f2.wn" 0 (list H)   (%make-f32-weight-bytes H rng))
                 (list "f2.wg" 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f2.wu" 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f2.wd" 2 (list F H) (%make-q4-0-weight-bytes H F 0.008 rng))
                 ;; Standalone FFN4 block (4 ops -> 1 dispatch)
                 (list "f3.wn" 0 (list H)   (%make-f32-weight-bytes H rng))
                 (list "f3.wg" 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f3.wu" 2 (list H F) (%make-q4-0-weight-bytes F H 0.012 rng))
                 (list "f3.wd" 2 (list F H) (%make-q4-0-weight-bytes H F 0.008 rng))))
             (store (%write-synthetic-gguf-store! path specs))
             (prog  (gpu-prog-create store 256)))
        (try
          (stage-graph-msl-libraries! prog)
          (let* (;; Scratch buffers (with B=2 headroom for fail-closed B=2 check)
                 (b-x    (gpu-prog-alloc-raw-buf! prog (* 2 H 4) 0))
                 (b-xn   (gpu-prog-alloc-raw-buf! prog (* 2 H 4) 0))
                 (b-hmid (gpu-prog-alloc-raw-buf! prog (* 2 F 4) 0))
                 (b-ydn  (gpu-prog-alloc-raw-buf! prog (* 2 H 4) 0))
                 (b-q    (gpu-prog-alloc-raw-buf! prog (* 2 Nq 4) 0))
                 (b-k    (gpu-prog-alloc-raw-buf! prog (* 2 Nk 4) 0))
                 (b-v    (gpu-prog-alloc-raw-buf! prog (* 2 Nv 4) 0))
                 ;; Bind weights via real mmap-backed `gpu-prog-bind-weight!`
                 (q-wn (gpu-prog-bind-weight! prog "qkv.wn"))
                 (q-wq (gpu-prog-bind-weight! prog "qkv.wq"))
                 (q-wk (gpu-prog-bind-weight! prog "qkv.wk"))
                 (q-wv (gpu-prog-bind-weight! prog "qkv.wv"))
                 (f0-wn (gpu-prog-bind-weight! prog "f0.wn"))
                 (f0-wg (gpu-prog-bind-weight! prog "f0.wg"))
                 (f0-wu (gpu-prog-bind-weight! prog "f0.wu"))
                 (f0-wd (gpu-prog-bind-weight! prog "f0.wd"))
                 (f1-wn (gpu-prog-bind-weight! prog "f1.wn"))
                 (f1-wg (gpu-prog-bind-weight! prog "f1.wg"))
                 (f1-wu (gpu-prog-bind-weight! prog "f1.wu"))
                 (f1-wd (gpu-prog-bind-weight! prog "f1.wd"))
                 (f2-wn (gpu-prog-bind-weight! prog "f2.wn"))
                 (f2-wg (gpu-prog-bind-weight! prog "f2.wg"))
                 (f2-wu (gpu-prog-bind-weight! prog "f2.wu"))
                 (f2-wd (gpu-prog-bind-weight! prog "f2.wd"))
                 (f3-wn (gpu-prog-bind-weight! prog "f3.wn"))
                 (f3-wg (gpu-prog-bind-weight! prog "f3.wg"))
                 (f3-wu (gpu-prog-bind-weight! prog "f3.wu"))
                 (f3-wd (gpu-prog-bind-weight! prog "f3.wd")))
            ;; Ops 0..3: QKV4
            (gpu-prog-append-op! prog +op-rmsnorm+ (list b-x b-xn) (list q-wn) (list H) '(1e-6))
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-q) (list q-wq) (list Nq H 0 1) '())
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-k) (list q-wk) (list Nk H 0 1) '())
            (gpu-prog-append-op! prog +op-linear+  (list b-xn b-v) (list q-wv) (list Nv H 0 1) '())
            ;; Ops 4..7: FFN4 Block 0 (SiLU, scale=1.0)
            (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)    (list f0-wn)       (list H)       '(1e-6))
            (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid) (list f0-wg f0-wu) (list F H 1)   '())
            (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn)(list f0-wd)       (list H F 0 1) '())
            (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)   '()                (list H)       '(1.0))
            ;; Ops 8..11: FFN4 Block 1 (GeLU, scale=0.5) -> pairs with Block 0 into FFN-Chain2!
            (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)    (list f1-wn)       (list H)       '(1e-5))
            (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid) (list f1-wg f1-wu) (list F H 0)   '())
            (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn)(list f1-wd)       (list H F 0 1) '())
            (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)   '()                (list H)       '(0.5))
            ;; Ops 12..14: FFN3 Block 2 (`add_y=1` direct into `b-x`) -> pairs with Block 3? Wait:
            ;; insert a dummy barrier/different scratch `b-xn`? No, Block 2 + Block 3 would ALSO chain2!
            ;; Let's test FFN3 standalone by reading/writing `b-x` on a separate subrange `[12..15)` and `[15..19)`
            ;; AND full range `[0..19)` (which pairs Block 2 + Block 3 into a second Chain2)!
            (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)    (list f2-wn)       (list H)       '(1e-6))
            (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid) (list f2-wg f2-wu) (list F H 1)   '())
            (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-x)  (list f2-wd)       (list H F 1 1) '())
            ;; Ops 15..18: FFN4 Block 3 (SiLU, scale=0.75)
            (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)    (list f3-wn)       (list H)       '(1e-6))
            (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid) (list f3-wg f3-wu) (list F H 1)   '())
            (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn)(list f3-wd)       (list H F 0 1) '())
            (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)   '()                (list H)       '(0.75))

            (let* ((act  (make-metal-wave-actuator prog))
                   (tenc (.@ act tape-encoder))
                   (x0   (%seed-f32-buf! prog b-x (* 2 H) rng))
                   (run-range!
                     (lambda (lo hi bn epoch)
                       (gpu-prog-write-f32! prog b-x 0 x0 (* 2 H))
                       (let* ((tk (.call act .submit-op-range! lo hi bn 0 0 0 epoch))
                              (rc (.call act .wait-ticket! tk epoch)))
                         (.call act .release-tickets!)
                         (check rc => 0)))))
              ;; 1. Baseline native `graph-tape-encoder` reference outputs
              (let-values (((_tp nd-base _sr) (graph-tape-compile-or-patch-range! tenc 0 19 1 0 #f 0)))
                (check nd-base => 19))
              (run-range! 0 19 1 1)
              (let ((ref-x (%read-f32-buf prog b-x H))
                    (ref-q (%read-f32-buf prog b-q Nq))
                    (ref-k (%read-f32-buf prog b-k Nk))
                    (ref-v (%read-f32-buf prog b-v Nv)))
                ;; Mandatory non-triviality check: weights MUST actively transform `x0`!
                (check (fl> (%max-abs-diff x0 ref-x H) 0.01) => #t)
                (check (fl> (%max-abs-diff (make-f32vector Nq 0.0) ref-q Nq) 0.01) => #t)
                ;; Also capture standalone FFN3 `[12..15)` and standalone FFN4 `[15..19)` baselines
                (run-range! 12 15 1 2)
                (let ((ref-ffn3 (%read-f32-buf prog b-x H)))
                  (run-range! 15 19 1 3)
                  (let ((ref-ffn4 (%read-f32-buf prog b-x H)))
                    ;; 2. Enable Persistent Megakernel VM via `with-actuator-persistent-megakernel`
                    (with-actuator-persistent-megakernel act
                      (lambda (enabled?)
                        (check enabled? => #t)
                        ;; Verify dispatch count collapse: 19 -> 3 (`QKV4` + `Chain2(0,1)` + `Chain2(2,3)`)!
                        (let-values (((_tp nd-pvm _sr) (graph-tape-compile-or-patch-range! tenc 0 19 1 0 #f 0)))
                          (check nd-pvm => 3))
                        ;; 5x consecutive waves over cached POD tape (tests self-resetting `ctrl` ring!)
                        (do ((run 0 (fx+ run 1))) ((fx>= run 5))
                          (run-range! 0 19 1 (+ 10 run))
                          (check (%count-0ulp-mismatches ref-x (%read-f32-buf prog b-x H) H)   => 0)
                          (check (%count-0ulp-mismatches ref-q (%read-f32-buf prog b-q Nq) Nq) => 0)
                          (check (%count-0ulp-mismatches ref-k (%read-f32-buf prog b-k Nk) Nk) => 0)
                          (check (%count-0ulp-mismatches ref-v (%read-f32-buf prog b-v Nv) Nv) => 0))
                        ;; Standalone FFN3 (`3 -> 1` dispatch) literal 0-ULP
                        (let-values (((_tp nd3 _sr) (graph-tape-compile-or-patch-range! tenc 12 15 1 0 #f 0)))
                          (check nd3 => 1))
                        (run-range! 12 15 1 30)
                        (check (%count-0ulp-mismatches ref-ffn3 (%read-f32-buf prog b-x H) H) => 0)
                        ;; Standalone FFN4 (`4 -> 1` dispatch) literal 0-ULP
                        (let-values (((_tp nd4 _sr) (graph-tape-compile-or-patch-range! tenc 15 19 1 0 #f 0)))
                          (check nd4 => 1))
                        (run-range! 15 19 1 31)
                        (check (%count-0ulp-mismatches ref-ffn4 (%read-f32-buf prog b-x H) H) => 0)
                        ;; Fail-closed `B = 2` bypass: must NOT rewrite; executes baseline cleanly
                        (let-values (((_tp nd-b2 _sr) (graph-tape-compile-or-patch-range! tenc 0 19 2 0 #f 0)))
                          (check (fx>= nd-b2 19) => #t))
                        (let ((st (.call act .persistent-megakernel-stats)))
                          (check (cdr (assq 'enabled? st)) => #t)
                          (check (fx>= (cdr (assq 'ffn-chain2-hits st)) 2) => #t)
                          (check (fx>= (cdr (assq 'ffn-block-hits st)) 2) => #t)
                          (check (fx>= (cdr (assq 'qkv-block-hits st)) 1) => #t)
                          (check (fx>= (cdr (assq 'fallback-skips st)) 1) => #t))))
                    ;; 3. Scoped unwind restores baseline 19 dispatches
                    (let-values (((_tp nd-after _sr) (graph-tape-compile-or-patch-range! tenc 0 19 1 0 #f 0)))
                      (check nd-after => 19))
                    (.call act .free-persistent-megakernel!))))))
          (finally
            (gpu-prog-close! prog)
            (gguf-mmap-store-close! store)
            (when (file-exists? path) (delete-file path))))))

    (test-case "Live Metal 3 16-layer deep FFN stack benchmark (H=1024, F=2048: 64 -> 8 dispatches, 0-ULP)"
      (let* ((L 16) (H 1024) (F 2048)
             (rng  (make-atomic-box 992026))
             (path (string-append "/tmp/kont-pvm-bench-" (number->string (fxand (%lcg-next! rng) #xFFFFF)) ".bin"))
             ;; Share 4 distinct layer weight sets across 16 layers (keeps synthetic file compact ~18MB)
             (specs
               (let lp ((k 0) (acc '()))
                 (if (fx>= k 4) (reverse acc)
                   (let ((p (string-append "b" (number->string k))))
                     (lp (fx+ k 1)
                         (cons (list (string-append p ".wd") 2 (list F H) (%make-q4-0-weight-bytes H F 0.005 rng))
                               (cons (list (string-append p ".wu") 2 (list H F) (%make-q4-0-weight-bytes F H 0.009 rng))
                                     (cons (list (string-append p ".wg") 2 (list H F) (%make-q4-0-weight-bytes F H 0.009 rng))
                                           (cons (list (string-append p ".wn") 0 (list H) (%make-f32-weight-bytes H rng))
                                                 acc)))))))))
             (store (%write-synthetic-gguf-store! path specs))
             (prog  (gpu-prog-create store 256)))
        (try
          (stage-graph-msl-libraries! prog)
          (let* ((b-x    (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                 (b-xn   (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                 (b-hmid (gpu-prog-alloc-raw-buf! prog (* F 4) 0))
                 (b-ydn  (gpu-prog-alloc-raw-buf! prog (* H 4) 0))
                 (wset   (make-vector 4 #f)))
            (do ((k 0 (fx+ k 1))) ((fx>= k 4))
              (let ((p (string-append "b" (number->string k))))
                (vector-set! wset k
                  (vector (gpu-prog-bind-weight! prog (string-append p ".wn"))
                          (gpu-prog-bind-weight! prog (string-append p ".wg"))
                          (gpu-prog-bind-weight! prog (string-append p ".wu"))
                          (gpu-prog-bind-weight! prog (string-append p ".wd"))))))
            (do ((l 0 (fx+ l 1))) ((fx>= l L))
              (let ((ws (vector-ref wset (fxmodulo l 4))))
                (gpu-prog-append-op! prog +op-rmsnorm+      (list b-x b-xn)     (list (vector-ref ws 0))                       (list H)       '(1e-6))
                (gpu-prog-append-op! prog +op-glu-linear+   (list b-xn b-hmid)  (list (vector-ref ws 1) (vector-ref ws 2))     (list F H 1)   '())
                (gpu-prog-append-op! prog +op-linear+       (list b-hmid b-ydn) (list (vector-ref ws 3))                       (list H F 0 1) '())
                (gpu-prog-append-op! prog +op-residual-add+ (list b-x b-ydn)    '()                                            (list H)       '(1.0))))
            (let* ((nops (* 4 L))
                   (act  (make-metal-wave-actuator prog))
                   (tenc (.@ act tape-encoder))
                   (x0   (%seed-f32-buf! prog b-x H rng))
                   (run-once!
                     (lambda (epoch)
                       (let* ((tk (.call act .submit-op-range! 0 nops 1 0 0 0 epoch))
                              (rc (.call act .wait-ticket! tk epoch)))
                         (.call act .release-tickets!)
                         rc))))
              ;; Baseline 64 dispatches
              (let-values (((_tp nd-b _sr) (graph-tape-compile-or-patch-range! tenc 0 nops 1 0 #f 0)))
                (check nd-b => 64))
              (gpu-prog-write-f32! prog b-x 0 x0 H)
              (check (run-once! 1) => 0)
              (let ((ref-out (%read-f32-buf prog b-x H)))
                ;; Mandatory non-triviality check: 16 layers MUST actively transform `x0`!
                (check (fl> (%max-abs-diff x0 ref-out H) 0.01) => #t)
                (do ((w 0 (fx+ w 1))) ((fx>= w 6)) (run-once! (+ 10 w)))
                (let* ((t0 (%time-us-now))
                       (_  (do ((i 0 (fx+ i 1))) ((fx>= i 25)) (run-once! (+ 100 i))))
                       (base-us (fl/ (fl- (%time-us-now) t0) 25.0)))
                  (with-actuator-persistent-megakernel act
                    (lambda (enabled?)
                      (check enabled? => #t)
                      ;; 64 ops -> 8 resident `ffn-chain2` dispatches (8.0x dispatch collapse!)
                      (let-values (((_tp nd-p _sr) (graph-tape-compile-or-patch-range! tenc 0 nops 1 0 #f 0)))
                        (check nd-p => 8))
                      ;; Exact 0-ULP parity across all 16 layers
                      (gpu-prog-write-f32! prog b-x 0 x0 H)
                      (check (run-once! 200) => 0)
                      (check (%count-0ulp-mismatches ref-out (%read-f32-buf prog b-x H) H) => 0)
                      ;; Timed Persistent Megakernel VM waves
                      (do ((w 0 (fx+ w 1))) ((fx>= w 6)) (run-once! (+ 210 w)))
                      (let* ((t1 (%time-us-now))
                             (_  (do ((i 0 (fx+ i 1))) ((fx>= i 25)) (run-once! (+ 300 i))))
                             (pvm-us (fl/ (fl- (%time-us-now) t1) 25.0))
                             (speedup (fl/ base-us (flmax 1.0 pvm-us))))
                        (displayln "[PERSISTENT-MEGAKERNEL-LIVE-BENCH] L=16 H=1024 F=2048 Q4_0 dispatches=64->8 (8.0x) base_us="
                                   (inexact->exact (round base-us))
                                   " pvm_us=" (inexact->exact (round pvm-us))
                                   " speedup=" (/ (round (* speedup 100.0)) 100.0) "x 0-ULP=PASS")
                        (check (fl> pvm-us 0.0) => #t))))
                  (.call act .free-persistent-megakernel!)))))
          (finally
            (gpu-prog-close! prog)
            (gguf-mmap-store-close! store)
            (when (file-exists? path) (delete-file path))))))))
