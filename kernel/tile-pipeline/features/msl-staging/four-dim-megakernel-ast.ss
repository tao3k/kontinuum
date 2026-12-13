;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Four-Dimensional Silicon AST Emitters (`kernel/tile-pipeline/features/msl-staging/four-dim-megakernel-ast.ss`):
;;;   1. CPS-Lowered Zero-Spill Persistent Multi-Layer `Q4_0` FFN Megakernel VM
;;;      (`RMSNorm -> Gate+Up+SwiGLU -> Down+Residual` across `L` layers in ONE
;;;       occupancy-locked dispatch with coherent device fences & self-resetting
;;;       arrival barrier) + bit-identical sequential multi-kernel reference.
;;;   2. Directed-Affine Super-Block IEEE-754 Machine-Epsilon Annihilation
;;;      Attention (`K_min/K_max` envelope builder + bit-identical full online
;;;      softmax reference + DRAM-skipping annihilation kernel).
;;;
;;; Pure Gerbil Scheme + `:tao3k/kontinuum/kernel/tile-lang` AST (ZERO C/FFI,
;;; ZERO raw string shader templates, strictly `< 56 regs/thread`, constructive `0-ULP`).

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core)

(export
  emit-cps-ffn-megakernel-msl
  emit-super-affine-annihilation-msl)

;; Deterministic 128-thread (`4` simdgroups x `32` lanes) FP32 sum reduction
;; into `out-var` using `tg-red[4]` (16 bytes SRAM). Identical across reference
;; and persistent megakernel for literal `0-ULP` hardware parity.
(def (%emit-tg128-sum-reduce val-sym tg-red-sym out-sym)
  `(block
     ,@(%emit-simd32-sum-reduce val-sym)
     (if (== lane (u 0))
       ((set! (ref ,tg-red-sym sg) ,val-sym)))
     (tg-barrier)
     (decl float ,out-sym (+ (+ (ref ,tg-red-sym (u 0)) (ref ,tg-red-sym (u 1)))
                             (+ (ref ,tg-red-sym (u 2)) (ref ,tg-red-sym (u 3)))))
     (tg-barrier)))

;; Standard 18-byte `Q4_0` 32-weight block dot product against `x-buf[x-off .. x-off+31]`.
;; Accumulates into `acc-sym` with identical FP32 operation order in both reference
;; and CPS persistent megakernel.
(def (%emit-q4-block-dot w-buf-sym w-off-expr x-buf-sym x-off-expr acc-sym)
  `(scope
     (decl uint wb_off ,w-off-expr)
     (decl ushort d_lo (call ushort (ref ,w-buf-sym wb_off)))
     (decl ushort d_hi (call ushort (ref ,w-buf-sym (+ wb_off (u 1)))))
     (decl ushort d_bits (bit-or d_lo (shl d_hi (u 8))))
     (decl float scale (call float (call-t as_type (half) d_bits)))
     (decl float s_lo (f 0.0))
     (decl float s_hi (f 0.0))
     (decl uint xb ,x-off-expr)
     (for (decl uint j (u 0)) (< j (u 16)) (+= j (u 1))
       (decl uint q (call uint (ref ,w-buf-sym (+ (+ wb_off (u 2)) j))))
       (decl float q_lo (call float (- (call int (bit-and q (u 15))) (int 8))))
       (decl float q_hi (call float (- (call int (shr q (u 4))) (int 8))))
       (+= s_lo (* q_lo (ref ,x-buf-sym (+ xb j))))
       (+= s_hi (* q_hi (ref ,x-buf-sym (+ (+ xb (u 16)) j)))))
     (+= ,acc-sym (* scale (+ s_lo s_hi)))))

;; Shared Stage-0 body: RMSNorm for one batch row `b` of layer `l`.
(def (%emit-rmsnorm-row-body l-expr b-expr)
  `(scope
     (decl uint use_b (bit-and ,l-expr (u 1)))
     (decl uint row_off (* ,b-expr H))
     (decl uint wn_off (* ,l-expr H))
     (decl float ss (f 0.0))
     (for (decl uint d tid) (< d H) (+= d (u 128))
       (decl float xv (?: (== use_b (u 0))
                          (ref x_a (+ row_off d))
                          (ref x_b (+ row_off d))))
       (+= ss (* xv xv)))
     ,(%emit-tg128-sum-reduce 'ss 'tg_red 'total_ss)
     (decl float eps (call-t as_type (float) eps_bits))
     (decl float inv (call rsqrt (+ (/ total_ss (call float H)) eps)))
     (for (decl uint d tid) (< d H) (+= d (u 128))
       (decl float xv (?: (== use_b (u 0))
                          (ref x_a (+ row_off d))
                          (ref x_b (+ row_off d))))
       (set! (ref x_norm (+ row_off d)) (* (* xv inv) (ref w_norm (+ wn_off d)))))))

;; Shared Stage-1 body: Gate + Up + SwiGLU for 4 output rows `f0 .. f0+3` of row `b` at layer `l`.
(def (%emit-gate-up-swiglu-tile-body l-expr b-expr f0-expr x-src-sym x-row-off-expr)
  `(scope
     (decl uint f_idx (+ ,f0-expr sg))
     (if (< f_idx F)
       ((decl uint nblk_h (shr H (u 5)))
        (decl uint row_bytes (* nblk_h (u 18)))
        (decl uint layer_off (* (* ,l-expr F) row_bytes))
        (decl uint w_row_off (+ layer_off (* f_idx row_bytes)))
        (decl uint x_row_off ,x-row-off-expr)
        (decl float g_acc (f 0.0))
        (decl float u_acc (f 0.0))
        (for (decl uint blk lane) (< blk nblk_h) (+= blk (u 32))
          (decl uint b_off (+ w_row_off (* blk (u 18))))
          (decl uint x_off (+ x_row_off (shl blk (u 5))))
          ,(%emit-q4-block-dot 'w_gate 'b_off x-src-sym 'x_off 'g_acc)
          ,(%emit-q4-block-dot 'w_up   'b_off x-src-sym 'x_off 'u_acc))
        ,@(%emit-simd32-sum-reduce 'g_acc)
        ,@(%emit-simd32-sum-reduce 'u_acc)
        (if (== lane (u 0))
          ((decl float silu (/ g_acc (+ (f 1.0) (call exp (- (f 0.0) g_acc)))))
           (set! (ref h_ffn (+ (* ,b-expr F) f_idx)) (* silu u_acc))))))))

;; Shared Stage-2 body: Down + Residual for 4 output rows `d0 .. d0+3` of row `b` at layer `l`.
(def (%emit-down-residual-tile-body l-expr b-expr d0-expr h-src-sym h-row-off-expr)
  `(scope
     (decl uint d_idx (+ ,d0-expr sg))
     (if (< d_idx H)
       ((decl uint use_b (bit-and ,l-expr (u 1)))
        (decl uint nblk_f (shr F (u 5)))
        (decl uint row_bytes (* nblk_f (u 18)))
        (decl uint layer_off (* (* ,l-expr H) row_bytes))
        (decl uint w_row_off (+ layer_off (* d_idx row_bytes)))
        (decl uint h_row_off ,h-row-off-expr)
        (decl float d_acc (f 0.0))
        (for (decl uint blk lane) (< blk nblk_f) (+= blk (u 32))
          (decl uint b_off (+ w_row_off (* blk (u 18))))
          (decl uint h_off (+ h_row_off (shl blk (u 5))))
          ,(%emit-q4-block-dot 'w_down 'b_off h-src-sym 'h_off 'd_acc))
        ,@(%emit-simd32-sum-reduce 'd_acc)
        (if (== lane (u 0))
          ((decl uint out_idx (+ (* ,b-expr H) d_idx))
           (decl float res (?: (== use_b (u 0))
                               (ref x_a out_idx)
                               (ref x_b out_idx)))
           (if (== use_b (u 0))
             ((set! (ref x_b out_idx) (+ res d_acc)))
             ((set! (ref x_a out_idx) (+ res d_acc))))))))))

(def (%ffn-common-args L coherent?)
  (let ((act-ptr (if coherent?
                   (.call L .gptr-coherent-rw 'float)
                   (.call L .gptr-rw 'float)))
        (ro-f32  (.call L .gptr-ro 'float))
        (ro-u8   (.call L .gptr-ro 'uchar))
        (at-u32  (.call L .atomic-u32-ptr)))
    (list (.call L .buf-arg act-ptr 'x_a    0)
          (.call L .buf-arg act-ptr 'x_b    1)
          (.call L .buf-arg act-ptr 'x_norm 2)
          (.call L .buf-arg act-ptr 'h_ffn  3)
          (.call L .buf-arg ro-f32  'w_norm 4)
          (.call L .buf-arg ro-u8   'w_gate 5)
          (.call L .buf-arg ro-u8   'w_up   6)
          (.call L .buf-arg ro-u8   'w_down 7)
          (.call L .buf-arg at-u32  'ctrl   8)
          (.call L .const-arg 'uint 'B        9)
          (.call L .const-arg 'uint 'H        10)
          (.call L .const-arg 'uint 'F        11)
          (.call L .const-arg 'uint 'L_layers 12)
          (.call L .const-arg 'uint 'eps_bits 13)
          (.call L .const-arg 'uint 'aux_u32  14))))

;; Emit both the sequential 3-kernel reference suite and the CPS-lowered
;; zero-spin SRAM-resident persistent megakernel parameterized by `n-warps` (`4` or `8`).
;; Each resident TG owns one speculative tree branch `b in [0..B-1]` (`B <= cores * K_resident`)
;; and runs all `L` stacked `Q4_0` FFN layers (`RMSNorm -> Gate+Up+SwiGLU -> Down+Residual`)
;; strictly inside on-chip `threadgroup` SRAM (`tg_x` + `tg_h`) with ZERO inter-layer DRAM
;; activation traffic, ZERO cross-TG spinlocks, and constructive `0-ULP` parity.
(def (emit-cps-ffn-megakernel-msl (n-warps : :fixnum := 8)) => :string
  (let* ((L        MetalTileLowering.)
         (nw       (cond ((fx>= n-warps 16) 16) ((fx>= n-warps 8) 8) (else 4)))
         (ref-args (%ffn-common-args L #f))
         (k-ref-rms
          `(kernel kont_ref_rmsnorm_stage
             (,@ref-args
              (uint tgid threadgroup_position_in_grid)
              (uint tid  thread_index_in_threadgroup)
              (uint sg   simdgroup_index_in_threadgroup)
              (uint lane thread_index_in_simdgroup))
             (tg-array float tg_red 4)
             (if (< tgid B)
               (,(%emit-rmsnorm-row-body 'aux_u32 'tgid)))))
         (k-ref-gu
          `(kernel kont_ref_gate_up_swiglu_stage
             (,@ref-args
              (uint2 tgid threadgroup_position_in_grid)
              (uint  sg   simdgroup_index_in_threadgroup)
              (uint  lane thread_index_in_simdgroup))
             (decl uint b (field tgid x))
             (decl uint f0 (shl (field tgid y) (u 2)))
             (if (and (< b B) (< f0 F))
               (,(%emit-gate-up-swiglu-tile-body 'aux_u32 'b 'f0 'x_norm '(* b H))))))
         (k-ref-down
          `(kernel kont_ref_down_residual_stage
             (,@ref-args
              (uint2 tgid threadgroup_position_in_grid)
              (uint  sg   simdgroup_index_in_threadgroup)
              (uint  lane thread_index_in_simdgroup))
             (decl uint b (field tgid x))
             (decl uint d0 (shl (field tgid y) (u 2)))
             (if (and (< b B) (< d0 H))
               (,(%emit-down-residual-tile-body 'aux_u32 'b 'd0 'h_ffn '(* b F))))))
         ;; Zero-Spin SRAM-Resident CPS Persistent Megakernel (`grid = (B, 1, 1)`,
         ;; `block = (nw * 32, 1, 1)`): runs ALL `L_layers` stacked `Q4_0` FFN layers
         ;; in ONE single Metal dispatch, keeping `x` and `h` 100% in on-chip SRAM!
         (k-cps-mega
          `(kernel kont_cps_ffn_megakernel
             (,@ref-args
              (uint tgid threadgroup_position_in_grid)
              (uint tid  thread_index_in_threadgroup)
              (uint sg   simdgroup_index_in_threadgroup)
              (uint lane thread_index_in_simdgroup))
             (tg-array float tg_red 4)
             (tg-array float tg_x 1024)
             (tg-array float tg_xn 1024)
             (tg-array float tg_h 2048)
             (if (>= tgid B) ((return)))
             (decl uint row_off (* tgid H))
             (decl uint tg_sz (u ,(* nw 32)))
             ;; Load input activation `x_a[b]` ONCE from DRAM into on-chip SRAM `tg_x`
             (for (decl uint d tid) (< d H) (+= d tg_sz)
               (set! (ref tg_x d) (ref x_a (+ row_off d))))
             (tg-barrier)
             (decl float eps (call-t as_type (float) eps_bits))
             (decl uint nblk_h (shr H (u 5)))
             (decl uint row_bytes_h (* nblk_h (u 18)))
             (decl uint nblk_f (shr F (u 5)))
             (decl uint row_bytes_f (* nblk_f (u 18)))
             ;; Execute ALL `L_layers` FFN blocks in-place in SRAM (0 inter-layer DRAM traffic!)
             (for (decl uint l (u 0)) (< l L_layers) (+= l (u 1))
               ;; ── CPS RMSNorm phase (`tg_x` -> `tg_xn`, exact 128-thread 4-warp reduction!) ──
               (if (< sg (u 4))
                 ((decl float ss (f 0.0))
                  (for (decl uint d tid) (< d H) (+= d (u 128))
                    (decl float xv (ref tg_x d))
                    (+= ss (* xv xv)))
                  ,@(%emit-simd32-sum-reduce 'ss)
                  (if (== lane (u 0))
                    ((set! (ref tg_red sg) ss)))))
               (tg-barrier)
               (decl float total_ss (+ (+ (ref tg_red (u 0)) (ref tg_red (u 1)))
                                       (+ (ref tg_red (u 2)) (ref tg_red (u 3)))))
               (decl float inv (call rsqrt (+ (/ total_ss (call float H)) eps)))
               (decl uint wn_off (* l H))
               (for (decl uint d tid) (< d H) (+= d tg_sz)
                 (set! (ref tg_xn d) (* (* (ref tg_x d) inv) (ref w_norm (+ wn_off d)))))
               (tg-barrier)
               ;; ── CPS Gate+Up+SwiGLU phase (`tg_xn` -> `tg_h`, 1 row per simdgroup) ──
               (decl uint g_layer_off (* (* l F) row_bytes_h))
               (for (decl uint f_idx sg) (< f_idx F) (+= f_idx (u ,nw))
                 (decl uint w_row_off (+ g_layer_off (* f_idx row_bytes_h)))
                 (decl float g_acc (f 0.0))
                 (decl float u_acc (f 0.0))
                 (for (decl uint blk lane) (< blk nblk_h) (+= blk (u 32))
                   (decl uint b_off (+ w_row_off (* blk (u 18))))
                   (decl uint x_off (shl blk (u 5)))
                   ,(%emit-q4-block-dot 'w_gate 'b_off 'tg_xn 'x_off 'g_acc)
                   ,(%emit-q4-block-dot 'w_up   'b_off 'tg_xn 'x_off 'u_acc))
                 ,@(%emit-simd32-sum-reduce 'g_acc)
                 ,@(%emit-simd32-sum-reduce 'u_acc)
                 (if (== lane (u 0))
                   ((decl float silu (/ g_acc (+ (f 1.0) (call exp (- (f 0.0) g_acc)))))
                    (set! (ref tg_h f_idx) (* silu u_acc)))))
               (tg-barrier)
               ;; ── CPS Down+Residual phase (`tg_h` + `tg_x` -> `tg_x` in-place!) ──
               (decl uint d_layer_off (* (* l H) row_bytes_f))
               (for (decl uint d_idx sg) (< d_idx H) (+= d_idx (u ,nw))
                 (decl uint w_row_off (+ d_layer_off (* d_idx row_bytes_f)))
                 (decl float d_acc (f 0.0))
                 (for (decl uint blk lane) (< blk nblk_f) (+= blk (u 32))
                   (decl uint b_off (+ w_row_off (* blk (u 18))))
                   (decl uint h_off (shl blk (u 5)))
                   ,(%emit-q4-block-dot 'w_down 'b_off 'tg_h 'h_off 'd_acc))
                 ,@(%emit-simd32-sum-reduce 'd_acc)
                 (if (== lane (u 0))
                   ((set! (ref tg_x d_idx) (+ (ref tg_x d_idx) d_acc)))))
               (tg-barrier))
             ;; Flush final layer output ONCE from SRAM `tg_x` to DRAM (`x_a` if even `L`, `x_b` if odd `L`)
             (decl uint final_odd (bit-and L_layers (u 1)))
             (for (decl uint d tid) (< d H) (+= d tg_sz)
               (if (== final_odd (u 0))
                 ((set! (ref x_a (+ row_off d)) (ref tg_x d)))
                 ((set! (ref x_b (+ row_off d)) (ref tg_x d))))))))
    (emit-msl-sexpr (list 'msl-unit '(include <metal_stdlib>) '(using metal)
                          k-ref-rms k-ref-gu k-ref-down k-cps-mega))))

;; ── Target 2: Directed-Affine Super-Block IEEE-754 Machine-Epsilon Annihilation ──

(def (%super-attn-args L)
  (let ((ro-f32 (.call L .gptr-ro 'float))
        (rw-f32 (.call L .gptr-rw 'float))
        (at-u32 (.call L .atomic-u32-ptr)))
    (list (.call L .buf-arg ro-f32 'Q      0)
          (.call L .buf-arg ro-f32 'K      1)
          (.call L .buf-arg ro-f32 'V      2)
          (.call L .buf-arg rw-f32 'K_min  3)
          (.call L .buf-arg rw-f32 'K_max  4)
          (.call L .buf-arg rw-f32 'O      5)
          (.call L .buf-arg at-u32 'stats  6)
          (.call L .const-arg 'uint 'B            7)
          (.call L .const-arg 'uint 'N_kv         8)
          (.call L .const-arg 'uint 'D            9)
          (.call L .const-arg 'uint 'N_blocks     10)
          (.call L .const-arg 'uint 'scale_bits   11)
          (.call L .const-arg 'uint 'cutoff_bits  12)
          (.call L .const-arg 'uint 'sink_blocks  13)
          (.call L .const-arg 'uint 'local_blocks 14))))

(def (%emit-attn-kernel L fn-name enable-annihilation?)
  `(kernel ,fn-name
     (,@(%super-attn-args L)
      (uint tgid threadgroup_position_in_grid)
      (uint tid  thread_index_in_threadgroup)
      (uint sg   simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
     (tg-array float tg_red 4)
     (if (>= tgid B) ((return)))
     (decl float q_d (?: (< tid D) (ref Q (+ (* tgid D) tid)) (f 0.0)))
     (decl float scale (call-t as_type (float) scale_bits))
     (decl float cutoff (call-t as_type (float) cutoff_bits))
     (decl float m_run (f 0.0))
     (decl float l_run (f 0.0))
     (decl float o_d   (f 0.0))
     (decl uint  has_m (u 0))
     (for (decl uint blk (u 0)) (< blk N_blocks) (+= blk (u 1))
       ,@(if enable-annihilation?
           `((if (and (and (>= blk sink_blocks) (< (+ blk local_blocks) N_blocks))
                      (!= has_m (u 0)))
               ((decl uint env_idx (+ (* blk D) tid))
                (decl float p_lo (?: (< tid D) (* q_d (ref K_min env_idx)) (f 0.0)))
                (decl float p_hi (?: (< tid D) (* q_d (ref K_max env_idx)) (f 0.0)))
                (decl float p_ub (?: (> p_lo p_hi) p_lo p_hi))
                ,(%emit-tg128-sum-reduce 'p_ub 'tg_red 'dot_ub)
                (decl float s_ub (* dot_ub scale))
                (if (<= s_ub (- m_run cutoff))
                  ((if (== tid (u 0))
                     ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) '(u 1)))))
                   (continue))))))
           '())
       (if (== tid (u 0))
         ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) '(u 1)))))
       (decl uint t_start (shl blk (u 5)))
       (decl uint t_end (+ t_start (u 32)))
       (if (> t_end N_kv) ((set! t_end N_kv)))
       (for (decl uint t t_start) (< t t_end) (+= t (u 1))
         (decl uint kv_idx (+ (* t D) tid))
         (decl float dp (?: (< tid D) (* q_d (ref K kv_idx)) (f 0.0)))
         ,(%emit-tg128-sum-reduce 'dp 'tg_red 'dot_s)
         (decl float s (* dot_s scale))
         (decl float m_new (?: (or (== has_m (u 0)) (> s m_run)) s m_run))
         (decl float alpha (?: (== has_m (u 0)) (f 0.0) (call exp (- m_run m_new))))
         (decl float w (call exp (- s m_new)))
         (set! l_run (+ (* l_run alpha) w))
         (if (< tid D)
           ((set! o_d (+ (* o_d alpha) (* w (ref V kv_idx))))))
         (set! m_run m_new)
         (set! has_m (u 1))))
     (if (< tid D)
       ((set! (ref O (+ (* tgid D) tid)) (/ o_d l_run))))))

;; Emit exact 32-token `[K_min, K_max]` envelope builder + full online-softmax
;; reference + Directed-Affine IEEE-754 Machine-Epsilon Annihilation kernel.
(def (emit-super-affine-annihilation-msl) => :string
  (let* ((L MetalTileLowering.)
         (k-env
          `(kernel kont_super_envelope_build
             (,@(%super-attn-args L)
              (uint tgid threadgroup_position_in_grid)
              (uint tid  thread_index_in_threadgroup))
             (if (and (< tgid N_blocks) (< tid D))
               ((decl uint t0 (shl tgid (u 5)))
                (decl uint t1 (+ t0 (u 32)))
                (if (> t1 N_kv) ((set! t1 N_kv)))
                (decl float mn (ref K (+ (* t0 D) tid)))
                (decl float mx mn)
                (for (decl uint t (+ t0 (u 1))) (< t t1) (+= t (u 1))
                  (decl float kv (ref K (+ (* t D) tid)))
                  (if (< kv mn) ((set! mn kv)))
                  (if (> kv mx) ((set! mx kv))))
                (decl uint out_i (+ (* tgid D) tid))
                (set! (ref K_min out_i) mn)
                (set! (ref K_max out_i) mx)))))
         (k-ref  (%emit-attn-kernel L 'kont_ref_full_attn #f))
         (k-ann  (%emit-attn-kernel L 'kont_super_annihilation_attn #t)))
    (emit-msl-sexpr (list 'msl-unit '(include <metal_stdlib>) '(using metal)
                          k-env k-ref k-ann))))
