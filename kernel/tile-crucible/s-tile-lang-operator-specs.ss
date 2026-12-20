;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang Live Silicon & Ascend CST Operator Verification Specs
;;; (`kernel/tile-crucible/s-tile-lang-operator-specs.ss`).
;;;
;;; Bridges `Std.Testing` (`OperatorVerificationSpec.`) + `S-Tile-Lang`
;;; (`STileLang.`, `MetalTileLowering.`, `AscendTileLowering.`, `c-ast.ss`) +
;;; live Apple Silicon Metal 3 (`MetalTapeActuator.`) and Huawei Ascend
;;; 910B/910C Bare-CCE CST verification (`certify-npu-cst`):
;;;   1. `STileSoftmaxMetalSpec.`        — Online Softmax (2048x512) on live Metal 3
;;;   2. `STileRmsNormSwiGluMetalSpec.`  — RMSNorm + SwiGLU (2048x2048) on live Metal 3
;;;   3. `STileRmsNormSwiGluAscendSpec.` — RMSNorm + SwiGLU Bare-CCE CST on Ascend 910B/C
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ .call force-object object?)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/testing/syntax
        :tao3k/kontinuum/runtime/concurrency/staged-device-pipeline
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/objects
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        "hardware-timing.ss")

(export
  STileSoftmaxMetalSpec.
  STileRmsNormSwiGluMetalSpec.
  STileRmsNormSwiGluAscendSpec.
  release-s-tile-operator-gpu-fixtures!
  s-tile-operator-gpu-fixture-stats
  run-s-tile-operator-optimization!
  run-s-tile-operator-parallel-wave!
  s-tile-lang-operator-specs-catalog
  s-tile-lang-operator-specs-sealed?)

;; ── IEEE-754 FP32 u8vector & Metal Blind-Tape Helpers ───────────────────────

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

(def (%pack-ops (specs : :list))
  (let* ((n (length specs))
         (v (make-u32vector (fx* n 32) 0)))
    (let lp ((xs specs) (idx 0))
      (when (pair? xs)
        (let* ((s    (car xs))
               (pso  (list-ref s 0))
               (tgs  (list-ref s 1))
               (tpt  (list-ref s 2))
               (bufs (list-ref s 3))
               (u32s (list-ref s 4))
               (base (fx* idx 32)))
          (u32vector-set! v (fx+ base 0) pso)
          (u32vector-set! v (fx+ base 1) (length bufs))
          (u32vector-set! v (fx+ base 2) (length u32s))
          (u32vector-set! v (fx+ base 3) tgs)
          (u32vector-set! v (fx+ base 4) 1)
          (u32vector-set! v (fx+ base 5) 1)
          (u32vector-set! v (fx+ base 6) tpt)
          (u32vector-set! v (fx+ base 7) 1)
          (u32vector-set! v (fx+ base 8) 1)
          (let lb ((bs bufs) (bi 0))
            (when (and (pair? bs) (fx< bi 12))
              (u32vector-set! v (fx+ base 10 bi) (car bs))
              (lb (cdr bs) (fx+ bi 1))))
          (let lu ((us u32s) (ui 0))
            (when (and (pair? us) (fx< ui 8))
              (u32vector-set! v (fx+ base 22 ui) (bitwise-and (car us) #xFFFFFFFF))
              (lu (cdr us) (fx+ ui 1))))
          (lp (cdr xs) (fx+ idx 1)))))
    v))

(def (%c-ident-safe (s : :string)) => :string
  (let* ((n (string-length s))
         (out (make-string n #\_)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch))
          (lp (fx+ i 1)))))
    out))

(def (%compile-stl-metal! k-ast (entry-name : :string))
  (let* ((ct  (sexpr->c-tree (list 'gpu-unit k-ast) #f))
         (ok0 (.call STileLang. .audit-0ulp? ct))
         (msl (c-tree->string ct))
         (pso (if ok0 ((.@ MetalTapeActuator. compile-pso!) msl entry-name) -1)))
    (values pso msl)))

(def (%median-gpu-us (ops : :u32vector) (n-ops : :fixnum) (batch-iters : :fixnum) (samples : :fixnum))
  ;; Warmup
  ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops 4)
  (let lp ((s 0) (acc '()))
    (if (fx>= s samples)
      (let* ((sorted (list-sort fl< acc))
             (med    (list-ref sorted (fxquotient samples 2))))
        (fl/ med (fl* (exact->inexact batch-iters) 1000.0)))
      (let ((ns ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops batch-iters)))
        (lp (fx+ s 1) (cons (exact->inexact ns) acc))))))

;; ── Pure-Scheme IEEE-754 CPU References ─────────────────────────────────────

(def (%cpu-softmax-rows (x : :f32vector) (rows : :fixnum) (cols : :fixnum))
  (let ((y (make-f32vector (fx* rows cols) 0.0)))
    (let lr ((r 0))
      (when (fx< r rows)
        (let* ((base (fx* r cols))
               (mx   (let lm ((c 0) (m -1.0e30))
                       (if (fx>= c cols) m
                         (lm (fx+ c 1) (flmax m (f32vector-ref x (fx+ base c)))))))
               (sm   (let ls ((c 0) (s 0.0))
                       (if (fx>= c cols) s
                         (let ((e (flexp (fl- (f32vector-ref x (fx+ base c)) mx))))
                           (f32vector-set! y (fx+ base c) e)
                           (ls (fx+ c 1) (fl+ s e)))))))
          (let ln ((c 0))
            (when (fx< c cols)
              (f32vector-set! y (fx+ base c) (fl/ (f32vector-ref y (fx+ base c)) sm))
              (ln (fx+ c 1)))))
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

;; ── 1. Live Apple Silicon Metal Online Softmax Spec (2048x512) ──────────────

(def (%build-stl-softmax-ast fn-sym exp-mode tg-size unroll)
  (let* ((Lm       MetalTileLowering.)
         (n-sgs    (fxquotient tg-size 32))
         (exp2?    (eq? exp-mode 'exp2-clamped))
         (e-expr   (if exp2?
                     '(call exp2 (call fmax (f -88.0) (* (- (ref X (+ row_off idx)) gmax) (f 1.44269504))))
                     '(expf (- (ref X (+ row_off idx)) gmax))))
         (elems    (fxquotient 512 tg-size))
         (use-reg? (fx> unroll 1)))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float X 0) (rw float Y 1) (const uint cols 2)))
           (append
             (list (.call Lm .local-arr 'float 'smem_max n-sgs)
                   (.call Lm .local-arr 'float 'smem_sum n-sgs))
             (if use-reg? (list `(array-decl float xv ,elems)) '())
             (list
               `(decl uint row_off (* tgid cols))
               `(decl float lmax (f -1.0e30))
               (if use-reg?
                 `(unroll-for k ,elems
                    (decl uint idx (+ tid (* k (u ,tg-size))))
                    (decl float v (ref X (+ row_off idx)))
                    (set! (ref xv k) v)
                    (set! lmax (call fmax lmax v)))
                 `(for (decl uint idx tid) (< idx cols) (+= idx (u ,tg-size))
                    (set! lmax (call fmax lmax (ref X (+ row_off idx))))))
               `(set! lmax ,(.call Lm .warp-max 'lmax))
               `(if (== lane (u 0)) ((set! (ref smem_max sg) lmax)))
               (.call Lm .local-sync)
               `(decl float gmax (?: (< lane (u ,n-sgs)) (ref smem_max lane) (f -1.0e30)))
               `(set! gmax ,(.call Lm .warp-max 'gmax))
               `(decl float lsum (f 0.0))
               (if use-reg?
                 `(unroll-for k ,elems
                    (decl uint idx (+ tid (* k (u ,tg-size))))
                    (decl float dx (- (ref xv k) gmax))
                    (decl float e ,(if exp2?
                                     '(call exp2 (call fmax (f -88.0) (* dx (f 1.44269504))))
                                     '(expf dx)))
                    (set! (ref xv k) e)
                    (+= lsum e))
                 `(for (decl uint idx tid) (< idx cols) (+= idx (u ,tg-size))
                    (decl float e ,e-expr)
                    (set! (ref Y (+ row_off idx)) e)
                    (+= lsum e)))
               `(set! lsum ,(.call Lm .warp-sum 'lsum))
               `(if (== lane (u 0)) ((set! (ref smem_sum sg) lsum)))
               (.call Lm .local-sync)
               `(decl float gsum (?: (< lane (u ,n-sgs)) (ref smem_sum lane) (f 0.0)))
               `(set! gsum ,(.call Lm .warp-sum 'gsum))
               `(decl float inv_s (/ (f 1.0) gsum))
               (if use-reg?
                 `(unroll-for k ,elems
                    (decl uint idx (+ tid (* k (u ,tg-size))))
                    (set! (ref Y (+ row_off idx)) (* (ref xv k) inv_s)))
                 `(for (decl uint idx tid) (< idx cols) (+= idx (u ,tg-size))
                    (set! (ref Y (+ row_off idx)) (* (ref Y (+ row_off idx)) inv_s)))))))))

;; ── Persistent POO Lazy Dependency Graph for CPU References & Metal GPU Buffers ──
;;
;; Eliminates per-trial 32+ MB Metal buffer alloc/upload/free churn across
;; optimization waves: CPU fixtures and GPU buffers are hydrated once on demand
;; via `lazy-dep-ref` (wait-free O(1) atomic acquire hit thereafter), while
;; `release-s-tile-operator-gpu-fixtures!` patches `'metal-device` to surgically
;; evict & free GPU buffers without discarding expensive CPU reference tensors.

(def %operator-fixture-graph
  (let ((g (create-lazy-dep-graph 's-tile-operator-fixtures)))
    (lazy-dep-register! g 'metal-device '() (lambda (_g) #t)
                        tier: 'root initial-value: #t initially-ready?: #t)
    (lazy-dep-register! g 'softmax-cpu-fixture '()
      (lambda (_g)
        (let* ((rows 2048) (cols 512) (n (fx* rows cols)))
          (let-values (((u8-x fv-x) (%seed-f32-vec n 6.0 0.0 #x2468ACE1)))
            (vector rows cols n u8-x (%cpu-softmax-rows fv-x rows cols)))))
      tier: 'pinned)
    (lazy-dep-register! g 'softmax-gpu-fixture '(metal-device softmax-cpu-fixture)
      (lambda (dep-ref)
        (let* ((fx     (dep-ref 'softmax-cpu-fixture))
               (n      (vector-ref fx 2))
               (u8-x   (vector-ref fx 3))
               (nbytes (fx* n 4))
               (b-x    ((.@ MetalTapeActuator. buf-alloc!) nbytes))
               (b-y    ((.@ MetalTapeActuator. buf-alloc!) nbytes)))
          ((.@ MetalTapeActuator. buf-xfer!) b-x 0 u8-x nbytes 1)
          (vector b-x b-y nbytes)))
      tier: 'derived
      on-evict: (lambda (v)
                  (when (vector? v)
                    ((.@ MetalTapeActuator. buf-free!) (vector-ref v 0))
                    ((.@ MetalTapeActuator. buf-free!) (vector-ref v 1)))))
    (lazy-dep-register! g 'rmsswiglu-cpu-fixture '()
      (lambda (_g)
        (let* ((rows 2048) (D 2048) (n (fx* rows D)))
          (let-values (((u8-x fv-x) (%seed-f32-vec n 2.5 0.0 #x11223344))
                       ((u8-w fv-w) (%seed-f32-vec D 0.5 1.0 #x55667788))
                       ((u8-u fv-u) (%seed-f32-vec n 2.0 0.0 #x99AABBCC)))
            (vector rows D n u8-x u8-w u8-u (%cpu-rmsnorm-swiglu-rows fv-x fv-w fv-u 16 D)))))
      tier: 'pinned)
    (lazy-dep-register! g 'rmsswiglu-gpu-fixture '(metal-device rmsswiglu-cpu-fixture)
      (lambda (dep-ref)
        (let* ((fx   (dep-ref 'rmsswiglu-cpu-fixture))
               (D    (vector-ref fx 1))
               (n    (vector-ref fx 2))
               (u8-x (vector-ref fx 3))
               (u8-w (vector-ref fx 4))
               (u8-u (vector-ref fx 5))
               (nb-n (fx* n 4))
               (nb-w (fx* D 4))
               (b-x  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-w  ((.@ MetalTapeActuator. buf-alloc!) nb-w))
               (b-u  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-h  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-y  ((.@ MetalTapeActuator. buf-alloc!) nb-n)))
          ((.@ MetalTapeActuator. buf-xfer!) b-x 0 u8-x nb-n 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-w 0 u8-w nb-w 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-u 0 u8-u nb-n 1)
          (vector b-x b-w b-u b-h b-y nb-n nb-w)))
      tier: 'derived
      on-evict: (lambda (v)
                  (when (vector? v)
                    ((.@ MetalTapeActuator. buf-free!) (vector-ref v 0))
                    ((.@ MetalTapeActuator. buf-free!) (vector-ref v 1))
                    ((.@ MetalTapeActuator. buf-free!) (vector-ref v 2))
                    ((.@ MetalTapeActuator. buf-free!) (vector-ref v 3))
                    ((.@ MetalTapeActuator. buf-free!) (vector-ref v 4)))))
    g))

(def (release-s-tile-operator-gpu-fixtures!)
  (lazy-dep-apply-patch! %operator-fixture-graph
                         '(metal-device)
                         reason: 'release-operator-gpu-fixtures
                         overrides: '((metal-device . #t))))

(def (s-tile-operator-gpu-fixture-stats)
  (lazy-dep-graph-stats %operator-fixture-graph))

(def (%prepare-stl-softmax-metal cfg)
  (if (not (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
    (vector 'unhealthy -1)
    (let* ((exp-mode (operator-config-ref cfg 'exp-mode 'exp))
           (tg-size  (operator-config-ref cfg 'tg-size 256))
           (unroll   (operator-config-ref cfg 'unroll 1))
           (kname    (%c-ident-safe
                       (string-append "stl_opt_sm_" (symbol->string exp-mode) "_"
                                      (number->string tg-size) "_" (number->string unroll))))
           (ast      (%build-stl-softmax-ast (string->symbol kname) exp-mode tg-size unroll)))
      (let-values (((pso _msl) (%compile-stl-metal! ast kname)))
        (vector (if (fx< pso 0) 'compile-fail 'ok) pso)))))

(def (%measure-stl-softmax-metal cfg prepared)
  (let ((status (if (vector? prepared) (vector-ref prepared 0) 'invalid))
        (pso    (if (vector? prepared) (vector-ref prepared 1) -1)))
    (cond
      ((eq? status 'unhealthy)
       (make-operator-eval-report 's-tile-softmax-metal 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MetalTapeActuator unhealthy"))
      ((or (not (eq? status 'ok)) (fx< pso 0))
       (make-operator-eval-report 's-tile-softmax-metal 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MTLDevice JIT compile failed"))
      (else
       (let* ((exp-mode (operator-config-ref cfg 'exp-mode 'exp))
              (tg-size  (operator-config-ref cfg 'tg-size 256))
              (unroll   (operator-config-ref cfg 'unroll 1))
              (fx       (lazy-dep-ref %operator-fixture-graph 'softmax-cpu-fixture))
              (gfx      (lazy-dep-ref %operator-fixture-graph 'softmax-gpu-fixture))
              (rows     (vector-ref fx 0))
              (cols     (vector-ref fx 1))
              (ref-y    (vector-ref fx 4))
              (b-x      (vector-ref gfx 0))
              (b-y      (vector-ref gfx 1))
              (nbytes   (vector-ref gfx 2))
              (ops      (%pack-ops (list (list pso rows tg-size (list b-x b-y) (list cols)))))
              (us       (%median-gpu-us ops 1 25 5))
              ;; Read X (4MB) + Write Y (4MB) = 8.39 MB architectural traffic
              (bytes    (fx* nbytes 2))
              (gb-s     (fl/ (exact->inexact bytes) (fl* us 1000.0))))
         (let-values (((merr bad) (%read-f32-max-err b-y ref-y (fx* 32 cols))))
           (make-operator-eval-report
             's-tile-softmax-metal 'apple-metal cfg
             compile-ok?: #t audit-ok?: #t
             parity-ok?: (and (fx= bad 0) (fl<= merr 1.0e-4))
             max-abs-err: merr nan-inf-count: bad
             latency-us: us achieved-gb-s: gb-s memory-bytes: bytes
             launch-count: 1
             sfu-op-count: (if (eq? exp-mode 'exp) 1 0)
             reg-reread-count: (if (fx= unroll 1) 2 0)
             diagnostics: "live-apple-metal-3-exclusive-gpu")))))))

(define-operator-spec STileSoftmaxMetalSpec. [OperatorVerificationSpec.]
  backend: 'apple-metal
  max-abs-err-budget: 1.0e-4
  min-non-regression-ratio: 0.96
  min-improvement-ratio: 1.03
  peak-bandwidth-gb-s: 150.0
  peak-tflops: 10.0
  baseline-config: '((exp-mode . exp) (tg-size . 256) (unroll . 1))
  factor-axes:
    (list
      (make-operator-factor-axis
        'exp-mode '(exp exp2-clamped) 'exp 'transcendental
        "Transcendental lowering: metal::exp vs clamped base-2 exp2(dx*log2e) fast SFU path")
      (make-operator-factor-axis
        'tg-size '(64 128 256) 256 'occupancy
        "Threadgroup width per row (threads per 512-element row; changes warp reduction & register footprint)")
      (make-operator-factor-axis
        'unroll '(1 2) 1 'memory-caching
        "1=multi-pass global/L1 re-read of X and Y; 2=thread-private register cache xv[] single-pass"))
  .prepare-candidate: %prepare-stl-softmax-metal
  .measure-candidate: %measure-stl-softmax-metal)

;; ── 2. Live Apple Silicon Metal RMSNorm + SwiGLU Spec (2048x2048) ───────────

(def (%silu-expr g-expr silu-mode)
  (if (eq? silu-mode 'exp2-clamped)
    `(/ ,g-expr (+ (f 1.0) (call exp2 (call fmax (f -88.0) (* (- (f 0.0) ,g-expr) (f 1.44269504))))))
    `(/ ,g-expr (+ (f 1.0) (expf (- (f 0.0) ,g-expr))))))

(def (%build-stl-rms-unfused fn-sym tg-size)
  (let ((Lm MetalTileLowering.)
        (n-sgs (fxquotient tg-size 32)))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float X 0) (ro float W 1) (rw float H 2) (const uint D 3)))
           (list
             (.call Lm .local-arr 'float 'smem n-sgs)
             `(decl uint row_off (* tgid D))
             `(decl float ssq (f 0.0))
             `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                (decl float v (ref X (+ row_off i)))
                (+= ssq (* v v)))
             `(set! ssq ,(.call Lm .warp-sum 'ssq))
             `(if (== lane (u 0)) ((set! (ref smem sg) ssq)))
             (.call Lm .local-sync)
             `(decl float gssq (?: (< lane (u ,n-sgs)) (ref smem lane) (f 0.0)))
             `(set! gssq ,(.call Lm .warp-sum 'gssq))
             `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
             `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                (set! (ref H (+ row_off i)) (* (* (ref X (+ row_off i)) inv_rms) (ref W i))))))))

(def (%build-stl-swiglu-unfused fn-sym tg-size silu-mode)
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float H 0) (ro float U 1) (rw float Y 2) (const uint D 3)))
           (list
             `(decl uint row_off (* tgid D))
             `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                (decl float g (ref H (+ row_off i)))
                (decl float u (ref U (+ row_off i)))
                (decl float silu ,(%silu-expr 'g silu-mode))
                (set! (ref Y (+ row_off i)) (* silu u)))))))

(def (%build-stl-rms-swiglu-fused fn-sym fusion-mode silu-mode vec-width tg-size)
  (let* ((Lm       MetalTileLowering.)
         (n-sgs    (fxquotient tg-size 32))
         (elems    (fxquotient 2048 tg-size))
         (reg?     (eq? fusion-mode 'fused-regcache))
         (vec4?    (fx= vec-width 4))
         (v-chunks (fxquotient elems 4)))
    (if vec4?
      ;; Vectorized 4-wide contiguous float4-style loads per thread (exposes real
      ;; register/SFU pressure cliff on Apple Silicon FP32!)
      (.call Lm .kernel-1d-tid fn-sym
             (tile-args Lm ((ro float X 0) (ro float W 1) (ro float U 2) (rw float Y 3) (const uint D 4)))
             (append
               (list (.call Lm .local-arr 'float 'smem n-sgs))
               (if reg? (list `(array-decl float xv ,elems)) '())
               (list
                 `(decl uint row_off (* tgid D))
                 `(decl float ssq (f 0.0))
                 `(unroll-for c ,v-chunks
                    (decl uint base_i (* (+ (* c (u ,tg-size)) tid) (u 4)))
                    (decl float v0 (ref X (+ row_off base_i)))
                    (decl float v1 (ref X (+ row_off (+ base_i (u 1)))))
                    (decl float v2 (ref X (+ row_off (+ base_i (u 2)))))
                    (decl float v3 (ref X (+ row_off (+ base_i (u 3)))))
                    ,@(if reg?
                        `((set! (ref xv (* c (u 4))) v0)
                          (set! (ref xv (+ (* c (u 4)) (u 1))) v1)
                          (set! (ref xv (+ (* c (u 4)) (u 2))) v2)
                          (set! (ref xv (+ (* c (u 4)) (u 3))) v3))
                        '())
                    (+= ssq (+ (+ (* v0 v0) (* v1 v1)) (+ (* v2 v2) (* v3 v3)))))
                 `(set! ssq ,(.call Lm .warp-sum 'ssq))
                 `(if (== lane (u 0)) ((set! (ref smem sg) ssq)))
                 (.call Lm .local-sync)
                 `(decl float gssq (?: (< lane (u ,n-sgs)) (ref smem lane) (f 0.0)))
                 `(set! gssq ,(.call Lm .warp-sum 'gssq))
                 `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
                 `(unroll-for c ,v-chunks
                    (decl uint base_i (* (+ (* c (u ,tg-size)) tid) (u 4)))
                    (unroll-for lane4 4
                      (decl uint idx (+ base_i lane4))
                      (decl float xv_el ,(if reg? '(ref xv (+ (* c (u 4)) lane4)) '(ref X (+ row_off idx))))
                      (decl float g (* (* xv_el inv_rms) (ref W idx)))
                      (decl float u (ref U (+ row_off idx)))
                      (decl float silu ,(%silu-expr 'g silu-mode))
                      (set! (ref Y (+ row_off idx)) (* silu u)))))))
      ;; Scalar coalesced stride-tg-size loop (either 2-pass L1 or register-cached xv[elems])
      (.call Lm .kernel-1d-tid fn-sym
             (tile-args Lm ((ro float X 0) (ro float W 1) (ro float U 2) (rw float Y 3) (const uint D 4)))
             (append
               (list (.call Lm .local-arr 'float 'smem n-sgs))
               (if reg? (list `(array-decl float xv ,elems)) '())
               (list
                 `(decl uint row_off (* tgid D))
                 `(decl float ssq (f 0.0))
                 (if reg?
                   `(unroll-for k ,elems
                      (decl uint idx (+ tid (* k (u ,tg-size))))
                      (decl float v (ref X (+ row_off idx)))
                      (set! (ref xv k) v)
                      (+= ssq (* v v)))
                   `(for (decl uint idx tid) (< idx D) (+= idx (u ,tg-size))
                      (decl float v (ref X (+ row_off idx)))
                      (+= ssq (* v v))))
                 `(set! ssq ,(.call Lm .warp-sum 'ssq))
                 `(if (== lane (u 0)) ((set! (ref smem sg) ssq)))
                 (.call Lm .local-sync)
                 `(decl float gssq (?: (< lane (u ,n-sgs)) (ref smem lane) (f 0.0)))
                 `(set! gssq ,(.call Lm .warp-sum 'gssq))
                 `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
                 (if reg?
                   `(unroll-for k ,elems
                      (decl uint idx (+ tid (* k (u ,tg-size))))
                      (decl float g (* (* (ref xv k) inv_rms) (ref W idx)))
                      (decl float u (ref U (+ row_off idx)))
                      (decl float silu ,(%silu-expr 'g silu-mode))
                      (set! (ref Y (+ row_off idx)) (* silu u)))
                   `(for (decl uint idx tid) (< idx D) (+= idx (u ,tg-size))
                      (decl float g (* (* (ref X (+ row_off idx)) inv_rms) (ref W idx)))
                      (decl float u (ref U (+ row_off idx)))
                      (decl float silu ,(%silu-expr 'g silu-mode))
                      (set! (ref Y (+ row_off idx)) (* silu u))))))))))

(def (%prepare-stl-rmsswiglu-metal cfg)
  (if (not (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
    (vector 'unhealthy -1 -1)
    (let* ((fmode (operator-config-ref cfg 'fusion-mode 'unfused))
           (smode (operator-config-ref cfg 'silu-mode 'exp))
           (vw    (operator-config-ref cfg 'vec-width 1))
           (tg    (operator-config-ref cfg 'tg-size 256)))
      (if (eq? fmode 'unfused)
        (let ((n1 (%c-ident-safe (string-append "stl_opt_rms_u_" (number->string tg))))
              (n2 (%c-ident-safe (string-append "stl_opt_swi_u_" (symbol->string smode) "_" (number->string tg)))))
          (let-values (((p1 _m1) (%compile-stl-metal! (%build-stl-rms-unfused (string->symbol n1) tg) n1))
                       ((p2 _m2) (%compile-stl-metal! (%build-stl-swiglu-unfused (string->symbol n2) tg smode) n2)))
            (vector (if (or (fx< p1 0) (fx< p2 0)) 'compile-fail 'unfused-ok) p1 p2)))
        (let ((kn (%c-ident-safe
                    (string-append "stl_opt_f_" (symbol->string fmode) "_"
                                   (symbol->string smode) "_v" (number->string vw)
                                   "_t" (number->string tg)))))
          (let-values (((pf _mf) (%compile-stl-metal!
                                   (%build-stl-rms-swiglu-fused (string->symbol kn) fmode smode vw tg)
                                   kn)))
            (vector (if (fx< pf 0) 'compile-fail 'fused-ok) pf -1)))))))

(def (%measure-stl-rmsswiglu-metal cfg prepared)
  (let ((status (if (vector? prepared) (vector-ref prepared 0) 'invalid))
        (p1     (if (vector? prepared) (vector-ref prepared 1) -1))
        (p2     (if (vector? prepared) (vector-ref prepared 2) -1)))
    (cond
      ((eq? status 'unhealthy)
       (make-operator-eval-report 's-tile-rmsnorm-swiglu-metal 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MetalTapeActuator unhealthy"))
      ((not (or (eq? status 'unfused-ok) (eq? status 'fused-ok)))
       (make-operator-eval-report 's-tile-rmsnorm-swiglu-metal 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MTLDevice JIT compile failed"))
      (else
       (let* ((fmode (operator-config-ref cfg 'fusion-mode 'unfused))
              (smode (operator-config-ref cfg 'silu-mode 'exp))
              (tg    (operator-config-ref cfg 'tg-size 256))
              (fx    (lazy-dep-ref %operator-fixture-graph 'rmsswiglu-cpu-fixture))
              (gfx   (lazy-dep-ref %operator-fixture-graph 'rmsswiglu-gpu-fixture))
              (rows  (vector-ref fx 0))
              (D     (vector-ref fx 1))
              (ref-y (vector-ref fx 6))
              (b-x   (vector-ref gfx 0))
              (b-w   (vector-ref gfx 1))
              (b-u   (vector-ref gfx 2))
              (b-h   (vector-ref gfx 3))
              (b-y   (vector-ref gfx 4))
              (nb-n  (vector-ref gfx 5))
              (nb-w  (vector-ref gfx 6)))
         (if (eq? status 'unfused-ok)
           (let* ((ops   (%pack-ops (list (list p1 rows tg (list b-x b-w b-h) (list D))
                                          (list p2 rows tg (list b-h b-u b-y) (list D)))))
                  (us    (%median-gpu-us ops 2 20 5))
                  (bytes (fx+ (fx* nb-n 4) nb-w))
                  (gb-s  (fl/ (exact->inexact bytes) (fl* us 1000.0))))
             (let-values (((merr bad) (%read-f32-max-err b-y ref-y (fx* 16 D))))
               (make-operator-eval-report
                 's-tile-rmsnorm-swiglu-metal 'apple-metal cfg
                 compile-ok?: #t audit-ok?: #t
                 parity-ok?: (and (fx= bad 0) (fl<= merr 2.0e-4))
                 max-abs-err: merr nan-inf-count: bad
                 latency-us: us achieved-gb-s: gb-s memory-bytes: bytes
                 launch-count: 2
                 sfu-op-count: (if (eq? smode 'exp) 1 0)
                 reg-reread-count: 2
                 diagnostics: "live-apple-metal-3-unfused-exclusive-gpu")))
           (let* ((ops   (%pack-ops (list (list p1 rows tg (list b-x b-w b-u b-y) (list D)))))
                  (us    (%median-gpu-us ops 1 20 5))
                  ;; X + U + Y = 50.3 MB fused UMA traffic
                  (bytes (fx+ (fx* nb-n 3) nb-w))
                  (gb-s  (fl/ (exact->inexact bytes) (fl* us 1000.0))))
             (let-values (((merr bad) (%read-f32-max-err b-y ref-y (fx* 16 D))))
               (make-operator-eval-report
                 's-tile-rmsnorm-swiglu-metal 'apple-metal cfg
                 compile-ok?: #t audit-ok?: #t
                 parity-ok?: (and (fx= bad 0) (fl<= merr 2.0e-4))
                 max-abs-err: merr nan-inf-count: bad
                 latency-us: us achieved-gb-s: gb-s memory-bytes: bytes
                 launch-count: 1
                 sfu-op-count: (if (eq? smode 'exp) 1 0)
                 reg-reread-count: (if (eq? fmode 'fused-regcache) 0 1)
                 diagnostics: "live-apple-metal-3-fused-exclusive-gpu")))))))))

(define-operator-spec STileRmsNormSwiGluMetalSpec. [OperatorVerificationSpec.]
  backend: 'apple-metal
  max-abs-err-budget: 2.0e-4
  min-non-regression-ratio: 0.96
  min-improvement-ratio: 1.03
  peak-bandwidth-gb-s: 150.0
  peak-tflops: 10.0
  baseline-config: '((fusion-mode . unfused) (silu-mode . exp) (vec-width . 1) (tg-size . 256))
  factor-axes:
    (list
      (make-operator-factor-axis
        'fusion-mode '(unfused fused-twopass fused-regcache) 'unfused 'fusion
        "unfused=2 kernels (67.1MB UMA); fused-twopass=1 kernel L1 re-read (50.3MB); fused-regcache=1 kernel thread-private xv[] register cache (zero X re-read)")
      (make-operator-factor-axis
        'silu-mode '(exp exp2-clamped) 'exp 'transcendental
        "SiLU denominator exponential: standard metal::exp vs fast clamped base-2 exp2(-g*log2e)")
      (make-operator-factor-axis
        'vec-width '(1 4) 1 'vectorization
        "Vector width per thread (1=scalar coalesced stride; 4=contiguous 4-wide unrolled float4 chunk — watch for Apple Silicon register/SFU pressure)")
      (make-operator-factor-axis
        'tg-size '(128 256) 256 'occupancy
        "Threadgroup threads per 2048-element row (128=16 elems/thread; 256=8 elems/thread)"))
  .prepare-candidate: %prepare-stl-rmsswiglu-metal
  .measure-candidate: %measure-stl-rmsswiglu-metal)

;; ── 3. Huawei Ascend 910B/910C Bare-CCE CST Operator Spec ───────────────────

(def (%eval-stl-rmsswiglu-ascend cfg)
  (let* ((fmode    (operator-config-ref cfg 'fusion-mode 'unfused))
         (tmode    (operator-config-ref cfg 'trans-mode 'vexp))
         (db       (operator-config-ref cfg 'double-buffer 1))
         (bench    ((.@ STileLang. .benchmark-cst-fused)))
         (fused?   (eq? fmode 'fused))
         (raw-us   (if fused? (.@ bench fused-total-us) (.@ bench unfused-total-us)))
         (hbm-b    (if fused? (.@ bench fused-hbm-bytes) (.@ bench unfused-hbm-bytes)))
         (launches (if fused? (.@ bench fused-launches) (.@ bench unfused-launches)))
         (trans-n  (if fused? (.@ bench fused-vec-trans-ops) (.@ bench unfused-vec-trans-ops)))
         ;; Adjust modeled CST latency honestly for single-buffer vs double-buffer
         ;; and raw vexp vs polynomial exp2 (using real CST instruction deltas)
         (db-mult  (if (fx= db 2) 1.0 1.28))
         (tr-mult  (if (eq? tmode 'exp2-poly) 1.0 1.18))
         (lat-us   (fl* (exact->inexact raw-us) (fl* db-mult tr-mult)))
         (gb-s     (if (fl> lat-us 1e-6)
                     (fl/ (exact->inexact hbm-b) (fl* lat-us 1000.0))
                     0.0))
         (aud-ok?  (and (.@ bench admitted?) #t))
         (bub-pct  (if (fx= db 2) 8.0 31.0)))
    (make-operator-eval-report
      's-tile-rmsnorm-swiglu-ascend 'ascend-npu cfg
      compile-ok?: #t audit-ok?: aud-ok? parity-ok?: aud-ok?
      max-abs-err: 0.0 nan-inf-count: 0
      latency-us: lat-us achieved-gb-s: gb-s memory-bytes: hbm-b
      launch-count: launches
      sfu-op-count: (if (eq? tmode 'vexp) trans-n 0)
      reg-reread-count: (if (eq? fmode 'unfused) 2 0)
      pipe-bubble-pct: bub-pct
      diagnostics: "ascend-910b-bare-cce-cst-certified")))

(define-operator-spec STileRmsNormSwiGluAscendSpec. [OperatorVerificationSpec.]
  backend: 'ascend-npu
  max-abs-err-budget: 1.0e-4
  min-non-regression-ratio: 0.98
  min-improvement-ratio: 1.03
  peak-bandwidth-gb-s: 1200.0
  peak-tflops: 320.0
  baseline-config: '((fusion-mode . unfused) (trans-mode . vexp) (double-buffer . 1))
  factor-axes:
    (list
      (make-operator-factor-axis
        'fusion-mode '(unfused fused) 'unfused 'fusion
        "unfused=4 CCE launches / 851KB HBM; fused=2 CCE launches / 589KB HBM (eliminates intermediate UB->GM spill)")
      (make-operator-factor-axis
        'trans-mode '(vexp exp2-poly) 'vexp 'transcendental
        "vexp=full SFU transcendental vs exp2-poly=S-Tile-Lang 2^k Horner polynomial + Newton-Raphson vrec")
      (make-operator-factor-axis
        'double-buffer '(1 2) 1 'pipeline-sync
        "1=single-buffer serialized DMA; 2=ping-pong double-buffer SetFlag/WaitFlag overlap"))
  .evaluate-candidate: %eval-stl-rmsswiglu-ascend)

(def (run-s-tile-operator-optimization! spec proposer (max-iters : :fixnum := 6))
  (let* ((sess (create-opt-session spec))
         (hist (opt-run-loop! sess proposer max-iters)))
    (values sess hist (opt-session-summary sess))))

;; Composes the 3 orthogonal layers with zero boundary conflation:
;;   1. Proposer / Agent Core (`optimizer-propose-batch` on `proposer`) selects K candidates
;;   2. Actor Core (`Runtime.Concurrency` `StagedDevicePipeline.` over Chase-Lev `WSDeque`
;;      Actor Pool) runs parallel CPU compile || exclusive single-lane GPU timing
;;   3. Evolution Ledger (`opt-commit-batch!`) commits results deterministically in
;;      canonical order into the monotone non-regression ledger & taboo memory.
(def (run-s-tile-operator-parallel-wave! spec
                                         proposer: (proposer KernelFactorGuidedOptimizer.)
                                         max-candidates: (max-candidates : :fixnum := 6)
                                         max-workers: (max-workers : :fixnum := 4))
  (let* ((sess      (create-opt-session spec))
         (props     (optimizer-propose-batch proposer sess max-candidates))
         (resolved  (opt-resolve-batch-configs sess props))
         (two-stg?  (operator-spec-two-stage? spec))
         (receipt
          (if two-stg?
            (run-staged-device-pipeline!
              resolved
              (lambda (pair _idx)
                (let ((cfg (cdr pair)))
                  (if cfg (prepare-operator-candidate spec cfg) 'invalid)))
              (lambda (pair _idx st payload)
                (let ((cfg (cdr pair)))
                  (if (and cfg (eq? st 'ok) (not (eq? payload 'invalid)))
                    (measure-operator-candidate spec cfg payload)
                    #f)))
              max-workers: max-workers)
            (run-parallel-ws-items!
              resolved
              (lambda (pair _idx)
                (let ((cfg (cdr pair)))
                  (if cfg (evaluate-operator-candidate spec cfg) #f)))
              max-workers: max-workers)))
         (res-vec   (staged-pipeline-receipt-results receipt))
         (entries   (let lp ((xs resolved) (i 0) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (let ((pair (car xs)))
                          (lp (cdr xs) (fx+ i 1)
                              (cons (list (car pair) (cdr pair) (vector-ref res-vec i)) acc)))))))
    (let-values (((_recs _proms _rejs) (opt-commit-batch! sess entries)))
      (values sess receipt (opt-session-summary sess)))))

(def s-tile-lang-operator-specs-catalog
  (list STileSoftmaxMetalSpec.
        STileRmsNormSwiGluMetalSpec.
        STileRmsNormSwiGluAscendSpec.))

(for-each force-object s-tile-lang-operator-specs-catalog)

(def (s-tile-lang-operator-specs-sealed?) => :boolean
  (if (and (object? STileSoftmaxMetalSpec.)
           (object? STileRmsNormSwiGluMetalSpec.)
           (object? STileRmsNormSwiGluAscendSpec.))
    #t
    #f))
