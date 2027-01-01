;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 ABBA, Formal Refutation Witness (`[RED-NEG]`),
;;; Step-0 Single-CB Fusion, Generation-Checked `O(1)` CLOS-MOP Coherence, and
;;; Vyzo `26.02` Modularization PBT Suite
;;; (`t/yanxu/Runtime/leanpoo-watermark-lifecycle-step0-1cb-clos-cache-and-vyzo-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .call)
        (only-in :clan/poo/mop .defmethod prototype clos-find-generic-function clos-generic-generation)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/wavefront-dispatch-mop
        :tao3k/kontinuum/runtime/wavefront/banked-gdn-pool
        :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/types
        :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/objects
        :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/types
        :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/func
        :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/objects
        :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
        :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind-ops
        :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab-core
        :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab-helpers
        :tao3k/kontinuum/runtime/residency/serving-convergence-coordinator
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/runtime/residency/dual-track-orchestrator
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter)

(export leanpoo-watermark-lifecycle-step0-1cb-clos-cache-and-vyzo-pbt-test)

(def (now-us) => :flonum
  (fl* 1000000.0 (:- (exact->inexact (host-clock-now-s)) :flonum)))

(def (raises-error? thunk) => :boolean
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (%run-legacy-two-cb-step0! (ctx : latent-depth-loop-gpu-ctx) (x-buf-id : :fixnum)
                                (live-h-mbits : :fixnum))
  (using (c ctx :- latent-depth-loop-gpu-ctx)
    (let ((tape c.tape-u8))
      ;; CB 0: tap + RMS norm
      (pack-gpu-dispatch-256b!
        tape 0 +dev-disp-tg+ c.pso-tap 1 1 1 128 1 1
        (list (list 0 (bitwise-ior +dev-buf-device+ x-buf-id))
              (list 1 (bitwise-ior +dev-buf-device+ c.b-tap-ring))
              (list 2 (bitwise-ior +dev-buf-device+ c.b-metrics)))
        (list (list 3 c.hidden-dim) (list 4 c.tap-dim) (list 5 0)))
      (let* ((tk0 (gpu-prog-submit-tape! c.prog tape 1))
             (_w0 (when (fx>= tk0 0) (gpu-prog-wait-ticket! c.prog tk0))))
        (gpu-prog-release-tickets! c.prog)
        (gpu-prog-read-f32! c.prog c.b-metrics 0 c.metrics-f32 4))
      (let* ((rms0 (f32vector-ref c.metrics-f32 0))
             (anc0 (if (fl> rms0 0.0) rms0 1.0)))
        ;; CB 1: bellman gate using host-captured anchor
        (latent-depth-pack-bellman-u32!
          c.bellman-u32 0 c.max-steps live-h-mbits c.calm-floor-mbits 100 12 3 2 8)
        (gpu-prog-write-u32! c.prog c.b-bellman 0 c.bellman-u32 9)
        (pack-gpu-dispatch-256b!
          tape 0 +dev-disp-tg+ c.pso-gate 1 1 1 32 1 1
          (list (list 0 (bitwise-ior +dev-buf-device+ c.b-metrics))
                (list 1 (bitwise-ior +dev-buf-device+ c.b-bellman))
                (list 2 (bitwise-ior +dev-buf-device+ c.b-verdict))
                (list 3 (bitwise-ior +dev-buf-device+ c.b-indir)))
          (list (list 4 (f32->u32-bits anc0))
                (list 5 (f32->u32-bits c.max-drift-ratio))
                (list 6 (f32->u32-bits c.cycle-eps-sq))
                (list 7 (if c.trained-adapter? 1 0))))
        (let* ((tk1 (gpu-prog-submit-tape! c.prog tape 1))
               (_w1 (when (fx>= tk1 0) (gpu-prog-wait-ticket! c.prog tk1))))
          (gpu-prog-release-tickets! c.prog)
          (gpu-prog-read-u32! c.prog c.b-verdict 0 c.verdict-u32 1)
          (gpu-prog-read-u32! c.prog c.b-indir   0 c.indir-u32   3))
        (values rms0 anc0 (u32vector-ref c.verdict-u32 0) (u32vector-ref c.indir-u32 0))))))

(def leanpoo-watermark-lifecycle-step0-1cb-clos-cache-and-vyzo-pbt-test
  (test-suite "LeanPoo Watermark, GPU Lifecycle, Step-0 1-CB, O(1) CLOS Cache & Vyzo 26.02 PBT"

    ;; -----------------------------------------------------------------------
    ;; Gate 1: Async Ticket Watermark Monitor & Non-Quiescent Release Vetoes
    ;; -----------------------------------------------------------------------
    (test-case "async-watermark-quiescent-monitor-and-live-metal-stress"
      (reset-wavefront-dispatch-mop-stats!)
      ;; Executable monitor witness mirroring `async_watermark_monitor_preserves_quiescence_and_bound`:
      (let* ((cap 2)
             (admits? (lambda (st ev)
                        (let ((inf (vector-ref st 0)) (unr (vector-ref st 1)))
                          (case ev
                            ((release) (fx= inf 0))
                            ((submit)  (fx< unr cap))
                            (else      #t)))))
             (step-fn (lambda (st ev)
                        (let ((inf (vector-ref st 0)) (unr (vector-ref st 1))
                              (uaf (vector-ref st 2)) (ovf (vector-ref st 3)))
                          (case ev
                            ((submit)  (vector 1 (fx+ unr 1) uaf (or ovf (fx> (fx+ unr 1) cap))))
                            ((wait)    (if (fx= inf 0) #f (vector 0 unr uaf ovf)))
                            ((release) (if (fx> inf 0) (vector inf 0 #t ovf) (vector 0 0 uaf ovf)))
                            (else      #f)))))
             ;; Adversarial stream tries premature release while in-flight AND 4x submits without release
             (stream '(submit release submit submit wait release submit release wait release)))
        (let-values (((fin acc rej)
                      (wavefront-monitor-enforce-trace admits? step-fn (vector 0 0 #f #f) stream)))
          (check (vector-ref fin 2) => #f)
          (check (vector-ref fin 3) => #f)
          (check (<= (vector-ref fin 1) cap) => #t)
          (check (> (length rej) 0) => #t)))
      ;; Adversarial [RED-NEG] non-quiescent release vetoes
      (check (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 1) => #f)
      (check (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 2) => #f)
      (check (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0) => #t)
      ;; Live Metal 3 stress: 160 async cycles bounded by `QuiescentWatermarkWavePolicy.`
      (let* ((prog (gpu-prog-create #f 128))
             (ctx  (latent-depth-loop-attach! prog 128 tap-dim: 32 max-steps: 4))
             (bx   (gpu-prog-alloc-buf! prog (fx* 128 4) 0))
             (xv   (make-f32vector 128 1.25))
             (unr  0)
             (rel-events 0))
        (dynamic-wind void
          (lambda ()
            (gpu-prog-write-f32! prog bx 0 xv 128)
            (let ((tape (latent-depth-loop-gpu-ctx-tape-u8 ctx))
                  (pt   (latent-depth-loop-gpu-ctx-pso-tap ctx))
                  (btap (latent-depth-loop-gpu-ctx-b-tap-ring ctx))
                  (bmet (latent-depth-loop-gpu-ctx-b-metrics ctx)))
              (pack-gpu-dispatch-256b!
                tape 0 +dev-disp-tg+ pt 1 1 1 128 1 1
                (list (list 0 (bitwise-ior +dev-buf-device+ bx))
                      (list 1 (bitwise-ior +dev-buf-device+ btap))
                      (list 2 (bitwise-ior +dev-buf-device+ bmet)))
                (list (list 3 128) (list 4 32) (list 5 0)))
              (let lp ((i 0) (inf -1))
                (if (fx>= i 160)
                  (begin
                    (when (fx>= inf 0) (check (gpu-prog-wait-ticket! prog inf) => 0))
                    (when (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0)
                      (gpu-prog-release-tickets! prog)
                      (set! rel-events (fx+ rel-events 1))))
                  (begin
                    (when (wavefront-watermark-quiesce-needed?/fast QuiescentWatermarkWavePolicy. unr)
                      (when (fx>= inf 0) (check (gpu-prog-wait-ticket! prog inf) => 0))
                      (set! inf -1)
                      (check (wavefront-quiescent-ticket-release?/fast DeviceTicketWavePolicy. 0) => #t)
                      (gpu-prog-release-tickets! prog)
                      (set! unr 0)
                      (set! rel-events (fx+ rel-events 1)))
                    (let ((tk (gpu-prog-submit-tape! prog tape 1)))
                      (check (fx>= tk 0) => #t)
                      (set! unr (fx+ unr 1))
                      (when (fx>= inf 0) (check (gpu-prog-wait-ticket! prog inf) => 0))
                      (lp (fx+ i 1) tk)))))))
          (lambda ()
            (gpu-prog-free-buf! prog bx)
            (latent-depth-loop-close! ctx)
            (gpu-prog-close! prog)))
        (let ((st (wavefront-dispatch-mop-stats)))
          (check (fx>= rel-events 3) => #t)
          (check (fx>= (cdr (assq 'watermark-quiesces st)) 2) => #t)
          (check (fx>= (cdr (assq 'non-quiescent-vetoes st)) 2) => #t)
          (displayln "G1_ASYNC_WATERMARK_METAL3: cycles=160 rel-events=" rel-events
                     " wm-quiesces=" (cdr (assq 'watermark-quiesces st))
                     " non-q-vetoes=" (cdr (assq 'non-quiescent-vetoes st))))))

    ;; -----------------------------------------------------------------------
    ;; Gate 2: GPU Cone Overwrite Leak Closure & Post-Close Fail-Closed Safety
    ;; -----------------------------------------------------------------------
    (test-case "gpu-cone-overwrite-zero-leak-and-post-close-fail-closed"
      (reset-wavefront-dispatch-mop-stats!)
      (let* ((prog (gpu-prog-create #f 128))
             (mf   (quaternary-gpu-manifold-create prog))
             (dim  64)
             (rk   2)
             (u    (make-f32vector (fx* dim rk) 0.5))
             (v    (make-f32vector (fx* dim rk) 0.25))
             (yb   (make-f32vector dim 1.0))
             (xin  (make-f32vector dim 2.0)))
        (dynamic-wind void
          (lambda ()
            ;; Re-fork the SAME cone-id=7 32 times: abort-before-overwrite must free all 31 prior cones!
            (let ((last-cone #f))
              (do ((i 0 (fx+ i 1))) ((fx>= i 32))
                (set! last-cone (quaternary-gpu-fork-cone! mf 7 dim rk)))
              (let ((st (quaternary-gpu-manifold-stats mf)))
                (check (cdr (assq 'cones-aborted st)) => 31))
              ;; Verify live LoRA-WY GPU execution on final cone is exact
              (quaternary-gpu-stage-cone! mf last-cone u v 5)
              (let-values (((yout _ms) (quaternary-gpu-apply-lora-wy! mf last-cone yb xin)))
                ;; Each rank dot = sum_{j=0..63} (0.25 * 2.0) = 32.0; 2 ranks * 0.5 * 32.0 = 32.0; + 1.0 = 33.0
                (check (fl< (flabs (fl- (f32vector-ref yout 0) 33.0)) 1.0e-4) => #t)
                (check (fl< (flabs (fl- (f32vector-ref yout 63) 33.0)) 1.0e-4) => #t)))
            ;; Close manifold (twice for idempotence) and assert [RED-NEG] fail-closed rejection
            (quaternary-gpu-manifold-close! mf)
            (quaternary-gpu-manifold-close! mf)
            (check (cdr (assq 'cones-aborted (quaternary-gpu-manifold-stats mf))) => 32)
            (check (raises-error? (lambda () (quaternary-gpu-fork-cone! mf 9 dim rk))) => #t)
            (check (raises-error?
                     (lambda ()
                       (quaternary-gpu-sgpt-eval-gate!
                         mf (make-f32vector 16 1.0) (make-f32vector 16 0.0) (make-f32vector 16 1.0)
                         (make-u32vector 1 0) (make-u32vector 1 0) 1 16 0 1 1 0 0.5 4)))
                   => #t)
            ;; Verify latent-depth-loop-gpu-ctx also fails closed after close!
            (let* ((ctx (latent-depth-loop-attach! prog 64 tap-dim: 16 max-steps: 3))
                   (bx  (gpu-prog-alloc-buf! prog (fx* 64 4) 0)))
              (gpu-prog-write-f32! prog bx 0 (make-f32vector 64 1.0) 64)
              (latent-depth-loop-close! ctx)
              (check (raises-error? (lambda () (latent-depth-loop-step-gpu! ctx bx 1600))) => #t)
              (check (raises-error?
                       (lambda ()
                         (vocab-quotient-demon-gpu-eval!
                           ctx (make-f32vector 64 0.1) (make-f32vector 64 0.1)
                           (make-u32vector 1 0) (make-f32vector 64 0.1) (make-f32vector 1 0.1) 64 1 1)))
                     => #t)
              (gpu-prog-free-buf! prog bx))
            (let ((st (wavefront-dispatch-mop-stats)))
              (check (fx>= (cdr (assq 'lifecycle-vetoes st)) 4) => #t)
              (displayln "G2_GPU_LIFECYCLE_METAL3: re-forks=32 cones-aborted=32 lifecycle-vetoes="
                         (cdr (assq 'lifecycle-vetoes st)))))
          (lambda ()
            (quaternary-gpu-manifold-close! mf)
            (gpu-prog-close! prog)))))

    ;; -----------------------------------------------------------------------
    ;; Gate 3: Step-0 2-CB -> 1-CB Live Apple Silicon Metal 3 ABBA & 0-ULP Parity
    ;; -----------------------------------------------------------------------
    (test-case "step0-latent-loop-1cb-vs-2cb-live-metal-abba-and-zero-ulp"
      (let* ((prog (gpu-prog-create #f 128))
             (ctx  (latent-depth-loop-attach! prog 256 tap-dim: 32 max-steps: 4))
             (bx   (gpu-prog-alloc-buf! prog (fx* 256 4) 0))
             (bz   (gpu-prog-alloc-buf! prog (fx* 256 4) 0))
             (xv   (make-f32vector 256 0.0))
             (zv   (make-f32vector 256 0.0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 256))
          (f32vector-set! xv i (fl* 0.125 (exact->inexact (fx+ 1 (fxmodulo i 17))))))
        (dynamic-wind void
          (lambda ()
            (gpu-prog-write-f32! prog bx 0 xv 256)
            (gpu-prog-write-f32! prog bz 0 zv 256)
            ;; 0-ULP bitwise parity check on normal (rms > 0) AND zero-vector (rms == 0 -> sphere-fallback)
            (let-values (((r2 a2 v2 i2) (%run-legacy-two-cb-step0! ctx bx 1600)))
              (latent-depth-loop-reset! ctx)
              (let ((rec1 (latent-depth-loop-step-gpu! ctx bx 1600)))
                (check (f32->u32-bits (latent-depth-loop-receipt-rms-cur rec1)) => (f32->u32-bits r2))
                (check (f32->u32-bits (latent-depth-loop-receipt-rms-anchor rec1)) => (f32->u32-bits a2))
                (check (latent-depth-loop-receipt-final-verdict-code rec1) => v2)
                (check (latent-depth-loop-receipt-indir-continue rec1) => i2)))
            (let-values (((r2z a2z v2z i2z) (%run-legacy-two-cb-step0! ctx bz 1600)))
              (latent-depth-loop-reset! ctx)
              (let ((rec1z (latent-depth-loop-step-gpu! ctx bz 1600)))
                (check v2z => +latent-verdict-sphere-fallback+)
                (check (f32->u32-bits (latent-depth-loop-receipt-rms-cur rec1z)) => (f32->u32-bits r2z))
                (check (f32->u32-bits (latent-depth-loop-receipt-rms-anchor rec1z)) => (f32->u32-bits a2z))
                (check (latent-depth-loop-receipt-final-verdict-code rec1z) => v2z)
                (check (latent-depth-loop-receipt-indir-continue rec1z) => i2z)))
            ;; Warmup + ABBA interleaved benchmark (40 step-0 resets per arm)
            (do ((w 0 (fx+ w 1))) ((fx>= w 6))
              (%run-legacy-two-cb-step0! ctx bx 1600)
              (latent-depth-loop-reset! ctx)
              (latent-depth-loop-step-gpu! ctx bx 1600))
            (let* ((iters 40)
                   (run-2cb (lambda ()
                              (let ((t0 (now-us)))
                                (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                                  (%run-legacy-two-cb-step0! ctx bx 1600))
                                (fl- (now-us) t0))))
                   (run-1cb (lambda ()
                              (let ((t0 (now-us)))
                                (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                                  (latent-depth-loop-reset! ctx)
                                  (latent-depth-loop-step-gpu! ctx bx 1600))
                                (fl- (now-us) t0))))
                   (a1 (run-2cb))
                   (b1 (run-1cb))
                   (b2 (run-1cb))
                   (a2 (run-2cb))
                   (tot-2cb (fl+ a1 a2))
                   (tot-1cb (fl+ b1 b2))
                   (speedup (fl/ tot-2cb (flmax 1.0 tot-1cb))))
              (displayln "G3_STEP0_1CB_ABBA: 2cb_us=" (inexact->exact (round tot-2cb))
                         " 1cb_us=" (inexact->exact (round tot-1cb))
                         " speedup=" speedup "x 0-ULP=OK")
              (check (fl>= speedup 1.25) => #t)))
          (lambda ()
            (gpu-prog-free-buf! prog bx)
            (gpu-prog-free-buf! prog bz)
            (latent-depth-loop-close! ctx)
            (gpu-prog-close! prog)))))

    ;; -----------------------------------------------------------------------
    ;; Gate 4: Generation-Checked O(1) CLOS-MOP ABBA & Dynamic :around Coherence
    ;; -----------------------------------------------------------------------
    (test-case "clos-generation-checked-o1-abba-and-dynamic-around-coherence"
      (let* ((scc (make-serving-convergence-coordinator))
             (whg (make-wave-horizon-governor))
             (dto (make-dual-track-headroom-orchestrator))
             (wra (make-wave-residency-arbiter))
             (iters 10))
        ;; Exact parity across all 4 residency governors before measuring ABBA
        (check (classify-serving-convergence-lane/fast ServingConvergencePolicy. #f #f #f #t 100 #t)
               => (classify-serving-convergence-lane ServingConvergencePolicy. #f #f #f #t 100 #t))
        (check (classify-wave-horizon-mode/fast WaveHorizonPolicy. #f #t #f 0)
               => (classify-wave-horizon-mode WaveHorizonPolicy. #f #t #f 0))
        (check (classify-dual-track-dispatch/fast DualTrackOrchestratorPolicy. #t #f #t #f)
               => (classify-dual-track-dispatch DualTrackOrchestratorPolicy. #t #f #t #f))
        (check (classify-wave-residency-mode/fast WaveArbiterPolicy. #f #t #t #f 0)
               => (classify-wave-residency-mode WaveArbiterPolicy. #f #t #t #f 0))
        ;; ABBA latency: uncached CLOS reflection vs generation-checked O(1) fast path
        (let* ((run-slow (lambda ()
                           (let ((t0 (now-us)))
                             (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                               (classify-serving-convergence-lane ServingConvergencePolicy. #f #f #f #t 100 #t)
                               (classify-wave-horizon-mode WaveHorizonPolicy. #f #t #f 0)
                               (classify-dual-track-dispatch DualTrackOrchestratorPolicy. #t #f #t #f)
                               (classify-wave-residency-mode WaveArbiterPolicy. #f #t #t #f 0))
                             (fl- (now-us) t0))))
               (run-fast (lambda ()
                           (let ((t0 (now-us)))
                             (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                               (classify-serving-convergence-lane/fast ServingConvergencePolicy. #f #f #f #t 100 #t)
                               (classify-wave-horizon-mode/fast WaveHorizonPolicy. #f #t #f 0)
                               (classify-dual-track-dispatch/fast DualTrackOrchestratorPolicy. #t #f #t #f)
                               (classify-wave-residency-mode/fast WaveArbiterPolicy. #f #t #t #f 0))
                             (fl- (now-us) t0))))
               (a1 (run-slow)) (b1 (run-fast)) (b2 (run-fast)) (a2 (run-slow))
               (slow-us (fl+ a1 a2))
               (fast-us (flmax 1.0 (fl+ b1 b2)))
               (speedup (fl/ slow-us fast-us)))
          (displayln "G4_CLOS_GEN_O1_ABBA: slow_us=" (inexact->exact (round slow-us))
                     " fast_us=" (inexact->exact (round fast-us))
                     " speedup=" speedup "x")
          (check (fl>= speedup 50.0) => #t))
        ;; Verify coordinator/governor prototype methods use the fast path cleanly
        (check (.call scc .classify-lane #f #f #f #t 100 #t) => 'shadow-dram-preserved-resume)
        (check (.call whg classify-mode #f #t #f 0) => 'full-adaptive-spec-wave)
        (check (dual-track-dispatch-plan-tier (.call dto .plan-dispatch 'track-a #t #f #t #f))
               => 'co-resident-dual-track)
        (check (.call wra classify #f #t #t #f 0) => 'hardware-adaptive-paced-wave)
        ;; [RED-NEG] Dynamic CLOS `:around` override MUST invalidate fast-path via `clos-generic-generation`!
        (let* ((pool (create-banked-gdn-pool))
               (fake-prog (vector 'prog))
               (fake-bank (vector 4 #f #f #f #f '() 4096))
               (gf-gdn gdn-pool-admissible-reuse?$clos-generic)
               (gen-before (clos-generic-generation gf-gdn))
               (veto-active? #f))
          (banked-gdn-pool-acquire! pool fake-prog 4 (lambda (_p _k) fake-bank) (lambda (_p _b) (void)))
          (check (banked-gdn-pool-admissible-reuse? pool fake-prog 4) => #t)
          (.defmethod (gdn-pool-admissible-reuse? (pol (prototype BankedGdnPool.)) p prog req-k)
            (qualifier around)
            (if veto-active? #f (call-next-method)))
          (check (fx> (clos-generic-generation gf-gdn) gen-before) => #t)
          (set! veto-active? #t)
          ;; Unversioned fast-path would wrongly return #t; generation-checked path MUST honor :around veto!
          (check (banked-gdn-pool-admissible-reuse? pool fake-prog 4) => #f)
          (set! veto-active? #f)
          (check (banked-gdn-pool-admissible-reuse? pool fake-prog 4) => #t)
          ;; Same dynamic `:around` coherence check on `classify-serving-convergence-lane/fast`
          (let* ((gf-scc (clos-find-generic-function 'classify-serving-convergence-lane))
                 (g0     (clos-generic-generation gf-scc))
                 (force-deny? #f))
            (.defmethod (classify-serving-convergence-lane
                          (pol (prototype ServingConvergencePolicy.))
                          z b g s d p)
              (qualifier around)
              (if force-deny? 'fail-closed-pressure-deny (call-next-method)))
            (check (fx> (clos-generic-generation gf-scc) g0) => #t)
            (set! force-deny? #t)
            (check (classify-serving-convergence-lane/fast ServingConvergencePolicy. #f #f #f #t 100 #t)
                   => 'fail-closed-pressure-deny)
            (set! force-deny? #f)
            (check (classify-serving-convergence-lane/fast ServingConvergencePolicy. #f #f #f #t 100 #t)
                   => 'shadow-dram-preserved-resume)))))

    ;; -----------------------------------------------------------------------
    ;; Gate 5: Vyzo 26.02 Modularization Export & Helper Parity
    ;; -----------------------------------------------------------------------
    (test-case "vyzo-split-ind-ops-and-lumi-helpers-parity"
      (check (split-ind-plan-admit-floor #t 40000) => 40000)
      (check (split-ind-plan-admit-floor #f 40000) => 20000)
      (check (split-ind-suffix-slice-nd 5 20) => 16)
      (check (split-ind-suffix-slice-nd 0 20) => 0)
      (check (split-ind-plan-resume-admissible? #t #t #f 3 2 4 20 2 8) => #t)
      (check (split-ind-plan-resume-admissible? #t #t #f 3 3 4 20 2 8) => #f)
      (check (split-ind-full-1cb-batch-admissible? 4 32768 96 128 0) => #t)
      (check (split-ind-short-prompt-gg-admissible? 16 0 64 40 32768 #t #t 0) => #t)
      (check (%q2-ceil-div 100 32) => 4)
      (check (%q2-src-stride-matches? 2 128 4 72) => #t)
      (check (%q2-src-stride-matches? 2 128 4 70) => #f)
      (let ((tag (vector 'lumi-test-slab)))
        (%lumi-dag-telemetry-record! tag 3)
        (%lumi-dag-telemetry-record! tag 5)
        (let-values (((cnt bars) (%lumi-dag-telemetry-ref tag)))
          (check cnt => 2)
          (check bars => 8))
        (%lumi-dag-telemetry-delete! tag)
        (let-values (((cnt bars) (%lumi-dag-telemetry-ref tag)))
          (check cnt => 0)
          (check bars => 0)))
      (displayln "G5_VYZO_SPLITS_PARITY: OK"))))
