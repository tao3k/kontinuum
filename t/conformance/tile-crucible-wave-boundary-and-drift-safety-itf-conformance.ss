;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/wave-boundary.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/wave-boundary)

(include "conformance-funflow-runner.ss")

(def (mk-fused-edge (sram 16384) (icache 32))
  (hash ("sync_mode" "fused-in-register")
        ("prod_tier" "hot-gpu")
        ("cons_tier" "hot-gpu")
        ("residency_migration" "no-migration-needed")
        ("sufficient_stat" "zero-bit-elided")
        ("prod_cow" #f)
        ("cons_cow" #f)
        ("combined_sram_bytes" sram)
        ("combined_icache_ops" icache)
        ("raw_bytes" 4096)
        ("projected_bytes" 0)
        ("epistemic_min_bytes" 256)
        ("preserved_epistemic_bytes" 256)
        ("num_tiles" 4)
        ("per_tile_us" 5.0)
        ("sm_contention_us" 0.0)))

(def (mk-migration-edge)
  (hash ("sync_mode" "tile-lamport-overlap")
        ("prod_tier" "warm-uma")
        ("cons_tier" "hot-gpu")
        ("residency_migration" "emmu/zero-copy-uma-map")
        ("sufficient_stat" "closed-set-shortlist")
        ("prod_cow" #f)
        ("cons_cow" #f)
        ("raw_bytes" 4096)
        ("projected_bytes" 512)
        ("epistemic_min_bytes" 256)
        ("preserved_epistemic_bytes" 256)
        ("num_tiles" 4)
        ("per_tile_us" 6.0)
        ("sm_contention_us" 0.0)))

(def (mk-anti-preempt-edge)
  (hash ("sync_mode" "anti-preempt-delayed")
        ("prod_tier" "hot-gpu")
        ("cons_tier" "hot-gpu")
        ("residency_migration" "no-migration-needed")
        ("sufficient_stat" "super32-interval-cumulant")
        ("prod_cow" #t)
        ("cons_cow" #t)
        ("raw_bytes" 4096)
        ("projected_bytes" 1024)
        ("epistemic_min_bytes" 256)
        ("preserved_epistemic_bytes" 256)
        ("num_tiles" 4)
        ("per_tile_us" 4.0)
        ("sm_contention_us" 2.5)))

(.def (WaveBoundaryConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "tile-crucible-wave-boundary-and-drift-safety"
  source-path:          "kernel/tile-crucible/wave-boundary.ss"
  boundary-probe-id:    "tile-crucible-wave-boundary-and-drift-safety:distortion-cut-edge-epistemic-and-json-bounds"
  concurrency-probe-id: "tile-crucible-wave-boundary-and-drift-safety:concurrent-8thread-boundary-pricing-and-json-storm"
  attack-probe-id:      "tile-crucible-wave-boundary-and-drift-safety:attack:nan-timing-spoofed-marlin-bool-or-silent-cross-tier-bypass"
  worker-threads:       8
  worker-iters:         10

  replay-state!:
  (lambda (st)
    (let* ((ec   (cf-jint (cf-jref st "edgeCount")))
           (fe   (cf-jint (cf-jref st "fusedEdges")))
           (me   (cf-jint (cf-jref st "migrationEdges")))
           (lnz  (cf-jint (cf-jref st "lnZDriftMilli")))
           (risk (cf-jint (cf-jref st "riskMilliNats")))
           (meff (cf-jint (cf-jref st "mConeEffectiveRows")))
           (holes (fxmax 1 (fxquotient meff 8)))
           (edges (append (let lp ((i 0) (acc '()))
                            (if (fx>= i fe) acc (lp (fx+ i 1) (cons (mk-fused-edge) acc))))
                          (let lp ((i 0) (acc '()))
                            (if (fx>= i me) acc (lp (fx+ i 1) (cons (mk-migration-edge) acc))))))
           (spec  (hash ("schema" +wave-boundary-spec-schema-id+)
                        ("distortion_envelope" (hash ("batch_ulp_diff" 0)
                                                     ("cow_ulp_diff" 0)
                                                     ("ln_z_drift_milli" lnz)
                                                     ("risk_milli_nats" risk)
                                                     ("ttft_regression_bps" 10100)
                                                     ("vsync_slice_us" 1200)
                                                     ("inflight_cmdbufs" 2)
                                                     ("host_jitter_pct" 5)))
                        ("epistemic_envelope" (hash ("schema" +epistemic-cut-envelope-schema-id+)
                                                    ("marlin_cut_matched" #t)
                                                    ("marlin_grant_active" #t)
                                                    ("donor_rows_adopted" 2)
                                                    ("m_cone_parallel_holes" holes)
                                                    ("m_cone_overlap_count" 0)
                                                    ("gqa_fold_ratio" 8)
                                                    ("verified_entropy_bits" 256.0)
                                                    ("elapsed_ms" 2.0)
                                                    ("nsr_zero_dram_pct" 90.0)
                                                    ("l3_ecm_wakeups" 1)))
                        ("boundary_edges" edges)))
           (rcpt  (validate-and-price-wave-boundary-spec spec)))
      (cf-assert-eq! "trace-admitted" (.@ rcpt admitted?) #t)
      (cf-assert-eq! "trace-edge-count" (.@ (.@ rcpt boundary-ledger) edge-count) ec)
      (cf-assert-eq! "trace-fused-edges" (.@ (.@ rcpt boundary-ledger) fused-zero-bit-edges) fe)
      (cf-assert-eq! "trace-mig-edges" (.@ (.@ rcpt boundary-ledger) explicit-migration-edges) me)
      (cf-assert-eq! "trace-meff" (.@ (.@ rcpt epistemic-ledger) m-cone-effective-rows) (fx* holes 8))))

  boundary-check!:
  (lambda ()
    ;; 1. Distortion risk envelope: exact ceilings & every fail-closed rejection
    (let-values (((ok1 r1 rec1) (validate-distortion-risk-envelope
                                  (hash ("batch_ulp_diff" 0) ("cow_ulp_diff" 0)
                                        ("ln_z_drift_milli" 20) ("risk_milli_nats" 105)
                                        ("ttft_regression_bps" 10300) ("vsync_slice_us" 1500)
                                        ("inflight_cmdbufs" 2) ("host_jitter_pct" 15)))))
      (cf-assert-eq! "dist-exact-ceiling-ok" ok1 #t)
      (cf-assert-eq! "dist-exact-reason" r1 'admitted)
      (cf-assert-true! "dist-contract-ok" (element? DistortionRiskEnvelopeContract rec1)))
    (for-each
      (lambda (case-row)
        (let-values (((ok? why _) (validate-distortion-risk-envelope (car case-row))))
          (cf-assert-eq! "dist-reject-ok" ok? #f)
          (cf-assert-eq! "dist-reject-why" why (cdr case-row))))
      (list (cons 42 'invalid-distortion-envelope)
            (cons '(1 2 3) 'invalid-distortion-envelope)
            (cons (hash ("batch_ulp_diff" -1)) 'malformed-distortion-scalars)
            (cons (hash ("batch_ulp_diff" 1)) 'batch-0ulp-invariance-violated)
            (cons (hash ("cow_ulp_diff" 1)) 'cow-rollback-0ulp-violated)
            (cons (hash ("ln_z_drift_milli" 21)) 'softcap-partition-drift-exceeded)
            (cons (hash ("risk_milli_nats" 106)) 'conformal-risk-ceiling-exceeded)
            (cons (hash ("ttft_regression_bps" 10301)) 'ttft-regression-sla-violated)
            (cons (hash ("vsync_slice_us" 1501)) 'vsync-microquantum-budget-violated)
            (cons (hash ("inflight_cmdbufs" 3)) 'vsync-microquantum-budget-violated)
            (cons (hash ("host_jitter_pct" 16)) 'host-jitter-threshold-exceeded)))
    (let-values (((ok-lim _w1 _r1) (validate-distortion-risk-envelope (hash) #f)))
      (cf-assert-eq! "dist-bad-lims" ok-lim #f))

    ;; 2. Cut-edge validation: all modes + newly hardened NaN/bool/negative SRAM rejections
    (let-values (((ok-ap _w2 _r2) (validate-boundary-cut-edge (mk-anti-preempt-edge))))
      (cf-assert-eq! "anti-preempt-ok" ok-ap #t))
    (let-values (((ok-cd _w3 _r3) (validate-boundary-cut-edge
                                (hash ("sync_mode" "completion-drain") ("raw_bytes" 2048)
                                      ("projected_bytes" 1024) ("epistemic_min_bytes" 256)
                                      ("preserved_epistemic_bytes" 256)))))
      (cf-assert-eq! "completion-drain-ok" ok-cd #t))
    (for-each
      (lambda (case-row)
        (let-values (((ok? why _) (validate-boundary-cut-edge (car case-row))))
          (cf-assert-eq! "edge-reject-ok" ok? #f)
          (cf-assert-eq! "edge-reject-why" why (cdr case-row))))
      (list (cons '(1 2) 'edge-not-object)
            (cons (hash ("sync_mode" "fused-in-register") ("prod_cow" "false")) 'malformed-boundary-flags)
            (cons (hash ("sync_mode" "fused-in-register") ("num_tiles" 0)) 'malformed-boundary-timing)
            (cons (hash ("sync_mode" "fused-in-register") ("per_tile_us" +nan.0)) 'malformed-boundary-timing)
            (cons (hash ("sync_mode" "fused-in-register") ("sm_contention_us" +nan.0)) 'malformed-boundary-timing)
            (cons (hash ("sync_mode" "fused-in-register") ("sm_contention_us" -1.0)) 'malformed-boundary-timing)
            (cons (hash ("sync_mode" "bogus")) 'unknown-boundary-sync-mode)
            (cons (hash ("sync_mode" "fused-in-register") ("prod_tier" "bogus")) 'unknown-residency-tier)
            (cons (hash ("sync_mode" "fused-in-register") ("residency_migration" "bogus")) 'unknown-migration-effect)
            (cons (hash ("sync_mode" "fused-in-register") ("sufficient_stat" "bogus")) 'unknown-sufficient-statistic)
            (cons (hash ("sync_mode" "tile-lamport-overlap") ("prod_tier" "hot-gpu") ("cons_tier" "hot-gpu")
                        ("residency_migration" "emmu/zero-copy-uma-map")) 'redundant-same-tier-migration)
            (cons (hash ("sync_mode" "fused-in-register") ("prod_tier" "warm-uma") ("cons_tier" "hot-gpu")
                        ("residency_migration" "emmu/zero-copy-uma-map")) 'silent-cross-tier-edge-forbidden)
            (cons (hash ("sync_mode" "fused-in-register") ("prod_cow" #t) ("cons_cow" #t))
                  'destructive-stateful-cow-fusion-forbidden)
            (cons (mk-fused-edge -1 16) 'megakernel-codebook-ceiling-exceeded)
            (cons (mk-fused-edge 32769 16) 'megakernel-codebook-ceiling-exceeded)
            (cons (mk-fused-edge 16384 65) 'megakernel-codebook-ceiling-exceeded)
            (cons (hash ("sync_mode" "tile-lamport-overlap") ("raw_bytes" 4096) ("projected_bytes" 128)
                        ("epistemic_min_bytes" 256) ("preserved_epistemic_bytes" 256))
                  'lossy-boundary-mutual-info-dropped)
            (cons (hash ("sync_mode" "tile-lamport-overlap") ("sm_contention_us" 1.5))
                  'unmitigated-concurrent-sm-contention)))

    ;; 3. Epistemic cut envelope: default #f, valid, spoofed bools, NaN, overlap, bad schema
    (let-values (((ok-def _ led) (validate-epistemic-cut-envelope #f 10000)))
      (cf-assert-eq! "ep-default-ok" ok-def #t)
      (cf-assert-true! "ep-default-contract" (element? EpistemicThroughputLedgerContract led)))
    (for-each
      (lambda (case-row)
        (let-values (((ok? why _) (validate-epistemic-cut-envelope (car case-row) 10000)))
          (cf-assert-eq! "ep-reject-ok" ok? #f)
          (cf-assert-eq! "ep-reject-why" why (cdr case-row))))
      (list (cons 99 'epistemic-envelope-not-object)
            (cons (hash ("schema" "bad")) 'invalid-epistemic-schema)
            (cons (hash ("marlin_cut_matched" "false")) 'malformed-epistemic-flags)
            (cons (hash ("donor_rows_adopted" 1) ("marlin_grant_active" #f)) 'unauthorized-or-stale-marlin-donor)
            (cons (hash ("m_cone_overlap_count" 1)) 'overlapping-m-cone-causal-race)
            (cons (hash ("verified_entropy_bits" +nan.0)) 'malformed-epistemic-scalars)
            (cons (hash ("elapsed_ms" 0.0)) 'malformed-epistemic-scalars)
            (cons (hash ("nsr_zero_dram_pct" 101.0)) 'malformed-epistemic-scalars)))
    (let-values (((ok-ttft _w4 _r4) (validate-epistemic-cut-envelope #f 0)))
      (cf-assert-eq! "ep-bad-ttft" ok-ttft #f))

    ;; 4. Full spec pricing, JSON parsing + fault telemetry, report ledger derivation & hash export
    (reset-wave-boundary-fault-count!)
    (let ((bad-json-rcpt (validate-wave-boundary-json "{broken")))
      (cf-assert-eq! "bad-json-rejected" (.@ bad-json-rcpt admitted?) #f)
      (cf-assert-eq! "bad-json-reason" (.@ bad-json-rcpt reason) 'malformed-json)
      (cf-assert-eq! "bad-json-fault-inc" (wave-boundary-fault-count) 1))
    (let ((good-json
           "{\"schema\":\"dsl/wave-boundary-spec\",\"boundary_edges\":[{\"sync_mode\":\"fused-in-register\",\"prod_tier\":\"hot-gpu\",\"cons_tier\":\"hot-gpu\",\"residency_migration\":\"no-migration-needed\",\"sufficient_stat\":\"zero-bit-elided\",\"combined_sram_bytes\":16384,\"combined_icache_ops\":16,\"raw_bytes\":4096,\"projected_bytes\":0,\"epistemic_min_bytes\":256,\"preserved_epistemic_bytes\":256,\"num_tiles\":4,\"per_tile_us\":5.0,\"sm_contention_us\":0.0}]}"))
      (let ((rcpt (validate-wave-boundary-json good-json)))
        (cf-assert-eq! "good-json-ok" (.@ rcpt admitted?) #t)
        (cf-assert-true! "rcpt-contract" (element? WaveBoundaryValidationReceiptContract rcpt))
        (let ((h (wave-boundary-receipt->hash rcpt)))
          (cf-assert-eq! "rcpt-hash-admitted" (hash-ref h "admitted") #t)
          (cf-assert-eq! "rcpt-hash-reason" (hash-ref h "reason") "admitted"))))
    (let ((rep (.o trial-receipts:
                     (list (.o prologue-id: 'sparse-index-gather epilogue-id: 'closed-set-shortlist
                               batch-m: 4 dim-n: 64 dim-k: 64 measured-us: 12.0 predicted-us: 10.0)
                           (.o prologue-id: 'identity epilogue-id: 'linear-store
                               batch-m: 2 dim-n: 64 dim-k: 64 measured-us: 8.0 predicted-us: 9.0))
                   pareto-winners:
                     (list (.o measured-us: 8.0)))))
      (let-values (((bl el) (derive-report-shannon-ledgers rep)))
        (cf-assert-true! "derived-bl-ok" (element? ShannonBoundaryLedgerContract bl))
        (cf-assert-true! "derived-el-ok" (element? EpistemicThroughputLedgerContract el))
        (cf-assert-eq! "derived-edges" (.@ bl edge-count) 2)
        (cf-assert-eq! "derived-mig" (.@ bl explicit-migration-edges) 1)
        (cf-assert-eq! "derived-knee-crossed" (.@ el matrix-knee-crossed?) #t)))
    (let ((small-rep (.o trial-receipts:
                           (list (.o prologue-id: 'identity epilogue-id: 'linear-store
                                     batch-m: 1 dim-n: 64 dim-k: 64 measured-us: 5.0 predicted-us: 5.0))
                         pareto-winners: '())))
      (let-values (((_bl2 el2) (derive-report-shannon-ledgers small-rep)))
        (cf-assert-eq! "derived-small-knee-false" (.@ el2 matrix-knee-crossed?) #f)))))

  properties:
  (list
    (cf-property 'valid-distortion-bounds-admitted
      (gen-fixnum-range 0 20)
      (lambda (_spec lnz)
        (let-values (((ok? why _) (validate-distortion-risk-envelope
                                    (hash ("ln_z_drift_milli" lnz) ("risk_milli_nats" (fx* lnz 5))))))
          (and ok? (eq? why 'admitted))))
      trials: 30 seed: 30201)
    (cf-property 'over-ceiling-drift-always-rejected
      (gen-fixnum-range 21 200)
      (lambda (_spec lnz)
        (let-values (((ok? why _) (validate-distortion-risk-envelope (hash ("ln_z_drift_milli" lnz)))))
          (and (not ok?) (eq? why 'softcap-partition-drift-exceeded))))
      trials: 30 seed: 30202))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid k)
    (let* ((lnz (fxmodulo (fx+ tid k) 21))
           (spec (hash ("schema" +wave-boundary-spec-schema-id+)
                       ("distortion_envelope" (hash ("ln_z_drift_milli" lnz) ("risk_milli_nats" 50)))
                       ("boundary_edges" (list (mk-fused-edge) (mk-migration-edge)))))
           (rcpt (validate-and-price-wave-boundary-spec spec)))
      (cf-assert-eq! "w-admitted" (.@ rcpt admitted?) #t)
      (cf-assert-eq! "w-edges" (.@ (.@ rcpt boundary-ledger) edge-count) 2)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((lnz  (cf-jint (cf-jref final-st "lnZDriftMilli")))
           (risk (cf-jint (cf-jref final-st "riskMilliNats")))
           (spec-drift (hash ("schema" +wave-boundary-spec-schema-id+)
                             ("distortion_envelope" (hash ("ln_z_drift_milli" lnz) ("risk_milli_nats" risk)))
                             ("boundary_edges" (list (mk-fused-edge)))))
           (spec-nan   (hash ("schema" +wave-boundary-spec-schema-id+)
                             ("boundary_edges" (list (hash ("sync_mode" "fused-in-register")
                                                           ("sm_contention_us" +nan.0))))))
           (spec-spoof (hash ("schema" +wave-boundary-spec-schema-id+)
                             ("epistemic_envelope" (hash ("marlin_cut_matched" "false")
                                                         ("donor_rows_adopted" 2)))
                             ("boundary_edges" (list (mk-fused-edge))))))
      (and (not (.@ (validate-and-price-wave-boundary-spec spec-drift) admitted?))
           (not (.@ (validate-and-price-wave-boundary-spec spec-nan) admitted?))
           (not (.@ (validate-and-price-wave-boundary-spec spec-spoof) admitted?)))))

(def (main . args)
  (conformance-funflow-main! WaveBoundaryConformanceSpec. args))
