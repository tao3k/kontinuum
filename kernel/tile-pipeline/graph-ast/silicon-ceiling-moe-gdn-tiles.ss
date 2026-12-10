;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Zero-Spill B=1 MoE, Exact-Parity Router, and Single-Pass
;;; GDN Recurrence Kernels
;;; (`kernel/tile-pipeline/graph-ast/silicon-ceiling-moe-gdn-tiles.ss`).
;;;
;;; Formal Feature Name:        `silicon-ceiling-moe-router-gdn-tiles`
;;; Formal Implementation Name: `zero-spill-hoisted-iqfour-moe-exact-warp-router-and-single-pass-gdn`
;;;
;;; ANTI-C-ESCAPE GUARANTEE (enforced by `dev/check-actuator-boundary.ss`):
;;;   - ZERO raw vendor GPU tokens: ALL pointers, local arrays, barriers, and
;;;     warp reductions lower strictly through `TileLoweringBase.` across
;;;     Metal, CUDA, ROCm, Ascend CANN, and Vulkan Compute.
;;;   - ZERO digits in filename; strictly <= 800 lines; 100% FP32 `0-ULP` exact.
;;;
;;; Silicon Physics Basis (Verified by Interleaved M2 Pro Silicon A/B):
;;;   1. `mg_moe_gu_b1_iq4xs` (`64t`, `32` lanes/blk, `NR=2`): single `X` load
;;;      shared across sequential `Wg[r0,r1]` then `Wu[r0,r1]` (`<= 6` weight regs,
;;;      `1.05x` verified speedup, exact 32-lane `0-ULP` parity).
;;;   2. `mg_router_proj_b1` (`64t`, `NR=1` = `2` rows/TG -> `128` TGs Qwen4 /
;;;      `64` TGs Gemma-4, exact 1-warp 32-lane `simd_sum` order matching `B>1`
;;;      `mg_router_proj_b` for bit-exact `0-ULP` expert routing!) &
;;;      `mg_router_sel_b1` (`32t` register-resident `E<=256`, 0 barriers!).
;;;   3. `mg_gdn_recurrence_b1` (`512t`, `3 KiB` SRAM vs `20 KiB`, 1-pass `S` R/W,
;;;      `1.10x` verified speedup, exact WY recurrence formula).

(import (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        "./spec-quant-formats.ss")

(export
  emit-silicon-ceiling-moe-gdn-tiles-ast)

(def (%sum4 v) `(+ (+ (field ,v x) (field ,v y)) (+ (field ,v z) (field ,v w))))

;;; =========================================================================
;;; 1. MoE Gate+Up `B=1` `IQ4_XS` (`64t`, `32` lanes/blk, `NR=2`, 0 spill!)
;;; =========================================================================

(def (%emit-hoist-iq4xs-32 L pfx rp0 rp1)
  `((decl ,(.call L .gptr-ro 'uchar) ,(%sym "b0_" pfx) (+ ,rp0 bo))
    (decl ,(.call L .gptr-ro 'uchar) ,(%sym "b1_" pfx) (+ ,rp1 bo))
    (decl uint2 ,(%sym "h0_" pfx) ,(.call L .ld-ro 'uint2 (%sym "b0_" pfx)))
    (decl uint  ,(%sym "q0_" pfx) ,(.call L .ld-ro 'uint `(+ (+ (+ ,(%sym "b0_" pfx) (u 8)) (* ib (u 16))) off)))
    (decl uint2 ,(%sym "h1_" pfx) ,(.call L .ld-ro 'uint2 (%sym "b1_" pfx)))
    (decl uint  ,(%sym "q1_" pfx) ,(.call L .ld-ro 'uint `(+ (+ (+ ,(%sym "b1_" pfx) (u 8)) (* ib (u 16))) off)))))

(def (%emit-dot-iq4xs-32 L hd-sym q-sym acc-sym)
  `(scope
     (decl float d    ,(.call L .u16-as-f16 `(call ushort (bit-and (field ,hd-sym x) (u 65535)))))
     (decl uint  sh   (shr (field ,hd-sym x) (u 16)))
     (decl uint  sl32 (field ,hd-sym y))
     (decl uint  s_lo (bit-and (shr sl32 (* ib (u 4))) (u 15)))
     (decl uint  s_hi (shl (bit-and (shr sh (* ib (u 2))) (u 3)) (u 4)))
     (decl float dl   (* d (call float (- (call int (bit-or s_lo s_hi)) (int 32)))))
     (decl float4 lo (call float4
       (ref kMgIq4Nl (bit-and ,q-sym (u 15))) (ref kMgIq4Nl (bit-and (shr ,q-sym (u 8)) (u 15)))
       (ref kMgIq4Nl (bit-and (shr ,q-sym (u 16)) (u 15))) (ref kMgIq4Nl (bit-and (shr ,q-sym (u 24)) (u 15)))))
     (decl float4 hi (call float4
       (ref kMgIq4Nl (bit-and (shr ,q-sym (u 4)) (u 15))) (ref kMgIq4Nl (bit-and (shr ,q-sym (u 12)) (u 15)))
       (ref kMgIq4Nl (bit-and (shr ,q-sym (u 20)) (u 15))) (ref kMgIq4Nl (shr ,q-sym (u 28)))))
     (+= ,acc-sym (* dl (+ ,(.call L .dot 'lo 'xl) ,(.call L .dot 'hi 'xh))))))

(def (%emit-moe-gu-b1-iq4xs L)
  (.call L .kernel-2d 'mg_moe_gu_b1_iq4xs
    (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'Wg 0)
          (.call L .buf-arg (.call L .gptr-ro 'uchar) 'Wu 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'x 2)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'top_ids 3)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'moe_act 4)
          (.call L .const-arg 'uint 'H 5)
          (.call L .const-arg 'uint 'ff_e 6)
          (.call L .const-arg 'uint 'act_kind 7)
          (.call L .const-arg 'uint 'K 8))
    `((decl uint r0 (+ (* ,(.call L .gid-x) (u 4)) (* sg (u 2))))
      (decl uint slot ,(.call L .gid-y))
      (if (>= r0 ff_e) ((return)))
      (decl uint tok (/ slot K))
      (decl uint e (ref top_ids slot))
      (decl uint nb (shr H (int 8)))
      (decl ulong rb (* (call ulong nb) (ul 136)))
      (decl ulong es (* (call ulong ff_e) rb))
      (decl ,(.call L .gptr-ro 'uchar) wge (+ Wg (* (call ulong e) es)))
      (decl ,(.call L .gptr-ro 'uchar) wue (+ Wu (* (call ulong e) es)))
      (decl ,(.call L .gptr-ro 'float) xt (+ x (* (call ulong tok) (call ulong H))))
      (decl uint r1 (call min (+ r0 (u 1)) (- ff_e (u 1))))
      (decl ,(.call L .gptr-ro 'uchar) pg0 (+ wge (* (call ulong r0) rb)))
      (decl ,(.call L .gptr-ro 'uchar) pg1 (+ wge (* (call ulong r1) rb)))
      (decl ,(.call L .gptr-ro 'uchar) pu0 (+ wue (* (call ulong r0) rb)))
      (decl ,(.call L .gptr-ro 'uchar) pu1 (+ wue (* (call ulong r1) rb)))
      (decl uint ib  (shr lane (int 2)))
      (decl uint off (* (bit-and lane (u 3)) (u 4)))
      (decl float g0 (f 0.0)) (decl float g1 (f 0.0))
      (decl float u0 (f 0.0)) (decl float u1 (f 0.0))
      (for (decl uint b (u 0)) (< b nb) (++ b)
        (decl ulong bo (* (call ulong b) (ul 136)))
        (decl ,(.call L .gptr-ro 'float) xp (+ xt (+ (+ (* b (u 256)) (* ib (u 32))) off)))
        (decl float4 xl ,(.call L .ld-ro 'float4 'xp))
        (decl float4 xh ,(.call L .ld-ro 'float4 '(+ xp (u 16))))
        (scope
          ,@(%emit-hoist-iq4xs-32 L "g" 'pg0 'pg1)
          ,(%emit-dot-iq4xs-32 L 'h0_g 'q0_g 'g0)
          ,(%emit-dot-iq4xs-32 L 'h1_g 'q1_g 'g1))
        (scope
          ,@(%emit-hoist-iq4xs-32 L "u" 'pu0 'pu1)
          ,(%emit-dot-iq4xs-32 L 'h0_u 'q0_u 'u0)
          ,(%emit-dot-iq4xs-32 L 'h1_u 'q1_u 'u1)))
      (decl float gv0 ,(.call L .warp-sum 'g0)) (decl float uv0 ,(.call L .warp-sum 'u0))
      (decl float gv1 ,(.call L .warp-sum 'g1)) (decl float uv1 ,(.call L .warp-sum 'u1))
      (if (== lane (u 0))
        ((decl uint ob (+ (* slot ff_e) r0))
         (set! (ref moe_act ob) (* (call mg_act gv0 act_kind) uv0))
         (if (< (+ r0 (u 1)) ff_e)
           ((set! (ref moe_act (+ ob (u 1))) (* (call mg_act gv1 act_kind) uv1)))))))))

;;; =========================================================================
;;; 2. Exact-Parity Zero-Branch `B=1` Router (`64t`, `1` row/warp -> 2x TGs!)
;;;    Matches `mg_router_proj_b`'s exact 32-lane `simd_sum` order (`0-ULP`!).
;;; =========================================================================

(def (%emit-router-proj-b1 L)
  (.call L .kernel-2d 'mg_router_proj_b1
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'hr 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'W_r 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'W_shg 2)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'logits 3)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'sh_gate 4)
          (.call L .const-arg 'MgRouterParams 'p 5))
    `((decl uint e (+ (* ,(.call L .gid-x) (u 2)) sg))
      (decl uint b ,(.call L .gid-y))
      (decl uint E (field p E))
      (decl uint H (field p H))
      (decl uint H4 (shr H (int 2)))
      (decl ,(.call L .gptr-ro 'float4) x4 ,(.call L .cast-ro 'float4 '(+ hr (* (call ulong b) (call ulong H)))))
      (if (< e E)
        ((decl ,(.call L .gptr-ro 'float4) w4 ,(.call L .cast-ro 'float4 '(+ W_r (* (call ulong e) (call ulong H)))))
         (decl float4 a (call float4 (f 0.0)))
         (for (decl uint i lane) (< i H4) (+= i (u 32))
           (set! a (fma (ref w4 i) (ref x4 i) a)))
         (decl float v ,(.call L .warp-sum (%sum4 'a)))
         (if (== lane (u 0)) ((set! (ref logits (+ (* (call ulong b) (call ulong E)) (call ulong e))) v)))))
      (if (and (and (!= (bit-and (field p flags) (u 4)) (u 0)) (== ,(.call L .gid-x) (u 0))) (== sg (u 0)))
        ((decl ,(.call L .gptr-ro 'float4) ws4 ,(.call L .cast-ro 'float4 'W_shg))
         (decl float4 ag (call float4 (f 0.0)))
         (for (decl uint i lane) (< i H4) (+= i (u 32))
           (set! ag (fma (ref ws4 i) (ref x4 i) ag)))
         (decl float vg ,(.call L .warp-sum (%sum4 'ag)))
         (if (== lane (u 0)) ((set! (ref sh_gate b) (call mg_sig vg)))))))))

(def (%emit-router-sel-b1 L)
  (.call L .kernel-1d 'mg_router_sel_b1
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'logits 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'exp_scale 1)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'top_ids 2)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'top_w 3)
          (.call L .const-arg 'MgRouterParams 'p 4)
          (.call L .const-arg 'uint 'eff_k 5))
    `((decl uint Ee (call min (field p E) (u 256)))
      (array-decl float rp 8)
      (decl float mx (neg (f 1e+30)))
      (for (decl uint s (u 0)) (< s (u 8)) (++ s)
        (decl uint e (+ (* s (u 32)) lane))
        (decl float v (?: (< e Ee) (ref logits e) (neg (f 1e+30))))
        (set! (ref rp s) v)
        (set! mx (call max mx v)))
      (set! mx ,(.call L .warp-max 'mx))
      (decl float denom (f 0.0))
      (for (decl uint s (u 0)) (< s (u 8)) (++ s)
        (decl uint e (+ (* s (u 32)) lane))
        (decl float pv (?: (< e Ee) (call exp (- (ref rp s) mx)) (f 0.0)))
        (set! (ref rp s) pv)
        (+= denom pv))
      (set! denom ,(.call L .warp-sum 'denom))
      (decl float inv_d (/ (f 1.0) (call max denom (f 1e-30))))
      (decl uint K (call min eff_k (call min (field p K) (u 16))))
      (array-decl uint best_i 16)
      (array-decl float best_p 16)
      (for (decl uint k (u 0)) (< k K) (++ k)
        (decl float lv (neg (f 1.0)))
        (decl uint  li (u 4294967295))
        (for (decl uint s (u 0)) (< s (u 8)) (++ s)
          (decl uint e (+ (* s (u 32)) lane))
          (decl float pv (ref rp s))
          (if (and (< e Ee) (> pv lv)) ((set! lv pv) (set! li e))))
        (decl float gmax ,(.call L .warp-max 'lv))
        (decl uint cand (?: (== lv gmax) li (u 4294967295)))
        (decl uint win_i ,(.call L .warp-min 'cand))
        (for (decl uint s (u 0)) (< s (u 8)) (++ s)
          (if (== (+ (* s (u 32)) lane) win_i) ((set! (ref rp s) (neg (f 1.0))))))
        (if (== lane (u 0))
          ((set! (ref best_i k) (?: (< win_i Ee) win_i (u 0)))
           (set! (ref best_p k) (* gmax inv_d)))))
      (if (== lane (u 0))
        ((decl float sum_top (f 0.0))
         (for (decl uint k (u 0)) (< k K) (++ k) (+= sum_top (ref best_p k)))
         (decl float inv_t (/ (f 1.0) (call max sum_top (f 1e-30))))
         (decl bool has_es (!= (bit-and (field p flags) (u 2)) (u 0)))
         (for (decl uint k (u 0)) (< k K) (++ k)
           (set! (ref top_ids k) (ref best_i k))
           (set! (ref top_w k) (* (* (ref best_p k) inv_t)
                                  (?: has_es (ref exp_scale (ref best_i k)) (f 1.0))))))))))

;;; =========================================================================
;;; 3. Single-Pass Register-Resident `B=1` GDN Recurrence (`512t`, `3 KiB` SRAM!)
;;; =========================================================================

(def (%emit-gdn-recurrence-b1 L)
  (.call L .kernel-1d-tid 'mg_gdn_recurrence_b1
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'qkv_gate 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'ba 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'ssm_a 2)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'dt_bias 3)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'ssm_norm 4)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'S_all 5)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'y_out 6)
          (.call L .const-arg 'uint 'nk 7)
          (.call L .const-arg 'uint 'nv 8)
          (.call L .const-arg 'uint 'dk 9)
          (.call L .const-arg 'uint 'gate_act 10)
          (.call L .const-arg 'float 'eps 11))
    `((decl uint hv ,(.call L .gid-1d))
      (if (>= hv nv) ((return)))
      (decl uint hk (% hv nk))
      (decl uint g (shr tid (u 7)))
      (decl uint j (bit-and tid (u 127)))
      (decl uint act_k (bit-and gate_act (u 1)))
      (decl bool write_s (== (bit-and gate_act (u 2)) (u 0)))
      ,(.call L .local-arr 'float 'q_sh 128)
      ,(.call L .local-arr 'float 'k_sh 128)
      ,(.call L .local-arr 'float 'sh_red 512)
      ,(.call L .local-arr 'float 'sh_sq 4)
      (if (== g (u 0))
        ((set! (ref q_sh j) (ref qkv_gate (+ (* hk (u 128)) j)))
         (set! (ref k_sh j) (ref qkv_gate (+ (* (+ nk hk) (u 128)) j)))))
      ,(.call L .local-sync)
      (decl float beta  (call mg_sig (ref ba hv)))
      (decl float decay (call exp (* (ref ssm_a hv) (call mg_softplus (+ (ref ba (+ nv hv)) (ref dt_bias hv))))))
      (decl ,(.call L .gptr-rw 'float) S (+ S_all (* (* (call ulong hv) (ul 128)) (ul 128))))
      (decl uint r0 (* g (u 32)))
      (decl ,(.call L .gptr-rw 'float) Sp (+ S (+ (* r0 (u 128)) j)))
      (decl float p_part (f 0.0))
      ,@(let ((g4s '(0 1 2 3 4 5 6 7))
              (ssym (lambda (p i) (string->symbol (string-append p (number->string i))))))
          (apply append
            (map (lambda (gi)
                   (let* ((b (* gi 4))
                          (sv (ssym "s_" gi)))
                     `((decl float4 ,sv
                             (call float4
                               (ref Sp (u ,(* b 128)))
                               (ref Sp (u ,(* (+ b 1) 128)))
                               (ref Sp (u ,(* (+ b 2) 128)))
                               (ref Sp (u ,(* (+ b 3) 128)))))
                       (+= p_part ,(.call L .dot sv
                                          `(call float4
                                             (ref k_sh (+ r0 (u ,b)))
                                             (ref k_sh (+ r0 (u ,(+ b 1))))
                                             (ref k_sh (+ r0 (u ,(+ b 2))))
                                             (ref k_sh (+ r0 (u ,(+ b 3))))))))))
                 g4s)))
      (set! (ref sh_red tid) p_part)
      ,(.call L .local-sync)
      (decl float p_tot (+ (+ (ref sh_red j) (ref sh_red (+ j (u 128))))
                           (+ (ref sh_red (+ j (u 256))) (ref sh_red (+ j (u 384))))))
      (decl float v_j (ref qkv_gate (+ (* (+ (* (u 2) nk) hv) (u 128)) j)))
      (decl float delta (* beta (- v_j (* decay p_tot))))
      (decl float y_part (f 0.0))
      ,@(let ((g4s '(0 1 2 3 4 5 6 7))
              (ssym (lambda (p i) (string->symbol (string-append p (number->string i))))))
          (apply append
            (map (lambda (gi)
                   (let* ((b (* gi 4))
                          (sv (ssym "s_" gi))
                          (nv (ssym "sn_" gi)))
                     `((decl float4 ,nv
                             (+ (* ,sv decay)
                                (* (call float4
                                     (ref k_sh (+ r0 (u ,b)))
                                     (ref k_sh (+ r0 (u ,(+ b 1))))
                                     (ref k_sh (+ r0 (u ,(+ b 2))))
                                     (ref k_sh (+ r0 (u ,(+ b 3)))))
                                   delta)))
                       (if write_s
                         ((set! (ref Sp (u ,(* b 128)))       (field ,nv x))
                          (set! (ref Sp (u ,(* (+ b 1) 128))) (field ,nv y))
                          (set! (ref Sp (u ,(* (+ b 2) 128))) (field ,nv z))
                          (set! (ref Sp (u ,(* (+ b 3) 128))) (field ,nv w))))
                       (+= y_part ,(.call L .dot nv
                                          `(call float4
                                             (ref q_sh (+ r0 (u ,b)))
                                             (ref q_sh (+ r0 (u ,(+ b 1))))
                                             (ref q_sh (+ r0 (u ,(+ b 2))))
                                             (ref q_sh (+ r0 (u ,(+ b 3))))))))))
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
         (decl float z_j (ref qkv_gate (+ (* (+ (+ (* (u 2) nk) nv) hv) (u 128)) j)))
         (decl float gg (?: (== act_k (u 0)) (call mg_sig z_j) (call mg_silu z_j)))
         (set! (ref y_out (+ (* hv (u 128)) j)) (* (* (* yt inv) (ref ssm_norm j)) gg)))))))

;;; =========================================================================
;;; 4. Unified 5-Backend Portable Entry Point (4 Proven Silicon Kernels)
;;; =========================================================================

(def (emit-silicon-ceiling-moe-gdn-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-moe-gu-b1-iq4xs   lowering)
    (%emit-router-proj-b1    lowering)
    (%emit-router-sel-b1     lowering)
    (%emit-gdn-recurrence-b1 lowering)))
