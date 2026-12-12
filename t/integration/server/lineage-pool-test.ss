;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Unit Tests for `runtime/emmu-kv/features/lineage-session/session.ss` and transparent
;;; re-export parity via `server/speculative-plane/spec-pipeline.ss`:
;;;   - Phase K1 `salt-lineage-key-with-producer` (Lean Thm 53 & Quint #15):
;;;     non-zero, deterministic, and distinct ProducerDigests never alias
;;;   - Unsigned 64-bit `fnv64-chain` determinism & avalanche
;;;   - `structural-trigger-piece?` & `hard-json-anchor-piece?`
;;;   - `parse-spec-options` clamping, auto/ridge_cap modes, and lineage draft opt-out
;;;   - `get-or-init-spec-ctrl!` clamping `[2, 6]` & `take-spec-ctrl!` one-shot cleanup

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/features/lineage-session/session
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline)

(export lineage-pool-test)

(def lineage-pool-test
  (test-suite "server/lineage-pool & spec-pipeline modular split invariants"
    (test-case "Phase K1 salt-lineage-key-with-producer isolates distinct producers (Lean Thm 53)"
      (let* ((k1a (salt-lineage-key-with-producer 123456789 "prod-q4-plan1"))
             (k1b (salt-lineage-key-with-producer 123456789 "prod-q4-plan1"))
             (k2  (salt-lineage-key-with-producer 123456789 "prod-q8-plan1"))
             (k3  (salt-lineage-key-with-producer 123456789 "prod-q4-plan2")))
        (check (> k1a 0) => #t)
        (check (= k1a k1b) => #t)
        (check (not (= k1a k2)) => #t)
        (check (not (= k1a k3)) => #t)
        (check (not (= k2 k3)) => #t)))

    (test-case "fnv64-chain & structural JSON anchor predicates"
      (let* ((h0 14695981039346656037)
             (h1 (fnv64-chain h0 42))
             (h2 (fnv64-chain h0 43)))
        (check (= h1 (fnv64-chain h0 42)) => #t)
        (check (not (= h1 h2)) => #t)
        (check (<= h1 #xffffffffffffffff) => #t))
      (check (structural-trigger-piece? "hello") => #f)
      (check (structural-trigger-piece? "a, b") => #t)
      (check (structural-trigger-piece? "line\n") => #t)
      (check (hard-json-anchor-piece? "a, b") => #f)
      (check (hard-json-anchor-piece? "{\"k\":") => #t)
      (check (opt-hash-table? #f) => #t)
      (check (opt-hash-table? (hash)) => #t)
      (check (opt-hash-table? 42) => #f))

    (test-case "parse-spec-options mode mapping, bounds clamping & lineage opt-out"
      (let-values (((w b cut vl ds)
                    (parse-spec-options (hash ("execution_mode" "auto")
                                              ("speculative_branches" 99)
                                              ("adaptive_spec" #t)
                                              ("verify_logits_hash" #t)
                                              ("disable_sharing" #t)
                                              ("disable_lineage_draft" #t))
                                        "req-lp-test-1")))
        (check w => -1)
        (check b => 4)
        (check cut => 1350)
        (check vl => #t)
        (check ds => #t)
        (check (lineage-draft-disabled? "req-lp-test-1") => #t)
        (cleanup-lineage-draft-flag! "req-lp-test-1")
        (check (lineage-draft-disabled? "req-lp-test-1") => #f))
      (let-values (((w b cut vl ds)
                    (parse-spec-options (hash ("execution_mode" "ridge_cap")) #f)))
        (check w => -2)
        (check b => 1)
        (check cut => 0)
        (check vl => #f)
        (check ds => #f))
      (let-values (((w _b _c _v _d)
                    (parse-spec-options (hash ("speculative_w" 50)) #f)))
        (check w => 50))
      (let-values (((w _b _c _v _d)
                    (parse-spec-options (hash ("speculative_w" 99)) #f)))
        (check w => 63)))

    (test-case "spec-phase-ctrl clamping [2, 6] & take-spec-ctrl! one-shot cleanup"
      (let ((c1 (get-or-init-spec-ctrl! "req-ctrl-1" 1))
            (c2 (get-or-init-spec-ctrl! "req-ctrl-2" 20)))
        (check (spec-phase-ctrl-eff-w c1) => 2)
        (check (spec-phase-ctrl-eff-w c2) => 6)
        (check (eq? c1 (get-or-init-spec-ctrl! "req-ctrl-1" 5)) => #t)
        (check (eq? c1 (take-spec-ctrl! "req-ctrl-1")) => #t)
        (check (take-spec-ctrl! "req-ctrl-1") => #f)
        (check (eq? c2 (take-spec-ctrl! "req-ctrl-2")) => #t)))))
