;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `S-Tile-Lang` GPU Kernels for `SGPT` Attention-as-Page-Fault,
;;; `SRFI-226` Cone-Isolated `SI-Plasticity` (`LoRA-WY` Epilogue), and Exact
;;; `0-ULP` Chunked-WY Non-Chronological Causal Seam Refold
;;; (`kernel/tile-pipeline/features/graph-ast/sgpt-plasticity-tiles.ss`).
;;;
;;; Compiles to Metal / CUDA / ROCm / Ascend / Vulkan with ZERO new C11 primitives:
;;;   1. `mg_sgpt_gramian_outward_fault_gate`:
;;;        Evaluates Cauchy-Schwarz `Gramian` certificate (`gram_res * v_max <= delta_tol`).
;;;        On certified SRAM hit, emits `indir_args = {0, 1, 1}` (launching `0` KV page-fault
;;;        workgroups). Otherwise scans candidate `Super32` key-interval blocks using
;;;        directed-outward `max(q * k_min, q * k_max)` intersected with `DRed` liveness
;;;        and `rectificationEpoch`, preserving `Zone-0` anchors and capping faults at `K_cap`.
;;;   2. `mg_si_plasticity_lora_wy_epilogue`:
;;;        Cone-isolated rank-`r` `LoRA-WY` epilogue computing
;;;        `y_out[i] = y_base[i] + sum_k U_c[i, k] * (V_c[:, k]^T x)`
;;;        from read-only per-cone `(U_c, V_c)` tiles while sharing one immutable base
;;;        weight tile across concurrent `M-Cone` branches (`0` base-weight mutation).
;;;   3. `mg_quaternary_wy_seam_refold`:
;;;        Exact IEEE-754 single-precision (`0-ULP`) non-chronological Chunked-WY
;;;        right-affine refold with 3-tap `Short-Conv1D + mHC` boundary seam restitch.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  +sgpt-mode-sram-fastpath-ast+
  +sgpt-mode-page-fault-ast+
  emit-sgpt-plasticity-tiles-ast)

(def +sgpt-mode-sram-fastpath-ast+ 0)
(def +sgpt-mode-page-fault-ast+    1)

;; Kernel 1: Gramian Certificate + Outward Super32 Interval + DRed Indirect Page-Fault Gate.
(def (%emit-sgpt-gramian-outward-fault-gate L)
  (.call L .kernel-1d-tid 'mg_sgpt_gramian_outward_fault_gate
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'Q 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'K_min 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'K_max 2)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'page_flags 3)   ;; bit0=zone0, bit1=dred_live
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'page_epochs 4)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'fault_page_ids 5)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'indir_args 6)
          (.call L .const-arg 'uint  'num_blocks 7)
          (.call L .const-arg 'uint  'D_head 8)
          (.call L .const-arg 'uint  'gram_res 9)
          (.call L .const-arg 'uint  'v_max 10)
          (.call L .const-arg 'uint  'delta_tol 11)
          (.call L .const-arg 'uint  'query_rect_epoch 12)
          (.call L .const-arg 'float 'tau_fault 13)
          (.call L .const-arg 'uint  'fault_cap 14))
    `((if (== tid (u 0))
        ((if (<= (* (call ulong gram_res) (call ulong v_max)) (call ulong delta_tol))
           ;; Certified O(1) SRAM fast-path: launch ZERO KV page-fault workgroups.
           ((set! (ref indir_args (int 0)) (u 0))
            (set! (ref indir_args (int 1)) (u 1))
            (set! (ref indir_args (int 2)) (u 1)))
           ;; Epistemic page fault: outward interval + DRed liveness + Zone-0 pin.
           ((decl uint out_cnt (u 0))
            (for (decl uint b (u 0)) (< b num_blocks) (+= b (u 1))
              (decl uint flags (ref page_flags b))
              (decl uint is_zone0 (bit-and flags (u 1)))
              (decl uint is_live  (bit-and (shr flags (u 1)) (u 1)))
              (decl uint p_ep     (ref page_epochs b))
              (if (and (== is_live (u 1)) (== p_ep query_rect_epoch))
                ((decl float ub (f 0.0))
                 (decl ulong base_off (* (call ulong b) (call ulong D_head)))
                 (for (decl uint d (u 0)) (< d D_head) (+= d (u 1))
                   (decl float qd  (ref Q d))
                   (decl float plo (* qd (ref K_min (+ base_off (call ulong d)))))
                   (decl float phi (* qd (ref K_max (+ base_off (call ulong d)))))
                   (+= ub (?: (>= plo phi) plo phi)))
                 (decl float mag (?: (< ub (f 0.0)) (- (f 0.0) ub) ub))
                 (+= ub (+ (* mag (f 1.0e-6)) (f 1.0e-6)))
                 (if (and (or (== is_zone0 (u 1)) (> ub tau_fault))
                          (< out_cnt fault_cap))
                   ((set! (ref fault_page_ids out_cnt) b)
                    (+= out_cnt (u 1)))))))
            (set! (ref indir_args (int 0)) out_cnt)
            (set! (ref indir_args (int 1)) (u 1))
            (set! (ref indir_args (int 2)) (u 1)))))))))

;; Kernel 2: Cone-Isolated Rank-`r` `LoRA-WY` Epilogue (`y_out = y_base + U_c * (V_c^T * x)`).
(def (%emit-si-plasticity-lora-wy-epilogue L)
  (.call L .kernel-1d-tid 'mg_si_plasticity_lora_wy_epilogue
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'y_base 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'x_in 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'U_cone 2)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'V_cone 3)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'y_out 4)
          (.call L .const-arg 'uint 'D_dim 5)
          (.call L .const-arg 'uint 'R_rank 6))
    `(,(.call L .local-arr 'float 'sh_proj 16)
      ,(.call L .local-arr 'float 'sh_red 128)
      ;; Projection pass: Reduce `proj[k] = V_cone[:, k]^T * x_in` for k in 0..R_rank-1
      (for (decl uint k (u 0)) (< k R_rank) (+= k (u 1))
        (decl float acc (f 0.0))
        (for (decl uint j tid) (< j D_dim) (+= j (u 128))
          (+= acc (* (ref V_cone (+ (* (call ulong j) (call ulong R_rank)) (call ulong k)))
                     (ref x_in j))))
        (set! (ref sh_red tid) acc)
        ,(.call L .local-sync)
        (for (decl uint st (u 64)) (> st (u 0)) (set! st (shr st (u 1)))
          (if (< tid st)
            ((+= (ref sh_red tid) (ref sh_red (+ tid st)))))
          ,(.call L .local-sync))
        (if (== tid (u 0))
          ((set! (ref sh_proj k) (ref sh_red (int 0)))))
        ,(.call L .local-sync))
      ;; Epilogue pass: Compute `y_out[i] = y_base[i] + sum_k U_cone[i, k] * sh_proj[k]`
      (for (decl uint i tid) (< i D_dim) (+= i (u 128))
        (decl float yv (ref y_base i))
        (for (decl uint k (u 0)) (< k R_rank) (+= k (u 1))
          (+= yv (* (ref U_cone (+ (* (call ulong i) (call ulong R_rank)) (call ulong k)))
                    (ref sh_proj k))))
        (set! (ref y_out i) yv)))))

;; Kernel 3: Exact IEEE-754 `0-ULP` Chunked-WY Right-Affine Refold + 3-Tap Conv1D Seam Restitch.
;; Matches `quaternary-restitch-conv-seam-fvec` & `quaternary-surgical-refold-fvec` stepwise.
(def (%emit-quaternary-wy-seam-refold L)
  (.call L .kernel-2d 'mg_quaternary_wy_seam_refold
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 's_base 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'r_tap0 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'r_tap1 2)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'r_tap2 3)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'inject_b 4)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'first_tok 5)
          (.call L .buf-arg (.call L .gptr-rw 'float) 's_out 6)
          (.call L .const-arg 'uint  'D_dim 7)
          (.call L .const-arg 'float 'decay_a 8)
          (.call L .const-arg 'float 'theta_scale 9))
    `((decl uint tid (+ (shl sg (int 5)) lane))
      (decl uint i (+ (* ,(.call L .gid-x) (u 128)) tid))
      (if (< i D_dim)
        ((decl float t0 (* (f 0.25) (ref r_tap0 i)))
         (decl float t1 (* (f 0.25) (ref r_tap1 i)))
         (decl float t2 (* (f 0.25) (ref r_tap2 i)))
         (decl float t3 (* (f 0.25) (ref first_tok i)))
         (decl float s0 (+ t0 t1))
         (decl float s1 (+ s0 t2))
         (decl float s2 (+ s1 t3))
         (decl float seam (* s2 theta_scale))
         (decl float scaled (* decay_a (ref s_base i)))
         (decl float mid (+ scaled (ref inject_b i)))
         (set! (ref s_out i) (+ mid seam)))))))

(def (emit-sgpt-plasticity-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-sgpt-gramian-outward-fault-gate lowering)
    (%emit-si-plasticity-lora-wy-epilogue  lowering)
    (%emit-quaternary-wy-seam-refold       lowering)))
