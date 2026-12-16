;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Performance Guard for Kontinuum's 5-Tier Shannon Rate-Distortion,
;;; DPI/Fano Escape, Anti-Hacking Zero-Gain Dark-Slot Water-Filling & Live
;;; `IDWR` Epistemic Collapse Continuum (`ECC-1..8`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-collapse-nodecode-bridge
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
          (check (hash-get (idwr-ecc-telemetry-hash) "fault_count") => 0))))))
