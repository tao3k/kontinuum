;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Silicon Crucible Actuator & In-Process Ordered-Spine `0-ULP` E-Graph
;;; Self-Evolution Loop (`kernel/tile-crucible/four-dim-silicon-crucible.ss`):
;;;   - Target 1: Occupancy-locked CPS Persistent Multi-Layer `Q4_0` FFN Megakernel
;;;               vs `3*L` sequential multi-kernel reference on live Apple Metal.
;;;   - Target 2: Directed-Affine Super-Block IEEE-754 Machine-Epsilon Annihilation
;;;               vs dense full online-softmax reference on live Apple Metal.
;;;   - Target 3: In-process Ordered-Spine `0-ULP` E-Graph live Metal crucible
;;;               hot-compile + `memcmp == 0` qualification + optimal `(K_resident, tile_mult)` lock.
;;;
;;; Pure Gerbil Scheme (Tier-4 `Kernel.tile-crucible`, ZERO C/FFI imports — drives
;;; Apple Silicon strictly through the blind `mtl-cap-*` capability interface).

(import (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u16-le! fnv64-f32vector f32-bit-equal?)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/four-dim-megakernel-ast
                 emit-cps-ffn-megakernel-msl
                 emit-super-affine-annihilation-msl)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo
                 evaluate-super-affine-ieee-annihilation
                 make-ordered-tile-egraph
                 egraph-add-expr!
                 egraph-propose-rewrite!
                 egraph-saturate-ordered-zero-ulp!
                 egraph-extract-best
                 compile-egraph-to-cps-megakernel)
        (only-in :tao3k/kontinuum/runtime/inference-engine/device-evaluator
                 metal-eval-is-healthy
                 mtl-cap-compile-pso!
                 mtl-cap-buf-alloc!
                 mtl-cap-buf-xfer!
                 mtl-cap-cb-dispatch-batch!))

(export
  run-cps-megakernel-live-metal-eval
  run-super-affine-annihilation-live-metal-eval
  evolve-four-dim-megakernel-on-metal!
  FourDimSiliconCrucible.)

;; ── Deterministic Seed Helpers & 32-Word Blind Dispatch Tape Packer ──────────

(def (%f32->u32-bits x)
  (bitwise-and (##flonum->ieee754-32 (exact->inexact x)) #xFFFFFFFF))

(def (%xorshift32! state-b)
  (let* ((x  (unbox state-b))
         (x1 (bitwise-and (bitwise-xor x (arithmetic-shift x 13)) #xFFFFFFFF))
         (x2 (bitwise-and (bitwise-xor x1 (arithmetic-shift x1 -17)) #xFFFFFFFF))
         (x3 (bitwise-and (bitwise-xor x2 (arithmetic-shift x2 5)) #xFFFFFFFF)))
    (set-box! state-b (if (= x3 0) #x9E3779B9 x3))
    x3))

(def (%seed-f32-vec n scale rng-b)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((r (%xorshift32! rng-b))
               (u (- (/ (exact->inexact (bitwise-and r #xFFFF)) 32768.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1)))))
    v))

(def (%seed-q4-0-weights-u8 n-rows cols scale rng-b)
  ;; Standard 18-byte `Q4_0` block: 2B f16 scale + 16B packed 4-bit nibbles.
  (let* ((nblk (fxarithmetic-shift-right cols 5))
         (tot  (* n-rows nblk))
         (u8   (make-u8vector (* tot 18) 0)))
    (let lp ((b 0))
      (when (fx< b tot)
        (let* ((off (* b 18))
               (r   (%xorshift32! rng-b))
               (d   (* scale (+ 0.25 (* 0.75 (/ (exact->inexact (bitwise-and r #xFF)) 255.0))))))
          (u8-put-u16-le! u8 off (f32->f16-rn d))
          (let jlp ((j 0))
            (when (fx< j 16)
              (let ((q (bitwise-and (%xorshift32! rng-b) #xFF)))
                (u8vector-set! u8 (fx+ off (fx+ 2 j)) q)
                (jlp (fx+ j 1)))))
          (lp (fx+ b 1)))))
    u8))

(def (%f32-max-abs-diff a b n)
  (let lp ((i 0) (mx 0.0))
    (if (fx>= i n)
      mx
      (let ((d (abs (- (f32vector-ref a i) (f32vector-ref b i)))))
        (lp (fx+ i 1) (if (> d mx) d mx))))))

(def (%f32-all-finite-nonzero? v n)
  (let lp ((i 0) (nz #f))
    (if (fx>= i n)
      nz
      (let ((x (f32vector-ref v i)))
        (if (or (nan? x) (infinite? x))
          #f
          (lp (fx+ i 1) (or nz (> (abs x) 1e-9))))))))

(def (%pack-cap-op! ops op-idx pso-id gx gy gz bx by bz bufs imms)
  (let ((w0 (fx* op-idx 32))
        (nb (length bufs))
        (ni (length imms)))
    (u32vector-set! ops w0 pso-id)
    (u32vector-set! ops (fx+ w0 1) nb)
    (u32vector-set! ops (fx+ w0 2) ni)
    (u32vector-set! ops (fx+ w0 3) gx)
    (u32vector-set! ops (fx+ w0 4) gy)
    (u32vector-set! ops (fx+ w0 5) gz)
    (u32vector-set! ops (fx+ w0 6) bx)
    (u32vector-set! ops (fx+ w0 7) by)
    (u32vector-set! ops (fx+ w0 8) bz)
    (let lp ((i 0) (xs bufs))
      (when (pair? xs)
        (u32vector-set! ops (fx+ w0 (fx+ 10 i)) (car xs))
        (lp (fx+ i 1) (cdr xs))))
    (let lp ((i 0) (xs imms))
      (when (pair? xs)
        (u32vector-set! ops (fx+ w0 (fx+ 22 i)) (car xs))
        (lp (fx+ i 1) (cdr xs))))))

(def (%now-us)
  (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))

(def (%canonical-ffn-tile-ir)
  '(epilogue-swiglu
     (tile-mma-ordered k-spine-gate q4_0
       (prologue-rmsnorm (tile-load x-act row-major 16 1024) 12 512)
       (tile-load w-gate row-major 16 2048)
       32 2048)
     (tile-mma-ordered k-spine-up q4_0
       (prologue-rmsnorm (tile-load x-act row-major 16 1024) 12 512)
       (tile-load w-up row-major 16 2048)
       32 2048)
     16 1024))

;; ── Target 1: Live Metal CPS Persistent Multi-Layer `Q4_0` FFN Megakernel ────

(def (run-cps-megakernel-live-metal-eval
       (B : :fixnum := 19)
       (H : :fixnum := 256)
       (F : :fixnum := 512)
       (L : :fixnum := 8)
       (gpu-cores : :fixnum := 19)
       (k-resident : :fixnum := 1)
       (n-warps : :fixnum := 8)
       (warmup-iters : :fixnum := 3)
       (measure-iters : :fixnum := 20))
  (let* ((eg         (make-ordered-tile-egraph))
         (root-id    (egraph-add-expr! eg (%canonical-ffn-tile-ir)))
         (_sat       (egraph-saturate-ordered-zero-ulp! eg))
         (nw         (cond ((fx>= n-warps 16) 16) ((fx>= n-warps 8) 8) (else 4)))
         (tg-threads (fx* nw 32))
         (active-tgs B)
         (cps-plan   (compile-egraph-to-cps-megakernel
                       eg root-id
                       gpu-cores (max k-resident (quotient (+ B gpu-cores -1) gpu-cores)) active-tgs
                       #f #t 1 (* L 3) 900))
         (admitted?  (.@ cps-plan admitted?)))
    (cond
      ((not admitted?)
       (hash (ok? #f) (reason (.@ cps-plan reason))))
      ((not (metal-eval-is-healthy))
       (hash (ok? #f) (reason 'metal-device-unavailable)))
      (else
       (let* ((t-c0    (%now-us))
              (msl-src (emit-cps-ffn-megakernel-msl nw))
              (p-rms   (mtl-cap-compile-pso! msl-src "kont_ref_rmsnorm_stage"))
              (p-gu    (mtl-cap-compile-pso! msl-src "kont_ref_gate_up_swiglu_stage"))
              (p-down  (mtl-cap-compile-pso! msl-src "kont_ref_down_residual_stage"))
              (p-cps   (mtl-cap-compile-pso! msl-src "kont_cps_ffn_megakernel"))
              (compile-us (max 1 (- (%now-us) t-c0))))
         (if (or (< p-rms 0) (< p-gu 0) (< p-down 0) (< p-cps 0))
           (hash (ok? #f) (reason 'pso-compile-failed)
                 (psos (list p-rms p-gu p-down p-cps)))
           (let* ((rng     (box #x13572468))
                  (x-in    (%seed-f32-vec (* B H) 0.5 rng))
                  (w-norm  (make-f32vector (* L H) 1.0))
                  (w-gate  (%seed-q4-0-weights-u8 (* L F) H 0.04 rng))
                  (w-up    (%seed-q4-0-weights-u8 (* L F) H 0.04 rng))
                  (w-down  (%seed-q4-0-weights-u8 (* L H) F 0.04 rng))
                  (z-bh    (make-f32vector (* B H) 0.0))
                  (z-bf    (make-f32vector (* B F) 0.0))
                  (ctrl-n  (+ (* L 8) 4))
                  (z-ctrl  (make-u32vector ctrl-n 0))
                  (b-xa    (mtl-cap-buf-alloc! (* B H 4)))
                  (b-xb    (mtl-cap-buf-alloc! (* B H 4)))
                  (b-xn    (mtl-cap-buf-alloc! (* B H 4)))
                  (b-hf    (mtl-cap-buf-alloc! (* B F 4)))
                  (b-wn    (mtl-cap-buf-alloc! (* L H 4)))
                  (b-wg    (mtl-cap-buf-alloc! (u8vector-length w-gate)))
                  (b-wu    (mtl-cap-buf-alloc! (u8vector-length w-up)))
                  (b-wd    (mtl-cap-buf-alloc! (u8vector-length w-down)))
                  (b-ctrl  (mtl-cap-buf-alloc! (* ctrl-n 4)))
                  (bufs    (list b-xa b-xb b-xn b-hf b-wn b-wg b-wu b-wd b-ctrl))
                  (eps-u32 (%f32->u32-bits 1e-5))
                  (ref-nops (* L 3))
                  (ref-ops  (make-u32vector (* ref-nops 32) 0))
                  (gy-f     (quotient (+ F 3) 4))
                  (gy-h     (quotient (+ H 3) 4))
                  (cps-ops  (make-u32vector 32 0))
                  (out-buf  (if (even? L) b-xa b-xb))
                  (ref-out  (make-f32vector (* B H) 0.0))
                  (cps-out  (make-f32vector (* B H) 0.0)))
             (mtl-cap-buf-xfer! b-wn 0 w-norm (* L H 4) 1)
             (mtl-cap-buf-xfer! b-wg 0 w-gate (u8vector-length w-gate) 1)
             (mtl-cap-buf-xfer! b-wu 0 w-up   (u8vector-length w-up)   1)
             (mtl-cap-buf-xfer! b-wd 0 w-down (u8vector-length w-down) 1)
             (let lp ((l 0))
               (when (fx< l L)
                 (let ((imms (list B H F L eps-u32 l)))
                   (%pack-cap-op! ref-ops (+ (* l 3) 0) p-rms  B 1    1 128 1 1 bufs imms)
                   (%pack-cap-op! ref-ops (+ (* l 3) 1) p-gu   B gy-f 1 128 1 1 bufs imms)
                   (%pack-cap-op! ref-ops (+ (* l 3) 2) p-down B gy-h 1 128 1 1 bufs imms)
                   (lp (fx+ l 1)))))
             (%pack-cap-op! cps-ops 0 p-cps active-tgs 1 1 tg-threads 1 1
                            bufs (list B H F L eps-u32 active-tgs))
             ;; 1. Exact `0-ULP` parity run (1 iteration each from identical `x-in`)
             (mtl-cap-buf-xfer! b-xa   0 x-in   (* B H 4) 1)
             (mtl-cap-buf-xfer! b-xb   0 z-bh   (* B H 4) 1)
             (mtl-cap-buf-xfer! b-xn   0 z-bh   (* B H 4) 1)
             (mtl-cap-buf-xfer! b-hf   0 z-bf   (* B F 4) 1)
             (mtl-cap-buf-xfer! b-ctrl 0 z-ctrl (* ctrl-n 4) 1)
             (mtl-cap-cb-dispatch-batch! ref-ops ref-nops 1)
             (mtl-cap-buf-xfer! out-buf 0 ref-out (* B H 4) 0)

             (mtl-cap-buf-xfer! b-xa   0 x-in   (* B H 4) 1)
             (mtl-cap-buf-xfer! b-xb   0 z-bh   (* B H 4) 1)
             (mtl-cap-buf-xfer! b-xn   0 z-bh   (* B H 4) 1)
             (mtl-cap-buf-xfer! b-hf   0 z-bf   (* B F 4) 1)
             (mtl-cap-buf-xfer! b-ctrl 0 z-ctrl (* ctrl-n 4) 1)
             (mtl-cap-cb-dispatch-batch! cps-ops 1 1)
             (mtl-cap-buf-xfer! out-buf 0 cps-out (* B H 4) 0)

             ;; 2. Live GPU wall-clock comparison (`warmup` + `measure` in single CB; 100% zero-spin!)
             (when (fx> warmup-iters 0)
               (mtl-cap-cb-dispatch-batch! ref-ops ref-nops warmup-iters)
               (mtl-cap-cb-dispatch-batch! cps-ops 1        warmup-iters))
             (let* ((ref-ns  (mtl-cap-cb-dispatch-batch! ref-ops ref-nops measure-iters))
                    (cps-ns  (mtl-cap-cb-dispatch-batch! cps-ops 1        measure-iters))
                    (ref-us  (/ (exact->inexact ref-ns) (* 1000.0 (exact->inexact measure-iters))))
                    (cps-us  (/ (exact->inexact cps-ns) (* 1000.0 (exact->inexact measure-iters))))
                    (speedup (if (> cps-us 0.0) (/ ref-us cps-us) 0.0))
                    (ref-h   (fnv64-f32vector ref-out (* B H)))
                    (cps-h   (fnv64-f32vector cps-out (* B H)))
                    (bit-eq? (f32-bit-equal? ref-out cps-out (* B H)))
                    (finite? (%f32-all-finite-nonzero? cps-out (* B H)))
                    (max-d   (%f32-max-abs-diff ref-out cps-out (* B H))))
               (hash (ok?            (and bit-eq? finite? (= ref-h cps-h)))
                     (zero-ulp?      bit-eq?)
                     (finite?        finite?)
                     (ref-fnv64      ref-h)
                     (cps-fnv64      cps-h)
                     (max-diff       max-d)
                     (ref-us         ref-us)
                     (cps-us         cps-us)
                     (speedup        speedup)
                     (dispatches-ref ref-nops)
                     (dispatches-cps 1)
                     (active-tgs     active-tgs)
                     (super-stages   (.@ cps-plan super-stage-count))
                     (k-resident     k-resident)
                     (n-warps        nw)
                     (compile-us     compile-us)
                     (shape          (list B H F L)))))))))))

;; ── Target 2: Live Metal Directed-Affine Super-Block IEEE-754 Annihilation ──

(def (run-super-affine-annihilation-live-metal-eval
       (B : :fixnum := 4)
       (N-kv : :fixnum := 4096)
       (D : :fixnum := 128)
       (sink-blocks : :fixnum := 1)
       (local-blocks : :fixnum := 1)
       (warmup-iters : :fixnum := 2)
       (measure-iters : :fixnum := 10))
  (if (not (metal-eval-is-healthy))
    (hash (ok? #f) (reason 'metal-device-unavailable))
    (let* ((n-blocks (quotient (+ N-kv 31) 32))
           (scale    (/ 1.0 (sqrt (exact->inexact D))))
           ;; Cumulative quarter-ULP + anti-cancellation threshold:
           ;; `18.0 + ln(n-blocks) + 6.0` => `32 * n-blocks * exp(-cutoff) << 2^-26`
           ;; guaranteeing literal `memcmp == 0` IEEE-754 `0-ULP` on FP32 accumulators.
           (cutoff   (+ 18.0 (log (exact->inexact (max 1 n-blocks))) 6.0))
           ;; Cross-check against Tier-3 symbolic annihilation oracle on representative block
           (o-probe  (make-f32vector 4 0.5))
           (q-probe  (f32vector 1.0 -1.0 1.0 -1.0))
           (km-probe (f32vector -0.1 -0.1 -0.1 -0.1))
           (kx-probe (f32vector  0.1  0.1  0.1  0.1))
           (oracle   (evaluate-super-affine-ieee-annihilation
                       q-probe km-probe kx-probe 0.5 40.0 o-probe n-blocks #t #f))
           (msl-src  (emit-super-affine-annihilation-msl))
           (p-env    (mtl-cap-compile-pso! msl-src "kont_super_envelope_build"))
           (p-ref    (mtl-cap-compile-pso! msl-src "kont_ref_full_attn"))
           (p-ann    (mtl-cap-compile-pso! msl-src "kont_super_annihilation_attn")))
      (if (or (< p-env 0) (< p-ref 0) (< p-ann 0))
        (hash (ok? #f) (reason 'pso-compile-failed)
              (psos (list p-env p-ref p-ann)))
        (let* ((rng     (box #x55AA3311))
               (q-vec   (make-f32vector (* B D) 0.0))
               (k-vec   (%seed-f32-vec (* N-kv D) 0.12 rng))
               (v-vec   (%seed-f32-vec (* N-kv D) 0.50 rng))
               (z-stats (make-u32vector 4 0))
               (stats   (make-u32vector 4 0))
               (o-ref   (make-f32vector (* B D) 0.0))
               (o-ann   (make-f32vector (* B D) 0.0)))
          (let blp ((b 0))
            (when (fx< b B)
              (let dlp ((d 0))
                (when (fx< d D)
                  (let ((qv (if (even? d) 1.0 -1.0)))
                    (f32vector-set! q-vec (fx+ (fx* b D) d) qv)
                    (dlp (fx+ d 1)))))
              (blp (fx+ b 1))))
          ;; Plant salient sink + needle keys so background cold blocks fall strictly
          ;; below `m_running - cutoff` while remaining mathematically exact (`0-ULP`).
          (for-each
            (lambda (tok)
              (when (fx< tok N-kv)
                (let dlp ((d 0))
                  (when (fx< d D)
                    (let ((kv (if (even? d) 3.6 -3.6)))
                      (f32vector-set! k-vec (fx+ (fx* tok D) d) kv)
                      (f32vector-set! v-vec (fx+ (fx* tok D) d)
                                      (+ 0.5 (* 0.01 (exact->inexact (fxmodulo d 17)))))
                      (dlp (fx+ d 1)))))))
            (list 0 1 2 3 (quotient N-kv 2)))
          (let* ((b-q     (mtl-cap-buf-alloc! (* B D 4)))
                 (b-k     (mtl-cap-buf-alloc! (* N-kv D 4)))
                 (b-v     (mtl-cap-buf-alloc! (* N-kv D 4)))
                 (b-kmin  (mtl-cap-buf-alloc! (* n-blocks D 4)))
                 (b-kmax  (mtl-cap-buf-alloc! (* n-blocks D 4)))
                 (b-o     (mtl-cap-buf-alloc! (* B D 4)))
                 (b-stats (mtl-cap-buf-alloc! 16))
                 (bufs    (list b-q b-k b-v b-kmin b-kmax b-o b-stats))
                 (imms    (list B N-kv D n-blocks
                                (%f32->u32-bits scale)
                                (%f32->u32-bits cutoff)
                                sink-blocks local-blocks))
                 (env-ops (make-u32vector 32 0))
                 (ref-ops (make-u32vector 32 0))
                 (ann-ops (make-u32vector 32 0)))
            (mtl-cap-buf-xfer! b-q 0 q-vec (* B D 4) 1)
            (mtl-cap-buf-xfer! b-k 0 k-vec (* N-kv D 4) 1)
            (mtl-cap-buf-xfer! b-v 0 v-vec (* N-kv D 4) 1)
            (%pack-cap-op! env-ops 0 p-env n-blocks 1 1 128 1 1 bufs imms)
            (%pack-cap-op! ref-ops 0 p-ref B        1 1 128 1 1 bufs imms)
            (%pack-cap-op! ann-ops 0 p-ann B        1 1 128 1 1 bufs imms)
            (mtl-cap-cb-dispatch-batch! env-ops 1 1)
            ;; 1. Exact `0-ULP` parity check
            (mtl-cap-buf-xfer! b-stats 0 z-stats 16 1)
            (mtl-cap-cb-dispatch-batch! ref-ops 1 1)
            (mtl-cap-buf-xfer! b-o 0 o-ref (* B D 4) 0)

            (mtl-cap-buf-xfer! b-stats 0 z-stats 16 1)
            (mtl-cap-cb-dispatch-batch! ann-ops 1 1)
            (mtl-cap-buf-xfer! b-o 0 o-ann (* B D 4) 0)
            (mtl-cap-buf-xfer! b-stats 0 stats 16 0)

            ;; 2. Timed hardware speedup sweep
            (when (fx> warmup-iters 0)
              (mtl-cap-cb-dispatch-batch! ref-ops 1 warmup-iters)
              (mtl-cap-cb-dispatch-batch! ann-ops 1 warmup-iters))
            (let* ((ref-ns   (mtl-cap-cb-dispatch-batch! ref-ops 1 measure-iters))
                   (ann-ns   (mtl-cap-cb-dispatch-batch! ann-ops 1 measure-iters))
                   (ref-us   (/ (exact->inexact ref-ns) (* 1000.0 (exact->inexact measure-iters))))
                   (ann-us   (/ (exact->inexact ann-ns) (* 1000.0 (exact->inexact measure-iters))))
                   (speedup  (if (> ann-us 0.0) (/ ref-us ann-us) 0.0))
                   (skipped  (u32vector-ref stats 0))
                   (evaled   (u32vector-ref stats 1))
                   (tot-blks (+ skipped evaled))
                   (skip-pct (if (> tot-blks 0)
                               (* 100.0 (/ (exact->inexact skipped) (exact->inexact tot-blks)))
                               0.0))
                   (ref-h    (fnv64-f32vector o-ref (* B D)))
                   (ann-h    (fnv64-f32vector o-ann (* B D)))
                   (bit-eq?  (f32-bit-equal? o-ref o-ann (* B D)))
                   (finite?  (%f32-all-finite-nonzero? o-ann (* B D)))
                   (max-d    (%f32-max-abs-diff o-ref o-ann (* B D))))
              (hash (ok?              (and bit-eq? finite? (= ref-h ann-h) (> skipped 0)))
                    (zero-ulp?        bit-eq?)
                    (finite?          finite?)
                    (oracle-admitted? (.@ oracle skip-v-block?))
                    (cutoff           cutoff)
                    (skipped-blocks   skipped)
                    (evaluated-blocks evaled)
                    (skip-pct         skip-pct)
                    (ref-fnv64        ref-h)
                    (ann-fnv64        ann-h)
                    (max-diff         max-d)
                    (ref-us           ref-us)
                    (ann-us           ann-us)
                    (speedup          speedup)
                    (shape            (list B N-kv D))))))))))

;; ── Target 3: In-Process Ordered-Spine `0-ULP` E-Graph Live Metal Crucible ──

(def (evolve-four-dim-megakernel-on-metal!
       (B : :fixnum := 19)
       (H : :fixnum := 256)
       (F : :fixnum := 512)
       (L : :fixnum := 8)
       (gpu-cores : :fixnum := 19))
  (let* ((t0         (%now-us))
         (eg         (make-ordered-tile-egraph))
         (root-id    (egraph-add-expr! eg (%canonical-ffn-tile-ir)))
         (proposals  '(soa-coalesced-load
                       fuse-rmsnorm-into-ordered-mma
                       fp-reassociate-reduction
                       unguarded-fma-contraction))
         (prop-res   (map (lambda (r) (egraph-propose-rewrite! eg r)) proposals))
         (admitted   (map (lambda (p) (.@ p rule))
                          (filter (lambda (p) (.@ p admitted?)) prop-res)))
         (rejected   (map (lambda (p) (.@ p rule))
                          (filter (lambda (p) (not (.@ p admitted?))) prop-res)))
         (sat-merges (egraph-saturate-ordered-zero-ulp! eg))
         (best-node  (egraph-extract-best eg root-id))
         ;; Evaluate occupancy-locked `(k-resident . n-warps)` Pareto frontier on live Metal
         (frontier   '((2 . 4) (2 . 8) (2 . 16)))
         (evals      (map (lambda (cfg)
                            (run-cps-megakernel-live-metal-eval
                              B H F L gpu-cores (car cfg) (cdr cfg) 3 16))
                          frontier))
         (certified  (filter (lambda (r)
                               (and (hash-ref r 'ok? #f)
                                    (hash-ref r 'zero-ulp? #f)))
                             evals))
         (winner     (if (null? certified)
                       #f
                       (let lp ((xs (cdr certified)) (best (car certified)))
                         (if (null? xs)
                           best
                           (let ((cur (car xs)))
                             (lp (cdr xs)
                                 (if (< (hash-ref cur 'cps-us 1e18)
                                        (hash-ref best 'cps-us 1e18))
                                   cur best)))))))
         (wall-ms    (/ (exact->inexact (max 1 (- (%now-us) t0))) 1000.0)))
    (hash (ok?                 (and winner
                                     (> sat-merges 0)
                                     (= (length admitted) 2)
                                     (= (length rejected) 2)
                                     (= (length certified) (length frontier))))
          (egraph-admitted     admitted)
          (egraph-rejected     rejected)
          (egraph-merges       sat-merges)
          (extracted-cost      (.@ best-node cost))
          (extracted-ast       (.@ best-node ast))
          (candidates-tested   (length evals))
          (candidates-0ulp     (length certified))
          (winner              winner)
          (all-evals           evals)
          (evolve-wall-ms      wall-ms))))

(.def FourDimSiliconCrucible.
  identity:               'kernel/tile-crucible/four-dim-silicon-crucible
  run-cps-megakernel:     run-cps-megakernel-live-metal-eval
  run-super-annihilation: run-super-affine-annihilation-live-metal-eval
  evolve-on-metal!:       evolve-four-dim-megakernel-on-metal!)
