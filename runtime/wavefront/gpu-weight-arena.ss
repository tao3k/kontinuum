;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Cold-Arena K-Major `Q4_0_GPU` Weight Manager &
;;; Pareto `0-ULP` Multi-Op Fusion Rewriter
;;; (`runtime/wavefront/gpu-weight-arena.ss`).
;;;
;;; Architectural Guarantees (Lean 4 Theorem 24 + Quint Red/Blue Verified):
;;;   - ZERO C/FFI edits, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`, ZERO raw mutex.
;;;   - Packs eligible dense `Q4_0` `LINEAR`, `GLU_LINEAR`, and `LM_HEAD_ARGMAX`
;;;     (`K % 64 == 0`) weight tensors ONCE into zero-bloat (`1,152 B` = `9 x 128 B`)
;;;     K-major `Q4_0_GPU` tiles (`storage-kind = 0`, survives resets).
;;;   - Model-blind admission: accelerates BOTH dense models (`OpenJEV-4B`) and
;;;     MoE shared-dense backbones (`Gemma-4-26B-A4B`) whenever eligible dense
;;;     `Q4_0` bytes fit within `max-bytes` (`<= 4,608 MiB`), leaving MoE expert
;;;     tables and `Q6_K` `LM-Head` tensors untouched.
;;;   - Measured Silicon Pareto Schedule across `B = 1..64` (112 static fusions):
;;;       - `B = 1`: `Q4GpuReg m1` Linear/GLU/LM-Head (`0` SRAM K-loop, `kp+1` prefetch).
;;;       - `B in {2..4}`: `Q4GpuReg m2/m4` body + `Q4GpuTile m8` MMA `LM-Head`
;;;         (eliminates `Q4GpuRegLmHeadOp. m4` register-spill penalty, `5.1x` faster `LM-Head`!).
;;;       - `B in {5..64}`: 2D batch-tiled (`gy = ceil(B / 16)`) `Q4GpuTileLinearOp` /
;;;         `Q4GpuTileLmHeadOp` (`5.7 KiB` lean SRAM) + unified `256t` Parallel 2-Barrier
;;;         `Q4GpuTileGluOp` (Lean Theorem 26, zero extra weight DRAM!).

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/interface metal-splitk-wks-admissible?)
        :tao3k/kontinuum/std/contracts/objects
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "persistent-megakernel-matcher.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +q4gpu-wire-dtype+
  +q4gpu-tile-bytes+
  +q4gpu-auto-max-dense-bytes+
  +q4gpu-moe-inram-max-pack-mib+
  (struct-out q4gpu-weight-arena)
  q4gpu-arena-estimate-bytes
  q4gpu-arena-admissible-dense?
  q4gpu-arena-moe-inram-admissible?
  q4gpu-arena-moe-inram-headroom-admissible?
  q4gpu-multi3-alias-safe?
  q4gpu-encode-post-rmsnorm-ctrl
  q4gpu-splitk-post-rmsnorm-admissible?
  q4gpu-splitk-post-rmsnorm-splits
  q4gpu-rmsnorm-glu-fused-admissible?
  q4gpu-arena-create
  q4gpu-arena-free!
  q4gpu-arena-install-rewriter!
  q4gpu-arena-restore-rewriter!
  q4gpu-arena-clear-rewriter!
  q4gpu-arena-stats
  Q4GpuWeightArena.)

(def +q4gpu-wire-dtype+ 2)
(def +q4gpu-tile-bytes+ 1152)
(def +f32-one-bits+     #x3F800000)
(def +q4gpu-auto-max-dense-bytes+ (* 4608 1048576))
(def +q4gpu-moe-inram-max-pack-mib+ 2048)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (host-clock-now-s)))
(def (%valid-w? (wid : :fixnum)) => :boolean (and (fx>= wid 0) (fx< wid #x80000000)))

;; SSOT byte estimator for eligible dense `Q4_0` `LINEAR` / `GLU_LINEAR` /
;; `LM_HEAD_ARGMAX` (`K % 64 == 0`) tensors (`FourDimLiveServingAndTokenBudgetSafety.lean`).
(def (q4gpu-arena-estimate-bytes prog) => :integer
  (let ((nops (gpu-prog-op-count prog))
        (v    (make-u32vector 40 0))
        (seen (make-hash-table-eqv))
        (tot  0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)) (dt (u32vector-ref v 17)))
        (when (and (fx= dt +q4gpu-wire-dtype+)
                   (or (fx= k +mg-op-linear+) (fx= k +mg-op-glu-linear+) (fx= k +mg-op-lm-head-argmax+)))
          (let ((N (u32vector-ref v 25)) (K (u32vector-ref v 26)))
            (when (and (fx> N 0) (fx> K 0) (fx= (fxmodulo K 64) 0))
              (let ((add! (lambda (wid)
                            (when (and (%valid-w? wid) (not (hash-get seen wid)))
                              (hash-put! seen wid #t)
                              (set! tot (+ tot (* (%cdiv N 32) (fxquotient K 64) +q4gpu-tile-bytes+)))))))
                (add! (u32vector-ref v 9))
                (when (fx= k +mg-op-glu-linear+) (add! (u32vector-ref v 10)))))))))
    (:- tot :integer)))

;; Model-blind admission: admits ANY dense or MoE shared-dense `Q4_0` backbone
;; whose eligible `LINEAR` / `GLU_LINEAR` / `LM_HEAD_ARGMAX` (`K % 64 == 0`)
;; tensors fit within `max-bytes` (`<= 4,608 MiB`).
(def (q4gpu-arena-admissible-dense? prog (max-bytes : :fixnum := +q4gpu-auto-max-dense-bytes+)) => :boolean
  (let ((tot (q4gpu-arena-estimate-bytes prog)))
    (and (> tot 0) (<= tot max-bytes))))

;; Model-blind, Over-RAM-safe admission for `Q4GpuWeightArena.` on shared-dense `Q4_0`
;; backbones of In-RAM Strided MoE models (`SC-6`, `InramMoeQ4GpuSplitkFrechetAndKmslSealSafety.lean`).
;; Strictly rejects Over-RAM (`inram-strided? = #f`) so Over-RAM models incur 0 B extra!
(def (q4gpu-arena-moe-inram-admissible?
       (has-moe? : :boolean)
       (inram-strided? : :boolean)
       (arena-attached? : :boolean)
       (allow-sync-pack? : :boolean)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (est-pack-mb : :fixnum)
       (floor-ram-mb : :fixnum := 4096)
       (swap-used-mb : :fixnum := 0)
       (pressure-level : :fixnum := 0)
       (max-idle-swap-mb : :fixnum := 12288)
       (max-moe-pack-mb : :fixnum := +q4gpu-moe-inram-max-pack-mib+)) => :boolean
  (let ((flr (fxmax 2048 (fxmin 8192 floor-ram-mb)))
        (swm (fxmax 4096 (fxmin 16384 max-idle-swap-mb))))
    (and has-moe?
         inram-strided?
         (not arena-attached?)
         allow-sync-pack?
         (fx= active-turns 0)
         (fx> est-pack-mb 0)
         (fx<= est-pack-mb max-moe-pack-mb)
         (fx= pressure-level 0)
         (fx>= avail-ram-mb (fx+ est-pack-mb flr))
         (fx< swap-used-mb swm))))

;; Headroom-dominant In-RAM Strided MoE `Q4GpuWeightArena` admission
;; (`InramHeadroomQ4ArenaAndStdDecodingPurityLaw.lean`, Theorems 1-7):
;; Strictly rejects Over-RAM (`inram-strided? = #f` -> 0 B), any non-zero kernel
;; pressure (`pressure-level > 0`), active turns (`active-turns > 0`), cap overflow,
;; and extreme swap (`swap-used-mb >= 2 * swm`), while admitting idle desktop swap
;; under normal pressure when strong live free RAM headroom (`avail >= est + 2 * flr`) holds.
(def (q4gpu-arena-moe-inram-headroom-admissible?
       (has-moe? : :boolean)
       (inram-strided? : :boolean)
       (arena-attached? : :boolean)
       (allow-sync-pack? : :boolean)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (est-pack-mb : :fixnum)
       (floor-ram-mb : :fixnum := 4096)
       (swap-used-mb : :fixnum := 0)
       (pressure-level : :fixnum := 0)
       (max-idle-swap-mb : :fixnum := 12288)
       (max-moe-pack-mb : :fixnum := +q4gpu-moe-inram-max-pack-mib+)) => :boolean
  (let* ((flr (fxmax 2048 (fxmin 8192 floor-ram-mb)))
         (swm (fxmax 4096 (fxmin 16384 max-idle-swap-mb)))
         (base-ok?
           (and has-moe?
                inram-strided?
                (not arena-attached?)
                allow-sync-pack?
                (fx= active-turns 0)
                (fx> est-pack-mb 0)
                (fx<= est-pack-mb max-moe-pack-mb)
                (fx= pressure-level 0)
                (fx>= avail-ram-mb (fx+ est-pack-mb flr))))
         (swap-ok?
           (or (fx< swap-used-mb swm)
               (and (fx>= avail-ram-mb (fx+ est-pack-mb (fx* 2 flr)))
                    (fx< swap-used-mb (fx* 2 swm))))))
    (and base-ok? swap-ok?)))

;; Pure Lean-matched Lever A3 (`SC-10..SC-12`, `Q4GpuMultiProjPostRmsNormAndParetoGluSafety.lean`)
;; admissibility & bit-packing predicates.
(def (q4gpu-multi3-alias-safe?
       (x-in : :fixnum) (y0 : :fixnum) (y1 : :fixnum) (y2 : :fixnum) (is-3way? : :boolean)) => :boolean
  (and (not (fx= y0 x-in)) (not (fx= y1 x-in)) (not (fx= y0 y1))
       (or (not is-3way?)
           (and (not (fx= y2 x-in)) (not (fx= y2 y0)) (not (fx= y2 y1))))))

(def (q4gpu-encode-post-rmsnorm-ctrl (add-y? : :boolean) (has-w? : :boolean)) => :fixnum
  (fx+ (if add-y? 1 0) (if has-w? 2 0)))

(def (q4gpu-splitk-post-rmsnorm-admissible?
       (reg? : :boolean) (B : :fixnum) (N : :fixnum) (K : :fixnum)
       (tmp-dead? : :boolean) (x-in : :fixnum) (tmp-buf : :fixnum) (dst-buf : :fixnum)) => :boolean
  (let* ((b-cls (if (and (fx>= B 1) (fx<= B +uwc-max-hardware-batch+)) (dyadic-batch-class B) B))
         (gx64  (%cdiv N 64))
         (nk64  (fxarithmetic-shift-right K 6)))
    (and reg? (fx>= B 3) (fx<= B 16)
         (fx> N 0) (fx<= N 4096) (fx= (fxand N 3) 0)
         (fx<= gx64 48) (fx>= nk64 32)
         (fx<= (fx* (fx* (fx* 4 b-cls) N) 4) 1048576)
         tmp-dead? (not (fx= tmp-buf x-in)) (not (fx= tmp-buf dst-buf)))))

(def (q4gpu-splitk-post-rmsnorm-splits (N : :fixnum) (K : :fixnum) (B : :fixnum)) => :fixnum
  (let ((nk64 (fxarithmetic-shift-right K 6)))
    (if (and (fx>= B 3) (fx<= B 16) (fx> N 0) (fx<= N 4096) (fx= (fxand N 3) 0)
             (fx>= K 2048) (fx= (fxand K 63) 0) (fx<= (%cdiv N 64) 48))
      (if (fx<= B 4) (if (fx>= nk64 64) 2 4) (if (fx< nk64 48) 2 4))
      0)))

(def (q4gpu-rmsnorm-glu-fused-admissible?
       (B : :fixnum) (N : :fixnum) (reg? : :boolean) (reg128-m1? : :boolean)) => :boolean
  (cond
    ;; `PB-2a`: `mg_rmsnorm_glu_q4reg_ds_m1` tiles `N` across threadgroups and only
    ;; reduces over `K <= 4096` (checked at dispatch), admitting up to `N <= 16384`.
    ((fx= B 1) (and reg? (fx> N 0) (fx<= N 16384)))
    ((and (fx>= B 3) (fx<= B 4)) (and (not reg128-m1?) (fx<= N 4096)))
    ((and (fx>= B 5) (fx<= B 64)) (fx< (%cdiv N 32) 48))
    (else #f)))

(defstruct q4gpu-weight-arena
  (prog
   wmap
   (n-tensors         : :fixnum)
   (pack-bytes        : :fixnum)
   (pack-ms           : :flonum)
   ;; K-Major `Q4_0_GPU` Reg (`m1`, `dk-m1`, `m2`, `m4`) + Dual-N `BN=64` Shared-`sA` MMA (`m8`, `m16`) + `256t` Parallel GLU
   (p-rlin-m1         : :fixnum) (p-rlin-dk-m1      : :fixnum) (p-rlin-m2         : :fixnum) (p-rlin-m4         : :fixnum)
   (p-lin-m8          : :fixnum) (p-lin-m16         : :fixnum)
   (p-dual-m8         : :fixnum) (p-dual-m16        : :fixnum)
   (p-multi3-m8       : :fixnum) (p-multi3-m16      : :fixnum) (p-rmulti3-dk-m1   : :fixnum)
   (p-sk-m8           : :fixnum) (p-sk-m16          : :fixnum) (p-sk-red          : :fixnum) (p-sk-post-rmsn    : :fixnum)
   (sk-buf            : :fixnum)
   (p-rglu-m1         : :fixnum) (p-rglu-m2         : :fixnum) (p-rglu-m4         : :fixnum)
   (p-glu-m8          : :fixnum) (p-glu-m16         : :fixnum)
   (p-rms-glu-m1      : :fixnum) (p-rms-glu-m8      : :fixnum) (p-rms-glu-m16     : :fixnum)
   (p-rlm-m1          : :fixnum) (p-rlm-m4          : :fixnum) (p-lm-m8           : :fixnum) (p-lm-m16          : :fixnum)
   (p-argmax-red      : :fixnum) (p-f32-dual        : :fixnum)
   (fusion-plan       : :vector)
   (fused-rms-glu-n   : :fixnum)
   (fused-add-n       : :fixnum)
   (fused-q4cat-n     : :fixnum)
   (fused-f32cat-n    : :fixnum)
   (fused-q4m3-n      : :fixnum)
   (fused-post-rmsn-n : :fixnum)
   (revision          : :fixnum))
  transparent: #t
  final: #t)

;; Pre-scan static graph ops ONCE to plan exact `0-ULP` multi-op fusions:
;;   - `#(rmsnorm-glu w-norm eps-bits bg bu x-in dst-y N K act)` (2 ops -> 1, `B in [3..64]`)
;;   - `#(lin-add     bid x-in dst-b0 N K)`                      (2 ops -> 1)
;;   - `#(q4-concat   bid0 bid1 x-in dst-y N0 N1 K)`             (3 ops -> 2 or 1)
;;   - `#(f32-concat  w0 w1 x-in dst-y N0 N1 K)`                 (3 ops -> 1)
(def (%build-fusion-plan prog wmap)
  (let* ((nops (gpu-prog-op-count prog))
         (ops  (make-vector nops #f))
         (plan (make-vector nops #f))
         (read-op (lambda (j) (vector-ref ops j)))
         (n-rglu 0) (n-add 0) (n-q4c 0) (n-f32c 0) (n-q4m3 0) (n-prmsn 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (let ((v (make-u32vector 40 0)))
        (gpu-prog-read-op prog i v)
        (vector-set! ops i v)))
    (let* ((mult-1? (lambda (o) (let ((m (u32vector-ref o 28))) (or (fx= m 0) (fx= m 1)))))
           (pcat?   (lambda (oc oa ob)
                      (and (fx= (u32vector-ref oc 0) 22)
                           (fx= (u32vector-ref oc 27) 2)
                           (fx= (u32vector-ref oc 1) (u32vector-ref oa 2))
                           (fx= (u32vector-ref oc 2) (u32vector-ref ob 2))
                           (fx= (u32vector-ref oc 25) (u32vector-ref oa 25))
                           (fx= (u32vector-ref oc 26) (u32vector-ref ob 25)))))
           (q4lin?  (lambda (o)
                      (and (fx= (u32vector-ref o 0) +mg-op-linear+)
                           (fx= (u32vector-ref o 17) +q4gpu-wire-dtype+)
                           (fx= (u32vector-ref o 27) 0) (mult-1? o)
                           (hash-get wmap (u32vector-ref o 9)))))
           (try-2!  (lambda (i o0 o1)
                      (let ((b0 (hash-get wmap (u32vector-ref o0 9))))
                        (cond
                          ((not (and (fx= (u32vector-ref o0 17) +q4gpu-wire-dtype+) b0)) 0)
                          ((and (q4lin? o1)
                                (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                                (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                                (q4gpu-multi3-alias-safe?
                                  (u32vector-ref o0 1) (u32vector-ref o0 2)
                                  (u32vector-ref o1 2) -1 #f))
                           (vector-set! plan i
                             (vector 'q4-multi2 b0 (hash-get wmap (u32vector-ref o1 9))
                                     (u32vector-ref o0 1) (u32vector-ref o0 2) (u32vector-ref o1 2)
                                     (u32vector-ref o0 25) (u32vector-ref o1 25) (u32vector-ref o0 26)))
                           (set! n-q4m3 (fx+ n-q4m3 1)) 2)
                          ((and (fx= (u32vector-ref o1 0) 21)
                                (fx= (u32vector-ref o1 2) (u32vector-ref o0 2))
                                (fx= (u32vector-ref o1 25) (u32vector-ref o0 25))
                                (fx= (u32vector-ref o1 33) +f32-one-bits+)
                                (pvm-scratch-buf-dead-after? read-op (u32vector-ref o0 2) (fx+ i 2) nops))
                           (vector-set! plan i
                             (vector 'lin-add b0 (u32vector-ref o0 1) (u32vector-ref o1 1)
                                     (u32vector-ref o0 25) (u32vector-ref o0 26)))
                           (set! n-add (fx+ n-add 1)) 2)
                          ((and (or (fx= (u32vector-ref o1 0) 1) (fx= (u32vector-ref o1 0) 2))
                                (fx= (u32vector-ref o1 1) (u32vector-ref o0 2))
                                (fx= (u32vector-ref o1 25) (u32vector-ref o0 25))
                                (fx<= (u32vector-ref o0 25) 4096) (fx= (fxand (u32vector-ref o0 25) 3) 0)
                                (or (fx= (u32vector-ref o1 0) 1) (%valid-w? (u32vector-ref o1 9)))
                                (not (fx= (u32vector-ref o0 2) (u32vector-ref o0 1)))
                                (not (fx= (u32vector-ref o0 2) (u32vector-ref o1 2)))
                                (pvm-scratch-buf-dead-after? read-op (u32vector-ref o0 2) (fx+ i 2) nops))
                           (let* ((add-y? (fx= (u32vector-ref o1 0) 2))
                                  (w1     (u32vector-ref o1 9))
                                  (has-w? (or add-y? (%valid-w? w1))))
                             (vector-set! plan i
                               (vector 'lin-post-rmsnorm b0 (u32vector-ref o0 1) w1 (u32vector-ref o1 2)
                                       (u32vector-ref o0 25) (u32vector-ref o0 26)
                                       (u32vector-ref o1 33) (q4gpu-encode-post-rmsnorm-ctrl add-y? has-w?)
                                       (u32vector-ref o0 2)))
                             (set! n-prmsn (fx+ n-prmsn 1)) 2))
                          (else 0))))))
      (let lp ((i 0))
        (when (fx< i nops)
          (let* ((o0  (vector-ref ops i))
                 (k0  (u32vector-ref o0 0))
                 (dt0 (u32vector-ref o0 17)))
            (cond
              ((and (fx= k0 +pvm-op-rmsnorm+) (fx< (fx+ i 1) nops)
                    (%valid-w? (u32vector-ref o0 9)))
               (let* ((o1     (vector-ref ops (fx+ i 1)))
                      (x-in   (u32vector-ref o0 1))
                      (x-norm (u32vector-ref o0 2))
                      (w-norm (u32vector-ref o0 9))
                      (H0     (u32vector-ref o0 25))
                      (eps0   (u32vector-ref o0 33))
                      (dst-y  (u32vector-ref o1 2))
                      (N1     (u32vector-ref o1 25))
                      (K1     (u32vector-ref o1 26))
                      (act1   (u32vector-ref o1 27))
                      (bg     (hash-get wmap (u32vector-ref o1 9)))
                      (bu     (hash-get wmap (u32vector-ref o1 10))))
                 (if (and (fx= (u32vector-ref o1 0) +mg-op-glu-linear+)
                          (fx= (u32vector-ref o1 17) +q4gpu-wire-dtype+)
                          (fx= (u32vector-ref o1 1) x-norm)
                          (not (fx= x-in x-norm))
                          (not (fx= dst-y x-in)) (not (fx= dst-y x-norm))
                          (fx> N1 0) (fx= K1 H0) (fx= (fxmodulo K1 64) 0)
                          (fixnum? bg) (fixnum? bu)
                          (pvm-scratch-buf-dead-after? read-op x-norm (fx+ i 2) nops))
                   (begin
                     (vector-set! plan i
                       (vector 'rmsnorm-glu w-norm eps0 bg bu x-in dst-y N1 K1 act1))
                     (set! n-rglu (fx+ n-rglu 1))
                     (lp (fx+ i 2)))
                   (lp (fx+ i 1)))))
              ((and (fx= k0 +mg-op-linear+) (fx= (u32vector-ref o0 27) 0) (mult-1? o0)
                    (fx< (fx+ i 2) nops))
               (let* ((o1 (vector-ref ops (fx+ i 1)))
                      (o2 (vector-ref ops (fx+ i 2)))
                      (same-in? (and (fx= (u32vector-ref o1 0) +mg-op-linear+)
                                     (fx= (u32vector-ref o1 17) dt0)
                                     (fx= (u32vector-ref o1 27) 0) (mult-1? o1)
                                     (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                                     (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                                     (pcat? o2 o0 o1))))
                 (cond
                   ((and same-in? (fx= dt0 +q4gpu-wire-dtype+)
                         (hash-get wmap (u32vector-ref o0 9))
                         (hash-get wmap (u32vector-ref o1 9)))
                    (vector-set! plan i
                      (vector 'q4-concat
                              (hash-get wmap (u32vector-ref o0 9))
                              (hash-get wmap (u32vector-ref o1 9))
                              (u32vector-ref o0 1) (u32vector-ref o2 3)
                              (u32vector-ref o0 25) (u32vector-ref o1 25)
                              (u32vector-ref o0 26)))
                    (set! n-q4c (fx+ n-q4c 1))
                    (lp (fx+ i 3)))
                   ((and same-in? (fx= dt0 0)
                         (fx<= (u32vector-ref o0 25) 64) (fx<= (u32vector-ref o1 25) 64)
                         (fx= (fxmodulo (u32vector-ref o0 26) 128) 0))
                    (vector-set! plan i
                      (vector 'f32-concat
                              (u32vector-ref o0 9) (u32vector-ref o1 9)
                              (u32vector-ref o0 1) (u32vector-ref o2 3)
                              (u32vector-ref o0 25) (u32vector-ref o1 25)
                              (u32vector-ref o0 26)))
                    (set! n-f32c (fx+ n-f32c 1))
                    (lp (fx+ i 3)))
                   ((and (q4lin? o0) (q4lin? o1) (q4lin? o2)
                         (fx= (u32vector-ref o1 1) (u32vector-ref o0 1))
                         (fx= (u32vector-ref o2 1) (u32vector-ref o0 1))
                         (fx= (u32vector-ref o1 26) (u32vector-ref o0 26))
                         (fx= (u32vector-ref o2 26) (u32vector-ref o0 26))
                         (q4gpu-multi3-alias-safe?
                           (u32vector-ref o0 1) (u32vector-ref o0 2)
                           (u32vector-ref o1 2) (u32vector-ref o2 2) #t))
                    (vector-set! plan i
                      (vector 'q4-multi3
                              (hash-get wmap (u32vector-ref o0 9))
                              (hash-get wmap (u32vector-ref o1 9))
                              (hash-get wmap (u32vector-ref o2 9))
                              (u32vector-ref o0 1)
                              (u32vector-ref o0 2) (u32vector-ref o1 2) (u32vector-ref o2 2)
                              (u32vector-ref o0 25) (u32vector-ref o1 25) (u32vector-ref o2 25)
                              (u32vector-ref o0 26)))
                    (set! n-q4m3 (fx+ n-q4m3 1))
                    (lp (fx+ i 3)))
                   (else (let ((adv (try-2! i o0 o1)))
                           (lp (fx+ i (if (fx> adv 0) adv 1))))))))
              ((and (fx= k0 +mg-op-linear+) (fx= dt0 +q4gpu-wire-dtype+)
                    (fx= (u32vector-ref o0 27) 0) (mult-1? o0)
                    (fx< (fx+ i 1) nops) (hash-get wmap (u32vector-ref o0 9)))
               (let ((adv (try-2! i o0 (vector-ref ops (fx+ i 1)))))
                 (lp (fx+ i (if (fx> adv 0) adv 1)))))
              (else (lp (fx+ i 1))))))))
    (values plan n-rglu n-add n-q4c n-f32c n-q4m3 n-prmsn)))

;; Cold-arena pack all eligible dense `Q4_0` (`K % 64 == 0`) weight matrices ONCE on GPU.
(def (q4gpu-arena-create prog)
  (let ((p-pack (%pso1 prog "mg_pack_q4_gpu_tile")))
    (if (fx< p-pack 0)
      #f
      (let* ((t0   (%now-ms))
             (nops (gpu-prog-op-count prog))
             (v    (make-u32vector 40 0))
             (wmap (make-hash-table-eqv))
             (jobs '())
             (tot-bytes 0)
             (add-w! (lambda (wid N K)
                       (when (and (%valid-w? wid) (fx> N 0) (fx> K 0)
                                  (fx= (fxmodulo K 64) 0) (not (hash-get wmap wid)))
                         (let* ((nt32 (%cdiv N 32)) (nk64 (fxquotient K 64))
                                (sz   (* nt32 nk64 +q4gpu-tile-bytes+))
                                (bid  (gpu-prog-alloc-raw-buf! prog sz 0)))
                           (when (fx>= bid 0)
                             (hash-put! wmap wid bid)
                             (set! tot-bytes (+ tot-bytes sz))
                             (set! jobs (cons (vector wid bid N K nt32 nk64) jobs))))))))
        (do ((i 0 (fx+ i 1))) ((fx>= i nops))
          (gpu-prog-read-op prog i v)
          (let ((k (u32vector-ref v 0)) (dt (u32vector-ref v 17)))
            (when (fx= dt +q4gpu-wire-dtype+)
              (cond
                ((or (fx= k +mg-op-linear+) (fx= k +mg-op-lm-head-argmax+))
                 (add-w! (u32vector-ref v 9) (u32vector-ref v 25) (u32vector-ref v 26)))
                ((fx= k +mg-op-glu-linear+)
                 (add-w! (u32vector-ref v 9)  (u32vector-ref v 25) (u32vector-ref v 26))
                 (add-w! (u32vector-ref v 10) (u32vector-ref v 25) (u32vector-ref v 26)))))))
        (let* ((js   (reverse jobs))
               (tape (make-u8vector (fx* 16 +dev-disp-bytes+) 0)))
          (let lp ((xs js) (c 0))
            (cond
              ((null? xs)
               (when (fx> c 0)
                 (let ((tk (gpu-prog-submit-tape! prog tape c)))
                   (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog))))
              (else
               (let* ((jb (car xs)) (wid (vector-ref jb 0)) (bid (vector-ref jb 1))
                      (N (vector-ref jb 2)) (K (vector-ref jb 3))
                      (nt32 (vector-ref jb 4)) (nk64 (vector-ref jb 5)))
                 (pack-gpu-dispatch-256b!
                   tape c +dev-disp-tg+ p-pack nt32 nk64 1 128 1 1
                   `((0 ,(%h-w wid)) (1 ,(%h-dev bid)))
                   `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
                 (let ((nc (fx+ c 1)))
                   (if (fx>= nc 16)
                     (begin
                       (let ((tk (gpu-prog-submit-tape! prog tape nc)))
                         (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog))
                       (lp (cdr xs) 0))
                     (lp (cdr xs) nc))))))))
        (let-values (((fplan n-rglu n-add n-q4c n-f32c n-q4m3 n-prmsn) (%build-fusion-plan prog wmap)))
          (let ((sk-b (gpu-prog-alloc-raw-buf! prog 1048576 1)))
          (make-q4gpu-weight-arena
            prog wmap (length jobs) tot-bytes (- (%now-ms) t0)
            (%pso1 prog "mg_qmm_q4reg_m1")    (%pso1 prog "mg_qmm_q4reg_dk_m1") (%pso1 prog "mg_qmm_q4reg_m2")    (%pso1 prog "mg_qmm_q4reg_m4")
            (%pso1 prog "mg_qmm_q4gpu_m8")    (%pso1 prog "mg_qmm_q4gpu_m16")
            (%pso1 prog "mg_qmm_q4gpu_dual_m8") (%pso1 prog "mg_qmm_q4gpu_dual_m16")
            (%pso1 prog "mg_qmm_q4gpu_multi3_m8") (%pso1 prog "mg_qmm_q4gpu_multi3_m16") (%pso1 prog "mg_qmm_q4reg_dk_multi3_m1")
            (let ((p-wks-sk (%pso1 prog "mg_qmm_q4gpu_wks_sk_m8")))
              (if (fx>= p-wks-sk 0) p-wks-sk (%pso1 prog "mg_qmm_q4gpu_sk_m8")))
            ;; Real M2 Pro silicon shootout (`Down 2560x9216 x 32L B=16`): `sk_m16` (`2` accs,
            ;; `BN=64`, `7.60 ms`) beats 4-accumulator `wks_sk_m16` (`10.18 ms`) by `-25.3%`
            ;; and `Out 2560x4096` (`3.68 ms` vs `5.00 ms`) by `-26.4%`; keep `wks_sk` strictly `B <= 8`.
            (%pso1 prog "mg_qmm_q4gpu_sk_m16")
            (%pso1 prog "mg_splitk_reduce_f32") (%pso1 prog "mg_splitk_reduce_post_rmsnorm_f32")
            sk-b
            (%pso1 prog "mg_glu_q4reg_m1")    (%pso1 prog "mg_glu_q4reg_m2")    (%pso1 prog "mg_glu_q4reg_m4")
            (%pso1 prog "mg_glu_q4gpu_m8")    (%pso1 prog "mg_glu_q4gpu_m16")
            (%pso1 prog "mg_rmsnorm_glu_q4reg_ds_m1") (%pso1 prog "mg_rmsnorm_glu_q4gpu_m8") (%pso1 prog "mg_rmsnorm_glu_q4gpu_m16")
            (%pso1 prog "mg_lmhead_q4reg_m1") (%pso1 prog "mg_lmhead_q4reg_m4") (%pso1 prog "mg_lmhead_q4gpu_m8") (%pso1 prog "mg_lmhead_q4gpu_m16")
            (%pso1 prog "mg_argmax_reduce_b") (%pso1 prog "mg_qmm_f32_dual_concat_b")
            fplan n-rglu n-add n-q4c n-f32c n-q4m3 n-prmsn 1)))))))

(def (%emit-q4-lin! a col emit-tg! bid x-bid y-bid N K B mult y-ctrl y-stride mode wks-sk?)
  (using (a :- q4gpu-weight-arena)
    (let* ((eff-b   (fx* B mult))
           (b-cls   (if (and (fx>= eff-b 1) (fx<= eff-b +uwc-max-hardware-batch+))
                      (dyadic-batch-class eff-b) eff-b))
           (reg?    (not (eq? mode 'mma-only)))
           (dk-m1?  (and reg? (not (eq? mode 'reg128-m1)) (fx>= a.p-rlin-dk-m1 0)))
           (b34mma? (and reg? (not (eq? mode 'reg128-m1))))
           (nk64    (fxarithmetic-shift-right K 6))
           (gx64    (%cdiv N 64))
           ;; Lean Theorems 32 & 35 + DW-1a/1b + SC-7 (`InramMoeQ4GpuSplitkFrechetAndKmslSealSafety.lean`):
           ;; Deterministic Split-K (`S = 4`, `nk64 >= 32` -> `>= 8` K-tiles/split) checked against
           ;; `dyadic-batch-class eff-b` guarantees 100% dyadic class uniformity and
           ;; strict `<= 1 MiB` scratch safety across `B in [3..16]`.
           (sk-min  (if b34mma? 3 5))
           (sk-s    (if (and reg? (fx>= eff-b sk-min) (fx<= eff-b 16)
                             (fx<= N 4096) (fx<= gx64 48) (fx>= nk64 32)
                             (fx>= a.sk-buf 0) (fx>= a.p-sk-red 0))
                      4 0))
           (sk-pso  (cond ((fx= sk-s 0) -1)
                          ((fx<= eff-b 8) a.p-sk-m8)
                          (else a.p-sk-m16)))
           (use-wks? (and (metal-splitk-wks-admissible? eff-b)
                          (fixnum? wks-sk?)
                          (not (fx= (fxand wks-sk? (if (fx<= eff-b 8) 1 2)) 0))))
           (sk-gx   (if use-wks? (%cdiv N 32) gx64))
           (sk-bx   (if (and use-wks? (fx<= eff-b 8)) 128 256)))
      (when (and col (fx> B 1) (fx> mult 1) (not (fx= (fxand mult (fx- mult 1)) 0)))
        (tape-patch-collector-mark-non-dyadic! col))
      (if (and (fx> sk-s 0) (fx>= sk-pso 0)
               (fx<= (fx* (fx* (fx* sk-s b-cls) N) 4) 1048576))
        (let ((b1 (emit-tg! sk-pso sk-gx sk-s 1 sk-bx 1 1
                            `((0 ,(%h-dev bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev a.sk-buf)))
                            `((3 ,N) (4 ,K) (5 ,eff-b) (6 ,sk-s))))
              (b2 (emit-tg! a.p-sk-red (%cdiv (fx* eff-b N) 256) 1 1 256 1 1
                            `((0 ,(%h-dev a.sk-buf)) (1 ,(%h-dev y-bid)))
                            `((2 ,N) (3 ,eff-b) (4 ,sk-s) (5 ,y-ctrl) (6 ,y-stride)))))
          (when col
            (tape-patch-record-batch-mul! col (fx+ b1 184) mult)
            (tape-patch-record-batch-ceil-div! col (fx+ b2 8) (fx* mult N) 256)
            (tape-patch-record-batch-mul! col (fx+ b2 180) mult))
          #t)
        (let* ((use-dk1? (and dk-m1? (fx= eff-b 1)))
               (use-r2?  (and reg? (fx= eff-b 2)))
               (use-r4?  (and reg? (not b34mma?) (fx<= eff-b 4)))
               (pso  (cond (use-dk1?                  a.p-rlin-dk-m1)
                           ((and reg? (fx= eff-b 1))  a.p-rlin-m1)
                           (use-r2?                   a.p-rlin-m2)
                           (use-r4?                   a.p-rlin-m4)
                           ((fx<= eff-b 8)            a.p-lin-m8)
                           ((fx<= eff-b 64)           a.p-lin-m16)
                           (else -1)))
               (bx   (if (or use-r2? use-r4? (and reg? (not use-dk1?) (fx= eff-b 1))) 128 256))
               (gx   (if (or (and reg? (fx<= eff-b 2)) use-r4?) (%cdiv N 32) gx64))
               (gy   (if (fx<= eff-b 16) 1 (%cdiv eff-b 16))))
          (if (fx< pso 0)
            #f
            (let ((b0 (emit-tg! pso gx gy 1 bx 1 1
                                `((0 ,(%h-dev bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid)))
                                `((3 ,N) (4 ,K) (5 ,eff-b) (6 ,y-ctrl) (7 ,y-stride)))))
              (when col
                (tape-patch-record-batch-ceil-div! col (fx+ b0 12) mult 16)
                (tape-patch-record-batch-mul! col (fx+ b0 184) mult))
              #t)))))))

;; Install composable Pareto-optimal multi-op fusion rewriter onto `tenc`
;; (`B in [min-b, max-b]`). Delegates unmatched ops (e.g. `+mg-op-gqa-attn+`)
;; to any previously installed rewriter and returns `prev` for restoration.
(def (q4gpu-arena-install-rewriter! (arena : q4gpu-weight-arena) tenc
                                    (mode : :symbol := 'pareto-f32)
                                    (min-b : :fixnum := 1)
                                    (max-b : :fixnum := 64))
  (using (a arena :- q4gpu-weight-arena)
    (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
           (prev-fn (and prev (cdr prev)))
           (rev     (fx+ a.revision 1))
           (wmap    a.wmap)
           (fplan   a.fusion-plan)
           (flen    (vector-length a.fusion-plan))
           (reg?    (not (eq? mode 'mma-only)))
           (wks-sk? (if (and (fx>= a.p-sk-m8 0) (fx>= (%pso1 a.prog "mg_qmm_q4gpu_wks_sk_m8") 0)) 1 0))
           (chain   (lambda (i op B emit-tg! rem)
                      (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
      (set! a.revision rev)
      (graph-tape-set-op-rewriter!
        tenc (list 'q4gpu-pareto mode min-b max-b rev (and prev (car prev)))
        (lambda (i op B emit-tg! rem)
          (if (or (fx> B max-b) (fx< B min-b)
                  ;; Lean Theorem 30 (`moe-pareto`): accelerate `B = 1` AND `B >= 5`,
                  ;; bypassing the `B in {2..4}` MoE dense `Q4GpuReg m4` spill region.
                  (and (eq? mode 'moe-pareto) (fx>= B 2) (fx<= B 4)))
            (chain i op B emit-tg! rem)
            (let ((fp  (and (fx>= i 0) (fx< i flen) (vector-ref fplan i)))
                  (col (graph-tape-encoder-patch-col tenc)))
              (when (and col (fx> B 1) (fx<= B +uwc-max-hardware-batch+))
                (let* ((bc (dyadic-batch-class B))
                       (lo (if (fx<= bc 2) bc (fx+ (fxarithmetic-shift-right bc 1) 1))))
                  (when (or (fx> bc max-b) (fx< lo min-b))
                    (tape-patch-collector-mark-non-dyadic! col))))
              (cond
                ;; Fused Pattern 0: `RMSNORM + GLU_LINEAR(Q4_0)` (`2` ops -> `1` dispatch,
                ;; `B = 1` via Law 15 `mg_rmsnorm_glu_q4reg_ds_m1` (`4 KiB` SRAM, literal `0-ULP`!)
                ;; AND `B in [3..64]` via `mg_rmsnorm_glu_q4gpu_m8/m16`).
                ((and fp (fx>= rem 2) (eq? (vector-ref fp 0) 'rmsnorm-glu)
                      (q4gpu-rmsnorm-glu-fused-admissible? B (vector-ref fp 7) reg? (eq? mode 'reg128-m1))
                      (or (not (fx= B 1)) (and (fx>= a.p-rms-glu-m1 0) (fx<= (vector-ref fp 8) 4096))))
                 (let ((rpso (cond ((fx= B 1)  a.p-rms-glu-m1)
                                   ((fx<= B 8) a.p-rms-glu-m8)
                                   (else       a.p-rms-glu-m16))))
                   (if (fx< rpso 0)
                     (chain i op B emit-tg! rem)
                     (let* ((wn   (vector-ref fp 1)) (eps  (vector-ref fp 2))
                            (bg   (vector-ref fp 3)) (bu   (vector-ref fp 4))
                            (xin  (vector-ref fp 5)) (dst  (vector-ref fp 6))
                            (N    (vector-ref fp 7)) (K    (vector-ref fp 8))
                            (act  (vector-ref fp 9))
                            (gy   (if (fx<= B 16) 1 (%cdiv B 16)))
                            (br0  (emit-tg! rpso (%cdiv N 32) gy 1 256 1 1
                                            `((0 ,(%h-dev bg)) (1 ,(%h-dev bu))
                                              (2 ,(%h-dev xin)) (3 ,(%h-w wn)) (4 ,(%h-dev dst)))
                                            `((5 ,N) (6 ,K) (7 ,B) (8 ,act) (9 ,eps)))))
                       (when col
                         (tape-patch-record-batch-ceil-div! col (fx+ br0 12) 1 16)
                         (tape-patch-record-batch-mul! col (fx+ br0 184) 1))
                       2))))
                ;; Fused Pattern 1: `LINEAR(Q4_0) + RESIDUAL_ADD(scale=1.0)` -> `add_y = 1`
                ((and fp (fx>= rem 2) (eq? (vector-ref fp 0) 'lin-add)
                      (%emit-q4-lin! a col emit-tg! (vector-ref fp 1) (vector-ref fp 2) (vector-ref fp 3)
                                     (vector-ref fp 4) (vector-ref fp 5) B 1 1 0 mode wks-sk?))
                 2)
                ;; Fused Pattern 1b (`SC-11`): `LINEAR(Q4_0) + RMSNORM / RMSNORM_ADD` ->
                ;; `mg_qmm_q4gpu_sk_m8/m16` + `mg_splitk_reduce_post_rmsnorm_f32` (`B in [3..16]`).
                ((and fp (fx>= rem 2) (eq? (vector-ref fp 0) 'lin-post-rmsnorm))
                 (let* ((bid  (vector-ref fp 1)) (xin (vector-ref fp 2))
                        (w1   (vector-ref fp 3)) (dst (vector-ref fp 4))
                        (N    (vector-ref fp 5)) (K   (vector-ref fp 6))
                        (eps  (vector-ref fp 7)) (ctr (vector-ref fp 8))
                        (y0   (vector-ref fp 9))
                        (skp  (if (fx<= B 8) a.p-sk-m8 a.p-sk-m16))
                        (S    (q4gpu-splitk-post-rmsnorm-splits N K B)))
                   (if (and (fx>= skp 0) (fx>= a.p-sk-post-rmsn 0) (fx>= a.sk-buf 0) (fx> S 0)
                            (not (eq? mode 'reg128-m1))
                            (q4gpu-splitk-post-rmsnorm-admissible? reg? B N K #t xin y0 dst))
                     (let* ((w-h (if (fx= (fxand (fxarithmetic-shift-right ctr 1) 1) 1) (%h-w w1) (%h-dev a.sk-buf)))
                            (use-wks? (and (fixnum? wks-sk?)
                                           (not (fx= (fxand wks-sk? (if (fx<= B 8) 1 2)) 0))))
                            (b1  (emit-tg! skp (if use-wks? (%cdiv N 32) (%cdiv N 64)) S 1 (if (and use-wks? (fx<= B 8)) 128 256) 1 1
                                           `((0 ,(%h-dev bid)) (1 ,(%h-dev xin)) (2 ,(%h-dev a.sk-buf)))
                                           `((3 ,N) (4 ,K) (5 ,B) (6 ,S))))
                            (b2  (emit-tg! a.p-sk-post-rmsn B 1 1 256 1 1
                                           `((0 ,(%h-dev a.sk-buf)) (1 ,w-h) (2 ,(%h-dev dst)))
                                           `((3 ,N) (4 ,B) (5 ,S) (6 ,eps) (7 ,ctr)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ b1 184) 1)
                         (tape-patch-record-batch-mul! col (fx+ b2 8) 1)
                         (tape-patch-record-batch-mul! col (fx+ b2 180) 1))
                       2)
                     (if (%emit-q4-lin! a col emit-tg! bid xin y0 N K B 1 0 0 mode wks-sk?)
                       1 (chain i op B emit-tg! rem)))))
                ;; Fused Pattern 2b (`SC-10`): Disjoint-Output 3-Way (`Q+K+V`) / 2-Way (`Q+K`) `Q4_0_GPU`
                ;; Single-Dispatch Multi-Projection (`B = 1` Dual-K + `B in [3..64]` MMA, `0-ULP`).
                ((and fp (or (and (fx>= rem 3) (eq? (vector-ref fp 0) 'q4-multi3))
                             (and (fx>= rem 2) (eq? (vector-ref fp 0) 'q4-multi2))))
                 (let* ((is3? (eq? (vector-ref fp 0) 'q4-multi3))
                        (b0   (vector-ref fp 1)) (b1 (vector-ref fp 2))
                        (b2   (if is3? (vector-ref fp 3) b1))
                        (xb   (vector-ref fp (if is3? 4 3)))
                        (y0   (vector-ref fp (if is3? 5 4))) (y1 (vector-ref fp (if is3? 6 5)))
                        (y2   (if is3? (vector-ref fp 7) y1))
                        (N0   (vector-ref fp (if is3? 8 6))) (N1 (vector-ref fp (if is3? 9 7)))
                        (N2   (if is3? (vector-ref fp 10) 0))
                        (K    (vector-ref fp (if is3? 11 8)))
                        (span (if is3? 3 2))
                        (mpso (cond ((or (fx< B 3) (eq? mode 'reg128-m1)) -1)
                                    ((fx<= B 8)  a.p-multi3-m8)
                                    ((fx<= B 64) a.p-multi3-m16)
                                    (else -1))))
                   (cond
                     ((and reg? (not (eq? mode 'reg128-m1)) (fx= B 1) (fx>= a.p-rmulti3-dk-m1 0))
                      (let ((gx (fx+ (%cdiv N0 32) (fx+ (%cdiv N1 32) (if is3? (%cdiv N2 32) 0)))))
                        (emit-tg! a.p-rmulti3-dk-m1 gx 1 1 256 1 1
                                  `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2)) (3 ,(%h-dev xb))
                                    (4 ,(%h-dev y0)) (5 ,(%h-dev y1)) (6 ,(%h-dev y2)))
                                  `((7 ,N0) (8 ,N1) (9 ,N2) (10 ,K) (11 1)))
                        span))
                     ((fx>= mpso 0)
                      (let* ((gx (fx+ (%cdiv N0 64) (fx+ (%cdiv N1 64) (if is3? (%cdiv N2 64) 0))))
                             (gy (if (fx<= B 16) 1 (%cdiv B 16)))
                             (bm (emit-tg! mpso gx gy 1 256 1 1
                                           `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev b2)) (3 ,(%h-dev xb))
                                             (4 ,(%h-dev y0)) (5 ,(%h-dev y1)) (6 ,(%h-dev y2)))
                                           `((7 ,N0) (8 ,N1) (9 ,N2) (10 ,K) (11 ,B)))))
                        (when col
                          (tape-patch-record-batch-ceil-div! col (fx+ bm 12) 1 16)
                          (tape-patch-record-batch-mul! col (fx+ bm 192) 1))
                        span))
                     ((and (%emit-q4-lin! a col emit-tg! b0 xb y0 N0 K B 1 0 0 mode wks-sk?)
                           (%emit-q4-lin! a col emit-tg! b1 xb y1 N1 K B 1 0 0 mode wks-sk?)
                           (or (not is3?) (%emit-q4-lin! a col emit-tg! b2 xb y2 N2 K B 1 0 0 mode wks-sk?)))
                      span)
                     (else (chain i op B emit-tg! rem)))))
                ;; Fused Pattern 2: `LINEAR(Q4_0) + LINEAR(Q4_0) + PAIR_CONCAT` ->
                ;; Single-Dispatch `Q4GpuTileDualProjOp.` for `B in [3..64]` (Lean Theorem 36),
                ;; else strided direct write for `B in {1, 2}` (`0-ULP` exact!).
                ((and fp (fx>= rem 3) (eq? (vector-ref fp 0) 'q4-concat))
                 (let* ((b0 (vector-ref fp 1)) (b1 (vector-ref fp 2))
                        (xb (vector-ref fp 3)) (yb (vector-ref fp 4))
                        (N0 (vector-ref fp 5)) (N1 (vector-ref fp 6)) (K (vector-ref fp 7))
                        (tot (fx+ N0 N1))
                        (dpso (cond ((or (fx< B 3) (eq? mode 'reg128-m1)) -1)
                                    ((fx<= B 8)  a.p-dual-m8)
                                    ((fx<= B 64) a.p-dual-m16)
                                    (else -1))))
                   (if (fx>= dpso 0)
                     (let* ((gx (fx+ (%cdiv N0 64) (%cdiv N1 64)))
                            (gy (if (fx<= B 16) 1 (%cdiv B 16)))
                            (bd (emit-tg! dpso gx gy 1 256 1 1
                                          `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-dev xb)) (3 ,(%h-dev yb)))
                                          `((4 ,N0) (5 ,N1) (6 ,K) (7 ,B)))))
                       (when col
                         (tape-patch-record-batch-ceil-div! col (fx+ bd 12) 1 16)
                         (tape-patch-record-batch-mul! col (fx+ bd 188) 1))
                       3)
                     (if (and (%emit-q4-lin! a col emit-tg! b0 xb yb N0 K B 1 0 tot mode wks-sk?)
                              (%emit-q4-lin! a col emit-tg! b1 xb yb N1 K B 1 (fxarithmetic-shift-left N0 1) tot mode wks-sk?))
                       3 (chain i op B emit-tg! rem)))))
                ;; Fused Pattern 3: `LINEAR(F32,<=64) + LINEAR(F32,<=64) + PAIR_CONCAT`
                ((and fp (fx>= rem 3) (eq? (vector-ref fp 0) 'f32-concat) (fx>= a.p-f32-dual 0))
                 (let* ((w0 (vector-ref fp 1)) (w1 (vector-ref fp 2))
                        (xb (vector-ref fp 3)) (yb (vector-ref fp 4))
                        (N0 (vector-ref fp 5)) (N1 (vector-ref fp 6)) (K (vector-ref fp 7))
                        (tot (fx+ N0 N1))
                        (bd (emit-tg! a.p-f32-dual (%cdiv tot 4) (%cdiv B 4) 1 128 1 1
                                      `((0 ,(%h-w w0)) (1 ,(%h-w w1)) (2 ,(%h-dev xb)) (3 ,(%h-dev yb)))
                                      `((4 ,N0) (5 ,N1) (6 ,K) (7 ,B)))))
                   (when col
                     (tape-patch-record-batch-ceil-div! col (fx+ bd 12) 1 4)
                     (tape-patch-record-batch-mul! col (fx+ bd 188) 1))
                   3))
                ;; Single-op `Q4_0_GPU` dispatches (`LINEAR`, `GLU_LINEAR`, `LM_HEAD_ARGMAX`)
                (else
                 (let ((k (u32vector-ref op 0)) (dt (u32vector-ref op 17)))
                   (if (not (fx= dt +q4gpu-wire-dtype+))
                     (chain i op B emit-tg! rem)
                     (cond
                       ((fx= k +mg-op-linear+)
                        (let* ((mult (let ((u3 (u32vector-ref op 28))) (if (fx> u3 0) u3 1)))
                               (eff-b (fx* B mult))
                               (bid (and (fx>= eff-b 1) (fx<= eff-b max-b)
                                         (hash-get wmap (u32vector-ref op 9)))))
                          (when (and col bid (fx> B 1) (fx<= B +uwc-max-hardware-batch+)
                                     (fx> (fx* (dyadic-batch-class B) mult) max-b))
                            (tape-patch-collector-mark-non-dyadic! col))
                          (if (and bid (%emit-q4-lin! a col emit-tg! bid (u32vector-ref op 1) (u32vector-ref op 2)
                                                      (u32vector-ref op 25) (u32vector-ref op 26)
                                                      B mult (u32vector-ref op 27) 0 mode wks-sk?))
                            1 (chain i op B emit-tg! rem))))
                       ((fx= k +mg-op-glu-linear+)
                        (let ((bg (hash-get wmap (u32vector-ref op 9)))
                              (bu (hash-get wmap (u32vector-ref op 10))))
                          (if (not (and bg bu (fx>= B 1)))
                            (chain i op B emit-tg! rem)
                            (let* ((N (u32vector-ref op 25)) (K (u32vector-ref op 26)) (act (u32vector-ref op 27))
                                   (nt32 (%cdiv N 32))
                                   (b34mma? (and reg? (not (eq? mode 'reg128-m1))))
                                   (pso (cond ((and reg? (fx= B 1))  a.p-rglu-m1)
                                              ((and reg? (fx= B 2))  a.p-rglu-m2)
                                              ((and reg? (not b34mma?) (fx<= B 4)) a.p-rglu-m4)
                                              ((fx<= B 8)            a.p-glu-m8)
                                              ((fx<= B 64)           a.p-glu-m16)
                                              (else -1)))
                                   (gy  (if (fx<= B 16) 1 (%cdiv B 16))))
                              (if (fx< pso 0) (chain i op B emit-tg! rem)
                                (let ((bg0 (emit-tg! pso nt32 gy 1 256 1 1
                                                     `((0 ,(%h-dev bg)) (1 ,(%h-dev bu))
                                                       (2 ,(%h-dev (u32vector-ref op 1))) (3 ,(%h-dev (u32vector-ref op 2))))
                                                     `((4 ,N) (5 ,K) (6 ,B) (7 ,act)))))
                                  (when col
                                    (tape-patch-record-batch-ceil-div! col (fx+ bg0 12) 1 16)
                                    (tape-patch-record-batch-mul! col (fx+ bg0 184) 1))
                                  1))))))
                       ;; `B=1`: `Q4GpuReg m1` (`128t`); `B=2..4`: `Q4GpuReg m4` (`128t`, `-31%..-38%` vs `m8`);
                       ;; `B=5..64`: 2D batch-tiled MMA `Q4GpuTile m8/m16` (100% dyadic-class uniform!).
                       ((and (fx= k +mg-op-lm-head-argmax+)
                             (fx< (graph-tape-encoder-shortlist-buf-id tenc) 0))
                        (let* ((bid (hash-get wmap (u32vector-ref op 9)))
                               (use-r4? (and reg? (fx>= B 2) (fx<= B 4) (fx>= a.p-rlm-m4 0)))
                               (use-reg? (or (and reg? (fx= B 1)) use-r4?))
                               (pso (cond ((and reg? (fx= B 1)) a.p-rlm-m1)
                                          (use-r4?              a.p-rlm-m4)
                                          ((fx<= B 8)           a.p-lm-m8)
                                          ((fx<= B 64)          a.p-lm-m16)
                                          (else -1)))
                               (gy  (if (fx<= B 16) 1 (%cdiv B 16)))
                               (bx  (if use-reg? 128 256)))
                          (if (not (and bid (fx>= pso 0) (fx>= a.p-argmax-red 0)))
                            (chain i op B emit-tg! rem)
                            (let* ((V (u32vector-ref op 25)) (K (u32vector-ref op 26)) (f0 (u32vector-ref op 33))
                                   (nb (if use-reg? (%cdiv V 32) (%cdiv V 64)))
                                   (b0 (u32vector-ref op 1)) (b2 (u32vector-ref op 3))
                                   (b3 (u32vector-ref op 4)) (b4 (u32vector-ref op 5)) (b5 (u32vector-ref op 6))
                                   (bl1 (emit-tg! pso nb gy 1 bx 1 1
                                                  `((0 ,(%h-dev bid)) (1 ,(%h-dev b0)) (2 ,(%h-dev b2)) (3 ,(%h-dev b3)))
                                                  `((4 ,V) (5 ,K) (6 ,B) (7 ,f0) (8 ,nb))))
                                   (bl2 (emit-tg! a.p-argmax-red B 1 1 256 1 1
                                                  `((0 ,(%h-dev b2)) (1 ,(%h-dev b3)) (2 ,(%h-dev b4)) (3 ,(%h-dev b5)))
                                                  `((4 ,nb)))))
                              (when col
                                (tape-patch-record-batch-ceil-div! col (fx+ bl1 12) 1 16)
                                (tape-patch-record-batch-mul! col (fx+ bl1 184) 1)
                                (tape-patch-record-batch-mul! col (fx+ bl2 8) 1))
                              (set! (graph-tape-encoder-last-lm-nb tenc) nb)
                              1))))
                       (else (chain i op B emit-tg! rem)))))))))))
      (graph-tape-invalidate-tapes! tenc)
      prev)))

(def (q4gpu-arena-free! (arena : q4gpu-weight-arena)) => :void
  (using (a arena :- q4gpu-weight-arena)
    (when (hash-table? a.wmap)
      (hash-for-each
        (lambda (_wid bid)
          (when (and (fixnum? bid) (fx>= bid 0))
            (gpu-prog-free-buf! a.prog bid)))
        a.wmap)
      (hash-clear! a.wmap))
    (when (fx>= a.sk-buf 0)
      (gpu-prog-free-buf! a.prog a.sk-buf)
      (set! a.sk-buf -1)))
  (void))

(def (q4gpu-arena-restore-rewriter! tenc prev) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (q4gpu-arena-clear-rewriter! tenc) => :void
  (graph-tape-clear-op-rewriter! tenc)
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (q4gpu-arena-stats (arena : q4gpu-weight-arena)) => :list
  (using (a arena :- q4gpu-weight-arena)
    `((layout          . k-major-q4gpu-pareto)
      (n-tensors       . ,a.n-tensors)
      (pack-mb         . ,(/ (exact->inexact a.pack-bytes) 1048576.0))
      (pack-ms         . ,a.pack-ms)
      (fused-rms-glu   . ,a.fused-rms-glu-n)
      (fused-add       . ,a.fused-add-n)
      (fused-q4cat     . ,a.fused-q4cat-n)
      (fused-f32cat    . ,a.fused-f32cat-n)
      (fused-q4multi3  . ,a.fused-q4m3-n)
      (fused-post-rmsn . ,a.fused-post-rmsn-n))))

(.def (Q4GpuWeightArena. self [AlgorithmEngineBase.])
  feature-name:        'q4-gpu-native-pareto-weight-arena
  implementation-name: 'zero-bloat-256t-parallel-glu-and-moe-dense-q4gpu-arena
  zero-ulp-exact?:     #t
  create:              q4gpu-arena-create
  install-rewriter!:   q4gpu-arena-install-rewriter!
  clear-rewriter!:     q4gpu-arena-clear-rewriter!
  stats:               q4gpu-arena-stats)
