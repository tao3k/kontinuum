;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Batched Multi-Token (`B ∈ [2..16]`) Single-CB Sparse Top-M / Zero-Overhead
;;; Exact `0-ULP` FP16 GQA Attention Metal 3 AST Emitters
;;; (`kernel/tile-pipeline/features/msl-staging/super-block-topm-batch-ast.ss`).
;;;
;;; Grounded in:
;;;   - Lean 4: `ResidencySlimmingAndBatchedTopMSafety.lean`
;;;     (Theorems 4–5, `[RED-NEG 128..129]`):
;;;       * Disjoint historical/tail split: selected historical blocks strictly
;;;         satisfy `blk < hist_blocks = pos0 >> 5` (100% causally visible &
;;;         strictly `< tail_start = hist_blocks << 5 <= pos0`), while `[tail_start
;;;         .. t_lim(b))` is ALWAYS attended unconditionally with exact linear or
;;;         `is_tree == 1` `ancestor_mask` causal filtering.
;;;       * Per-row `kept_blks` slot injectivity: `(b * n_kv + hkv) * kept_stride`.
;;;       * Zero-overhead direct exact `0-ULP` fallback when `kept_cnt == 0` or
;;;         `is_tree == 2` (`cb_mode`).
;;;
;;; Strictly pure Gerbil Scheme + `:tao3k/kontinuum/kernel/tile-lang` AST:
;;; ZERO C/FFI, ZERO raw string shader templates, ZERO CPU K/V readbacks.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/tile-lang/objects)

(export emit-gqa-super-topm-plan-struct
        emit-gqa-super-topm-batch-f16-kernels)

(def (%idx-list n)
  (let lp ((i 0) (acc '()))
    (if (>= i n) (reverse acc) (lp (+ i 1) (cons i acc)))))

(def (%sym prefix idx)
  (string->symbol (string-append prefix (number->string idx))))

;; Exact POD mirror of `MgEmmuKvPlan` (`batch-embed-attn.ss:401-413`) so batched
;; Top-M kernels read the active `plan-buf` (`is_tree`, `n_nodes`, `ancestor_mask`,
;; `depth`, `spine_pos0`, `reserved`) directly with zero extra host copies.
(def (emit-gqa-super-topm-plan-struct)
  '(struct MgTopmPlan
     (ulong ancestor_mask 64)
     (uint depth 64)
     (uint acc_nodes 64)
     (uint is_tree)
     (uint n_acc)
     (uint spine_pos0)
     (uint n_nodes)
     (ulong causal_expert_mask 8)
     (uint causal_mask_active)
     (uint expert_budget)
     (uint kv_compress_mode)
     (uint reserved)))

(def (%emit-f16-topm-batch-vec-kernel L name n-f4)
  (let* ((D     (* n-f4 128))
         (cs    (%idx-list n-f4))
         (q-sym (lambda (c) (%sym "q" c)))
         (a-sym (lambda (c) (%sym "a" c)))
         (v-sym (lambda (c) (%sym "v" c)))
         (ro-f32 (.call L .gptr-ro 'float))
         (rw-f32 (.call L .gptr-rw 'float))
         (ro-f16 (.call L .gptr-ro 'half))
         (ro-u32 (.call L .gptr-ro 'uint))
         (at-u32 (.call L .atomic-u32-ptr))
         (dot-expr
           (let lp ((xs cs))
             (let ((term `(call dot ,(q-sym (car xs))
                                (call float4 (ref kp (+ (u ,(* (car xs) 32)) lane))))))
               (if (null? (cdr xs)) term `(+ ,term ,(lp (cdr xs)))))))
         (step-stmts
           `((decl (device const half4 *) kp (cast (device const half4 *) (+ kv_k base)))
             (decl float dot_v ,dot-expr)
             (decl float score (* (call simd_sum dot_v) scale))
             (decl (device const half4 *) vp (cast (device const half4 *) (+ kv_v base)))
             ,@(map (lambda (c)
                      `(decl float4 ,(v-sym c) (call float4 (ref vp (+ (u ,(* c 32)) lane)))))
                    cs)
             (if (> score m_sg)
               ((decl float alpha (call exp (- m_sg score)))
                (decl float4 a4 (call float4 alpha))
                ,@(map (lambda (c) `(set! ,(a-sym c) (fma ,(a-sym c) a4 ,(v-sym c)))) cs)
                (set! l_sg (fma l_sg alpha (f 1.0)))
                (set! m_sg score))
               ((decl float beta (call exp (- score m_sg)))
                (decl float4 b4 (call float4 beta))
                ,@(map (lambda (c) `(set! ,(a-sym c) (fma ,(v-sym c) b4 ,(a-sym c)))) cs)
                (+= l_sg beta)))))
         (merge-chunks
           (apply append
             (map (lambda (c)
                    `((set! (ref sh_o (+ (* sg (u 32)) lane)) ,(a-sym c))
                      (tg-barrier)
                      (if (== sg (u 0))
                        ((decl float4 v
                           (* (+ (+ (+ (* w0 (ref sh_o (+ (u 0) lane)))
                                       (* w1 (ref sh_o (+ (u 32) lane))))
                                    (+ (* w2 (ref sh_o (+ (u 64) lane)))
                                       (* w3 (ref sh_o (+ (u 96) lane)))))
                                 (+ (+ (* w4 (ref sh_o (+ (u 128) lane)))
                                       (* w5 (ref sh_o (+ (u 160) lane))))
                                    (+ (* w6 (ref sh_o (+ (u 192) lane)))
                                       (* w7 (ref sh_o (+ (u 224) lane))))))
                              inv_l))
                         (if (!= gated_q (u 0))
                           ((decl float4 gv (ref gh4 (+ (u ,(* c 32)) lane)))
                            (set! v (call float4
                                      (* (field v x) (call s32_f16_sig (field gv x)))
                                      (* (field v y) (call s32_f16_sig (field gv y)))
                                      (* (field v z) (call s32_f16_sig (field gv z)))
                                      (* (field v w) (call s32_f16_sig (field gv w)))))))
                         (set! (ref oh4 (+ (u ,(* c 32)) lane)) v)))
                      ,@(if (< (+ c 1) n-f4) '((tg-barrier)) '())))
                  cs))))
    `(kernel ,name
       (,(.call L .buf-arg ro-f32 'Q         0)
        ,(.call L .buf-arg ro-f16 'kv_k      1)
        ,(.call L .buf-arg ro-f16 'kv_v      2)
        ,(.call L .buf-arg rw-f32 'out       3)
        ((device const MgTopmPlan *) tm      (buffer 4))
        ,(.call L .buf-arg at-u32 'stats     6)
        ,(.call L .const-arg 'uint4 'p0      7)
        ,(.call L .const-arg 'uint4 'p1      8)
        ,(.call L .const-arg 'uint2 'p2      9)
        ,(.call L .buf-arg ro-u32 'kept_blks 10)
        ,(.call L .buf-arg ro-u32 'wave_ctrl 11)
        (uint2 tgid2 threadgroup_position_in_grid)
        (uint  sg    simdgroup_index_in_threadgroup)
        (uint  lane  thread_index_in_simdgroup))
       (decl uint n_q         (field p0 x))
       (decl uint n_kv        (field p0 y))
       (decl uint B           (field p0 z))
       (decl uint kept_stride (field p0 w))
       (decl uint gated_q     (field p1 z))
       (decl uint kv_cap      (field p1 w))
       (decl float scale      (call-t as_type (float) (field p2 x)))
       (decl uint hq (field tgid2 x))
       (decl uint b  (field tgid2 y))
       (if (or (>= hq n_q) (>= b B)) ((return)))
       (decl uint hkv (/ hq (/ n_q n_kv)))
       (decl uint q_mult (?: (!= gated_q (u 0)) (u 2) (u 1)))
       (decl ulong q_stride (* (* (call ulong q_mult) (call ulong n_q)) (ul ,D)))
       (decl (device const float *) qh
         (+ (+ Q (* (call ulong b) q_stride)) (* (* (call ulong q_mult) (call ulong hq)) (ul ,D))))
       (decl (device const float *) gh (?: (!= gated_q (u 0)) (+ qh (u ,D)) qh))
       (decl (device const float4 *) qh4 (cast (device const float4 *) qh))
       (decl (device const float4 *) gh4 (cast (device const float4 *) gh))
       ,@(map (lambda (c) `(decl float4 ,(q-sym c) (ref qh4 (+ (u ,(* c 32)) lane)))) cs)
       ,@(map (lambda (c) `(decl float4 ,(a-sym c) (call float4 (f 0.0)))) cs)
       (decl ulong kv_stride (* (call ulong n_kv) (ul ,D)))
       (decl ulong h_off     (* (call ulong hkv) (ul ,D)))
       (decl float m_sg (neg (f 1e+30)))
       (decl float l_sg (f 0.0))
       (tg-array float  sh_m 8)
       (tg-array float  sh_l 8)
       (tg-array float4 sh_o 256)
       (decl uint is_tree     (ptr-field tm is_tree))
       (decl uint pos0        (ref wave_ctrl (u 4)))
       (decl uint hist_blocks (ref wave_ctrl (u 5)))
       (decl uint tail_start  (shl hist_blocks (u 5)))
       (decl bool cb_mode     (== is_tree (u 2)))
       (decl uint cb_p        (ptr-field tm spine_pos0))
       (decl uint cb_s        (ptr-field tm reserved))
       (decl uint cb_d        (ref (ptr-field tm depth) b))
       (decl uint t_lim
         (?: cb_mode
             (+ (+ cb_p cb_d) (u 1))
             (?: (== is_tree (u 1)) (+ pos0 (ptr-field tm n_nodes)) (+ (+ pos0 b) (u 1)))))
       (decl ulong bmask (?: (== is_tree (u 1)) (ref (ptr-field tm ancestor_mask) b) (ul 0)))
       (decl uint kb_base  (* (+ (* b n_kv) hkv) kept_stride))
       (decl uint kept_cnt (?: (and (not cb_mode) (> kept_stride (u 1))) (ref kept_blks kb_base) (u 0)))
       (if (and (not cb_mode) (and (> kept_cnt (u 0)) (<= kept_cnt hist_blocks)))
         ;; FAST SPARSE TOP-M HISTORICAL BLOCKS + UNCONDITIONAL EXACT CAUSAL TAIL (`Thm 4`)!
         ((if (and (== sg (u 0)) (== lane (u 0)))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) '(- hist_blocks kept_cnt)))
             (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) '(+ kept_cnt (u 1))))))
          (for (decl uint m (u 0)) (< m kept_cnt) (+= m (u 1))
            (decl uint blk (ref kept_blks (+ kb_base (+ (u 1) m))))
            (if (< blk hist_blocks)
              ((decl uint t0 (shl blk (u 5)))
               (decl uint t1 (+ t0 (u 32)))
               (for (decl uint t (+ t0 sg)) (< t t1) (+= t (u 8))
                 (decl uint slot (?: (> kv_cap (u 0)) (% t kv_cap) t))
                 (decl ulong base (+ (* (call ulong slot) kv_stride) h_off))
                 ,@step-stmts))))
          ;; Exact causal tail `[tail_start .. t_lim)` (strictly disjoint from `[0 .. tail_start)`)!
          (for (decl uint t (+ tail_start sg)) (< t t_lim) (+= t (u 8))
            (if (and (== is_tree (u 1)) (>= t pos0))
              ((decl uint j (- t pos0))
               (if (== (bit-and (shr bmask j) (ul 1)) (ul 0)) ((continue)))))
            (decl uint slot (?: (> kv_cap (u 0)) (% t kv_cap) t))
            (decl ulong base (+ (* (call ulong slot) kv_stride) h_off))
            ,@step-stmts))
         ;; ZERO-OVERHEAD DIRECT EXACT `0-ULP` FALLBACK (`Thm 5`, linear / tree / cb_mode)!
         ((if (and (== sg (u 0)) (== lane (u 0)))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) '(+ hist_blocks (u 1))))))
          (for (decl uint t sg) (< t t_lim) (+= t (u 8))
            (if (and (== is_tree (u 1)) (>= t pos0))
              ((decl uint j (- t pos0))
               (if (== (bit-and (shr bmask j) (ul 1)) (ul 0)) ((continue)))))
            (decl uint phys_t (?: (and cb_mode (>= t cb_p)) (+ (+ cb_p (* b cb_s)) (- t cb_p)) t))
            (decl uint slot (?: (> kv_cap (u 0)) (% phys_t kv_cap) phys_t))
            (decl ulong base (+ (* (call ulong slot) kv_stride) h_off))
            ,@step-stmts)))
       (if (== lane (u 0)) ((set! (ref sh_m sg) m_sg) (set! (ref sh_l sg) l_sg)))
       (tg-barrier)
       (decl float m03 (call max (call max (ref sh_m (int 0)) (ref sh_m (int 1)))
                                 (call max (ref sh_m (int 2)) (ref sh_m (int 3)))))
       (decl float m47 (call max (call max (ref sh_m (int 4)) (ref sh_m (int 5)))
                                 (call max (ref sh_m (int 6)) (ref sh_m (int 7)))))
       (decl float m_tot (call max m03 m47))
       (decl float w0 (?: (> (ref sh_l (int 0)) (f 0.0)) (call exp (- (ref sh_m (int 0)) m_tot)) (f 0.0)))
       (decl float w1 (?: (> (ref sh_l (int 1)) (f 0.0)) (call exp (- (ref sh_m (int 1)) m_tot)) (f 0.0)))
       (decl float w2 (?: (> (ref sh_l (int 2)) (f 0.0)) (call exp (- (ref sh_m (int 2)) m_tot)) (f 0.0)))
       (decl float w3 (?: (> (ref sh_l (int 3)) (f 0.0)) (call exp (- (ref sh_m (int 3)) m_tot)) (f 0.0)))
       (decl float w4 (?: (> (ref sh_l (int 4)) (f 0.0)) (call exp (- (ref sh_m (int 4)) m_tot)) (f 0.0)))
       (decl float w5 (?: (> (ref sh_l (int 5)) (f 0.0)) (call exp (- (ref sh_m (int 5)) m_tot)) (f 0.0)))
       (decl float w6 (?: (> (ref sh_l (int 6)) (f 0.0)) (call exp (- (ref sh_m (int 6)) m_tot)) (f 0.0)))
       (decl float w7 (?: (> (ref sh_l (int 7)) (f 0.0)) (call exp (- (ref sh_m (int 7)) m_tot)) (f 0.0)))
       (decl float inv_l
         (/ (f 1.0)
            (call max
              (+ (+ (+ (* w0 (ref sh_l (int 0))) (* w1 (ref sh_l (int 1))))
                    (+ (* w2 (ref sh_l (int 2))) (* w3 (ref sh_l (int 3)))))
                 (+ (+ (* w4 (ref sh_l (int 4))) (* w5 (ref sh_l (int 5))))
                    (+ (* w6 (ref sh_l (int 6))) (* w7 (ref sh_l (int 7))))))
              (f 1e-30))))
       (decl (device float4 *) oh4
         (cast (device float4 *) (+ out (* (+ (* (call ulong b) (call ulong n_q)) (call ulong hq)) (ul ,D)))))
       ,@merge-chunks)))

(def (emit-gqa-super-topm-batch-f16-kernels (L MetalTileLowering.)) => :list
  (list (%emit-f16-topm-batch-vec-kernel L 'kont_gqa_super_f16_topm_batch_d128 1)
        (%emit-f16-topm-batch-vec-kernel L 'kont_gqa_super_f16_topm_batch_d256 2)
        (%emit-f16-topm-batch-vec-kernel L 'kont_gqa_super_f16_topm_batch_d512 4)))
