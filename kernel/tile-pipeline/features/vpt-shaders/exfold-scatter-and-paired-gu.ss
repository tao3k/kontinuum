;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (exfold-scatter-and-paired-gu) (ZERO raw MSL strings).

(export emit-vpt-exfold-scatter-and-paired-gu-ast)

(def (emit-vpt-exfold-scatter-and-paired-gu-ast)
  '(
    (kernel kont_msl_vpt_par_coalesce_exfold_emit (((const device kont_gpu_exfold_entry_t *) exfold_tbl (buffer 0))
  ((device atomic_uint *) g_counts (buffer 1))
  ((device atomic_uint *) g_prot_cnts (buffer 2))
  ((device atomic_uint *) g_cursors (buffer 3))
  ((device ushort *) g_fold_dst (buffer 4))
  ((device half *) g_fold_scale (buffer 5))
  ((device kont_vpt_group_desc_t *) groups_out (buffer 6))
  ((device uint *) indirect_out (buffer 7))
  ((device kont_vpt_moe_params_t *) params_out (buffer 8))
  ((constant kont_vpt_epistemic_coalesce_params_t &) p (buffer 9))
  ((const device uint *) slc_hot_mask (buffer 10))
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (tg-array atomic_uint counts 512)
      (tg-array uint prot_counts 512)
      (tg-array atomic_uint fold_fanin 512)
      (tg-array uint offsets 512)
      (tg-array uint sg_sums 16)
      (tg-array uint bkt_ng 7)
      (decl uint E (field p n_experts))
      (decl uint B (field p batch_tokens))
      (decl uint K (field p top_k))
      (for (decl uint e tid) (< e E) (+= e (u 256))
        (decl uint c (call atomic_load_explicit (addr (ref g_counts e)) memory_order_relaxed))
        (decl uint pc (call atomic_load_explicit (addr (ref g_prot_cnts e)) memory_order_relaxed))
        (call-stmt atomic_store_explicit (addr (ref counts e)) c memory_order_relaxed)
        (set! (ref prot_counts e) pc)
        (call-stmt atomic_store_explicit (addr (ref fold_fanin e)) (u 0) memory_order_relaxed)
        (call-stmt atomic_store_explicit (addr (ref g_counts e)) (u 0) memory_order_relaxed)
        (call-stmt atomic_store_explicit (addr (ref g_prot_cnts e)) (u 0) memory_order_relaxed)
        (set! (ref g_fold_dst e) (call ushort e))
        (set! (ref g_fold_scale e) (call half (half 1.0))))
      (tg-barrier)
      (if (and
  (and
    (and
      (and
        (and (!= (field p has_exfold) (u 0)) (> (field p tau_fold_bps) (u 0)))
        (<= (field p tau_fold_bps) (u 10000)))
      (> (field p cold_tail_max) (u 0)))
    (> (field p min_hot_tokens) (field p cold_tail_max)))
  (> (field p max_fold_fanin) (u 0)))
        ((for (decl uint e tid) (< e E) (+= e (u 256))
  (decl uint c (call atomic_load_explicit (addr (ref counts e)) memory_order_relaxed))
  (decl uint pc (ref prot_counts e))
  (if (and (and (> c (u 0)) (<= c (field p cold_tail_max))) (== pc (u 0)))
    ((decl kont_gpu_exfold_entry_t ef (ref exfold_tbl e))
      (decl uint dst (call uint (field ef target_expert)))
      (decl bool has_tgt (!= (bit-and (field ef flags) (u 2)) (u 0)))
      (if (and
  (and (and has_tgt (< dst E)) (!= dst e))
  (< (call uint (field ef loss_bps)) (field p tau_fold_bps)))
        ((decl uint dc (call atomic_load_explicit (addr (ref counts dst)) memory_order_relaxed))
          (if (>= dc (field p min_hot_tokens))
            ((decl uint prev_fi (call atomic_fetch_add_explicit (addr (ref fold_fanin dst)) (u 1) memory_order_relaxed))
              (if (< prev_fi (field p max_fold_fanin))
                ((set! (ref g_fold_dst e) (call ushort dst))
                  (set! (ref g_fold_scale e) (field ef scale_h))
                  (call-stmt atomic_store_explicit (addr (ref counts e)) (u 0) memory_order_relaxed)
                  (call-stmt atomic_fetch_add_explicit (addr (ref counts dst)) c memory_order_relaxed))))))))))
          (tg-barrier)))
      (decl uint base_acc (u 0))
      (for (decl uint chunk (u 0)) (< chunk E) (+= chunk (u 256))
        (decl uint e (+ chunk tid))
        (decl
          uint
          c
          (?: (< e E) (call atomic_load_explicit (addr (ref counts e)) memory_order_relaxed) (u 0)))
        (decl uint p_lane (call simd_prefix_exclusive_sum c))
        (decl uint sg_tot (call simd_sum c))
        (if (== lane (u 0)) ((set! (ref sg_sums sg) sg_tot)))
        (tg-barrier)
        (decl uint sg_off (u 0))
        (for (decl uint i (u 0)) (< i sg) (++ i)
          (+= sg_off (ref sg_sums i)))
        (if (< e E)
          ((decl uint off (+ (+ base_acc sg_off) p_lane))
            (set! (ref offsets e) off)
            (call-stmt atomic_store_explicit (addr (ref g_cursors e)) off memory_order_relaxed)))
        (decl uint chunk_tot (u 0))
        (for (decl uint i (u 0)) (< i (u 8)) (++ i)
          (+= chunk_tot (ref sg_sums i)))
        (+= base_acc chunk_tot)
        (tg-barrier))
      (if (== tid (u 0))
        ((decl
  uint
  nb
  (?: (and (>= (field p n_buckets) (u 5)) (<= (field p n_buckets) (u 7))) (field p n_buckets) (u 6)))
          (for (decl uint b (u 0)) (< b (u 7)) (++ b)
            (set! (ref bkt_ng b) (u 0)))
          (decl uint n_passes (?: (!= (field p use_serpentine_slc) (u 0)) (u 2) (u 1)))
          (decl uint par_bit (bit-and (field p wave_parity) (u 1)))
          (for (decl uint pass (u 0)) (< pass n_passes) (++ pass)
            (for (decl uint e (u 0)) (< e E) (++ e)
              (if (== n_passes (u 2))
                ((decl uint is_hot (bit-and (shr (ref slc_hot_mask (shr e (u 5))) (bit-and e (u 31))) (u 1)))
                  (if (!= (bit-xor is_hot par_bit) pass) ((continue)))))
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
                        (?:
                          (<= take (u 32))
                          (u 3)
                          (?:
                            (or (<= take (u 64)) (<= nb (u 5)))
                            (u 4)
                            (?: (or (<= take (u 128)) (< nb (u 7))) (u 5) (u 6))))))))
                (decl uint gi (ref bkt_ng bkt))
                (decl uint max_gi (?: (and (== bkt (u 4)) (== nb (u 5))) (u 1536) (u 512)))
                (if (< gi max_gi)
                  ((decl kont_vpt_group_desc_t gd (init-list e off take (u 0)))
                    (set! (ref groups_out (+ (* bkt (u 512)) gi)) gd)
                    (set! (ref bkt_ng bkt) (+ gi (u 1)))))
                (+= off take)
                (-= rem take))))
          (for (decl uint b (u 0)) (< b (u 7)) (++ b)
            (decl uint ng (?: (< b nb) (ref bkt_ng b) (u 0)))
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
            (set! (ref params_out b) mp)))))
    (kernel kont_msl_vpt_par_coalesce_scatter (((device uint *) out_ids (buffer 0))
  ((device float *) out_wts (buffer 1))
  ((device atomic_uint *) g_cursors (buffer 2))
  ((const device ushort *) g_fold_dst (buffer 3))
  ((const device half *) g_fold_scale (buffer 4))
  ((device uint *) sorted_tok_out (buffer 5))
  ((device uint *) sorted_bk_out (buffer 6))
  ((constant kont_vpt_epistemic_coalesce_params_t &) p (buffer 7))
  (uint tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup))
      (decl uint pairs (* (field p batch_tokens) (field p top_k)))
      (decl uint s (+ (* tgid (u 256)) tid))
      (if (>= s pairs) ((return)))
      (decl uint e (ref out_ids s))
      (if (< e (field p n_experts))
        ((if (!= (field p has_exfold) (u 0))
  ((decl uint d (call uint (ref g_fold_dst e)))
    (if (!= d e)
      ((set! (ref out_ids s) d) (*= (ref out_wts s) (call float (ref g_fold_scale e))) (set! e d)))))
          (decl
            uint
            dst
            (call atomic_fetch_add_explicit (addr (ref g_cursors e)) (u 1) memory_order_relaxed))
          (set! (ref sorted_tok_out dst) (/ s (field p top_k)))
          (set! (ref sorted_bk_out dst) s))))
    (inline-fn void dec_vpt_k64_paired (((const device uchar *) mat)
  (uint dt)
  (uint grow)
  (uint maxr)
  (uint kp)
  (uint n_k64)
  (uint lrow)
  (uint wq)
  ((threadgroup half *) dst))
      (decl uint d0 (+ (* lrow (u 64)) (* wq (u 4))))
      (if (>= grow maxr)
        ((set! (deref-cast (threadgroup half4 *) (+ dst d0)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 16))) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 32))) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 48))) (call half4 (half 0.0)))
          (return)))
      (if (== dt (u 3))
        ((decl uint sb_idx (shr kp (u 2)))
          (decl uint pis (bit-and kp (u 3)))
          (decl uint ib0 (shl pis (u 1)))
          (decl uint ib1 (+ ib0 (u 1)))
          (decl uint n_sb (shr n_k64 (u 2)))
          (decl
            (const device uchar *)
            sb
            (+ mat (* (+ (* (call ulong grow) (call ulong n_sb)) (call ulong sb_idx)) (ul 144))))
          (decl uint hdr (deref-cast (const device uint *) sb))
          (decl float df (call float (call-t as_type (half) (call ushort (bit-and hdr (u 65535))))))
          (decl float dm (call float (call-t as_type (half) (call ushort (shr hdr (u 16))))))
          (decl (const device uchar *) sc (+ sb (u 4)))
          (decl uint sc0)
          (decl uint m0s)
          (decl uint sc1)
          (decl uint m1s)
          (if (< pis (u 2))
            ((set! sc0 (bit-and (ref sc ib0) (u 63)))
              (set! m0s (bit-and (ref sc (+ ib0 (u 4))) (u 63)))
              (set! sc1 (bit-and (ref sc ib1) (u 63)))
              (set! m1s (bit-and (ref sc (+ ib1 (u 4))) (u 63))))
            ((set! sc0 (bit-or (bit-and (ref sc (+ ib0 (u 4))) (u 15)) (shl (shr (ref sc (- ib0 (u 4))) (u 6)) (u 4))))
              (set! m0s (bit-or (shr (ref sc (+ ib0 (u 4))) (u 4)) (shl (shr (ref sc ib0) (u 6)) (u 4))))
              (set!
                sc1
                (bit-or
                  (bit-and (ref sc (+ ib1 (u 4))) (u 15))
                  (shl (shr (ref sc (- ib1 (u 4))) (u 6)) (u 4))))
              (set! m1s (bit-or (shr (ref sc (+ ib1 (u 4))) (u 4)) (shl (shr (ref sc ib1) (u 6)) (u 4))))))
          (decl half dl0 (call half (* df (call float sc0))))
          (decl half nm0 (call half (* (neg dm) (call float m0s))))
          (decl half dl1 (call half (* df (call float sc1))))
          (decl half nm1 (call half (* (neg dm) (call float m1s))))
          (decl (const device uchar *) qc (+ (+ sb (u 16)) (* pis (u 32))))
          (decl uint wl (deref-cast (const device uint *) (+ qc (* wq (u 4)))))
          (decl uint wh (deref-cast (const device uint *) (+ (+ qc (u 16)) (* wq (u 4)))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst d0))
            (fma (call half4 dl0) (call sw8_u4_to_q4k wl (u 0)) (call half4 nm0)))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 16)))
            (fma (call half4 dl0) (call sw8_u4_to_q4k wh (u 0)) (call half4 nm0)))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 32)))
            (fma (call half4 dl1) (call sw8_u4_to_q4k wl (u 4)) (call half4 nm1)))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 48)))
            (fma (call half4 dl1) (call sw8_u4_to_q4k wh (u 4)) (call half4 nm1))))
        ((if (== dt (u 1))
  ((decl uint blk0 (shl kp (u 1)))
    (decl uint n_blks (shl n_k64 (u 1)))
    (decl
      (const device uchar *)
      b0
      (+ mat (* (+ (* (call ulong grow) (call ulong n_blks)) (call ulong blk0)) (ul 10))))
    (decl (const device uchar *) b1 (+ b0 (u 10)))
    (decl
      half
      s0
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref b0 (int 0))) (shl (call ushort (ref b0 (int 1))) (u 8))))))
    (decl
      half
      s1
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref b1 (int 0))) (shl (call ushort (ref b1 (int 1))) (u 8))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst d0))
      (* s0 (call sw8_u4_to_q2h (call uint (ref b0 (+ (u 2) wq))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 16)))
      (* s0 (call sw8_u4_to_q2h (call uint (ref b0 (+ (u 6) wq))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 32)))
      (* s1 (call sw8_u4_to_q2h (call uint (ref b1 (+ (u 2) wq))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 48)))
      (* s1 (call sw8_u4_to_q2h (call uint (ref b1 (+ (u 6) wq)))))))
  ((if (== dt (u 2))
  ((decl uint sb_idx (shr kp (u 2)))
    (decl uint pis (bit-and kp (u 3)))
    (decl uint ib0 (shl pis (u 1)))
    (decl uint n_sb (shr n_k64 (u 2)))
    (decl
      (const device uchar *)
      sb
      (+ mat (* (+ (* (call ulong grow) (call ulong n_sb)) (call ulong sb_idx)) (ul 136))))
    (decl uint hdr (deref-cast (const device uint *) sb))
    (decl float df (call float (call-t as_type (half) (call ushort (bit-and hdr (u 65535))))))
    (decl ushort sh (call ushort (shr hdr (u 16))))
    (decl uchar sl (ref sb (+ (u 4) pis)))
    (decl uint sh_shift (shl pis (u 2)))
    (decl int ls0 (call int (bit-or (bit-and sl (u 15)) (shl (bit-and (shr sh sh_shift) (u 3)) (u 4)))))
    (decl
      int
      ls1
      (call int (bit-or (shr sl (u 4)) (shl (bit-and (shr sh (+ sh_shift (u 2))) (u 3)) (u 4)))))
    (decl half dl0 (call half (* df (call float (- ls0 (int 32))))))
    (decl half dl1 (call half (* df (call float (- ls1 (int 32))))))
    (decl (const device uchar *) qs0 (+ (+ (+ sb (u 8)) (* ib0 (u 16))) (* wq (u 4))))
    (decl uint w0 (deref-cast (const device uint *) qs0))
    (decl uint w1 (deref-cast (const device uint *) (+ qs0 (u 16))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst d0))
      (*
        dl0
        (call
          half4
          (ref kKontIq4NlHalf (bit-and w0 (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w0 (u 8)) (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w0 (u 16)) (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w0 (u 24)) (u 15))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 16)))
      (*
        dl0
        (call
          half4
          (ref kKontIq4NlHalf (bit-and (shr w0 (u 4)) (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w0 (u 12)) (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w0 (u 20)) (u 15)))
          (ref kKontIq4NlHalf (shr w0 (u 28))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 32)))
      (*
        dl1
        (call
          half4
          (ref kKontIq4NlHalf (bit-and w1 (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w1 (u 8)) (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w1 (u 16)) (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w1 (u 24)) (u 15))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 48)))
      (*
        dl1
        (call
          half4
          (ref kKontIq4NlHalf (bit-and (shr w1 (u 4)) (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w1 (u 12)) (u 15)))
          (ref kKontIq4NlHalf (bit-and (shr w1 (u 20)) (u 15)))
          (ref kKontIq4NlHalf (shr w1 (u 28)))))))
  ((decl uint blk0 (shl kp (u 1)))
    (decl uint n_blks (shl n_k64 (u 1)))
    (decl
      (const device ushort *)
      b0
      (cast
        (const device ushort *)
        (+ mat (* (+ (* (call ulong grow) (call ulong n_blks)) (call ulong blk0)) (ul 18)))))
    (decl (const device ushort *) b1 (+ b0 (u 9)))
    (decl half s0 (call-t as_type (half) (ref b0 (int 0))))
    (decl half s1 (call-t as_type (half) (ref b1 (int 0))))
    (decl
      uint
      w0
      (bit-or
        (call uint (ref b0 (+ (u 1) (* wq (u 2)))))
        (shl (call uint (ref b0 (+ (u 2) (* wq (u 2))))) (u 16))))
    (decl
      uint
      w1
      (bit-or
        (call uint (ref b1 (+ (u 1) (* wq (u 2)))))
        (shl (call uint (ref b1 (+ (u 2) (* wq (u 2))))) (u 16))))
    (set! (deref-cast (threadgroup half4 *) (+ dst d0)) (* s0 (call sw8_u4_to_q4_lo w0)))
    (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 16))) (* s0 (call sw8_u4_to_q4_hi w0)))
    (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 32))) (* s1 (call sw8_u4_to_q4_lo w1)))
    (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 48))) (* s1 (call sw8_u4_to_q4_hi w1)))))
    ))
          )))
    (inline-fn void dec_sh_k64_paired (((const device uchar *) mat)
  (uint dt)
  (uint grow)
  (uint maxr)
  (uint kp)
  (uint n_k64)
  (uint lrow)
  (uint wq)
  ((threadgroup half *) dst))
      (decl uint d0 (+ (* lrow (u 64)) (* wq (u 4))))
      (if (>= grow maxr)
        ((set! (deref-cast (threadgroup half4 *) (+ dst d0)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 16))) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 32))) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 48))) (call half4 (half 0.0)))
          (return)))
      (if (== dt (u 4))
        ((decl uint blk0 (shl kp (u 1)))
          (decl uint n_blks (shl n_k64 (u 1)))
          (decl
            (const device uchar *)
            b0
            (+ mat (* (+ (* (call ulong grow) (call ulong n_blks)) (call ulong blk0)) (ul 34))))
          (decl (const device uchar *) b1 (+ b0 (u 34)))
          (decl half s0 (call-t as_type (half) (deref-cast (const device ushort *) b0)))
          (decl half s1 (call-t as_type (half) (deref-cast (const device ushort *) b1)))
          (decl packed_char4 c0a (deref-cast (const device packed_char4 *) (+ (+ b0 (u 2)) (* wq (u 8)))))
          (decl packed_char4 c0b (deref-cast (const device packed_char4 *) (+ (+ b0 (u 6)) (* wq (u 8)))))
          (decl packed_char4 c1a (deref-cast (const device packed_char4 *) (+ (+ b1 (u 2)) (* wq (u 8)))))
          (decl packed_char4 c1b (deref-cast (const device packed_char4 *) (+ (+ b1 (u 6)) (* wq (u 8)))))
          (decl uint off (+ (* lrow (u 64)) (* wq (u 8))))
          (set! (deref-cast (threadgroup half4 *) (+ dst off)) (* s0 (call half4 c0a)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst off) (u 4))) (* s0 (call half4 c0b)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst off) (u 32))) (* s1 (call half4 c1a)))
          (set! (deref-cast (threadgroup half4 *) (+ (+ dst off) (u 36))) (* s1 (call half4 c1b))))
        ((if (== dt (u 1))
  ((decl uint blk0 (shl kp (u 1)))
    (decl uint n_blks (shl n_k64 (u 1)))
    (decl
      (const device uchar *)
      b0
      (+ mat (* (+ (* (call ulong grow) (call ulong n_blks)) (call ulong blk0)) (ul 10))))
    (decl (const device uchar *) b1 (+ b0 (u 10)))
    (decl
      half
      s0
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref b0 (int 0))) (shl (call ushort (ref b0 (int 1))) (u 8))))))
    (decl
      half
      s1
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref b1 (int 0))) (shl (call ushort (ref b1 (int 1))) (u 8))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst d0))
      (* s0 (call sw8_u4_to_q2h (call uint (ref b0 (+ (u 2) wq))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 16)))
      (* s0 (call sw8_u4_to_q2h (call uint (ref b0 (+ (u 6) wq))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 32)))
      (* s1 (call sw8_u4_to_q2h (call uint (ref b1 (+ (u 2) wq))))))
    (set!
      (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 48)))
      (* s1 (call sw8_u4_to_q2h (call uint (ref b1 (+ (u 6) wq)))))))
  ((decl uint blk0 (shl kp (u 1)))
    (decl uint n_blks (shl n_k64 (u 1)))
    (decl
      (const device ushort *)
      b0
      (cast
        (const device ushort *)
        (+ mat (* (+ (* (call ulong grow) (call ulong n_blks)) (call ulong blk0)) (ul 18)))))
    (decl (const device ushort *) b1 (+ b0 (u 9)))
    (decl half s0 (call-t as_type (half) (ref b0 (int 0))))
    (decl half s1 (call-t as_type (half) (ref b1 (int 0))))
    (decl
      uint
      w0
      (bit-or
        (call uint (ref b0 (+ (u 1) (* wq (u 2)))))
        (shl (call uint (ref b0 (+ (u 2) (* wq (u 2))))) (u 16))))
    (decl
      uint
      w1
      (bit-or
        (call uint (ref b1 (+ (u 1) (* wq (u 2)))))
        (shl (call uint (ref b1 (+ (u 2) (* wq (u 2))))) (u 16))))
    (set! (deref-cast (threadgroup half4 *) (+ dst d0)) (* s0 (call sw8_u4_to_q4_lo w0)))
    (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 16))) (* s0 (call sw8_u4_to_q4_hi w0)))
    (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 32))) (* s1 (call sw8_u4_to_q4_lo w1)))
    (set! (deref-cast (threadgroup half4 *) (+ (+ dst d0) (u 48))) (* s1 (call sw8_u4_to_q4_hi w1)))))
          )))
    (kernel kont_msl_vpt_zerospill_paired_gu_h (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device half *) X_in_h (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_tok (buffer 3))
  ((const device uint *) sorted_bk (buffer 4))
  ((device half *) mid (buffer 5))
  ((constant kont_vpt_moe_params_t &) p (buffer 6))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup))
      (decl uint gidx (field tgid y))
      (decl uint rb (* (field tgid x) (u 32)))
      (if (or (>= gidx (field p n_groups)) (>= rb (field p ffn_dim))) ((return)))
      (decl kont_vpt_group_desc_t grp (ref groups gidx))
      (decl uint cnt (field grp count))
      (decl uint boff (field grp offset))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field grp expert_id))))
      (decl
        uint
        dt_g
        (?: (< kVptSpecDtype0 (u 255)) kVptSpecDtype0 (bit-and (field pte dtype_flags) (u 255))))
      (decl
        uint
        dt_u
        (?:
          (< kVptSpecDtype1 (u 255))
          kVptSpecDtype1
          (bit-and (shr (field pte dtype_flags) (u 8)) (u 255))))
      (decl uint n_k64 (shr (field p hidden_dim) (u 6)))
      (tg-array float4 x_raw 512)
      (tg-array float4 wg_raw 256)
      (tg-array float4 wu_raw 256)
      (decl (threadgroup half *) x_sh (cast (threadgroup half *) x_raw))
      (decl (threadgroup half *) wg_sh (cast (threadgroup half *) wg_raw))
      (decl (threadgroup half *) wu_sh (cast (threadgroup half *) wu_raw))
      (decl uint sm (shr sg (u 1)))
      (decl uint sn (bit-and sg (u 1)))
      (decl uint m0 (* sm (u 16)))
      (decl uint n0 (* sn (u 16)))
      (decl uint n1 (+ n0 (u 8)))
      (decl simdgroup_half8x8 g00 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g01 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g10 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g11 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u00 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u01 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u10 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u11 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl uint xr0 (shr tid (u 4)))
      (decl uint xc4 (shl (bit-and tid (u 15)) (u 2)))
      (decl uint is_up (shr tid (u 7)))
      (decl uint t128 (bit-and tid (u 127)))
      (decl uint lr (shr t128 (u 2)))
      (decl uint wq (bit-and t128 (u 3)))
      (decl (const device uchar *) wptr (?: (== is_up (u 0)) (field pte gate_ptr) (field pte up_ptr)))
      (decl uint dt_w (?: (== is_up (u 0)) dt_g dt_u))
      (decl (threadgroup half *) wdst (?: (== is_up (u 0)) wg_sh wu_sh))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint ko (shl kp (u 6)))
        (pragma-unroll)
        (for (decl uint s (u 0)) (< s (u 4)) (++ s)
          (decl uint rr (+ (* s (u 16)) xr0))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ x_sh (* rr (u 64))) xc4))
            (?:
              (< rr cnt)
              (deref-cast
                (const device half4 *)
                (+
                  (+
                    (+
                      X_in_h
                      (* (call ulong (ref sorted_tok (+ boff rr))) (call ulong (field p hidden_dim))))
                    ko)
                  xc4))
              (call half4 (half 0.0)))))
        (call-stmt dec_vpt_k64_paired wptr dt_w (+ rb lr) (field p ffn_dim) kp n_k64 lr wq wdst)
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (decl simdgroup_half8x8 a0)
          (decl simdgroup_half8x8 a1)
          (decl simdgroup_half8x8 bg0)
          (decl simdgroup_half8x8 bg1)
          (decl simdgroup_half8x8 bu0)
          (decl simdgroup_half8x8 bu1)
          (call-stmt simdgroup_load a0 x_sh (int 64) (call ulong2 kk (+ m0 (int 0))) false)
          (call-stmt simdgroup_load a1 x_sh (int 64) (call ulong2 kk (+ m0 (int 8))) false)
          (call-stmt simdgroup_load bg0 wg_sh (int 64) (call ulong2 kk n0) true)
          (call-stmt simdgroup_load bg1 wg_sh (int 64) (call ulong2 kk n1) true)
          (call-stmt simdgroup_multiply_accumulate g00 a0 bg0 g00)
          (call-stmt simdgroup_multiply_accumulate g01 a0 bg1 g01)
          (call-stmt simdgroup_multiply_accumulate g10 a1 bg0 g10)
          (call-stmt simdgroup_multiply_accumulate g11 a1 bg1 g11)
          (call-stmt simdgroup_load bu0 wu_sh (int 64) (call ulong2 kk n0) true)
          (call-stmt simdgroup_load bu1 wu_sh (int 64) (call ulong2 kk n1) true)
          (call-stmt simdgroup_multiply_accumulate u00 a0 bu0 u00)
          (call-stmt simdgroup_multiply_accumulate u01 a0 bu1 u01)
          (call-stmt simdgroup_multiply_accumulate u10 a1 bu0 u10)
          (call-stmt simdgroup_multiply_accumulate u11 a1 bu1 u11))
        (tg-barrier))
      (decl (threadgroup half *) uh (?: (== sn (u 0)) wg_sh wu_sh))
      (call-stmt simdgroup_store g00 (+ x_sh (* (+ (* sg (u 4)) (int 0)) (int 64))) (int 8) (int 0) false)
      (call-stmt simdgroup_store g01 (+ x_sh (* (+ (* sg (u 4)) (int 1)) (int 64))) (int 8) (int 0) false)
      (call-stmt simdgroup_store g10 (+ x_sh (* (+ (* sg (u 4)) (int 2)) (int 64))) (int 8) (int 0) false)
      (call-stmt simdgroup_store g11 (+ x_sh (* (+ (* sg (u 4)) (int 3)) (int 64))) (int 8) (int 0) false)
      (call-stmt simdgroup_store u00 (+ uh (* (+ (* sm (u 4)) (int 0)) (int 64))) (int 8) (int 0) false)
      (call-stmt simdgroup_store u01 (+ uh (* (+ (* sm (u 4)) (int 1)) (int 64))) (int 8) (int 0) false)
      (call-stmt simdgroup_store u10 (+ uh (* (+ (* sm (u 4)) (int 2)) (int 64))) (int 8) (int 0) false)
      (call-stmt simdgroup_store u11 (+ uh (* (+ (* sm (u 4)) (int 3)) (int 64))) (int 8) (int 0) false)
      (tg-barrier)
      (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
        (decl uint elem (shl (+ tid (* pass (u 256))) (u 2)))
        (decl uint sgi (shr elem (u 8)))
        (decl uint blk (bit-and (shr elem (u 6)) (u 3)))
        (decl uint rem (bit-and elem (u 63)))
        (decl uint smi (shr sgi (u 1)))
        (decl uint sni (bit-and sgi (u 1)))
        (decl uint ti (+ (+ (* smi (u 16)) (* (shr blk (u 1)) (u 8))) (shr rem (u 3))))
        (decl uint orow (+ (+ (+ rb (* sni (u 16))) (* (bit-and blk (u 1)) (u 8))) (bit-and rem (u 7))))
        (if (and (< ti cnt) (< orow (field p ffn_dim)))
          ((decl float4 gv (call float4 (deref-cast (threadgroup half4 *) (+ x_sh elem))))
            (decl uint uoff (+ (* (+ (* smi (u 4)) blk) (u 64)) rem))
            (decl
              float4
              uv
              (call
                float4
                (?:
                  (== sni (u 0))
                  (deref-cast (threadgroup half4 *) (+ wg_sh uoff))
                  (deref-cast (threadgroup half4 *) (+ wu_sh uoff)))))
            (set!
              (deref-cast
                (device half4 *)
                (+ (+ mid (* (call ulong (ref sorted_bk (+ boff ti))) (call ulong (field p ffn_dim)))) orow))
              (call half4 (call apply_moe_act4 gv uv (field p act_kind))))))))))
