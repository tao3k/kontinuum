;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based Test for Engineering Rules & POO Policies `ND-6a..6e`
;;; (`GranularListFoldAndColdSubslicePolicy.` & `[RED-NEG-ND6-1..8]`):
;;;   - `ND-6a`: Lossless granular ORG plain-list partitioning (`N > 8`) &
;;;              Shannon self-information selective sibling unfold (`I(t) > 0`)
;;;              with fail-closed universal query fallback (`0` silent omission)
;;;   - `ND-6b`: Prompt-embedded value novelty guard (`H(V | Q) > 0`)
;;;   - `ND-6c`: Bounded defeat-fenced BPE-clean cold-tail sub-slices (`<= 8`)
;;;   - `ND-6d`: Monotonic cross-cut wave delta & honest M-Cone total waves
;;;   - `ND-6e`: Multi-clause style arity generalization (`>= 2`) & `". "` lift

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/granular-list-fold-and-cold-subslice
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-nodecode-template-lifter)

(export granular-list-fold-and-cold-subslice-pbt-test)

(def (%has-sub? (hay : :string) (ndl : :string)) => :boolean
  (let ((n (string-length hay)) (m (string-length ndl)))
    (and (fx>= n m)
         (let lp ((i 0))
           (cond ((fx> (fx+ i m) n) #f)
                 ((string=? (substring hay i (fx+ i m)) ndl) #t)
                 (else (lp (fx+ i 1))))))))

(def (%make-large-list-org (n-items : :fixnum)) => :string
  (let ((os (open-output-string)))
    (display "* ACTIVE Reactor Core Baseline Spec [#A]\n" os)
    (display ":PROPERTIES:\n:ID: sec-reactor-spec\n:C4_RANK: 10\n:END:\n" os)
    (display "Verified Reactor Core Baseline: reactor bus voltage is 340 Volts and coolant flow rate is 14.5 mg/s.\n" os)
    (display "Mechanical inspection log (alpha-reactor-spec):\n" os)
    (let ((parts '#("airlock gasket" "deck ballast" "solar louver" "star tracker"
                    "docking collar" "thermal louver" "gyro gimbal" "cargo latch"
                    "radiator fin" "antenna mast" "navigation beacon" "hull truss")))
      (do ((i 1 (fx+ i 1))) ((fx> i n-items))
        (let ((comp (vector-ref parts (fxmodulo (fx- i 1) (vector-length parts)))))
          (display (string-append "- Entry " (number->string i) ": " comp " torque check nominal.\n") os))))
    (get-output-string os)))

(def granular-list-fold-and-cold-subslice-pbt-test
  (test-suite "ND-6a..6e Granular ORG List Folding, Novelty Guard, BPE Sub-Slices & Style Polymorphism"

    (test-case "ND-6a: lossless granular partition, selective unfold & universal fallback (RED-NEG-ND6-1/2)"
      ;; Pure arithmetic bounds & lossless cover across small, medium, and 100-item lists
      (check (nd6-list-chunk-count 4 27) => 1)
      (check (nd6-list-chunk-count 8 27) => 1)
      (check (nd6-list-chunk-count 24 27) => 24)
      (check (nd6-list-chunk-count 100 26) => 26)
      (for-each
        (lambda (pr)
          (let* ((n (car pr)) (r (cdr pr))
                 (c (nd6-list-chunk-count n r))
                 (sz (nd6-list-chunk-size n c)))
            (check (and (fx>= c 1) (fx<= c r) (fx<= c n) (fx>= (fx* c sz) n)) => #t)))
        '((1 . 1) (4 . 27) (8 . 27) (9 . 27) (24 . 26) (100 . 26) (250 . 12)))
      ;; 24-item ORG inspection log: byte-for-byte full-unfold identity + selective noise pruning
      (let* ((org24 (make-string 0))
             (raw24 (%make-large-list-org 24))
             (idx24 (sf-parse-org-subsection-index raw24))
             (full  (sf-render-folded-section idx24 (sf-full-unfold-mask idx24)))
             ;; Selective query: `airlock`/`gasket` have `df = 2 < 24`; `torque`/`check`/`entry` have `df = 24`!
             (rsel  (sf-project-org-section-for-query
                      idx24 '(id "sec-reactor-spec")
                      "Answer with the exact single status word of Entry 1 airlock gasket torque check."))
             ;; Universal query (`sel-cnt = 0`): MUST fail-closed unfold ALL 24 items (`RED-NEG-ND6-2`)!
             (runiv (sf-project-org-section-for-query
                      idx24 '(id "sec-reactor-spec")
                      "List all torque checks."))
             ;; Baseline prose query: stays 100% folded!
             (rbase (sf-project-org-section-for-query
                      idx24 '(id "sec-reactor-spec")
                      "Report the exact reactor baseline bus voltage and coolant flow rate concisely.")))
        (void org24)
        (check (fx<= (org-folded-section-index-total-blocks idx24) +nd6-max-foldable-blocks+) => #t)
        (check full => raw24)
        (check (org-fold-projection-receipt-summary-loss-bytes rsel) => 0)
        ;; Selective unfold keeps ONLY matching entries (`Entry 1`, `Entry 13`) + caption, pruning `Entry 2..12`!
        (check (%has-sub? (org-fold-projection-receipt-projected-text rsel) "Entry 1: airlock gasket") => #t)
        (check (%has-sub? (org-fold-projection-receipt-projected-text rsel) "Entry 13: airlock gasket") => #t)
        (check (%has-sub? (org-fold-projection-receipt-projected-text rsel) "Entry 2: deck ballast") => #f)
        (check (%has-sub? (org-fold-projection-receipt-projected-text rsel) "Entry 24: hull truss") => #f)
        (check (fx> (org-fold-projection-receipt-folded-bytes-saved rsel) 1000) => #t)
        ;; Universal query fails closed: all 24 items present!
        (check (%has-sub? (org-fold-projection-receipt-projected-text runiv) "Entry 1: airlock gasket") => #t)
        (check (%has-sub? (org-fold-projection-receipt-projected-text runiv) "Entry 24: hull truss") => #t)
        ;; Baseline prose query keeps entire list folded (`unfold-mask == 0`)
        (check (org-fold-projection-receipt-unfold-mask rbase) => 0))
      ;; 100-item ORG list: stays `<= 28` blocks AND reproduces `raw100` byte-for-byte!
      (let* ((raw100 (%make-large-list-org 100))
             (idx100 (sf-parse-org-subsection-index raw100))
             (full100 (sf-render-folded-section idx100 (sf-full-unfold-mask idx100))))
        (check (fx<= (org-folded-section-index-total-blocks idx100) +nd6-max-foldable-blocks+) => #t)
        (check full100 => raw100)))

    (test-case "ND-6b & ND-6c: prompt novelty guard & bounded BPE cold sub-slices (RED-NEG-ND6-3/4/5)"
      ;; Synthesis prompt with all ranked values embedded -> `H(V|Q) = 0` -> blocked!
      (let* ((syn-q "Status=Nominal; Command=HOLD; Telemetry=Bus Voltage: 340 Volts, Coolant Flow Rate: 14.5 mg/s. Write one brief signoff sentence.")
             (rec-q "Report the exact reactor baseline bus voltage and coolant flow rate concisely.")
             (vals  '("340 Volts" "14.5 mg/s")))
        (check (nd6-count-embedded-values-in-prompt syn-q vals) => 2)
        (check (nd6-cold-fpv-prompt-novelty-admissible? 2 2) => #f)
        (check (nd6-count-embedded-values-in-prompt rec-q vals) => 0)
        (check (nd6-cold-fpv-prompt-novelty-admissible? 2 0) => #t))
      ;; Sub-slice admissibility fences (`RED-NEG-ND6-4/5`)
      (check (nd6-cold-subslice-admissible? #f #f #f #t #t 0 2 0 6) => #t)
      (check (nd6-cold-subslice-admissible? #t #f #f #t #t 0 2 0 6) => #f)
      (check (nd6-cold-subslice-admissible? #f #t #f #t #t 0 2 0 6) => #f)
      (check (nd6-cold-subslice-admissible? #f #f #t #t #t 0 2 0 6) => #f)
      (check (nd6-cold-subslice-admissible? #f #f #f #f #t 0 2 0 6) => #f)
      (check (nd6-cold-subslice-admissible? #f #f #f #t #f 0 2 0 6) => #f)
      (check (nd6-cold-subslice-admissible? #f #f #f #t #t 1 2 0 6) => #f)
      (check (nd6-cold-subslice-admissible? #f #f #f #t #t 0 2 2 6) => #f)
      (check (nd6-cold-subslice-admissible? #f #f #f #t #t 0 2 0 9) => #f)
      ;; Pure structural 1-word head-trim & period-boundary derivation (`<= 8`)
      (let ((subs (nd6-derive-cold-subslice-strings
                    '("Reactor bus voltage: 340 Volts; Coolant flow rate: 14.5 mg/s."
                      "Reactor Bus Voltage: 340 Volts, Coolant Flow Rate: 14.5 mg/s")
                    +nd6-max-cold-subslice-seeds+)))
        (check (fx<= (length subs) +nd6-max-cold-subslice-seeds+) => #t)
        (check (and (member "Bus Voltage: 340 Volts, Coolant Flow Rate: 14.5 mg/s" subs) #t) => #t)
        (check (and (member "Reactor bus voltage: 340 Volts. Coolant flow rate: 14.5 mg/s." subs) #t) => #t)))

    (test-case "ND-6d & ND-6e: monotonic wave delta, honest M-Cone waves & multi-clause style polymorphism (RED-NEG-ND6-6/7/8)"
      ;; Monotonic cross-cut wave delta across cut reset (`RED-NEG-ND6-6`)
      (check (nd6-monotonic-wave-delta 10 14) => 4)
      (check (nd6-monotonic-wave-delta 16 3) => 3)
      ;; Honest M-Cone total waves (`RED-NEG-ND6-7`)
      (check (nd6-honest-mcone-total-waves #t 25) => 26)
      (check (nd6-honest-mcone-total-waves #f 18) => 18)
      ;; Multi-clause style arity generalization (`2 -> 3`, `1 <-> 2` isolated, `RED-NEG-ND6-8`)
      (check (nd6-multiclause-style-reusable? 7 7 1 1 2 3 #f #f #f) => #t)
      (check (nd6-multiclause-style-reusable? 7 7 1 1 3 2 #f #f #f) => #t)
      (check (nd6-multiclause-style-reusable? 7 7 1 1 1 1 #f #f #f) => #t)
      (check (nd6-multiclause-style-reusable? 7 7 1 1 1 2 #f #f #f) => #f)
      (check (nd6-multiclause-style-reusable? 7 7 1 2 2 3 #f #f #f) => #f)
      (check (nd6-multiclause-style-reusable? 7 7 1 1 2 3 #f #f #t) => #f)
      ;; Live `ParametricStyleLifter.` `". "` lifting + 2->3 arity transfer with ZERO value leakage!
      (let* ((lf  (create-nd-style-lifter 777 42 1))
             (c2  (list (make-nd-grounded-clause "helium bath temperature" "bath temperature" "4.2 Kelvin" #f "helium bath temperature")
                        (make-nd-grounded-clause "peak magnetic field" "magnetic field" "18.6 Tesla" #f "peak magnetic field")))
             (c3  (list (make-nd-grounded-clause "injector bus voltage" "bus voltage" "515 Volts" #f "injector bus voltage")
                        (make-nd-grounded-clause "xenon flow rate" "flow rate" "31.2 mg/s" #f "xenon flow rate")
                        (make-nd-grounded-clause "rotor speed" "rotor speed" "42000 RPM" #f "rotor speed"))))
        (check (nd-style-lifter-observe-turn! lf #f c2 "Helium bath temperature: 4.2 Kelvin. Peak magnetic field: 18.6 Tesla.") => #t)
        (let ((syn3 (nd-style-lifter-synthesize-candidates lf #f c3 2)))
          (check (pair? syn3) => #t)
          (check (car syn3) => "Injector bus voltage: 515 Volts. Xenon flow rate: 31.2 mg/s. Rotor speed: 42000 RPM.")))
      ;; POO Policy inheritance check
      (check (.@ GranularListFoldAndColdSubslicePolicy. policy-name) => 'granular-list-fold-and-cold-subslice-nd-6a-6e)
      (check (.@ GranularListFoldAndColdSubslicePolicy. max-cold-subslice-seeds) => 8))))
