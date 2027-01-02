;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/emmu-audit-policy-serving.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ServerHttpPlaneAuditPolicyServingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-http-plane-audit-policy-serving-safety"
  source-path:          "server/http-plane/emmu-audit-policy-serving.ss"
  boundary-probe-id:    "server-http-plane-audit-policy-serving-safety:bounds"
  concurrency-probe-id: "server-http-plane-audit-policy-serving-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. O(1) event-kind LUT parsing
    (cf-assert-eq! "ek-admit"  (emmu-audit-parse-event-kind "quota-admit")   'quota-admit)
    (cf-assert-eq! "ek-reject" (emmu-audit-parse-event-kind "quota-reject")  'quota-reject)
    (cf-assert-eq! "ek-reload" (emmu-audit-parse-event-kind "policy-reload") 'policy-reload)
    (cf-assert-eq! "ek-sighup" (emmu-audit-parse-event-kind "sighup-reload") 'sighup-reload)
    (cf-assert-eq! "ek-drain"  (emmu-audit-parse-event-kind "drain-seal")    'drain-seal)
    (cf-assert-eq! "ek-note"   (emmu-audit-parse-event-kind "operator-note") 'operator-note)
    (cf-assert-false! "ek-bad" (emmu-audit-parse-event-kind "forged-kind"))
    (cf-assert-false! "ek-int" (emmu-audit-parse-event-kind 42))

    ;; 2. Zero-alloc CRLF / control-byte detail fencing
    (cf-assert-true!  "det-ok"      (emmu-audit-detail-safe? "scale-up-sessions"))
    (cf-assert-true!  "det-max"     (emmu-audit-detail-safe? (make-string +emmu-audit-max-detail-bytes+ #\a)))
    (cf-assert-false! "det-empty"   (emmu-audit-detail-safe? ""))
    (cf-assert-false! "det-over"    (emmu-audit-detail-safe? (make-string (+ +emmu-audit-max-detail-bytes+ 1) #\a)))
    (cf-assert-false! "det-lf"      (emmu-audit-detail-safe? "ok\n{\"forged\":true}"))
    (cf-assert-false! "det-cr"      (emmu-audit-detail-safe? "ok\rbad"))
    (cf-assert-false! "det-del"     (emmu-audit-detail-safe? (string #\a (integer->char 127))))
    (cf-assert-false! "det-nonstr"  (emmu-audit-detail-safe? 99))

    ;; 3. O(1) route resolver
    (cf-assert-eq! "rt-verify" (emmu-audit-route-resolve "GET"  "/v1/emmu/audit/verify")     'audit-verify)
    (cf-assert-eq! "rt-telem"  (emmu-audit-route-resolve "GET"  "/v1/emmu/policy/telemetry") 'policy-telemetry)
    (cf-assert-eq! "rt-append" (emmu-audit-route-resolve "POST" "/v1/emmu/audit/append")     'audit-append)
    (cf-assert-eq! "rt-reload" (emmu-audit-route-resolve "POST" "/v1/emmu/policy/reload")    'policy-reload)
    (cf-assert-false! "rt-bad-m" (emmu-audit-route-resolve "POST" "/v1/emmu/audit/verify"))
    (cf-assert-false! "rt-bad-p" (emmu-audit-route-resolve "GET"  "/v1/emmu/unknown"))

    ;; 4. Live route dispatch over isolated scratch audit directory
    (cf-assert-rejects! "reset-bad-dir"
      (lambda () (reset-emmu-audit-policy-serving! audit-dir: "")))
    (let ((dir (runtime-scratch-path "kontinuum-audit-policy-conformance")))
      (reset-emmu-audit-policy-serving! audit-dir: dir policy-epoch: 1 max-sessions: 2)
      (cf-assert-true! "ctrl-nonfalse" (not (not (current-emmu-audit-policy-controller))))
      (cf-assert-false! "disp-unknown" (dispatch-emmu-audit-policy-route "GET" "/v1/unknown" ""))

      (let-values (((c1 _ct1 _b1) (dispatch-emmu-audit-policy-route "GET" "/v1/emmu/audit/verify" "")))
        (cf-assert-eq! "verify-200" c1 200))
      (let-values (((c2 _ct2 _b2) (dispatch-emmu-audit-policy-route "GET" "/v1/emmu/policy/telemetry" "")))
        (cf-assert-eq! "telem-200" c2 200))

      ;; Append rejections + valid append
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/audit/append" "not-json")))
        (cf-assert-eq! "app-badjson-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/audit/append" "{\"tenant_domain\":0}")))
        (cf-assert-eq! "app-tenant0-403" c 403))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/audit/append" "{\"tenant_domain\":7}" firewall-quarantined?-fn: (lambda (t) (= t 7)))))
        (cf-assert-eq! "app-fw-403" c 403))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/audit/append" "{\"tenant_domain\":7,\"http_status\":999}")))
        (cf-assert-eq! "app-badstat-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/audit/append" "{\"tenant_domain\":7,\"event_kind\":\"forged\"}")))
        (cf-assert-eq! "app-badkind-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/audit/append" "{\"tenant_domain\":7,\"detail\":\"bad\\nline\"}")))
        (cf-assert-eq! "app-baddet-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/audit/append" "{\"tenant_domain\":7,\"event_kind\":\"operator-note\",\"detail\":\"clean-entry\"}")))
        (cf-assert-eq! "app-ok-200" c 200))

      ;; Policy reload rejections + valid hot-reload
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/policy/reload" "not-json")))
        (cf-assert-eq! "rel-badjson-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/policy/reload" "{\"tenant_domain\":0}")))
        (cf-assert-eq! "rel-tenant0-403" c 403))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/policy/reload" "{\"tenant_domain\":7}" firewall-quarantined?-fn: (lambda (t) (= t 7)))))
        (cf-assert-eq! "rel-fw-403" c 403))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/policy/reload" "{\"tenant_domain\":7,\"max_sessions\":\"bad\"}")))
        (cf-assert-eq! "rel-badparam-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/policy/reload" "{\"tenant_domain\":7,\"policy_epoch\":2,\"detail\":\"bad\\nline\"}")))
        (cf-assert-eq! "rel-baddet-400" c 400))
      (let-values (((c _ct _b) (dispatch-emmu-audit-policy-route "POST" "/v1/emmu/policy/reload" "{\"tenant_domain\":7,\"policy_epoch\":2,\"max_sessions\":4,\"detail\":\"scale-up\"}")))
        (cf-assert-eq! "rel-ok-200" c 200))))

  state-check!:
  (lambda (st _idx)
    (let* ((rt (cf-jint  (cf-jref st "routeTag")))
           (ek (cf-jint  (cf-jref st "eventKindTag")))
           (dl (cf-jint  (cf-jref st "detailLen")))
           (cl (cf-jbool (cf-jref st "detailClean")))
           (hs (cf-jint  (cf-jref st "httpStatus")))
           (uo (cf-jbool (cf-jref st "unsafeObserved")))
           (m  (if (fx<= rt 2) "GET" "POST"))
           (p  (case rt
                 ((1) "/v1/emmu/audit/verify")
                 ((2) "/v1/emmu/policy/telemetry")
                 ((3) "/v1/emmu/audit/append")
                 (else "/v1/emmu/policy/reload")))
           (ek-s (case ek
                   ((1) "quota-admit")
                   ((2) "quota-reject")
                   ((3) "policy-reload")
                   ((4) "sighup-reload")
                   ((5) "drain-seal")
                   (else "operator-note"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-clean"     cl)
      (cf-assert-true!  "st-hs-range"  (and (fx>= hs 100) (fx<= hs 599)))
      (cf-assert-true!  "st-route-ok"  (symbol? (emmu-audit-route-resolve m p)))
      (cf-assert-true!  "st-ek-ok"     (symbol? (emmu-audit-parse-event-kind ek-s)))
      (cf-assert-true!  "st-det-ok"    (emmu-audit-detail-safe? (make-string dl #\x)))))

  concurrency-step!:
  (lambda (wid it)
    (let ((sel (fxmodulo (fx+ wid it) 4)))
      (cf-assert-true! "w-ek" (symbol? (emmu-audit-parse-event-kind "policy-reload")))
      (cf-assert-true! "w-det" (emmu-audit-detail-safe? "clean-concurrent-note"))
      (cf-assert-false! "w-crlf" (emmu-audit-detail-safe? "a\nb"))
      (cf-assert-true! "w-rt"
        (symbol? (emmu-audit-route-resolve
                   (if (fx< sel 2) "GET" "POST")
                   (case sel
                     ((0) "/v1/emmu/audit/verify")
                     ((1) "/v1/emmu/policy/telemetry")
                     ((2) "/v1/emmu/audit/append")
                     (else "/v1/emmu/policy/reload")))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((dl (cf-jint  (cf-jref final-st "detailLen")))
          (cl (cf-jbool (cf-jref final-st "detailClean"))))
      (cf-assert-false! "attack-bad-kind-blocked" (emmu-audit-parse-event-kind "forged-kind"))
      (cf-assert-false! "attack-crlf-blocked" (and cl (emmu-audit-detail-safe? "x\ny")))
      (cf-assert-false! "attack-overlong-blocked" (emmu-audit-detail-safe? (make-string dl #\z))))))

(def (main . args)
  (conformance-funflow-main! ServerHttpPlaneAuditPolicyServingSafetySpec. args))
