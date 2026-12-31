;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Static O(N) Discovery Plan & Bank Struct for Cross-Op Super-Stage Fusion
;;; (`runtime/wavefront/superstage-fusion-plan.ss`).
;;;
;;; Discovers verified barrier-free cross-op fusion opportunities across all
;;; supported transformer, hybrid-GDN, HC-4stream, and parallel-MoE graphs:
;;;   - Pattern 1b (`gdn-concat-conv-l2`):   `BROADCAST_CONCAT(ord=2) + GDN_CONV_SILU + GDN_L2NORM_QK` (ALL `B >= 1`)
;;;   - Pattern 1  (`gdn-conv-l2`):          `GDN_CONV_SILU + GDN_L2NORM_QK`
;;;   - Pattern 2b (`rmsnorm-merge-rmsnorm`): `RMSNORM + MERGE_NORM_SCALE + RMSNORM` (ALL `B >= 1`)
;;;   - Pattern 2  (`rmsnorm-merge`):        `RMSNORM + MERGE_NORM_SCALE`
;;;   - Pattern 3b (`router-tri-norm`):      `ROUTER_TOPK + RMSNORM + RMSNORM`
;;;   - Pattern 3  (`router-dual-norm`):     `ROUTER_TOPK + RMSNORM`
;;;   - Pattern 4  (`hc-post-norm`):         `HC_POST_INJECT + HC_GROUP_RMSNORM`
;;;   - Pattern 5  (`residual-add-rmsnorm`): `RESIDUAL_ADD + RMSNORM` (ALL `B >= 1`)
;;;   - Pattern 6b (`rmsnorm-add-router-tri`): `RMSNORM_ADD + ROUTER_TOPK[norm] + RMSNORM [+ RMSNORM]` (ALL `B >= 1`)
;;;   - Pattern 6  (`rmsnorm-add-rmsnorm`):  `RMSNORM_ADD + RMSNORM` (ALL `B >= 1`)
;;;   - Pattern 7  (`linear-pair-concat-b1`):`LINEAR + LINEAR + BROADCAST_CONCAT(ord=2)` (zero-copy `B = 1`)
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO new CLI flags or env vars.

(declare (block) (standard-bindings) (extended-bindings))

(import "unified-wave-compiler.ss"
        "persistent-megakernel-matcher.ss"
        "graph-dispatch-encoder.ss")

(export
  (struct-out superstage-fusion-bank)
  %sf-ceil-div
  %sf-h-scratch
  %sf-h-weight
  %sf-valid-w?
  %sf-rt-slot
  superstage-fusion-bank-discover!
  superstage-fusion-bank-any-plan?
  superstage-fusion-bank-reset-stats!
  superstage-fusion-bank-stats)

(def +sf-op-rmsnorm+          1)
(def +sf-op-rmsnorm-add+      2)
(def +sf-op-merge-norm-scale+ 3)
(def +sf-op-linear+           4)
(def +sf-op-router-topk+      8)
(def +sf-op-hc-group-rmsnorm+ 12)
(def +sf-op-hc-post-inject+   15)
(def +sf-op-gdn-conv-silu+    17)
(def +sf-op-gdn-l2norm-qk+    18)
(def +sf-op-residual-add+     21)
(def +sf-op-broadcast-concat+ 22)

(def (%sf-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

(def (%sf-h-scratch (bid : :fixnum)) => :fixnum
  (if (and (fx>= bid 0) (fx< bid #x0FFFFFFF))
    (bitwise-ior +gpu-buf-scratch+ bid)
    +gpu-buf-none+))

(def (%sf-h-weight (wid : :fixnum)) => :fixnum
  (if (and (fx>= wid 0) (fx< wid #x0FFFFFFF))
    (bitwise-ior +gpu-buf-weight+ wid)
    +gpu-buf-none+))

(def (%sf-valid-w? (w : :fixnum)) => :boolean
  (and (fx>= w 0) (fx< w #x0FFFFFFF)))

(def (%sf-rt-slot (tenc : graph-tape-encoder) (idx : :fixnum)) => :fixnum
  (let* ((fn (graph-tape-encoder-runtime-bufs-fn tenc))
         (rb (and fn (fn))))
    (if (and rb (vector? rb) (fx> (vector-length rb) idx))
      (%sf-h-scratch (vector-ref rb idx))
      +gpu-buf-none+)))

(defstruct superstage-fusion-bank
  ((p-gdn-conv-l2          : :fixnum)
   (p-gdn-cat-conv-l2      : :fixnum)
   (p-rmsnorm-merge        : :fixnum)
   (p-rmsnorm-merge-rms    : :fixnum)
   (p-router-dual-norm     : :fixnum)
   (p-router-tri-norm      : :fixnum)
   (p-hc-post-norm         : :fixnum)
   (p-residual-add-rms     : :fixnum)
   (p-rmsnorm-add-rms      : :fixnum)
   (p-rmsnorm-add-rtri     : :fixnum)
   (p-router-proj-b1       : :fixnum)
   (p-router-proj-b        : :fixnum)
   (p-router-proj-amx      : :fixnum)
   (p-router-sel-b         : :fixnum)
   (p-router-sel-mass      : :fixnum)
   (fusion-plan            : :vector)
   (plan-gdn-conv-l2       : :fixnum)
   (plan-gdn-cat-conv-l2   : :fixnum)
   (plan-rmsnorm-merge     : :fixnum)
   (plan-rmsnorm-merge-rms : :fixnum)
   (plan-router-dual       : :fixnum)
   (plan-router-tri        : :fixnum)
   (plan-hc-post-norm      : :fixnum)
   (plan-residual-add-rms  : :fixnum)
   (plan-rmsnorm-add-rms   : :fixnum)
   (plan-rmsnorm-add-rtri  : :fixnum)
   (plan-linear-pair-cat   : :fixnum)
   (gdn-conv-l2-hits       : :fixnum)
   (gdn-cat-conv-l2-hits   : :fixnum)
   (rmsnorm-merge-hits     : :fixnum)
   (rmsnorm-merge-rms-hits : :fixnum)
   (router-dual-hits       : :fixnum)
   (router-tri-hits        : :fixnum)
   (hc-post-norm-hits      : :fixnum)
   (residual-add-rms-hits  : :fixnum)
   (rmsnorm-add-rms-hits   : :fixnum)
   (rmsnorm-add-rtri-hits  : :fixnum)
   (linear-pair-cat-hits   : :fixnum)
   (dispatches-saved       : :fixnum)
   (revision               : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#superstage-fusion-bank)

(def (%resolve-slot1 (tenc : graph-tape-encoder) (name : :string)) => :fixnum
  (let ((id ((graph-tape-encoder-resolve-pso-fn tenc) 1 name -1 0 0 0 0)))
    (if (and (fixnum? id) (fx>= id 0)) id -1)))

;; Static O(N) graph scan verifying dead-scratch & anti-aliasing admissibility
;; across all super-stage fusion patterns.
(def (superstage-fusion-bank-discover! (tenc : graph-tape-encoder)) => superstage-fusion-bank
  (def nops       (graph-tape-encoder-n-ops tenc))
  (def read-fn    (graph-tape-encoder-read-op-fn tenc))
  (def p-gdn      (%resolve-slot1 tenc "mg_gdn_conv1d_silu_l2norm_b"))
  (def p-gdn-cat  (%resolve-slot1 tenc "mg_gdn_concat_conv1d_silu_l2norm_b"))
  (def p-mrg      (%resolve-slot1 tenc "mg_rmsnorm_merge_norm_scale_b"))
  (def p-mrg-rms  (%resolve-slot1 tenc "mg_rmsnorm_merge_norm_scale_rmsnorm_b"))
  (def p-rdual    (%resolve-slot1 tenc "mg_router_dual_norm_b"))
  (def p-rtri     (%resolve-slot1 tenc "mg_router_tri_norm_b"))
  (def p-hcpn     (%resolve-slot1 tenc "mg_hc_post_inject_rmsnorm_b"))
  (def p-res-rms  (%resolve-slot1 tenc "mg_residual_add_rmsnorm_b"))
  (def p-rn-rms   (%resolve-slot1 tenc "mg_rmsnorm_add_rmsnorm_b"))
  (def p-rn-rtri  (%resolve-slot1 tenc "mg_rmsnorm_add_router_tri_norm_b"))
  (def p-rproj-b1 (%resolve-slot1 tenc "mg_router_proj_b1"))
  (def p-rproj-b  (%resolve-slot1 tenc "mg_router_proj_b"))
  (def p-rproj-ax (%resolve-slot1 tenc "mg_router_proj_amx_b"))
  (def p-rsel-b   (%resolve-slot1 tenc "mg_router_sel_b"))
  (def p-rsel-m   (%resolve-slot1 tenc "mg_router_sel_mass_b"))
  (def ops        (make-vector nops #f))
  (def plan       (make-vector nops #f))
  (def n-gdn      0)
  (def n-gdn-cat  0)
  (def n-mrg      0)
  (def n-mrg-rms  0)
  (def n-rd       0)
  (def n-rt       0)
  (def n-hcpn     0)
  (def n-res-rms  0)
  (def n-rn-rms   0)
  (def n-rn-rtri  0)
  (def n-lcat     0)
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
            ;; Pattern 1b: 3-op `BROADCAST_CONCAT(ord=2) + GDN_CONV_SILU(17) + GDN_L2NORM_QK(18)` (ALL `B >= 1`)
            ;; Advances by `1` so `i + 1` STILL receives Pattern 1 (`gdn-conv-l2`) as fallback
            ;; when `Pattern 7` fires at `B = 1` or during recurrent snapshot-save waves (`save-r != 0`).
            ((and (fx>= p-gdn-cat 0)
                  (fx< (fx+ i 2) nops)
                  (fx= k0 +sf-op-broadcast-concat+)
                  (fx= k1 +sf-op-gdn-conv-silu+)
                  (fx= (u32vector-ref (vector-ref ops (fx+ i 2)) 0) +sf-op-gdn-l2norm-qk+))
             (let* ((o2   (vector-ref ops (fx+ i 2)))
                    (q-in (u32vector-ref o0 1)) (g-in (u32vector-ref o0 2))
                    (dst  (u32vector-ref o0 3)) (cn0  (u32vector-ref o0 25))
                    (cn1  (u32vector-ref o0 26)) (ord (u32vector-ref o0 27))
                    (qkv1 (u32vector-ref o1 1)) (st1  (u32vector-ref o1 2))
                    (w1   (u32vector-ref o1 9)) (n-ch (u32vector-ref o1 25))
                    (s1   (u32vector-ref o1 37))
                    (qkv2 (u32vector-ref o2 1)) (nk   (u32vector-ref o2 25))
                    (dk   (u32vector-ref o2 26)) (s2  (u32vector-ref o2 37))
                    (eps2 (u32vector-ref o2 33))
                    (tot  (fx+ cn0 cn1)))
               (if (and (pvm-valid-buf? q-in) (pvm-valid-buf? g-in)
                        (pvm-valid-buf? dst) (pvm-valid-buf? st1) (%sf-valid-w? w1)
                        (fx= ord 2) (fx= cn0 n-ch) (fx> cn1 0)
                        (fx= qkv1 dst) (fx= qkv2 dst)
                        (fx= s1 s2) (fx= s1 (fx* tot 4))
                        (fx= dk 128) (fx> n-ch 0) (fx= (fxmodulo n-ch 128) 0)
                        (fx= (fxmodulo cn1 128) 0)
                        (fx> nk 0) (fx<= (fx* 2 nk dk) n-ch)
                        (not (fx= q-in dst)) (not (fx= g-in dst)) (not (fx= q-in g-in)))
                 (begin
                   (vector-set! plan i
                     (vector 'gdn-concat-conv-l2 q-in g-in dst st1 w1 n-ch cn1 tot nk dk eps2))
                   (set! n-gdn-cat (fx+ n-gdn-cat 1))
                   (lp (fx+ i 1)))
                 (lp (fx+ i 1)))))
            ;; Pattern 1: `GDN_CONV_SILU(17) + GDN_L2NORM_QK(18)`
            ((and (fx>= p-gdn 0)
                  (fx= k0 +sf-op-gdn-conv-silu+)
                  (fx= k1 +sf-op-gdn-l2norm-qk+))
             (let* ((qkv0 (u32vector-ref o0 1)) (st0  (u32vector-ref o0 2))
                    (w0   (u32vector-ref o0 9)) (n-ch (u32vector-ref o0 25))
                    (s0   (u32vector-ref o0 37))
                    (qkv1 (u32vector-ref o1 1)) (nk   (u32vector-ref o1 25))
                    (dk   (u32vector-ref o1 26)) (s1  (u32vector-ref o1 37))
                    (eps1 (u32vector-ref o1 33)))
               (if (and (pvm-valid-buf? qkv0) (pvm-valid-buf? st0) (%sf-valid-w? w0)
                        (fx= qkv1 qkv0) (fx= s1 s0) (fx> s0 0) (fx= (fxmodulo s0 4) 0)
                        (fx= dk 128) (fx> n-ch 0) (fx= (fxmodulo n-ch 128) 0)
                        (fx> nk 0) (fx<= (fx* 2 nk dk) n-ch))
                 (begin
                   (vector-set! plan i
                     (vector 'gdn-conv-l2 qkv0 st0 w0 n-ch (fxquotient s0 4) nk dk eps1))
                   (set! n-gdn (fx+ n-gdn 1))
                   (lp (fx+ i 2)))
                 (lp (fx+ i 1)))))
            ;; Pattern 2b/2: `RMSNORM(1) + MERGE_NORM_SCALE(3)` (+ optional next-layer `RMSNORM(1)`)
            ((and (or (fx>= p-mrg-rms 0) (fx>= p-mrg 0))
                  (fx= k0 +sf-op-rmsnorm+)
                  (fx= k1 +sf-op-merge-norm-scale+))
             (let* ((src-m  (u32vector-ref o0 1)) (b-tmp  (u32vector-ref o0 2))
                    (w-m    (u32vector-ref o0 9)) (H0     (u32vector-ref o0 25))
                    (eps-m  (u32vector-ref o0 33))
                    (yd     (u32vector-ref o1 1)) (ym-in  (u32vector-ref o1 2))
                    (x-dst  (u32vector-ref o1 3)) (w-post (u32vector-ref o1 9))
                    (w-ls   (u32vector-ref o1 10)) (H1    (u32vector-ref o1 25))
                    (eps-p  (u32vector-ref o1 33))
                    (has-ls (if (%sf-valid-w? w-ls) 1 0))
                    (base-ok?
                      (and (pvm-valid-buf? src-m) (pvm-valid-buf? b-tmp)
                           (pvm-valid-buf? yd) (pvm-valid-buf? x-dst)
                           (%sf-valid-w? w-m) (%sf-valid-w? w-post)
                           (fx= ym-in b-tmp) (fx= H1 H0)
                           (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                           (not (fx= src-m b-tmp)) (not (fx= src-m x-dst))
                           (not (fx= b-tmp yd)) (not (fx= b-tmp x-dst))
                           (not (fx= yd x-dst))
                           (pvm-scratch-buf-dead-after? read-op b-tmp (fx+ i 2) nops)))
                    (o2     (and base-ok? (fx>= p-mrg-rms 0) (fx< (fx+ i 2) nops)
                                 (vector-ref ops (fx+ i 2))))
                    (tri-ok?
                      (and o2 (fx= (u32vector-ref o2 0) +sf-op-rmsnorm+)
                           (let ((s2 (u32vector-ref o2 1))
                                 (y2 (u32vector-ref o2 2))
                                 (H2 (u32vector-ref o2 25)))
                             (and (pvm-valid-buf? y2) (fx= s2 x-dst) (fx= H2 H0)
                                  (not (fx= y2 x-dst)) (not (fx= y2 src-m))
                                  (not (fx= y2 yd)) (not (fx= y2 b-tmp)))))))
               (cond
                 (tri-ok?
                  (let* ((w2     (u32vector-ref o2 9))
                         (y2     (u32vector-ref o2 2))
                         (eps-n  (u32vector-ref o2 33))
                         (has-wn (if (%sf-valid-w? w2) 1 0)))
                    (vector-set! plan i
                      (vector 'rmsnorm-merge-rmsnorm yd src-m w-m w-post
                              (if (fx= has-ls 1) w-ls w-post)
                              x-dst (if (fx= has-wn 1) w2 w-post) y2
                              H0 eps-m eps-p eps-n (fxior has-ls (fxarithmetic-shift-left has-wn 1))))
                    (set! n-mrg-rms (fx+ n-mrg-rms 1))
                    (lp (fx+ i 3))))
                 ((and base-ok? (fx>= p-mrg 0))
                  (vector-set! plan i
                    (vector 'rmsnorm-merge yd src-m w-m w-post
                            (if (fx= has-ls 1) w-ls w-post)
                            x-dst H0 eps-m eps-p has-ls))
                  (set! n-mrg (fx+ n-mrg 1))
                  (lp (fx+ i 2)))
                 (else (lp (fx+ i 1))))))
            ;; Pattern 3b/3: `ROUTER_TOPK(8) + RMSNORM(1)` (+ optional second `RMSNORM(1)`)
            ((and (or (fx>= p-rtri 0) (fx>= p-rdual 0))
                  (fx>= p-rproj-b 0) (fx>= p-rsel-b 0)
                  (fx= k0 +sf-op-router-topk+)
                  (fx= k1 +sf-op-rmsnorm+))
             (let* ((src-r  (u32vector-ref o0 1)) (ids-b  (u32vector-ref o0 2))
                    (tw-b   (u32vector-ref o0 3)) (b3-r   (u32vector-ref o0 4))
                    (w0-r   (u32vector-ref o0 9)) (w1-r   (u32vector-ref o0 10))
                    (w2-r   (u32vector-ref o0 11)) (w3-r  (u32vector-ref o0 12))
                    (H0     (u32vector-ref o0 25)) (E0    (u32vector-ref o0 26))
                    (K0     (u32vector-ref o0 27)) (flags (u32vector-ref o0 28))
                    (eps-r  (u32vector-ref o0 33))
                    (src-m1 (u32vector-ref o1 1)) (dst-m1 (u32vector-ref o1 2))
                    (w-m1   (u32vector-ref o1 9)) (H1     (u32vector-ref o1 25))
                    (eps-m1 (u32vector-ref o1 33))
                    (base-ok?
                      (and (pvm-valid-buf? src-r) (pvm-valid-buf? ids-b)
                           (pvm-valid-buf? tw-b) (pvm-valid-buf? dst-m1)
                           (%sf-valid-w? w0-r) (%sf-valid-w? w1-r) (%sf-valid-w? w-m1)
                           (fx= src-m1 src-r) (fx= H1 H0)
                           (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                           (fx> E0 0) (fx> K0 0)
                           (not (fx= (bitwise-and flags 1) 0))
                           (fx= eps-r eps-m1)
                           (not (fx= dst-m1 src-r)) (not (fx= dst-m1 ids-b)) (not (fx= dst-m1 tw-b))))
                    (o2     (and base-ok? (fx>= p-rtri 0) (fx< (fx+ i 2) nops)
                                 (vector-ref ops (fx+ i 2))))
                    (tri-ok?
                      (and o2 (fx= (u32vector-ref o2 0) +sf-op-rmsnorm+)
                           (let ((src-m2 (u32vector-ref o2 1))
                                 (dst-m2 (u32vector-ref o2 2))
                                 (w-m2   (u32vector-ref o2 9))
                                 (H2     (u32vector-ref o2 25))
                                 (eps-m2 (u32vector-ref o2 33)))
                             (and (pvm-valid-buf? dst-m2) (%sf-valid-w? w-m2)
                                  (fx= src-m2 src-r) (fx= H2 H0) (fx= eps-r eps-m2)
                                  (not (fx= dst-m2 dst-m1))
                                  (not (fx= dst-m2 src-r)) (not (fx= dst-m2 ids-b))
                                  (not (fx= dst-m2 tw-b)))))))
               (cond
                 (tri-ok?
                  (vector-set! plan i
                    (vector 'router-tri-norm src-r ids-b tw-b b3-r
                            w0-r w1-r w2-r w3-r dst-m1 w-m1
                            (u32vector-ref o2 2) (u32vector-ref o2 9)
                            H0 E0 K0 flags eps-r))
                  (set! n-rt (fx+ n-rt 1))
                  (lp (fx+ i 3)))
                 ((and base-ok? (fx>= p-rdual 0))
                  (vector-set! plan i
                    (vector 'router-dual-norm src-r ids-b tw-b b3-r
                            w0-r w1-r w2-r w3-r dst-m1 w-m1 H0 E0 K0 flags eps-r))
                  (set! n-rd (fx+ n-rd 1))
                  (lp (fx+ i 2)))
                 (else (lp (fx+ i 1))))))
            ;; Pattern 4: `HC_POST_INJECT(15) + HC_GROUP_RMSNORM(12)`
            ((and (fx>= p-hcpn 0)
                  (fx= k0 +sf-op-hc-post-inject+)
                  (fx= k1 +sf-op-hc-group-rmsnorm+))
             (let* ((h4-p  (u32vector-ref o0 1)) (y-b   (u32vector-ref o0 2))
                    (a-b   (u32vector-ref o0 3)) (H0    (u32vector-ref o0 25))
                    (ns0   (u32vector-ref o0 26))
                    (h4-n  (u32vector-ref o1 1)) (hh-b  (u32vector-ref o1 2))
                    (w-n   (u32vector-ref o1 9)) (H1    (u32vector-ref o1 25))
                    (ns1   (u32vector-ref o1 26)) (eps-n (u32vector-ref o1 33)))
               (if (and (pvm-valid-buf? h4-p) (pvm-valid-buf? y-b)
                        (pvm-valid-buf? a-b) (pvm-valid-buf? hh-b)
                        (%sf-valid-w? w-n)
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
            ;; Pattern 5: `RESIDUAL_ADD(21) + RMSNORM(1)` (ALL `B >= 1`)
            ((and (fx>= p-res-rms 0)
                  (fx= k0 +sf-op-residual-add+)
                  (fx= k1 +sf-op-rmsnorm+))
             (let* ((dst0  (u32vector-ref o0 1)) (src0  (u32vector-ref o0 2))
                    (H0    (u32vector-ref o0 25)) (sc0  (u32vector-ref o0 33))
                    (src1  (u32vector-ref o1 1)) (y1    (u32vector-ref o1 2))
                    (w1    (u32vector-ref o1 9)) (H1    (u32vector-ref o1 25))
                    (eps1  (u32vector-ref o1 33))
                    (has-w (if (%sf-valid-w? w1) 1 0)))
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
            ;; Pattern 6b: 4-op (or 3-op Over-RAM `CB A_L`) `RMSNORM_ADD(2) + ROUTER_TOPK[norm](8) + RMSNORM(1) [+ RMSNORM(1)]`
            ;; Advances by `1` so index `i + 1` retains Pattern 3b/3 fallback if a sub-range starts at `i + 1`.
            ((and (fx>= p-rn-rtri 0)
                  (fx>= p-rproj-b 0) (fx>= p-rsel-b 0)
                  (fx< (fx+ i 2) nops)
                  (fx= k0 +sf-op-rmsnorm-add+)
                  (fx= k1 +sf-op-router-topk+)
                  (fx= (u32vector-ref (vector-ref ops (fx+ i 2)) 0) +sf-op-rmsnorm+))
             (let* ((o2     (vector-ref ops (fx+ i 2)))
                    (src0   (u32vector-ref o0 1)) (dst0   (u32vector-ref o0 2))
                    (w0     (u32vector-ref o0 9)) (H0     (u32vector-ref o0 25))
                    (eps0   (u32vector-ref o0 33))
                    (src-r  (u32vector-ref o1 1)) (ids-b  (u32vector-ref o1 2))
                    (tw-b   (u32vector-ref o1 3)) (b3-r   (u32vector-ref o1 4))
                    (w0-r   (u32vector-ref o1 9)) (w1-r   (u32vector-ref o1 10))
                    (w2-r   (u32vector-ref o1 11)) (w3-r  (u32vector-ref o1 12))
                    (Hr     (u32vector-ref o1 25)) (E0    (u32vector-ref o1 26))
                    (K0     (u32vector-ref o1 27)) (flags (u32vector-ref o1 28))
                    (eps-r  (u32vector-ref o1 33))
                    (src-m1 (u32vector-ref o2 1)) (dst-m1 (u32vector-ref o2 2))
                    (w-m1   (u32vector-ref o2 9)) (Hm1    (u32vector-ref o2 25))
                    (eps-m1 (u32vector-ref o2 33))
                    (base-ok?
                      (and (pvm-valid-buf? src0) (pvm-valid-buf? dst0) (%sf-valid-w? w0)
                           (pvm-valid-buf? ids-b) (pvm-valid-buf? tw-b) (pvm-valid-buf? dst-m1)
                           (%sf-valid-w? w0-r) (%sf-valid-w? w1-r) (%sf-valid-w? w-m1)
                           (fx= src-r dst0) (fx= src-m1 dst0)
                           (fx= Hr H0) (fx= Hm1 H0)
                           (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                           (fx> E0 0) (fx> K0 0)
                           (not (fx= (bitwise-and flags 1) 0))
                           (fx= eps-r eps-m1)
                           (not (fx= src0 dst0))
                           (not (fx= dst-m1 src0)) (not (fx= dst-m1 dst0))
                           (not (fx= dst-m1 ids-b)) (not (fx= dst-m1 tw-b))))
                    (o3     (and base-ok? (fx< (fx+ i 3) nops) (vector-ref ops (fx+ i 3))))
                    (quad-ok?
                      (and o3 (fx= (u32vector-ref o3 0) +sf-op-rmsnorm+)
                           (let ((src-m2 (u32vector-ref o3 1))
                                 (dst-m2 (u32vector-ref o3 2))
                                 (w-m2   (u32vector-ref o3 9))
                                 (Hm2    (u32vector-ref o3 25))
                                 (eps-m2 (u32vector-ref o3 33)))
                             (and (pvm-valid-buf? dst-m2) (%sf-valid-w? w-m2)
                                  (fx= src-m2 dst0) (fx= Hm2 H0) (fx= eps-r eps-m2)
                                  (not (fx= dst-m2 src0)) (not (fx= dst-m2 dst0))
                                  (not (fx= dst-m2 dst-m1)) (not (fx= dst-m2 ids-b))
                                  (not (fx= dst-m2 tw-b)))))))
               (if base-ok?
                 (begin
                   (vector-set! plan i
                     (vector 'rmsnorm-add-router-tri
                             src0 w0 dst0 eps0
                             ids-b tw-b b3-r w0-r w1-r w2-r w3-r
                             dst-m1 w-m1
                             (if quad-ok? (u32vector-ref o3 2) -1)
                             (if quad-ok? (u32vector-ref o3 9) -1)
                             H0 E0 K0 flags eps-r))
                   (set! n-rn-rtri (fx+ n-rn-rtri 1))
                   (lp (fx+ i 1)))
                 (lp (fx+ i 1)))))
            ;; Pattern 6: `RMSNORM_ADD(2) + RMSNORM(1)` (ALL `B >= 1`)
            ((and (fx>= p-rn-rms 0)
                  (fx= k0 +sf-op-rmsnorm-add+)
                  (fx= k1 +sf-op-rmsnorm+))
             (let* ((src0   (u32vector-ref o0 1)) (dst0   (u32vector-ref o0 2))
                    (w0     (u32vector-ref o0 9)) (H0     (u32vector-ref o0 25))
                    (eps0   (u32vector-ref o0 33))
                    (src1   (u32vector-ref o1 1)) (y1     (u32vector-ref o1 2))
                    (w1     (u32vector-ref o1 9)) (H1     (u32vector-ref o1 25))
                    (eps1   (u32vector-ref o1 33))
                    (has-w2 (if (%sf-valid-w? w1) 1 0)))
               (if (and (pvm-valid-buf? src0) (pvm-valid-buf? dst0) (pvm-valid-buf? y1)
                        (%sf-valid-w? w0)
                        (fx= src1 dst0) (fx= H1 H0)
                        (fx> H0 0) (fx= (fxmodulo H0 4) 0)
                        (not (fx= src0 dst0)) (not (fx= y1 dst0)) (not (fx= y1 src0)))
                 (begin
                   (vector-set! plan i
                     (vector 'rmsnorm-add-rmsnorm src0 w0 dst0 w1 y1 H0 eps0 eps1 has-w2))
                   (set! n-rn-rms (fx+ n-rn-rms 1))
                   (lp (fx+ i 2)))
                 (lp (fx+ i 1)))))
            ;; Pattern 7: Zero-copy `LINEAR(src -> a, n0) + LINEAR(src -> b, n1) + BROADCAST_CONCAT(a, b -> dst, n0, n1, ord=2)`
            ;; At `B = 1`, eliminates `BROADCAST_CONCAT` and both intermediate activation copies with `0-ULP`
            ;; exactness across ALL quantizations via 16-byte-aligned disjoint-slice offset aliasing.
            ((and (fx< (fx+ i 2) nops)
                  (fx= k0 +sf-op-linear+)
                  (fx= k1 +sf-op-linear+)
                  (fx= (u32vector-ref (vector-ref ops (fx+ i 2)) 0) +sf-op-broadcast-concat+))
             (let* ((o2   (vector-ref ops (fx+ i 2)))
                    (src0 (u32vector-ref o0 1)) (a0   (u32vector-ref o0 2))
                    (w0   (u32vector-ref o0 9)) (t0   (u32vector-ref o0 17))
                    (n0   (u32vector-ref o0 25)) (K0  (u32vector-ref o0 26))
                    (ay0  (u32vector-ref o0 27)) (m0  (u32vector-ref o0 28))
                    (src1 (u32vector-ref o1 1)) (b1   (u32vector-ref o1 2))
                    (w1   (u32vector-ref o1 9)) (t1   (u32vector-ref o1 17))
                    (n1   (u32vector-ref o1 25)) (K1  (u32vector-ref o1 26))
                    (ay1  (u32vector-ref o1 27)) (m1  (u32vector-ref o1 28))
                    (ca   (u32vector-ref o2 1)) (cb   (u32vector-ref o2 2))
                    (dst  (u32vector-ref o2 3)) (cn0  (u32vector-ref o2 25))
                    (cn1  (u32vector-ref o2 26)) (ord (u32vector-ref o2 27)))
               (if (and (pvm-valid-buf? src0) (pvm-valid-buf? a0)
                        (pvm-valid-buf? b1) (pvm-valid-buf? dst)
                        (%sf-valid-w? w0) (%sf-valid-w? w1)
                        (fx= src1 src0) (fx= K1 K0) (fx> K0 0)
                        (fx= ay0 0) (fx= ay1 0) (fx<= m0 1) (fx<= m1 1)
                        (fx= ord 2) (fx= ca a0) (fx= cb b1)
                        (fx= cn0 n0) (fx= cn1 n1)
                        (fx> n0 0) (fx> n1 0) (fx= (fxmodulo n0 4) 0)
                        (not (fx= a0 b1)) (not (fx= a0 src0)) (not (fx= b1 src0))
                        (not (fx= a0 dst)) (not (fx= b1 dst)) (not (fx= src0 dst))
                        (pvm-scratch-buf-dead-after? read-op a0 (fx+ i 3) nops)
                        (pvm-scratch-buf-dead-after? read-op b1 (fx+ i 3) nops))
                 (begin
                   (vector-set! plan i
                     (vector 'linear-pair-concat-b1 src0 dst w0 t0 n0 w1 t1 n1 K0))
                   (set! n-lcat (fx+ n-lcat 1))
                   ;; Advance to `i + 2` (NOT `i + 3`) so `BROADCAST_CONCAT` at `i + 2` can
                   ;; also register Pattern 1b (`gdn-concat-conv-l2`) for `B > 1` waves!
                   (lp (fx+ i 2)))
                 (lp (fx+ i 1)))))
            (else (lp (fx+ i 1))))))))
  (make-superstage-fusion-bank
    p-gdn p-gdn-cat p-mrg p-mrg-rms p-rdual p-rtri p-hcpn p-res-rms p-rn-rms p-rn-rtri
    p-rproj-b1 p-rproj-b p-rproj-ax p-rsel-b p-rsel-m
    plan n-gdn n-gdn-cat n-mrg n-mrg-rms n-rd n-rt n-hcpn n-res-rms n-rn-rms n-rn-rtri n-lcat
    0 0 0 0 0 0 0 0 0 0 0 0 0))

(def (superstage-fusion-bank-any-plan? (bank : superstage-fusion-bank)) => :boolean
  (using (b bank :- superstage-fusion-bank)
    (or (fx> b.plan-gdn-conv-l2 0)
        (fx> b.plan-gdn-cat-conv-l2 0)
        (fx> b.plan-rmsnorm-merge 0)
        (fx> b.plan-rmsnorm-merge-rms 0)
        (fx> b.plan-router-dual 0)
        (fx> b.plan-router-tri 0)
        (fx> b.plan-hc-post-norm 0)
        (fx> b.plan-residual-add-rms 0)
        (fx> b.plan-rmsnorm-add-rms 0)
        (fx> b.plan-rmsnorm-add-rtri 0)
        (fx> b.plan-linear-pair-cat 0))))

(def (superstage-fusion-bank-reset-stats! (bank : superstage-fusion-bank)) => :void
  (using (b bank :- superstage-fusion-bank)
    (set! b.gdn-conv-l2-hits 0)
    (set! b.gdn-cat-conv-l2-hits 0)
    (set! b.rmsnorm-merge-hits 0)
    (set! b.rmsnorm-merge-rms-hits 0)
    (set! b.router-dual-hits 0)
    (set! b.router-tri-hits 0)
    (set! b.hc-post-norm-hits 0)
    (set! b.residual-add-rms-hits 0)
    (set! b.rmsnorm-add-rms-hits 0)
    (set! b.rmsnorm-add-rtri-hits 0)
    (set! b.linear-pair-cat-hits 0)
    (set! b.dispatches-saved 0))
  (void))

(def (superstage-fusion-bank-stats (bank : superstage-fusion-bank)) => :list
  (using (b bank :- superstage-fusion-bank)
    `((plan-gdn-conv-l2       . ,b.plan-gdn-conv-l2)
      (plan-gdn-cat-conv-l2   . ,b.plan-gdn-cat-conv-l2)
      (plan-rmsnorm-merge     . ,b.plan-rmsnorm-merge)
      (plan-rmsnorm-merge-rms . ,b.plan-rmsnorm-merge-rms)
      (plan-router-dual       . ,b.plan-router-dual)
      (plan-router-tri        . ,b.plan-router-tri)
      (plan-hc-post-norm      . ,b.plan-hc-post-norm)
      (plan-residual-add-rms  . ,b.plan-residual-add-rms)
      (plan-rmsnorm-add-rms   . ,b.plan-rmsnorm-add-rms)
      (plan-rmsnorm-add-rtri  . ,b.plan-rmsnorm-add-rtri)
      (plan-linear-pair-cat   . ,b.plan-linear-pair-cat)
      (gdn-conv-l2-hits       . ,b.gdn-conv-l2-hits)
      (gdn-cat-conv-l2-hits   . ,b.gdn-cat-conv-l2-hits)
      (rmsnorm-merge-hits     . ,b.rmsnorm-merge-hits)
      (rmsnorm-merge-rms-hits . ,b.rmsnorm-merge-rms-hits)
      (router-dual-hits       . ,b.router-dual-hits)
      (router-tri-hits        . ,b.router-tri-hits)
      (hc-post-norm-hits      . ,b.hc-post-norm-hits)
      (residual-add-rms-hits  . ,b.residual-add-rms-hits)
      (rmsnorm-add-rms-hits   . ,b.rmsnorm-add-rms-hits)
      (rmsnorm-add-rtri-hits  . ,b.rmsnorm-add-rtri-hits)
      (linear-pair-cat-hits   . ,b.linear-pair-cat-hits)
      (dispatches-saved       . ,b.dispatches-saved))))
