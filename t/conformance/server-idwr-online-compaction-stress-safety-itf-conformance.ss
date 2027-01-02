;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/cluster-gateway/online-compaction-stress.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/online-compaction-stress)

(include "conformance-funflow-runner.ss")

(.def (ServerIdwrOnlineCompactionStressSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-idwr-online-compaction-stress-safety"
  source-path:          "server/http-plane/features/cluster-gateway/online-compaction-stress.ss"
  boundary-probe-id:    "server-idwr-online-compaction-stress-safety:bounds"
  concurrency-probe-id: "server-idwr-online-compaction-stress-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO prototype & pre-interned corpora
    (cf-assert-true! "sealed" (online-compaction-stress-sealed?))
    (cf-assert-eq!   "eng"    (.@ MeshOnlineCompactionStress. cache-engine) 'emmu-cache)

    ;; 2. Port validator & fail-closed run entry
    (cf-assert-true!  "p-min"   (online-compaction-port-valid? 1))
    (cf-assert-true!  "p-19506" (online-compaction-port-valid? 19506))
    (cf-assert-true!  "p-max"   (online-compaction-port-valid? 65535))
    (cf-assert-false! "p-0"     (online-compaction-port-valid? 0))
    (cf-assert-false! "p-neg"   (online-compaction-port-valid? -1))
    (cf-assert-false! "p-hi"    (online-compaction-port-valid? 65536))
    (cf-assert-false! "p-str"   (online-compaction-port-valid? "19506"))
    (cf-assert-true!  "run-p0"
      (cf-rejects-error? (lambda () (run-online-compaction-stress! 0))))
    (cf-assert-true!  "run-phi"
      (cf-rejects-error? (lambda () (run-online-compaction-stress! 65536))))

    ;; 3. HTTP body extractor
    (cf-assert-eq! "body-hdr"
      (online-compaction-http-body "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n{\"ok\":true}")
      "{\"ok\":true}")
    (cf-assert-eq! "body-raw" (online-compaction-http-body "{\"raw\":1}") "{\"raw\":1}")
    (cf-assert-true! "body-non-str"
      (cf-rejects-error? (lambda () (online-compaction-http-body 123))))

    ;; 4. Pure metrics gate & C11 contract wrapper: valid + boundary rejections
    (cf-assert-true! "m-ok"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-true! "c-ok"
      (online-compaction-stress-contract-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    ;; Rejections across each safety predicate
    (cf-assert-false! "m-non-native"
      (online-compaction-stress-metrics-admitted?
        0 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-1-tenant"
      (online-compaction-stress-metrics-admitted?
        1 1 1 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-3-workers"
      (online-compaction-stress-metrics-admitted?
        1 1 2 3 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-deadlock"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 1 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-1-retract"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 1 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-gen0"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 0 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-live0"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 0 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-surv0"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 0 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-early0"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 0 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-c403-0"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 0 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-leak"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 1 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-kcap-lo"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 1 1 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-kcap-hi"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 5 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-ram0"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 0 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-ram-over"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 5 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-1-model"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 1 0 0 256 256 4096 0))
    (cf-assert-false! "m-phys0"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 0 256 4096 0))
    (cf-assert-false! "m-phys-hi"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 513 256 4096 0))
    (cf-assert-false! "m-mtl0"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 0 4096 0))
    (cf-assert-false! "m-mtl-hi"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 513 4096 0))
    (cf-assert-false! "m-hr-lo"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4095 0))
    (cf-assert-false! "m-nan"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 1))
    ;; Out-of-u32-range rejections
    (cf-assert-false! "m-neg"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 -1 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0))
    (cf-assert-false! "m-u32-hi"
      (online-compaction-stress-metrics-admitted?
        1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 #x100000000 256 4096 0))
    (cf-assert-true! "c-neg-err"
      (cf-rejects-error?
        (lambda ()
          (online-compaction-stress-contract-admitted?
            1 1 2 4 -1 2 1 0 2 0 1 0 0 1 1 0 4 4 0 1 2 0 0 256 256 4096 0)))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((port (fx+ 1024 (fxmodulo (fx+ (fx* wid 131) iter) 60000))))
      (cf-assert-true! "p8-sealed" (online-compaction-stress-sealed?))
      (cf-assert-true! "p8-port"   (online-compaction-port-valid? port))
      (cf-assert-eq!   "p8-body"   (online-compaction-http-body "HTTP/1.1 200 OK\r\n\r\n{}") "{}")
      (cf-assert-true! "p8-adm"
        (online-compaction-stress-metrics-admitted?
          1 1 2 4 0 2 1 0 2 0 1 0 0 1 1 0 2 4 0 1 2 0 0 256 256 4096 0))))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "tenantCorpusCount"))
          (bad?  (cf-state-bool st "badPortOrU32OobAdmitted"))
          (seal? (cf-state-bool st "compactionStressSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":corpora") cnt 4)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (online-compaction-stress-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerIdwrOnlineCompactionStressSafetySpec. args))
