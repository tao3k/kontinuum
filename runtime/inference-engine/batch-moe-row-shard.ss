;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adaptive 2D (Expert x 64B-Aligned Output-Row-Block) Fused SMP Sharding for
;;; Zipfian-Skewed MoE Experts (`runtime/inference-engine/batch-moe-row-shard.ss`).
;;;
;;; When a layer routes all active tokens to fewer distinct experts than available
;;; SMP workers (`0 < n-par < eff-w`, the Zipfian hot-expert concentration regime),
;;; all `n-par` experts are co-dispatched in 2 flat SMP barriers:
;;;   1. Fused `(gate[lo..hi] + up[lo..hi] + act-fn[lo..hi])` across `n-par * spe` shards;
;;;   2. `down[lo..hi]` across `n-par * spe` shards.
;;; Supports both `FP32` (`dense` / `exact-pinned` / hot-resident) and `Q2_0_EMMU + EoRA`
;;; slabs while preserving strict `0-ULP` parity and fail-closed seal verification.

(import :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 swiglu-f32! matvec-rows-offset-batch-f32! row-block-shard-bounds)
        (only-in :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
                 q2-eora-matrix? q2-eora-matrix-rows q2-eora-matrix-cols
                 verify-q2-eora-matrix-seal?
                 q2-eora-matvec-rows-batch-f32! q2-eora-matvec-batch-f32!
                 physical-elastic-moe-store-eora-rank
                 physical-expert-slab-layer physical-expert-slab-eid
                 physical-expert-slab-q2-gate physical-expert-slab-q2-up
                 physical-expert-slab-q2-down
                 physical-expert-slab-hot-gate physical-expert-slab-hot-up
                 physical-expert-slab-hot-down))

(export batch-dispatch-q2-row-block-matvec!
        batch-exec-skewed-moe-groups!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%fill-io! ms (gsz : :fixnum) xb-v gxbs gouts)
  (if (vector? ms)
    (let ((rs (##vector-ref ms 0)) (os (##vector-ref ms 1)) (off (##vector-ref ms 2)))
      (let lp ((j 0))
        (when (##fx< j gsz)
          (##vector-set! gxbs j (##vector-ref xb-v (##s32vector-ref rs (##fx+ off j))))
          (##vector-set! gouts j (##vector-ref os (##fx+ off j)))
          (lp (##fx+ j 1)))))
    (let lp ((xs ms) (j 0))
      (when (pair? xs)
        (##vector-set! gxbs j (##vector-ref xb-v (caar xs)))
        (##vector-set! gouts j (cdar xs))
        (lp (cdr xs) (##fx+ j 1))))))

(def (%apply-act-slice! (geglu? : :boolean)
                        (gb : :f32vector) (ub : :f32vector) (ab : :f32vector)
                        (lo : :fixnum) (hi : :fixnum)) => :void
  (if geglu?
    (let lp ((i lo))
      (when (##fx< i hi)
        (##f32vector-set! ab i (fl* (forward-gelu-tanh-f64 (##f32vector-ref gb i))
                                    (##f32vector-ref ub i)))
        (lp (##fx+ i 1))))
    (swiglu-f32! gb lo ub lo ab lo (##fx- hi lo)))
  (void))

;; Cache-line-aligned (`64B` = `16` `f32`) disjoint output-row-block SMP batch matvec
;; for `Q2_0_EMMU + EoRA` slabs (`0-ULP` bit-exact with `q2-eora-matvec-batch-f32!`).
(def (batch-dispatch-q2-row-block-matvec! bc pool (eff-w : :fixnum)
                                          qm (xbs-vec : :vector) (outs-vec : :vector)
                                          (m : :fixnum) (rk : :fixnum)
                                          (ser-svx : :f32vector) (ser-cell : :f64vector)) => :void
  (let ((rows (q2-eora-matrix-rows qm))
        (cols (q2-eora-matrix-cols qm))
        (need (fxmax rk (fx* m rk))))
    (if (and (batch-smp-pool? pool) (fx>= eff-w 2) (fx>= rows 32)
             (##fx= (##fxand cols 31) 0))
      (let ((n-shards (fxmin eff-w rows)))
        (batch-pool-dispatch! bc pool n-shards
          (lambda (k sc)
            (let-values (((lo hi) (row-block-shard-bounds rows n-shards k)))
              (when (fx< lo hi)
                (let* ((svx0 (if sc (batch-smp-worker-scratch-svx sc) ser-svx))
                       (svx  (if (fx> need (f32vector-length svx0)) (make-f32vector need 0.0) svx0))
                       (cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-cell)))
                  (q2-eora-matvec-rows-batch-f32! qm xbs-vec outs-vec m lo hi svx cell)))))))
      (let ((svx (if (fx> need (f32vector-length ser-svx)) (make-f32vector need 0.0) ser-svx)))
        (q2-eora-matvec-batch-f32! qm xbs-vec outs-vec m svx ser-cell))))
  (void))

(def (%pool-expert-scratch pool (ei : :fixnum))
  (if (##fx= ei 0)
    (batch-smp-pool-main-scratch pool)
    (vector-ref (batch-smp-pool-scratches pool) (##fx- ei 1))))

;; Execute `0 < n-par < eff-w` skewed expert groups via 2D `(expert x row-shard)`
;; fused dispatch (`2` SMP barriers total for all `n-par` experts combined).
(def (batch-exec-skewed-moe-groups! bc pool (eff-w : :fixnum) lw
                                    (par-v : :vector) (n-par : :fixnum)
                                    xb-v _gxbs _gouts _gate-v _up-v _act-v
                                    (hdim : :fixnum) (moed : :fixnum)
                                    act-fn ser-mc) => :void
  (let* ((geglu?   (eq? act-fn forward-geglu-f32!))
         (spe      (fxmax 1 (fxquotient (fx+ eff-w (fx- n-par 1)) n-par)))
         (n-jobs   (fx* n-par spe))
         (m-sc     (batch-smp-pool-main-scratch pool))
         (ser-svx  (batch-smp-worker-scratch-svx m-sc))
         (m-su32   (batch-smp-worker-scratch-seal-u32 m-sc))
         ;; Per-expert unpacked descriptor vector: #(q2? wg wgo wu wuo wd wdo rk gsz e-sc)
         (edescs   (make-vector n-par #f))
         (use-2d?  (and (fx>= moed 32) (fx>= hdim 32) (fx<= n-par eff-w))))
    ;; Validate seals (fail-closed) and populate disjoint per-expert IO slots from pool scratches.
    (let prep ((i 0))
      (when (fx< i n-par)
        (let* ((job  (vector-ref par-v i))
               (tag  (vector-ref job 0))
               (e-sc (%pool-expert-scratch pool i)))
          (using (es e-sc :- batch-smp-worker-scratch)
            (cond
              ((eq? tag 'slab-ro)
               (let* ((ps   (vector-ref job 1))
                      (sl   (vector-ref job 2))
                      (path (vector-ref job 3))
                      (ms   (vector-ref job 4))
                      (gsz  (vector-ref job 5)))
                 (%fill-io! ms gsz xb-v es.gxbs es.gouts)
                 (if (or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm))
                   (let ((qg (physical-expert-slab-q2-gate sl))
                         (qu (physical-expert-slab-q2-up sl))
                         (qd (physical-expert-slab-q2-down sl))
                         (rk (physical-elastic-moe-store-eora-rank ps)))
                     (unless (and (q2-eora-matrix? qg) (q2-eora-matrix? qu) (q2-eora-matrix? qd)
                                  (verify-q2-eora-matrix-seal? qg m-su32)
                                  (verify-q2-eora-matrix-seal? qu m-su32)
                                  (verify-q2-eora-matrix-seal? qd m-su32))
                       (error "batch-exec-skewed-moe-groups!: fail-closed seal violation"
                              (physical-expert-slab-layer sl) (physical-expert-slab-eid sl)))
                     (when (or (not (##fx= (##fxand (q2-eora-matrix-cols qg) 31) 0))
                               (not (##fx= (##fxand (q2-eora-matrix-cols qd) 31) 0)))
                       (set! use-2d? #f))
                     (vector-set! edescs i (vector #t qg 0 qu 0 qd 0 rk gsz e-sc)))
                   (vector-set! edescs i
                     (vector #f (physical-expert-slab-hot-gate sl) 0
                             (physical-expert-slab-hot-up sl) 0
                             (physical-expert-slab-hot-down sl) 0 0 gsz e-sc)))))
              ((eq? tag 'exact-pinned)
               (let ((wg  (vector-ref job 2)) (wu (vector-ref job 3)) (wd (vector-ref job 4))
                     (ms  (vector-ref job 5)) (gsz (vector-ref job 6)))
                 (%fill-io! ms gsz xb-v es.gxbs es.gouts)
                 (vector-set! edescs i (vector #f wg 0 wu 0 wd 0 0 gsz e-sc))))
              (else
               (let* ((eid (vector-ref job 1)) (ms (vector-ref job 2)) (gsz (vector-ref job 3))
                      (go  (fx* eid moed hdim)) (do (fx* eid hdim moed)))
                 (%fill-io! ms gsz xb-v es.gxbs es.gouts)
                 (vector-set! edescs i
                   (vector #f (layer-weights-moe-w-gate lw) go
                           (layer-weights-moe-w-up lw)   go
                           (layer-weights-moe-w-down lw) do 0 gsz e-sc)))))))
        (prep (fx+ i 1))))
    (if use-2d?
      (begin
        ;; Pass 1 (1 barrier): Fused `gate[lo..hi] + up[lo..hi] + act-fn[lo..hi]` across all `n-par * spe` shards.
        (batch-pool-dispatch! bc pool n-jobs
          (lambda (k sc)
            (let* ((ei   (##fxquotient k spe))
                   (si   (##fxmodulo k spe))
                   (ed   (##vector-ref edescs ei))
                   (q2?  (##vector-ref ed 0))
                   (wg   (##vector-ref ed 1)) (wgo (##vector-ref ed 2))
                   (wu   (##vector-ref ed 3)) (wuo (##vector-ref ed 4))
                   (rk   (##vector-ref ed 7)) (gsz (##vector-ref ed 8))
                   (e-sc (##vector-ref ed 9))
                   (cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-mc)))
              (let-values (((lo hi) (row-block-shard-bounds moed spe si)))
                (when (##fx< lo hi)
                  (using (es e-sc :- batch-smp-worker-scratch)
                    (if q2?
                      (let* ((need (fxmax rk (fx* gsz rk)))
                             (svx0 (if sc (batch-smp-worker-scratch-svx sc) ser-svx))
                             (svx  (if (fx> need (f32vector-length svx0)) (make-f32vector need 0.0) svx0)))
                        (q2-eora-matvec-rows-batch-f32! wg es.gxbs es.gate-v gsz lo hi svx cell)
                        (q2-eora-matvec-rows-batch-f32! wu es.gxbs es.up-v   gsz lo hi svx cell))
                      (begin
                        (matvec-rows-offset-batch-f32! wg wgo es.gxbs es.gate-v gsz hdim lo hi cell)
                        (matvec-rows-offset-batch-f32! wu wuo es.gxbs es.up-v   gsz hdim lo hi cell)))
                    (let jlp ((j 0))
                      (when (##fx< j gsz)
                        (%apply-act-slice! geglu?
                          (##vector-ref es.gate-v j) (##vector-ref es.up-v j) (##vector-ref es.act-v j) lo hi)
                        (jlp (##fx+ j 1))))))))))
        ;; Pass 2 (1 barrier): `down[lo..hi]` across all `n-par * spe` shards.
        (batch-pool-dispatch! bc pool n-jobs
          (lambda (k sc)
            (let* ((ei   (##fxquotient k spe))
                   (si   (##fxmodulo k spe))
                   (ed   (##vector-ref edescs ei))
                   (q2?  (##vector-ref ed 0))
                   (wd   (##vector-ref ed 5)) (wdo (##vector-ref ed 6))
                   (rk   (##vector-ref ed 7)) (gsz (##vector-ref ed 8))
                   (e-sc (##vector-ref ed 9))
                   (cell (if sc (batch-smp-worker-scratch-mv-cell sc) ser-mc)))
              (let-values (((lo hi) (row-block-shard-bounds hdim spe si)))
                (when (##fx< lo hi)
                  (using (es e-sc :- batch-smp-worker-scratch)
                    (if q2?
                      (let* ((need (fxmax rk (fx* gsz rk)))
                             (svx0 (if sc (batch-smp-worker-scratch-svx sc) ser-svx))
                             (svx  (if (fx> need (f32vector-length svx0)) (make-f32vector need 0.0) svx0)))
                        (q2-eora-matvec-rows-batch-f32! wd es.act-v es.gouts gsz lo hi svx cell))
                      (matvec-rows-offset-batch-f32! wd wdo es.act-v es.gouts gsz moed lo hi cell)))))))))
      ;; Small-dim / non-32-aligned fallback
      (let flp ((i 0))
        (when (fx< i n-par)
          (let* ((ed   (vector-ref edescs i))
                 (q2?  (vector-ref ed 0))
                 (wg   (vector-ref ed 1)) (wgo (vector-ref ed 2))
                 (wu   (vector-ref ed 3)) (wuo (vector-ref ed 4))
                 (wd   (vector-ref ed 5)) (wdo (vector-ref ed 6))
                 (rk   (vector-ref ed 7)) (gsz (vector-ref ed 8))
                 (e-sc (vector-ref ed 9)))
            (using (es e-sc :- batch-smp-worker-scratch)
              (if q2?
                (let* ((need (fxmax rk (fx* gsz rk)))
                       (svx  (if (fx> need (f32vector-length ser-svx)) (make-f32vector need 0.0) ser-svx)))
                  (q2-eora-matvec-batch-f32! wg es.gxbs es.gate-v gsz svx ser-mc)
                  (q2-eora-matvec-batch-f32! wu es.gxbs es.up-v   gsz svx ser-mc)
                  (let jlp ((j 0))
                    (when (##fx< j gsz)
                      (act-fn (##vector-ref es.gate-v j) (##vector-ref es.up-v j) (##vector-ref es.act-v j) moed)
                      (jlp (##fx+ j 1))))
                  (q2-eora-matvec-batch-f32! wd es.act-v es.gouts gsz svx ser-mc))
                (begin
                  (batch-dispatch-row-block-matvec! bc pool eff-w wg wgo es.gxbs es.gate-v gsz moed hdim ser-mc)
                  (batch-dispatch-row-block-matvec! bc pool eff-w wu wuo es.gxbs es.up-v   gsz moed hdim ser-mc)
                  (let jlp ((j 0))
                    (when (##fx< j gsz)
                      (act-fn (##vector-ref es.gate-v j) (##vector-ref es.up-v j) (##vector-ref es.act-v j) moed)
                      (jlp (##fx+ j 1))))
                  (batch-dispatch-row-block-matvec! bc pool eff-w wd wdo es.act-v es.gouts gsz hdim moed ser-mc)))))
          (flp (fx+ i 1))))))
  (void))
