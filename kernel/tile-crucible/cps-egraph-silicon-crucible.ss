;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Silicon Crucible for CPS Persistent Multi-Layer `Q4_0` FFN Megakernels
;;; and In-Process Ordered-Spine `0-ULP` E-Graph Self-Evolution
;;; (`kernel/tile-crucible/cps-egraph-silicon-crucible.ss`):
;;;   - `run-cps-megakernel-live-metal-eval`: full SRAM-resident multi-layer FFN
;;;     megakernel vs `3*L` sequential reference, sized from `KernelHardwareEnvelope.`.
;;;   - `run-chunked-cps-megakernel-live-metal-eval`: chunked `F`-streaming
;;;     SRAM-resident megakernel for large hidden/FFN dimensions within hardware
;;;     SRAM budget.
;;;   - `evolve-cps-megakernel-on-device!`: in-process ordered-spine `0-ULP`
;;;     E-Graph rewrite saturation + live device hot-compile Pareto auto-lock.
;;;
;;; Pure Gerbil Scheme (Tier-4 `Kernel.tile-crucible`, ZERO C/FFI imports — drives
;;; Apple Silicon strictly through the blind `mtl-cap-*` capability interface).

(import (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u16-le! fnv64-f32vector f32-bit-equal?)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cps-persistent-ffn-ast
                 emit-cps-ffn-megakernel-msl
                 emit-chunked-cps-ffn-megakernel-msl)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo
                 KernelHardwareEnvelope.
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
  run-chunked-cps-megakernel-live-metal-eval
  evolve-cps-megakernel-on-device!
  CpsEgraphSiliconCrucible.)

;; ── Deterministic Seed Helpers & 32-Word Blind Dispatch Tape Packer ──────────

(def (%f32->u32-bits x)
  (bitwise-and (##flonum->ieee754-32 (exact->inexact x)) #xFFFFFFFF))

(def (%now-us)
  (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))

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
              (u8vector-set! u8 (fx+ off (fx+ 2 j)) (bitwise-and (%xorshift32! rng-b) #xFF))
              (jlp (fx+ j 1))))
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
          (lp (fx+ i 1) (or nz (not (= x 0.0)))))))))

(def (%pack-cap-op! ops op-idx pso gx gy gz bx by bz bufs imms)
  (let ((base (fx* op-idx 32))
        (nb   (length bufs))
        (ni   (length imms)))
    (u32vector-set! ops (fx+ base 0) pso)
    (u32vector-set! ops (fx+ base 1) nb)
    (u32vector-set! ops (fx+ base 2) ni)
    (u32vector-set! ops (fx+ base 3) gx)
    (u32vector-set! ops (fx+ base 4) gy)
    (u32vector-set! ops (fx+ base 5) gz)
    (u32vector-set! ops (fx+ base 6) bx)
    (u32vector-set! ops (fx+ base 7) by)
    (u32vector-set! ops (fx+ base 8) bz)
    (u32vector-set! ops (fx+ base 9) 0)
    (let blp ((i 0) (bs bufs))
      (when (pair? bs)
        (u32vector-set! ops (fx+ base (fx+ 10 i)) (car bs))
        (blp (fx+ i 1) (cdr bs))))
    (let ilp ((i 0) (is imms))
      (when (pair? is)
        (u32vector-set! ops (fx+ base (fx+ 22 i)) (car is))
        (ilp (fx+ i 1) (cdr is))))))

(def (%canonical-ffn-tile-ir)
  '(epilogue-swiglu
     (tile-mma-ordered ffn-gate row-major
       (prologue-rmsnorm (tile-load x-act row-major 24 4096) 28 6144)
       (tile-load w-gate row-major 24 8192)
       44 12288)
     (tile-mma-ordered ffn-up row-major
       (prologue-rmsnorm (tile-load x-act row-major 24 4096) 28 6144)
       (tile-load w-up row-major 24 8192)
       44 12288)
     46 14336))

;; ── 1. Full SRAM-Resident CPS Persistent `Q4_0` FFN Megakernel ──────────────

(def (run-cps-megakernel-live-metal-eval
       (B : :fixnum := 38)
       (H : :fixnum := 256)
       (F : :fixnum := 512)
       (L : :fixnum := 8)
       (gpu-cores : :fixnum := 19)
       (k-resident : :fixnum := 2)
       (n-warps : :fixnum := 8)
       (warmup-iters : :fixnum := 3)
       (measure-iters : :fixnum := 20))
  (let* ((eg          (make-ordered-tile-egraph))
         (root-id     (egraph-add-expr! eg (%canonical-ffn-tile-ir)))
         (_sat        (egraph-saturate-ordered-zero-ulp! eg))
         (nw          (cond ((fx>= n-warps 16) 16) ((fx>= n-warps 8) 8) (else 4)))
         (tg-threads  (fx* nw 32))
         (active-tgs  B)
         (sram-budget (.@ KernelHardwareEnvelope. max-stage-sram-bytes))
         (cps-plan    (compile-egraph-to-cps-megakernel
                        eg root-id
                        gpu-cores (max k-resident (quotient (+ B gpu-cores -1) gpu-cores)) active-tgs
                        #f #t 1 (* L 3) 900))
         (admitted?   (.@ cps-plan admitted?)))
    (cond
      ((not admitted?)
       (hash (ok? #f) (reason (.@ cps-plan reason))))
      ((not (metal-eval-is-healthy))
       (hash (ok? #f) (reason 'metal-device-unavailable)))
      (else
       (let* ((t-c0    (%now-us))
              (msl-src (emit-cps-ffn-megakernel-msl nw h-cap: H f-cap: F sram-budget: sram-budget))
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
                 (let ((imms (list B H F L eps-u32 active-tgs l)))
                   (%pack-cap-op! ref-ops (+ (* l 3) 0) p-rms  B 1    1 128 1 1 bufs imms)
                   (%pack-cap-op! ref-ops (+ (* l 3) 1) p-gu   (* B gy-f) 1 1 128 1 1 bufs imms)
                   (%pack-cap-op! ref-ops (+ (* l 3) 2) p-down (* B gy-h) 1 1 128 1 1 bufs imms)
                   (lp (fx+ l 1)))))
             (%pack-cap-op! cps-ops 0 p-cps active-tgs 1 1 tg-threads 1 1
                            bufs (list B H F L eps-u32 active-tgs 0))
             ;; 1. Exact `0-ULP` parity run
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

             ;; 2. Timed wall-clock comparison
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

;; ── 2. Chunked SRAM-Tiled Large-Hidden CPS Persistent FFN Megakernel ────────

(def (run-chunked-cps-megakernel-live-metal-eval
       B: (B 38) H: (H 2048) F: (F 2048) L: (L 2)
       chunk-f: (chunk-f 1024) n-warps: (n-warps 8) iters: (iters 3))
  (if (not (metal-eval-is-healthy))
    (hash (ok? #f) (reason 'metal-device-unavailable))
    (let* ((sram-budget (.@ KernelHardwareEnvelope. max-stage-sram-bytes))
           (msl-src (emit-chunked-cps-ffn-megakernel-msl
                      n-warps h-cap: H chunk-f: chunk-f sram-budget: sram-budget))
           (p-rms   (mtl-cap-compile-pso! msl-src "kont_chunk_ref_rmsnorm"))
           (p-gu    (mtl-cap-compile-pso! msl-src "kont_chunk_ref_gate_up_swiglu"))
           (p-down  (mtl-cap-compile-pso! msl-src "kont_chunk_ref_down_residual"))
           (p-cps   (mtl-cap-compile-pso! msl-src "kont_cps_chunked_ffn_megakernel")))
      (if (or (< p-rms 0) (< p-gu 0) (< p-down 0) (< p-cps 0))
        (hash (ok? #f) (reason 'pso-compile-failed))
        (let* ((rng     (box #x778899AA))
               (x0      (%seed-f32-vec (* B H) 0.25 rng))
               (wn      (%seed-f32-vec (* L H) 1.0 rng))
               (wg      (%seed-q4-0-weights-u8 (* L F) H 0.04 rng))
               (wu      (%seed-q4-0-weights-u8 (* L F) H 0.04 rng))
               (wd      (%seed-q4-0-weights-u8 (* L H) F 0.04 rng))
               (z-bh    (make-f32vector (* B H) 0.0))
               (z-bf    (make-f32vector (* B F) 0.0))
               (z-ctrl  (make-u32vector 16 0))
               (eps-u32 (%f32->u32-bits 1.0e-5))
               (b-xa-r  (mtl-cap-buf-alloc! (* B H 4)))
               (b-xb-r  (mtl-cap-buf-alloc! (* B H 4)))
               (b-xn    (mtl-cap-buf-alloc! (* B H 4)))
               (b-h     (mtl-cap-buf-alloc! (* B F 4)))
               (b-xa-c  (mtl-cap-buf-alloc! (* B H 4)))
               (b-xb-c  (mtl-cap-buf-alloc! (* B H 4)))
               (b-wn    (mtl-cap-buf-alloc! (* L H 4)))
               (b-wg    (mtl-cap-buf-alloc! (u8vector-length wg)))
               (b-wu    (mtl-cap-buf-alloc! (u8vector-length wu)))
               (b-wd    (mtl-cap-buf-alloc! (u8vector-length wd)))
               (b-ctrl  (mtl-cap-buf-alloc! 64))
               (n-ref   (* 3 L))
               (ops-ref (make-u32vector (* n-ref 32) 0))
               (ops-cps (make-u32vector 32 0))
               (fg-tot  (* B (fxarithmetic-shift-right F 2)))
               (dg-tot  (* B (fxarithmetic-shift-right H 2)))
               (bufs-r  (list b-xa-r b-xb-r b-xn b-h b-wn b-wg b-wu b-wd b-ctrl))
               (bufs-c  (list b-xa-c b-xb-c b-xn b-h b-wn b-wg b-wu b-wd b-ctrl))
               (out-r   (make-f32vector (* B H) 0.0))
               (out-c   (make-f32vector (* B H) 0.0))
               (b-fin-r (if (even? L) b-xa-r b-xb-r))
               (b-fin-c (if (even? L) b-xa-c b-xb-c)))
          (mtl-cap-buf-xfer! b-xa-r 0 x0 (* B H 4) 1)
          (mtl-cap-buf-xfer! b-xb-r 0 z-bh (* B H 4) 1)
          (mtl-cap-buf-xfer! b-xa-c 0 x0 (* B H 4) 1)
          (mtl-cap-buf-xfer! b-xb-c 0 z-bh (* B H 4) 1)
          (mtl-cap-buf-xfer! b-xn   0 z-bh (* B H 4) 1)
          (mtl-cap-buf-xfer! b-h    0 z-bf (* B F 4) 1)
          (mtl-cap-buf-xfer! b-wn   0 wn (* L H 4) 1)
          (mtl-cap-buf-xfer! b-wg   0 wg (u8vector-length wg) 1)
          (mtl-cap-buf-xfer! b-wu   0 wu (u8vector-length wu) 1)
          (mtl-cap-buf-xfer! b-wd   0 wd (u8vector-length wd) 1)
          (mtl-cap-buf-xfer! b-ctrl 0 z-ctrl 64 1)
          (let lp ((l 0))
            (when (fx< l L)
              (let ((imms (list B H F L eps-u32 B l)))
                (%pack-cap-op! ops-ref (+ (* 3 l) 0) p-rms  B      1 1 128 1 1 bufs-r imms)
                (%pack-cap-op! ops-ref (+ (* 3 l) 1) p-gu   fg-tot 1 1 128 1 1 bufs-r imms)
                (%pack-cap-op! ops-ref (+ (* 3 l) 2) p-down dg-tot 1 1 128 1 1 bufs-r imms))
              (lp (fx+ l 1))))
          (%pack-cap-op! ops-cps 0 p-cps B 1 1 (* n-warps 32) 1 1 bufs-c (list B H F L eps-u32 B 0))
          ;; Single-shot 0-ULP bit parity check
          (mtl-cap-cb-dispatch-batch! ops-ref n-ref 1)
          (mtl-cap-cb-dispatch-batch! ops-cps 1 1)
          (mtl-cap-buf-xfer! b-fin-r 0 out-r (* B H 4) 0)
          (mtl-cap-buf-xfer! b-fin-c 0 out-c (* B H 4) 0)
          ;; Timed comparison
          (mtl-cap-buf-xfer! b-xa-r 0 x0 (* B H 4) 1)
          (mtl-cap-buf-xfer! b-xa-c 0 x0 (* B H 4) 1)
          (let* ((ref-ns  (mtl-cap-cb-dispatch-batch! ops-ref n-ref iters))
                 (cps-ns  (mtl-cap-cb-dispatch-batch! ops-cps 1 iters))
                 (ref-us  (/ (exact->inexact ref-ns) (* 1000.0 (exact->inexact iters))))
                 (cps-us  (/ (exact->inexact cps-ns) (* 1000.0 (exact->inexact iters))))
                 (bit-eq? (f32-bit-equal? out-r out-c (* B H)))
                 (max-d   (%f32-max-abs-diff out-r out-c (* B H)))
                 (fn-ok?  (%f32-all-finite-nonzero? out-c (* B H))))
            (hash (ok? (and bit-eq? fn-ok?))
                  (zero-ulp? bit-eq?)
                  (max-diff max-d)
                  (dispatches-ref n-ref)
                  (dispatches-cps 1)
                  (H H) (F F) (L L) (B B) (chunk-f chunk-f)
                  (sram-bytes (* (+ H H chunk-f H 4) 4))
                  (ref-us ref-us)
                  (cps-us cps-us)
                  (speedup (if (> cps-us 0.0) (/ ref-us cps-us) 0.0)))))))))

;; ── 3. In-Process Ordered-Spine `0-ULP` E-Graph Live Device Crucible ────────

(def (evolve-cps-megakernel-on-device!
       (B : :fixnum := 38)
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

(.def CpsEgraphSiliconCrucible.
  identity:               'kernel/tile-crucible/cps-egraph-silicon-crucible
  run-cps-megakernel:     run-cps-megakernel-live-metal-eval
  run-chunked-megakernel: run-chunked-cps-megakernel-live-metal-eval
  evolve-on-device!:      evolve-cps-megakernel-on-device!)
