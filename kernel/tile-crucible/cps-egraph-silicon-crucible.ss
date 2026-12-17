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

(import (only-in :clan/poo/object .def .o .@ force-object)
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
  +cps-q4-block-elems+
  +cps-canonical-ffn-tile-ir+
  +cps-egraph-default-proposals+
  +cps-fused-schedule-frontier+
  cps-normalize-n-warps
  cps-megakernel-sram-bytes
  cps-warmup-required?
  cps-psos-ready?
  cps-compute-speedup
  cps-pack-reference-ops!
  cps-validate-full-config
  cps-validate-chunked-config
  cps-egraph-saturate-and-extract
  cps-select-pareto-winner
  run-cps-megakernel-metal-eval
  run-chunked-cps-megakernel-metal-eval
  evolve-cps-megakernel-on-device!
  CpsEgraphSiliconCrucible.)

(def +cps-q4-block-elems+ 32)

(def +cps-canonical-ffn-tile-ir+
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

(def +cps-egraph-default-proposals+
  '(soa-coalesced-load
    fuse-rmsnorm-into-ordered-mma
    fp-reassociate-reduction
    unguarded-fma-contraction))

(def +cps-fused-schedule-frontier+
  '((2 . 4) (2 . 8) (2 . 16)))

(def (cps-normalize-n-warps (n-warps : :fixnum)) => :fixnum
  (cond ((fx>= n-warps 16) 16)
        ((fx>= n-warps 8) 8)
        (else 4)))

(def (cps-megakernel-sram-bytes (H : :fixnum) (F-or-chunk : :fixnum)) => :fixnum
  (fx* (fx+ (fx+ H H) (fx+ F-or-chunk 8)) 4))

(def (cps-warmup-required? (warmup-iters : :fixnum)) => :boolean
  (if (fx> warmup-iters 0) #t #f))

(def (cps-psos-ready? (p-rms : :fixnum) (p-gu : :fixnum) (p-down : :fixnum) (p-cps : :fixnum)) => :boolean
  (if (and (fx>= p-rms 0) (fx>= p-gu 0) (fx>= p-down 0) (fx>= p-cps 0)) #t #f))

(def (cps-compute-speedup ref-us cps-us)
  (if (and (real? ref-us) (finite? ref-us) (>= ref-us 0.0)
           (real? cps-us) (finite? cps-us) (> cps-us 0.0))
    (/ ref-us cps-us)
    0.0))

;; Shared pure Scheme 3*L reference command-buffer op packer (eliminates duplicated loops
;; across full & chunked megakernels and enables direct unit verification).
(def (cps-pack-reference-ops! ref-ops (L : :fixnum) (B : :fixnum) (H : :fixnum) (F : :fixnum)
                              eps-u32 (tgs : :fixnum) p-rms p-gu p-down
                              (b-gy-f : :fixnum) (b-gy-h : :fixnum) bufs) => :fixnum
  (let lp ((l 0))
    (if (fx< l L)
      (let ((imms (list B H F L eps-u32 tgs l))
            (base (fx* l 3)))
        (crucible-pack-cap-op! ref-ops base         p-rms  B      1 1 128 1 1 bufs imms)
        (crucible-pack-cap-op! ref-ops (fx+ base 1) p-gu   b-gy-f 1 1 128 1 1 bufs imms)
        (crucible-pack-cap-op! ref-ops (fx+ base 2) p-down b-gy-h 1 1 128 1 1 bufs imms)
        (lp (fx+ l 1)))
      (fx* l 3))))

(def (cps-validate-full-config B H F L gpu-cores k-resident n-warps warmup-iters measure-iters sram-budget)
  (cond
    ((not (and (fixnum? B) (fx> B 0)
               (fixnum? H) (fx> H 0)
               (fixnum? F) (fx> F 0)
               (fixnum? L) (fx> L 0)
               (fixnum? gpu-cores) (fx> gpu-cores 0)
               (fixnum? k-resident) (fx> k-resident 0)
               (fixnum? n-warps) (fx> n-warps 0)
               (fixnum? sram-budget) (fx> sram-budget 0)))
     'invalid-geometry)
    ((not (and (fixnum? warmup-iters) (fx>= warmup-iters 0)
               (fixnum? measure-iters) (fx> measure-iters 0)))
     'invalid-iterations)
    ((not (and (fx= (fxand H 31) 0)
               (fx= (fxand F 31) 0)))
     'invalid-q4-alignment)
    ((fx> (cps-megakernel-sram-bytes H F) sram-budget)
     'sram-budget-exceeded)
    (else #f)))

(def (cps-validate-chunked-config B H F L chunk-f n-warps iters active-tgs sram-budget)
  (cond
    ((not (and (fixnum? B) (fx> B 0)
               (fixnum? H) (fx> H 0)
               (fixnum? F) (fx> F 0)
               (fixnum? L) (fx> L 0)
               (fixnum? chunk-f) (fx> chunk-f 0)
               (fixnum? n-warps) (fx> n-warps 0)
               (fixnum? sram-budget) (fx> sram-budget 0)
               (or (not active-tgs) (and (fixnum? active-tgs) (fx> active-tgs 0)))))
     'invalid-geometry)
    ((not (and (fixnum? iters) (fx> iters 0)))
     'invalid-iterations)
    ((not (and (fx= (fxand H 31) 0)
               (fx= (fxand F 31) 0)
               (fx= (fxand chunk-f 31) 0)
               (fx<= chunk-f F)))
     'invalid-q4-alignment)
    ((fx> (cps-megakernel-sram-bytes H chunk-f) sram-budget)
     'sram-budget-exceeded)
    (else #f)))

(def (%ast-contains-fused-rmsnorm-mma? x) => :boolean
  (if (let walk ((node x))
        (cond ((eq? node 'fused-rmsnorm-mma-ordered) #t)
              ((pair? node) (or (walk (car node)) (walk (cdr node))))
              (else #f)))
    #t
    #f))

;; Single-pass ordered-spine 0-ULP E-Graph saturation, proposal partitioning,
;; and fail-closed frontier generation (pure Scheme, hardware-independent).
(def (cps-egraph-saturate-and-extract (proposals +cps-egraph-default-proposals+))
  (let* ((eg      (make-ordered-tile-egraph))
         (root-id (egraph-add-expr! eg +cps-canonical-ffn-tile-ir+)))
    (let lp ((ps proposals) (adm-rev '()) (rej-rev '()))
      (if (null? ps)
        (let* ((admitted   (reverse adm-rev))
               (rejected   (reverse rej-rev))
               (sat-merges (egraph-saturate-ordered-zero-ulp! eg))
               (best-node  (egraph-extract-best eg root-id))
               (best-ast   (.@ best-node ast))
               (fused-ast? (%ast-contains-fused-rmsnorm-mma? best-ast))
               (frontier   (if fused-ast? +cps-fused-schedule-frontier+ '())))
          (hash (egraph        eg)
                (root-id       root-id)
                (admitted      admitted)
                (rejected      rejected)
                (sat-merges    sat-merges)
                (best-node     best-node)
                (best-ast      best-ast)
                (best-cost     (.@ best-node cost))
                (fused-ast?    fused-ast?)
                (frontier      frontier)))
        (let* ((r (car ps))
               (p (egraph-propose-rewrite! eg r)))
          (if (.@ p admitted?)
            (lp (cdr ps) (cons (.@ p rule) adm-rev) rej-rev)
            (lp (cdr ps) adm-rev (cons (.@ p rule) rej-rev))))))))

;; Single-pass fail-closed Pareto winner selection: requires ok?, zero-ulp?,
;; and finite strictly positive cps-us (rejects 0.0 / negative / NaN timings).
(def (cps-select-pareto-winner evals)
  (let lp ((xs evals) (best #f) (best-us +inf.0) (n-cert 0))
    (if (null? xs)
      (cons best n-cert)
      (let* ((cur (car xs))
             (ok? (and (hash-table? cur)
                       (eq? (hash-ref cur 'ok? #f) #t)
                       (eq? (hash-ref cur 'zero-ulp? #f) #t)))
             (us  (and ok? (hash-ref cur 'cps-us #f)))
             (valid? (and ok? (real? us) (finite? us) (> us 0.0))))
        (if valid?
          (if (< us best-us)
            (lp (cdr xs) cur us (fx+ n-cert 1))
            (lp (cdr xs) best best-us (fx+ n-cert 1)))
          (lp (cdr xs) best best-us n-cert))))))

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
  (let* ((sram-budget (.@ KernelHardwareEnvelope. max-stage-sram-bytes))
         (cfg-err     (cps-validate-full-config
                        B H F L gpu-cores k-resident n-warps
                        warmup-iters measure-iters sram-budget)))
    (if cfg-err
      (hash (ok? #f) (reason cfg-err))
      (let* ((eg          (make-ordered-tile-egraph))
             (root-id     (egraph-add-expr! eg +cps-canonical-ffn-tile-ir+))
             (_sat        (egraph-saturate-ordered-zero-ulp! eg))
             (nw          (cps-normalize-n-warps n-warps))
             (tg-threads  (fx* nw 32))
             (active-tgs  (min B (fx* gpu-cores k-resident)))
             (cps-plan    (compile-egraph-to-cps-megakernel
                            eg root-id
                            gpu-cores k-resident active-tgs
                            #f #t 1 (fx* L 3) 900))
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
             (if (not (cps-psos-ready? p-rms p-gu p-down p-cps))
               (hash (ok? #f) (reason 'pso-compile-failed)
                     (psos (list p-rms p-gu p-down p-cps)))
               (with-crucible-buf-scope
                 (lambda ()
                   (let* ((rng      (make-atomic-box #x13572468))
                          (bh       (fx* B H))
                          (bf       (fx* B F))
                          (lh       (fx* L H))
                          (bh-bytes (fx* bh 4))
                          (bf-bytes (fx* bf 4))
                          (lh-bytes (fx* lh 4))
                          (x-in     (crucible-seed-f32-vec bh 0.5 rng))
                          (w-norm   (make-f32vector lh 1.0))
                          (w-gate   (crucible-seed-q4-0-weights-u8 (fx* L F) H 0.04 rng))
                          (w-up     (crucible-seed-q4-0-weights-u8 (fx* L F) H 0.04 rng))
                          (w-down   (crucible-seed-q4-0-weights-u8 lh F 0.04 rng))
                          (z-bh     (make-f32vector bh 0.0))
                          (z-bf     (make-f32vector bf 0.0))
                          (ctrl-n   (fx+ (fx* L 8) 4))
                          (ctrl-b   (fx* ctrl-n 4))
                          (z-ctrl   (make-u32vector ctrl-n 0))
                          (wg-bytes (u8vector-length w-gate))
                          (wu-bytes (u8vector-length w-up))
                          (wd-bytes (u8vector-length w-down))
                          (b-xa     (gpu-cap-buf-alloc! bh-bytes))
                          (b-xb     (gpu-cap-buf-alloc! bh-bytes))
                          (b-xn     (gpu-cap-buf-alloc! bh-bytes))
                          (b-hf     (gpu-cap-buf-alloc! bf-bytes))
                          (b-wn     (gpu-cap-buf-alloc! lh-bytes))
                          (b-wg     (gpu-cap-buf-alloc! wg-bytes))
                          (b-wu     (gpu-cap-buf-alloc! wu-bytes))
                          (b-wd     (gpu-cap-buf-alloc! wd-bytes))
                          (b-ctrl   (gpu-cap-buf-alloc! ctrl-b))
                          (bufs     (list b-xa b-xb b-xn b-hf b-wn b-wg b-wu b-wd b-ctrl))
                          (eps-u32  (crucible-f32->u32-bits 1e-5))
                          (ref-nops (fx* L 3))
                          (ref-ops  (make-u32vector (fx* ref-nops 32) 0))
                          (gy-f     (fxarithmetic-shift-right (fx+ F 3) 2))
                          (gy-h     (fxarithmetic-shift-right (fx+ H 3) 2))
                          (b-gy-f   (fx* B gy-f))
                          (b-gy-h   (fx* B gy-h))
                          (cps-ops  (make-u32vector 32 0))
                          (out-buf  (if (even? L) b-xa b-xb))
                          (ref-out  (make-f32vector bh 0.0))
                          (cps-out  (make-f32vector bh 0.0)))
                     (gpu-cap-buf-xfer! b-wn 0 w-norm lh-bytes 1)
                     (gpu-cap-buf-xfer! b-wg 0 w-gate wg-bytes 1)
                     (gpu-cap-buf-xfer! b-wu 0 w-up   wu-bytes 1)
                     (gpu-cap-buf-xfer! b-wd 0 w-down wd-bytes 1)
                     (cps-pack-reference-ops! ref-ops L B H F eps-u32 active-tgs p-rms p-gu p-down b-gy-f b-gy-h bufs)
                     (crucible-pack-cap-op! cps-ops 0 p-cps active-tgs 1 1 tg-threads 1 1
                                    bufs (list B H F L eps-u32 active-tgs 0))
                     ;; 1. Exact `0-ULP` parity run
                     (gpu-cap-buf-xfer! b-xa   0 x-in   bh-bytes 1)
                     (gpu-cap-buf-xfer! b-xb   0 z-bh   bh-bytes 1)
                     (gpu-cap-buf-xfer! b-xn   0 z-bh   bh-bytes 1)
                     (gpu-cap-buf-xfer! b-hf   0 z-bf   bf-bytes 1)
                     (gpu-cap-buf-xfer! b-ctrl 0 z-ctrl ctrl-b   1)
                     (gpu-cap-cb-dispatch-batch! ref-ops ref-nops 1)
                     (gpu-cap-buf-xfer! out-buf 0 ref-out bh-bytes 0)

                     (gpu-cap-buf-xfer! b-xa   0 x-in   bh-bytes 1)
                     (gpu-cap-buf-xfer! b-xb   0 z-bh   bh-bytes 1)
                     (gpu-cap-buf-xfer! b-xn   0 z-bh   bh-bytes 1)
                     (gpu-cap-buf-xfer! b-hf   0 z-bf   bf-bytes 1)
                     (gpu-cap-buf-xfer! b-ctrl 0 z-ctrl ctrl-b   1)
                     (gpu-cap-cb-dispatch-batch! cps-ops 1 1)
                     (gpu-cap-buf-xfer! out-buf 0 cps-out bh-bytes 0)

                     ;; 2. Timed wall-clock comparison
                     (when (cps-warmup-required? warmup-iters)
                       (gpu-cap-cb-dispatch-batch! ref-ops ref-nops warmup-iters)
                       (gpu-cap-cb-dispatch-batch! cps-ops 1        warmup-iters))
                     (let* ((ref-ns  (gpu-cap-cb-dispatch-batch! ref-ops ref-nops measure-iters))
                            (cps-ns  (gpu-cap-cb-dispatch-batch! cps-ops 1        measure-iters))
                            (denom   (* 1000.0 (exact->inexact measure-iters)))
                            (ref-us  (/ (exact->inexact ref-ns) denom))
                            (cps-us  (/ (exact->inexact cps-ns) denom))
                            (speedup (cps-compute-speedup ref-us cps-us))
                            (ref-h   (fnv64-f32vector ref-out bh))
                            (cps-h   (fnv64-f32vector cps-out bh))
                            (bit-eq? (f32-bit-equal? ref-out cps-out bh))
                            (finite? (crucible-f32-all-finite-nonzero? cps-out bh))
                            (max-d   (crucible-f32-max-abs-diff ref-out cps-out bh)))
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
                             (shape          (list B H F L)))))))))))))))

;; ── 2. Chunked SRAM-Tiled Large-Hidden CPS Persistent FFN Megakernel ────────

(def (run-chunked-cps-megakernel-metal-eval
       B: (B (fx* (crucible-active-gpu-cores) 2)) H: (H 2048) F: (F 2048) L: (L 2)
       chunk-f: (chunk-f 1024) n-warps: (n-warps 8) iters: (iters 3)
       active-tgs: (active-tgs #f))
  (let* ((sram-budget (.@ KernelHardwareEnvelope. max-stage-sram-bytes))
         (cfg-err     (cps-validate-chunked-config
                        B H F L chunk-f n-warps iters active-tgs sram-budget)))
    (cond
      (cfg-err
       (hash (ok? #f) (reason cfg-err)))
      ((not (gpu-cap-healthy?))
       (hash (ok? #f) (reason 'metal-device-unavailable)))
      (else
       (let* ((nw         (cps-normalize-n-warps n-warps))
              (launch-tgs (min B (or active-tgs (fx* (crucible-active-gpu-cores) 2))))
              (msl-src    (emit-chunked-cps-ffn-megakernel-msl
                            nw h-cap: H chunk-f: chunk-f sram-budget: sram-budget))
              (p-rms      (gpu-cap-compile-pso! msl-src "kont_chunk_ref_rmsnorm"))
              (p-gu       (gpu-cap-compile-pso! msl-src "kont_chunk_ref_gate_up_swiglu"))
              (p-down     (gpu-cap-compile-pso! msl-src "kont_chunk_ref_down_residual"))
              (p-cps      (gpu-cap-compile-pso! msl-src "kont_cps_chunked_ffn_megakernel")))
         (if (not (cps-psos-ready? p-rms p-gu p-down p-cps))
           (hash (ok? #f) (reason 'pso-compile-failed))
           (with-crucible-buf-scope
             (lambda ()
               (let* ((rng      (make-atomic-box #x778899AA))
                      (bh       (fx* B H))
                      (bf       (fx* B F))
                      (lh       (fx* L H))
                      (bh-bytes (fx* bh 4))
                      (bf-bytes (fx* bf 4))
                      (lh-bytes (fx* lh 4))
                      (x0       (crucible-seed-f32-vec bh 0.25 rng))
                      (wn       (crucible-seed-f32-vec lh 1.0 rng))
                      (wg       (crucible-seed-q4-0-weights-u8 (fx* L F) H 0.04 rng))
                      (wu       (crucible-seed-q4-0-weights-u8 (fx* L F) H 0.04 rng))
                      (wd       (crucible-seed-q4-0-weights-u8 lh F 0.04 rng))
                      (z-bh     (make-f32vector bh 0.0))
                      (z-bf     (make-f32vector bf 0.0))
                      (z-ctrl   (make-u32vector 16 0))
                      (eps-u32  (crucible-f32->u32-bits 1.0e-5))
                      (wg-bytes (u8vector-length wg))
                      (wu-bytes (u8vector-length wu))
                      (wd-bytes (u8vector-length wd))
                      (b-xa-r   (gpu-cap-buf-alloc! bh-bytes))
                      (b-xb-r   (gpu-cap-buf-alloc! bh-bytes))
                      (b-xn     (gpu-cap-buf-alloc! bh-bytes))
                      (b-h      (gpu-cap-buf-alloc! bf-bytes))
                      (b-xa-c   (gpu-cap-buf-alloc! bh-bytes))
                      (b-xb-c   (gpu-cap-buf-alloc! bh-bytes))
                      (b-wn     (gpu-cap-buf-alloc! lh-bytes))
                      (b-wg     (gpu-cap-buf-alloc! wg-bytes))
                      (b-wu     (gpu-cap-buf-alloc! wu-bytes))
                      (b-wd     (gpu-cap-buf-alloc! wd-bytes))
                      (b-ctrl   (gpu-cap-buf-alloc! 64))
                      (n-ref    (fx* 3 L))
                      (ops-ref  (make-u32vector (fx* n-ref 32) 0))
                      (ops-cps  (make-u32vector 32 0))
                      (fg-tot   (fx* B (fxarithmetic-shift-right F 2)))
                      (dg-tot   (fx* B (fxarithmetic-shift-right H 2)))
                      (bufs-r   (list b-xa-r b-xb-r b-xn b-h b-wn b-wg b-wu b-wd b-ctrl))
                      (bufs-c   (list b-xa-c b-xb-c b-xn b-h b-wn b-wg b-wu b-wd b-ctrl))
                      (out-r    (make-f32vector bh 0.0))
                      (out-c    (make-f32vector bh 0.0))
                      (b-fin-r  (if (even? L) b-xa-r b-xb-r))
                      (b-fin-c  (if (even? L) b-xa-c b-xb-c)))
                 (gpu-cap-buf-xfer! b-xa-r 0 x0 bh-bytes 1)
                 (gpu-cap-buf-xfer! b-xb-r 0 z-bh bh-bytes 1)
                 (gpu-cap-buf-xfer! b-xa-c 0 x0 bh-bytes 1)
                 (gpu-cap-buf-xfer! b-xb-c 0 z-bh bh-bytes 1)
                 (gpu-cap-buf-xfer! b-xn   0 z-bh bh-bytes 1)
                 (gpu-cap-buf-xfer! b-h    0 z-bf bf-bytes 1)
                 (gpu-cap-buf-xfer! b-wn   0 wn lh-bytes 1)
                 (gpu-cap-buf-xfer! b-wg   0 wg wg-bytes 1)
                 (gpu-cap-buf-xfer! b-wu   0 wu wu-bytes 1)
                 (gpu-cap-buf-xfer! b-wd   0 wd wd-bytes 1)
                 (gpu-cap-buf-xfer! b-ctrl 0 z-ctrl 64 1)
                 (cps-pack-reference-ops! ops-ref L B H F eps-u32 B p-rms p-gu p-down fg-tot dg-tot bufs-r)
                 (crucible-pack-cap-op! ops-cps 0 p-cps launch-tgs 1 1 (fx* nw 32) 1 1 bufs-c (list B H F L eps-u32 launch-tgs 0))
                 ;; Single-shot 0-ULP bit parity check
                 (gpu-cap-cb-dispatch-batch! ops-ref n-ref 1)
                 (gpu-cap-cb-dispatch-batch! ops-cps 1 1)
                 (gpu-cap-buf-xfer! b-fin-r 0 out-r bh-bytes 0)
                 (gpu-cap-buf-xfer! b-fin-c 0 out-c bh-bytes 0)
                 ;; Timed comparison
                 (gpu-cap-buf-xfer! b-xa-r 0 x0 bh-bytes 1)
                 (gpu-cap-buf-xfer! b-xa-c 0 x0 bh-bytes 1)
                 (let* ((ref-ns  (gpu-cap-cb-dispatch-batch! ops-ref n-ref iters))
                        (cps-ns  (gpu-cap-cb-dispatch-batch! ops-cps 1 iters))
                        (denom   (* 1000.0 (exact->inexact iters)))
                        (ref-us  (/ (exact->inexact ref-ns) denom))
                        (cps-us  (/ (exact->inexact cps-ns) denom))
                        (bit-eq? (f32-bit-equal? out-r out-c bh))
                        (max-d   (crucible-f32-max-abs-diff out-r out-c bh))
                        (fn-ok?  (crucible-f32-all-finite-nonzero? out-c bh)))
                   (hash (ok? (and bit-eq? fn-ok?))
                         (zero-ulp? bit-eq?)
                         (max-diff max-d)
                         (dispatches-ref n-ref)
                         (dispatches-cps 1)
                         (H H) (F F) (L L) (B B) (chunk-f chunk-f) (n-warps nw) (active-tgs launch-tgs)
                         (sram-bytes (cps-megakernel-sram-bytes H chunk-f))
                         (ref-us ref-us)
                         (cps-us cps-us)
                         (speedup (cps-compute-speedup ref-us cps-us)))))))))))))

;; ── 3. In-Process Ordered-Spine `0-ULP` E-Graph Live Device Crucible ────────

(def (evolve-cps-megakernel-on-device!
       (B : :fixnum := (fx* (crucible-active-gpu-cores) 2))
       (H : :fixnum := 256)
       (F : :fixnum := 512)
       (L : :fixnum := 8)
       (gpu-cores : :fixnum := (crucible-active-gpu-cores)))
  (let* ((sram-budget (.@ KernelHardwareEnvelope. max-stage-sram-bytes))
         (cfg-err     (cps-validate-full-config
                        B H F L gpu-cores 2 8 3 16 sram-budget)))
    (if cfg-err
      (hash (ok? #f) (reason cfg-err))
      (let* ((t0         (crucible-now-us))
             (sat        (cps-egraph-saturate-and-extract +cps-egraph-default-proposals+))
             (admitted   (hash-ref sat 'admitted '()))
             (rejected   (hash-ref sat 'rejected '()))
             (sat-merges (hash-ref sat 'sat-merges 0))
             (best-ast   (hash-ref sat 'best-ast #f))
             (best-cost  (hash-ref sat 'best-cost 0))
             (fused-ast? (hash-ref sat 'fused-ast? #f))
             (frontier   (hash-ref sat 'frontier '()))
             (evals      (map (lambda (cfg)
                                (run-cps-megakernel-metal-eval
                                  B H F L gpu-cores (car cfg) (cdr cfg) 3 16))
                              frontier))
             (sel        (cps-select-pareto-winner evals))
             (winner     (car sel))
             (n-cert     (cdr sel))
             (wall-ms    (/ (exact->inexact (max 1 (- (crucible-now-us) t0))) 1000.0)))
        (hash (ok?                 (and winner
                                         (> sat-merges 0)
                                         (= (length admitted) 2)
                                         (= (length rejected) 2)
                                         (= n-cert (length frontier))))
              (egraph-admitted     admitted)
              (egraph-rejected     rejected)
              (egraph-merges       sat-merges)
              (extracted-cost      best-cost)
              (extracted-ast       best-ast)
              (egraph-fused-plan?  fused-ast?)
              (candidates-tested   (length evals))
              (candidates-0ulp     n-cert)
              (winner              winner)
              (all-evals           evals)
              (evolve-wall-ms      wall-ms))))))

(.def CpsEgraphSiliconCrucible.
  identity:               'kernel/tile-crucible/cps-egraph-silicon-crucible
  normalize-n-warps:      cps-normalize-n-warps
  sram-bytes:             cps-megakernel-sram-bytes
  validate-full-config:   cps-validate-full-config
  validate-chunked-config: cps-validate-chunked-config
  saturate-and-extract:   cps-egraph-saturate-and-extract
  select-pareto-winner:   cps-select-pareto-winner
  run-cps-megakernel:     run-cps-megakernel-metal-eval
  run-chunked-megakernel: run-chunked-cps-megakernel-metal-eval
  evolve-on-device!:      evolve-cps-megakernel-on-device!)

(force-object CpsEgraphSiliconCrucible.)
