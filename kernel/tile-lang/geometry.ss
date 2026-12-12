;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Unified Algebraic Tile Geometry (`kernel/tile-lang/geometry.ss`).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/tile-lang`; never import directly.
;;;
;;; Lifts `syntax.ss` from scalar instruction syntax to parameterized,
;;; Lean-4-verified tile geometry combinators (`TileGeometryAlgebraSafety.lean`):
;;;   1. `tile-layout`       : affine 2D SRAM layout `(rows, cols, pad, elem-bytes)`
;;;                            with 8B alignment & 32-bank conflict freedom proof.
;;;   2. `coop-copy-plan`    : bijective cooperative thread-to-vector partitioning
;;;                            eliminating manual `tid >> k`, `tid & m`, `if (< tid N)`
;;;                            and multi-pass unrolling across arbitrary `(BM, BK, threads)`.
;;;   3. `mma-warp-grid`     : disjoint, complete subgroup-to-MMA tile grid eliminating
;;;                            all 6-way `if-compile m8?/m32?/dual?` pyramids in both
;;;                            Contraction Cores and Epilogues.
;;;   4. `register-stream-plan` : 0-SRAM hoisted register-stream dot plan.
;;;
;;; Strictly ZERO vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .@ .call)
        "./lowering.ss"
        "./syntax.ss")

(export
  ;; 1. Affine Tile Layout Algebra
  (struct-out tile-layout)
  make-affine-tile-layout
  tile-layout-stride
  tile-layout-total-elems
  tile-layout-bytes
  tile-layout-bank-conflict-free?
  tile-layout-offset-expr
  ;; 2. Cooperative Global <-> SRAM Partition Algebra
  (struct-out coop-copy-plan)
  coop-copy-plan-num-passes
  coop-copy-encode
  coop-copy-decode
  emit-coop-coords
  emit-coop-stage-tile!
  emit-coop-stage-contig!
  emit-coop-stage-indir!
  emit-coop-row-passes!
  ;; 3. Subgroup MMA Warp-Grid Algebra
  (struct-out mma-warp-grid)
  mma-warp-grid-cell
  mma-warp-grid-owner
  emit-mma-grid-decls
  emit-mma-grid-k-mac!
  emit-mma-grid-store-sram!
  emit-mma-grid-dual-store-sram!
  ;; 4. Zero-SRAM Register-Stream Plan
  (struct-out register-stream-plan))

;; ---------------------------------------------------------------------------
;; Helpers
;; ---------------------------------------------------------------------------

(def (%log2-exact (n : :fixnum)) => :fixnum
  (let lp ((x n) (k 0))
    (if (fx<= x 1) k (lp (fxarithmetic-shift-right x 1) (fx+ k 1)))))

(def (%sym . parts)
  (string->symbol
    (apply string-append
      (map (lambda (p)
             (cond ((symbol? p) (symbol->string p))
                   ((string? p) p)
                   ((fixnum? p) (number->string p))
                   (else "")))
           parts))))

(def (%iota-step (n : :fixnum) (step : :fixnum)) => :list
  (let lp ((i 0) (acc '()))
    (if (fx>= i n) (reverse acc) (lp (fx+ i step) (cons i acc)))))

;; ---------------------------------------------------------------------------
;; 1. Affine Tile Layout Algebra (`tile-layout`)
;; ---------------------------------------------------------------------------

(defstruct tile-layout
  ((rows       : :fixnum)
   (cols       : :fixnum)
   (pad        : :fixnum)
   (elem-bytes : :fixnum)
   (stride     : :fixnum))
  id: tao3k/kontinuum/kernel/tile-pipeline#tile-layout
  transparent: #t
  final: #t)

(def (make-affine-tile-layout (rows : :fixnum) (cols : :fixnum)
                              (pad : :fixnum := 0) (elem-bytes : :fixnum := 2))
  => tile-layout
  (when (or (fx<= rows 0) (fx<= cols 0) (fx< pad 0) (fx<= elem-bytes 0))
    (error "make-affine-tile-layout: invalid dimensions" rows cols pad elem-bytes))
  (make-tile-layout rows cols pad elem-bytes (fx+ cols pad)))

(def (tile-layout-total-elems (lay : tile-layout)) => :fixnum
  (fx* (tile-layout-rows lay) (tile-layout-stride lay)))

(def (tile-layout-bytes (lay : tile-layout)) => :fixnum
  (fx* (tile-layout-total-elems lay) (tile-layout-elem-bytes lay)))

;; Lean 4 Theorem `tile_layout_half_bank_conflict_free`:
;;   stride_bytes = (cols + pad) * elem_bytes; 8 | stride_bytes and 128 \nmid stride_bytes.
(def (tile-layout-bank-conflict-free? (lay : tile-layout)) => :boolean
  (let ((sb (fx* (tile-layout-stride lay) (tile-layout-elem-bytes lay))))
    (and (fx= (fxmodulo sb 8) 0)
         (not (fx= (fxmodulo sb 128) 0)))))

(def (tile-layout-offset-expr (lay : tile-layout) row-expr col-expr)
  `(+ (* ,row-expr (u ,(tile-layout-stride lay))) ,col-expr))

;; ---------------------------------------------------------------------------
;; 2. Cooperative Global <-> SRAM Partition Algebra (`coop-copy-plan`)
;; ---------------------------------------------------------------------------

(defstruct coop-copy-plan
  ((threads         : :fixnum)
   (rows            : :fixnum)
   (cols            : :fixnum)
   (vec-elems       : :fixnum)
   (threads-per-row : :fixnum)
   (rows-per-pass   : :fixnum)
   (pass-offsets    : :list)
   (active-threads  : :fixnum)
   (row-shift       : :fixnum)
   (col-mask        : :fixnum)
   (vec-shift       : :fixnum))
  constructor: :init!
  id: tao3k/kontinuum/kernel/tile-pipeline#coop-copy-plan
  transparent: #t
  final: #t)

(defmethod {:init! coop-copy-plan}
  (lambda (self (threads : :fixnum) (rows : :fixnum)
                (cols : :fixnum) (vec-elems : :fixnum := 4))
    (let* ((t-row  (fxquotient cols vec-elems))
           (r-pass (if (fx> t-row 0) (fxquotient threads t-row) 0)))
      (unless (and (fx> threads 0) (fx> rows 0) (fx> cols 0) (fx> vec-elems 0)
                   (fx= (fxmodulo cols vec-elems) 0)
                   (fx> t-row 0)
                   (fx= (fxmodulo threads t-row) 0)
                   (fx> r-pass 0))
        (error "make-coop-copy-plan: non-bijective cooperative partition"
               threads rows cols vec-elems))
      (let ((passes (if (fx<= rows r-pass)
                      '(0)
                      (%iota-step rows r-pass)))
            (active (if (fx< rows r-pass)
                      (fx* rows t-row)
                      threads)))
        (struct-instance-init! self
          threads rows cols vec-elems t-row r-pass passes active
          (%log2-exact t-row)
          (fx- t-row 1)
          (%log2-exact vec-elems))))))

(def (coop-copy-plan-num-passes (plan : coop-copy-plan)) => :fixnum
  (length (coop-copy-plan-pass-offsets plan)))

;; Exact Lean 4 bijection helpers (`coop_stage_partition_{left,right}_inverse`)
(def (coop-copy-encode (plan : coop-copy-plan) (r : :fixnum) (v : :fixnum))
  (let ((rp (coop-copy-plan-rows-per-pass plan))
        (tr (coop-copy-plan-threads-per-row plan)))
    (values (fxquotient r rp)
            (fx+ (fx* (fxmodulo r rp) tr) v))))

(def (coop-copy-decode (plan : coop-copy-plan) (pass : :fixnum) (tid : :fixnum))
  (let ((rp (coop-copy-plan-rows-per-pass plan))
        (tr (coop-copy-plan-threads-per-row plan)))
    (values (fx+ (fx* pass rp) (fxquotient tid tr))
            (fxmodulo tid tr))))

;; Emit cooperative `(row-sym, col-sym)` declarations directly from `coop-copy-plan`
;; (eliminates hand-written `tid >> k` / `(tid & mask) << v` across all tiled kernels!).
(def (emit-coop-coords L (plan : coop-copy-plan) (row-sym 'mr0) (col-sym 'mc4))
  (let ((rsh   (coop-copy-plan-row-shift plan))
        (cmask (coop-copy-plan-col-mask plan))
        (vsh   (coop-copy-plan-vec-shift plan)))
    (tile-ir-stmts L
      (decl uint ,row-sym (shr tid (u ,rsh)))
      (decl uint ,col-sym (shl (bit-and tid (u ,cmask)) (u ,vsh))))))

;; Helper: emit one vectorized `(float -> half)` global-to-SRAM load for `vec-elems in {2, 4, 8}`.
(def (%emit-vec-load-half-store L (vec-elems : :fixnum) sram-at global-at)
  (case vec-elems
    ((2) (tile-ir-stmts L
           (st-local half2 ,sram-at (f32x2->f16x2 (ld-ro float2 ,global-at)))))
    ((4) (tile-ir-stmts L
           (st-local half4 ,sram-at (f32x4->f16x4 (ld-ro float4 ,global-at)))))
    ((8) (tile-ir-stmts L
           (decl (gptr-ro float) xp ,global-at)
           (st-local half4 ,sram-at (f32x4->f16x4 (ld-ro float4 xp)))
           (st-local half4 (+ ,sram-at (u 4)) (f32x4->f16x4 (ld-ro float4 (+ xp (u 4)))))))
    (else (error "emit-coop-stage: unsupported vec-elems" vec-elems))))

(def (%emit-vec-zero-half-store L (vec-elems : :fixnum) sram-at)
  (case vec-elems
    ((2) (tile-ir-stmts L (st-local half2 ,sram-at (call half2 (f16-lit 0.0)))))
    ((4) (tile-ir-stmts L (st-local half4 ,sram-at (call half4 (f16-lit 0.0)))))
    ((8) (tile-ir-stmts L
           (st-local half4 ,sram-at (call half4 (f16-lit 0.0)))
           (st-local half4 (+ ,sram-at (u 4)) (call half4 (f16-lit 0.0)))))
    (else (error "emit-coop-stage: unsupported vec-elems" vec-elems))))

;; Emit contiguous Global -> SRAM cooperative tile staging for ANY `(plan, dst-lay, vec-elems in {2,4,8})`!
(def (emit-coop-stage-contig! L (plan : coop-copy-plan) (dst-lay : tile-layout)
                              dst-sym src-sym k-sym k0-sym b0-sym bm-sym
                              (row-sym 'mr0) (col-sym 'mc4))
  (let* ((sk      (tile-layout-stride dst-lay))
         (ve      (coop-copy-plan-vec-elems plan))
         (passes  (coop-copy-plan-pass-offsets plan))
         (active  (coop-copy-plan-active-threads plan))
         (threads (coop-copy-plan-threads plan))
         (body
           (apply append
             (map (lambda (poff)
                    (let* ((r-e  (if (fx= poff 0) row-sym `(+ ,row-sym (u ,poff))))
                           (sat  `(+ ,dst-sym (+ (* ,r-e (u ,sk)) ,col-sym)))
                           (gat  `(+ (+ ,src-sym (* (call ulong (+ ,b0-sym ,r-e)) (call ulong ,k-sym)))
                                     (+ ,k0-sym ,col-sym)))
                           (ld-s (%emit-vec-load-half-store L ve sat gat))
                           (zr-s (%emit-vec-zero-half-store L ve sat)))
                      (tile-ir-stmts L
                        (if (and (< ,r-e ,bm-sym) (< (+ ,k0-sym ,col-sym) ,k-sym))
                          ((splice ld-s))
                          ((splice zr-s))))))
                  passes))))
    (if (fx< active threads)
      (tile-ir-stmts L (if (< tid (u ,active)) ((splice body))))
      body)))

;; Emit indirect-row Global -> SRAM cooperative staging (e.g., MoE hoisted `tok0..tok3` / `p0..p3`)!
(def (emit-coop-stage-indir! L (plan : coop-copy-plan) (dst-lay : tile-layout)
                             dst-sym src-sym k-sym k0-sym cnt-sym row-id-syms
                             (row-sym 'mr0) (col-sym 'mc4))
  (let* ((sk     (tile-layout-stride dst-lay))
         (ve     (coop-copy-plan-vec-elems plan))
         (passes (coop-copy-plan-pass-offsets plan)))
    (apply append
      (map (lambda (poff rid)
             (let* ((r-e  (if (fx= poff 0) row-sym `(+ ,row-sym (u ,poff))))
                    (sat  `(+ ,dst-sym (+ (* ,r-e (u ,sk)) ,col-sym)))
                    (gat  `(+ (+ ,src-sym (* (call ulong ,rid) (call ulong ,k-sym)))
                              (+ ,k0-sym ,col-sym)))
                    (ld-s (%emit-vec-load-half-store L ve sat gat))
                    (zr-s (%emit-vec-zero-half-store L ve sat)))
               (tile-ir-stmts L
                 (if (and (< ,r-e ,cnt-sym) (< (+ ,k0-sym ,col-sym) ,k-sym))
                   ((splice ld-s))
                   ((splice zr-s))))))
           passes row-id-syms))))

;; Emit cooperative Global -> SRAM tile staging directly from `coop-copy-plan`
;; and `tile-layout`, automatically invoking POO fixed-point `Prologue.` hooks!
(def (emit-coop-stage-tile! L (plan : coop-copy-plan) (dst-lay : tile-layout)
                            dst-sym src-sym k-sym bm-sym prologue-op)
  (let* ((sk      (tile-layout-stride dst-lay))
         (passes  (coop-copy-plan-pass-offsets plan))
         (active  (coop-copy-plan-active-threads plan))
         (threads (coop-copy-plan-threads plan))
         (one-pass
           (lambda (poff)
             (let* ((r-expr  (if (fx= poff 0) 'mr0 `(+ mr0 (u ,poff))))
                    (row-idx (.call prologue-op .emit-prologue-row-idx L r-expr))
                    (pro-v4  (.call prologue-op .emit-prologue-vec4 L 'xv r-expr '(+ k0 mc4)))
                    (sram-at `(+ ,dst-sym (+ (* ,r-expr (u ,sk)) mc4))))
               (if (null? pro-v4)
                 (tile-ir-stmts L
                   (if (and (< ,r-expr ,bm-sym) (< (+ k0 mc4) ,k-sym))
                     ((st-local half4 ,sram-at
                        (f32x4->f16x4
                          (ld-ro float4
                            (+ (+ ,src-sym (* (call ulong ,row-idx) (call ulong ,k-sym)))
                               (+ k0 mc4))))))
                     ((st-local half4 ,sram-at (call half4 (f16-lit 0.0))))))
                 (tile-ir-stmts L
                   (if (and (< ,r-expr ,bm-sym) (< (+ k0 mc4) ,k-sym))
                     ((decl float4 xv
                        (ld-ro float4
                          (+ (+ ,src-sym (* (call ulong ,row-idx) (call ulong ,k-sym)))
                             (+ k0 mc4))))
                      (splice pro-v4)
                      (st-local half4 ,sram-at (f32x4->f16x4 xv)))
                     ((st-local half4 ,sram-at (call half4 (f16-lit 0.0)))))))))))
    (let ((body (apply append (map one-pass passes))))
      (if (fx< active threads)
        (tile-ir-stmts L (if (< tid (u ,active)) ((splice body))))
        body))))

;; Emit cooperative row-pass loop for Epilogue writebacks (replaces manual
;; `if (< tid 128)` / `if (< tid 64)` / `'(0 16)` across all Epilogues!).
(def (emit-coop-row-passes! L (plan : coop-copy-plan) (pass-emitter : :procedure))
  (let* ((passes  (coop-copy-plan-pass-offsets plan))
         (active  (coop-copy-plan-active-threads plan))
         (threads (coop-copy-plan-threads plan))
         (rsh     (coop-copy-plan-row-shift plan))
         (cmask   (coop-copy-plan-col-mask plan))
         (vsh     (coop-copy-plan-vec-shift plan))
         (col-exp `(shl (bit-and tid (u ,cmask)) (u ,vsh)))
         (body    (apply append
                    (map (lambda (poff)
                           (let ((r-exp (if (fx= poff 0)
                                          `(shr tid (u ,rsh))
                                          `(+ (shr tid (u ,rsh)) (u ,poff)))))
                             (pass-emitter r-exp col-exp)))
                         passes))))
    (if (fx< active threads)
      (tile-ir-stmts L (if (< tid (u ,active)) ((splice body))))
      body)))

;; ---------------------------------------------------------------------------
;; 3. Subgroup MMA Warp-Grid Algebra (`mma-warp-grid`)
;; ---------------------------------------------------------------------------

(defstruct mma-warp-grid
  ((bm             : :fixnum)
   (bn             : :fixnum)
   (bk             : :fixnum)
   (mma-m          : :fixnum)
   (mma-n          : :fixnum)
   (mma-k          : :fixnum)
   (warps          : :fixnum)
   (streams        : :fixnum)
   (split-warps?   : :boolean)
   (eff-warps      : :fixnum)
   (warps-m        : :fixnum)
   (warps-n        : :fixnum)
   (tiles-m        : :fixnum)
   (tiles-n        : :fixnum)
   (f16-accum?     : :boolean)
   (gate-accs      : :list)
   (up-accs        : :list)
   (live-acc-count : :fixnum))
  constructor: :init!
  id: tao3k/kontinuum/kernel/tile-pipeline#mma-warp-grid
  transparent: #t
  final: #t)

(defmethod {:init! mma-warp-grid}
  (lambda (self (bm : :fixnum) (bn : :fixnum) (bk : :fixnum)
                (warps : :fixnum) (accum-prec : :symbol)
                (streams : :fixnum := 1)
                (mma-m : :fixnum := 8)
                (mma-n : :fixnum := 8)
                (mma-k : :fixnum := 8)
                warps-m-override: (wm-ovr #f)
                acc-prefixes: (acc-pfx #f))
    (let* ((cells-m  (fxquotient bm mma-m))
           (cells-n  (fxquotient bn mma-n))
           (split?   (and (fx= streams 2) (fx= cells-m 1) (fx>= warps 8)))
           (eff-w    (if split? (fxquotient warps 2) warps))
           (warps-m  (if wm-ovr
                       wm-ovr
                       (fxmin cells-m
                              (if (and (fx>= cells-m 4) (fx>= cells-n 2) (fx>= eff-w 8))
                                (fxquotient eff-w 2)
                                eff-w))))
           (warps-n  (if (fx> warps-m 0) (fxquotient eff-w warps-m) 0))
           (tiles-m  (if (fx> warps-m 0) (fxquotient cells-m warps-m) 0))
           (tiles-n  (if (fx> warps-n 0) (fxquotient cells-n warps-n) 0))
           (f16?     (eq? accum-prec 'fp16-high-throughput))
           (mk-accs  (lambda (pfx)
                       (if (fx= tiles-m 1)
                         (map (lambda (ni) (%sym pfx ni)) (%iota-step tiles-n 1))
                         (apply append
                           (map (lambda (mi)
                                  (map (lambda (ni) (%sym pfx mi "_" ni)) (%iota-step tiles-n 1)))
                                (%iota-step tiles-m 1)))))))
      (unless (and (fx> cells-m 0) (fx> cells-n 0)
                   (fx> warps-m 0) (fx> warps-n 0)
                   (fx= (fx* warps-m warps-n) eff-w)
                   (fx= (fx* warps-m (fx* tiles-m mma-m)) bm)
                   (fx= (fx* warps-n (fx* tiles-n mma-n)) bn))
        (error "make-mma-warp-grid: invalid subgroup MMA tile partition"
               bm bn bk warps streams wm-ovr))
      (let* ((g-pfx  (cond (acc-pfx (car acc-pfx)) ((or (fx= streams 1) split?) "c") (else "g")))
             (u-pfx  (if acc-pfx (cadr acc-pfx) "u"))
             (g-accs (mk-accs g-pfx))
             (u-accs (if (and (fx= streams 2) (not split?)) (mk-accs u-pfx) '()))
             (live   (fx+ (length g-accs) (length u-accs))))
        (struct-instance-init! self
          bm bn bk mma-m mma-n mma-k warps streams split? eff-w
          warps-m warps-n tiles-m tiles-n f16? g-accs u-accs live)))))

;; Exact Lean 4 bijection helpers (`mma_warp_grid_{complete_and_unique_owner,disjoint}`)
(def (mma-warp-grid-cell (g : mma-warp-grid) (sg : :fixnum) (lt-m : :fixnum) (lt-n : :fixnum))
  (let ((wn (mma-warp-grid-warps-n g))
        (tm (mma-warp-grid-tiles-m g))
        (tn (mma-warp-grid-tiles-n g)))
    (values (fx+ (fx* (fxquotient sg wn) tm) lt-m)
            (fx+ (fx* (fxmodulo sg wn) tn) lt-n))))

(def (mma-warp-grid-owner (g : mma-warp-grid) (gm : :fixnum) (gn : :fixnum))
  (let ((wn (mma-warp-grid-warps-n g))
        (tm (mma-warp-grid-tiles-m g))
        (tn (mma-warp-grid-tiles-n g)))
    (values (fx+ (fx* (fxquotient gm tm) wn) (fxquotient gn tn))
            (fxmodulo gm tm)
            (fxmodulo gn tn))))

;; Emit accumulator declarations + exact subgroup `(sg_m, sg_n)` coordinates
;; (replaces ALL hand-written accumulator & subgroup-coordinate pyramids in Core!).
(def (emit-mma-grid-decls L (g : mma-warp-grid) emit-sm-sn?: (emit-sm-sn? #f) coords?: (coords? #t)
                         accs?: (accs? #t))
  (let* ((f16?    (mma-warp-grid-f16-accum? g))
         (wm      (mma-warp-grid-warps-m g))
         (wn      (mma-warp-grid-warps-n g))
         (tm      (mma-warp-grid-tiles-m g))
         (tn      (mma-warp-grid-tiles-n g))
         (mma-m   (mma-warp-grid-mma-m g))
         (mma-n   (mma-warp-grid-mma-n g))
         (split?  (mma-warp-grid-split-warps? g))
         (wn-sh   (%log2-exact wn))
         (wn-msk  (fx- wn 1))
         (eff-sh  (%log2-exact (mma-warp-grid-eff-warps g)))
         (n-step  (fx* tn mma-n))
         (m-step  (fx* tm mma-m))
         (all-acc (append (mma-warp-grid-gate-accs g) (mma-warp-grid-up-accs g))))
    (append
      (if accs?
        (apply append
          (map (lambda (asym) (tile-ir-stmts L (mma-acc-typed f16? ,asym))) all-acc))
        '())
      (cond
        ((not coords?) '())
        (split?
         (tile-ir-stmts L
           (decl uint is_u_sg (shr sg (u ,eff-sh)))
           (decl uint sg_n (* (bit-and sg (u ,wn-msk)) (u ,n-step)))))
        ((fx= wm 1)
         (tile-ir-stmts L
           (decl uint sg_n (* sg (u ,n-step)))))
        (emit-sm-sn?
         (tile-ir-stmts L
           (decl uint sm (shr sg (u ,wn-sh)))
           (decl uint sn (bit-and sg (u ,wn-msk)))
           (decl uint sg_m (* sm (u ,m-step)))
           (decl uint sg_n (* sn (u ,n-step)))))
        (else
         (tile-ir-stmts L
           (decl uint sg_m (* (shr sg (u ,wn-sh)) (u ,m-step)))
           (decl uint sg_n (* (bit-and sg (u ,wn-msk)) (u ,n-step)))))))))

(def (%mma-row-off base-expr (mi : :fixnum) (mma-m : :fixnum))
  (if (fx= mi 0)
    base-expr
    (if (equal? base-expr '(u 0))
      `(u ,(fx* mi mma-m))
      `(+ ,base-expr (u ,(fx* mi mma-m))))))

(def (%mma-col-off base-expr (ni : :fixnum) (mma-n : :fixnum))
  (if (fx= ni 0) base-expr `(+ ,base-expr (u ,(fx* ni mma-n)))))

;; General 2D `(tiles-m x tiles-n)` single-stream K-MAC loop (zero spill: reuses at most 2 A/B frags!).
(def (%emit-stream-k-mac-loop L (g : mma-warp-grid) sa-sym sb-sym sk accs row-expr (unroll? #t))
  (let* ((bk    (mma-warp-grid-bk g))
         (mma-m (mma-warp-grid-mma-m g))
         (mma-n (mma-warp-grid-mma-n g))
         (mma-k (mma-warp-grid-mma-k g))
         (tm    (mma-warp-grid-tiles-m g))
         (tn    (mma-warp-grid-tiles-n g))
         (a-decls
           (if (fx<= tm 2)
             (apply append (map (lambda (mi) (tile-ir-stmts L (mma-frag ,(%sym "a" mi)))) (%iota-step tm 1)))
             (tile-ir-stmts L (mma-frag a0) (mma-frag a1))))
         (b-decls
           (if (fx= tn 1)
             (tile-ir-stmts L (mma-frag b0))
             (tile-ir-stmts L (mma-frag b0) (mma-frag b1))))
         (inner
           (if (fx<= tm 2)
             ;; Load all `tm <= 2` A frags once, stream B frags in pairs (2-chunk register reuse)
             (append
               (apply append
                 (map (lambda (mi)
                        (tile-ir-stmts L (mma-load ,(%sym "a" mi) ,sa-sym sk kk ,(%mma-row-off row-expr mi mma-m) #f)))
                      (%iota-step tm 1)))
               (apply append
                 (map (lambda (ni-base)
                        (let* ((pair-n (fxmin 2 (fx- tn ni-base)))
                               (nis    (map (lambda (k) (fx+ ni-base k)) (%iota-step pair-n 1))))
                          (append
                            (apply append
                              (map (lambda (k ni)
                                     (tile-ir-stmts L
                                       (mma-load ,(%sym "b" k) ,sb-sym sk kk ,(%mma-col-off 'sg_n ni mma-n) #t)))
                                   (%iota-step pair-n 1) nis))
                            (apply append
                              (map (lambda (mi)
                                     (apply append
                                       (map (lambda (k ni)
                                              (let ((acc (list-ref accs (fx+ (fx* mi tn) ni))))
                                                (tile-ir-stmts L
                                                  (mma-mulacc ,acc ,(%sym "a" mi) ,(%sym "b" k)))))
                                            (%iota-step pair-n 1) nis)))
                                   (%iota-step tm 1))))))
                      (%iota-step tn 2))))
             ;; `tm > 2` (e.g. `compact-amx` BM=64 `4x4`): ping-pong `a0/a1`, stream B pairs
             (apply append
               (map (lambda (ni-base)
                      (let* ((pair-n (fxmin 2 (fx- tn ni-base)))
                             (nis    (map (lambda (k) (fx+ ni-base k)) (%iota-step pair-n 1))))
                        (append
                          (apply append
                            (map (lambda (k ni)
                                   (tile-ir-stmts L
                                     (mma-load ,(%sym "b" k) ,sb-sym sk kk ,(%mma-col-off 'sg_n ni mma-n) #t)))
                                 (%iota-step pair-n 1) nis))
                          (apply append
                            (map (lambda (mi)
                                   (let ((asym (if (fx= (fxmodulo mi 2) 0) 'a0 'a1)))
                                     (append
                                       (tile-ir-stmts L
                                         (mma-load ,asym ,sa-sym sk kk ,(%mma-row-off row-expr mi mma-m) #f))
                                       (apply append
                                         (map (lambda (k ni)
                                                (let ((acc (list-ref accs (fx+ (fx* mi tn) ni))))
                                                  (tile-ir-stmts L
                                                    (mma-mulacc ,acc ,asym ,(%sym "b" k)))))
                                              (%iota-step pair-n 1) nis)))))
                                 (%iota-step tm 1))))))
                    (%iota-step tn 2)))))
         (loop-s
           (tile-ir-stmts L
             (for (decl uint kk (u 0)) (< kk (u ,bk)) (+= kk (u ,mma-k))
               (splice a-decls)
               (splice b-decls)
               (splice inner)))))
    (if unroll?
      (append (tile-ir-stmts L (pragma-unroll)) loop-s)
      loop-s)))

;; General 2D `(tiles-m x tiles-n)` dual-stream (gate + up) K-MAC loop
(def (%emit-dual-stream-k-mac-loop L (g : mma-warp-grid) sa-sym sbg-sym sbu-sym sk row-expr (unroll? #t))
  (let* ((bk    (mma-warp-grid-bk g))
         (mma-m (mma-warp-grid-mma-m g))
         (mma-n (mma-warp-grid-mma-n g))
         (mma-k (mma-warp-grid-mma-k g))
         (tm    (mma-warp-grid-tiles-m g))
         (tn    (mma-warp-grid-tiles-n g))
         (gaccs (mma-warp-grid-gate-accs g))
         (uaccs (mma-warp-grid-up-accs g))
         (a-decls
           (if (fx<= tm 2)
             (apply append (map (lambda (mi) (tile-ir-stmts L (mma-frag ,(%sym "a" mi)))) (%iota-step tm 1)))
             (tile-ir-stmts L (mma-frag a0) (mma-frag a1))))
         (b-decls
           (append
             (apply append (map (lambda (ni) (tile-ir-stmts L (mma-frag ,(%sym "bg" ni)))) (%iota-step tn 1)))
             (apply append (map (lambda (ni) (tile-ir-stmts L (mma-frag ,(%sym "bu" ni)))) (%iota-step tn 1)))))
         (inner
           (append
             (apply append
               (map (lambda (ni)
                      (let ((ncol (%mma-col-off 'sg_n ni mma-n)))
                        (tile-ir-stmts L
                          (mma-load ,(%sym "bg" ni) ,sbg-sym sk kk ,ncol #t)
                          (mma-load ,(%sym "bu" ni) ,sbu-sym sk kk ,ncol #t))))
                    (%iota-step tn 1)))
             (apply append
               (map (lambda (mi)
                      (let ((asym (if (fx<= tm 2) (%sym "a" mi) (if (fx= (fxmodulo mi 2) 0) 'a0 'a1))))
                        (append
                          (tile-ir-stmts L
                            (mma-load ,asym ,sa-sym sk kk ,(%mma-row-off row-expr mi mma-m) #f))
                          (apply append
                            (map (lambda (ni)
                                   (let ((gacc (list-ref gaccs (fx+ (fx* mi tn) ni)))
                                         (uacc (list-ref uaccs (fx+ (fx* mi tn) ni))))
                                     (tile-ir-stmts L
                                       (mma-mulacc ,gacc ,asym ,(%sym "bg" ni))
                                       (mma-mulacc ,uacc ,asym ,(%sym "bu" ni)))))
                                 (%iota-step tn 1))))))
                    (%iota-step tm 1)))))
         (loop-s
           (tile-ir-stmts L
             (for (decl uint kk (u 0)) (< kk (u ,bk)) (+= kk (u ,mma-k))
               (splice a-decls)
               (splice b-decls)
               (splice inner)))))
    (if unroll?
      (append (tile-ir-stmts L (pragma-unroll)) loop-s)
      loop-s)))

;; Emit K-dimension MMA multiply-accumulate loop for ANY `(BM, BN, BK, warps, streams)`!
(def (emit-mma-grid-k-mac! L (g : mma-warp-grid) sa-sym sb-or-g-sym (sb-u-sym #f) (sk : :fixnum := 68)
                           row-guard: (row-guard 'bm) unroll?: (unroll? #t))
  (let* ((wm     (mma-warp-grid-warps-m g))
         (split? (mma-warp-grid-split-warps? g))
         (row-e  (if (fx= wm 1) '(u 0) 'sg_m))
         (wrap   (lambda (stmts)
                   (if (and row-guard (fx> wm 1))
                     (tile-ir-stmts L (if (< sg_m ,row-guard) ((splice stmts))))
                     stmts))))
    (cond
      (split?
       (let ((g-loop (%emit-stream-k-mac-loop L g sa-sym sb-or-g-sym sk (mma-warp-grid-gate-accs g) row-e unroll?))
             (u-loop (%emit-stream-k-mac-loop L g sa-sym sb-u-sym    sk (mma-warp-grid-gate-accs g) row-e unroll?)))
         (tile-ir-stmts L
           (if (== is_u_sg (u 0))
             ((splice g-loop))
             ((splice u-loop))))))
      ((fx= (mma-warp-grid-streams g) 2)
       (wrap (%emit-dual-stream-k-mac-loop L g sa-sym sb-or-g-sym sb-u-sym sk row-e unroll?)))
      (else
       (wrap (%emit-stream-k-mac-loop L g sa-sym sb-or-g-sym sk (mma-warp-grid-gate-accs g) row-e unroll?))))))

;; Emit single-stream MMA accumulator -> SRAM storeback for ANY `(tiles-m x tiles-n)`!
(def (emit-mma-grid-store-sram! L (g : mma-warp-grid) dst-sram (dst-stride : :fixnum)
                                row-base: (row-base-ovr #f) row-guard: (row-guard 'bm))
  (let* ((wm    (mma-warp-grid-warps-m g))
         (tm    (mma-warp-grid-tiles-m g))
         (tn    (mma-warp-grid-tiles-n g))
         (mma-m (mma-warp-grid-mma-m g))
         (mma-n (mma-warp-grid-mma-n g))
         (accs  (mma-warp-grid-gate-accs g))
         (row-b (or row-base-ovr (if (fx= wm 1) '(u 0) 'sg_m)))
         (stores
           (apply append
             (map (lambda (mi)
                    (apply append
                      (map (lambda (ni)
                             (let ((acc  (list-ref accs (fx+ (fx* mi tn) ni)))
                                   (ncol (%mma-col-off 'sg_n ni mma-n))
                                   (nrow (%mma-row-off row-b mi mma-m)))
                               (tile-ir-stmts L (mma-store ,acc ,dst-sram dst-stride ,ncol ,nrow))))
                           (%iota-step tn 1))))
                  (%iota-step tm 1)))))
    (if (and row-guard (fx> wm 1))
      (tile-ir-stmts L (if (< sg_m ,row-guard) ((splice stores))))
      stores)))

;; Emit dual-stream (SwiGLU gate + up) MMA accumulator -> SRAM storeback for ANY `(tiles-m x tiles-n)`!
(def (emit-mma-grid-dual-store-sram! L (g : mma-warp-grid) cg-sram cu-sram (dst-stride : :fixnum)
                                     row-base: (row-base-ovr #f) row-guard: (row-guard 'bm))
  (let* ((wm     (mma-warp-grid-warps-m g))
         (tm     (mma-warp-grid-tiles-m g))
         (tn     (mma-warp-grid-tiles-n g))
         (mma-m  (mma-warp-grid-mma-m g))
         (mma-n  (mma-warp-grid-mma-n g))
         (split? (mma-warp-grid-split-warps? g))
         (row-b  (or row-base-ovr (if (fx= wm 1) '(u 0) 'sg_m))))
    (if split?
      (let ((acc (car (mma-warp-grid-gate-accs g))))
        (tile-ir-stmts L
          (if (== is_u_sg (u 0))
            ((mma-store ,acc ,cg-sram dst-stride sg_n ,row-b))
            ((mma-store ,acc ,cu-sram dst-stride sg_n ,row-b)))))
      (let* ((gaccs (mma-warp-grid-gate-accs g))
             (uaccs (mma-warp-grid-up-accs g))
             (stores
               (apply append
                 (map (lambda (mi)
                        (apply append
                          (map (lambda (ni)
                                 (let ((gacc (list-ref gaccs (fx+ (fx* mi tn) ni)))
                                       (uacc (list-ref uaccs (fx+ (fx* mi tn) ni)))
                                       (ncol (%mma-col-off 'sg_n ni mma-n))
                                       (nrow (%mma-row-off row-b mi mma-m)))
                                   (tile-ir-stmts L
                                     (mma-store ,gacc ,cg-sram dst-stride ,ncol ,nrow)
                                     (mma-store ,uacc ,cu-sram dst-stride ,ncol ,nrow))))
                               (%iota-step tn 1))))
                      (%iota-step tm 1)))))
        (if (and row-guard (fx> wm 1))
          (tile-ir-stmts L (if (< sg_m ,row-guard) ((splice stores))))
          stores)))))

;; ---------------------------------------------------------------------------
;; 4. Zero-SRAM Register-Stream Plan (`register-stream-plan`)
;; ---------------------------------------------------------------------------

(defstruct register-stream-plan
  ((batch-m            : :fixnum)
   (rows-per-tg        : :fixnum)
   (warps              : :fixnum)
   (tg-threads         : :fixnum)
   (static-sram-bytes  : :fixnum)
   (quant-dtype        : :symbol)
   (hoisted-bias-zero? : :boolean))
  constructor: :init!
  id: tao3k/kontinuum/kernel/tile-pipeline#register-stream-plan
  transparent: #t
  final: #t)

(defmethod {:init! register-stream-plan}
  (lambda (self (batch-m : :fixnum)
                (rows-per-tg : :fixnum)
                (warps : :fixnum)
                (quant-dtype : :symbol := 'q4_0))
    (when (or (fx<= batch-m 0) (fx<= rows-per-tg 0) (fx<= warps 0))
      (error "make-register-stream-plan: invalid geometry" batch-m rows-per-tg warps))
    (struct-instance-init! self
      batch-m rows-per-tg warps (fx* warps 32) 0 quant-dtype #t)))
