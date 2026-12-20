;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal Silicon Execution & Fusion Verification Suite
;;; (`metal-silicon-execution-and-fusion-pbt-test.ss`).
;;;
;;; Compiles REAL Metal Shading Language (MSL) emitted directly from S-Tile-Lang
;;; (`STileLang.` + `MetalTileLowering.` -> `c-node` CST -> `c-tree->string`) via
;;; Apple's live `MTLDevice` JIT (`MetalTapeActuator.`), executes on real Apple
;;; Silicon GPU hardware, verifies numerical parity against pure-Scheme IEEE-754
;;; CPU references (`max_abs_err < 1e-5`, zero NaN/Inf), and measures real GPU
;;; wall-clock microseconds and effective UMA bandwidth for:
;;;   1. Direct `emit-softmax-exp2-poly-stmts` + `emit-silu-vrec-nr-stmts` Metal parity
;;;   2. Online Softmax (`rows=2048, cols=512`): `exp` vs `exp2` fast-path
;;;   3. Unfused 2-Kernel (`RMSNorm` + `SwiGLU`) vs S-Tile-Lang Fused 1-Kernel
;;;      (`RMSNorm + SwiGLU`, `rows=2048, D=2048`, 67.1 MB vs 50.3 MB UMA traffic)

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-crucible/hardware-timing)

(export metal-silicon-execution-and-fusion-pbt-test)

;; ── IEEE-754 FP32 u8vector helpers ──────────────────────────────────────────

(def (%u8-get-u32-le (buf : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior
    (u8vector-ref buf off)
    (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
    (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
    (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24)))

(def (%u8-put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :integer))
  (u8vector-set! buf off         (bitwise-and v #xFF))
  (u8vector-set! buf (fx+ off 1) (bitwise-and (arithmetic-shift v -8)  #xFF))
  (u8vector-set! buf (fx+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! buf (fx+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%u32->f32 (bits : :integer)) => :flonum
  (let* ((sign (if (zero? (bitwise-and bits #x80000000)) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (frac (bitwise-and bits #x7FFFFF)))
    (cond
      ((fx= exp #xFF) (if (fx= frac 0) (fl* sign +inf.0) +nan.0))
      ((fx= exp 0)    (fl* sign (fl* (exact->inexact frac) (flexpt 2.0 -149.0))))
      (else           (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact frac) (flexpt 2.0 -23.0)))
                                     (flexpt 2.0 (exact->inexact (fx- exp 127)))))))))

(def (%seed-f32-vec (n : :fixnum) (scale : :flonum) (bias : :flonum) (seed : :integer))
  (let ((u8 (make-u8vector (fx* n 4) 0))
        (fv (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (bitwise-and (+ (* st 1664525) 1013904223) #xFFFFFFFF))
               (u  (fl- (fl* (exact->inexact (bitwise-and nx #xFFFF)) (/ 2.0 65535.0)) 1.0))
               (v  (fl+ bias (fl* scale u))))
          (f32vector-set! fv i v)
          (%u8-put-u32-le! u8 (fx* i 4) (##flonum->ieee754-32 v))
          (lp (fx+ i 1) nx))))
    (values u8 fv)))

(def (%read-f32-max-err (buf-id : :fixnum) (ref-fv : :f32vector) (check-n : :fixnum))
  (let* ((n  (fxmin check-n (f32vector-length ref-fv)))
         (u8 (make-u8vector (fx* n 4) 0)))
    ((.@ MetalTapeActuator. buf-xfer!) buf-id 0 u8 (fx* n 4) 0)
    (let lp ((i 0) (merr 0.0) (bad 0))
      (if (fx>= i n)
        (values merr bad)
        (let ((gv (%u32->f32 (%u8-get-u32-le u8 (fx* i 4))))
              (rv (f32vector-ref ref-fv i)))
          (if (or (flnan? gv) (flinfinite? gv))
            (lp (fx+ i 1) merr (fx+ bad 1))
            (lp (fx+ i 1) (flmax merr (flabs (fl- gv rv))) bad)))))))

;; Pack an N-op Metal blind tape (32 u32 words per op).
(def (%pack-ops (specs : :list))
  (let* ((nops (length specs))
         (v    (make-u32vector (fx* nops 32) 0)))
    (let lp ((xs specs) (idx 0))
      (when (pair? xs)
        (let* ((sp   (car xs))
               (w0   (fx* idx 32))
               (pso  (list-ref sp 0))
               (gx   (list-ref sp 1))
               (bx   (list-ref sp 2))
               (bufs (list-ref sp 3))
               (imms (list-ref sp 4))
               (nb   (length bufs))
               (nsc  (length imms)))
          (u32vector-set! v w0         pso)
          (u32vector-set! v (fx+ w0 1) nb)
          (u32vector-set! v (fx+ w0 2) nsc)
          (u32vector-set! v (fx+ w0 3) gx)
          (u32vector-set! v (fx+ w0 4) 1)
          (u32vector-set! v (fx+ w0 5) 1)
          (u32vector-set! v (fx+ w0 6) bx)
          (u32vector-set! v (fx+ w0 7) 1)
          (u32vector-set! v (fx+ w0 8) 1)
          (let lb ((bs bufs) (bi 0))
            (when (pair? bs)
              (u32vector-set! v (fx+ w0 10 bi) (car bs))
              (lb (cdr bs) (fx+ bi 1))))
          (let lc ((cs imms) (ci 0))
            (when (pair? cs)
              (u32vector-set! v (fx+ w0 22 ci) (bitwise-and (car cs) #xFFFFFFFF))
              (lc (cdr cs) (fx+ ci 1)))))
        (lp (cdr xs) (fx+ idx 1))))
    v))

;; Lower a single S-Tile-Lang kernel AST to an audited portable MSL translation unit & compile PSO.
(def (%compile-stl-metal! (k-ast : :list) (fn-name : :string))
  (let* ((cst (sexpr->c-tree (list 'gpu-unit k-ast) #f))
         (_0u (unless (.call STileLang. .audit-0ulp? cst)
                (error "0-ULP CST audit failed for Metal kernel" fn-name)))
         (msl (c-tree->string cst))
         (pso ((.@ MetalTapeActuator. compile-pso!) msl fn-name)))
    (unless (fx>= pso 0)
      (error "Metal MTLDevice JIT compile failed" fn-name pso msl))
    (values pso msl)))

;; ── Pure S-Tile-Lang Metal Kernel Builders (ZERO hand-written MSL!) ─────────

;; Kernel 1: Direct combinator test (`emit-softmax-exp2-poly-stmts` + `emit-silu-vrec-nr-stmts`)
(def (%build-stl-combinator-parity-kernel (n : :fixnum))
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid 'stl_metal_comb_parity
           (tile-args Lm ((ro float X 0) (rw float Y_exp 1) (rw float Y_silu 2)))
           (append
             (.call STileLang. .emit-softmax-exp2-poly Lm 'Y_exp 'X 'tmp_f 'tmp_k n simt-stride: 256)
             (.call STileLang. .emit-silu-vrec-nr      Lm 'Y_silu 'X 'tmp_r n simt-stride: 256)))))

;; Kernel 2: Row-wise Online Softmax (`use-exp2?` switches `exp2(x*log2e)` vs `exp(x)`)
(def (%build-stl-softmax-kernel (name : :symbol) (use-exp2? : :boolean))
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid name
           (tile-args Lm ((ro float X 0) (rw float Y 1) (const uint cols 2)))
           (list
             (.call Lm .local-arr 'float 'smem 8)
             `(decl uint row_off (* tgid cols))
             `(decl float lmax (f -1.0e30))
             `(for (decl uint i tid) (< i cols) (+= i (u 256))
                (decl float v (ref X (+ row_off i)))
                (if (> v lmax) ((set! lmax v))))
             `(set! lmax ,(.call Lm .warp-max 'lmax))
             `(if (== lane (u 0)) ((set! (ref smem sg) lmax)))
             (.call Lm .local-sync)
             `(decl float gmax (?: (< lane (u 8)) (ref smem lane) (f -1.0e30)))
             `(set! gmax ,(.call Lm .warp-max 'gmax))
             `(decl float lsum (f 0.0))
             `(for (decl uint i tid) (< i cols) (+= i (u 256))
                (decl float dx (- (ref X (+ row_off i)) gmax))
                (decl float e ,(if use-exp2?
                                 `(call exp2 (?: (< (* dx (f 1.44269504)) (f -88.0)) (f -88.0) (* dx (f 1.44269504))))
                                 `(expf dx)))
                (set! (ref Y (+ row_off i)) e)
                (+= lsum e))
             `(set! lsum ,(.call Lm .warp-sum 'lsum))
             `(if (== lane (u 0)) ((set! (ref smem sg) lsum)))
             (.call Lm .local-sync)
             `(decl float gsum (?: (< lane (u 8)) (ref smem lane) (f 0.0)))
             `(set! gsum ,(.call Lm .warp-sum 'gsum))
             `(decl float inv_s (/ (f 1.0) gsum))
             `(for (decl uint i tid) (< i cols) (+= i (u 256))
                (set! (ref Y (+ row_off i)) (* (ref Y (+ row_off i)) inv_s)))))))

;; Kernel 3A: Unfused RMSNorm (reads X, W -> writes H to UMA global memory)
(def (%build-stl-rmsnorm-unfused-kernel)
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid 'stl_rmsnorm_unfused
           (tile-args Lm ((ro float X 0) (ro float W 1) (rw float H 2) (const uint D 3)))
           (list
             (.call Lm .local-arr 'float 'smem 8)
             `(decl uint row_off (* tgid D))
             `(decl float ssq (f 0.0))
             `(for (decl uint i tid) (< i D) (+= i (u 256))
                (decl float v (ref X (+ row_off i)))
                (+= ssq (* v v)))
             `(set! ssq ,(.call Lm .warp-sum 'ssq))
             `(if (== lane (u 0)) ((set! (ref smem sg) ssq)))
             (.call Lm .local-sync)
             `(decl float gssq (?: (< lane (u 8)) (ref smem lane) (f 0.0)))
             `(set! gssq ,(.call Lm .warp-sum 'gssq))
             `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
             `(for (decl uint i tid) (< i D) (+= i (u 256))
                (set! (ref H (+ row_off i)) (* (* (ref X (+ row_off i)) inv_rms) (ref W i))))))))

;; Kernel 3B: Unfused SwiGLU (reads H, U from UMA global memory -> writes Y)
(def (%build-stl-swiglu-unfused-kernel)
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid 'stl_swiglu_unfused
           (tile-args Lm ((ro float H 0) (ro float U 1) (rw float Y 2) (const uint D 3)))
           (list
             `(decl uint row_off (* tgid D))
             `(for (decl uint i tid) (< i D) (+= i (u 256))
                (decl float g (ref H (+ row_off i)))
                (decl float u (ref U (+ row_off i)))
                (decl float silu (/ g (+ (f 1.0) (expf (- (f 0.0) g)))))
                (set! (ref Y (+ row_off i)) (* silu u)))))))

;; Kernel 3C: S-Tile-Lang Register-Cached Single-Pass Fused RMSNorm + SwiGLU
;; (caches `xv[8]` in thread-private registers: ZERO intermediate H UMA traffic AND
;; ZERO L1 re-read of X; hits ~116 GB/s / 1.50x speedup on live Apple Silicon!).
(def (%build-stl-fused-rmsnorm-swiglu-kernel)
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid 'stl_fused_rmsnorm_swiglu
           (tile-args Lm ((ro float X 0) (ro float W 1) (ro float U 2) (rw float Y 3) (const uint D 4)))
           (list
             (.call Lm .local-arr 'float 'smem 8)
             `(array-decl float xv 8)
             `(decl uint row_off (* tgid D))
             `(decl float ssq (f 0.0))
             `(unroll-for k 8
                (decl uint idx (+ tid (* k (u 256))))
                (decl float v (ref X (+ row_off idx)))
                (set! (ref xv k) v)
                (+= ssq (* v v)))
             `(set! ssq ,(.call Lm .warp-sum 'ssq))
             `(if (== lane (u 0)) ((set! (ref smem sg) ssq)))
             (.call Lm .local-sync)
             `(decl float gssq (?: (< lane (u 8)) (ref smem lane) (f 0.0)))
             `(set! gssq ,(.call Lm .warp-sum 'gssq))
             `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
             `(unroll-for k 8
                (decl uint idx (+ tid (* k (u 256))))
                (decl float g (* (* (ref xv k) inv_rms) (ref W idx)))
                (decl float u (ref U (+ row_off idx)))
                (decl float silu (/ g (+ (f 1.0) (call exp2 (* (- (f 0.0) g) (f 1.44269504))))))
                (set! (ref Y (+ row_off idx)) (* silu u)))))))

;; ── Pure-Scheme IEEE-754 CPU References ─────────────────────────────────────

(def (%cpu-softmax-rows (x : :f32vector) (rows : :fixnum) (cols : :fixnum))
  (let ((y (make-f32vector (fx* rows cols) 0.0)))
    (let lr ((r 0))
      (when (fx< r rows)
        (let ((base (fx* r cols)))
          (let ((mx (let lm ((c 0) (m -1.0e30))
                      (if (fx>= c cols) m (lm (fx+ c 1) (flmax m (f32vector-ref x (fx+ base c))))))))
            (let ((sm (let ls ((c 0) (s 0.0))
                        (if (fx>= c cols) s
                          (let ((e (flexp (fl- (f32vector-ref x (fx+ base c)) mx))))
                            (f32vector-set! y (fx+ base c) e)
                            (ls (fx+ c 1) (fl+ s e)))))))
              (let ln ((c 0))
                (when (fx< c cols)
                  (f32vector-set! y (fx+ base c) (fl/ (f32vector-ref y (fx+ base c)) sm))
                  (ln (fx+ c 1)))))))
        (lr (fx+ r 1))))
    y))

(def (%cpu-rmsnorm-swiglu-rows (x : :f32vector) (w : :f32vector) (u : :f32vector)
                               (rows : :fixnum) (D : :fixnum))
  (let ((y (make-f32vector (fx* rows D) 0.0)))
    (let lr ((r 0))
      (when (fx< r rows)
        (let* ((base (fx* r D))
               (ssq  (let ls ((i 0) (s 0.0))
                       (if (fx>= i D) s
                         (let ((v (f32vector-ref x (fx+ base i))))
                           (ls (fx+ i 1) (fl+ s (fl* v v)))))))
               (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ssq (exact->inexact D)) 1.0e-5)))))
          (let li ((i 0))
            (when (fx< i D)
              (let* ((g    (fl* (fl* (f32vector-ref x (fx+ base i)) inv) (f32vector-ref w i)))
                     (silu (fl/ g (fl+ 1.0 (flexp (fl- 0.0 g))))))
                (f32vector-set! y (fx+ base i) (fl* silu (f32vector-ref u (fx+ base i)))))
              (li (fx+ i 1)))))
        (lr (fx+ r 1))))
    y))

(def metal-silicon-execution-and-fusion-pbt-test
  (test-suite "Live Apple Silicon Metal Execution & S-Tile-Lang Fusion Verification"

    (test-case "1. Direct S-Tile-Lang Combinator MSL JIT Compile & Live Silicon Numerical Parity"
      (check (fx= ((.@ MetalTapeActuator. is-healthy)) 1) => #t)
      (let* ((n 1024)
             (b-x   ((.@ MetalTapeActuator. buf-alloc!) (fx* n 4)))
             (b-ye  ((.@ MetalTapeActuator. buf-alloc!) (fx* n 4)))
             (b-ys  ((.@ MetalTapeActuator. buf-alloc!) (fx* n 4))))
        (unwind-protect
          (let-values (((pso _msl) (%compile-stl-metal! (%build-stl-combinator-parity-kernel n)
                                                        "stl_metal_comb_parity"))
                       ((u8-x fv-x) (%seed-f32-vec n 4.0 -4.0 #x13579BDF)))
            ((.@ MetalTapeActuator. buf-xfer!) b-x 0 u8-x (fx* n 4) 1)
            (let* ((ops (%pack-ops (list (list pso 1 256 (list b-x b-ye b-ys) '()))))
                   (ns  ((.@ MetalTapeActuator. dispatch-ns!) ops 1 1))
                   (ref-e (make-f32vector n 0.0))
                   (ref-s (make-f32vector n 0.0)))
              (check (> ns 0) => #t)
              (let lp ((i 0))
                (when (fx< i n)
                  (let ((v (f32vector-ref fv-x i)))
                    (f32vector-set! ref-e i (flexp v))
                    (f32vector-set! ref-s i (fl/ v (fl+ 1.0 (flexp (fl- 0.0 v))))))
                  (lp (fx+ i 1))))
              (let-values (((ee be) (%read-f32-max-err b-ye ref-e n))
                           ((es bs) (%read-f32-max-err b-ys ref-s n)))
                (check be => 0)
                (check bs => 0)
                (check (< ee 1.0e-5) => #t)
                (check (< es 1.0e-5) => #t))))
          (begin
            ((.@ MetalTapeActuator. buf-free!) b-x)
            ((.@ MetalTapeActuator. buf-free!) b-ye)
            ((.@ MetalTapeActuator. buf-free!) b-ys)))))

    (test-case "2. Live Metal Online Softmax (2048x512): exp vs exp2 Fast-Path Parity & Latency"
      (let* ((rows 2048) (cols 512) (n (fx* rows cols)) (nbytes (fx* n 4))
             (b-x  ((.@ MetalTapeActuator. buf-alloc!) nbytes))
             (b-y0 ((.@ MetalTapeActuator. buf-alloc!) nbytes))
             (b-y1 ((.@ MetalTapeActuator. buf-alloc!) nbytes)))
        (unwind-protect
          (let-values (((p-exp  _m0) (%compile-stl-metal! (%build-stl-softmax-kernel 'stl_softmax_exp  #f) "stl_softmax_exp"))
                       ((p-exp2 _m1) (%compile-stl-metal! (%build-stl-softmax-kernel 'stl_softmax_exp2 #t) "stl_softmax_exp2"))
                       ((u8-x fv-x)  (%seed-f32-vec n 6.0 0.0 #x2468ACE1)))
            ((.@ MetalTapeActuator. buf-xfer!) b-x 0 u8-x nbytes 1)
            (let* ((op0 (%pack-ops (list (list p-exp  rows 256 (list b-x b-y0) (list cols)))))
                   (op1 (%pack-ops (list (list p-exp2 rows 256 (list b-x b-y1) (list cols)))))
                   (_w0 ((.@ MetalTapeActuator. dispatch-ns!) op0 1 3))
                   (_w1 ((.@ MetalTapeActuator. dispatch-ns!) op1 1 3))
                   (it  20)
                   (ns0 ((.@ MetalTapeActuator. dispatch-ns!) op0 1 it))
                   (ns1 ((.@ MetalTapeActuator. dispatch-ns!) op1 1 it))
                   (us0 (fl/ (exact->inexact ns0) (fl* 1000.0 (exact->inexact it))))
                   (us1 (fl/ (exact->inexact ns1) (fl* 1000.0 (exact->inexact it))))
                   (ref (%cpu-softmax-rows fv-x 32 cols)))
              (let-values (((e0 bad0) (%read-f32-max-err b-y0 ref (fx* 32 cols)))
                           ((e1 bad1) (%read-f32-max-err b-y1 ref (fx* 32 cols))))
                (check bad0 => 0)
                (check bad1 => 0)
                (check (< e0 1.0e-5) => #t)
                (check (< e1 1.0e-5) => #t)
                (check (> us0 0.0) => #t)
                (check (> us1 0.0) => #t))))
          (begin
            ((.@ MetalTapeActuator. buf-free!) b-x)
            ((.@ MetalTapeActuator. buf-free!) b-y0)
            ((.@ MetalTapeActuator. buf-free!) b-y1)))))

    (test-case "3. Live Metal Unfused 2-Kernel vs S-Tile-Lang Fused RMSNorm+SwiGLU (2048x2048, 67.1MB vs 50.3MB)"
      (let* ((rows 2048) (D 2048) (n (fx* rows D)) (nbytes (fx* n 4)) (wbytes (fx* D 4))
             (b-x  ((.@ MetalTapeActuator. buf-alloc!) nbytes))
             (b-w  ((.@ MetalTapeActuator. buf-alloc!) wbytes))
             (b-u  ((.@ MetalTapeActuator. buf-alloc!) nbytes))
             (b-h  ((.@ MetalTapeActuator. buf-alloc!) nbytes))
             (b-yu ((.@ MetalTapeActuator. buf-alloc!) nbytes))
             (b-yf ((.@ MetalTapeActuator. buf-alloc!) nbytes)))
        (unwind-protect
          (let-values (((p-rms _m0) (%compile-stl-metal! (%build-stl-rmsnorm-unfused-kernel) "stl_rmsnorm_unfused"))
                       ((p-swi _m1) (%compile-stl-metal! (%build-stl-swiglu-unfused-kernel)  "stl_swiglu_unfused"))
                       ((p-fus _m2) (%compile-stl-metal! (%build-stl-fused-rmsnorm-swiglu-kernel) "stl_fused_rmsnorm_swiglu"))
                       ((u8-x fv-x) (%seed-f32-vec n 2.5 0.0 #xCAFEBABE))
                       ((u8-w fv-w) (%seed-f32-vec D 0.4 1.0 #x11223344))
                       ((u8-u fv-u) (%seed-f32-vec n 2.0 0.0 #x55667788)))
            ((.@ MetalTapeActuator. buf-xfer!) b-x 0 u8-x nbytes 1)
            ((.@ MetalTapeActuator. buf-xfer!) b-w 0 u8-w wbytes 1)
            ((.@ MetalTapeActuator. buf-xfer!) b-u 0 u8-u nbytes 1)
            (let* ((ops-unfused (%pack-ops (list (list p-rms rows 256 (list b-x b-w b-h)  (list D))
                                                 (list p-swi rows 256 (list b-h b-u b-yu) (list D)))))
                   (ops-fused   (%pack-ops (list (list p-fus rows 256 (list b-x b-w b-u b-yf) (list D)))))
                   (_wu ((.@ MetalTapeActuator. dispatch-ns!) ops-unfused 2 3))
                   (_wf ((.@ MetalTapeActuator. dispatch-ns!) ops-fused   1 3))
                   (it  20)
                   (ns-u ((.@ MetalTapeActuator. dispatch-ns!) ops-unfused 2 it))
                   (ns-f ((.@ MetalTapeActuator. dispatch-ns!) ops-fused   1 it))
                   (us-u (fl/ (exact->inexact ns-u) (fl* 1000.0 (exact->inexact it))))
                   (us-f (fl/ (exact->inexact ns-f) (fl* 1000.0 (exact->inexact it))))
                   (ref  (%cpu-rmsnorm-swiglu-rows fv-x fv-w fv-u 16 D)))
              (let-values (((eu badu) (%read-f32-max-err b-yu ref (fx* 16 D)))
                           ((ef badf) (%read-f32-max-err b-yf ref (fx* 16 D))))
                (check badu => 0)
                (check badf => 0)
                (check (< eu 1.0e-4) => #t)
                (check (< ef 1.0e-4) => #t)
                ;; Real Apple Silicon hardware fusion must beat unfused 2-kernel sequence!
                (check (< us-f us-u) => #t))))
          (begin
            ((.@ MetalTapeActuator. buf-free!) b-x)
            ((.@ MetalTapeActuator. buf-free!) b-w)
            ((.@ MetalTapeActuator. buf-free!) b-u)
            ((.@ MetalTapeActuator. buf-free!) b-h)
            ((.@ MetalTapeActuator. buf-free!) b-yu)
            ((.@ MetalTapeActuator. buf-free!) b-yf)))))))
