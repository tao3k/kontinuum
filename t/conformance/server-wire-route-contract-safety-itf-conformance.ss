;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/wire/route-contract.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/wire/route-contract)

(include "conformance-funflow-runner.ss")

(.def (ServerWireRouteContractSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-wire-route-contract-safety"
  source-path:          "server/wire/route-contract.ss"
  boundary-probe-id:    "server-wire-route-contract-safety:bounds"
  concurrency-probe-id: "server-wire-route-contract-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) route & wire-format sets
    (cf-assert-true!  "rc-sealed" (route-contract-sealed?))
    (cf-assert-eq!    "rc-cnt"    (route-contract-admitted-count) 5)
    (cf-assert-true!  "cr-chat"   (canonical-client-route? "/v1/chat/completions"))
    (cf-assert-true!  "cr-comp"   (canonical-client-route? "/v1/completions"))
    (cf-assert-false! "cr-hlth"   (canonical-client-route? "/health"))
    (cf-assert-true!  "ar-hlth"   (admitted-server-route? "/health"))
    (cf-assert-true!  "ar-mods"   (admitted-server-route? "/v1/models"))
    (cf-assert-true!  "ar-metr"   (admitted-server-route? "/metrics"))
    (cf-assert-false! "ar-unk"    (admitted-server-route? "/admin/exec"))
    (cf-assert-eq!    "ar-ass"    (assert-admitted-server-route! "/health") "/health")
    (cf-assert-true!  "ar-rej"    (cf-rejects-error? (lambda () (assert-admitted-server-route! "/admin"))))
    (cf-assert-true!  "wf-cc"     (route-contract-wire-format-valid? "compact-canonical"))
    (cf-assert-true!  "wf-sj"     (route-contract-wire-format-valid? "sorted-json"))
    (cf-assert-true!  "wf-cs"     (route-contract-wire-format-valid? "canonical-sexpr"))
    (cf-assert-false! "wf-bad"    (route-contract-wire-format-valid? "xml"))
    (cf-assert-false! "wf-sym"    (route-contract-wire-format-valid? 'sorted-json))

    ;; 2. Fail-closed single-probe JSON field extractors
    (let ((ht (hash ("i" 42) ("i_fl" 42.0) ("b" #t) ("b_s" "true") ("f" 0.5) ("f_nan" +nan.0) ("s" "ok") ("s_n" 7))))
      (cf-assert-eq! "oi-ok"  (rc-opt-exact-int ht "i" 0 0 100) 42)
      (cf-assert-eq! "oi-def" (rc-opt-exact-int ht "miss" 9 0 100) 9)
      (cf-assert-eq! "oi-fl"  (rc-opt-exact-int ht "i_fl" 0 0 100) 'invalid)
      (cf-assert-eq! "oi-oob" (rc-opt-exact-int ht "i" 0 0 10) 'invalid)
      (cf-assert-eq! "oi-nht" (rc-opt-exact-int 'bad "i" 0 0 100) 'invalid)
      (cf-assert-eq! "ob-ok"  (rc-opt-bool ht "b" #f) #t)
      (cf-assert-eq! "ob-def" (rc-opt-bool ht "miss" #f) #f)
      (cf-assert-eq! "ob-str" (rc-opt-bool ht "b_s" #f) 'invalid)
      (cf-assert-eq! "ob-nht" (rc-opt-bool 'bad "b" #f) 'invalid)
      (cf-assert-true! "of-ok" (= (rc-opt-finite-float ht "f" 0.0 0.0 1.0) 0.5))
      (cf-assert-true! "of-df" (= (rc-opt-finite-float ht "miss" 0.25 0.0 1.0) 0.25))
      (cf-assert-eq! "of-nan" (rc-opt-finite-float ht "f_nan" 0.0 0.0 1.0) 'invalid)
      (cf-assert-eq! "of-oob" (rc-opt-finite-float ht "f" 0.0 0.6 1.0) 'invalid)
      (cf-assert-eq! "os-ok"  (rc-opt-string ht "s" "d") "ok")
      (cf-assert-eq! "os-def" (rc-opt-string ht "miss" "d") "d")
      (cf-assert-eq! "os-bad" (rc-opt-string ht "s_n" "d") 'invalid)
      (cf-assert-true!  "any-t" (rc-any-invalid? '(1 invalid 2)))
      (cf-assert-false! "any-f" (rc-any-invalid? '(1 2 3))))

    ;; 3. Substring, query string, HTTP request line, zero-alloc query int, single-segment tail
    (cf-assert-eq!    "sc-at"  (rc-string-contains-at "abcdef" "cd" 0) 2)
    (cf-assert-eq!    "sc-e0"  (rc-string-contains-at "abc" "" 1) 1)
    (cf-assert-false! "sc-no"  (rc-string-contains-at "abc" "zz" 0))
    (cf-assert-false! "sc-neg" (rc-string-contains-at "abc" "a" -1))
    (cf-assert-true!  "sc-ok"  (rc-string-contains? "hello world" "world"))
    (cf-assert-false! "sc-fls" (rc-string-contains? "hello world" "mars"))

    (cf-assert-eq! "qs-ok"   (rc-query-string "GET /v1/models?foo=bar&k=val HTTP/1.1" "k" "def") "val")
    (cf-assert-eq! "qs-frag" (rc-query-string "/p?k=abc#frag" "k" "def") "abc")
    (cf-assert-eq! "qs-miss" (rc-query-string "/p?foo=1" "k" "def") "def")
    (cf-assert-eq! "qs-ekey" (rc-query-string "/p?=val" "" "def") "def")

    (cf-assert-true!  "rl-ok"  (rc-http-request-line-match? "POST /v1/chat/completions HTTP/1.1" "POST" "/v1/chat/completions"))
    (cf-assert-true!  "rl-q"   (rc-http-request-line-match? "GET /health?v=1 HTTP/1.1" "GET" "/health"))
    (cf-assert-false! "rl-suf" (rc-http-request-line-match? "GET /healthz HTTP/1.1" "GET" "/health"))
    (cf-assert-false! "rl-em"  (rc-http-request-line-match? " /health" "" "/health"))
    (cf-assert-false! "rl-ep"  (rc-http-request-line-match? "GET  HTTP/1.1" "GET" ""))

    (cf-assert-eq! "qi-ok"   (rc-query-exact-int "/p?a=1&n=123#frag" "n" 0 0 500) 123)
    (cf-assert-eq! "qi-neg"  (rc-query-exact-int "/p?n=-5" "n" 0 -10 10) -5)
    (cf-assert-eq! "qi-ng0"  (rc-query-exact-int "/p?n=-0" "n" 0 0 10) 'invalid)
    (cf-assert-eq! "qi-oob"  (rc-query-exact-int "/p?n=999" "n" 0 0 500) 'invalid)
    (cf-assert-eq! "qi-alp"  (rc-query-exact-int "/p?n=12a" "n" 0 0 500) 'invalid)
    (cf-assert-eq! "qi-emp"  (rc-query-exact-int "/p?n=" "n" 0 0 500) 'invalid)
    (cf-assert-eq! "qi-def"  (rc-query-exact-int "/p?m=1" "n" 7 0 500) 7)
    (cf-assert-eq! "qi-ekey" (rc-query-exact-int "/p?=5" "" 7 0 500) 7)

    (cf-assert-eq!    "st-ok"  (rc-single-segment-tail "/v1/items/" "/v1/items/abc-1") "abc-1")
    (cf-assert-false! "st-sl"  (rc-single-segment-tail "/v1/items/" "/v1/items/a/b"))
    (cf-assert-false! "st-dd"  (rc-single-segment-tail "/v1/items/" "/v1/items/.."))
    (cf-assert-false! "st-dot" (rc-single-segment-tail "/v1/items/" "/v1/items/."))
    (cf-assert-false! "st-bs"  (rc-single-segment-tail "/v1/items/" "/v1/items/a\\b"))
    (cf-assert-false! "st-nul" (rc-single-segment-tail "/v1/items/" (string-append "/v1/items/a" (string #\nul))))
    (cf-assert-false! "st-q"   (rc-single-segment-tail "/v1/items/" "/v1/items/a?x=1"))

    ;; 4. Canonical generate request envelope validation (valid & fail-closed rejections)
    (cf-assert-false! "vr-ok" (validate-canonical-generate-request
                                (hash ("model" "qwen") ("prompt" "hi") ("n" 2)
                                      ("stop" '("END"))
                                      ("stream_options" (hash ("include_usage" #t)))
                                      ("kv_scope" (hash ("domain" "d1") ("principal" "p1")))
                                      ("c4_shield" #t)
                                      ("agent_shield" (hash ("enabled" #t) ("sort_tools" #t)))
                                      ("kv_cartridge" (hash ("id" "c1") ("pin" #t) ("ttl_ms" 1000)))
                                      ("context_graph" (hash ("root_id" "r0") ("wire_format" "sorted-json")
                                                             ("mutated_ids" '("m1")) ("compact_tail" #t)))
                                      ("fact_updates" (list (hash ("id" "f1") ("valid" #t)
                                                                  ("derivations" (list (hash ("conclusion" "c") ("premises" '("p")))))))))))
    (cf-assert-false! "vr-dr" (validate-canonical-generate-request
                                (hash ("decision_request"
                                       (hash ("state" (hash ("anchor" "s") ("delta" "d")))
                                             ("question" "pick?")
                                             ("options" '("A" "B"))
                                             ("min_confidence" 0.8)
                                             ("escalation_max_tokens" 32)
                                             ("fact_labels" '("fa" "fb")))))))
    (cf-assert-false! "vr-cc" (validate-canonical-generate-request
                                (hash ("causal_context"
                                       (hash ("query_digest" 99)
                                             ("query_cut" (hash ("valid_time" 1) ("knowledge_time" 2)))
                                             ("dep_keys" '("k1" 2))
                                             ("producer_digest" (hash ("weights_id" 1))))))))
    (cf-assert-true! "vr-nht"  (string? (validate-canonical-generate-request "not-obj")))
    (cf-assert-true! "vr-n0"   (string? (validate-canonical-generate-request (hash ("n" 0)))))
    (cf-assert-true! "vr-n17"  (string? (validate-canonical-generate-request (hash ("n" 17)))))
    (cf-assert-true! "vr-ncc"  (string? (validate-canonical-generate-request
                                          (hash ("n" 2)
                                                ("causal_context" (hash ("query_digest" 1)
                                                                        ("query_cut" (hash ("valid_time" 1) ("knowledge_time" 1)))))))))
    (cf-assert-true! "vr-stp"  (string? (validate-canonical-generate-request (hash ("stop" '("a" "b" "c" "d" "e"))))))
    (cf-assert-true! "vr-c4"   (string? (validate-canonical-generate-request (hash ("c4_shield" "true")))))
    (cf-assert-true! "vr-cgw"  (string? (validate-canonical-generate-request (hash ("context_graph" (hash ("root_id" "r") ("wire_format" "bad")))))))
    (cf-assert-true! "vr-dr1"  (string? (validate-canonical-generate-request (hash ("decision_request" (hash ("state" "s") ("question" "q") ("options" '("A"))))))))
    (cf-assert-true! "vr-drc"  (string? (validate-canonical-generate-request (hash ("n" 2) ("decision_request" (hash ("state" "s") ("question" "q") ("options" '("A" "B"))))))))
    (cf-assert-true! "vr-cir"  (string? (validate-canonical-generate-request (hash ("causal_ir" 123)))))
    (cf-assert-true! "vr-so"   (string? (validate-canonical-generate-request (hash ("stream_options" (hash ("include_usage" "yes")))))))
    (cf-assert-true! "vr-fu"   (string? (validate-canonical-generate-request (hash ("fact_updates" (list (hash ("id" ""))))))))
    (cf-assert-true! "vr-kc"   (string? (validate-canonical-generate-request (hash ("kv_cartridge" (hash ("id" "c") ("ttl_ms" 0))))))))

  concurrency-check!:
  (lambda ()
    (let ((req (hash ("model" "qwen") ("prompt" "hi") ("c4_shield" #t))))
      (let ((ts (let lp ((i 0) (acc '()))
                  (if (>= i 8) acc
                      (lp (+ i 1)
                          (cons (spawn
                                  (lambda ()
                                    (let run ((j 0))
                                      (when (< j 60)
                                        (unless (route-contract-sealed?)
                                          (error "concurrency: unsealed"))
                                        (unless (admitted-server-route? "/v1/chat/completions")
                                          (error "concurrency: route"))
                                        (unless (= (rc-query-exact-int "/p?x=42#h" "x" 0 0 100) 42)
                                          (error "concurrency: qint"))
                                        (when (validate-canonical-generate-request req)
                                          (error "concurrency: req"))
                                        (run (+ j 1))))))
                                acc))))))
        (for-each thread-join! ts))))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "admittedRouteCount"))
          (bad? (cf-state-bool st "travOrBadEnvelopeAdmitted"))
          (sld? (cf-state-bool st "routeContractSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 5)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerWireRouteContractSafetySpec. args))
