;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Hygienic POO Property-Based Testing, Empirical Asymptotic
;;; Complexity Verification & Zero-Allocation Hot-Path Benchmarks for Wave-10C
;;; Engine #20: `+single-node-lowmem-energy-engine` (Ceilings XVI-XVIII + M4/M5).

(import :std/test
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine)

(export std-single-node-lowmem-energy-pbt-test)

(define-algorithm-spec SingleNodeLowmemEnergySpec. [AlgorithmVerificationSpec.]
  (engine: SingleNodeLowmemEnergyEngine.)
  (feature: 'single-node-lowmem-energy-engine)
  (zero-ulp?: #t)
  (properties
    ;; Ceiling XVI-A: Constant-memory chat folding preserves RAM cap & pinned recall
    (property "keyless-chat-folding-preserves-constant-ram-and-pinned-anchor" (spec)
      (trials: 48) (seed: 4001)
      ((extra-turns (gen-fixnum-range 1 80))
       (pinned-hash (gen-fixnum-range 1000 9999)))
      (let ((st (keyless-chat-state-create)))
        (keyless-chat-fold-turn! st 256 #t #t pinned-hash)
        (let lp ((i 0) (ok? #t))
          (if (fx>= i extra-turns)
            (and ok?
                 (fx<= (keyless-chat-active-anchors st) +KEYLESS-MAX-ANCHORS+)
                 (fx<= (keyless-chat-total-ram-kib st) +KEYLESS-RAM-CAP-KIB+)
                 (keyless-chat-anchor-present? st pinned-hash))
            (lp (fx+ i 1)
                (and ok?
                     (keyless-chat-fold-turn! st 512 #t #f (fx+ 20000 i))))))))

    ;; Ceiling XVI-B: Margin-safe sub-2-bit LUT packing & 8x FP16 footprint dominance
    (property "sub2bit-lut-margin-gate-and-8x-footprint-dominance" (spec)
      (trials: 64) (seed: 4002)
      ((margin (gen-fixnum-range 0 500))
       (err    (gen-fixnum-range 0 250))
       (groups (gen-fixnum-range 256 16384)))
      (let* ((kparams  (fx* groups 4)) ;; 4 sub-2-bit weights per packed byte
             (safe?    (lut-quant-margin-safe? margin err 2))
             (lut-kib  (lut-weight-footprint-kib kparams 2))
             (fp16-kib (lut-weight-footprint-kib kparams 16)))
        (and (eq? safe? (fx> margin (fx* 2 err)))
             (not (lut-quant-margin-safe? 500 1 4))
             (fx>= fp16-kib (fx* 8 lut-kib)))))

    ;; Ceiling XVI-C: Constant O(1) chat ITL strictly within budget
    (property "keyless-chat-itl-constant-within-budget" (spec)
      (trials: 64) (seed: 4003)
      ((fold-us   (gen-fixnum-range 100 900))
       (anchor-us (gen-fixnum-range 20 300))
       (gemv-us   (gen-fixnum-range 500 3500)))
      (fx<= (keyless-turn-itl-us fold-us anchor-us gemv-us) +KEYLESS-ITL-CAP-US+))

    ;; Ceiling XVII-A: Energy-optimal asymmetric router respects break-even & TDP
    (property "asymmetric-silicon-router-breakeven-and-thermal-tdp" (spec)
      (trials: 64) (seed: 4004)
      ((k-ops (gen-fixnum-range 1 800)))
      (let ((island-full
              (asymmetric-island-route k-ops 35000
                20 18 4 12 4000       ;; host-cpu
                120 8 12 4 12000      ;; vector-simd
                1400 2 95 1 32000))   ;; matrix-cube
            (island-throttled
              (asymmetric-island-route k-ops 25000
                20 18 4 12 4000
                120 8 12 4 12000
                1400 2 95 1 32000)))
        (and (not (fx= island-throttled 2))
             (if (fx<= k-ops 32)
               (not (fx= island-full 2))
               #t)
             (if (fx>= k-ops 400)
               (fx= island-full 2)
               #t))))

    ;; Ceiling XVII-B: Defect M4 ping-pong UB bank isolation & TDP/UB caps
    (property "defect-m4-ub-pingpong-fence-blocks-same-bank-and-over-tdp" (spec)
      (trials: 64) (seed: 4005)
      ((stage (gen-fixnum-range 0 1000))
       (used  (gen-fixnum-range 16 256)))
      (let ((rb (ub-fenced-read-bank stage))
            (wb (ub-fenced-write-bank stage)))
        (and (not (fx= rb wb))
             (ub-pingpong-stage-admit? rb wb 32000 used)
             (not (ub-pingpong-stage-admit? rb rb 32000 used))
             (not (ub-pingpong-stage-admit? rb wb 48000 used))
             (not (ub-pingpong-stage-admit? rb wb 32000 384)))))

    ;; Ceiling XVII-C: 3-backend hardware-agnostic algebraic tile equivalence
    (property "three-backend-algebraic-tile-lowering-zero-drift" (spec)
      (trials: 64) (seed: 4006)
      ((scale (gen-fixnum-range -50 50))
       (bias  (gen-fixnum-range -500 500))
       (acc   (gen-fixnum-range -1000 1000)))
      (let ((ascend (tile-backend-eval 0 scale bias acc))
            (metal  (tile-backend-eval 1 scale bias acc))
            (cpu    (tile-backend-eval 2 scale bias acc)))
        (and (fx= ascend metal) (fx= metal cpu))))

    ;; Ceiling XVIII-A: Depth-independent zero-swap working-set & I/O hiding
    (property "pingpong-streaming-hides-io-and-bounds-ram-floor" (spec)
      (trials: 48) (seed: 4007)
      ((depth (gen-fixnum-range 3 64))
       (lkib  (gen-fixnum-range 16384 98304)))
      (let ((st (pingpong-stream-create)))
        (let lp ((i 0) (ok? #t))
          (if (fx>= i depth)
            (and ok?
                 (fx= (pingpong-stream-layer-idx st) depth)
                 (fx= (pingpong-stream-wall-us st) (pingpong-stream-compute-us st))
                 (fx<= (pingpong-stream-working-set-kib st lkib) +STREAM-RAM-FLOOR-KIB+))
            (lp (fx+ i 1)
                (and ok?
                     (pingpong-stream-advance! st lkib 120 220)))))))

    ;; Ceiling XVIII-B: Defect M5 generation-fenced ping-pong blocks active clobber
    (property "defect-m5-generation-fence-blocks-active-slot-clobber" (spec)
      (trials: 64) (seed: 4008)
      ((steps (gen-fixnum-range 1 32)))
      (let ((st (pingpong-stream-create)))
        (let lp ((i 0))
          (when (fx< i steps)
            (pingpong-stream-advance! st 65536 100 200)
            (lp (fx+ i 1))))
        (let ((rs (pingpong-stream-read-slot st))
              (ws (pingpong-stream-write-slot st))
              (rg (pingpong-stream-read-gen st))
              (wg (pingpong-stream-write-gen st)))
          (and (not (fx= rs ws))
               (fx> wg rg)
               (pingpong-stream-admit-write? st ws wg)
               (not (pingpong-stream-admit-write? st rs wg))
               (not (pingpong-stream-admit-write? st ws rg))
               (not (pingpong-stream-advance! st 131072 100 200))
               (not (pingpong-stream-advance! st 65536 300 200))))))

    ;; Ceiling XVIII-C: Fused register/UB on-the-fly dequant emits 0 DRAM spill bytes
    (property "fused-ub-dequant-emits-zero-intermediate-dram-spill" (spec)
      (trials: 64) (seed: 4009)
      ((fp16-bytes (gen-fixnum-range 1024 65536)))
      (and (fx= (pingpong-fused-dequant-spill-bytes #t fp16-bytes) 0)
           (fx= (pingpong-fused-dequant-spill-bytes #f fp16-bytes) fp16-bytes))))

  (complexity
    (complexity-law "asymmetric-silicon-router-and-m4-fence-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) n)
      (op: (n _sz)
        (let ((isl (asymmetric-island-route (fxand n 511) 35000
                     20 18 4 12 4000 120 8 12 4 12000 1400 2 95 1 32000)))
          (and (fx>= isl 0)
               (ub-pingpong-stage-admit?
                 (ub-fenced-read-bank n) (ub-fenced-write-bank n) 32000 192)))))

    (complexity-law "pingpong-stream-advance-const-time" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (pingpong-stream-create))
      (op: (st _sz)
        (pingpong-stream-advance! st 65536 120 220))))

  (benchmarks
    (benchmark "keyless-chat-fold-and-lut-margin-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 15.0)
      (setup: () (keyless-chat-state-create))
      (op: (st)
        (and (keyless-chat-fold-turn! st 128 #t #f 777)
             (lut-quant-margin-safe? 120 15 2))))

    (benchmark "asymmetric-route-m4-and-pingpong-m5-hot" (spec)
      (iters: 10000) (samples: 5) (max-us-per-op: 15.0)
      (setup: () (pingpong-stream-create))
      (op: (st)
        (let ((isl (asymmetric-island-route 32 35000
                     20 18 4 12 4000 120 8 12 4 12000 1400 2 95 1 32000)))
          (and (fx= isl 1)
               (ub-pingpong-stage-admit? 0 1 12000 128)
               (pingpong-stream-advance! st 65536 120 220)))))))

(define-algorithm-test-suite std-single-node-lowmem-energy-pbt-test
  "Std.Algorithms Wave-10C Single-Node Low-RAM & Energy Engine (Ceilings XVI-XVIII) POO PBT + Complexity + Bench"
  SingleNodeLowmemEnergySpec.)
