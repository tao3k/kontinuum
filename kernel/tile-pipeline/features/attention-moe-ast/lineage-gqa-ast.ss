;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Zero-Spill Single-Pass Lineage-Clustered
;;; 0-ULP Split-8 Flash-GQA Metal Kernels (`kernel/tile-pipeline/features/attention-moe-ast/lineage-gqa-ast.ss`):
;;;   Replaces `csrc/backends/metal/shaders_lineage_gqa.h` (274L) with a single
;;;   parametric Scheme `gpu-dsl-unit` emitter covering all 8 kernels:
;;;     - `kont_msl_flash_gqa_lineage_cow{8,4}_d{128,64}`
;;;     - `kont_msl_flash_gqa_lineage_q8_cow{8,4}_d{128,64}`
;;;
;;; Reuses shared inline helper builders from `flash-gqa-ast.ss`.
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/attn-core-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/flash-gqa-ast)

(export stage-msl-lineage-gqa)

(def (%lg-finalize (op : :string) (fn-name : :string) (dim : :fixnum) helpers params body)
  => staged-msl-kernel
  (let ((cst (gpu-dsl-unit msl #f
               (include <metal_stdlib>)
               (using metal)
               ,@helpers
               (kernel ,fn-name ,params ,@body))))
    (c-tree-validate! cst)
    (let* ((sram (c-tree-static-sram-bytes cst))
           (src  (c-tree->string cst))
           (dig  (number->string (msl-string-fnv64 src) 16)))
      (when (fx> sram 32768)
        (error "MSL kernel exceeds 32 KiB static threadgroup SRAM" fn-name sram))
      (make-staged-msl-kernel
        op fn-name dim sram dig
        (string-append fn-name "-" dig)
        src (list 'c-unit cst) #t))))

(def (%lg-q-load-stmts (d : :fixnum) (n-d8 : :fixnum) (s-stride : :fixnum)
                       (d4-shift : :fixnum) (q-passes : :fixnum))
  (let* ((d4      (fxarithmetic-shift-right d 2))
         (d4-mask (fx- d4 1))
         (q-lim   (fx* 8 d4)))
    (gpu-dsl-stmts #f
      (for (decl uint pass 0) (< pass (u ,q-passes)) (++ pass)
        (decl uint sg_lo (* pass 4))
        (when (and (>= sg sg_lo) (< sg (+ sg_lo 4)))
          (decl uint local (- sg sg_lo))
          (decl (threadgroup float*) dst_tile (?: (< local 2) (addr (ref2 sK 0 0)) (addr (ref2 sV 0 0))))
          (decl uint row_off (* (bit-and local 1) 8))
          (for (decl uint idx lane) (< idx (u ,q-lim)) (+= idx 32)
            (decl uint r (shr idx (u ,d4-shift)))
            (decl uint c (shl (bit-and idx (u ,d4-mask)) 2))
            (set! (deref-cast (threadgroup float4*) (+ dst_tile (* (+ row_off r) (u ,s-stride)) c))
                  (?: (and valid_sg (< r kv_mul))
                      (deref-cast (device const float4*) (+ Q (* (call ulong b_orig) (call ulong (field p H)))
                                                            (* (call ulong (+ h0 r)) (ul ,d)) (call ulong c)))
                      (call float4 0.0))))
          (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
          (unroll-for di ,n-d8
            (call-stmt simdgroup_load (ref q_reg di) (+ dst_tile (* row_off (u ,s-stride)) (shl di 3)) (u ,s-stride))))
        (when (and (== (+ pass 1) (u ,q-passes)) (== lane 0) (>= split sh_blks))
          (decl bool act (and valid_sg (<= (shl split 4) pos_sg)))
          (set! (ref sBids sg) (?: act (ref page_table (+ (* (call ulong b_orig) (call ulong (field p max_blocks_per_seq))) (call ulong split))) (int -1))))
        (tg-barrier)))))

(def (%lg-phase1-loop (is-q8? : :boolean) (d : :fixnum) (n-d8 : :fixnum)
                      (s-stride : :fixnum) (nt : :fixnum))
  (let ((load-fn   (flash-load-fn-sym is-q8? d nt))
        (attend-fn (flash-attend-fn-sym n-d8 s-stride)))
    (c-for #f
      (gpu-dsl-expr #f (< blk_idx sh_blks))
      (c-assign "+=" (c-ident 'blk_idx) (c-number "8u"))
      (gpu-dsl-stmts #f
        (decl int bid (ref page_table (+ rep_pt_base (call ulong blk_idx))))
        (decl ulong blk_base (+ (* (call ulong bid) (call ulong (field p block_stride_elems)))
                                (* (call ulong (field p layer)) per_layer)))
        (call-stmt ,load-fn slab_bytes blk_base per_slot (field p KV) kvh tid (addr (ref2 sK 0 0)) (addr (ref2 sV 0 0)))
        (tg-barrier)
        (when valid_sg
          (decl uint t_base (shl blk_idx 4))
          (call-stmt ,attend-fn q_reg o_reg rmax rsum (addr (ref2 sK 0 0)) (addr (ref2 sV 0 0))
                     my_row col0 kv_mul (+ t_base 15) t_base score_scale))
        (decl uint nxt (+ blk_idx 8))
        (when (and (>= nxt sh_blks) (<= nxt max_blk) (== lane 0))
          (decl bool nact (and valid_sg (<= (shl nxt 4) pos_sg)))
          (set! (ref sBids sg) (?: nact (ref page_table (+ my_pt_base (call ulong nxt))) (int -1))))
        (tg-barrier)))))

(def (%lg-phase2-loop (is-q8? : :boolean) (d : :fixnum) (n-d8 : :fixnum)
                      (s-stride : :fixnum) (rows-per-tg : :fixnum) (nt : :fixnum))
  (let ((load-fn   (flash-load-fn-sym is-q8? d nt))
        (attend-fn (flash-attend-fn-sym n-d8 s-stride)))
    (c-for #f
      (gpu-dsl-expr #f (<= blk_idx max_blk))
      (c-assign "+=" (c-ident 'blk_idx) (c-number "8u"))
      (gpu-dsl-stmts #f
        (decl uint t_base (shl blk_idx 4))
        (decl bool active_blk (and valid_sg (<= t_base pos_sg)))
        (decl int my_bid (ref sBids sg))
        (decl int first_bid (int -1))
        (decl bool all_same true)
        (for (decl uint s 0) (< s (u ,rows-per-tg)) (++ s)
          (decl int b_s (ref sBids s))
          (when (>= b_s (int 0))
            (if (< first_bid (int 0))
              ((set! first_bid b_s))
              ((when (!= b_s first_bid) (set! all_same false) (break))))))
        (if (and all_same (>= first_bid (int 0)))
          ((decl ulong blk_base (+ (* (call ulong first_bid) (call ulong (field p block_stride_elems)))
                                   (* (call ulong (field p layer)) per_layer)))
           (call-stmt ,load-fn slab_bytes blk_base per_slot (field p KV) kvh tid (addr (ref2 sK 0 0)) (addr (ref2 sV 0 0)))
           (tg-barrier)
           (when active_blk
             (call-stmt ,attend-fn q_reg o_reg rmax rsum (addr (ref2 sK 0 0)) (addr (ref2 sV 0 0))
                        my_row col0 kv_mul pos_sg t_base score_scale)))
          ((for (decl uint u 0) (< u (u ,rows-per-tg)) (++ u)
             (decl int ubid (ref sBids u))
             (when (< ubid (int 0)) (continue))
             (decl bool seen false)
             (for (decl uint prev 0) (< prev u) (++ prev)
               (when (== (ref sBids prev) ubid) (set! seen true) (break)))
             (when seen (continue))
             (decl ulong blk_base (+ (* (call ulong ubid) (call ulong (field p block_stride_elems)))
                                     (* (call ulong (field p layer)) per_layer)))
             (call-stmt ,load-fn slab_bytes blk_base per_slot (field p KV) kvh tid (addr (ref2 sK 0 0)) (addr (ref2 sV 0 0)))
             (tg-barrier)
             (when (and active_blk (== my_bid ubid))
               (call-stmt ,attend-fn q_reg o_reg rmax rsum (addr (ref2 sK 0 0)) (addr (ref2 sV 0 0))
                          my_row col0 kv_mul pos_sg t_base score_scale))
             (tg-barrier))))
        (decl uint nxt (+ blk_idx 8))
        (when (and (<= nxt max_blk) (== lane 0))
          (decl bool nact (and valid_sg (<= (shl nxt 4) pos_sg)))
          (set! (ref sBids sg) (?: nact (ref page_table (+ my_pt_base (call ulong nxt))) (int -1))))
        (tg-barrier)))))

(def (%lg-store-stmts (d : :fixnum) (n-d8 : :fixnum) (s-stride : :fixnum)
                      (d4-shift : :fixnum) (q-passes : :fixnum))
  (let* ((d4      (fxarithmetic-shift-right d 2))
         (d4-mask (fx- d4 1)))
    (gpu-dsl-stmts #f
      (when (and valid_sg (== col0 0) (< my_row kv_mul))
        (decl ulong ms_idx (+ (* (+ (* (call ulong b_orig) (ul 8)) (call ulong split)) (call ulong (field p n_heads)))
                              (call ulong (+ h0 my_row))))
        (set! (ref split_MS ms_idx) (call float2 rmax rsum)))
      (for (decl uint pass 0) (< pass (u ,q-passes)) (++ pass)
        (decl uint sg_lo (* pass 4))
        (when (and (>= sg sg_lo) (< sg (+ sg_lo 4)))
          (decl uint local (- sg sg_lo))
          (decl (threadgroup float*) dst_tile (?: (< local 2) (addr (ref2 sK 0 0)) (addr (ref2 sV 0 0))))
          (decl uint row_off (* (bit-and local 1) 8))
          (unroll-for di ,n-d8
            (call-stmt simdgroup_store (ref o_reg di) (+ dst_tile (* row_off (u ,s-stride)) (shl di 3)) (u ,s-stride)))
          (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
          (when valid_sg
            (decl ulong o_base (+ (* (+ (* (call ulong b_orig) (ul 8)) (call ulong split)) (call ulong (field p H)))
                                  (* (call ulong h0) (ul ,d))))
            (for (decl uint idx lane) (< idx (* kv_mul (u ,d4))) (+= idx 32)
              (decl uint r (shr idx (u ,d4-shift)))
              (decl uint c (shl (bit-and idx (u ,d4-mask)) 2))
              (set! (deref-cast (device float4*) (+ split_O o_base (* (call ulong r) (ul ,d)) (call ulong c)))
                    (deref-cast (threadgroup float4*) (+ dst_tile (* (+ row_off r) (u ,s-stride)) c))))))
        (tg-barrier)))))

(def (stage-msl-lineage-gqa (is-q8? : :boolean) (rows-per-tg : :fixnum) (d : :fixnum)) => staged-msl-kernel
  (let* ((n-d8     (fxarithmetic-shift-right d 3))
         (s-stride (fx+ d 4))
         (d4-shift (if (fx= d 128) 5 4))
         (nt       (fx* rows-per-tg 32))
         (q-passes (if (fx<= rows-per-tg 4) 1 2))
         (q8-tag   (if is-q8? "q8_" ""))
         (op       (string-append "flash_gqa_lineage_" q8-tag "cow"
                                  (number->string rows-per-tg) "_d" (number->string d)))
         (fn       (string-append "kont_msl_" op))
         (slab-ty  (if is-q8? '(device const uchar*) '(device const half*)))
         (per-slot (if is-q8?
                     (gpu-dsl-expr #f (call ulong (+ (* 2 (field p KV)) (* 4 (shr (field p KV) 5)))))
                     (gpu-dsl-expr #f (* (ul 2) (call ulong (field p KV)))))))
    (%lg-finalize op fn d
      (list +rope-scatter-params-cst+
            (make-flash-attend-slab-inline n-d8 s-stride)
            (make-flash-load-slab-inline is-q8? d s-stride d4-shift nt))
      `(((device const float*) Q (buffer 0))
        (,slab-ty slab_mem (buffer 1))
        ((device const int*) page_table (buffer 2))
        ((device const uint*) positions (buffer 3))
        ((device const uint*) lineage_rows (buffer 4))
        ((device const uint*) tg_shared_blks (buffer 5))
        ((device float*) split_O (buffer 6))
        ((device float2*) split_MS (buffer 7))
        ((constant RopeScatterParams&) p (buffer 8))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (tg-array2 float sK 16 ,s-stride)
        (tg-array2 float sV 16 ,s-stride)
        (tg-array int sBids ,rows-per-tg)
        (decl (threadgroup uint) sMaxBlk)
        (decl (device const uchar*) slab_bytes (cast (device const uchar*) slab_mem))
        (decl uint kvh (field tgid x))
        (decl uint g_idx (field tgid y))
        (decl uint b0 (* g_idx (u ,rows-per-tg)))
        (decl uint split (field tgid z))
        (when (>= kvh (field p n_kv_heads)) (return))
        (decl uint kv_mul (/ (field p n_heads) (field p n_kv_heads)))
        (decl uint h0 (* kvh kv_mul))
        (decl float score_scale (/ 1.4426950408889634 (sqrtf (call float (u ,d)))))
        (decl ulong per_slot ,per-slot)
        (decl ulong per_layer (* (call ulong (field p tokens_per_block)) per_slot))
        (decl uint raw_b (ref lineage_rows (+ b0 sg)))
        (decl bool valid_sg (< raw_b (field p B)))
        (decl uint b_orig (?: valid_sg raw_b 0))
        (decl uint pos_sg (?: valid_sg (ref positions b_orig) 0))
        (decl uint rep_orig (ref lineage_rows b0))
        (decl uint sh_blks (ref tg_shared_blks g_idx))
        (when (== lane 0)
          (set! (ref sBids sg) (?: valid_sg (call int (shr pos_sg 4)) (int -1))))
        (tg-barrier)
        (when (== tid 0)
          (decl int mb (int -1))
          (for (decl uint s 0) (< s (u ,rows-per-tg)) (++ s)
            (when (> (ref sBids s) mb) (set! mb (ref sBids s))))
          (set! sMaxBlk (?: (< mb (int 0)) 0 (call uint mb))))
        (tg-barrier)
        (decl uint max_blk sMaxBlk)
        (when (> split max_blk)
          (when (and valid_sg (< lane kv_mul))
            (decl ulong ms_idx (+ (* (+ (* (call ulong b_orig) (ul 8)) (call ulong split)) (call ulong (field p n_heads)))
                                  (call ulong (+ h0 lane))))
            (set! (ref split_MS ms_idx) (call float2 (neg FLT_MAX) 0.0)))
          (return))
        (decl uint my_row (bit-or (shr (bit-and lane 16) 2) (shr (bit-and lane 6) 1)))
        (decl uint col0   (bit-or (shr (bit-and lane 8) 1) (shl (bit-and lane 1) 1)))
        (decl float rmax (neg FLT_MAX))
        (decl float rsum 0.0)
        (array-decl simdgroup_float8x8 q_reg ,n-d8)
        (array-decl simdgroup_float8x8 o_reg ,n-d8)
        (unroll-for di ,n-d8
          (set! (ref q_reg di) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
          (set! (ref o_reg di) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
        ,@(%lg-q-load-stmts d n-d8 s-stride d4-shift q-passes)
        (decl ulong rep_pt_base (* (call ulong rep_orig) (call ulong (field p max_blocks_per_seq))))
        (decl ulong my_pt_base  (* (call ulong b_orig) (call ulong (field p max_blocks_per_seq))))
        (decl uint blk_idx split)
        ,(%lg-phase1-loop is-q8? d n-d8 s-stride nt)
        ,(%lg-phase2-loop is-q8? d n-d8 s-stride rows-per-tg nt)
        ,@(%lg-store-stmts d n-d8 s-stride d4-shift q-passes)))))
