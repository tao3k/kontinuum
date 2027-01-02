;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Loader-Owned Admission & Build-Filter Suite for `Benchmarks.decision-collapse`
;;; (`t/yanxu/Benchmarks/decision-collapse/decision-collapse-test.ss`).
;;;
;;; Verifies `REQ-EDCYB-4` and `REQ-EDCYB-5`:
;;;   1. Top-level production build (`build.ss` via `.make-spec-without`) strictly
;;;      excludes ALL `benchmarks/*` targets (`0` benchmark leakage into production).
;;;   2. On-demand benchmark build (`build.ss --benchmarks` via `.make-spec-for`)
;;;      selects the exact `Benchmarks` mount closure.
;;;   3. Sealed POO scenario/receipt contracts, scenario filtering, and deterministic
;;;      3-tier collapse qualification benchmark (`stale_serves == 0`).

(import :std/test
        (only-in :clan/poo/object .call .get .o .ref)
        (only-in :clan/poo/type element?)
        (only-in "../../../../init.ss" tao3k/kontinuum.init.exports)
        :tao3k/kontinuum/benchmarks/decision-collapse/types
        :tao3k/kontinuum/benchmarks/decision-collapse/objects
        :tao3k/kontinuum/benchmarks/decision-collapse/interface)

(export decision-collapse-benchmarks-test)

(def (%spec-target-strings spec)
  (map (lambda (entry)
         (cond ((string? entry) entry)
               ((and (pair? entry) (string? (cadr entry))) (cadr entry))
               (else "")))
       spec))

(def decision-collapse-benchmarks-test
  (test-suite "Ceiling XXXIV Yuanxu Benchmarks.decision-collapse Admission & Filter"

    (test-case "REQ-EDCYB-4: top-level .make-spec-without excludes Benchmarks while .make-spec-for selects them"
      (let* ((prod-spec  (.call tao3k/kontinuum.init.exports .make-spec-without
                                mounts: '(Proofs Server Benchmarks Profiles Runtime Reasoning Kernel Models Compiler Scenarios Dev)))
             (bench-spec (.call tao3k/kontinuum.init.exports .make-spec-for
                                mounts: '(Benchmarks)))
             (qual       (.get tao3k/kontinuum.init.exports tests qualification))
             (q-sel      (.call qual .select '(tao3k/kontinuum/benchmarks/decision-collapse/interface)))
             (prod-paths  (%spec-target-strings prod-spec))
             (bench-paths (%spec-target-strings bench-spec))
             (leaked-bench
              (filter (lambda (p) (string-prefix? "benchmarks/" p)) prod-paths))
             (selected-dc
              (filter (lambda (p) (string-prefix? "benchmarks/decision-collapse/" p)) bench-paths)))
        (check (pair? prod-paths) => #t)
        (check leaked-bench => '())
        (check (>= (length selected-dc) 3) => #t)
        (check (pair? (.get q-sel spec)) => #t)))

    (test-case "REQ-EDCYB-5: sealed Record + .mix + Function. contracts, category filtering & 3-tier receipt"
      (let* ((all-sc   (list-registered-benchmark-scenarios))
             (http-sc  (filter-benchmark-scenarios 'http-e2e #t))
             (metal-sc (filter-benchmark-scenarios 'metal-hardware #t))
             (derived  (derive-benchmark-scenario
                         OpenJevThreeTierCollapseScenario.
                         (.o scenario-id: 'openjev-custom-mixed-scenario
                             description: "Derived via native POO .mix overlay.")))
             (rcpt     (run-synthetic-three-tier-collapse-benchmark 500)))
        (check (element? DecisionCollapseSuiteContract DecisionCollapseBenchmarkSuite.) => #t)
        (check (element? BenchmarkScopeType (.ref (.ref DecisionCollapseBenchmarks 'core) 'exports)) => #t)
        (check (element? DecisionCollapseScenarioContract derived) => #t)
        (check (>= (length all-sc) 2) => #t)
        (check (andmap (lambda (s) (element? DecisionCollapseScenarioContract s)) all-sc) => #t)
        (check (length http-sc) => 1)
        (check (length metal-sc) => 1)
        (check (element? DecisionCollapseReceiptContract rcpt) => #t)
        (check (.ref rcpt 'passed?) => #t)
        (check (.ref rcpt 'stale-serves) => 0)
        (check (>= (.ref rcpt 'fast-hits) 1001) => #t)
        (check (= (.ref rcpt 'auto-seals) 2) => #t)
        (check (= (.ref rcpt 'cone-blocks) 1) => #t)))))
