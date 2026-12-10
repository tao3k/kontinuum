;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Fixture Runner for Kontinuum Adversarial Closure Suites.
;;; Loads `t/integration/server/fixtures/adversarial-closure/suite.ss` as native
;;; Scheme data, verifies every fixture's formal-proof and case-file bindings on
;;; disk, and executes either all registered fixtures or a single fixture selected
;;; via the `KONTINUUM_FIXTURE` environment variable.

(import :std/test
        (only-in :std/test/base test-suite! test-result-ok?)
        ./fixtures/adversarial-closure/cases/residency-borrow-headroom-epoch-lease
        ./fixtures/adversarial-closure/cases/tenant-revocation-packstore-lineage-pool
        ./fixtures/adversarial-closure/cases/mcone-coalescing-continuation-strata-admission
        ./fixtures/adversarial-closure/cases/lazy-overclock-governance-short-circuit
        ./fixtures/adversarial-closure/cases/graceful-drain-quorum-rollback-epistemic-guard
        ./fixtures/adversarial-closure/cases/bitemporal-evidence-lineage-audit-mesh-quota
        ./fixtures/adversarial-closure/cases/causal-ir-think-mcone-proof-serving-span
        ./fixtures/adversarial-closure/cases/federated-evolution-capacity-champion-wire-gossip
        ./fixtures/adversarial-closure/cases/single-machine-dual-track-residency
        ./fixtures/adversarial-closure/cases/lazy-expert-hot-reload-and-single-active-switch
        ./fixtures/adversarial-closure/cases/residency-low-memory-substrate
        ./fixtures/adversarial-closure/cases/mixed-precision-moe-and-cross-plane-arbitrage
        ./fixtures/adversarial-closure/cases/hybrid-offload-bitplane-and-hadamard-subbit
        ./fixtures/adversarial-closure/cases/live-hotpath-low-memory-closure
        ./fixtures/adversarial-closure/cases/active-dram-fabric
        ./fixtures/adversarial-closure/cases/compositional-shadow-dram
        ./fixtures/adversarial-closure/cases/metal-shadow-anchor-convergence
        ./fixtures/adversarial-closure/cases/dual-track-serving-closure
        ./fixtures/adversarial-closure/cases/serving-convergence-closure
        ./fixtures/adversarial-closure/cases/post-bandwidth-zero-legacy
        ./fixtures/adversarial-closure/cases/wave-horizon-zero-legacy
        ./fixtures/adversarial-closure/cases/dispatch-residency-zero-legacy
        ./fixtures/adversarial-closure/cases/slice-residency-zero-legacy
        ./fixtures/adversarial-closure/cases/vm-residency-zero-legacy
        ./fixtures/adversarial-closure/cases/fabric-residency-zero-legacy
        ./fixtures/adversarial-closure/cases/mesh-residency-governor
        ./fixtures/adversarial-closure/cases/execution-residency-governor)

(export adversarial-closure-suite-test)

(def +fixture-manifest-path+
  "t/integration/server/fixtures/adversarial-closure/suite.ss")

(def +fixture-suite-registry+
  (list
    (cons 'residency-borrow-headroom-epoch-lease-test
          residency-borrow-headroom-epoch-lease-test)
    (cons 'tenant-revocation-packstore-lineage-pool-test
          tenant-revocation-packstore-lineage-pool-test)
    (cons 'mcone-coalescing-continuation-strata-admission-test
          mcone-coalescing-continuation-strata-admission-test)
    (cons 'lazy-overclock-governance-short-circuit-test
          lazy-overclock-governance-short-circuit-test)
    (cons 'graceful-drain-quorum-rollback-epistemic-guard-test
          graceful-drain-quorum-rollback-epistemic-guard-test)
    (cons 'bitemporal-evidence-lineage-audit-mesh-quota-test
          bitemporal-evidence-lineage-audit-mesh-quota-test)
    (cons 'causal-ir-think-mcone-proof-serving-span-test
          causal-ir-think-mcone-proof-serving-span-test)
    (cons 'federated-evolution-capacity-champion-wire-gossip-test
          federated-evolution-capacity-champion-wire-gossip-test)
    (cons 'single-machine-dual-track-residency-test
          single-machine-dual-track-residency-test)
    (cons 'lazy-expert-hot-reload-and-single-active-switch-test
          lazy-expert-hot-reload-and-single-active-switch-test)
    (cons 'residency-low-memory-substrate-test
          residency-low-memory-substrate-test)
    (cons 'mixed-precision-moe-and-cross-plane-arbitrage-test
          mixed-precision-moe-and-cross-plane-arbitrage-test)
    (cons 'hybrid-offload-bitplane-and-hadamard-subbit-test
          hybrid-offload-bitplane-and-hadamard-subbit-test)
    (cons 'live-hotpath-low-memory-closure-test
          live-hotpath-low-memory-closure-test)
    (cons 'active-dram-fabric-test
          active-dram-fabric-test)
    (cons 'compositional-shadow-dram-test
          compositional-shadow-dram-test)
    (cons 'metal-shadow-anchor-convergence-test
          metal-shadow-anchor-convergence-test)
    (cons 'dual-track-serving-closure-test
          dual-track-serving-closure-test)
    (cons 'serving-convergence-closure-test
          serving-convergence-closure-test)
    (cons 'post-bandwidth-zero-legacy-test
          post-bandwidth-zero-legacy-test)
    (cons 'wave-horizon-zero-legacy-test
          wave-horizon-zero-legacy-test)
    (cons 'dispatch-residency-zero-legacy-test
          dispatch-residency-zero-legacy-test)
    (cons 'slice-residency-zero-legacy-test
          slice-residency-zero-legacy-test)
    (cons 'vm-residency-zero-legacy-test
          vm-residency-zero-legacy-test)
    (cons 'fabric-residency-zero-legacy-test
          fabric-residency-zero-legacy-test)
    (cons 'mesh-residency-governor-test
          mesh-residency-governor-test)
    (cons 'execution-residency-governor-test
          execution-residency-governor-test)))

(def (%field-ref fields key)
  (let ((entry (assq key fields)))
    (and (pair? entry) (pair? (cdr entry)) (cadr entry))))

(def (%read-fixture-manifest path)
  (let ((form (call-with-input-file path read)))
    (unless (and (pair? form) (eq? (car form) 'adversarial-fixture-suite))
      (error "invalid adversarial-fixture-suite manifest" path form))
    (let ((fixtures-clause (assq 'fixtures (cddr form))))
      (unless (pair? fixtures-clause)
        (error "manifest missing (fixtures ...) clause" path))
      (cdr fixtures-clause))))

(def (%selected-fixture? id)
  (let ((wanted (getenv "KONTINUUM_FIXTURE" #f)))
    (or (not wanted)
        (string=? wanted "")
        (string=? wanted id))))

(def adversarial-closure-suite-test
  (test-suite "Kontinuum Declarative Adversarial Closure Fixture Suite"
    (test-case "Manifest schema, formal proof links, and registered fixture execution"
      (let ((entries (%read-fixture-manifest +fixture-manifest-path+))
            (executed 0))
        (check (> (length entries) 0) => #t)
        (for-each
          (lambda (entry)
            (check (and (pair? entry) (eq? (car entry) 'fixture)) => #t)
            (let* ((id     (cadr entry))
                   (fields (cddr entry))
                   (req    (%field-ref fields 'requirement))
                   (lean   (%field-ref fields 'lean-proof))
                   (quint  (%field-ref fields 'quint-spec))
                   (cfile  (%field-ref fields 'case-file))
                   (esym   (%field-ref fields 'suite-export))
                   (reg    (assq esym +fixture-suite-registry+)))
              (check (string? id) => #t)
              (check (string? req) => #t)
              (check (file-exists? lean) => #t)
              (check (file-exists? quint) => #t)
              (check (file-exists? cfile) => #t)
              (check (pair? reg) => #t)
              (when (%selected-fixture? id)
                (check (test-result-ok? (test-suite! (cdr reg))) => #t)
                (set! executed (fx+ executed 1)))))
          entries)
        (check (> executed 0) => #t)))))
