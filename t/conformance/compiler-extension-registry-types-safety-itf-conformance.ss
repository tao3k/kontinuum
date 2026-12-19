;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/extension-registry/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/extension-registry/types)

(include "conformance-funflow-runner.ss")

(def (%mk-manifests count unique-ids dev minb maxb det-sup qv)
  (let lp ((i 0) (acc '()))
    (if (fx>= i count)
      (reverse acc)
      (let ((eid (if (fx< i unique-ids) (fx+ i 1) 1)))
        (lp (fx+ i 1)
            (cons (make-extension-manifest
                    eid 'amx-kernel 'kont.ir.linear
                    minb maxb dev det-sup 2 15 qv)
                  acc))))))

(.def (CompilerExtensionRegistryTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-extension-registry-types-safety"
  source-path:          "compiler/extension-registry/types.ss"
  boundary-probe-id:    "compiler-extension-registry-types-safety:bounds"
  concurrency-probe-id: "compiler-extension-registry-types-safety:p8-storm"
  attack-probe-id:      "compiler-extension-registry-types-safety:attack:bad-dev-or-dup-ext"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((mc     (cf-jint (cf-jref st "manifestCount")))
           (uid    (cf-jint (cf-jref st "uniqueExtIds")))
           (dev    (cf-jint (cf-jref st "deviceCode")))
           (minb   (cf-jint (cf-jref st "minBatch")))
           (maxb   (cf-jint (cf-jref st "maxBatch")))
           (bs     (cf-jint (cf-jref st "batchSize")))
           (detreq (cf-jbool (cf-jref st "detRequired")))
           (detsup (cf-jbool (cf-jref st "detSupported")))
           (qv     (cf-jbool (cf-jref st "quintVerified")))
           (adm    (cf-jbool (cf-jref st "admitted")))
           (ms     (%mk-manifests mc uid dev minb maxb detsup qv))
           (reg    (make-regime-context 'replay-regime bs dev detreq 1 32000))
           (idx    (make-extension-manifest-index ms)))
      (cf-assert-true! "replay-dev-valid" (extension-device-code-valid? dev))
      (cf-assert-true! "replay-regime-valid" (element? RegimeContextType reg))
      (cf-assert-eq! "replay-idx-len" (hash-length idx) mc)
      (cf-assert-eq! "replay-admissible" (extension-manifest-admissible? (car ms) reg) adm)))

  boundary-check!:
  (lambda ()
    ;; 1. Closed O(1) device capability domain `{1, 2, 3}`
    (cf-assert-true! "dev-amx" (extension-device-code-valid? +ext-dev-amx+))
    (cf-assert-true! "dev-metal" (extension-device-code-valid? +ext-dev-metal+))
    (cf-assert-true! "dev-cuda" (extension-device-code-valid? +ext-dev-cuda+))
    (cf-assert-false! "dev-zero" (extension-device-code-valid? 0))
    (cf-assert-false! "dev-four" (extension-device-code-valid? 4))
    (cf-assert-false! "dev-sym" (extension-device-code-valid? 'metal))

    ;; 2. ExtensionManifestType & contract bounds
    (let ((ok-m (make-extension-manifest 1 'k1 'kont.ir.linear 1 8 2 #t 0 10 #t)))
      (cf-assert-true! "manifest-ok" (element? ExtensionManifestType ok-m)))
    (cf-assert-false! "manifest-zero-id"
      (extension-manifest-contract-valid? (make-extension-manifest 0 'k1 'kont.ir.linear 1 8 1 #t 0 10 #t)))
    (cf-assert-false! "manifest-empty-name"
      (extension-manifest-contract-valid? (make-extension-manifest 1 '|| 'kont.ir.linear 1 8 1 #t 0 10 #t)))
    (cf-assert-false! "manifest-empty-dialect"
      (extension-manifest-contract-valid? (make-extension-manifest 1 'k1 '|| 1 8 1 #t 0 10 #t)))
    (cf-assert-false! "manifest-zero-minb"
      (extension-manifest-contract-valid? (make-extension-manifest 1 'k1 'd 0 8 1 #t 0 10 #t)))
    (cf-assert-false! "manifest-min-gt-max"
      (extension-manifest-contract-valid? (make-extension-manifest 1 'k1 'd 9 8 1 #t 0 10 #t)))
    (cf-assert-false! "manifest-bad-dev"
      (extension-manifest-contract-valid? (make-extension-manifest 1 'k1 'd 1 8 4 #t 0 10 #t)))
    (cf-assert-false! "manifest-neg-kv"
      (extension-manifest-contract-valid? (make-extension-manifest 1 'k1 'd 1 8 1 #t -1 10 #t)))
    (cf-assert-false! "manifest-zero-us"
      (extension-manifest-contract-valid? (make-extension-manifest 1 'k1 'd 1 8 1 #t 0 0 #t)))
    (cf-assert-false! "manifest-not-struct" (extension-manifest-contract-valid? 'bad))

    ;; 3. RegimeContextType bounds
    (let ((ok-r (make-regime-context 'decode 4 2 #t 0 128000)))
      (cf-assert-true! "regime-ok" (element? RegimeContextType ok-r)))
    (cf-assert-false! "regime-empty-name"
      (regime-context-contract-valid? (make-regime-context '|| 4 1 #f 0 1000)))
    (cf-assert-false! "regime-zero-bs"
      (regime-context-contract-valid? (make-regime-context 'r 0 1 #f 0 1000)))
    (cf-assert-false! "regime-bad-dev"
      (regime-context-contract-valid? (make-regime-context 'r 4 0 #f 0 1000)))
    (cf-assert-false! "regime-neg-kv"
      (regime-context-contract-valid? (make-regime-context 'r 4 1 #f -1 1000)))
    (cf-assert-false! "regime-zero-vocab"
      (regime-context-contract-valid? (make-regime-context 'r 4 1 #f 0 0)))

    ;; 4. ApprovedPlanReportType & ClosedLoopReportType bounds
    (cf-assert-true! "apr-ok"
      (element? ApprovedPlanReportType (make-approved-plan-report 'single 'k1 1 0 16 #t #t 0 0)))
    (cf-assert-false! "apr-empty-reg"
      (approved-plan-report-contract-valid? (make-approved-plan-report '|| 'k1 1 0 16 #t #t 0 0)))
    (cf-assert-false! "apr-empty-k"
      (approved-plan-report-contract-valid? (make-approved-plan-report 'single '|| 1 0 16 #t #t 0 0)))
    (cf-assert-false! "apr-neg-adm"
      (approved-plan-report-contract-valid? (make-approved-plan-report 'single 'k1 -1 0 16 #t #t 0 0)))
    (cf-assert-false! "apr-neg-rej"
      (approved-plan-report-contract-valid? (make-approved-plan-report 'single 'k1 1 -1 16 #t #t 0 0)))
    (cf-assert-false! "apr-neg-tok"
      (approved-plan-report-contract-valid? (make-approved-plan-report 'single 'k1 1 0 -1 #t #t 0 0)))
    (cf-assert-false! "apr-neg-us"
      (approved-plan-report-contract-valid? (make-approved-plan-report 'single 'k1 1 0 0 #t #t -1 0)))
    (cf-assert-false! "apr-neg-lb"
      (approved-plan-report-contract-valid? (make-approved-plan-report 'single 'k1 1 0 0 #t #t 0 -1)))

    (cf-assert-true! "clr-ok"
      (element? ClosedLoopReportType (make-closed-loop-report 3 2 5 64 'k1 'k2 'k3 #t)))
    (cf-assert-false! "clr-neg-rv"
      (closed-loop-report-contract-valid? (make-closed-loop-report -1 0 0 0 'k1 'k2 'k3 #t)))
    (cf-assert-false! "clr-neg-ir"
      (closed-loop-report-contract-valid? (make-closed-loop-report 0 -1 0 0 'k1 'k2 'k3 #t)))
    (cf-assert-false! "clr-neg-np"
      (closed-loop-report-contract-valid? (make-closed-loop-report 0 0 -1 0 'k1 'k2 'k3 #t)))
    (cf-assert-false! "clr-neg-te"
      (closed-loop-report-contract-valid? (make-closed-loop-report 0 0 0 -1 'k1 'k2 'k3 #t)))
    (cf-assert-false! "clr-empty-k1"
      (closed-loop-report-contract-valid? (make-closed-loop-report 0 0 0 0 '|| 'k2 'k3 #t)))
    (cf-assert-false! "clr-empty-k2"
      (closed-loop-report-contract-valid? (make-closed-loop-report 0 0 0 0 'k1 '|| 'k3 #t)))
    (cf-assert-false! "clr-empty-k3"
      (closed-loop-report-contract-valid? (make-closed-loop-report 0 0 0 0 'k1 'k2 '|| #t)))

    ;; 5. O(1) admissibility predicate & O(N) unique ext-id index
    (let* ((m-det   (make-extension-manifest 10 'k-det 'd 2 8 2 #t 2 20 #t))
           (m-nodet (make-extension-manifest 11 'k-fast 'd 2 8 2 #f 2 10 #t))
           (m-unver (make-extension-manifest 12 'k-raw 'd 2 8 2 #t 2 5 #f))
           (r-ok    (make-regime-context 'det-b2 2 2 #t 2 32000))
           (r-hi    (make-regime-context 'det-b8 8 2 #t 0 32000))
           (r-lowb  (make-regime-context 'low-b 1 2 #f 0 32000))
           (r-hib   (make-regime-context 'hi-b 9 2 #f 0 32000))
           (r-dev   (make-regime-context 'cuda 4 3 #f 0 32000))
           (r-tier  (make-regime-context 'tier3 4 2 #f 3 32000))
           (idx     (make-extension-manifest-index (list m-det m-nodet m-unver))))
      (cf-assert-true! "adm-det-b2" (extension-manifest-admissible? m-det r-ok))
      (cf-assert-true! "adm-det-b8" (extension-manifest-admissible? m-det r-hi))
      (cf-assert-false! "adm-nodet-reject" (extension-manifest-admissible? m-nodet r-ok))
      (cf-assert-false! "adm-unver-reject" (extension-manifest-admissible? m-unver r-ok))
      (cf-assert-false! "adm-lowb-reject" (extension-manifest-admissible? m-det r-lowb))
      (cf-assert-false! "adm-hib-reject" (extension-manifest-admissible? m-det r-hib))
      (cf-assert-false! "adm-dev-reject" (extension-manifest-admissible? m-det r-dev))
      (cf-assert-false! "adm-tier-reject" (extension-manifest-admissible? m-det r-tier))
      (cf-assert-true! "idx-hit-10" (eq? (hash-get idx 10) m-det))
      (cf-assert-true! "idx-hit-11" (eq? (hash-get idx 11) m-nodet))
      (cf-assert-eq! "idx-len" (hash-length idx) 3)
      (cf-assert-true! "idx-dup-throws"
        (cf-rejects-error? (lambda () (make-extension-manifest-index (list m-det m-det)))))
      (cf-assert-true! "idx-invalid-throws"
        (cf-rejects-error?
          (lambda () (make-extension-manifest-index
                       (list (make-extension-manifest 0 'bad 'd 1 8 1 #t 0 10 #t))))))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((dev (fx+ 1 (fxmodulo (fx+ tid iter) 3)))
           (mc  (fx+ 2 (fxmodulo (fx+ tid iter) 4)))
           (ms  (%mk-manifests mc mc dev 1 8 #t #t))
           (reg (make-regime-context 'w-reg 4 dev #t 1 32000))
           (idx (make-extension-manifest-index ms)))
      (cf-assert-eq! "w-idx-len" (hash-length idx) mc)
      (cf-assert-true! "w-adm" (extension-manifest-admissible? (car ms) reg))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((mc     (cf-jint (cf-jref final-st "manifestCount")))
           (uid    (cf-jint (cf-jref final-st "uniqueExtIds")))
           (dev    (cf-jint (cf-jref final-st "deviceCode")))
           (minb   (cf-jint (cf-jref final-st "minBatch")))
           (maxb   (cf-jint (cf-jref final-st "maxBatch")))
           (bs     (cf-jint (cf-jref final-st "batchSize")))
           (detreq (cf-jbool (cf-jref final-st "detRequired")))
           (detsup (cf-jbool (cf-jref final-st "detSupported")))
           (qv     (cf-jbool (cf-jref final-st "quintVerified")))
           (bad-m  (make-extension-manifest 1 'bad-k 'd minb maxb dev detsup 1 10 qv))
           (bad-r  (make-regime-context 'bad-r bs dev detreq 1 32000))
           (dup-ms (%mk-manifests mc uid 1 1 8 #t #t)))
      (cf-assert-false! "attack-bad-dev" (extension-device-code-valid? dev))
      (cf-assert-false! "attack-bad-manifest" (extension-manifest-contract-valid? bad-m))
      (cf-assert-false! "attack-bad-admissible" (extension-manifest-admissible? bad-m bad-r))
      (cf-assert-true! "attack-dup-id-index"
        (cf-rejects-error? (lambda () (make-extension-manifest-index dup-ms)))))))

(def (main . args)
  (conformance-funflow-main! CompilerExtensionRegistryTypesSpec. args))
