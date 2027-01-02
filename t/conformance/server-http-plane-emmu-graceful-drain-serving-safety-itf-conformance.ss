;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/emmu-graceful-drain-serving.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json string->json make-JSONReadOptions)
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-cache-subpath)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
                 reset-emmu-resumable-silicon-serving!)
        (only-in :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
                 reset-emmu-durable-checkpoint-serving!)
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving)

(include "conformance-funflow-runner.ss")

(def (%decode-json-ht s)
  (string->json s (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t)))

(def (%fresh-gdc-dir)
  (host-cache-subpath
    (string-append "emmu-gdc-cf-"
                   (number->string (inexact->exact (truncate (* (host-clock-now-s) 1000000)))))))

(.def (ServerHttpPlaneEmmuGracefulDrainServingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-http-plane-emmu-graceful-drain-serving-safety"
  source-path:          "server/http-plane/emmu-graceful-drain-serving.ss"
  boundary-probe-id:    "server-http-plane-emmu-graceful-drain-serving-safety:bounds"
  concurrency-probe-id: "server-http-plane-emmu-graceful-drain-serving-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & closed 4-route O(1) LUT
    (cf-assert-true!  "sealed"    (emmu-graceful-drain-serving-sealed?))
    (cf-assert-true!  "facade"    (object? EmmuGracefulDrainServingContract.))
    (cf-assert-eq!    "route-cnt" (.@ EmmuGracefulDrainServingContract. route-count) 4)
    (cf-assert-true!  "r-tel"     (gdc-route-admitted? "GET"  "/v1/emmu/sessions/durable-stream/drain/telemetry"))
    (cf-assert-true!  "r-begin"   (gdc-route-admitted? "POST" "/v1/emmu/sessions/durable-stream/drain/begin"))
    (cf-assert-true!  "r-handoff" (gdc-route-admitted? "POST" "/v1/emmu/sessions/durable-stream/drain/handoff"))
    (cf-assert-true!  "r-admit"   (gdc-route-admitted? "POST" "/v1/emmu/sessions/durable-stream/drain/admit"))
    (cf-assert-false! "r-badm"    (gdc-route-admitted? "POST" "/v1/emmu/sessions/durable-stream/drain/telemetry"))
    (cf-assert-false! "r-badp"    (gdc-route-admitted? "GET"  "/v1/emmu/sessions/durable-stream/drain/evil"))
    (cf-assert-false! "r-nons"    (gdc-route-admitted? #f     "/v1/emmu/sessions/durable-stream/drain/telemetry"))

    ;; 2. Unadmitted routes short-circuit to #f BEFORE touching singletons
    (cf-assert-false! "disp-unk"  (dispatch-emmu-graceful-drain-route "GET"  "/v1/unknown" ""))
    (cf-assert-false! "disp-mism" (dispatch-emmu-graceful-drain-route "GET"  "/v1/emmu/sessions/durable-stream/drain/begin" ""))

    ;; 3. Clean isolated store & uninitialized telemetry check
    (reset-emmu-resumable-silicon-serving!)
    (reset-emmu-durable-checkpoint-serving! store-dir: (%fresh-gdc-dir))
    (reset-emmu-graceful-drain-serving!)
    (cf-assert-false! "coord-uninit" (current-emmu-graceful-drain-coordinator))
    (let-values (((st ct body) (dispatch-emmu-graceful-drain-route
                                 "GET" "/v1/emmu/sessions/durable-stream/drain/telemetry" "")))
      (let ((h (%decode-json-ht body)))
        (cf-assert-eq!    "t0-st" st 200)
        (cf-assert-true!  "t0-ct" (string=? ct "application/json"))
        (cf-assert-true!  "t0-ok" (hash-get h "ok"))
        (cf-assert-false! "t0-act" (hash-get h "coordinator_active"))
        (cf-assert-true!  "t0-ds" (string=? (hash-get h "drain_state") "uninitialized"))))

    ;; 4. Fail-closed 400 on non-string and malformed JSON bodies across all 3 POST routes
    (for-each
      (lambda (p)
        (let-values (((st _ct body) (dispatch-emmu-graceful-drain-route "POST" p #f)))
          (cf-assert-eq!    "nonstr-400" st 400)
          (cf-assert-false! "nonstr-ok"  (hash-get (%decode-json-ht body) "ok")))
        (let-values (((st _ct body) (dispatch-emmu-graceful-drain-route "POST" p "{bad")))
          (cf-assert-eq!    "badjson-400" st 400)
          (cf-assert-false! "badjson-ok"  (hash-get (%decode-json-ht body) "ok"))))
      '("/v1/emmu/sessions/durable-stream/drain/begin"
        "/v1/emmu/sessions/durable-stream/drain/handoff"
        "/v1/emmu/sessions/durable-stream/drain/admit"))

    ;; 5. Handoff missing ticket & invalid max_slots rejected 400
    (let-values (((st _ct _b) (dispatch-emmu-graceful-drain-route
                                "POST" "/v1/emmu/sessions/durable-stream/drain/handoff"
                                "{\"max_slots\":0}")))
      (cf-assert-eq! "ho-badslot" st 400))
    (let-values (((st _ct _b) (dispatch-emmu-graceful-drain-route
                                "POST" "/v1/emmu/sessions/durable-stream/drain/handoff"
                                "{\"max_slots\":4}")))
      (cf-assert-eq! "ho-notick" st 400))

    ;; 6. Admit invalid req_fence_epoch rejected 400; valid admit + leave + active telemetry
    (let-values (((st _ct _b) (dispatch-emmu-graceful-drain-route
                                "POST" "/v1/emmu/sessions/durable-stream/drain/admit"
                                "{\"req_fence_epoch\":-5}")))
      (cf-assert-eq! "adm-badep" st 400))
    (let-values (((st _ct body) (dispatch-emmu-graceful-drain-route
                                  "POST" "/v1/emmu/sessions/durable-stream/drain/admit"
                                  "{\"is_new_start\":true,\"hold_inflight\":true}")))
      (let ((h (%decode-json-ht body)))
        (cf-assert-eq!   "adm-ok-st" st 200)
        (cf-assert-true! "adm-ok"    (hash-get h "ok"))))
    (let-values (((st _ct body) (dispatch-emmu-graceful-drain-route
                                  "POST" "/v1/emmu/sessions/durable-stream/drain/admit"
                                  "{\"action\":\"leave\"}")))
      (let ((h (%decode-json-ht body)))
        (cf-assert-eq!   "lv-ok-st" st 200)
        (cf-assert-true! "lv-ok"    (hash-get h "ok"))
        (cf-assert-eq!   "lv-inf"   (hash-get h "inflight_waves") 0)))

    ;; 7. Active telemetry + Graceful drain begin -> returns 200 with handoff_ticket
    (let-values (((st _ct body) (dispatch-emmu-graceful-drain-route
                                  "GET" "/v1/emmu/sessions/durable-stream/drain/telemetry" "")))
      (let ((h (%decode-json-ht body)))
        (cf-assert-eq!   "t1-st"  st 200)
        (cf-assert-true! "t1-act" (hash-get h "coordinator_active"))))
    (let-values (((st _ct body) (dispatch-emmu-graceful-drain-route
                                  "POST" "/v1/emmu/sessions/durable-stream/drain/begin" "")))
      (let ((h (%decode-json-ht body)))
        (cf-assert-eq!   "beg-st"   st 200)
        (cf-assert-true! "beg-ok"   (hash-get h "ok"))
        (cf-assert-true! "beg-tick" (hash-table? (hash-get h "handoff_ticket")))))
    (reset-emmu-graceful-drain-serving!))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true!  "p8-seal" (emmu-graceful-drain-serving-sealed?))
    (cf-assert-true!  "p8-lut"  (gdc-route-admitted? "GET" "/v1/emmu/sessions/durable-stream/drain/telemetry"))
    (cf-assert-false! "p8-unk"  (dispatch-emmu-graceful-drain-route "GET" "/v1/not-drain" ""))
    (let-values (((st _ct _b) (dispatch-emmu-graceful-drain-route
                                "GET" "/v1/emmu/sessions/durable-stream/drain/telemetry" "")))
      (cf-assert-eq! "p8-tel" st 200)))

  check-state!:
  (lambda (st tag)
    (let ((rcnt   (cf-st-get st "admittedRoutes" 0))
          (http   (cf-st-get st "lastHttpStatus" 0))
          (unadm  (cf-st-get st "unadmittedRouteBypass" #t))
          (badb   (cf-st-get st "badBodyBypass" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-eq!    (string-append tag ":rcnt")   rcnt 4)
      (cf-assert-true!  (string-append tag ":http")   (and (fixnum? http) (fx>= http 200) (fx<= http 503)))
      (cf-assert-false! (string-append tag ":unadm")  unadm)
      (cf-assert-false! (string-append tag ":badb")   badb)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! ServerHttpPlaneEmmuGracefulDrainServingSafetySpec. args))
