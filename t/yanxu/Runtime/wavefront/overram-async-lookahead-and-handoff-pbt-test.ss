;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT for Over-RAM Inter-Wave Async Lookahead, Split-Ind Prefill Handoff,
;;; Confidence-Graded Corouter Lookahead, and Direct-us Cold-Spike Outlier Guard
;;; (`OverRamAsyncLookaheadAndHandoffLaw.lean` OAL-1..4).

(import :std/test
        :tao3k/kontinuum/std/lease/actor-staging-dispatch-law)

(export overram-async-lookahead-and-handoff-pbt-test)

(def overram-async-lookahead-and-handoff-pbt-test
  (test-suite "Over-RAM inter-wave async lookahead and prefill handoff laws"
    (test-case "OAL-1: inter-wave async lookahead enforces non-resident, non-inflight, QSBR, credit=0, <=4"
      (check (inter-wave-async-la-admissible? #t #f #f #f #f 5 5 0 0 4) => #t)
      (check (inter-wave-async-la-admissible? #t #f #f #f #f 5 5 0 3 4) => #t)
      ;; Refutations:
      (check (inter-wave-async-la-admissible? #f #f #f #f #f 5 5 0 0 4) => #f)
      (check (inter-wave-async-la-admissible? #t #t #f #f #f 5 5 0 0 4) => #f)
      (check (inter-wave-async-la-admissible? #t #f #t #f #f 5 5 0 0 4) => #f)
      (check (inter-wave-async-la-admissible? #t #f #f #t #f 5 5 0 0 4) => #f)
      (check (inter-wave-async-la-admissible? #t #f #f #f #t 5 5 0 0 4) => #f)
      (check (inter-wave-async-la-admissible? #t #f #f #f #f 6 5 0 0 4) => #f)
      (check (inter-wave-async-la-admissible? #t #f #f #f #f 5 5 1 0 4) => #f)
      (check (inter-wave-async-la-admissible? #t #f #f #f #f 5 5 0 4 4) => #f)
      (check (async-lookahead-gpu-bind-safe? #t #f) => #t)
      (check (async-lookahead-gpu-bind-safe? #t #t) => #f)
      (check (async-lookahead-gpu-bind-safe? #f #f) => #f))

    (test-case "OAL-2: Split-Ind short-prompt prefill harvest & zero-eviction handoff Base-Core protection"
      (check (split-ind-prefill-harvest-admissible? 39 768 768 #t) => #t)
      (check (split-ind-prefill-harvest-admissible? 9 768 768 #t) => #t)
      (check (split-ind-prefill-harvest-admissible? 64 768 768 #t) => #t)
      ;; Refutations:
      (check (split-ind-prefill-harvest-admissible? 8 768 768 #t) => #f)
      (check (split-ind-prefill-harvest-admissible? 65 768 768 #t) => #f)
      (check (split-ind-prefill-harvest-admissible? 39 500 768 #t) => #f)
      (check (split-ind-prefill-harvest-admissible? 39 768 768 #f) => #f)
      (check (handoff-free-slot-safe? 40 40 81 50) => #t)
      (check (handoff-free-slot-safe? 10 40 81 50) => #f)
      (check (handoff-free-slot-safe? 80 40 81 81) => #f)
      (check (handoff-free-slot-safe? 81 40 81 50) => #f))

    (test-case "OAL-3: confidence-graded corouter lookahead bounded <= 2 with positive frequency"
      (check (graded-corouter-la-admissible? #f #f 10 11 40 2 0 1 1) => #t)
      (check (graded-corouter-la-admissible? #f #f 10 11 40 2 1 2 1) => #t)
      ;; Refutations:
      (check (graded-corouter-la-admissible? #t #f 10 11 40 2 0 2 1) => #f)
      (check (graded-corouter-la-admissible? #f #f 10 12 40 2 0 2 1) => #f)
      (check (graded-corouter-la-admissible? #f #f 39 40 40 2 0 2 1) => #f)
      (check (graded-corouter-la-admissible? #f #f 10 11 40 2 2 2 1) => #f)
      (check (graded-corouter-la-admissible? #f #f 10 11 40 2 0 0 1) => #f))

    (test-case "OAL-4: direct-us EWMA rejects cold-fill spike outliers"
      (check (direct-us-sample-admissible? #f 65000 180000) => #t)
      (check (direct-us-sample-admissible? #f 180000 180000) => #t)
      (check (direct-us-sample-admissible? #f 218264 180000) => #f)
      (check (direct-us-sample-admissible? #t 65000 180000) => #f)
      (check (direct-us-sample-admissible? #f 0 180000) => #f))))
