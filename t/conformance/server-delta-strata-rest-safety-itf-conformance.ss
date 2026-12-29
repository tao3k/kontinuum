;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/microkernel-gateway/rest.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/rest)

(include "conformance-funflow-runner.ss")

(def (%make-mock-cp)
  (.o
    .list-bundles:
    (lambda () (hash ("bundles" '())))
    .prometheus-text:
    (lambda () "delta_strata_bundles 0\n")
    .load-package!:
    (lambda (dir bid dtag per-layer-norm-cap-bps: (lcap #f) role-default: (rdef 'task-skill))
      (if (eq? bid 'fail-load)
        (values #f 409 'bundle-exists)
        (values #t 200 (hash ("bundle_id" (symbol->string bid)) ("role" (symbol->string rdef))))))
    .swap-package!:
    (lambda (obid ndir nbid dtag epoch: (ep #f) per-layer-norm-cap-bps: (lcap #f))
      (values #t 200 (hash ("swapped" (symbol->string nbid)))))
    .reclaim!:
    (lambda (ge)
      (values #t 200 (hash ("reclaimed_epoch" ge))))
    .seal-bundle!:
    (lambda (bid dir dtag)
      (values #t 200 (hash ("sealed" (symbol->string bid)))))
    .verify-seal:
    (lambda (dir)
      (values #t 200 (hash ("verified" dir))))
    .resolve-model-deltas:
    (lambda (mdl dtag lyr tmod)
      (if (equal? mdl "missing")
        (values #f 404 'model-not-found '())
        (values #t 200 mdl (list 'd1 'd2))))))

(.def (ServerDeltaStrataRestSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-delta-strata-rest-safety"
  source-path:          "server/http-plane/features/microkernel-gateway/rest.ss"
  boundary-probe-id:    "server-delta-strata-rest-safety:bounds"
  concurrency-probe-id: "server-delta-strata-rest-safety:p8-storm"

  boundary-check!:
  (lambda ()
    (let ((cp (%make-mock-cp)))
      ;; 1. Sealed 8-route O(1) dispatch table & fault counter
      (cf-assert-true!  "rest-sealed" (delta-strata-rest-sealed?))
      (cf-assert-eq!    "route-cnt"   (delta-strata-route-count) 8)
      (cf-assert-true!  "rt-get-list" (delta-strata-route-known? "GET" "/v1/adapters"))
      (cf-assert-true!  "rt-get-met"  (delta-strata-route-known? "GET" "/v1/adapters/metrics"))
      (cf-assert-true!  "rt-post-ld"  (delta-strata-route-known? "POST" "/v1/adapters/load"))
      (cf-assert-true!  "rt-post-sw"  (delta-strata-route-known? "POST" "/v1/adapters/swap"))
      (cf-assert-true!  "rt-post-rc"  (delta-strata-route-known? "POST" "/v1/adapters/reclaim"))
      (cf-assert-true!  "rt-post-sl"  (delta-strata-route-known? "POST" "/v1/adapters/seal"))
      (cf-assert-true!  "rt-post-vs"  (delta-strata-route-known? "POST" "/v1/adapters/verify-seal"))
      (cf-assert-true!  "rt-post-rs"  (delta-strata-route-known? "POST" "/v1/adapters/resolve"))
      (cf-assert-false! "rt-bad-meth" (delta-strata-route-known? "DELETE" "/v1/adapters"))
      (cf-assert-false! "rt-bad-path" (delta-strata-route-known? "GET" "/v1/unknown"))

      ;; 2. GET routes & 404 / 413 fail-closed responses
      (let-values (((c ct b) (dispatch-delta-strata-route cp "GET" "/v1/adapters" "")))
        (cf-assert-eq! "g-list-c" c 200)
        (cf-assert-true! "g-list-ct" (equal? ct "application/json")))
      (let-values (((c ct b) (dispatch-delta-strata-route cp "GET" "/v1/adapters/metrics" "")))
        (cf-assert-eq! "g-met-c" c 200)
        (cf-assert-true! "g-met-ct" (equal? ct "text/plain; version=0.0.4")))
      (let-values (((c ct b) (dispatch-delta-strata-route cp "DELETE" "/v1/adapters" "")))
        (cf-assert-eq! "d-404" c 404)
        (cf-assert-true! "d-404-b" (equal? b "{\"ok\":false,\"error\":\"route-not-found\"}")))
      (let-values (((c ct b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/load"
                                                          (make-string (fx+ +max-rest-body-bytes+ 1) #\a))))
        (cf-assert-eq! "oversize-413" c 413)
        (cf-assert-true! "oversize-b" (equal? b "{\"ok\":false,\"error\":\"body-too-large\"}")))

      ;; 3. POST routes valid + invalid JSON + empty string + fault counter
      (reset-delta-strata-rest-fault-count!)
      (cf-assert-eq! "fault-0" (delta-strata-rest-fault-count) 0)

      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/load"
                                 "{\"path\":\"/p\",\"bundle_id\":\"b1\",\"domain_tag\":7}")))
        (cf-assert-eq! "load-ok" c 200))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/load"
                                 "{\"path\":\"/p\",\"bundle_id\":\"fail-load\",\"domain_tag\":7}")))
        (cf-assert-eq! "load-409" c 409))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/load"
                                 "{\"path\":\"\",\"bundle_id\":\"b1\",\"domain_tag\":7}")))
        (cf-assert-eq! "load-empty-path" c 400))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/load" "{bad")))
        (cf-assert-eq! "load-bad-json" c 400))
      (cf-assert-eq! "fault-1" (delta-strata-rest-fault-count) 1)

      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/swap"
                                 "{\"old_bundle_id\":\"b1\",\"new_path\":\"/p2\",\"new_bundle_id\":\"b2\",\"domain_tag\":7}")))
        (cf-assert-eq! "swap-ok" c 200))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/swap"
                                 "{\"old_bundle_id\":\"\",\"new_path\":\"/p2\",\"new_bundle_id\":\"b2\",\"domain_tag\":7}")))
        (cf-assert-eq! "swap-empty" c 400))

      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/reclaim"
                                 "{\"gpu_fence_epoch\":42}")))
        (cf-assert-eq! "reclaim-ok" c 200))
      (let-values (((c _ct b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/reclaim" "not-json")))
        (cf-assert-eq! "reclaim-bad-json" c 400)
        (cf-assert-true! "reclaim-bad-b" (equal? b "{\"ok\":false,\"error\":\"invalid-json\"}")))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/reclaim" "{}")))
        (cf-assert-eq! "reclaim-missing" c 400))

      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/seal"
                                 "{\"bundle_id\":\"b1\",\"path\":\"/p\",\"domain_tag\":1}")))
        (cf-assert-eq! "seal-ok" c 200))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/seal" "[]")))
        (cf-assert-eq! "seal-arr" c 400))

      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/verify-seal"
                                 "{\"path\":\"/p\"}")))
        (cf-assert-eq! "vseal-ok" c 200))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/verify-seal"
                                 "{\"path\":\"\"}")))
        (cf-assert-eq! "vseal-empty" c 400))

      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/resolve"
                                 "{\"model\":\"m1\",\"domain_tag\":1,\"layer\":0,\"target_module\":\"q_proj\"}")))
        (cf-assert-eq! "res-ok" c 200))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/resolve"
                                 "{\"model\":\"missing\",\"domain_tag\":1,\"layer\":0,\"target_module\":\"q_proj\"}")))
        (cf-assert-eq! "res-404" c 404))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/resolve"
                                 "{\"model\":\"m1\",\"domain_tag\":1,\"layer\":-1,\"target_module\":\"lm_head\"}")))
        (cf-assert-eq! "res-lmhead" c 200))
      (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/resolve"
                                 "{\"model\":\"m1\",\"domain_tag\":1,\"layer\":-2,\"target_module\":\"q_proj\"}")))
        (cf-assert-eq! "res-neg-layer" c 400))

      ;; 4. Fail-closed loopback server parameter validation
      (cf-assert-true! "srv-neg-port"
        (cf-rejects-error? (lambda () (start-delta-strata-loopback-server! cp -1))))
      (cf-assert-true! "srv-hi-port"
        (cf-rejects-error? (lambda () (start-delta-strata-loopback-server! cp 65536))))
      (cf-assert-true! "srv-bad-body"
        (cf-rejects-error? (lambda () (start-delta-strata-loopback-server! cp 0 max-body-bytes: 0))))
      (cf-assert-true! "srv-bad-to"
        (cf-rejects-error? (lambda () (start-delta-strata-loopback-server! cp 0 read-timeout-sec: 0))))
      (cf-assert-true! "srv-nan-to"
        (cf-rejects-error? (lambda () (start-delta-strata-loopback-server! cp 0 read-timeout-sec: +nan.0))))
      (cf-assert-true! "srv-bad-conns"
        (cf-rejects-error? (lambda () (start-delta-strata-loopback-server! cp 0 max-conns: 0))))
      (cf-assert-true! "srv-neg-conns"
        (cf-rejects-error? (lambda () (start-delta-strata-loopback-server! cp 0 max-conns: -1))))
      (cf-assert-true! "srv-bad-router"
        (cf-rejects-error? (lambda () (start-delta-strata-loopback-server! cp 0 extra-router: 'not-proc))))
      ;; Start & cleanly stop an ephemeral loopback server with valid positive max-conns
      (let ((srv (start-delta-strata-loopback-server! cp 0 max-conns: 4)))
        (cf-assert-true! "srv-started" (and srv #t))
        (stop-delta-strata-loopback-server! srv))
      (reset-delta-strata-rest-fault-count!)))

  concurrency-check!:
  (lambda ()
    (let ((cp (%make-mock-cp)))
      (let ((threads
             (let lp ((i 0) (acc '()))
               (if (fx>= i 8)
                 acc
                 (lp (fx+ i 1)
                     (cons (spawn
                             (lambda ()
                               (let k ((j 0))
                                 (when (fx< j 20)
                                   (cf-assert-true! "c-sealed" (delta-strata-rest-sealed?))
                                   (let-values (((c _ct _b) (dispatch-delta-strata-route cp "GET" "/v1/adapters" "")))
                                     (cf-assert-eq! "c-200" c 200))
                                   (let-values (((c _ct _b) (dispatch-delta-strata-route cp "POST" "/v1/adapters/reclaim" "{\"gpu_fence_epoch\":9}")))
                                     (cf-assert-eq! "c-rec" c 200))
                                   (k (fx+ j 1))))))
                           acc))))))
        (for-each thread-join! threads))))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "routeCount"))
          (bad? (cf-state-bool st "oversizeOrBadJsonAdmitted"))
          (sld? (cf-state-bool st "restSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 8)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerDeltaStrataRestSafetySpec. args))
