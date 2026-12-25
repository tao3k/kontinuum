;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Adaptive Stream Certificate Governance, Protected-Span
;;; Guards, Epistemic Temporal-Causality Memory Rectification, and Bidirectional
;;; MRR-Data/DuckDB Sediment Admission
;;; (`t/yanxu/Std/stream-cert-and-memory-rectification-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .mix)
        :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification)

(export stream-cert-and-memory-rectification-pbt-test)

(def stream-cert-and-memory-rectification-pbt-test
  (test-suite "Adaptive Stream Certificate Governance & Memory Rectification PBTs"

    (test-case "POO stream governance mixins & self-mix safety"
      (let* ((d  (resolve-stream-cert-governance StreamCertGovernancePolicy.))
             (fp (resolve-stream-cert-governance FreeProseAdaptiveStreamMixin.))
             (rg (resolve-stream-cert-governance ReasoningGuardStreamMixin.))
             (se (resolve-stream-cert-governance StrictExactStreamMixin.))
             (cx (resolve-stream-cert-governance (.mix StrictExactStreamMixin. FreeProseAdaptiveStreamMixin.))))
        (check (stream-cert-governance-config-caller-floor-rank d)  => 0)
        (check (stream-cert-governance-config-span-guard-rank d)    => 2)
        (check (stream-cert-governance-config-caller-floor-rank fp) => 0)
        (check (stream-cert-governance-config-caller-floor-rank rg) => 1)
        (check (stream-cert-governance-config-caller-floor-rank se) => 2)
        (check (stream-cert-governance-config-caller-floor-rank cx) => 2)))

    (test-case "Closed-loop stream cert floor, calm relaxation, and 0-wave snap-back"
      (check (effective-stream-cert-floor 0 2 #f) => 0)
      (check (effective-stream-cert-floor 0 2 #t) => 2)
      (check (effective-stream-cert-floor 2 0 #f) => 2)
      ;; Calm free prose unlocks BoundedKl (rank 0) after dwell >= 2
      (let-values (((g1 e1 d1) (stream-next-cert-state 1 0 2 2 #f #t 500 800)))
        (check g1 => 0)
        (check e1 => 0)
        (check d1 => 0))
      ;; Caller-pinned ZeroUlp (rank 2) NEVER weakens under calm prose
      (let-values (((_g e _d) (stream-next-cert-state 1 2 2 5 #f #t 400 800)))
        (check e => 2))
      ;; Protected span forces immediate 0-wave snap-back to rank 2 and resets dwell
      (let-values (((_g e d) (stream-next-cert-state 0 0 2 10 #t #t 300 900)))
        (check e => 2)
        (check d => 0))
      ;; Narrow margin (< 250) or stale sensor snaps in 0 waves to rank 2
      (let-values (((_g1 e1 d1) (stream-next-cert-state 0 0 2 5 #f #t 500 120))
                   ((_g2 e2 d2) (stream-next-cert-state 0 0 2 5 #f #f 500 900)))
        (check e1 => 2) (check d1 => 0)
        (check e2 => 2) (check d2 => 0)))

    (test-case "Streaming protected-span tracker across cross-token delimiter splits"
      (let* ((t0 (make-initial-stream-span-tracker #f))
             (t1 (stream-span-tracker-advance t0 "Hello <|chan"))
             (t2 (stream-span-tracker-advance t1 "nel>thought\nReasoning step"))
             (t3 (stream-span-tracker-advance t2 " done <chan"))
             (t4 (stream-span-tracker-advance t3 "nel|>Final answer ```py"))
             (t5 (stream-span-tracker-advance t4 "\nx = 1\n`"))
             (t6 (stream-span-tracker-advance t5 "``\nPlain prose")))
        (check (stream-span-tracker-protected? t0) => #f)
        (check (stream-span-tracker-protected? t1) => #f)
        (check (stream-span-tracker-protected? t2) => #t)
        (check (stream-span-tracker-protected? t3) => #t)
        (check (stream-span-tracker-protected? t4) => #t)
        (check (stream-span-tracker-protected? t5) => #t)
        (check (stream-span-tracker-protected? t6) => #f)))

    (test-case "Authority-dominated witnessed rectification & anti-zombie admission"
      ;; Valid witnessed rectification
      (check (memory-rectification-admissible? 9001 10 5 20 10 1 256 #t #t #t #t) => #t)
      ;; Unwitnessed or low-authority defeat claims fail closed
      (check (memory-rectification-admissible? 9001 10 5 20 10 1 256 #f #t #t #t) => #f)
      (check (memory-rectification-admissible? 9001 2 5 20 10 1 256 #t #t #t #t)  => #f)
      ;; Zombie resurrection blocked when last-seen <= defeated-at OR rect-epoch <= tomb-epoch
      (check (sediment-record-admissible?
               2 777 777 30 30 128 128 11 11 1 1 1 1
               9001 15 1 0 25 50 1 256 18 1 0 #t) => #f)
      (check (sediment-record-admissible?
               2 777 777 30 30 128 128 11 11 1 1 1 1
               9001 22 1 0 25 50 1 256 18 1 0 #t) => #f)
      ;; Fresh post-rectification verified evidence (turn > 18 AND rect-epoch > 1) admitted
      (check (sediment-record-admissible?
               2 777 777 30 30 128 128 11 11 1 1 1 1
               9001 22 2 0 25 50 1 256 18 1 0 #t) => #t)
      ;; Expired valid-until or pre-watermark records fail closed
      (check (sediment-record-admissible?
               2 777 777 30 30 128 128 11 11 1 1 1 1
               9001 20 2 24 25 50 1 256 0 0 0 #f) => #f)
      (check (sediment-record-admissible?
               2 777 777 30 30 128 128 11 11 1 1 1 1
               9001 12 2 0 25 50 1 256 0 0 15 #f) => #f)
      ;; Cross-tenant and wrong-digest MRR-Data imports fail closed
      (check (sediment-record-admissible?
               2 777 777 30 30 128 128 99 11 1 1 1 1
               9001 20 2 0 25 50 1 256 0 0 0 #f) => #f)
      (check (sediment-record-admissible?
               2 888 777 30 30 128 128 11 11 1 1 1 1
               9001 20 2 0 25 50 1 256 0 0 0 #f) => #f)
      ;; Tombstoned Markov endpoints blocked
      (check (markov-transition-admissible? 101 9001 #t #t #t #f #t) => #f)
      (check (markov-transition-admissible? 9001 202 #t #t #t #t #f) => #f)
      (check (markov-transition-admissible? 101 202 #t #t #t #f #f)  => #t))

    (test-case "Deferred certificate span-before-reset drain prevents span-inversion clamping"
      (check (stream-cert-effective-reset-rank 0 2 0 #f #t) => 0)
      (check (stream-cert-effective-reset-rank 0 2 0 #t #t) => 1)
      (check (stream-cert-effective-reset-rank 0 2 0 #t #f) => 2)
      (check (stream-cert-effective-reset-rank 1 2 0 #f #t) => 1)
      ;; Exiting thought (`pending-span = 0`) + resetting to BoundedKl (`pending-reset = 0`)
      ;; MUST drain span first and land cleanly at BoundedKl (`eff = 0`).
      (let-values (((in-s eff dw) (stream-cert-drain-deferred-order 0 2 #t #t 2 3 0 0)))
        (check in-s => #f)
        (check eff  => 0)
        (check dw   => 0))
      ;; Re-entering a protected code fence (`pending-span = 1`) in the same wave as a
      ;; BoundedKl reset (`pending-reset = 0`) MUST still enforce span protection (`eff >= 1`).
      (let-values (((in-s eff dw) (stream-cert-drain-deferred-order 0 2 #t #f 0 4 1 0)))
        (check in-s => #t)
        (check eff  => 1)
        (check dw   => 0))
      ;; No pending updates leaves state untouched.
      (let-values (((in-s eff dw) (stream-cert-drain-deferred-order 0 2 #t #f 0 5 -1 -1)))
        (check in-s => #f)
        (check eff  => 0)
        (check dw   => 5)))))
