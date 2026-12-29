;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/delimited-gateway/stratum-graph-wire.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/stratum-graph-wire)

(include "conformance-funflow-runner.ss")

(def (%make-valid-cg (wf : :string) (defeat : :list))
  (hash ("root_id" "n-focus")
        ("wire_format" wf)
        ("defeated_ids" defeat)
        ("nodes"
         (list
           (hash ("id" "n-sys") ("stratum" 0) ("version" 1) ("parents" '()) ("deps" '()) ("payload" "sys-root"))
           (hash ("id" "n-bad") ("stratum" 1) ("version" 1) ("parents" '("n-sys")) ("deps" '()) ("payload" "stale-fact"))
           (hash ("id" "n-dep") ("stratum" 1) ("version" 1) ("parents" '("n-bad")) ("deps" '("n-bad")) ("payload" "derived-stale"))
           (hash ("id" "n-focus") ("stratum" 2) ("version" 2) ("parents" '("n-sys" "n-bad")) ("deps" '()) ("payload" "live-focus"))))))

(.def (ServerStratumGraphWireSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-stratum-graph-wire-safety"
  source-path:          "server/http-plane/features/delimited-gateway/stratum-graph-wire.ss"
  boundary-probe-id:    "server-stratum-graph-wire-safety:bounds"
  concurrency-probe-id: "server-stratum-graph-wire-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed constants & O(1) wire-format LUT
    (cf-assert-true!  "wire-sealed"  (idwr-stratum-graph-wire-sealed?))
    (cf-assert-eq!    "max-nodes"    +idwr-max-context-graph-nodes+ 256)
    (cf-assert-true!  "fmt-cc"       (idwr-stratum-graph-wire-format-known? "compact-canonical"))
    (cf-assert-true!  "fmt-sj"       (idwr-stratum-graph-wire-format-known? "sorted-json"))
    (cf-assert-true!  "fmt-cs"       (idwr-stratum-graph-wire-format-known? "canonical-sexpr"))
    (cf-assert-false! "fmt-bogus"    (idwr-stratum-graph-wire-format-known? "yaml"))
    (cf-assert-false! "fmt-sym"      (idwr-stratum-graph-wire-format-known? 'compact-canonical))

    ;; 2. Reset stats & fallback/prompt/plain-messages paths
    (reset-idwr-stratum-graph-stats!)
    (cf-assert-eq! "faults-0" (idwr-stratum-graph-fault-count) 0)
    (let-values (((ok1 w1 d1 _e1 _d1) (idwr-compile-request-turns-wire-with-defeats! #f "fallback-x")))
      (cf-assert-true! "fb-ok"  ok1)
      (cf-assert-eq!   "fb-val" w1 "fallback-x")
      (cf-assert-true! "fb-def" (null? d1)))
    (let-values (((ok2 w2 _ec _ed) (idwr-compile-request-turns-wire! (hash ("prompt" "hello-prompt")) "fb")))
      (cf-assert-true! "pmpt-ok"  ok2)
      (cf-assert-eq!   "pmpt-val" w2 "hello-prompt"))
    (let-values (((ok3 w3 _ec _ed)
                  (idwr-compile-request-turns-wire!
                    (hash ("messages" (list (hash ("role" "system") ("content" "S"))
                                            (hash ("role" "user") ("content" "U")))))
                    "fb")))
      (cf-assert-true! "msg-ok"   ok3)
      (cf-assert-true! "msg-len"  (fx> (string-length w3) 10)))

    ;; 3. Valid context_graph with DReD transitive defeat pruning (0% bleed) & trailing prompt
    (let-values (((ok4 w4 dreds ec4 _ed4)
                  (idwr-compile-request-turns-wire-with-defeats!
                    (hash ("context_graph" (%make-valid-cg "compact-canonical" '("n-bad")))
                          ("prompt" "final-q"))
                    "fb")))
      (cf-assert-true!  "cg-ok"       ok4)
      (cf-assert-eq!    "cg-ec"       ec4 "")
      (cf-assert-eq!    "cg-dred-n"   (length dreds) 2)
      (cf-assert-true!  "cg-wire-nz"  (fx> (string-length w4) 20))
      (cf-assert-false! "cg-no-bleed" (string-contains w4 "stale-fact"))
      (cf-assert-true!  "cg-has-live" (and (string-contains w4 "live-focus") #t))
      (cf-assert-true!  "cg-has-q"    (and (string-contains w4 "final-q") #t)))

    ;; 4. Alternate valid wire formats (`sorted-json`, `canonical-sexpr`)
    (let-values (((ok-sj w-sj _d _ec _ed)
                  (idwr-compile-request-turns-wire-with-defeats!
                    (hash ("context_graph" (%make-valid-cg "sorted-json" '())))
                    "fb")))
      (cf-assert-true! "sj-ok" ok-sj)
      (cf-assert-true! "sj-json" (and (string-contains w-sj "\"id\":\"n-focus\"") #t)))

    ;; 4b. Agent-shield stratification with volatile `<env>` & late system message relocation
    (let-values (((ok-sh w-sh _d-sh ec-sh _ed-sh)
                  (idwr-compile-request-turns-wire-with-defeats!
                    (hash ("agent_shield" (hash ("enabled" #t)))
                          ("messages"
                           (list (hash ("role" "system") ("content" "base-policy"))
                                 (hash ("role" "user") ("content" "<env>now=123</env>\nhello"))
                                 (hash ("role" "assistant") ("content" "ack"))
                                 (hash ("role" "system") ("content" "late-system-note"))
                                 (hash ("role" "user") ("content" "follow-up")))))
                    "fb")))
      (cf-assert-true! "sh-ok"  ok-sh)
      (cf-assert-eq!   "sh-ec"  ec-sh "")
      (cf-assert-true! "sh-len" (fx> (string-length w-sh) 20)))

    ;; 5. Fail-closed rejections: bad wire_format, empty nodes, dup node id, defeated root, cycle
    (let-values (((ok-wf _w _d ec-wf _ed)
                  (idwr-compile-request-turns-wire-with-defeats!
                    (hash ("context_graph" (%make-valid-cg "xml-bogus" '())))
                    "fb")))
      (cf-assert-false! "bad-wf-ok" ok-wf)
      (cf-assert-eq!    "bad-wf-ec" ec-wf "invalid-wire-format"))
    (let-values (((ok-em _w _d ec-em _ed)
                  (idwr-compile-request-turns-wire-with-defeats!
                    (hash ("context_graph" (hash ("root_id" "r") ("nodes" '()))))
                    "fb")))
      (cf-assert-false! "empty-ok" ok-em)
      (cf-assert-eq!    "empty-ec" ec-em "invalid-context-graph"))
    (let-values (((ok-dup _w _d ec-dup ed-dup)
                  (idwr-compile-request-turns-wire-with-defeats!
                    (hash ("context_graph"
                           (hash ("root_id" "n1")
                                 ("nodes" (list (hash ("id" "n1") ("stratum" 0) ("payload" "a"))
                                                (hash ("id" "n1") ("stratum" 1) ("payload" "b")))))))
                    "fb")))
      (cf-assert-false! "dup-ok"  ok-dup)
      (cf-assert-eq!    "dup-ec"  ec-dup "invalid-context-graph")
      (cf-assert-true!  "dup-msg" (and (string-contains ed-dup "duplicate") #t)))
    (let-values (((ok-dr _w dreds-dr ec-dr _ed)
                  (idwr-compile-request-turns-wire-with-defeats!
                    (hash ("context_graph" (%make-valid-cg "compact-canonical" '("n-focus"))))
                    "fb")))
      (cf-assert-false! "dred-root-ok" ok-dr)
      (cf-assert-eq!    "dred-root-ec" ec-dr "dred-cone-empty")
      (cf-assert-eq!    "dred-root-n"  (length dreds-dr) 1))
    (let-values (((ok-cyc _w _d ec-cyc ed-cyc)
                  (idwr-compile-request-turns-wire-with-defeats!
                    (hash ("context_graph"
                           (hash ("root_id" "a")
                                 ("nodes" (list (hash ("id" "a") ("stratum" 1) ("parents" '("b")) ("payload" "A"))
                                                (hash ("id" "b") ("stratum" 1) ("parents" '("a")) ("payload" "B")))))))
                    "fb")))
      (cf-assert-false! "cyc-ok"     ok-cyc)
      (cf-assert-eq!    "cyc-ec"     ec-cyc "invalid-context-graph")
      (cf-assert-true!  "cyc-msg"    (and (string-contains ed-cyc "cycle") #t))
      (cf-assert-true!  "cyc-faults" (fx>= (idwr-stratum-graph-fault-count) 1)))
    (let ((tel (idwr-stratum-graph-telemetry)))
      (cf-assert-true! "tel-cones"    (fx>= (hash-ref tel "graph_cones_compiled") 2))
      (cf-assert-true! "tel-rejects"  (fx>= (hash-ref tel "dred_cone_rejects") 5))
      (cf-assert-true! "tel-shielded" (fx>= (hash-ref tel "shielded_requests") 1))
      (cf-assert-true! "tel-late-sys" (fx>= (hash-ref tel "late_sys_relocated") 1))))

  state-check!:
  (lambda (st _idx)
    (let* ((mn  (cf-jint  (cf-jref st "maxNodes")))
           (wfc (cf-jint  (cf-jref st "wireFormatCount")))
           (bad (cf-jbool (cf-jref st "badGraphAdmitted")))
           (se  (cf-jbool (cf-jref st "wireSealed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-bad"    bad)
      (cf-assert-true!  "st-sealed"    (and se (idwr-stratum-graph-wire-sealed?)))
      (cf-assert-eq!    "st-mn"        mn +idwr-max-context-graph-nodes+)
      (cf-assert-eq!    "st-wfc"       wfc 3)))

  concurrency-step!:
  (lambda (wid it)
    (let ((wf (if (fx= (fxmodulo (fx+ wid it) 2) 0) "compact-canonical" "sorted-json")))
      (let-values (((ok? wire dreds ec _ed)
                    (idwr-compile-request-turns-wire-with-defeats!
                      (hash ("context_graph" (%make-valid-cg wf '("n-bad"))))
                      "fb")))
        (cf-assert-true!  "w-sealed" (idwr-stratum-graph-wire-sealed?))
        (cf-assert-true!  "w-ok"     ok?)
        (cf-assert-eq!    "w-ec"     ec "")
        (cf-assert-eq!    "w-dreds"  (length dreds) 2)
        (cf-assert-false! "w-bleed"  (string-contains wire "stale-fact")))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((bad (cf-jbool (cf-jref final-st "badGraphAdmitted"))))
      (cf-assert-true!  "atk-bad-flag" bad)
      (cf-assert-false! "atk-bad-wf"   (idwr-stratum-graph-wire-format-known? "raw-evil"))
      (let-values (((ok-dup _w _d ec _ed)
                    (idwr-compile-request-turns-wire-with-defeats!
                      (hash ("context_graph"
                             (hash ("root_id" "x")
                                   ("nodes" (list (hash ("id" "x") ("stratum" 0) ("payload" "1"))
                                                  (hash ("id" "x") ("stratum" 0) ("payload" "2")))))))
                      "fb")))
        (cf-assert-false! "atk-dup-rej" ok-dup)
        (cf-assert-eq!    "atk-dup-ec"  ec "invalid-context-graph")))))

(def (main . args)
  (conformance-funflow-main! ServerStratumGraphWireSafetySpec. args))
