;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XIII: 27B 5-Lever Closure & macOS XNU Active-vs-Reclaimable Cold-Layer
;;; Accounting Integration Test (`stage13-27b-5lever-audit-test.ss`):
;;;   1. Unpressured macOS XNU 27B 4.5 GB budget: proves verified `MADV_DONTNEED`
;;;      cold-layer eviction (`1300 MiB` on `[48..64)`) prevents false HTTP 503
;;;      even when XNU keeps clean file-backed pages in `mincore()`.
;;;   2. Pressured macOS XNU host: proves `min(R, max(0, M_peak - C))` NEVER
;;;      double-subtracts when XNU actually drops those cold pages from `mincore()`.
;;;   3. Fail-closed reset: when `rolling-cold-layers -> 0`, `reclaimable_cold_mb`
;;;      immediately drops to `0` and `true_unified_mb == raw_unified_mb`.
;;;   4. Live 64L mmap GGUF Metal sliced wave -> automatic `memory-governor`
;;;      reclaimable cold MB update with 0-ULP parity and 0 live slab leaks.
;;;   5. Stage XIII-A strict `Audit0ULP` Raw `PTQ1_0` (`B=1,4,8`) & Looped 0-ULP
;;;      hardware conformance on Apple Silicon Metal.

(import :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/kv-tiering-plane/graph-kv-serve
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/continuation-plane/layer-slice-continuation)

(export stage13-27b-5lever-audit-test)

(def (make-mock-27b-envelope (rolling : :fixnum))
  (memory-envelope-desc
    '27b-4.5gb-stage13
    4608
    80 92 98
    10
    #t
    rolling))

(def stage13-27b-5lever-audit-test
  (test-suite "Stage XIII: 27B 5-Lever Closure & XNU Cold-Layer Accounting"
    (test-case "1. XNU unpressured host prevents false 503 & pressured host never double-subtracts"
      (reset-memory-governor!)
      (apply-memory-envelope-policy! (make-mock-27b-envelope 16))
      (let* ((probe-phys (box 220))
             (probe-mmap (box 5070))
             (st (make-server-state-for-test 128 4096)))
        (memory-governor-set-test-probe!
          (lambda () (values (unbox probe-phys) (unbox probe-mmap))))
        ;; Before any cold-layer eviction: fail-closed sees full 5290 MiB -> critical (3)
        (let ((lvl0 (memory-governor-tick! st '() 1000 (lambda (_s _h) (void)) #t)))
          (check lvl0 => 3)
          (check (memory-governor-admit-allowed?) => #f)
          (check (memory-governor-reclaimable-cold-mb) => 0))
        ;; Now Lane B evicts [48..64) = 1300 MiB via MADV_DONTNEED.
        ;; Case A: Unpressured 32 GB Mac — mincore() still reports 5070 MiB!
        (memory-governor-record-reclaimable-cold-bytes! (* 1300 1024 1024))
        (check (memory-governor-reclaimable-cold-mb) => 1300)
        (let* ((lvl1 (memory-governor-tick! st '() 2000 (lambda (_s _h) (void)) #t))
               (m1   (memory-governor-metrics st)))
          ;; 220 + (5070 - 1300) = 3990 MiB -> 86% of 4608 MiB = soft (1), admit allowed!
          (check lvl1 => 1)
          (check (memory-governor-admit-allowed?) => #t)
          (check (hash-ref m1 "true_unified_mb") => 3990)
          (check (hash-ref m1 "raw_unified_mb") => 5290)
          (check (hash-ref m1 "reclaimable_cold_mb") => 1300))
        ;; Case B: Pressured 8--16 GB Mac — XNU actually dropped 1300 MiB so mincore()=3770!
        ;; Exact cap `min(3770, max(0, 5070 - 1300)) = 3770` => ZERO double-subtraction!
        (set-box! probe-mmap 3770)
        (let* ((lvl2 (memory-governor-tick! st '() 3000 (lambda (_s _h) (void)) #t))
               (m2   (memory-governor-metrics st)))
          (check lvl2 => 1)
          (check (hash-ref m2 "true_unified_mb") => 3990)
          (check (hash-ref m2 "raw_unified_mb") => 3990)
          (check (hash-ref m2 "reclaimable_cold_mb") => 1300))
        ;; Case C: Fail-closed recovery when rolling-cold-layers drops back to 0!
        (set-box! probe-mmap 5070)
        (apply-memory-envelope-policy! (make-mock-27b-envelope 0))
        (check (memory-governor-reclaimable-cold-mb) => 0)
        (let* ((lvl3 (memory-governor-tick! st '() 4000 (lambda (_s _h) (void)) #t))
               (m3   (memory-governor-metrics st)))
          (check lvl3 => 3)
          (check (hash-ref m3 "true_unified_mb") => 5290)
          (check (hash-ref m3 "reclaimable_cold_mb") => 0))
        (reset-memory-governor!)))

    (test-case "2. Live 64L mmap Metal sliced wave feeds verified MADV_DONTNEED cold MB to governor"
      (when (c-kont-backend-available "metal")
        (reset-memory-governor!)
        (reset-layer-slice-continuation-metrics!)
        (apply-memory-envelope-policy! (make-mock-27b-envelope 12))
        (let* ((path (string-append "/tmp/kont_stage13_64l_" (number->string (random-integer 1000000)) ".gguf"))
               (m0   (c-kont-model-create 64 128 4 2 256 64 4 7713)))
          (check (c-kont-model-save-gguf m0 path 0) => 1)
          (c-kont-model-destroy m0)
          (let* ((mq    (c-kont-model-load path "auto" "auto" 4))
                 (bpb   (c-kont-model-kv-block-bytes mq))
                 (arena (c-kont-arena-create 64 bpb))
                 (eng   (c-kont-engine-create "metal" mq arena 2 64))
                 (bctx  (c-kont-batch-ctx-create mq 2 64))
                 (seq   (c-kont-seq-create arena 16)))
            (with-catch (lambda (_e) (void)) (lambda () (delete-file path)))
            (check (engine-supports-layer-slice? mq eng) => #t)
            (let ((cuts (active-layer-slice-cuts mq eng)))
              (check cuts => '(52))
              (c-kont-batch-reset bctx)
              (c-kont-batch-push bctx seq 0 5 #f)
              (let ((ran (execute-live-sliced-wave! eng bctx 64 cuts 1 1 'decode)))
                (check ran => 1)
                ;; Verified MADV_DONTNEED byte span was automatically recorded in governor!
                (let ((m (layer-slice-continuation-metrics)))
                  (check (> (hash-ref m "slice_evict_bytes") 0) => #t)
                  (check (>= (memory-governor-reclaimable-cold-mb)
                             (quotient (hash-ref m "slice_evict_bytes") (* 1024 1024)))
                         => #t))))
            (c-kont-seq-release-all seq)
            (check (c-kont-arena-live-blocks arena) => 0)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (c-kont-arena-destroy arena)
            (c-kont-model-destroy mq)))
        (reset-memory-governor!)))

    (test-case "3. Stage XIV-C warm page-cache startup idle eviction breaks 503 Catch-22 deadlock"
      (when (c-kont-backend-available "metal")
        (reset-memory-governor!)
        (let* ((path (string-append "/tmp/kont_stage14_64l_" (number->string (random-integer 1000000)) ".gguf"))
               (m0   (c-kont-model-create 64 128 4 2 256 64 4 7714)))
          (check (c-kont-model-save-gguf m0 path 0) => 1)
          (c-kont-model-destroy m0)
          (let* ((mq    (c-kont-model-load path "auto" "auto" 4))
                 (bpb   (c-kont-model-kv-block-bytes mq))
                 (arena (c-kont-arena-create 64 bpb))
                 (eng   (c-kont-engine-create "metal" mq arena 2 64))
                 (bctx  (c-kont-batch-ctx-create mq 2 64))
                 (radix (radix-create arena 16))
                 (st    (make-server-state
                          "warm-startup-64l" mq mq '#() arena eng bctx bctx radix
                          4 64 64 bpb 16 64
                          (make-hash-table) (make-hash-table)
                          (make-live-fact-store) (create-graph-kv-store) #f
                          (make-mutex 's14-q) (make-condition-variable 's14-q) '()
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
                          (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
            (with-catch (lambda (_e) (void)) (lambda () (delete-file path)))
            ;; Simulate warm OS page cache at startup on this 64L mmap GGUF (~36 MiB file;
            ;; 18 cold layers [46..64) ~= 10 MiB): phys=10, mmap=36, budget=40, rolling=18.
            ;; Pre-eviction: 10 + 36 = 46 MiB >= 98% of 40 MiB (critical/503).
            ;; ONE idle `memory-governor-tick!` MUST invoke `c-kont-engine-evict-layer-range`
            ;; on [46..64), record >= 8 MiB reclaimable cold bytes, drop `true_uni` below 98%,
            ;; and restore `(memory-governor-admit-allowed?) => #t` without any active request!
            (apply-memory-envelope-policy! (memory-envelope-desc '27b-warm-catch22 40 80 92 98 10 #t 18))
            (memory-governor-set-test-probe! (lambda () (values 10 36)))
            (check (memory-governor-reclaimable-cold-mb) => 0)
            (let ((lvl-after (memory-governor-tick! st '() 1000 (lambda (_s _h) (void)) #t)))
              (check (>= (memory-governor-reclaimable-cold-mb) 8) => #t)
              (check (< lvl-after 3) => #t)
              (check (memory-governor-admit-allowed?) => #t))
            (radix-destroy! radix)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (c-kont-arena-destroy arena)
            (c-kont-model-destroy mq)))
        (reset-memory-governor!)))

    (test-case "4. Stage XV-1 analytic auto-rolling-cold-layers (rolling=0 -> auto rc*) & lookahead overlap"
      ;; Verify pure analytic formula on exact real 27B dimensions (`mmap=5716 MiB, 64L, target=90%`):
      (check (compute-analytic-rolling-cold-layers 192 5716 64 4608 90) => 24)
      (check (compute-analytic-rolling-cold-layers 192 5716 64 5120 90) => 18)
      (check (compute-analytic-rolling-cold-layers 370 5716 64 5120 90) => 20)
      (check (compute-analytic-rolling-cold-layers 192 5716 64 0 90)    => 0)
      (when (c-kont-backend-available "metal")
        (reset-memory-governor!)
        (reset-layer-slice-continuation-metrics!)
        (let* ((path (string-append "/tmp/kont_stage15_64l_" (number->string (random-integer 1000000)) ".gguf"))
               (m0   (c-kont-model-create 64 128 4 2 512 64 4 7715)))
          (check (c-kont-model-save-gguf m0 path 0) => 1)
          (c-kont-model-destroy m0)
          (let* ((mq    (c-kont-model-load path "auto" "auto" 4))
                 (bpb   (c-kont-model-kv-block-bytes mq))
                 (arena (c-kont-arena-create 64 bpb))
                 (eng   (c-kont-engine-create "metal" mq arena 2 64))
                 (bctx  (c-kont-batch-ctx-create mq 2 64))
                 (radix (radix-create arena 16))
                 (seq   (c-kont-seq-create arena 16))
                 (st    (make-server-state
                          "auto-rolling-64l" mq mq '#() arena eng bctx bctx radix
                          4 64 64 bpb 16 64
                          (make-hash-table) (make-hash-table)
                          (make-live-fact-store) (create-graph-kv-store) #f
                          (make-mutex 's15-q) (make-condition-variable 's15-q) '()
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
                          (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
            (with-catch (lambda (_e) (void)) (lambda () (delete-file path)))
            ;; Stage XVI: Exact distinct-page cold-tail index (`ActiveWeightProbe.lean`) monotonicity & minimality!
            (let* ((ct8  (c-kont-model-cold-tail-bytes mq 8))
                   (ct16 (c-kont-model-cold-tail-bytes mq 16))
                   (min-d (c-kont-model-min-cold-tail-layers mq ct8 28)))
              (check (> ct8 0) => #t)
              (check (> ct16 ct8) => #t)
              (check (and (>= min-d 1) (<= min-d 8)) => #t)
              (check (>= (c-kont-model-cold-tail-bytes mq min-d) ct8) => #t))
            ;; Start with rolling=0 (NO operator env var!) inside tight 68 MiB budget on ~66 MiB 64L GGUF
            ;; (~1.03 MiB/layer >= 1 MiB conservative bound -> Lean 4 Theorem 9 holds!).
            ;; Governor MUST analytically derive rc* > 0, evict >= 10 MiB cold tail, and break 503 automatically!
            (apply-memory-envelope-policy! (memory-envelope-desc '27b-zero-config 68 80 92 98 250 #t 0))
            (memory-governor-set-test-probe! (lambda () (values 12 66)))
            (let ((lvl-after (memory-governor-tick! st '() 1000 (lambda (_s _h) (void)) #t)))
              (check (> (memory-governor-rolling-cold-layers) 0) => #t)
              (check (>= (memory-governor-reclaimable-cold-mb) 10) => #t)
              (check (< lvl-after 3) => #t)
              (check (memory-governor-admit-allowed?) => #t)
              ;; Analytic floor MUST NOT be weakened by a lower POO hot-swap while budget > 0!
              (let ((derived-rc (memory-governor-rolling-cold-layers)))
                (apply-memory-envelope-policy! (memory-envelope-desc '27b-tuner-lower 68 80 92 98 250 #t 4))
                (check (memory-governor-rolling-cold-layers) => derived-rc))
              ;; Soft (lvl=1) throttle check: immediate re-tick within probe-ms (250 ms) MUST throttle!
              (let ((t-soft-0 (hash-ref (memory-governor-metrics st) "soft_triggers")))
                (memory-governor-tick! st (list 'dummy-active) 1050 (lambda (_s _h) (void)) #f)
                (check (hash-ref (memory-governor-metrics st) "soft_triggers") => t-soft-0))
              ;; Live sliced wave MUST record `slice_lookahead_overlaps > 0`!
              (let ((cuts (active-layer-slice-cuts mq eng)))
                (check (pair? cuts) => #t)
                (c-kont-batch-reset bctx)
                (c-kont-batch-push bctx seq 0 5 #f)
                (check (execute-live-sliced-wave! eng bctx 64 cuts 1 1 'decode) => 1)
                (check (> (hash-ref (layer-slice-continuation-metrics) "slice_lookahead_overlaps") 0) => #t)))
            (c-kont-seq-release-all seq)
            (check (c-kont-arena-live-blocks arena) => 0)
            (radix-destroy! radix)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (c-kont-arena-destroy arena)
            (c-kont-model-destroy mq)))
        (reset-memory-governor!)))

    (test-case "5. Stage XIV-A / XVII-2 strict Audit0ULP Raw PTQ1_0 (B=1,4,8,16) & Looped 0-ULP Metal parity"
      (when (c-kont-backend-available "metal")
        (check (c-kont-backend-verify-0ulp "metal" 1 11 256 1) => 1)
        (check (c-kont-backend-verify-0ulp "metal" 1 11 256 4) => 1)
        (check (c-kont-backend-verify-0ulp "metal" 1 11 256 8) => 1)
        (check (c-kont-backend-verify-0ulp "metal" 1 11 256 16) => 1)
        (check (c-kont-verify-looped-ptq1-0ulp "metal") => 1)))

    (test-case "6. Stage XVII-2 ActiveWeightProbe.lean safe_charge_iff counterexample, critical shortcut & ring idle advise"
      ;; Exact `27b-weight-paths.org` / `ActiveWeightProbe.lean::safe_charge_iff` counterexample:
      ;; U=5070, C=300, R=4350, other=220 -> sound charge is 4350 (total 4570 >= 4516 crit at 98% of 4608),
      ;; NEVER the unsound `M-C = 4400-300 = 4100` (4320 < 4516)!
      (let* ((chg (safe-active-weight-charge-mb 4350 5070 300))
             (tot (+ 220 chg)))
        (check chg => 4350)
        (check tot => 4570)
        (check (evaluate-memory-pressure-level tot 4608 80 92 98) => 3))
      ;; When R > U - C, cap tightens to U - C (e.g. R=5070, U=5070, C=1300 -> 3770; +220 = 3990 < 4516)
      (check (safe-active-weight-charge-mb 5070 5070 1300) => 3770)
      ;; Zero-syscall critical-only shortcut (`27b-weight-paths.org` exact boundary: +525 safe, +526 unsafe!)
      (check (critical-admission-settled-safe? 220 5070 1300 4608 98) => #t)
      (check (critical-admission-settled-safe? (+ 220 525) 5070 1300 4608 98) => #t)
      (check (critical-admission-settled-safe? (+ 220 526) 5070 1300 4608 98) => #f)
      ;; `kont_batch_advise_spec_ssm_ring_idle` safe no-op on non-SSM / empty ring
      (let* ((st (make-server-state-for-test 8 4096))
             (m  (server-state-model st))
             (e  (server-state-engine st))
             (bc (server-state-bctx st)))
        (check (c-kont-engine-mmap-extent-kb e) => 0)
        (check (c-kont-engine-mmap-resident-bounded-kb e 0 0 1024 2048 4096) => 0)
        (check (c-kont-batch-advise-spec-ssm-ring-idle bc m 0) => 0)
        ;; Stage XVII-3: hard-watermark zero-syscall shortcut & headroom query
        ;; For budget=5120, hard_pct=92 -> ceil(5120*92/100)=4711; U=5717, C=1858 -> U-C=3859
        (check (hard-admission-settled-safe? 851 5717 1858 5120 92) => #t)
        (check (hard-admission-settled-safe? 852 5717 1858 5120 92) => #f)
        (reset-memory-governor!)
        (check (memory-governor-hard-headroom-mb) => #f)
        (configure-memory-governor! 5120 80 92 98 250)
        (memory-governor-set-test-probe! (lambda () (values 600 3859)))
        (check (memory-governor-tick! st '() 1000 (lambda (_s _f) (void)) #t) => 1)
        (check (memory-governor-hard-headroom-mb) => (- 4711 4459))
        (reset-memory-governor!)
        (radix-destroy! (server-state-radix st))
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy e)
        (c-kont-arena-destroy (server-state-arena st))
        (c-kont-model-destroy m)))))

(def (make-server-state-for-test arena-blks bpb)
  (let* ((m     (c-kont-model-create 2 64 2 1 128 32 4 1313))
         (arena (c-kont-arena-create arena-blks bpb))
         (eng   (c-kont-engine-create "cpu" m arena 4 64))
         (bctx  (c-kont-batch-ctx-create m 4 64))
         (radix (radix-create arena 16)))
    (make-server-state
      "mock-27b" m m '#() arena eng bctx bctx radix
      8 256 arena-blks bpb 16 64
      (make-hash-table) (make-hash-table)
      (make-live-fact-store) (create-graph-kv-store) #f
      (make-mutex 's13-q) (make-condition-variable 's13-q) '()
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
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
