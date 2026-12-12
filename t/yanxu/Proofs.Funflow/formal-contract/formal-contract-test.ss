;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .get .ref .o)
        (only-in :clan/poo/type Symbol)
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag PureCAS.)
        :tao3k/kontinuum/init)
(export formal-contract-test)

(def formal-contract-test
  (test-suite "Proofs.Funflow Interface-Mounted Declarative Functional FunFlow Contract (ADR-0045)"

    (test-case "Proofs.Funflow formal-contract seals scope-contract and rejects missing funflow"
      (let* ((fc (.get Proofs.Funflow formal-contract))
             (ff-type (.get fc FormalProofFunflowType))
             (mk-scope (.get fc make-formal-proof-scope-type))
             (mk-ff (.get fc make-formal-proof-funflow))
             (ff (mk-ff identity: 'demo-proof
                        scope-paths: '("csrc/core/scheduler.c")
                        quint-spec: "dev/proofs/quint/radix-ttl-lru-eviction/radix_ttl_lru_eviction.qnt"
                        lean-suites: '("dev/proofs/lean/RadixTtlLruAndFp8GcdPrefixSafety.lean")
                        cbmc-harnesses: '("dev/proofs/cbmc/radix-ttl-lru-c11/harness.c"))))
        (check ((.ref ff-type '.element?) ff) => #t)
        (check ((.ref ff-type '.element?) (.o identity: 'broken)) => #f)
        (let ((scope-t (mk-scope 'demo/scope Symbol)))
          (check ((.ref scope-t '.element?) (.o descriptor: 'ok funflow: ff)) => #t)
          ;; Missing `funflow:` export MUST be rejected by sealed scope-contract!
          (check ((.ref scope-t '.element?) (.o descriptor: 'ok)) => #f))))

    (test-case "4 pilot Proof Interfaces mount PureCAS. funflow and compose a Tarjan-valid FunFlow DAG"
      (let* ((fc (.get Proofs.Funflow formal-contract))
             (compose-dag (.get fc formal-funflow-compose-dag))
             (ff-radix (.get (.get Proofs.Quint radix-ttl-lru-eviction) funflow))
             (ff-tier  (.get (.get Proofs.Quint kv-tier-dram-hbm-aba) funflow))
             (ff-pool  (.get (.get Proofs.Quint fanout-persistent-worker-pool) funflow))
             (ff-prep  (.get (.get Proofs.Quint fanout-concurrent-prep-and-arena-spec) funflow))
             (all-ffs  (list ff-radix ff-tier ff-pool ff-prep))
             (dag1     (compose-dag all-ffs 8))
             (dag2     (compose-dag all-ffs 8)))
        (for-each
         (lambda (ff)
           (check (eq? (.get ff effect-class) PureCAS.) => #t)
           (check (> (length ((.get ff node-specs))) 0) => #t))
         all-ffs)
        ;; Exact atomic path-to-unit routing
        (check ((.get ff-radix matches-paths?) '("csrc/core/scheduler.c")) => #t)
        (check ((.get ff-radix matches-paths?) '("csrc/core/arena_dram.c")) => #f)
        (check ((.get ff-tier  matches-paths?) '("csrc/core/arena_dram.c")) => #t)
        (check ((.get ff-pool  matches-paths?) '("runtime/concurrency/features/actor-worker-pool/pool.ss")) => #t)
        (check ((.get ff-prep  matches-paths?) '("csrc/core/lineage_pool.c")) => #t)
        ;; Deterministic DAG digest across pure invocations (4+4+4+6 = 18 atomic nodes)
        (check (= (length (.ref dag1 'topological-order)) 18) => #t)
        (check (string=? (.ref dag1 'dag-digest) (.ref dag2 'dag-digest)) => #t)))

    (test-case "ADR-0045 PBT: Interface FunFlow scope matcher monotonicity & DAG digest determinism (40 cases)"
      (let* ((fc (.get Proofs.Funflow formal-contract))
             (compose-dag (.get fc formal-funflow-compose-dag))
             (ff-radix (.get (.get Proofs.Quint radix-ttl-lru-eviction) funflow))
             (ff-tier  (.get (.get Proofs.Quint kv-tier-dram-hbm-aba) funflow))
             (ff-pool  (.get (.get Proofs.Quint fanout-persistent-worker-pool) funflow))
             (ff-prep  (.get (.get Proofs.Quint fanout-concurrent-prep-and-arena-spec) funflow))
             (units    (vector ff-radix ff-tier ff-pool ff-prep))
             (paths    (vector "csrc/core/scheduler.c"
                               "csrc/core/arena_dram.c"
                               "runtime/concurrency/features/actor-worker-pool/pool.ss"
                               "csrc/core/lineage_pool.c"
                               "models/oracles/core-oracles.ss"
                               "README.org"
                               "dev/proofs/cbmc/radix-ttl-lru-c11/harness.c"))
             (gen-ff
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 3)  ;; unit idx A
                      (gen.generator-integer-range 0 3)  ;; unit idx B
                      (gen.generator-integer-range 0 6)  ;; path idx 1
                      (gen.generator-integer-range 0 6)))) ;; path idx 2
             (spec-ff
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-ff
                (lambda (tup)
                  (let* ((uA (vector-ref units (list-ref tup 0)))
                         (uB (vector-ref units (list-ref tup 1)))
                         (p1 (vector-ref paths (list-ref tup 2)))
                         (p2 (vector-ref paths (list-ref tup 3)))
                         (m1 ((.get uA matches-paths?) (list p1)))
                         (m2 ((.get uA matches-paths?) (list p2)))
                         (m12 ((.get uA matches-paths?) (list p1 p2)))
                         ;; Monotonicity + disjunction law: matches({p1,p2}) <=> matches({p1}) \/ matches({p2})
                         (mono-ok (eq? m12 (or m1 m2)))
                         ;; DAG composition determinism & deduplication when uA == uB
                         (d1 (compose-dag (list uA uB) 4))
                         (d2 (compose-dag (list uA uB) 4))
                         (det-ok (string=? (.ref d1 'dag-digest) (.ref d2 'dag-digest)))
                         (dedup-ok (if (eq? uA uB)
                                     (= (length (.ref d1 'topological-order))
                                        (length ((.get uA node-specs))))
                                     (= (length (.ref d1 'topological-order))
                                        (+ (length ((.get uA node-specs)))
                                           (length ((.get uB node-specs))))))))
                    (and mono-ok det-ok dedup-ok)))
                spec-ff
                name: 'interface-funflow-scope-monotonicity-and-dag-determinism
                cases: 40 seed: 20260453)))
        (require-passed rep)))))
