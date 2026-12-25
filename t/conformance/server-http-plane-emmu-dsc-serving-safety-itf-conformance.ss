;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/emmu-durable-checkpoint-serving.ss`.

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
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving)

(include "conformance-funflow-runner.ss")

(def (%decode-json-ht s)
  (string->json s (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t)))

(def (%fresh-dsc-test-dir)
  (host-cache-subpath
    (string-append "emmu-dsc-cf-"
                   (number->string (inexact->exact (truncate (* (host-clock-now-s) 1000000)))))))

(.def (ServerHttpPlaneEmmuDscServingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-http-plane-emmu-dsc-serving-safety"
  source-path:          "server/http-plane/emmu-durable-checkpoint-serving.ss"
  boundary-probe-id:    "server-http-plane-emmu-dsc-serving-safety:bounds"
  concurrency-probe-id: "server-http-plane-emmu-dsc-serving-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & closed 4-route O(1) LUT
    (cf-assert-true!  "sealed"    (emmu-durable-checkpoint-serving-sealed?))
    (cf-assert-true!  "facade"    (object? EmmuDurableCheckpointServingContract.))
    (cf-assert-eq!    "route-cnt" (.@ EmmuDurableCheckpointServingContract. route-count) 4)
    (cf-assert-true!  "r-tel"     (dsc-route-admitted? "GET"  "/v1/emmu/sessions/durable-stream/telemetry"))
    (cf-assert-true!  "r-start"   (dsc-route-admitted? "POST" "/v1/emmu/sessions/durable-stream/start"))
    (cf-assert-true!  "r-res"     (dsc-route-admitted? "POST" "/v1/emmu/sessions/durable-stream/resume"))
    (cf-assert-true!  "r-reh"     (dsc-route-admitted? "POST" "/v1/emmu/sessions/durable-stream/rehydrate"))
    (cf-assert-false! "r-badm"    (dsc-route-admitted? "POST" "/v1/emmu/sessions/durable-stream/telemetry"))
    (cf-assert-false! "r-badp"    (dsc-route-admitted? "GET"  "/v1/emmu/sessions/durable-stream/evil"))
    (cf-assert-false! "r-nons"    (dsc-route-admitted? #f     "/v1/emmu/sessions/durable-stream/telemetry"))

    ;; 2. Unadmitted routes short-circuit to #f BEFORE singleton init
    (cf-assert-false! "disp-unk"  (dispatch-emmu-durable-checkpoint-route "GET" "/v1/unknown" ""))
    (cf-assert-false! "disp-mism" (dispatch-emmu-durable-checkpoint-route "GET" "/v1/emmu/sessions/durable-stream/start" ""))

    ;; 3. Invalid store-dir path rejected fail-closed; valid path resets cleanly
    (let ((threw? #f))
      (with-catch (lambda (_e) (set! threw? #t))
        (lambda () (reset-emmu-durable-checkpoint-serving! store-dir: "/tmp/../bad-traversal")))
      (cf-assert-true! "bad-dir-reject" threw?))

    (reset-emmu-resumable-silicon-serving!)
    (reset-emmu-durable-checkpoint-serving! store-dir: (%fresh-dsc-test-dir))
    (cf-assert-true! "store-obj" (if (current-emmu-durable-checkpoint-store) #t #f))

    ;; 4. Telemetry route returns 200 JSON with ok=#t and expected keys
    (let-values (((st ct body) (dispatch-emmu-durable-checkpoint-route
                                 "GET" "/v1/emmu/sessions/durable-stream/telemetry" "")))
      (let ((h (%decode-json-ht body)))
        (cf-assert-eq!   "tel-st" st 200)
        (cf-assert-true! "tel-ct" (string=? ct "application/json"))
        (cf-assert-true! "tel-ok" (hash-get h "ok"))
        (cf-assert-true! "tel-dir" (string? (hash-get h "store_dir")))))

    ;; 5. Non-string & malformed JSON bodies rejected 400 on all 3 POST routes
    (for-each
      (lambda (p)
        (let-values (((st _ct body) (dispatch-emmu-durable-checkpoint-route "POST" p #f)))
          (cf-assert-eq!    "nonstr-400" st 400)
          (cf-assert-false! "nonstr-ok"  (hash-get (%decode-json-ht body) "ok")))
        (let-values (((st _ct body) (dispatch-emmu-durable-checkpoint-route "POST" p "{bad")))
          (cf-assert-eq!    "badjson-400" st 400)
          (cf-assert-false! "badjson-ok"  (hash-get (%decode-json-ht body) "ok"))))
      '("/v1/emmu/sessions/durable-stream/start"
        "/v1/emmu/sessions/durable-stream/resume"
        "/v1/emmu/sessions/durable-stream/rehydrate"))

    ;; 6. Start route: invalid tenant 403, invalid params 400, valid start 200 SSE
    (let-values (((st _ct _b) (dispatch-emmu-durable-checkpoint-route
                                "POST" "/v1/emmu/sessions/durable-stream/start"
                                "{\"tenant_domain\":-1}")))
      (cf-assert-eq! "start-bad-t" st 403))
    (let-values (((st _ct _b) (dispatch-emmu-durable-checkpoint-route
                                "POST" "/v1/emmu/sessions/durable-stream/start"
                                "{\"tenant_domain\":7,\"n_layers\":0}")))
      (cf-assert-eq! "start-bad-p" st 400))
    (let-values (((st ct body) (dispatch-emmu-durable-checkpoint-route
                                 "POST" "/v1/emmu/sessions/durable-stream/start"
                                 "{\"tenant_domain\":7,\"session_id\":\"dsc-cf-1\",\"total_tokens\":512,\"chunk_tokens\":256}")))
      (cf-assert-eq!   "start-ok-st" st 200)
      (cf-assert-true! "start-ok-ct" (string=? ct "text/event-stream"))
      (cf-assert-true! "start-ok-b"  (fx> (string-length body) 0)))

    ;; 7. Resume route: missing session_id 400, invalid tenant 403, invalid params 400
    (let-values (((st _ct _b) (dispatch-emmu-durable-checkpoint-route
                                "POST" "/v1/emmu/sessions/durable-stream/resume"
                                "{\"tenant_domain\":7}")))
      (cf-assert-eq! "res-nosid" st 400))
    (let-values (((st _ct _b) (dispatch-emmu-durable-checkpoint-route
                                "POST" "/v1/emmu/sessions/durable-stream/resume"
                                "{\"tenant_domain\":-1,\"session_id\":\"dsc-cf-1\"}")))
      (cf-assert-eq! "res-bad-t" st 403))
    (let-values (((st _ct _b) (dispatch-emmu-durable-checkpoint-route
                                "POST" "/v1/emmu/sessions/durable-stream/resume"
                                "{\"tenant_domain\":7,\"session_id\":\"dsc-cf-1\",\"n_layers\":0}")))
      (cf-assert-eq! "res-bad-p" st 400))

    ;; 8. Simulated restart + Rehydrate route (zero-tenant 403, bad-params 400, valid tenant 200)
    (let ((drained (simulate-durable-checkpoint-restart!)))
      (cf-assert-true! "drained-int" (fixnum? drained)))
    (let-values (((st _ct _b) (dispatch-emmu-durable-checkpoint-route
                                "POST" "/v1/emmu/sessions/durable-stream/rehydrate"
                                "{\"tenant_domain\":0}")))
      (cf-assert-eq! "reh-td0" st 403))
    (let-values (((st _ct _b) (dispatch-emmu-durable-checkpoint-route
                                "POST" "/v1/emmu/sessions/durable-stream/rehydrate"
                                "{\"tenant_domain\":7,\"n_layers\":0}")))
      (cf-assert-eq! "reh-badp" st 400))
    (let-values (((st _ct body) (dispatch-emmu-durable-checkpoint-route
                                  "POST" "/v1/emmu/sessions/durable-stream/rehydrate"
                                  "{\"tenant_domain\":7}")))
      (let ((h (%decode-json-ht body)))
        (cf-assert-eq!   "reh-st" st 200)
        (cf-assert-true! "reh-ok" (hash-get h "ok"))
        (cf-assert-eq!   "reh-td" (hash-get h "tenant_domain") 7)
        (cf-assert-true! "reh-ver" (fx>= (hash-get h "verified_count") 1))))
    ;; Also resume from disk after restart
    (let-values (((st ct body) (dispatch-emmu-durable-checkpoint-route
                                 "POST" "/v1/emmu/sessions/durable-stream/resume"
                                 "{\"tenant_domain\":7,\"session_id\":\"dsc-cf-1\",\"resume_cursor\":256,\"force_disk_rehydrate\":true}")))
      (cf-assert-eq!   "res-ok-st" st 200)
      (cf-assert-true! "res-ok-ct" (string=? ct "text/event-stream"))
      (cf-assert-true! "res-ok-b"  (fx> (string-length body) 0))))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true!  "p8-sealed" (emmu-durable-checkpoint-serving-sealed?))
    (cf-assert-true!  "p8-adm"    (dsc-route-admitted? "GET" "/v1/emmu/sessions/durable-stream/telemetry"))
    (cf-assert-false! "p8-rej"    (dispatch-emmu-durable-checkpoint-route "DELETE" "/v1/emmu/sessions/durable-stream/telemetry" ""))
    (let-values (((st _ct body) (dispatch-emmu-durable-checkpoint-route
                                  "GET" "/v1/emmu/sessions/durable-stream/telemetry" "")))
      (cf-assert-eq!   "p8-tel-200" st 200)
      (cf-assert-true! "p8-tel-ok"  (hash-get (%decode-json-ht body) "ok"))))

  check-state!:
  (lambda (st tag)
    (let ((rc   (cf-st-get st "admittedRoutes" 0))
          (hs   (cf-st-get st "lastHttpStatus" 0))
          (unad (cf-st-get st "unadmittedRouteBypass" #f))
          (ztr  (cf-st-get st "zeroTenantRehydrateBypass" #f))
          (seal (cf-st-get st "contractSealed" #f))
          (unsf (cf-st-get st "unsafeObserved" #f)))
      (cf-assert-eq!    (string-append tag ":rc")   rc 4)
      (cf-assert-true!  (string-append tag ":hs")   (and (fixnum? hs) (fx>= hs 200) (fx<= hs 503)))
      (cf-assert-false! (string-append tag ":unad") unad)
      (cf-assert-false! (string-append tag ":ztr")  ztr)
      (cf-assert-true!  (string-append tag ":seal") seal)
      (cf-assert-false! (string-append tag ":unsf") unsf))))

(def (main . args)
  (conformance-funflow-main! ServerHttpPlaneEmmuDscServingSafetySpec. args))
