;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (gemv-small-and-bucketed) (ZERO raw MSL strings).

(export emit-vpt-gemv-small-and-bucketed-ast)

(def (emit-vpt-gemv-small-and-bucketed-ast)
  '(
    (kernel kont_msl_vpt_gemv_fp16_gu_m4 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device float *) x_in (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_tok (buffer 3))
  ((const device uint *) sorted_bk (buffer 4))
  ((device half *) mid (buffer 5))
  ((constant kont_vpt_moe_params_t &) p (buffer 6))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint g_idx (field tgid y))
      (if (>= g_idx (field p n_groups)) ((return)))
      (decl kont_vpt_group_desc_t gd (ref groups g_idx))
      (decl uint cnt (?: (> (field gd count) (u 4)) (u 4) (field gd count)))
      (decl uint sub (shr lane (u 3)))
      (decl uint sl (bit-and lane (u 7)))
      (decl uint row (+ (+ (* (field tgid x) (u 16)) (* sg_id (u 4))) sub))
      (tg-array uint tok_sh 4)
      (tg-array uint bk_sh 4)
      (if (< tid cnt)
        ((set! (ref tok_sh tid) (ref sorted_tok (+ (field gd offset) tid)))
          (set! (ref bk_sh tid) (ref sorted_bk (+ (field gd offset) tid)))))
      (tg-barrier)
      (if (>= row (field p ffn_dim)) ((return)))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field gd expert_id))))
      (decl
        uint
        dt_g
        (?: (< kVptSpecDtype0 (u 4)) kVptSpecDtype0 (bit-and (field pte dtype_flags) (u 255))))
      (decl
        uint
        dt_u
        (?: (< kVptSpecDtype1 (u 4)) kVptSpecDtype1 (bit-and (shr (field pte dtype_flags) (u 8)) (u 255))))
      (decl uint n_blk (shr (field p hidden_dim) (u 5)))
      (decl
        (const device float *)
        x0
        (+ x_in (* (call ulong (ref tok_sh (int 0))) (call ulong (field p hidden_dim)))))
      (decl
        (const device float *)
        x1
        (?:
          (> cnt (u 1))
          (+ x_in (* (call ulong (ref tok_sh (int 1))) (call ulong (field p hidden_dim))))
          x0))
      (decl
        (const device float *)
        x2
        (?:
          (> cnt (u 2))
          (+ x_in (* (call ulong (ref tok_sh (int 2))) (call ulong (field p hidden_dim))))
          x0))
      (decl
        (const device float *)
        x3
        (?:
          (> cnt (u 3))
          (+ x_in (* (call ulong (ref tok_sh (int 3))) (call ulong (field p hidden_dim))))
          x0))
      (decl float ag0 (f 0.0))
      (decl float ag1 (f 0.0))
      (decl float ag2 (f 0.0))
      (decl float ag3 (f 0.0))
      (decl float au0 (f 0.0))
      (decl float au1 (f 0.0))
      (decl float au2 (f 0.0))
      (decl float au3 (f 0.0))
      (if (== cnt (u 1))
        ((for (decl uint bb (u 0)) (< bb n_blk) (+= bb (u 8))
  (decl uint bk (+ bb sl))
  (if (>= bk n_blk) ((break)))
  (call-stmt
    sw8_blk32_accum_f32x
    (field pte gate_ptr)
    dt_g
    row
    bb
    bk
    n_blk
    sl
    x0
    x0
    x0
    x0
    (u 1)
    ag0
    ag1
    ag2
    ag3)
  (call-stmt
    sw8_blk32_accum_f32x
    (field pte up_ptr)
    dt_u
    row
    bb
    bk
    n_blk
    sl
    x0
    x0
    x0
    x0
    (u 1)
    au0
    au1
    au2
    au3))
          (set! ag0 (call sw8_reduce ag0))
          (set! au0 (call sw8_reduce au0))
          (if (== sl (u 0))
            ((set!
  (ref mid (+ (* (call ulong (ref bk_sh (int 0))) (call ulong (field p ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag0 au0 (field p act_kind))))
              ))
          (return)))
      (for (decl uint bb (u 0)) (< bb n_blk) (+= bb (u 8))
        (decl uint bk (+ bb sl))
        (if (>= bk n_blk) ((break)))
        (call-stmt
          sw8_blk32_accum_f32x
          (field pte gate_ptr)
          dt_g
          row
          bb
          bk
          n_blk
          sl
          x0
          x1
          x2
          x3
          cnt
          ag0
          ag1
          ag2
          ag3)
        (call-stmt
          sw8_blk32_accum_f32x
          (field pte up_ptr)
          dt_u
          row
          bb
          bk
          n_blk
          sl
          x0
          x1
          x2
          x3
          cnt
          au0
          au1
          au2
          au3))
      (set! ag0 (call sw8_reduce ag0))
      (set! au0 (call sw8_reduce au0))
      (set! ag1 (call sw8_reduce ag1))
      (set! au1 (call sw8_reduce au1))
      (if (== sl (u 0))
        ((set!
  (ref mid (+ (* (call ulong (ref bk_sh (int 0))) (call ulong (field p ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag0 au0 (field p act_kind))))
          (set!
            (ref
              mid
              (+ (* (call ulong (ref bk_sh (int 1))) (call ulong (field p ffn_dim))) (call ulong row)))
            (call half (call apply_moe_act ag1 au1 (field p act_kind))))))
      (if (> cnt (u 2))
        ((set! ag2 (call sw8_reduce ag2))
          (set! au2 (call sw8_reduce au2))
          (if (== sl (u 0))
            ((set!
  (ref mid (+ (* (call ulong (ref bk_sh (int 2))) (call ulong (field p ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag2 au2 (field p act_kind))))
              ))))
      (if (> cnt (u 3))
        ((set! ag3 (call sw8_reduce ag3))
          (set! au3 (call sw8_reduce au3))
          (if (== sl (u 0))
            ((set!
  (ref mid (+ (* (call ulong (ref bk_sh (int 3))) (call ulong (field p ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag3 au3 (field p act_kind))))
              )))))
    (kernel kont_msl_vpt_gemv_fp16_dn_m4 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device half *) mid (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_bk (buffer 3))
  ((device half *) out_bk (buffer 4))
  ((constant kont_vpt_moe_params_t &) p (buffer 5))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint g_idx (field tgid y))
      (if (>= g_idx (field p n_groups)) ((return)))
      (decl kont_vpt_group_desc_t gd (ref groups g_idx))
      (decl uint cnt (?: (> (field gd count) (u 4)) (u 4) (field gd count)))
      (decl uint sub (shr lane (u 3)))
      (decl uint sl (bit-and lane (u 7)))
      (decl uint row (+ (+ (* (field tgid x) (u 16)) (* sg_id (u 4))) sub))
      (tg-array uint bk_sh 4)
      (if (< tid cnt) ((set! (ref bk_sh tid) (ref sorted_bk (+ (field gd offset) tid)))))
      (tg-barrier)
      (if (>= row (field p hidden_dim)) ((return)))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field gd expert_id))))
      (decl
        uint
        dt_d
        (?:
          (< kVptSpecDtype0 (u 4))
          kVptSpecDtype0
          (bit-and (shr (field pte dtype_flags) (u 16)) (u 255))))
      (decl uint n_blk (shr (field p ffn_dim) (u 5)))
      (decl
        (const device half *)
        m0
        (+ mid (* (call ulong (ref bk_sh (int 0))) (call ulong (field p ffn_dim)))))
      (decl
        (const device half *)
        m1
        (?: (> cnt (u 1)) (+ mid (* (call ulong (ref bk_sh (int 1))) (call ulong (field p ffn_dim)))) m0))
      (decl
        (const device half *)
        m2
        (?: (> cnt (u 2)) (+ mid (* (call ulong (ref bk_sh (int 2))) (call ulong (field p ffn_dim)))) m0))
      (decl
        (const device half *)
        m3
        (?: (> cnt (u 3)) (+ mid (* (call ulong (ref bk_sh (int 3))) (call ulong (field p ffn_dim)))) m0))
      (decl float ad0 (f 0.0))
      (decl float ad1 (f 0.0))
      (decl float ad2 (f 0.0))
      (decl float ad3 (f 0.0))
      (if (== cnt (u 1))
        ((for (decl uint bb (u 0)) (< bb n_blk) (+= bb (u 8))
  (decl uint bk (+ bb sl))
  (if (>= bk n_blk) ((break)))
  (call-stmt
    sw8_blk32_accum_h4x
    (field pte down_ptr)
    dt_d
    row
    bb
    bk
    n_blk
    sl
    m0
    m0
    m0
    m0
    (u 1)
    ad0
    ad1
    ad2
    ad3))
          (set! ad0 (call sw8_reduce ad0))
          (if (== sl (u 0))
            ((set!
  (ref out_bk (+ (* (call ulong (ref bk_sh (int 0))) (call ulong (field p hidden_dim))) (call ulong row)))
  (call half ad0))
              ))
          (return)))
      (for (decl uint bb (u 0)) (< bb n_blk) (+= bb (u 8))
        (decl uint bk (+ bb sl))
        (if (>= bk n_blk) ((break)))
        (call-stmt
          sw8_blk32_accum_h4x
          (field pte down_ptr)
          dt_d
          row
          bb
          bk
          n_blk
          sl
          m0
          m1
          m2
          m3
          cnt
          ad0
          ad1
          ad2
          ad3))
      (set! ad0 (call sw8_reduce ad0))
      (set! ad1 (call sw8_reduce ad1))
      (if (== sl (u 0))
        ((set!
  (ref out_bk (+ (* (call ulong (ref bk_sh (int 0))) (call ulong (field p hidden_dim))) (call ulong row)))
  (call half ad0))
          (set!
            (ref
              out_bk
              (+ (* (call ulong (ref bk_sh (int 1))) (call ulong (field p hidden_dim))) (call ulong row)))
            (call half ad1))))
      (if (> cnt (u 2))
        ((set! ad2 (call sw8_reduce ad2))
          (if (== sl (u 0))
            ((set!
  (ref out_bk (+ (* (call ulong (ref bk_sh (int 2))) (call ulong (field p hidden_dim))) (call ulong row)))
  (call half ad2))
              ))))
      (if (> cnt (u 3))
        ((set! ad3 (call sw8_reduce ad3))
          (if (== sl (u 0))
            ((set!
  (ref out_bk (+ (* (call ulong (ref bk_sh (int 3))) (call ulong (field p hidden_dim))) (call ulong row)))
  (call half ad3))
              )))))
    (struct kont_vpt_bucket_coalesce_params_t
      (uint layer_start)
      (uint n_experts)
      (uint batch_tokens)
      (uint top_k)
      (uint hidden_dim)
      (uint ffn_dim)
      (uint act_kind)
      (uint group_cap)
      (uint tg_x_gu 5)
      (uint tg_x_dn 5))
    (inline-fn uint kont_msl_bucket_for_count ((uint c))
      (if (<= c (u 4)) ((return (u 0))))
      (if (<= c (u 8)) ((return (u 1))))
      (if (<= c (u 16)) ((return (u 2))))
      (if (<= c (u 32)) ((return (u 3))))
      (return (u 4)))
    (kernel kont_msl_vpt_gpu_coalesce_bucketed (((const device uint *) all_ids (buffer 0))
  ((device kont_vpt_group_desc_t *) all_bgrps (buffer 1))
  ((device uint *) all_stok (buffer 2))
  ((device uint *) all_sbk (buffer 3))
  ((device kont_vpt_indirect_args_t *) out_indirect (buffer 4))
  ((device kont_vpt_moe_params_t *) out_params (buffer 5))
  ((constant kont_vpt_bucket_coalesce_params_t &) cp (buffer 6))
  (uint tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup))
      (decl uint li tgid)
      (decl uint pairs (* (field cp batch_tokens) (field cp top_k)))
      (decl (const device uint *) l_ids (+ all_ids (* (call ulong li) (call ulong pairs))))
      (decl (device uint *) l_stok (+ all_stok (* (call ulong li) (ul 4096))))
      (decl (device uint *) l_sbk (+ all_sbk (* (call ulong li) (ul 4096))))
      (tg-array atomic_uint tg_counts 512)
      (tg-array atomic_uint tg_cur 512)
      (tg-array uint tg_cnt 512)
      (tg-array uint tg_off 512)
      (tg-array atomic_uint b_cnt 5)
      (call-stmt atomic_store_explicit (addr (ref tg_counts tid)) (u 0) memory_order_relaxed)
      (call-stmt atomic_store_explicit (addr (ref tg_counts (+ tid (u 256)))) (u 0) memory_order_relaxed)
      (if (< tid (u 5))
        ((call-stmt atomic_store_explicit (addr (ref b_cnt tid)) (u 0) memory_order_relaxed)))
      (tg-barrier)
      (for (decl uint s tid) (< s pairs) (+= s (u 256))
        (decl uint e (ref l_ids s))
        (if (< e (field cp n_experts))
          ((call-stmt atomic_fetch_add_explicit (addr (ref tg_counts e)) (u 1) memory_order_relaxed))))
      (tg-barrier)
      (set! (ref tg_cnt tid) (call atomic_load_explicit (addr (ref tg_counts tid)) memory_order_relaxed))
      (set!
        (ref tg_cnt (+ tid (u 256)))
        (call atomic_load_explicit (addr (ref tg_counts (+ tid (u 256)))) memory_order_relaxed))
      (tg-barrier)
      (if (== tid (u 0))
        ((decl uint off (u 0))
          (for (decl uint e (u 0)) (< e (field cp n_experts)) (++ e)
            (set! (ref tg_off e) off)
            (+= off (ref tg_cnt e)))))
      (tg-barrier)
      (call-stmt atomic_store_explicit (addr (ref tg_cur tid)) (ref tg_off tid) memory_order_relaxed)
      (call-stmt
        atomic_store_explicit
        (addr (ref tg_cur (+ tid (u 256))))
        (ref tg_off (+ tid (u 256)))
        memory_order_relaxed)
      (tg-barrier)
      (for (decl uint s tid) (< s pairs) (+= s (u 256))
        (decl uint e (ref l_ids s))
        (if (< e (field cp n_experts))
          ((decl uint dst (call atomic_fetch_add_explicit (addr (ref tg_cur e)) (u 1) memory_order_relaxed))
            (set! (ref l_stok dst) (/ s (field cp top_k)))
            (set! (ref l_sbk dst) s))))
      (for (decl uint e tid) (< e (field cp n_experts)) (+= e (u 256))
        (decl uint rem (ref tg_cnt e))
        (decl uint off (ref tg_off e))
        (while (> rem (u 0))
          (decl uint take (?: (> rem (field cp group_cap)) (field cp group_cap) rem))
          (decl uint b (call kont_msl_bucket_for_count take))
          (decl uint g (call atomic_fetch_add_explicit (addr (ref b_cnt b)) (u 1) memory_order_relaxed))
          (if (< g (u 512))
            ((set!
  (ref all_bgrps (+ (* (+ (* (call ulong li) (ul 5)) (call ulong b)) (ul 512)) (call ulong g)))
  (init-list e off take (u 0)))
              ))
          (+= off take)
          (-= rem take)))
      (tg-barrier)
      (if (< tid (u 5))
        ((decl uint cnt (call atomic_load_explicit (addr (ref b_cnt tid)) memory_order_relaxed))
          (if (> cnt (u 512)) ((set! cnt (u 512))))
          (decl uint slot (+ (* li (u 5)) tid))
          (set!
            (ref out_indirect (+ (* slot (u 2)) (u 0)))
            (init-list (ref (field cp tg_x_gu) tid) cnt (u 1)))
          (set!
            (ref out_indirect (+ (* slot (u 2)) (u 1)))
            (init-list (ref (field cp tg_x_dn) tid) cnt (u 1)))
          (set!
            (ref out_params slot)
            (init-list
              (+ (field cp layer_start) li)
              (field cp n_experts)
              (field cp batch_tokens)
              (field cp top_k)
              (field cp hidden_dim)
              (field cp ffn_dim)
              (field cp act_kind)
              cnt)))))
    (struct kont_vpt_router_params_t
      (uint batch_tokens)
      (uint n_experts)
      (uint top_k)
      (uint hidden_dim))
    (kernel kont_msl_vpt_router_topk_softmax (((const device float *) x_in (buffer 0))
  ((const device float *) w_router (buffer 1))
  ((device uint *) out_ids (buffer 2))
  ((device float *) out_wts (buffer 3))
  ((constant kont_vpt_router_params_t &) rp (buffer 4))
  (uint tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint b tgid)
      (if (>= b (field rp batch_tokens)) ((return)))
      (tg-array float tg_logits 512)
      (decl uint h4 (shr (field rp hidden_dim) (u 2)))
      (decl
        (const device float4 *)
        xb
        (cast (const device float4 *) (+ x_in (* (call ulong b) (call ulong (field rp hidden_dim))))))
      (for (decl uint e sg_id) (< e (field rp n_experts)) (+= e (u 8))
        (decl
          (const device float4 *)
          we
          (cast (const device float4 *) (+ w_router (* (call ulong e) (call ulong (field rp hidden_dim))))))
        (decl float acc (f 0.0))
        (for (decl uint j lane) (< j h4) (+= j (u 32))
          (+= acc (call dot (ref xb j) (ref we j))))
        (set! acc (call simd_sum acc))
        (if (== lane (u 0)) ((set! (ref tg_logits e) acc))))
      (tg-barrier)
      (if (== tid (u 0))
        ((array-decl uint top_id 16)
          (array-decl float top_val 16)
          (decl uint K (?: (> (field rp top_k) (u 16)) (u 16) (field rp top_k)))
          (for (decl uint k (u 0)) (< k K) (++ k)
            (set! (ref top_id k) (u 0))
            (set! (ref top_val k) (neg (f 3.4028234e+38))))
          (for (decl uint e (u 0)) (< e (field rp n_experts)) (++ e)
            (decl float v (ref tg_logits e))
            (if (> v (ref top_val (- K (u 1))))
              ((decl uint pos (- K (u 1)))
                (while (and (> pos (u 0)) (> v (ref top_val (- pos (u 1)))))
                  (set! (ref top_val pos) (ref top_val (- pos (u 1))))
                  (set! (ref top_id pos) (ref top_id (- pos (u 1))))
                  (-= pos (u 1)))
                (set! (ref top_val pos) v)
                (set! (ref top_id pos) e))))
          (decl float max_v (ref top_val (int 0)))
          (decl float sum_e (f 0.0))
          (array-decl float exps 16)
          (for (decl uint k (u 0)) (< k K) (++ k)
            (set! (ref exps k) (call exp (- (ref top_val k) max_v)))
            (+= sum_e (ref exps k)))
          (decl float inv_s (?: (> sum_e (f 0.0)) (/ (f 1.0) sum_e) (/ (f 1.0) (call float K))))
          (decl ulong base_out (* (call ulong b) (call ulong K)))
          (for (decl uint k (u 0)) (< k K) (++ k)
            (set! (ref out_ids (+ base_out k)) (ref top_id k))
            (set! (ref out_wts (+ base_out k)) (* (ref exps k) inv_s))))))
    (struct kont_vpt_full_ffn_layer_t
      ((const device float *) norm_w)
      ((const device float *) router_w)
      ((const device float *) sh_gate_inp_w)
      ((const device uchar *) sh_gate_w)
      ((const device uchar *) sh_up_w)
      ((const device uchar *) sh_down_w)
      (uint shared_ffn_dim)
      (uint shared_dtype)
      (float rms_eps)
      (uint flags))
    (struct kont_vpt_full_ffn_params_t
      (uint batch_tokens)
      (uint top_k)
      (uint hidden_dim)
      (uint shared_ffn_dim)
      (uint act_kind)
      (uint shared_dtype)
      (uint layer_idx)
      (uint flags))
    (kernel kont_msl_vpt_rmsnorm_and_shgate_f32 (((const device float *) x_in (buffer 0))
  ((const device kont_vpt_full_ffn_layer_t *) layers (buffer 1))
  ((device float *) x_norm_out (buffer 2))
  ((device float *) sh_gate_s (buffer 3))
  ((constant kont_vpt_full_ffn_params_t &) p (buffer 4))
  (uint tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint b tgid)
      (if (>= b (field p batch_tokens)) ((return)))
      (decl kont_vpt_full_ffn_layer_t ld (ref layers (field p layer_idx)))
      (decl uint h4 (shr (field p hidden_dim) (u 2)))
      (decl
        (const device float4 *)
        xb
        (cast (const device float4 *) (+ x_in (* (call ulong b) (call ulong (field p hidden_dim))))))
      (decl
        (device float4 *)
        xo
        (cast (device float4 *) (+ x_norm_out (* (call ulong b) (call ulong (field p hidden_dim))))))
      (tg-array float tg_red 8)
      (decl float inv_rms (f 1.0))
      (decl bool do_rms (or (!= (field ld norm_w) nullptr) (!= (bit-and (field ld flags) (u 2)) (u 0))))
      (if do_rms
        ((decl float ssq (f 0.0))
          (for (decl uint j tid) (< j h4) (+= j (u 256))
            (decl float4 v (ref xb j))
            (+= ssq (call dot v v)))
          (set! ssq (call simd_sum ssq))
          (if (== lane (u 0)) ((set! (ref tg_red sg_id) ssq)))
          (tg-barrier)
          (if (== tid (u 0))
            ((decl float tot (f 0.0))
              (for (decl uint s (u 0)) (< s (u 8)) (++ s)
                (+= tot (ref tg_red s)))
              (set!
                (ref tg_red (int 0))
                (call rsqrt (+ (/ tot (call float (field p hidden_dim))) (field ld rms_eps))))))
          (tg-barrier)
          (set! inv_rms (ref tg_red (int 0)))))
      (decl float gdot (f 0.0))
      (decl (const device float4 *) nw (cast (const device float4 *) (field ld norm_w)))
      (decl (const device float4 *) gw (cast (const device float4 *) (field ld sh_gate_inp_w)))
      (for (decl uint j tid) (< j h4) (+= j (u 256))
        (decl
          float4
          v
          (?:
            (!= (field ld norm_w) nullptr)
            (* (* (ref xb j) inv_rms) (ref nw j))
            (?: do_rms (* (ref xb j) inv_rms) (ref xb j))))
        (set! (ref xo j) v)
        (if (!= (field ld sh_gate_inp_w) nullptr) ((+= gdot (call dot v (ref gw j))))))
      (if (!= (field ld sh_gate_inp_w) nullptr)
        ((set! gdot (call simd_sum gdot))
          (if (== lane (u 0)) ((set! (ref tg_red sg_id) gdot)))
          (tg-barrier)
          (if (== tid (u 0))
            ((decl float tot (f 0.0))
              (for (decl uint s (u 0)) (< s (u 8)) (++ s)
                (+= tot (ref tg_red s)))
              (set! (ref sh_gate_s b) (/ (f 1.0) (+ (f 1.0) (call exp (neg tot))))))))
        ((if (== tid (u 0)) ((set! (ref sh_gate_s b) (f 1.0)))))))
    (inline-fn void decode_sh_k64_pair_to_half_tg (((const device uchar *) mat_base)
  (uint dt)
  (uint row)
  (uint max_rows)
  (uint kp)
  (uint n_k64)
  (uint lrow)
  (uint quarter)
  ((threadgroup half *) dst))
      (decl uint n_blk (shl n_k64 (u 1)))
      (decl uint base (* lrow (u 72)))
      (if (>= row max_rows)
        ((decl uint o0 (+ base (* quarter (u 4))))
          (set! (deref-cast (threadgroup half4 *) (+ dst o0)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst o0) (u 16))) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst o0) (u 32))) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst o0) (u 48))) (call half4 (half 0.0)))
          (return)))
      (if (== dt (u 4))
        ((pragma-unroll)
          (for (decl uint h (u 0)) (< h (u 2)) (++ h)
            (decl
              (const device uchar *)
              blk
              (+
                mat_base
                (* (+ (* (call ulong row) (call ulong n_blk)) (call ulong (+ (shl kp (u 1)) h))) (ul 34))))
            (decl half d (deref-cast (const device half *) blk))
            (decl
              (const device char *)
              qlo
              (cast (const device char *) (+ (+ blk (u 2)) (* quarter (u 4)))))
            (decl
              (const device char *)
              qhi
              (cast (const device char *) (+ (+ blk (u 18)) (* quarter (u 4)))))
            (decl uint o (+ (+ base (* h (u 32))) (* quarter (u 4))))
            (set!
              (deref-cast (threadgroup half4 *) (+ dst o))
              (*
                (call
                  half4
                  (call half (ref qlo (int 0)))
                  (call half (ref qlo (int 1)))
                  (call half (ref qlo (int 2)))
                  (call half (ref qlo (int 3))))
                d))
            (set!
              (deref-cast (threadgroup half4 *) (+ (+ dst o) (u 16)))
              (*
                (call
                  half4
                  (call half (ref qhi (int 0)))
                  (call half (ref qhi (int 1)))
                  (call half (ref qhi (int 2)))
                  (call half (ref qhi (int 3))))
                d))))
        ((call-stmt decode_k64_pair_to_half_tg mat_base dt row max_rows kp n_k64 lrow quarter dst))))))
