;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Online Attention & Chunk Recurrent Geometry Plans
;;; (`kernel/s-tile-lang/geometry-plans.ss`).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/s-tile-lang/objects`; never import directly.
;;;
;;; Formally verified by `dev/proofs/lean/TileGeometryAlgebraSafety.lean` (Parts 6 & 7):
;;;   5. `online-attention-plan` : SRAM-Q Flash-AMX `(Br, Bc, D, BK)` geometry with
;;;      bijective row ownership, zero-spill FP32 accumulator ceiling (`<= 32` regs),
;;;      and unified QK^T + PV MMA emission (`OnlineAttentionSkeleton`).
;;;   6. `chunk-recurrent-plan`  : Chunked WY/SSM linear recurrence partition &
;;;      exact affine state conservation (`ChunkRecurrentSkeleton`).

(import "./lowering.ss"
        "./syntax.ss"
        (only-in "./geometry-layout.ss" %log2-exact %sym %iota-step)
        "./geometry-mma.ss")

(export
  ;; 5. Online Attention Skeleton Algebra
  (struct-out online-attention-plan)
  online-attention-row-index
  online-attention-row-owner
  emit-online-attention-coords
  emit-online-attention-qkt-mac!
  emit-online-attention-pv-mac!
  ;; 6. Chunk Recurrent Skeleton Algebra
  (struct-out chunk-recurrent-plan)
  chunk-recurrent-partition
  chunk-recurrent-affine-fold)

;; ---------------------------------------------------------------------------
;; 5. Online Attention Skeleton Plan (`online-attention-plan`)
;; ---------------------------------------------------------------------------

(defstruct online-attention-plan
  ((br            : :fixnum)
   (bc            : :fixnum)
   (head-dim      : :fixnum)
   (bk            : :fixnum)
   (warps         : :fixnum)
   (rows-per-warp : :fixnum)
   (chunks-d      : :fixnum)
   (o-acc-regs    : :fixnum)
   (qkt-grid      : mma-warp-grid)
   (pv-grid       : mma-warp-grid))
  constructor: :init!
  id: tao3k/kontinuum/kernel/s-tile-lang#online-attention-plan
  transparent: #t
  final: #t)

(defmethod {:init! online-attention-plan}
  (lambda (self (br : :fixnum) (bc : :fixnum) (head-dim : :fixnum)
                (bk : :fixnum := 64) (warps : :fixnum := 8))
    (let* ((rpw      (if (fx> warps 0) (fxquotient br warps) 0))
           (chunks-d (if (fx> bk 0) (fxquotient head-dim bk) 0))
           (o-regs   (fx* rpw (fx* 2 chunks-d))))
      (unless (and (fx> br 0) (fx> bc 0) (fx> head-dim 0) (fx> bk 0) (fx> warps 0)
                   (fx= (fxmodulo br 8) 0) (fx= (fxmodulo bc 8) 0) (fx= (fxmodulo bk 8) 0)
                   (fx> rpw 0) (fx= (fx* warps rpw) br)
                   (fx> chunks-d 0) (fx= (fx* chunks-d bk) head-dim)
                   (fx<= o-regs 32))
        (error "make-online-attention-plan: invalid geometry or register spill"
               br bc head-dim bk warps o-regs))
      (let* ((wm    (fxquotient br 8))
             (qkt-g (make-mma-warp-grid br bc bk warps 'fp16-high-throughput 1
                                        warps-m-override: wm acc-prefixes: '("s" "s")))
             (pv-g  (make-mma-warp-grid br bk bc warps 'fp16-high-throughput 1
                                        warps-m-override: wm acc-prefixes: '("o" "o"))))
        (struct-instance-init! self
          br bc head-dim bk warps rpw chunks-d o-regs qkt-g pv-g)))))

;; Lean 4 Theorem `online_attention_row_partition_{bijective,disjoint}`
(def (online-attention-row-index (p : online-attention-plan) (sg : :fixnum) (local-row : :fixnum)) => :fixnum
  (let ((warps (online-attention-plan-warps p))
        (rpw   (online-attention-plan-rows-per-warp p)))
    (unless (and (fx>= sg 0) (fx< sg warps)
                 (fx>= local-row 0) (fx< local-row rpw))
      (error "online-attention-row-index: warp or local row out of bounds"
             sg warps local-row rpw))
    (fx+ (fx* sg rpw) local-row)))

(def (online-attention-row-owner (p : online-attention-plan) (row : :fixnum))
  (let ((br  (online-attention-plan-br p))
        (rpw (online-attention-plan-rows-per-warp p)))
    (unless (and (fx>= row 0) (fx< row br))
      (error "online-attention-row-owner: row out of bounds" row br))
    (values (fxquotient row rpw) (fxmodulo row rpw))))

;; Emit unified `(sm, sn, sg_m, sg_n, sg_npv)` coordinates directly from `qkt-grid` & `pv-grid`!
(def (emit-online-attention-coords L (p : online-attention-plan))
  (let* ((qg     (online-attention-plan-qkt-grid p))
         (pg     (online-attention-plan-pv-grid p))
         (wn     (mma-warp-grid-warps-n qg))
         (wn-sh  (%log2-exact wn))
         (wn-msk (fx- wn 1))
         (q-step (fx* (mma-warp-grid-tiles-n qg) (mma-warp-grid-mma-n qg)))
         (p-step (fx* (mma-warp-grid-tiles-n pg) (mma-warp-grid-mma-n pg))))
    (tile-ir-stmts L
      (decl uint sm     (shr sg (u ,wn-sh)))
      (decl uint sn     (bit-and sg (u ,wn-msk)))
      (decl uint sg_m   (* sm (u 8)))
      (decl uint sg_n   (* sn (u ,q-step)))
      (decl uint sg_npv (* sn (u ,p-step))))))

;; Emit `QK^T` MMA contraction over resident `sQ[Br][D]` (col offset `d0 + kk`) x `sKV[Bc][BK]` (transposed)!
(def (emit-online-attention-qkt-mac! L (p : online-attention-plan) sq-sym skv-sym d0-sym)
  (let* ((qg    (online-attention-plan-qkt-grid p))
         (D     (online-attention-plan-head-dim p))
         (bk    (online-attention-plan-bk p))
         (tn    (mma-warp-grid-tiles-n qg))
         (mma-n (mma-warp-grid-mma-n qg))
         (mma-k (mma-warp-grid-mma-k qg))
         (accs  (mma-warp-grid-gate-accs qg))
         (b-decls
           (apply append
             (map (lambda (ni) (tile-ir-stmts L (mma-frag ,(%sym "bk" ni)))) (%iota-step tn 1))))
         (b-loads
           (apply append
             (map (lambda (ni)
                    (let ((ncol (if (fx= ni 0) 'sg_n `(+ sg_n (u ,(fx* ni mma-n))))))
                      (tile-ir-stmts L (mma-load ,(%sym "bk" ni) ,skv-sym bk kk ,ncol #t))))
                  (%iota-step tn 1))))
         (macs
           (apply append
             (map (lambda (ni)
                    (tile-ir-stmts L (mma-mulacc ,(list-ref accs ni) aq0 ,(%sym "bk" ni))))
                  (%iota-step tn 1)))))
    (tile-ir-stmts L
      (pragma-unroll)
      (for (decl uint kk (u 0)) (< kk (u ,bk)) (+= kk (u ,mma-k))
        (mma-frag aq0)
        (splice b-decls)
        (mma-load aq0 ,sq-sym D (+ ,d0-sym kk) sg_m #f)
        (splice b-loads)
        (splice macs)))))

;; Emit non-transposed `P @ V` MMA contraction (`sP[Br][Bc]` x `sKV[Bc][BK]` -> `o0..o{tn-1}`)!
(def (emit-online-attention-pv-mac! L (p : online-attention-plan) sp-sym skv-sym)
  (let* ((pg    (online-attention-plan-pv-grid p))
         (bc    (online-attention-plan-bc p))
         (bk    (online-attention-plan-bk p))
         (tn    (mma-warp-grid-tiles-n pg))
         (mma-n (mma-warp-grid-mma-n pg))
         (mma-k (mma-warp-grid-mma-k pg))
         (accs  (mma-warp-grid-gate-accs pg))
         (b-decls
           (apply append
             (map (lambda (ni) (tile-ir-stmts L (mma-frag ,(%sym "bv" ni)))) (%iota-step tn 1))))
         (b-loads
           (apply append
             (map (lambda (ni)
                    (let ((ncol (if (fx= ni 0) 'sg_npv `(+ sg_npv (u ,(fx* ni mma-n))))))
                      (tile-ir-stmts L (mma-load ,(%sym "bv" ni) ,skv-sym bk ,ncol kk #f))))
                  (%iota-step tn 1))))
         (macs
           (apply append
             (map (lambda (ni)
                    (tile-ir-stmts L (mma-mulacc ,(list-ref accs ni) ap0 ,(%sym "bv" ni))))
                  (%iota-step tn 1)))))
    (tile-ir-stmts L
      (pragma-unroll)
      (for (decl uint kk (u 0)) (< kk (u ,bc)) (+= kk (u ,mma-k))
        (mma-frag ap0)
        (splice b-decls)
        (mma-load ap0 ,sp-sym bc kk sg_m #f)
        (splice b-loads)
        (splice macs)))))

;; ---------------------------------------------------------------------------
;; 6. Chunk Recurrent Skeleton Plan (`chunk-recurrent-plan`)
;; ---------------------------------------------------------------------------

(defstruct chunk-recurrent-plan
  ((head-dim          : :fixnum)
   (chunk-size        : :fixnum)
   (unroll-float4s    : :fixnum)
   (warps             : :fixnum)
   (tg-threads        : :fixnum)
   (state-regs-lane   : :fixnum)
   (static-sram-bytes : :fixnum))
  constructor: :init!
  id: tao3k/kontinuum/kernel/s-tile-lang#chunk-recurrent-plan
  transparent: #t
  final: #t)

(defmethod {:init! chunk-recurrent-plan}
  (lambda (self (head-dim : :fixnum) (chunk-size : :fixnum)
                (unroll-float4s : :fixnum := 8) (warps : :fixnum := 4))
    (let ((regs (fx* 4 unroll-float4s)))
      (unless (and (fx> head-dim 0) (fx> chunk-size 0)
                   (fx> unroll-float4s 0) (fx> warps 0) (fx<= warps 32)
                   (fx<= regs 32) (fx<= regs head-dim)
                   (fx= (fxmodulo head-dim 4) 0))
        (error "make-chunk-recurrent-plan: invalid geometry or register spill"
               head-dim chunk-size unroll-float4s warps regs))
      (struct-instance-init! self
        head-dim chunk-size unroll-float4s warps (fx* warps 32) regs 0))))

;; Lean 4 Theorem `chunk_recurrent_partition_exact`
(def (chunk-recurrent-partition (p : chunk-recurrent-plan) (t : :fixnum))
  (when (fx< t 0)
    (error "chunk-recurrent-partition: negative timestep" t))
  (let ((cs (chunk-recurrent-plan-chunk-size p)))
    (values (fxquotient t cs) (fxmodulo t cs))))

;; Lean 4 Theorem `chunk_recurrent_state_conservation`:
;; collapses `[(a_k . u_k) ...]` into exact affine pair `(A_chunk . U_chunk)`.
(def (chunk-recurrent-affine-fold (steps : :list))
  (let lp ((xs steps) (a 1.0) (u 0.0))
    (if (null? xs)
      (cons a u)
      (let ((step (car xs)))
        (unless (and (pair? step) (real? (car step)) (real? (cdr step)))
          (error "chunk-recurrent-affine-fold: step must be a pair of real numbers" step))
        (let ((ai (exact->inexact (car step)))
              (ui (exact->inexact (cdr step))))
          (unless (and (finite? ai) (finite? ui))
            (error "chunk-recurrent-affine-fold: non-finite step coefficient" ai ui))
          (let ((na (* ai a))
                (nu (+ (* ai u) ui)))
            (unless (and (finite? na) (finite? nu))
              (error "chunk-recurrent-affine-fold: non-finite recurrence overflow" na nu))
            (lp (cdr xs) na nu)))))))
