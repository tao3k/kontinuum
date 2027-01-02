;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Data Six-Preset Multi-Operator Wave Profiler, Three-Tier EMMU Residency
;;; Suite & Super32 Epistemic Attention Verification Suite
;;; (`t/yanxu/Kernel/tile-crucible/real-data-wave-timing-test.ss`).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ .cc .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export real-data-wave-timing-test)

(def %wt-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%find-mode-rcpt (rcpts : :list) (mode : :symbol))
  (let lp ((xs rcpts))
    (cond ((null? xs) #f)
          ((eq? (.@ (car xs) sync-mode) mode) (car xs))
          (else (lp (cdr xs))))))

(def real-data-wave-timing-test
  (test-suite "Real-Data 6-Preset Wave Profiler, 3-Tier EMMU Residency & Super32 CoW Attention"

    (test-case "1. Real-data GGUF quantized (q4_0, q8_0, q2_lm64) & IEEE-754 FP32 seeding + FNV-1a readback audit"
      (let* ((wq4 (seed-real-quant-weights-u8 'q4_0 360 #x517CC1B7))
             (wq8 (seed-real-quant-weights-u8 'q8_0 340 #x517CC1B7))
             (wq2 (seed-real-quant-weights-u8 'q2_lm64 360 #x517CC1B7))
             (xf  (seed-real-f32-tensor-u8 128 amplitude: 0.75 seed: #x243F6A88))
             (xf2 (seed-real-f32-tensor-u8 128 amplitude: 0.75 seed: #x99887766)))
        (check (u8vector-length wq4) => 360)
        (check (u8vector-length wq8) => 340)
        (check (u8vector-length wq2) => 360)
        (let-values (((d1 nz1 bad1) (audit-f32-output-buffer-u8 xf))
                     ((d2 nz2 bad2) (audit-f32-output-buffer-u8 xf2)))
          (check (> d1 0) => #t)
          (check (not (= d1 d2)) => #t)
          (check nz1 => 128)
          (check nz2 => 128)
          (check bad1 => 0)
          (check bad2 => 0))))

    (test-case "2. DefaultDecodeSubgraphWaveSpec.: 4-mode timing & Megakernel SRAM overflow rejection"
      (let* ((mock-act  (make-deterministic-mock-tape-actuator
                          base-ns-per-dispatch: 18000 cb-commit-overhead-ns: 9500))
             (rep       (compare-wave-boundary-modes!
                          DefaultDecodeSubgraphWaveSpec.
                          actuator: mock-act warmup-iters: 1 timed-iters: 2))
             (over-spec (.cc DefaultDecodeSubgraphWaveSpec.
                             combined-sram-bytes: 49152 combined-icache-ops: 88))
             (over-rep  (compare-wave-boundary-modes!
                          over-spec actuator: mock-act warmup-iters: 0 timed-iters: 2)))
        (check (element? WaveBoundaryComparisonReportContract rep) => #t)
        (check (.@ rep winner-sync-mode) => 'fused-in-register)
        (check (> (.@ rep speedup-vs-drain) 1.2) => #t)
        (let ((r-fus-over (%find-mode-rcpt (.@ over-rep mode-receipts) 'fused-in-register)))
          (check (.@ r-fus-over admitted?) => #f)
          (check (.@ r-fus-over reason) => 'megakernel-codebook-ceiling-exceeded))))

    (test-case "3. Three-Tier EMMU Residency Suite: warm-uma->hot-gpu, cold-bitplane->hot-gpu & packstore->warm-uma"
      (let* ((mock-act (make-deterministic-mock-tape-actuator
                         base-ns-per-dispatch: 18000 cb-commit-overhead-ns: 9500))
             (suite    (compare-all-cross-tier-migrations!
                         actuator: mock-act warmup-iters: 1 timed-iters: 2))
             (r-uma    (.@ suite warm-uma-to-hot-gpu))
             (r-cold   (.@ suite cold-bitplane-to-hot-gpu))
             (r-pack   (.@ suite packstore-to-warm-uma)))
        (check (element? CrossTierResidencySuiteReportContract suite) => #t)
        (check (.@ suite all-silent-blocked?) => #t)
        (check (.@ suite all-digest-parity?) => #t)
        (check (.@ suite all-cow-intact?) => #t)
        (check (.@ suite transition-count) => 3)
        (check (> (.@ suite total-staging-bytes-saved) 350000) => #t)
        (check (.@ r-uma clos-resolved-migration) => 'emmu/zero-copy-uma-map)
        (check (< (.@ r-uma zero-copy-uma-us) (.@ r-uma explicit-staged-us)) => #t)
        (check (.@ r-cold clos-resolved-migration) => 'emmu/stream-bitplane-unpack)
        (check (< (.@ r-cold zero-copy-uma-us) (.@ r-cold explicit-staged-us)) => #t)
        (check (.@ r-cold cow-parent-intact?) => #t)
        (check (.@ r-pack clos-resolved-migration) => 'emmu/async-mmap-page-in)
        (check (< (.@ r-pack zero-copy-uma-us) (.@ r-pack explicit-staged-us)) => #t)))

    (test-case "4. RecurrentGdnTileOp. & AttentionSuperTileOp.: 5-Backend AST, MSL CST & 0-ULP CoW Parent Immutability"
      (let* ((gdn-op   (.@ RecurrentGdnCowEvolutionWaveSpec. producer-op))
             (sup-op   (.@ AttentionSuperIntervalPruneWaveSpec. producer-op))
             (gdn-msl  (stage-tile-op-metal-msl gdn-op))
             (sup-msl  (stage-tile-op-metal-msl sup-op))
             (mock-act (make-deterministic-mock-tape-actuator
                         base-ns-per-dispatch: 15000 cb-commit-overhead-ns: 9500))
             (gdn-rep  (compare-wave-boundary-modes!
                         RecurrentGdnCowEvolutionWaveSpec.
                         actuator: mock-act warmup-iters: 1 timed-iters: 2))
             (sup-rep  (compare-wave-boundary-modes!
                         AttentionSuperIntervalPruneWaveSpec.
                         actuator: mock-act warmup-iters: 1 timed-iters: 2))
             (sup-swp  (run-tile-crucible-sweep! EpistemicSuperAttentionCrucible.)))
        (check (> (string-length gdn-msl) 512) => #t)
        (check (> (string-length sup-msl) 512) => #t)
        (check (length (map (lambda (L) (.call sup-op .emit-ast L)) (all-tile-lowerings))) => 5)
        (let ((g-fus  (%find-mode-rcpt (.@ gdn-rep mode-receipts) 'fused-in-register))
              (g-lamp (%find-mode-rcpt (.@ gdn-rep mode-receipts) 'tile-lamport-overlap))
              (s-fus  (%find-mode-rcpt (.@ sup-rep mode-receipts) 'fused-in-register))
              (s-lamp (%find-mode-rcpt (.@ sup-rep mode-receipts) 'tile-lamport-overlap))
              (s-drn  (%find-mode-rcpt (.@ sup-rep mode-receipts) 'completion-drain)))
          (check (.@ g-fus admitted?) => #f)
          (check (.@ g-fus reason) => 'destructive-stateful-cow-fusion-forbidden)
          (check (.@ g-lamp cow-parent-intact?) => #t)
          (check (.@ s-fus admitted?) => #f)
          (check (.@ s-fus reason) => 'megakernel-codebook-ceiling-exceeded)
          (check (.@ s-lamp admitted?) => #t)
          (check (.@ s-lamp cow-parent-intact?) => #t)
          (check (< (.@ s-lamp measured-wave-us) (.@ s-drn measured-wave-us)) => #t))
        (check (.@ sup-swp admitted?) => #t)
        (check (.@ sup-swp all-invariants-ok?) => #t)))

    (test-case "5. HTTP `/v1/tile-crucible/measure-wave` serves all 6 wave presets & `compare_all_tiers`"
      (let ((coord (make-quiescent-catalog-coordinator
                     initial-machine: (load-machine-profile 'macos-apple-pro)
                     publish-process-wide?: #f)))
        (for-each
          (lambda (preset-nm)
            (let-values (((code _ct body)
                          (dispatch-tile-crucible-http-route
                            "POST" "/v1/tile-crucible/measure-wave"
                            (json->string (hash ("wave_preset" preset-nm)
                                                ("actuator_mode" "mock")
                                                ("warmup_iters" 0) ("timed_iters" 2)))
                            coordinator: coord)))
              (check code => 200)
              (let ((ht (string->json body %wt-json-opts)))
                (check (hash-get ht "ok") => #t)
                (check (> (hash-get ht "speedup_vs_drain") 1.0) => #t))))
          +wave-timing-preset-ids+)
        (let-values (((acode _act abody)
                      (dispatch-tile-crucible-http-route
                        "POST" "/v1/tile-crucible/measure-wave"
                        (json->string (hash ("compare_all_tiers" #t) ("actuator_mode" "mock")))
                        coordinator: coord)))
          (check acode => 200)
          (let ((aht (string->json abody %wt-json-opts)))
            (check (hash-get aht "ok") => #t)
            (check (hash-get aht "all_silent_blocked") => #t)
            (check (hash-get aht "all_digest_parity") => #t)
            (check (hash-get aht "transition_count") => 3)))))))
