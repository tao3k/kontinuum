;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/emmu-streaming-silicon-serving.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric
        :tao3k/kontinuum/server/http-plane/emmu-streaming-silicon-serving)

(include "conformance-funflow-runner.ss")

(.def (ServerHttpPlaneEmmuSsfServingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-http-plane-emmu-ssf-serving-safety"
  source-path:          "server/http-plane/emmu-streaming-silicon-serving.ss"
  boundary-probe-id:    "server-http-plane-emmu-ssf-serving-safety:bounds"
  concurrency-probe-id: "server-http-plane-emmu-ssf-serving-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & closed 4-route O(1) LUT
    (cf-assert-true!  "sealed"  (emmu-streaming-silicon-serving-sealed?))
    (cf-assert-true!  "facade"  (object? EmmuStreamingSiliconServingContract.))
    (cf-assert-eq!    "rcnt-4"  (.@ EmmuStreamingSiliconServingContract. route-count) 4)
    (cf-assert-true!  "rt-tel"  (ssf-route-admitted? "GET"  "/v1/emmu/sessions/streaming-fabric/telemetry"))
    (cf-assert-true!  "rt-reap" (ssf-route-admitted? "POST" "/v1/emmu/sessions/streaming-fabric/reap"))
    (cf-assert-true!  "rt-str"  (ssf-route-admitted? "POST" "/v1/emmu/sessions/resumable-wave/stream"))
    (cf-assert-true!  "rt-res"  (ssf-route-admitted? "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"))
    (cf-assert-false! "rt-m1"   (ssf-route-admitted? "POST" "/v1/emmu/sessions/streaming-fabric/telemetry"))
    (cf-assert-false! "rt-m2"   (ssf-route-admitted? "GET"  "/v1/emmu/sessions/resumable-wave/stream"))
    (cf-assert-false! "rt-unk"  (ssf-route-admitted? "GET"  "/v1/emmu/unknown"))
    (cf-assert-false! "rt-ns"   (ssf-route-admitted? 42     "/v1/emmu/sessions/streaming-fabric/telemetry"))

    ;; Unadmitted route short-circuits #f without touching singletons
    (cf-assert-false! "disp-f"  (dispatch-emmu-streaming-silicon-route "DELETE" "/v1/emmu/sessions/streaming-fabric/reap" ""))

    ;; 2. Reset & live isolated bank + registry dispatch
    (reset-emmu-streaming-silicon-serving!)
    (cf-assert-true! "cur-reg" (pair? (streaming-silicon-fabric-telemetry (current-emmu-streaming-silicon-registry))))

    (let ((bk  (make-dual-silicon-bank max-slots: 8))
          (reg (make-streaming-silicon-fabric-registry max-sessions: 16)))
      ;; GET telemetry -> 200
      (let-values (((c ct body) (dispatch-emmu-streaming-silicon-route
                                  "GET" "/v1/emmu/sessions/streaming-fabric/telemetry" ""
                                  bank: bk registry: reg)))
        (cf-assert-eq!   "tel-200" c 200)
        (cf-assert-true! "tel-ct"  (string=? ct "application/json"))
        (cf-assert-true! "tel-ok"  (string? body)))

      ;; POST reap: empty body -> 200, valid force_evict_count -> 200, non-string/bad json/oob -> 400
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/streaming-fabric/reap" ""
                                 bank: bk registry: reg)))
        (cf-assert-eq! "reap-emp-200" c 200))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/streaming-fabric/reap"
                                 "{\"force_evict_count\":1,\"override_pressure_level\":2}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "reap-ok-200" c 200))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/streaming-fabric/reap" 99
                                 bank: bk registry: reg)))
        (cf-assert-eq! "reap-ns-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/streaming-fabric/reap"
                                 "{\"force_evict_count\":99999}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "reap-fev-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/streaming-fabric/reap"
                                 "{\"override_pressure_level\":99}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "reap-prs-400" c 400))

      ;; POST stream: bad body -> 400, zero tenant -> 403, bad param -> 400, valid start -> 200
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/stream" "{bad"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "str-badj-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/stream"
                                 "{\"tenant_domain\":0}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "str-t0-403" c 403))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/stream"
                                 "{\"tenant_domain\":7,\"n_layers\":0}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "str-nl0-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/stream"
                                 "{\"tenant_domain\":7,\"total_tokens\":32,\"chunk_tokens\":16,\"override_uma\":true,\"override_avail_mib\":16384,\"override_pressure_level\":0}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "str-ok-200" c 200))

      ;; POST resume/stream: bad body -> 400, zero tenant -> 403, missing cid -> 400, neg/oob cursor -> 400, bad param -> 400
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/resume/stream" 77
                                 bank: bk registry: reg)))
        (cf-assert-eq! "res-ns-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                                 "{\"tenant_domain\":0,\"checkpoint_id\":\"c1\",\"resume_cursor\":0}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "res-t0-403" c 403))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                                 "{\"tenant_domain\":7,\"checkpoint_id\":\"\",\"resume_cursor\":0}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "res-cid-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                                 "{\"tenant_domain\":7,\"checkpoint_id\":\"c1\",\"resume_cursor\":-1}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "res-cur-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                                 "{\"tenant_domain\":7,\"checkpoint_id\":\"c1\",\"resume_cursor\":4294967296}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "res-cur-hi-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-streaming-silicon-route
                                 "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                                 "{\"tenant_domain\":7,\"checkpoint_id\":\"c1\",\"resume_cursor\":0,\"chunk_tokens\":0}"
                                 bank: bk registry: reg)))
        (cf-assert-eq! "res-prm-400" c 400))
      (let-values (((c _ct b) (dispatch-emmu-streaming-silicon-route
                                "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                                "{\"tenant_domain\":7,\"checkpoint_id\":\"missing-ckpt\",\"resume_cursor\":0}"
                                bank: bk registry: reg)))
        (cf-assert-eq!   "res-miss-404" c 404)
        (cf-assert-true! "res-miss-b"   (string? b)))))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true!  "p8-seal" (emmu-streaming-silicon-serving-sealed?))
    (cf-assert-true!  "p8-rt1"  (ssf-route-admitted? "GET"  "/v1/emmu/sessions/streaming-fabric/telemetry"))
    (cf-assert-true!  "p8-rt2"  (ssf-route-admitted? "POST" "/v1/emmu/sessions/resumable-wave/stream"))
    (cf-assert-false! "p8-rt3"  (ssf-route-admitted? "PUT"  "/v1/emmu/sessions/resumable-wave/stream")))

  check-state!:
  (lambda (st tag)
    (let ((rcnt   (cf-st-get st "admittedRoutes" 0))
          (ten    (cf-st-get st "tenantDomain" 0))
          (rbyp   (cf-st-get st "unadmittedRouteBypass" #t))
          (cbyp   (cf-st-get st "badCursorBypass" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-eq!    (string-append tag ":rcnt")   rcnt 4)
      (cf-assert-true!  (string-append tag ":ten")    (and (fixnum? ten) (fx>= ten 1)))
      (cf-assert-false! (string-append tag ":rbyp")   rbyp)
      (cf-assert-false! (string-append tag ":cbyp")   cbyp)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe)
      (cf-assert-true!  (string-append tag ":live")   (emmu-streaming-silicon-serving-sealed?)))))

(def (main . args)
  (conformance-funflow-main! ServerHttpPlaneEmmuSsfServingSafetySpec. args))
