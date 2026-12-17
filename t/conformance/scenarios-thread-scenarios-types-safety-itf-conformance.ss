;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `scenarios/thread-scenarios/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/scenarios/thread-scenarios/types)

(include "conformance-funflow-runner.ss")

(.def (ScenariosThreadScenariosTypesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "scenarios-thread-scenarios-types-safety"
  source-path:          "scenarios/thread-scenarios/types.ss"
  boundary-probe-id:    "scenarios-thread-scenarios-types-safety:bounds"
  concurrency-probe-id: "scenarios-thread-scenarios-types-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state & backend symbol contract
    (cf-assert-true!  "sealed"    (thread-scenarios-types-sealed?))
    (cf-assert-true!  "be-uni"    (thread-backend-symbol-valid? 'unified-threads))
    (cf-assert-true!  "be-port"   (thread-backend-symbol-valid? 'portable-threads))
    (cf-assert-false! "be-bad"    (thread-backend-symbol-valid? 'raw-os))
    (cf-assert-true!  "be-el"     (element? ThreadBackendSymbol 'unified-threads))
    (cf-assert-false! "be-el-no"  (element? ThreadBackendSymbol 'bogus))

    ;; 2. Nursery report invariants (conservation, peak >= after, zero-leak parity)
    (let ((ok1 (make-thread-nursery-report 16 12 4 8 0 #t))
          (ok2 (make-thread-nursery-report 16 12 4 8 2 #f))
          (b-ov (make-thread-nursery-report 8 6 4 8 0 #t))
          (b-pk (make-thread-nursery-report 8 4 4 2 4 #f))
          (b-lk (make-thread-nursery-report 8 4 4 4 1 #t))
          (b-nl (make-thread-nursery-report 8 4 4 4 0 #f))
          (b-ng (make-thread-nursery-report -1 0 0 0 0 #t)))
      (cf-assert-true!  "nr-ok1"  (thread-nursery-report-valid? ok1))
      (cf-assert-true!  "nr-ok2"  (thread-nursery-report-valid? ok2))
      (cf-assert-true!  "nr-el"   (element? ThreadNurseryReportType ok1))
      (cf-assert-true!  "nr-vf"   (verify-thread-scenario-report! ok1))
      (cf-assert-false! "nr-ov"   (thread-nursery-report-valid? b-ov))
      (cf-assert-false! "nr-pk"   (thread-nursery-report-valid? b-pk))
      (cf-assert-false! "nr-lk"   (thread-nursery-report-valid? b-lk))
      (cf-assert-false! "nr-nl"   (thread-nursery-report-valid? b-nl))
      (cf-assert-false! "nr-ng"   (thread-nursery-report-valid? b-ng))
      (cf-assert-false! "nr-elno" (element? ThreadNurseryReportType b-lk))
      (cf-assert-true!  "nr-vfrej" (cf-rejects-error? (lambda () (verify-thread-scenario-report! b-lk)))))

    ;; 3. Decode-batch report invariants
    (let ((ok (make-thread-decode-batch-report 8 32 #t 8 0))
          (b0 (make-thread-decode-batch-report 0 0 #t 0 0))
          (bt (make-thread-decode-batch-report 4 -1 #t 0 0))
          (bc (make-thread-decode-batch-report 4 8 #t -1 0))
          (bl (make-thread-decode-batch-report 4 8 #t 0 -1)))
      (cf-assert-true!  "dr-ok"   (thread-decode-batch-report-valid? ok))
      (cf-assert-true!  "dr-el"   (element? ThreadDecodeBatchReportType ok))
      (cf-assert-true!  "dr-vf"   (verify-thread-scenario-report! ok))
      (cf-assert-false! "dr-b0"   (thread-decode-batch-report-valid? b0))
      (cf-assert-false! "dr-bt"   (thread-decode-batch-report-valid? bt))
      (cf-assert-false! "dr-bc"   (thread-decode-batch-report-valid? bc))
      (cf-assert-false! "dr-bl"   (thread-decode-batch-report-valid? bl))
      (cf-assert-true!  "dr-vfrej" (cf-rejects-error? (lambda () (verify-thread-scenario-report! b0)))))

    ;; 4. RPC report invariants
    (let ((ok (make-thread-rpc-report 32 32 #t #t))
          (bo (make-thread-rpc-report 8 9 #t #t))
          (bn (make-thread-rpc-report -1 0 #t #t)))
      (cf-assert-true!  "rr-ok"   (thread-rpc-report-valid? ok))
      (cf-assert-true!  "rr-el"   (element? ThreadRpcReportType ok))
      (cf-assert-true!  "rr-vf"   (verify-thread-scenario-report! ok))
      (cf-assert-false! "rr-bo"   (thread-rpc-report-valid? bo))
      (cf-assert-false! "rr-bn"   (thread-rpc-report-valid? bn))
      (cf-assert-true!  "rr-vfrej" (cf-rejects-error? (lambda () (verify-thread-scenario-report! bo)))))

    ;; 5. Parallel scoring report invariants & unknown report rejection
    (let ((ok (make-thread-parallel-report 64 64 2080 0 #t))
          (bo (make-thread-parallel-report 8 10 10 0 #t))
          (bl (make-thread-parallel-report 8 8 10 1 #t))
          (bn (make-thread-parallel-report 8 8 10 -1 #f)))
      (cf-assert-true!  "pr-ok"   (thread-parallel-report-valid? ok))
      (cf-assert-true!  "pr-el"   (element? ThreadParallelReportType ok))
      (cf-assert-true!  "pr-vf"   (verify-thread-scenario-report! ok))
      (cf-assert-false! "pr-bo"   (thread-parallel-report-valid? bo))
      (cf-assert-false! "pr-bl"   (thread-parallel-report-valid? bl))
      (cf-assert-false! "pr-bn"   (thread-parallel-report-valid? bn))
      (cf-assert-true!  "pr-vfrej" (cf-rejects-error? (lambda () (verify-thread-scenario-report! bl)))))
    (cf-assert-true! "vf-unk"     (cf-rejects-error? (lambda () (verify-thread-scenario-report! 'bogus)))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((nr (make-thread-nursery-report (fx+ wid 4) wid 2 4 0 #t))
          (dr (make-thread-decode-batch-report (fx+ 1 (fxmodulo iter 8)) 16 #t 4 0))
          (rr (make-thread-rpc-report 16 (fxmodulo iter 16) #t #t))
          (pr (make-thread-parallel-report 16 (fxmodulo iter 16) 100 0 #t)))
      (cf-assert-true!  "p8-sealed" (thread-scenarios-types-sealed?))
      (cf-assert-true!  "p8-nr"     (element? ThreadNurseryReportType nr))
      (cf-assert-true!  "p8-dr"     (element? ThreadDecodeBatchReportType dr))
      (cf-assert-true!  "p8-rr"     (element? ThreadRpcReportType rr))
      (cf-assert-true!  "p8-pr"     (element? ThreadParallelReportType pr))))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "reportSchemaCount"))
          (bad?  (cf-state-bool st "leakLieOrBadCountAdmitted"))
          (seal? (cf-state-bool st "threadScenariosTypesSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":schemas") cnt 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (thread-scenarios-types-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ScenariosThreadScenariosTypesSafetySpec. args))
