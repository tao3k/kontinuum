;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Integration Conformance Test:
;;; `Profiles.Config` -> `Runtime.Config` -> `Runtime.DynamicalStability` ->
;;; `Runtime.Residency` (`FullRtWorkerFeatures.` & `worker-acceleration-telemetry`) ->
;;; `Server.IdwrMesh` (`+dynamical-stability`, `mesh-gateway-state`, `mesh-gateway-exec`).
;;;
;;; Verifies:
;;;   1. `Profiles.Config` `'dynamical-stability` domain boots with `enabled = #f`
;;;      (zero overhead on standard models), accepts valid hot-reloads (`ADS-8`),
;;;      and rejects out-of-envelope mutations & legacy tombstones fail-closed.
;;;   2. `Runtime.Config` `cli-bridge` wait-free atomic snapshots reflect live
;;;      `'dynamical-stability` reload & rollback transitions.
;;;   3. `FullRtWorkerFeatures.` mounts `'dynamical-stability` canonically and
;;;      `worker-collect-acceleration-json` encodes `"dynamical_stability"` strictly
;;;      inside the `<= 4096 B` telemetry envelope.
;;;   4. `Server.IdwrMesh` `+dynamical-stability` Yuanxu Feature satisfies
;;;      `FeatureContract` and exposes live `WavefrontBridgeExports`,
;;;      `StratifiedNoveltyPolicy.`, and `AntiLoopSuffixDrafter.`.
;;;   5. `mesh-gateway-ctrl` dynamically syncs `'dynamical-stability` from
;;;      `Runtime.Config`, bypasses with zero overhead when disabled, and enforces
;;;      pre-SSE periodic tail truncation (`ADS-7a`), Tier-B closure trailer (`ADS-5b`),
;;;      and strictly post-SSE causal egress frontier advancement (`ADS-4a`).

(import :std/test
        (only-in :clan/poo/object .o .@ object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/profiles/config/dynamical-stability
        :tao3k/kontinuum/profiles/config/objects
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile
                 model-profile-abliterated?)
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/reasoning/causal-stability/types
        :tao3k/kontinuum/reasoning/causal-stability/features/wavefront-stability/objects
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-feature-assembly
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/worker-acceleration-telemetry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/features/dynamical-stability/types
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/features/dynamical-stability/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-exec)

(export idwr-mesh-dynamical-stability-test)

(def (%alist-ref al k default)
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) default)))

(def idwr-mesh-dynamical-stability-test
  (test-suite "Server.IdwrMesh + Runtime.Config + FullRtWorkerFeatures DynamicalStability E2E"

    (test-case "1. Profiles.Config + Runtime.Config dynamical-stability domain & ADS-8 fail-closed reload"
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (check (and (memq 'dynamical-stability (dynamic-config-domain-ids rt)) #t) => #t)
        ;; Default is disabled -> strictly zero overhead on standard models
        (let ((d0 (dynamic-config-active-desc rt 'dynamical-stability)))
          (check (dynamical-stability-desc? d0) => #t)
          (check (dynamical-stability-desc-enabled d0) => #f)
          (check (dynamical-stability-desc-rho-max-q10 d0) => 992))
        ;; Valid hot-reload enabling dynamical stability with tighter contraction ceiling
        (let-values (((ok? _gen _us)
                      (dynamic-config-reload-json!
                        rt 'dynamical-stability
                        "{\"enabled\": true, \"rho-max-q10\": 960, \"max-escapes\": 2}")))
          (check ok? => #t)
          (let ((d1 (dynamic-config-active-desc rt 'dynamical-stability)))
            (check (dynamical-stability-desc-enabled d1) => #t)
            (check (dynamical-stability-desc-rho-max-q10 d1) => 960)
            (check (dynamical-stability-desc-max-escapes d1) => 2)))
        ;; Fail-closed rejection: rho-max-q10 = 1024 violates ADS-1 strict contraction
        (let-values (((ok-bad? _gen _us)
                      (dynamic-config-reload-json!
                        rt 'dynamical-stability
                        "{\"rho-max-q10\": 1024}")))
          (check ok-bad? => #f)
          ;; Last certified state preserved atomically
          (check (dynamical-stability-desc-rho-max-q10
                   (dynamic-config-active-desc rt 'dynamical-stability))
                 => 960))
        ;; Fail-closed tombstone rejection: legacy static-repetition-penalty forbidden
        (let-values (((ok-tomb? _gen _us)
                      (dynamic-config-reload-json!
                        rt 'dynamical-stability
                        "{\"static-repetition-penalty\": 1.15}")))
          (check ok-tomb? => #f))
        ;; Wait-free cli-bridge atomic cache reflects live transitions & rollback
        (with-active-serve-dynamic-config rt
          (lambda ()
            (check (active-serve-dynamical-stability-enabled?) => #t)
            (let-values (((rb-ok? _rb-gen _rb-us) (dynamic-config-rollback! rt 'dynamical-stability)))
              (check rb-ok? => #t)
              (refresh-serve-dynamic-config-cache! rt)
              (check (active-serve-dynamical-stability-enabled?) => #f))))))

    (test-case "2. FullRtWorkerFeatures assembly & bounded worker acceleration telemetry JSON"
      (check (full-rt-feature-enabled? 'dynamical-stability) => #t)
      (check (and (memq 'dynamical-stability (full-rt-enabled-features)) #t) => #t)
      (let* ((br   (create-stability-wavefront-bridge))
             (ev   (make-stability-step-evidence #f #f #f #f #t 0 0 #t))
             (_r   (stability-bridge-step-wave! br ev d-obs: 64))
             (_pw  (stability-bridge-commit-partial-wave! br 3 3))
             (_eg  (stability-bridge-advance-egress! br 4))
             (st   (stability-bridge-stats br))
             (raw  (worker-collect-acceleration-json
                     #f #f #f 0 0 -1 0 #f 0 0 #f #f #f #f #f #f
                     (full-rt-enabled-features) #f #f st))
             (dec  (worker-decode-acceleration-json raw))
             (ds-h (and (hash-table? dec) (hash-get dec "dynamical_stability"))))
        (check (fx> (u8vector-length raw) 0) => #t)
        (check (fx<= (u8vector-length raw) 4096) => #t)
        (check (hash-table? ds-h) => #t)
        (check (hash-get ds-h "waves_observed") => 1)
        (check (hash-get ds-h "committed_egress") => 4)
        (check (hash-get ds-h "invariant_ok") => #t)))

    (test-case "3. Server.IdwrMesh +dynamical-stability Yuanxu Feature contract"
      (let* ((base  (.o (role := 'idwr-mesh-test-scope)))
             (scope (EnableFeature base)))
        (check (element? FeatureContract scope) => #t)
        (let ((ds (.@ scope dynamical-stability)))
          (check (.@ ds feature) => 'dynamical-stability)
          (check (.@ ds owner-module) => 'idwr-mesh)
          (check (object? (.@ ds wavefront-stability)) => #t)
          (check (object? (.@ ds novelty-policy)) => #t)
          (check (object? (.@ ds anti-loop-drafter)) => #t))))

    (test-case "4. Server.IdwrMesh mesh-gateway-ctrl dynamic sync, zero-overhead bypass & off-lock SSE egress"
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (ctrl (new-mesh-gateway-ctrl)))
        (mesh-gateway-attach-dynamic-config! ctrl rt)
        ;; Initially disabled -> zero-overhead passthrough
        (check (mesh-gateway-stability-enabled? ctrl) => #f)
        (let ((chunks '()))
          (let-values (((pcs reg)
                        (mesh-gateway-apply-stability-and-stream!
                          ctrl (s32vector 10 20 10 20)
                          '("a" "b" "a" "b")
                          (lambda (pc _idx) (set! chunks (cons pc chunks))))))
            (check reg => 'disabled)
            (check (length pcs) => 4)
            (check (length chunks) => 4)))
        ;; Live hot-reload enables dynamical-stability on the gateway
        (let-values (((ok? _gen _us)
                      (dynamic-config-reload-json!
                        rt 'dynamical-stability
                        "{\"enabled\": true, \"max-escapes\": 1, \"max-loop-periods\": 1}")))
          (check ok? => #t))
        (check (mesh-gateway-sync-dynamic-config! ctrl) => #t)
        (check (mesh-gateway-stability-enabled? ctrl) => #t)
        ;; Periodic repeating tail triggers pre-SSE truncation + post-SSE egress advance (ADS-4a/7a)
        (let ((chunks '()))
          (let-values (((pcs reg)
                        (mesh-gateway-apply-stability-and-stream!
                          ctrl (s32vector 7 8 7 8 7 8 7 8)
                          '("foo" "bar" "foo" "bar" "foo" "bar" "foo" "bar")
                          (lambda (pc _idx) (set! chunks (cons pc chunks))))))
            (check (not (eq? reg 'disabled)) => #t)
            (check (fx< (length pcs) 8) => #t)
            (check (length chunks) => (length pcs))
            (let ((tel (mesh-gateway-sync-telemetry-alist ctrl)))
              (check (%alist-ref tel 'stability-enabled #f) => #t)
              (check (fx>= (%alist-ref tel 'stability-waves 0) 1) => #t)
              (check (fx= (%alist-ref tel 'stability-committed-egress 0) (length pcs)) => #t)
              (check (%alist-ref tel 'stability-invariant-ok #f) => #t))))
        ;; Fresh turn: Tier-B stop appends deterministic zero-wave structural closure trailer (ADS-5b)
        (stability-bridge-reset! (mesh-gateway-stability-bridge ctrl) 0)
        (let ((chunks '()))
          (let-values (((pcs reg)
                        (mesh-gateway-apply-stability-and-stream!
                          ctrl (s32vector 7 8 7 8 7 8 7 8)
                          '("code" "(" "code" "(" "code" "(" "code" "(")
                          (lambda (pc _idx) (set! chunks (cons pc chunks)))
                          open-delim-stack: (list #\( 'fence))))
            (check reg => 'clean-stop-with-closure)
            (check (equal? (car (reverse pcs)) ")\n```") => #t)
            (check (length chunks) => (length pcs))))))

    (test-case "5. Profile-driven automatic activation for uncensored/abliterated profiles (zero CLI flags)"
      ;; Uncensored profiles declare `abliterated: true`; standard profiles stay `#f`
      (check (model-profile-abliterated? (resolve-model-profile 'gemma4-26b-a4b-moe-q4km)) => #t)
      (check (model-profile-abliterated? (resolve-model-profile 'qwen4-35b-a3b-moe)) => #t)
      (check (model-profile-abliterated? (resolve-model-profile 'qwen4-35b-a3b-moe-uncensored)) => #t)
      (check (model-profile-abliterated? (resolve-model-profile 'gemma4-26b-a4b-moe)) => #f)
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (with-active-serve-dynamic-config rt
          (lambda ()
            ;; Under default Dynamic Config (`enabled: #f`, `auto-enable-abliterated: #t`):
            ;;   uncensored profiles auto-activate; standard profiles incur zero overhead!
            (check (active-serve-dynamical-stability-enabled?) => #f)
            (check (active-serve-dynamical-stability-enabled-for-profile? "gemma4-26b-a4b-moe-q4km") => #t)
            (check (active-serve-dynamical-stability-enabled-for-profile? 'qwen4-35b-a3b-moe) => #t)
            (check (active-serve-dynamical-stability-enabled-for-profile? 'gemma4-26b-a4b-moe) => #f)
            ;; Dynamic Config hot-reload can disable auto-activation live without CLI flags
            (let-values (((ok? _gen _us)
                          (dynamic-config-reload-json!
                            rt 'dynamical-stability
                            "{\"enabled\": false, \"auto-enable-abliterated\": false}")))
              (check ok? => #t)
              (refresh-serve-dynamic-config-cache! rt)
              (check (active-serve-dynamical-stability-enabled-for-profile? "gemma4-26b-a4b-moe-q4km") => #f))))))))
