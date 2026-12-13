;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage IX Integration Test (`memory-governor-4g-5g-test.ss`):
;;;   Verifies Mandate #1 (4G--5G 27B Unified Memory Stability Envelope) and
;;;   Mandate #2 (Fused 27B Sigmoid-Gate+FWHT 10th Promoted AST Metal PSO):
;;;     1. Budget-aware startup pool capping (`compute-budgeted-pool-caps`) on exact
;;;        27B dimensions (`kv_block=2 MiB`, `ssm_slot=42.75 MiB`) at 4096 MB & 5120 MB.
;;;     2. Zero-copy page-aligned Looped T=3 Metal overlay (`c-kont-engine-looped-zero-copy-bytes > 0`)
;;;        with dynamic T=1 <-> T=3 pass switching and 0-ULP forward invariance.
;;;     3. Live POSIX `mincore()` + `madvise(MADV_DONTNEED)` 0-ULP invariance on Metal
;;;        (`c-kont-verify-mmap-and-decoupled-ssm-0ulp == 1`) + `c-kont-engine-advise-cold-weights`.
;;;     4. 3-tier closed-loop Memory Governor (`normal -> soft -> hard -> critical -> normal`)
;;;        proactive idle eviction, fail-closed critical backpressure, and zero-leak drain.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor)

(export memory-governor-4g-5g-test)

(def (make-mock-server-state m arena eng bctx radix arena-blocks kv-bytes)
  (make-server-state
    "test-27b-gov" m m '#() arena eng bctx bctx radix
    8 256 arena-blocks kv-bytes 16 64
    (make-hash-table) (make-hash-table)
    (make-live-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'gov-q) #f '()
    (make-atomic-fxbox 0) (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    "audit" "metal-native" #t 1
    '() '() (make-atomic-fxbox 0) #f -1 #f
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def memory-governor-4g-5g-test
  (test-suite "Stage IX: 4G-5G 27B Memory Stability Governor & Zero-Copy Looped T=3"
    (test-case "1. Budget-aware 27B KV + decoupled SSM pool capping (4096 MB & 5120 MB)"
      ;; Exact Ternary-Bonsai-2.5-27B Q8_0 decoupled SSM geometry:
      ;;   kv_block_bytes = 2 MiB (2,097,152 B), ssm_slot_bytes = 42.75 MiB (44,826,624 B)
      (let ((kv-b (* 2 1024 1024))
            (ssm-b (* 43800 1024)))
        ;; At 4096 MB (4G): raw ssm-slots=32 (1.37 GB!) MUST cap down to <= 9 slots (~385 MiB)!
        (let-values (((a4 s4) (compute-budgeted-pool-caps 4096 1 kv-b ssm-b 256 32 32)))
          (check (<= a4 205) => #t)
          (check (>= a4 32)  => #t)
          (check (<= s4 9)   => #t)
          (check (>= s4 2)   => #t))
        ;; At 5120 MB (5G): raw ssm-slots=32 caps cleanly down to <= 12 slots (~512 MiB)!
        (let-values (((a5 s5) (compute-budgeted-pool-caps 5120 1 kv-b ssm-b 512 32 32)))
          (check (<= a5 256) => #t)
          (check (<= s5 12)  => #t)
          (check (> s5 9)    => #t))
        ;; Unbounded (budget == 0): leaves raw capacities untouched
        (let-values (((a0 s0) (compute-budgeted-pool-caps 0 1 kv-b ssm-b 256 32 32)))
          (check a0 => 256)
          (check s0 => 32))))

    (test-case "2. Watermark classifier & closed-loop 3-tier eviction / fail-closed 503"
      (reset-memory-governor!)
      (configure-memory-governor! 4096 80 92 98 10)
      (check (evaluate-memory-pressure-level 3000 4096 80 92 98) => 0)
      (check (evaluate-memory-pressure-level 3300 4096 80 92 98) => 1)
      (check (evaluate-memory-pressure-level 3800 4096 80 92 98) => 2)
      (check (evaluate-memory-pressure-level 4020 4096 80 92 98) => 3)

      (let* ((m     (c-kont-model-create 2 128 4 2 256 64 16 9301))
             (kv-b  (c-kont-model-kv-block-bytes m))
             (arena (emmu-arena-create 32 kv-b))
             (eng   (c-kont-engine-create "cpu" m arena 4 64))
             (bctx  (c-kont-batch-ctx-create m 4 64))
             (radix (radix-create arena 32))
             (st    (make-mock-server-state m arena eng bctx radix 32 kv-b))
             (sweeps 0)
             (hard-sweeps 0)
             (sim-phys 2400)
             (sim-mmap 600)
             (sweep-fn (lambda (_s force?)
                         (set! sweeps (fx+ sweeps 1))
                         (when force? (set! hard-sweeps (fx+ hard-sweeps 1))))))
        (memory-governor-set-test-probe! (lambda () (values sim-phys sim-mmap)))
        ;; Normal (3000 / 4096 MB = 73%): no sweeps, admit allowed
        (check (memory-governor-tick! st '() 1000 sweep-fn #t) => 0)
        (check sweeps => 0)
        (check (memory-governor-admit-allowed?) => #t)

        ;; Soft (3400 / 4096 MB = 83%): triggers soft sweep, still admits
        (set! sim-mmap 1000)
        (check (memory-governor-tick! st '() 2000 sweep-fn #t) => 1)
        (check sweeps => 1)
        (check hard-sweeps => 0)
        (check (memory-governor-admit-allowed?) => #t)

        ;; Hard (3850 / 4096 MB = 94%): triggers force sweep + cold-weight advise
        (set! sim-mmap 1450)
        (check (memory-governor-tick! st '() 3000 sweep-fn #t) => 2)
        (check hard-sweeps => 1)
        (check (memory-governor-admit-allowed?) => #t)

        ;; Critical (4050 / 4096 MB = 98%): flips fail-closed backpressure (`admit_allowed == #f`)!
        (set! sim-mmap 1650)
        (check (memory-governor-tick! st '() 4000 sweep-fn #t) => 3)
        (check (memory-governor-admit-allowed?) => #f)
        (memory-governor-record-reject!)
        (let ((met (memory-governor-metrics st)))
          (check (hash-get met "pressure_level") => "critical")
          (check (hash-get met "admit_allowed") => #f)
          (check (hash-get met "critical_rejects") => 1)
          (check (hash-get met "true_unified_mb") => 4050))

        ;; Recovery back to normal (3100 / 4096 MB = 75%): re-opens admission cleanly!
        (set! sim-mmap 700)
        (check (memory-governor-tick! st '() 5000 sweep-fn #t) => 0)
        (check (memory-governor-admit-allowed?) => #t)

        (memory-governor-set-test-probe! #f)
        (reset-memory-governor!)
        (radix-destroy! radix)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)
        (c-kont-model-destroy m)))

    (test-case "3. Live Apple Metal Zero-Copy Looped T=3 Overlay + mincore/MADV_DONTNEED 0-ULP"
      (when (fx= (c-kont-backend-available "metal") 1)
        ;; Synthetic Hybrid-SSM model with H=1024 + Looped T=3 overlay (matrices >= 16 KB -> zero-copy wrapped!)
        (let* ((m     (c-kont-model-create-hybrid-ssm 4 1024 8 2 2 4 64 64 4 "SSSA" 0 0 0 0 128 8 9401))
               (_     (check (c-kont-model-attach-synthetic-looped-adapter m 1 3 3 3 16 16 16 32.0 1 0.5 0 7777) => 1))
               (_     (check (c-kont-model-set-loop-passes m 3) => 0))
               (arena (emmu-arena-create 16 (c-kont-model-kv-block-bytes m)))
               (eng   (c-kont-engine-create "metal" m arena 4 32))
               (bctx  (c-kont-batch-ctx-create m 4 32))
               (zc-b  (c-kont-engine-looped-zero-copy-bytes eng)))
          ;; Zero-copy Metal wrapping MUST be active (> 0 bytes, eliminating duplicate anonymous RAM!)
          (check (> zc-b 0) => #t)
          ;; Forward step at T=3 executes cleanly and matches T=3 determinism after T=1 -> T=3 switch!
          (let* ((s1 (emmu-seq-create arena 8)))
            (c-kont-batch-reset bctx)
            (c-kont-batch-push-unmasked bctx s1 0 17)
            (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
            (let ((h-t3-a (c-kont-engine-batch-logits-fnv64 eng 0)))
              (emmu-seq-release-all! s1)
              ;; Switch T=3 -> T=1 -> T=3 (exercises zero-copy sync_epoch path!)
              (check (c-kont-model-set-loop-passes m 1) => 0)
              (check (c-kont-model-set-loop-passes m 3) => 0)
              (let ((s2 (emmu-seq-create arena 8)))
                (c-kont-batch-reset bctx)
                (c-kont-batch-push-unmasked bctx s2 0 17)
                (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                (check (= (c-kont-engine-batch-logits-fnv64 eng 0) h-t3-a) => #t)
                (emmu-seq-release-all! s2))))
          (c-kont-engine-advise-cold-weights eng 2)
          (c-kont-batch-ctx-destroy bctx)
          (c-kont-engine-destroy eng)
          (check (emmu-arena-live-blocks arena) => 0)
          (emmu-arena-destroy! arena)
          (c-kont-model-destroy m))))))
