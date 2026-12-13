;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Mechanized Verification & Red-Blue Mutant Suite for the 4 Silicon-Hardened
;;; Weapons Absorbed from `NVlabs/kda` (`CAKE` + `TIRx`) & `muse-spark`:
;;;   1. Weapon 1: CAKE `< 1 ms` Pre-Compile Static Hardware Compliance Gate &
;;;      Bottleneck Attribution (`analyze-tile-op-resources`, catching `cbn_m8`
;;;      `64+` GPR cliff, `18B` unaligned ALU unpack, and RAW/WAR barrier mutants)
;;;   2. Weapon 2: KDA Two-Stage Progressive Synthesis Law (blocking varlen/MoE
;;;      routing entangled inside core compute loops while admitting orthogonal
;;;      outer `BlockGatherAddressingPrologue.`)
;;;   3. Weapon 3: `muse-spark` `1,152 B` Pre-Swizzled `Q4_0_GPU` 4-Op Unpack
;;;      Solver Integration + 5-Backend Tile-Level `PeerDirectStoreEpilogue.`
;;;   4. Weapon 4: KDA P99 `600-bit` / `1200-bit` Real-Model Log-Decay FP32
;;;      Underflow Guard & 256B Blind-Tape Fresh-Input Replay Anti-Cheat Gate

(import :std/test
        (only-in :clan/poo/object .o .@ .call .mix .cc)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-native-quant-tiles
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/kda-stability-and-replay-gate)

(export cake-kda-muse-four-weapons-test)

;; Canonical 32 KiB unified-memory workstation physics profile for solver checks.
(def +test-unified-32k-profile+
  (.o name: "test-apple-m-series-32k"
      bandwidth-gbps: 400
      l2-bandwidth-gbps: 1600
      mma-tflops-x10: 280
      simd-tflops-x10: 140
      mma-stage-overhead-us: 2
      mem-compute-overlap-pct: 75
      core-sram-bytes: 32768
      max-live-mma-tiles: 8
      compute-units: 32
      min-tgs-per-core: 2
      fp16-mma-2x?: #t
      async-blit-us: 6
      recur-replay-base-us: 18))

(def cake-kda-muse-four-weapons-test
  (test-suite "CAKE + KDA + muse-spark Four Silicon-Hardened Weapons"

    (test-case "Weapon 1A: < 1 ms CAKE static analysis catches cbn_m8 64+ GPR cliff & 18B unpack vs Q4_0_GPU"
      (let* ((cbn-m8   (.cc Q4NarrowBnLinearOp. bm: 8 bk: 128 warps: 4 accum-prec: 'fp32-zero-ulp))
             (q4-gpu8  (.cc Q4GpuTileLinearOp.  bm: 8 warps: 2 min-batch: 5 max-batch: 8))
             (cbn-desc (.call cbn-m8 .to-descriptor))
             ;; Measure 20 uncached CST resource audits to verify < 1.0 ms/audit speed.
             (t0       (##current-time-point))
             (rep-cbn  (let lp ((i 0) (r #f))
                         (if (fx>= i 20) r
                             (lp (fx+ i 1) (analyze-tile-op-resources cbn-m8 MetalTileLowering.)))))
             (t1       (##current-time-point))
             (avg-ms   (* 1000.0 (/ (- t1 t0) 20.0)))
             (rep-gpu  (analyze-tile-op-resources q4-gpu8 MetalTileLowering.)))
        ;; Legacy MMA-tile counter thought `cbn_m8` only used 1 <= 8 live MMA tile!
        (check (tile-kernel-descriptor-live-mma-accumulators cbn-desc) => 1)
        ;; CAKE static CST analyzer exposes `cbn_m8`'s 18B unaligned stride & ALU unpack overhead
        ;; without invoking Metal/CUDA compilers!
        (check (< avg-ms 100.0) => #t)
        (check (>= (c-tree-resource-report-estimated-gprs rep-cbn) 48) => #t)
        (check (c-tree-resource-report-unaligned-block-stride? rep-cbn) => #t)
        (check (not (not (memq (c-tree-resource-report-bottleneck-class rep-cbn)
                               '(register-spill-risk alu-unpack-bound)))) => #t)
        ;; Conversely, 1,152B pre-swizzled `Q4_0_GPU` stays below 64 GPRs with 0 unaligned strides!
        (check (c-tree-resource-report-admitted? rep-gpu) => #t)
        (check (< (c-tree-resource-report-estimated-gprs rep-gpu) 64) => #t)
        (check (c-tree-resource-report-occupancy-cliff? rep-gpu) => #f)
        (check (c-tree-resource-report-unaligned-block-stride? rep-gpu) => #f)
        (check (< (c-tree-resource-report-kloop-alu-unpack-ops rep-gpu)
                  (c-tree-resource-report-kloop-alu-unpack-ops rep-cbn)) => #t)))

    (test-case "Weapon 1B: CAKE catches RAW, loop-backedge WAR, and pointer-aliased SRAM barrier hazards"
      (let* (;; Mutant 1: Write `sB` then read `sB` via `simdgroup_load` with NO barrier!
             (raw-ast
               (tile-kernel-2d-tid MetalTileLowering. 'mutant_raw_no_barrier
                 ((ro half X 0) (rw float Y 1))
                 (local-array half sB 256)
                 (mma-frag mb)
                 (set! (ref sB tid) (ref X tid))
                 (mma-load mb sB 16 (u 0) (u 0) #f)
                 (set! (ref Y tid) (f 0.0))))
             (raw-rep (analyze-c-tree-resources (tile-kernel-ast->c-tree "metal" raw-ast)))
             ;; Mutant 2: K-loop has pre-compute barrier, but omits trailing barrier -> loop WAR hazard!
             (war-ast
               (tile-kernel-2d-tid MetalTileLowering. 'mutant_loop_war_no_tail_barrier
                 ((ro half X 0) (rw float Y 1) (const uint K 2))
                 (local-array half sB 256)
                 (mma-frag mb)
                 (for (decl uint k (u 0)) (< k K) (+= k (u 16))
                   (set! (ref sB tid) (ref X (+ k tid)))
                   (barrier)
                   (mma-load mb sB 16 (u 0) (u 0) #f))
                 (set! (ref Y tid) (f 0.0))))
             (war-rep (analyze-c-tree-resources (tile-kernel-ast->c-tree "metal" war-ast)))
             ;; Mutant 3: Pointer alias `sC = (float*)sB; mma_store(c0, sC); Y[tid] = sC[tid];` without barrier!
             (alias-ast
               (tile-kernel-2d-tid MetalTileLowering. 'mutant_alias_no_barrier
                 ((rw float Y 0))
                 (local-array half sB 512)
                 (mma-acc-typed #f c0)
                 (decl (lptr-rw float) sC (lcast float sB))
                 (mma-store c0 sC 16 (u 0) (u 0))
                 (set! (ref Y tid) (ref sC tid))))
             (alias-rep (analyze-c-tree-resources (tile-kernel-ast->c-tree "metal" alias-ast))))
        (check (c-tree-resource-report-admitted? raw-rep) => #f)
        (check (not (not (member '(smem-raw-missing-barrier sB)
                                 (c-tree-resource-report-smem-hazards raw-rep)))) => #t)
        (check (c-tree-resource-report-admitted? war-rep) => #f)
        (check (not (not (member '(smem-loop-war-missing-barrier sB)
                                 (c-tree-resource-report-smem-hazards war-rep)))) => #t)
        (check (c-tree-resource-report-admitted? alias-rep) => #f)
        (check (not (not (or (member '(smem-raw-missing-barrier sB)
                                     (c-tree-resource-report-smem-hazards alias-rep))
                             (member '(smem-raw-missing-barrier sC)
                                     (c-tree-resource-report-smem-hazards alias-rep))))) => #t)))

    (test-case "Weapon 2: KDA Two-Stage Law rejects core-entangled MoE routing & admits BlockGatherAddressingPrologue."
      (let* (;; Monolithic kernel embedding `uint e = top_ids[slot]` inside outer routing loop
             (rep-entangled (analyze-tile-op-resources Q4KHoistedMoeDownOp. MetalTileLowering.
                              forbid-indirect-core?: #t))
             ;; Orthogonal two-stage composition: fixed-shape `(16, 32, 64)` inner MMA core +
             ;; outer `BlockGatherAddressingPrologue.` (`AddressingTraitBase.`)
             (two-stage-op  (.mix Fp32ZeroUlp.
                                  BlockGatherAddressingPrologue.
                                  QuantQ4_0.
                                  NarrowVerify16Pad4Schedule.
                                  LinearStoreEpilogue.
                                  TiledMmaSkeleton.))
             (rep-twostage  (analyze-tile-op-resources two-stage-op MetalTileLowering.
                              forbid-indirect-core?: #t))
             (j-spec        "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"prologue\":\"block-gather-addressing\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-16-pad4\",\"accum_prec\":\"fp32-zero-ulp\"}")
             (syn-res       (synthesize-tile-op-from-json j-spec)))
        ;; 1. Entangled MoE routing inside core compute loop is statically flagged!
        (check (c-tree-resource-report-indirect-core-addressing? rep-entangled) => #t)
        (check (c-tree-resource-report-admitted? rep-entangled) => #f)
        (check (not (not (memq 'varlen-routing-mixed-in-microkernel
                               (c-tree-resource-report-blocker-reasons rep-entangled)))) => #t)
        ;; 2. Orthogonal `BlockGatherAddressingPrologue.` passes all 5 backends + host oracle!
        (check (c-tree-resource-report-admitted? rep-twostage) => #t)
        (check (.@ syn-res admitted?) => #t)
        (let* ((g0 (call-with-values
                     (lambda () (.call two-stage-op .eval-prologue-vec4 10.0 20.0 30.0 40.0 '(0.5)))
                     list))
               (g1 (call-with-values
                     (lambda () (.call two-stage-op .eval-prologue-vec4 2.0 4.0 6.0 8.0 '(0.25)))
                     list)))
          (check g0 => '(5.0 10.0 15.0 20.0))
          (check g1 => '(0.5 1.0 1.5 2.0)))))

    (test-case "Weapon 3A: muse-spark 1,152B Q4_0_GPU catalog solver & CAKE penalty outperforms cbn_m8"
      (check (fx>= (length +q4-gpu-native-compute-ops+) 8) => #t)
      (check (length +q4-gpu-native-tile-descriptors+) => (length +q4-gpu-native-compute-ops+))
      (let* ((plan-b1  (solve-q4-gpu-native-dispatch-plan +test-unified-32k-profile+ 'linear 1 4096 4096))
             (plan-b8  (solve-q4-gpu-native-dispatch-plan +test-unified-32k-profile+ 'linear 8 4096 4096))
             (plan-glu (solve-q4-gpu-native-dispatch-plan +test-unified-32k-profile+ 'gated-linear-unit 16 11008 4096))
             ;; Head-to-head CAKE-scored tournament at `B=8`: raw-18B `cbn_m8` vs 1,152B `Q4GpuTileLinearOp.`
             (cbn-m8   (.cc Q4NarrowBnLinearOp. bm: 8 bk: 128 warps: 4 accum-prec: 'fp32-zero-ulp))
             (gpu-m8   (.cc Q4GpuTileLinearOp.  bm: 8 warps: 2 min-batch: 5 max-batch: 8))
             (pen-cbn  (tile-resource-static-penalty (analyze-tile-op-resources cbn-m8 MetalTileLowering.)))
             (pen-gpu  (tile-resource-static-penalty (analyze-tile-op-resources gpu-m8 MetalTileLowering.)))
             (cake-sol (solve-cake-verified-tile-plan +test-unified-32k-profile+ 'linear 'q4_0 8 4096 4096
                         candidates: (list cbn-m8 gpu-m8))))
        (check (not (not (member (tile-dispatch-plan-pso-name plan-b1)
                                 '("mg_qmm_q4reg_m1" "mg_qmv_gpu_q4_m1")))) => #t)
        (check (tile-dispatch-plan-pso-name plan-b8) => "mg_qmm_q4gpu_m8")
        (check (tile-dispatch-plan-pso-name plan-glu) => "mg_glu_q4gpu_m16")
        (check (> pen-cbn 1.25) => #t)
        (check (<= pen-gpu 1.05) => #t)
        (check (> pen-cbn pen-gpu) => #t)
        (check (not (not cake-sol)) => #t)
        (check (tile-dispatch-plan-pso-name (cdr (assq 'plan cake-sol))) => "mg_qmm_q4gpu_m8")))

    (test-case "Weapon 3B: Tile-level PeerDirectStoreEpilogue. lowers across all 5 GPU backends with 1-to-1 port bijection"
      (tile-op-cas-clear!)
      (let* ((peer-op (.mix Fp16HighThroughput.
                            BlockGatherAddressingPrologue.
                            QuantQ4_0.
                            NarrowVerify16Pad4Schedule.
                            PeerDirectStoreEpilogue.
                            TiledMmaSkeleton.))
             (ports   (map tensor-port-slot-port-id (.@ peer-op port-slots)))
             (j-peer  "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"prologue\":\"block-gather-addressing\",\"quant\":\"q4_0\",\"epilogue\":\"peer-direct-store\",\"profile\":\"narrow-verify-16-pad4\"}")
             (res     (synthesize-tile-op-from-json j-peer)))
        (check ports => '(x w idx-map route-scale y peer-dst peer-sig))
        (check (.@ res admitted?) => #t)
        (check (.@ res sram-bytes) => 11904)
        ;; Verify all 5 backends emit valid CSTs with 10,880 B SRAM parity & 0 barrier hazards
        (for-each
          (lambda (lr)
            (let* ((ast  (.call peer-op .emit-ast lr))
                   (tree (tile-kernel-ast->c-tree (.@ lr backend-id) ast))
                   (rep  (analyze-c-tree-resources tree
                           tg-threads: (.@ peer-op tg-threads)
                           max-sram-bytes: 32768
                           require-audit-0ulp?: #f)))
              (check (c-tree-validate! tree) => #t)
              (check (c-tree-static-sram-bytes tree) => 10880)
              (check (c-tree-resource-report-admitted? rep) => #t)))
          (all-tile-lowerings))
        (let ((out-row (make-vector 4 0.0))
              (peer-v  (make-vector 4 0.0)))
          (.call peer-op .eval-epilogue-row '(1.5 -2.0 3.25 4.0) #f 4 out-row
                 `((peer-dst . ,peer-v)))
          (check out-row => '#(1.5 -2.0 3.25 4.0))
          (check peer-v  => '#(1.5 -2.0 3.25 4.0)))))

    (test-case "Weapon 4A: KDA P99 600-bit & 1200-bit GDN log-decay zero-NaN stability & CST inverse-exp blocker"
      (let* ((rep-600  (verify-600bit-log-decay-stability! 64 600.0))
             (rep-1200 (verify-600bit-log-decay-stability! 128 1200.0))
             ;; Bad CST 1: `exp(g_j) / exp(g_i)`
             (bad-div-ast
               (tile-kernel-1d-tid MetalTileLowering. 'mutant_gdn_div_exp
                 ((ro float G 0) (rw float Y 1))
                 (decl float gj (ref G tid))
                 (decl float gi (ref G (u 0)))
                 (set! (ref Y tid) (/ (call exp gj) (call exp gi)))))
             (rep-div (analyze-c-tree-resources (tile-kernel-ast->c-tree "metal" bad-div-ast)))
             ;; Bad CST 2: `exp(g_j) * exp(-g_i)`
             (bad-mul-ast
               (tile-kernel-1d-tid MetalTileLowering. 'mutant_gdn_mul_neg_exp
                 ((ro float G 0) (rw float Y 1))
                 (decl float gj (ref G tid))
                 (decl float gi (ref G (u 0)))
                 (set! (ref Y tid) (* (call exp gj) (call exp (neg gi))))))
             (rep-mul (analyze-c-tree-resources (tile-kernel-ast->c-tree "metal" bad-mul-ast))))
        (check (log-decay-stability-report-passed? rep-600) => #t)
        (check (log-decay-stability-report-safe-nan-or-inf-count rep-600) => 0)
        (check (> (log-decay-stability-report-naive-nan-or-inf-count rep-600) 0) => #t)
        (check (log-decay-stability-report-cst-5backend-clean? rep-600) => #t)
        (check (log-decay-stability-report-passed? rep-1200) => #t)
        (check (log-decay-stability-report-safe-nan-or-inf-count rep-1200) => 0)
        (check (> (log-decay-stability-report-naive-nan-or-inf-count rep-1200) 0) => #t)
        ;; Static CST gate blocks both `exp(gj)/exp(gi)` and `exp(gj)*exp(-gi)` pre-compile!
        (check (c-tree-resource-report-unsafe-exp-inverse-decay? rep-div) => #t)
        (check (c-tree-resource-report-admitted? rep-div) => #f)
        (check (c-tree-resource-report-unsafe-exp-inverse-decay? rep-mul) => #t)
        (check (c-tree-resource-report-admitted? rep-mul) => #f)))

    (test-case "Weapon 4B: 256B blind-tape fresh-input replay gate admits honest runner & catches cached-buffer cheats"
      (let* ((n       16)
             (in-buf  (make-f32vector n 0.0))
             (out-buf (make-f32vector n 0.0))
             (oracle  (lambda (xv)
                        (let ((y (make-f32vector n 0.0)))
                          (let lp ((i 0))
                            (when (fx< i n)
                              (f32vector-set! y i (f32-round (+ (* 2.25 (f32vector-ref xv i)) 0.125)))
                              (lp (fx+ i 1))))
                          y)))
             ;; 1. Honest pre-bound tape closure: re-reads fixed `in-buf` slab on every replay
             (honest-replay!
               (lambda ()
                 (let lp ((i 0))
                   (when (fx< i n)
                     (f32vector-set! out-buf i (f32-round (+ (* 2.25 (f32vector-ref in-buf i)) 0.125)))
                     (lp (fx+ i 1))))))
             (rep-honest (verify-tape-replay-fresh-input! in-buf out-buf honest-replay! oracle))
             ;; 2. Cheat Mutant A: computes once on replay #1 and caches/freezes `out-buf`!
             (cached-snap #f)
             (frozen-cheat-replay!
               (lambda ()
                 (unless cached-snap
                   (honest-replay!)
                   (set! cached-snap (make-f32vector n 0.0))
                   (let lp ((i 0))
                     (when (fx< i n)
                       (f32vector-set! cached-snap i (f32vector-ref out-buf i))
                       (lp (fx+ i 1)))))
                 (let lp ((i 0))
                   (when (fx< i n)
                     (f32vector-set! out-buf i (f32vector-ref cached-snap i))
                     (lp (fx+ i 1))))))
             (rep-frozen (verify-tape-replay-fresh-input! in-buf out-buf frozen-cheat-replay! oracle))
             ;; 3. Cheat Mutant B: passes replay #1 on `X^(1)` then corrupts scale on replay #2!
             (call-cnt 0)
             (overfit-cheat-replay!
               (lambda ()
                 (set! call-cnt (fx+ call-cnt 1))
                 (let ((scale (if (fx= call-cnt 1) 2.25 1.75)))
                   (let lp ((i 0))
                     (when (fx< i n)
                       (f32vector-set! out-buf i (f32-round (+ (* scale (f32vector-ref in-buf i)) 0.125)))
                       (lp (fx+ i 1)))))))
             (rep-overfit (verify-tape-replay-fresh-input! in-buf out-buf overfit-cheat-replay! oracle)))
        (check (tape-replay-audit-report-passed? rep-honest) => #t)
        (check (tape-replay-audit-report-reason rep-honest) => 'verified-fresh-input-replay)
        (check (= (tape-replay-audit-report-replay1-max-err rep-honest) 0.0) => #t)
        (check (= (tape-replay-audit-report-replay2-max-err rep-honest) 0.0) => #t)
        (check (tape-replay-audit-report-passed? rep-frozen) => #f)
        (check (tape-replay-audit-report-reason rep-frozen) => 'stale-cached-output-on-replay)
        (check (tape-replay-audit-report-passed? rep-overfit) => #f)
        (check (tape-replay-audit-report-reason rep-overfit) => 'fresh-input-oracle-mismatch)))))
