;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO type contract for Interface-Mounted Declarative Functional
;;; Formal Verification FunFlow (`Proofs.Funflow`, ADR-0045).
;;;
;;; Every Proof Unit `interface.ss` may mount a pure functional `funflow:`
;;; export validated by `FormalProofFunflowType`, binding:
;;;   - `identity`:     atomic proof unit symbol (e.g. `'radix-ttl-lru-eviction`)
;;;   - `scope-paths`:  exact list of governed implementation paths
;;;   - `quint-spec`, `quint-adversarial`, `quint-invariant`
;;;   - `lean-suites`:  list of zero-import Lean 4 proof paths
;;;   - `cbmc-harnesses`: list of CBMC C11/PSO harness paths
;;;   - `effect-class`: `PureCAS.` (strictly pure, CAS-addressable)
;;;   - `matches-paths?`: pure predicate `(changed-paths -> bool)`
;;;   - `node-specs`:   pure function `(-> list-of-atomic-node-specs)`

(import (only-in :clan/poo/object .cc .get .slot? object?)
        (only-in :clan/poo/type define-type Type. Record))

(export FormalProofFunflowType
        FormalFunflowContractScopeType
        make-formal-proof-scope-type)

(def (string-list? xs)
  (and (list? xs)
       (let lp ((rest xs))
         (cond
          ((null? rest) #t)
          ((string? (car rest)) (lp (cdr rest)))
          (else #f)))))

(define-type (FormalProofFunflowType @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (.slot? v 'identity)
                    (symbol? (.get v identity))
                    (.slot? v 'scope-paths)
                    (string-list? (.get v scope-paths))
                    (.slot? v 'lean-suites)
                    (string-list? (.get v lean-suites))
                    (.slot? v 'cbmc-harnesses)
                    (string-list? (.get v cbmc-harnesses))
                    (.slot? v 'effect-class)
                    (.slot? v 'matches-paths?)
                    (procedure? (.get v matches-paths?))
                    (.slot? v 'node-specs)
                    (procedure? (.get v node-specs)))))

;; Build a sealed Yuanxu `scope-contract` requiring BOTH the proof descriptor
;; AND its declarative functional `funflow` object under `core.exports`.
(def (make-formal-proof-scope-type scope-id descriptor-type)
  (.cc (Record descriptor: [descriptor-type]
               funflow: [FormalProofFunflowType])
       identity: scope-id
       sealed: #t))

(define-type (FormalTypeObjectType @ Type.)
  .element?: (lambda (v) (and (object? v) (.slot? v '.element?))))

(define-type (FormalProcedureType @ Type.)
  .element?: procedure?)

(define-type FormalFunflowContractScopeType
  (.cc (Record FormalProofFunflowType: [FormalTypeObjectType]
               make-formal-proof-scope-type: [FormalProcedureType]
               make-formal-proof-funflow: [FormalProcedureType]
               formal-funflow-matches-paths?: [FormalProcedureType]
               formal-funflow-compose-dag: [FormalProcedureType])
       identity: 'formal-contract/scope
       sealed: #t))
