;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Runtime Integration Test for the Unified 6-Plane Long-Horizon
;;; Resumable Coordinator (`runtime/evolution/long-horizon-resumable-coordinator.ss`):
;;;   - Verifies Ceilings XIX-XXIV + Cross-Plane Defects M6/M7/M8/M9 together
;;;     across H = 100, 1,000, and 10,000 steps.
;;;   - Verifies crash/resume zero-loss recovery, speculative branch winner
;;;     isolation, open-world dirty-cone surgical re-verification, and the
;;;     governed multi-episode LLM callback harness (pure zero-FFI).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/reasoning/lineage/long-horizon-resumable-coordinator)

(export runtime-long-horizon-resumable-coordinator-test)

(def (%aget al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "missing key" k))))

(def (verify-unified-horizon! h)
  (let* ((rt (make-lh-resumable-runtime))
         (s  (lh-rt-run-stress-workload! rt h)))
    (displayln "[LH-6PLANE H=" h "]"
               " peak_drift=" (%aget s 'peak-drift)
               " durable_ms=" (%aget s 'resume-durable-milestones)
               " resume_slots=" (%aget s 'resume-active-slots)
               " crashes=" (%aget s 'crashes-recovered)
               " lost=" (%aget s 'resume-lost-milestones)
               " corrupt=" (%aget s 'resume-corrupt-recoveries)
               " winners=" (%aget s 'branch-winners)
               " leaks=" (%aget s 'branch-leaks)
               " m6=" (%aget s 'm6-blocked)
               " m7=" (%aget s 'm7-rejected)
               " m8=" (%aget s 'm8-rejected-stale)
               " m9=" (%aget s 'm9-blocked-stale)
               " clean_wasted=" (%aget s 'world-clean-cone-wasted))
    ;; Hard safety invariants across all 6 formal ceilings:
    (check (<= (%aget s 'peak-drift) 24) => #t)
    (check (= (%aget s 'dead-reads) 0) => #t)
    (check (= (%aget s 'phantoms) 0) => #t)
    (check (= (%aget s 'goodhart-accepted) 0) => #t)
    (check (= (%aget s 'resume-lost-milestones) 0) => #t)
    (check (= (%aget s 'resume-corrupt-recoveries) 0) => #t)
    (check (<= (%aget s 'resume-active-slots) 3) => #t)
    (check (> (%aget s 'resume-compactions) 0) => #t)
    (check (> (s64vector-ref (vector-ref rt 4) 3) 0) => #t)
    (check (= (%aget s 'branch-leaks) 0) => #t)
    (check (= (%aget s 'world-stale-commits) 0) => #t)
    (check (= (%aget s 'world-clean-cone-wasted) 0) => #t)
    (check (= (%aget s 'world-dirty-mask) 0) => #t)
    ;; Liveness & adversarial blocking counters strictly positive:
    (check (> (%aget s 'resume-durable-milestones) 0) => #t)
    (check (> (%aget s 'crashes-recovered) 0) => #t)
    (check (> (%aget s 'branch-winners) 0) => #t)
    (check (> (%aget s 'm6-blocked) 0) => #t)
    (check (> (%aget s 'm7-rejected) 0) => #t)
    (check (> (%aget s 'm8-rejected-stale) 0) => #t)
    (check (> (%aget s 'm9-blocked-stale) 0) => #t)))

(def runtime-long-horizon-resumable-coordinator-test
  (test-suite "Runtime.evolution Unified 6-Plane Long-Horizon Resumable Coordinator (Ceilings XIX-XXIV)"
    (test-case "Unified 6-plane invariants across H=100, H=1000, H=10000"
      (verify-unified-horizon! 100)
      (verify-unified-horizon! 1000)
      (verify-unified-horizon! 10000))

    (test-case "Governed multi-episode LLM callback harness excises dead context and enforces M8/M9/crash resume"
      (let* ((rt (make-lh-resumable-runtime))
             (episodes
               (list
                 (vector "EP1" "Design O(1) ring" "wrong dead attempt 1 with verbose failed traceback..." #b00000001 4 0 #f)
                 (vector "EP2" "Prove M8 fence"   "wrong dead attempt 2 with stale branch speculation..." #b00000010 4 0 #t)
                 (vector "EP3" "Adapt schema v2"  "wrong dead attempt 3 using outdated schema v1..."      #b00000100 4 #b00000100 #f)
                 (vector "EP4" "Verify final IR"  "wrong dead attempt 4 from retracted branch..."         #b00001000 4 0 #t)
                 (vector "EP5" "Seal release"     "wrong dead attempt 5 overflowing prompt window..."     #b00010000 4 #b00010000 #f)))
             (mock-llm
               (lambda (prompt max-toks)
                 (values (string-append "VERIFIED_STEP len=" (number->string (string-length prompt)))
                         (quotient (string-length prompt) 4)
                         max-toks
                         1.5)))
             (res (lh-rt-run-governed-llm-episodes! rt episodes mock-llm 16)))
        (check (= (%aget res 'dead-reads) 0) => #t)
        (check (= (%aget res 'resume-lost-milestones) 0) => #t)
        (check (= (%aget res 'resume-corrupt-recoveries) 0) => #t)
        (check (= (%aget res 'branch-leaks) 0) => #t)
        (check (= (%aget res 'world-stale-commits) 0) => #t)
        (check (= (%aget res 'world-clean-cone-wasted) 0) => #t)
        (check (= (%aget res 'crashes-recovered) 2) => #t)
        (check (= (%aget res 'm8-stale-blocked-probes) 5) => #t)
        (check (= (%aget res 'm9-stale-blocked-probes) 2) => #t)
        (check (< (%aget res 'gov-prompt-chars) (%aget res 'flat-equiv-chars)) => #t)
        (check (= (length (atomic-box-ref (vector-ref rt 5))) 4) => #t)))))
