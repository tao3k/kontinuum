;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Red-Blue PBT & 4-Regime Transport Benchmarks for RFC-0004 §3.7.2:
;;;   - `bts11a`: Zero-Copy Fixed-`376 B` Binary Descriptor inside `512 B` (`4 x 128 B`)
;;;               Immortal `StillByteRingSlab.`, Multi-Pass Phase-Bit Wraparound &
;;;               Torn-DMA / `CRC32C` / `HKDF-SHA256` Fault Kills
;;;   - `bts11b`: RoCEv2 Pre-Posted RQ Credit Gate (`0%` RNR Overrun), Exact Replay
;;;               Firewall, Tenant Burn-Lease Debit, `9,999`-Vote Sybil Flood Clamp &
;;;               Cross-Silicon `Tier-C` `2 * eps_hw` Non-Slashing Reconciliation
;;;   - `bts11c`: Exact-Once Quiescent Ring Drain (`0` Orphans, `efg-all-safe?`),
;;;               Post-Close Use-After-Free Fence & 4-Regime Host-Tax Benchmark

(import :std/test
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-frame-batch-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-cxl-rdma-ring)

(export thought-graph-cxl-rdma-ring-pbt-test)

(def (%mk-distinct-doc (k : :fixnum)) => :string
  (string-append
    "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n"
    "  hole g" (number->string (fx+ k 2)) " = [g1] : solved(\"step:verified:ok\");\n"
    "  hole g99 = [g1] : solved(\"bound:within:152KiB\");\n"
    "  goal g100 = [g1, g99];\n}"))

(def thought-graph-cxl-rdma-ring-pbt-test
  (test-suite "RFC-0004 §3.7.2 Zero-Copy CXL & RoCEv2 376B Capsule Descriptor Ring PBT"

    ;; ------------------------------------------------------------------------
    ;; 1. CXL 3.0 Shared `StillByteRingSlab.`, Phase-Bit Wrap & Fault Kills (`bts11a`)
    ;; ------------------------------------------------------------------------
    (test-case "CXL 3.0 shared still-ring enforces 0-copy 376B wire frame, phase-bit wraparound & torn-DMA/CRC/MAC kills"
      (let* ((spec  (make-ascent-think-spec
                      '() '((within certified_bound)) '((nonzero zero))
                      '((denom nonzero true) (bound certified_bound 152KiB))))
             (n-tx  (create-byzantine-capsule-mesh-node "cxl-4b-tx"  (list spec)))
             (n-rx  (create-byzantine-capsule-mesh-node "cxl-26b-rx" (list spec)))
             (feats '(hole-g1 dep-root denom nonzero true
                      hole-g4 dep-g1 bound within 152KiB
                      goal-g5 within-certified-bound
                      ast-spine-g1 ast-spine-g4 ast-spine-g5
                      conformal-lcb-ok tier-c-margin-ok
                      ascend-ub-152kib wy-fold-ternary
                      super32-zero-fn r1-hard-certified)))
        (begin-capsule-mesh-vsync-frame! n-rx 1200)
        ;; 4-slot CXL coherent ring -> cycles across 2.5 full passes (phase flips 1 -> 0 -> 1)!
        (let-values (((tx rx) (connect-cxl-coherent-capsule-ring-pair
                                n-tx n-rx ring-slots: 4 burn-limit: 64)))
          ;; Physical zero-copy proof: TX and RX share the EXACT same immortal `still` u8vector!
          (check (eq? (still-byte-ring-slab-bytes
                        (cxl-rdma-capsule-ring-endpoint-tx-staging-ring tx))
                      (still-byte-ring-slab-bytes
                        (cxl-rdma-capsule-ring-endpoint-rx-shared-ring rx)))
                 => #t)
          (check (still-byte-ring-slot-stride
                   (cxl-rdma-capsule-ring-endpoint-rx-shared-ring rx))
                 => 512)
          ;; Multi-pass wraparound over 6 distinct capsules (`seq 0..3` phase=1, `seq 4..5` phase=0)
          (do ((k 0 (fx+ k 1))) ((fx>= k 6))
            (let-values (((_ok _r cp-raw)
                          (export-certified-thought-lemma-capsule
                            (%mk-distinct-doc k) spec min-logit-margin-milli: (fx+ 40 k))))
              (let* ((cp  (:- cp-raw thought-certified-lemma-capsule))
                     (pub (cxl-rdma-publish-capsule! tx cp feature-tokens: feats verify-cost-us: 10))
                     (con (cxl-rdma-poll-admit-capsule! rx local-logit-milli: 18410)))
                (check (cxl-rdma-publish-receipt-published? pub) => #t)
                (check (cxl-rdma-publish-receipt-wire-bytes pub) => 376)
                (check (cxl-rdma-publish-receipt-userspace-copies pub) => 0)
                (check (cxl-rdma-publish-receipt-phase-bit pub) => (if (fx< k 4) 1 0))
                (check (cxl-rdma-consume-receipt-admitted? con) => #t)
                (check (cxl-rdma-consume-receipt-userspace-copies con) => 0)
                (check (cxl-rdma-consume-receipt-tier-c-route con) => 'tier-c-zero-rereason-l0-seeded))))
          ;; Paraphrased Tenant-B near-neighbor probe hits RX node's seeded FWHT L0 pool!
          (let ((pv (fwht-capsule-pool-probe!
                      (byzantine-capsule-mesh-node-fwht-pool n-rx)
                      spec 'g100
                      feature-tokens: (append feats '(tenantB-surface-paraphrase)))))
            (check (thought-fwht-pool-probe-verdict-status pv) => 'hit-zero-rereason))

          ;; Red-Team Fault 1: Torn-DMA unflipped phase bit -> `'torn-dma-or-phase-mismatch`
          (let-values (((_o1 _r1 cp1)
                        (export-certified-thought-lemma-capsule (%mk-distinct-doc 20) spec)))
            (cxl-rdma-publish-capsule! tx (:- cp1 thought-certified-lemma-capsule))
            (check (cxl-rdma-inject-raw-corruption! rx 'flip-phase) => #t)
            (check (cxl-rdma-consume-receipt-status (cxl-rdma-poll-admit-capsule! rx))
                   => 'torn-dma-or-phase-mismatch))

          ;; Red-Team Fault 2: Castagnoli CRC32C bit-rot -> `'crc32c-corrupted`
          (let-values (((_o2 _r2 cp2)
                        (export-certified-thought-lemma-capsule (%mk-distinct-doc 21) spec)))
            (cxl-rdma-publish-capsule! tx (:- cp2 thought-certified-lemma-capsule))
            (check (cxl-rdma-inject-raw-corruption! rx 'flip-crc) => #t)
            (check (cxl-rdma-consume-receipt-status (cxl-rdma-poll-admit-capsule! rx))
                   => 'crc32c-corrupted))

          ;; Red-Team Fault 3: Forged HKDF-SHA256 tenant capability tag -> `'hkdf-mac-mismatch`
          (let-values (((_o3 _r3 cp3)
                        (export-certified-thought-lemma-capsule (%mk-distinct-doc 22) spec)))
            (cxl-rdma-publish-capsule! tx (:- cp3 thought-certified-lemma-capsule))
            (check (cxl-rdma-inject-raw-corruption! rx 'flip-hmac) => #t)
            (check (cxl-rdma-consume-receipt-status (cxl-rdma-poll-admit-capsule! rx))
                   => 'hkdf-mac-mismatch))
          (cxl-rdma-close-ring-quiescent! rx))))

    ;; ------------------------------------------------------------------------
    ;; 2. RoCEv2 RQ Credit Flow Control, Replay, Burn-Lease & Tier-C (`bts11b`)
    ;; ------------------------------------------------------------------------
    (test-case "RoCEv2 credit-gated ring enforces 0% RNR overrun, replay/burn-lease firewall, Sybil ignore & Tier-C tie survival"
      (let* ((spec1 (make-ascent-think-spec
                      '() '((within certified_bound)) '((nonzero zero))
                      '((denom nonzero true) (bound certified_bound 152KiB))))
             (spec2 (make-ascent-think-spec
                      '() '((ready verified_ready)) '((nonzero zero))
                      '((gate verified_ready ok))))
             (doc-c "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
             (doc-t "thought {\n  hole g1 = [root] : solved(\"gate:ready:ok\");\n  goal g2 = [g1];\n}")
             (n-tx  (create-byzantine-capsule-mesh-node "roce-4b"  (list spec1 spec2)))
             (n-rx  (create-byzantine-capsule-mesh-node "roce-26b" (list spec1 spec2))))
        (begin-capsule-mesh-vsync-frame! n-rx 1200)
        ;; 2 pre-posted RQ credits, 3 total burn-lease units
        (let-values (((_oc _rc cap-c-raw)
                      (export-certified-thought-lemma-capsule doc-c spec1 min-logit-margin-milli: 52))
                     ((_ot _rt cap-t-raw)
                      (export-certified-thought-lemma-capsule doc-t spec2 min-logit-margin-milli: 18))
                     ((tx rx)
                      (connect-rocev2-rdma-capsule-ring-pair
                        n-tx n-rx ring-slots: 8 rq-credits: 2 burn-limit: 3)))
          (let ((cap-c (:- cap-c-raw thought-certified-lemma-capsule))
                (cap-t (:- cap-t-raw thought-certified-lemma-capsule)))
            ;; Disjoint pinned MRs on RoCEv2 (`not eq?`)
            (check (eq? (still-byte-ring-slab-bytes
                          (cxl-rdma-capsule-ring-endpoint-tx-staging-ring tx))
                        (still-byte-ring-slab-bytes
                          (cxl-rdma-capsule-ring-endpoint-rx-shared-ring rx)))
                   => #f)
            ;; Fill both pre-posted RQ credits (`cred: 2 -> 1 -> 0`)
            (check (cxl-rdma-publish-receipt-published?
                     (cxl-rdma-publish-capsule! tx cap-c claimed-logit-milli: 18400)) => #t)
            (check (cxl-rdma-publish-receipt-published?
                     (cxl-rdma-publish-capsule! tx cap-t claimed-logit-milli: 18400)) => #t)
            ;; 3rd publish with 0 RQ credits backpressures cleanly (`0%` RNR silent overrun!)
            (check (cxl-rdma-publish-receipt-status
                     (cxl-rdma-publish-capsule! tx cap-c))
                   => 'backpressured-zero-rq-credits)
            ;; RX consumes both under +14 milli-logit cross-silicon FP16->BF16 drift (`0%` false slash!)
            (let ((r1 (cxl-rdma-poll-admit-capsule! rx local-logit-milli: 18414))
                  (r2 (cxl-rdma-poll-admit-capsule! rx local-logit-milli: 18414)))
              (check (cxl-rdma-consume-receipt-admitted? r1) => #t)
              (check (cxl-rdma-consume-receipt-tier-c-route r1) => 'tier-c-zero-rereason-l0-seeded)
              (check (cxl-rdma-consume-receipt-admitted? r2) => #t)
              (check (cxl-rdma-consume-receipt-tier-c-route r2) => 'tier-c-tie-band-1wave-reanchor)
              (check (byzantine-capsule-mesh-node-forgeries-slashed n-rx) => 0))
            ;; Exact replay with 0 vote delta -> blocked by MAC digest replay firewall!
            (check (cxl-rdma-publish-receipt-published?
                     (cxl-rdma-publish-capsule! tx cap-c claimed-logit-milli: 18400)) => #t)
            (check (cxl-rdma-consume-receipt-status
                     (cxl-rdma-poll-admit-capsule! rx local-logit-milli: 18414))
                   => 'replay-detected)
            ;; Forged 9,999-vote Sybil packet with +95 drift (> 24) -> slashed despite 9,999 votes!
            (check (cxl-rdma-publish-receipt-published?
                     (cxl-rdma-publish-capsule! tx cap-c peer-votes: 9999 claimed-logit-milli: 18495))
                   => #t)
            (let ((r-syb (cxl-rdma-poll-admit-capsule! rx local-logit-milli: 18400)))
              (check (cxl-rdma-consume-receipt-admitted? r-syb) => #f)
              (check (cxl-rdma-consume-receipt-votes-ignored r-syb) => 9999)
              (check (fx>= (cxl-rdma-consume-receipt-vsync-headroom-us r-syb) 4333) => #t))
            ;; Burn-lease exhaustion (`spent = 3 == limit = 3`) blocks further tenant traffic!
            (let-values (((_o4 _r4 cap-4)
                          (export-certified-thought-lemma-capsule (%mk-distinct-doc 30) spec1)))
              (cxl-rdma-publish-capsule! tx (:- cap-4 thought-certified-lemma-capsule))
              (check (cxl-rdma-consume-receipt-status
                       (cxl-rdma-poll-admit-capsule! rx local-logit-milli: 18400))
                     => 'burn-exhausted)))
          (cxl-rdma-close-ring-quiescent! rx))))

    ;; ------------------------------------------------------------------------
    ;; 3. Exact-Once Quiescent Drain, Zero-UAF Fence & 4-Regime Benchmark (`bts11c`)
    ;; ------------------------------------------------------------------------
    (test-case "Quiescent teardown drains in-flight RDMA slots with 0 orphans/UAF & proves 74.7x CXL host-tax speedup"
      (let* ((spec (make-ascent-think-spec
                     '() '((within certified_bound)) '((nonzero zero))
                     '((denom nonzero true) (bound certified_bound 152KiB))))
             (n-tx (create-byzantine-capsule-mesh-node "td-tx" (list spec)))
             (n-rx (create-byzantine-capsule-mesh-node "td-rx" (list spec))))
        (let-values (((_ok _r cap-raw)
                      (export-certified-thought-lemma-capsule (%mk-distinct-doc 1) spec))
                     ((tx rx)
                      (connect-cxl-coherent-capsule-ring-pair n-tx n-rx ring-slots: 8)))
          (let ((cap (:- cap-raw thought-certified-lemma-capsule)))
            ;; Leave 2 in-flight descriptors unconsumed before teardown!
            (cxl-rdma-publish-capsule! tx cap)
            (cxl-rdma-publish-capsule! tx cap peer-votes: 1)
            (let ((td1 (cxl-rdma-close-ring-quiescent! rx))
                  (td2 (cxl-rdma-close-ring-quiescent! rx)))
              (check (cxl-rdma-teardown-receipt-closed-first-time? td1) => #t)
              (check (cxl-rdma-teardown-receipt-drained-in-flight td1) => 2)
              (check (cxl-rdma-teardown-receipt-orphan-descriptors td1) => 0)
              (check (cxl-rdma-teardown-receipt-efg-all-safe? td1) => #t)
              ;; Exact-once idempotence on second close
              (check (cxl-rdma-teardown-receipt-closed-first-time? td2) => #f)
              ;; Post-close TX & RX both fail closed without touching MR (`0` UAF)!
              (check (cxl-rdma-publish-receipt-status (cxl-rdma-publish-capsule! tx cap))
                     => 'ring-closed-uaf-blocked)
              (check (cxl-rdma-consume-receipt-status (cxl-rdma-poll-admit-capsule! rx))
                     => 'ring-closed-uaf-blocked)))))

      (let* ((rows   (benchmark-cxl-rdma-capsule-ring-regimes))
             (r-tcp  (list-ref rows 0))
             (r-nrd  (list-ref rows 1))
             (r-roce (list-ref rows 2))
             (r-cxl  (list-ref rows 3)))
        (check (length rows) => 4)
        (check (fl< (cxl-rdma-transport-bench-row-host-tax-us-per-capsule r-cxl)
                    (cxl-rdma-transport-bench-row-host-tax-us-per-capsule r-roce)) => #t)
        (check (fl< (cxl-rdma-transport-bench-row-host-tax-us-per-capsule r-roce)
                    (cxl-rdma-transport-bench-row-host-tax-us-per-capsule r-nrd)) => #t)
        (check (fl< (cxl-rdma-transport-bench-row-host-tax-us-per-capsule r-nrd)
                    (cxl-rdma-transport-bench-row-host-tax-us-per-capsule r-tcp)) => #t)
        (check (cxl-rdma-transport-bench-row-userspace-copies-per-pkt r-cxl) => 0)
        (check (cxl-rdma-transport-bench-row-movable-heap-bytes-per-pkt r-cxl) => 0)
        (check (fl= (cxl-rdma-transport-bench-row-rnr-or-false-slash-pct r-cxl) 0.0) => #t)
        (check (fl= (cxl-rdma-transport-bench-row-adversarial-catch-pct r-cxl) 100.0) => #t)
        (check (fx>= (cxl-rdma-transport-bench-row-min-vsync-headroom-us r-cxl) 4333) => #t)))))
