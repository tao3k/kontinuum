;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based Test for Constitutional Law 35 (`SF-1a..1e`, `[RED-NEG-SF-1..8]`):
;;;   - `SF-1a`: Lossless Org-Element sub-section partition, full-unfold byte-exact bijection
;;;     (`summary-loss-bytes = 0`), monotone byte contraction, and prose-starved fail-closed guard.
;;;   - `SF-1b`: Zero-silent-omission query-driven automatic verbatim unfold for drawers,
;;;     plain-lists, src-blocks, and tables (`"airlock gasket"`, `"C4_RANK"`, `"verbatim"`).
;;;   - `SF-1c`: Fold-mask-isolated prefix-monotonic C4 causal-cut LCP reuse + epoch/digest/defeat break.
;;;   - `SF-1d`: Epoch-fenced & fold-mask-isolated section token-encoding cache soundness.
;;;   - `SF-1e`: Defeat-fenced & tenant-fenced unfolded drafter parity + zero GDN slot leaks.

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-org-subsection-folder)

(export epistemic-org-subsection-folder-pbt-test)

(def +sample-reactor-org+
  (string-append
    "* ACTIVE Reactor Core Baseline Spec [#A]\n"
    ":PROPERTIES:\n"
    ":ID: sec-reactor-spec\n"
    ":EMUU_STRATUM: 0\n"
    ":C4_RANK: 10\n"
    ":TENANT_DOMAIN: tenant-alpha-10m\n"
    ":VALID_FROM: 1\n"
    ":VALID_TO: 999999999999\n"
    ":TX_TIME: 100\n"
    ":END:\n"
    "Verified Reactor Core Baseline: reactor bus voltage is 340 Volts and coolant flow rate is 14.5 mg/s.\n"
    "Mechanical inspection log (alpha-reactor-spec):\n"
    "- Entry 1 [Epsilon-5]: airlock gasket torque check nominal.\n"
    "- Entry 2 [Zeta-6]: deck ballast torque check nominal.\n"
    "- Entry 3 [Eta-7]: solar louver torque check nominal.\n"
    "- Entry 4 [Theta-8]: star tracker torque check nominal.\n"
    "#+begin_src scheme\n"
    "(define coolant-alarm-threshold 19.2)\n"
    "#+end_src\n"
    "| Sensor | Calibration |\n"
    "| S-01 | 0.998 |\n"))

(def +prose-starved-table-org+
  (string-append
    "* ACTIVE Pure Table Spec\n"
    ":PROPERTIES:\n"
    ":ID: sec-table-only\n"
    ":END:\n"
    "| Parameter | Value |\n"
    "| ChamberPressure | 4.8 bar |\n"))

(def (%has-substr? (hay : :string) (ndl : :string)) => :boolean
  (let ((n (string-length hay)) (m (string-length ndl)))
    (and (fx>= n m)
         (let lp ((i 0))
           (cond ((fx> (fx+ i m) n) #f)
                 ((string=? (substring hay i (fx+ i m)) ndl) #t)
                 (else (lp (fx+ i 1))))))))

(def epistemic-org-subsection-folder-pbt-test
  (test-suite "Law 35 SF-1a..1e Lossless ORG Sub-Section Folding & Fold-Mask LCP"

    (test-case "SF-1a: full-unfold byte-exact bijection, monotone contraction & RED-NEG-SF-1"
      (let* ((idx   (sf-parse-org-subsection-index +sample-reactor-org+))
             (fmask (sf-full-unfold-mask idx))
             (full  (sf-render-folded-section idx fmask))
             (fold0 (sf-render-folded-section idx 0))
             (fold2 (sf-render-folded-section idx 2)))
        ;; Exact byte-for-byte full-unfold roundtrip (`0` summary loss!)
        (check (org-folded-section-index-total-blocks idx) => 4)
        (check (org-folded-section-index-has-declarative-prose? idx) => #t)
        (check full => +sample-reactor-org+)
        ;; Spine headline + declarative prose NEVER dropped (`RED-NEG-SF-1`)
        (check (%has-substr? fold0 "* ACTIVE Reactor Core Baseline Spec [#A]") => #t)
        (check (%has-substr? fold0 "340 Volts") => #t)
        (check (%has-substr? fold0 "14.5 mg/s") => #t)
        ;; Unqueried drawer, plain-list, src-block, and table stay folded at mask=0!
        (check (%has-substr? fold0 ":PROPERTIES:") => #f)
        (check (%has-substr? fold0 "airlock gasket") => #f)
        (check (%has-substr? fold0 "coolant-alarm-threshold") => #f)
        (check (%has-substr? fold0 "0.998") => #f)
        ;; Subset monotonicity: len(mask=0) < len(mask=2) < len(full)
        (check (fx< (string-length fold0) (string-length fold2)) => #t)
        (check (fx< (string-length fold2) (string-length full)) => #t)))

    (test-case "SF-1b: zero-silent-omission automatic unfold across all 4 block kinds & RED-NEG-SF-2/3"
      (let* ((idx (sf-parse-org-subsection-index +sample-reactor-org+))
             ;; 1. Standard baseline query -> stays folded (`mask = 0`, huge byte savings!)
             (r0  (sf-project-org-section-for-query
                    idx '(id "sec-reactor-spec")
                    "\x01;user\x02;Report the exact reactor baseline bus voltage and coolant flow rate concisely."))
             ;; 2. Query touching folded plain-list -> auto-unfolds ONLY plain-list (`RED-NEG-SF-2`)!
             (r1  (sf-project-org-section-for-query
                    idx '(id "sec-reactor-spec")
                    "\x01;user\x02;What is the status of Entry 1 airlock gasket torque check?"))
             ;; 3. Query touching `:PROPERTIES:` -> auto-unfolds ONLY properties drawer!
             (r2  (sf-project-org-section-for-query
                    idx '(id "sec-reactor-spec")
                    "\x01;user\x02;Report C4_RANK and TX_TIME metadata."))
             ;; 4. Query touching `#+begin_src` -> auto-unfolds src-block!
             (r3  (sf-project-org-section-for-query
                    idx '(id "sec-reactor-spec")
                    "What is the coolant-alarm-threshold?"))
             ;; 5. Query touching Org table -> auto-unfolds table!
             (r4  (sf-project-org-section-for-query
                    idx '(id "sec-reactor-spec")
                    "What is Sensor Calibration S-01?"))
             ;; 6. Explicit `"verbatim"` -> recovers exact raw byte-for-byte!
             (r5  (sf-project-org-section-for-query
                    idx '(id "sec-reactor-spec") "Show verbatim section."))
             ;; 7. Prose-starved table-only section -> fail-closed unfolds table (`RED-NEG-SF-3`)!
             (ps  (sf-project-org-section-for-query
                    +prose-starved-table-org+ '(id "sec-table-only") "Report pressure.")))
        (check (org-fold-projection-receipt-unfold-mask r0) => 0)
        (check (org-fold-projection-receipt-summary-loss-bytes r0) => 0)
        (check (fx> (org-fold-projection-receipt-folded-bytes-saved r0) 400) => #t)
        (check (org-fold-projection-receipt-auto-unfold-triggered? r0) => #f)
        (check (org-fold-projection-receipt-auto-unfold-triggered? r1) => #t)
        (check (%has-substr? (org-fold-projection-receipt-projected-text r1) "airlock gasket torque check nominal.") => #t)
        (check (%has-substr? (org-fold-projection-receipt-projected-text r1) ":PROPERTIES:") => #f)
        (check (org-fold-projection-receipt-auto-unfold-triggered? r2) => #t)
        (check (%has-substr? (org-fold-projection-receipt-projected-text r2) ":C4_RANK: 10") => #t)
        (check (%has-substr? (org-fold-projection-receipt-projected-text r2) "airlock gasket") => #f)
        (check (%has-substr? (org-fold-projection-receipt-projected-text r3) "coolant-alarm-threshold 19.2") => #t)
        (check (%has-substr? (org-fold-projection-receipt-projected-text r4) "0.998") => #t)
        (check (org-fold-projection-receipt-projected-text r5) => +sample-reactor-org+)
        (check (org-fold-projection-receipt-prose-starved-guarded? ps) => #t)
        (check (%has-substr? (org-fold-projection-receipt-projected-text ps) "4.8 bar") => #t)
        ;; Folding disabled -> exact verbatim full mask
        (let ((r-off (sf-project-org-section-for-query
                       idx '(id "sec-reactor-spec") "voltage" enable-folding?: #f)))
          (check (org-fold-projection-receipt-projected-text r-off) => +sample-reactor-org+)
          (check (org-fold-projection-receipt-folded-bytes-saved r-off) => 0))))

    (test-case "SF-1c: fold-mask-isolated LCP reuse & RED-NEG-SF-4/5/8"
      (let* ((e0 (make-folded-cut-prefix-entry "sec-a" 0 111 1 38 0))
             (e1 (make-folded-cut-prefix-entry "sec-b" 0 222 1 78 1))
             (mounted (list e0 e1)))
        ;; Exact same fold-mask + digest + epoch -> reuses both sections!
        (check (sf-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 0 111 #f #f)
                       (vector "sec-b" 0 222 #f #f))
                 1 require-gdn-slot?: #t)
               => 2)
        ;; Fold-mask change on `sec-b` (auto-unfold `0 -> 2`) -> reuses `sec-a` ONLY (`RED-NEG-SF-4`)!
        (check (sf-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 0 111 #f #f)
                       (vector "sec-b" 2 999 #f #f))
                 1 require-gdn-slot?: #t)
               => 1)
        ;; Fold-mask change on `sec-a` even with identical digest -> breaks at 0 (`RED-NEG-SF-4`)!
        (check (sf-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 2 111 #f #f)
                       (vector "sec-b" 0 222 #f #f))
                 1 require-gdn-slot?: #t)
               => 0)
        ;; Corpus epoch bump (`1 -> 2`) -> breaks at 0 (`RED-NEG-SF-5`)!
        (check (sf-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 0 111 #f #f))
                 2 require-gdn-slot?: #t)
               => 0)
        ;; Defeated / shadowed target -> breaks at 0!
        (check (sf-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 0 111 #t #f))
                 1 require-gdn-slot?: #t)
               => 0)))

    (test-case "SF-1d & SF-1e: epoch/mask token cache key & defeat/tenant drafter fence (RED-NEG-SF-6/7)"
      (let* ((k-e1-m0 (sf-tok-cache-key "sec-a" 0 111 1 #t))
             (k-e1-m2 (sf-tok-cache-key "sec-a" 2 111 1 #t))
             (k-e2-m0 (sf-tok-cache-key "sec-a" 0 111 2 #t))
             (k-nf    (sf-tok-cache-key "sec-a" 0 111 1 #f)))
        (check (sf-tok-cache-hit-admissible? k-e1-m0 k-e1-m0 #f #f) => #t)
        (check (sf-tok-cache-hit-admissible? k-e1-m0 k-e1-m2 #f #f) => #f)
        (check (sf-tok-cache-hit-admissible? k-e1-m0 k-e2-m0 #f #f) => #f)
        (check (sf-tok-cache-hit-admissible? k-e1-m0 k-nf    #f #f) => #f)
        (check (sf-tok-cache-hit-admissible? k-e1-m0 k-e1-m0 #t #f) => #f)
        (check (sf-tok-cache-hit-admissible? k-e1-m0 k-e1-m0 #f #t) => #f)
        ;; Defeat & cross-tenant fence holds even under full unfold mask (`RED-NEG-SF-7`)
        (check (sf-unfolded-drafter-admissible? "t-a" "t-a" #t #f #f 255) => #t)
        (check (sf-unfolded-drafter-admissible? "t-a" "t-b" #t #f #f 255) => #f)
        (check (sf-unfolded-drafter-admissible? "t-a" "t-a" #t #t #f 255) => #f)
        (check (sf-unfolded-drafter-admissible? "t-a" "t-a" #t #f #t 255) => #f)
        (check (sf-unfolded-drafter-admissible? "t-a" "t-a" #f #f #f 255) => #f)))))
