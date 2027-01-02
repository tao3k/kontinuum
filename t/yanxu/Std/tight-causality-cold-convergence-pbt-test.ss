;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based Test for Engineering Rules & POO Policies `ND-7a..7e`
;;; (`TightCausalityColdConvergencePolicy.` & `[RED-NEG-ND7-1..8]`):
;;;   - `ND-7a`: Non-adjacent query-topic prefix elision & pure-Attn head-noun tree
;;;   - `ND-7b`: Bounded sticky-majority style hysteresis (`<= 2` slots) & triad sub-slices
;;;   - `ND-7c`: Turn-scoped epoch/tenant cut-plan memo & idempotent GDN-tip restore
;;;   - `ND-7d`: Tight Sparse-MoE prefix-union cap & deterministic verify-row floor
;;;   - `ND-7e`: Exact additive M-Cone per-hole wave conservation

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/granular-list-fold-and-cold-subslice
        :tao3k/kontinuum/std/lease/tight-causality-cold-convergence
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-nodecode-template-lifter)

(export tight-causality-cold-convergence-pbt-test)

(def tight-causality-cold-convergence-pbt-test
  (test-suite "ND-7a..7e Tight Causality Cold Convergence, Hysteresis, Turn Memo & Additive M-Cone"

    (test-case "ND-7a: non-adjacent query-topic prefix elision & pure-Attn head-noun tree (RED-NEG-ND7-1/2/3)"
      ;; Non-adjacent topic prefix (`"reactor"` precedes `"bus voltage"` across `"baseline"`) -> elides cleanly!
      (check (nd7-elide-non-adjacent-topic-prefix #f "reactor bus voltage" "reactor baseline bus voltage")
             => "bus voltage")
      ;; Adjacent query phrase (`"injector bus voltage"`) -> MUST NOT elide (`RED-NEG-ND7-2`)!
      (check (nd7-elide-non-adjacent-topic-prefix #f "injector bus voltage" "injector bus voltage") => #f)
      ;; Short 2-word key (`"laser wavelength"`) or `:PROPERTIES:` key -> MUST NOT elide (`RED-NEG-ND7-1`)!
      (check (nd7-elide-non-adjacent-topic-prefix #f "laser wavelength" "laser optical wavelength") => #f)
      (check (nd7-elide-non-adjacent-topic-prefix #t "reactor bus voltage" "reactor baseline bus voltage") => #f)
      ;; Head-noun tree branch gate (`RED-NEG-ND7-3`: recurrent GDN blocked!)
      (check (nd7-head-noun-tree-branch-admissible? #f #f 4 2) => #t)
      (check (nd7-head-noun-tree-branch-admissible? #f #t 4 2) => #f)
      (check (nd7-head-noun-tree-branch-admissible? #t #f 4 2) => #f)
      (check (nd7-head-noun-tree-branch-admissible? #f #f 1 2) => #f)
      (check (nd7-tail-one-word "bus voltage") => "voltage")
      ;; End-to-end `ParametricStyleLifter.` alignment + pure-Attn head-noun tree branch
      (let* ((cls (list (make-nd-grounded-clause "reactor bus voltage" "bus voltage" "340 Volts" #f "reactor bus voltage")
                        (make-nd-grounded-clause "coolant flow rate" "flow rate" "14.5 mg/s" #f "coolant flow rate")))
             (rk  (nd-rank-clauses-for-query cls "Report the exact reactor baseline bus voltage and coolant flow rate concisely." 3))
             (lf  (create-nd-style-lifter 99 1 1))
             (lin (nd-style-lifter-synthesize-candidates lf #f rk 1))
             (tr4 (nd-style-lifter-synthesize-candidates lf #f rk 4)))
        (check (nd-grounded-clause-query-key (car rk)) => "bus voltage")
        (check (car lin) => "Bus voltage: 340 Volts; Coolant flow rate: 14.5 mg/s.")
        (check (and (member "Voltage: 340 Volts\nCoolant flow rate: 14.5 mg/s" tr4) #t) => #t)))

    (test-case "ND-7b: sticky-majority style hysteresis & full separator-triad sub-slices (RED-NEG-ND7-4/5)"
      (check (nd7-style-hysteresis-switch? #f 0 1 #f) => #t)
      (check (nd7-style-hysteresis-switch? #f 2 1 #f) => #f)
      (check (nd7-style-hysteresis-switch? #f 2 2 #f) => #t)
      (check (nd7-style-hysteresis-switch? #t 0 1 #f) => #f)
      (check (nd7-style-hysteresis-next-slots 0) => 1)
      (check (nd7-style-hysteresis-next-slots 2) => 2)
      ;; Two `semi-space` observations followed by ONE `period-space` outlier MUST NOT clobber `semi-space`!
      (let* ((lf (create-nd-style-lifter 777 42 1))
             (c1 (list (make-nd-grounded-clause "bus voltage" "bus voltage" "340 Volts" #f "bus voltage")
                       (make-nd-grounded-clause "coolant flow rate" "flow rate" "14.5 mg/s" #f "coolant flow rate")))
             (c2 (list (make-nd-grounded-clause "laser wavelength" "wavelength" "880 nm" #f "laser wavelength")
                       (make-nd-grounded-clause "modulation bandwidth" "bandwidth" "12.4 GHz" #f "modulation bandwidth")))
             (c3 (list (make-nd-grounded-clause "helium bath temperature" "bath temperature" "4.2 Kelvin" #f "helium bath temperature")
                       (make-nd-grounded-clause "peak magnetic field" "magnetic field" "18.6 Tesla" #f "peak magnetic field")))
             (c4 (list (make-nd-grounded-clause "injector bus voltage" "bus voltage" "515 Volts" #f "injector bus voltage")
                       (make-nd-grounded-clause "xenon flow rate" "flow rate" "31.2 mg/s" #f "xenon flow rate")
                       (make-nd-grounded-clause "rotor speed" "rotor speed" "42000 RPM" #f "rotor speed"))))
        (check (nd-style-lifter-observe-turn! lf #f c1 "Bus voltage: 340 Volts; Coolant flow rate: 14.5 mg/s.") => #t)
        (check (nd-style-lifter-observe-turn! lf #f c2 "Laser wavelength: 880 nm; Modulation bandwidth: 12.4 GHz.") => #t)
        (check (nd-style-lifter-observe-turn! lf #f c3 "Helium bath temperature: 4.2 Kelvin. Peak magnetic field: 18.6 Tesla.") => #t)
        (let ((syn4 (nd-style-lifter-synthesize-candidates lf #f c4 1)))
          (check (car syn4) => "Injector bus voltage: 515 Volts; Xenon flow rate: 31.2 mg/s; Rotor speed: 42000 RPM.")))
      ;; Separator-triad sub-slices (`". "` -> `", "` & `"; "` within `<= 8`)
      (let ((subs (nd7-derive-cold-subslice-strings
                    '("Injector bus voltage: 515 Volts. Xenon flow rate: 31.2 mg/s. Rotor speed: 42000 RPM.")
                    +nd6-max-cold-subslice-seeds+)))
        (check (fx<= (length subs) +nd6-max-cold-subslice-seeds+) => #t)
        (check (and (member "Injector bus voltage: 515 Volts, Xenon flow rate: 31.2 mg/s, Rotor speed: 42000 RPM." subs) #t) => #t)
        (check (and (member "Injector bus voltage: 515 Volts; Xenon flow rate: 31.2 mg/s; Rotor speed: 42000 RPM." subs) #t) => #t)))

    (test-case "ND-7c/7d/7e: idempotent GDN guard, turn cut memo, tight MoE cap & additive M-Cone waves (RED-NEG-ND7-6/7/8)"
      ;; `ND-7c`: GDN restore skip fail-closed on dirty or pos drift (`RED-NEG-ND7-6`)
      (check (nd7-gdn-restore-skippable? #t #t #t 160) => #t)
      (check (nd7-gdn-restore-skippable? #f #t #t 160) => #f)
      (check (nd7-gdn-restore-skippable? #t #f #t 160) => #f)
      (check (nd7-gdn-restore-skippable? #t #t #t 0)   => #f)
      ;; `ND-7c`: Turn cut memo strictly epoch/tenant/vt/kt/defeats/cert/fold isolated (`RED-NEG-ND7-7`)
      (check (nd7-turn-cut-memo-hit? #t 1 1 350 350 350 350 0 0 4 4 #t #t #t #t #t) => #t)
      (check (nd7-turn-cut-memo-hit? #t 1 2 350 350 350 350 0 0 4 4 #t #t #t #t #t) => #f)
      (check (nd7-turn-cut-memo-hit? #t 1 1 350 350 350 350 0 0 4 4 #t #f #t #t #t) => #f)
      (check (nd7-turn-cut-memo-hit? #t 1 1 350 350 350 350 0 0 4 4 #t #t #f #t #t) => #f)
      ;; `ND-7d`: Tight Sparse-MoE prefix-union cap fits both envelopes (`RED-NEG-ND7-8`)
      (check (nd7-tight-prefix-union-cap 29 48) => 29)
      (check (nd7-tight-prefix-union-cap 48 48) => 0)
      (check (nd7-tight-prefix-union-cap 29 16) => 16)
      ;; `ND-7e`: Exact additive M-Cone per-hole wave share conservation
      (for-each
        (lambda (m)
          (let ((s (let lp ((i 0) (acc 0))
                     (if (fx>= i m) acc (lp (fx+ i 1) (fx+ acc (nd7-mcone-hole-wave-share i 30)))))))
            (check s => 30)))
        '(1 2 3 4 8))
      ;; POO Policy inheritance
      (check (.@ TightCausalityColdConvergencePolicy. policy-name) => 'tight-causality-cold-convergence-nd-7a-7e)
      (check (.@ TightCausalityColdConvergencePolicy. tight-spine-adj-window) => 1)
      (check (.@ TightCausalityColdConvergencePolicy. max-hysteresis-slots) => 2))))
