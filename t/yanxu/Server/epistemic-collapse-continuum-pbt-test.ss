;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Performance Guard for Kontinuum's 5-Tier Shannon Rate-Distortion,
;;; DPI/Fano Escape, Anti-Hacking Zero-Gain Dark-Slot Water-Filling & Live
;;; `IDWR` Epistemic Collapse Continuum (`ECC-1..8`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
        :tao3k/kontinuum/std/algorithms/depth-exit-waterfill-continuum-policy
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-collapse-nodecode-bridge
        :tao3k/kontinuum/server/delimited-control/stratum-graph-wire
        :tao3k/kontinuum/server/delimited-control/epistemic-collapse-gateway)

(export epistemic-collapse-continuum-pbt-test)

(def epistemic-collapse-continuum-pbt-test
  (test-suite "epistemic-collapse-continuum-shannon-pbt"

    (test-case "ECC-1/2: DPI Sufficiency vs Fano Escape exact duality"
      (check (ecc-dpi-sufficiency-satisfied? 0 0) => #t)
      (check (ecc-dpi-sufficiency-satisfied? 105 0) => #t)
      (check (ecc-dpi-sufficiency-satisfied? 106 0) => #f)
      (check (ecc-dpi-sufficiency-satisfied? 20 1) => #f)
      (check (ecc-fano-deficit-escape-required? 106 0) => #t)
      (check (ecc-fano-deficit-escape-required? 20 1) => #t)
      (check (ecc-fano-deficit-escape-required? 50 0) => #f)
      (check (<= (ecc-prob-bp->risk-lcb-mnats 9004) 105) => #t)
      (check (> (ecc-prob-bp->risk-lcb-mnats 8999) 105) => #t))

    (test-case "ECC-3/4: Anti-Hacking Zero-Gain Water-Filling & 4-D Rate-Distortion Spine Envelope"
      (let* ((p-dpi   (make-shannon-probe-envelope 'dpi   4 60  0 400 1000 40.0 5 10))
             (p-low   (make-shannon-probe-envelope 'low   4 240 0 120 1000 40.0 5 10))  ;; 120 < 150 -> silent
             (p-drift (make-shannon-probe-envelope 'drift 4 240 0 600 1000 40.0 21 10)) ;; |ΔlnZ|=21 > 20 -> park
             (p-hi    (make-shannon-probe-envelope 'hi    4 240 0 500 1000 80.0 12 20)) ;; 500 >= 150 -> admit
             (plan    (solve-shannon-waterfill-hybrid-wave
                        2 4 300.0 15000 30000 (list p-low p-dpi p-drift p-hi))))
        (check (map shannon-probe-envelope-probe-id (cdr (assq 'admitted-waterfill plan))) => '(hi))
        (check (map shannon-probe-envelope-probe-id (cdr (assq 'dpi-collapsed-now plan))) => '(dpi))
        (check (map shannon-probe-envelope-probe-id (cdr (assq 'parked-rd-envelope plan))) => '(drift))
        (check (map shannon-probe-envelope-probe-id (cdr (assq 'silent-zero-gated plan))) => '(low))
        ;; 6 dark slots available (8 - 2), 1 admitted -> 5 remain +0.0f silent!
        (check (cdr (assq 'silent-dark-slots plan)) => 5)))

    (test-case "ECC-5/6: Hole-DAG parser, Stride-16 shortlist, & strategy wire roundtrip"
      (let-values (((ok? segs ns nc no)
                    (slot-collapse-parse-hole-template
                      "{\"action\": \"{{enum:block|allow|audit}}\", \"risk\": \"{{enum:critical|low}}\", \"reason\": \"{{span:12}}\"}")))
        (check ok? => #t)
        (check ns => 4)
        (check nc => 2)
        (check no => 1)
        (check (slot-collapse-strategy? (slot-collapse-encode-holedag-strategy 105 500 segs)) => #t))
      (check (ecc-shortlist-stride-padded-len 4 248320) => 64)
      (check (ecc-shortlist-stride-padded-len 4 32) => 0)
      (check (slot-collapse-strategy? (slot-collapse-encode-nodecode-strategy 105 500 #t '("YES" "NO"))) => #t))

    (test-case "ECC-7: Gateway L0 probation -> proposer != endorser graduation -> O(1) epoch revocation"
      (idwr-ecc-reset!)
      (let ((req (hash ("temperature" 0.0))))
        ;; Observation #1: probation only (MUST NOT graduate on 1 hit!)
        (idwr-ecc-observe-completion! req "wire-p1" 1 0.0 #f "base" "Shannon answer." "stop" #f)
        (check (hash-get (idwr-ecc-telemetry-hash) "l0_crystallized") => 0)
        (check (hash-get (idwr-ecc-telemetry-hash) "l0_probation_observations") => 1)
        ;; Observation #2 (independent endorser, exact parity): crystallizes into L0!
        (idwr-ecc-observe-completion! req "wire-p1" 1 0.0 #f "base" "Shannon answer." "stop" #f)
        (check (hash-get (idwr-ecc-telemetry-hash) "l0_crystallized") => 1)
        ;; Coupled O(1) world-epoch revocation bumps epoch and clears stale L0
        (let ((ep2 (idwr-ecc-revoke-world-epoch!)))
          (check ep2 => 2)
          (check (hash-get (idwr-ecc-telemetry-hash) "l0_revocations") => 1)
          (check (hash-get (idwr-ecc-telemetry-hash) "conservation_ok") => #t)
          (check (hash-get (idwr-ecc-telemetry-hash) "fault_count") => 0))))

    (test-case "ECC-9/10: Certified mid-layer depth early-exit, OpenJEV L26 refutation & 0L resume"
      ;; Real-silicon OpenJEV L26 counterexample (`gap=1817 <= 26400`, `R=151 > 105`) MUST fail closed
      (check (dewc-tail-flip-bound-milli 26 32 2200) => 26400)
      (check (dewc-depth-exit-certified? 26 32 2200 1817 8600 1400 151 0 105 500 #t) => #f)
      ;; Certified interior exit (`margin=8801 > 8800`, `R=20 <= 105`, non-destructive `bx != bnorm`)
      (check (dewc-depth-exit-admissible? 30 32 8 9 0 #t #f #f) => #t)
      (check (dewc-depth-exit-admissible? 30 32 8 8 0 #t #f #f) => #f)
      (check (dewc-depth-exit-admissible? 30 32 8 9 0 #t #t #f) => #f)
      (check (dewc-depth-exit-certified? 30 32 2200 8801 9800 200 20 0 105 500 #t) => #t)
      (check (dewc-depth-exit-zero-recompute-resume-valid? 0 0 30 32 #t) => #t)
      (check (dewc-depth-exit-zero-recompute-resume-valid? 0 6 26 32 #f) => #t)
      (check (dewc-depth-exit-zero-recompute-resume-valid? 1 6 26 32 #f) => #f)
      ;; Extended depth-exit strategy wire encoding
      (let ((s (slot-collapse-encode-nodecode-depth-strategy 105 500 #t 30 2200 '("YES" "NO"))))
        (check (slot-collapse-strategy? s) => #t)))

    (test-case "ECC-11/12: Surgical DReD per-cone revocation (0% stale bleed, 0% collateral)"
      (idwr-ecc-reset!)
      (let* ((req-a (hash ("temperature" 0.0) ("fact_ids" (list "fact-reactor-v1"))))
             (req-b (hash ("temperature" 0.0) ("fact_ids" (list "fact-optical-v1"))))
             (sent-cnt 0)
             (fake-send (lambda (_c _st _h) (set! sent-cnt (+ sent-cnt 1)))))
        ;; Crystallize both A (reactor) and B (optical)
        (idwr-ecc-observe-completion! req-a "wire-reactor" 1 0.0 #f "base" "515 Volts" "stop" #f)
        (idwr-ecc-observe-completion! req-a "wire-reactor" 1 0.0 #f "base" "515 Volts" "stop" #f)
        (idwr-ecc-observe-completion! req-b "wire-optical" 1 0.0 #f "base" "880 nm" "stop" #f)
        (idwr-ecc-observe-completion! req-b "wire-optical" 1 0.0 #f "base" "880 nm" "stop" #f)
        (check (hash-get (idwr-ecc-telemetry-hash) "l0_crystallized") => 2)
        ;; Compile a context_graph defeating ONLY `fact-reactor-v1`
        (let* ((cg-req
                (hash ("context_graph"
                       (hash ("root_id" "n-root")
                             ("defeated_ids" (list "fact-reactor-v1"))
                             ("nodes" (list (hash ("id" "fact-reactor-v1") ("stratum" 0) ("epoch" 1) ("content" "old"))
                                            (hash ("id" "n-root") ("stratum" 1) ("epoch" 1) ("parents" (list "fact-reactor-v1")) ("content" "new")))))))))
          (let-values (((ok? _wire dred-ids _ec _ed)
                        (idwr-compile-request-turns-wire-with-defeats! cg-req "")))
            (check ok? => #t)
            (check (and (member "fact-reactor-v1" dred-ids) #t) => #t)
            (idwr-ecc-revoke-fact-ids! dred-ids)
            ;; Reactor entry MUST miss (0% stale bleed); Optical entry MUST still hit L0 (0% collateral)!
            (check (idwr-ecc-try-l0-short-circuit! #f req-a "wire-reactor" 1 "m" 0.0 #f #f "base" fake-send fake-send) => #f)
            (check (idwr-ecc-try-l0-short-circuit! #f req-b "wire-optical" 1 "m" 0.0 #f #f "base" fake-send fake-send) => #t)
            (check sent-cnt => 1)
            (check (>= (hash-get (idwr-ecc-telemetry-hash) "dred_cone_revocations") 1) => #t))))

    (test-case "ECC-13/14: Live Tier 2 Shannon Waterfill handler conservation & zero-GPU short-circuit"
      (idwr-ecc-reset!)
      (let* ((resp #f)
             (gpu-calls 0)
             (wf-req
              (hash ("active_decode_batch" 2)
                    ("active_layer" 4)
                    ("decode_est_us" 400.0)
                    ("active_power_mw" 15000)
                    ("power_cap_mw" 30000)
                    ("waterfill_probes"
                     (list (hash ("probe_id" "p-dpi")   ("posterior_risk_lcb_mnats" 40)  ("expected_info_gain_mnats" 400) ("marginal_energy_uj" 1000))
                           (hash ("probe_id" "p-low")   ("posterior_risk_lcb_mnats" 240) ("expected_info_gain_mnats" 80)  ("marginal_energy_uj" 1000))
                           (hash ("probe_id" "p-drift") ("posterior_risk_lcb_mnats" 240) ("expected_info_gain_mnats" 500) ("marginal_energy_uj" 1000) ("spine_log_z_drift_mnats" 25))
                           (hash ("probe_id" "p-hi")    ("posterior_risk_lcb_mnats" 240) ("expected_info_gain_mnats" 600) ("marginal_energy_uj" 1000)
                                 ("prompt" "Is 2+2=4?") ("decision_options" (list "YES" "NO"))))))))
        (check (idwr-ecc-waterfill-request? wf-req) => #t)
        (idwr-ecc-handle-waterfill-request!
          #f wf-req "openjev-4b"
          (lambda (_w _s) (set! gpu-calls (+ gpu-calls 1)) (values "YES" 9800 9600 0))
          (lambda (_c _st h) (set! resp h)))
        (check gpu-calls => 1)
        (let ((ec (hash-get resp "epistemic_collapse")))
          (check (hash-get ec "partition_conserved") => #t)
          (check (hash-get ec "admitted_count") => 1)
          (check (hash-get ec "dpi_collapsed_count") => 1)
          (check (hash-get ec "parked_rd_count") => 1)
          (check (hash-get ec "silent_zero_gated_count") => 1)
          (check (hash-get ec "silent_dark_slots") => 5))
        (let ((th (idwr-ecc-telemetry-hash)))
          (check (hash-get th "tier2_mimo_waterfill_hits") => 1)
          (check (hash-get th "zero_gain_silent_gates") => 1)
          (check (hash-get th "parked_rd_envelope") => 1)
          (check (hash-get th "dpi_short_circuits") => 1)
          (check (hash-get th "conservation_ok") => #t)
          (check (hash-get th "fault_count") => 0)))))))
