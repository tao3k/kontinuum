;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (epistemic-attn-and-pyramid) (ZERO raw MSL strings).

(export emit-vpt-epistemic-attn-and-pyramid-ast)

(def (emit-vpt-epistemic-attn-and-pyramid-ast)
  '(
    (kernel kont_msl_vpt_super32_epistemic_attn_amx (((const device float *) Q_in (buffer 0))
  ((const device half *) K_min (buffer 1))
  ((const device half *) K_max (buffer 2))
  ((const device kont_gpu_super32_meta_t *) meta (buffer 3))
  ((const device half *) K_cache (buffer 4))
  ((const device half *) V_cache (buffer 5))
  ((device float *) O_out (buffer 6))
  ((device float *) epistemic_o (buffer 7))
  ((constant kont_gpu_epistemic_attn_params_t &) p (buffer 8))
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
      (decl bool is_retrieval (!= (bit-and (shr (field p retrieval_head_mask) qh) (ul 1)) (ul 0)))
      (decl bool anchor_first (!= (bit-and (field p epistemic_flags) (u 1)) (u 0)))
      (decl bool emit_mass (!= (bit-and (field p epistemic_flags) (u 2)) (u 0)))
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
      (tg-array half adm_ub 512)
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
      (decl
        uint
        local_start
        (?: (> active_blocks (field p local_blocks)) (- active_blocks (field p local_blocks)) (u 0)))
      (for (decl uint blk tid) (< blk active_blocks) (+= blk (u 128))
        (decl bool pinned (or (< blk (field p sink_blocks)) (>= blk local_start)))
        (if (not pinned) ((continue)))
        (decl kont_gpu_super32_meta_t m (ref meta blk))
        (if (and
  (and
    (and (> (field p wave_domain) (u 0)) (== (field m domain_id) (field p wave_domain)))
    (== (bit-and (field m seq_ver) (u 3)) (u 0)))
  (> (field m valid_len) (u 0)))
          ((decl uint slot (call atomic_fetch_add_explicit (addr n_adm_atom) (u 1) memory_order_relaxed))
            (if (< slot (u 2048))
              ((set! (ref adm_blks slot) (call ushort blk))
                (if (< slot (u 512)) ((set! (ref adm_ub slot) (call half (half 60000.0))))))))))
      (tg-barrier)
      (decl uint n_anchor_adm (call atomic_load_explicit (addr n_adm_atom) memory_order_relaxed))
      (if (and is_retrieval (< (field p sink_blocks) local_start))
        ((for (decl uint d tid) (< d D) (+= d (u 128))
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
          (for (decl uint blk (+ (field p sink_blocks) sg)) (< blk local_start) (+= blk (u 4))
            (decl kont_gpu_super32_meta_t m (ref meta blk))
            (if (not
  (and
    (and
      (and (> (field p wave_domain) (u 0)) (== (field m domain_id) (field p wave_domain)))
      (== (bit-and (field m seq_ver) (u 3)) (u 0)))
    (> (field m valid_len) (u 0))))
              ((continue)))
            (decl ulong boff (+ kv_head_off (* (call ulong blk) (call ulong D))))
            (decl float ub (f 0.0))
            (for (decl uint r (u 0)) (< r d_per_lane) (++ r)
              (decl uint d (+ (* lane d_per_lane) r))
              (decl float kmn (call float (ref K_min (+ boff d))))
              (decl float kmx (call float (ref K_max (+ boff d))))
              (+=
                ub
                (call
                  max
                  (call max (* (ref qmin_r r) kmn) (* (ref qmin_r r) kmx))
                  (call max (* (ref qmax_r r) kmn) (* (ref qmax_r r) kmx)))))
            (set! ub (call simd_sum ub))
            (if (and (>= ub (field p score_threshold)) (== lane (u 0)))
              ((decl uint slot (call atomic_fetch_add_explicit (addr n_adm_atom) (u 1) memory_order_relaxed))
                (if (< slot (u 2048))
                  ((set! (ref adm_blks slot) (call ushort blk))
                    (if (< slot (u 512)) ((set! (ref adm_ub slot) (call half ub)))))))))
          (tg-barrier)))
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
      (tg-array float m_tile_min 4)
      (decl float tile_m_min (neg (f 3.4028234e+38)))
      (decl uint lr (shr tid (u 2)))
      (decl uint lc8 (shl (bit-and tid (u 3)) (u 3)))
      (decl
        ulong
        cache_head_off
        (* (* (* (call ulong kvh) (call ulong (field p n_blocks))) (ul 32)) (call ulong D)))
      (for (decl uint ai (u 0)) (< ai n_adm) (++ ai)
        (if (and (and (and anchor_first (>= ai n_anchor_adm)) (< ai (u 512))) (> n_anchor_adm (u 0)))
          ((if (< (+ (call float (ref adm_ub ai)) (field p theta_ulp)) tile_m_min) ((continue)))))
        (decl uint blk (call uint (ref adm_blks ai)))
        (decl uint vlen (call min (u 32) (field (ref meta blk) valid_len)))
        (decl ulong blk_off (+ cache_head_off (* (* (call ulong blk) (ul 32)) (call ulong D))))
        (decl simdgroup_float8x8 s0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
        (decl simdgroup_float8x8 s1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
        (decl simdgroup_float8x8 s2 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
        (decl simdgroup_float8x8 s3 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
        (for (decl uint dk (u 0)) (< dk n_d32) (++ dk)
          (decl uint d0 (* dk (u 32)))
          (decl
            (const device half4 *)
            kp
            (cast
              (const device half4 *)
              (+ (+ (+ (+ K_cache blk_off) (* (call ulong lr) (call ulong D))) d0) lc8)))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ kv_sh (* lr (u 40))) lc8))
            (?: (< lr vlen) (ref kp (int 0)) (call half4 (half 0.0))))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ (+ kv_sh (* lr (u 40))) lc8) (u 4)))
            (?: (< lr vlen) (ref kp (int 1)) (call half4 (half 0.0))))
          (tg-barrier)
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
            (decl simdgroup_half8x8 aq)
            (decl simdgroup_half8x8 bk0)
            (decl simdgroup_half8x8 bk1)
            (decl simdgroup_half8x8 bk2)
            (decl simdgroup_half8x8 bk3)
            (call-stmt simdgroup_load aq q_sh D (call ulong2 (+ d0 kk) (* sg (u 8))) false)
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
        (decl float sg_min_m (f 3.4028234e+38))
        (for (decl uint r (u 0)) (< r (u 8)) (++ r)
          (decl uint row (+ (* sg (u 8)) r))
          (decl float sc (ref s_sh (+ (* row (u 32)) lane)))
          (decl
            bool
            v
            (and
              (< lane vlen)
              (or (not is_causal) (<= (+ (* blk (u 32)) lane) (+ (+ (field p causal_base_pos) b0) row)))))
          (if (not v) ((set! sc (neg (f 3.4028234e+38)))))
          (decl float rmax (call simd_max sc))
          (decl float m_new (call max (ref m_run r) rmax))
          (decl float e_old (?: (> (ref l_run r) (f 0.0)) (call exp (- (ref m_run r) m_new)) (f 0.0)))
          (decl float pv (?: v (call exp (- sc m_new)) (f 0.0)))
          (decl float psum (call simd_sum pv))
          (set! (ref p_sh (+ (* row (u 40)) lane)) (call half pv))
          (set! (ref e_old_row r) e_old)
          (set! (ref m_run r) m_new)
          (set! (ref l_run r) (+ (* (ref l_run r) e_old) psum))
          (if (< row cnt) ((set! sg_min_m (call min sg_min_m m_new)))))
        (if (and anchor_first (== (+ ai (u 1)) n_anchor_adm))
          ((if (== lane (u 0)) ((set! (ref m_tile_min sg) sg_min_m)))
            (tg-barrier)
            (set!
              tile_m_min
              (call
                min
                (call min (ref m_tile_min (int 0)) (ref m_tile_min (int 1)))
                (call min (ref m_tile_min (int 2)) (ref m_tile_min (int 3))))))
          ((tg-barrier)))
        (for (decl uint dc (u 0)) (< dc n_d32) (++ dc)
          (decl uint d0 (* dc (u 32)))
          (decl
            (const device half4 *)
            vp
            (cast
              (const device half4 *)
              (+ (+ (+ (+ V_cache blk_off) (* (call ulong lr) (call ulong D))) d0) lc8)))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ kv_sh (* lr (u 40))) lc8))
            (?: (< lr vlen) (ref vp (int 0)) (call half4 (half 0.0))))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ (+ kv_sh (* lr (u 40))) lc8) (u 4)))
            (?: (< lr vlen) (ref vp (int 1)) (call half4 (half 0.0))))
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
              (ref2 o_acc r dc)
              (fma (ref2 o_acc r dc) (ref e_old_row r) (ref s_sh (+ (* (+ (* sg (u 8)) r) (u 32)) lane)))))
          (tg-barrier)))
      (for (decl uint r (u 0)) (< r (u 8)) (++ r)
        (decl uint row (+ (* sg (u 8)) r))
        (if (>= row cnt) ((continue)))
        (decl float inv_l (?: (> (ref l_run r) (f 0.0)) (/ (f 1.0) (ref l_run r)) (f 0.0)))
        (decl
          ulong
          dst
          (*
            (+ (* (call ulong (+ b0 row)) (call ulong (field p n_q_heads))) (call ulong qh))
            (call ulong D)))
        (for (decl uint dc (u 0)) (< dc n_d32) (++ dc)
          (decl float val (* (ref2 o_acc r dc) inv_l))
          (if add_res
            ((+= (ref O_out (+ (+ dst (* dc (u 32))) lane)) val))
            ((set! (ref O_out (+ (+ dst (* dc (u 32))) lane)) val))))
        (if (and (and emit_mass (== qh (u 0))) (== lane (u 0)))
          ((set!
  (ref epistemic_o (+ b0 row))
  (?: (> (ref l_run r) (f 0.0)) (+ (ref m_run r) (call log (ref l_run r))) (f 0.0)))
            ))))
    (kernel kont_msl_vpt_oopp_pyramid_select (((const device float *) x_in (buffer 0))
  ((const device float *) epistemic (buffer 1))
  ((const device uint *) spine_bits (buffer 2))
  ((const device uint *) orig_in (buffer 3))
  ((device uint *) kept_idx (buffer 4))
  ((device uint *) orig_out (buffer 5))
  ((constant kont_gpu_oopp_compact_params_t &) p (buffer 6))
  (uint tid thread_index_in_threadgroup))
      (tg-array float scores 512)
      (tg-array uint kept_flag 512)
      (tg-array uint prefix 512)
      (decl uint prev_n (field p prev_tokens))
      (decl uint next_n (field p next_tokens))
      (decl
        uint
        tail_start
        (?: (> prev_n (field p local_tail_tokens)) (- prev_n (field p local_tail_tokens)) (u 0)))
      (for (decl uint t tid) (< t prev_n) (+= t (u 256))
        (decl uint orig_t (ref orig_in t))
        (decl
          bool
          is_spine
          (!= (bit-and (shr (ref spine_bits (shr orig_t (u 5))) (bit-and orig_t (u 31))) (u 1)) (u 0)))
        (decl bool pinned (or (or (< t (field p sink_tokens)) (>= t tail_start)) is_spine))
        (if pinned
          ((set! (ref scores t) (f 1e+30)))
          ((decl
  (const device float4 *)
  row
  (cast (const device float4 *) (+ x_in (* (call ulong t) (call ulong (field p hidden_dim))))))
            (decl uint h4 (shr (field p hidden_dim) (u 2)))
            (decl
              float
              e
              (+
                (+
                  (+
                    (call dot (ref row (int 0)) (ref row (int 0)))
                    (call dot (ref row (shr h4 (u 2))) (ref row (shr h4 (u 2)))))
                  (call dot (ref row (shr h4 (u 1))) (ref row (shr h4 (u 1)))))
                (call dot (ref row (shr (* h4 (u 3)) (u 2))) (ref row (shr (* h4 (u 3)) (u 2))))))
            (decl float ep (?: (!= (field p use_epistemic_score) (u 0)) (ref epistemic t) (f 0.0)))
            (set! (ref scores t) (+ e ep))))
        (set! (ref kept_flag t) (u 0)))
      (tg-barrier)
      (for (decl uint t tid) (< t prev_n) (+= t (u 256))
        (decl float st (ref scores t))
        (decl uint rank (u 0))
        (for (decl uint j (u 0)) (< j prev_n) (++ j)
          (decl float sj (ref scores j))
          (if (or (> sj st) (and (== sj st) (< j t))) ((+= rank (u 1)))))
        (set! (ref kept_flag t) (?: (< rank next_n) (u 1) (u 0))))
      (tg-barrier)
      (if (== tid (u 0))
        ((decl uint acc (u 0))
          (for (decl uint t (u 0)) (< t prev_n) (++ t)
            (set! (ref prefix t) acc)
            (+= acc (ref kept_flag t)))))
      (tg-barrier)
      (for (decl uint t tid) (< t prev_n) (+= t (u 256))
        (if (!= (ref kept_flag t) (u 0))
          ((decl uint dst (ref prefix t))
            (if (< dst next_n) ((set! (ref kept_idx dst) t) (set! (ref orig_out dst) (ref orig_in t))))))))
    (kernel kont_msl_vpt_oopp_pyramid_gather (((const device float *) x_src (buffer 0))
  ((const device uint *) kept_idx (buffer 1))
  ((device float *) x_dst (buffer 2))
  ((constant kont_gpu_oopp_compact_params_t &) p (buffer 3))
  (uint tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup))
      (decl uint k tgid)
      (if (>= k (field p next_tokens)) ((return)))
      (decl uint src_row (ref kept_idx k))
      (decl uint h4 (shr (field p hidden_dim) (u 2)))
      (decl
        (const device float4 *)
        sp
        (cast (const device float4 *) (+ x_src (* (call ulong src_row) (call ulong (field p hidden_dim))))))
      (decl
        (device float4 *)
        dp
        (cast (device float4 *) (+ x_dst (* (call ulong k) (call ulong (field p hidden_dim))))))
      (for (decl uint j tid) (< j h4) (+= j (u 256))
        (set! (ref dp j) (ref sp j))))
    (kernel kont_msl_vpt_router_dynk_exfold_coalesce_b512 (((const device float *) logits (buffer 0))
  ((const device kont_gpu_exfold_entry_t *) exfold_tbl (buffer 1))
  ((const device uint *) spine_bits (buffer 2))
  ((const device uint *) orig_tok_idx (buffer 3))
  ((device uint *) out_ids (buffer 4))
  ((device float *) out_wts (buffer 5))
  ((device kont_vpt_group_desc_t *) groups_out (buffer 6))
  ((device uint *) sorted_tok_out (buffer 7))
  ((device uint *) sorted_bk_out (buffer 8))
  ((device uint *) indirect_out (buffer 9))
  ((device kont_vpt_moe_params_t *) params_out (buffer 10))
  ((constant kont_vpt_fused_b512_coalesce_params_t &) p (buffer 11))
  (uint tid thread_index_in_threadgroup))
      (tg-array atomic_uint counts 512)
      (tg-array uint offsets 512)
      (tg-array atomic_uint cursors 512)
      (tg-array uint bkt_ng 6)
      (decl uint E (field p n_experts))
      (decl uint B (field p batch_tokens))
      (decl uint K (field p top_k))
      (decl uint pairs (* B K))
      (for (decl uint e tid) (< e E) (+= e (u 256))
        (call-stmt atomic_store_explicit (addr (ref counts e)) (u 0) memory_order_relaxed))
      (tg-barrier)
      (for (decl uint b tid) (< b B) (+= b (u 256))
        (decl (const device float *) row (+ logits (* (call ulong b) (call ulong E))))
        (decl uint orig_t (ref orig_tok_idx b))
        (decl
          bool
          is_prot
          (!= (bit-and (shr (ref spine_bits (shr orig_t (u 5))) (bit-and orig_t (u 31))) (u 1)) (u 0)))
        (array-decl float best_v 16)
        (array-decl uint best_i 16)
        (for (decl uint k (u 0)) (< k K) (++ k)
          (set! (ref best_v k) (neg (f 3.4028234e+38)))
          (set! (ref best_i k) (u 0)))
        (for (decl uint e (u 0)) (< e E) (++ e)
          (decl float v (ref row e))
          (if (> v (ref best_v (- K (u 1))))
            ((decl uint pos (- K (u 1)))
              (while (and (> pos (u 0)) (> v (ref best_v (- pos (u 1)))))
                (set! (ref best_v pos) (ref best_v (- pos (u 1))))
                (set! (ref best_i pos) (ref best_i (- pos (u 1))))
                (-- pos))
              (set! (ref best_v pos) v)
              (set! (ref best_i pos) e))))
        (decl float mx (ref best_v (int 0)))
        (decl float sum_full (f 0.0))
        (for (decl uint k (u 0)) (< k K) (++ k)
          (set! (ref best_v k) (call exp (- (ref best_v k) mx)))
          (+= sum_full (ref best_v k)))
        (decl float inv_full (?: (> sum_full (f 0.0)) (/ (f 1.0) sum_full) (f 0.0)))
        (for (decl uint k (u 0)) (< k K) (++ k)
          (*= (ref best_v k) inv_full))
        (decl float thresh (* (call float (field p mass_threshold_bps)) (f 0.0001)))
        (decl uint keep K)
        (if (< (field p mass_threshold_bps) (u 10000))
          ((decl float cum (f 0.0))
            (set! keep (field p k_min))
            (for (decl uint k (u 0)) (< k K) (++ k)
              (+= cum (ref best_v k))
              (if (and (>= (+ k (u 1)) (field p k_min)) (>= cum thresh)) ((set! keep (+ k (u 1))) (break))))))
        (decl float sum_kept (f 0.0))
        (for (decl uint k (u 0)) (< k keep) (++ k)
          (+= sum_kept (ref best_v k)))
        (decl float inv_kept (?: (> sum_kept (f 0.0)) (/ (f 1.0) sum_kept) (f 0.0)))
        (for (decl uint k (u 0)) (< k keep) (++ k)
          (*= (ref best_v k) inv_kept))
        (if (and (and (!= (field p has_exfold) (u 0)) (> (field p tau_fold_bps) (u 0))) (not is_prot))
          ((array-decl uint fold_cnt 16)
            (for (decl uint k (u 0)) (< k K) (++ k)
              (set! (ref fold_cnt k) (u 0)))
            (for (decl uint k (u 0)) (< k keep) (++ k)
              (decl uint s (ref best_i k))
              (decl kont_gpu_exfold_entry_t ef (ref exfold_tbl s))
              (decl bool src_hot (!= (bit-and (field ef flags) (u 1)) (u 0)))
              (decl bool has_tgt (!= (bit-and (field ef flags) (u 2)) (u 0)))
              (if (and (and (not src_hot) has_tgt) (< (call uint (field ef loss_bps)) (field p tau_fold_bps)))
                ((decl uint dst (call uint (field ef target_expert)))
                  (if (< dst E)
                    ((decl uint existing_fi (u 0))
                      (decl int match_slot (neg (int 1)))
                      (for (decl uint j (u 0)) (< j keep) (++ j)
                        (if (and (and (!= j k) (== (ref best_i j) dst)) (> (ref best_v j) (f 0.0)))
                          ((set! match_slot (call int j)) (set! existing_fi (ref fold_cnt j)) (break))))
                      (if (< existing_fi (field p max_fold_fanin))
                        ((decl float sw (* (ref best_v k) (call float (field ef scale_h))))
                          (if (>= match_slot (int 0))
                            ((+= (ref best_v match_slot) sw)
                              (+= (ref fold_cnt match_slot) (u 1))
                              (set! (ref best_i k) (u 4294967295))
                              (set! (ref best_v k) (f 0.0)))
                            ((set! (ref best_i k) dst)
                              (set! (ref best_v k) sw)
                              (set! (ref fold_cnt k) (u 1)))))))))))))
        (decl ulong ob (* (call ulong b) (call ulong K)))
        (for (decl uint k (u 0)) (< k K) (++ k)
          (if (and (< k keep) (< (ref best_i k) E))
            ((set! (ref out_ids (+ ob k)) (ref best_i k))
              (set! (ref out_wts (+ ob k)) (ref best_v k))
              (call-stmt
                atomic_fetch_add_explicit
                (addr (ref counts (ref best_i k)))
                (u 1)
                memory_order_relaxed))
            ((set! (ref out_ids (+ ob k)) (u 4294967295)) (set! (ref out_wts (+ ob k)) (f 0.0))))))
      (tg-barrier)
      (if (== tid (u 0))
        ((decl uint acc (u 0))
          (for (decl uint e (u 0)) (< e E) (++ e)
            (decl uint c (call atomic_load_explicit (addr (ref counts e)) memory_order_relaxed))
            (set! (ref offsets e) acc)
            (call-stmt atomic_store_explicit (addr (ref cursors e)) acc memory_order_relaxed)
            (+= acc c))
          (for (decl uint b (u 0)) (< b (u 6)) (++ b)
            (set! (ref bkt_ng b) (u 0)))
          (for (decl uint e (u 0)) (< e E) (++ e)
            (decl uint rem (call atomic_load_explicit (addr (ref counts e)) memory_order_relaxed))
            (decl uint off (ref offsets e))
            (while (> rem (u 0))
              (decl uint take (?: (> rem (field p group_cap)) (field p group_cap) rem))
              (decl
                uint
                bkt
                (?:
                  (<= take (u 4))
                  (u 0)
                  (?:
                    (<= take (u 8))
                    (u 1)
                    (?:
                      (<= take (u 16))
                      (u 2)
                      (?: (<= take (u 32)) (u 3) (?: (<= take (u 64)) (u 4) (u 5)))))))
              (decl uint gi (ref bkt_ng bkt))
              (if (< gi (u 512))
                ((decl kont_vpt_group_desc_t gd (init-list e off take (u 0)))
                  (set! (ref groups_out (+ (* bkt (u 512)) gi)) gd)
                  (set! (ref bkt_ng bkt) (+ gi (u 1)))))
              (+= off take)
              (-= rem take)))
          (for (decl uint b (u 0)) (< b (u 6)) (++ b)
            (decl uint ng (ref bkt_ng b))
            (set! (ref indirect_out (+ (* b (u 6)) (u 0))) (ref (field p tg_x_gu) b))
            (set! (ref indirect_out (+ (* b (u 6)) (u 1))) ng)
            (set! (ref indirect_out (+ (* b (u 6)) (u 2))) (u 1))
            (set! (ref indirect_out (+ (* b (u 6)) (u 3))) (ref (field p tg_x_dn) b))
            (set! (ref indirect_out (+ (* b (u 6)) (u 4))) ng)
            (set! (ref indirect_out (+ (* b (u 6)) (u 5))) (u 1))
            (decl
              kont_vpt_moe_params_t
              mp
              (init-list
                (field p layer_idx)
                E
                B
                K
                (field p hidden_dim)
                (field p ffn_dim)
                (field p act_kind)
                ng))
            (set! (ref params_out b) mp))))
      (tg-barrier)
      (for (decl uint s tid) (< s pairs) (+= s (u 256))
        (decl uint e (ref out_ids s))
        (if (< e E)
          ((decl uint dst (call atomic_fetch_add_explicit (addr (ref cursors e)) (u 1) memory_order_relaxed))
            (set! (ref sorted_tok_out dst) (/ s K))
            (set! (ref sorted_bk_out dst) s)))))
    (inline-fn void ws128_dec_k32_shuf (((const device uchar *) mat)
  (uint dt)
  (uint grow)
  (uint maxr)
  (uint kb)
  (uint n_k32)
  (uint lrow)
  (uint q)
  (half iq4_lut)
  ((threadgroup half *) dst))
      (decl uint d_lo (+ (* lrow (u 40)) (* q (u 4))))
      (decl uint d_hi (+ d_lo (u 16)))
      (if (>= grow maxr)
        ((set! (deref-cast (threadgroup half4 *) (+ dst d_lo)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ dst d_hi)) (call half4 (half 0.0)))
          (return)))
      (if (== dt (u 2))
        ((decl uint sb (shr kb (u 3)))
          (decl uint ib (bit-and kb (u 7)))
          (decl uint n_sb (shr n_k32 (u 3)))
          (decl
            (const device uchar *)
            p
            (+ mat (* (+ (* (call ulong grow) (call ulong n_sb)) (call ulong sb)) (ul 136))))
          (decl uint hdr (deref-cast (const device uint *) p))
          (decl half df (call-t as_type (half) (call ushort (bit-and hdr (u 65535)))))
          (decl ushort sh (call ushort (shr hdr (u 16))))
          (decl uchar sl (ref p (+ (u 4) (shr ib (u 1)))))
          (decl
            int
            ls
            (call
              int
              (bit-or
                (bit-and (shr sl (* (bit-and ib (u 1)) (u 4))) (u 15))
                (shl (bit-and (shr sh (* ib (u 2))) (u 3)) (u 4)))))
          (decl half dl (call half (* (call float df) (call float (- ls (int 32))))))
          (decl uint w4 (deref-cast (const device uint *) (+ (+ (+ p (u 8)) (* ib (u 16))) (* q (u 4)))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst d_lo))
            (*
              dl
              (call
                half4
                (call simd_shuffle iq4_lut (call ushort (bit-and w4 (u 15))))
                (call simd_shuffle iq4_lut (call ushort (bit-and (shr w4 (u 8)) (u 15))))
                (call simd_shuffle iq4_lut (call ushort (bit-and (shr w4 (u 16)) (u 15))))
                (call simd_shuffle iq4_lut (call ushort (bit-and (shr w4 (u 24)) (u 15)))))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst d_hi))
            (*
              dl
              (call
                half4
                (call simd_shuffle iq4_lut (call ushort (bit-and (shr w4 (u 4)) (u 15))))
                (call simd_shuffle iq4_lut (call ushort (bit-and (shr w4 (u 12)) (u 15))))
                (call simd_shuffle iq4_lut (call ushort (bit-and (shr w4 (u 20)) (u 15))))
                (call simd_shuffle iq4_lut (call ushort (shr w4 (u 28))))))))
        ((call-stmt ws128_dec_k32_bt mat dt grow maxr kb n_k32 lrow q dst))))))
