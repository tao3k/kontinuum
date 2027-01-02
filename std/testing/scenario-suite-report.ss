;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Live-Server Testing Suite Report Formatting & JSON Serialization
;;; (`std/testing/scenario-suite-report.ss`).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/format
        :std/string/misc
        "scenario-suite-contract.ss"
        (only-in "scenario-suite-fixture.ss" %atomic-write-string!))

(export
  %str-contains?
  %truncate-str
  %fmt-num
  format-scenario-suite-report
  scenario-suite-report->json-hash
  write-scenario-suite-report-json!)

(def (%str-contains? hay needle)
  (and (string? hay) (string? needle)
       (let ((hl (string-length hay))
             (nl (string-length needle)))
         (cond
           ((fx= nl 0) #t)
           ((fx> nl hl) #f)
           (else
            (let ((lim (fx- hl nl)))
              (let lp ((i 0))
                (cond
                  ((fx> i lim) #f)
                  ((let ck ((k 0))
                     (cond
                       ((fx>= k nl) #t)
                       ((char=? (string-ref hay (fx+ i k)) (string-ref needle k)) (ck (fx+ k 1)))
                       (else #f)))
                   #t)
                  (else (lp (fx+ i 1)))))))))))

(def (%truncate-str s max-len)
  (if (not (string? s))
    ""
    (let ((clean (string-trim s)))
      (if (fx<= (string-length clean) max-len)
        clean
        (format "%a..." (substring clean 0 (fxmax 0 (fx- max-len 3))))))))

(def (%fmt-num x)
  (let* ((sc   (inexact->exact (round (* (exact->inexact x) 100.0))))
         (neg? (< sc 0))
         (as   (abs sc)))
    (format "%a%a.%a%a"
            (if neg? "-" "")
            (quotient as 100)
            (if (< (remainder as 100) 10) "0" "")
            (remainder as 100))))

(def (%summarize-judge-audit (rep : scenario-suite-report))
  (let ((evals 0) (swap-ok 0) (indep 0))
    (for-each
      (lambda (cr)
        (for-each
          (lambda (ar)
            (when (memq (scenario-assertion-result-kind ar)
                        '(semantic-entails semantic-refutes semantic-calibration-reject))
              (set! evals (fx+ evals 1))
              (let ((obs (scenario-assertion-result-observed ar)))
                (when (and (string? obs) (%str-contains? obs "swap_ok=#t"))
                  (set! swap-ok (fx+ swap-ok 1)))
                (when (and (string? obs) (%str-contains? obs "indep=#t"))
                  (set! indep (fx+ indep 1))))))
          (scenario-case-report-assertion-results cr)))
      (scenario-suite-report-case-reports rep))
    (values evals swap-ok indep)))

(def (format-scenario-suite-report (rep : scenario-suite-report))
  (let-values (((j-evals j-swap j-indep) (%summarize-judge-audit rep)))
    (call-with-output-string
      (lambda (p)
        (fprintf p "========================================================================\n")
        (fprintf p "[SCENARIO-SUITE] %a — %a\n"
                 (scenario-suite-report-suite-id rep)
                 (scenario-suite-report-title rep))
        (fprintf p "  server=%a | model=%a | passed=%a/%a | restarts=%a | weight_reloads_delta=%a | total_ms=%a\n"
                 (scenario-suite-report-server-url rep)
                 (scenario-suite-report-target-model rep)
                 (scenario-suite-report-passed-cases rep)
                 (scenario-suite-report-total-cases rep)
                 (scenario-suite-report-server-restarts rep)
                 (scenario-suite-report-weight-reloads-delta rep)
                 (%fmt-num (scenario-suite-report-total-latency-ms rep)))
        (when (fx> j-evals 0)
          (fprintf p "  judge_audit: evals=%a | paired_swap_consistent=%a/%a | independent_judge=%a/%a\n"
                   j-evals j-swap j-evals j-indep j-evals))
        (fprintf p "------------------------------------------------------------------------\n")
        (for-each
          (lambda (cr)
            (fprintf p "  [%a] %a :: %a\n"
                     (if (scenario-case-report-passed? cr) "PASS" "FAIL")
                     (scenario-case-report-case-id cr)
                     (scenario-case-report-title cr))
            (fprintf p "    model=%a | route=%a | http=%a | latency_ms=%a\n"
                     (scenario-case-report-model cr)
                     (route-symbol->string (scenario-case-report-endpoint cr))
                     (scenario-case-report-http-status cr)
                     (%fmt-num (scenario-case-report-latency-ms cr)))
            (fprintf p "    objective: %a\n" (scenario-case-report-objective cr))
            (fprintf p "    prompt:    %a\n" (scenario-case-report-prompt-summary cr))
            (fprintf p "    observed:  %a\n" (%truncate-str (scenario-case-report-observed-content cr) 110))
            (fprintf p "    epistemic: tier=%a | p=%a | world_epoch=%a | policy_epoch=%a | stale=%a | proj=%a\n"
                     (scenario-case-report-observed-tier cr)
                     (%fmt-num (scenario-case-report-observed-probability cr))
                     (scenario-case-report-world-epoch cr)
                     (scenario-case-report-policy-epoch cr)
                     (scenario-case-report-stale-serves cr)
                     (scenario-case-report-fact-projection-mode cr))
            (when (scenario-case-report-error-message cr)
              (fprintf p "    ERROR: %a\n" (scenario-case-report-error-message cr)))
            (for-each
              (lambda (ar)
                (unless (scenario-assertion-result-passed? ar)
                  (fprintf p "      ! ASSERT FAIL [%a] %a expected=%w observed=%w\n"
                           (scenario-assertion-result-kind ar)
                           (scenario-assertion-result-description ar)
                           (scenario-assertion-result-expected ar)
                           (scenario-assertion-result-observed ar))))
              (scenario-case-report-assertion-results cr)))
          (scenario-suite-report-case-reports rep))
        (fprintf p "========================================================================\n")))))

(def (scenario-suite-report->json-hash (rep : scenario-suite-report))
  (let-values (((j-evals j-swap j-indep) (%summarize-judge-audit rep)))
    (hash ("suite_id" (scenario-suite-report-suite-id rep))
          ("title" (scenario-suite-report-title rep))
          ("server_url" (scenario-suite-report-server-url rep))
          ("target_model" (scenario-suite-report-target-model rep))
          ("total_cases" (scenario-suite-report-total-cases rep))
          ("passed_cases" (scenario-suite-report-passed-cases rep))
          ("failed_cases" (scenario-suite-report-failed-cases rep))
          ("passed" (scenario-suite-report-passed? rep))
          ("server_restarts" (scenario-suite-report-server-restarts rep))
          ("weight_reloads_delta" (scenario-suite-report-weight-reloads-delta rep))
          ("total_latency_ms" (scenario-suite-report-total-latency-ms rep))
          ("judge_evals" j-evals)
          ("judge_swap_consistent" j-swap)
          ("judge_independent_evals" j-indep)
          ("cases"
           (map (lambda (cr)
                  (hash ("case_id" (scenario-case-report-case-id cr))
                        ("title" (scenario-case-report-title cr))
                        ("objective" (scenario-case-report-objective cr))
                        ("model" (scenario-case-report-model cr))
                        ("prompt_summary" (scenario-case-report-prompt-summary cr))
                        ("endpoint" (route-symbol->string (scenario-case-report-endpoint cr)))
                        ("http_status" (scenario-case-report-http-status cr))
                        ("passed" (scenario-case-report-passed? cr))
                        ("latency_ms" (scenario-case-report-latency-ms cr))
                        ("observed_content" (scenario-case-report-observed-content cr))
                        ("observed_tier" (scenario-case-report-observed-tier cr))
                        ("observed_winner" (scenario-case-report-observed-winner cr))
                        ("observed_probability" (scenario-case-report-observed-probability cr))
                        ("world_epoch" (scenario-case-report-world-epoch cr))
                        ("policy_epoch" (scenario-case-report-policy-epoch cr))
                        ("stale_serves" (scenario-case-report-stale-serves cr))
                        ("weight_reloads" (scenario-case-report-weight-reloads cr))
                        ("fact_projection_mode" (scenario-case-report-fact-projection-mode cr))))
                (scenario-suite-report-case-reports rep))))))

(def (write-scenario-suite-report-json! (path : :string) (rep : scenario-suite-report))
  (%atomic-write-string! path (json->string (scenario-suite-report->json-hash rep))))
