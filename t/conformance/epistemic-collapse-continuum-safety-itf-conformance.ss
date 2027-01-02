;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/algorithms/epistemic-collapse-continuum-policy.ss`
;;; (Shannon Rate-Distortion, DPI/Fano Escape, Anti-Hacking Zero-Gain Dark-Slot
;;; Water-Filling, Zero-Stale-Bleed L0 FWHT TLB & Hole-DAG Conservation).

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy)

(include "conformance-funflow-runner.ss")

(def (%mk-probe id layer risk defs gain e-uj lat drift infl)
  (make-shannon-probe-envelope id layer risk defs gain e-uj lat drift infl))

(.def (EpistemicCollapseContinuumConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "epistemic-collapse-continuum-safety"
  source-path:          "std/algorithms/epistemic-collapse-continuum-policy.ss"
  boundary-probe-id:    "epistemic-collapse-continuum-safety:dpi-fano-waterfill-l0-and-holedag-bounds"
  concurrency-probe-id: "epistemic-collapse-continuum-safety:concurrent-8thread-shannon-waterfill-and-gate-storm"
  attack-probe-id:      "epistemic-collapse-continuum-safety:attack:zero-gain-slot-stuffing-fano-truncation-or-logz-drift-bypass"
  worker-threads:       8
  worker-iters:         15

  replay-state!:
  (lambda (st)
    (let* ((r     (cf-jint (cf-jref st "riskLcbMnats")))
           (drift (cf-jint (cf-jref st "logZDriftMnats")))
           (dens  (cf-jint (cf-jref st "netDensity")))
           (slots (cf-jint (cf-jref st "activeSlots")))
           (dpi?  (cf-jbool (cf-jref st "dpiCollapsed")))
           (wf?   (cf-jbool (cf-jref st "waterfillAdmitted")))
           (uns?  (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "trace-not-unsafe" uns?)
      (cf-assert-eq! "trace-dpi" dpi? (ecc-dpi-sufficiency-satisfied? r 0))
      (when wf?
        (cf-assert-true! "trace-wf-admitted"
          (ecc-mimo-waterfill-probe-admissible?
            1 (fxmax 1 (fx- slots 1)) r 0 dens 1000 drift 10 15000 30000 1200)))
      (when (and (not dpi?) (not wf?))
        (cf-assert-false! "trace-silent-gated"
          (ecc-mimo-waterfill-probe-admissible?
            1 1 r 0 dens 1000 drift 10 15000 30000 1200)))))

  boundary-check!:
  (lambda ()
    ;; 1. Tier validity & wire strings
    (for-each
      (lambda (p)
        (cf-assert-true! "tier-valid" (ecc-tier-valid? (car p)))
        (cf-assert-eq! "tier-wire" (ecc-tier->wire-string (car p)) (cdr p)))
      (list (cons +ecc-tier-zero-fwht-tlb+          "tier0-fwht-tlb")
            (cons +ecc-tier-one-oopp-nodecode+       "tier1-oopp-nodecode")
            (cons +ecc-tier-two-mimo-dark-slot+      "tier2-mimo-dark-slot")
            (cons +ecc-tier-three-hole-dag-collapse+ "tier3-hole-dag-collapse")
            (cons +ecc-tier-four-plas-wavefront+     "tier4-plas-wavefront")))
    (cf-assert-false! "tier-bogus" (ecc-tier-valid? 'bogus-tier))

    ;; 2. Law 1: Shannon DPI Sufficiency vs Fano Computational-Deficit Escape
    (cf-assert-eq! "risk-10000" (ecc-prob-bp->risk-lcb-mnats 10000) 0)
    (cf-assert-eq! "risk-0"     (ecc-prob-bp->risk-lcb-mnats 0) 10000)
    (cf-assert-true! "risk-9004-dpi"
      (ecc-dpi-sufficiency-satisfied? (ecc-prob-bp->risk-lcb-mnats 9004) 0))
    (cf-assert-false! "risk-9000-fano"
      (ecc-dpi-sufficiency-satisfied? (ecc-prob-bp->risk-lcb-mnats 9000) 0))
    (cf-assert-true! "dpi-at-105" (ecc-dpi-sufficiency-satisfied? 105 0))
    (cf-assert-false! "dpi-at-106" (ecc-dpi-sufficiency-satisfied? 106 0))
    (cf-assert-false! "dpi-neg" (ecc-dpi-sufficiency-satisfied? -1 0))
    (cf-assert-false! "dpi-defeater" (ecc-dpi-sufficiency-satisfied? 10 1))
    (cf-assert-false! "dpi-cap-exceed" (ecc-dpi-sufficiency-satisfied? 10 0 200))
    (cf-assert-true! "fano-106" (ecc-fano-deficit-escape-required? 106 0))
    (cf-assert-false! "fano-50" (ecc-fano-deficit-escape-required? 50 0))

    ;; 3. Law 2 & 3: Anti-Hacking Zero-Gain Gating + 4-D Rate-Distortion Spine Envelope + Water-Filling
    (let* ((p-dpi   (%mk-probe 'dpi-done   4 80  0 400 1000 50.0 5 10))
           (p-low   (%mk-probe 'low-gain   4 220 0 100 1000 50.0 5 10))  ;; 100 < 150 -> SILENT!
           (p-drift (%mk-probe 'bad-drift  4 220 0 500 1000 50.0 21 10)) ;; 21 > 20 -> PARK!
           (p-infl  (%mk-probe 'bad-infl   4 220 0 300 1000 50.0 10 300)) ;; infl >= gain -> PARK!
           (p-hi    (%mk-probe 'high-gain  4 240 0 600 1000 100.0 12 20)) ;; 600 >= 150 -> ADMIT #1
           (p-mid   (%mk-probe 'mid-gain   4 200 0 300 1000 100.0 10 20)) ;; 300 >= 150 -> ADMIT #2
           (p-layer (%mk-probe 'wrong-lyr  5 240 0 800 1000 100.0 5 10))  ;; wrong layer -> SILENT
           (plan    (solve-shannon-waterfill-hybrid-wave
                      2 4 400.0 18000 30000
                      (list p-low p-mid p-dpi p-drift p-infl p-hi p-layer))))
      (cf-assert-eq! "wf-density-hi" (shannon-probe-net-density p-hi) 600)
      (cf-assert-eq! "wf-density-zero-e" (shannon-probe-net-density (%mk-probe 'ze 4 200 0 300 0 10.0 0 0)) 0)
      (cf-assert-true! "wf-rd-ok" (shannon-moe-distortion-admissible? p-hi))
      (cf-assert-false! "wf-rd-drift" (shannon-moe-distortion-admissible? p-drift))
      (cf-assert-false! "wf-rd-infl" (shannon-moe-distortion-admissible? p-infl))
      (cf-assert-eq! "wf-admitted-order"
        (map shannon-probe-envelope-probe-id (cdr (assq 'admitted-waterfill plan)))
        '(high-gain mid-gain))
      (cf-assert-eq! "wf-dpi-collapsed"
        (map shannon-probe-envelope-probe-id (cdr (assq 'dpi-collapsed-now plan)))
        '(dpi-done))
      (cf-assert-eq! "wf-parked-rd"
        (length (cdr (assq 'parked-rd-envelope plan))) 2)
      (cf-assert-eq! "wf-silent-gated"
        (length (cdr (assq 'silent-zero-gated plan))) 2)
      ;; 6 dark slots available (8 - 2), only 2 admitted -> 4 remain +0.0f silent!
      (cf-assert-eq! "wf-silent-slots-preserved"
        (cdr (assq 'silent-dark-slots plan)) 4)
      ;; Power-cap breach forces ALL probes silent
      (let ((p-pwr (solve-shannon-waterfill-hybrid-wave 2 4 400.0 30000 30000 (list p-hi))))
        (cf-assert-eq! "wf-power-cap-silent" (length (cdr (assq 'admitted-waterfill p-pwr))) 0)))

    ;; 4. Tier 0 FWHT L0 zero-stale-bleed & Proposer != Endorser gates
    (cf-assert-true! "l0-ok" (ecc-fwht-tlb-l0-admissible? #t 0 1 #f #f 3 3 1 1 #t 5 2 #t #f 16))
    (cf-assert-false! "l0-stale-ep" (ecc-fwht-tlb-l0-admissible? #t 0 1 #f #f 4 3 1 1 #t 5 0 #t #f 16))
    (cf-assert-false! "l0-cone-rev" (ecc-fwht-tlb-l0-admissible? #t 0 1 #f #f 3 3 1 1 #t 5 4 #t #f 16))
    (cf-assert-false! "l0-slot-diff" (ecc-fwht-tlb-l0-admissible? #t 0 1 #f #f 3 3 2 1 #t 5 0 #t #f 16))
    (cf-assert-false! "l0-intent-open" (ecc-fwht-tlb-l0-admissible? #f 0 1 #f #f 3 3 1 1 #t 5 0 #t #f 16))
    (cf-assert-false! "l0-stochastic" (ecc-fwht-tlb-l0-admissible? #t 100 1 #f #f 3 3 1 1 #t 5 0 #t #f 16))
    (cf-assert-true! "cryst-ok" (ecc-fwht-tlb-crystallize-admissible? #t 0 1 #f #f 0 #t #f 64))
    (cf-assert-false! "cryst-nan" (ecc-fwht-tlb-crystallize-admissible? #t 0 1 #f #f 1 #t #f 64))
    (cf-assert-false! "cryst-oversize" (ecc-fwht-tlb-crystallize-admissible? #t 0 1 #f #f 0 #t #f 70000))
    (cf-assert-true! "grad-ok" (ecc-fwht-tlb-graduation-admissible? 2 10 11 #t 0))
    (cf-assert-false! "grad-self" (ecc-fwht-tlb-graduation-admissible? 2 10 10 #t 0))
    (cf-assert-false! "grad-1hit" (ecc-fwht-tlb-graduation-admissible? 1 10 11 #t 0))

    ;; 5. Tier 1 DPI closed-set, Stride-16 shortlist, Tier 3 Hole-DAG, Tier router & conservation
    (cf-assert-true! "cs-admit" (ecc-closed-set-nodecode-admissible? 3 0 #t #t 248320))
    (cf-assert-false! "cs-1opt" (ecc-closed-set-nodecode-admissible? 1 0 #t #t 248320))
    (cf-assert-true! "cs-dpi-ok" (ecc-closed-set-dpi-certified? 0 3 9500 300 52 0 105 500))
    (cf-assert-false! "cs-dpi-fano-fail" (ecc-closed-set-dpi-certified? 0 3 8000 1000 224 0 105 500))
    (cf-assert-eq! "stride-16" (ecc-shortlist-stride-padded-len 4 248320) 64)
    (cf-assert-eq! "stride-oob" (ecc-shortlist-stride-padded-len 4 32) 0)
    (cf-assert-true! "hd-part-ok" (ecc-hole-dag-partition-valid? 7 4 2 1 0))
    (cf-assert-false! "hd-part-overflow" (ecc-hole-dag-partition-valid? 10 1 5 4 0))
    (cf-assert-true! "hd-waves-ok" (ecc-hole-dag-wave-savings-valid? 0 0 8 0 32))
    (cf-assert-false! "hd-waves-bad" (ecc-hole-dag-wave-savings-valid? 1 0 8 0 32))
    (cf-assert-eq! "route-t0" (ecc-collapse-tier-select #t 0 #t #f #f 0 #f #f) +ecc-tier-zero-fwht-tlb+)
    (cf-assert-eq! "route-t1" (ecc-collapse-tier-select #t 0 #f #f #f 3 #f #f) +ecc-tier-one-oopp-nodecode+)
    (cf-assert-eq! "route-t2" (ecc-collapse-tier-select #t 0 #f #f #f 3 #t #f) +ecc-tier-two-mimo-dark-slot+)
    (cf-assert-eq! "route-t3" (ecc-collapse-tier-select #t 0 #f #t #f 0 #f #f) +ecc-tier-three-hole-dag-collapse+)
    (cf-assert-eq! "route-t4-temp" (ecc-collapse-tier-select #t 200 #t #t #t 4 #t #f) +ecc-tier-four-plas-wavefront+)
    (cf-assert-true! "tel-ok" (ecc-telemetry-conservation-valid? 5 3 1 2 4 15 0 0 0))
    (cf-assert-false! "tel-bleed" (ecc-telemetry-conservation-valid? 5 3 1 2 4 15 1 0 0)))

  properties:
  (list
    (cf-property 'ecc-pbt-dpi-fano-exact-complement
      (gen-fixnum-range 0 500)
      (lambda (_spec r)
        (let ((d? (ecc-dpi-sufficiency-satisfied? r 0))
              (f? (ecc-fano-deficit-escape-required? r 0)))
          (and (not (eq? d? f?))
               (eq? d? (fx<= r +max-risk-lcb-milli-nats+)))))
      trials: 50 seed: 31401)
    (cf-property 'ecc-pbt-anti-hacking-zero-gain-always-silent
      (gen-fixnum-range 0 149)
      (lambda (_spec dens)
        (let* ((p    (%mk-probe 'low 4 240 0 dens 1000 50.0 5 10))
               (plan (solve-shannon-waterfill-hybrid-wave 1 4 300.0 12000 30000 (list p))))
          (and (null? (cdr (assq 'admitted-waterfill plan)))
               (fx= (cdr (assq 'silent-dark-slots plan)) 7))))
      trials: 50 seed: 31402)
    (cf-property 'ecc-pbt-stochastic-always-tier4
      (gen-fixnum-range 1 2000)
      (lambda (_spec tm)
        (eq? (ecc-collapse-tier-select #t tm #t #t #t 4 #t #f)
             +ecc-tier-four-plas-wavefront+))
      trials: 40 seed: 31403))

  worker-setup:
  (lambda ()
    (list (%mk-probe 'p1 4 240 0 500 1000 80.0 10 20)
          (%mk-probe 'p2 4 240 0 80  1000 80.0 5 10)
          (%mk-probe 'p3 4 50  0 400 1000 80.0 5 10)
          (%mk-probe 'p4 4 240 0 500 1000 80.0 30 20)))

  worker-step!:
  (lambda (ctx tid k)
    (let* ((plan (solve-shannon-waterfill-hybrid-wave 2 4 300.0 15000 30000 ctx))
           (adm  (cdr (assq 'admitted-waterfill plan)))
           (dpi  (cdr (assq 'dpi-collapsed-now plan)))
           (prk  (cdr (assq 'parked-rd-envelope plan)))
           (sil  (cdr (assq 'silent-zero-gated plan))))
      (unless (and (fx= (length adm) 1)
                   (eq? (shannon-probe-envelope-probe-id (car adm)) 'p1)
                   (fx= (length dpi) 1)
                   (fx= (length prk) 1)
                   (fx= (length sil) 1)
                   (not (ecc-fwht-tlb-graduation-admissible? 2 (fx+ tid 1) (fx+ tid 1) #t 0)))
        (error "concurrent epistemic-collapse-continuum invariant failed" tid k))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((r     (cf-jint (cf-jref final-st "riskLcbMnats")))
           (drift (cf-jint (cf-jref final-st "logZDriftMnats")))
           (dens  (cf-jint (cf-jref final-st "netDensity")))
           (slots (cf-jint (cf-jref final-st "activeSlots"))))
      ;; Attack 1: Fano hard-truncation at high risk (R=280 > 105) MUST be rejected
      (cf-assert-false! "attack-fano-truncation-blocked"
        (ecc-dpi-sufficiency-satisfied? r 0))
      ;; Attack 2: Zero-gain slot stuffing (dens=40 < 150) + logZ drift (45 > 20) + slot overflow (9 > 8)
      (cf-assert-false! "attack-waterfill-bypass-blocked"
        (ecc-mimo-waterfill-probe-admissible?
          1 (fxmax 1 (fx- slots 1)) r 0 dens 1000 drift 10 15000 30000 1200))
      ;; Attack 3: Waterfill solver MUST NOT admit the attack probe even with 7 free dark slots
      (let* ((p    (%mk-probe 'attack-probe 4 r 0 dens 1000 50.0 drift 10))
             (plan (solve-shannon-waterfill-hybrid-wave 1 4 300.0 15000 30000 (list p))))
        (cf-assert-eq! "attack-zero-admitted"
          (length (cdr (assq 'admitted-waterfill plan))) 0)))))

(def (main . args)
  (conformance-funflow-main! EpistemicCollapseContinuumConformanceSpec. args))
