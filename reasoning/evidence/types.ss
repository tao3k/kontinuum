;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Yuanxu POO scope contract for `Reasoning.evidence` (zero `Any`).
(import (only-in :clan/poo/object .cc .@ .has? object? force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List Or Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/store fact-store?)
        (only-in "store.ss" producer-digest? evidence-store?))

(export ProducerDigestType
        EvidenceStoreType
        RuntimeFactStoreType
        MaybeRuntimeFactStoreType
        EvidenceHashType
        EvidencePayloadType
        EvidenceDepKeyType
        DecodeCallbackType
        EvidenceScopeType
        evidence-dep-key-valid?
        evidence-payload-valid?
        evidence-maybe-fact-store?
        evidence-scope-slot-known?
        evidence-scope-contract-sealed?)

;; Zero-allocation direct predicates bypassing POO `Or` closure dispatch on hot paths.
(def (evidence-dep-key-valid? v) => :boolean
  (cond
   ((string? v) (fx> (string-length v) 0))
   ((fixnum? v) (fx>= v 0))
   ((and (exact-integer? v) (>= v 0)) #t)
   (else #f)))

(def (evidence-payload-valid? v) => :boolean
  (if (or (eq? v #f) (string? v) (hash-table? v)) #t #f))

(def (evidence-maybe-fact-store? v) => :boolean
  (if (or (eq? v #f) (fact-store? v)) #t #f))

;; Load-time immutable O(1) `eq?` set of all 7 sealed `EvidenceScopeType` methods.
(def +evidence-scope-required-slots+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'make-producer-digest               #t)
    (hash-put! ht 'producer-digest-equal?             #t)
    (hash-put! ht 'create-evidence-store              #t)
    (hash-put! ht 'evidence-store-count               #t)
    (hash-put! ht 'evidence-store-seal!               #t)
    (hash-put! ht 'admissible-causal-tiers            #t)
    (hash-put! ht 'evidence-store-execute-or-bypass!  #t)
    ht))

(def (evidence-scope-slot-known? sym) => :boolean
  (if (and (symbol? sym) (hash-get +evidence-scope-required-slots+ sym)) #t #f))

(define-type (ProducerDigestType @ Type.)
  .element?: producer-digest?)

(define-type (EvidenceStoreType @ Type.)
  .element?: evidence-store?)

(define-type (RuntimeFactStoreType @ Type.)
  .element?: fact-store?)

(define-type MaybeRuntimeFactStoreType
  (Or RuntimeFactStoreType (Exactly #f)))

(define-type (EvidenceHashType @ Type.)
  .element?: hash-table?)

(define-type EvidencePayloadType
  (Or String EvidenceHashType (Exactly #f)))

(define-type EvidenceDepKeyType
  (Or String Integer))

(define-type (DecodeCallbackType @ Type.)
  .element?: procedure?)

(define-type EvidenceScopeType
  (.cc (Record make-producer-digest:
               [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [ProducerDigestType])]
               producer-digest-equal?:
               [(.cc Function. inputs: [ProducerDigestType ProducerDigestType] outputs: [Bool])]
               create-evidence-store:
               [(.cc Function. inputs: [] outputs: [EvidenceStoreType])]
               evidence-store-count:
               [(.cc Function. inputs: [EvidenceStoreType] outputs: [Integer])]
               evidence-store-seal!:
               [(.cc Function.
                     inputs: [EvidenceStoreType Integer ProducerDigestType Integer Integer (List EvidenceDepKeyType) Bool Bool Bool Integer EvidencePayloadType]
                     outputs: [EvidenceHashType])]
               admissible-causal-tiers:
               [(.cc Function. inputs: [Bool Bool Bool Bool Bool Bool Bool] outputs: [(List Symbol)])]
               evidence-store-execute-or-bypass!:
               [(.cc Function.
                     inputs: [EvidenceStoreType RuntimeFactStoreType EvidenceHashType String Integer DecodeCallbackType]
                     outputs: [EvidenceHashType])])
       identity: 'runtime-evidence/scope
       sealed: #t))

;; Eagerly materialize all 9 POO contract types at load time for lock-free multicore reads.
(for-each force-object
          (list ProducerDigestType
                EvidenceStoreType
                RuntimeFactStoreType
                MaybeRuntimeFactStoreType
                EvidenceHashType
                EvidencePayloadType
                EvidenceDepKeyType
                DecodeCallbackType
                EvidenceScopeType))

(def (evidence-scope-contract-sealed? scope-type) => :boolean
  (if (and (object? scope-type)
           (.has? scope-type sealed)
           (eq? (.@ scope-type sealed) #t)
           (.has? scope-type identity)
           (eq? (.@ scope-type identity) 'runtime-evidence/scope))
    #t
    #f))
