;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Barrier-Free Cross-Op Super-Stage Fusion Rewriter (`runtime/wavefront/superstage-fusion-rewriter.ss`).
;;;
;;; Grounded in Lean 4: `CrossOpSuperstageAndSparseSplitKSafety.lean`
;;; (`cs_module_layering_acyclic`, `cs_gdn_channel_partition_bijective`,
;;;  `cs_merge_norm_reg_slots_cover_all`, `[RED-NEG-CS-1..4]`, `0 sorry`, `0 axiom`):
;;;   - Pattern 1 `'gdn-conv-l2`: collapses adjacent `GDN_CONV_SILU(17) + GDN_L2NORM_QK(18)`
;;;     into a single `16 B`-SRAM `mg_gdn_conv1d_silu_l2norm_b` dispatch across ALL `B >= 1`
;;;     (linear, M-Cone, Tree-WY `ro_flag=3`, prefill), skipping cleanly when `save-r != 0`
;;;     so speculative state snapshot blits execute verbatim!
;;;   - Pattern 2 `'rmsnorm-merge`: collapses adjacent `RMSNORM(1) + MERGE_NORM_SCALE(3)`
;;;     with conservative dead-scratch proof on `b_tmp` (`pvm-scratch-buf-dead-after?`) and
;;;     strict anti-aliasing into a single `128 B`-SRAM `mg_rmsnorm_merge_norm_scale_b`
;;;     dispatch across ALL `B >= 1` (literal `0-ULP` via `fma` anti-reassociation barrier).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO new CLI flags or env vars.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (prefix-in (only-in :tao3k/kontinuum/std/decoding/objects
                            superstage-fusion-batch-admissible?)
                   dec.)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 router-proj-amx-admissible?)
        "unified-wave-compiler.ss"
        "persistent-megakernel-matcher.ss"
        "graph-dispatch-encoder.ss")

(export
  (struct-out superstage-fusion-bank)
  superstage-fusion-bank-discover!
  superstage-fusion-bank-any-plan?
  superstage-fusion-bank-install-rewriter!
  superstage-fusion-bank-restore-rewriter!
  superstage-fusion-bank-reset-stats!
  superstage-fusion-bank-stats
  SuperstageFusionRewriter.)

(def +sf-op-rmsnorm+          1)
(def +sf-op-rmsnorm-add+      2)
(def +sf-op-merge-norm-scale+ 3)
(def +sf-op-router-topk+      8)
(def +sf-op-hc-group-rmsnorm+ 12)
(def +sf-op-hc-post-inject+   15)
(def +sf-op-gdn-conv-silu+    17)
(def +sf-op-gdn-l2norm-qk+    18)
(def +sf-op-residual-add+     21)

(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

(def (%h-scratch (bid : :fixnum)) => :fixnum
  (if (and (fx>= bid 0) (fx< bid #x0FFFFFFF))
    (bitwise-ior +gpu-buf-scratch+ bid)
    +gpu-buf-none+))

(def (%h-weight (wid : :fixnum)) => :fixnum
  (if (and (fx>= wid 0) (fx< wid #x0FFFFFFF))
    (bitwise-ior +gpu-buf-weight+ wid)
    +gpu-buf-none+))

(def (%valid-w? (w : :fixnum)) => :boolean
  (and (fx>= w 0) (fx< w #x0FFFFFFF)))

(def (%rt-slot (tenc : graph-tape-encoder) (idx : :fixnum)) => :fixnum
  (let* ((fn (graph-tape-encoder-runtime-bufs-fn tenc))
         (rb (and fn (fn))))
    (if (and rb (vector? rb) (fx> (vector-length rb) idx))
      (%h-scratch (vector-ref rb idx))
      +gpu-buf-none+)))

(defstruct superstage-fusion-bank
  ((p-gdn-conv-l2        : :fixnum)
   (p-rmsnorm-merge      : :fixnum)
   (p-router-dual-norm   : :fixnum)
   (p-router-tri-norm    : :fixnum)
   (p-hc-post-norm       : :fixnum)
   (p-residual-add-rms   : :fixnum)
   (p-rmsnorm-add-rms    : :fixnum)
   (p-router-proj-b1     : :fixnum)
   (p-router-proj-b      : :fixnum)
   (p-router-proj-amx    : :fixnum)
   (p-router-sel-b       : :fixnum)
   (p-router-sel-mass    : :fixnum)
   (fusion-plan          : :vector)
   (plan-gdn-conv-l2     : :fixnum)
   (plan-rmsnorm-merge   : :fixnum)
   (plan-router-dual     : :fixnum)
   (plan-router-tri      : :fixnum)
   (plan-hc-post-norm    : :fixnum)
   (plan-residual-add-rms : :fixnum)
   (plan-rmsnorm-add-rms : :fixnum)
   (gdn-conv-l2-hits     : :fixnum)
   (rmsnorm-merge-hits   : :fixnum)
   (router-dual-hits     : :fixnum)
   (router-tri-hits      : :fixnum)
   (hc-post-norm-hits    : :fixnum)
   (residual-add-rms-hits : :fixnum)
   (rmsnorm-add-rms-hits : :fixnum)
   (dispatches-saved     : :fixnum)
   (revision             : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#superstage-fusion-bank)

(def (%resolve-slot1 (tenc : graph-tape-encoder) (name : :string)) => :fixnum
  (let ((id ((graph-tape-encoder-resolve-pso-fn tenc) 1 name -1 0 0 0 0)))
    (if (and (fixnum? id) (fx>= id 0)) id -1)))

;; Static O(N) graph scan verifying Lean 4 admissibility predicates
;; (`cs_gdn_channel_partition_bijective`, `[RED-NEG-CS-1..4]`).
(def (superstage-fusion-bank-discover! (tenc : graph-tape-encoder)) => superstage-fusion-bank
  (let* ((nops       (graph-tape-encoder-n-ops tenc))
         (read-fn    (graph-tape-encoder-read-op-fn tenc))
         (p-gdn      (%resolve-slot1 tenc "mg_gdn_conv1d_silu_l2norm_b"))
         (p-mrg      (%resolve-slot1 tenc "mg_rmsnorm_merge_norm_scale_b"))
         (p-rdual    (%resolve-slot1 tenc "mg_router_dual_norm_b"))
         (p-rtri     (%resolve-slot1 tenc "mg_router_tri_norm_b"))
         (p-hcpn     (%resolve-slot1 tenc "mg_hc_post_inject_rmsnorm_b"))
         (p-res-rms  (%resolve-slot1 tenc "mg_residual_add_rmsnorm_b"))
         (p-rn-rms   (%resolve-slot1 tenc "mg_rmsnorm_add_rmsnorm_b"))
         (p-rproj-b1 (%resolve-slot1 tenc "mg_router_proj_b1"))
         (p-rproj-b  (%resolve-slot1 tenc "mg_router_proj_b"))
         (p-rproj-ax (%resolve-slot1 tenc "mg_router_proj_amx_b"))
         (p-rsel-b   (%resolve-slot1 tenc "mg_router_sel_b"))
         (p-rsel-m   (%resolve-slot1 tenc "mg_router_sel_mass_b"))
         (ops        (make-vector nops #f))
         (plan       (make-vector nops #f))
         (n-gdn      0)
         (n-mrg      0)
         (n-rd       0)
         (n-rt       0)
         (n-hcpn     0)
         (n-res-rms  0)
         (n-rn-rms   0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
        (read-fn i v)
        (vector-set! ops i v)))
    (let ((read-op (lambda (idx) (vector-ref ops idx))))
      (let lp ((i 0))
        (when (fx< (fx+ i 1) nops)
          (let* ((o0 (vector-ref ops i))
                 (o1 (vector-ref ops (fx+ i 1)))
                 (k0 (u32vector-ref o0 0))
                 (k1 (u32vector-ref o1 0)))
            (cond
              ;; Pattern 1: `GDN_CONV_SILU(17) + GDN_L2NORM_QK(18)` -> `mg_gdn_conv1d_silu_l2norm_b`
              ((and (fx>= p-gdn 0)
                    (fx= k0 +sf-op-gdn-conv-silu+)
                    (fx= k1 +sf-op-gdn-l2norm-qk+))
               (let* ((qkv0 (u32vector-ref o0 1))
                      (st0  (u32vector-ref o0 2))
                      (w0   (u32vector-ref o0 9))
                      (n-ch (u32vector-ref o0 25))
                      (s0   (u32vector-ref o0 37))
                      (qkv1 (u32vector-ref o1 1))
                      (nk   (u32vector-ref o1 25))
                      (dk   (u32vector-ref o1 26))
                      (s1   (u32vector-ref o1 37))
                      (eps1 (u32vector-ref o1 33)))
                 (if (and (pvm-valid-buf? qkv0) (pvm-valid-buf? st0) (%valid-w? w0)
                          (fx= qkv1 qkv0) (fx= s1 s0) (fx> s0 0) (fx= (fxmodulo s0 4) 0)
                          (fx= dk 128) (fx> n-ch 0) (fx= (fxmodulo n-ch 128) 0)
                          (fx> nk 0) (fx<= (fx* 2 nk dk) n-ch))
                   (begin
                     (vector-set! plan i
                       (vector 'gdn-conv-l2 qkv0 st0 w0 n-ch (fxquotient s0 4) nk dk eps1))
                     (set! n-gdn (fx+ n-gdn 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              ;; Pattern 2: `RMSNORM(1) + MERGE_NORM_SCALE(3)` -> `mg_rmsnorm_merge_norm_scale_b`
              ((and (fx>= p-mrg 0)
                    (fx= k0 +sf-op-rmsnorm+)
                    (fx= k1 +sf-op-merge-norm-scale+))
               (let* ((src-m  (u32vector-ref o0 1))
                      (b-tmp  (u32vector-ref o0 2))
                      (w-m    (u32vector-ref o0 9))
                      (H0     (u32vector-ref o0 25))
                      (eps-m  (u32vector-ref o0 33))
                      (yd     (u32vector-ref o1 1))
                      (ym-in  (u32vector-ref o1 2))
                      (x-dst  (u32vector-ref o1 3))
                      (w-post (u32vector-ref o1 9))
                      (w-ls   (u32vector-ref o1 10))
                      (H1     (u32vector-ref o1 25))
                      (eps-p  (u32vector-ref o1 33))
                      (has-ls (if (%valid-w? w-ls) 1 0)))
                 (if (and (pvm-valid-buf? src-m) (pvm-valid-buf? b-tmp)
                          (pvm-valid-buf? yd) (pvm-valid-buf? x-dst)
                          (%valid-w? w-m) (%valid-w? w-post)
                          (fx= ym-in b-tmp) (fx= H1 H0)
                          (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                          (not (fx= src-m b-tmp)) (not (fx= src-m x-dst))
                          (not (fx= b-tmp yd)) (not (fx= b-tmp x-dst))
                          (not (fx= yd x-dst))
                          (pvm-scratch-buf-dead-after? read-op b-tmp (fx+ i 2) nops))
                   (begin
                     (vector-set! plan i
                       (vector 'rmsnorm-merge yd src-m w-m w-post
                               (if (fx= has-ls 1) w-ls w-post)
                               x-dst H0 eps-m eps-p has-ls))
                     (set! n-mrg (fx+ n-mrg 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              ;; Pattern 3b: `ROUTER_TOPK(8) + RMSNORM(1) + RMSNORM(1)` all sharing `b0`
              ;; (`mg_router_tri_norm_b`, `0-ULP` exact, strict anti-aliasing on `dst-m1 != dst-m2`,
              ;; collapses 3 ops -> 1 norm + proj + sel, saving 2 dispatches & 4 barriers/layer!).
              ((and (fx>= p-rtri 0) (fx>= p-rproj-b 0) (fx>= p-rsel-b 0)
                    (fx< (fx+ i 2) nops)
                    (fx= k0 +sf-op-router-topk+)
                    (fx= k1 +sf-op-rmsnorm+)
                    (fx= (u32vector-ref (vector-ref ops (fx+ i 2)) 0) +sf-op-rmsnorm+))
               (let* ((o2     (vector-ref ops (fx+ i 2)))
                      (src-r  (u32vector-ref o0 1))
                      (ids-b  (u32vector-ref o0 2))
                      (tw-b   (u32vector-ref o0 3))
                      (b3-r   (u32vector-ref o0 4))
                      (w0-r   (u32vector-ref o0 9))
                      (w1-r   (u32vector-ref o0 10))
                      (w2-r   (u32vector-ref o0 11))
                      (w3-r   (u32vector-ref o0 12))
                      (H0     (u32vector-ref o0 25))
                      (E0     (u32vector-ref o0 26))
                      (K0     (u32vector-ref o0 27))
                      (flags  (u32vector-ref o0 28))
                      (eps-r  (u32vector-ref o0 33))
                      (src-m1 (u32vector-ref o1 1))
                      (dst-m1 (u32vector-ref o1 2))
                      (w-m1   (u32vector-ref o1 9))
                      (H1     (u32vector-ref o1 25))
                      (eps-m1 (u32vector-ref o1 33))
                      (src-m2 (u32vector-ref o2 1))
                      (dst-m2 (u32vector-ref o2 2))
                      (w-m2   (u32vector-ref o2 9))
                      (H2     (u32vector-ref o2 25))
                      (eps-m2 (u32vector-ref o2 33))
                      (base-ok? (and (pvm-valid-buf? src-r) (pvm-valid-buf? ids-b)
                                     (pvm-valid-buf? tw-b) (pvm-valid-buf? dst-m1)
                                     (%valid-w? w0-r) (%valid-w? w1-r) (%valid-w? w-m1)
                                     (fx= src-m1 src-r) (fx= H1 H0)
                                     (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                                     (fx> E0 0) (fx> K0 0)
                                     (not (fx= (bitwise-and flags 1) 0))
                                     (fx= eps-r eps-m1)
                                     (not (fx= dst-m1 src-r)) (not (fx= dst-m1 ids-b)) (not (fx= dst-m1 tw-b))))
                      (tri-ok?  (and base-ok?
                                     (pvm-valid-buf? dst-m2) (%valid-w? w-m2)
                                     (fx= src-m2 src-r) (fx= H2 H0) (fx= eps-r eps-m2)
                                     (not (fx= dst-m2 dst-m1))
                                     (not (fx= dst-m2 src-r)) (not (fx= dst-m2 ids-b)) (not (fx= dst-m2 tw-b)))))
                 (cond
                   (tri-ok?
                    (vector-set! plan i
                      (vector 'router-tri-norm src-r ids-b tw-b b3-r
                              w0-r w1-r w2-r w3-r dst-m1 w-m1 dst-m2 w-m2 H0 E0 K0 flags eps-r))
                    (set! n-rt (fx+ n-rt 1))
                    (lp (fx+ i 3)))
                   ((and base-ok? (fx>= p-rdual 0))
                    (vector-set! plan i
                      (vector 'router-dual-norm src-r ids-b tw-b b3-r
                              w0-r w1-r w2-r w3-r dst-m1 w-m1 H0 E0 K0 flags eps-r))
                    (set! n-rd (fx+ n-rd 1))
                    (lp (fx+ i 2)))
                   (else (lp (fx+ i 1))))))
              ;; Pattern 3: `ROUTER_TOPK(8) + RMSNORM(1)` sharing `b0` (`SuperstageRouterDualNormAndGdnSnapSafety.lean`)
              ((and (fx>= p-rdual 0) (fx>= p-rproj-b 0) (fx>= p-rsel-b 0)
                    (fx= k0 +sf-op-router-topk+)
                    (fx= k1 +sf-op-rmsnorm+))
               (let* ((src-r  (u32vector-ref o0 1))
                      (ids-b  (u32vector-ref o0 2))
                      (tw-b   (u32vector-ref o0 3))
                      (b3-r   (u32vector-ref o0 4))
                      (w0-r   (u32vector-ref o0 9))
                      (w1-r   (u32vector-ref o0 10))
                      (w2-r   (u32vector-ref o0 11))
                      (w3-r   (u32vector-ref o0 12))
                      (H0     (u32vector-ref o0 25))
                      (E0     (u32vector-ref o0 26))
                      (K0     (u32vector-ref o0 27))
                      (flags  (u32vector-ref o0 28))
                      (eps-r  (u32vector-ref o0 33))
                      (src-m  (u32vector-ref o1 1))
                      (dst-m  (u32vector-ref o1 2))
                      (w-moe  (u32vector-ref o1 9))
                      (H1     (u32vector-ref o1 25))
                      (eps-m  (u32vector-ref o1 33)))
                 (if (and (pvm-valid-buf? src-r) (pvm-valid-buf? ids-b)
                          (pvm-valid-buf? tw-b) (pvm-valid-buf? dst-m)
                          (%valid-w? w0-r) (%valid-w? w1-r) (%valid-w? w-moe)
                          (fx= src-m src-r) (fx= H1 H0)
                          (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                          (fx> E0 0) (fx> K0 0)
                          (not (fx= (bitwise-and flags 1) 0))
                          (fx= eps-r eps-m)
                          (not (fx= dst-m src-r)) (not (fx= dst-m ids-b)) (not (fx= dst-m tw-b)))
                   (begin
                     (vector-set! plan i
                       (vector 'router-dual-norm src-r ids-b tw-b b3-r
                               w0-r w1-r w2-r w3-r dst-m w-moe H0 E0 K0 flags eps-r))
                     (set! n-rd (fx+ n-rd 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              ;; Pattern 4: `HC_POST_INJECT(15) + HC_GROUP_RMSNORM(12)` -> `mg_hc_post_inject_rmsnorm_b`
              ;; Grounded in Lean 4: `CrossOpSuperstageAndSparseSplitKSafety.lean` §7 (`hcPostNormFusedAdmissible`).
              ((and (fx>= p-hcpn 0)
                    (fx= k0 +sf-op-hc-post-inject+)
                    (fx= k1 +sf-op-hc-group-rmsnorm+))
               (let* ((h4-p  (u32vector-ref o0 1))
                      (y-b   (u32vector-ref o0 2))
                      (a-b   (u32vector-ref o0 3))
                      (H0    (u32vector-ref o0 25))
                      (ns0   (u32vector-ref o0 26))
                      (h4-n  (u32vector-ref o1 1))
                      (hh-b  (u32vector-ref o1 2))
                      (w-n   (u32vector-ref o1 9))
                      (H1    (u32vector-ref o1 25))
                      (ns1   (u32vector-ref o1 26))
                      (eps-n (u32vector-ref o1 33)))
                 (if (and (pvm-valid-buf? h4-p) (pvm-valid-buf? y-b)
                          (pvm-valid-buf? a-b) (pvm-valid-buf? hh-b)
                          (%valid-w? w-n)
                          (fx= h4-p h4-n) (fx= H0 H1) (fx= ns0 ns1)
                          (fx> H0 0) (fx= (fxmodulo H0 4) 0) (fx> ns0 0)
                          (not (fx= hh-b h4-p)) (not (fx= hh-b y-b)) (not (fx= hh-b a-b))
                          (not (fx= y-b h4-p)) (not (fx= a-b h4-p)))
                   (begin
                     (vector-set! plan i
                       (vector 'hc-post-norm h4-p y-b a-b w-n hh-b H0 ns0 eps-n))
                     (set! n-hcpn (fx+ n-hcpn 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              ;; Pattern 5: `RESIDUAL_ADD(21) + RMSNORM(1)` -> `mg_residual_add_rmsnorm_b` (ALL `B >= 1`)
              ((and (fx>= p-res-rms 0)
                    (fx= k0 +sf-op-residual-add+)
                    (fx= k1 +sf-op-rmsnorm+))
               (let* ((dst0  (u32vector-ref o0 1))
                      (src0  (u32vector-ref o0 2))
                      (H0    (u32vector-ref o0 25))
                      (sc0   (u32vector-ref o0 33))
                      (src1  (u32vector-ref o1 1))
                      (y1    (u32vector-ref o1 2))
                      (w1    (u32vector-ref o1 9))
                      (H1    (u32vector-ref o1 25))
                      (eps1  (u32vector-ref o1 33))
                      (has-w (if (%valid-w? w1) 1 0)))
                 (if (and (pvm-valid-buf? dst0) (pvm-valid-buf? src0) (pvm-valid-buf? y1)
                          (fx= src1 dst0) (fx= H1 H0)
                          (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                          (not (fx= src0 dst0)) (not (fx= y1 dst0)) (not (fx= y1 src0)))
                   (begin
                     (vector-set! plan i
                       (vector 'residual-add-rmsnorm dst0 src0 w1 y1 H0 sc0 eps1 has-w))
                     (set! n-res-rms (fx+ n-res-rms 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              ;; Pattern 6: `RMSNORM_ADD(2) + RMSNORM(1)` -> `mg_rmsnorm_add_rmsnorm_b` (ALL `B >= 1`)
              ((and (fx>= p-rn-rms 0)
                    (fx= k0 +sf-op-rmsnorm-add+)
                    (fx= k1 +sf-op-rmsnorm+))
               (let* ((src0   (u32vector-ref o0 1))
                      (dst0   (u32vector-ref o0 2))
                      (w0     (u32vector-ref o0 9))
                      (H0     (u32vector-ref o0 25))
                      (eps0   (u32vector-ref o0 33))
                      (src1   (u32vector-ref o1 1))
                      (y1     (u32vector-ref o1 2))
                      (w1     (u32vector-ref o1 9))
                      (H1     (u32vector-ref o1 25))
                      (eps1   (u32vector-ref o1 33))
                      (has-w2 (if (%valid-w? w1) 1 0)))
                 (if (and (pvm-valid-buf? src0) (pvm-valid-buf? dst0) (pvm-valid-buf? y1)
                          (%valid-w? w0)
                          (fx= src1 dst0) (fx= H1 H0)
                          (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                          (not (fx= src0 dst0)) (not (fx= y1 dst0)) (not (fx= y1 src0)))
                   (begin
                     (vector-set! plan i
                       (vector 'rmsnorm-add-rmsnorm src0 w0 dst0 w1 y1 H0 eps0 eps1 has-w2))
                     (set! n-rn-rms (fx+ n-rn-rms 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              (else (lp (fx+ i 1))))))))
    (make-superstage-fusion-bank
      p-gdn p-mrg p-rdual p-rtri p-hcpn p-res-rms p-rn-rms
      p-rproj-b1 p-rproj-b p-rproj-ax p-rsel-b p-rsel-m
      plan n-gdn n-mrg n-rd n-rt n-hcpn n-res-rms n-rn-rms
      0 0 0 0 0 0 0 0 0)))

(def (superstage-fusion-bank-any-plan? (bank : superstage-fusion-bank)) => :boolean
  (using (b bank :- superstage-fusion-bank)
    (or (fx> b.plan-gdn-conv-l2 0)
        (fx> b.plan-rmsnorm-merge 0)
        (fx> b.plan-router-dual 0)
        (fx> b.plan-router-tri 0)
        (fx> b.plan-hc-post-norm 0)
        (fx> b.plan-residual-add-rms 0)
        (fx> b.plan-rmsnorm-add-rms 0))))

(def (superstage-fusion-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : superstage-fusion-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev))))
    (using (b bank :- superstage-fusion-bank)
      (let ((rev   (fx+ b.revision 1))
            (fplan b.fusion-plan)
            (flen  (vector-length b.fusion-plan)))
        (set! b.revision rev)
        (graph-tape-set-op-rewriter!
          tenc
          (list 'superstage-fusion b.plan-gdn-conv-l2 b.plan-rmsnorm-merge b.plan-router-dual b.plan-router-tri b.plan-hc-post-norm b.plan-residual-add-rms b.plan-rmsnorm-add-rms rev (and prev (car prev)))
          (lambda (i op B emit-tg! rem)
            (let ((fp (and (fx>= i 0) (fx< i flen) (fx>= rem 2) (vector-ref fplan i))))
              (cond
                ;; Pattern 1: Fused `GDN_CONV_SILU + GDN_L2NORM_QK` (`2` ops -> `1` dispatch).
                ;; `graph-dispatch-encoder.ss` hoists `save-rec?` snapshot blits BEFORE `op-rewriter`
                ;; (`sr_presnap_preserves_rollback_state`), so ALL `W=8` M-Cone + spec waves fuse!
                ((and fp (eq? (vector-ref fp 0) 'gdn-conv-l2) (fx>= b.p-gdn-conv-l2 0))
                 (let* ((ws      (graph-tape-encoder-ws4 tenc))
                        (gdn-ro  (u32vector-ref ws 1))
                        (ro-flag (cond ((fx= gdn-ro 2) 3) ((fx= gdn-ro 1) 1) (else 0)))
                        (qkv     (vector-ref fp 1))
                        (st      (vector-ref fp 2))
                        (w-conv  (vector-ref fp 3))
                        (n-ch    (vector-ref fp 4))
                        (stride  (vector-ref fp 5))
                        (nk      (vector-ref fp 6))
                        (dk      (vector-ref fp 7))
                        (eps     (vector-ref fp 8))
                        (gx      (fxquotient n-ch dk))
                        (col     (graph-tape-encoder-patch-col tenc))
                        (b0      (emit-tg! b.p-gdn-conv-l2 gx 1 1 dk 1 1
                                           `((0 ,(%h-scratch qkv))
                                             (1 ,(%h-scratch st))
                                             (2 ,(%h-weight w-conv))
                                             (3 ,(%rt-slot tenc 1)))
                                           `((4 ,n-ch) (5 ,stride) (6 ,B) (7 ,ro-flag)
                                             (8 ,nk) (9 ,dk) (10 ,eps)))))
                   (when col
                     (tape-patch-record-batch-mul! col (fx+ b0 184) 1))
                   (set! b.gdn-conv-l2-hits (fx+ b.gdn-conv-l2-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 2: Fused `RMSNORM + MERGE_NORM_SCALE` (`2` ops -> `1` dispatch;
                ;; batch-gated to `1 <= B <= 4` via `superstage-fusion-batch-admissible?`
                ;; so `B >= 8` saturates GPU cores via concurrent DAG multi-op parallelism).
                ((and fp (eq? (vector-ref fp 0) 'rmsnorm-merge)
                      (dec.superstage-fusion-batch-admissible? B)
                      (fx>= b.p-rmsnorm-merge 0))
                 (let* ((yd     (vector-ref fp 1))
                        (src-m  (vector-ref fp 2))
                        (w-m    (vector-ref fp 3))
                        (w-post (vector-ref fp 4))
                        (w-ls   (vector-ref fp 5))
                        (x-dst  (vector-ref fp 6))
                        (H      (vector-ref fp 7))
                        (eps-m  (vector-ref fp 8))
                        (eps-p  (vector-ref fp 9))
                        (has-ls (vector-ref fp 10))
                        (col    (graph-tape-encoder-patch-col tenc))
                        (b0     (emit-tg! b.p-rmsnorm-merge B 1 1 256 1 1
                                          `((0 ,(%h-scratch yd))
                                            (1 ,(%h-scratch src-m))
                                            (2 ,(%h-weight w-m))
                                            (3 ,(%h-weight w-post))
                                            (4 ,(%h-weight w-ls))
                                            (5 ,(%h-scratch x-dst)))
                                          `((6 ,H) (7 ,eps-m) (8 ,eps-p) (9 ,has-ls)))))
                   (when col
                     (tape-patch-record-batch-mul! col (fx+ b0 8) 1))
                   (set! b.rmsnorm-merge-hits (fx+ b.rmsnorm-merge-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 3b: Fused `ROUTER_TOPK(8) + RMSNORM(1) + RMSNORM(1)` (`5` dispatches -> `3`,
                ;; batch-gated to `1 <= B <= 4` via `superstage-fusion-batch-admissible?`).
                ((and fp (eq? (vector-ref fp 0) 'router-tri-norm)
                      (dec.superstage-fusion-batch-admissible? B)
                      (fx>= rem 3) (fx>= b.p-router-tri-norm 0))
                 (let* ((src-r  (vector-ref fp 1))
                        (ids-b  (vector-ref fp 2))
                        (tw-b   (vector-ref fp 3))
                        (b3-r   (vector-ref fp 4))
                        (w0-r   (vector-ref fp 5))
                        (w1-r   (vector-ref fp 6))
                        (w2-r   (vector-ref fp 7))
                        (w3-r   (vector-ref fp 8))
                        (dst-m1 (vector-ref fp 9))
                        (w-m1   (vector-ref fp 10))
                        (dst-m2 (vector-ref fp 11))
                        (w-m2   (vector-ref fp 12))
                        (H      (vector-ref fp 13))
                        (E      (vector-ref fp 14))
                        (K      (vector-ref fp 15))
                        (flags  (vector-ref fp 16))
                        (eps    (vector-ref fp 17))
                        (ak     (graph-tape-encoder-active-topk tenc))
                        (eff-k  (if (and (fx> ak 0) (fx< ak K)) ak K))
                        (log-off (bitwise-and (fx+ (fx* B H 4) 255) (bitwise-not 255)))
                        (rp     `(,H ,E ,K ,flags ,eps))
                        (mtmp   (%rt-slot tenc 3))
                        (col    (graph-tape-encoder-patch-col tenc)))
                   (set! (graph-tape-encoder-last-E tenc) E)
                   (set! (graph-tape-encoder-last-k tenc) eff-k)
                   (set! (graph-tape-encoder-last-tw-buf tenc) tw-b)
                   (let ((bt (emit-tg! b.p-router-tri-norm B 1 1 256 1 1
                                       `((0 ,(%h-scratch src-r))
                                         (1 ,(%h-weight w1-r))
                                         (2 ,(%h-weight w-m1))
                                         (3 ,(%h-weight w-m2))
                                         (4 ,mtmp 0)
                                         (5 ,(%h-scratch dst-m1))
                                         (6 ,(%h-scratch dst-m2)))
                                       `((7 . ,rp)))))
                     (when col (tape-patch-record-batch-mul! col (fx+ bt 8) 1)))
                   (let ((bp (cond
                               ((and (fx<= B 2) (fx>= b.p-router-proj-b1 0))
                                (let ((p (emit-tg! b.p-router-proj-b1 (%ceil-div E 2) B 1 64 1 1
                                                   `((0 ,mtmp 0) (1 ,(%h-weight w0-r)) (2 ,(%h-weight w3-r))
                                                     (3 ,mtmp ,log-off) (4 ,(%h-scratch b3-r)))
                                                   `((5 . ,rp)))))
                                  (when col (tape-patch-record-batch-mul! col (fx+ p 12) 1))
                                  p))
                               ((and (router-proj-amx-admissible? B H) (fx>= b.p-router-proj-amx 0))
                                (let ((p (emit-tg! b.p-router-proj-amx (%ceil-div E 32) (%ceil-div B 32) 1 128 1 1
                                                   `((0 ,mtmp 0) (1 ,(%h-weight w0-r)) (2 ,(%h-weight w3-r))
                                                     (3 ,mtmp ,log-off) (4 ,(%h-scratch b3-r)))
                                                   `((5 . ,rp) (6 ,B)))))
                                  (when col
                                    (tape-patch-record-batch-ceil-div! col (fx+ p 12) 1 32)
                                    (tape-patch-record-batch-mul! col (fx+ p 196) 1))
                                  p))
                               (else
                                (let ((p (emit-tg! b.p-router-proj-b (%ceil-div E 4) (%ceil-div B 8) 1 128 1 1
                                                   `((0 ,mtmp 0) (1 ,(%h-weight w0-r)) (2 ,(%h-weight w3-r))
                                                     (3 ,mtmp ,log-off) (4 ,(%h-scratch b3-r)))
                                                   `((5 . ,rp) (6 ,B)))))
                                  (when col
                                    (tape-patch-record-batch-ceil-div! col (fx+ p 12) 1 8)
                                    (tape-patch-record-batch-mul! col (fx+ p 196) 1))
                                  p)))))
                     (when col
                       (tape-patch-record-batch-align! col (fx+ bp 104) (fx* H 4) 256)))
                   (let* ((rbuf (graph-tape-encoder-moe-rho-buf-id tenc))
                          (mass? (and (fx>= rbuf 0) (fx< eff-k K) (fx>= b.p-router-sel-mass 0)))
                          (bs (if mass?
                                (let ((rst (if (fx= (graph-tape-encoder-moe-router-seen tenc) 0) 1 0)))
                                  (set! (graph-tape-encoder-moe-router-seen tenc)
                                    (fx+ (graph-tape-encoder-moe-router-seen tenc) 1))
                                  (emit-tg! b.p-router-sel-mass B 1 1 32 1 1
                                            `((0 ,mtmp ,log-off) (1 ,(%h-weight w2-r))
                                              (2 ,(%h-scratch ids-b)) (3 ,(%h-scratch tw-b))
                                              (4 ,(%h-scratch rbuf)))
                                            `((5 . ,rp) (6 ,eff-k) (7 ,rst))))
                                (emit-tg! b.p-router-sel-b B 1 1 32 1 1
                                          `((0 ,mtmp ,log-off) (1 ,(%h-weight w2-r))
                                            (2 ,(%h-scratch ids-b)) (3 ,(%h-scratch tw-b)))
                                          `((4 . ,rp) (5 ,eff-k))))))
                     (when col
                       (tape-patch-record-batch-mul! col (fx+ bs 8) 1)
                       (tape-patch-record-batch-align! col (fx+ bs 92) (fx* H 4) 256)))
                   (set! b.router-tri-hits (fx+ b.router-tri-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 2))
                   3))
                ;; Pattern 3: Fused `ROUTER_TOPK(8) + RMSNORM(1)` (`4` dispatches -> `3`,
                ;; batch-gated to `1 <= B <= 4` via `superstage-fusion-batch-admissible?`).
                ((and fp (eq? (vector-ref fp 0) 'router-dual-norm)
                      (dec.superstage-fusion-batch-admissible? B)
                      (fx>= b.p-router-dual-norm 0))
                 (let* ((src-r  (vector-ref fp 1))
                        (ids-b  (vector-ref fp 2))
                        (tw-b   (vector-ref fp 3))
                        (b3-r   (vector-ref fp 4))
                        (w0-r   (vector-ref fp 5))
                        (w1-r   (vector-ref fp 6))
                        (w2-r   (vector-ref fp 7))
                        (w3-r   (vector-ref fp 8))
                        (dst-m  (vector-ref fp 9))
                        (w-moe  (vector-ref fp 10))
                        (H      (vector-ref fp 11))
                        (E      (vector-ref fp 12))
                        (K      (vector-ref fp 13))
                        (flags  (vector-ref fp 14))
                        (eps    (vector-ref fp 15))
                        (ak     (graph-tape-encoder-active-topk tenc))
                        (eff-k  (if (and (fx> ak 0) (fx< ak K)) ak K))
                        (log-off (bitwise-and (fx+ (fx* B H 4) 255) (bitwise-not 255)))
                        (rp     `(,H ,E ,K ,flags ,eps))
                        (mtmp   (%rt-slot tenc 3))
                        (col    (graph-tape-encoder-patch-col tenc)))
                   (set! (graph-tape-encoder-last-E tenc) E)
                   (set! (graph-tape-encoder-last-k tenc) eff-k)
                   (set! (graph-tape-encoder-last-tw-buf tenc) tw-b)
                   (let ((bd (emit-tg! b.p-router-dual-norm B 1 1 256 1 1
                                       `((0 ,(%h-scratch src-r))
                                         (1 ,(%h-weight w1-r))
                                         (2 ,(%h-weight w-moe))
                                         (3 ,mtmp 0)
                                         (4 ,(%h-scratch dst-m)))
                                       `((5 . ,rp)))))
                     (when col (tape-patch-record-batch-mul! col (fx+ bd 8) 1)))
                   (let ((bp (cond
                               ((and (fx<= B 2) (fx>= b.p-router-proj-b1 0))
                                (let ((p (emit-tg! b.p-router-proj-b1 (%ceil-div E 2) B 1 64 1 1
                                                   `((0 ,mtmp 0) (1 ,(%h-weight w0-r)) (2 ,(%h-weight w3-r))
                                                     (3 ,mtmp ,log-off) (4 ,(%h-scratch b3-r)))
                                                   `((5 . ,rp)))))
                                  (when col (tape-patch-record-batch-mul! col (fx+ p 12) 1))
                                  p))
                               ((and (router-proj-amx-admissible? B H) (fx>= b.p-router-proj-amx 0))
                                (let ((p (emit-tg! b.p-router-proj-amx (%ceil-div E 32) (%ceil-div B 32) 1 128 1 1
                                                   `((0 ,mtmp 0) (1 ,(%h-weight w0-r)) (2 ,(%h-weight w3-r))
                                                     (3 ,mtmp ,log-off) (4 ,(%h-scratch b3-r)))
                                                   `((5 . ,rp) (6 ,B)))))
                                  (when col
                                    (tape-patch-record-batch-ceil-div! col (fx+ p 12) 1 32)
                                    (tape-patch-record-batch-mul! col (fx+ p 196) 1))
                                  p))
                               (else
                                (let ((p (emit-tg! b.p-router-proj-b (%ceil-div E 4) (%ceil-div B 8) 1 128 1 1
                                                   `((0 ,mtmp 0) (1 ,(%h-weight w0-r)) (2 ,(%h-weight w3-r))
                                                     (3 ,mtmp ,log-off) (4 ,(%h-scratch b3-r)))
                                                   `((5 . ,rp) (6 ,B)))))
                                  (when col
                                    (tape-patch-record-batch-ceil-div! col (fx+ p 12) 1 8)
                                    (tape-patch-record-batch-mul! col (fx+ p 196) 1))
                                  p)))))
                     (when col
                       (tape-patch-record-batch-align! col (fx+ bp 104) (fx* H 4) 256)))
                   (let* ((rbuf (graph-tape-encoder-moe-rho-buf-id tenc))
                          (mass? (and (fx>= rbuf 0) (fx< eff-k K) (fx>= b.p-router-sel-mass 0)))
                          (bs (if mass?
                                (let ((rst (if (fx= (graph-tape-encoder-moe-router-seen tenc) 0) 1 0)))
                                  (set! (graph-tape-encoder-moe-router-seen tenc)
                                    (fx+ (graph-tape-encoder-moe-router-seen tenc) 1))
                                  (emit-tg! b.p-router-sel-mass B 1 1 32 1 1
                                            `((0 ,mtmp ,log-off) (1 ,(%h-weight w2-r))
                                              (2 ,(%h-scratch ids-b)) (3 ,(%h-scratch tw-b))
                                              (4 ,(%h-scratch rbuf)))
                                            `((5 . ,rp) (6 ,eff-k) (7 ,rst))))
                                (emit-tg! b.p-router-sel-b B 1 1 32 1 1
                                          `((0 ,mtmp ,log-off) (1 ,(%h-weight w2-r))
                                            (2 ,(%h-scratch ids-b)) (3 ,(%h-scratch tw-b)))
                                          `((4 . ,rp) (5 ,eff-k))))))
                     (when col
                       (tape-patch-record-batch-mul! col (fx+ bs 8) 1)
                       (tape-patch-record-batch-align! col (fx+ bs 92) (fx* H 4) 256)))
                   (set! b.router-dual-hits (fx+ b.router-dual-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 4: Fused `HC_POST_INJECT(15) + HC_GROUP_RMSNORM(12)` (`2` ops -> `1` dispatch).
                ((and fp (eq? (vector-ref fp 0) 'hc-post-norm) (fx>= b.p-hc-post-norm 0))
                 (let* ((h4-b  (vector-ref fp 1))
                        (y-b   (vector-ref fp 2))
                        (a-b   (vector-ref fp 3))
                        (w-n   (vector-ref fp 4))
                        (hh-b  (vector-ref fp 5))
                        (H0    (vector-ref fp 6))
                        (ns0   (vector-ref fp 7))
                        (eps-n (vector-ref fp 8))
                        (col   (graph-tape-encoder-patch-col tenc))
                        (b0    (emit-tg! b.p-hc-post-norm ns0 B 1 256 1 1
                                         `((0 ,(%h-scratch h4-b))
                                           (1 ,(%h-scratch y-b))
                                           (2 ,(%h-scratch a-b))
                                           (3 ,(%h-weight w-n))
                                           (4 ,(%h-scratch hh-b)))
                                         `((5 ,H0) (6 ,ns0) (7 ,eps-n)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 12) 1))
                   (set! b.hc-post-norm-hits (fx+ b.hc-post-norm-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 5: Fused `RESIDUAL_ADD(21) + RMSNORM(1)` (`2` ops -> `1` dispatch, ALL `B >= 1`).
                ((and fp (eq? (vector-ref fp 0) 'residual-add-rmsnorm) (fx>= b.p-residual-add-rms 0))
                 (let* ((dst0  (vector-ref fp 1))
                        (src0  (vector-ref fp 2))
                        (w1    (vector-ref fp 3))
                        (y1    (vector-ref fp 4))
                        (H0    (vector-ref fp 5))
                        (sc0   (vector-ref fp 6))
                        (eps1  (vector-ref fp 7))
                        (has-w (vector-ref fp 8))
                        (wh    (if (fx= has-w 1) (%h-weight w1) (%h-scratch dst0)))
                        (col   (graph-tape-encoder-patch-col tenc))
                        (b0    (emit-tg! b.p-residual-add-rms B 1 1 256 1 1
                                         `((0 ,(%h-scratch dst0))
                                           (1 ,(%h-scratch src0))
                                           (2 ,wh)
                                           (3 ,(%h-scratch y1)))
                                         `((4 ,H0) (5 ,sc0) (6 ,eps1) (7 ,has-w)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 8) 1))
                   (set! b.residual-add-rms-hits (fx+ b.residual-add-rms-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                ;; Pattern 6: Fused `RMSNORM_ADD(2) + RMSNORM(1)` (`2` ops -> `1` dispatch, ALL `B >= 1`).
                ((and fp (eq? (vector-ref fp 0) 'rmsnorm-add-rmsnorm) (fx>= b.p-rmsnorm-add-rms 0))
                 (let* ((src0   (vector-ref fp 1))
                        (w0     (vector-ref fp 2))
                        (dst0   (vector-ref fp 3))
                        (w1     (vector-ref fp 4))
                        (y1     (vector-ref fp 5))
                        (H0     (vector-ref fp 6))
                        (eps0   (vector-ref fp 7))
                        (eps1   (vector-ref fp 8))
                        (has-w2 (vector-ref fp 9))
                        (wh2    (if (fx= has-w2 1) (%h-weight w1) (%h-scratch dst0)))
                        (col    (graph-tape-encoder-patch-col tenc))
                        (b0     (emit-tg! b.p-rmsnorm-add-rms B 1 1 256 1 1
                                          `((0 ,(%h-scratch src0))
                                            (1 ,(%h-weight w0))
                                            (2 ,(%h-scratch dst0))
                                            (3 ,wh2)
                                            (4 ,(%h-scratch y1)))
                                          `((5 ,H0) (6 ,eps0) (7 ,eps1) (8 ,has-w2)))))
                   (when col (tape-patch-record-batch-mul! col (fx+ b0 8) 1))
                   (set! b.rmsnorm-add-rms-hits (fx+ b.rmsnorm-add-rms-hits 1))
                   (set! b.dispatches-saved (fx+ b.dispatches-saved 1))
                   2))
                (prev-fn (prev-fn i op B emit-tg! rem))
                (else 0)))))))
    (graph-tape-invalidate-tapes! tenc)
    prev))

(def (superstage-fusion-bank-restore-rewriter! (tenc : graph-tape-encoder) prev) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (superstage-fusion-bank-reset-stats! (bank : superstage-fusion-bank)) => :void
  (using (b bank :- superstage-fusion-bank)
    (set! b.gdn-conv-l2-hits 0)
    (set! b.rmsnorm-merge-hits 0)
    (set! b.router-dual-hits 0)
    (set! b.router-tri-hits 0)
    (set! b.hc-post-norm-hits 0)
    (set! b.residual-add-rms-hits 0)
    (set! b.rmsnorm-add-rms-hits 0)
    (set! b.dispatches-saved 0))
  (void))

(def (superstage-fusion-bank-stats (bank : superstage-fusion-bank)) => :list
  (using (b bank :- superstage-fusion-bank)
    `((plan-gdn-conv-l2       . ,b.plan-gdn-conv-l2)
      (plan-rmsnorm-merge     . ,b.plan-rmsnorm-merge)
      (plan-router-dual       . ,b.plan-router-dual)
      (plan-router-tri        . ,b.plan-router-tri)
      (plan-hc-post-norm      . ,b.plan-hc-post-norm)
      (plan-residual-add-rms  . ,b.plan-residual-add-rms)
      (plan-rmsnorm-add-rms   . ,b.plan-rmsnorm-add-rms)
      (gdn-conv-l2-hits       . ,b.gdn-conv-l2-hits)
      (rmsnorm-merge-hits     . ,b.rmsnorm-merge-hits)
      (router-dual-hits       . ,b.router-dual-hits)
      (router-tri-hits        . ,b.router-tri-hits)
      (hc-post-norm-hits      . ,b.hc-post-norm-hits)
      (residual-add-rms-hits  . ,b.residual-add-rms-hits)
      (rmsnorm-add-rms-hits   . ,b.rmsnorm-add-rms-hits)
      (dispatches-saved       . ,b.dispatches-saved))))

(.def (SuperstageFusionRewriter. self [AlgorithmEngineBase.])
  feature-name:        'barrier-free-cross-op-superstage-fusion
  implementation-name: 'zero-ulp-gdn-conv-l2-and-rmsnorm-merge-superstage-rewriter
  zero-ulp-exact?:     #t
  discover!:           superstage-fusion-bank-discover!
  install!:            superstage-fusion-bank-install-rewriter!
  restore!:            superstage-fusion-bank-restore-rewriter!
  reset-stats!:        superstage-fusion-bank-reset-stats!
  stats:               superstage-fusion-bank-stats)
