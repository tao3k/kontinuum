;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Silicon Crucible for CPS Persistent Multi-Layer `Q4_0` FFN Megakernels
;;; and In-Process Ordered-Spine `0-ULP` E-Graph Self-Evolution
;;; (`kernel/tile-crucible/cps-egraph-silicon-crucible.ss`):
;;;   - `run-cps-megakernel-metal-eval`: full SRAM-resident multi-layer FFN
;;;     megakernel vs `3*L` sequential reference, sized from `KernelHardwareEnvelope.`.
;;;   - `run-chunked-cps-megakernel-metal-eval`: chunked `F`-streaming
;;;     SRAM-resident megakernel for large hidden/FFN dimensions within hardware
;;;     SRAM budget.
;;;   - `evolve-cps-megakernel-on-device!`: in-process ordered-spine `0-ULP`
;;;     E-Graph rewrite saturation + live device hot-compile Pareto auto-lock.
;;;
;;; Pure Gerbil Scheme (Tier-4 `Kernel.tile-crucible`, ZERO C/FFI imports — drives
;;; Apple Silicon strictly through the blind `mtl-cap-*` capability interface).

(import (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 fnv64-f32vector f32-bit-equal?)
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
        (only-in :tao3k/kontinuum/std/contracts/gpu-tape-capability
                 gpu-cap-healthy?
                 gpu-cap-compile-pso!
                 gpu-cap-buf-alloc!
                 gpu-cap-buf-xfer!
                 gpu-cap-cb-dispatch-batch!)
        "./silicon-crucible-helpers.ss"
        :std/sync/atomic)

(export
  run-cps-megakernel-metal-eval
  run-chunked-cps-megakernel-metal-eval
  evolve-cps-megakernel-on-device!
  CpsEgraphSiliconCrucible.)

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

(def (run-cps-megakernel-metal-eval
       (B : :fixnum := (fx* (crucible-active-gpu-cores) 2))
       (H : :fixnum := 256)
       (F : :fixnum := 512)
       (L : :fixnum := 8)
       (gpu-cores : :fixnum := (crucible-active-gpu-cores))
       (k-resident : :fixnum := 2)
       (n-warps : :fixnum := 8)
       (warmup-iters : :fixnum := 3)
       (measure-iters : :fixnum := 20))
  (let* ((eg          (make-ordered-tile-egraph))
         (root-id     (egraph-add-expr! eg (%canonical-ffn-tile-ir)))
         (_sat        (egraph-saturate-ordered-zero-ulp! eg))
         (nw          (cond ((fx>= n-warps 16) 16) ((fx>= n-warps 8) 8) (else 4)))
         (tg-threads  (fx* nw 32))
         (active-tgs  (min B (fx* gpu-cores k-resident)))
         (sram-budget (.@ KernelHardwareEnvelope. max-stage-sram-bytes))
         (cps-plan    (compile-egraph-to-cps-megakernel
                        eg root-id
                        gpu-cores k-resident active-tgs
                        #f #t 1 (* L 3) 900))
         (admitted?   (.@ cps-plan admitted?)))
    (cond
      ((not admitted?)
       (hash (ok? #f) (reason (.@ cps-plan reason))))
      ((not (gpu-cap-healthy?))
       (hash (ok? #f) (reason 'metal-device-unavailable)))
      (else
       (let* ((t-c0    (crucible-now-us))
              (msl-src (emit-cps-ffn-megakernel-msl nw h-cap: H f-cap: F sram-budget: sram-budget))
              (p-rms   (gpu-cap-compile-pso! msl-src "kont_ref_rmsnorm_stage"))
              (p-gu    (gpu-cap-compile-pso! msl-src "kont_ref_gate_up_swiglu_stage"))
              (p-down  (gpu-cap-compile-pso! msl-src "kont_ref_down_residual_stage"))
              (p-cps   (gpu-cap-compile-pso! msl-src "kont_cps_ffn_megakernel"))
              (compile-us (max 1 (- (crucible-now-us) t-c0))))
         (if (or (< p-rms 0) (< p-gu 0) (< p-down 0) (< p-cps 0))
           (hash (ok? #f) (reason 'pso-compile-failed)
                 (psos (list p-rms p-gu p-down p-cps)))
           (with-crucible-buf-scope
             (lambda ()
               (let* ((rng     (make-atomic-box #x13572468))
                      (x-in    (crucible-seed-f32-vec (* B H) 0.5 rng))
                      (w-norm  (make-f32vector (* L H) 1.0))
                      (w-gate  (crucible-seed-q4-0-weights-u8 (* L F) H 0.04 rng))
                      (w-up    (crucible-seed-q4-0-weights-u8 (* L F) H 0.04 rng))
                      (w-down  (crucible-seed-q4-0-weights-u8 (* L H) F 0.04 rng))
                      (z-bh    (make-f32vector (* B H) 0.0))
                      (z-bf    (make-f32vector (* B F) 0.0))
                      (ctrl-n  (+ (* L 8) 4))
                      (z-ctrl  (make-u32vector ctrl-n 0))
                      (b-xa    (gpu-cap-buf-alloc! (* B H 4)))
                      (b-xb    (gpu-cap-buf-alloc! (* B H 4)))
                      (b-xn    (gpu-cap-buf-alloc! (* B H 4)))
                      (b-hf    (gpu-cap-buf-alloc! (* B F 4)))
                      (b-wn    (gpu-cap-buf-alloc! (* L H 4)))
                      (b-wg    (gpu-cap-buf-alloc! (u8vector-length w-gate)))
                      (b-wu    (gpu-cap-buf-alloc! (u8vector-length w-up)))
                      (b-wd    (gpu-cap-buf-alloc! (u8vector-length w-down)))
                      (b-ctrl  (gpu-cap-buf-alloc! (* ctrl-n 4)))
                      (bufs    (list b-xa b-xb b-xn b-hf b-wn b-wg b-wu b-wd b-ctrl))
                      (eps-u32 (crucible-f32->u32-bits 1e-5))
                      (ref-nops (* L 3))
                      (ref-ops  (make-u32vector (* ref-nops 32) 0))
                      (gy-f     (quotient (+ F 3) 4))
                      (gy-h     (quotient (+ H 3) 4))
                      (cps-ops  (make-u32vector 32 0))
                      (out-buf  (if (even? L) b-xa b-xb))
                      (ref-out  (make-f32vector (* B H) 0.0))
                      (cps-out  (make-f32vector (* B H) 0.0)))
                 (gpu-cap-buf-xfer! b-wn 0 w-norm (* L H 4) 1)
                 (gpu-cap-buf-xfer! b-wg 0 w-gate (u8vector-length w-gate) 1)
                 (gpu-cap-buf-xfer! b-wu 0 w-up   (u8vector-length w-up)   1)
                 (gpu-cap-buf-xfer! b-wd 0 w-down (u8vector-length w-down) 1)
                 (let lp ((l 0))
                   (when (fx< l L)
                     (let ((imms (list B H F L eps-u32 active-tgs l)))
                       (crucible-pack-cap-op! ref-ops (+ (* l 3) 0) p-rms  B 1    1 128 1 1 bufs imms)
                       (crucible-pack-cap-op! ref-ops (+ (* l 3) 1) p-gu   (* B gy-f) 1 1 128 1 1 bufs imms)
                       (crucible-pack-cap-op! ref-ops (+ (* l 3) 2) p-down (* B gy-h) 1 1 128 1 1 bufs imms)
                       (lp (fx+ l 1)))))
                 (crucible-pack-cap-op! cps-ops 0 p-cps active-tgs 1 1 tg-threads 1 1
                                bufs (list B H F L eps-u32 active-tgs 0))
                 ;; 1. Exact `0-ULP` parity run
                 (gpu-cap-buf-xfer! b-xa   0 x-in   (* B H 4) 1)
                 (gpu-cap-buf-xfer! b-xb   0 z-bh   (* B H 4) 1)
                 (gpu-cap-buf-xfer! b-xn   0 z-bh   (* B H 4) 1)
                 (gpu-cap-buf-xfer! b-hf   0 z-bf   (* B F 4) 1)
                 (gpu-cap-buf-xfer! b-ctrl 0 z-ctrl (* ctrl-n 4) 1)
                 (gpu-cap-cb-dispatch-batch! ref-ops ref-nops 1)
                 (gpu-cap-buf-xfer! out-buf 0 ref-out (* B H 4) 0)

                 (gpu-cap-buf-xfer! b-xa   0 x-in   (* B H 4) 1)
                 (gpu-cap-buf-xfer! b-xb   0 z-bh   (* B H 4) 1)
                 (gpu-cap-buf-xfer! b-xn   0 z-bh   (* B H 4) 1)
                 (gpu-cap-buf-xfer! b-hf   0 z-bf   (* B F 4) 1)
                 (gpu-cap-buf-xfer! b-ctrl 0 z-ctrl (* ctrl-n 4) 1)
                 (gpu-cap-cb-dispatch-batch! cps-ops 1 1)
                 (gpu-cap-buf-xfer! out-buf 0 cps-out (* B H 4) 0)

                 ;; 2. Timed wall-clock comparison
                 (when (fx> warmup-iters 0)
                   (gpu-cap-cb-dispatch-batch! ref-ops ref-nops warmup-iters)
                   (gpu-cap-cb-dispatch-batch! cps-ops 1        warmup-iters))
                 (let* ((ref-ns  (gpu-cap-cb-dispatch-batch! ref-ops ref-nops measure-iters))
                        (cps-ns  (gpu-cap-cb-dispatch-batch! cps-ops 1        measure-iters))
                        (ref-us  (/ (exact->inexact ref-ns) (* 1000.0 (exact->inexact measure-iters))))
                        (cps-us  (/ (exact->inexact cps-ns) (* 1000.0 (exact->inexact measure-iters))))
                        (speedup (if (> cps-us 0.0) (/ ref-us cps-us) 0.0))
                        (ref-h   (fnv64-f32vector ref-out (* B H)))
                        (cps-h   (fnv64-f32vector cps-out (* B H)))
                        (bit-eq? (f32-bit-equal? ref-out cps-out (* B H)))
                        (finite? (crucible-f32-all-finite-nonzero? cps-out (* B H)))
                        (max-d   (crucible-f32-max-abs-diff ref-out cps-out (* B H))))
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
                         (shape          (list B H F L)))))))))))))

;; ── 2. Chunked SRAM-Tiled Large-Hidden CPS Persistent FFN Megakernel ────────

(def (run-chunked-cps-megakernel-metal-eval
       B: (B (fx* (crucible-active-gpu-cores) 2)) H: (H 2048) F: (F 2048) L: (L 2)
       chunk-f: (chunk-f 1024) n-warps: (n-warps 8) iters: (iters 3)
       active-tgs: (active-tgs #f))
  (if (not (gpu-cap-healthy?))
    (hash (ok? #f) (reason 'metal-device-unavailable))
    (let* ((launch-tgs (min B (or active-tgs (fx* (crucible-active-gpu-cores) 2))))
           (sram-budget (.@ KernelHardwareEnvelope. max-stage-sram-bytes))
           (msl-src (emit-chunked-cps-ffn-megakernel-msl
                      n-warps h-cap: H chunk-f: chunk-f sram-budget: sram-budget))
           (p-rms   (gpu-cap-compile-pso! msl-src "kont_chunk_ref_rmsnorm"))
           (p-gu    (gpu-cap-compile-pso! msl-src "kont_chunk_ref_gate_up_swiglu"))
           (p-down  (gpu-cap-compile-pso! msl-src "kont_chunk_ref_down_residual"))
           (p-cps   (gpu-cap-compile-pso! msl-src "kont_cps_chunked_ffn_megakernel")))
      (if (or (< p-rms 0) (< p-gu 0) (< p-down 0) (< p-cps 0))
        (hash (ok? #f) (reason 'pso-compile-failed))
        (with-crucible-buf-scope
          (lambda ()
            (let* ((rng     (make-atomic-box #x778899AA))
                   (x0      (crucible-seed-f32-vec (* B H) 0.25 rng))
                   (wn      (crucible-seed-f32-vec (* L H) 1.0 rng))
                   (wg      (crucible-seed-q4-0-weights-u8 (* L F) H 0.04 rng))
                   (wu      (crucible-seed-q4-0-weights-u8 (* L F) H 0.04 rng))
                   (wd      (crucible-seed-q4-0-weights-u8 (* L H) F 0.04 rng))
                   (z-bh    (make-f32vector (* B H) 0.0))
                   (z-bf    (make-f32vector (* B F) 0.0))
                   (z-ctrl  (make-u32vector 16 0))
                   (eps-u32 (crucible-f32->u32-bits 1.0e-5))
                   (b-xa-r  (gpu-cap-buf-alloc! (* B H 4)))
                   (b-xb-r  (gpu-cap-buf-alloc! (* B H 4)))
                   (b-xn    (gpu-cap-buf-alloc! (* B H 4)))
                   (b-h     (gpu-cap-buf-alloc! (* B F 4)))
                   (b-xa-c  (gpu-cap-buf-alloc! (* B H 4)))
                   (b-xb-c  (gpu-cap-buf-alloc! (* B H 4)))
                   (b-wn    (gpu-cap-buf-alloc! (* L H 4)))
                   (b-wg    (gpu-cap-buf-alloc! (u8vector-length wg)))
                   (b-wu    (gpu-cap-buf-alloc! (u8vector-length wu)))
                   (b-wd    (gpu-cap-buf-alloc! (u8vector-length wd)))
                   (b-ctrl  (gpu-cap-buf-alloc! 64))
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
              (gpu-cap-buf-xfer! b-xa-r 0 x0 (* B H 4) 1)
              (gpu-cap-buf-xfer! b-xb-r 0 z-bh (* B H 4) 1)
              (gpu-cap-buf-xfer! b-xa-c 0 x0 (* B H 4) 1)
              (gpu-cap-buf-xfer! b-xb-c 0 z-bh (* B H 4) 1)
              (gpu-cap-buf-xfer! b-xn   0 z-bh (* B H 4) 1)
              (gpu-cap-buf-xfer! b-h    0 z-bf (* B F 4) 1)
              (gpu-cap-buf-xfer! b-wn   0 wn (* L H 4) 1)
              (gpu-cap-buf-xfer! b-wg   0 wg (u8vector-length wg) 1)
              (gpu-cap-buf-xfer! b-wu   0 wu (u8vector-length wu) 1)
              (gpu-cap-buf-xfer! b-wd   0 wd (u8vector-length wd) 1)
              (gpu-cap-buf-xfer! b-ctrl 0 z-ctrl 64 1)
              (let lp ((l 0))
                (when (fx< l L)
                  (let ((imms (list B H F L eps-u32 B l)))
                    (crucible-pack-cap-op! ops-ref (+ (* 3 l) 0) p-rms  B      1 1 128 1 1 bufs-r imms)
                    (crucible-pack-cap-op! ops-ref (+ (* 3 l) 1) p-gu   fg-tot 1 1 128 1 1 bufs-r imms)
                    (crucible-pack-cap-op! ops-ref (+ (* 3 l) 2) p-down dg-tot 1 1 128 1 1 bufs-r imms))
                  (lp (fx+ l 1))))
              (crucible-pack-cap-op! ops-cps 0 p-cps launch-tgs 1 1 (* n-warps 32) 1 1 bufs-c (list B H F L eps-u32 launch-tgs 0))
              ;; Single-shot 0-ULP bit parity check
              (gpu-cap-cb-dispatch-batch! ops-ref n-ref 1)
              (gpu-cap-cb-dispatch-batch! ops-cps 1 1)
              (gpu-cap-buf-xfer! b-fin-r 0 out-r (* B H 4) 0)
              (gpu-cap-buf-xfer! b-fin-c 0 out-c (* B H 4) 0)
              ;; Timed comparison
              (gpu-cap-buf-xfer! b-xa-r 0 x0 (* B H 4) 1)
              (gpu-cap-buf-xfer! b-xa-c 0 x0 (* B H 4) 1)
              (let* ((ref-ns  (gpu-cap-cb-dispatch-batch! ops-ref n-ref iters))
                     (cps-ns  (gpu-cap-cb-dispatch-batch! ops-cps 1 iters))
                     (ref-us  (/ (exact->inexact ref-ns) (* 1000.0 (exact->inexact iters))))
                     (cps-us  (/ (exact->inexact cps-ns) (* 1000.0 (exact->inexact iters))))
                     (bit-eq? (f32-bit-equal? out-r out-c (* B H)))
                     (max-d   (crucible-f32-max-abs-diff out-r out-c (* B H)))
                     (fn-ok?  (crucible-f32-all-finite-nonzero? out-c (* B H))))
                (hash (ok? (and bit-eq? fn-ok?))
                      (zero-ulp? bit-eq?)
                      (max-diff max-d)
                      (dispatches-ref n-ref)
                      (dispatches-cps 1)
                      (H H) (F F) (L L) (B B) (chunk-f chunk-f) (active-tgs launch-tgs)
                      (sram-bytes (* (+ H H chunk-f 8) 4))
                      (ref-us ref-us)
                      (cps-us cps-us)
                      (speedup (if (> cps-us 0.0) (/ ref-us cps-us) 0.0)))))))))))

;; ── 3. In-Process Ordered-Spine `0-ULP` E-Graph Live Device Crucible ────────

(def (evolve-cps-megakernel-on-device!
       (B : :fixnum := (fx* (crucible-active-gpu-cores) 2))
       (H : :fixnum := 256)
       (F : :fixnum := 512)
       (L : :fixnum := 8)
       (gpu-cores : :fixnum := (crucible-active-gpu-cores)))
  (let* ((t0         (crucible-now-us))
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
         (best-ast   (.@ best-node ast))
         (fused-ast? (let walk ((x best-ast))
                       (cond ((eq? x 'fused-rmsnorm-mma-ordered) #t)
                             ((pair? x) (or (walk (car x)) (walk (cdr x))))
                             (else #f))))
         ;; E-Graph extracted `best-node` drives candidate schedule frontier (fail-closed if unfused)
         (frontier   (if fused-ast?
                       '((2 . 4) (2 . 8) (2 . 16))
                       '()))
         (evals      (map (lambda (cfg)
                            (run-cps-megakernel-metal-eval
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
         (wall-ms    (/ (exact->inexact (max 1 (- (crucible-now-us) t0))) 1000.0)))
    (hash (ok?                 (and winner
                                     (> sat-merges 0)
                                     (= (length admitted) 2)
                                     (= (length rejected) 2)
                                     (= (length certified) (length frontier))))
          (egraph-admitted     admitted)
          (egraph-rejected     rejected)
          (egraph-merges       sat-merges)
          (extracted-cost      (.@ best-node cost))
          (extracted-ast       best-ast)
          (egraph-fused-plan?  fused-ast?)
          (candidates-tested   (length evals))
          (candidates-0ulp     (length certified))
          (winner              winner)
          (all-evals           evals)
          (evolve-wall-ms      wall-ms))))

(.def CpsEgraphSiliconCrucible.
  identity:               'kernel/tile-crucible/cps-egraph-silicon-crucible
  run-cps-megakernel:     run-cps-megakernel-metal-eval
  run-chunked-megakernel: run-chunked-cps-megakernel-metal-eval
  evolve-on-device!:      evolve-cps-megakernel-on-device!)
