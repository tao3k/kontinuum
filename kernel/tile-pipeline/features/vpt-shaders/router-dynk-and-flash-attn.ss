;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (router-dynk-and-flash-attn) (ZERO raw MSL strings).

(export emit-vpt-router-dynk-and-flash-attn-ast)

(def (emit-vpt-router-dynk-and-flash-attn-ast)
  '(
    (kernel kont_msl_vpt_router_topk_dynk_logits (((const device float *) logits (buffer 0))
  ((device uint *) out_ids (buffer 1))
  ((device float *) out_wts (buffer 2))
  ((constant kont_vpt_dynk_params_t &) dp (buffer 3))
  (uint tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup))
      (decl uint b tgid)
      (if (or (>= b (field dp batch_tokens)) (!= tid (u 0))) ((return)))
      (decl (const device float *) lb (+ logits (* (call ulong b) (call ulong (field dp n_experts)))))
      (array-decl uint top_id 16)
      (array-decl float top_val 16)
      (decl uint K (?: (> (field dp top_k) (u 16)) (u 16) (field dp top_k)))
      (for (decl uint k (u 0)) (< k K) (++ k)
        (set! (ref top_id k) (u 0))
        (set! (ref top_val k) (neg (f 3.4028234e+38))))
      (for (decl uint e (u 0)) (< e (field dp n_experts)) (++ e)
        (decl float v (ref lb e))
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
      (array-decl float probs 16)
      (for (decl uint k (u 0)) (< k K) (++ k)
        (set! (ref probs k) (call exp (- (ref top_val k) max_v)))
        (+= sum_e (ref probs k)))
      (decl float inv_s (?: (> sum_e (f 0.0)) (/ (f 1.0) sum_e) (/ (f 1.0) (call float K))))
      (for (decl uint k (u 0)) (< k K) (++ k)
        (*= (ref probs k) inv_s))
      (decl uint keff K)
      (decl float retained (f 1.0))
      (if (and (< (field dp thresh_bps) (u 10000)) (< (field dp k_min) K))
        ((decl float thresh (* (call float (field dp thresh_bps)) (f 0.0001)))
          (decl float cum (f 0.0))
          (for (decl uint k (u 0)) (< k K) (++ k)
            (+= cum (ref probs k))
            (if (and (>= (+ k (u 1)) (field dp k_min)) (>= cum thresh))
              ((set! keff (+ k (u 1))) (set! retained cum) (break))))))
      (decl float inv_ret (?: (> retained (f 0.0)) (/ (f 1.0) retained) (f 1.0)))
      (decl ulong base_out (* (call ulong b) (call ulong K)))
      (for (decl uint k (u 0)) (< k K) (++ k)
        (if (< k keff)
          ((set! (ref out_ids (+ base_out k)) (ref top_id k))
            (set! (ref out_wts (+ base_out k)) (* (ref probs k) inv_ret)))
          ((set! (ref out_ids (+ base_out k)) (u 4294967295)) (set! (ref out_wts (+ base_out k)) (f 0.0))))))
    (struct kont_gpu_super32_meta_t
      (uint domain_id)
      (uint seq_ver)
      (uint valid_len)
      (uint flags))
    (struct kont_gpu_super32_attn_params_t
      (uint batch_tokens)
      (uint n_q_heads)
      (uint n_kv_heads)
      (uint n_blocks)
      (uint head_dim)
      (uint wave_domain)
      (uint sink_blocks)
      (uint local_blocks)
      (float attn_scale)
      (float score_threshold)
      (uint causal_base_pos)
      (uint flags))
    (kernel kont_msl_vpt_super32_flash_attn_f32 (((const device float *) Q_in (buffer 0))
  ((const device half *) K_min (buffer 1))
  ((const device half *) K_max (buffer 2))
  ((const device kont_gpu_super32_meta_t *) meta (buffer 3))
  ((const device half *) K_cache (buffer 4))
  ((const device half *) V_cache (buffer 5))
  ((device float *) O_out (buffer 6))
  ((constant kont_gpu_super32_attn_params_t &) p (buffer 7))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint tok (field tgid x))
      (decl uint qh (field tgid y))
      (if (or (>= tok (field p batch_tokens)) (>= qh (field p n_q_heads))) ((return)))
      (decl uint gqa (/ (field p n_q_heads) (field p n_kv_heads)))
      (decl uint kvh (/ qh gqa))
      (decl uint d_per_lane (shr (field p head_dim) (u 5)))
      (decl
        ulong
        q_base
        (*
          (+ (* (call ulong tok) (call ulong (field p n_q_heads))) (call ulong qh))
          (call ulong (field p head_dim))))
      (array-decl float q_reg 8)
      (for (decl uint r (u 0)) (< r d_per_lane) (++ r)
        (decl uint d (+ (* lane d_per_lane) r))
        (set! (ref q_reg r) (* (ref Q_in (+ q_base d)) (field p attn_scale))))
      (decl bool is_causal (!= (bit-and (field p flags) (u 1)) (u 0)))
      (decl bool rel_margin (!= (bit-and (field p flags) (u 2)) (u 0)))
      (decl bool add_res (!= (bit-and (field p flags) (u 4)) (u 0)))
      (decl
        uint
        max_tok
        (?: is_causal (+ (field p causal_base_pos) tok) (- (* (field p n_blocks) (u 32)) (u 1))))
      (decl
        uint
        active_blocks
        (?: is_causal (call min (field p n_blocks) (+ (shr max_tok (u 5)) (u 1))) (field p n_blocks)))
      (tg-array ushort adm_blks 2048)
      (tg-array float ub_vals 2048)
      (decl (threadgroup atomic_uint) n_adm_atom)
      (tg-array float sg_max_ub 4)
      (if (== tid (u 0)) ((call-stmt atomic_store_explicit (addr n_adm_atom) (u 0) memory_order_relaxed)))
      (if (< tid (u 4)) ((set! (ref sg_max_ub tid) (neg (f 3.4028234e+38)))))
      (tg-barrier)
      (decl ulong kv_blk_stride (* (call ulong (field p n_blocks)) (call ulong (field p head_dim))))
      (decl ulong kv_head_off (* (call ulong kvh) kv_blk_stride))
      (decl float local_max_ub (neg (f 3.4028234e+38)))
      (for (decl uint blk sg) (< blk active_blocks) (+= blk (u 4))
        (decl kont_gpu_super32_meta_t m (ref meta blk))
        (decl
          bool
          elig
          (and
            (and
              (and (> (field p wave_domain) (u 0)) (== (field m domain_id) (field p wave_domain)))
              (== (bit-and (field m seq_ver) (u 3)) (u 0)))
            (> (field m valid_len) (u 0))))
        (if (not elig)
          ((if (and rel_margin (== lane (u 0))) ((set! (ref ub_vals blk) (neg (f 3.4028234e+38)))))
            (continue)))
        (decl
          bool
          pinned
          (or (< blk (field p sink_blocks)) (>= (+ blk (field p local_blocks)) active_blocks)))
        (decl float ub (f 0.0))
        (if (or (not pinned) rel_margin)
          ((decl ulong boff (+ kv_head_off (* (call ulong blk) (call ulong (field p head_dim)))))
            (if (== d_per_lane (u 4))
              ((decl uint d0 (* lane (u 4)))
                (decl
                  float4
                  qv
                  (call
                    float4
                    (ref q_reg (int 0))
                    (ref q_reg (int 1))
                    (ref q_reg (int 2))
                    (ref q_reg (int 3))))
                (decl float4 mn (call float4 (deref-cast (const device half4 *) (+ (+ K_min boff) d0))))
                (decl float4 mx (call float4 (deref-cast (const device half4 *) (+ (+ K_max boff) d0))))
                (decl float4 hi (call max (* qv mn) (* qv mx)))
                (set! ub (+ (+ (+ (field hi x) (field hi y)) (field hi z)) (field hi w))))
              ((if (== d_per_lane (u 8))
  ((decl uint d0 (* lane (u 8)))
    (decl
      float4
      q0
      (call float4 (ref q_reg (int 0)) (ref q_reg (int 1)) (ref q_reg (int 2)) (ref q_reg (int 3))))
    (decl
      float4
      q1
      (call float4 (ref q_reg (int 4)) (ref q_reg (int 5)) (ref q_reg (int 6)) (ref q_reg (int 7))))
    (decl
      float4
      hi0
      (call
        max
        (* q0 (call float4 (deref-cast (const device half4 *) (+ (+ K_min boff) d0))))
        (* q0 (call float4 (deref-cast (const device half4 *) (+ (+ K_max boff) d0))))))
    (decl
      float4
      hi1
      (call
        max
        (* q1 (call float4 (deref-cast (const device half4 *) (+ (+ (+ K_min boff) d0) (u 4)))))
        (* q1 (call float4 (deref-cast (const device half4 *) (+ (+ (+ K_max boff) d0) (u 4)))))))
    (set!
      ub
      (+
        (+ (+ (+ (field hi0 x) (field hi0 y)) (field hi0 z)) (field hi0 w))
        (+ (+ (+ (field hi1 x) (field hi1 y)) (field hi1 z)) (field hi1 w)))))
  ((decl uint d0 (* lane (u 2)))
    (decl float2 qv (call float2 (ref q_reg (int 0)) (ref q_reg (int 1))))
    (decl
      float2
      hi
      (call
        max
        (* qv (call float2 (deref-cast (const device half2 *) (+ (+ K_min boff) d0))))
        (* qv (call float2 (deref-cast (const device half2 *) (+ (+ K_max boff) d0))))))
    (set! ub (+ (field hi x) (field hi y)))))
                ))
            (set! ub (call simd_sum ub))
            (if rel_margin
              ((if (== lane (u 0)) ((set! (ref ub_vals blk) ub) (set! local_max_ub (call max local_max_ub ub))))
                )
              ((if (and (== lane (u 0)) (>= ub (field p score_threshold)))
  ((decl uint slot (call atomic_fetch_add_explicit (addr n_adm_atom) (u 1) memory_order_relaxed))
    (if (< slot (u 2048)) ((set! (ref adm_blks slot) (call ushort blk))))))
                )))
          ((if (== lane (u 0))
  ((decl uint slot (call atomic_fetch_add_explicit (addr n_adm_atom) (u 1) memory_order_relaxed))
    (if (< slot (u 2048)) ((set! (ref adm_blks slot) (call ushort blk))))))
            )))
      (if rel_margin
        ((if (== lane (u 0)) ((set! (ref sg_max_ub sg) local_max_ub)))
          (tg-barrier)
          (decl
            float
            gmax
            (call
              max
              (call max (ref sg_max_ub (int 0)) (ref sg_max_ub (int 1)))
              (call max (ref sg_max_ub (int 2)) (ref sg_max_ub (int 3)))))
          (decl float cut (- gmax (field p score_threshold)))
          (for (decl uint blk tid) (< blk active_blocks) (+= blk (u 128))
            (decl kont_gpu_super32_meta_t m (ref meta blk))
            (decl
              bool
              elig
              (and
                (and
                  (and (> (field p wave_domain) (u 0)) (== (field m domain_id) (field p wave_domain)))
                  (== (bit-and (field m seq_ver) (u 3)) (u 0)))
                (> (field m valid_len) (u 0))))
            (if (not elig) ((continue)))
            (decl
              bool
              pinned
              (or (< blk (field p sink_blocks)) (>= (+ blk (field p local_blocks)) active_blocks)))
            (if (or pinned (>= (ref ub_vals blk) cut))
              ((decl uint slot (call atomic_fetch_add_explicit (addr n_adm_atom) (u 1) memory_order_relaxed))
                (if (< slot (u 2048)) ((set! (ref adm_blks slot) (call ushort blk)))))))))
      (tg-barrier)
      (decl uint n_adm (call atomic_load_explicit (addr n_adm_atom) memory_order_relaxed))
      (decl float m_run (neg (f 3.4028234e+38)))
      (decl float l_run (f 0.0))
      (array-decl float acc 8 (init-list (f 0.0) (f 0.0) (f 0.0) (f 0.0) (f 0.0) (f 0.0) (f 0.0) (f 0.0)))
      (decl
        ulong
        kv_tok_stride
        (* (* (call ulong (field p n_blocks)) (ul 32)) (call ulong (field p head_dim))))
      (decl ulong kv_base_h (* (call ulong kvh) kv_tok_stride))
      (for (decl uint ai sg) (< ai n_adm) (+= ai (u 4))
        (decl uint blk (call uint (ref adm_blks ai)))
        (decl uint vlen (call min (field (ref meta blk) valid_len) (u 32)))
        (if (and is_causal (> (- (+ (* blk (u 32)) vlen) (u 1)) max_tok))
          ((if (> (* blk (u 32)) max_tok) ((continue)))
            (set! vlen (call min vlen (+ (- max_tok (* blk (u 32))) (u 1))))))
        (decl ulong b_base (+ kv_base_h (* (* (call ulong blk) (ul 32)) (call ulong (field p head_dim)))))
        (for (decl uint t (u 0)) (< t vlen) (++ t)
          (decl ulong toff (+ b_base (* (call ulong t) (call ulong (field p head_dim)))))
          (decl float sc (f 0.0))
          (if (== d_per_lane (u 4))
            ((decl uint d0 (* lane (u 4)))
              (decl float4 kv (call float4 (deref-cast (const device half4 *) (+ (+ K_cache toff) d0))))
              (set!
                sc
                (call
                  dot
                  (call
                    float4
                    (ref q_reg (int 0))
                    (ref q_reg (int 1))
                    (ref q_reg (int 2))
                    (ref q_reg (int 3)))
                  kv))
              (set! sc (call simd_sum sc))
              (decl float m_new (call max m_run sc))
              (decl float e_old (?: (> l_run (f 0.0)) (call exp (- m_run m_new)) (f 0.0)))
              (decl float e_cur (call exp (- sc m_new)))
              (decl float4 vv (call float4 (deref-cast (const device half4 *) (+ (+ V_cache toff) d0))))
              (set! (ref acc (int 0)) (+ (* (ref acc (int 0)) e_old) (* e_cur (field vv x))))
              (set! (ref acc (int 1)) (+ (* (ref acc (int 1)) e_old) (* e_cur (field vv y))))
              (set! (ref acc (int 2)) (+ (* (ref acc (int 2)) e_old) (* e_cur (field vv z))))
              (set! (ref acc (int 3)) (+ (* (ref acc (int 3)) e_old) (* e_cur (field vv w))))
              (set! l_run (+ (* l_run e_old) e_cur))
              (set! m_run m_new))
            ((if (== d_per_lane (u 8))
  ((decl uint d0 (* lane (u 8)))
    (decl float4 k0 (call float4 (deref-cast (const device half4 *) (+ (+ K_cache toff) d0))))
    (decl float4 k1 (call float4 (deref-cast (const device half4 *) (+ (+ (+ K_cache toff) d0) (u 4)))))
    (set!
      sc
      (+
        (call
          dot
          (call float4 (ref q_reg (int 0)) (ref q_reg (int 1)) (ref q_reg (int 2)) (ref q_reg (int 3)))
          k0)
        (call
          dot
          (call float4 (ref q_reg (int 4)) (ref q_reg (int 5)) (ref q_reg (int 6)) (ref q_reg (int 7)))
          k1)))
    (set! sc (call simd_sum sc))
    (decl float m_new (call max m_run sc))
    (decl float e_old (?: (> l_run (f 0.0)) (call exp (- m_run m_new)) (f 0.0)))
    (decl float e_cur (call exp (- sc m_new)))
    (decl float4 v0 (call float4 (deref-cast (const device half4 *) (+ (+ V_cache toff) d0))))
    (decl float4 v1 (call float4 (deref-cast (const device half4 *) (+ (+ (+ V_cache toff) d0) (u 4)))))
    (set! (ref acc (int 0)) (+ (* (ref acc (int 0)) e_old) (* e_cur (field v0 x))))
    (set! (ref acc (int 1)) (+ (* (ref acc (int 1)) e_old) (* e_cur (field v0 y))))
    (set! (ref acc (int 2)) (+ (* (ref acc (int 2)) e_old) (* e_cur (field v0 z))))
    (set! (ref acc (int 3)) (+ (* (ref acc (int 3)) e_old) (* e_cur (field v0 w))))
    (set! (ref acc (int 4)) (+ (* (ref acc (int 4)) e_old) (* e_cur (field v1 x))))
    (set! (ref acc (int 5)) (+ (* (ref acc (int 5)) e_old) (* e_cur (field v1 y))))
    (set! (ref acc (int 6)) (+ (* (ref acc (int 6)) e_old) (* e_cur (field v1 z))))
    (set! (ref acc (int 7)) (+ (* (ref acc (int 7)) e_old) (* e_cur (field v1 w))))
    (set! l_run (+ (* l_run e_old) e_cur))
    (set! m_run m_new))
  ((decl uint d0 (* lane (u 2)))
    (decl float2 kv (call float2 (deref-cast (const device half2 *) (+ (+ K_cache toff) d0))))
    (set! sc (call simd_sum (call dot (call float2 (ref q_reg (int 0)) (ref q_reg (int 1))) kv)))
    (decl float m_new (call max m_run sc))
    (decl float e_old (?: (> l_run (f 0.0)) (call exp (- m_run m_new)) (f 0.0)))
    (decl float e_cur (call exp (- sc m_new)))
    (decl float2 vv (call float2 (deref-cast (const device half2 *) (+ (+ V_cache toff) d0))))
    (set! (ref acc (int 0)) (+ (* (ref acc (int 0)) e_old) (* e_cur (field vv x))))
    (set! (ref acc (int 1)) (+ (* (ref acc (int 1)) e_old) (* e_cur (field vv y))))
    (set! l_run (+ (* l_run e_old) e_cur))
    (set! m_run m_new)))
              ))))
      (tg-array float sg_m 4)
      (tg-array float sg_l 4)
      (if (== lane (u 0)) ((set! (ref sg_m sg) m_run) (set! (ref sg_l sg) l_run)))
      (for (decl uint r (u 0)) (< r d_per_lane) (++ r)
        (set! (ref ub_vals (+ (+ (* sg (u 256)) (* lane d_per_lane)) r)) (ref acc r)))
      (tg-barrier)
      (if (== sg (u 0))
        ((decl float m_tot (neg (f 3.4028234e+38)))
          (for (decl uint s (u 0)) (< s (u 4)) (++ s)
            (if (> (ref sg_l s) (f 0.0)) ((set! m_tot (call max m_tot (ref sg_m s))))))
          (array-decl float w_s 4)
          (decl float l_tot (f 0.0))
          (for (decl uint s (u 0)) (< s (u 4)) (++ s)
            (set! (ref w_s s) (?: (> (ref sg_l s) (f 0.0)) (call exp (- (ref sg_m s) m_tot)) (f 0.0)))
            (+= l_tot (* (ref w_s s) (ref sg_l s))))
          (decl float inv_l (?: (> l_tot (f 0.0)) (/ (f 1.0) l_tot) (f 0.0)))
          (for (decl uint r (u 0)) (< r d_per_lane) (++ r)
            (decl uint d (+ (* lane d_per_lane) r))
            (decl
              float
              val
              (*
                (+
                  (+
                    (+
                      (* (ref w_s (int 0)) (ref ub_vals (+ (* (u 0) (u 256)) d)))
                      (* (ref w_s (int 1)) (ref ub_vals (+ (* (u 1) (u 256)) d))))
                    (* (ref w_s (int 2)) (ref ub_vals (+ (* (u 2) (u 256)) d))))
                  (* (ref w_s (int 3)) (ref ub_vals (+ (* (u 3) (u 256)) d))))
                inv_l))
            (if add_res ((+= (ref O_out (+ q_base d)) val)) ((set! (ref O_out (+ q_base d)) val)))))))
    (kernel kont_msl_vpt_super32_flash_attn_amx_b32 (((const device float *) Q_in (buffer 0))
  ((const device half *) K_min (buffer 1))
  ((const device half *) K_max (buffer 2))
  ((const device kont_gpu_super32_meta_t *) meta (buffer 3))
  ((const device half *) K_cache (buffer 4))
  ((const device half *) V_cache (buffer 5))
  ((device float *) O_out (buffer 6))
  ((constant kont_gpu_super32_attn_params_t &) p (buffer 7))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint b0 (* (field tgid x) (u 32)))
      (decl uint qh (field tgid y))
      (if (or (>= b0 (field p batch_tokens)) (>= qh (field p n_q_heads))) ((return)))
      (decl uint cnt (call min (u 32) (- (field p batch_tokens) b0)))
      (decl uint gqa (/ (field p n_q_heads) (field p n_kv_heads)))
      (decl uint kvh (/ qh gqa))
      (decl uint D (field p head_dim))
      (decl bool is_causal (!= (bit-and (field p flags) (u 1)) (u 0)))
      (decl bool add_res (!= (bit-and (field p flags) (u 4)) (u 0)))
      (decl
        uint
        max_tok_tile
        (?:
          is_causal
          (- (+ (+ (field p causal_base_pos) b0) cnt) (u 1))
          (- (* (field p n_blocks) (u 32)) (u 1))))
      (decl
        uint
        active_blocks
        (?: is_causal (call min (field p n_blocks) (+ (shr max_tok_tile (u 5)) (u 1))) (field p n_blocks)))
      (tg-array half q_sh 8192)
      (tg-array half kv_sh 1280)
      (tg-array half p_sh 1280)
      (tg-array float s_sh 1024)
      (tg-array ushort adm_blks 2048)
      (decl (threadgroup atomic_uint) n_adm_atom)
      (if (== tid (u 0)) ((call-stmt atomic_store_explicit (addr n_adm_atom) (u 0) memory_order_relaxed)))
      (for (decl uint idx tid) (< idx (* (u 32) D)) (+= idx (u 128))
        (decl uint r (/ idx D))
        (decl uint d (- idx (* r D)))
        (decl
          float
          qv
          (?:
            (< r cnt)
            (*
              (ref
                Q_in
                (+
                  (*
                    (+ (* (call ulong (+ b0 r)) (call ulong (field p n_q_heads))) (call ulong qh))
                    (call ulong D))
                  d))
              (field p attn_scale))
            (f 0.0)))
        (set! (ref q_sh (+ (* r D) d)) (call half qv)))
      (tg-barrier)
      (for (decl uint d tid) (< d D) (+= d (u 128))
        (decl float lo (f 3.4028234e+38))
        (decl float hi (neg (f 3.4028234e+38)))
        (for (decl uint r (u 0)) (< r cnt) (++ r)
          (decl float v (call float (ref q_sh (+ (* r D) d))))
          (set! lo (call min lo v))
          (set! hi (call max hi v)))
        (set! (ref kv_sh d) (call half lo))
        (set! (ref p_sh d) (call half hi)))
      (tg-barrier)
      (decl uint d_per_lane (shr D (u 5)))
      (array-decl float qmin_r 8)
      (array-decl float qmax_r 8)
      (for (decl uint r (u 0)) (< r d_per_lane) (++ r)
        (decl uint d (+ (* lane d_per_lane) r))
        (set! (ref qmin_r r) (call float (ref kv_sh d)))
        (set! (ref qmax_r r) (call float (ref p_sh d))))
      (tg-barrier)
      (decl ulong kv_head_off (* (* (call ulong kvh) (call ulong (field p n_blocks))) (call ulong D)))
      (for (decl uint blk sg) (< blk active_blocks) (+= blk (u 4))
        (decl kont_gpu_super32_meta_t m (ref meta blk))
        (decl
          bool
          elig
          (and
            (and
              (and (> (field p wave_domain) (u 0)) (== (field m domain_id) (field p wave_domain)))
              (== (bit-and (field m seq_ver) (u 3)) (u 0)))
            (> (field m valid_len) (u 0))))
        (if (not elig) ((continue)))
        (decl
          bool
          pinned
          (or (< blk (field p sink_blocks)) (>= (+ blk (field p local_blocks)) active_blocks)))
        (decl bool admit pinned)
        (if (not pinned)
          ((decl ulong boff (+ kv_head_off (* (call ulong blk) (call ulong D))))
            (decl float ub (f 0.0))
            (for (decl uint r (u 0)) (< r d_per_lane) (++ r)
              (decl uint d (+ (* lane d_per_lane) r))
              (decl float kmn (call float (ref K_min (+ boff d))))
              (decl float kmx (call float (ref K_max (+ boff d))))
              (decl float a (call max (* (ref qmin_r r) kmn) (* (ref qmin_r r) kmx)))
              (decl float b (call max (* (ref qmax_r r) kmn) (* (ref qmax_r r) kmx)))
              (+= ub (call max a b)))
            (set! ub (call simd_sum ub))
            (set! admit (>= ub (field p score_threshold)))))
        (if (and admit (== lane (u 0)))
          ((decl uint slot (call atomic_fetch_add_explicit (addr n_adm_atom) (u 1) memory_order_relaxed))
            (if (< slot (u 2048)) ((set! (ref adm_blks slot) (call ushort blk)))))))
      (tg-barrier)
      (decl uint n_adm (call atomic_load_explicit (addr n_adm_atom) memory_order_relaxed))
      (array-decl float m_run 8)
      (array-decl float l_run 8)
      (array-decl float e_old_row 8)
      (array-decl2 float o_acc 8 8)
      (decl uint n_d32 (shr D (u 5)))
      (for (decl uint r (u 0)) (< r (u 8)) (++ r)
        (set! (ref m_run r) (neg (f 3.4028234e+38)))
        (set! (ref l_run r) (f 0.0))
        (set! (ref e_old_row r) (f 0.0))
        (for (decl uint c (u 0)) (< c (u 8)) (++ c)
          (set! (ref2 o_acc r c) (f 0.0))))
      (decl
        ulong
        kv_base_h
        (* (* (* (call ulong kvh) (call ulong (field p n_blocks))) (ul 32)) (call ulong D)))
      (decl uint lr_kv (shr tid (u 2)))
      (decl uint lc4_kv (shl (bit-and tid (u 3)) (u 3)))
      (for (decl uint ai (u 0)) (< ai n_adm) (++ ai)
        (decl uint blk (call uint (ref adm_blks ai)))
        (decl uint vlen (call min (field (ref meta blk) valid_len) (u 32)))
        (decl ulong b_base (+ kv_base_h (* (* (call ulong blk) (ul 32)) (call ulong D))))
        (decl simdgroup_float8x8 s0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
        (decl simdgroup_float8x8 s1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
        (decl simdgroup_float8x8 s2 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
        (decl simdgroup_float8x8 s3 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
        (for (decl uint kd (u 0)) (< kd D) (+= kd (u 32))
          (decl
            (const device half4 *)
            kp
            (cast
              (const device half4 *)
              (+ (+ (+ (+ K_cache b_base) (* (call ulong lr_kv) (call ulong D))) kd) lc4_kv)))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ kv_sh (* lr_kv (u 40))) lc4_kv))
            (?: (< lr_kv vlen) (ref kp (int 0)) (call half4 (half 0.0))))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ (+ kv_sh (* lr_kv (u 40))) lc4_kv) (u 4)))
            (?: (< lr_kv vlen) (ref kp (int 1)) (call half4 (half 0.0))))
          (tg-barrier)
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
            (decl simdgroup_half8x8 aq)
            (decl simdgroup_half8x8 bk0)
            (decl simdgroup_half8x8 bk1)
            (decl simdgroup_half8x8 bk2)
            (decl simdgroup_half8x8 bk3)
            (call-stmt simdgroup_load aq q_sh D (call ulong2 (+ kd kk) (* sg (u 8))) false)
            (call-stmt simdgroup_load bk0 kv_sh (int 40) (call ulong2 kk (u 0)) true)
            (call-stmt simdgroup_load bk1 kv_sh (int 40) (call ulong2 kk (u 8)) true)
            (call-stmt simdgroup_load bk2 kv_sh (int 40) (call ulong2 kk (u 16)) true)
            (call-stmt simdgroup_load bk3 kv_sh (int 40) (call ulong2 kk (u 24)) true)
            (call-stmt simdgroup_multiply_accumulate s0 aq bk0 s0)
            (call-stmt simdgroup_multiply_accumulate s1 aq bk1 s1)
            (call-stmt simdgroup_multiply_accumulate s2 aq bk2 s2)
            (call-stmt simdgroup_multiply_accumulate s3 aq bk3 s3))
          (tg-barrier))
        (call-stmt
          simdgroup_store
          s0
          (+ s_sh (* (* sg (u 8)) (u 32)))
          (int 32)
          (call ulong2 (u 0) (u 0))
          false)
        (call-stmt
          simdgroup_store
          s1
          (+ s_sh (* (* sg (u 8)) (u 32)))
          (int 32)
          (call ulong2 (u 8) (u 0))
          false)
        (call-stmt
          simdgroup_store
          s2
          (+ s_sh (* (* sg (u 8)) (u 32)))
          (int 32)
          (call ulong2 (u 16) (u 0))
          false)
        (call-stmt
          simdgroup_store
          s3
          (+ s_sh (* (* sg (u 8)) (u 32)))
          (int 32)
          (call ulong2 (u 24) (u 0))
          false)
        (sg-barrier)
        (for (decl uint r (u 0)) (< r (u 8)) (++ r)
          (decl uint gr (+ (* sg (u 8)) r))
          (decl uint tok_pos (+ (* blk (u 32)) lane))
          (decl
            bool
            tok_ok
            (and
              (< lane vlen)
              (or (not is_causal) (<= tok_pos (+ (+ (field p causal_base_pos) b0) gr)))))
          (decl float sc (?: tok_ok (ref s_sh (+ (* gr (u 32)) lane)) (neg (f 3.4028234e+38))))
          (decl float rmax (call simd_max sc))
          (if (> rmax (neg (f 1e+30)))
            ((decl float m_new (call max (ref m_run r) rmax))
              (decl float e_old (?: (> (ref l_run r) (f 0.0)) (call exp (- (ref m_run r) m_new)) (f 0.0)))
              (decl float pv (?: tok_ok (call exp (- sc m_new)) (f 0.0)))
              (decl float rsum (call simd_sum pv))
              (set! (ref l_run r) (+ (* (ref l_run r) e_old) rsum))
              (set! (ref m_run r) m_new)
              (set! (ref e_old_row r) e_old)
              (set! (ref p_sh (+ (* gr (u 40)) lane)) (call half pv)))
            ((set! (ref e_old_row r) (f 1.0))
              (set! (ref p_sh (+ (* gr (u 40)) lane)) (call half (half 0.0))))))
        (tg-barrier)
        (for (decl uint c32 (u 0)) (< c32 n_d32) (++ c32)
          (decl uint vd (shl c32 (u 5)))
          (decl
            (const device half4 *)
            vp
            (cast
              (const device half4 *)
              (+ (+ (+ (+ V_cache b_base) (* (call ulong lr_kv) (call ulong D))) vd) lc4_kv)))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ kv_sh (* lr_kv (u 40))) lc4_kv))
            (?: (< lr_kv vlen) (ref vp (int 0)) (call half4 (half 0.0))))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ (+ kv_sh (* lr_kv (u 40))) lc4_kv) (u 4)))
            (?: (< lr_kv vlen) (ref vp (int 1)) (call half4 (half 0.0))))
          (tg-barrier)
          (decl simdgroup_float8x8 o0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
          (decl simdgroup_float8x8 o1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
          (decl simdgroup_float8x8 o2 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
          (decl simdgroup_float8x8 o3 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
            (decl simdgroup_half8x8 ap)
            (decl simdgroup_half8x8 bv0)
            (decl simdgroup_half8x8 bv1)
            (decl simdgroup_half8x8 bv2)
            (decl simdgroup_half8x8 bv3)
            (call-stmt simdgroup_load ap p_sh (int 40) (call ulong2 kk (* sg (u 8))) false)
            (call-stmt simdgroup_load bv0 kv_sh (int 40) (call ulong2 (u 0) kk) false)
            (call-stmt simdgroup_load bv1 kv_sh (int 40) (call ulong2 (u 8) kk) false)
            (call-stmt simdgroup_load bv2 kv_sh (int 40) (call ulong2 (u 16) kk) false)
            (call-stmt simdgroup_load bv3 kv_sh (int 40) (call ulong2 (u 24) kk) false)
            (call-stmt simdgroup_multiply_accumulate o0 ap bv0 o0)
            (call-stmt simdgroup_multiply_accumulate o1 ap bv1 o1)
            (call-stmt simdgroup_multiply_accumulate o2 ap bv2 o2)
            (call-stmt simdgroup_multiply_accumulate o3 ap bv3 o3))
          (call-stmt
            simdgroup_store
            o0
            (+ s_sh (* (* sg (u 8)) (u 32)))
            (int 32)
            (call ulong2 (u 0) (u 0))
            false)
          (call-stmt
            simdgroup_store
            o1
            (+ s_sh (* (* sg (u 8)) (u 32)))
            (int 32)
            (call ulong2 (u 8) (u 0))
            false)
          (call-stmt
            simdgroup_store
            o2
            (+ s_sh (* (* sg (u 8)) (u 32)))
            (int 32)
            (call ulong2 (u 16) (u 0))
            false)
          (call-stmt
            simdgroup_store
            o3
            (+ s_sh (* (* sg (u 8)) (u 32)))
            (int 32)
            (call ulong2 (u 24) (u 0))
            false)
          (sg-barrier)
          (for (decl uint r (u 0)) (< r (u 8)) (++ r)
            (set!
              (ref2 o_acc r c32)
              (+ (* (ref2 o_acc r c32) (ref e_old_row r)) (ref s_sh (+ (* (+ (* sg (u 8)) r) (u 32)) lane)))))
          (tg-barrier)))
      (for (decl uint r (u 0)) (< r (u 8)) (++ r)
        (decl uint gr (+ (* sg (u 8)) r))
        (if (>= gr cnt) ((continue)))
        (decl float inv_l (?: (> (ref l_run r) (f 0.0)) (/ (f 1.0) (ref l_run r)) (f 0.0)))
        (decl
          ulong
          o_base
          (* (+ (* (call ulong (+ b0 gr)) (call ulong (field p n_q_heads))) (call ulong qh)) (call ulong D)))
        (for (decl uint c32 (u 0)) (< c32 n_d32) (++ c32)
          (decl float val (* (ref2 o_acc r c32) inv_l))
          (decl ulong dst (+ (+ o_base (shl c32 (u 5))) lane))
          (if add_res ((+= (ref O_out dst) val)) ((set! (ref O_out dst) val))))))))
