;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Yuanxu POO scope contract for `Runtime.evidence` (zero `Any`).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List Or Exactly)
        (only-in :clan/poo/number Integer)
        (only-in "../temporal-causality/store.ss" fact-store?)
        (only-in "store.ss" producer-digest? evidence-store?))

(export ProducerDigestType
        EvidenceStoreType
        RuntimeFactStoreType
        MaybeRuntimeFactStoreType
        EvidenceHashType
        EvidencePayloadType
        EvidenceDepKeyType
        DecodeCallbackType
        EvidenceScopeType)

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
               make-live-evidence-store:
               [(.cc Function. inputs: [] outputs: [EvidenceStoreType])]
               evidence-store-count:
               [(.cc Function. inputs: [EvidenceStoreType] outputs: [Integer])]
               evidence-store-seal!:
               [(.cc Function.
                     inputs: [EvidenceStoreType Integer ProducerDigestType Integer Integer (List EvidenceDepKeyType) Bool Bool Bool Integer EvidencePayloadType]
                     outputs: [EvidenceHashType])]
               admissible-causal-tiers:
               [(.cc Function. inputs: [Bool Bool Bool Bool Bool Bool Bool] outputs: [(List Symbol)])]
               route-causal-query:
               [(.cc Function. inputs: [EvidenceHashType MaybeRuntimeFactStoreType] outputs: [EvidenceHashType])]
               calibrate-context-graph-evidence:
               [(.cc Function. inputs: [EvidenceHashType] outputs: [EvidenceHashType])]
               evidence-store-execute-or-bypass!:
               [(.cc Function.
                     inputs: [EvidenceStoreType RuntimeFactStoreType EvidenceHashType String Integer DecodeCallbackType]
                     outputs: [EvidenceHashType])])
       identity: 'runtime-evidence/scope
       sealed: #t))
