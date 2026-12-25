;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/evolution/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/evolution/types)

(include "conformance-funflow-runner.ss")

(def (%make-valid-scope-hash with-opt?)
  (let ((h (make-hash-table-eq))
        (fn (lambda _args 'ok)))
    (hash-put! h 'create-evolution-engine fn)
    (hash-put! h 'admissible-evolution-routes fn)
    (hash-put! h 'evolution-engine-epoch-snapshot fn)
    (hash-put! h 'evolution-engine-reset-worker! fn)
    (hash-put! h 'evolution-engine-admit! fn)
    (when with-opt?
      (hash-put! h 'reasoning-sync-governor (.o kind: 'governor)))
    h))

(.def (ReasoningEvolutionTypesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-evolution-types-safety"
  source-path:          "reasoning/evolution/types.ss"
  boundary-probe-id:    "reasoning-evolution-types-safety:bounds"
  concurrency-probe-id: "reasoning-evolution-types-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO type descriptors & O(1) 6-slot registry
    (cf-assert-true!  "types-sealed" (reasoning-evolution-types-sealed?))
    (cf-assert-eq!    "req-count"    +reasoning-evolution-required-slot-count+ 5)
    (for-each
      (lambda (s)
        (cf-assert-true! (string-append "known:" (symbol->string s))
                         (reasoning-evolution-slot-known? s))
        (cf-assert-true! (string-append "req:" (symbol->string s))
                         (reasoning-evolution-slot-required? s)))
      '(create-evolution-engine
        admissible-evolution-routes
        evolution-engine-epoch-snapshot
        evolution-engine-reset-worker!
        evolution-engine-admit!))
    (cf-assert-true!  "opt-known"   (reasoning-evolution-slot-known? 'reasoning-sync-governor))
    (cf-assert-false! "opt-not-req" (reasoning-evolution-slot-required? 'reasoning-sync-governor))
    (cf-assert-false! "bogus-known" (reasoning-evolution-slot-known? 'extra-slot))
    (cf-assert-false! "str-known"   (reasoning-evolution-slot-known? "create-evolution-engine"))
    (cf-assert-false! "bogus-req"   (reasoning-evolution-slot-required? 'extra-slot))

    ;; 2. POO type `.element?` predicates
    (cf-assert-true!  "hash-elem-t" ((.@ ReasoningEvolutionHashType .element?) (make-hash-table)))
    (cf-assert-false! "hash-elem-f" ((.@ ReasoningEvolutionHashType .element?) 42))
    (cf-assert-false! "eng-elem-f"  ((.@ ReasoningEvolutionEngineType .element?) 42))

    ;; 3. Fail-closed sealed scope-hash validation
    (cf-assert-true!  "scope-5-ok"  (reasoning-evolution-scope-hash-valid? (%make-valid-scope-hash #f)))
    (cf-assert-true!  "scope-6-ok"  (reasoning-evolution-scope-hash-valid? (%make-valid-scope-hash #t)))
    (cf-assert-false! "scope-nonh"  (reasoning-evolution-scope-hash-valid? '(not a hash)))
    (let ((h-miss (%make-valid-scope-hash #f)))
      (hash-remove! h-miss 'evolution-engine-admit!)
      (cf-assert-false! "scope-miss" (reasoning-evolution-scope-hash-valid? h-miss)))
    (let ((h-badfn (%make-valid-scope-hash #f)))
      (hash-put! h-badfn 'create-evolution-engine 'not-a-proc)
      (cf-assert-false! "scope-badfn" (reasoning-evolution-scope-hash-valid? h-badfn)))
    (let ((h-badopt (%make-valid-scope-hash #f)))
      (hash-put! h-badopt 'reasoning-sync-governor 'not-an-object)
      (cf-assert-false! "scope-badopt" (reasoning-evolution-scope-hash-valid? h-badopt)))
    (let ((h-extra (%make-valid-scope-hash #f)))
      (hash-put! h-extra 'rogue-slot (lambda () #t))
      (cf-assert-false! "scope-extra" (reasoning-evolution-scope-hash-valid? h-extra))))

  concurrency-worker!:
  (lambda (_tid)
    (let ((h-ok (%make-valid-scope-hash #t))
          (h-bad (%make-valid-scope-hash #f)))
      (hash-put! h-bad 'rogue 1)
      (let lp ((i 0))
        (when (fx< i 200)
          (cf-assert-true!  "p8-sealed" (reasoning-evolution-types-sealed?))
          (cf-assert-true!  "p8-ok"     (reasoning-evolution-scope-hash-valid? h-ok))
          (cf-assert-false! "p8-bad"    (reasoning-evolution-scope-hash-valid? h-bad))
          (lp (fx+ i 1))))))

  trace-step-check!:
  (lambda (st idx)
    (let ((rc    (hash-ref st "requiredSlotCount" 0))
          (tc    (hash-ref st "totalSlotCount" 0))
          (bad?  (hash-ref st "missingOrExtraSlotAdmitted" #f))
          (seal? (hash-ref st "typesSealed" #f))
          (uns?  (hash-ref st "unsafeObserved" #f)))
      (unless (and (fx= rc 5) (fx= tc 6) (not bad?) seal? (not uns?))
        (error (string-append "reasoning-evolution-types invariant violated at step "
                              (number->string idx)))))))

(def (main . args)
  (conformance-funflow-main! ReasoningEvolutionTypesSafetySpec. args))
