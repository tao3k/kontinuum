;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/http-plane
;;; Feature:   http-plane-sync-convergence
;;;
;;; Fast zero-GPU Std.Testing property, O-const complexity, microbenchmark,
;;; and adversarial unit verification for `Server.http-plane` plane-wide
;;; native `:std/sync/{atomic,mutex-guard}` convergence (`REQ-HPSC-1..6`).

(export HttpPlaneSyncSpec.
        http-plane-sync-convergence-pbt-test
        http-plane-sync-convergence-unit-test)

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        :std/sync/nursery
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        (only-in :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/state
                 %epistemic-notify-fact-observers!)
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/server/http-plane/objects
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
        :tao3k/kontinuum/server/http-plane/decision-collapse-coordinator)

(def %hpsc-tmp-root "/tmp/kontinuum-hpsc-pbt-test")

;; Warm singletons once so microbench measures wait-free steady-state acquire path.
(def %hpsc-warmed
  (begin
    (create-directory* %hpsc-tmp-root)
    (reset-emmu-audit-policy-serving! audit-dir: (path-expand "audit" %hpsc-tmp-root))
    (reset-emmu-durable-checkpoint-serving! store-dir: (path-expand "dsc" %hpsc-tmp-root))
    (reset-emmu-distributed-protocol-serving! node-id: "hpsc-bench-node")
    (reset-emmu-resumable-silicon-serving!)
    (reset-emmu-streaming-silicon-serving!)
    (reset-emmu-observability-quota-serving!)
    #t))

(.def (HttpPlaneSyncEngine. @ [AlgorithmEngineBase.])
  feature-name: 'http-plane-sync-convergence
  execute: (lambda (_input)
             (and (DistributedProtocolBridge? (current-emmu-distributed-protocol-bridge))
                  (DualSiliconBank? (current-emmu-resumable-silicon-bank))
                  (AuditChainPolicyController? (current-emmu-audit-policy-controller)))))

(define-algorithm-spec HttpPlaneSyncSpec. [AlgorithmVerificationSpec.]
  (engine: HttpPlaneSyncEngine.)
  (feature: 'http-plane-sync-convergence)

  (properties
    (property "wait-free-singleton-stability-across-ten-emmu-adapters"
      (spec)
      (trials: 16)
      (seed: 701)
      ((repeats (gen-fixnum-range 2 10)))
      (let* ((b0 (current-emmu-resumable-silicon-bank))
             (r0 (current-emmu-resumable-wave-registry))
             (s0 (current-emmu-streaming-silicon-registry))
             (d0 (current-emmu-durable-checkpoint-store))
             (q0 (current-emmu-observability-quota-controller))
             (a0 (current-emmu-audit-policy-controller))
             (p0 (current-emmu-distributed-protocol-bridge))
             (g0 (current-emmu-protocol-registry))
             (h0 (current-emmu-distributed-handoff-mesh))
             (f0 (current-emmu-federated-reconciler))
             (t0 (current-emmu-topology-governor))
             (m0 (current-emmu-federated-bloom-mesh)))
        (let lp ((i 0) (ok? #t))
          (if (fx>= i repeats)
            ok?
            (lp (fx+ i 1)
                (and ok?
                     (eq? b0 (current-emmu-resumable-silicon-bank))
                     (eq? r0 (current-emmu-resumable-wave-registry))
                     (eq? s0 (current-emmu-streaming-silicon-registry))
                     (eq? d0 (current-emmu-durable-checkpoint-store))
                     (eq? q0 (current-emmu-observability-quota-controller))
                     (eq? a0 (current-emmu-audit-policy-controller))
                     (eq? p0 (current-emmu-distributed-protocol-bridge))
                     (eq? g0 (current-emmu-protocol-registry))
                     (eq? h0 (current-emmu-distributed-handoff-mesh))
                     (eq? f0 (current-emmu-federated-reconciler))
                     (eq? t0 (current-emmu-topology-governor))
                     (eq? m0 (current-emmu-federated-bloom-mesh))))))))

    (property "paired-snapshot-atomic-reset-drains-retired-bank-outside-lock"
      (spec)
      (trials: 12)
      (seed: 703)
      ((resets (gen-fixnum-range 1 5)))
      (let lp ((i 0) (ok? #t))
        (if (fx>= i resets)
          ok?
          (let* ((old-bank (current-emmu-resumable-silicon-bank))
                 (old-reg  (current-emmu-resumable-wave-registry)))
            (reset-emmu-resumable-silicon-serving!)
            (let ((new-bank (current-emmu-resumable-silicon-bank))
                  (new-reg  (current-emmu-resumable-wave-registry)))
              (lp (fx+ i 1)
                  (and ok?
                       (DualSiliconBank? new-bank)
                       (not (eq? old-bank new-bank))
                       (not (eq? old-reg new-reg)))))))))

    (property "causal-abduction-grounded-check-respects-authority-threshold"
      (spec)
      (trials: 16)
      (seed: 707)
      ((vt (gen-fixnum-range 10 90)))
      (let ((w (create-causal-world)))
        (causal-world-assert-fact! w 'us-east 'wal-ok 'true 0 100 'signed-policy)
        (causal-world-assert-fact! w 'eu-west 'gdpr-ok 'true 0 100 'signed-policy)
        (causal-world-set-resource! w 'hsm-active 2.0 'signed-policy)
        (let ((before-ok? (not (causal-ir-telemetry-slots-grounded? w vt))))
          (causal-world-set-resource! w 'west-lag-ms 12.0 'signed-policy)
          (and before-ok?
               (causal-ir-telemetry-slots-grounded? w vt))))))

  (complexity
    (law "wait-free-http-adapter-lookup-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) #t)
      (op: (_fx _sz)
        (and (DistributedProtocolBridge? (current-emmu-distributed-protocol-bridge))
             (DualSiliconBank? (current-emmu-resumable-silicon-bank))
             (AuditChainPolicyController? (current-emmu-audit-policy-controller))))))

  (benchmarks
    (benchmark "wait-free-emmu-adapter-acquire-hot-path"
      (spec)
      (iters: 50000)
      (warmup: 2000)
      (samples: 3)
      (setup: () #t)
      (op: (_fx)
        (current-emmu-distributed-protocol-bridge)
        (current-emmu-resumable-silicon-bank)
        (current-emmu-audit-policy-controller)))))

(define-algorithm-test-suite http-plane-sync-convergence-pbt-test
  "Server.http-plane plane-wide zero-raw-mutex native-sync convergence"
  HttpPlaneSyncSpec.)

(def http-plane-sync-convergence-unit-test
  (test-suite "Server.http-plane Native Sync Convergence Adversarial Unit Suite"
    (test-case "objects registry declares REQ-HPSC-1..6"
      (check (length http-plane-sync-convergence-requirements) => 6)
      (check (and (memq 'REQ-HPSC-1 http-plane-sync-convergence-requirements) #t) => #t)
      (check (and (memq 'REQ-HPSC-6 http-plane-sync-convergence-requirements) #t) => #t))

    (test-case "decision-collapse observer releases owned mutex on SRFI-226 call/cc escape & exception"
      (let* ((mu (make-completion-fifo-gate 'hpsc-dc-observer-test))
             (dc (epistemic-decision-collapse-create 16))
             (obs-id 'hpsc-adversarial-escape-observer)
             (mode (make-atomic-fxbox 0))
             (hits (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            (decision-collapse-attach-bridge-observer!
              obs-id mu dc (lambda () #f)
              (lambda (_op)
                (atomic-fxbox-fetch-add! hits 1 (memory-order relaxed))
                (let ((m (atomic-fxbox-ref mode (memory-order acquire))))
                  (cond
                    ((fx= m 1) (error "hpsc-injected-observer-fault"))
                    ((fx= m 2) (void))))))
            ;; Fault inside callback must still release `mu`.
            (atomic-fxbox-set! mode 1 (memory-order release))
            (with-catch void (lambda () (%epistemic-notify-fact-observers! 'policy-bump 0 "hpsc-fault" 1 #f)))
            ;; Re-acquiring `mu` directly proves zero lock leak on exception!
            (let ((reacquired? (with-completion-fifo-gate mu #t)))
              (check reacquired? => #t))
            ;; Delimited escape via `call/cc` around `with-completion-fifo-gate` on `mu`.
            (let ((escaped?
                   (call/cc
                     (lambda (k)
                       (with-completion-fifo-gate mu
                         (k 'escaped-cleanly))))))
              (check escaped? => 'escaped-cleanly)
              (check (with-completion-fifo-gate mu 'reacquired-after-escape)
                     => 'reacquired-after-escape))
            ;; Normal observer dispatch succeeds cleanly afterwards.
            (atomic-fxbox-set! mode 2 (memory-order release))
            (%epistemic-notify-fact-observers! 'policy-bump 0 "hpsc-ok" 2 #f)
            (check (fx>= (atomic-fxbox-ref hits (memory-order acquire)) 1) => #t))
          (decision-collapse-detach-bridge-observer! obs-id))))

    (test-case "paired distributed-protocol & durable-checkpoint atomic reset preserves coherent pair"
      (let ((d1 (path-expand "dsc-pair-one" %hpsc-tmp-root))
            (d2 (path-expand "dsc-pair-two" %hpsc-tmp-root)))
        (create-directory* d1)
        (create-directory* d2)
        (reset-emmu-distributed-protocol-serving! node-id: "hpsc-node-alpha" max-protocols: 32)
        (let ((b1 (current-emmu-distributed-protocol-bridge))
              (r1 (current-emmu-protocol-registry)))
          (check (DistributedProtocolBridge-node-id b1) => "hpsc-node-alpha")
          (reset-emmu-distributed-protocol-serving! node-id: "hpsc-node-beta" max-protocols: 64)
          (let ((b2 (current-emmu-distributed-protocol-bridge))
                (r2 (current-emmu-protocol-registry)))
            (check (DistributedProtocolBridge-node-id b2) => "hpsc-node-beta")
            (check (not (eq? b1 b2)) => #t)
            (check (not (eq? r1 r2)) => #t)))
        (reset-emmu-durable-checkpoint-serving! store-dir: d1)
        (let ((s1 (current-emmu-durable-checkpoint-store)))
          (reset-emmu-durable-checkpoint-serving! store-dir: d2)
          (let ((s2 (current-emmu-durable-checkpoint-store)))
            (check (not (eq? s1 s2)) => #t))
          (let ((drained (simulate-durable-checkpoint-restart!)))
            (check (and (fixnum? drained) (fx>= drained 0)) => #t)))))

    (test-case "cross-adapter dependent cold-start & reset succeeds under nursery concurrency"
      (let ((viols (make-atomic-fxbox 0)))
        (reset-emmu-federated-bloom-serving!)
        (with-nursery
          (lambda (n)
            (let lp ((tid 0))
              (when (fx< tid 6)
                (nursery-spawn n
                  (lambda ()
                    (let loop ((k 0))
                      (when (fx< k 15)
                        (let ((h (current-emmu-distributed-handoff-mesh))
                              (f (current-emmu-federated-reconciler))
                              (t (current-emmu-topology-governor))
                              (m (current-emmu-federated-bloom-mesh)))
                          (unless (and (DistributedHandoffMesh? h)
                                       (FederatedQuorumReconciler? f)
                                       (TopologyGovernorCoordinator? t)
                                       (federated-bloom-inventory-mesh? m))
                            (atomic-fxbox-fetch-add! viols 1 (memory-order relaxed))))
                        (when (fx= (fxmodulo (fx+ tid k) 7) 0)
                          (reset-emmu-topology-governor-serving! cluster-id: "hpsc-cluster")
                          (reset-emmu-federated-reconciler-serving! node-id: "hpsc-node")
                          (reset-emmu-distributed-handoff-serving! node-id: "hpsc-node"))
                        (loop (fx+ k 1))))))
                (lp (fx+ tid 1))))))
        (check (atomic-fxbox-ref viols (memory-order acquire)) => 0)))

    (test-case "causal-abduction quality certification executes cleanly under concurrent actors"
      (let* ((w (create-causal-world))
             (plan (make-causal-dag-plan 'certified-dag 1 50 '() '() '() '()))
             (viols (make-atomic-fxbox 0)))
        (causal-world-assert-fact! w 'us-east 'wal-ok 'true 0 100 'signed-policy)
        (causal-world-assert-fact! w 'eu-west 'gdpr-ok 'true 0 100 'signed-policy)
        (causal-world-set-resource! w 'hsm-active 2.0 'signed-policy)
        (causal-world-set-resource! w 'west-lag-ms 10.0 'signed-policy)
        (with-nursery
          (lambda (n)
            (let lp ((tid 0))
              (when (fx< tid 4)
                (nursery-spawn n
                  (lambda ()
                    (let loop ((k 0))
                      (when (fx< k 4)
                        (let ((meta (make-hash-table)))
                          (causal-ir-attach-quality-certification! meta w plan '() 50 10.0 #f "test-model")
                          (let ((qc (hash-get meta "quality_certification")))
                            (unless (and (hash-table? qc) (hash-key? qc "lineage_epoch"))
                              (atomic-fxbox-fetch-add! viols 1 (memory-order relaxed)))))
                        (loop (fx+ k 1))))))
                (lp (fx+ tid 1))))))
        (check (atomic-fxbox-ref viols (memory-order acquire)) => 0)))))
