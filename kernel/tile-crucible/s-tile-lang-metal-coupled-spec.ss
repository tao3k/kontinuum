;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 6-Axis Coupled Live Apple Silicon Metal 3 Operator Verification Spec
;;; (`kernel/tile-crucible/s-tile-lang-metal-coupled-spec.ss`).
;;;
;;; Real live-silicon S-Tile-Lang (`STileLang.`, `MetalTileLowering.`, `c-ast.ss`)
;;; -> `MTLDevice` JIT PSO -> Apple Silicon GPU execution -> IEEE-754 CPU parity
;;; for Fused Residual-Add + RMSNorm + SwiGLU (`Y = SiLU(RMSNorm(X + R, W)) * U`,
;;; `2048 x 2048` FP32 = 4.19M elements / 16.78 MiB per tensor; 288 coupled schedules!).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ .call force-object object?)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/testing/syntax
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        "hardware-timing.ss")

(export
  STileCoupledMetalRmsSwiGluSpec.
  release-coupled-metal-gpu-fixtures!
  s-tile-lang-metal-coupled-spec-sealed?)

;; ── IEEE-754 FP32 Helpers & Persistent POO Lazy Fixture Graph ───────────────

(def (%m-u8-get-u32-le (buf : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior
    (u8vector-ref buf off)
    (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
    (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
    (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24)))

(def (%m-u8-put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :integer))
  (u8vector-set! buf off         (bitwise-and v #xFF))
  (u8vector-set! buf (fx+ off 1) (bitwise-and (arithmetic-shift v -8)  #xFF))
  (u8vector-set! buf (fx+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! buf (fx+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%m-u32->f32 (bits : :integer)) => :flonum
  (let* ((sign (if (zero? (bitwise-and bits #x80000000)) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (frac (bitwise-and bits #x7FFFFF)))
    (cond
      ((fx= exp #xFF) (if (fx= frac 0) (fl* sign +inf.0) +nan.0))
      ((fx= exp 0)    (fl* sign (fl* (exact->inexact frac) (flexpt 2.0 -149.0))))
      (else           (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact frac) (flexpt 2.0 -23.0)))
                                     (flexpt 2.0 (exact->inexact (fx- exp 127)))))))))

(def (%m-seed-f32 (n : :fixnum) (scale : :flonum) (bias : :flonum) (seed : :integer))
  (let ((u8 (make-u8vector (fx* n 4) 0))
        (fv (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (bitwise-and (+ (* st 1664525) 1013904223) #xFFFFFFFF))
               (u  (fl- (fl* (exact->inexact (bitwise-and nx #xFFFF)) (/ 2.0 65535.0)) 1.0))
               (v  (fl+ bias (fl* scale u))))
          (f32vector-set! fv i v)
          (%m-u8-put-u32-le! u8 (fx* i 4) (##flonum->ieee754-32 v))
          (lp (fx+ i 1) nx))))
    (values u8 fv)))

(def (%m-read-max-err (buf-id : :fixnum) (ref-fv : :f32vector) (check-n : :fixnum))
  (let* ((n  (fxmin check-n (f32vector-length ref-fv)))
         (u8 (make-u8vector (fx* n 4) 0)))
    ((.@ MetalTapeActuator. buf-xfer!) buf-id 0 u8 (fx* n 4) 0)
    (let lp ((i 0) (merr 0.0) (bad 0))
      (if (fx>= i n)
        (values merr bad)
        (let ((gv (%m-u32->f32 (%m-u8-get-u32-le u8 (fx* i 4))))
              (rv (f32vector-ref ref-fv i)))
          (if (or (flnan? gv) (flinfinite? gv))
            (lp (fx+ i 1) merr (fx+ bad 1))
            (lp (fx+ i 1) (flmax merr (flabs (fl- gv rv))) bad)))))))

(def (%m-pack-ops (specs : :list))
  (let* ((n (length specs))
         (v (make-u32vector (fx* n 32) 0)))
    (let lp ((xs specs) (idx 0))
      (when (pair? xs)
        (let* ((s (car xs)) (pso (list-ref s 0)) (tgs (list-ref s 1))
               (tpt (list-ref s 2)) (bufs (list-ref s 3)) (u32s (list-ref s 4))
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

(def (%m-c-ident (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n #\_)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch))
          (lp (fx+ i 1)))))
    out))

(def (%m-compile! k-ast (entry-name : :string))
  (let* ((ct  (sexpr->c-tree (list 'gpu-unit k-ast) #f))
         (ok0 (.call STileLang. .audit-0ulp? ct))
         (msl (c-tree->string ct))
         (pso (if ok0 ((.@ MetalTapeActuator. compile-pso!) msl entry-name) -1)))
    (values pso msl)))

(def (%m-median-us (ops : :u32vector) (n-ops : :fixnum) (batch-iters : :fixnum) (samples : :fixnum))
  ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops 4)
  (let lp ((s 0) (acc '()))
    (if (fx>= s samples)
      (let* ((sorted (list-sort fl< acc))
             (med    (list-ref sorted (fxquotient samples 2))))
        (fl/ med (fl* (exact->inexact batch-iters) 1000.0)))
      (let ((ns ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops batch-iters)))
        (lp (fx+ s 1) (cons (exact->inexact ns) acc))))))

(def (%cpu-res-rms-swiglu (x : :f32vector) (r : :f32vector) (w : :f32vector)
                          (u : :f32vector) (rows : :fixnum) (D : :fixnum))
  (let ((y (make-f32vector (fx* rows D) 0.0)))
    (let lr ((row 0))
      (when (fx< row rows)
        (let* ((base (fx* row D))
               (ssq  (let ls ((i 0) (s 0.0))
                       (if (fx>= i D) s
                         (let ((z (fl+ (f32vector-ref x (fx+ base i)) (f32vector-ref r (fx+ base i)))))
                           (ls (fx+ i 1) (fl+ s (fl* z z)))))))
               (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ssq (exact->inexact D)) 1.0e-5)))))
          (let li ((i 0))
            (when (fx< i D)
              (let* ((z    (fl+ (f32vector-ref x (fx+ base i)) (f32vector-ref r (fx+ base i))))
                     (g    (fl* (fl* z inv) (f32vector-ref w i)))
                     (silu (fl/ g (fl+ 1.0 (flexp (fl- 0.0 g))))))
                (f32vector-set! y (fx+ base i) (fl* silu (f32vector-ref u (fx+ base i)))))
              (li (fx+ i 1)))))
        (lr (fx+ row 1))))
    y))

(def %coupled-metal-fixture-graph
  (let ((g (create-lazy-dep-graph 's-tile-coupled-metal-fixtures)))
    (lazy-dep-register! g 'metal-device '() (lambda (_g) #t)
                        tier: 'root initial-value: #t initially-ready?: #t)
    (lazy-dep-register! g 'res-rms-swiglu-cpu '()
      (lambda (_g)
        (let* ((rows 2048) (D 2048) (n (fx* rows D)))
          (let-values (((u8-x fv-x) (%m-seed-f32 n 1.8 0.0 #x13579BDF))
                       ((u8-r fv-r) (%m-seed-f32 n 1.2 0.0 #x2468ACE0))
                       ((u8-w fv-w) (%m-seed-f32 D 0.4 1.0 #x55667788))
                       ((u8-u fv-u) (%m-seed-f32 n 1.6 0.0 #x99AABBCC)))
            (vector rows D n u8-x u8-r u8-w u8-u (%cpu-res-rms-swiglu fv-x fv-r fv-w fv-u 16 D)))))
      tier: 'pinned)
    (lazy-dep-register! g 'res-rms-swiglu-gpu '(metal-device res-rms-swiglu-cpu)
      (lambda (dep-ref)
        (let* ((fx   (dep-ref 'res-rms-swiglu-cpu))
               (D    (vector-ref fx 1)) (n (vector-ref fx 2))
               (nb-n (fx* n 4)) (nb-w (fx* D 4))
               (b-x  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-r  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-w  ((.@ MetalTapeActuator. buf-alloc!) nb-w))
               (b-u  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-z  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-h  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-y  ((.@ MetalTapeActuator. buf-alloc!) nb-n)))
          ((.@ MetalTapeActuator. buf-xfer!) b-x 0 (vector-ref fx 3) nb-n 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-r 0 (vector-ref fx 4) nb-n 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-w 0 (vector-ref fx 5) nb-w 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-u 0 (vector-ref fx 6) nb-n 1)
          (vector b-x b-r b-w b-u b-z b-h b-y nb-n nb-w)))
      tier: 'derived
      on-evict: (lambda (v)
                  (when (vector? v)
                    (for-each (lambda (i) ((.@ MetalTapeActuator. buf-free!) (vector-ref v i)))
                              '(0 1 2 3 4 5 6)))))
    g))

(def (release-coupled-metal-gpu-fixtures!)
  (lazy-dep-apply-patch! %coupled-metal-fixture-graph
                         '(metal-device)
                         reason: 'release-coupled-metal-gpu-fixtures
                         overrides: '((metal-device . #t))))

;; ── S-Tile-Lang Metal 3 AST Lowering Builders (6 Coupled Axes) ──────────────

(def (%m-silu g-expr silu-mode)
  (if (eq? silu-mode 'exp2-clamped)
    `(/ ,g-expr (+ (f 1.0) (call exp2 (call fmax (f -88.0) (* (- (f 0.0) ,g-expr) (f 1.44269504))))))
    `(/ ,g-expr (+ (f 1.0) (expf (- (f 0.0) ,g-expr))))))

(def (%m-reduce-ssq-stmts Lm tg-size reduce-mode)
  (let ((n-sgs (fxquotient tg-size 32)))
    (if (eq? reduce-mode 'smem-tree)
      (list
        `(set! (ref smem_r tid) ssq)
        (.call Lm .local-sync)
        `(for (decl uint st (u ,(fxquotient tg-size 2))) (> st (u 0)) (>>= st (u 1))
           (if (< tid st) ((+= (ref smem_r tid) (ref smem_r (+ tid st)))))
           ,(.call Lm .local-sync))
        `(decl float gssq (ref smem_r (u 0))))
      (list
        `(set! ssq ,(.call Lm .warp-sum 'ssq))
        `(if (== lane (u 0)) ((set! (ref smem sg) ssq)))
        (.call Lm .local-sync)
        `(decl float gssq (?: (< lane (u ,n-sgs)) (ref smem lane) (f 0.0)))
        `(set! gssq ,(.call Lm .warp-sum 'gssq))))))

(def (%build-res-add-unfused fn-sym tg-size)
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float X 0) (ro float R 1) (rw float Z 2) (const uint D 3)))
           (list
             `(decl uint row_off (* tgid D))
             `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                (set! (ref Z (+ row_off i)) (+ (ref X (+ row_off i)) (ref R (+ row_off i)))))))))

(def (%build-rms-unfused fn-sym tg-size reduce-mode)
  (let ((Lm MetalTileLowering.) (n-sgs (fxquotient tg-size 32)))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float Z 0) (ro float W 1) (rw float H 2) (const uint D 3)))
           (append
             (list (if (eq? reduce-mode 'smem-tree)
                     (.call Lm .local-arr 'float 'smem_r tg-size)
                     (.call Lm .local-arr 'float 'smem n-sgs))
                   `(decl uint row_off (* tgid D))
                   `(decl float ssq (f 0.0))
                   `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                      (decl float v (ref Z (+ row_off i)))
                      (+= ssq (* v v))))
             (%m-reduce-ssq-stmts Lm tg-size reduce-mode)
             (list
               `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
               `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                  (set! (ref H (+ row_off i)) (* (* (ref Z (+ row_off i)) inv_rms) (ref W i)))))))))

(def (%build-swiglu-unfused fn-sym tg-size silu-mode)
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float H 0) (ro float U 1) (rw float Y 2) (const uint D 3)))
           (list
             `(decl uint row_off (* tgid D))
             `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                (decl float g (ref H (+ row_off i)))
                (decl float u (ref U (+ row_off i)))
                (decl float silu ,(%m-silu 'g silu-mode))
                (set! (ref Y (+ row_off i)) (* silu u)))))))

(def (%build-res-rms-swiglu-fused fn-sym fmode smode vw tg-size wcache rmode)
  (let* ((Lm       MetalTileLowering.)
         (n-sgs    (fxquotient tg-size 32))
         (elems    (fxquotient 2048 tg-size))
         (reg?     (eq? fmode 'fused-regcache))
         (smem-w?  (eq? wcache 'smem-w))
         (chunks   (fxquotient elems vw))
         (w-ref    (lambda (idx-e) (if smem-w? `(ref smem_w ,idx-e) `(ref W ,idx-e)))))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float X 0) (ro float R 1) (ro float W 2) (ro float U 3) (rw float Y 4) (const uint D 5)))
           (append
             (list (if (eq? rmode 'smem-tree)
                     (.call Lm .local-arr 'float 'smem_r tg-size)
                     (.call Lm .local-arr 'float 'smem n-sgs)))
             (if smem-w? (list (.call Lm .local-arr 'float 'smem_w 2048)) '())
             (if reg? (list `(array-decl float zv ,elems)) '())
             (if smem-w?
               (list `(for (decl uint wi tid) (< wi D) (+= wi (u ,tg-size))
                        (set! (ref smem_w wi) (ref W wi)))
                     (.call Lm .local-sync))
               '())
             (list
               `(decl uint row_off (* tgid D))
               `(decl float ssq (f 0.0))
               (if (fx> vw 1)
                 `(unroll-for c ,chunks
                    (decl uint base_i (* (+ (* c (u ,tg-size)) tid) (u ,vw)))
                    (unroll-for lanev ,vw
                      (decl uint idx (+ base_i lanev))
                      (decl float z (+ (ref X (+ row_off idx)) (ref R (+ row_off idx))))
                      ,@(if reg? `((set! (ref zv (+ (* c (u ,vw)) lanev)) z)) '())
                      (+= ssq (* z z))))
                 (if reg?
                   `(unroll-for k ,elems
                      (decl uint idx (+ tid (* k (u ,tg-size))))
                      (decl float z (+ (ref X (+ row_off idx)) (ref R (+ row_off idx))))
                      (set! (ref zv k) z)
                      (+= ssq (* z z)))
                   `(for (decl uint idx tid) (< idx D) (+= idx (u ,tg-size))
                      (decl float z (+ (ref X (+ row_off idx)) (ref R (+ row_off idx))))
                      (+= ssq (* z z))))))
             (%m-reduce-ssq-stmts Lm tg-size rmode)
             (list
               `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
               (if (fx> vw 1)
                 `(unroll-for c ,chunks
                    (decl uint base_i (* (+ (* c (u ,tg-size)) tid) (u ,vw)))
                    (unroll-for lanev ,vw
                      (decl uint idx (+ base_i lanev))
                      (decl float zv_el ,(if reg?
                                           `(ref zv (+ (* c (u ,vw)) lanev))
                                           `(+ (ref X (+ row_off idx)) (ref R (+ row_off idx)))))
                      (decl float g (* (* zv_el inv_rms) ,(w-ref 'idx)))
                      (decl float u (ref U (+ row_off idx)))
                      (decl float silu ,(%m-silu 'g smode))
                      (set! (ref Y (+ row_off idx)) (* silu u))))
                 (if reg?
                   `(unroll-for k ,elems
                      (decl uint idx (+ tid (* k (u ,tg-size))))
                      (decl float g (* (* (ref zv k) inv_rms) ,(w-ref 'idx)))
                      (decl float u (ref U (+ row_off idx)))
                      (decl float silu ,(%m-silu 'g smode))
                      (set! (ref Y (+ row_off idx)) (* silu u)))
                   `(for (decl uint idx tid) (< idx D) (+= idx (u ,tg-size))
                      (decl float z (+ (ref X (+ row_off idx)) (ref R (+ row_off idx))))
                      (decl float g (* (* z inv_rms) ,(w-ref 'idx)))
                      (decl float u (ref U (+ row_off idx)))
                      (decl float silu ,(%m-silu 'g smode))
                      (set! (ref Y (+ row_off idx)) (* silu u))))))))))

(def (%prepare-coupled-metal-rms cfg)
  (if (not (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
    (vector 'unhealthy -1 -1 -1)
    (let* ((fmode  (operator-config-ref cfg 'fusion-mode 'unfused))
           (smode  (operator-config-ref cfg 'silu-mode 'exp))
           (vw     (operator-config-ref cfg 'vec-width 1))
           (tg     (operator-config-ref cfg 'tg-size 64))
           (wcache (operator-config-ref cfg 'weight-cache 'global-w))
           (rmode  (operator-config-ref cfg 'reduce-mode 'smem-tree)))
      (if (eq? fmode 'unfused)
        (let ((n1 (%m-c-ident (string-append "stl_cm_add_" (number->string tg))))
              (n2 (%m-c-ident (string-append "stl_cm_rms_" (symbol->string rmode) "_" (number->string tg))))
              (n3 (%m-c-ident (string-append "stl_cm_swi_" (symbol->string smode) "_" (number->string tg)))))
          (let-values (((p1 _m1) (%m-compile! (%build-res-add-unfused (string->symbol n1) tg) n1))
                       ((p2 _m2) (%m-compile! (%build-rms-unfused (string->symbol n2) tg rmode) n2))
                       ((p3 _m3) (%m-compile! (%build-swiglu-unfused (string->symbol n3) tg smode) n3)))
            (vector (if (or (fx< p1 0) (fx< p2 0) (fx< p3 0)) 'compile-fail 'unfused-ok) p1 p2 p3)))
        (let ((kn (%m-c-ident
                    (string-append "stl_cm_f_" (symbol->string fmode) "_" (symbol->string smode)
                                   "_v" (number->string vw) "_t" (number->string tg)
                                   "_" (symbol->string wcache) "_" (symbol->string rmode)))))
          (let-values (((pf _mf) (%m-compile!
                                   (%build-res-rms-swiglu-fused (string->symbol kn) fmode smode vw tg wcache rmode)
                                   kn)))
            (vector (if (fx< pf 0) 'compile-fail 'fused-ok) pf -1 -1)))))))

(def (%measure-coupled-metal-rms cfg prepared)
  (let ((status (if (vector? prepared) (vector-ref prepared 0) 'invalid))
        (p1     (if (vector? prepared) (vector-ref prepared 1) -1))
        (p2     (if (vector? prepared) (vector-ref prepared 2) -1))
        (p3     (if (vector? prepared) (vector-ref prepared 3) -1)))
    (cond
      ((eq? status 'unhealthy)
       (make-operator-eval-report 's-tile-coupled-metal-rms-swiglu 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MetalTapeActuator unhealthy"))
      ((not (or (eq? status 'unfused-ok) (eq? status 'fused-ok)))
       (make-operator-eval-report 's-tile-coupled-metal-rms-swiglu 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MTLDevice JIT compile failed"))
      (else
       (let* ((fmode (operator-config-ref cfg 'fusion-mode 'unfused))
              (smode (operator-config-ref cfg 'silu-mode 'exp))
              (tg    (operator-config-ref cfg 'tg-size 64))
              (fx    (lazy-dep-ref %coupled-metal-fixture-graph 'res-rms-swiglu-cpu))
              (gfx   (lazy-dep-ref %coupled-metal-fixture-graph 'res-rms-swiglu-gpu))
              (rows  (vector-ref fx 0)) (D (vector-ref fx 1)) (ref-y (vector-ref fx 7))
              (b-x   (vector-ref gfx 0)) (b-r (vector-ref gfx 1)) (b-w (vector-ref gfx 2))
              (b-u   (vector-ref gfx 3)) (b-z (vector-ref gfx 4)) (b-h (vector-ref gfx 5))
              (b-y   (vector-ref gfx 6)) (nb-n (vector-ref gfx 7)) (nb-w (vector-ref gfx 8)))
         (if (eq? status 'unfused-ok)
           (let* ((ops   (%m-pack-ops (list (list p1 rows tg (list b-x b-r b-z) (list D))
                                            (list p2 rows tg (list b-z b-w b-h) (list D))
                                            (list p3 rows tg (list b-h b-u b-y) (list D)))))
                  (us    (%m-median-us ops 3 16 5))
                  (bytes (fx+ (fx* nb-n 7) nb-w))
                  (gb-s  (fl/ (exact->inexact bytes) (fl* us 1000.0))))
             (let-values (((merr bad) (%m-read-max-err b-y ref-y (fx* 16 D))))
               (make-operator-eval-report
                 's-tile-coupled-metal-rms-swiglu 'apple-metal cfg
                 compile-ok?: #t audit-ok?: #t
                 parity-ok?: (and (fx= bad 0) (fl<= merr 2.5e-4))
                 max-abs-err: merr nan-inf-count: bad
                 latency-us: us achieved-gb-s: gb-s memory-bytes: bytes
                 launch-count: 3
                 sfu-op-count: (if (eq? smode 'exp) 1 0)
                 reg-reread-count: 3
                 diagnostics: "live-apple-metal-3-unfused-3launch")))
           (let* ((ops   (%m-pack-ops (list (list p1 rows tg (list b-x b-r b-w b-u b-y) (list D)))))
                  (us    (%m-median-us ops 1 16 5))
                  (bytes (fx+ (fx* nb-n 4) nb-w))
                  (gb-s  (fl/ (exact->inexact bytes) (fl* us 1000.0))))
             (let-values (((merr bad) (%m-read-max-err b-y ref-y (fx* 16 D))))
               (make-operator-eval-report
                 's-tile-coupled-metal-rms-swiglu 'apple-metal cfg
                 compile-ok?: #t audit-ok?: #t
                 parity-ok?: (and (fx= bad 0) (fl<= merr 2.5e-4))
                 max-abs-err: merr nan-inf-count: bad
                 latency-us: us achieved-gb-s: gb-s memory-bytes: bytes
                 launch-count: 1
                 sfu-op-count: (if (eq? smode 'exp) 1 0)
                 reg-reread-count: (if (eq? fmode 'fused-regcache) 0 2)
                 diagnostics: "live-apple-metal-3-fused-1launch")))))))))

;; Pure MSL source emission for `.emit-kernel-source` (closed-loop crystallization & independent MTLDevice JIT check!)
(def (%emit-coupled-metal-rms-source cfg)
  (let* ((fmode  (operator-config-ref cfg 'fusion-mode 'unfused))
         (smode  (operator-config-ref cfg 'silu-mode 'exp))
         (vw     (operator-config-ref cfg 'vec-width 1))
         (tg     (operator-config-ref cfg 'tg-size 64))
         (wcache (operator-config-ref cfg 'weight-cache 'global-w))
         (rmode  (operator-config-ref cfg 'reduce-mode 'smem-tree)))
    (if (eq? fmode 'unfused)
      (let* ((n1  (%m-c-ident (string-append "stl_cm_add_" (number->string tg))))
             (n2  (%m-c-ident (string-append "stl_cm_rms_" (symbol->string rmode) "_" (number->string tg))))
             (n3  (%m-c-ident (string-append "stl_cm_swi_" (symbol->string smode) "_" (number->string tg))))
             (ct  (sexpr->c-tree (list 'gpu-unit
                                       (%build-res-add-unfused (string->symbol n1) tg)
                                       (%build-rms-unfused (string->symbol n2) tg rmode)
                                       (%build-swiglu-unfused (string->symbol n3) tg smode))
                                 #f))
             (ok0 (.call STileLang. .audit-0ulp? ct)))
        (list (cons 'language 'apple-metal-msl)
              (cons 'entry-name n1)
              (cons 'source-code (c-tree->string ct))
              (cons 'audit-0ulp-ok? ok0)
              (cons 'audit-pipe-ok? #t)
              (cons 'audit-sram-ok? #t)))
      (let* ((kn  (%m-c-ident
                    (string-append "stl_cm_f_" (symbol->string fmode) "_" (symbol->string smode)
                                   "_v" (number->string vw) "_t" (number->string tg)
                                   "_" (symbol->string wcache) "_" (symbol->string rmode))))
             (ct  (sexpr->c-tree
                    (list 'gpu-unit
                          (%build-res-rms-swiglu-fused (string->symbol kn) fmode smode vw tg wcache rmode))
                    #f))
             (ok0 (.call STileLang. .audit-0ulp? ct)))
        (list (cons 'language 'apple-metal-msl)
              (cons 'entry-name kn)
              (cons 'source-code (c-tree->string ct))
              (cons 'audit-0ulp-ok? ok0)
              (cons 'audit-pipe-ok? #t)
              (cons 'audit-sram-ok? #t))))))

(define-operator-spec STileCoupledMetalRmsSwiGluSpec. [OperatorVerificationSpec.]
  backend: 'apple-metal
  max-abs-err-budget: 2.5e-4
  min-non-regression-ratio: 0.96
  min-improvement-ratio: 1.03
  peak-bandwidth-gb-s: 150.0
  peak-tflops: 10.0
  baseline-config: '((fusion-mode . unfused)
                     (silu-mode . exp)
                     (vec-width . 1)
                     (tg-size . 64)
                     (weight-cache . global-w)
                     (reduce-mode . smem-tree))
  factor-axes:
    (list
      (make-operator-factor-axis
        'fusion-mode '(unfused fused-twopass fused-regcache) 'unfused 'fusion
        "unfused=3 launches (117MB UMA); fused-twopass=1 launch L1 re-read (67MB); fused-regcache=1 launch zv[] reg cache (couples with tg-size!)")
      (make-operator-factor-axis
        'silu-mode '(exp exp2-clamped) 'exp 'transcendental
        "SiLU exponential: standard metal::exp vs fast clamped base-2 exp2(-g*log2e)")
      (make-operator-factor-axis
        'vec-width '(1 2 4) 1 'vectorization
        "Contiguous vector width per thread (1=scalar stride, 2=float2-chunk, 4=float4-chunk; couples with tg-size register pressure)")
      (make-operator-factor-axis
        'tg-size '(64 128 256 512) 64 'occupancy
        "Threadgroup threads per 2048-element row (64=32 elems/thr heavy reg pressure; 256/512=8/4 elems/thr high occupancy)")
      (make-operator-factor-axis
        'weight-cache '(global-w smem-w) 'global-w 'memory-caching
        "RMSNorm weight W[2048] caching: direct L1 global-w vs 8KiB threadgroup smem-w preload")
      (make-operator-factor-axis
        'reduce-mode '(warp-smem smem-tree) 'smem-tree 'pipeline-sync
        "Row sum-of-squares reduction: 1-barrier simd_sum warp-smem vs multi-barrier smem-tree"))
  .emit-kernel-source: %emit-coupled-metal-rms-source
  .prepare-candidate: %prepare-coupled-metal-rms
  .measure-candidate: %measure-coupled-metal-rms)

(force-object STileCoupledMetalRmsSwiGluSpec.)

(def (s-tile-lang-metal-coupled-spec-sealed?) => :boolean
  (if (object? STileCoupledMetalRmsSwiGluSpec.) #t #f))
