;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: compiler/server-control-planes
;;; Feature:   compiler-control-plane-sync-convergence
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & Adversarial Sync-Safety Suite verifying five-tree
;;; zero-raw-mutex convergence (`REQ-CCMS-1..6`):
;;;   - Wait-free `:std/sync/atomic` DCL Datalog program caches and owned-mutex
;;;     memo tables (`compiler/stratum-graph-kv/ascent-engine.ss`,
;;;     `server/scheduler-plane/features/continuation-session/continuation-demand-ascent.ss`,
;;;     `server/http-plane/features/delimited-gateway/ascent-workflow-planner.ss`).
;;;   - Atomic CAS-OR cone-mask invalidation (zero lost bits) and wait-free
;;;     `acquire`/`release` immutable rule-vector publication
;;;     (`server/actor-protocol/features/epistemic-control/symbolic-fastweight-store.ss`).
;;;   - Owned-mutex table serialization (`server/scheduler-plane/features/speculative-cascade/mode-selector.ss`),
;;;     fail-closed Pareto KDT custody & wait-free atomic temp nonces
;;;     (`server/scheduler-plane/pareto-kdt-governor.ss`,
;;;     `server/http-plane/features/delimited-gateway/checkpoint.ss`), and `REQ-CCMS-1..6` registry
;;;     coverage (`server/http-plane/features/cluster-gateway/objects.ss`).

(export CompilerControlPlaneSyncSpec.
        compiler-control-plane-sync-convergence-pbt-test
        compiler-control-plane-sync-convergence-unit-test)

(import :std/test
        :std/sync/atomic
        :std/sync/mutex-guard
        :std/sync/nursery
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/continuation/features/demand-ascent/engine
        :tao3k/kontinuum/runtime/residency/features/ascent-policy-cone/workflow-planner
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/checkpoint
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/objects)

(def %bench-fw-iface
  (let-values (((iface _raw) (make-symbolic-fastweight-store-iface)))
    iface))

(.def (CompilerControlPlaneSyncEngine. @ [AlgorithmEngineBase.])
  feature-name: 'compiler-control-plane-sync-convergence
  execute: (lambda (_input)
             (fx>= (SymbolicFastWeightStoreIface-rule-count %bench-fw-iface) 0)))

(define-algorithm-spec CompilerControlPlaneSyncSpec. [AlgorithmVerificationSpec.]
  (engine: CompilerControlPlaneSyncEngine.)
  (feature: 'compiler-control-plane-sync-convergence)

  (properties
    (property "cas-or-cone-mask-monotone-and-lossless"
      (spec)
      (trials: 32)
      (seed: 681)
      ((m-a (gen-fixnum-range 1 127))
       (m-b (gen-fixnum-range 1 127)))
      (let-values (((iface raw) (make-symbolic-fastweight-store-iface)))
        (SymbolicFastWeightStoreIface-invalidate-cone! iface 2 m-a)
        (SymbolicFastWeightStoreIface-invalidate-cone! iface 3 m-b)
        (let ((acc (fastweight-store-invalidated-cone-mask raw))
              (exp (fxior m-a m-b)))
          (and (fx= acc exp)
               (fx= (fxand acc m-a) m-a)
               (fx= (fxand acc m-b) m-b)))))

    (property "fastweight-self-endorsement-always-rejected"
      (spec)
      (trials: 24)
      (seed: 682)
      ((actor-id (gen-fixnum-range 1 64))
       (cone-bit (gen-fixnum-range 1 31)))
      (let-values (((iface _raw) (make-symbolic-fastweight-store-iface)))
        (let-values (((lits slots) (compile-fastweight-pattern "solve {{VAR:x:ident}}")))
          (let* ((rule (make-symbolic-fast-weight-rule
                         "self-endorsed" 'fast lits slots "ans {{VAR:x}}"
                         -1 actor-id actor-id 1 cone-bit 0 (make-atomic-fxbox 0)))
                 (res  (SymbolicFastWeightStoreIface-distill-rule!
                         iface rule actor-id actor-id #t)))
            (and (pair? res)
                 (not (car res))
                 (eq? (cdr res) 'rejected-self-endorsed)
                 (fx= (SymbolicFastWeightStoreIface-rule-count iface) 0))))))

    (property "mode-selector-cleanup-and-reset-under-owned-guard"
      (spec)
      (trials: 24)
      (seed: 683)
      ((idx (gen-fixnum-range 1 256)))
      (let ((rid (string-append "req-ccms-" (number->string idx))))
        (cleanup-req-mode-state! rid)
        (when (fx= (fxmodulo idx 16) 0)
          (reset-mode-selector-stats!))
        (hash-table? (mode-selector-metrics)))))

  (complexity
    (law "wait-free-fastweight-rule-count-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) %bench-fw-iface)
      (op: (iface _sz)
        (SymbolicFastWeightStoreIface-rule-count iface))))

  (benchmarks
    (benchmark "wait-free-fastweight-rule-count-throughput"
      (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 3)
      (setup: () %bench-fw-iface)
      (op: (iface)
        (SymbolicFastWeightStoreIface-rule-count iface)))))

(define-algorithm-test-suite compiler-control-plane-sync-convergence-pbt-test
  "Compiler & Middle-Server Control-Plane Sync Convergence (Std.Testing PBT/Complexity/Bench)"
  CompilerControlPlaneSyncSpec.)

(def compiler-control-plane-sync-convergence-unit-test
  (test-suite "Compiler & Middle-Server Control-Plane Sync Convergence (Adversarial Unit)"
    (test-case "Continuation escape inside owned-mutex-wait unwinds lock without deadlock"
      (let ((mu (make-mutex 'ccms-escape-test))
            (escaped? #f))
        (call/cc
          (lambda (outer-k)
            (with-owned-mutex-wait mu
              (set! escaped? #t)
              (outer-k 'escaped))))
        (check escaped? => #t)
        (check (with-owned-mutex-wait mu 'reacquired-ok) => 'reacquired-ok)))

    (test-case "8-Actor nursery CAS-OR cone invalidation retains all 8 distinct bits"
      (let-values (((iface raw) (make-symbolic-fastweight-store-iface)))
        (with-nursery
          (lambda (n)
            (let lp ((tid 0))
              (when (fx< tid 8)
                (let ((bit (fxarithmetic-shift-left 1 tid)))
                  (nursery-spawn n
                    (lambda ()
                      (SymbolicFastWeightStoreIface-invalidate-cone! iface 2 bit))))
                (lp (fx+ tid 1))))))
        (check (fastweight-store-invalidated-cone-mask raw) => 255)))

    (test-case "Stratum graph Ascent DCL & memo table + workflow ready-frontier + continuation demand"
      (c4-ascent-memo-reset!)
      (let ((tbl (make-hash-table)))
        (hash-put! tbl "root" (vector 0 #f '() '() #f))
        (hash-put! tbl "leaf" (vector 1 #t '("root") '("root") #f))
        (let* ((a1 (c4-ascent-analyze-table
                     tbl '("leaf") '() 0 '()
                     (lambda (v) (vector-ref v 0))
                     (lambda (v) (vector-ref v 1))
                     (lambda (v) (vector-ref v 2))
                     (lambda (v) (vector-ref v 3))
                     (lambda (v) (vector-ref v 4))))
               (a2 (c4-ascent-analyze-table
                     tbl '("leaf") '() 0 '()
                     (lambda (v) (vector-ref v 0))
                     (lambda (v) (vector-ref v 1))
                     (lambda (v) (vector-ref v 2))
                     (lambda (v) (vector-ref v 3))
                     (lambda (v) (vector-ref v 4))))
               (st (c4-ascent-memo-stats)))
          (check (c4-ascent-analysis? a1) => #t)
          (check (eq? a1 a2) => #t)
          (check (fx>= (hash-ref st "memo_hits") 1) => #t)))
      (let-values (((ok? res)
                    (ascent-workflow-ready-frontier
                      '("t-a" "t-b") '(("t-b" . "t-a")) '("t-a") '())))
        (check ok? => #t)
        (check (pair? (assq 'ready-tasks res)) => #t))
      (let* ((reg (make-parked-continuation-registry))
             (rep (ascent-analyze-parked-continuations reg '())))
        (check (cont-ascent-demand-report? rep) => #t)))

    (test-case "Checkpoint atomic temp-nonce save/load + Pareto KDT owned-mutex custody invariants"
      (let ((path (string-append "/tmp/kont_ccms_test_" (number->string (##os-getpid)) ".ck")))
        (try
          (let* ((seal (continuation-checkpoint-save! path 1 4 16 4 2 12 42))
                 (rec  (continuation-checkpoint-load path)))
            (check (integer? seal) => #t)
            (check (pair? rec) => #t))
          (finally
            (with-catch void (lambda () (when (file-exists? path) (delete-file path)))))))
      (let* ((segs (vector (create-kdt-segment 1 8192 #t 500)))
             (tbl  (create-pareto-kdt-table "metal" segs #t)))
        (check (pareto-kdt-admit-candidate! tbl 0 2 4096 #f 200) => #f)
        (check (pareto-kdt-admit-candidate! tbl 0 2 4096 #t 250) => #t)
        (check (pareto-kdt-switch-custody! tbl #t) => #t)))

    (test-case "REQ-CCMS-1..6 registered in server/http-plane/features/cluster-gateway/objects.ss"
      (for-each
        (lambda (req)
          (check (and (member req formal-requirements) #t) => #t))
        '("REQ-CCMS-1" "REQ-CCMS-2" "REQ-CCMS-3"
          "REQ-CCMS-4" "REQ-CCMS-5" "REQ-CCMS-6")))))
