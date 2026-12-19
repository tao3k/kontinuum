;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Yuanxu POO scope contract for `Runtime.temporal-causality` (zero `Any`).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List Or Exactly)
        (only-in :clan/poo/number Integer Real)
        (only-in "store.ss" fact-store? fact-entry?))

(export FactStoreType
        FactEntryType
        MaybeFactEntryType
        HashTableType
        MaybeRealType
        MaybeStringType
        MaybeIntegerType
        DepKeyType
        TemporalEventRecordType
        WriteCommitResultType
        TemporalCausalityScopeType)

(define-type (FactStoreType @ Type.)
  .element?: fact-store?)

(define-type (FactEntryType @ Type.)
  .element?: fact-entry?)

(define-type MaybeFactEntryType
  (Or FactEntryType (Exactly #f)))

(define-type (HashTableType @ Type.)
  .element?: hash-table?)

(define-type MaybeRealType
  (Or Real (Exactly #f)))

(define-type MaybeStringType
  (Or String (Exactly #f)))

(define-type MaybeIntegerType
  (Or Integer (Exactly #f)))

(define-type DepKeyType
  (Or String Integer))

(define-type (TemporalEventRecordType @ Type.)
  .element?: (lambda (v) (or (vector? v) (hash-table? v))))

(define-type (WriteCommitResultType @ Type.)
  .element?: (lambda (v) (and (pair? v) (boolean? (car v)) (hash-table? (cdr v)))))

(define-type (VoidResultType @ Type.)
  .element?: void?)

(define-type TemporalCausalityScopeType
  (.cc (Record make-live-fact-store:
               [(.cc Function. inputs: [] outputs: [FactStoreType])]
               fact-store-upsert!:
               [(.cc Function.
                     inputs: [FactStoreType String Bool MaybeRealType MaybeStringType MaybeIntegerType MaybeIntegerType]
                     outputs: [HashTableType])]
               fact-store-get:
               [(.cc Function. inputs: [FactStoreType String] outputs: [MaybeFactEntryType])]
               fact-store-cone-dirty?:
               [(.cc Function.
                     inputs: [FactStoreType (List DepKeyType) Integer Integer Integer Integer]
                     outputs: [Bool])]
               temporal-cone-dirty?:
               [(.cc Function.
                     inputs: [(List DepKeyType) Integer Integer Integer Integer (List TemporalEventRecordType)]
                     outputs: [Bool])]
               event-invalidates-since?:
               [(.cc Function.
                     inputs: [Integer Integer Integer Integer Integer Integer]
                     outputs: [Bool])]
               fact-store-commit-write!:
               [(.cc Function.
                     inputs: [FactStoreType String String MaybeStringType String MaybeStringType]
                     outputs: [WriteCommitResultType])]
               fact-store-reset!:
               [(.cc Function. inputs: [FactStoreType Bool] outputs: [VoidResultType])])
       identity: 'runtime-temporal-causality/scope
       sealed: #t))
