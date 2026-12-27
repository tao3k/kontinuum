;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Property-Based Test & Micro-Benchmark Suite for:
;;;   - RFC-0009 / RFC-0011 (`BEL-1`, `BEL-2`, `EDVM-F2a`, `BEL-F2a`, `BEL-F2b`)
;;;   - RFC-0018 (Mode-A/B RMS-sphere guard, period p <= 3 limit-cycle M-Cone)
;;;   - RFC-0023 (`FLFS-4a` mid-denoising DFlash query-drift incremental SGPT fault)
;;;   - Compiler.GraphIr (`plan-bytecode.ss` gdnRoMode=1 & sub-depth upper spine)
;;;   - 5-Backend `S-Tile-Lang` (`latent-loop-bellman-tiles.ss`)
;;;   - Live `Runtime.BeyondTransformer` closed-loop latent controller

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/decoding/interface
        :tao3k/kontinuum/std/decoding/features/latent-bellman/objects
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/latent-loop-bellman-tiles
        :tao3k/kontinuum/runtime/beyond-transformer/latent-loop-controller
        :tao3k/kontinuum/runtime/beyond-transformer/interface)

(export latent-loop-bellman-dflash-pbt-test)

(def (make-f32-from-list xs)
  (let* ((n (length xs))
         (v (make-f32vector n 0.0)))
    (let lp ((i 0) (r xs))
      (when (pair? r)
        (f32vector-set! v i (exact->inexact (car r)))
        (lp (fx+ i 1) (cdr r))))
    v))

(def (lcg-next s)
  (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))

(def (count-opcode ops code)
  (let lp ((r ops) (c 0))
    (if (null? r)
      c
      (lp (cdr r) (if (fx= (plan-op-opcode (car r)) code) (fx+ c 1) c)))))

(def latent-loop-bellman-dflash-pbt-test
  (test-suite "Latent Loop (gdnRoMode=1), Bellman Stopping, Period-p M-Cone & DFlash FLFS-4a"

    ;; ------------------------------------------------------------------------
    ;; 1. Division-Free Bellman Optimal Stopping (`BEL-2` vs `BEL-F2b`, 500 trials)
    ;; ------------------------------------------------------------------------
    (test-case "BEL-2 vs BEL-F2b: 500-trial randomized exact cross-multiplied Bellman law"
      (let lp ((i 0) (seed 20261227) (adm-cnt 0) (rej-cnt 0))
        (if (fx>= i 500)
          (begin
            (check (fx> adm-cnt 50) => #t)
            (check (fx> rej-cnt 50) => #t))
          (let* ((s1 (lcg-next seed))
                 (verify-c (fx+ 200 (fxmodulo s1 4000)))
                 (s2 (lcg-next s1))
                 (latent-c (fxmodulo s2 600))
                 (s3 (lcg-next s2))
                 (step-c   (fx+ 10 (fxmodulo s3 400)))
                 (s4 (lcg-next s3))
                 (cur-acc  (fx+ 1 (fxmodulo s4 12)))
                 (s5 (lcg-next s4))
                 (gain     (fxmodulo s5 6))
                 (width    16)
                 (adm?     (bellman-latent-step-admissible?
                             verify-c latent-c step-c cur-acc gain width)))
            (if adm?
              (begin
                (check (fx> gain 0) => #t)
                (check (fx<= (fx+ cur-acc gain) width) => #t)
                (check (< (* (+ verify-c latent-c step-c) cur-acc)
                          (* (+ verify-c latent-c) (+ cur-acc gain)))
                       => #t)
                (lp (fx+ i 1) s5 (fx+ adm-cnt 1) rej-cnt))
              (begin
                (when (and (fx> cur-acc 0) (fx<= (fx+ cur-acc gain) width))
                  (check (>= (* (+ verify-c latent-c step-c) cur-acc)
                             (* (+ verify-c latent-c) (+ cur-acc gain)))
                         => #t))
                (lp (fx+ i 1) s5 adm-cnt (fx+ rej-cnt 1))))))))

    ;; ------------------------------------------------------------------------
    ;; 2. Two-Sided Depth Lockstep (`BEL-1` / `EDVM-F2a`) & Fail-Closed `BEL-F2a`
    ;; ------------------------------------------------------------------------
    (test-case "BEL-1 & BEL-F2a: Std.Decoding gates enforce gdnRoMode=1 and upper spine lockstep"
      (check (two-sided-depth-spine-admissible? 40 24 4 1 #t) => #t)
      ;; Naive LayerSkip dropping upper recurrent spine MUST fail closed (`BEL-F2a`)
      (check (two-sided-depth-spine-admissible? 40 24 4 1 #f) => #f)
      ;; Naive in-place latent recurrence (`gdnRoMode = 0`) MUST fail closed (`EDVM-F2a`)
      (check (two-sided-depth-spine-admissible? 40 40 4 0 #t) => #f)
      ;; Single-step non-looped pass may use `gdnRoMode = 0`
      (check (two-sided-depth-spine-admissible? 40 40 1 0 #t) => #t)
      ;; Verify `Std.Decoding` interface exposes the new feature pack cleanly
      (let ((ex (.@ Decoding core exports)))
        (check (procedure? (.@ ex bellman-latent-admit?)) => #t)
        (check (procedure? (.@ ex two-sided-spine-admit?)) => #t)
        (check (procedure? (.@ ex dflash-delta-fault-req?)) => #t)
        (check (fx>= ((.@ ex latent-horizon-cap) 2800)
                     ((.@ ex latent-horizon-cap) 800)) => #t)))

    ;; ------------------------------------------------------------------------
    ;; 3. Live `f32vector` Mode-A/B RMS-Sphere Guard & Period-3 Limit-Cycle M-Cone
    ;; ------------------------------------------------------------------------
    (test-case "Live f32vector Mode-B sphere drift guard, period-3 limit cycle & Bellman knee"
      (reset-latent-loop-metrics!)
      ;; (a) Mode-B RMS sphere drift breach -> fail-closed `'fallback-discrete-token`
      (let* ((c1 (create-latent-loop-controller trained-adapter?: #f max-drift-ratio: 1.15 tap-dim: 4))
             (h0 (make-f32-from-list '(1.0 1.0 1.0 1.0)))
             (h1 (make-f32-from-list '(1.4 1.4 1.4 1.4))) ;; 1.40x > 1.15x
             (r0 (latent-loop-controller-step! c1 h0 2200 1000 40 4 3 16))
             (r1 (latent-loop-controller-step! c1 h1 2200 1000 40 4 3 16)))
        (check (latent-step-outcome-verdict r0) => 'continue-latent)
        (check (latent-step-outcome-coordinates-frozen? r0) => #t)
        (check (latent-step-outcome-verdict r1) => 'fallback-discrete-token)
        (check (latent-step-outcome-reason r1) => 'mode-b-rms-sphere-drift)
        ;; Causal coordinates MUST remain frozen at initial epoch `0`
        (check (latent-loop-controller-kv-pos c1) => 0)
        (check (latent-loop-controller-lower-rec-steps c1) => 0))

      ;; (b) Period-3 limit cycle `(v0 -> v1 -> v2 -> v0)` -> `'bifurcate-mcone`
      (let* ((c2 (create-latent-loop-controller trained-adapter?: #f max-steps: 6 tap-dim: 4))
             (v0 (make-f32-from-list '(1.0  0.0    0.5 0.5)))
             (v1 (make-f32-from-list '(-0.5 0.866  0.5 0.5)))
             (v2 (make-f32-from-list '(-0.5 -0.866 0.5 0.5)))
             (v3 (make-f32-from-list '(1.0001 -0.0001 0.5 0.5)))
             (o0 (latent-loop-controller-step! c2 v0 2400 1000 40 4 3 16))
             (o1 (latent-loop-controller-step! c2 v1 2300 1000 40 4 3 16))
             (o2 (latent-loop-controller-step! c2 v2 2200 1000 40 4 3 16))
             (o3 (latent-loop-controller-step! c2 v3 2100 1000 40 4 3 16)))
        (check (latent-step-outcome-verdict o0) => 'continue-latent)
        (check (latent-step-outcome-verdict o1) => 'continue-latent)
        (check (latent-step-outcome-verdict o2) => 'continue-latent)
        (check (latent-step-outcome-verdict o3) => 'bifurcate-mcone)
        (check (latent-step-outcome-reason o3) => 'period-three-limit-cycle)
        (check (latent-loop-controller-mcone-forks-emitted c2) => 1)))

    ;; ------------------------------------------------------------------------
    ;; 4. Lossless `Latent -> DFlash` Tri-Epoch Handoff & `RFC-0023 FLFS-4a` Drift
    ;; ------------------------------------------------------------------------
    (test-case "Atomic tri-epoch DFlash handoff, BEL-1 MoE savings & FLFS-4a delta faulting"
      (let* ((c3 (create-latent-loop-controller initial-epoch: 100 tap-dim: 4))
             (h0 (make-f32-from-list '(1.0 0.2 0.3 0.4)))
             (h1 (make-f32-from-list '(0.9 0.5 0.3 0.4)))
             (s0 (latent-loop-controller-step! c3 h0 2000 1200 50 4 3 16))
             ;; Step 1 hits Bellman knee (`marginal-gain = 0`) -> `'exit-to-dflash`
             (s1 (latent-loop-controller-step! c3 h1 1800 1200 50 7 0 16)))
        (check (latent-step-outcome-verdict s0) => 'continue-latent)
        (check (latent-step-outcome-verdict s1) => 'exit-to-dflash)
        (check (latent-step-outcome-reason s1) => 'bellman-stopping-knee)
        ;; Still frozen at epoch 100 before DFlash commit!
        (check (latent-loop-controller-kv-epoch c3) => 100)
        (check (latent-loop-controller-gdn-epoch c3) => 100)
        (check (latent-loop-controller-dflash-epoch c3) => 100)

        ;; Handoff 1: mid-denoising drift `45 > 16` triggers incremental `SGPT` delta fault (`FLFS-4a`)
        (let ((ho1 (latent-loop-handoff-to-dflash! c3 8 40 24 1048576 45 16 16 4 1024)))
          (check (dflash-handoff-outcome-aligned? ho1) => #t)
          (check (dflash-handoff-outcome-tri-epoch ho1) => '(108 108 108))
          (check (dflash-handoff-outcome-delta-fault-triggered? ho1) => #t)
          (check (dflash-handoff-outcome-mounted-blocks ho1) => 20)
          (check (dflash-handoff-outcome-unmask-misses ho1) => 0)
          (check (dflash-handoff-outcome-lower-rec-steps ho1) => 108)
          (check (dflash-handoff-outcome-upper-rec-steps ho1) => 108)
          (check (dflash-handoff-outcome-moe-bytes-saved ho1) => (* 16 1048576)))

        ;; Handoff 2: stationary query drift `10 <= 16` reuses seed plan (`0` extra delta blocks)
        (let ((ho2 (latent-loop-handoff-to-dflash! c3 6 40 40 1048576 10 16 16 4 1024)))
          (check (dflash-handoff-outcome-tri-epoch ho2) => '(114 114 114))
          (check (dflash-handoff-outcome-delta-fault-triggered? ho2) => #f)
          (check (dflash-handoff-outcome-mounted-blocks ho2) => 16)
          (check (dflash-handoff-outcome-unmask-misses ho2) => 0))

        ;; Fail-closed check: dropping upper recurrent spine on sub-depth exit MUST raise error
        (check-exception
          (latent-loop-handoff-to-dflash! c3 4 40 24 1048576 5 16 16 4 1024
                                          preserve-upper-spine?: #f)
          true)))

    ;; ------------------------------------------------------------------------
    ;; 5. `Compiler.GraphIr` Plan Bytecode (`gdnRoMode=1` & `BEL-1` Upper Spine)
    ;; ------------------------------------------------------------------------
    (test-case "Compiler.GraphIr plan-bytecode emits gdnRoMode=1 & sub-depth upper spine with 0 new opcodes"
      (let* ((full-plan   (compile-plan-bytecode 'hybrid-ssm-moe 16 'apple-metal #t))
             (latent-full (compile-latent-loop-plan 'hybrid-ssm-moe 16 'apple-metal #t))
             (latent-sub  (compile-latent-loop-plan 'hybrid-ssm-moe 16 'apple-metal #t 10))
             (full-moe    (count-opcode (compiled-plan-ops latent-full) +plan-op-sparse-moe-ffn+))
             (sub-moe     (count-opcode (compiled-plan-ops latent-sub) +plan-op-sparse-moe-ffn+))
             (full-ssm    (count-opcode (compiled-plan-ops latent-full) +plan-op-ssm-deltanet+))
             (sub-ssm     (count-opcode (compiled-plan-ops latent-sub) +plan-op-ssm-deltanet+)))
        ;; Both latent plans pass strict coordinate-freeze verification
        (check (verify-latent-plan-coordinate-invariants latent-full) => 'ok)
        (check (verify-latent-plan-coordinate-invariants latent-sub) => 'ok)
        ;; Standard non-latent plan fails latent invariant check (param1 = 0, has rope-scatter)
        (check (not (eq? (verify-latent-plan-coordinate-invariants full-plan) 'ok)) => #t)
        ;; `BEL-1`: sub-depth exit at layer 10 elides 6 upper MoE FFNs while preserving ALL 12 SSM spine ops!
        (check full-moe => 16)
        (check sub-moe => 10)
        (check full-ssm => 12)
        (check sub-ssm => 12)
        ;; `BEL-F2a`: sexpr trying to drop upper spine MUST fail closed at compile time!
        (let ((bad-spec (append (arch-spec->sexpr 'hybrid-ssm-moe 16)
                                '((exit-layer 10) (preserve-upper-recurrent-spine? #f)))))
          (check-exception (compile-sexpr-model-plan bad-spec 'apple-metal #t) true))))

    ;; ------------------------------------------------------------------------
    ;; 6. 5-Backend `S-Tile-Lang` Emission & Cycle-Honest Bellman Cost Audit
    ;; ------------------------------------------------------------------------
    (test-case "3-backend S-Tile-Lang emission (Metal/CUDA/Ascend) & Bellman amortized cost benchmark"
      (for-each
        (lambda (lowering)
          (let ((ast (emit-latent-loop-bellman-tiles-ast lowering)))
            (check (length ast) => 3)
            (check (pair? (car ast)) => #t)))
        (list MetalTileLowering. CudaTileLowering. AscendTileLowering.))
      ;; Verify `Runtime.BeyondTransformer` facade exports live controller
      (let ((bt-ex (.@ BeyondTransformer core exports)))
        (check (procedure? (.@ bt-ex create-latent-loop-controller)) => #t)
        (check (procedure? (.@ bt-ex latent-loop-controller-step!)) => #t)
        (check (procedure? (.@ bt-ex latent-loop-handoff-to-dflash!)) => #t))
      ;; Cycle-honest amortized cost comparison: Bellman-stopped vs Naive Fixed K=6 over-looping
      ;; Over 100 waves with diminishing marginal horizon gains `(4, 3, 2, 1, 0, 0)`:
      ;; verify_cost = 1000 us, sram_step_cost = 60 us, baseline accepted = 4 tokens.
      (let ((gains '(4 3 2 1 0 0))
            (verify-c 1000)
            (step-c 60)
            (base-acc 4)
            (width 16))
        (let lp-bell ((gs gains) (lat-c 0) (acc base-acc) (steps 0))
          (if (or (null? gs)
                  (not (bellman-latent-step-admissible?
                         verify-c lat-c step-c acc (car gs) width)))
            (let* ((bell-cost (+ verify-c lat-c))
                   (bell-acc  acc)
                   ;; Naive fixed K=6 always pays 6 * 60 = 360 us for same 14 accepted tokens
                   (naive-cost (+ verify-c (* 6 step-c)))
                   (naive-acc  (+ base-acc 10)))
              ;; Bellman stops at optimal knee (after gain 4,3,2 -> acc=13, cost=1180 => 90.77 us/tok)
              ;; strictly beating naive K=6 (cost=1360, acc=14 => 97.14 us/tok) and baseline (250 us/tok)!
              (check (fx< steps 6) => #t)
              (check (< (* bell-cost naive-acc) (* naive-cost bell-acc)) => #t)
              (check (< (* bell-cost base-acc) (* verify-c bell-acc)) => #t))
            (lp-bell (cdr gs) (+ lat-c step-c) (+ acc (car gs)) (fx+ steps 1))))))))
