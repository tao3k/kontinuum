;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Affine Tile Layout & Cooperative Copy Partition Algebra
;;; (`kernel/s-tile-lang/geometry-layout.ss`).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/s-tile-lang/objects`; never import directly.

(import (only-in :clan/poo/object .@ .call)
        "./lowering.ss"
        "./syntax.ss")

(export
  ;; Private sibling helpers (not re-exported by `geometry.ss`)
  %log2-exact
  %sym
  %iota-step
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
  emit-coop-row-passes!)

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
  (when (fx<= step 0)
    (error "%iota-step: step must be positive" n step))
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
  id: tao3k/kontinuum/kernel/s-tile-lang#tile-layout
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
  id: tao3k/kontinuum/kernel/s-tile-lang#coop-copy-plan
  transparent: #t
  final: #t)

(defmethod {:init! coop-copy-plan}
  (lambda (self (threads : :fixnum) (rows : :fixnum)
                (cols : :fixnum) (vec-elems : :fixnum := 4))
    (unless (and (fx> threads 0) (fx> rows 0) (fx> cols 0) (fx> vec-elems 0)
                 (fx= (fxand vec-elems (fx- vec-elems 1)) 0))
      (error "make-coop-copy-plan: non-bijective cooperative partition"
             threads rows cols vec-elems))
    (let* ((t-row  (fxquotient cols vec-elems))
           (r-pass (if (fx> t-row 0) (fxquotient threads t-row) 0)))
      (unless (and (fx= (fxmodulo cols vec-elems) 0)
                   (fx> t-row 0)
                   (fx= (fxand t-row (fx- t-row 1)) 0)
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
  (let ((rows (coop-copy-plan-rows plan))
        (rp   (coop-copy-plan-rows-per-pass plan))
        (tr   (coop-copy-plan-threads-per-row plan)))
    (when (or (fx< r 0) (fx>= r rows) (fx< v 0) (fx>= v tr))
      (error "coop-copy-encode: coordinate out of bounds" r v rows tr))
    (values (fxquotient r rp)
            (fx+ (fx* (fxmodulo r rp) tr) v))))

(def (coop-copy-decode (plan : coop-copy-plan) (pass : :fixnum) (tid : :fixnum))
  (let ((np  (coop-copy-plan-num-passes plan))
        (act (coop-copy-plan-active-threads plan))
        (rp  (coop-copy-plan-rows-per-pass plan))
        (tr  (coop-copy-plan-threads-per-row plan)))
    (when (or (fx< pass 0) (fx>= pass np) (fx< tid 0) (fx>= tid act))
      (error "coop-copy-decode: pass/tid out of bounds" pass tid np act))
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

