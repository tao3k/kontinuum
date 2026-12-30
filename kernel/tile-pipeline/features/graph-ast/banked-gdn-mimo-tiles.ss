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
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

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

;;; =========================================================================
;;; 3. Banked Causal PLE Gate + Dilated Conv1d (`mg_ple_gate_and_conv_mimo_b`)
;;;    Grid: `(ns, K, 1)`, TG: `(256, 1, 1)`.
;;;    Stream `b = gid_y`, hyper-stream `c = gid_x` accesses ONLY its private
;;;    ring buffer `conv_hist_bank[b * ring * ns * H ..]` at causal position
;;;    `pos = tm->spine_pos0 + tm->depth[b]`, sharing the EXACT FP32 reduction
;;;    and FMA tree of `mg_ple_gate_and_conv_b` (`0-ULP` identical!).
;;; =========================================================================

(def (%emit-ple-conv-load-helper L)
  `(inline-fn float mg_load_ple_conv_mimo
     ((,(.call L .gptr-ro 'uchar) w) (uint idx) (uint tt))
     (if (== tt (u 30)) ((return (call mg_load_bf16 (+ w (* (call ulong idx) (ul 2)))))))
     (if (== tt (u 0))  ((return (ref (cast ,(.call L .gptr-ro 'float) w) idx))))
     (return (call float (call mg_load_f16 (+ w (* (call ulong idx) (ul 2))))))))

(def (%emit-ple-gate-and-conv-mimo L)
  (.call L .kernel-2d-tid 'mg_ple_gate_and_conv_mimo_b
    (list (.call L .buf-arg (.call L .gptr-rw 'float) 'h4 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'K_eng 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'V_eng 2)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'w_nq 3)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'w_nk 4)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'w_nc 5)
          (.call L .buf-arg (.call L .gptr-ro 'uchar) 'w_conv 6)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'conv_hist_bank 7)
          (.call L .buf-arg (.call L .gptr-ro 'MgEmmuKvPlan) 'tm 8)
          (.call L .const-arg 'uint 'H 9)
          (.call L .const-arg 'uint 'ns 10)
          (.call L .const-arg 'uint 'dil 11)
          (.call L .const-arg 'uint 'K 12)
          (.call L .const-arg 'float 'eps 13)
          (.call L .const-arg 'uint 'w_conv_type 14)
          (.call L .const-arg 'uint 'write_flag 15))
    `((decl uint c ,(.call L .gid-x))
      (decl uint b ,(.call L .gid-y))
      (if (or (>= c ns) (>= b K)) ((return)))
      ,(.call L .local-arr 'float 'sh0 8)
      ,(.call L .local-arr 'float 'sh1 8)
      ,(.call L .local-arr 'float 'sh2 8)
      ,(.call L .local-arr 'float 'sh3 8)
      (decl uint CH (* ns H))
      (decl uint ring (+ (* (u 3) dil) (u 1)))
      (decl uint base (* c H))
      (decl uint pos (+ (ptr-field tm spine_pos0) (ref (ptr-field tm depth) b)))
      (decl uint slot0 (% pos ring))
      (decl ulong hist_stride (* (call ulong ring) (call ulong CH)))
      (decl ,(.call L .gptr-rw 'float) chist (+ conv_hist_bank (* (call ulong b) hist_stride)))
      (decl ,(.call L .gptr-rw 'float) hb (+ (+ h4 (* (call ulong b) (call ulong CH))) (call ulong base)))
      (decl ,(.call L .gptr-ro 'float) kb (+ (+ K_eng (* (call ulong b) (call ulong CH))) (call ulong base)))
      (decl ,(.call L .gptr-ro 'float) vb (+ V_eng (* (call ulong b) (call ulong H))))
      (decl bool do_write
        (or (== write_flag (u 1))
            (!= (bit-and write_flag (shl (u 1) (+ b (u 1)))) (u 0))))
      (decl float sq_q (f 0.0)) (decl float sq_k (f 0.0))
      (decl float sq_v (f 0.0)) (decl float dp_u (f 0.0))
      (if (== (bit-and H (u 3)) (u 0))
        ((decl uint H4 (shr H (int 2)))
         (decl ,(.call L .gptr-ro 'float4) h4p (cast ,(.call L .gptr-ro 'float4) hb))
         (decl ,(.call L .gptr-ro 'float4) k4p (cast ,(.call L .gptr-ro 'float4) kb))
         (decl ,(.call L .gptr-ro 'float4) v4p (cast ,(.call L .gptr-ro 'float4) vb))
         (decl ,(.call L .gptr-ro 'float4) wnq4 (cast ,(.call L .gptr-ro 'float4) (+ w_nq base)))
         (decl ,(.call L .gptr-ro 'float4) wnk4 (cast ,(.call L .gptr-ro 'float4) (+ w_nk base)))
         (decl float4 sqq4 (call float4 (f 0.0))) (decl float4 sqk4 (call float4 (f 0.0)))
         (decl float4 sqv4 (call float4 (f 0.0))) (decl float4 dp4  (call float4 (f 0.0)))
         (for (decl uint i tid) (< i H4) (+= i (u 256))
           (decl float4 qv (ref h4p i)) (decl float4 kv (ref k4p i)) (decl float4 vv (ref v4p i))
           (set! sqq4 (fma qv qv sqq4)) (set! sqk4 (fma kv kv sqk4))
           (set! sqv4 (fma vv vv sqv4)) (set! dp4 (fma (* qv (ref wnq4 i)) (* kv (ref wnk4 i)) dp4)))
         (set! sq_q (+ (+ (field sqq4 x) (field sqq4 y)) (+ (field sqq4 z) (field sqq4 w))))
         (set! sq_k (+ (+ (field sqk4 x) (field sqk4 y)) (+ (field sqk4 z) (field sqk4 w))))
         (set! sq_v (+ (+ (field sqv4 x) (field sqv4 y)) (+ (field sqv4 z) (field sqv4 w))))
         (set! dp_u (+ (+ (field dp4 x)  (field dp4 y))  (+ (field dp4 z)  (field dp4 w)))))
        ((for (decl uint i tid) (< i H) (+= i (u 256))
           (decl float qv (ref hb i)) (decl float kv (ref kb i)) (decl float vv (ref vb i))
           (+= sq_q (* qv qv)) (+= sq_k (* kv kv)) (+= sq_v (* vv vv))
           (+= dp_u (* (* qv (ref w_nq (+ base i))) (* kv (ref w_nk (+ base i))))))))
      (set! sq_q ,(.call L .warp-sum 'sq_q)) (set! sq_k ,(.call L .warp-sum 'sq_k))
      (set! sq_v ,(.call L .warp-sum 'sq_v)) (set! dp_u ,(.call L .warp-sum 'dp_u))
      (if (== lane (u 0))
        ((set! (ref sh0 sg) sq_q) (set! (ref sh1 sg) sq_k)
         (set! (ref sh2 sg) sq_v) (set! (ref sh3 sg) dp_u)))
      ,(.call L .local-sync)
      (if (== sg (u 0))
        ((decl float tq ,(.call L .warp-sum '(?: (< lane (u 8)) (ref sh0 lane) (f 0.0))))
         (decl float tk ,(.call L .warp-sum '(?: (< lane (u 8)) (ref sh1 lane) (f 0.0))))
         (decl float tv ,(.call L .warp-sum '(?: (< lane (u 8)) (ref sh2 lane) (f 0.0))))
         (decl float td ,(.call L .warp-sum '(?: (< lane (u 8)) (ref sh3 lane) (f 0.0))))
         (if (== lane (u 0))
           ((decl float inv_q (call rsqrt (+ (/ tq (call float H)) eps)))
            (decl float inv_k (call rsqrt (+ (/ tk (call float H)) eps)))
            (decl float sc (* (* (* td inv_q) inv_k) (call rsqrt (call float H))))
            (decl float gc (call mg_sig (call copysign (call sqrt (call max (call fabs sc) (f 1e-06))) sc)))
            (decl float inv_g (call rsqrt (+ (/ (* (* gc gc) tv) (call float H)) eps)))
            (set! (ref sh0 (int 0)) gc) (set! (ref sh1 (int 0)) inv_g)))))
      ,(.call L .local-sync)
      (decl float gc (ref sh0 (int 0)))
      (decl float inv_g (ref sh1 (int 0)))
      (for (decl uint i tid) (< i H) (+= i (u 256))
        (decl uint ch (+ base i))
        (decl float gv (* gc (ref vb i)))
        (decl float gn (* (* gv inv_g) (ref w_nc ch)))
        (if do_write
          ((set! (ref chist (+ (* slot0 CH) ch)) gn)))
        (decl float csum (* (call mg_load_ple_conv_mimo w_conv (+ (* ch (u 4)) (u 3)) w_conv_type) gn))
        (if (>= pos dil)
          ((+= csum (* (call mg_load_ple_conv_mimo w_conv (+ (* ch (u 4)) (u 2)) w_conv_type)
                       (ref chist (+ (* (% (- pos dil) ring) CH) ch))))))
        (if (>= pos (* (u 2) dil))
          ((+= csum (* (call mg_load_ple_conv_mimo w_conv (+ (* ch (u 4)) (u 1)) w_conv_type)
                       (ref chist (+ (* (% (- pos (* (u 2) dil)) ring) CH) ch))))))
        (if (>= pos (* (u 3) dil))
          ((+= csum (* (call mg_load_ple_conv_mimo w_conv (+ (* ch (u 4)) (u 0)) w_conv_type)
                       (ref chist (+ (* (% (- pos (* (u 3) dil)) ring) CH) ch))))))
        (+= (ref hb i) (+ gv (call mg_silu csum)))))))

(def (emit-banked-gdn-mimo-tiles-ast (lowering MetalTileLowering.))
  (list (%emit-gdn-conv1d-silu-mimo lowering)
        (%emit-gdn-recurrence-mimo lowering)
        (%emit-ple-conv-load-helper lowering)
        (%emit-ple-gate-and-conv-mimo lowering)))
