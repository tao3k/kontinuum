;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Model-Blind Global Attention Topology & NeoX Frequency-Split Discovery
;;; (`runtime/wavefront/super-topm-topology.ss`).
;;;
;;; Grounded in Lean 4 `GpuHybridFrequencySplitAnnihilationSafety.lean`
;;; (Theorems 6–9, `[RED-NEG 138..139]`):
;;;   - Discovers every Global FP16 attention layer (`swa == 0`, `D ∈ {128,256,512}`)
;;;     and pairs it with its preceding `+mg-op-qkv-prep+` op to read exact
;;;     `(rotary-dim, rope-theta)` with ZERO hardcoded model tables.
;;;   - Computes `float4`-aligned NeoX half-split partition
;;;     `split_pack = (half_r_v4 << 16) | f_cnt_v4` covering every rotary pair
;;;     with 32-token phase sweep `32 * theta^(-2i/rot_dim) >= pi/2` while
;;;     preserving exact NeoX pair closure `(i, i + half_r)` and zero
;;;     intra-`float4` lane divergence.
;;;
;;; Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO top-level mutable globals.

(import "device-program.ss"
        "graph-dispatch-encoder.ss")

(export
  super-topm-u32-bits->f32
  super-topm-neox-split-pack
  super-topm-discover-global-layers)

(def +super-topm-half-pi+ 1.5707963267948966)

(def (%pow2-fl (e : :fixnum)) => :flonum
  (let* ((neg? (fx< e 0))
         (ae   (if neg? (fx- 0 e) e)))
    (let lp ((k ae) (base (if neg? 0.5 2.0)) (acc 1.0))
      (if (fx<= k 0)
        acc
        (lp (arithmetic-shift k -1)
            (fl* base base)
            (if (fx= (bitwise-and k 1) 1) (fl* acc base) acc))))))

(def (super-topm-u32-bits->f32 (bits : :integer)) => :flonum
  (let* ((sign (if (= (bitwise-and bits #x80000000) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (mant (bitwise-and bits #x7FFFFF)))
    (cond
      ((= exp 0)
       (if (= mant 0)
         0.0
         (fl* sign (fl* (exact->inexact mant) (%pow2-fl -149)))))
      ((= exp 255)
       (if (= mant 0) (fl* sign +inf.0) +nan.0))
      (else
       (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact mant) (%pow2-fl -23)))
                      (%pow2-fl (:- (- exp 127) :fixnum))))))))

;; Compute `float4`-aligned NeoX frequency-split `split_pack = (half_r_v4 << 16) | f_cnt_v4`.
(def (super-topm-neox-split-pack
       (head-dim : :fixnum)
       (rotary-dim : :fixnum)
       (rope-theta : :flonum)
       (block-width : :fixnum := 32)) => :fixnum
  (let* ((eff-r     (if (fx> rotary-dim 0) (fxmin head-dim rotary-dim) head-dim))
         (rdim      (fx* (fxquotient (fxmax 0 eff-r) 2) 2))
         (half-r    (fxquotient rdim 2))
         (half-r-v4 (fxquotient half-r 4))
         (max-p     (fx* half-r-v4 4))
         (theta     (if (fl> rope-theta 1.0) rope-theta 10000.0))
         (rdim-fl   (exact->inexact (fxmax 2 rdim)))
         (w-fl      (exact->inexact (fxmax 1 block-width)))
         (raw-fast
           (let lp ((p 0) (cnt 0))
             (if (fx>= p max-p)
               cnt
               (let* ((exp-arg (fl/ (fl* -2.0 (exact->inexact p)) rdim-fl))
                      (sweep   (fl* (flexpt theta exp-arg) w-fl)))
                 (if (fl>= sweep +super-topm-half-pi+)
                   (lp (fx+ p 1) (fx+ cnt 1))
                   cnt)))))
         (f-cnt-v4  (fxmin half-r-v4 (fxquotient (fx+ raw-fast 3) 4))))
    (fxior (fxarithmetic-shift-left (fxand half-r-v4 #xFFFF) 16)
           (fxand f-cnt-v4 #xFFFF))))

;; Model-blind scan of any compiled `gpu-program` for all Global FP16
;; (`swa-window == 0`, `head-dim ∈ {128, 256, 512}`) attention ops paired with
;; their `+mg-op-qkv-prep+` RoPE metadata (`rotary-dim`, `rope-theta`).
;; Each returned spec vector is:
;;   `#(op-idx q-bid k-bid v-bid o-bid h-q h-kv d kcap scale-u32 gated-q split-pack)`
(def (super-topm-discover-global-layers prog) => :list
  (let* ((nops      (:- (gpu-prog-op-count prog) :fixnum))
         (bb        (gpu-program-buf-bytes prog))
         (meta      (make-u32vector +gpu-op-meta-u32s+ 0))
         (prep-by-k (make-hash-table)))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i meta)
      (when (fx= (u32vector-ref meta 0) +mg-op-qkv-prep+)
        (let* ((kv-k-b (u32vector-ref meta 4))
               (rdim   (u32vector-ref meta 28))
               (rbase  (super-topm-u32-bits->f32 (u32vector-ref meta 33))))
          (hash-put! prep-by-k kv-k-b (cons rdim (if (fl> rbase 1.0) rbase 10000.0))))))
    (:-
      (let lp ((i 0) (acc '()))
        (if (fx>= i nops)
          (reverse acc)
          (begin
            (gpu-prog-read-op prog i meta)
            (if (fx= (u32vector-ref meta 0) +mg-op-gqa-attn+)
              (let* ((q-b    (u32vector-ref meta 1))
                     (k-b    (u32vector-ref meta 2))
                     (v-b    (u32vector-ref meta 3))
                     (o-b    (u32vector-ref meta 4))
                     (h-q    (u32vector-ref meta 25))
                     (h-kv   (u32vector-ref meta 26))
                     (d      (u32vector-ref meta 27))
                     (kv-rng (u32vector-ref meta 28))
                     (gatedq (u32vector-ref meta 29))
                     (swa    (u32vector-ref meta 30))
                     (sc32   (u32vector-ref meta 33))
                     (kbytes (if (and (vector? bb) (fx>= k-b 0) (fx< k-b (vector-length bb)))
                               (:- (vector-ref bb k-b) :fixnum)
                               0))
                     (row-b  (fx* h-kv d 2))
                     (kcap   (cond
                               ((fx> kv-rng 0) kv-rng)
                               ((and (fx> row-b 0) (fx> kbytes 0) (fx= (fxmodulo kbytes row-b) 0))
                                (fxquotient kbytes row-b))
                               (else 0)))
                     (is-f16 (and (fx> kcap 0) (fx= kbytes (fx* kcap row-b))))
                     (d-ok?  (or (fx= d 128) (fx= d 256) (fx= d 512))))
                (if (and is-f16 (fx= swa 0) d-ok?
                         (fx> h-q 0) (fx> h-kv 0) (fx> kcap 0)
                         (fx= (fxmodulo h-q h-kv) 0))
                  (let* ((prep   (hash-get prep-by-k k-b))
                         (rdim   (if prep (:- (car prep) :fixnum) d))
                         (rtheta (if prep (:- (cdr prep) :flonum) 10000.0))
                         (spack  (super-topm-neox-split-pack d rdim rtheta 32)))
                    (lp (fx+ i 1)
                        (cons (vector i q-b k-b v-b o-b h-q h-kv d kcap sc32 gatedq spack) acc)))
                  (lp (fx+ i 1) acc)))
              (lp (fx+ i 1) acc)))))
      :list)))
