;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kernel.TileSchedule
;;; Module:    `ascend-davinci-ub-cube-router.ss` (RFC-0004 §3.4 & REQ-ASEL-1..4)
;;;
;;; Huawei Ascend DaVinci Asymmetric `Vector/UB` vs 2-Bank Ping-Pong `UB-Packed-Cube`
;;; `J/VCA` Energy-Optimal Router & `Super32` Survivor `16x16` Fractal Tile Packer:
;;;   1. GQA Head-Folded Effective Query Row Law: `M_eff = G_GQA * B_Q` where
;;;      `G_GQA = n_q_heads / n_kv_heads` (so `32Q/4KV` at `B_Q = 2` parallel
;;;      `Thought-Graph-AST` holes fills a full `16x16` Cube fractal tile!).
;;;   2. Zero-Overflow 2-Bank Ping-Pong Unified Buffer (`UB <= 256 KiB`, `128 KiB/bank`)
;;;      schedule (`cube_bank = stage_idx & 1`, `vector_bank = cube_bank ^ 1`,
;;;      closing `Defect M4` same-bank race and CBMC 32-bit wrap hazards).
;;;   3. Strict `REQ-ASEL-1` Thermodynamic & Latency Gate: wakes `Cube` (`31.0 W <= 35 W`)
;;;      IFF `M_eff >= 16`, `UB <= 256 KiB`, `thermal_cap_mw >= 31000`, AND
;;;      `UB-Packed-Cube` strictly reduces BOTH Joules (`uJ`) and Latency (`us`)
;;;      versus `Asymmetric-Vector/UB` (`9.5 W`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving imports, ZERO `Any`.

(export +ascend-cube-fractal-m+
        +ascend-ub-max-kib+
        +ascend-ub-bank-kib+
        +ascend-tdp-cap-mw+
        +ascend-cube-active-mw+
        +ascend-vector-active-mw+
        (struct-out ascend-davinci-physics)
        +default-ascend-davinci-physics+
        (struct-out ascend-ub-cube-dispatch-plan)
        ascend-gqa-effective-query-rows
        ascend-ping-pong-ub-banks
        ascend-pack-super32-survivor-tiles-16
        ascend-compute-ping-pong-ub-kib
        solve-ascend-davinci-attn-island)

(def +ascend-cube-fractal-m+   16)
(def +ascend-ub-max-kib+       256)
(def +ascend-ub-bank-kib+      128)
(def +ascend-tdp-cap-mw+       35000)
(def +ascend-cube-active-mw+   31000)
(def +ascend-vector-active-mw+ 9500)

(defstruct ascend-davinci-physics
  ((hbm-bw-gbps            : :flonum)
   (l1-bw-gbps             : :flonum)
   (vector-tflops          : :flonum)
   (cube-tflops            : :flonum)
   (vector-wakeup-us       : :flonum)
   (cube-wakeup-us         : :flonum)
   (ub-pack-overhead-ratio : :flonum)
   (vector-power-mw        : :fixnum)
   (cube-power-mw          : :fixnum)
   (ub-capacity-kib        : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#ascend-davinci-physics)

(def +default-ascend-davinci-physics+
  (make-ascend-davinci-physics
    64.0    ;; Coalesced HBM slice transfer rate (GB/s)
    256.0   ;; On-chip L1 `H_spine` buffer transfer rate (GB/s)
    1.6     ;; Vector SIMD FP16/FP32 throughput (TFLOPS/core)
    12.8    ;; Cube 16x16 Fractal MMA throughput (TFLOPS/core)
    0.6     ;; Vector dispatch wakeup overhead (us)
    4.5     ;; Cube fractal pipeline wakeup overhead (us)
    0.08    ;; Ping-Pong UB survivor gather-pack overhead ratio
    9500    ;; Vector/UB active power (mW)
    31000   ;; Cube + UB active power (mW, <= 35,000 mW TDP cap)
    256))   ;; Total Unified Buffer capacity (KiB)

(defstruct ascend-ub-cube-dispatch-plan
  ((island            : :symbol)  ;; 'ping-pong-ub-packed-cube | 'asymmetric-vector-ub | 'thermal-or-ub-rejected
   (effective-q-rows  : :fixnum)
   (gqa-group-size    : :fixnum)
   (cube-read-bank    : :fixnum)
   (vector-write-bank : :fixnum)
   (packed-tiles-16   : :fixnum)
   (ub-used-kib       : :fixnum)
   (active-power-mw   : :fixnum)
   (predicted-us      : :flonum)
   (predicted-uj      : :flonum)
   (vector-us         : :flonum)
   (vector-uj         : :flonum)
   (cube-us           : :flonum)
   (cube-uj           : :flonum)
   (cube-row-util-pct : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#ascend-ub-cube-dispatch-plan)

(def (%cdiv16 (x : :fixnum)) => :fixnum
  (fxquotient (fx+ (fxmax 0 x) 15) 16))

;; Compute GQA-folded effective query rows per KV head:
;;   `G_GQA = max(1, n_q_heads / n_kv_heads)`
;;   `M_eff = G_GQA * B_Q` when `fold-gqa-heads?` is `#t`, else `B_Q`.
(def (ascend-gqa-effective-query-rows (b-q : :fixnum)
                                      (n-q-heads : :fixnum)
                                      (n-kv-heads : :fixnum)
                                      (fold-gqa-heads? : :boolean := #t))
  => :fixnum
  (let ((bq (fxmax 1 b-q))
        (g  (fxmax 1 (fxquotient (fxmax 1 n-q-heads) (fxmax 1 n-kv-heads)))))
    (if fold-gqa-heads? (fx* g bq) bq)))

;; Zero-overflow 2-bank Ping-Pong UB bank assignment (`CBMC`-verified `c ^ 1 != c`).
(def (ascend-ping-pong-ub-banks (stage-idx : :fixnum))
  (let ((c-bank (bitwise-and stage-idx 1)))
    (values c-bank (bitwise-xor c-bank 1))))

;; Pack `n-surviving-blocks` (`Super32` 32-token slabs) into contiguous `16`-column Cube fractal tiles.
(def (ascend-pack-super32-survivor-tiles-16 (n-surviving-blocks : :fixnum)) => :fixnum
  (%cdiv16 (fx* (fxmax 0 n-surviving-blocks) 32)))

;; Compute 2-bank Ping-Pong Unified Buffer (`UB`) footprint in KiB for streaming
;; `chunk-blocks` (`default 4` Super32 blocks = `128` KV tokens/stage) + `16`-row Q tile
;; + FP32 Softmax online accumulator (`m_i, l_i, O_i`):
;;   Per bank = `16*d*2 (Q) + (chunk*32)*d*4 (K+V FP16) + 16*d*4 (FP32 O)` bytes;
;;   2 banks = `2 * per-bank` (e.g. at `d=128, chunk=4`: `88 KiB/bank -> 176 KiB <= 256 KiB`;
;;   at `d=256, chunk=2`: `112 KiB/bank -> 224 KiB <= 256 KiB`).
(def (ascend-compute-ping-pong-ub-kib (head-dim : :fixnum)
                                      (stream-super32-chunk : :fixnum := 4))
  => :fixnum
  (let* ((d       (fxmax 32 head-dim))
         (kv-toks (fx* (fxmax 1 stream-super32-chunk) 32))
         (q-b     (fx* 16 (fx* d 2)))
         (kv-b    (fx* kv-toks (fx* d 4)))
         (acc-b   (fx* 16 (fx* d 4)))
         (bank-b  (fx+ q-b (fx+ kv-b acc-b)))
         (tot-b   (fx* 2 bank-b)))
    (fxquotient (fx+ tot-b 1023) 1024)))

(def (%ascend-physics-valid? (p : ascend-davinci-physics)) => :boolean
  (using (x p :- ascend-davinci-physics)
    (and (finite? x.hbm-bw-gbps) (fl> x.hbm-bw-gbps 0.0)
         (finite? x.l1-bw-gbps) (fl> x.l1-bw-gbps 0.0)
         (finite? x.vector-tflops) (fl> x.vector-tflops 0.0)
         (finite? x.cube-tflops) (fl> x.cube-tflops 0.0)
         (finite? x.vector-wakeup-us) (fl>= x.vector-wakeup-us 0.0)
         (finite? x.cube-wakeup-us) (fl>= x.cube-wakeup-us 0.0)
         (finite? x.ub-pack-overhead-ratio) (fl>= x.ub-pack-overhead-ratio 0.0)
         (fx> x.vector-power-mw 0)
         (fx> x.cube-power-mw 0)
         (fx<= x.cube-power-mw +ascend-tdp-cap-mw+)
         (fx> x.ub-capacity-kib 0))))

;; Solve exact `REQ-ASEL-1..4` energy & latency Pareto dispatch between
;; `Asymmetric-Vector/UB` and `PingPong-UB-Packed-Cube`.
;;   `kv-residency`: `'hbm` (`64 GB/s` slice) or `'l1-spine` (`256 GB/s` hot `Thought-Graph-AST` spine)
(def (solve-ascend-davinci-attn-island
       (b-q : :fixnum)
       (n-q-heads : :fixnum)
       (n-kv-heads : :fixnum)
       (n-surviving-blocks : :fixnum)
       (head-dim : :fixnum)
       stage-idx:            (stage-idx : :fixnum := 0)
       thermal-cap-mw:       (thermal-cap-mw : :fixnum := +ascend-tdp-cap-mw+)
       fold-gqa-heads?:      (fold-gqa-heads? : :boolean := #t)
       kv-residency:         (kv-residency : :symbol := 'hbm)
       stream-super32-chunk: (stream-super32-chunk : :fixnum := 4)
       physics:              (phys : ascend-davinci-physics := +default-ascend-davinci-physics+))
  => ascend-ub-cube-dispatch-plan
  (using (p phys :- ascend-davinci-physics)
    (let-values (((c-bank v-bank) (ascend-ping-pong-ub-banks stage-idx)))
      (let ((inputs-valid?
             (and (fx> b-q 0)
                  (fx> n-q-heads 0)
                  (fx> n-kv-heads 0)
                  (fx> n-surviving-blocks 0)
                  (fx> head-dim 0)
                  (fx> stream-super32-chunk 0)
                  (fx>= thermal-cap-mw 0)
                  (or (eq? kv-residency 'hbm) (eq? kv-residency 'l1-spine))
                  (or (not fold-gqa-heads?)
                      (and (fx>= n-q-heads n-kv-heads)
                           (fx= (fxmodulo n-q-heads n-kv-heads) 0)))
                  (%ascend-physics-valid? p))))
        (if (not inputs-valid?)
          (make-ascend-ub-cube-dispatch-plan
            'thermal-or-ub-rejected 0 0 c-bank v-bank 0 0 0
            -1.0 -1.0 -1.0 -1.0 -1.0 -1.0 0.0)
          (let* ((bq        b-q)
                 (nq        n-q-heads)
                 (nkv       n-kv-heads)
                 (gqa-g     (fxmax 1 (fxquotient nq nkv)))
                 (m-eff     (ascend-gqa-effective-query-rows bq nq nkv fold-gqa-heads?))
                 (nsurv     n-surviving-blocks)
                 (pt16      (ascend-pack-super32-survivor-tiles-16 nsurv))
                 (ub-kib    (ascend-compute-ping-pong-ub-kib head-dim stream-super32-chunk))
                 (l-surv    (exact->inexact (fx* nsurv 32)))
                 (df        (exact->inexact (fxmax 32 head-dim)))
                 (nqf       (exact->inexact nq))
                 (nkvf      (exact->inexact nkv))
                 (bw-gbps   (if (eq? kv-residency 'l1-spine) p.l1-bw-gbps p.hbm-bw-gbps))
                 (kv-bytes  (* 2.0 l-surv df 2.0 nkvf))
                 (t-mem-us  (/ (* kv-bytes 1e-3) (max 1.0 bw-gbps)))
                 ;; 1. Vector/UB exact unpadded row evaluation (`9.5 W`)
                 (flops-vec (* nqf 4.0 (exact->inexact bq) l-surv df))
                 (t-vec-cmp (/ (* flops-vec 1e-6) (max 0.1 p.vector-tflops)))
                 (t-vec-us  (+ p.vector-wakeup-us
                               (max t-mem-us t-vec-cmp)
                               (* 0.25 (min t-mem-us t-vec-cmp))))
                 (e-vec-uj  (* t-vec-us (* 0.001 (exact->inexact p.vector-power-mw))))
                 ;; 2. 2-Bank Ping-Pong UB Dense-Packed Cube (`16x16` fractal MMA, `31.0 W`)
                 (pad-m     (exact->inexact (fx* (%cdiv16 m-eff) 16)))
                 (groups-f  (if fold-gqa-heads? nkvf nqf))
                 (flops-cub (* groups-f 4.0 pad-m l-surv df))
                 (t-ub-pack (* p.ub-pack-overhead-ratio t-mem-us))
                 (t-cub-cmp (/ (* flops-cub 1e-6) (max 0.1 p.cube-tflops)))
                 (t-cub-us  (+ p.cube-wakeup-us
                               (max (+ t-mem-us t-ub-pack) t-cub-cmp)
                               (* 0.15 (min t-mem-us t-cub-cmp))))
                 (e-cub-uj  (* t-cub-us (* 0.001 (exact->inexact p.cube-power-mw))))
                 (row-util  (* 100.0 (/ (exact->inexact m-eff) pad-m))))
            (cond
              ((or (fx> ub-kib p.ub-capacity-kib)
                   (fx< thermal-cap-mw p.vector-power-mw))
               (make-ascend-ub-cube-dispatch-plan
                 'thermal-or-ub-rejected m-eff gqa-g c-bank v-bank pt16 ub-kib 0
                 -1.0 -1.0 t-vec-us e-vec-uj t-cub-us e-cub-uj row-util))
              ((and (fx>= m-eff +ascend-cube-fractal-m+)
                    (fx>= thermal-cap-mw p.cube-power-mw)
                    (fx<= p.cube-power-mw +ascend-tdp-cap-mw+)
                    (< e-cub-uj e-vec-uj)
                    (< t-cub-us t-vec-us))
               (make-ascend-ub-cube-dispatch-plan
                 'ping-pong-ub-packed-cube m-eff gqa-g c-bank v-bank pt16 ub-kib p.cube-power-mw
                 t-cub-us e-cub-uj t-vec-us e-vec-uj t-cub-us e-cub-uj row-util))
              (else
               (make-ascend-ub-cube-dispatch-plan
                 'asymmetric-vector-ub m-eff gqa-g c-bank v-bank pt16 ub-kib p.vector-power-mw
                 t-vec-us e-vec-uj t-vec-us e-vec-uj t-cub-us e-cub-uj row-util)))))))))
