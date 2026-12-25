;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Oracle for
;;; `reasoning/temporal-causality/bitemporal-cone-eval.ss`
;;; (`CausalIrThinkMconeProofServingSpanSafety.lean` +
;;;  `causal_ir_think_mcone_proof_serving_span_spec.qnt`).

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/bitemporal-cone-eval
        :tao3k/kontinuum/reasoning/temporal-causality/store)

(export bitemporal-cone-eval-pure-pbt-test)

(def (canon-key k)
  (cond
    ((string? k) k)
    ((symbol? k) (symbol->string k))
    (else "")))

(def bitemporal-cone-eval-pure-pbt-test
  (test-suite "reasoning/temporal-causality/bitemporal-cone-eval pure PBT"

    (test-case "event-invalidates-since? enforces strict 2D bitemporal dominance cone"
      ;; Sealed at (sv=100, sk=10), query at (qv=200, qk=20)
      ;; 1. Retroactive correction (ev-vt=50 <= sv, sk < ev-kt=15 <= qk) MUST invalidate
      (check (event-invalidates-since? 100 10 200 20 50 15) => #t)
      ;; 2. Valid-time advance (sv < ev-vt=150 <= qv, ev-kt=10 <= sk) MUST invalidate
      (check (event-invalidates-since? 100 10 200 20 150 10) => #t)
      ;; 3. Exact boundary (ev-vt=qv, ev-kt=qk) strictly after seal MUST invalidate
      (check (event-invalidates-since? 100 10 200 20 200 20) => #t)
      ;; 4. At or before sealed cut on BOTH axes (ev-vt=100, ev-kt=10) MUST NOT invalidate
      (check (event-invalidates-since? 100 10 200 20 100 10) => #f)
      (check (event-invalidates-since? 100 10 200 20 90 5) => #f)
      ;; 5. Strictly beyond query valid-time or knowledge-time MUST NOT invalidate
      (check (event-invalidates-since? 100 10 200 20 201 15) => #f)
      (check (event-invalidates-since? 100 10 200 20 150 21) => #f)
      (check (event-invalidates-since? 100 10 200 20 250 25) => #f))

    (test-case "assess-bitemporal-cone-events handles 3-slot, 9-slot, hash, dedup, and unobserved fail-closed"
      (let* ((sealed (make-temporal-axes "seal-1" 100 10))
             (query  (make-temporal-axes "query-1" 200 20))
             ;; Clean cone: no events in causal window
             (r-clean (assess-bitemporal-cone-events
                        "rcpt-clean" '("dep-b" "dep-a" "dep-a") sealed query
                        (list (vector "dep-a" 50 5 'v)
                              (vector "dep-b" 250 15 'v))
                        canon-key make-temporal-axes temporal-axes->hash
                        normalize-temporal-modality
                        default-valid-time-domain default-knowledge-time-domain))
             ;; Retroactive 9-slot vector + hash-table event + malformed/ignored entry
             (ev-9 (vector "dep-a" 50 15 'val "mut-retro-9"
                           default-valid-time-domain default-knowledge-time-domain
                           'observed 'observed))
             (ev-9-noname (vector "dep-b" 150 12 'val ""
                                  default-valid-time-domain default-knowledge-time-domain
                                  'observed 'observed))
             (ev-hash (hash ("id" "dep-a")
                            ("valid_time" 120)
                            ("knowledge_time" 18)
                            ("mutation_id" "mut-hash-1")
                            ("valid_time_domain" default-valid-time-domain)
                            ("knowledge_time_domain" default-knowledge-time-domain)
                            ("modality" "observed")))
             (ev-hash-dup (hash ("subject_key" "dep-a")
                                ("valid_time" 120)
                                ("knowledge_time" 18)
                                ("identity" "mut-hash-1")
                                ("modality" "observed")))
             (r-dirty (assess-bitemporal-cone-events
                        "rcpt-dirty" '("dep-b" "dep-a") sealed query
                        (list ev-9 ev-9-noname ev-hash ev-hash-dup 'ignored-entry)
                        canon-key make-temporal-axes temporal-axes->hash
                        normalize-temporal-modality
                        default-valid-time-domain default-knowledge-time-domain))
             ;; Unobserved modality on a dependency MUST fail closed (`cone_dirty = #t`, `incomparable_or_unknown = #t`)
             (ev-unobs (vector "dep-a" 50 5 'val "mut-unobs-1"
                               default-valid-time-domain default-knowledge-time-domain
                               'unknown 'observed))
             (r-unobs (assess-bitemporal-cone-events
                        "rcpt-unobs" '("dep-a") sealed query
                        (list ev-unobs)
                        canon-key make-temporal-axes temporal-axes->hash
                        normalize-temporal-modality
                        default-valid-time-domain default-knowledge-time-domain))
             ;; Distinct non-empty valid_time_domain on hash event MUST be preserved (incomparable -> dirty)
             (ev-fdom (hash ("id" "dep-a")
                            ("valid_time" 50)
                            ("knowledge_time" 5)
                            ("mutation_id" "mut-fdom-1")
                            ("valid_time_domain" "foreign-valid-clock")
                            ("knowledge_time_domain" default-knowledge-time-domain)
                            ("modality" "observed")))
             (r-fdom  (assess-bitemporal-cone-events
                        "rcpt-fdom" '("dep-a") sealed query
                        (list ev-fdom)
                        canon-key make-temporal-axes temporal-axes->hash
                        normalize-temporal-modality
                        default-valid-time-domain default-knowledge-time-domain)))
        (check (hash-get r-clean "cone_dirty") => #f)
        (check (hash-get r-clean "incomparable_or_unknown") => #f)
        (check (hash-get r-clean "dependency_subjects") => '("dep-a" "dep-b"))
        (check (hash-get r-clean "invalidating_mutation_ids") => '())
        (check (hash-get r-dirty "cone_dirty") => #t)
        (check (hash-get r-dirty "incomparable_or_unknown") => #f)
        (check (hash-get r-dirty "invalidating_mutation_ids") => '("mut-1" "mut-hash-1" "mut-retro-9"))
        (check (hash-get r-unobs "cone_dirty") => #t)
        (check (hash-get r-unobs "incomparable_or_unknown") => #t)
        (check (hash-get r-unobs "invalidating_mutation_ids") => '("mut-unobs-1"))
        (check (hash-get r-fdom "cone_dirty") => #t)
        (check (hash-get r-fdom "incomparable_or_unknown") => #t)))))
