;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Red-Blue PBT & 5-Regime Full-Chain Benchmarks for RFC-0004 §3.7:
;;;   - `bts10a`: Unified Four-Tier `EpistemicDecodeOrchestrator.` (`epistemic-decode-run!`)
;;;               `SpanOracleIface` + Per-Token `EpistemicDecodeTransducer` + `0-ULP` Lazy
;;;               Coalesced KV Sync + Post-Convergence `R1-Hard` `</think>\n\n` Spin Excision
;;;   - `bts10b`: 5-Phase Heterogeneous Cluster Lifecycle (`Ascend-4B -> GPU-26B`):
;;;               A/B `PackStore` Torn-Write Fallback -> Super-Byzantine CRDT Gossip &
;;;               Sybil Flood VSync Clamp -> Calm-Frame Coalesced `26B` Tie Re-Anchor ->
;;;               Multi-Tenant `FWHT` Tier-L0 (`NSR = 1.0`) & `intent-open` Autonomy
;;;               Firewall -> Coupled `44-bit` Epoch + Causal-Cone Revocation Fence
;;;   - `bts10c`: 5-Regime 16-Turn End-to-End `DecodeEngine` Latency / Energy / DRAM / NSR

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ascent-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-frame-batch-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-e2e-decode-harness)

(export thought-graph-e2e-decode-pbt-test)

(def (%cleanup-ps-dir! (dir : :string))
  (when (file-exists? dir)
    (for-each (lambda (f)
                (let ((p (string-append dir "/" f)))
                  (with-catch void (lambda () (delete-file p)))))
              (directory-files dir))
    (with-catch void (lambda () (delete-directory dir)))))

(def thought-graph-e2e-decode-pbt-test
  (test-suite "RFC-0004 §3.7 Unified DecodeEngine End-to-End Closed-Loop & 5-Regime Benchmark PBT"

    ;; ------------------------------------------------------------------------
    ;; 1. Unified Four-Tier `EpistemicDecodeOrchestrator.` Cold Turn (`bts10a`)
    ;; ------------------------------------------------------------------------
    (test-case "Unified EpistemicDecodeOrchestrator wires SpanOracleIface, Transducer, 0-ULP lazy KV sync & spin excision"
      (let* ((spec   (make-ascent-think-spec
                       '() '((within certified_bound)) '((nonzero zero))
                       '((denom nonzero true) (bound certified_bound 152KiB))))
             (holes0 (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'pending "")
                           (make-thought-ast-hole 'g4 '(g1)   2 #f 0 0 'pending "")))
             (src    "thought{hole g1=[root]:solved(\"denom:nonzero:true\");hole g4=[g1]:solved(\"bound:within:152KiB\");goal g5=[g1,g4];}")
             (rp     (make-thought-hole-risk-profile 'g4 0.994 0.003 65))
             (emmu   (make-short-circuit-emmu-instance "pbt-e2e-cold" 32)))
        (let-values (((doc0 spanned)
                      (render-thought-graph-ast-document holes0 'g5 '(g1 g4))))
          (let* ((rcpt (run-unified-epistemic-decode-turn!
                         spec 'g5 doc0 src "ANS:152KiB"
                         meta-holes: spanned
                         spin-tail-tokens: 420
                         clause-dirty-tokens: 24
                         risk-profile-opt: rp
                         emmu-opt: emmu
                         sync-chunk-cap: 8))
                 (tel  (unified-epistemic-turn-receipt-telemetry rcpt))
                 (exp-txt (string-append src "</think>\n\nANS:152KiB")))
            ;; Exact token-for-token output with 100% of 420 post-convergence spin tokens excised!
            (check (unified-epistemic-turn-receipt-emitted-text rcpt) => exp-txt)
            (check (unified-epistemic-turn-receipt-short-circuited-r1? rcpt) => #t)
            (check (unified-epistemic-turn-receipt-spin-tokens-excised rcpt) => 420)
            ;; Tier-0 forced spans (`"thought{hole"` + `"</think>\n\nANS:152KiB"`) & `run-lmhead = 0` lazy KV sync
            (check (fx>= (epistemic-decode-telemetry-tier0-forced-tokens tel) 28) => #t)
            (check (fx>= (epistemic-decode-telemetry-lazy-kv-sync-waves tel) 1) => #t)
            (check (fx>= (unified-epistemic-turn-receipt-sync-lmhead-zero-chunks rcpt) 1) => #t)
            (check (fx>= (unified-epistemic-turn-receipt-sync-lmhead-final-chunks rcpt) 1) => #t)
            (check (epistemic-decode-telemetry-zero-ulp-verified? tel) => #t)
            ;; Two-Tier `WY-Delta -> CoW` promotion (`d > 16`) & `O(1)` reclamation within `<= 24 MiB` SLC
            (check (fx<= (unified-epistemic-turn-receipt-peak-slc-kib rcpt) +wy-tier1-slc-cap-kib+) => #t)
            (check (fx>= (unified-epistemic-turn-receipt-cow-promotions rcpt) 1) => #t)
            (check (fx>= (unified-epistemic-turn-receipt-cow-reclamations rcpt) 1) => #t)
            (check (fx>= (unified-epistemic-turn-receipt-min-vsync-headroom-us rcpt) 4333) => #t)))))

    ;; ------------------------------------------------------------------------
    ;; 2. 5-Phase Heterogeneous Cluster End-to-End Lifecycle (`bts10b`)
    ;; ------------------------------------------------------------------------
    (test-case "5-Phase Ascend-4B -> GPU-26B lifecycle unifies A/B PackStore, Super-Byzantine CRDT, FWHT L0, Autonomy Firewall & Revocation"
      (let ((ps-dir ".gerbil/test-e2e-lifecycle-ps"))
        (%cleanup-ps-dir! ps-dir)
        (dynamic-wind
          void
          (lambda ()
            (let* ((rep       (execute-e2e-decode-cluster-lifecycle! ps-dir))
                   (sync-rep  (unified-e2e-cluster-lifecycle-report-gossip-sync-report rep))
                   (warm-rcpt (unified-e2e-cluster-lifecycle-report-warm-26b-paraphrase-rcpt rep))
                   (warm-tel  (unified-epistemic-turn-receipt-telemetry warm-rcpt))
                   (open-rcpt (unified-e2e-cluster-lifecycle-report-intent-open-blocked-rcpt rep))
                   (open-tel  (unified-epistemic-turn-receipt-telemetry open-rcpt))
                   (rev-rcpt  (unified-e2e-cluster-lifecycle-report-post-revoke-recompute rep))
                   (rev-tel   (unified-epistemic-turn-receipt-telemetry rev-rcpt)))
              ;; Phase 2: Crash-Atomic A/B PackStore torn-write bit-rot recovers prior generation
              (check (unified-e2e-cluster-lifecycle-report-ab-fallback-hydrated? rep) => #t)
              (check (unified-e2e-cluster-lifecycle-report-ab-fallback-status rep) => 'hydrated-ab-fallback)
              ;; Phase 3: Cross-Silicon CRDT convergence + Sybil flood clamped + 1-wave coalesced tie re-anchor
              (check (byzantine-capsule-gossip-sync-report-crdt-joined? sync-rep) => #t)
              (check (byzantine-capsule-gossip-sync-report-capsules-synced sync-rep) => 2)
              (check (byzantine-capsule-gossip-sync-report-bitsets-converged? sync-rep) => #t)
              (check (fx>= (unified-e2e-cluster-lifecycle-report-sybil-forgeries-slashed rep) 1) => #t)
              (check (fx>= (unified-e2e-cluster-lifecycle-report-sybil-flood-headroom-us rep) 4333) => #t)
              (check (unified-e2e-cluster-lifecycle-report-calm-frame-tie-waves rep) => 1)
              ;; Phase 4A: Paraphrased Tenant-B query hits Tier-L0 `EpistemicTlbSlab.` (`0` GPU waves, `0 B` DRAM, `NSR = 1.0`)
              (check (unified-epistemic-turn-receipt-warm-l0-short-circuit? warm-rcpt) => #t)
              (check (fx> (epistemic-decode-telemetry-l0-tlb-tokens warm-tel) 0) => #t)
              (check (epistemic-decode-telemetry-l3-neural-waves warm-tel) => 0)
              (check (epistemic-decode-telemetry-lazy-kv-sync-waves warm-tel) => 0)
              (check (epistemic-decode-telemetry-dram-bytes-read warm-tel) => 0)
              (check (fl= (epistemic-decode-telemetry-nsr warm-tel) 1.0) => #t)
              (check (unified-epistemic-turn-receipt-emitted-text warm-rcpt) => "</think>\n\nANS:152KiB")
              ;; Phase 4B: `intent-open` Autonomy Firewall refuses silent Tier-L0 short-circuit (`intent-open-blocks == 1`)
              (check (unified-epistemic-turn-receipt-warm-l0-short-circuit? open-rcpt) => #f)
              (check (epistemic-decode-telemetry-intent-open-blocks open-tel) => 1)
              (check (epistemic-decode-telemetry-l0-tlb-tokens open-tel) => 0)
              ;; Phase 5: Coupled `44-bit` Mesh Epoch + `FWHT` Cone Revocation fences off stale L0 hits (`0` L0 tokens)
              (check (unified-e2e-cluster-lifecycle-report-revoked-epoch rep) => 2)
              (check (fx>= (unified-e2e-cluster-lifecycle-report-revoked-fwht-slots rep) 1) => #t)
              (check (unified-epistemic-turn-receipt-warm-l0-short-circuit? rev-rcpt) => #f)
              (check (epistemic-decode-telemetry-l0-tlb-tokens rev-tel) => 0)
              (check (unified-epistemic-turn-receipt-short-circuited-r1? rev-rcpt) => #t)))
          (lambda () (%cleanup-ps-dir! ps-dir)))))

    ;; ------------------------------------------------------------------------
    ;; 3. 5-Regime 16-Turn End-to-End `DecodeEngine` Benchmark (`bts10c`)
    ;; ------------------------------------------------------------------------
    (test-case "5-Regime 16-turn DecodeEngine full-chain benchmark proves latency, energy, DRAM, NSR & VSync Pareto dominance"
      (let ((ps-dir ".gerbil/test-e2e-bench-ps"))
        (%cleanup-ps-dir! ps-dir)
        (dynamic-wind
          void
          (lambda ()
            (let* ((rows  (benchmark-decode-engine-e2e-regimes ps-dir))
                   (r-b1  (list-ref rows 0))
                   (r-tok (list-ref rows 1))
                   (r-r1  (list-ref rows 2))
                   (r-loc (list-ref rows 3))
                   (r-uni (list-ref rows 4)))
              (check (length rows) => 5)
              (check (fl< (decode-engine-e2e-bench-row-total-latency-ms r-uni)
                          (decode-engine-e2e-bench-row-total-latency-ms r-loc)) => #t)
              (check (fl< (decode-engine-e2e-bench-row-total-latency-ms r-loc)
                          (decode-engine-e2e-bench-row-total-latency-ms r-r1)) => #t)
              (check (fl< (decode-engine-e2e-bench-row-total-latency-ms r-r1)
                          (decode-engine-e2e-bench-row-total-latency-ms r-tok)) => #t)
              (check (fl< (decode-engine-e2e-bench-row-total-latency-ms r-tok)
                          (decode-engine-e2e-bench-row-total-latency-ms r-b1)) => #t)
              (check (fl< (decode-engine-e2e-bench-row-total-energy-mj r-uni)
                          (decode-engine-e2e-bench-row-total-energy-mj r-loc)) => #t)
              (check (fl> (decode-engine-e2e-bench-row-neural-silence-ratio-pct r-uni) 75.0) => #t)
              (check (decode-engine-e2e-bench-row-vsync-dropped-frames r-uni) => 0)
              (check (fx<= (decode-engine-e2e-bench-row-peak-slc-kib r-uni) +wy-tier1-slc-cap-kib+) => #t)))
          (lambda () (%cleanup-ps-dir! ps-dir)))))))
