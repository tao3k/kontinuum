;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Integration Test Suite for:
;;;   - SECC-1 / SECC-F1a: Wait-Free Orthogonal Causal STM (`OESTM`)
;;;   - SECC-2a / 2b / SECC-F1b / F1c: 4-Tuple Epoch-Fenced Single-Flight & Linear DMA Isolation
;;;   - PMQE-1..3 / F1a..F2b: Zero-GC Micro-Quantum Preemption, Open Pareto Evolution & 1/5 closePending
;;;   - SIL-1..2 / F3a..F3b: Cross-Silicon Dimensionless Roofline & 2-Bank Ping-Pong SRAM
;;;   - Portable 3-Backend `S-Tile-Lang` AST Emission & Yuanxu POO `(emmu +epistemic-concurrency-quantum)`

(import :std/test
        (only-in :clan/poo/object .o .ref)
        (only-in :clan/poo/type validate)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
                 install-native-leanpoo-proof-kernel-capability!)
        :tao3k/kontinuum/std/algorithms/epistemic-concurrency-quantum
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/epistemic-quantum-roofline-tiles
        :tao3k/kontinuum/runtime/emmu-kv/features/holographic-evolution/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-concurrency-quantum/types
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-concurrency-quantum/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-concurrency-quantum/interface)

(export epistemic-concurrency-quantum-pbt-test)

(def (%lcg-next (seed : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand seed #xffff) 25173) 13849) #xffff))

(def epistemic-concurrency-quantum-pbt-test
  (test-suite "EDVM Speculative Epistemic Concurrency, Micro-Quantum & Cross-Silicon Roofline PBT"

    (test-case "SECC-1 / SECC-F1a: 100-trial orthogonal OESTM commutativity, zero aborts, and conflict rejection"
      (let lp ((trial 0) (seed 424242))
        (when (fx< trial 100)
          (let* ((s1 (%lcg-next seed))
                 (s2 (%lcg-next s1))
                 (s3 (%lcg-next s2))
                 (dA (fx+ 1 (fxmodulo s1 25)))
                 (dB (fx+ 1 (fxmodulo s2 25)))
                 (base-v (fx* trial 10))
                 (txA (make-oestm-tx 1 0 (list (fx+ base-v 1)) (list (fx+ base-v 2))
                                     (list (fx+ base-v 0)) dA))
                 (txB (make-oestm-tx 2 0 (list (fx+ base-v 3)) (list (fx+ base-v 4))
                                     (list (fx+ base-v 1)) dB))
                 (st-ab (make-oestm-state-store 1 1))
                 (st-ba (make-oestm-state-store 1 1)))
            (check (oestm-orthogonal-admissible? txA txB) => #t)
            (let ((vA1 (oestm-commit-orthogonal! st-ab txA))
                  (vB1 (oestm-commit-orthogonal! st-ab txB))
                  (vB2 (oestm-commit-orthogonal! st-ba txB))
                  (vA2 (oestm-commit-orthogonal! st-ba txA)))
              (check (oestm-commit-verdict-status vA1) => 'committed)
              (check (oestm-commit-verdict-status vB1) => 'committed)
              (check (oestm-commit-verdict-status vB2) => 'committed)
              (check (oestm-commit-verdict-status vA2) => 'committed)
              (check (oestm-commit-verdict-re-prefill-waves vB1) => 0)
              ;; Pointwise commutativity & zero LWW clobber
              (check (oestm-dred-defeated? st-ab (fx+ base-v 2)) => #t)
              (check (oestm-dred-defeated? st-ab (fx+ base-v 4)) => #t)
              (check (oestm-dred-defeated? st-ba (fx+ base-v 2)) => #t)
              (check (oestm-dred-defeated? st-ba (fx+ base-v 4)) => #t)
              (check (oestm-ttt-weight-ref st-ab (fx+ base-v 0)) => dA)
              (check (oestm-ttt-weight-ref st-ba (fx+ base-v 0)) => dA)
              (check (oestm-ttt-weight-ref st-ab (fx+ base-v 1)) => dB)
              (check (oestm-ttt-weight-ref st-ba (fx+ base-v 1)) => dB))
            (lp (fx+ trial 1) s3))))
      ;; True read-set & rank conflicts must abort cleanly
      (let* ((st (make-oestm-state-store 1 1))
             (tx1 (make-oestm-tx 10 0 '(1) '(10) '(0) 5))
             (tx2-read-conflict (make-oestm-tx 11 0 '(10) '(20) '(1) 7))
             (tx3-rank-conflict (make-oestm-tx 12 0 '(2) '(30) '(0) 9)))
        (check (oestm-commit-verdict-status (oestm-commit-orthogonal! st tx1)) => 'committed)
        (check (oestm-commit-verdict-status (oestm-commit-orthogonal! st tx2-read-conflict))
               => 'aborted-read-conflict)
        (check (oestm-commit-verdict-status (oestm-commit-orthogonal! st tx3-rank-conflict))
               => 'aborted-rank-conflict))
      ;; SECC-1b dominance over coarse OCC abort-and-replay
      (let ((cmp (oestm-compare-vs-coarse-occ 7 65536)))
        (check (cdr (assq 'strictly-dominant? cmp)) => #t)
        (check (fx> (cdr (assq 'bytes-saved cmp)) 0) => #t)))

    (test-case "SECC-2a / 2b / F1b / F1c: 4-tuple epoch-fenced single-flight & exact-once linear DMA"
      (let* ((sf (make-single-flight-coalescer))
             (k1 (make-epistemic-promise-key 101 3 9 777))
             (k2-drifted-plast (make-epistemic-promise-key 101 4 9 777))
             (k3-drifted-dred  (make-epistemic-promise-key 101 3 10 777))
             (received '())
             (dma-releases 0))
        (check (promise-key-coherent? k1 k1) => #t)
        (check (promise-key-coherent? k1 k2-drifted-plast) => #f)
        (check (promise-key-coherent? k1 k3-drifted-dred) => #f)
        ;; 1 leader + 7 concurrent followers on identical 4-tuple
        (let ((lead (single-flight-acquire-or-join! sf k1 55 65536)))
          (check (single-flight-join-receipt-role lead) => 'leader)
          (let flp ((i 0))
            (when (fx< i 7)
              (let ((f (single-flight-acquire-or-join!
                         sf k1 99 65536
                         (lambda (p) (set! received (cons p received))))))
                (check (single-flight-join-receipt-role f) => 'follower-coalesced)
                (check (single-flight-join-receipt-leader-dma-slot-id f) => 55))
              (flp (fx+ i 1))))
          ;; Drifted plasticityEpoch MUST NOT coalesce onto stale leader
          (let ((fresh (single-flight-acquire-or-join! sf k2-drifted-plast 77 65536)))
            (check (single-flight-join-receipt-role fresh) => 'leader)
            (check (single-flight-join-receipt-leader-dma-slot-id fresh) => 77))
          ;; Complete broadcast: exact-once linear DMA release + 7 followers resumed
          (let ((bcast (single-flight-complete-broadcast!
                         sf (single-flight-join-receipt-slot lead)
                         'immutable-still-verdict-2222
                         (lambda (_slot-id) (set! dma-releases (fx+ dma-releases 1))))))
            (check (single-flight-broadcast-receipt-status bcast) => 'broadcast-ok)
            (check (single-flight-broadcast-receipt-leader-linear-dma-releases bcast) => 1)
            (check (single-flight-broadcast-receipt-follower-ticket-resumes bcast) => 7)
            (check (single-flight-broadcast-receipt-double-free-faults bcast) => 0)
            (check (single-flight-broadcast-receipt-bytes-saved bcast) => (fx* 7 65536))
            (check dma-releases => 1)
            (check (length received) => 7)
            ;; Guard against rogue second release (double-free blocked)
            (let ((dup (single-flight-complete-broadcast!
                         sf (single-flight-join-receipt-slot lead)
                         'immutable-still-verdict-2222
                         (lambda (_slot-id) (set! dma-releases (fx+ dma-releases 1))))))
              (check (single-flight-broadcast-receipt-status dup) => 'double-release-blocked)
              (check dma-releases => 1))))))

    (test-case "PMQE-1..3 / F1a..F2b: Micro-quantum HoL bound, open Pareto evolution & 1/5 LeanPoo closePending"
      (install-native-leanpoo-proof-kernel-capability!)
      ;; 100-trial randomized micro-quantum preemption HoL bound & dominance
      (let lp ((trial 0) (seed 9001))
        (when (fx< trial 100)
          (let* ((s1 (%lcg-next seed))
                 (s2 (%lcg-next s1))
                 (qcap (fx+ 200 (fxmodulo s1 1000)))
                 (arr  (fxmodulo s2 (fx+ qcap 1)))
                 (sched (make-micro-quantum-schedule 8000 qcap 5 42000 arr 1500))
                 (v (micro-quantum-evaluate-and-schedule sched)))
            (check (micro-quantum-verdict-admissible? v) => #t)
            (check (micro-quantum-verdict-copied-tensor-bytes v) => 0)
            (check (micro-quantum-verdict-dominates-both? v) => #t)
            (check (fx<= (micro-quantum-verdict-srfi226-wait-us v) 1500) => #t)
            (lp (fx+ trial 1) s2))))
      ;; Open Pareto evolution: zero static table cap (admit capabilities #7, #8, #9) + reject scalar regression
      (let* ((env (make-evo-envelope 1500 262144 50000 105))
             (v0  (make-evo-vector #t 1200 131072 25000 60))
             (reg (create-pareto-evolution-registry
                    env v0
                    '(pure-scheme-edvm-base m2 m3 m4 m5 m6)))
             ;; PMQE-F2a: tail-SLO regression disguised as lower dram/energy must be rejected
             (bad-tail (make-evo-vector #t 2400 100000 20000 50))
             ;; 0-ULP spine breach must be rejected
             (bad-0ulp (make-evo-vector #f 900 100000 20000 50))
             ;; PMQE-F2b: valid 7th, 8th, 9th capabilities strictly Pareto-dominating v0
             (v1 (make-evo-vector #t 1000 131072 25000 60))
             (v2 (make-evo-vector #t 850 110000 22000 55))
             (v3 (make-evo-vector #t 700 98304 19000 48)))
        (check (evo-pareto-strictly-better? v0 v0) => #f)
        (check (pareto-evolution-verdict-status
                 (pareto-admit-evolution-candidate! reg 'bad-scalar-cap bad-tail))
               => 'rejected-envelope-breach)
        (check (pareto-evolution-verdict-status
                 (pareto-admit-evolution-candidate! reg 'bad-0ulp-cap bad-0ulp))
               => 'rejected-0ulp-spine-breach)
        (check (pareto-evolution-verdict-status
                 (pareto-admit-evolution-candidate! reg 'speculative-causal-stm-mixin v1))
               => 'admitted-pareto-strict)
        (check (pareto-evolution-verdict-status
                 (pareto-admit-evolution-candidate! reg 'progressive-bitplane-mixin v2))
               => 'admitted-pareto-strict)
        (let ((r3 (pareto-admit-evolution-candidate! reg 'preemptive-micro-quantum-mixin v3)))
          (check (pareto-evolution-verdict-status r3) => 'admitted-pareto-strict)
          (check (pareto-evolution-verdict-capability-count r3) => 9))
        ;; Constructive step toward Shannon floor strictly dominates v3
        (let* ((floor (make-evo-vector #t 500 65536 10000 20))
               (nxt (evo-next-step-toward-shannon-floor floor v3)))
          (check (evo-pareto-strictly-better? nxt v3) => #t)
          (check (evo-admissible? env nxt) => #t))
        ;; PMQE-3: live FormalProofKernelCap 1/5 closePending selective recertification
        (let ((rc (pareto-tune-micro-quantum-recert! reg 1005 1400)))
          (check (micro-quantum-recert-verdict-status rc) => 'recertified-1-of-5)
          (check (micro-quantum-recert-verdict-pending-mask rc) => 1)
          (check (micro-quantum-recert-verdict-recertified-mask rc) => +pmqe-full-obligation-mask+)
          (check (fx> (string-length (micro-quantum-recert-verdict-attested-digest rc)) 0) => #t))))

    (test-case "SIL-1..2 / F3a..F3b: Cross-silicon dimensionless router & 2-bank Ping-Pong SRAM"
      (let ((apple  (make-apple-uma-silicon-envelope))
            (hopper (make-nvidia-hopper-silicon-envelope))
            (ascend (make-ascend-davinci-silicon-envelope)))
        ;; Below wakeup knee (mEff = 1): all 3 architectures select Vector/AMX (refutes SIL-F3a)
        (for-each
          (lambda (env)
            (let ((narrow (silicon-route-compute-path env 1))
                  (wide   (silicon-route-compute-path env 64)))
              (check (silicon-route-verdict-compute-path narrow) => 'asymmetric-vector-or-amx)
              (check (silicon-route-verdict-below-knee? narrow) => #t)
              (check (fx< (silicon-route-verdict-routed-cost narrow)
                          (silicon-route-verdict-matrix-cost narrow)) => #t)
              (check (silicon-route-verdict-compute-path wide) => 'ping-pong-matrix-or-cube)
              (check (fx< (silicon-route-verdict-routed-cost wide)
                          (silicon-route-verdict-vector-cost wide)) => #t)))
          (list apple hopper ascend))
        ;; SIL-2 / SIL-F3b witness: Ascend 176 KiB UB, 4 stages, base=49152, stage=65536
        ;; Ping-Pong 49152 + 2*65536 = 180224 fits (0 HBM!) vs uncolored 311296 spill cliff
        (let ((plan (silicon-plan-pingpong-superwave ascend 4 49152 65536 16384)))
          (check (pingpong-sram-plan-admissible-zero-hbm? plan) => #t)
          (check (pingpong-sram-plan-pingpong-sram-bytes plan) => 180224)
          (check (pingpong-sram-plan-uncolored-sram-bytes plan) => 311296)
          (check (pingpong-sram-plan-superwave-hbm-bytes plan) => 0)
          (check (pingpong-sram-plan-unfused-hbm-bytes plan) => 98304)
          (check (pingpong-sram-plan-hbm-bytes-saved plan) => 98304))))

    (test-case "Portable S-Tile-Lang AST emits micro-quantum & cross-silicon kernels across Metal/CUDA/Ascend"
      (for-each
        (lambda (lowering)
          (let ((kernels (emit-epistemic-quantum-roofline-tiles-ast lowering)))
            (check (length kernels) => 2)
            (for-each (lambda (k) (check (pair? k) => #t)) kernels)))
        (list MetalTileLowering. CudaTileLowering. AscendTileLowering.)))

    (test-case "Yuanxu POO (emmu +epistemic-concurrency-quantum) contract & cross-feature holographic sync"
      (reset-ecq-metrics!)
      (reset-holographic-evolution-metrics!)
      (let* ((feat-base (.o name: 'emmu-test))
             (composed ((.ref Feature 'refine) feat-base feat-base))
             (contract (.ref Feature 'contract))
             (holo (holographic-evolution-runtime-create 1 1 16 64))
             (rt   (ecq-runtime-create 1 1
                                       (make-evo-envelope 1500 262144 50000 105)
                                       (make-evo-vector #t 1200 131072 25000 60)
                                       (make-ascend-davinci-silicon-envelope)
                                       holo)))
        (check (and (validate contract composed) #t) => #t)
        ;; Register a clause hologram on clause 77, then defeat clause 77 via OESTM commit:
        ;; holographic co-routing must automatically fence clause 77 as zombie!
        (holographic-evolution-register-clause-hologram! holo 77 '(101) 64)
        (let ((v (ecq-commit-orthogonal-tx! rt (make-oestm-tx 1 0 '(1) '(77) '(0) 5))))
          (check (oestm-commit-verdict-status v) => 'committed))
        (let-values (((_mode _cids plan)
                      (holographic-evolution-resolve-and-coroute! holo '(77) 300 400 100)))
          (check (length (holo-corouting-plan-admitted-descriptors plan)) => 0)
          (check (holo-corouting-plan-rejected-zombies plan) => 1))
        ;; Single-flight join + broadcast + micro-quantum + silicon plan + metrics audit
        (let* ((lead (ecq-single-flight-join-or-lead! rt 999 42 12 65536))
               (fol  (ecq-single-flight-join-or-lead! rt 999 42 13 65536 (lambda (_) (void))))
               (bc   (ecq-single-flight-broadcast! rt (single-flight-join-receipt-slot lead) 'ok))
               (mq   (ecq-schedule-micro-quantum! rt (make-micro-quantum-schedule 6000 1200 5 42000 0 1500)))
               (sil  (ecq-route-and-plan-silicon! rt 1 4 49152 65536 16384))
               (stats (ecq-runtime-stats rt))
               (metrics (ecq-metrics)))
          (check (single-flight-join-receipt-role fol) => 'follower-coalesced)
          (check (single-flight-broadcast-receipt-status bc) => 'broadcast-ok)
          (check (micro-quantum-verdict-admissible? mq) => #t)
          (check (cdr (assq 'profile sil)) => 'ascend-davinci-aic-aiv)
          (check (cdr (assq 'oestm-commits stats)) => 1)
          (check (cdr (assq 'single-flight-double-frees stats)) => 0)
          (check (cdr (assq 'oestm-commits-ok metrics)) => 1)
          (check (cdr (assq 'single-flight-coalesced metrics)) => 1)
          (check (cdr (assq 'micro-quantum-preempts-ok metrics)) => 1)
          (check (cdr (assq 'silicon-vector-routed metrics)) => 1))))))
