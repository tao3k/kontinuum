;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component-Scoped PBT for Hardware-Agnostic Shannon Predictive Entropy &
;;; Beyond-Bandwidth `BPAT` Decode Optimality (`SB-1..SB-12`) + 10 Backward-Search
;;; Counterexample Refutations (`[RED-NEG-SB-1..10]`).

(import :std/test
        (only-in :clan/poo/object .@ .def)
        (only-in :tao3k/kontinuum/std/cjk/objects
                 +CJK-FLAG-IDEOGRAPH+ +CJK-FLAG-PUNCT+ +CJK-FLAG-SENTENCE-END+
                 cjk-ideograph-codepoint? cjk-punct-codepoint? cjk-sentence-end-codepoint?
                 cjk-classify-utf8-token cjk-utf8-token-flags cjk-plan-shortlist-quota
                 cjk-shortlist-quota-cjk-total cjk-shortlist-quota-cjk-single-hanzi
                 cjk-shortlist-quota-cjk-multi cjk-shortlist-quota-ascii cjk-shortlist-quota-raw-byte)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/features/cjk-stability/types
                 make-cjk-stability-policy
                 cjk-stability-verdict-cjk-clause-periodic?
                 cjk-stability-verdict-any-periodic?
                 cjk-stability-verdict-hard-stop?
                 cjk-stability-verdict-cjk-density-pct)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/features/cjk-stability/objects
                 CjkStabilityPolicy. admissible-cjk-stability-policy?
                 create-cjk-stability-observer cjk-stability-observer-evaluate!
                 cjk-stability-observer-rollback! cjk-stability-observer-tail-len
                 cjk-stability-observer-early-saddle-tokens
                 cjk-stability-observer-paragraph-loop-tokens
                 cjk-stability-observer-ngram-breaker-tokens
                 create-cjk-horizon-ngram-ring cjk-horizon-ngram-ring-advance-turn!
                 cjk-horizon-ngram-ring-observe-4gram! cjk-horizon-ngram-ring-observe-observer!
                 cjk-horizon-ngram-ring-query-ban-tokens cjk-horizon-ngram-ring-keys)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-tape-prewarm/tape-prewarm
                 inram-warm-prime-batch)
        (only-in :tao3k/kontinuum/models/mtl-graph/compiler
                 mtp-uma-compile-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock
                 HeadroomOverclockEngine. MoeHeadroomOverclockPolicy.)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-feature-assembly
                 full-rt-feature-enabled?)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-asymmetric-row-floors
                 wavefront-inram-dflash-asymmetric-floor-rank)
        (only-in :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
                 +stream-cert-min-margin-milli+
                 +stream-cert-min-margin-asym-span-milli+
                 stream-next-cert-state
                 asymmetric-stream-next-cert-state)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
                 dflash-clean-obs-update-admissible?
                 dflash-asymmetric-tau-lane
                 dflash-init-tau-for-regime
                 dflash-frspec-head-size
                 dflash-plan-frspec-tail-pin!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
                 MtpSpeculativeRoiPolicy. OverramMtpSpeculativeRoiPolicy.
                 DflashSpeculativeRoiPolicy. SuffixSpeculativeRoiPolicy.
                 speculative-roi-policy-valid?
                 make-speculative-roi-gate-from-policy
                 speculative-roi-gate-probe-waves
                 speculative-roi-gate-max-backoff
                 speculative-roi-gate-reset!
                 speculative-roi-gate-admit?
                 speculative-roi-gate-observe!
                 speculative-roi-gate-skip-rem
                 speculative-roi-gate-backoff-cur
                 speculative-roi-gate-roi-skips
                 speculative-roi-gate-mode)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/cjk-trace-jit-tier
                 cjk-trace-jit-anchor-admissible? cjk-trace-jit-wave-cap
                 cjk-trace-jit-maxwell-admit? cjk-trace-jit-tier-create
                 cjk-trace-jit-tier-set-flags-fn! cjk-trace-jit-tier-seed-prompt!
                 cjk-trace-jit-tier-harvest-ring! cjk-trace-jit-tier-peek)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
                 create-trace-jit-wave-bridge trace-jit-bridge-set-cjk-flags-fn!
                 trace-jit-bridge-seed-tokens! trace-jit-bridge-peek-chain!
                 trace-jit-bridge-observe-committed!)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-gql-compress-core
                 ics-turn-needs-folding? ics-format-omitted-range-stub)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/live-stream-adapter
                 ect-stream-create-guard ect-stream-classify-token!
                 ect-stream-open-think-tok ect-stream-core-close-tok
                 ect-stream-post-close-ban-toks ect-stream-force-close-ready?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 create-jacobi-device-driver jacobi-device-observe-external-tokens!
                 jacobi-device-set-post-close-ban-toks! jacobi-device-set-eos-exclude-toks!
                 jacobi-device-escape-ood-exhausted?
                 jacobi-device-mtp-roi-admit? jacobi-device-mtp-observe!
                 jacobi-device-set-escape-directive! jacobi-device-set-soft-ban-toks!
                 jacobi-device-hard-escape-active?
                 jacobi-device-escape-active?
                 jacobi-device-pruner-for-b1
                 jacobi-device-observe-b1-pruner-us!)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy
                 +telemetry-payload-max-bytes+)
        (only-in :tao3k/kontinuum/runtime/residency/features/bpat-wave-solver/solver
                 bpat-closed-loop-verify-cap)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy
                 ShannonBpatDecodeOptimalityPolicy.
                 shannon-bpat-observer-admissible?
                 shannon-bpat-stability-observer-admissible?
                 shannon-bpat-compute-residency-admissible?
                 shannon-bpat-pruner-roi-admissible?
                 shannon-bpat-coalesced-moe-required?
                 shannon-bpat-mcone-width-admissible?
                 shannon-bpat-safe-collapse-width
                 shannon-bpat-inram-prefill-chunk-cap
                 shannon-bpat-live-turn-ttft-admissible?
                 shannon-bpat-resident-breaker-avail
                 shannon-bpat-birth-swapout-rate
                 shannon-bpat-dflash-live-wiring-admissible?
                 shannon-bpat-inram-cert-dispatch-mode
                 shannon-bpat-c4-sync-tap-preserved?
                 shannon-bpat-dflash-tap-dyadic-eligible?
                 shannon-bpat-dflash-safe-prefill-rows
                 shannon-bpat-dflash-lazy-stash-safe?
                 shannon-bpat-live-bridge-init-rank
                 shannon-bpat-mimo-split-zero-wipe-safe?
                 shannon-bpat-greedy-sensor-poll-rows
                 shannon-bpat-greedy-closed-loop-cert-safe?
                 shannon-bpat-softcap-apply-safe?
                 shannon-bpat-dflash-cooldown-policy-safe?
                 shannon-bpat-prewarm-verify-closure-safe?
                 shannon-bpat-code-fence-cert-safe?
                 shannon-bpat-warm-path-closure-safe?
                 shannon-bpat-coal-ind-reg-lean-safe?
                 shannon-bpat-inram-pareto-use-coal?
                 shannon-bpat-pre-turn-breaker-liveness-safe?
                 shannon-bpat-live-swapout-effective
                 shannon-bpat-breaker-denial-diagnostic-safe?
                 shannon-bpat-cjk-shortlist-safe?
                 shannon-bpat-dflash-cal-scale-milli
                 shannon-bpat-dflash-adaptive-cooldown
                 shannon-bpat-dflash-canary-backoff-next
                 shannon-bpat-abliterated-stability-guard-safe?
                 shannon-bpat-cjk-trace-jit-preempts-dflash?
                 shannon-bpat-live-tape-prewarm-covers?
                 shannon-bpat-utf8-flush-safe-emit-len
                 shannon-bpat-cjk-short-ideograph-loop?
                 shannon-bpat-achieves-gain?)
        (only-in :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
                 make-residency-circuit-breaker circuit-breaker-ingest-telemetry!
                 circuit-breaker-snapshot-budget adaptive-breaker-budget-admit-gpu-wave?
                 adaptive-breaker-budget-state)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile
                 model-profile-abliterated?
                 model-profile-dynamical-stability-features
                 model-profile-cjk-stability-enabled?
                 Llama4MoeModelProfile.
                 UncensoredModelStabilityMixin.)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot active-serve-dynamical-stability-enabled-for-profile?)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/features/speculative-loop-veto/objects detect-periodic-token-tail?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/shortlist emmu-shortlist-build-ranked-core)
        (only-in :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
                 gguf-mmap-store-cold-lookup-bytes
                 gguf-mmap-store-compute-bytes))

(export shannon-bpat-decode-optimality-pbt-test)

(def shannon-bpat-decode-optimality-pbt-test
  (test-suite "Shannon Predictive Entropy Beyond-Bandwidth BPAT Decode Optimality PBT"
    (test-case "SB-1..2: Dimensionless JSON prototype & Maxwell's Demon refutations"
      (let ((pol ShannonBpatDecodeOptimalityPolicy.))
        (check (.@ pol max-observer-cost-ratio-bps) => 900)
        (check (.@ pol max-stability-observer-pct) => 2)
        (check (.@ pol inram-compute-max-ram-pct) => 72)
        ;; RED-NEG-SB-1: Pure B=1 serial sweep cannot exceed 1.0x BPAT gain (>10300 bps)
        (check (shannon-bpat-achieves-gain? 10000 10000 (.@ pol min-bpat-gain-bps)) => #f)
        ;; RED-NEG-SB-2: Heavy 70% DFlash / 75% full-depth self-draft rejected by Maxwell's Demon
        (check (shannon-bpat-observer-admissible? 7000) => #f)
        (check (shannon-bpat-observer-admissible? 7500) => #f)
        (check (shannon-bpat-observer-admissible? 540) => #t)
        (check (shannon-bpat-observer-admissible? 900) => #t)
        ;; RED-NEG-SB-9: ADS-2a stability observer strictly <= 2%
        (check (shannon-bpat-stability-observer-admissible? 2) => #t)
        (check (shannon-bpat-stability-observer-admissible? 7) => #f)))

    (test-case "SB-3..5: Pruner ROI guard, Cold-PLE decoupling & Coalesced MoE"
      ;; RED-NEG-SB-4: Negative-ROI LM-Head pruner (B=1 31.9>29.1, B=8 100.2>58.2) strictly rejected
      (check (shannon-bpat-pruner-roi-admissible? 29100 31910) => #f)
      (check (shannon-bpat-pruner-roi-admissible? 58150 100220) => #f)
      (check (shannon-bpat-pruner-roi-admissible? 29100 24000) => #t)
      ;; RED-NEG-SB-3: Cold O(1) PLE decoupled -> 35B compute (21572 MiB / 32768 = 65.8% <= 72%) admitted,
      ;; conflated total (33779 MiB / 32768 = 103% > 72%) rejected!
      (check (shannon-bpat-compute-residency-admissible? 21572 32768 0) => #t)
      (check (shannon-bpat-compute-residency-admissible? 16170 32768 0) => #t)
      (check (shannon-bpat-compute-residency-admissible? 33779 32768 0) => #f)
      (check (shannon-bpat-compute-residency-admissible? 21572 32768 50) => #f)
      ;; Safe non-store fallback for gguf-mmap-store helpers
      (check (gguf-mmap-store-cold-lookup-bytes #f) => 0)
      (check (gguf-mmap-store-compute-bytes #f) => 0)
      ;; RED-NEG-SB-5: Coalesced MoE required across B in 2..16
      (check (shannon-bpat-coalesced-moe-required? 1) => #f)
      (check (shannon-bpat-coalesced-moe-required? 4) => #t)
      (check (shannon-bpat-coalesced-moe-required? 8) => #t)
      (check (shannon-bpat-coalesced-moe-required? 16) => #t))

    (test-case "SB-7..12: ADS-7 pathological-entropy firewall & M-Cone >4.5x BPAT gain"
      ;; RED-NEG-SB-8: Abliterated loop veto collapses width strictly to 1; healthy passes W unchanged
      (check (shannon-bpat-safe-collapse-width #t #t 8) => 1)
      (check (shannon-bpat-safe-collapse-width #t #t 16) => 1)
      (check (shannon-bpat-safe-collapse-width #t #f 8) => 8)
      (check (shannon-bpat-safe-collapse-width #f #t 8) => 8)
      ;; M-Cone width bounds & dimensionless >4.5x (26B) / >5.0x (35B) BPAT gain
      (check (shannon-bpat-mcone-width-admissible? 2) => #f)
      (check (shannon-bpat-mcone-width-admissible? 4) => #t)
      (check (shannon-bpat-mcone-width-admissible? 8) => #t)
      (check (shannon-bpat-mcone-width-admissible? 16) => #t)
      (check (shannon-bpat-achieves-gain? 80000 17500 45000) => #t)  ;; 26B W=8: 4.57x
      (check (shannon-bpat-achieves-gain? 80000 15100 50000) => #t)  ;; 35B W=8: 5.30x
      (check (shannon-bpat-achieves-gain? 100000 17500 55000) => #t) ;; 26B unified: 5.71x
      (check (shannon-bpat-achieves-gain? 100000 15100 65000) => #t)) ;; 35B unified: 6.62x

    (test-case "SB-13..14: In-RAM prefill chunk-cap conservation & live TTFT guard"
      ;; SB-13: In-RAM strided preserves 1024 under normal/WARNING pressure; CRITICAL/over-RAM -> 64
      (check (shannon-bpat-inram-prefill-chunk-cap #t 0 512) => 1024)
      (check (shannon-bpat-inram-prefill-chunk-cap #t 1 512) => 1024)
      (check (shannon-bpat-inram-prefill-chunk-cap #t 2 512) => 64)
      (check (shannon-bpat-inram-prefill-chunk-cap #f 0 512) => 512)
      (check (shannon-bpat-inram-prefill-chunk-cap #f 1 512) => 64)
      ;; SB-14: Live TTFT forbids unprimed warm residency or synchronous aux load on live turn
      (check (shannon-bpat-live-turn-ttft-admissible? #t #f) => #t)
      (check (shannon-bpat-live-turn-ttft-admissible? #f #f) => #f)
      (check (shannon-bpat-live-turn-ttft-admissible? #t #t) => #f))

    (test-case "SB-15..16: Resident-model breaker safety & live IDWR DFlash wiring"
      ;; SB-15 + SB-31b: Healthy idle 32 GiB Mac never clamped down; resident model with >=256MiB & >=15% stays degraded (not false 500 open)
      (check (shannon-bpat-resident-breaker-avail 16384 32768 50 0 4569) => 16384)
      (check (fx>= (shannon-bpat-resident-breaker-avail 1769 32768 50 1 4569) 3046) => #t)
      (check (fx>= (shannon-bpat-resident-breaker-avail 600 32768 40 1 4569) 3046) => #t)
      ;; Fail-closed on critical pressure, <256 MiB emergency floor, or <15% kernel-free headroom
      (check (shannon-bpat-resident-breaker-avail 1769 32768 50 2 4569) => 1769)
      (check (shannon-bpat-resident-breaker-avail 128 32768 50 1 4569) => 128)
      (check (shannon-bpat-resident-breaker-avail 1769 32768 10 1 4569) => 1769)
      ;; Birth cold-prime swapout burst suppressed; live refresh ALWAYS fail-closed
      (check (shannon-bpat-birth-swapout-rate #t 6017 1769 50 1) => 0)
      (check (shannon-bpat-birth-swapout-rate #f 128 1769 50 1) => 128)
      (check (shannon-bpat-birth-swapout-rate #t 128 128 50 1) => 128)
      ;; SB-16: DFlash live wiring rejects naive 0..8191 shortlist, BOS-only grounding, detached gov
      (check (shannon-bpat-dflash-live-wiring-admissible? #f #t #t 19 512 19) => #t)
      (check (shannon-bpat-dflash-live-wiring-admissible? #f #f #t 19 512 19) => #f)
      (check (shannon-bpat-dflash-live-wiring-admissible? #f #t #t 19 512 1) => #f)
      (check (shannon-bpat-dflash-live-wiring-admissible? #f #t #f 19 512 19) => #f))

    (test-case "SB-17..21: Cert-aware inram dispatch, C4 tap preservation, dyadic tap, lazy stash & bridge init"
      ;; SB-17: Fused-GU B=2..16 under BoundedKl/Argmax -> coalesced-ind-1cb; ZeroUlpExact/prefill/split-GU -> grouped-gemm-1cb
      (check (shannon-bpat-inram-cert-dispatch-mode #t #f #t #t 8 8 45875) => 'coalesced-ind-1cb)
      (check (shannon-bpat-inram-cert-dispatch-mode #t #f #t #t 12 8 45875) => 'coalesced-ind-1cb)
      (check (shannon-bpat-inram-cert-dispatch-mode #t #f #t #t 16 8 45875) => 'coalesced-ind-1cb)
      (check (shannon-bpat-inram-cert-dispatch-mode #t #f #t #t 8 8 52429) => 'coalesced-ind-1cb)
      (check (shannon-bpat-inram-cert-dispatch-mode #t #f #t #t 8 8 65536) => 'grouped-gemm-1cb)
      (check (shannon-bpat-inram-cert-dispatch-mode #t #f #t #t 16 8 65536) => 'grouped-gemm-1cb)
      (check (shannon-bpat-inram-cert-dispatch-mode #t #f #t #t 32 8 45875) => 'grouped-gemm-1cb)
      (check (shannon-bpat-inram-cert-dispatch-mode #t #t #f #t 4 8 45875) => 'grouped-gemm-1cb)
      (check (shannon-bpat-inram-cert-dispatch-mode #t #f #t #t 1 8 45875) => 'indirect-1cb)
      ;; SB-18: C4 sync preserves registered post-tap hook with zero double-invoke
      (check (shannon-bpat-c4-sync-tap-preserved? #t #t #f) => #t)
      (check (shannon-bpat-c4-sync-tap-preserved? #t #f #f) => #f)
      (check (shannon-bpat-c4-sync-tap-preserved? #t #t #t) => #f)
      ;; SB-19: Dyadic DFlash tap <= 448 & bounded last-chunk prefill grounding
      (check (shannon-bpat-dflash-tap-dyadic-eligible? 53 448) => #t)
      (check (shannon-bpat-dflash-tap-dyadic-eligible? 1024 448) => #f)
      (check (shannon-bpat-dflash-safe-prefill-rows 3300 228 448 896) => 228)
      ;; SB-20: Disjoint lazy B=1 stash FIFO conservation (`0 B` extra RAM)
      (check (shannon-bpat-dflash-lazy-stash-safe? 23 12 35 448 448 64 512) => #t)
      (check (shannon-bpat-dflash-lazy-stash-safe? 23 11 35 448 448 64 512) => #f)
      (check (shannon-bpat-dflash-lazy-stash-safe? 23 1 24 512 448 64 512) => #f)
      ;; SB-21: Live bridge init preserves think-oopp BoundedKl & snaps on protected span
      (check (shannon-bpat-live-bridge-init-rank 0 2 #f) => 0)
      (check (shannon-bpat-live-bridge-init-rank 1 2 #f) => 1)
      (check (shannon-bpat-live-bridge-init-rank 0 2 #t) => 2)
      ;; SB-22: Stack-depth-invariant composable subtag prevents +1,333/turn global tape wipes
      (check (shannon-bpat-mimo-split-zero-wipe-safe? 0 #t #f) => #t)
      (check (shannon-bpat-mimo-split-zero-wipe-safe? 1 #t #f) => #t)
      (check (shannon-bpat-mimo-split-zero-wipe-safe? 1 #t #t) => #f)
      (check (shannon-bpat-mimo-split-zero-wipe-safe? 1 #f #f) => #f)
      ;; SB-23: Committed-span LogitEntropySensor polling & greedy closed-loop tri-parity
      (check (shannon-bpat-greedy-sensor-poll-rows 3 8) => 3)
      (check (shannon-bpat-greedy-closed-loop-cert-safe? 3 3 8 #t #t) => #t)
      (check (shannon-bpat-greedy-closed-loop-cert-safe? 8 3 8 #t #t) => #f)
      (check (shannon-bpat-greedy-closed-loop-cert-safe? 3 3 8 #f #t) => #f)
      (check (shannon-bpat-greedy-closed-loop-cert-safe? 3 3 8 #t #f) => #f))

    (test-case "SB-24..27: Single softcap, single-owner DFlash cooldown, zero-wipe verify prewarm & code-fence margin cert"
      ;; SB-24: Single softcap exact softmax norm (rejects double-softcap collapse)
      (check (shannon-bpat-softcap-apply-safe? #t 1) => #t)
      (check (shannon-bpat-softcap-apply-safe? #f 0) => #t)
      (check (shannon-bpat-softcap-apply-safe? #t 2) => #f)
      (check (shannon-bpat-softcap-apply-safe? #t 0) => #f)
      ;; SB-25: Single-owner bounded outer DFlash cooldown (rejects inner=8 + outer=12 116-wave deadlock)
      (check (shannon-bpat-dflash-cooldown-policy-safe? 0 12 #t #t) => #t)
      (check (shannon-bpat-dflash-cooldown-policy-safe? 8 12 #t #t) => #f)
      (check (shannon-bpat-dflash-cooldown-policy-safe? 0 12 #f #t) => #f)
      ;; SB-26: Prewarm covers {1,4,8,12,16} lm=T & unified-cert-tape pre-armed (0 wipes)
      (check (shannon-bpat-prewarm-verify-closure-safe? #t #t 0) => #t)
      (check (shannon-bpat-prewarm-verify-closure-safe? #f #t 0) => #f)
      (check (shannon-bpat-prewarm-verify-closure-safe? #t #f 1) => #f)
      ;; SB-27: Delayed-sensor code-fence exactness conservation (strictly ZeroUlpExact = 2 inside code fence!)
      (check (shannon-bpat-code-fence-cert-safe? #t 1 2) => #t)
      (check (shannon-bpat-code-fence-cert-safe? #f 1 1) => #t)
      (check (shannon-bpat-code-fence-cert-safe? #f 1 0) => #t)
      (check (shannon-bpat-code-fence-cert-safe? #t 1 1) => #f)
      (check (shannon-bpat-code-fence-cert-safe? #t 1 0) => #f)
      ;; SB-28: Warm-path closure (env propagation, close-before-reap, optional stage isolation, structured error, live AOT fingerprint)
      (check (shannon-bpat-warm-path-closure-safe? #t #t #t #t #t) => #t)
      (check (shannon-bpat-warm-path-closure-safe? #f #t #t #t #t) => #f)
      (check (shannon-bpat-warm-path-closure-safe? #t #f #t #t #t) => #f)
      (check (shannon-bpat-warm-path-closure-safe? #t #t #f #t #t) => #f)
      (check (shannon-bpat-warm-path-closure-safe? #t #t #t #f #t) => #f)
      (check (shannon-bpat-warm-path-closure-safe? #t #t #t #t #f) => #f)
      ;; SB-29: Register-lean split-stream Coalesced-Ind bounds & grid-stride parity
      (check (shannon-bpat-coal-ind-reg-lean-safe? 128 4 8 8192 4 4 4 8 8 8) => #t)
      (check (shannon-bpat-coal-ind-reg-lean-safe? 128 8 12 8192 16 8 8 16 16 16) => #f)
      (check (shannon-bpat-coal-ind-reg-lean-safe? 128 4 8 8192 8 4 4 8 8 8) => #f)
      (check (shannon-bpat-coal-ind-reg-lean-safe? 128 4 8 8192 4 4 4 16 16 8) => #f)
      ;; SB-30: Exact silicon Pareto boundary (B < min-gb -> all certs Coal-Ind; B >= min-gb -> BKL Coal-Ind, Argmax/Exact Grouped-GEMM)
      (check (shannon-bpat-inram-pareto-use-coal? #f #t 4 8 65536) => #t)
      (check (shannon-bpat-inram-pareto-use-coal? #f #t 4 8 52429) => #t)
      (check (shannon-bpat-inram-pareto-use-coal? #f #t 8 8 39322) => #t)
      (check (shannon-bpat-inram-pareto-use-coal? #f #t 8 8 52429) => #f)
      (check (shannon-bpat-inram-pareto-use-coal? #f #t 16 8 52429) => #f)
      (check (shannon-bpat-inram-pareto-use-coal? #f #t 16 8 65536) => #f)
      ;; SB-31: Pre-turn open-breaker refresh, bounded non-ratchet cooldown, background swap filter & structured diagnostic
      (check (shannon-bpat-pre-turn-breaker-liveness-safe? #t #t 500 500) => #t)
      (check (shannon-bpat-pre-turn-breaker-liveness-safe? #t #f 500 500) => #f)
      (check (shannon-bpat-pre-turn-breaker-liveness-safe? #t #t 500 16000) => #f)
      (check (shannon-bpat-live-swapout-effective 3 1 4569 4569) => 0)
      (check (shannon-bpat-live-swapout-effective 64 1 4569 4569) => 64)
      (check (shannon-bpat-live-swapout-effective 3 2 4569 4569) => 3)
      (check (shannon-bpat-breaker-denial-diagnostic-safe? #t 0) => #t)
      (check (shannon-bpat-breaker-denial-diagnostic-safe? #f 48) => #t)
      (check (shannon-bpat-breaker-denial-diagnostic-safe? #f 0) => #f)
      ;; Live breaker test: repeated polling while `'open` must NOT ratchet cooldown to 16s!
      (let* ((cb (make-residency-circuit-breaker 32768 unified?: #t init-avail-mib: 16384 base-cooldown-ms: 500)))
        (check (circuit-breaker-ingest-telemetry! cb 16384 128 0 0 #f 1000000) => 'open)
        ;; Repeated open-state refreshes do NOT ratchet cooldown past 500ms from last trip!
        (check (circuit-breaker-ingest-telemetry! cb 16384 128 0 0 #f 1100000) => 'open)
        (check (circuit-breaker-ingest-telemetry! cb 16384 128 0 0 #f 1200000) => 'open)
        (check (circuit-breaker-ingest-telemetry! cb 16384 128 0 0 #f 1300000) => 'open)
        ;; At t=1800ms (500ms after t=1300ms, NOT 16000ms!), clean refresh recovers to `'half-open`!
        (circuit-breaker-ingest-telemetry! cb 16384 0 0 0 #f 1800000)
        (let ((b (circuit-breaker-snapshot-budget cb #f #f #f 1800000)))
          (check (adaptive-breaker-budget-admit-gpu-wave? b) => #t)
          (check (adaptive-breaker-budget-state b) => 'half-open)))
      ;; SB-32: Single-char-first CJK shortlist captures upper-tail 3-byte Hanzi + empirical DFlash calibration
      (check (shannon-bpat-cjk-shortlist-safe? 32768 640 7000 4800 19000 #t) => #t)
      (check (shannon-bpat-cjk-shortlist-safe? 32768 640 0 8519 22282 #f) => #f)
      (check (shannon-bpat-dflash-cal-scale-milli 720) => 1000)
      (check (fx< (shannon-bpat-dflash-cal-scale-milli 400) 650) => #t)
      (check (shannon-bpat-dflash-adaptive-cooldown 720 8 20) => 8)
      (check (shannon-bpat-dflash-adaptive-cooldown 450 8 20) => 20)
      ;; Synthetic upper-tail single-char CJK test (tid=2000..2009 are 3-byte CJK after multi-char CJK at 10..99!)
      (let* ((sl (emmu-shortlist-build-ranked-core
                   2020 40
                   (lambda (tid buf)
                     (cond
                       ((and (fx>= tid 10) (fx< tid 100))
                        ;; 6-byte multi-char CJK (2 Hanzi)
                        (u8vector-set! buf 0 #xE4) (u8vector-set! buf 1 #xB8) (u8vector-set! buf 2 #xAD)
                        (u8vector-set! buf 3 #xE6) (u8vector-set! buf 4 #x96) (u8vector-set! buf 5 #x87) 6)
                       ((and (fx>= tid 2000) (fx< tid 2010))
                        ;; 3-byte single-char CJK in upper tail
                        (u8vector-set! buf 0 #xE7) (u8vector-set! buf 1 #x9A) (u8vector-set! buf 2 #x84) 3)
                       (else (u8vector-set! buf 0 97) (u8vector-set! buf 1 98) 2)))
                   0.5 0.3 '()))
             (has-tail-cjk1? (let lp ((i 0))
                               (cond ((fx>= i (u32vector-length sl)) #f)
                                     ((fx= (u32vector-ref sl i) 2000) #t)
                                     (else (lp (fx+ i 1)))))))
        (check has-tail-cjk1? => #t))
      ;; SB-33: Uncensored Gemma-4-26B resolves abliterated=#t & dual-band detector catches P=25 sentence loops
      (check (shannon-bpat-abliterated-stability-guard-safe? #t #t 256 8 96 24) => #t)
      (check (shannon-bpat-abliterated-stability-guard-safe? #t #f 256 8 96 24) => #f)
      (check (shannon-bpat-abliterated-stability-guard-safe? #t #t 64 8 8 12) => #f)
      (check (model-profile-abliterated? (resolve-model-profile 'gemma-4-26b-a4b)) => #t)
      (check (active-serve-dynamical-stability-enabled-for-profile? 'gemma-4-26b-a4b) => #t)
      (let ((sent-loop (make-s32vector 50 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 50))
          (s32vector-set! sent-loop i (fx+ 1000 (fxmodulo i 25))))
        ;; Old max-period=8 misses P=25 sentence loop; new dual-band long-period=96 catches it!
        (check (detect-periodic-token-tail? sent-loop 50 8 3 12) => #f)
        (check (detect-periodic-token-tail? sent-loop 50 96 2 24) => #t)))

    (test-case "SB-34..35: Shared Std.Cjk, DynamicalStability cjk-stability feature & all-uncensored POO profiles"
      ;; SB-34a: Shared `Std.Cjk` UTF-8 classification, punctuation/sentence-end flags, & quota conservation
      (let ((hanzi-u8 (u8vector #xE4 #xB8 #xAD))           ;; 中 (single 3B Hanzi)
            (punct-u8 (u8vector #xE3 #x80 #x82))           ;; 。 (CJK sentence end)
            (multi-u8 (u8vector #xE4 #xB8 #xAD #xE6 #x96 #x87)) ;; 中文 (6B compound)
            (q        (cjk-plan-shortlist-quota 32760 0.36 0.58 60)))
        (check (cjk-ideograph-codepoint? #x4E2D) => #t)
        (check (cjk-punct-codepoint? #x3002) => #t)
        (check (cjk-sentence-end-codepoint? #x3002) => #t)
        (check (cjk-classify-utf8-token hanzi-u8 3) => 'cjk-single)
        (check (cjk-classify-utf8-token punct-u8 3) => 'cjk-punct)
        (check (cjk-classify-utf8-token multi-u8 6) => 'cjk-multi)
        (check (fx= (fxand (cjk-utf8-token-flags punct-u8 3) +CJK-FLAG-SENTENCE-END+) +CJK-FLAG-SENTENCE-END+) => #t)
        (check (fx= (fx+ (cjk-shortlist-quota-cjk-single-hanzi q)
                         (cjk-shortlist-quota-cjk-multi q))
                    (cjk-shortlist-quota-cjk-total q)) => #t)
        (check (fx> (cjk-shortlist-quota-cjk-single-hanzi q) 0) => #t)
        (check (fx<= (fx+ (cjk-shortlist-quota-cjk-total q)
                          (fx+ (cjk-shortlist-quota-ascii q)
                               (cjk-shortlist-quota-raw-byte q)))
                     32760) => #t))
      ;; SB-34b: `Runtime.DynamicalStability` `cjk-stability` feature is wired into `FullRtWorkerFeatures.`
      (check (full-rt-feature-enabled? 'dynamical-stability) => #t)
      (check (full-rt-feature-enabled? 'cjk-stability) => #t)
      ;; Inadmissible CJK policy rejected fail-closed (`RED-NEG-SB-36`)
      (check (admissible-cjk-stability-policy?
               (make-cjk-stability-policy #t 128 8 3 12 96 2 24 48 2 16 2 25)) => #f)
      (check (admissible-cjk-stability-policy?
               (make-cjk-stability-policy #t 256 8 3 12 96 2 24 48 2 6 2 25)) => #f)
      ;; 16-token dense CJK clause loop (period=16, below 24-tok English long-band floor!) caught by CJK clause band!
      (let* ((tok-flags (lambda (tid)
                          (if (fx= tid 2015)
                            (fxior +CJK-FLAG-PUNCT+ +CJK-FLAG-SENTENCE-END+)
                            +CJK-FLAG-IDEOGRAPH+)))
             (obs (create-cjk-stability-observer tok-flags-fn: tok-flags))
             (buf (make-s32vector 32 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 32))
          (s32vector-set! buf i (fx+ 2000 (fxmodulo i 16))))
        (let ((v (cjk-stability-observer-evaluate! obs buf 32)))
          (check (cjk-stability-verdict-cjk-clause-periodic? v) => #t)
          (check (cjk-stability-verdict-any-periodic? v) => #t)
          (check (fx>= (cjk-stability-verdict-cjk-density-pct v) 25) => #t)))
      ;; Clean diverse CJK prose MUST NEVER false-trigger!
      (let* ((obs (create-cjk-stability-observer tok-flags-fn: (lambda (_t) +CJK-FLAG-IDEOGRAPH+)))
             (buf (make-s32vector 64 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 64))
          (s32vector-set! buf i (fx+ 5000 i)))
        (let ((v (cjk-stability-observer-evaluate! obs buf 64)))
          (check (cjk-stability-verdict-any-periodic? v) => #f)
          (check (cjk-stability-verdict-hard-stop? v) => #f)))
      ;; SB-35: Model-agnostic POO profile inheritance across ALL uncensored models (NOT hardcoded to 26B!)
      (for-each
        (lambda (pid)
          (let ((prof (resolve-model-profile pid)))
            (check (model-profile-abliterated? prof) => #t)
            (check (model-profile-cjk-stability-enabled? prof) => #t)
            (check (if (memq 'cjk-stability (model-profile-dynamical-stability-features prof)) #t #f) => #t)
            (check (active-serve-dynamical-stability-enabled-for-profile? pid) => #t)))
        '(gemma-4-26b-a4b gemma4-26b-a4b-moe-q4km
          qwen4-35b-a3b-moe qwen4-35b-a3b-moe-uncensored qwen4-35b-a3b qwen4-35b-a3b-uncensored))
      ;; Any future uncensored model inheriting `UncensoredModelStabilityMixin.` automatically gets CJK + DynamicalStability!
      (let ()
        (.def (AdHocLlama4Uncensored. @ [UncensoredModelStabilityMixin. Llama4MoeModelProfile.]))
        (check (model-profile-abliterated? AdHocLlama4Uncensored.) => #t)
        (check (model-profile-cjk-stability-enabled? AdHocLlama4Uncensored.) => #t)
        (check (active-serve-dynamical-stability-enabled-for-profile? AdHocLlama4Uncensored.) => #t))
      ;; Standard non-abliterated models pay strictly zero runtime overhead (`ADS-9`)!
      (for-each
        (lambda (pid)
          (let ((prof (resolve-model-profile pid)))
            (check (model-profile-abliterated? prof) => #f)
            (check (model-profile-cjk-stability-enabled? prof) => #f)
            (check (model-profile-dynamical-stability-features prof) => '())
            (check (active-serve-dynamical-stability-enabled-for-profile? pid) => #f)))
        '(gemma4-26b-a4b-moe deepseek-v3-671b-mla-moe llama4-scout-17b-16e gemma4-31b-dense))
      ;; SB-36: DFlash single-canary exponential backoff (`8 -> 16 -> 32`, instant reset on admit)
      (let-values (((c1 d1) (shannon-bpat-dflash-canary-backoff-next #t 0 3 8 32))
                   ((c3 d3) (shannon-bpat-dflash-canary-backoff-next #t 2 3 8 32))
                   ((c4 d4) (shannon-bpat-dflash-canary-backoff-next #t 3 3 8 32))
                   ((c5 d5) (shannon-bpat-dflash-canary-backoff-next #t 4 3 8 32))
                   ((c0 d0) (shannon-bpat-dflash-canary-backoff-next #f 5 3 8 32)))
        (check (list c1 d1 c3 d3 c4 d4 c5 d5 c0 d0) => '(1 0 3 8 4 16 5 32 0 0)))
      ;; SB-37: CJK-Native `W_cjk = 2` Trace-JIT ideograph gate, cold-MoE B<=4 cap, prompt/ring harvest & zero-obs priority
      (check (cjk-trace-jit-anchor-admissible? 2 #t) => #t)
      (check (cjk-trace-jit-anchor-admissible? 2 #f) => #f)
      (check (cjk-trace-jit-wave-cap #t #f 16) => 4)
      (check (cjk-trace-jit-wave-cap #t #t 16) => 16)
      (check (cjk-trace-jit-maxwell-admit? 3 0 6 1150) => #t)
      (check (cjk-trace-jit-maxwell-admit? 8 6 6 1150) => #f)
      (check (shannon-bpat-cjk-trace-jit-preempts-dflash? #t 3 #t #f 420) => #t)
      (check (shannon-bpat-cjk-trace-jit-preempts-dflash? #t 3 #t #t 720) => #t)
      (check (shannon-bpat-cjk-trace-jit-preempts-dflash? #t 3 #t #f 720) => #f)
      (let* ((br (create-trace-jit-wave-bridge promote-hits: 1))
             (cjk-fn (lambda (tid) (if (fx>= tid 1000) +CJK-FLAG-IDEOGRAPH+ 0))))
        (trace-jit-bridge-set-cjk-flags-fn! br cjk-fn)
        ;; Seed CJK prompt span `[1001, 1002] -> [1003, 1004, 1005, 1006, 1007]` + pure ASCII span `[10, 11] -> [12..16]`
        (trace-jit-bridge-seed-tokens! br '#s32(10 11 12 13 14 15 16 1001 1002 1003 1004 1005 1006 1007) #t)
        ;; Pure ASCII 2-tok anchor MUST NOT fire `'cjk2` (`RED-NEG-SB-38`)
        (trace-jit-bridge-seed-tokens! br '#s32(10 11) #t)
        (let-values (((wn0 _d0 t0 _m0) (trace-jit-bridge-peek-chain! br 11 16 #f #t #f 16)))
          (check t0 => 'miss) (check wn0 => 1))
        ;; CJK ideograph 2-tok anchor fires `'cjk2` with cold MoE cap `B <= 4` (`RED-NEG-SB-39`)!
        (trace-jit-bridge-seed-tokens! br '#s32(1001 1002) #t)
        (let-values (((wn1 _d1 t1 _m1) (trace-jit-bridge-peek-chain! br 1002 16 #f #t #f 16)))
          (check t1 => 'cjk2) (check (fx<= wn1 4) => #t) (check (fx>= wn1 3) => #t)))
      ;; SB-38 + SB-39: Full-width prewarm coverage & loss-tolerant UTF-8 decoding
      (for-each (lambda (b) (check (shannon-bpat-live-tape-prewarm-covers? 8 b) => #t)) '(1 2 3 4 5 6 7 8 16))
      (check (shannon-bpat-utf8-flush-safe-emit-len 5 2) => 3)
      (check (string? (utf8-decode-slice '#u8(#xE4 #xB8 #xAD #xE4 #xB8) 0 5)) => #t)
      ;; SB-40: CJK short-ideograph word-loop (`提示词×4`) immediate hard-stop + zero false positives (`哈哈哈`, `----`)
      (check (shannon-bpat-cjk-short-ideograph-loop? 1 4 #t) => #t)
      (check (shannon-bpat-cjk-short-ideograph-loop? 1 3 #t) => #f)
      (check (shannon-bpat-cjk-short-ideograph-loop? 1 8 #f) => #f)
      (let* ((obs (create-cjk-stability-observer tok-flags-fn: (lambda (t) (if (fx>= t 1000) +CJK-FLAG-IDEOGRAPH+ 0))))
             (v3  (cjk-stability-observer-evaluate! obs '#s32(2001 2001 2001) 3))
             (v4  (cjk-stability-observer-evaluate! obs '#s32(2001) 1)))
        (check (cjk-stability-verdict-hard-stop? v3) => #f)
        (check (cjk-stability-verdict-hard-stop? v4) => #t))
      (let* ((obs (create-cjk-stability-observer tok-flags-fn: (lambda (_t) 0)))
             (va  (cjk-stability-observer-evaluate! obs '#s32(45 45 45 45 45 45) 6)))
        (check (cjk-stability-verdict-hard-stop? va) => #f))
      ;; SB-42b: Over-RAM clean-pressure (`kpres=0, avail>=1536, kfree>=8%`) stays above rTrip, fails closed on kpres>=1 / low avail / low kfree
      (check (fx>= (shannon-bpat-resident-breaker-avail 2964 32768 10 0 3808) 3046) => #t)
      (check (shannon-bpat-resident-breaker-avail 2964 32768 10 1 3808) => 2964)
      (check (shannon-bpat-resident-breaker-avail 2964 32768 10 2 3808) => 2964)
      (check (shannon-bpat-resident-breaker-avail 1024 32768 10 0 3808) => 1024)
      (check (shannon-bpat-resident-breaker-avail 2964 32768 7 0 3808) => 2964))

    (test-case "SB-48..52: MTP overlay headroom, swap-free warm-prime, and early saddle attractor escape"
      ;; SB-48 + SB-53b: 32 GiB headroom policy admits 1.2 GiB mmapped companion MTP (`<= 6144 MiB`), rejects OOM (`2048 MiB`), caps rollout at `2`
      (let ((base-mib (:- (.@ HeadroomOverclockEngine. mtp-min-avail-mib) :fixnum))
            (moe-mib  (:- (.@ MoeHeadroomOverclockPolicy. mtp-min-avail-mib) :fixnum))
            (moe-rcap (:- (.@ MoeHeadroomOverclockPolicy. mtp-rollout-cap) :fixnum)))
        (check (fx<= base-mib 6144) => #t)
        (check (fx<= moe-mib 4096) => #t)
        (check moe-rcap => 2)
        (check (mtp-uma-compile-admissible? #t #f 16384 base-mib) => #t)
        (check (mtp-uma-compile-admissible? #t #f 2048  base-mib) => #f))
      ;; SB-49a: Swap-free warm-prime clamps tight 21.3 GiB model to B=8 while keeping wide 16.8 GiB at B=64/320
      (check (inram-warm-prime-batch #t 8 #t 21327 18194) => 8)
      (check (inram-warm-prime-batch #t 8 #f 16800 22000) => 64)
      (check (inram-warm-prime-batch #t 8 #t 16800 22000) => 320)
      (check (inram-warm-prime-batch #f 8 #f 21327 18194) => 4)
      ;; SB-51: Early refusal-boundary saddle diagnosis catches 2-repeat CJK phrase BEFORE 4-repeat hard-stop,
      ;; returning the exact cycling token IDs to mask on the next B=1 wave (`'()` on healthy prose!)
      (let* ((obs (create-cjk-stability-observer tok-flags-fn: (lambda (t) (if (fx>= t 1000) +CJK-FLAG-IDEOGRAPH+ 0)))))
        (cjk-stability-observer-evaluate! obs '#s32(2001 2002 2003 2004 2005 2006) 6)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '())
        ;; Early-saddle recurrence: `p = 2` requires 3 repeats (`6` toks) so natural CJK ABAB
        ;; or short examples NEVER false-trigger on 2 repeats, while 3 repeats triggers single-token `(3001)`.
        (cjk-stability-observer-evaluate! obs '#s32(3001 3002 3001 3002) 4)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '())
        (cjk-stability-observer-evaluate! obs '#s32(3001 3002) 2)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '(3001))
        ;; Observer rollback on multi-token veto cleanly removes phantom dropped tokens.
        (let ((len0 (cjk-stability-observer-tail-len obs)))
          (cjk-stability-observer-rollback! obs 2)
          (check (cjk-stability-observer-tail-len obs) => (fx- len0 2))
          (check (cjk-stability-observer-early-saddle-tokens obs) => '()))
        ;; 68-token paragraph attractor (`p=68 > 64`) caught at token #10 of copy #2
        ;; with minimal-perturbation single-token bifurcation `(5010)`.
        (let* ((obs-p (create-cjk-stability-observer tok-flags-fn: (lambda (t) (if (fx>= t 1000) +CJK-FLAG-IDEOGRAPH+ 0))))
               (p68   (make-s32vector 68 0))
               (p10   (make-s32vector 10 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i 68)) (s32vector-set! p68 i (fx+ 5000 i)))
          (do ((i 0 (fx+ i 1))) ((fx>= i 10)) (s32vector-set! p10 i (fx+ 5000 i)))
          (cjk-stability-observer-evaluate! obs-p p68 68)
          (check (cjk-stability-observer-paragraph-loop-tokens obs-p) => '())
          (cjk-stability-observer-evaluate! obs-p p10 10)
          (check (cjk-stability-observer-paragraph-loop-tokens obs-p) => '(5010)))
        ;; 2-repeat ASCII markdown bullet MUST NOT false-trigger early saddle.
        (cjk-stability-observer-evaluate! obs '#s32(10 42 32 42 10 42 32 42) 8)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '())
        ;; 4-repeat ASCII loop triggers single-token bifurcation `(45)`.
        (cjk-stability-observer-evaluate! obs '#s32(45 76 45 76 45 76 45 76) 8)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '(45))
        ;; Period p=12 clause loop `[1001..1012] x 2` returns single-token `(1001)`.
        (cjk-stability-observer-evaluate!
          obs '#s32(1001 1002 1003 1004 1005 1006 1007 1008 1009 1010 1011 1012
                    1001 1002 1003 1004 1005 1006 1007 1008 1009 1010 1011 1012) 24)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '(1001))
        ;; SB-54a + SB-56b (`RED-NEG-SB-59`/`RED-NEG-SB-69`): Shifting-prefix 4-gram induction loop
        ;; requires `hits >= 3` (zero false ban on 2nd copy, catches follower `1040` on 4th copy!).
        (let ((obs2 (create-cjk-stability-observer tok-flags-fn: (lambda (t) (if (fx>= t 1000) +CJK-FLAG-IDEOGRAPH+ 0)))))
          (cjk-stability-observer-evaluate! obs2 '#s32(2001 1010 1020 1030 1040 2002 1010 1020 1030 1040 2003 1010 1020 1030) 14)
          (check (cjk-stability-observer-ngram-breaker-tokens obs2) => '())
          (cjk-stability-observer-evaluate! obs2 '#s32(1040 2004 1010 1020 1030) 5)
          (check (cjk-stability-observer-ngram-breaker-tokens obs2) => '(1040)))
        ;; SB-55a + SB-56b (`RED-NEG-SB-63`/`RED-NEG-SB-69`): 1000-turn bounded O(1)-memory horizon ring
        ;; NEVER false-bans at `cnt = 2` or `cnt = 3`, catches persistent cross-turn loop at `cnt >= 4`,
        ;; and decays cleanly after 64 turns!
        (let* ((hr   (create-cjk-horizon-ngram-ring))
               (flg  (lambda (t) (if (fx>= t 1000) +CJK-FLAG-IDEOGRAPH+ 0)))
               (t1   (create-cjk-stability-observer tok-flags-fn: flg))
               (t5   (create-cjk-stability-observer tok-flags-fn: flg)))
          (do ((turn 0 (fx+ turn 1))) ((fx>= turn 3))
            (let ((ti (create-cjk-stability-observer tok-flags-fn: flg)))
              (cjk-stability-observer-evaluate! ti '#s32(1101 1102 1103 1104) 4)
              (cjk-horizon-ngram-ring-observe-observer! hr ti 4)
              (cjk-horizon-ngram-ring-advance-turn! hr)))
          ;; At `cnt = 3` (Turn 4), normal multi-turn phrase MUST NOT be false-banned!
          (cjk-stability-observer-evaluate! t5 '#s32(1101 1102 1103) 3)
          (check (cjk-horizon-ngram-ring-query-ban-tokens hr t5) => '())
          ;; On 4th repeat (`cnt = 4`), cross-turn Groundhog-Day loop IS caught!
          (cjk-stability-observer-evaluate! t1 '#s32(1101 1102 1103 1104) 4)
          (cjk-horizon-ngram-ring-observe-observer! hr t1 4)
          (cjk-horizon-ngram-ring-advance-turn! hr)
          (check (cjk-horizon-ngram-ring-query-ban-tokens hr t5) => '(1104))
          ;; Simulate 1000 turns: table stays fixed 2048 slots AND stale topic (>64 turns old) decays cleanly!
          (do ((k 0 (fx+ k 1))) ((fx>= k 1000))
            (cjk-horizon-ngram-ring-advance-turn! hr)
            (cjk-horizon-ngram-ring-observe-4gram! hr (fx+ 3000 k) (fx+ 4000 k) (fx+ 5000 k) (fx+ 6000 k) #t))
          (check (u32vector-length (cjk-horizon-ngram-ring-keys hr)) => 2048)
          (check (cjk-horizon-ngram-ring-query-ban-tokens hr t5) => '())))
      ;; SB-56a (`RED-NEG-SB-67`): Authoritative ICS prompt integrity — zero premature 640-tok plain folding
      ;; and zero `L1`/`t0-s29` machine stub pollution in plain-text overflow!
      (check (ics-turn-needs-folding? "user" "Normal long plain prose inside 8K ring." 1500 1500 5734 640) => #f)
      (check (ics-turn-needs-folding? "assistant" "Long assistant reply." 1500 6000 5734 640) => #f)
      (check (ics-turn-needs-folding? "user" "True 10K overflow paste." 6500 6500 5734 640) => #t)
      (check (ics-turn-needs-folding? "user" "* Root\n:PROPERTIES:\n:ID: r0\n:END:\nBody" 900 1200 2867 640) => #t)
      (check (ics-format-omitted-range-stub "t0-s29" "t0-s32" 4 #t) => "\n[... 4 earlier passages omitted ...]\n")
      ;; SB-56c (`RED-NEG-SB-70`): Token-ID reasoning classifier, clause-aligned ThinkTrap close,
      ;; post-close `<think>` ban tokens, and M19 duplicate `</think>` absorption!
      (let* ((probe (lambda (th?) (if th? '(10 248068 198) '(10 248068 271 248069 271))))
             (dec   (lambda (ts) (cond ((equal? ts '(248068)) "<think>")
                                       ((equal? ts '(248069)) "</think>")
                                       ((equal? ts '(271)) "\n\n")
                                       (else "x"))))
             (g     (ect-stream-create-guard #f #t 1 probe dec reasoning-effort: 1)))
        (check (ect-stream-open-think-tok g) => 248068)
        (check (ect-stream-core-close-tok g) => 248069)
        (check (ect-stream-post-close-ban-toks g) => '(248068 248069))
        (let-values (((p0 c0 e0) (ect-stream-classify-token! g 100 "plan")))
          (check p0 => 'reasoning) (check c0 => #f) (check e0 => "plan"))
        ;; Natural `</think>` drops delimiter token, closes thinking, and absorbs post-close echo/reopen!
        (let-values (((p1 c1 _e1) (ect-stream-classify-token! g 248069 "</think>")))
          (check p1 => 'drop) (check c1 => #t))
        (let-values (((p2 c2 _e2) (ect-stream-classify-token! g 248068 "<think>")))
          (check p2 => 'drop) (check c2 => #f))
        (let-values (((p3 c3 _e3) (ect-stream-classify-token! g 248069 "</think>")))
          (check p3 => 'drop) (check c3 => #f))
        (let-values (((p4 c4 e4) (ect-stream-classify-token! g 200 "Answer")))
          (check p4 => 'content) (check c4 => #f) (check e4 => "Answer")))
      ;; SB-53c: Zero-regret online MTP break-even ROI gate (calibration -> 4 neg -> 16 skip -> 1-wave canary -> reset)
      (let ((drv (create-jacobi-device-driver #f #f)))
        ;; Uncalibrated driver MUST NOT admit MTP before live warm B=1 measurement (`RED-NEG-SB-57`)
        ;; Cold-tape Wave 0 (`cold-tape? = #t`, 134 ms compile) MUST NEVER poison `base-b1-us` or set `b1-cal?`!
        (check (jacobi-device-mtp-roi-admit? drv) => #f)
        (jacobi-device-observe-external-tokens! drv 1 '#s32(2) 1 134000.0 #t)
        (check (jacobi-device-mtp-roi-admit? drv) => #f)
        (jacobi-device-observe-external-tokens! drv 2 '#s32(3) 1 32000.0 #f)
        (check (jacobi-device-mtp-roi-admit? drv) => #t)
        ;; 3 slow waves + 1 lucky wave (`31ms`) still leaves EWMA `> 1.02 * 32ms` -> enters 16-wave cooldown!
        (jacobi-device-mtp-observe! drv 2 90000.0 #f)
        (jacobi-device-mtp-observe! drv 2 90000.0 #f)
        (jacobi-device-mtp-observe! drv 2 90000.0 #f)
        (jacobi-device-mtp-observe! drv 3 93000.0 #f)
        (do ((k 0 (fx+ k 1))) ((fx>= k 16))
          (check (jacobi-device-mtp-roi-admit? drv) => #f))
        ;; Wave 17 is a single-wave canary probe: if still slow -> doubles backoff to 32-wave cooldown!
        (check (jacobi-device-mtp-roi-admit? drv) => #t)
        (jacobi-device-mtp-observe! drv 2 90000.0 #f)
        (check (jacobi-device-mtp-roi-admit? drv) => #f)
        ;; Drain remaining 31 skips, then a positive-ROI wave (`75ms / 3 = 25ms <= 1.02 * 32ms`) enters probation!
        (do ((k 0 (fx+ k 1))) ((fx>= k 31))
          (check (jacobi-device-mtp-roi-admit? drv) => #f))
        (check (jacobi-device-mtp-roi-admit? drv) => #t)
        (jacobi-device-mtp-observe! drv 3 75000.0 #f)
        (check (jacobi-device-mtp-roi-admit? drv) => #t)
        ;; Decoupled guard-vs-speculation parity (`DecoupledGuardSpeculationAndHttpParitySafety.lean`):
        ;; Passive `soft-ban-toks` & `post-close-ban-toks` NEVER trip `hard-escape-active?` (preserving
        ;; `pure-b1?`, `ExactBitplaneLmHeadPruner`, and multi-token DFlash/MTP speculation);
        ;; ONLY hard escape directives, forced tokens, or temporary empty-answer EOS barrier trip `#t`.
        (check (jacobi-device-hard-escape-active? drv) => #f)
        (check (jacobi-device-escape-active? drv) => #f)
        (jacobi-device-set-soft-ban-toks! drv '(1040))
        (check (jacobi-device-hard-escape-active? drv) => #f)
        (check (jacobi-device-escape-active? drv) => #f)
        (jacobi-device-set-post-close-ban-toks! drv '(248068 248069))
        (jacobi-device-set-eos-exclude-toks! drv '(1 106))
        (check (jacobi-device-hard-escape-active? drv) => #f)
        ;; Temporary empty-answer EOS barrier (`eos-id` in `post-close-ban-toks`) arms hard escape
        (jacobi-device-set-post-close-ban-toks! drv '(248068 248069 1))
        (check (jacobi-device-hard-escape-active? drv) => #t)
        (jacobi-device-set-post-close-ban-toks! drv '(248068 248069))
        (check (jacobi-device-hard-escape-active? drv) => #f)
        (jacobi-device-set-soft-ban-toks! drv '())
        (jacobi-device-set-escape-directive! drv '(3001) 10 -1)
        (check (jacobi-device-hard-escape-active? drv) => #t)
        (check (jacobi-device-escape-active? drv) => #t)
        ;; Closed-loop BpatWaveSolver verify-cap safety & non-starvation bounds
        (check (bpat-closed-loop-verify-cap 8 6 0 #f) => 8)
        (check (bpat-closed-loop-verify-cap 8 6 10 #t) => 8)
        (check (bpat-closed-loop-verify-cap 8 0 10 #f) => 8)
        (check (bpat-closed-loop-verify-cap 8 1 10 #f) => 2)
        (check (bpat-closed-loop-verify-cap 8 6 10 #f) => 6)
        (check (bpat-closed-loop-verify-cap 8 16 10 #f) => 8)
        (check (bpat-closed-loop-verify-cap 1 6 10 #f) => 1)
        ;; Telemetry envelope raised to 8192 B so full acceleration snapshots never drop silently
        (check +telemetry-payload-max-bytes+ => 8192)
        ;; Unified warm-probe ExactBitplaneLmHeadPruner B=1 ROI admissibility law:
        ;; Slower pruner (Q4_K_M 28.5ms vs 25.5ms) -> disabled; faster pruner (22.0ms vs 25.5ms) -> enabled
        (check (shannon-bpat-pruner-roi-admissible? 25500 28500) => #f)
        (check (shannon-bpat-pruner-roi-admissible? 25500 25500) => #f)
        (check (shannon-bpat-pruner-roi-admissible? 25500 22000) => #t)
        ;; Safe no-op when pruner-opt is absent
        (jacobi-device-observe-b1-pruner-us! drv #f 25500.0 #f)
        ;; Unified POO-parameterized SpeculativeRoiGate (`UnifiedSpeculativeRoiGateSafety.lean`):
        ;; policy validation, hidden-draft refutation, cold-tape isolation, 1-wave probation fluke
        ;; rejection, 2-wave regime-shift recovery, and exponential 16 -> 32 -> 64 -> 128 backoff.
        (check (speculative-roi-policy-valid? 4 10200 16 64) => #t)
        (check (speculative-roi-policy-valid? 4 10200 16 128) => #t)
        (check (speculative-roi-policy-valid? 1 10200 16 64) => #f)
        (check (speculative-roi-policy-valid? 4 9999 16 64) => #f)
        ;; 2-wave canary/probation contract verified on `MtpSpeculativeRoiPolicy.` (`probe-waves = 2`);
        ;; `OverramMtpSpeculativeRoiPolicy.` separately carries 3-wave aggregate Renewal-Reward probing.
        (let ((g-ov (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.)))
          (check (speculative-roi-gate-probe-waves g-ov) => 3)
          (check (speculative-roi-gate-max-backoff g-ov) => 128))
        (let ((g (make-speculative-roi-gate-from-policy MtpSpeculativeRoiPolicy.)))
          ;; Uncalibrated -> never admits and zero skip-counter leak
          (check (speculative-roi-gate-admit? g #f) => #f)
          (check (speculative-roi-gate-roi-skips g) => 0)
          ;; Hidden draft latency refutation: verify=135ms/3=45ms looks <= 45.9ms,
          ;; but full draft(35ms)+verify(135ms)/3 = 56.67ms > 45.9ms triggers cooldown after 4 obs!
          (do ((k 0 (fx+ k 1))) ((fx>= k 4))
            (check (speculative-roi-gate-admit? g #t) => #t)
            (speculative-roi-gate-observe! g #t 3 35000.0 135000.0 0.0 45000.0 #f #t))
          (check (speculative-roi-gate-skip-rem g) => 16)
          ;; Drain 16 skips -> arms canary (`mode = 1`, `skip-rem = 0`)
          (do ((k 0 (fx+ k 1))) ((fx>= k 16))
            (check (speculative-roi-gate-admit? g #t) => #f))
          (check (speculative-roi-gate-mode g) => 1)
          ;; Cold-tape wave on armed canary MUST be strict no-op (never clears canary!)
          (speculative-roi-gate-observe! g #t 1 35000.0 135000.0 0.0 45000.0 #t #t)
          (check (speculative-roi-gate-mode g) => 1)
          ;; Negative canary doubles backoff `16 -> 32`
          (check (speculative-roi-gate-admit? g #t) => #t)
          (speculative-roi-gate-observe! g #t 1 30000.0 137000.0 0.0 45000.0 #f #t)
          (check (speculative-roi-gate-backoff-cur g) => 32)
          (check (speculative-roi-gate-skip-rem g) => 32)
          ;; Drain 32 skips -> canary passes (lucky fluke) -> enters 1-wave probation (`mode = 2`)
          (do ((k 0 (fx+ k 1))) ((fx>= k 32))
            (check (speculative-roi-gate-admit? g #t) => #f))
          (check (speculative-roi-gate-mode g) => 1)
          (speculative-roi-gate-observe! g #t 4 30000.0 90000.0 0.0 45000.0 #f #t)
          (check (speculative-roi-gate-mode g) => 2)
          ;; Next wave fails -> probation rejects fluke in 1 wave back to cooldown (`skip-rem = 32`)!
          (speculative-roi-gate-observe! g #t 1 30000.0 137000.0 0.0 45000.0 #f #t)
          (check (speculative-roi-gate-mode g) => 0)
          (check (speculative-roi-gate-skip-rem g) => 32)
          ;; Drain 32 skips -> 2 consecutive positive waves confirm regime shift & reset backoff to 16!
          (do ((k 0 (fx+ k 1))) ((fx>= k 32))
            (check (speculative-roi-gate-admit? g #t) => #f))
          (speculative-roi-gate-observe! g #t 4 30000.0 90000.0 0.0 45000.0 #f #t)
          (check (speculative-roi-gate-mode g) => 2)
          (speculative-roi-gate-observe! g #t 4 30000.0 90000.0 0.0 45000.0 #f #t)
          (check (speculative-roi-gate-mode g) => 0)
          (check (speculative-roi-gate-backoff-cur g) => 16)
          (check (speculative-roi-gate-skip-rem g) => 0))
        ;; DFlash clean-diff-ms-ewma cold-compile poisoning guard
        (check (dflash-clean-obs-update-admissible? #t #f) => #t)
        (check (dflash-clean-obs-update-admissible? #f #f) => #f)
        (check (dflash-clean-obs-update-admissible? #t #t) => #f)
        (check (dflash-clean-obs-update-admissible? #f #t) => #f)
        ;; Asymmetric Root-Exact + Speculative Wave-Union (`AsymmetricRootExactWaveUnionSafety.lean`):
        ;; B=1 and Row 0 are ALWAYS 0-ULP exact (65536) on In-RAM; speculative rows 1..B-1 use BoundedKl (39322)
        (let-values (((fr1 fs1 wu1) (wavefront-inram-asymmetric-row-floors #t 'bounded-kl 1 39322))
                     ((fr6 fs6 wu6) (wavefront-inram-asymmetric-row-floors #t 'bounded-kl 6 39322))
                     ((frz fsz wuz) (wavefront-inram-asymmetric-row-floors #t 'zero-ulp-exact 6 39322))
                     ((frp fsp wup) (wavefront-inram-asymmetric-row-floors #t 'bounded-kl 128 39322)))
          (check (list fr1 fs1 wu1) => '(65536 65536 #f))
          (check (list fr6 fs6 wu6) => '(65536 39322 #t))
          (check (list frz fsz wuz) => '(65536 65536 #f))
          (check (list frp fsp wup) => '(65536 65536 #f)))
        ;; Caller ZeroUlpExact floor (>= 2) is never weakened; coalesced In-RAM + DFlash unlocks rank 0;
        ;; non-coalesced In-RAM + DFlash stays exact (2); Over-RAM preserves base-rank (1).
        (check (wavefront-inram-dflash-asymmetric-floor-rank #t #t #t 2 1) => 2)
        (check (wavefront-inram-dflash-asymmetric-floor-rank #t #t #t 0 1) => 0)
        (check (wavefront-inram-dflash-asymmetric-floor-rank #t #t #f 0 1) => 2)
        (check (wavefront-inram-dflash-asymmetric-floor-rank #f #f #f 0 1) => 1)
        ;; Asymmetric Regime Decoupling (`AsymmetricRegimeDecouplingSafety.lean`):
        ;; 1. Regime-stratified tau lane non-interference & double-monotone priors
        (check (dflash-asymmetric-tau-lane #t #t 0) => 0)
        (check (dflash-asymmetric-tau-lane #t #t 1) => 1)
        (check (dflash-asymmetric-tau-lane #t #t 2) => 2)
        (check (dflash-asymmetric-tau-lane #t #f 2) => 0)
        (check (dflash-asymmetric-tau-lane #f #f 2) => 2)
        (check (fl<= (dflash-init-tau-for-regime #t #t 0 2) (dflash-init-tau-for-regime #t #t 0 4)) => #t)
        (check (fl<= (dflash-init-tau-for-regime #t #t 0 4) (dflash-init-tau-for-regime #t #t 0 8)) => #t)
        (check (fl<  (dflash-init-tau-for-regime #t #t 0 8) (dflash-init-tau-for-regime #t #t 2 8)) => #t)
        ;; 2. Asymmetric Root-Exact protected-span margin guard (4x stricter than prose)
        (check (fx= +stream-cert-min-margin-asym-span-milli+ (fx* 4 +stream-cert-min-margin-milli+)) => #t)
        ;; Non-asymmetric (Over-RAM) protected span matches legacy unconditionally
        (let-values (((g1 e1 d1) (asymmetric-stream-next-cert-state #f 0 0 2 4 #t #t 400 4500))
                     ((g2 e2 d2) (stream-next-cert-state 0 0 2 4 #t #t 400 4500)))
          (check (list g1 e1 d1) => (list g2 e2 d2))
          (check e1 => 2))
        ;; Asymmetric protected span tightens moderate margin [250..999] to ArgmaxInvariant (1, preserving
        ;; exact Row 0 + bounded u_cap) and snaps 0-wave to ZeroUlpExact (2) on extreme near-tie (< 250).
        (let-values (((g e d) (asymmetric-stream-next-cert-state #t 0 0 2 4 #t #t 400 999))
                     ((gs es ds) (asymmetric-stream-next-cert-state #t 0 0 2 4 #t #t 400 249)))
          (check (list g e d) => '(1 1 0))
          (check (list gs es ds) => '(2 2 0)))
        ;; Explicit caller ZeroUlpExact floor (>= 2) stays strictly 2 even on wide margin
        (let-values (((g e d) (asymmetric-stream-next-cert-state #t 2 2 2 4 #t #t 400 4500)))
          (check e => 2))
        ;; Deterministic high-margin code/reasoning syntax relaxes 2 -> 1 (ArgmaxInvariant) and holds >= 1
        ;; inside protected spans; calm prose outside protected spans relaxes 1 -> 0 (BoundedKl).
        (let-values (((g1 e1 d1) (asymmetric-stream-next-cert-state #t 2 0 2 4 #t #t 400 4500))
                     ((g2 e2 d2) (asymmetric-stream-next-cert-state #t 1 0 2 4 #t #t 400 4500))
                     ((g3 e3 d3) (asymmetric-stream-next-cert-state #t 1 0 2 4 #f #t 400 4500)))
          (check (list g1 e1 d1) => '(1 1 0))
          (check (list g2 e2 d2) => '(1 1 5))
          (check (list g3 e3 d3) => '(0 0 0)))
        ;; 3. Prompt-pinned FR-Spec tail preserves immutable universal core & is zero-work idempotent
        (check (dflash-frspec-head-size 32768 1024) => 31744)
        (check (dflash-frspec-head-size 256 32) => 224)
        (let* ((kfr 256)
               (ids (make-u32vector kfr 0))
               (core (make-hash-table-eqv)))
          (do ((i 0 (fx+ i 1))) ((fx>= i kfr))
            (u32vector-set! ids i i)
            (when (fx< i 224) (hash-put! core i #t)))
          ;; Pin out-of-core prompt tokens (500, 600, invalid -1, invalid 99999, duplicate 500, core 10)
          (let-values (((added1 chg1) (dflash-plan-frspec-tail-pin! ids core kfr 4096 '(10 500 600 -1 99999 500))))
            (check added1 => 2)
            (check chg1 => #t)
            ;; Universal core [0..224) is 100% untouched
            (check (u32vector-ref ids 0) => 0)
            (check (u32vector-ref ids 223) => 223)
            ;; Pinned tokens sit in tail [224..256) (most recent occurrence first: 500, then 600)
            (check (u32vector-ref ids 224) => 500)
            (check (u32vector-ref ids 225) => 600))
          ;; Repeat with same prompt -> strict 0-work idempotency!
          (let-values (((added2 chg2) (dflash-plan-frspec-tail-pin! ids core kfr 4096 '(10 500 600))))
            (check added2 => 0)
            (check chg2 => #f)))
        ;; 4. Ratio-of-EWMAs Jensen refutation & 4-wave DFlash aggregate probe
        (let ((gd (make-speculative-roi-gate-from-policy DflashSpeculativeRoiPolicy.)))
          ;; Bimodal profitable DFlash (60ms/w vs 29ms B=1): alternating 1,4,4,1,4,4 tokens
          ;; True aggregate = 360ms / 18 toks = 20.0 ms/tok << 29.87ms -> MUST stay active (`skip-rem = 0`)!
          (for-each (lambda (na)
                      (check (speculative-roi-gate-admit? gd #t) => #t)
                      (speculative-roi-gate-observe! gd #t na 5.0 55.0 0.0 29.0 #f #t))
                    '(1 4 4 1 4 4 1 4))
          (check (speculative-roi-gate-skip-rem gd) => 0)
          ;; Genuine OOD collapse (`n_acc = 1` repeatedly) still trips cooldown (`skip-rem = 8`)
          (do ((k 0 (fx+ k 1))) ((or (fx>= k 12) (fx> (speculative-roi-gate-skip-rem gd) 0)))
            (when (speculative-roi-gate-admit? gd #t)
              (speculative-roi-gate-observe! gd #t 1 5.0 55.0 0.0 29.0 #f #t)))
          (check (speculative-roi-gate-skip-rem gd) => 8)
          ;; Drain cooldown to arm 4-wave aggregate probe (`mode = 1`)
          (let lp () (when (not (speculative-roi-gate-admit? gd #t)) (lp)))
          (check (speculative-roi-gate-mode gd) => 1)
          ;; 4-wave aggregate probe survives 1 unlucky miss (`1, 4, 4, 3` -> 240ms/12 = 20ms/tok) & recovers!
          (for-each (lambda (na)
                      (speculative-roi-gate-observe! gd #t na 5.0 55.0 0.0 29.0 #f #t))
                    '(1 4 4 3))
          (check (speculative-roi-gate-mode gd) => 0)
          (check (speculative-roi-gate-skip-rem gd) => 0))))))
