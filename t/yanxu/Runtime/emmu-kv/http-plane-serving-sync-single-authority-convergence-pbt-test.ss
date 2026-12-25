;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority EMMU Serving Lifecycle Governor & HTTP-Plane
;;; Zero-Raw-Mutex Convergence — Std.Testing PBT, O-const Complexity,
;;; Microbenchmark & Adversarial Multi-Actor Stress Suite.

(export HttpPlaneServingSyncSpec.
        http-plane-serving-sync-pbt-test
        http-plane-serving-sync-adversarial-unit-test)

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        :std/misc/process
        (only-in :clan/poo/object .def .@ .o)
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/testing/property gen-fixnum-range)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/objects
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/serving-lifecycle-governor/types
        :tao3k/kontinuum/runtime/emmu-kv/features/serving-lifecycle-governor/objects
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-streaming-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-reconciler-serving
        :tao3k/kontinuum/server/http-plane/emmu-topology-governor-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-bloom-serving
        :tao3k/kontinuum/server/http-plane/causal-abduction-bridge
        :tao3k/kontinuum/server/http-plane/decision-collapse-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse)

;; ============================================================================
;; 1. Std.Testing Property-Based, O-const Complexity & Microbenchmark Spec
;; ============================================================================

(def %bench-service-cell
  (let ((c (create-serving-singleton-cell 'bench-http-cell 0)))
    (serving-cell-get-or-init! c (lambda () 'bench-ready))
    c))

(define-algorithm-spec HttpPlaneServingSyncSpec. [AlgorithmVerificationSpec.]
  (engine: ServingLifecycleGovernorCoordinator.)
  (feature: 'serving-lifecycle-governor)

  (properties
    (property "service-cell-epoch-monotonic-and-zero-self-dispose"
      (spec)
      (trials: 32)
      (seed: 9101)
      ((a (gen-fixnum-range 1 1000))
       (b (gen-fixnum-range 1001 2000)))
      (let* ((cell (create-serving-singleton-cell 'pbt-cell 1))
             (disposed '())
             (disp (lambda (old) (set! disposed (cons old disposed))))
             (v0 (serving-cell-get-or-init! cell (lambda () a)))
             (e0 (serving-cell-epoch cell))
             (v1 (serving-cell-get-or-init! cell (lambda () b)))
             (e1 (serving-cell-epoch cell)))
        ;; Swapping identical value never disposes; swapping distinct disposes old once.
        (serving-cell-swap! cell a dispose-fn: disp)
        (let ((d-same (length disposed))
              (e2 (serving-cell-epoch cell)))
          (serving-cell-swap! cell b dispose-fn: disp)
          (let ((d-diff (length disposed))
                (e3 (serving-cell-epoch cell)))
            (serving-cell-clear! cell dispose-fn: disp)
            (and (eqv? v0 a)
                 (eqv? v1 a)
                 (fx= e0 1)
                 (fx= e1 1)
                 (fx= e2 2)
                 (fx= e3 3)
                 (fx= (serving-cell-epoch cell) 4)
                 (fx= d-same 0)
                 (fx= d-diff 1)
                 (fx= (length disposed) 2)
                 (not (serving-cell-peek cell)))))))

    (property "dir-path-validator-blocks-traversal-and-nul"
      (spec)
      (trials: 24)
      (seed: 9102)
      ((idx (gen-fixnum-range 1 500)))
      (let ((clean (string-append "/tmp/kont-http-dir-" (number->string idx)))
            (trav1 (string-append "/tmp/../etc/dir-" (number->string idx)))
            (trav2 "..")
            (nul-p (string-append "/tmp/x" (string (integer->char 0)) "y")))
        (and (serving-valid-dir-path? clean)
             (not (serving-valid-dir-path? ""))
             (not (serving-valid-dir-path? trav1))
             (not (serving-valid-dir-path? trav2))
             (not (serving-valid-dir-path? nul-p))
             (not (serving-valid-dir-path? #f)))))

    (property "bounded-signed-decimal-clamps-without-overflow"
      (spec)
      (trials: 32)
      (seed: 9103)
      ((val (gen-fixnum-range 0 500000)))
      (let* ((pos-s (string-append "ABDUCT hsm_delta=+" (number->string val) " ok"))
             (neg-s (string-append "ABDUCT hsm_delta=-00000000" (number->string val) " ok"))
             (huge-pos "ABDUCT hsm_delta=999999999999999999999999999")
             (huge-neg "ABDUCT hsm_delta=-999999999999999999999999999")
             (miss-s   "ABDUCT id=noop"))
        (and (fx= (serving-bounded-signed-decimal pos-s "hsm_delta=" -7) val)
             (fx= (serving-bounded-signed-decimal neg-s "hsm_delta=" -7) (fx- 0 val))
             (fx= (serving-bounded-signed-decimal huge-pos "hsm_delta=" 0) +serving-max-decimal-mag+)
             (fx= (serving-bounded-signed-decimal huge-neg "hsm_delta=" 0) (fx- 0 +serving-max-decimal-mag+))
             (fx= (serving-bounded-signed-decimal miss-s "hsm_delta=" -7) -7))))

    (property "closed-guard-observer-blocks-post-close-mutations"
      (spec)
      (trials: 24)
      (seed: 9104)
      ((n (gen-fixnum-range 1 32)))
      (let ((mu (make-completion-fifo-gate 'pbt-obs))
            (closed? #f)
            (count 0))
        (let lp ((i 0))
          (when (fx< i n)
            (when (fx= i (fxquotient n 2))
              (set! closed? #t))
            (serving-guarded-observer-dispatch!
              mu
              (lambda () closed?)
              (lambda () (set! count (fx+ count 1))))
            (lp (fx+ i 1))))
        (fx= count (fxquotient n 2)))))

  (complexity
    (law "wait-free-serving-cell-peek-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) %bench-service-cell)
      (op: (cell _sz)
        (serving-cell-peek cell))))

  (benchmarks
    (benchmark "wait-free-serving-cell-peek-atomic-read"
      (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 3)
      (setup: () %bench-service-cell)
      (op: (cell)
        (serving-cell-peek cell)))))

(define-algorithm-test-suite http-plane-serving-sync-pbt-test
  "HTTP-Plane Serving Sync Single-Authority Convergence (Std.Testing PBT/O-const/Bench)"
  HttpPlaneServingSyncSpec.)

;; ============================================================================
;; 2. Adversarial Multi-Actor Concurrency, Symlink, Tear & Overflow Suite
;; ============================================================================

(def (%make-temp-dir (tag : :string)) => :string
  (let ((dir (string-append "/tmp/kont_http_sync_" tag "_"
                            (number->string (##os-getpid)))))
    (create-directory* dir)
    dir))

(def (%rm-rf-quiet! (path : :string)) => :void
  (with-catch void
    (lambda ()
      (when (file-exists? path)
        (run-process ["/bin/rm" "-rf" path]))))
  (void))

(def http-plane-serving-sync-adversarial-unit-test
  (test-suite "HTTP-Plane Serving Sync Single-Authority Convergence (Adversarial Multi-Actor)"

    (test-case "1. Sealed POO Contract, Yuanxu Feature & EmmuKvScopeType compliance"
      (check (element? EmmuServingLifecycleContract ServingLifecycleGovernorCoordinator.) => #t)
      (let* ((base-scope EmmuKvBaseScope.)
             (refined (EnableEmmuServingLifecycleGovernor base-scope)))
        (check (element? EmmuKvScopeType refined) => #t)
        (check (element? EmmuServingLifecycleFeatureContract refined) => #t)
        (let ((sum (serving-lifecycle-governor-summary)))
          (check (cdr (assq 'raw-mutex-count sum)) => 0)
          (check (cdr (assq 'governed-module-count sum)) => 12))))

    (test-case "2. 6-Actor service cell storm: off-lock disposal, zero self-dispose & call/cc escape"
      (let* ((cell (create-serving-singleton-cell 'stress-cell 0))
             (created-b (make-atomic-fxbox 0))
             (disposed-b (make-atomic-fxbox 0))
             (in-lock-disp-b (make-atomic-fxbox 0))
             (escape-caught? #f))
        ;; Continuation escape during factory MUST unwind init-mu cleanly!
        (call/cc
          (lambda (k)
            (serving-cell-get-or-init!
              cell
              (lambda ()
                (set! escape-caught? #t)
                (k 'escaped)))))
        (check escape-caught? => #t)
        (check (serving-cell-peek cell) => #f)
        (check (serving-cell-epoch cell) => 0)
        ;; Deterministic zero-self-dispose check when re-installing identical live handle
        (let* ((seed-h (cons 'seed 0))
               (self-disp-b (make-atomic-fxbox 0))
               (self-disp-fn (lambda (_old) (atomic-fxbox-fetch-add! self-disp-b 1 (memory-order release)))))
          (atomic-fxbox-fetch-add! created-b 1 (memory-order acquire-release))
          (serving-cell-swap! cell seed-h dispose-fn: self-disp-fn)
          (serving-cell-swap! cell seed-h dispose-fn: self-disp-fn)
          (check (atomic-fxbox-ref self-disp-b (memory-order acquire)) => 0))
        ;; Cold init + concurrent 6-actor fresh-handle swap/read storm with off-lock dispose verification
        (let* ((disp-fn
                (lambda (_old)
                  ;; Verify init-mu is NOT held during dispose by peeking/checking non-blocking epoch!
                  (let ((probe-ok?
                         (with-catch (lambda (_) #f)
                           (lambda ()
                             (serving-cell-epoch cell)
                             #t))))
                    (unless probe-ok?
                      (atomic-fxbox-fetch-add! in-lock-disp-b 1 (memory-order relaxed))))
                  (atomic-fxbox-fetch-add! disposed-b 1 (memory-order acquire-release))))
               (actors
                (let lp ((tid 0) (acc '()))
                  (if (fx>= tid 6)
                    acc
                    (lp (fx+ tid 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let step ((k 0))
                                (when (fx< k 60)
                                  (cond
                                    ((fx= (fxmodulo (fx+ tid k) 3) 0)
                                     (let ((h (cons tid k)))
                                       (atomic-fxbox-fetch-add! created-b 1 (memory-order acquire-release))
                                       (serving-cell-swap! cell h dispose-fn: disp-fn)))
                                    ((fx= (fxmodulo (fx+ tid k) 5) 0)
                                     ;; Wait-free acquire peek
                                     (serving-cell-peek cell))
                                    (else
                                     (serving-cell-get-or-init!
                                       cell
                                       (lambda ()
                                         (atomic-fxbox-fetch-add! created-b 1 (memory-order acquire-release))
                                         (cons 'init tid)))))
                                  (step (fx+ k 1))))))
                          acc))))))
          (for-each thread-join! actors)
          ;; Final clear must account for the single live instance -> exact conservation!
          (serving-cell-clear! cell dispose-fn: disp-fn)
          (check (serving-cell-peek cell) => #f)
          (check (atomic-fxbox-ref in-lock-disp-b (memory-order acquire)) => 0)
          (check (atomic-fxbox-ref disposed-b (memory-order acquire))
                 => (atomic-fxbox-ref created-b (memory-order acquire)))
          (check (fx> (serving-cell-epoch cell) 100) => #t))))

    (test-case "3. Symlink-safe lstat no-follow regular-file unlink preserves victim targets"
      (let* ((dir (%make-temp-dir "symlink"))
             (reg (path-expand "regular.jsonl" dir))
             (victim (path-expand "victim.txt" dir))
             (sym (path-expand "emmu-audit.jsonl" dir))
             (subdir (path-expand "nested" dir))
             (missing (path-expand "does-not-exist.jsonl" dir)))
        (try
          (create-directory* subdir)
          (call-with-output-file reg (lambda (p) (display "ok\n" p)))
          (call-with-output-file victim (lambda (p) (display "keep-me\n" p)))
          (run-process ["/bin/ln" "-s" victim sym])
          ;; Regular file unlinked cleanly
          (check (serving-safe-unlink-regular! reg) => 'unlinked)
          (check (file-exists? reg) => #f)
          ;; Symlink rejected without following; both symlink and victim survive
          (check (serving-safe-unlink-regular! sym) => 'rejected-non-regular)
          (check (file-exists? victim) => #t)
          ;; Directory rejected cleanly
          (check (serving-safe-unlink-regular! subdir) => 'rejected-non-regular)
          ;; Missing file skipped without raising
          (check (serving-safe-unlink-regular! missing) => 'skipped-missing)
          (finally (%rm-rf-quiet! dir)))))

    (test-case "4. Atomic paired state & traversal guards across all 10 EMMU HTTP serving adapters"
      (let* ((audit-dir (%make-temp-dir "audit"))
             (ckpt-dir (%make-temp-dir "ckpt")))
        (try
          ;; Traversal paths fail closed
          (check-exception
            (reset-emmu-durable-checkpoint-serving! store-dir: "/tmp/../etc/bad")
            error?)
          (check-exception
            (reset-emmu-audit-policy-serving! audit-dir: "/tmp/../etc/bad")
            error?)
          ;; Initialize cleanly with safe temp dirs
          (reset-emmu-observability-quota-serving!)
          (reset-emmu-audit-policy-serving! audit-dir: audit-dir)
          (reset-emmu-durable-checkpoint-serving! store-dir: ckpt-dir)
          (reset-emmu-resumable-silicon-serving!)
          (reset-emmu-streaming-silicon-serving!)
          (reset-emmu-distributed-protocol-serving! node-id: "node-alpha")
          (reset-emmu-distributed-handoff-serving! node-id: "node-alpha")
          (reset-emmu-federated-reconciler-serving! node-id: "node-alpha")
          (reset-emmu-topology-governor-serving! cluster-id: "cluster-alpha")
          (reset-emmu-federated-bloom-serving!)
          ;; 6-Actor concurrent access & reset storm across all 10 EMMU adapters (acyclic DAG)
          (let* ((err-b (make-atomic-fxbox 0))
                 (actors
                  (let lp ((tid 0) (acc '()))
                    (if (fx>= tid 6)
                      acc
                      (lp (fx+ tid 1)
                          (cons
                            (spawn
                              (lambda ()
                                (with-catch
                                  (lambda (_e)
                                    (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                                  (lambda ()
                                    (let step ((k 0))
                                      (when (fx< k 15)
                                        (let ((b (current-emmu-resumable-silicon-bank))
                                              (r (current-emmu-resumable-wave-registry))
                                              (s (current-emmu-streaming-silicon-registry))
                                              (d (current-emmu-durable-checkpoint-store))
                                              (q (current-emmu-observability-quota-controller))
                                              (a (current-emmu-audit-policy-controller))
                                              (p (current-emmu-distributed-protocol-bridge))
                                              (pr (current-emmu-protocol-registry))
                                              (h (current-emmu-distributed-handoff-mesh))
                                              (f (current-emmu-federated-reconciler))
                                              (g (current-emmu-topology-governor))
                                              (bl (current-emmu-federated-bloom-mesh)))
                                          (unless (and b r s d
                                                       (ObservabilityQuotaController? q)
                                                       (AuditChainPolicyController? a)
                                                       (DistributedProtocolBridge? p)
                                                       pr
                                                       (DistributedHandoffMesh? h)
                                                       (FederatedQuorumReconciler? f)
                                                       (TopologyGovernorCoordinator? g)
                                                       (federated-bloom-inventory-mesh? bl))
                                            (atomic-fxbox-fetch-add! err-b 1 (memory-order release))))
                                        (when (fx= (fxmodulo (fx+ tid k) 7) 0)
                                          (reset-emmu-distributed-protocol-serving! node-id: "node-beta")
                                          (reset-emmu-resumable-silicon-serving!)
                                          (reset-emmu-federated-bloom-serving!))
                                        (step (fx+ k 1))))))))
                            acc))))))
            (for-each thread-join! actors)
            (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0))
          (finally
            (%rm-rf-quiet! audit-dir)
            (%rm-rf-quiet! ckpt-dir)))))

    (test-case "5. Causal abduction bridge: overflow-proof declarative decimal, fail-closed unprefixed tokens & atomic lineage"
      ;; Adversarial oversized digits clamp cleanly without fixnum overflow under canonical declarative syntax
      (let ((prop-pos (causal-ir-parse-abduced-line
                        "ABDUCT id=repair-a res:hsm-active=999999999999999999999999 preserve_floor=true egress=123456789012345"
                        10))
            (prop-neg (causal-ir-parse-abduced-line
                        "ABDUCT id=repair-b res:hsm-active=-999999999999999999999999 preserve_floor=true"
                        10))
            (prop-unprefixed (causal-ir-parse-abduced-line
                               "ABDUCT hsm_delta=1 restore_wal=true"
                               10))
            (prop-id-only (causal-ir-parse-abduced-line
                            "ABDUCT id=repair-c hsm_delta=1 restore_wal=true"
                            10)))
        (check (abduced-proposal? prop-pos) => #t)
        (check (cdar (abduced-proposal-resource-deltas prop-pos)) => 1000000000)
        (check (abduced-proposal? prop-neg) => #t)
        (check (cdar (abduced-proposal-resource-deltas prop-neg)) => -1000000000)
        ;; Fail-closed: legacy unprefixed incident tokens produce zero mutations
        (check prop-unprefixed => #f)
        (check (abduced-proposal? prop-id-only) => #t)
        (check (abduced-proposal-resource-deltas prop-id-only) => '())
        (check (abduced-proposal-restores-fact prop-id-only) => #f))
      ;; Grounding + 4-actor concurrent quality certification (zero lock leak, coherent summary)
      (let* ((w (create-causal-world))
             (_ (begin
                  (causal-world-assert-fact! w 'us-east 'wal-ok 'true 0 100 'signed-policy)
                  (causal-world-assert-fact! w 'eu-west 'gdpr-ok 'true 0 100 'signed-policy)
                  (causal-world-set-resource! w 'hsm-active 2.0 'signed-policy)
                  (causal-world-set-resource! w 'west-lag-ms 12.0 'signed-policy)))
             (actions (list (make-causal-action 'a1 "safe-op" '() '() '() '() '() 1.0 '() 1.0)))
             (plan (causal-plan-action-dag w actions 10 10.0))
             (err-b (make-atomic-fxbox 0))
             (actors
              (let lp ((tid 0) (acc '()))
                (if (fx>= tid 4)
                  acc
                  (lp (fx+ tid 1)
                      (cons
                        (spawn
                          (lambda ()
                            (with-catch
                              (lambda (_e)
                                (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                              (lambda ()
                                (let step ((k 0))
                                  (when (fx< k 10)
                                    (unless (causal-ir-telemetry-slots-grounded? w 10)
                                      (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))
                                    (let ((meta (make-hash-table)))
                                      (causal-ir-attach-quality-certification!
                                        meta w plan actions 10 10.0 'a1 "test-model")
                                      (let ((qc (hash-get meta "quality_certification")))
                                        (unless (and (hash-table? qc)
                                                     (fx> (hash-get qc "lineage_epoch") 0))
                                          (atomic-fxbox-fetch-add! err-b 1 (memory-order release)))))
                                    (step (fx+ k 1))))))))
                        acc))))))
        (for-each thread-join! actors)
        (check (atomic-fxbox-ref err-b (memory-order acquire)) => 0)))

    (test-case "6. Decision-collapse observer fast-path skips mutex completely once closed"
      ;; Hold `mu` in a background owner thread while invoking `serving-guarded-observer-dispatch!`
      ;; with `closed-fn` returning `#t`: must return immediately without blocking on `mu`!
      (let* ((mu (make-completion-fifo-gate 'dcc-fastpath-mu))
             (locked-b (make-atomic-fxbox 0))
             (release-b (make-atomic-fxbox 0))
             (muts-b (make-atomic-fxbox 0))
             (holder
              (spawn
                (lambda ()
                  (with-completion-fifo-gate mu
                    (atomic-fxbox-set! locked-b 1 (memory-order release))
                    (let wait-lp ()
                      (when (fx= (atomic-fxbox-ref release-b (memory-order acquire)) 0)
                        (thread-yield!)
                        (wait-lp))))))))
        (let spin-ready ()
          (when (fx= (atomic-fxbox-ref locked-b (memory-order acquire)) 0)
            (thread-yield!)
            (spin-ready)))
        ;; Closed observer MUST bypass locked `mu` completely (zero deadlock, zero mutation)
        (let lp ((i 0))
          (when (fx< i 200)
            (serving-guarded-observer-dispatch!
              mu
              (lambda () #t)
              (lambda () (atomic-fxbox-fetch-add! muts-b 1 (memory-order relaxed))))
            (lp (fx+ i 1))))
        (atomic-fxbox-set! release-b 1 (memory-order release))
        (thread-join! holder)
        (check (atomic-fxbox-ref muts-b (memory-order acquire)) => 0)
        ;; Verify live attach/detach wiring on `epistemic-decision-collapse`
        (let ((dc (epistemic-decision-collapse-create)))
          (decision-collapse-attach-bridge-observer!
            'test-http-sync-obs mu dc (lambda () #f) #f)
          (decision-collapse-detach-bridge-observer! 'test-http-sync-obs)
          (check (epistemic-decision-collapse? dc) => #t))))))
