;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF Conformance, Attack Replay, Boundary & 8-Thread Concurrency
;;; Oracle for `std/codec/types.ss`
;;; (Target: `staged-codec-plan-and-slot-contract-safety`).

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/codec/types)

(include "itf-harness.ss")

(def (itf-not-unsafe v msg) (when (eq? v #t) (error msg)))
(def (itf-assert-eq a b msg) (unless (equal? a b) (error msg a b)))
(def (itf-assert-true v msg) (unless v (error msg v)))
(def (itf-assert-false v msg) (when v (error msg v)))
(def (itf-rejects-error? thunk) (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))
(def (jstr obj key) (let ((v (jref obj key))) (if (string? v) v "")))

(def (verify-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (verify-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (itf-assert-true (pair? states) "trace must have at least one state")
        (for-each
          (lambda (st)
            (let ((vc (jint (jref st "validatedCount")))
                  (rj (jint (jref st "rejectedCount")))
                  (nh (jint (jref st "lastHoleCount")))
                  (ns (jint (jref st "lastSliceCount")))
                  (un (jref st "unsafePlan")))
              (itf-not-unsafe un "unsafePlan must remain false")
              (itf-assert-true (>= vc 1) "validatedCount >= 1")
              (itf-assert-true (>= rj 0) "rejectedCount >= 0")
              (itf-assert-true (>= nh 0) "lastHoleCount >= 0")
              (itf-assert-eq ns (+ nh 1) "lastSliceCount == lastHoleCount + 1")))
          states)))))

(def (run-boundary-tests!)
  ;; 1. Slot kind symbol <-> code bijections + fail-closed unknown
  (itf-assert-eq (slot-kind-symbol->code 'str) +SLOT-KIND-STR+ "str=0")
  (itf-assert-eq (slot-kind-symbol->code ':str) +SLOT-KIND-STR+ ":str=0")
  (itf-assert-eq (slot-kind-symbol->code 'fx) +SLOT-KIND-FX+ "fx=1")
  (itf-assert-eq (slot-kind-symbol->code ':fx) +SLOT-KIND-FX+ ":fx=1")
  (itf-assert-eq (slot-kind-symbol->code 'bool) +SLOT-KIND-BOOL+ "bool=2")
  (itf-assert-eq (slot-kind-symbol->code ':bool) +SLOT-KIND-BOOL+ ":bool=2")
  (itf-assert-true (itf-rejects-error? (lambda () (slot-kind-symbol->code 'float))) "unsupported kind errors")
  (itf-assert-eq (slot-kind-code->symbol +SLOT-KIND-STR+) 'str "0->str")
  (itf-assert-eq (slot-kind-code->symbol +SLOT-KIND-FX+) 'fx "1->fx")
  (itf-assert-eq (slot-kind-code->symbol +SLOT-KIND-BOOL+) 'bool "2->bool")
  (itf-assert-eq (slot-kind-code->symbol 99) 'unknown "99->unknown")

  ;; 2. Non-empty codec symbols, WireFormatSymbol, SlotSpecListType, U8VectorType
  (let ((empty-sym (string->symbol "")))
    (itf-assert-true (nonempty-codec-symbol? 'sse-chunk) "non-empty sym")
    (itf-assert-false (nonempty-codec-symbol? empty-sym) "empty sym rejected")
    (itf-assert-false (nonempty-codec-symbol? "str") "non-sym rejected")
    (itf-assert-true (element? NonDefaultCodecSymbol 'sse-chunk) "valid codec id")
    (itf-assert-false (element? NonDefaultCodecSymbol 'unspecified-codec) "default codec rejected")
    (itf-assert-false (element? NonDefaultCodecSymbol empty-sym) "empty codec id rejected")
    (itf-assert-true (element? WireFormatSymbol 'json) "json wire format")
    (itf-assert-true (element? WireFormatSymbol 'sse) "sse wire format")
    (itf-assert-false (element? WireFormatSymbol 'xml) "xml rejected")
    (itf-assert-true (element? U8VectorType (u8vector 1 2 3)) "u8vector valid")
    (itf-assert-false (element? U8VectorType '#(1 2 3)) "vector not u8vector")
    (itf-assert-true (element? SlotSpecListType '((id . str) (tok . :fx) (ok . bool))) "valid slot specs")
    (itf-assert-false (element? SlotSpecListType '((id . str) (id . fx))) "dup slot rejected")
    (itf-assert-false (element? SlotSpecListType (list (cons empty-sym 'str))) "empty slot name rejected")
    (itf-assert-false (element? SlotSpecListType '((id . float))) "bad slot kind rejected")
    (itf-assert-false (element? SlotSpecListType '(not-a-pair)) "non-pair slot rejected"))

  ;; 3. StagedJsonPlanType structural invariants
  (let* ((s0 (u8vector 123 34 105 100 34 58))  ;; 6 bytes
         (s1 (u8vector 44 34 110 34 58))       ;; 5 bytes
         (s2 (u8vector 44 34 111 107 34 58))   ;; 6 bytes
         (s3 (u8vector 125))                   ;; 1 byte -> sum = 18
         (good-sse (make-staged-json-plan
                     'openai-sse 'sse
                     (vector s0 s1 s2 s3)
                     (s64vector 0 1 2)
                     (s64vector 0 1 2)
                     '(id n ok)
                     '(str fx bool)
                     18))
         (good-0 (make-staged-json-plan
                   'static-json 'json
                   (vector (u8vector 123 125))
                   (s64vector)
                   (s64vector)
                   '() '() 2))
         (empty-sym (string->symbol "")))
    (itf-assert-true (staged-json-plan-valid? good-sse) "3-hole sse plan valid")
    (itf-assert-true (element? StagedJsonPlanType good-sse) "StagedJsonPlanType accepts valid 3-hole")
    (itf-assert-true (element? StagedJsonPlanType good-0) "0-hole json plan valid")
    (itf-assert-false (staged-json-plan-valid? 'not-a-plan) "non-struct rejected")
    ;; Malformed plans
    (for-each
      (lambda (bad-plan)
        (itf-assert-false (staged-json-plan-valid? bad-plan) "malformed plan rejected directly")
        (itf-assert-false (element? StagedJsonPlanType bad-plan) "malformed plan rejected by type"))
      (list
        (make-staged-json-plan 'unspecified-codec 'json (vector s0) (s64vector) (s64vector) '() '() 6)
        (make-staged-json-plan empty-sym 'json (vector s0) (s64vector) (s64vector) '() '() 6)
        (make-staged-json-plan 'c 'xml (vector s0) (s64vector) (s64vector) '() '() 6)
        ;; slices != holes + 1
        (make-staged-json-plan 'c 'json (vector s0 s1) (s64vector 0 1) (s64vector 0 1) '(a b) '(str fx) 11)
        ;; hole idxs vs kinds length mismatch
        (make-staged-json-plan 'c 'json (vector s0 s1 s2) (s64vector 0 1) (s64vector 0) '(a b) '(str fx) 17)
        ;; non-u8vector slice
        (make-staged-json-plan 'c 'json (vector "not-u8") (s64vector) (s64vector) '() '() 0)
        ;; OOB hole index
        (make-staged-json-plan 'c 'json (vector s0 s1) (s64vector 2) (s64vector 0) '(a) '(str) 11)
        (make-staged-json-plan 'c 'json (vector s0 s1) (s64vector -1) (s64vector 0) '(a) '(str) 11)
        ;; hole kind code disagrees with declared slot kind
        (make-staged-json-plan 'c 'json (vector s0 s1) (s64vector 0) (s64vector 1) '(a) '(str) 11)
        ;; duplicate / empty slot name / invalid slot kind
        (make-staged-json-plan 'c 'json (vector s0 s1) (s64vector 0) (s64vector 0) '(a a) '(str str) 11)
        (make-staged-json-plan 'c 'json (vector s0 s1) (s64vector 0) (s64vector 0) (list empty-sym) '(str) 11)
        (make-staged-json-plan 'c 'json (vector s0 s1) (s64vector 0) (s64vector 0) '(a) '(:str) 11)
        ;; min-bytes mismatch / negative
        (make-staged-json-plan 'c 'json (vector s0 s1) (s64vector 0) (s64vector 0) '(a) '(str) 99)
        (make-staged-json-plan 'c 'json (vector s0) (s64vector) (s64vector) '() '() -1))))

  (emit-refute-probe! "boundary" "staged-codec-plan-and-slot-contract-safety:slot-kinds-nonempty-ids-and-plan-structure"))

(def (run-concurrency-tests!)
  (let* ((n-threads 8)
         (s0 (u8vector 123 34))
         (s1 (u8vector 34 125))
         (threads
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid n-threads)
              (reverse acc)
              (let ((th (spawn
                          (lambda ()
                            (let ilp ((k 0))
                              (when (fx< k 20)
                                (let* ((ok-p (make-staged-json-plan 'c-ok 'json (vector s0 s1)
                                                                    (s64vector 0) (s64vector 0) '(a) '(str) 4))
                                       (bad-p (make-staged-json-plan 'c-bad 'json (vector s0)
                                                                     (s64vector 0) (s64vector 0) '(a) '(str) 2)))
                                  (unless (and (element? StagedJsonPlanType ok-p)
                                               (not (element? StagedJsonPlanType bad-p))
                                               (eq? (slot-kind-code->symbol (slot-kind-symbol->code 'fx)) 'fx))
                                    (error "concurrent staged codec contract check failed" tid k)))
                                (ilp (fx+ k 1))))
                            #t))))
                (lp (fx+ tid 1) (cons th acc)))))))
    (for-each (lambda (th) (itf-assert-true (thread-join! th) "worker succeeded")) threads))
  (emit-refute-probe! "concurrency" "staged-codec-plan-and-slot-contract-safety:concurrent-8thread-plan-and-slot-validation-storm"))

(def (verify-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (final-st (jref (car (reverse steps)) "state"))
         (un (jref final-st "unsafePlan")))
    (itf-assert-true (eq? un #t) "attack trace final state must mark unsafePlan=true")
    (let ((forged (make-staged-json-plan (string->symbol "") 'json
                                         (vector (u8vector 1) (u8vector 2))
                                         (s64vector 0 5) (s64vector 0 1)
                                         '(a b) '(str fx) 2)))
      (itf-assert-false (element? StagedJsonPlanType forged) "attack forged plan rejected"))
    (emit-refute-probe! "backward-refute" "staged-codec-plan-and-slot-contract-safety:attack:empty-codec-id-slice-mismatch-or-oob-hole-bypass")
    (displayln "[ATTACK-REJECTED] staged-codec-plan-and-slot-contract-safety")
    (exit 1)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (verify-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each verify-trace! (cdr args))
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK staged-codec-plan-and-slot-contract-safety"))
   ((pair? args)
    (verify-trace! (car args))
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK staged-codec-plan-and-slot-contract-safety"))
   (else
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK staged-codec-plan-and-slot-contract-safety"))))
