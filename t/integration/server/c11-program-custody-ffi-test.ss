;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Verification for ADR-0054 (Stage IV):
;;;   1. Live CBMC #41 C11 Program Custody FFI (`c-kont-program-budget-check-params`,
;;;      `c-kont-branch-rollback-check`, `c-kont-rollout-receipt-check`) expanded via
;;;      compile-time `defsyntax` macro (`csrc/ffi-model-props.ss`) and wired live
;;;      into `server/scheduler-plane/features/continuation-session/continuation-vm.ss`.
;;;   2. Process-wide compiled Datalog program cache in `compiler/stratum-graph-kv/ascent-engine.ss`
;;;      producing deterministic repeated semi-naive Datalog analysis.

(import :std/test
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm)

(export c11-program-custody-ffi-test)

(def c11-program-custody-ffi-test
  (test-suite "ADR-0054 Stage IV: Live CBMC #41 C11 Custody FFI & Cached Ascent Datalog"

    (test-case "Pure Scheme Program IR custody enforces Lean Thms 1, 2, 6 fail-closed (0 C FFI)"
      ;; Lean Thm 2: Budget parameter bounds
      (check (program-budget-params-valid? 256 4 2 20000) => #t)
      (check (program-budget-params-valid? 0 4 2 20000) => #f)
      (check (program-budget-params-valid? 70000 4 2 20000) => #f)
      (check (program-budget-params-valid? 256 0 2 20000) => #f)
      (check (program-budget-params-valid? 256 4 2 0) => #f)
      ;; Lean Thm 1: Atomic 6-tuple rollback forbids retracting committed output
      (check (branch-rollback-valid? 0 12 3 5) => #t)
      (check (branch-rollback-valid? 12 12 3 5) => #t)
      (check (branch-rollback-valid? 13 12 3 5) => #f)
      ;; Lean Thm 6: 0-ULP RLVR rollout conservation & zero drift under Audit0ULP
      (check (rollout-receipt-valid? 16 97 1455 1 0 0) => #t)
      (check (rollout-receipt-valid? 16 97 1454 1 0 0) => #f)
      (check (rollout-receipt-valid? 16 97 1455 1 1 0) => #f)
      (check (rollout-receipt-valid? 16 97 1455 1 0 1) => #f)
      ;; Continuation VM metrics advertise live custody verification
      (let ((m (continuation-vm-metrics)))
        (check (hash-get m "c11_custody_verified") => #t)))

    (test-case "Cached Gerbil-Ascent Datalog program in ascent-live.ss stays deterministic across repeated evaluations"
      (c4-ascent-memo-reset!)
      (let* ((store (create-graph-kv-store))
             (scope (default-kv-scope))
             (nodes (list
                      (hash ("id" "sys") ("version" 1) ("stratum" 0) ("suffix" #t)
                            ("parents" '()) ("deps" '()) ("payload" "Policy"))
                      (hash ("id" "a") ("version" 1) ("stratum" 3) ("suffix" #f)
                            ("parents" '("sys")) ("deps" '()) ("payload" "Fact A"))
                      (hash ("id" "b") ("version" 1) ("stratum" 3) ("suffix" #f)
                            ("parents" '("a")) ("deps" '("a")) ("payload" "Derived B"))
                      (hash ("id" "indep") ("version" 1) ("stratum" 3) ("suffix" #f)
                            ("parents" '("sys")) ("deps" '()) ("payload" "Independent"))
                      (hash ("id" "root") ("version" 1) ("stratum" 3) ("suffix" #f)
                            ("parents" '("b" "indep")) ("deps" '()) ("payload" "Root"))))
             (req (hash ("session_id" "cache-s1") ("root_id" "root")
                        ("wire_format" "compact-canonical") ("nodes" nodes) ("mutated_ids" '("a"))))
             (req-clean (hash ("session_id" "cache-s1") ("root_id" "root")
                              ("wire_format" "compact-canonical") ("nodes" '()) ("mutated_ids" '()))))
        (let-values (((_p1 r1) (graph-kv-compile-request! store req 1 "1:0:1:16" #t '() scope)))
          (let-values (((_p2 r2) (graph-kv-compile-request! store req 1 "1:0:1:16" #t '() scope)))
            (check (hash-get r1 "invalidated_nodes") => (hash-get r2 "invalidated_nodes"))
            (check (hash-get r1 "pic_eligible_nodes") => (hash-get r2 "pic_eligible_nodes"))
            (check (and (member "b" (hash-get r1 "invalidated_nodes")) #t) => #t)
            (check (and (member "indep" (hash-get r1 "pic_eligible_nodes")) #t) => #t)
            ;; Exact CAS memo: 1st call missed, 2nd identical EDB call hit!
            (let ((ms1 (c4-ascent-memo-stats)))
              (check (hash-get ms1 "memo_misses") => 1)
              (check (hash-get ms1 "memo_hits") => 1))
            ;; Changing `mutated_ids` MUST miss cache and return empty invalidation set
            (let-values (((_p3 r3) (graph-kv-compile-request! store req-clean 1 "1:0:1:16" #t '() scope)))
              (check (hash-get r3 "invalidated_nodes") => '())
              (let ((ms2 (c4-ascent-memo-stats)))
                (check (hash-get ms2 "memo_misses") => 2)
                (check (hash-get ms2 "memo_hits") => 1)))))))))
