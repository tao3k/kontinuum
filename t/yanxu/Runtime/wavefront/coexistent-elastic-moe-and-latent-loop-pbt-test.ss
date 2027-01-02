;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Live Metal GPU Verification for:
;;;   1. `CoexistentElasticMoeSpacetimeProto.` (`<= 9.5 GiB` MacBook budget & `<= 8 ms` VSync chunks)
;;;   2. Live Metal GPU Block-128 `Q2_0_EMMU + Hessian-EoRA` (`mg_moe_q2_eora_gemv_b`) accuracy & compression
;;;   3. Live Metal GPU `LatentDepthLoop` (`mg_latent_rms_sphere_guard_and_tap` + `mg_latent_bellman_loop_gate`)
;;;      coordinate freeze, period-2 `M-Cone` bifurcation, sphere-drift fail-closed, and Maxwell's Demon gate.

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 make-host-memory-telemetry)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-spacetime-policy csp.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-wavefront-governor cwg.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/interface ldl.)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close! gpu-prog-alloc-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-pos gpu-prog-set-pos!))

(export coexistent-elastic-moe-and-latent-loop-pbt-test)

(def (%matvec-ref w rows cols x)
  (let ((out (make-f32vector rows 0.0)))
    (do ((r 0 (fx+ r 1))) ((fx>= r rows) out)
      (let ((acc 0.0) (off (fx* r cols)))
        (do ((c 0 (fx+ c 1))) ((fx>= c cols))
          (set! acc (fl+ acc (fl* (f32vector-ref w (fx+ off c)) (f32vector-ref x c)))))
        (f32vector-set! out r acc)))))

(def (%l2-err-sq a b)
  (let ((n (f32vector-length a)) (s 0.0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) s)
      (let ((d (fl- (f32vector-ref a i) (f32vector-ref b i))))
        (set! s (fl+ s (fl* d d)))))))

(def coexistent-elastic-moe-and-latent-loop-pbt-test
  (test-suite "OS-Coexistent 35B Elastic MoE GPU Slab & Latent Depth Loop PBT"
    (test-case "MacBook 32 GiB coexistent working-set stays <= 9.5 GiB across all pressure regimes and VSync chunks partition [0, L)"
      (check (object? csp.CoexistentElasticMoeSpacetimeProto.) => #t)
      (check (.@ csp.CoexistentElasticMoeSpacetimeProto. zero-swapout-invariant?) => #t)
      (for-each
        (lambda (plvl)
          (let ((tgt (csp.coexistent-target-working-set-mib 32768 12000 34816 0 plvl)))
            (check (fx<= tgt 9728) => #t)
            (check (fx> tgt 0) => #t)))
        '(0 1 2))
      (let* ((spans (csp.vsync-superblock-layer-spans 40 24 8))
             (cov   (apply + (map (lambda (p) (fx- (cdr p) (car p))) spans))))
        (check (fx= cov 40) => #t)
        (check (fx>= (length spans) 3) => #t))
      ;; Footprint proof: Block-128 Q2_0 + rank-16 EoRA <= 65% of Q4_K_M on 35B expert
      (let ((q2e (csp.q2-eora-footprint-bytes 2048 512 16))
            (q4k (* (quotient (* 2048 512) 256) 144)))
        (check (< (* q2e 100) (* q4k 65)) => #t)))

    (test-case "Live Metal GPU mg_moe_q2_eora_gemv_b matches dequant+EoRA reference and strictly reduces error"
      (let* ((prog (gpu-prog-create 256 16))
             (rows 64) (cols 256) (rank 8)
             (w    (make-f32vector (fx* rows cols) 0.0))
             (x    (make-f32vector cols 0.0))
             (u    (make-f32vector (fx* rows rank) 0.0))
             (v    (make-f32vector (fx* rank cols) 0.0)))
        ;; Construct deterministic structured weight + input
        (do ((r 0 (fx+ r 1))) ((fx>= r rows))
          (do ((c 0 (fx+ c 1))) ((fx>= c cols))
            (f32vector-set! w (fx+ (fx* r cols) c)
              (fl* 0.15 (flsin (fl+ (exact->inexact r) (fl* 0.07 (exact->inexact c))))))))
        (do ((c 0 (fx+ c 1))) ((fx>= c cols))
          (f32vector-set! x c (flcos (fl* 0.05 (exact->inexact c)))))
        ;; Pack Block-128 Q2_0_EMMU and build exact rank-1 output-matching EoRA residual `(E * x) * x^T / ||x||^2`
        (let* ((q2-u8  (csp.q2-eora-pack-block128! w rows cols))
               (w-dq   (csp.q2-eora-dequant-block128-ref q2-u8 rows cols))
               (y-true (%matvec-ref w rows cols x))
               (y-q2   (%matvec-ref w-dq rows cols x))
               (x-n2   (let lp ((c 0) (s 0.0))
                         (if (fx>= c cols) s
                           (let ((xc (f32vector-ref x c))) (lp (fx+ c 1) (fl+ s (fl* xc xc))))))))
          ;; Set rank-0 EoRA mode: U[:,0] = y_true - y_q2, V[0,:] = x / ||x||^2 -> exact residual cancel!
          (do ((r 0 (fx+ r 1))) ((fx>= r rows))
            (f32vector-set! u (fx* r rank) (fl- (f32vector-ref y-true r) (f32vector-ref y-q2 r))))
          (do ((c 0 (fx+ c 1))) ((fx>= c cols))
            (f32vector-set! v c (fl/ (f32vector-ref x c) x-n2)))
          (let* ((slab0 (cwg.q2-eora-gpu-slab-create! prog q2-u8 u v rows cols 0))
                 (slab1 (cwg.q2-eora-gpu-slab-create! prog q2-u8 u v rows cols rank))
                 (y-g0  (make-f32vector rows 0.0))
                 (y-g1  (make-f32vector rows 0.0)))
            (check (cwg.q2-eora-gpu-slab-exec! slab0 x y-g0 1) => 0)
            (check (cwg.q2-eora-gpu-slab-exec! slab1 x y-g1 1) => 0)
            (let ((err-q2-vs-ref (%l2-err-sq y-g0 y-q2))
                  (err-q2-true   (%l2-err-sq y-g0 y-true))
                  (err-eora-true (%l2-err-sq y-g1 y-true)))
              ;; GPU Q2_0 matches CPU dequant reference to FP32 precision
              (check (fl< err-q2-vs-ref 1.0e-5) => #t)
              ;; Fused GPU EoRA strictly slashes quantization error (Pythagorean dominance!)
              (check (fl< err-eora-true (fl* 1.0e-4 err-q2-true)) => #t))
            (cwg.q2-eora-gpu-slab-close! slab0)
            (cwg.q2-eora-gpu-slab-close! slab1)))
        (gpu-prog-close! prog)))

    (test-case "Live Metal GPU LatentDepthLoop enforces frozen coordinates, period-2 M-Cone bifurcation, sphere fail-closed, and Maxwell's Demon gate"
      (let* ((prog (gpu-prog-create 256 128))
             (H    128)
             (ctx  (ldl.latent-depth-loop-attach! prog H tap-dim: 32 max-steps: 5
                     trained-adapter?: #f max-drift-ratio: 1.15 cycle-eps-sq: 1.0e-4 calm-floor-mbits: 900))
             (bx   (gpu-prog-alloc-buf! prog (fx* H 4) 0))
             (xA   (make-f32vector H 1.0))
             (xB   (make-f32vector H 1.0))
             (xBig (make-f32vector H 3.5)))
        (do ((i 0 (fx+ i 1))) ((fx>= i H))
          (f32vector-set! xB i (if (fx= (fxand i 1) 0) 1.0 -1.0)))
        (gpu-prog-set-pos! prog 42)
        ;; Step 0: xA -> high entropy, Bellman profitable -> continue (0), pos frozen at 42
        (gpu-prog-write-f32! prog bx 0 xA H)
        (let ((r0 (ldl.latent-depth-loop-step-gpu! ctx bx 1800)))
          (check (ldl.latent-depth-loop-receipt-final-verdict-code r0) => 0)
          (check (ldl.latent-depth-loop-receipt-coordinates-frozen? r0) => #t)
          (check (gpu-prog-pos prog) => 42))
        ;; Step 1: xB (same RMS=1.0, different state) -> continue (0)
        (gpu-prog-write-f32! prog bx 0 xB H)
        (let ((r1 (ldl.latent-depth-loop-step-gpu! ctx bx 1800)))
          (check (ldl.latent-depth-loop-receipt-final-verdict-code r1) => 0)
          (check (ldl.latent-depth-loop-receipt-coordinates-frozen? r1) => #t))
        ;; Step 2: xA repeats (period-2 limit cycle: d2_sq == 0 <= eps) -> bifurcate-mcone (2)!
        (gpu-prog-write-f32! prog bx 0 xA H)
        (let ((r2 (ldl.latent-depth-loop-step-gpu! ctx bx 1800)))
          (check (ldl.latent-depth-loop-receipt-final-verdict-code r2) => 2)
          (check (ldl.latent-depth-loop-receipt-bifurcate-to-mcone? r2) => #t)
          (check (fl< (ldl.latent-depth-loop-receipt-d2-sq r2) 1.0e-5) => #t)
          (check (gpu-prog-pos prog) => 42))
        ;; Mode-A Sphere Drift Guard: xBig has RMS=3.5 > 1.15 * 1.0 -> sphere-fallback (3)!
        (gpu-prog-write-f32! prog bx 0 xBig H)
        (let ((r3 (ldl.latent-depth-loop-step-gpu! ctx bx 1800)))
          (check (ldl.latent-depth-loop-receipt-final-verdict-code r3) => 3)
          (check (gpu-prog-pos prog) => 42))
        ;; Live GPU Maxwell's Demon Vocab-Quotient Gate: hot logit=128.0 >> cold upper=16.0 -> surv_cnt=0!
        (let* ((V 8) (K-hot 4) (G 4)
               (w-vq (make-f32vector (fx* V H) 0.0))
               (hids (u32vector 0 1 2 3))
               (cmu  (make-f32vector (fx* G H) 0.05))
               (crad (make-f32vector G 0.1)))
          (do ((j 0 (fx+ j 1))) ((fx>= j H))
            (f32vector-set! w-vq (fx+ (fx* 2 H) j) 1.0)) ;; token 2 matches xA with dot = 128.0!
          (let-values (((bt bv surv) (ldl.vocab-quotient-demon-gpu-eval! ctx w-vq xA hids cmu crad H K-hot G)))
            (check bt => 2)
            (check (fl> bv 120.0) => #t)
            (check surv => 0)))
        (gpu-prog-free-buf! prog bx)
        (ldl.latent-depth-loop-close! ctx)
        (gpu-prog-close! prog)))))
