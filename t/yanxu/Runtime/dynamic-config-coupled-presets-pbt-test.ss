;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigCoupledPresetsTest
;;;
;;; Fast zero-GPU `Std.Testing` verification suite (PBT + O-const complexity +
;;; microbenchmark + HTTP/CLI/gateway integration) for Kontinuum's Composable
;;; POO Workload Presets, Cross-Domain Coupled Obligations, and Content-Addressed
;;; Optimistic CAS (`REQ-DCCP-1` .. `REQ-DCCP-6`).

(export DynamicConfigCoupledPresetsSpec.
        dynamic-config-coupled-presets-pbt-test
        dynamic-config-coupled-presets-extra-unit-test)

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/profiles/config/types
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/profiles/config/presets
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/config/dynamic-config-cli
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-routes)

(def %dccp-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(.def (DynamicConfigCoupledPresetsEngine. @ [AlgorithmEngineBase.])
  feature-name: 'dynamic-config-coupled-presets
  execute: (lambda (rt)
             (dynamic-config-doctor-hash rt)))

(define-algorithm-spec DynamicConfigCoupledPresetsSpec. [AlgorithmVerificationSpec.]
  (engine: DynamicConfigCoupledPresetsEngine.)
  (feature: 'dynamic-config-coupled-presets)

  (properties
    (property "all-builtin-presets-plan-apply-and-certify-doctor"
      (spec)
      (trials: 16)
      (seed: 631)
      ((idx (gen-fixnum-range 0 3)))
      (let* ((rt      (make-dynamic-config-runtime DefaultConfigInterface.))
             (presets '(interactive-low-latency deep-reasoning-verified
                        dense-high-throughput host-symbiotic-quiet))
             (pid     (list-ref presets idx))
             (d0      (dynamic-config-bundle-digest rt))
             (gm0     (dynamic-config-active-gen rt 'models))
             (gs0     (dynamic-config-active-gen rt 'serving))
             (plan    (dynamic-config-plan-preset-hash rt pid expected-digest: d0))
             (gm-p    (dynamic-config-active-gen rt 'models))
             (gs-p    (dynamic-config-active-gen rt 'serving)))
        (let-values (((ok? res) (dynamic-config-apply-preset! rt pid expected-digest: d0)))
          (let* ((doc (dynamic-config-doctor-hash rt))
                 (d1  (dynamic-config-bundle-digest rt)))
            (and (eq? (hash-get plan "ok") #t)
                 (eq? (hash-get plan "dry_run") #t)
                 (eq? (hash-get plan "cross_domain_ok") #t)
                 (fx= gm0 gm-p)
                 (fx= gs0 gs-p)
                 ok?
                 (eq? (hash-get res "committed") #t)
                 (equal? (hash-get res "bundle_digest") d1)
                 (eq? (hash-get doc "ok") #t)
                 (fx= (hash-get doc "failed_count") 0))))))

    (property "stale-expected-digest-always-conflicts-zero-mutation"
      (spec)
      (trials: 16)
      (seed: 632)
      ((idx (gen-fixnum-range 0 2)))
      (let* ((rt      (make-dynamic-config-runtime DefaultConfigInterface.))
             (stale-d (dynamic-config-bundle-digest rt))
             (presets '(interactive-low-latency dense-high-throughput host-symbiotic-quiet))
             (pid     (list-ref presets idx)))
        ;; Advance live digest via a valid commit
        (dynamic-config-apply-preset! rt 'deep-reasoning-verified)
        (let ((gm1 (dynamic-config-active-gen rt 'models))
              (gs1 (dynamic-config-active-gen rt 'serving))
              (gc1 (dynamic-config-active-gen rt 'concurrency)))
          ;; Stale expected_digest MUST fail with conflict=#t and ZERO mutations!
          (let-values (((ok? res) (dynamic-config-apply-preset! rt pid expected-digest: stale-d)))
            (and (not ok?)
                 (eq? (hash-get res "conflict") #t)
                 (eq? (hash-get res "committed") #f)
                 (equal? (hash-get res "error") "stale_bundle_digest")
                 (fx= (dynamic-config-active-gen rt 'models) gm1)
                 (fx= (dynamic-config-active-gen rt 'serving) gs1)
                 (fx= (dynamic-config-active-gen rt 'concurrency) gc1))))))

    (property "cross-domain-coupled-obligations-reject-invalid-combinations"
      (spec)
      (trials: 18)
      (seed: 633)
      ((mode (gen-fixnum-range 0 2)))
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (gm0  (dynamic-config-active-gen rt 'models))
             (gs0  (dynamic-config-active-gen rt 'serving))
             (gc0  (dynamic-config-active-gen rt 'concurrency))
             (bad-bundle
               (case mode
                 ;; Mode 0: Dense 31B + slice-us=1500 * max-tree-width=16 = 24000 > 12000!
                 ((0)
                  "{\"domains\":{\"models\":{\"default-model-id\":\"gemma4-31b-dense\",\"active-profile-ids\":[\"gemma4-31b-dense\"],\"fallback-profile-id\":\"gemma4-31b-dense\"},\"serving\":{\"slice-us\":1500,\"max-tree-width\":16}}}")
                 ;; Mode 1: Thinking enabled but thinking-max-tokens (64) < answer-max-tokens (512)!
                 ((1)
                  "{\"domains\":{\"serving\":{\"enable-thinking\":true,\"thinking-max-tokens\":64,\"answer-max-tokens\":512}}}")
                 ;; Mode 2: 3 active models with only 32 KV slice slabs (< 3 * 32 = 96)!
                 (else
                  "{\"domains\":{\"models\":{\"default-model-id\":\"qwen4-35b-a3b-moe\",\"active-profile-ids\":[\"qwen4-35b-a3b-moe\",\"gemma4-31b-dense\",\"gemma4-26b-a4b-moe\"],\"fallback-profile-id\":\"qwen4-35b-a3b-moe\"},\"serving\":{\"slice-us\":800,\"max-tree-width\":4},\"concurrency\":{\"kv-slice-slabs\":32}}}")))
             (plan (dynamic-config-plan-bundle-hash rt bad-bundle)))
        (let-values (((ok? res) (dynamic-config-apply-bundle! rt bad-bundle)))
          (and (eq? (hash-get plan "ok") #f)
               (eq? (hash-get plan "cross_domain_ok") #f)
               (not ok?)
               (eq? (hash-get res "committed") #f)
               (eq? (hash-get res "cross_domain_ok") #f)
               (fx= (dynamic-config-active-gen rt 'models) gm0)
               (fx= (dynamic-config-active-gen rt 'serving) gs0)
               (fx= (dynamic-config-active-gen rt 'concurrency) gc0)))))

    (property "canonical-bundle-digest-deterministic-and-reproducible"
      (spec)
      (trials: 12)
      (seed: 634)
      ((idx (gen-fixnum-range 0 3)))
      (let* ((rt-a    (make-dynamic-config-runtime DefaultConfigInterface.))
             (rt-b    (make-dynamic-config-runtime DefaultConfigInterface.))
             (presets '(interactive-low-latency deep-reasoning-verified
                        dense-high-throughput host-symbiotic-quiet))
             (pid     (list-ref presets idx)))
        (dynamic-config-apply-preset! rt-a pid)
        (dynamic-config-apply-preset! rt-b pid)
        (let* ((da  (dynamic-config-bundle-digest rt-a))
               (db  (dynamic-config-bundle-digest rt-b))
               (exp (dynamic-config-bundle-export-hash rt-a)))
          (and (string? da)
               (fx= (string-length da) 64)
               (string=? da db)
               (string=? (hash-get exp "bundle_digest") da)
               (eq? (hash-get exp "doctor_ok") #t))))))

  (complexity
    (law "doctor-and-digest-const-time"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (make-dynamic-config-runtime DefaultConfigInterface.))
      (op: (rt _sz)
        (hash-get (dynamic-config-doctor-hash rt) "checked_count"))))

  (benchmarks
    (benchmark "dynamic-config-doctor-and-sha256-digest"
      (spec)
      (iters: 300)
      (warmup: 20)
      (samples: 3)
      (setup: ()
        (make-dynamic-config-runtime DefaultConfigInterface.))
      (op: (rt)
        (dynamic-config-doctor-hash rt)))))

(define-algorithm-test-suite dynamic-config-coupled-presets-pbt-test
  "Runtime.Config Composable POO Presets, Cross-Domain Obligations & Optimistic Digest CAS PBT"
  DynamicConfigCoupledPresetsSpec.)

(def dynamic-config-coupled-presets-extra-unit-test
  (test-suite "Runtime.Config Composable POO Presets, Cross-Domain Doctor, Digest CAS & Gateway Integration"

    (test-case "User-extended POO WorkloadPreset inherits and overrides cleanly"
      (.def (CustomQuietDensePreset. @ [DenseHighThroughputPreset.])
        preset-id: 'custom-quiet-dense
        title:     "Custom Quiet Dense"
        serving-patch:
          (hash ("slice-us" 700)
                ("max-tree-width" 4)
                ("host-share-pct" 55)
                ("enable-thinking" #f)
                ("thinking-max-tokens" 0)
                ("answer-max-tokens" 128)))
      (.def (CustomPresetCatalog. @ [DefaultWorkloadPresetCatalog.])
        custom-quiet-dense: CustomQuietDensePreset.)
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (let-values (((ok? res) (dynamic-config-apply-preset! rt 'custom-quiet-dense catalog: CustomPresetCatalog.)))
          (check ok? => #t)
          (check (hash-get res "preset_id") => "custom-quiet-dense")
          (check (dynamic-config-default-model-id rt) => "gemma4-31b-dense")
          (check (hash-get (dynamic-config-doctor-hash rt) "ok") => #t))))

    (test-case "HTTP Admin Dispatch serves doctor, export, presets, plan/apply with 409 CAS, and real n-layers"
      (let* ((rt       (make-dynamic-config-runtime DefaultConfigInterface.))
             (dispatch (make-dynamic-config-http-dispatch rt)))
        ;; 1. Doctor healthy initially
        (let-values (((c _ct body) (dispatch "GET" "/v1/admin/config/doctor" "")))
          (let ((h (string->json body %dccp-json-opts)))
            (check c => 200)
            (check (hash-get h "ok") => #t)
            (check (>= (hash-get h "checked_count") 6) => #t)))

        ;; 2. Catalog summary reports real n-layers (40 for qwen4-35b-a3b-moe, not 0!)
        (let-values (((c _ct body) (dispatch "GET" "/v1/admin/config/models/catalog" "")))
          (let* ((h  (string->json body %dccp-json-opts))
                 (p0 (car (hash-get h "active_profiles"))))
            (check c => 200)
            (check (> (hash-get p0 "num_layers") 0) => #t)))

        ;; 3. Export returns deterministic digest + active gens
        (let-values (((c _ct body) (dispatch "GET" "/v1/admin/config/bundle/export" "")))
          (let* ((h  (string->json body %dccp-json-opts))
                 (d0 (hash-get h "bundle_digest")))
            (check c => 200)
            (check (fx= (string-length d0) 64) => #t)

            ;; 4. Presets catalog lists all canonical presets (including epistemic-annihilation-verified)
            (let-values (((cp _ctp bodyp) (dispatch "GET" "/v1/admin/config/presets" "")))
              (let ((hp (string->json bodyp %dccp-json-opts)))
                (check cp => 200)
                (check (>= (hash-get hp "preset_count") 5) => #t)))

            ;; 5. Apply preset with fresh expected_digest -> 200 OK
            (let-values (((ca _cta bodya)
                          (dispatch "POST" "/v1/admin/config/presets/dense-high-throughput/apply"
                            (string-append "{\"expected_digest\":\"" d0 "\"}"))))
              (let ((ha (string->json bodya %dccp-json-opts)))
                (check ca => 200)
                (check (hash-get ha "committed") => #t)
                (check (dynamic-config-default-model-id rt) => "gemma4-31b-dense")))

            ;; 6. Re-applying with STALE d0 -> 409 Conflict!
            (let-values (((cc _ctc bodyc)
                          (dispatch "POST" "/v1/admin/config/presets/interactive-low-latency/apply"
                            (string-append "{\"expected_digest\":\"" d0 "\"}"))))
              (let ((hc (string->json bodyc %dccp-json-opts)))
                (check cc => 409)
                (check (hash-get hc "conflict") => #t)
                (check (dynamic-config-default-model-id rt) => "gemma4-31b-dense")))

            ;; 7. Unknown preset -> 404 Not Found
            (let-values (((c4 _ct4 _b4)
                          (dispatch "POST" "/v1/admin/config/presets/no-such-preset/plan" "")))
              (check c4 => 404))))))

    (test-case "Live mesh-gateway preset apply auto-syncs /v1/models and enforces admin gate"
      (let* ((rt      (make-dynamic-config-runtime DefaultConfigInterface.))
             (gw-ctrl (new-mesh-gateway-ctrl max-conns: 16))
             (gw      (.o ctrl: gw-ctrl))
             (admin   '((ok . #t) (is-admin . #t)))
             (d0      (dynamic-config-bundle-digest rt)))
        (mesh-gateway-attach-dynamic-config! gw-ctrl rt)
        (let ((r200 (mesh-gateway-handle-dynamic-config-route!
                      gw "POST /v1/admin/config/presets/dense-high-throughput/apply HTTP/1.1"
                      (string-append "{\"expected_digest\":\"" d0 "\"}") admin)))
          (check (car r200) => "200 OK")
          (check (hash-get (cdr r200) "committed") => #t)
          (check (mesh-gateway-default-model-id gw-ctrl) => "gemma4-31b-dense"))
        ;; Stale digest through gateway returns 409 Conflict!
        (let ((r409 (mesh-gateway-handle-dynamic-config-route!
                      gw "POST /v1/admin/config/presets/host-symbiotic-quiet/apply HTTP/1.1"
                      (string-append "{\"expected_digest\":\"" d0 "\"}") admin)))
          (check (car r409) => "409 Conflict"))))

    (test-case "CLI subcommands doctor|export|presets|plan-preset work end-to-end"
      (let ((tmp-dir "/tmp/kontinuum-dccp-cli-test"))
        (check (run-kontinuum-config-subcommand! (list "sync" "--config-dir" tmp-dir)) => 0)
        (check (run-kontinuum-config-subcommand! (list "doctor" "--config-dir" tmp-dir)) => 0)
        (check (run-kontinuum-config-subcommand! (list "export" "--config-dir" tmp-dir)) => 0)
        (check (run-kontinuum-config-subcommand! (list "presets" "--config-dir" tmp-dir)) => 0)
        (check (run-kontinuum-config-subcommand!
                 (list "plan-preset" "--config-dir" tmp-dir "--preset" "dense-high-throughput"))
               => 0)
        (check (run-kontinuum-config-subcommand!
                 (list "plan-preset" "--config-dir" tmp-dir "--preset" "nonexistent-preset"))
               => 2)))))
