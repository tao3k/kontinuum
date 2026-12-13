;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Banked-State Hybrid GDN Multi-Session MIMO Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/banked-gdn-mimo-tiles.ss`).
;;;
;;; Formal Proof Anchor: Lean 4 Theorem 23
;;; (`bt8s_banked_gdn_mimo_disjoint_state_and_linear_bpat`).
;;;
;;; Executes `K` (`1 <= K <= 8`) independent heterogeneous concurrent streams in
;;; parallel over disjoint per-stream recurrent banks `conv_bank[K, n_ch, 4]` and
;;; `S_bank[K, nv, 128, 128]` with bit-identical FP32 FMA reduction order to solo
;;; `B = 1` (`mg_gdn_conv1d_silu_b` / `mg_gdn_recurrence_b1`) -> `100% 0-ULP`!
;;;
;;; Strictly ZERO raw vendor GPU tokens (`TileLoweringBase.` across Metal, CUDA,
;;; ROCm, Ascend CANN, Vulkan Compute), ZERO C/FFI, ZERO digits in filename.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/tile-lang/objects)

(export
  emit-banked-gdn-mimo-tiles-ast)

(def (%sym p i) (string->symbol (string-append p (number->string i))))

;;; =========================================================================
;;; 1. Banked Causal Conv1d + SiLU (`mg_gdn_conv1d_silu_mimo_b`)
;;;    Grid: `(ceil(n_ch / 256), K, 1)`, TG: `(256, 1, 1)`.
;;;    Stream `b = gid_y` accesses ONLY `conv_bank[(b * n_ch + ch) * 4 .. +3]`.
;;; =========================================================================

(def (%emit-gdn-conv1d-silu-mimo L)
  (.call L .kernel-2d-tid 'mg_gdn_conv1d_silu_mimo_b
    (list (.call L .buf-arg (.call L .gptr-rw 'float) 'qkv 0)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'conv_bank 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'conv_w 2)
          (.call L .const-arg 'uint 'n_ch 3)
          (.call L .const-arg 'uint 'qkv_stride 4)
          (.call L .const-arg 'uint 'K 5)
          (.call L .const-arg 'uint 'write_flag 6))
    `((decl uint ch (+ (* ,(.call L .gid-x) (u 256)) tid))
      (decl uint b  ,(.call L .gid-y))
      (if (or (>= ch n_ch) (>= b K)) ((return)))
      (decl ulong st_off (* (+ (* (call ulong b) (call ulong n_ch)) (call ulong ch)) (ul 4)))
      (decl ,(.call L .gptr-rw 'float) st (+ conv_bank st_off))
      (decl ,(.call L .gptr-ro 'float) w  (+ conv_w (* (call ulong ch) (ul 4))))
      (decl float s0 (ref st (int 1)))
      (decl float s1 (ref st (int 2)))
      (decl float s2 (ref st (int 3)))
      (decl ulong q_off (+ (* (call ulong b) (call ulong qkv_stride)) (call ulong ch)))
      (decl float s3 (ref qkv q_off))
      (decl float w0 (ref w (int 0)))
      (decl float w1 (ref w (int 1)))
      (decl float w2 (ref w (int 2)))
      (decl float w3 (ref w (int 3)))
      (set! (ref qkv q_off)
            (call mg_silu (+ (+ (+ (* s0 w0) (* s1 w1)) (* s2 w2)) (* s3 w3))))
      (if (or (== write_flag (u 1))
              (!= (bit-and write_flag (shl (u 1) (+ b (u 1)))) (u 0)))
        ((set! (ref st (int 0)) s0)
         (set! (ref st (int 1)) s1)
         (set! (ref st (int 2)) s2)
         (set! (ref st (int 3)) s3))))))

;;; =========================================================================
;;; 2. Banked Single-Pass Register-Resident GDN Recurrence (`mg_gdn_recurrence_mimo_b`)
;;;    Grid: `(nv, K, 1)`, TG: `(512, 1, 1)` (`3 KiB` SRAM/TG, fused RMSNorm+Gate!).
;;;    Stream `b = gid_y`, head `hv = gid_x` accesses ONLY `S_bank[(b * nv + hv) * 16384]`,
;;;    sharing the EXACT FMA & reduction tree of `mg_gdn_recurrence_b1` (`0-ULP`!).
;;; =========================================================================

(def (%emit-gdn-recurrence-mimo L)
  (.call L .kernel-2d-tid 'mg_gdn_recurrence_mimo_b
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'qkv_gate 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'ba 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'ssm_a 2)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'dt_bias 3)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'ssm_norm 4)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'S_bank 5)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'y_out 6)
          (.call L .const-arg 'uint 'nk 7)
          (.call L .const-arg 'uint 'nv 8)
          (.call L .const-arg 'uint 'dk 9)
          (.call L .const-arg 'uint 'K 10)
          (.call L .const-arg 'uint 'gate_act 11)
          (.call L .const-arg 'float 'eps 12))
    `((decl uint hv ,(.call L .gid-x))
      (decl uint b  ,(.call L .gid-y))
      (if (or (>= hv nv) (>= b K)) ((return)))
      (decl uint hk (% hv nk))
      (decl uint g (shr tid (u 7)))
      (decl uint j (bit-and tid (u 127)))
      (decl uint act_k (bit-and gate_act (u 1)))
      (decl bool write_s
        (and (== (bit-and gate_act (u 2)) (u 0))
             (or (== (bit-and gate_act (u 4)) (u 0))
                 (!= (bit-and (shr gate_act (+ (u 8) b)) (u 1)) (u 0)))))
      (decl ulong qkv_stride (* (+ (* (ul 2) (call ulong nk)) (* (ul 2) (call ulong nv))) (ul 128)))
      (decl ,(.call L .gptr-ro 'float) qkv_b (+ qkv_gate (* (call ulong b) qkv_stride)))
      (decl ,(.call L .gptr-ro 'float) ba_b  (+ ba (* (* (call ulong b) (ul 2)) (call ulong nv))))
      ,(.call L .local-arr 'float 'q_sh 128)
      ,(.call L .local-arr 'float 'k_sh 128)
      ,(.call L .local-arr 'float 'sh_red 512)
      ,(.call L .local-arr 'float 'sh_sq 4)
      (if (== g (u 0))
        ((set! (ref q_sh j) (ref qkv_b (+ (* hk (u 128)) j)))
         (set! (ref k_sh j) (ref qkv_b (+ (* (+ nk hk) (u 128)) j)))))
      ,(.call L .local-sync)
      (decl float beta  (call mg_sig (ref ba_b hv)))
      (decl float decay (call exp (* (ref ssm_a hv) (call mg_softplus (+ (ref ba_b (+ nv hv)) (ref dt_bias hv))))))
      (decl ulong s_base (* (+ (* (call ulong b) (call ulong nv)) (call ulong hv)) (ul 16384)))
      (decl ,(.call L .gptr-rw 'float) S (+ S_bank s_base))
      (decl uint r0 (* g (u 32)))
      (decl ,(.call L .gptr-rw 'float) Sp (+ S (+ (* r0 (u 128)) j)))
      (decl float p_part (f 0.0))
      ,@(let ((g4s '(0 1 2 3 4 5 6 7)))
          (apply append
            (map (lambda (gi)
                   (let* ((rb (* gi 4))
                          (sv (%sym "s_" gi)))
                     `((decl float4 ,sv
                             (call float4
                               (ref Sp (u ,(* rb 128)))
                               (ref Sp (u ,(* (+ rb 1) 128)))
                               (ref Sp (u ,(* (+ rb 2) 128)))
                               (ref Sp (u ,(* (+ rb 3) 128)))))
                       (+= p_part ,(.call L .dot sv
                                          `(call float4
                                             (ref k_sh (+ r0 (u ,rb)))
                                             (ref k_sh (+ r0 (u ,(+ rb 1))))
                                             (ref k_sh (+ r0 (u ,(+ rb 2))))
                                             (ref k_sh (+ r0 (u ,(+ rb 3))))))))))
                 g4s)))
      (set! (ref sh_red tid) p_part)
      ,(.call L .local-sync)
      (decl float p_tot (+ (+ (ref sh_red j) (ref sh_red (+ j (u 128))))
                           (+ (ref sh_red (+ j (u 256))) (ref sh_red (+ j (u 384))))))
      (decl float v_j (ref qkv_b (+ (* (+ (* (u 2) nk) hv) (u 128)) j)))
      (decl float delta (* beta (- v_j (* decay p_tot))))
      (decl float y_part (f 0.0))
      ,@(let ((g4s '(0 1 2 3 4 5 6 7)))
          (apply append
            (map (lambda (gi)
                   (let* ((rb (* gi 4))
                          (sv (%sym "s_" gi))
                          (nv-s (%sym "sn_" gi)))
                     `((decl float4 ,nv-s
                             (+ (* ,sv decay)
                                (* (call float4
                                     (ref k_sh (+ r0 (u ,rb)))
                                     (ref k_sh (+ r0 (u ,(+ rb 1))))
                                     (ref k_sh (+ r0 (u ,(+ rb 2))))
                                     (ref k_sh (+ r0 (u ,(+ rb 3)))))
                                   delta)))
                       (if write_s
                         ((set! (ref Sp (u ,(* rb 128)))       (field ,nv-s x))
                          (set! (ref Sp (u ,(* (+ rb 1) 128))) (field ,nv-s y))
                          (set! (ref Sp (u ,(* (+ rb 2) 128))) (field ,nv-s z))
                          (set! (ref Sp (u ,(* (+ rb 3) 128))) (field ,nv-s w))))
                       (+= y_part ,(.call L .dot nv-s
                                          `(call float4
                                             (ref q_sh (+ r0 (u ,rb)))
                                             (ref q_sh (+ r0 (u ,(+ rb 1))))
                                             (ref q_sh (+ r0 (u ,(+ rb 2))))
                                             (ref q_sh (+ r0 (u ,(+ rb 3))))))))))
                 g4s)))
      (set! (ref sh_red tid) y_part)
      ,(.call L .local-sync)
      (if (== g (u 0))
        ((decl float yt (+ (+ (ref sh_red j) (ref sh_red (+ j (u 128))))
                           (+ (ref sh_red (+ j (u 256))) (ref sh_red (+ j (u 384))))))
         (decl float ws ,(.call L .warp-sum '(* yt yt)))
         (if (== lane (u 0)) ((set! (ref sh_sq sg) ws)))
         (set! (ref sh_red j) yt)))
      ,(.call L .local-sync)
      (if (== g (u 0))
        ((decl float yt (ref sh_red j))
         (decl float tot (+ (+ (ref sh_sq (int 0)) (ref sh_sq (int 1)))
                            (+ (ref sh_sq (int 2)) (ref sh_sq (int 3)))))
         (decl float inv (call rsqrt (+ (/ tot (f 128.0)) eps)))
         (decl float z_j (ref qkv_b (+ (* (+ (+ (* (u 2) nk) nv) hv) (u 128)) j)))
         (decl float gg (?: (== act_k (u 0)) (call mg_sig z_j) (call mg_silu z_j)))
         (decl ulong y_idx (+ (* (+ (* (call ulong b) (call ulong nv)) (call ulong hv)) (ul 128)) (call ulong j)))
         (set! (ref y_out y_idx) (* (* (* yt inv) (ref ssm_norm j)) gg)))))))

(def (emit-banked-gdn-mimo-tiles-ast (lowering MetalTileLowering.))
  (list (%emit-gdn-conv1d-silu-mimo lowering)
        (%emit-gdn-recurrence-mimo lowering)))
