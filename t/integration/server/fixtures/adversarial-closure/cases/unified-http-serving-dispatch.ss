;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Adversarial Closure Fixture (`REQ-DELC-62` — `UnifiedHttpServingDispatch`):
;;;   1. Verifies all 4 security gates of `UnifiedRouteDispatcher.` across registered
;;;      backends (`http-plane`, `delimited-control`, `idwr-mesh`, `delta-strata`):
;;;        - Gate 1 (`404`): rejects path smuggling (`/v1/chat/completions/../admin`, `?x=1`).
;;;        - Gate 2 (`413`): rejects oversized body BEFORE JSON parsing.
;;;        - Gate 3 (`400`): rejects NaN/Inf `temperature`, `max_tokens > 32768`, invalid `tools`.
;;;        - Gate 4 (`200`): admits valid canonical requests & preserves exact wait-free
;;;          telemetry partition conservation (`admitted + sum(rejects) == total`).
;;;   2. Verifies `HttpPlane` mounts both `causal-operator` and `route-dispatch`.
;;;   3. Verifies P2 formal runtime naming normalization (`direct-actuator-lowering?`,
;;;      `'direct-fabric-residency-governor`, `'dispatch-residency-adaptive-c4`,
;;;      `'wave-horizon-adaptive-c4`).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/wire/features/route-dispatch/types
        :tao3k/kontinuum/server/wire/features/route-dispatch/objects
        :tao3k/kontinuum/server/wire/interface
        :tao3k/kontinuum/server/http-plane/interface
        :tao3k/kontinuum/runtime/emmu-kv/fabric-residency-governor
        :tao3k/kontinuum/std/lease/dispatch-residency-governor
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon)

(def (%assert! cond? msg)
  (unless cond?
    (error (string-append "ADVERSARIAL_FIXTURE_FAILED: " msg))))

(def (run-unified-http-serving-dispatch-suite!)
  (let ((disp (create-unified-route-dispatcher))
        (exec-count 0))
    ;; Register all 4 stacks onto unified lock-free COW dispatcher
    (for-each
      (lambda (bid)
        (register-unified-route-backend!
          disp bid
          (lambda (_obj)
            (set! exec-count (fx+ exec-count 1))
            'ok)
          1024
          #t))
      '(http-plane delimited-control idwr-mesh delta-strata))

    ;; Gate 1: Path smuggling blocked fail-closed (404) on delimited-control
    (let ((v1 (route-validate-ingress
                UnifiedRouteDispatcher. disp "POST" "/v1/chat/completions/../admin" "{}" (hash))))
      (%assert! (not (route-ingress-verdict-admitted? v1)) "path smuggling rejected")
      (%assert! (fx= (route-ingress-verdict-http-status v1) 404) "path smuggling returns 404"))

    ;; Gate 2: Pre-parse body size ceiling (413) on idwr-mesh
    (let ((big-body (make-string 2048 #\a))
          (rejected-code 0))
      (route-dispatch-backend!
        UnifiedRouteDispatcher. disp 'idwr-mesh "POST" "/v1/chat/completions" big-body #f
        (lambda (v) (set! rejected-code (route-ingress-verdict-http-status v))))
      (%assert! (fx= rejected-code 413) "oversized body rejected with 413 before JSON parse"))

    ;; Gate 3: Invalid max_tokens / NaN temperature / non-list tools blocked (400) on delta-strata
    (let ((bad-tok (hash ("max_tokens" 999999)))
          (bad-tmp (hash ("temperature" +nan.0)))
          (bad-tls (hash ("tools" "not-a-list")))
          (c1 0) (c2 0) (c3 0))
      (route-dispatch-backend!
        UnifiedRouteDispatcher. disp 'delta-strata "POST" "/v1/chat/completions" "{}" bad-tok
        (lambda (v) (set! c1 (route-ingress-verdict-http-status v))))
      (route-dispatch-backend!
        UnifiedRouteDispatcher. disp 'delimited-control "POST" "/v1/chat/completions" "{}" bad-tmp
        (lambda (v) (set! c2 (route-ingress-verdict-http-status v))))
      (route-dispatch-backend!
        UnifiedRouteDispatcher. disp 'idwr-mesh "POST" "/v1/chat/completions" "{}" bad-tls
        (lambda (v) (set! c3 (route-ingress-verdict-http-status v))))
      (%assert! (and (fx= c1 400) (fx= c2 400) (fx= c3 400))
                "invalid bounds rejected with 400 across all 3 non-canonical stacks"))

    ;; Gate 4: Valid canonical requests admitted cleanly across all 4 stacks
    (let ((ok-obj (hash ("model" "test-model")
                        ("messages" (list (hash ("role" "user") ("content" "ping"))))
                        ("max_tokens" 64)
                        ("temperature" 0.2))))
      (for-each
        (lambda (bid)
          (let ((res (route-dispatch-backend!
                       UnifiedRouteDispatcher. disp bid "POST" "/v1/chat/completions" "{}" ok-obj
                       (lambda (_v) 'rejected))))
            (%assert! (eq? res 'ok) "valid canonical request admitted on backend")))
        '(http-plane delimited-control idwr-mesh delta-strata)))

    ;; Exact wait-free telemetry partition conservation check (1+1+3 rejects + 4 admits = 9)
    (let* ((st (unified-route-dispatcher-stats disp))
           (adm (cdr (assq 'admitted st)))
           (rr  (cdr (assq 'rejected-route st)))
           (rs  (cdr (assq 'rejected-size st)))
           (rb  (cdr (assq 'rejected-bounds st)))
           (rm  (cdr (assq 'rejected-memory st))))
      (%assert! (fx= exec-count 4) "exactly 4 valid requests invoked backend")
      (%assert! (fx= adm 4) "admitted telemetry == 4")
      (%assert! (fx= (fx+ adm (fx+ rr (fx+ rs (fx+ rb rm)))) 9)
                "exact wait-free telemetry conservation: 4 + 1 + 1 + 3 + 0 == 9")))

  ;; Verify Wire and HttpPlane features mounted across purified 4-module Server DAG
  (let ((w-feats (.@ Wire features))
        (h-feats (.@ HttpPlane features)))
    (%assert! (and (memq 'causal-operator h-feats) (memq 'route-dispatch w-feats))
              "HttpPlane mounts causal-operator and Wire mounts route-dispatch"))

  ;; Verify P2 formal naming normalization in live runtime
  (%assert! (eq? (.@ FabricResidencyGovernorProto. implementation-name) 'direct-fabric-residency-governor)
            "FabricResidencyGovernorProto uses formal implementation-name")
  (%assert! (eq? (.@ DispatchResidencyPolicy. policy-name) 'dispatch-residency-adaptive-c4)
            "DispatchResidencyPolicy uses formal policy-name")
  (%assert! (eq? (.@ WaveHorizonPolicy. policy-name) 'wave-horizon-adaptive-c4)
            "WaveHorizonPolicy uses formal policy-name")
  (%assert! (eq? (.@ UnifiedWaveCompilerCoordinator. direct-actuator-lowering?) #t)
            "UnifiedWaveCompilerCoordinator uses formal direct-actuator-lowering?")
  (%assert! (eq? (.@ GeometricWaveHorizonCoordinator. direct-actuator-lowering?) #t)
            "GeometricWaveHorizonCoordinator uses formal direct-actuator-lowering?")

  (displayln "UNIFIED_HTTP_SERVING_DISPATCH_ADVERSARIAL_OK"))

(run-unified-http-serving-dispatch-suite!)
