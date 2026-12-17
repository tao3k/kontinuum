;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Red-Blue PBT & Distributed Heterogeneous Silicon Benchmarks for:
;;;   - RFC-0004 §3.3.3 & §3.6: Zero-Authority Super-Byzantine Proof-Carrying
;;;     Capsule CRDT Mesh, Cross-Silicon Tier-C `2 * eps_hw` Non-Slashing Witness
;;;     Reconciliation, `<= 500 us` E-Core Anti-DoS VSync Shield, and Coupled
;;;     44-Bit Revocation Epoch + Causal-Cone Invalidation (`bts9a`, `bts9b`, `bts9c`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-frame-batch-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh)

(export thought-graph-byzantine-mesh-pbt-test)

(def thought-graph-byzantine-mesh-pbt-test
  (test-suite "RFC-0004 §3.6 Super-Byzantine Tier-C Cross-Silicon Capsule CRDT Mesh PBT"

    ;; ------------------------------------------------------------------------
    ;; 1. Zero-Authority Super-Byzantine Admission, 9999 Sybil Votes Ignored &
    ;;    <= 500 us/frame E-Core Anti-DoS VSync Headroom Shield (`bts9a`)
    ;; ------------------------------------------------------------------------
    (test-case "Super-Byzantine capsule gossip ignores 9999 Sybil votes, rejects cap/epoch/tamper & clamps DDoS <=500us"
      (let* ((spec1 (make-ascent-think-spec
                      '() '((within certified_bound)) '((nonzero zero))
                      '((denom nonzero true) (bound certified_bound 152KiB))))
             (doc1  "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
             (node  (create-byzantine-capsule-mesh-node
                      "gpu-26b-verifier" (list spec1)
                      host-cap-ceiling: #b0011
                      min-rev-epoch: 2)))
        (check (begin-capsule-mesh-vsync-frame! node 1200) => 7133)
        (let-values (((ok? _r cap-raw)
                      (export-certified-thought-lemma-capsule doc1 spec1 min-logit-margin-milli: 52)))
          (check ok? => #t)
          (let ((cap (:- cap-raw thought-certified-lemma-capsule)))
            ;; A. Stale revocation epoch (`1 < 2`) rejected before touching verifier!
            (let ((out-stale (admit-gossip-capsule-into-mesh-node!
                               node
                               (pack-byzantine-capsule-gossip-envelope
                                 cap req-cap: #b0001 revocation-epoch: 1))))
              (check (byzantine-capsule-admit-outcome-admitted? out-stale) => #f)
              (check (byzantine-capsule-admit-outcome-status out-stale) => 'stale-revocation-epoch))

            ;; B. Capability escalation (`#b0111` exceeds `#b0011`) rejected!
            (let ((out-cap (admit-gossip-capsule-into-mesh-node!
                             node
                             (pack-byzantine-capsule-gossip-envelope
                               cap req-cap: #b0111 revocation-epoch: 2))))
              (check (byzantine-capsule-admit-outcome-admitted? out-cap) => #f)
              (check (byzantine-capsule-admit-outcome-status out-cap) => 'cap-exceeded))

            ;; C. 9,999 colluding Byzantine Sybil votes CANNOT admit a drift-forged capsule!
            (let ((out-sybil (admit-gossip-capsule-into-mesh-node!
                               node
                               (pack-byzantine-capsule-gossip-envelope
                                 cap req-cap: #b0001 revocation-epoch: 2
                                 peer-votes: 9999 verify-cost-us: 30
                                 claimed-logit-milli: 18500)
                               local-logit-milli: 18400)))
              (check (byzantine-capsule-admit-outcome-admitted? out-sybil) => #f)
              (check (byzantine-capsule-admit-outcome-status out-sybil) => 'proof-invalid)
              (check (byzantine-capsule-admit-outcome-votes-ignored out-sybil) => 9999)
              (check (byzantine-capsule-mesh-node-forgeries-slashed node) => 1))

            ;; D. 30-packet DDoS flood (`30 * 25 us = 750 us > 500 us` E-core cap) triggers `'dos-budget-clamped`
            ;;    while keeping 120Hz VSync headroom `>= 4333 us` (`byzantine-mesh-safe? == #t`)!
            (let lp ((k 0) (clamped 0))
              (if (fx>= k 30)
                (begin
                  (check (fx> clamped 0) => #t)
                  (check (byzantine-mesh-safe? (byzantine-capsule-mesh-node-mesh node)) => #t)
                  (check (fx>= (byzantine-mesh-vsync-headroom-us
                                 (byzantine-capsule-mesh-node-mesh node))
                               +BPM-MIN-VSYNC-HEADROOM-US+)
                         => #t))
                (let ((r (admit-gossip-capsule-into-mesh-node!
                           node
                           (pack-byzantine-capsule-gossip-envelope
                             cap req-cap: #b0001 revocation-epoch: 2
                             verify-cost-us: 25 claimed-logit-milli: 18500)
                           local-logit-milli: 18400)))
                  (lp (fx+ k 1)
                      (if (eq? (byzantine-capsule-admit-outcome-status r) 'dos-budget-clamped)
                        (fx+ clamped 1)
                        clamped)))))))))

    ;; ------------------------------------------------------------------------
    ;; 2. Cross-Silicon (`Ascend FP16 <-> GPU BF16`) Tier-C `2 * eps_hw`
    ;;    Non-Slashing Witness Reconciliation (`bts9b`)
    ;; ------------------------------------------------------------------------
    (test-case "Cross-silicon Tier-C 2*eps_hw witness reconciliation prevents honest FP16 false slashing"
      (let* ((spec1 (make-ascent-think-spec
                      '() '((within certified_bound)) '((nonzero zero))
                      '((denom nonzero true) (bound certified_bound 152KiB))))
             (spec2 (make-ascent-think-spec
                      '() '((ready verified_ready)) '((nonzero zero))
                      '((gate verified_ready ok))))
             (doc1  "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
             (doc2  "thought {\n  hole g1 = [root] : solved(\"gate:ready:ok\");\n  goal g2 = [g1];\n}")
             (node  (create-byzantine-capsule-mesh-node "gpu-target" (list spec1 spec2))))
        (begin-capsule-mesh-vsync-frame! node 1000)
        (let-values (((_ok1 _r1 cap-clear-raw)
                      (export-certified-thought-lemma-capsule doc1 spec1 min-logit-margin-milli: 52))
                     ((_ok2 _r2 cap-tie-raw)
                      (export-certified-thought-lemma-capsule doc2 spec2 min-logit-margin-milli: 18)))
          (let* ((cap-clear (:- cap-clear-raw thought-certified-lemma-capsule))
                 (cap-tie   (:- cap-tie-raw   thought-certified-lemma-capsule))
                 (out-clear (admit-gossip-capsule-into-mesh-node!
                              node
                              (pack-byzantine-capsule-gossip-envelope
                                cap-clear feature-tokens: '(denom nonzero bound 152KiB)
                                footprint-mask: #b0010 claimed-logit-milli: 18400)
                              local-logit-milli: 18416))
                 (out-tie   (admit-gossip-capsule-into-mesh-node!
                              node
                              (pack-byzantine-capsule-gossip-envelope
                                cap-tie feature-tokens: '(gate ready ok)
                                footprint-mask: #b0100 claimed-logit-milli: 18400)
                              local-logit-milli: 18381)))
            (check (byzantine-capsule-admit-outcome-admitted? out-clear) => #t)
            (check (byzantine-capsule-admit-outcome-tier-c-route out-clear) => 'tier-c-zero-rereason-l0-seeded)
            (check (fx>= (byzantine-capsule-admit-outcome-fwht-slot out-clear) 0) => #t)
            (check (byzantine-capsule-admit-outcome-admitted? out-tie) => #t)
            (check (byzantine-capsule-admit-outcome-tier-c-route out-tie) => 'tier-c-tie-band-1wave-reanchor)
            (check (byzantine-capsule-mesh-node-forgeries-slashed node) => 0)
            (check (byzantine-capsule-mesh-node-honest-tie-reanchors node) => 1)))))

    ;; ------------------------------------------------------------------------
    ;; 3. Zero-Consensus 4x-Unrolled CRDT Bitset Gossip Convergence & Coupled
    ;;    44-Bit Revocation Epoch + Causal-Cone Invalidation (`bts9c`)
    ;; ------------------------------------------------------------------------
    (test-case "Zero-consensus CRDT bitset gossip converges Ascend<->GPU L0 pools & fences epoch/cone revocation"
      (let* ((spec1 (make-ascent-think-spec
                      '() '((within certified_bound)) '((nonzero zero))
                      '((denom nonzero true) (bound certified_bound 152KiB))))
             (spec2 (make-ascent-think-spec
                      '() '((ready verified_ready)) '((nonzero zero))
                      '((gate verified_ready ok))))
             (doc1  "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
             (doc2  "thought {\n  hole g1 = [root] : solved(\"gate:ready:ok\");\n  goal g2 = [g1];\n}")
             (n-a   (create-byzantine-capsule-mesh-node "ascend-node-a" (list spec1 spec2)))
             (n-b   (create-byzantine-capsule-mesh-node "gpu-node-b"    (list spec1 spec2))))
        (begin-capsule-mesh-vsync-frame! n-a 1000)
        (begin-capsule-mesh-vsync-frame! n-b 1000)
        (let-values (((_ok1 _r1 cap1-raw)
                      (export-certified-thought-lemma-capsule doc1 spec1 min-logit-margin-milli: 52))
                     ((_ok2 _r2 cap2-raw)
                      (export-certified-thought-lemma-capsule doc2 spec2 min-logit-margin-milli: 48)))
          (let ((cap1 (:- cap1-raw thought-certified-lemma-capsule))
                (cap2 (:- cap2-raw thought-certified-lemma-capsule)))
            (admit-gossip-capsule-into-mesh-node!
              n-a (pack-byzantine-capsule-gossip-envelope
                    cap1 feature-tokens: '(denom nonzero bound 152KiB)
                    footprint-mask: #b0010 claimed-logit-milli: 18400)
              local-logit-milli: 18400)
            (admit-gossip-capsule-into-mesh-node!
              n-b (pack-byzantine-capsule-gossip-envelope
                    cap2 feature-tokens: '(gate ready ok)
                    footprint-mask: #b0100 claimed-logit-milli: 18400)
              local-logit-milli: 18400)

            (let* ((s-ab (gossip-sync-capsule-mesh-nodes! n-b n-a local-logit-milli: 18412))
                   (s-ba (gossip-sync-capsule-mesh-nodes! n-a n-b local-logit-milli: 18408)))
              (check (byzantine-capsule-gossip-sync-report-crdt-joined? s-ab) => #t)
              (check (byzantine-capsule-gossip-sync-report-crdt-joined? s-ba) => #t)
              (check (byzantine-capsule-gossip-sync-report-bitsets-converged? s-ba) => #t)
              (check (byzantine-capsule-gossip-sync-report-dst-popcount s-ba) => 2)
              (check (thought-fwht-pool-probe-verdict-status
                       (fwht-capsule-pool-probe!
                         (byzantine-capsule-mesh-node-fwht-pool n-b)
                         spec1 'g5 feature-tokens: '(denom nonzero bound 152KiB)))
                     => 'hit-zero-rereason))

            (let ((rev (revoke-capsule-mesh-epoch-and-cone! n-b #b0010)))
              (check (car rev) => 2)
              (check (fx>= (cdr rev) 1) => #t)
              (check (thought-fwht-pool-probe-verdict-status
                       (fwht-capsule-pool-probe!
                         (byzantine-capsule-mesh-node-fwht-pool n-b)
                         spec1 'g5 feature-tokens: '(denom nonzero bound 152KiB)))
                     => 'miss)
              (check (thought-fwht-pool-probe-verdict-status
                       (fwht-capsule-pool-probe!
                         (byzantine-capsule-mesh-node-fwht-pool n-b)
                         spec2 'g2 feature-tokens: '(gate ready ok)))
                     => 'hit-zero-rereason)
              (check (byzantine-capsule-gossip-sync-report-crdt-joined?
                       (gossip-sync-capsule-mesh-nodes! n-b n-a))
                     => #f)))))

      (let ((rows (benchmark-heterogeneous-capsule-mesh-regimes)))
        (check (length rows) => 4)
        (let ((r-kont (list-ref rows 3)))
          (check (byzantine-capsule-mesh-bench-row-consensus-rtt-rounds r-kont) => 0)
          (check (fl= (byzantine-capsule-mesh-bench-row-honest-false-slash-pct r-kont) 0.0) => #t)
          (check (fl= (byzantine-capsule-mesh-bench-row-byzantine-poison-catch-pct r-kont) 100.0) => #t)
          (check (fx>= (byzantine-capsule-mesh-bench-row-min-vsync-headroom-us r-kont) 4333) => #t))))))
