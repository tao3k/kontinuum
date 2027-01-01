;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `S-Tile-Lang` On-Chip Continuous Latent Loop, Bellman
;;; Stopping Gate & `DFlash` Mid-Denoising Query-Drift Delta-Fault Tile AST
;;; (`kernel/tile-pipeline/features/graph-ast/latent-loop-bellman-tiles.ss`).
;;;
;;; Implements RFC-0009 / RFC-0011 / RFC-0018 / RFC-0023 (`FLFS-4a`) across
;;; Metal / CUDA / HIP / Ascend / Vulkan with ZERO new C11 primitives:
;;;   1. `mg_latent_rms_sphere_guard_and_tap`:
;;;        Computes live `float32` RMS norm of residual hidden state `X`, records
;;;        the current tap into a 4-slot circular ring `tap_ring[0..3][0..D)`, and
;;;        reduces squared L2 distances `d1_sq, d2_sq, d3_sq` against the previous
;;;        1, 2, and 3 latent steps for period-`p` (`p <= 3`) limit-cycle detection.
;;;   2. `mg_latent_bellman_loop_gate`:
;;;        Single-threadgroup GPU gate combining Mode-A/Mode-B RMS sphere envelope,
;;;        entropy collapse floor, period `p <= 3` limit-cycle `M-Cone` bifurcation,
;;;        and division-free Bellman stopping (`sram_step_cost * acc < gain * total`).
;;;        Writes `verdict_out[0]` (`0=continue`, `1=dflash`, `2=mcone`, `3=fallback`)
;;;        and `indir_args = {continue ? 1 : 0, 1, 1}` so halted loops launch 0 waves.
;;;   3. `mg_dflash_midstep_drift_fault_gate`:
;;;        Computes L2 query drift `||q_cur - q_seed||_2` during `DFlash` denoising
;;;        and writes `indir_args = {drift > seed_radius ? delta_blocks : 0, 1, 1}`
;;;        so stationary denoising steps launch 0 incremental `SGPT` fault workgroups
;;;        while multi-hop drift triggers bounded delta page faults (`FLFS-4a`).

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  +latent-verdict-continue-ast+
  +latent-verdict-dflash-ast+
  +latent-verdict-mcone-ast+
  +latent-verdict-fallback-ast+
  emit-latent-loop-bellman-tiles-ast)

(def +latent-verdict-continue-ast+ 0)
(def +latent-verdict-dflash-ast+   1)
(def +latent-verdict-mcone-ast+    2)
(def +latent-verdict-fallback-ast+ 3)

;; Kernel 1: On-chip RMS norm + 4-slot circular residual tap + period-(1,2,3) L2^2 distances.
(def (%emit-latent-rms-sphere-guard-and-tap L)
  (.call L .kernel-1d-tid 'mg_latent_rms_sphere_guard_and_tap
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'X 0)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'tap_ring 1)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'metrics_out 2)
          (.call L .const-arg 'uint 'H 3)
          (.call L .const-arg 'uint 'tap_dim 4)
          (.call L .const-arg 'uint 'step_idx 5))
    `(,(.call L .local-arr 'float 'sh_ss 128)
      ,(.call L .local-arr 'float 'sh_d1 128)
      ,(.call L .local-arr 'float 'sh_d2 128)
      ,(.call L .local-arr 'float 'sh_d3 128)
      (decl uint slot_cur  (bit-and step_idx (u 3)))
      (decl uint slot_p1   (bit-and (- (+ step_idx (u 4)) (u 1)) (u 3)))
      (decl uint slot_p2   (bit-and (- (+ step_idx (u 4)) (u 2)) (u 3)))
      (decl uint slot_p3   (bit-and (- (+ step_idx (u 4)) (u 3)) (u 3)))
      (decl float ss (f 0.0))
      (for (decl uint j tid) (< j H) (+= j (u 128))
        (decl float xj (ref X j))
        (+= ss (* xj xj)))
      (decl float d1 (f 0.0))
      (decl float d2 (f 0.0))
      (decl float d3 (f 0.0))
      (for (decl uint k tid) (< k tap_dim) (+= k (u 128))
        (decl float xk (ref X k))
        (set! (ref tap_ring (+ (* (call ulong slot_cur) (call ulong tap_dim)) (call ulong k))) xk)
        (decl float p1 (ref tap_ring (+ (* (call ulong slot_p1) (call ulong tap_dim)) (call ulong k))))
        (decl float p2 (ref tap_ring (+ (* (call ulong slot_p2) (call ulong tap_dim)) (call ulong k))))
        (decl float p3 (ref tap_ring (+ (* (call ulong slot_p3) (call ulong tap_dim)) (call ulong k))))
        (decl float e1 (- xk p1))
        (decl float e2 (- xk p2))
        (decl float e3 (- xk p3))
        (+= d1 (* e1 e1))
        (+= d2 (* e2 e2))
        (+= d3 (* e3 e3)))
      (set! (ref sh_ss tid) ss)
      (set! (ref sh_d1 tid) d1)
      (set! (ref sh_d2 tid) d2)
      (set! (ref sh_d3 tid) d3)
      ,(.call L .local-sync)
      (for (decl uint st (u 64)) (> st (u 0)) (set! st (shr st (u 1)))
        (if (< tid st)
          ((+= (ref sh_ss tid) (ref sh_ss (+ tid st)))
           (+= (ref sh_d1 tid) (ref sh_d1 (+ tid st)))
           (+= (ref sh_d2 tid) (ref sh_d2 (+ tid st)))
           (+= (ref sh_d3 tid) (ref sh_d3 (+ tid st)))))
        ,(.call L .local-sync))
      (if (== tid (u 0))
        ((set! (ref metrics_out (int 0)) (call sqrt (/ (ref sh_ss (int 0)) (call float H))))
         (set! (ref metrics_out (int 1)) (ref sh_d1 (int 0)))
         (set! (ref metrics_out (int 2)) (ref sh_d2 (int 0)))
         (set! (ref metrics_out (int 3)) (ref sh_d3 (int 0))))))))

;; Kernel 2: Division-free Bellman stopping + Mode-A/B sphere + period-(1,2,3) M-Cone indirect gate.
(def (%emit-latent-bellman-loop-gate L)
  (.call L .kernel-1d-tid 'mg_latent_bellman_loop_gate
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'metrics_in 0)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'bellman_u32 1)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'verdict_out 2)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'indir_args 3)
          (.call L .const-arg 'float 'rms_anchor 4)
          (.call L .const-arg 'float 'max_drift_ratio 5)
          (.call L .const-arg 'float 'cycle_eps_sq 6)
          (.call L .const-arg 'uint  'trained_adapter 7))
    `((if (== tid (u 0))
        ((decl float rms_cur (ref metrics_in (int 0)))
         (decl float d1_sq   (ref metrics_in (int 1)))
         (decl float d2_sq   (ref metrics_in (int 2)))
         (decl float d3_sq   (ref metrics_in (int 3)))
         (decl uint step_idx        (ref bellman_u32 (int 0)))
         (decl uint max_steps       (ref bellman_u32 (int 1)))
         (decl uint live_h_mbits    (ref bellman_u32 (int 2)))
         (decl uint calm_h_mbits    (ref bellman_u32 (int 3)))
         (decl uint total_cost      (ref bellman_u32 (int 4)))
         (decl uint step_cost       (ref bellman_u32 (int 5)))
         (decl uint cur_acc         (ref bellman_u32 (int 6)))
         (decl uint marg_gain       (ref bellman_u32 (int 7)))
         (decl uint blk_width       (ref bellman_u32 (int 8)))
         ;; In-kernel step-0 anchor resolution (`step0_eff_anchor_eq_two_cb`):
         ;; fuses Step 0 from 2 Command Buffers / 2 GPU syncs down to 1 CB / 1 sync
         ;; with 0-ULP bitwise parity to host anchor initialization.
         (decl float eff_anchor
           (?: (> rms_anchor (f 0.0))
               rms_anchor
               (?: (> rms_cur (f 0.0)) rms_cur (f 1.0))))
         (decl uint v (u 0))
         (if (and (== trained_adapter (u 0))
                  (or (<= rms_cur (f 0.0))
                      (> rms_cur (* eff_anchor max_drift_ratio))
                      (> eff_anchor (* rms_cur max_drift_ratio))))
           ((set! v (u 3)))
           ((if (<= live_h_mbits calm_h_mbits)
              ((set! v (u 1)))
              ((if (or (and (>= step_idx (u 1)) (<= d1_sq cycle_eps_sq))
                       (and (>= step_idx (u 2)) (<= d2_sq cycle_eps_sq))
                       (and (>= step_idx (u 3)) (<= d3_sq cycle_eps_sq))
                       (>= (+ step_idx (u 1)) max_steps))
                 ((set! v (u 2)))
                 ((if (and (> cur_acc (u 0))
                           (> marg_gain (u 0))
                           (<= (+ cur_acc marg_gain) blk_width)
                           (< (* (call ulong step_cost) (call ulong cur_acc))
                              (* (call ulong marg_gain) (call ulong total_cost))))
                    ((set! v (u 0)))
                    ((set! v (u 1))))))))))
         (set! (ref verdict_out (int 0)) v)
         (set! (ref indir_args (int 0)) (?: (== v (u 0)) (u 1) (u 0)))
         (set! (ref indir_args (int 1)) (u 1))
         (set! (ref indir_args (int 2)) (u 1)))))))

;; Kernel 3: `RFC-0023 FLFS-4a` mid-denoising DFlash query-drift -> incremental SGPT indirect gate.
(def (%emit-dflash-midstep-drift-fault-gate L)
  (.call L .kernel-1d-tid 'mg_dflash_midstep_drift_fault_gate
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'Q_cur 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'Q_seed 1)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'fault_flag_out 2)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'indir_args 3)
          (.call L .const-arg 'uint  'D_q 4)
          (.call L .const-arg 'float 'seed_radius_sq 5)
          (.call L .const-arg 'uint  'delta_blocks 6))
    `(,(.call L .local-arr 'float 'sh_dsq 128)
      (decl float acc (f 0.0))
      (for (decl uint j tid) (< j D_q) (+= j (u 128))
        (decl float dq (- (ref Q_cur j) (ref Q_seed j)))
        (+= acc (* dq dq)))
      (set! (ref sh_dsq tid) acc)
      ,(.call L .local-sync)
      (for (decl uint st (u 64)) (> st (u 0)) (set! st (shr st (u 1)))
        (if (< tid st)
          ((+= (ref sh_dsq tid) (ref sh_dsq (+ tid st)))))
        ,(.call L .local-sync))
      (if (== tid (u 0))
        ((decl uint need_fault (?: (> (ref sh_dsq (int 0)) seed_radius_sq) (u 1) (u 0)))
         (set! (ref fault_flag_out (int 0)) need_fault)
         (set! (ref indir_args (int 0)) (?: (== need_fault (u 1)) delta_blocks (u 0)))
         (set! (ref indir_args (int 1)) (u 1))
         (set! (ref indir_args (int 2)) (u 1)))))))

(def (emit-latent-loop-bellman-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-latent-rms-sphere-guard-and-tap lowering)
    (%emit-latent-bellman-loop-gate        lowering)
    (%emit-dflash-midstep-drift-fault-gate lowering)))
