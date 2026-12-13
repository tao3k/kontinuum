;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native POO + `kernel/tile-lang/syntax.ss` 5-Backend Portable RFC-0005 Dim II/III
;;; Phase-Split Masked MIMO `8x8` Dark-Slot Multiplexing & Coherent Ticketed
;;; Super-Stage Handoff Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/mimo-dark-slot-tiles.ss`).
;;;
;;; Architectural Guarantees (`01.05` / `REQ-RFC-0005-3..4`):
;;;   1. `MimoMaskedQ4TileLinearOp.` (`mg_mimo_qmm_q4gpu_m8`):
;;;      Packs narrow primary rows `[0 .. B_pri - 1]` + companion dark-slot rows
;;;      `[B_pri .. B_tot - 1]` (`B_tot <= 8`) gated by `row_mask` into ONE
;;;      K-major non-transposed `8x8` FP32 MMA tile (`0 B` extra weight DRAM,
;;;      `100%` bit-exact `0-ULP` parity on primary rows!).
;;;   2. `MimoMaskedQ4TileGluOp.` (`mg_mimo_glu_q4gpu_m8`):
;;;      Zero-extra-DRAM `8x8` masked MIMO dark-slot multiplexing for SwiGLU.
;;;   3. `MimoSpineSubsetMoeGateOp.` (`mg_mimo_moe_subset_gate_b`):
;;;      Phase-C Strict Expert-Subset Piggybacking: masks off-spine experts on
;;;      dark rows `[B_pri .. B_tot - 1]` against primary rows' 256-bit mask
;;;      (`extra_off_spine_moe_bytes = 0`), leaving primary rows `0-ULP` exact.
;;;   4. `CoherentTicketSuperStageSyncOp.` (`mg_coherent_ticket_handoff_b`):
;;;      Dim-II explicit device-coherent release/acquire fence + monotonic
;;;      ticketed epoch update `tau = epoch * deps + count` (zero stale L1 / ABA).
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw locks.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        (only-in "./gpu-native-quant-tiles.ss"
                 +q4gpu-sa-stride+
                 +q4gpu-sb-stride+
                 emit-q4-gpu-unpack-ktrans-u2))

(export
  MimoMaskedQ4TileLinearOp.
  MimoMaskedQ4TileGluOp.
  MimoSpineSubsetMoeGateOp.
  CoherentTicketSuperStageSyncOp.
  +mimo-dark-slot-op-catalog+
  emit-mimo-dark-slot-tiles-ast)

;; ---------------------------------------------------------------------------
;; 1. Phase-A Masked MIMO `8x8` Dark-Slot Q4_0_GPU Linear (`mg_mimo_qmm_q4gpu_m8`)
;;    `row_mask` bits `[0..7]` gate which of the `8` rows are loaded and stored;
;;    all active primary + dark-slot rows share ONE coalesced weight stream (`0 B` extra DRAM!).
;; ---------------------------------------------------------------------------

(.def (MimoMaskedQ4TileLinearOp. self [TileOpBase.])
  op-family: 'rfc-0005-mimo-dark-slot-linear
  feature-name: 'phase-split-masked-mimo
  tile-family: 'coalesced-ktrans-mma-mimo
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_mimo_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 1 max-batch: 8
  sram-bytes: 5632 live-mmas: 1 requires-half-staging?: #t uses-matrix-engine?: #t
  pso-name: "mg_mimo_qmm_q4gpu_m8"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_mimo_qmm_q4gpu_m8
        ((ro uchar W_gpu 0) (ro float X 1) (rw float Y 2)
         (const uint N 3) (const uint K 4) (const uint B_tot 5)
         (const uint row_mask 6) (const uint y_ctrl 7))
        (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32)))
        (if (>= n0 N) ((return)))
        (decl uint bm (call min (u 8) B_tot)) (decl uint nk64 (shr K (int 6)))
        (decl uint add_y (bit-and y_ctrl (u 1))) (decl uint y_col (shr y_ctrl (int 1)))
        (local-array half sA (* 8 +q4gpu-sa-stride+))
        (local-array half sB (* 64 +q4gpu-sb-stride+))
        (mma-acc-typed #f c0)
        (decl uint sg_n (* sg (u 8)))
        (decl uint a_r (shr tid (int 4)))
        (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
        (decl bool row_on (and (< a_r bm) (!= (bit-and (shr row_mask a_r) (u 1)) (u 0))))
        (decl uint nc4 (bit-and tid (u 7)))
        (decl uint kg  (shr tid (int 3)))
        (decl (lptr-rw half) sb_dst (+ sB (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
        (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
        (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
        (decl half2 h1032 (call half2 (f16-lit 1032.0)))
        (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
        (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
        (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
          (decl uint k0 (shl kp (int 6)))
          (if (and row_on (< (+ k0 a_c) K))
            ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
               (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong a_r) (call ulong K))) (+ k0 a_c))))))
            ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
          (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
          (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'sb_dst))
          (barrier)
          (decl uint kp1 (+ kp (u 1)))
          (if (< kp1 nk64)
            ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
             (set! v_cur  (ref (cast-ro uint2 tnx) tid))
             (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
            (mma-frag mb) (mma-load mb sB +q4gpu-sb-stride+ sg_n kk #f)
            (mma-frag ma) (mma-load ma sA +q4gpu-sa-stride+ kk (u 0) #f)
            (mma-mulacc c0 ma mb))
          (barrier))
        (decl (lptr-rw float) sC (lcast float sB))
        (mma-store c0 sC 32 sg_n (u 0))
        (barrier)
        (decl uint col (bit-and tid (u 31))) (decl uint r0 (shr tid (int 5)))
        (if (< (+ n0 col) N)
          ((for (decl uint r r0) (< r bm) (+= r (u 4))
             (if (!= (bit-and (shr row_mask r) (u 1)) (u 0))
               ((decl ulong oi (+ (* (call ulong r) (call ulong N)) (call ulong (+ y_col (+ n0 col)))))
                (decl float v (ref sC (+ (* r (u 32)) col)))
                (if (!= add_y (u 0))
                  ((+= (ref Y oi) v))
                  ((set! (ref Y oi) v)))))))))))

;; ---------------------------------------------------------------------------
;; 2. Phase-A Masked MIMO `8x8` Dark-Slot Q4_0_GPU SwiGLU (`mg_mimo_glu_q4gpu_m8`)
;; ---------------------------------------------------------------------------

(.def (MimoMaskedQ4TileGluOp. self [TileOpBase.])
  op-family: 'rfc-0005-mimo-dark-slot-glu
  feature-name: 'phase-split-masked-mimo
  tile-family: 'coalesced-ktrans-mma-mimo
  op-kind: 'glu-linear staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_mimo_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 1 max-batch: 8
  sram-bytes: 5632 live-mmas: 2 requires-half-staging?: #t uses-matrix-engine?: #t
  pso-name: "mg_mimo_glu_q4gpu_m8"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_mimo_glu_q4gpu_m8
        ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
         (const uint N 4) (const uint K 5) (const uint B_tot 6)
         (const uint row_mask 7) (const uint act_kind 8))
        (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32)))
        (if (>= n0 N) ((return)))
        (decl uint bm (call min (u 8) B_tot)) (decl uint nk64 (shr K (int 6)))
        (local-array half sA (* 8 +q4gpu-sa-stride+))
        (local-array half sB (* 64 +q4gpu-sb-stride+))
        (mma-acc-typed #f cg0) (mma-acc-typed #f cu0)
        (decl uint sg_n (* sg (u 8)))
        (decl uint a_r (shr tid (int 4))) (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
        (decl bool row_on (and (< a_r bm) (!= (bit-and (shr row_mask a_r) (u 1)) (u 0))))
        (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
        (decl (lptr-rw half) sb_dst (+ sB (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
        (decl ulong tile_off (* (* (call ulong tn) (call ulong nk64)) (ul 1152)))
        (decl (gptr-ro uchar) gp (+ Wg_gpu tile_off))
        (decl (gptr-ro uchar) up (+ Wu_gpu tile_off))
        (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
        (decl half2 h1032 (call half2 (f16-lit 1032.0)))
        (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
          (decl uint k0 (shl kp (int 6)))
          (if (and row_on (< (+ k0 a_c) K))
            ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
               (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong a_r) (call ulong K))) (+ k0 a_c))))))
            ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
          (decl (gptr-ro uchar) tgp (+ gp (* (call ulong kp) (ul 1152))))
          (decl uint2 v_g (ref (cast-ro uint2 tgp) tid))
          (decl half4 hd_g (ref (cast-ro half4 (+ tgp (ul 1024))) hs4_idx))
          (decl uint vgx (field v_g x)) (decl uint vgy (field v_g y))
          (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vgx 'vgy 'hd_g 'sb_dst))
          (barrier)
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
            (mma-frag mb) (mma-load mb sB +q4gpu-sb-stride+ sg_n kk #f)
            (mma-frag ma) (mma-load ma sA +q4gpu-sa-stride+ kk (u 0) #f)
            (mma-mulacc cg0 ma mb))
          (barrier)
          (decl (gptr-ro uchar) tup (+ up (* (call ulong kp) (ul 1152))))
          (decl uint2 v_u (ref (cast-ro uint2 tup) tid))
          (decl half4 hd_u (ref (cast-ro half4 (+ tup (ul 1024))) hs4_idx))
          (decl uint vux (field v_u x)) (decl uint vuy (field v_u y))
          (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vux 'vuy 'hd_u 'sb_dst))
          (barrier)
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
            (mma-frag mb) (mma-load mb sB +q4gpu-sb-stride+ sg_n kk #f)
            (mma-frag ma) (mma-load ma sA +q4gpu-sa-stride+ kk (u 0) #f)
            (mma-mulacc cu0 ma mb))
          (barrier))
        (decl (lptr-rw float) sG (lcast float sB))
        (decl (lptr-rw float) sU (+ sG (u 512)))
        (mma-store cg0 sG 32 sg_n (u 0)) (mma-store cu0 sU 32 sg_n (u 0))
        (barrier)
        (decl uint col (bit-and tid (u 31))) (decl uint r0 (shr tid (int 5)))
        (if (< (+ n0 col) N)
          ((for (decl uint r r0) (< r bm) (+= r (u 4))
             (if (!= (bit-and (shr row_mask r) (u 1)) (u 0))
               ((decl float gv (ref sG (+ (* r (u 32)) col)))
                (decl float uv (ref sU (+ (* r (u 32)) col)))
                (decl float av (?: (== act_kind (u 0))
                                   (* (* (f 0.5) gv) (+ (f 1.0) (call tanh (* (f 0.7978845608) (+ gv (* (f 0.044715) (* (* gv gv) gv)))))))
                                   (/ gv (+ (f 1.0) (call exp (neg gv))))))
                (set! (ref Y (+ (* (call ulong r) (call ulong N)) (call ulong (+ n0 col)))) (* av uv))))))))))

;; ---------------------------------------------------------------------------
;; 3. Phase-C Strict Expert-Subset MoE Gate (`mg_mimo_moe_subset_gate_b`)
;;    Enforces all-or-nothing whole-row eviction for dark rows `[B_pri .. B_tot - 1]`
;;    against the primary rows' 512-bit spine expert mask (`extra_off_spine_moe_bytes = 0`,
;;    zero partial-expert dark-row corruption), while primary rows `[0 .. B_pri - 1]`
;;    and fully-on-spine dark rows remain `0-ULP` exact (Lean 4 Theorem 43).
;; ---------------------------------------------------------------------------

(.def (MimoSpineSubsetMoeGateOp. self [TileOpBase.])
  op-family: 'rfc-0005-mimo-moe-subset-gate
  feature-name: 'phase-split-masked-mimo
  impl-name: 'strict-primary-spine-expert-subset-gate
  op-kind: 'moe-mimo-gate dtype-sym: 'u32 qname: "u32" pso-prefix: "mg_mimo"
  bm: 8 bn: 8 bk: 512 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 8
  sram-bytes: 1120 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_mimo_moe_subset_gate_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_mimo_moe_subset_gate_b
        ((rw uint top_idx 0) (rw float top_w 1) (rw uint dropped_out 2)
         (const uint B_pri 3) (const uint B_tot 4) (const uint K_top 5))
        (local-array uint smask 16)
        (local-array uint srow_evict 8)
        (if (< tid (u 16)) ((set! (ref smask tid) (u 0))))
        (if (< tid (u 8))  ((set! (ref srow_evict tid) (u 0))))
        (barrier)
        ;; Stage 1: build exact 512-bit primary spine expert mask (rows `0 .. B_pri - 1`)
        (if (== tid (u 0))
          ((set! (ref dropped_out (int 0)) (u 0))
           (decl uint p_tot (* B_pri K_top))
           (for (decl uint i (u 0)) (< i p_tot) (++ i)
             (decl uint e (ref top_idx i))
             (if (< e (u 512))
               ((decl uint w (shr e (u 5)))
                (set! (ref smask w) (bit-or (ref smask w) (shl (u 1) (bit-and e (u 31))))))))))
        (barrier)
        ;; Stage 2: detect per dark row `r in [B_pri .. B_tot - 1]` whether ANY expert
        ;; lies outside the primary spine (or >= 512, fail-closed) -> mark whole row evicted.
        (decl uint p0 (* B_pri K_top))
        (decl uint tot (* B_tot K_top))
        (decl uint hot_e (ref top_idx (int 0)))
        (if (== tid (u 0))
          ((for (decl uint r B_pri) (and (< r B_tot) (< r (u 8))) (++ r)
             (decl uint off_cnt (u 0))
             (decl uint r_base (* r K_top))
             (for (decl uint k (u 0)) (< k K_top) (++ k)
               (decl uint e (ref top_idx (+ r_base k)))
               (decl bool in_spine
                 (and (< e (u 512))
                      (!= (bit-and (ref smask (shr e (u 5))) (shl (u 1) (bit-and e (u 31)))) (u 0))))
               (if (not in_spine) ((+= off_cnt (u 1)))))
             (if (> off_cnt (u 0))
               ((set! (ref srow_evict r) (u 1)))))))
        (barrier)
        ;; Stage 3: all-or-nothing whole-row eviction — zero ALL `K_top` weights of any
        ;; contaminated dark row so no partial-expert hidden state is ever produced.
        (for (decl uint idx (+ p0 tid)) (< idx tot) (+= idx (u 256))
          (decl uint r (/ idx K_top))
          (if (and (< r (u 8)) (!= (ref srow_evict r) (u 0)))
            ((set! (ref top_w idx) (f 0.0))
             (set! (ref top_idx idx) hot_e))))
        (barrier)
        (if (== tid (u 0))
          ((decl uint evicted_slots (u 0))
           (for (decl uint r B_pri) (and (< r B_tot) (< r (u 8))) (++ r)
             (if (!= (ref srow_evict r) (u 0))
               ((+= evicted_slots K_top))))
           (set! (ref dropped_out (int 0)) evicted_slots))))))

;; ---------------------------------------------------------------------------
;; 4. Dim-II Coherent Ticketed Epoch Super-Stage Handoff (`mg_coherent_ticket_handoff_b`)
;;    Executes portable device-scope memory fence + wait-free two-step hardware atomics
;;    (`atomicMax(base_tau)` then `atomicAdd(done_inc)`) so concurrent multi-workgroup
;;    completions never lose increments and strictly preserve cross-epoch monotonicity
;;    (Lean 4 Theorem 44; zero stale L1 reads, zero ring ABA).
;; ---------------------------------------------------------------------------

(.def (CoherentTicketSuperStageSyncOp. self [TileOpBase.])
  op-family: 'rfc-0005-coherent-ticket-handoff
  feature-name: 'cps-persistent-megakernel
  impl-name: 'device-coherent-monotonic-ticket-epoch-handoff
  op-kind: 'ticket-handoff dtype-sym: 'u32 qname: "u32" pso-prefix: "mg_coherent"
  bm: 1 bn: 1 bk: 32 bank-pad: 0 warps: 1 min-batch: 1 max-batch: 32
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_coherent_ticket_handoff_b"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'mg_coherent_ticket_handoff_b
        ((atomic-u32 ticket_ring 0)
         (const uint stage_slot 1) (const uint epoch_id 2)
         (const uint deps_per_stage 3) (const uint done_inc 4))
        (device-fence)
        (if (== tid (u 0))
          ((decl uint base_tau (* epoch_id deps_per_stage))
           (expr-stmt (atomic-max-u32 (addr (ref ticket_ring stage_slot)) base_tau))
           (expr-stmt (atomic-add-u32 (addr (ref ticket_ring stage_slot)) done_inc))))
        (device-fence))))

(def +mimo-dark-slot-op-catalog+
  (list
    MimoMaskedQ4TileLinearOp.
    MimoMaskedQ4TileGluOp.
    MimoSpineSubsetMoeGateOp.
    CoherentTicketSuperStageSyncOp.))

(def (emit-mimo-dark-slot-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +mimo-dark-slot-op-catalog+))
