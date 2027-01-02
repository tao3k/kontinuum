;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fused Dim-1 × Dim-3 Sparse-MIMO KV-Shared Split-K Stage-2 Metal 3 AST Emitters
;;; (`kernel/tile-pipeline/features/msl-staging/mimo-sparse-topm-ast.ss`).
;;;
;;; Grounded in Lean 4: `SparseMimoStageTwoAndMconeSafety.lean`
;;; (`13` theorems + `[RED-NEG-SM-1..6]`, `0 sorry`, `0 axiom`):
;;;   - `kont_gqa_mimo_sparse_f16_d128`: `Q_PER_TG = 16`, `T_TILE = 16`, `10,508 B` SRAM.
;;;   - `kont_gqa_mimo_sparse_f16_d256`: `Q_PER_TG = 16`, `T_TILE = 16`, `18,700 B` SRAM.
;;;   - `kont_gqa_mimo_sparse_f16_d512`: `Q_PER_TG = 8`,  `T_TILE = 8`,  `18,700 B` SRAM.
;;;   - Reuses `kont_gqa_mimo_f16_reduce` from the unified slot-4 library (SSOT!).
;;;   - Deduplicated union-block streaming across `[b_lo .. b_hi]` (`sh_bits[34]`
;;;     + `sh_ublks[1088]`), strictly disjoint from causal tail `[tail_start .. shared_end)`,
;;;     and threadgroup-uniform `strict_fs` fail-closed fallback into exact double-tile
;;;     MIMO Split-K attention.
;;;
;;; Strictly pure Gerbil Scheme + `:tao3k/kontinuum/kernel/s-tile-lang` AST:
;;; ZERO C/FFI, ZERO raw string shader templates, ZERO CPU K/V readbacks.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/mimo-kv-shared-flash-ast)

(export emit-gqa-mimo-sparse-topm-f16-kernels)

(def (%idx-list n)
  (let lp ((i 0) (acc '()))
    (if (>= i n) (reverse acc) (lp (+ i 1) (cons i acc)))))

(def (%sym prefix idx)
  (string->symbol (string-append prefix (number->string idx))))

(def (%emit-mimo-tile-loop t-tile d4 cs lks q-per-sg start-expr end-sym
                           qA-sym aA-sym qB-sym aB-sym k-sym v-sym)
  `(for (decl uint t0 ,start-expr) (< t0 ,end-sym) (+= t0 (u ,t-tile))
     ,@(apply append (map (lambda (k) (emit-mimo-coop-load-pass k d4 cs end-sym)) lks))
     (tg-barrier)
     (decl uint cnt (call min (u ,t-tile) (- ,end-sym t0)))
     ;; Simdgroup-uniform idle-SG skip (`Thm MF-4/MF-5`): both barriers stay strictly outer!
     (if any_val
       ((for (decl uint j (u 0)) (< j cnt) (+= j (u 1))
          (decl uint t (+ t0 j))
          (decl uint joff (* j (u ,d4)))
          ,@(map (lambda (c)
                   `(decl float4 ,(k-sym c)
                      (call float4 (ref sK (+ (+ joff (u ,(* c 32))) lane)))))
                 cs)
          ,@(map (lambda (c)
                   `(decl float4 ,(v-sym c)
                      (call float4 (ref sV (+ (+ joff (u ,(* c 32))) lane)))))
                 cs)
          ,@(emit-mimo-slot-update "A" cs qA-sym aA-sym k-sym v-sym)
          ,@(if (= q-per-sg 2)
              (emit-mimo-slot-update "B" cs qB-sym aB-sym k-sym v-sym)
              '()))))
     (tg-barrier)))

(def (%emit-mimo-sparse-vec-kernel L name n-f4 q-per-sg t-tile)
  (let* ((D        (* n-f4 128))
         (d4       (* n-f4 32))
         (sh-n     (* t-tile d4))
         (load-k   (quotient t-tile 8))
         (q-per-tg (* 8 q-per-sg))
         (cs       (%idx-list n-f4))
         (lks      (%idx-list load-k))
         (qA-sym   (lambda (c) (%sym "qA" c)))
         (aA-sym   (lambda (c) (%sym "aA" c)))
         (qB-sym   (lambda (c) (%sym "qB" c)))
         (aB-sym   (lambda (c) (%sym "aB" c)))
         (k-sym    (lambda (c) (%sym "tk" c)))
         (v-sym    (lambda (c) (%sym "tv" c)))
         (ro-f32   (.call L .gptr-ro 'float))
         (rw-f32   (.call L .gptr-rw 'float))
         (rw-f2    (.call L .gptr-rw 'float2))
         (ro-f16   (.call L .gptr-ro 'half))
         (ro-u32   (.call L .gptr-ro 'uint))
         (at-u32   (.call L .atomic-u32-ptr)))
    `(kernel ,name
       (,(.call L .buf-arg ro-f32 'Q          0)
        ,(.call L .buf-arg ro-f16 'kv_k       1)
        ,(.call L .buf-arg ro-f16 'kv_v       2)
        ,(.call L .buf-arg rw-f32 'part_o     3)
        ,(.call L .buf-arg rw-f2  'part_ml    4)
        ((device const MgTopmPlan *) tm       (buffer 5))
        ,(.call L .buf-arg rw-f32 'out        6)
        ,(.call L .buf-arg ro-u32 'kept_blks  7)
        ,(.call L .buf-arg at-u32 'stats      8)
        ,(.call L .buf-arg ro-u32 'wave_ctrl  9)
        ,(.call L .const-arg 'uint4 'p0      10)
        ,(.call L .const-arg 'uint4 'p1      11)
        (uint3 tgid3 threadgroup_position_in_grid)
        (uint  tid   thread_index_in_threadgroup)
        (uint  sg    simdgroup_index_in_threadgroup)
        (uint  lane  thread_index_in_simdgroup))
       (decl uint n_q         (field p0 x))
       (decl uint n_kv        (field p0 y))
       (decl uint B           (field p0 z))
       (decl uint P           (field p0 w))
       (decl uint pack_gk     (field p1 x))
       (decl uint gated_q     (shr pack_gk (u 16)))
       (decl uint kept_stride (bit-and pack_gk (u 65535)))
       (decl uint kv_cap      (field p1 y))
       (decl uint swa_w       (field p1 z))
       (decl float scale      (call-t as_type (float) (field p1 w)))
       (decl uint hkv         (field tgid3 x))
       (decl uint q_grp       (field tgid3 y))
       (decl uint p_idx       (field tgid3 z))
       (if (or (>= hkv n_kv) (>= p_idx P)) ((return)))
       (tg-array half4  sK       ,sh-n)
       (tg-array half4  sV       ,sh-n)
       (tg-array uint   sh_bits  34)
       (tg-array ushort sh_ublks 1088)
       (tg-array uint   sh_u_cnt 1)
       (decl uint gsize    (/ n_q n_kv))
       (decl uint n_grp_q  (* gsize B))
       (decl uint q_mult   (?: (!= gated_q (u 0)) (u 2) (u 1)))
       (decl ulong q_stride (* (* (call ulong q_mult) (call ulong n_q)) (ul ,D)))
       ;; `wave_ctrl` matches `super-topm-rewriter.ss`:
       ;; `[0]=seq_len [1]=n_blks [2]=start_blk [3]=track_ok [4]=pos0 [5]=hist_blks`
       (decl uint pos0          (ref wave_ctrl (u 4)))
       (decl uint routed_blocks (?: (> B (u 1)) (ref wave_ctrl (u 5)) (ref wave_ctrl (u 1))))
       (decl uint is_tree       (ptr-field tm is_tree))
       (decl bool cb_mode       (== is_tree (u 2)))
       (decl uint cb_p          (ptr-field tm spine_pos0))
       (decl uint cb_s          (ptr-field tm reserved))
       (decl uint qidx_A        (+ (* q_grp (u ,q-per-tg)) sg))
       ,@(emit-mimo-slot-setup "A" D cs qA-sym aA-sym)
       ,@(if (= q-per-sg 2)
           (cons `(decl uint qidx_B (+ (+ (* q_grp (u ,q-per-tg)) (u 8)) sg))
                 (emit-mimo-slot-setup "B" D cs qB-sym aB-sym))
           '())
       (decl bool any_val ,(if (= q-per-sg 2) '(or val_A val_B) 'val_A))
       (decl uint q_lo     (* q_grp (u ,q-per-tg)))
       (decl uint q_hi     (call min (+ q_lo (u ,(- q-per-tg 1)))
                                     (?: (> n_grp_q (u 0)) (- n_grp_q (u 1)) (u 0))))
       (decl uint b_lo     (/ q_lo gsize))
       (decl uint b_hi     (/ q_hi gsize))
       (decl uint eff_lo
         (?: cb_mode (+ cb_p (u 1))
             (?: (!= is_tree (u 0)) (+ pos0 (u 1)) (+ (+ pos0 b_lo) (u 1)))))
       (decl uint t_min_raw (?: (and (> swa_w (u 0)) (> eff_lo swa_w)) (- eff_lo swa_w) (u 0)))
       (decl uint t_min     (?: (== is_tree (u 1)) (call min t_min_raw pos0) t_min_raw))
       (decl uint shared_end
         (?: cb_mode cb_p
             (?: (!= is_tree (u 0)) (+ pos0 (ptr-field tm n_nodes)) (+ (+ pos0 b_hi) (u 1)))))
       (decl ulong kv_stride (* (call ulong n_kv) (ul ,D)))
       (decl ulong h_off     (* (call ulong hkv) (ul ,D)))
       (decl bool need_mod   (and (> kv_cap (u 0)) (or cb_mode (> shared_end kv_cap))))
       ;; Threadgroup-uniform `all_sparse` gate (`Thm SM-8`, `AdaptiveTauMconeAndSpeculativeSafety`
       ;; `[RED-NEG-AT-5]`): enables M-Cone (`cb_mode`) whenever `B > 1` and `pos0 == cb_p`
       ;; so Stage-1's `wave_ctrl[5] == cb_p >> 5` matches the shared spine exactly, while
       ;; lone trailing `B == 1` M-Cone lanes fail closed into exact MIMO Split-K!
       (decl bool all_sparse
         (and (or (not cb_mode) (and (> B (u 1)) (== pos0 cb_p)))
              (and (== swa_w (u 0))
                   (and (> routed_blocks (u 0))
                        (and (<= routed_blocks (u 1088))
                             (> kept_stride (u 1)))))))
       (if all_sparse
         ((for (decl uint bb b_lo) (<= bb b_hi) (+= bb (u 1))
            (decl uint kc (ref kept_blks (* (+ (* bb n_kv) hkv) kept_stride)))
            (if (or (== kc (u 0)) (> kc routed_blocks))
              ((set! all_sparse false))))))
       (if all_sparse
         ;; ====================================================================
         ;; BRANCH 1: FUSED DIM-1 x DIM-3 SPARSE-MIMO UNION KV-SHARED STREAMING
         ;; (`Thm SM-3..7, SM-9`, `[RED-NEG-SM-2..3]`)
         ;; ====================================================================
         ((if (< tid (u 34)) ((set! (ref sh_bits tid) (u 0))))
          (tg-barrier)
          (if (== tid (u 0))
            ((decl uint uc (u 0))
             (for (decl uint bb b_lo) (<= bb b_hi) (+= bb (u 1))
               (decl uint kb (* (+ (* bb n_kv) hkv) kept_stride))
               (decl uint kc (ref kept_blks kb))
               (for (decl uint m (u 0)) (< m kc) (+= m (u 1))
                 (decl uint blk (ref kept_blks (+ kb (+ (u 1) m))))
                 (if (< blk routed_blocks)
                   ((decl uint wd (shr blk (u 5)))
                    (decl uint bm (shl (u 1) (bit-and blk (u 31))))
                    (if (== (bit-and (ref sh_bits wd) bm) (u 0))
                      ((set! (ref sh_bits wd) (bit-or (ref sh_bits wd) bm))
                       (set! (ref sh_ublks uc) (cast ushort blk))
                       (+= uc (u 1))))))))
             (set! (ref sh_u_cnt (u 0)) uc)))
          (tg-barrier)
          (decl uint u_cnt   (ref sh_u_cnt (u 0)))
          (decl uint u_chunk (?: (> u_cnt (u 0)) (/ (+ u_cnt (- P (u 1))) P) (u 0)))
          (decl uint u_start (call min (* p_idx u_chunk) u_cnt))
          (decl uint u_end   (call min (* (+ p_idx (u 1)) u_chunk) u_cnt))
          (if (and (== p_idx (u 0)) (and (== q_grp (u 0)) (== tid (u 0))))
            ((decl uint sk (?: (> routed_blocks u_cnt) (- routed_blocks u_cnt) (u 0)))
             (decl uint ev (+ u_cnt (?: (> B (u 1)) (u 1) (u 0))))
             (if (> sk (u 0))
               ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) 'sk))))
             (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) 'ev))))
          ;; Stream each deduplicated historical block `blk ∈ U[u_start .. u_end)` in SRAM tiles
          (for (decl uint ui u_start) (< ui u_end) (+= ui (u 1))
            (decl uint blk      (cast uint (ref sh_ublks ui)))
            (decl uint blk_s    (shl blk (u 5)))
            (decl uint blk_end  (call min (+ blk_s (u 32)) shared_end))
            ,(%emit-mimo-tile-loop t-tile d4 cs lks q-per-sg 'blk_s 'blk_end
                                   qA-sym aA-sym qB-sym aB-sym k-sym v-sym))
          ;; Disjoint exact causal tail `[tail_start .. shared_end)` (`Thm SM-6/SM-7`):
          ;; empty for `B == 1`, evaluated once on `p_idx == P - 1` for `B > 1`!
          (decl uint tail_start (?: (> B (u 1)) (shl routed_blocks (u 5)) shared_end))
          (if (and (== p_idx (- P (u 1))) (< tail_start shared_end))
            (,(%emit-mimo-tile-loop t-tile d4 cs lks q-per-sg 'tail_start 'shared_end
                                    qA-sym aA-sym qB-sym aB-sym k-sym v-sym)))
          ;; Disjoint exact private per-cone suffix (`is_tree == 2` M-Cone, `cb_mode`):
          ;; Region C `[cb_p .. cb_p + cbd + 1)` at physical `cb_p + b*cb_s + (t - cb_p)`!
          ,@(emit-mimo-cb-suffix "A" cs qA-sym aA-sym)
          ,@(if (= q-per-sg 2) (emit-mimo-cb-suffix "B" cs qB-sym aB-sym) '()))
         ;; ====================================================================
         ;; BRANCH 2: SEAMLESS EXACT `0-ULP` DOUBLE-TILE MIMO SPLIT-K FALLBACK
         ;; (`Thm SM-8`, triggered on `strict_fs` sentinel `0` or `cb_mode`)
         ;; ====================================================================
         ((if (and (== p_idx (u 0)) (and (== q_grp (u 0)) (== tid (u 0))))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1)))
                                '(?: (> routed_blocks (u 0)) routed_blocks (u 1))))))
          (decl uint span       (?: (> shared_end t_min) (- shared_end t_min) (u 0)))
          (decl uint raw_chunk  (?: (> span (u 0)) (/ (+ span (- P (u 1))) P) (u 0)))
          (decl uint chunk      (* (/ (+ raw_chunk (u ,(- t-tile 1))) (u ,t-tile)) (u ,t-tile)))
          (decl uint part_start (call min (+ t_min (* p_idx chunk)) shared_end))
          (decl uint part_end   (call min (+ t_min (* (+ p_idx (u 1)) chunk)) shared_end))
          ,(%emit-mimo-tile-loop t-tile d4 cs lks q-per-sg 'part_start 'part_end
                                 qA-sym aA-sym qB-sym aB-sym k-sym v-sym)
          ,@(emit-mimo-cb-suffix "A" cs qA-sym aA-sym)
          ,@(if (= q-per-sg 2) (emit-mimo-cb-suffix "B" cs qB-sym aB-sym) '())))
       ;; Store direct (`P == 1`) or Split-K partial (`P > 1`, merged by `kont_gqa_mimo_f16_reduce`)
       ,@(emit-mimo-slot-store "A" D d4 cs aA-sym)
       ,@(if (= q-per-sg 2) (emit-mimo-slot-store "B" D d4 cs aB-sym) '()))))

(def (emit-gqa-mimo-sparse-topm-f16-kernels (L MetalTileLowering.)) => :list
  (list (%emit-mimo-sparse-vec-kernel L 'kont_gqa_mimo_sparse_f16_d128 1 2 16)
        (%emit-mimo-sparse-vec-kernel L 'kont_gqa_mimo_sparse_f16_d256 2 2 16)
        (%emit-mimo-sparse-vec-kernel L 'kont_gqa_mimo_sparse_f16_d512 4 1 8)))
