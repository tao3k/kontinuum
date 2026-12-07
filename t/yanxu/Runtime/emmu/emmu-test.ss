;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Owner Qualification Test for independent `Runtime.emmu` DI Module (ADR-0097):
;;; Verifies `(emmu +super-warp +strat-gdn +pipeline)` explicit feature composition.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)

(export emmu-test)

(def emmu-test
  (test-suite "Runtime.emmu Explicit DI Module & Features (+super-warp +strat-gdn +pipeline)"

    (test-case "Runtime.emmu exposes core tier tags and all 3 EMMU features"
      (let ((em (.get Runtime emmu)))
        (check (object? em) => #t)
        (check ((.get em substrate-has-emmu-fused-pipeline?)) => #t)
        (check ((.get em substrate-has-emmu-fp16-kv-2d?)) => #t)
        (check ((.get em substrate-has-emmu-int8-i8mm-kv?)) => #t)
        (check ((.get em substrate-has-emmu-mixed-kv-1024x?)) => #t)
        (check ((.get em substrate-has-emmu-tier-migrate-overlap?)) => #t)
        (check ((.get em substrate-has-emmu-merkle-hybrid?)) => #t)
        (check ((.get em substrate-has-emmu-spec-tree-i8mm-gdn?)) => #t)
        (check ((.get em substrate-has-emmu-metal-async-ffn?)) => #t)
        (for-each
          (lambda (feat)
            (let ((fobj (.ref em feat)))
              (check (object? fobj) => #t)
              (check (.ref fobj 'feature) => feat)))
          '(super-warp
            strat-gdn
            pipeline
            half-precision-kv
            int-matmul-kv
            mixed-kv-tier
            async-overlap
            merkle-hybrid
            spec-tree-verify
            metal-async-ffn
            batched-tree-emmu
            superwave-unify
            vpt-megawave-live
            tiered-pyramid-ring
            convergence-zerospill-wave
            unified-end-to-end-wave
            adaptive-serving-wave
            graded-sparse-serving
            ctx-governed-wave
            escape-residency-wave
            resumable-silicon-bank
            streaming-silicon-fabric
            durable-streaming-checkpoint
            graceful-drain-checkpoint
            observability-quota-drain
            audit-chain-policy-reload
            distributed-protocol-bridge
            distributed-handoff-mesh
            cluster-quorum-failover
            federated-quorum-reconciler
            manifest-converged-topology
            federated-bloom-inventory
            scheme-pure-boundary))))

    (test-case "Runtime.emmu +pipeline compiles fused Plane-A->Plane-B and dual-engine overlap plans"
      (let* ((em    (.get Runtime emmu))
             (ep    (.get em pipeline))
             (rdoms (make-u32vector 4 77))
             (fp    ((.get ep compile-emmu-fused-pipeline-plan)
                     4 16 2 32 32 128 77 rdoms 2 2 0.25))
             (op    ((.get ep compile-emmu-dual-engine-overlap-plan)
                     77 77 77 10 10 1 2 450 520)))
        (check (not (not fp)) => #t)
        (check (not (not op)) => #t)))))
