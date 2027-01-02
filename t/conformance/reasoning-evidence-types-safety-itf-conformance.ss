;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evidence/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .call)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/evidence/types)

(include "conformance-funflow-runner.ss")

(.def (ReasoningEvidenceTypesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evidence-types-safety"
  source-path:          "reasoning/evidence/types.ss"
  boundary-probe-id:    "reasoning-evidence-types-safety:bounds"
  concurrency-probe-id: "reasoning-evidence-types-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Zero-alloc fail-closed dependency-key validator
    (cf-assert-true!  "dep-str-ok"   (evidence-dep-key-valid? "fact-1"))
    (cf-assert-false! "dep-str-emp"  (evidence-dep-key-valid? ""))
    (cf-assert-true!  "dep-fx-0"     (evidence-dep-key-valid? 0))
    (cf-assert-true!  "dep-fx-pos"   (evidence-dep-key-valid? 42))
    (cf-assert-false! "dep-fx-neg"   (evidence-dep-key-valid? -1))
    (cf-assert-true!  "dep-big-pos"  (evidence-dep-key-valid? #x10000000000000000))
    (cf-assert-false! "dep-big-neg"  (evidence-dep-key-valid? (- #x10000000000000000)))
    (cf-assert-false! "dep-inexact"  (evidence-dep-key-valid? 1.0))
    (cf-assert-false! "dep-false"    (evidence-dep-key-valid? #f))
    (cf-assert-false! "dep-sym"      (evidence-dep-key-valid? 'fact))

    ;; 2. Zero-alloc payload & maybe-fact-store validators
    (let ((ht (make-hash-table)))
      (cf-assert-true!  "pay-false"  (evidence-payload-valid? #f))
      (cf-assert-true!  "pay-str"    (evidence-payload-valid? "sealed-payload"))
      (cf-assert-true!  "pay-hash"   (evidence-payload-valid? ht))
      (cf-assert-false! "pay-int"    (evidence-payload-valid? 123))
      (cf-assert-false! "pay-sym"    (evidence-payload-valid? 'bad))
      (cf-assert-true!  "mfs-false"  (evidence-maybe-fact-store? #f))
      (cf-assert-false! "mfs-bad"    (evidence-maybe-fact-store? "not-a-store")))

    ;; 3. O(1) sealed scope method LUT (all 7 methods + negatives)
    (let ((expected '(make-producer-digest
                      producer-digest-equal?
                      create-evidence-store
                      evidence-store-count
                      evidence-store-seal!
                      admissible-causal-tiers
                      evidence-store-execute-or-bypass!)))
      (cf-assert-eq! "slot-count-7" (length expected) 7)
      (for-each (lambda (s) (cf-assert-true! "slot-known" (evidence-scope-slot-known? s)))
                expected)
      (cf-assert-false! "slot-unknown" (evidence-scope-slot-known? 'unsafe-bypass!))
      (cf-assert-false! "slot-non-sym" (evidence-scope-slot-known? "make-producer-digest")))

    ;; 4. Sealed POO scope contract + live element checks on all 9 materialized POO types
    (cf-assert-true!  "scope-sealed-ok"   (evidence-scope-contract-sealed? EvidenceScopeType))
    (cf-assert-false! "scope-unsealed-1"  (evidence-scope-contract-sealed? EvidenceHashType))
    (cf-assert-false! "scope-unsealed-2"  (evidence-scope-contract-sealed? #f))
    (cf-assert-false! "scope-fake-id"     (evidence-scope-contract-sealed? (.o sealed: #t identity: 'wrong/scope)))
    (cf-assert-false! "scope-fake-seal"   (evidence-scope-contract-sealed? (.o sealed: #f identity: 'runtime-evidence/scope)))

    (let ((dig (make-producer-digest 1 2 3 4))
          (st  (create-evidence-store))
          (ht  (make-hash-table)))
      (cf-assert-true!  "poo-dig-ok"  (.call ProducerDigestType .element? dig))
      (cf-assert-false! "poo-dig-bad" (.call ProducerDigestType .element? 42))
      (cf-assert-true!  "poo-st-ok"   (.call EvidenceStoreType .element? st))
      (cf-assert-false! "poo-st-bad"  (.call EvidenceStoreType .element? #f))
      (cf-assert-true!  "poo-ht-ok"   (.call EvidenceHashType .element? ht))
      (cf-assert-false! "poo-ht-bad"  (.call EvidenceHashType .element? "no"))
      (cf-assert-true!  "poo-pay-ok"  (.call EvidencePayloadType .element? #f))
      (cf-assert-true!  "poo-dep-ok"  (.call EvidenceDepKeyType .element? "k"))
      (cf-assert-true!  "poo-cb-ok"   (.call DecodeCallbackType .element? (lambda (x) x)))
      (cf-assert-false! "poo-cb-bad"  (.call DecodeCallbackType .element? 7))
      (cf-assert-true!  "poo-mfs-ok"  (.call MaybeRuntimeFactStoreType .element? #f))
      (cf-assert-false! "poo-rfs-bad" (.call RuntimeFactStoreType .element? #f))))

  state-check!:
  (lambda (st _idx)
    (let* ((slots (cf-jint  (cf-jref st "slotCount")))
           (seal? (cf-jbool (cf-jref st "scopeSealed")))
           (dep?  (cf-jbool (cf-jref st "depKeyValid")))
           (pay?  (cf-jbool (cf-jref st "payloadValid")))
           (sl?   (cf-jbool (cf-jref st "slotKnown")))
           (uo    (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-eq!    "st-slots"     slots 7)
      (cf-assert-true!  "st-sealed"    (and seal? (evidence-scope-contract-sealed? EvidenceScopeType)))
      (cf-assert-true!  "st-dep"       (and dep? (evidence-dep-key-valid? "dep-k")))
      (cf-assert-true!  "st-pay"       (and pay? (evidence-payload-valid? "pay-v")))
      (cf-assert-true!  "st-slot"      (and sl? (evidence-scope-slot-known? 'evidence-store-seal!)))))

  concurrency-step!:
  (lambda (wid it)
    (cf-assert-true!  "w-sealed" (evidence-scope-contract-sealed? EvidenceScopeType))
    (cf-assert-true!  "w-dep"    (evidence-dep-key-valid? (fx+ wid it)))
    (cf-assert-false! "w-emp"    (evidence-dep-key-valid? ""))
    (cf-assert-true!  "w-slot"   (evidence-scope-slot-known? 'admissible-causal-tiers))
    (cf-assert-true!  "w-poo"    (.call EvidencePayloadType .element? "ok")))

  attack-check!:
  (lambda (_final-st _doc)
    (cf-assert-false! "atk-empty-dep"  (evidence-dep-key-valid? ""))
    (cf-assert-false! "atk-neg-dep"    (evidence-dep-key-valid? -7))
    (cf-assert-false! "atk-bad-pay"    (evidence-payload-valid? 999))
    (cf-assert-false! "atk-unk-slot"   (evidence-scope-slot-known? 'bypass-seal!))
    (cf-assert-false! "atk-unsealed"   (evidence-scope-contract-sealed? (.o sealed: #f identity: 'runtime-evidence/scope)))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvidenceTypesSafetySpec. args))
