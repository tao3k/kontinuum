;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/emmu-observability-quota-serving.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving)

(include "conformance-funflow-runner.ss")

(def (%dispatch-code method path body fw-q?)
  (call-with-values
    (lambda () (dispatch-emmu-observability-quota-route method path body firewall-quarantined?-fn: fw-q?))
    (lambda vals
      (if (and (pair? vals) (fixnum? (car vals))) (car vals) #f))))

(.def (ServerHttpPlaneEmmuOqdServingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-http-plane-emmu-oqd-serving-safety"
  source-path:          "server/http-plane/emmu-observability-quota-serving.ss"
  boundary-probe-id:    "server-http-plane-emmu-oqd-serving-safety:bounds"
  concurrency-probe-id: "server-http-plane-emmu-oqd-serving-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & closed route/action/signal sets
    (cf-assert-true!  "sealed"  (emmu-observability-quota-serving-sealed?))
    (cf-assert-true!  "facade"  (object? EmmuObservabilityQuotaServingContract.))
    (cf-assert-eq!    "rcnt"    (.@ EmmuObservabilityQuotaServingContract. route-count) 5)
    (cf-assert-eq!    "acnt"    (.@ EmmuObservabilityQuotaServingContract. quota-action-count) 3)
    (cf-assert-eq!    "scnt"    (.@ EmmuObservabilityQuotaServingContract. signal-kind-count) 2)

    ;; 2. O(1) route / action / signal validators
    (cf-assert-true!  "r-hz"    (oqd-route-admitted? "GET"  "/v1/emmu/healthz"))
    (cf-assert-true!  "r-rz"    (oqd-route-admitted? "GET"  "/v1/emmu/readyz"))
    (cf-assert-true!  "r-met"   (oqd-route-admitted? "GET"  "/v1/emmu/metrics"))
    (cf-assert-true!  "r-adm"   (oqd-route-admitted? "POST" "/v1/emmu/sessions/quota/admit"))
    (cf-assert-true!  "r-sig"   (oqd-route-admitted? "POST" "/v1/emmu/sessions/signal/trigger"))
    (cf-assert-false! "r-badm"  (oqd-route-admitted? "POST" "/v1/emmu/healthz"))
    (cf-assert-false! "r-badp"  (oqd-route-admitted? "GET"  "/v1/chat/completions"))
    (cf-assert-true!  "a-adm"   (oqd-quota-action-admitted? "admit"))
    (cf-assert-true!  "a-cfg"   (oqd-quota-action-admitted? "configure"))
    (cf-assert-true!  "a-rel"   (oqd-quota-action-admitted? "release"))
    (cf-assert-false! "a-unk"   (oqd-quota-action-admitted? "drop-all"))
    (cf-assert-false! "a-non"   (oqd-quota-action-admitted? 123))
    (cf-assert-eq!    "s-term1" (oqd-parse-signal-kind "SIGTERM") 'sigterm)
    (cf-assert-eq!    "s-term2" (oqd-parse-signal-kind "sigterm") 'sigterm)
    (cf-assert-eq!    "s-int1"  (oqd-parse-signal-kind "SIGINT")  'sigint)
    (cf-assert-eq!    "s-int2"  (oqd-parse-signal-kind "sigint")  'sigint)
    (cf-assert-eq!    "s-bad"   (oqd-parse-signal-kind "SIGKILL") 'invalid)
    (cf-assert-eq!    "s-non"   (oqd-parse-signal-kind 9)         'invalid)

    ;; 3. Unmatched route fast-path exit returns #f
    (cf-assert-false! "unmatch" (dispatch-emmu-observability-quota-route "GET" "/v1/models" ""))

    ;; 4. Live reset + healthz / readyz / metrics / quota admit-configure-release / signal fail-closed
    (reset-emmu-observability-quota-serving! max-sessions: 1 max-bytes: 8192 max-tokens: 256)
    (let-values (((c1 ct1 b1) (dispatch-emmu-observability-quota-route "GET" "/v1/emmu/healthz" "")))
      (cf-assert-eq!   "hz-200" c1 200)
      (cf-assert-true! "hz-ct"  (equal? ct1 "application/json"))
      (cf-assert-true! "hz-b"   (fx> (string-length b1) 10)))
    (let-values (((c2 ct2 _b2) (dispatch-emmu-observability-quota-route "GET" "/v1/emmu/readyz" "")))
      (cf-assert-true! "rz-c"   (or (fx= c2 200) (fx= c2 503)))
      (cf-assert-true! "rz-ct"  (equal? ct2 "application/json")))
    (let-values (((c3 ct3 b3) (dispatch-emmu-observability-quota-route "GET" "/v1/emmu/metrics" "")))
      (cf-assert-eq!   "mt-200" c3 200)
      (cf-assert-true! "mt-ct"  (equal? ct3 "text/plain; version=0.0.4; charset=utf-8"))
      (cf-assert-true! "mt-b"   (fx> (string-length b3) 20)))

    ;; Quota route red-team & happy path
    (let ((fw (lambda (t) (fx= t 999))))
      (cf-assert-eq! "q-badj"  (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "not-json" fw) 400)
      (cf-assert-eq! "q-t0"    (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":0}" fw) 403)
      (cf-assert-eq! "q-tbad"  (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":\"bad\"}" fw) 403)
      (cf-assert-eq! "q-quar"  (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":999}" fw) 403)
      (cf-assert-eq! "q-bact"  (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":101,\"action\":\"drop-all\"}" fw) 400)
      (cf-assert-eq! "q-nact"  (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":101,\"action\":7}" fw) 400)
      (cf-assert-eq! "q-cfgb"  (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":101,\"action\":\"configure\",\"max_sessions\":false}" fw) 400)
      (cf-assert-eq! "q-cfgok" (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":101,\"action\":\"configure\",\"max_sessions\":1,\"max_bytes\":8192,\"max_tokens\":256}" fw) 200)
      (cf-assert-eq! "q-admb"  (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":101,\"req_tokens\":1.5}" fw) 400)
      ;; Without single-instance drain lock held, quota admission fails closed with 503 (or 200 when armed)
      (let ((c-adm (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":101,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":64}" fw)))
        (cf-assert-true! "q-adm1" (or (fx= c-adm 200) (fx= c-adm 503))))
      (cf-assert-eq! "q-relb"  (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":101,\"action\":\"release\",\"rel_bytes\":\"bad\"}" fw) 400)
      (cf-assert-eq! "q-relok" (%dispatch-code "POST" "/v1/emmu/sessions/quota/admit" "{\"tenant_domain\":101,\"action\":\"release\",\"rel_sessions\":1,\"rel_bytes\":4096,\"rel_tokens\":64}" fw) 200)
      ;; Signal route fail-closed checks
      (cf-assert-eq! "s-badj"  (%dispatch-code "POST" "/v1/emmu/sessions/signal/trigger" "{" fw) 400)
      (cf-assert-eq! "s-t0"    (%dispatch-code "POST" "/v1/emmu/sessions/signal/trigger" "{\"tenant_domain\":0}" fw) 403)
      (cf-assert-eq! "s-quar"  (%dispatch-code "POST" "/v1/emmu/sessions/signal/trigger" "{\"tenant_domain\":999}" fw) 403)
      (cf-assert-eq! "s-kill"  (%dispatch-code "POST" "/v1/emmu/sessions/signal/trigger" "{\"tenant_domain\":101,\"signal\":\"SIGKILL\"}" fw) 400)
      (cf-assert-eq! "s-num"   (%dispatch-code "POST" "/v1/emmu/sessions/signal/trigger" "{\"tenant_domain\":101,\"signal\":123}" fw) 400)))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true!  "p8-sealed" (emmu-observability-quota-serving-sealed?))
    (cf-assert-true!  "p8-route"  (oqd-route-admitted? "GET" (if (fx= (fxand (fx+ wid iter) 1) 0) "/v1/emmu/healthz" "/v1/emmu/metrics")))
    (cf-assert-false! "p8-badact" (oqd-quota-action-admitted? "evil"))
    (cf-assert-eq!    "p8-badsig" (oqd-parse-signal-kind "SIGKILL") 'invalid))

  check-state!:
  (lambda (st tag)
    (let ((rc    (cf-state-int  st "routeCount"))
          (ac    (cf-state-int  st "actionCount"))
          (adm   (cf-state-int  st "admittedCalls"))
          (rej   (cf-state-int  st "rejectedCalls"))
          (byp?  (cf-state-bool st "zeroTenantOrBadActionAdmitted"))
          (seal? (cf-state-bool st "routerSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":rc") rc 5)
      (cf-assert-eq!    (string-append tag ":ac") ac 3)
      (cf-assert-true!  (string-append tag ":nonneg") (and (fx>= adm 0) (fx>= rej 0)))
      (cf-assert-false! (string-append tag ":no-byp") byp?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (emmu-observability-quota-serving-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerHttpPlaneEmmuOqdServingSafetySpec. args))
