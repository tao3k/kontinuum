;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `scenarios/concurrency-verification/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/scenarios/concurrency-verification/types)

(include "conformance-funflow-runner.ss")

(def %p8-valid-an (make-actor-nursery-report 8 16 8 1 #t #t 0 #t))
(def %p8-valid-ca (make-control-atomic-report 4 1 3 #t #t 3 6 0 #t))
(def %p8-valid-bp (make-barrier-precheck-report #t #f 'preserves-live))

(.def (ScenariosConcurrencyVerificationTypesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "scenarios-concurrency-verification-types-safety"
  source-path:          "scenarios/concurrency-verification/types.ss"
  boundary-probe-id:    "scenarios-concurrency-verification-types-safety:bounds"
  concurrency-probe-id: "scenarios-concurrency-verification-types-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state & O(1) verdict LUT
    (cf-assert-true!  "sealed" (concurrency-verification-types-sealed?))
    (cf-assert-true!  "v-pl"   (barrier-precheck-verdict-valid? 'preserves-live))
    (cf-assert-true!  "v-bb"   (barrier-precheck-verdict-valid? 'burned-before-barrier-check))
    (cf-assert-true!  "v-ps"   (barrier-precheck-verdict-valid? 'portable-skip))
    (cf-assert-false! "v-bad"  (barrier-precheck-verdict-valid? 'bogus))
    (cf-assert-false! "v-str"  (barrier-precheck-verdict-valid? "preserves-live"))

    ;; 2. ActorNurseryReportType structural invariants + leak-lie rejection
    (let ((ok0 (make-actor-nursery-report 4 8 4 0 #t #t 0 #t))
          (ok1 (make-actor-nursery-report 4 8 4 0 #t #t 2 #f))
          (lie1 (make-actor-nursery-report 4 8 4 0 #t #t 1 #t))
          (lie2 (make-actor-nursery-report 4 8 4 0 #t #t 0 #f))
          (neg1 (make-actor-nursery-report -1 8 4 0 #t #t 0 #t))
          (neg2 (make-actor-nursery-report 4 -1 4 0 #t #t 0 #t))
          (neg3 (make-actor-nursery-report 4 8 -1 0 #t #t 0 #t))
          (neg4 (make-actor-nursery-report 4 8 4 -1 #t #t 0 #t))
          (neg5 (make-actor-nursery-report 4 8 4 0 #t #t -1 #f)))
      (cf-assert-true!  "an-ok0"   (element? ActorNurseryReportType ok0))
      (cf-assert-true!  "an-ok1"   (element? ActorNurseryReportType ok1))
      (cf-assert-true!  "an-ver"   (verify-concurrency-verification-report! ok0))
      (cf-assert-false! "an-lie1"  (element? ActorNurseryReportType lie1))
      (cf-assert-false! "an-lie2"  (element? ActorNurseryReportType lie2))
      (cf-assert-false! "an-neg1"  (actor-nursery-report-valid? neg1))
      (cf-assert-false! "an-neg2"  (actor-nursery-report-valid? neg2))
      (cf-assert-false! "an-neg3"  (actor-nursery-report-valid? neg3))
      (cf-assert-false! "an-neg4"  (actor-nursery-report-valid? neg4))
      (cf-assert-false! "an-neg5"  (actor-nursery-report-valid? neg5))
      (cf-assert-false! "an-non"   (actor-nursery-report-valid? 'bad))
      (cf-assert-true!  "an-err"   (cf-rejects-error? (lambda () (verify-concurrency-verification-report! lie1)))))

    ;; 3. ControlAtomicReportType: linear oneshot (winners <= 1), conservation (w + rej = c), leak-lie rejection
    (let ((ok1 (make-control-atomic-report 4 1 3 #t #t 3 6 0 #t))
          (ok0 (make-control-atomic-report 4 0 4 #t #t 0 0 1 #f))
          (w2  (make-control-atomic-report 4 2 2 #t #t 3 6 0 #t))
          (mis (make-control-atomic-report 4 1 2 #t #t 3 6 0 #t))
          (lie (make-control-atomic-report 4 1 3 #t #t 3 6 1 #t))
          (ng1 (make-control-atomic-report -1 0 -1 #t #t 0 0 0 #t))
          (ng2 (make-control-atomic-report 4 -1 5 #t #t 0 0 0 #t))
          (ng3 (make-control-atomic-report 4 1 -1 #t #t 0 0 0 #t))
          (ng4 (make-control-atomic-report 4 1 3 #t #t -1 0 0 #t))
          (ng5 (make-control-atomic-report 4 1 3 #t #t 0 -1 0 #t))
          (ng6 (make-control-atomic-report 4 1 3 #t #t 0 0 -1 #f)))
      (cf-assert-true!  "ca-ok1"   (element? ControlAtomicReportType ok1))
      (cf-assert-true!  "ca-ok0"   (element? ControlAtomicReportType ok0))
      (cf-assert-true!  "ca-ver"   (verify-concurrency-verification-report! ok1))
      (cf-assert-false! "ca-w2"    (element? ControlAtomicReportType w2))
      (cf-assert-false! "ca-mis"   (element? ControlAtomicReportType mis))
      (cf-assert-false! "ca-lie"   (element? ControlAtomicReportType lie))
      (cf-assert-false! "ca-ng1"   (control-atomic-report-valid? ng1))
      (cf-assert-false! "ca-ng2"   (control-atomic-report-valid? ng2))
      (cf-assert-false! "ca-ng3"   (control-atomic-report-valid? ng3))
      (cf-assert-false! "ca-ng4"   (control-atomic-report-valid? ng4))
      (cf-assert-false! "ca-ng5"   (control-atomic-report-valid? ng5))
      (cf-assert-false! "ca-ng6"   (control-atomic-report-valid? ng6))
      (cf-assert-false! "ca-non"   (control-atomic-report-valid? 'bad))
      (cf-assert-true!  "ca-err"   (cf-rejects-error? (lambda () (verify-concurrency-verification-report! w2)))))

    ;; 4. BarrierPrecheckReportType verdict consistency
    (let ((ok1 (make-barrier-precheck-report #t #f 'preserves-live))
          (ok2 (make-barrier-precheck-report #t #t 'burned-before-barrier-check))
          (ok3 (make-barrier-precheck-report #f #f 'portable-skip))
          (b1  (make-barrier-precheck-report #f #f 'preserves-live))
          (b2  (make-barrier-precheck-report #t #t 'preserves-live))
          (b3  (make-barrier-precheck-report #t #f 'burned-before-barrier-check))
          (b4  (make-barrier-precheck-report #f #t 'burned-before-barrier-check))
          (b5  (make-barrier-precheck-report #t #f 'bogus)))
      (cf-assert-true!  "bp-ok1"   (element? BarrierPrecheckReportType ok1))
      (cf-assert-true!  "bp-ok2"   (element? BarrierPrecheckReportType ok2))
      (cf-assert-true!  "bp-ok3"   (element? BarrierPrecheckReportType ok3))
      (cf-assert-true!  "bp-ver"   (verify-concurrency-verification-report! ok1))
      (cf-assert-false! "bp-b1"    (element? BarrierPrecheckReportType b1))
      (cf-assert-false! "bp-b2"    (element? BarrierPrecheckReportType b2))
      (cf-assert-false! "bp-b3"    (element? BarrierPrecheckReportType b3))
      (cf-assert-false! "bp-b4"    (element? BarrierPrecheckReportType b4))
      (cf-assert-false! "bp-b5"    (element? BarrierPrecheckReportType b5))
      (cf-assert-false! "bp-non"   (barrier-precheck-report-valid? 'bad))
      (cf-assert-true!  "bp-err"   (cf-rejects-error? (lambda () (verify-concurrency-verification-report! b2))))
      (cf-assert-true!  "non-err"  (cf-rejects-error? (lambda () (verify-concurrency-verification-report! 'bad))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (concurrency-verification-types-sealed?))
    (cf-assert-true! "p8-an"     (element? ActorNurseryReportType %p8-valid-an))
    (cf-assert-true! "p8-ca"     (element? ControlAtomicReportType %p8-valid-ca))
    (cf-assert-true! "p8-bp"     (element? BarrierPrecheckReportType %p8-valid-bp))
    (cf-assert-true! "p8-ver"    (verify-concurrency-verification-report!
                                   (if (fx= (fxmodulo (fx+ wid iter) 2) 0) %p8-valid-an %p8-valid-ca))))

  check-state!:
  (lambda (st tag)
    (let ((sc    (cf-state-int  st "reportSchemaCount"))
          (bad?  (cf-state-bool st "leakLieOrMultiWinnerObserved"))
          (seal? (cf-state-bool st "concurrencyTypesSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":schemas") sc 3)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (concurrency-verification-types-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ScenariosConcurrencyVerificationTypesSafetySpec. args))
