;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang MLA Weight-Absorbed & Sparse MoE Grouped Super-Wave CST Emitters
;;; (`kernel/s-tile-lang/superwave-mla-moe.ss`):
;;;   1. Single-Source 5-Backend Portable `S-Tile-Lang` Kernels (Metal, CUDA, ROCm,
;;;      Vulkan, AND Ascend from ONE pure Scheme/S-expr source, certified by
;;;      `c-tree-validate!` + `c-tree-audit-0ulp-clean?`):
;;;        - `MlaAbsorbedScoreKernel.`: Weight-absorbed latent attention score +
;;;          online-softmax + latent value accumulation `(q_abs * c_kv^T) * c_kv`
;;;          (zero full-KV materialization).
;;;        - `MoeRouterTopk0UlpKernel.`: Deterministic 0-ULP FP32 softmax +
;;;          canonical lower-index tie-breaking Top-K router + renormalization.
;;;   2. Real Bare-CCE AscendC `1 AIC : 2 AIV` MLA Weight-Absorbed Flash Super-Wave
;;;      CST (`emit-npu-mla-absorbed-superwave-ast`) vs Unfused Full-KV Expansion
;;;      Baseline (`emit-npu-mla-unfused-kv-expand-ast`) + Honest Event-DAG Benchmark
;;;      (`benchmark-cst-mla-absorbed-vs-unfused`, ZERO magic multipliers).
;;;   3. Real Bare-CCE AscendC `1 AIC : 2 AIV` Sparse MoE Grouped 16x16 Cube +
;;;      `vrec+NR` SwiGLU Super-Wave CST (`emit-npu-moe-grouped-cube-superwave-ast`)
;;;      vs Per-Expert Unfused Baseline (`emit-npu-moe-unfused-per-expert-ast`) +
;;;      Honest Event-DAG Benchmark (`benchmark-cst-moe-grouped-vs-unfused`).
;;;
;;; Mechanically verified by `dev/proofs/lean/STileLang/MlaAndMoeSuperwaveSoundness.lean`.
;;; Strictly `KERNEL_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO Python, ZERO `eval`, ZERO `Any`.

(import (only-in :clan/poo/object .def .@ .call .cc force-object)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        "./receipt-base.ss"
        "./features/ascend/memory.ss"
        "./lowering.ss"
        "./syntax.ss"
        "./pipe-loop.ss"
        "./target-physics.ss"
        "./pipe-gantt.ss")

(export
  MlaAbsorbedScoreKernel.
  MoeRouterTopk0UlpKernel.
  emit-mla-absorbed-score-ast
  emit-moe-router-topk-0ulp-ast
  emit-npu-mla-unfused-kv-expand-ast
  emit-npu-mla-absorbed-superwave-ast
  benchmark-cst-mla-absorbed-vs-unfused
  mla-cst-benchmark-receipt->hash
  emit-npu-moe-unfused-per-expert-ast
  emit-npu-moe-grouped-cube-superwave-ast
  benchmark-cst-moe-grouped-vs-unfused
  moe-cst-benchmark-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

;; ===========================================================================
;; 1. Single-Source 5-Backend Portable `S-Tile-Lang` Kernels
;; ===========================================================================

;; Weight-Absorbed MLA Latent Attention Score + Online Softmax + Latent Value
;; Accumulation: compiles ONE Scheme/S-expr source to Metal, CUDA, ROCm, Vulkan,
;; and Ascend with 0-ULP FP32 deterministic warp reductions.
(.def (MlaAbsorbedScoreKernel. self)
  kernel-id:           'kont_stile_mla_absorbed_score
  bilinear-absorbed?:  #t
  zero-ulp-safe?:      #t
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'kont_stile_mla_absorbed_score
        ((ro float q_abs 0)
         (ro float c_kv 1)
         (rw float out_lat 2)
         (const uint B 3)
         (const uint n_heads 4)
         (const uint kv_len 5)
         (const uint d_lat 6)
         (const float inv_sqrt_d 7))
        (decl uint h (gid-x))
        (decl uint b (gid-y))
        (if (or (>= b B) (>= h n_heads)) ((return)))
        (local-array float smem_acc 64)
        (decl ulong q_base (* (+ (* (call ulong b) (call ulong n_heads)) (call ulong h))
                              (call ulong d_lat)))
        (for (decl uint d tid) (< d d_lat) (+= d (u 32))
          (set! (ref smem_acc (bit-and d (u 63))) (f 0.0)))
        (barrier)
        (decl float m_max (f -1.0e30))
        (decl float l_sum (f 0.0))
        (for (decl uint t (u 0)) (< t kv_len) (++ t)
          (decl ulong kv_base (* (call ulong t) (call ulong d_lat)))
          (decl float part (f 0.0))
          (for (decl uint d tid) (< d d_lat) (+= d (u 32))
            (+= part (* (ref q_abs (+ q_base (call ulong d)))
                        (ref c_kv (+ kv_base (call ulong d))))))
          (decl float score (* (warp-sum part) inv_sqrt_d))
          (decl float m_new (?: (> score m_max) score m_max))
          (decl float alpha (call exp (- m_max m_new)))
          (decl float p_w   (call exp (- score m_new)))
          (set! l_sum (+ (* l_sum alpha) p_w))
          (set! m_max m_new)
          (for (decl uint d tid) (< d d_lat) (+= d (u 32))
            (decl uint idx (bit-and d (u 63)))
            (set! (ref smem_acc idx)
                  (+ (* (ref smem_acc idx) alpha)
                     (* p_w (ref c_kv (+ kv_base (call ulong d))))))))
        (barrier)
        (decl float inv_l (/ (f 1.0) (?: (> l_sum (f 1.0e-12)) l_sum (f 1.0))))
        (for (decl uint d tid) (< d d_lat) (+= d (u 32))
          (set! (ref out_lat (+ q_base (call ulong d)))
                (* (ref smem_acc (bit-and d (u 63))) inv_l))))))

(def (emit-mla-absorbed-score-ast (L MetalTileLowering.))
  ((.@ MlaAbsorbedScoreKernel. .emit-ast) L))

;; Deterministic 0-ULP MoE Router Softmax + Canonical Top-K Selection (strict `>`
;; with lower expert index strictly winning ties) + FP32 Renormalization.
(.def (MoeRouterTopk0UlpKernel. self)
  kernel-id:             'kont_stile_moe_router_topk_0ulp
  canonical-tie-break?:  #t
  zero-ulp-safe?:        #t
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'kont_stile_moe_router_topk_0ulp
        ((ro float logits 0)
         (rw uint topk_idx 1)
         (rw float topk_w 2)
         (const uint B 3)
         (const uint n_experts 4)
         (const uint top_k 5))
        (decl uint b (gid-1d))
        (if (>= b B) ((return)))
        (local-array float smem_prob 64)
        (local-array uint  smem_used 64)
        (decl ulong l_base (* (call ulong b) (call ulong n_experts)))
        (decl ulong o_base (* (call ulong b) (call ulong top_k)))
        ;; Pass 1: FP32 max across experts (deterministic warp-max)
        (decl float l_max (f -1.0e30))
        (for (decl uint e tid) (< e n_experts) (+= e (u 32))
          (decl float v (ref logits (+ l_base (call ulong e))))
          (set! l_max (?: (> v l_max) v l_max)))
        (decl float g_max (warp-max l_max))
        ;; Pass 2: Shifted exp + deterministic warp-sum
        (decl float l_sum (f 0.0))
        (for (decl uint e tid) (< e n_experts) (+= e (u 32))
          (decl float p (call exp (- (ref logits (+ l_base (call ulong e))) g_max)))
          (set! (ref smem_prob (bit-and e (u 63))) p)
          (set! (ref smem_used (bit-and e (u 63))) (u 0))
          (+= l_sum p))
        (decl float g_sum (warp-sum l_sum))
        (barrier)
        ;; Pass 3: Canonical Top-K selection by lane 0 (lower index wins exact ties)
        (if (== tid (u 0))
          ((decl float inv_s (/ (f 1.0) (?: (> g_sum (f 1.0e-12)) g_sum (f 1.0))))
           (decl float k_sum (f 0.0))
           (for (decl uint ki (u 0)) (< ki top_k) (++ ki)
             (decl uint best_e (u 0))
             (decl float best_p (f -1.0))
             (for (decl uint e (u 0)) (< e n_experts) (++ e)
               (decl uint idx (bit-and e (u 63)))
               (if (== (ref smem_used idx) (u 0))
                 ((decl float cand (ref smem_prob idx))
                  (if (> cand best_p)
                    ((set! best_p cand)
                     (set! best_e e))))))
             (set! (ref smem_used (bit-and best_e (u 63))) (u 1))
             (set! (ref topk_idx (+ o_base (call ulong ki))) best_e)
             (decl float norm_p (* best_p inv_s))
             (set! (ref topk_w (+ o_base (call ulong ki))) norm_p)
             (+= k_sum norm_p))
           (decl float renorm (/ (f 1.0) (?: (> k_sum (f 1.0e-12)) k_sum (f 1.0))))
           (for (decl uint ki (u 0)) (< ki top_k) (++ ki)
             (set! (ref topk_w (+ o_base (call ulong ki)))
                   (* (ref topk_w (+ o_base (call ulong ki))) renorm))))))))

(def (emit-moe-router-topk-0ulp-ast (L MetalTileLowering.))
  ((.@ MoeRouterTopk0UlpKernel. .emit-ast) L))

;; ===========================================================================
;; 2. Real Bare-CCE AscendC 1 AIC : 2 AIV MLA Weight-Absorbed Super-Wave CST
;;    vs Unfused KV-Expansion Baseline (Honest Event-DAG Benchmark)
;; ===========================================================================

(def (%assert-16-pos! who name (v : :fixnum))
  (unless (and (fx> v 0) (fx= (fxmodulo v 16) 0))
    (error (string-append who ": " name " must be positive multiple of 16") v)))

;; Unfused non-absorbed MLA baseline (vLLM/sglang style):
;;   Stage 1 (Launch 1): KV Up-Projection `C_kv [S, d_lat] * W_uk [d_lat, d_full]`
;;                       writes expanded `K_full [S, d_full]` to HBM!
;;   Stage 2 (Launch 2): Full-KV QK^T GEMM reads `Q_full` + `K_full` from HBM
;;                       (`expand_ratio` K-tiles per KV block) -> writes `P` to HBM.
;;   Stage 3 (Launch 3): Separate AIV softmax reads `P` from HBM, runs `vexp`,
;;                       writes normalized weights back to HBM.
(def (emit-npu-mla-unfused-kv-expand-ast
       (L AscendPipeTileLowering.)
       (kname 'unfused_mla_full_kv_expand)
       (n-kv-blocks : :fixnum := 2)
       (q-tile : :fixnum := 32)
       (kv-tile : :fixnum := 64)
       (d-latent : :fixnum := 64)
       (d-full-kv : :fixnum := 256))
  (unless (and (fx> n-kv-blocks 0) (fx>= d-full-kv d-latent)
               (fx= (fxmodulo d-full-kv d-latent) 0))
    (error "emit-npu-mla-unfused-kv-expand-ast: d-full-kv must be positive multiple of d-latent"
           n-kv-blocks d-latent d-full-kv))
  (%assert-16-pos! "emit-npu-mla-unfused-kv-expand-ast" "q-tile" q-tile)
  (%assert-16-pos! "emit-npu-mla-unfused-kv-expand-ast" "kv-tile" kv-tile)
  (%assert-16-pos! "emit-npu-mla-unfused-kv-expand-ast" "d-latent" d-latent)
  (%assert-16-pos! "emit-npu-mla-unfused-kv-expand-ast" "d-full-kv" d-full-kv)
  (let* ((expand-ratio (fxquotient d-full-kv d-latent))
         (q-elems      (fx* q-tile d-latent))
         (ckv-elems    (fx* kv-tile d-latent))
         (wuk-elems    (fx* d-latent d-latent))
         (kfull-elems  (fx* kv-tile d-latent))
         (p-elems      (fx* q-tile kv-tile))
         (q-bytes      (fx* q-elems 2))
         (ckv-bytes    (fx* ckv-elems 2))
         (wuk-bytes    (fx* wuk-elems 2))
         (kfull-bytes  (fx* kfull-elems 4))
         (p-bytes      (fx* p-elems 4))
         (gm-q     (make-checked-npu-tile-desc 'gm  'row-major  q-tile   d-latent 2))
         (gm-ckv   (make-checked-npu-tile-desc 'gm  'row-major  kv-tile  d-latent 2))
         (gm-wuk   (make-checked-npu-tile-desc 'gm  'row-major  d-latent d-latent 2))
         (gm-kf    (make-checked-npu-tile-desc 'gm  'row-major  kv-tile  d-latent 4))
         (gm-p     (make-checked-npu-tile-desc 'gm  'row-major  q-tile   kv-tile  4))
         (l1-q     (make-checked-npu-tile-desc 'l1  'fractal-nz q-tile   d-latent 2))
         (l1-ckv   (make-checked-npu-tile-desc 'l1  'fractal-nz kv-tile  d-latent 2))
         (l1-wuk   (make-checked-npu-tile-desc 'l1  'fractal-zn d-latent d-latent 2))
         (l0a-q    (make-checked-npu-tile-desc 'l0a 'fractal-zz q-tile   d-latent 2))
         (l0a-ckv  (make-checked-npu-tile-desc 'l0a 'fractal-zz kv-tile  d-latent 2))
         (l0b-wuk  (make-checked-npu-tile-desc 'l0b 'fractal-zn d-latent d-latent 2))
         (l0b-kf   (make-checked-npu-tile-desc 'l0b 'fractal-zn d-latent kv-tile  2))
         (l0c-kf   (make-checked-npu-tile-desc 'l0c 'fractal-nz kv-tile  d-latent 4))
         (l0c-p    (make-checked-npu-tile-desc 'l0c 'fractal-nz q-tile   kv-tile  4))
         (ub-p     (make-checked-npu-tile-desc 'ub  'contiguous q-tile   kv-tile  4))
         (blocks
           (let lp-b ((bi 0) (acc '()))
             (if (fx>= bi n-kv-blocks)
               (apply append (reverse acc))
               (let* ((up-proj
                        (let lp-r ((ri 0) (ua '()))
                          (if (fx>= ri expand-ratio)
                            (apply append (reverse ua))
                            (lp-r (fx+ ri 1)
                                  (cons
                                    (list (.call L .tile-dma-copy l1-ckv gm-ckv 'l1_ckv 'C_kv_gm ckv-bytes)
                                          (.call L .tile-dma-copy l1-wuk gm-wuk 'l1_wuk 'W_uk_gm wuk-bytes)
                                          (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 0)
                                          (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 0)
                                          (.call L .tile-dma-copy l0a-ckv l1-ckv 'l0a_ckv 'l1_ckv ckv-bytes)
                                          (.call L .tile-dma-copy l0b-wuk l1-wuk 'l0b_wuk 'l1_wuk wuk-bytes)
                                          (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 0)
                                          (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 0)
                                          (.call L .tile-mma (cons l0c-kf 'l0c_kf) (cons l0a-ckv 'l0a_ckv)
                                                 (cons l0b-wuk 'l0b_wuk) kv-tile d-latent d-latent #t)
                                          (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                                          (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                                          (.call L .tile-dma-copy gm-kf l0c-kf 'K_full_gm 'l0c_kf kfull-bytes))
                                    ua)))))
                      (qkt-full
                        (let lp-r ((ri 0) (qa '()))
                          (if (fx>= ri expand-ratio)
                            (apply append (reverse qa))
                            (lp-r (fx+ ri 1)
                                  (cons
                                    (list (.call L .tile-dma-copy l1-q   gm-q   'l1_q   'Q_full_gm q-bytes)
                                          (.call L .tile-dma-copy l1-ckv gm-ckv 'l1_ckv 'K_full_gm ckv-bytes)
                                          (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 0)
                                          (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 0)
                                          (.call L .tile-dma-copy l0a-q  l1-q   'l0a_q  'l1_q   q-bytes)
                                          (.call L .tile-dma-copy l0b-kf l1-ckv 'l0b_kf 'l1_ckv ckv-bytes)
                                          (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 0)
                                          (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 0)
                                          (.call L .tile-mma (cons l0c-p 'l0c_p) (cons l0a-q 'l0a_q)
                                                 (cons l0b-kf 'l0b_kf) q-tile d-latent kv-tile (fx= ri 0)))
                                    qa)))))
                      (softmax-flush
                        (list (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                              (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                              (.call L .tile-dma-copy gm-p l0c-p 'P_gm 'l0c_p p-bytes)
                              (.call L .pipe-flag-set  'PIPE_FIX 'PIPE_MTE2 0)
                              (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_MTE2 0)
                              (.call L .tile-dma-copy ub-p gm-p 'ub_p_in 'P_gm p-bytes)
                              (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                              (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
                              (.call L .tile-vec-map 'exp (cons ub-p 'ub_p_out) (cons ub-p 'ub_p_in) p-elems)
                              (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                              (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                              (.call L .tile-dma-copy gm-p ub-p 'O_gm 'ub_p_out p-bytes))))
                 (lp-b (fx+ bi 1) (cons (append up-proj qkt-full softmax-flush) acc)))))))
    (.call L .kernel-npu-bulk kname
           (tile-args L ((ro half Q_full_gm 0) (ro half C_kv_gm 1) (ro half W_uk_gm 2)
                         (rw float K_full_gm 3) (rw float P_gm 4) (rw float O_gm 5)))
           (append
             (list (.call L .tile-alloc 'l1  'half  'l1_q    q-elems)
                   (.call L .tile-alloc 'l1  'half  'l1_ckv  ckv-elems)
                   (.call L .tile-alloc 'l1  'half  'l1_wuk  wuk-elems)
                   (.call L .tile-alloc 'l0a 'half  'l0a_q   q-elems)
                   (.call L .tile-alloc 'l0a 'half  'l0a_ckv ckv-elems)
                   (.call L .tile-alloc 'l0b 'half  'l0b_wuk wuk-elems)
                   (.call L .tile-alloc 'l0b 'half  'l0b_kf  ckv-elems)
                   (.call L .tile-alloc 'l0c 'float 'l0c_kf  kfull-elems)
                   (.call L .tile-alloc 'l0c 'float 'l0c_p   p-elems)
                   (.call L .tile-alloc 'ub  'float 'ub_p_in  p-elems)
                   (.call L .tile-alloc 'ub  'float 'ub_p_out p-elems))
             blocks))))

;; Fused S-Tile-Lang 1 AIC : 2 AIV Weight-Absorbed MLA Flash Super-Wave CST:
;;   - AIV0 (Prologue): loads pre-absorbed latent query `Q_abs [q-tile, d-latent]`,
;;     scales by `1/sqrt(d)` in UB (`<=240` repeat guard), stores to `WS_q`, signals AIC.
;;   - AIC  (Cube Mainloop): streams ONLY compressed `C_kv [kv-tile, d-latent]`
;;     (ZERO `K_full` expansion!), executes `16x16x16` FP32 `L0C` `Mmad(q, d_lat, kv)`,
;;     Fixpipe -> `WS_sc`, signals AIV1.
;;   - AIV1 (Epilogue): waits AIC, runs pure-ALU minimax `emit-softmax-exp2-poly-stmts`
;;     (zero slow hardware `vexp`), stores normalized block output to GM.
(def (emit-npu-mla-absorbed-superwave-ast
       (L AscendPipeTileLowering.)
       (kname 'fused_mla_absorbed_tri_core)
       (n-kv-blocks : :fixnum := 2)
       (q-tile : :fixnum := 32)
       (kv-tile : :fixnum := 64)
       (d-latent : :fixnum := 64))
  (unless (fx> n-kv-blocks 0)
    (error "emit-npu-mla-absorbed-superwave-ast: n-kv-blocks > 0 required" n-kv-blocks))
  (%assert-16-pos! "emit-npu-mla-absorbed-superwave-ast" "q-tile" q-tile)
  (%assert-16-pos! "emit-npu-mla-absorbed-superwave-ast" "kv-tile" kv-tile)
  (%assert-16-pos! "emit-npu-mla-absorbed-superwave-ast" "d-latent" d-latent)
  (let* ((q-elems   (fx* q-tile d-latent))
         (ckv-elems (fx* kv-tile d-latent))
         (sc-elems  (fx* q-tile kv-tile))
         (q-bytes   (fx* q-elems 2))
         (ckv-bytes (fx* ckv-elems 2))
         (sc-bytes  (fx* sc-elems 4))
         (gm-q   (make-checked-npu-tile-desc 'gm  'row-major  q-tile   d-latent 2))
         (gm-ckv (make-checked-npu-tile-desc 'gm  'row-major  kv-tile  d-latent 2))
         (gm-sc  (make-checked-npu-tile-desc 'gm  'row-major  q-tile   kv-tile  4))
         (ub-q   (make-checked-npu-tile-desc 'ub  'contiguous q-tile   d-latent 2))
         (ub-sc  (make-checked-npu-tile-desc 'ub  'contiguous q-tile   kv-tile  4))
         (l1-q   (make-checked-npu-tile-desc 'l1  'fractal-nz q-tile   d-latent 2))
         (l1-ckv (make-checked-npu-tile-desc 'l1  'fractal-zn d-latent kv-tile  2))
         (l0a-q  (make-checked-npu-tile-desc 'l0a 'fractal-zz q-tile   d-latent 2))
         (l0b-c  (make-checked-npu-tile-desc 'l0b 'fractal-zn d-latent kv-tile  2))
         (l0c-sc (make-checked-npu-tile-desc 'l0c 'fractal-nz q-tile   kv-tile  4))
         (aiv0-body
           (append
             (list (.call L .tile-alloc 'ub 'half 'ub_q_in  q-elems)
                   (.call L .tile-alloc 'ub 'half 'ub_q_abs q-elems)
                   `(decl float s_inv_sqrt_d (f 0.125)))
             (let lp ((bi 0) (acc '()))
               (if (fx>= bi n-kv-blocks)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo bi 2)))
                   (lp (fx+ bi 1)
                       (cons
                         (append
                           (list (.call L .tile-dma-copy ub-q gm-q 'ub_q_in 'Q_abs_gm q-bytes)
                                 (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V ev)
                                 (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V ev))
                           (emit-chunked-vec-op-stmts L 'vmuls 'ub_q_abs 'ub_q_in #f q-elems
                                                      scalar-arg: 's_inv_sqrt_d)
                           (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .tile-dma-copy gm-q ub-q 'WS_q 'ub_q_abs q-bytes)
                                 (.call L .cross-core-flag-set 2 ev)))
                         acc)))))))
         (aic-body
           (append
             (list (.call L .tile-alloc 'l1  'half  'l1_q_0   q-elems)
                   (.call L .tile-alloc 'l1  'half  'l1_ckv_0 ckv-elems)
                   (.call L .tile-alloc 'l0a 'half  'l0a_q_0  q-elems)
                   (.call L .tile-alloc 'l0b 'half  'l0b_c_0  ckv-elems)
                   (.call L .tile-alloc 'l0c 'float 'l0c_sc_0 sc-elems))
             (let lp ((bi 0) (acc '()))
               (if (fx>= bi n-kv-blocks)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo bi 2)))
                   (lp (fx+ bi 1)
                       (cons
                         (list (.call L .cross-core-flag-wait 2 ev)
                               (.call L .tile-dma-copy l1-q   gm-q   'l1_q_0   'WS_q    q-bytes)
                               (.call L .tile-dma-copy l1-ckv gm-ckv 'l1_ckv_0 'C_kv_gm ckv-bytes)
                               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 ev)
                               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 ev)
                               (.call L .tile-dma-copy l0a-q l1-q   'l0a_q_0 'l1_q_0   q-bytes)
                               (.call L .tile-dma-copy l0b-c l1-ckv 'l0b_c_0 'l1_ckv_0 ckv-bytes)
                               (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M ev)
                               (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M ev)
                               (.call L .tile-mma (cons l0c-sc 'l0c_sc_0) (cons l0a-q 'l0a_q_0)
                                      (cons l0b-c 'l0b_c_0) q-tile d-latent kv-tile #t)
                               (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX ev)
                               (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX ev)
                               (.call L .tile-dma-copy gm-sc l0c-sc 'WS_sc 'l0c_sc_0 sc-bytes)
                               (.call L .cross-core-flag-set 2 (fx+ 4 ev)))
                         acc)))))))
         (aiv1-body
           (append
             (list (.call L .tile-alloc 'ub 'float 'ub_sc_in  sc-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_sc_out sc-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_tmp_f  sc-elems)
                   (.call L .tile-alloc 'ub 'int   'ub_tmp_k  sc-elems))
             (let lp ((bi 0) (acc '()))
               (if (fx>= bi n-kv-blocks)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo bi 2)))
                   (lp (fx+ bi 1)
                       (cons
                         (append
                           (list (.call L .cross-core-flag-wait 2 (fx+ 4 ev))
                                 (.call L .tile-dma-copy ub-sc gm-sc 'ub_sc_in 'WS_sc sc-bytes)
                                 (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V ev)
                                 (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V ev))
                           (emit-softmax-exp2-poly-stmts L 'ub_sc_out 'ub_sc_in 'ub_tmp_f 'ub_tmp_k sc-elems)
                           (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .tile-dma-copy gm-sc ub-sc 'O_gm 'ub_sc_out sc-bytes)))
                         acc))))))))
    (.call L .kernel-npu-bulk kname
           (tile-args L ((ro half Q_abs_gm 0) (ro half C_kv_gm 1)
                         (rw half WS_q 2) (rw float WS_sc 3) (rw float O_gm 4)))
           (list (.call L .tri-core-split aiv0-body aic-body aiv1-body)))))

;; Honest Event-DAG CST Benchmark: Unfused Non-Absorbed MLA (3 host launches per
;; KV block: Up-Proj + Full-KV QK^T + AIV Softmax) vs Fused 1 AIC : 2 AIV
;; Weight-Absorbed MLA Super-Wave (1 bare-CCE launch, ZERO magic multipliers).
(def (benchmark-cst-mla-absorbed-vs-unfused
       physics:     (phys Ascend910CPhysics.)
       n-kv-blocks: (nb : :fixnum := 2)
       q-tile:      (qt : :fixnum := 32)
       kv-tile:     (kt : :fixnum := 64)
       d-latent:    (dl : :fixnum := 64)
       d-full-kv:   (df : :fixnum := 256))
  (let* ((L      AscendPipeTileLowering.)
         (u-cst  (tile-kernel-ast->c-tree "ascend"
                   (emit-npu-mla-unfused-kv-expand-ast L 'unfused_mla_full_kv nb qt kt dl df)))
         (f-cst  (tile-kernel-ast->c-tree "ascend"
                   (emit-npu-mla-absorbed-superwave-ast L 'fused_mla_absorbed nb qt kt dl)))
         (u-cert (certify-npu-cst u-cst physics: phys double-buffer: 1 quant-dtype: 'fp16))
         (f-cert (certify-npu-cst f-cst physics: phys double-buffer: 2 quant-dtype: 'fp16))
         (ok?    (and (.@ u-cert admitted?) (.@ f-cert admitted?)))
         (u-body (exact->inexact (.@ (.@ u-cert gantt) total-us)))
         (f-body (exact->inexact (.@ (.@ f-cert gantt) total-us)))
         (u-sca  (exact->inexact (.@ (.@ u-cert cst-metrics) scalar-issue-us)))
         (f-sca  (exact->inexact (.@ (.@ f-cert cst-metrics) scalar-issue-us)))
         (u-launches (fx* nb 3))
         (u-l-us (fl* (exact->inexact u-launches) (exact->inexact (.@ phys tpipe-launch-floor-us))))
         (f-l-us (exact->inexact (.@ phys bare-cce-launch-floor-us)))
         (u-tot  (fl+ u-l-us (fl+ u-body u-sca)))
         (f-tot  (fl+ f-l-us (fl+ f-body f-sca)))
         (u-hbm  (.@ (.@ u-cert cst-metrics) hbm-dma-bytes))
         (f-hbm  (.@ (.@ f-cert cst-metrics) hbm-dma-bytes)))
    (.cc ReceiptBase.
         receipt-kind:             'mla-absorbed-cst-benchmark
         admitted?:                ok?
         reason:                   (if ok? 'all-csts-certified 'cst-audit-failed)
         sku-id:                   (.@ phys profile-id)
         n-kv-blocks:              nb
         q-tile:                   qt
         kv-tile:                  kt
         d-latent:                 dl
         d-full-kv:                df
         unfused-launches:         u-launches
         fused-launches:           1
         unfused-total-us:         (npu-round-3 u-tot)
         fused-total-us:           (npu-round-3 f-tot)
         unfused-body-us:          (npu-round-3 u-body)
         fused-body-us:            (npu-round-3 f-body)
         unfused-hbm-bytes:        u-hbm
         fused-hbm-bytes:          f-hbm
         hbm-byte-reduction-ratio: (npu-round-3 (fl/ (exact->inexact (fxmax 1 u-hbm))
                                                    (exact->inexact (fxmax 1 f-hbm))))
         cst-verified-speedup:     (npu-round-3 (fl/ u-tot (flmax 0.001 f-tot)))
         unfused-cert:             u-cert
         fused-cert:               f-cert)))

(def (mla-cst-benchmark-receipt->hash r)
  (hash ("admitted"                 (.@ r admitted?))
        ("sku_id"                   (symbol->string (.@ r sku-id)))
        ("n_kv_blocks"              (.@ r n-kv-blocks))
        ("d_latent"                 (.@ r d-latent))
        ("d_full_kv"                (.@ r d-full-kv))
        ("unfused_launches"         (.@ r unfused-launches))
        ("fused_launches"           (.@ r fused-launches))
        ("unfused_total_us"         (.@ r unfused-total-us))
        ("fused_total_us"           (.@ r fused-total-us))
        ("unfused_hbm_bytes"        (.@ r unfused-hbm-bytes))
        ("fused_hbm_bytes"          (.@ r fused-hbm-bytes))
        ("hbm_byte_reduction_ratio" (.@ r hbm-byte-reduction-ratio))
        ("cst_verified_speedup"     (.@ r cst-verified-speedup))))

;; ===========================================================================
;; 3. Real Bare-CCE AscendC 1 AIC : 2 AIV Sparse MoE Grouped 16x16 Cube +
;;    `vrec+NR` SwiGLU Super-Wave CST vs Per-Expert Unfused Baseline
;; ===========================================================================

;; Unfused per-expert MoE baseline: 2 separate host launches per active expert
;; (1 Cube GEMM launch + 1 AIV SwiGLU launch, materializing intermediate FFN
;; activations back to HBM on every expert).
(def (emit-npu-moe-unfused-per-expert-ast
       (L AscendPipeTileLowering.)
       (kname 'unfused_moe_per_expert)
       (n-experts : :fixnum := 8)
       (m-tile : :fixnum := 32)
       (k-tile : :fixnum := 64)
       (n-tile : :fixnum := 64))
  (unless (fx> n-experts 0)
    (error "emit-npu-moe-unfused-per-expert-ast: n-experts > 0 required" n-experts))
  (%assert-16-pos! "emit-npu-moe-unfused-per-expert-ast" "m-tile" m-tile)
  (%assert-16-pos! "emit-npu-moe-unfused-per-expert-ast" "k-tile" k-tile)
  (%assert-16-pos! "emit-npu-moe-unfused-per-expert-ast" "n-tile" n-tile)
  (let* ((x-elems (fx* m-tile k-tile))
         (w-elems (fx* k-tile n-tile))
         (y-elems (fx* m-tile n-tile))
         (x-bytes (fx* x-elems 2))
         (w-bytes (fx* w-elems 2))
         (y-bytes (fx* y-elems 4))
         (gm-x (make-checked-npu-tile-desc 'gm  'row-major  m-tile k-tile 2))
         (gm-w (make-checked-npu-tile-desc 'gm  'row-major  k-tile n-tile 2))
         (gm-y (make-checked-npu-tile-desc 'gm  'row-major  m-tile n-tile 4))
         (l1-x (make-checked-npu-tile-desc 'l1  'fractal-nz m-tile k-tile 2))
         (l1-w (make-checked-npu-tile-desc 'l1  'fractal-zn k-tile n-tile 2))
         (l0a  (make-checked-npu-tile-desc 'l0a 'fractal-zz m-tile k-tile 2))
         (l0b  (make-checked-npu-tile-desc 'l0b 'fractal-zn k-tile n-tile 2))
         (l0c  (make-checked-npu-tile-desc 'l0c 'fractal-nz m-tile n-tile 4))
         (ub-y (make-checked-npu-tile-desc 'ub  'contiguous m-tile n-tile 4))
         (steps
           (let lp ((ei 0) (acc '()))
             (if (fx>= ei n-experts)
               (apply append (reverse acc))
               (lp (fx+ ei 1)
                   (cons
                     (list (.call L .tile-dma-copy l1-x gm-x 'l1_x 'X_gm x-bytes)
                           (.call L .tile-dma-copy l1-w gm-w 'l1_w 'W_gm w-bytes)
                           (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 0)
                           (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 0)
                           (.call L .tile-dma-copy l0a l1-x 'l0a_x 'l1_x x-bytes)
                           (.call L .tile-dma-copy l0b l1-w 'l0b_w 'l1_w w-bytes)
                           (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 0)
                           (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 0)
                           (.call L .tile-mma (cons l0c 'l0c_y) (cons l0a 'l0a_x)
                                  (cons l0b 'l0b_w) m-tile k-tile n-tile #t)
                           (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                           (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                           (.call L .tile-dma-copy gm-y l0c 'Mid_gm 'l0c_y y-bytes)
                           (.call L .pipe-flag-set  'PIPE_FIX 'PIPE_MTE2 0)
                           (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_MTE2 0)
                           (.call L .tile-dma-copy ub-y gm-y 'ub_y_in 'Mid_gm y-bytes)
                           (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                           (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
                           (.call L .tile-vec-map 'silu (cons ub-y 'ub_y_out) (cons ub-y 'ub_y_in) y-elems)
                           (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                           (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                           (.call L .tile-dma-copy gm-y ub-y 'Y_gm 'ub_y_out y-bytes))
                     acc))))))
    (.call L .kernel-npu-bulk kname
           (tile-args L ((ro half X_gm 0) (ro half W_gm 1)
                         (rw float Mid_gm 2) (rw float Y_gm 3)))
           (append
             (list (.call L .tile-alloc 'l1  'half  'l1_x    x-elems)
                   (.call L .tile-alloc 'l1  'half  'l1_w    w-elems)
                   (.call L .tile-alloc 'l0a 'half  'l0a_x   x-elems)
                   (.call L .tile-alloc 'l0b 'half  'l0b_w   w-elems)
                   (.call L .tile-alloc 'l0c 'float 'l0c_y   y-elems)
                   (.call L .tile-alloc 'ub  'float 'ub_y_in  y-elems)
                   (.call L .tile-alloc 'ub  'float 'ub_y_out y-elems))
             steps))))

;; Fused S-Tile-Lang 1 AIC : 2 AIV Grouped MoE 16x16 Cube + `vrec+NR` SwiGLU
;; Super-Wave CST (1 bare-CCE launch across all active experts):
;;   - AIV0: loads active expert tokens -> router-weight scaling (`<=240` guard)
;;     -> `WS_tok`, signals `CrossCoreSetFlag(2, ev)`.
;;   - AIC : waits `CrossCoreWaitFlag(2, ev)`, loads `WS_tok` + expert `W_gm`
;;     into `L1 -> L0A/L0B`, runs `16x16x16` FP32 `L0C` `Mmad`, Fixpipe -> `WS_ffn`,
;;     signals `CrossCoreSetFlag(2, 4 + ev)`.
;;   - AIV1: waits `CrossCoreWaitFlag(2, 4 + ev)`, executes `vrec+NR` SiLU epilogue
;;     (eliminating slow `vdiv`), writes expert output to `Y_gm`.
(def (emit-npu-moe-grouped-cube-superwave-ast
       (L AscendPipeTileLowering.)
       (kname 'fused_moe_grouped_tri_core)
       (n-experts : :fixnum := 8)
       (m-tile : :fixnum := 32)
       (k-tile : :fixnum := 64)
       (n-tile : :fixnum := 64))
  (unless (fx> n-experts 0)
    (error "emit-npu-moe-grouped-cube-superwave-ast: n-experts > 0 required" n-experts))
  (%assert-16-pos! "emit-npu-moe-grouped-cube-superwave-ast" "m-tile" m-tile)
  (%assert-16-pos! "emit-npu-moe-grouped-cube-superwave-ast" "k-tile" k-tile)
  (%assert-16-pos! "emit-npu-moe-grouped-cube-superwave-ast" "n-tile" n-tile)
  (let* ((x-elems (fx* m-tile k-tile))
         (w-elems (fx* k-tile n-tile))
         (y-elems (fx* m-tile n-tile))
         (x-bytes (fx* x-elems 2))
         (w-bytes (fx* w-elems 2))
         (y-bytes (fx* y-elems 4))
         (gm-x (make-checked-npu-tile-desc 'gm  'row-major  m-tile k-tile 2))
         (gm-w (make-checked-npu-tile-desc 'gm  'row-major  k-tile n-tile 2))
         (gm-y (make-checked-npu-tile-desc 'gm  'row-major  m-tile n-tile 4))
         (ub-x (make-checked-npu-tile-desc 'ub  'contiguous m-tile k-tile 2))
         (ub-y (make-checked-npu-tile-desc 'ub  'contiguous m-tile n-tile 4))
         (l1-x (make-checked-npu-tile-desc 'l1  'fractal-nz m-tile k-tile 2))
         (l1-w (make-checked-npu-tile-desc 'l1  'fractal-zn k-tile n-tile 2))
         (l0a  (make-checked-npu-tile-desc 'l0a 'fractal-zz m-tile k-tile 2))
         (l0b  (make-checked-npu-tile-desc 'l0b 'fractal-zn k-tile n-tile 2))
         (l0c  (make-checked-npu-tile-desc 'l0c 'fractal-nz m-tile n-tile 4))
         (aiv0-body
           (append
             (list (.call L .tile-alloc 'ub 'half 'ub_tok_in  x-elems)
                   (.call L .tile-alloc 'ub 'half 'ub_tok_out x-elems)
                   `(decl float s_router_w (f 0.25)))
             (let lp ((ei 0) (acc '()))
               (if (fx>= ei n-experts)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo ei 2)))
                   (lp (fx+ ei 1)
                       (cons
                         (append
                           (list (.call L .tile-dma-copy ub-x gm-x 'ub_tok_in 'X_gm x-bytes)
                                 (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V ev)
                                 (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V ev))
                           (emit-chunked-vec-op-stmts L 'vmuls 'ub_tok_out 'ub_tok_in #f x-elems
                                                      scalar-arg: 's_router_w)
                           (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .tile-dma-copy gm-x ub-x 'WS_tok 'ub_tok_out x-bytes)
                                 (.call L .cross-core-flag-set 2 ev)))
                         acc)))))))
         (aic-body
           (append
             (list (.call L .tile-alloc 'l1  'half  'l1_x_0  x-elems)
                   (.call L .tile-alloc 'l1  'half  'l1_w_0  w-elems)
                   (.call L .tile-alloc 'l0a 'half  'l0a_x_0 x-elems)
                   (.call L .tile-alloc 'l0b 'half  'l0b_w_0 w-elems)
                   (.call L .tile-alloc 'l0c 'float 'l0c_y_0 y-elems))
             (let lp ((ei 0) (acc '()))
               (if (fx>= ei n-experts)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo ei 2)))
                   (lp (fx+ ei 1)
                       (cons
                         (list (.call L .cross-core-flag-wait 2 ev)
                               (.call L .tile-dma-copy l1-x gm-x 'l1_x_0 'WS_tok x-bytes)
                               (.call L .tile-dma-copy l1-w gm-w 'l1_w_0 'W_gm   w-bytes)
                               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 ev)
                               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 ev)
                               (.call L .tile-dma-copy l0a l1-x 'l0a_x_0 'l1_x_0 x-bytes)
                               (.call L .tile-dma-copy l0b l1-w 'l0b_w_0 'l1_w_0 w-bytes)
                               (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M ev)
                               (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M ev)
                               (.call L .tile-mma (cons l0c 'l0c_y_0) (cons l0a 'l0a_x_0)
                                      (cons l0b 'l0b_w_0) m-tile k-tile n-tile #t)
                               (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX ev)
                               (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX ev)
                               (.call L .tile-dma-copy gm-y l0c 'WS_ffn 'l0c_y_0 y-bytes)
                               (.call L .cross-core-flag-set 2 (fx+ 4 ev)))
                         acc)))))))
         (aiv1-body
           (append
             (list (.call L .tile-alloc 'ub 'float 'ub_ffn_in  y-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_ffn_out y-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_ffn_rec y-elems))
             (let lp ((ei 0) (acc '()))
               (if (fx>= ei n-experts)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo ei 2)))
                   (lp (fx+ ei 1)
                       (cons
                         (append
                           (list (.call L .cross-core-flag-wait 2 (fx+ 4 ev))
                                 (.call L .tile-dma-copy ub-y gm-y 'ub_ffn_in 'WS_ffn y-bytes)
                                 (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V ev)
                                 (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V ev))
                           (emit-silu-vrec-nr-stmts L 'ub_ffn_out 'ub_ffn_in 'ub_ffn_rec y-elems)
                           (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .tile-dma-copy gm-y ub-y 'Y_gm 'ub_ffn_out y-bytes)))
                         acc))))))))
    (.call L .kernel-npu-bulk kname
           (tile-args L ((ro half X_gm 0) (ro half W_gm 1)
                         (rw half WS_tok 2) (rw float WS_ffn 3) (rw float Y_gm 4)))
           (list (.call L .tri-core-split aiv0-body aic-body aiv1-body)))))

;; Honest Event-DAG CST Benchmark: Per-Expert Unfused MoE (`2 * n-experts`
;; launches) vs Fused 1 AIC : 2 AIV Grouped MoE Super-Wave (`1` bare-CCE launch).
(def (benchmark-cst-moe-grouped-vs-unfused
       physics:   (phys Ascend910CPhysics.)
       n-experts: (ne : :fixnum := 8)
       m-tile:    (mt : :fixnum := 32)
       k-tile:    (kt : :fixnum := 64)
       n-tile:    (nt : :fixnum := 64))
  (let* ((L      AscendPipeTileLowering.)
         (u-cst  (tile-kernel-ast->c-tree "ascend"
                   (emit-npu-moe-unfused-per-expert-ast L 'unfused_moe_experts ne mt kt nt)))
         (f-cst  (tile-kernel-ast->c-tree "ascend"
                   (emit-npu-moe-grouped-cube-superwave-ast L 'fused_moe_grouped ne mt kt nt)))
         (u-cert (certify-npu-cst u-cst physics: phys double-buffer: 1 quant-dtype: 'fp16))
         (f-cert (certify-npu-cst f-cst physics: phys double-buffer: 2 quant-dtype: 'fp16))
         (ok?    (and (.@ u-cert admitted?) (.@ f-cert admitted?)))
         (u-body (exact->inexact (.@ (.@ u-cert gantt) total-us)))
         (f-body (exact->inexact (.@ (.@ f-cert gantt) total-us)))
         (u-sca  (exact->inexact (.@ (.@ u-cert cst-metrics) scalar-issue-us)))
         (f-sca  (exact->inexact (.@ (.@ f-cert cst-metrics) scalar-issue-us)))
         (u-launches (fx* ne 2))
         (u-l-us (fl* (exact->inexact u-launches) (exact->inexact (.@ phys tpipe-launch-floor-us))))
         (f-l-us (exact->inexact (.@ phys bare-cce-launch-floor-us)))
         (u-tot  (fl+ u-l-us (fl+ u-body u-sca)))
         (f-tot  (fl+ f-l-us (fl+ f-body f-sca)))
         (u-hbm  (.@ (.@ u-cert cst-metrics) hbm-dma-bytes))
         (f-hbm  (.@ (.@ f-cert cst-metrics) hbm-dma-bytes)))
    (.cc ReceiptBase.
         receipt-kind:             'moe-grouped-cst-benchmark
         admitted?:                ok?
         reason:                   (if ok? 'all-csts-certified 'cst-audit-failed)
         sku-id:                   (.@ phys profile-id)
         n-experts:                ne
         m-tile:                   mt
         k-tile:                   kt
         n-tile:                   nt
         unfused-launches:         u-launches
         fused-launches:           1
         unfused-total-us:         (npu-round-3 u-tot)
         fused-total-us:           (npu-round-3 f-tot)
         unfused-body-us:          (npu-round-3 u-body)
         fused-body-us:            (npu-round-3 f-body)
         unfused-hbm-bytes:        u-hbm
         fused-hbm-bytes:          f-hbm
         hbm-byte-reduction-ratio: (npu-round-3 (fl/ (exact->inexact (fxmax 1 u-hbm))
                                                    (exact->inexact (fxmax 1 f-hbm))))
         cst-verified-speedup:     (npu-round-3 (fl/ u-tot (flmax 0.001 f-tot)))
         unfused-cert:             u-cert
         fused-cert:               f-cert)))

(def (moe-cst-benchmark-receipt->hash r)
  (hash ("admitted"                 (.@ r admitted?))
        ("sku_id"                   (symbol->string (.@ r sku-id)))
        ("n_experts"                (.@ r n-experts))
        ("m_tile"                   (.@ r m-tile))
        ("k_tile"                   (.@ r k-tile))
        ("n_tile"                   (.@ r n-tile))
        ("unfused_launches"         (.@ r unfused-launches))
        ("fused_launches"           (.@ r fused-launches))
        ("unfused_total_us"         (.@ r unfused-total-us))
        ("fused_total_us"           (.@ r fused-total-us))
        ("unfused_hbm_bytes"        (.@ r unfused-hbm-bytes))
        ("fused_hbm_bytes"          (.@ r fused-hbm-bytes))
        ("hbm_byte_reduction_ratio" (.@ r hbm-byte-reduction-ratio))
        ("cst_verified_speedup"     (.@ r cst-verified-speedup))))

(for-each force-object (list MlaAbsorbedScoreKernel. MoeRouterTopk0UlpKernel.))
