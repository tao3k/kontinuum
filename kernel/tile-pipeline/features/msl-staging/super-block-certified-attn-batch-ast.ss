;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 7 Unified 5-Backend Portable Batched / Tree / M-Cone (`B in [1..16]`,
;;; `is_tree in {0, 1, 2}`) Anchor-First Certified Super32 FP16 GQA Attention
;;; AST Emitter (`kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-batch-ast.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `BatchedCertifiedSuper32AndStackSafety.lean` (Theorems BC-1..BC-4 &
;;;     `[RED-NEG-BC-1..3]`)
;;;   - `LeanPoo.Quint`: `IcsBatchedCertifiedSuper32StackSpec.lean` (unbounded
;;;     `Protocol` soundness + 4 kernel-checked red-team delta mutants).
;;;
;;; Architectural Guarantees:
;;;   - ONE unified GPU kernel serves ALL `InformationCertificate.` tiers across
;;;     ALL wave topologies (`is_tree = 0` linear batch / Trace-JIT, `is_tree = 1`
;;;     speculative tree verify with `ancestor_mask`, `is_tree = 2` shared-prefix
;;;     `M-Cone` / `MIMO` parallel cones) with ZERO binary Dual Mode switches!
;;;   - Fail-closed historical prefix clamp (`eff_hb = cb_mode ? min(raw_hb, cb_p >> 5) : raw_hb`):
;;;     ZERO private cone tokens (`t >= cb_p`) or active tree nodes (`t >= pos0`)
;;;     can ever enter middle-pass screening or be skipped.
;;;   - `ZeroUlpExactCert.` (`eps_mass <= 0.0`): executes exact single-pass linear
;;;     accumulation (`0` envelope loads, `0` skips, literal `0-ULP` parity!).
;;;   - `ArgmaxInvariantCert.` / `BoundedKlCert.`: Anchor-First (`Sink U LocalPrefix
;;;     U OrgContext Anchors U ExactTail`) -> `(K_mu, K_var)` + `2 B` FP16 L2 Crest
;;;     Factor (`C-12`) + Topology Union-Bound (`C-13`) + Axiom I+ Second-Order MGF
;;;     Online Mass-Budget Conservation, with register-accumulated stats atomics!
;;;
;;; Strictly pure Gerbil Scheme + `:tao3k/kontinuum/kernel/s-tile-lang` AST:
;;; ZERO C/FFI, ZERO raw string shader templates, ZERO CPU K/V readbacks.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  emit-gqa-certified-plan-struct
  emit-gqa-certified-super32-batch-f16-kernels)

(def (%csb-idx-list n)
  (let lp ((i 0) (acc '()))
    (if (>= i n) (reverse acc) (lp (+ i 1) (cons i acc)))))

(def (%csb-sym prefix k)
  (string->symbol (string-append prefix (number->string k))))

;; Exact POD mirror of `MgEmmuKvPlan` (`batch-embed-attn.ss`) so the batched
;; Certified Super32 kernel reads GPU-authoritative `is_tree`, `spine_pos0` (`cb_p`),
;; `reserved` (`cb_s`), `depth[b]`, `n_nodes`, and `ancestor_mask[b]` directly.
(def (emit-gqa-certified-plan-struct)
  '(struct MgCertifiedPlan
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

(def (%emit-certified-batch-vec-kernel L name n-f4)
  (let* ((D     (* n-f4 128))
         (cs    (%csb-idx-list n-f4))
         (q-sym (lambda (c) (%csb-sym "q" c)))
         (a-sym (lambda (c) (%csb-sym "a" c)))
         (v-sym (lambda (c) (%csb-sym "v" c)))
         (ro-f32 (.call L .gptr-ro 'float))
         (rw-f32 (.call L .gptr-rw 'float))
         (ro-f16 (.call L .gptr-ro 'half))
         (ro-u32 (.call L .gptr-ro 'uint))
         (at-u32 (.call L .atomic-u32-ptr))
         (mu-dot-expr
           (let lp ((xs cs))
             (let* ((c    (car xs))
                    (off  `(+ (u ,(* c 32)) lane))
                    (term `(call dot ,(q-sym c) (call float4 (ref kmu_p ,off)))))
               (if (null? (cdr xs)) term `(+ ,term ,(lp (cdr xs)))))))
         (var-dot-expr
           (let lp ((xs cs))
             (let* ((c    (car xs))
                    (off  `(+ (u ,(* c 32)) lane))
                    (term `(call dot (* ,(q-sym c) ,(q-sym c)) (call float4 (ref kvar_p ,off)))))
               (if (null? (cdr xs)) term `(+ ,term ,(lp (cdr xs)))))))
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
         (eval-prefix-blk-stmts
           `((decl uint t0 (shl blk (u 5)))
             (decl uint t1 (+ t0 (u 32)))
             (for (decl uint t (+ t0 sg)) (< t t1) (+= t (u 8))
               (decl uint sl (?: (> kv_cap (u 0)) (% t kv_cap) t))
               (decl ulong base (+ (* (call ulong sl) kv_stride) h_off))
               ,@step-stmts)))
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
                                      (* (field v x) (call cs32_sig (field gv x)))
                                      (* (field v y) (call cs32_sig (field gv y)))
                                      (* (field v z) (call cs32_sig (field gv z)))
                                      (* (field v w) (call cs32_sig (field gv w)))))))
                         (set! (ref oh4 (+ (u ,(* c 32)) lane)) v)))
                      ,@(if (< (+ c 1) n-f4) '((tg-barrier)) '())))
                  cs))))
    `(kernel ,name
       (,(.call L .buf-arg ro-f32 'Q           0)
        ,(.call L .buf-arg ro-f16 'kv_k        1)
        ,(.call L .buf-arg ro-f16 'kv_v        2)
        ,(.call L .buf-arg rw-f32 'out         3)
        ((device const MgCertifiedPlan *) tm   (buffer 4))
        ,(.call L .buf-arg ro-f16 'K_min       5)
        ,(.call L .buf-arg ro-f16 'K_max       6)
        ,(.call L .buf-arg ro-u32 'anchor_mask 7)
        ,(.call L .buf-arg at-u32 'stats       8)
        ,(.call L .buf-arg ro-u32 'wave_ctrl   9)
        ,(.call L .const-arg 'uint4 'p0        10)
        ,(.call L .const-arg 'uint4 'p1        11)
        ,(.call L .const-arg 'uint4 'p2        12)
        (uint2 tgid2 threadgroup_position_in_grid)
        (uint  sg    simdgroup_index_in_threadgroup)
        (uint  lane  thread_index_in_simdgroup))
       (decl uint n_q          (field p0 x))
       (decl uint n_kv         (field p0 y))
       (decl uint cap_blks     (field p0 w))
       (decl uint gq_aw_pack   (field p1 x))
       (decl uint gated_q      (shr gq_aw_pack (u 16)))
       (decl uint anchor_words (bit-and gq_aw_pack (u 65535)))
       (decl uint sl_pack      (field p1 y))
       (decl uint sink_blks    (shr sl_pack (u 16)))
       (decl uint local_blks   (bit-and sl_pack (u 65535)))
       (decl uint kv_cap       (field p1 z))
       (decl float scale       (call-t as_type (float) (field p2 x)))
       ;; Zero-Recompile GPU Certificate Morph (`Theorem ZM-1a/1b`): read live per-layer
       ;; Theorem C-13 `(eps_mass, z_alpha)` from `wave_ctrl[8 + 2*lidx .. 9 + 2*lidx]`.
       (decl uint  lidx        (field p2 y))
       (decl float eps_mass    (call-t as_type (float) (ref wave_ctrl (+ (u 8) (shl lidx (u 1))))))
       (decl float z_alpha     (call-t as_type (float) (ref wave_ctrl (+ (u 9) (shl lidx (u 1))))))
       (decl uint pos0         (ref wave_ctrl (u 0)))
       (decl uint raw_hb       (ref wave_ctrl (u 1)))
       (decl uint B            (ref wave_ctrl (u 2)))
       (decl uint hq           (field tgid2 x))
       (decl uint b            (field tgid2 y))
       (if (or (>= hq n_q) (>= b B)) ((return)))
       (decl uint hkv          (/ hq (/ n_q n_kv)))
       (decl uint q_mult       (?: (!= gated_q (u 0)) (u 2) (u 1)))
       (decl ulong q_stride    (* (* (call ulong q_mult) (call ulong n_q)) (ul ,D)))
       (decl (device const float *) qh
         (+ (+ Q (* (call ulong b) q_stride)) (* (* (call ulong q_mult) (call ulong hq)) (ul ,D))))
       (decl (device const float *) gh (?: (!= gated_q (u 0)) (+ qh (u ,D)) qh))
       (decl (device const float4 *) qh4 (cast (device const float4 *) qh))
       (decl (device const float4 *) gh4 (cast (device const float4 *) gh))
       ,@(map (lambda (c) `(decl float4 ,(q-sym c) (ref qh4 (+ (u ,(* c 32)) lane)))) cs)
       ,@(map (lambda (c) `(decl float4 ,(a-sym c) (call float4 (f 0.0)))) cs)
       (decl ulong kv_stride (* (call ulong n_kv) (ul ,D)))
       (decl ulong h_off     (* (call ulong hkv) (ul ,D)))
       (decl ulong env_head  (* (* (call ulong hkv) (call ulong cap_blks)) (ul ,D)))
       (decl ulong crest_head
         (+ (* (* (call ulong n_kv) (call ulong cap_blks)) (ul ,D))
            (* (call ulong hkv) (call ulong cap_blks))))
       (decl float m_sg (neg (f 1e+30)))
       (decl float l_sg (f 0.0))
       (tg-array float  sh_m 8)
       (tg-array float  sh_l 8)
       (tg-array float4 sh_o 256)
       ;; GPU-authoritative plan & Theorem BC-1 fail-closed prefix clamp:
       (decl uint is_tree    (ptr-field tm is_tree))
       (decl bool cb_mode    (== is_tree (u 2)))
       (decl uint cb_p       (ptr-field tm spine_pos0))
       (decl uint cb_s       (ptr-field tm reserved))
       (decl uint cb_d       (ref (ptr-field tm depth) b))
       (decl uint cb_hb      (shr cb_p (u 5)))
       (decl uint eff_hb     (?: cb_mode (call min raw_hb cb_hb) raw_hb))
       (decl uint tail_start (shl eff_hb (u 5)))
       (decl uint t_lim
         (?: cb_mode
             (+ (+ cb_p cb_d) (u 1))
             (?: (== is_tree (u 1)) (+ pos0 (ptr-field tm n_nodes)) (+ (+ pos0 b) (u 1)))))
       (decl ulong bmask     (?: (== is_tree (u 1)) (ref (ptr-field tm ancestor_mask) b) (ul 0)))
       (if (and (and (> eps_mass (f 0.0)) (< z_alpha (f 1.0e5))) (> eff_hb (+ sink_blks local_blks)))
         ;; CERTIFIED ANCHOR-FIRST + DIRECTIONAL MOMENT + CREST + MGF MIDDLE PASS
         ((decl uint loc_anc  (u 0))
          (decl uint loc_eval (u 0))
          (decl uint loc_skip (u 0))
          ;; Pass 1a: Prefix Anchors (Sink U LocalPrefix U OrgContext Causal-Star)
          (for (decl uint blk (u 0)) (< blk eff_hb) (+= blk (u 1))
            (decl bool is_anc (or (< blk sink_blks)
                                  (or (>= (+ blk local_blks) eff_hb)
                                      (call cs32_is_org anchor_mask anchor_words blk))))
            (if (not is_anc) ((continue)))
            ;; Law 9C Theorem EX-1b: hardware exclude_mask strictly dominates Sink/Local/OrgAnchor!
            (if (call cs32_is_excluded anchor_mask anchor_words blk)
              ((if (== sg (u 0)) ((+= loc_skip (u 1))))
               (continue)))
            (+= loc_anc (u 1))
            ,@eval-prefix-blk-stmts)
          ;; Pass 1b: Unconditional Exact Tail `[tail_start .. t_lim)` (disjoint from `[0 .. tail_start)`)!
          ;; Covers partial prefix boundary, ALL active tree nodes (`is_tree == 1`),
          ;; and ALL private cone suffix tokens (`is_tree == 2`, `t >= cb_p`)!
          (for (decl uint t (+ tail_start sg)) (< t t_lim) (+= t (u 8))
            (if (and (== is_tree (u 1)) (>= t pos0))
              ((decl uint j (- t pos0))
               (if (== (bit-and (shr bmask j) (ul 1)) (ul 0)) ((continue)))))
            (decl uint phys_t (?: (and cb_mode (>= t cb_p)) (+ (+ cb_p (* b cb_s)) (- t cb_p)) t))
            (decl uint sl     (?: (> kv_cap (u 0)) (% phys_t kv_cap) phys_t))
            (decl ulong base  (+ (* (call ulong sl) kv_stride) h_off))
            ,@step-stmts)
          (if (== lane (u 0)) ((set! (ref sh_m sg) m_sg) (set! (ref sh_l sg) l_sg)))
          (tg-barrier)
          (decl float a03 (call max (call max (ref sh_m (int 0)) (ref sh_m (int 1)))
                                    (call max (ref sh_m (int 2)) (ref sh_m (int 3)))))
          (decl float a47 (call max (call max (ref sh_m (int 4)) (ref sh_m (int 5)))
                                    (call max (ref sh_m (int 6)) (ref sh_m (int 7)))))
          (decl float m_floor (call max a03 a47))
          (decl float l_anc
            (+ (+ (+ (?: (> (ref sh_l (int 0)) (f 0.0)) (* (ref sh_l (int 0)) (call exp (- (ref sh_m (int 0)) m_floor))) (f 0.0))
                     (?: (> (ref sh_l (int 1)) (f 0.0)) (* (ref sh_l (int 1)) (call exp (- (ref sh_m (int 1)) m_floor))) (f 0.0)))
                  (+ (?: (> (ref sh_l (int 2)) (f 0.0)) (* (ref sh_l (int 2)) (call exp (- (ref sh_m (int 2)) m_floor))) (f 0.0))
                     (?: (> (ref sh_l (int 3)) (f 0.0)) (* (ref sh_l (int 3)) (call exp (- (ref sh_m (int 3)) m_floor))) (f 0.0))))
               (+ (+ (?: (> (ref sh_l (int 4)) (f 0.0)) (* (ref sh_l (int 4)) (call exp (- (ref sh_m (int 4)) m_floor))) (f 0.0))
                     (?: (> (ref sh_l (int 5)) (f 0.0)) (* (ref sh_l (int 5)) (call exp (- (ref sh_m (int 5)) m_floor))) (f 0.0)))
                  (+ (?: (> (ref sh_l (int 6)) (f 0.0)) (* (ref sh_l (int 6)) (call exp (- (ref sh_m (int 6)) m_floor))) (f 0.0))
                     (?: (> (ref sh_l (int 7)) (f 0.0)) (* (ref sh_l (int 7)) (call exp (- (ref sh_m (int 7)) m_floor))) (f 0.0))))))
          (decl float mass_budget (* (* eps_mass l_anc) (f 0.125)))
          (decl float spike_cut   (call max (f 3.0) (neg (call log eps_mass))))
          (decl float skipped_mass (f 0.0))
          (tg-barrier)
          ;; Pass 2: 8-SG Block-Parallel Disjoint Non-Anchor Shared Prefix Middle Pass
          ;; (`blk = sink_blks + sg; blk += 8`): eliminates 8x redundant envelope reads/ALU!
          ;; Exact Axiom I+ MGF Conservation: `sum_{sg=0..7} skipped_mass_sg <= 8 * (0.125 * eps * l_anc) = eps * l_anc`.
          (decl uint mid_end (- eff_hb local_blks))
          (for (decl uint blk (+ sink_blks sg)) (< blk mid_end) (+= blk (u 8))
            (if (call cs32_is_org anchor_mask anchor_words blk) ((continue)))
            (if (call cs32_is_excluded anchor_mask anchor_words blk)
              ((+= loc_skip (u 1)) (continue)))
            (if (and (> mass_budget (f 0.0)) (> m_floor (neg (f 1e+29))))
              ((decl ulong env_base (+ env_head (* (call ulong blk) (ul ,D))))
               (decl (device const half4 *) kmu_p  (cast (device const half4 *) (+ K_min env_base)))
               (decl (device const half4 *) kvar_p (cast (device const half4 *) (+ K_max env_base)))
               (decl float mu_dot  ,mu-dot-expr)
               (decl float var_dot ,var-dot-expr)
               (decl float s_mu  (* (call simd_sum mu_dot) scale))
               (decl float s_var (call max (f 0.0) (call simd_sum var_dot)))
               (decl float sig   (* (call sqrt s_var) scale))
               (decl float blk_crest (call float (ref K_max (+ crest_head (call ulong blk)))))
               (decl float z_eff (call max z_alpha blk_crest))
               (decl float ev_score (fma z_eff sig s_mu))
               (if (<= ev_score (- m_floor spike_cut))
                 ((decl float half_v (call min (* (f 0.5) (* sig sig)) (f 8.0)))
                  (decl float blk_mass (* (f 32.0) (call exp (- (+ s_mu half_v) m_floor))))
                  (if (<= (+ skipped_mass blk_mass) mass_budget)
                    ((+= skipped_mass blk_mass)
                     (+= loc_skip (u 1))
                     (continue)))))))
            (+= loc_eval (u 1))
            (decl uint t0 (shl blk (u 5)))
            (decl uint t1 (+ t0 (u 32)))
            (for (decl uint t t0) (< t t1) (+= t (u 1))
              (decl uint sl (?: (> kv_cap (u 0)) (% t kv_cap) t))
              (decl ulong base (+ (* (call ulong sl) kv_stride) h_off))
              ,@step-stmts))
          (if (== lane (u 0))
            ((if (> loc_skip (u 0))
               ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) 'loc_skip))))
             (decl uint ev_add (+ loc_eval (?: (== sg (u 0)) (+ loc_anc (u 1)) (u 0))))
             (if (> ev_add (u 0))
               ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) 'ev_add))))
             (if (== sg (u 0))
               ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 2))) '(+ loc_anc (u 1)))))))))
         ;; Theorem BC-2 + Law 9C EX-1b: Exact Single-Pass Linear Scan honoring hardware `exclude_mask`
         ((for (decl uint t sg) (< t t_lim) (+= t (u 8))
            (if (and (< t tail_start) (call cs32_is_excluded anchor_mask anchor_words (shr t (u 5))))
              ((continue)))
            (if (and (== is_tree (u 1)) (>= t pos0))
              ((decl uint j (- t pos0))
               (if (== (bit-and (shr bmask j) (ul 1)) (ul 0)) ((continue)))))
            (decl uint phys_t (?: (and cb_mode (>= t cb_p)) (+ (+ cb_p (* b cb_s)) (- t cb_p)) t))
            (decl uint sl     (?: (> kv_cap (u 0)) (% phys_t kv_cap) phys_t))
            (decl ulong base  (+ (* (call ulong sl) kv_stride) h_off))
            ,@step-stmts)
          (if (and (== sg (u 0)) (== lane (u 0)))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) '(+ eff_hb (u 1))))))))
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

(def (emit-gqa-certified-super32-batch-f16-kernels (L MetalTileLowering.)) => :list
  (list (%emit-certified-batch-vec-kernel L 'kont_gqa_certified_super32_batch_f16_d128 1)
        (%emit-certified-batch-vec-kernel L 'kont_gqa_certified_super32_batch_f16_d256 2)
        (%emit-certified-batch-vec-kernel L 'kont_gqa_certified_super32_batch_f16_d512 4)))
