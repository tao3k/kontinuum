;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/cluster-gateway/controlplane-protocol-base.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .call .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base)

(include "conformance-funflow-runner.ss")

(def (%str-has? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (let lp ((i 0))
      (cond
        ((fx> (fx+ i nn) hn) #f)
        ((string=? (substring hay i (fx+ i nn)) needle) #t)
        (else (lp (fx+ i 1)))))))

(.def (ServerIdwrMeshControlplaneBaseSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-idwr-mesh-controlplane-base-safety"
  source-path:          "server/http-plane/features/cluster-gateway/controlplane-protocol-base.ss"
  boundary-probe-id:    "server-idwr-mesh-controlplane-base-safety:bounds"
  concurrency-probe-id: "server-idwr-mesh-controlplane-base-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. O(1) HTTP status-line LUT across all 7 known codes + fallback
    (cf-assert-true!  "st-200-k" (controlplane-status-code-known? 200))
    (cf-assert-true!  "st-400-k" (controlplane-status-code-known? 400))
    (cf-assert-true!  "st-403-k" (controlplane-status-code-known? 403))
    (cf-assert-true!  "st-404-k" (controlplane-status-code-known? 404))
    (cf-assert-true!  "st-409-k" (controlplane-status-code-known? 409))
    (cf-assert-true!  "st-429-k" (controlplane-status-code-known? 429))
    (cf-assert-true!  "st-503-k" (controlplane-status-code-known? 503))
    (cf-assert-false! "st-418-u" (controlplane-status-code-known? 418))
    (cf-assert-false! "st-str-u" (controlplane-status-code-known? "200"))
    (cf-assert-eq!    "sl-200"   (controlplane-status-line 200) "200 OK")
    (cf-assert-eq!    "sl-400"   (controlplane-status-line 400) "400 Bad Request")
    (cf-assert-eq!    "sl-403"   (controlplane-status-line 403) "403 Forbidden")
    (cf-assert-eq!    "sl-404"   (controlplane-status-line 404) "404 Not Found")
    (cf-assert-eq!    "sl-409"   (controlplane-status-line 409) "409 Conflict")
    (cf-assert-eq!    "sl-429"   (controlplane-status-line 429) "429 Too Many Requests")
    (cf-assert-eq!    "sl-503"   (controlplane-status-line 503) "503 Service Unavailable")
    (cf-assert-eq!    "sl-500"   (controlplane-status-line 418) "500 Internal Server Error")
    (cf-assert-eq!    "sl-nonfx" (controlplane-status-line "200") "500 Internal Server Error")
    (cf-assert-eq!    "poo-sl"   (.call ControlPlaneProtocolBase. status-line 200) "200 OK")
    (cf-assert-eq!    "poo-val"  (.call ControlPlaneProtocolBase. validate! 'ok) 'ok)

    ;; 2. Reload path safety scanner (traversal, control chars, empty, non-string)
    (cf-assert-true!  "path-ok-rel"   (controlplane-reload-path-safe? "config/router.json"))
    (cf-assert-true!  "path-ok-dot"   (controlplane-reload-path-safe? "./router.json"))
    (cf-assert-true!  "path-ok-end."  (controlplane-reload-path-safe? "router."))
    (cf-assert-false! "path-empty"    (controlplane-reload-path-safe? ""))
    (cf-assert-false! "path-non-str"  (controlplane-reload-path-safe? 42))
    (cf-assert-false! "path-dotdot"   (controlplane-reload-path-safe? "../etc/passwd"))
    (cf-assert-false! "path-mid-dd"   (controlplane-reload-path-safe? "a/../b.json"))
    (cf-assert-false! "path-nul"      (controlplane-reload-path-safe? (string #\a (integer->char 0) #\b)))
    (cf-assert-false! "path-lf"       (controlplane-reload-path-safe? "a\nb.json"))
    (cf-assert-false! "path-ctrl-31"  (controlplane-reload-path-safe? (string #\a (integer->char 31))))
    (cf-assert-true!  "path-space-32" (controlplane-reload-path-safe? "a b.json"))

    ;; 3. Prometheus metric name, type & spec validators (boundary ASCII checks)
    (cf-assert-true!  "mn-alpha-AZ" (controlplane-metric-name-valid? "AZaz_09:x"))
    (cf-assert-true!  "mn-start-z"  (controlplane-metric-name-valid? "z0"))
    (cf-assert-true!  "mn-start-_"  (controlplane-metric-name-valid? "_metric"))
    (cf-assert-true!  "mn-start-:"  (controlplane-metric-name-valid? ":metric"))
    (cf-assert-false! "mn-empty"    (controlplane-metric-name-valid? ""))
    (cf-assert-false! "mn-non-str"  (controlplane-metric-name-valid? 'sym))
    (cf-assert-false! "mn-digit0"   (controlplane-metric-name-valid? "0metric"))
    (cf-assert-false! "mn-at0"      (controlplane-metric-name-valid? "@metric"))
    (cf-assert-false! "mn-brack0"   (controlplane-metric-name-valid? "[metric"))
    (cf-assert-false! "mn-tick0"    (controlplane-metric-name-valid? "`metric"))
    (cf-assert-false! "mn-brace0"   (controlplane-metric-name-valid? "{metric"))
    (cf-assert-false! "mn-dash"     (controlplane-metric-name-valid? "bad-metric"))
    (cf-assert-false! "mn-slash"    (controlplane-metric-name-valid? "a/b"))
    (cf-assert-false! "mn-semi"     (controlplane-metric-name-valid? "a;b"))
    (cf-assert-false! "mn-lf"       (controlplane-metric-name-valid? "a\nb"))
    (cf-assert-false! "mn-brace-in" (controlplane-metric-name-valid? "a{b"))

    (cf-assert-true!  "mt-counter"   (controlplane-metric-type-valid? "counter"))
    (cf-assert-true!  "mt-gauge"     (controlplane-metric-type-valid? "gauge"))
    (cf-assert-true!  "mt-histogram" (controlplane-metric-type-valid? "histogram"))
    (cf-assert-true!  "mt-summary"   (controlplane-metric-type-valid? "summary"))
    (cf-assert-true!  "mt-untyped"   (controlplane-metric-type-valid? "untyped"))
    (cf-assert-false! "mt-bad"       (controlplane-metric-type-valid? "bogus"))
    (cf-assert-false! "mt-non-str"   (controlplane-metric-type-valid? 'counter))

    (cf-assert-true!  "ms-valid-int" (controlplane-metric-spec-valid? '("kont_ok" "counter" 7)))
    (cf-assert-true!  "ms-valid-fl"  (controlplane-metric-spec-valid? '("kont_g" "gauge" 2.5)))
    (cf-assert-false! "ms-not-pair"  (controlplane-metric-spec-valid? 1))
    (cf-assert-false! "ms-len-1"     (controlplane-metric-spec-valid? '("kont_ok")))
    (cf-assert-false! "ms-len-2"     (controlplane-metric-spec-valid? '("kont_ok" "counter")))
    (cf-assert-false! "ms-len-4"     (controlplane-metric-spec-valid? '("kont_ok" "counter" 1 2)))
    (cf-assert-false! "ms-bad-name"  (controlplane-metric-spec-valid? '("bad-name" "counter" 1)))
    (cf-assert-false! "ms-bad-type"  (controlplane-metric-spec-valid? '("kont_ok" "bogus" 1)))
    (cf-assert-false! "ms-nan"       (controlplane-metric-spec-valid? '("kont_ok" "gauge" +nan.0)))
    (cf-assert-false! "ms-inf"       (controlplane-metric-spec-valid? '("kont_ok" "gauge" +inf.0)))
    (cf-assert-false! "ms-str-val"   (controlplane-metric-spec-valid? '("kont_ok" "gauge" "1")))

    ;; 4. Single-pass format-metrics emitter + fail-closed rejection
    (let ((txt (.call ControlPlaneProtocolBase. format-metrics
                      '(("kont_req_total" "counter" 12)
                        ("kont_lat_ms" "gauge" 3.5)))))
      (cf-assert-eq! "prom-out"
                     txt
                     "# TYPE kont_req_total counter\nkont_req_total 12\n# TYPE kont_lat_ms gauge\nkont_lat_ms 3.5\n"))
    (cf-assert-eq!   "prom-empty"   (.call ControlPlaneProtocolBase. format-metrics '()) "")
    (cf-assert-true! "prom-nonlist" (cf-rejects-error? (lambda () (.call ControlPlaneProtocolBase. format-metrics 42))))
    (cf-assert-true! "prom-inject"  (cf-rejects-error? (lambda () (.call ControlPlaneProtocolBase. format-metrics '(("a\nb" "counter" 1))))))
    (cf-assert-true! "prom-nan-err" (cf-rejects-error? (lambda () (.call ControlPlaneProtocolBase. format-metrics '(("kont_x" "gauge" +nan.0))))))

    ;; 5. Direct HTTP reload handler fail-closed guards (403 admin, 400 unsafe_reload_path, 400 missing_path_or_spec)
    (let ((p1 (open-output-string))
          (p2 (open-output-string))
          (p3 (open-output-string)))
      (.call ControlPlaneProtocolBase. handle-reload-http! #f p1 "{\"path\":\"../escape.json\"}" #f)
      (.call ControlPlaneProtocolBase. handle-reload-http! #f p2 "{\"path\":\"../escape.json\"}" #t)
      (.call ControlPlaneProtocolBase. handle-reload-http! #f p3 "{}" #t)
      (let ((s1 (get-output-string p1))
            (s2 (get-output-string p2))
            (s3 (get-output-string p3)))
        (cf-assert-true! "http-403-hdr"   (%str-has? s1 "403 Forbidden"))
        (cf-assert-true! "http-403-body"  (%str-has? s1 "admin_required"))
        (cf-assert-true! "http-400-hdr"   (%str-has? s2 "400 Bad Request"))
        (cf-assert-true! "http-unsafe-p"  (%str-has? s2 "unsafe_reload_path"))
        (cf-assert-true! "http-missing-p" (%str-has? s3 "missing_path_or_spec")))))

  state-check!:
  (lambda (st _idx)
    (let* ((code   (cf-jint  (cf-jref st "statusCode")))
           (known? (cf-jbool (cf-jref st "statusKnown")))
           (path?  (cf-jbool (cf-jref st "reloadPathSafe")))
           (met?   (cf-jbool (cf-jref st "metricValid")))
           (uo     (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-known"     (and known? (controlplane-status-code-known? code)))
      (cf-assert-true!  "st-path"      (and path? (controlplane-reload-path-safe? "mesh/policy.json")))
      (cf-assert-true!  "st-met"       (and met? (controlplane-metric-spec-valid? (list "kont_status" "gauge" code))))
      (let ((txt (.call ControlPlaneProtocolBase. format-metrics (list (list "kont_status" "gauge" code)))))
        (cf-assert-true! "st-prom-nonempty" (fx> (string-length txt) 10)))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((codes '#(200 400 403 404 409 429 503))
           (code  (vector-ref codes (fxmodulo (fx+ wid it) 7)))
           (txt   (.call ControlPlaneProtocolBase. format-metrics
                         (list (list "kont_worker_code" "gauge" code)))))
      (cf-assert-true! "w-known" (controlplane-status-code-known? code))
      (cf-assert-true! "w-sl"    (fx> (string-length (controlplane-status-line code)) 5))
      (cf-assert-true! "w-path"  (controlplane-reload-path-safe? "config/live.json"))
      (cf-assert-true! "w-prom"  (fx> (string-length txt) 15))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((code (cf-jint (cf-jref final-st "statusCode"))))
      (cf-assert-false! "atk-unknown-code" (controlplane-status-code-known? code))
      (cf-assert-eq!    "atk-fallback-500" (controlplane-status-line code) "500 Internal Server Error")
      (cf-assert-false! "atk-dotdot-path"  (controlplane-reload-path-safe? "../../etc/shadow"))
      (cf-assert-true!  "atk-bad-metric"
                        (cf-rejects-error?
                          (lambda ()
                            (.call ControlPlaneProtocolBase. format-metrics
                                   '(("bad\ninject" "counter" 1)))))))))

(def (main . args)
  (conformance-funflow-main! ServerIdwrMeshControlplaneBaseSafetySpec. args))
