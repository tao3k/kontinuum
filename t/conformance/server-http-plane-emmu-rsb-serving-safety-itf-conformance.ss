;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/emmu-resumable-silicon-serving.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving)

(include "conformance-funflow-runner.ss")

(.def (ServerHttpPlaneEmmuRsbServingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-http-plane-emmu-rsb-serving-safety"
  source-path:          "server/http-plane/emmu-resumable-silicon-serving.ss"
  boundary-probe-id:    "server-http-plane-emmu-rsb-serving-safety:bounds"
  concurrency-probe-id: "server-http-plane-emmu-rsb-serving-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & closed 4-route O(1) LUT
    (cf-assert-true!  "sealed"    (emmu-resumable-silicon-serving-sealed?))
    (cf-assert-true!  "facade"    (object? EmmuResumableSiliconServingContract.))
    (cf-assert-eq!    "routes-4"  (.@ EmmuResumableSiliconServingContract. route-count) 4)
    (cf-assert-true!  "zero-ffi"  (.@ EmmuResumableSiliconServingContract. zero-ffi?))
    (cf-assert-true!  "rt-tel"    (rsb-route-admitted? "GET"  "/v1/emmu/sessions/silicon-bank/telemetry"))
    (cf-assert-true!  "rt-reap"   (rsb-route-admitted? "POST" "/v1/emmu/sessions/silicon-bank/reap"))
    (cf-assert-true!  "rt-wave"   (rsb-route-admitted? "POST" "/v1/emmu/sessions/resumable-wave"))
    (cf-assert-true!  "rt-res"    (rsb-route-admitted? "POST" "/v1/emmu/sessions/resumable-wave/resume"))
    (cf-assert-false! "rt-badm"   (rsb-route-admitted? "POST" "/v1/emmu/sessions/silicon-bank/telemetry"))
    (cf-assert-false! "rt-badp"   (rsb-route-admitted? "GET"  "/v1/emmu/sessions/unknown"))
    (cf-assert-false! "rt-nonst"  (rsb-route-admitted? 'GET   "/v1/emmu/sessions/silicon-bank/telemetry"))
    (cf-assert-false! "miss-fast" (dispatch-emmu-resumable-silicon-route "GET" "/v1/other" ""))

    ;; 2. Reset serving state & verify telemetry, reap, fail-closed rejections, direct exec, park & resume
    (reset-emmu-resumable-silicon-serving!)
    (cf-assert-true! "cur-bank" (if (current-emmu-resumable-silicon-bank) #t #f))
    (cf-assert-true! "cur-reg"  (if (current-emmu-resumable-wave-registry) #t #f))

    ;; GET telemetry
    (let-values (((code ctype body) (dispatch-emmu-resumable-silicon-route "GET" "/v1/emmu/sessions/silicon-bank/telemetry" "")))
      (cf-assert-eq!   "tel-200" code 200)
      (cf-assert-true! "tel-ct"  (string=? ctype "application/json"))
      (let ((j (tl-parse-json body)))
        (cf-assert-true! "tel-ok" (eq? (hash-get j "ok") #t))
        (cf-assert-true! "tel-bk" (hash-table? (hash-get j "bank")))
        (cf-assert-true! "tel-rg" (hash-table? (hash-get j "registry")))))

    ;; POST reap: empty body ok, bad JSON 400, non-string body 400, bad param 400
    (let-values (((code _ct body) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/silicon-bank/reap" "")))
      (cf-assert-eq! "reap-empty" code 200)
      (cf-assert-true! "reap-ok" (eq? (hash-get (tl-parse-json body) "ok") #t)))
    (let-values (((code _ct _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/silicon-bank/reap" "{bad")))
      (cf-assert-eq! "reap-badj" code 400))
    (let-values (((code _ct _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/silicon-bank/reap" #f)))
      (cf-assert-eq! "reap-nonstr" code 400))
    (let-values (((code _ct _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/silicon-bank/reap" "{\"override_pressure_level\":99}")))
      (cf-assert-eq! "reap-badp" code 400))

    ;; POST resumable-wave: bad json -> 400, tenant 0 -> 403, bad param -> 400
    (let-values (((code _ct _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave" "not-json")))
      (cf-assert-eq! "wave-badj" code 400))
    (let-values (((code _ct _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave" "{\"tenant_domain\":0}")))
      (cf-assert-eq! "wave-t0" code 403))
    (let-values (((code _ct _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave" "{\"tenant_domain\":5,\"n_layers\":0}")))
      (cf-assert-eq! "wave-badp" code 400))

    ;; POST resumable-wave: ample UMA -> 200 direct exec (acquires & releases cleanly via dynamic-wind)
    (let-values (((code _ct body)
                  (dispatch-emmu-resumable-silicon-route
                    "POST" "/v1/emmu/sessions/resumable-wave"
                    "{\"tenant_domain\":5,\"override_uma\":true,\"override_avail_mib\":32768,\"override_pressure_level\":0}")))
      (cf-assert-eq! "wave-exec-200" code 200)
      (let ((j (tl-parse-json body)))
        (cf-assert-true! "wave-exec-ok" (eq? (hash-get j "ok") #t))
        (cf-assert-eq!   "wave-exec-td" (hash-get j "tenant_domain") 5)))

    ;; POST resumable-wave under severe pressure -> 202 park-pressure, then resume under pressure (202 stay) and resume recovered (200 exec)
    (let-values (((code _ct body)
                  (dispatch-emmu-resumable-silicon-route
                    "POST" "/v1/emmu/sessions/resumable-wave"
                    "{\"tenant_domain\":7,\"override_uma\":true,\"override_avail_mib\":512,\"override_pressure_level\":3,\"now_ms\":10000,\"ttl_ms\":60000}")))
      (cf-assert-eq! "wave-park-202" code 202)
      (let* ((j   (tl-parse-json body))
             (cid (hash-get j "checkpoint_id")))
        (cf-assert-true! "park-cid" (and (string? cid) (> (string-length cid) 0)))
        (cf-assert-eq!   "park-pin" (hash-get j "pinned_leases") 0)
        ;; Resume validation: bad tenant 0 -> 403, missing cid -> 400, missing checkpoint -> 404, wrong tenant -> 403
        (let-values (((c _t _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave/resume" "{\"tenant_domain\":0,\"checkpoint_id\":\"x\"}")))
          (cf-assert-eq! "res-t0" c 403))
        (let-values (((c _t _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave/resume" "{\"tenant_domain\":7,\"checkpoint_id\":\"\"}")))
          (cf-assert-eq! "res-nocid" c 400))
        (let-values (((c _t _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave/resume" "{\"tenant_domain\":7,\"checkpoint_id\":\"missing-id\",\"now_ms\":10100}")))
          (cf-assert-eq! "res-404" c 404))
        (let-values (((c _t _b) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave/resume"
                                  (string-append "{\"tenant_domain\":9,\"checkpoint_id\":\"" cid "\",\"now_ms\":10100}"))))
          (cf-assert-eq! "res-xten" c 403))
        ;; Stay parked while pressure still severe -> 202
        (let-values (((c _t rb) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave/resume"
                                  (string-append "{\"tenant_domain\":7,\"checkpoint_id\":\"" cid "\",\"override_uma\":true,\"override_avail_mib\":512,\"override_pressure_level\":3,\"now_ms\":10200}"))))
          (cf-assert-eq! "res-stay-202" c 202)
          (cf-assert-true! "res-stay-ok" (string=? (hash-get (tl-parse-json rb) "resume_decision") "stay-parked-pressure")))
        ;; Resume when headroom recovers -> 200 exec
        (let-values (((c _t rb) (dispatch-emmu-resumable-silicon-route "POST" "/v1/emmu/sessions/resumable-wave/resume"
                                  (string-append "{\"tenant_domain\":7,\"checkpoint_id\":\"" cid "\",\"override_uma\":true,\"override_avail_mib\":32768,\"override_pressure_level\":0,\"now_ms\":10300}"))))
          (cf-assert-eq! "res-exec-200" c 200)
          (cf-assert-true! "res-exec-ok" (eq? (hash-get (tl-parse-json rb) "ok") #t))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true!  "p8-sealed" (emmu-resumable-silicon-serving-sealed?))
    (cf-assert-true!  "p8-rt-ok"  (rsb-route-admitted? "GET" "/v1/emmu/sessions/silicon-bank/telemetry"))
    (cf-assert-false! "p8-miss"   (dispatch-emmu-resumable-silicon-route "DELETE" "/v1/emmu/sessions/resumable-wave" "")))

  check-state!:
  (lambda (st tag)
    (let ((rc    (cf-state-int  st "routeCount"))
          (pk    (cf-state-int  st "parkedActive"))
          (res   (cf-state-int  st "resumedTotal"))
          (tb?   (cf-state-bool st "tenantBypassObserved"))
          (ur?   (cf-state-bool st "unadmittedRouteObserved"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":routes") rc 4)
      (cf-assert-true!  (string-append tag ":park") (and (fx>= pk 0) (fx<= pk 1)))
      (cf-assert-true!  (string-append tag ":res") (fx>= res 0))
      (cf-assert-false! (string-append tag ":no-tb") tb?)
      (cf-assert-false! (string-append tag ":no-ur") ur?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (emmu-resumable-silicon-serving-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerHttpPlaneEmmuRsbServingSafetySpec. args))
