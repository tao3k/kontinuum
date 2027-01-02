;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigModelCatalogPbtTest
;;;
;;; Fast zero-GPU `Std.Testing` PBT, `O-const` complexity law, microbenchmark,
;;; and live gateway Dynamic Configuration integration tests for Kontinuum's
;;; unified POO `models` ConfigDomain (`Profiles.Config` + `Runtime.config` +
;;; `Server.IdwrMesh` `mesh-gateway`).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/profiles/config/types
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/profiles/inference/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-routes)

(export DynamicConfigModelCatalogSpec.
        dynamic-config-model-catalog-pbt-test
        dynamic-config-model-catalog-extra-unit-test)

(def %catalog-profiles (list-model-profiles))
(def %catalog-len (length %catalog-profiles))

(def (%aget al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "missing key" k))))

(def (%json-for-profile-subset idx-a idx-b cap)
  (let* ((p-a (list-ref %catalog-profiles (modulo idx-a %catalog-len)))
         (p-b (list-ref %catalog-profiles (modulo idx-b %catalog-len)))
         (ids (if (eq? p-a p-b)
                (list (symbol->string p-a))
                (list (symbol->string p-a) (symbol->string p-b))))
         (lim (max (length ids) (min 16 (max 1 cap)))))
    (json->string
      (hash ("default-model-id" (symbol->string p-a))
            ("active-profile-ids" ids)
            ("fallback-profile-id" (symbol->string p-b))
            ("max-active-models" lim)))))

(.def (DynamicConfigModelCatalogEngine. self [AlgorithmEngineBase.])
  feature-name:        'dynamic-config-model-catalog
  implementation-name: 'native-sync-dynamic-config-model-catalog-engine)

(define-algorithm-spec DynamicConfigModelCatalogSpec. [AlgorithmVerificationSpec.]
  (engine: DynamicConfigModelCatalogEngine.)
  (feature: 'dynamic-config-model-catalog)
  (properties
    (property "cold-slot-immutability" (spec)
      (trials: 24) (seed: 611)
      ((slot-idx (gen-fixnum-range 0 2))
       (val-idx  (gen-fixnum-range 0 3)))
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (g0   (dynamic-config-active-gen rt 'models))
             (pay  (case slot-idx
                     ((0) (json->string (hash ("pinned-weight-dtype" (list-ref '("f16" "bf16" "mxfp4" "ptq1") val-idx)))))
                     ((1) (json->string (hash ("weight-arena-mode" (list-ref '("paged-slab" "disaggregated" "paged-slab" "disaggregated") val-idx)))))
                     (else (json->string (hash ("kv-page-layout" (list-ref '("hybrid-gdn" "mla-latent" "hybrid-gdn" "mla-latent") val-idx))))))))
        (let-values (((ok? g1 _err) (dynamic-config-reload-json! rt 'models pay)))
          (let ((tel (dynamic-config-telemetry rt 'models)))
            (and (not ok?)
                 (fx= g1 g0)
                 (fx= (%aget tel 'weight-reloads) 0)
                 (fx>= (%aget tel 'rejected-reloads) 1))))))

    (property "valid-hot-reload-and-gateway-sync" (spec)
      (trials: 24) (seed: 612)
      ((ia  (gen-fixnum-range 0 13))
       (ib  (gen-fixnum-range 0 13))
       (cap (gen-fixnum-range 2 8)))
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (ctrl (new-mesh-gateway-ctrl max-conns: 8))
             (_att (mesh-gateway-attach-dynamic-config! ctrl rt))
             (pay  (%json-for-profile-subset ia ib cap)))
        (let-values (((ok? g1 _us) (dynamic-config-reload-json! rt 'models pay)))
          (let* ((synced? (mesh-gateway-sync-dynamic-config! ctrl))
                 (mods    (mesh-gateway-active-models ctrl))
                 (def-exp (symbol->string (list-ref %catalog-profiles (modulo ia %catalog-len))))
                 (tel     (dynamic-config-telemetry rt 'models)))
            (and ok?
                 synced?
                 (fx= g1 2)
                 (fx= (mesh-gateway-dynamic-config-gen ctrl) g1)
                 (pair? mods)
                 (string=? (mesh-gateway-default-model-id ctrl) def-exp)
                 (fx= (%aget tel 'weight-reloads) 0)
                 (fx= (%aget tel 'torn-reads) 0))))))

    (property "unknown-profile-and-tombstone-fail-closed" (spec)
      (trials: 24) (seed: 613)
      ((k (gen-fixnum-range 1 50)))
      (let* ((rt  (make-dynamic-config-runtime DefaultConfigInterface.))
             (g0  (dynamic-config-active-gen rt 'models))
             (bad (json->string (hash ("active-profile-ids" (list (string-append "unknown-model-" (number->string k))))))))
        (let-values (((ok1 g1 _e1) (dynamic-config-reload-json! rt 'models bad))
                     ((ok2 g2 _e2) (dynamic-config-reload-json! rt 'models "{\"hardcoded-qwen-pair\": true}"))
                     ((ok3 g3 _e3) (dynamic-config-reload-json! rt 'hardcoded-model-table "{\"max-active-models\": 2}")))
          (and (not ok1) (not ok2) (not ok3)
               (fx= g1 g0) (fx= g2 g0) (fx= g3 0)
               (fx= (dynamic-config-active-gen rt 'models) g0)))))

    (property "shadow-cas-and-bounded-rollback-ring" (spec)
      (trials: 16) (seed: 614)
      ((n-reloads (gen-fixnum-range 2 10)))
      (let* ((rt (make-dynamic-config-runtime DefaultConfigInterface. max-history: 4)))
        (let-values (((sh-ok? base-gen snap)
                      (dynamic-config-eval-shadow-candidate
                        rt 'models
                        (%json-for-profile-subset 3 5 4)
                        #f)))
          (let lp ((i 0))
            (when (fx< i n-reloads)
              (dynamic-config-reload-json! rt 'models (%json-for-profile-subset i (fx+ i 1) 4))
              (lp (fx+ i 1))))
          (let-values (((prom-ok? _pg prom-err)
                        (dynamic-config-promote-if-gen! rt 'models base-gen snap)))
            (let* ((gen-before-rb (dynamic-config-active-gen rt 'models)))
              (let-values (((rb-ok? rb-gen _rb-us) (dynamic-config-rollback! rt 'models)))
                (let ((tel (dynamic-config-telemetry rt 'models)))
                  (and sh-ok?
                       (not prom-ok?)
                       (eq? prom-err 'stale-base-gen-conflict)
                       rb-ok?
                       (fx= rb-gen (fx+ gen-before-rb 1))
                       (fx<= (%aget tel 'history-len) 4)
                       (fx= (%aget tel 'weight-reloads) 0))))))))))

  (complexity
    (law "wait-free-pinned-catalog-read-const-time" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
          (let lp ((i 0))
            (when (fx< i (min n 8))
              (dynamic-config-reload-json! rt 'models (%json-for-profile-subset i (fx+ i 1) 4))
              (lp (fx+ i 1))))
          rt))
      (op: (rt _sz)
        (dynamic-config-with-pinned rt 'models
          (lambda (gen _p desc)
            (fx+ gen (length (model-catalog-desc-active-profile-ids desc))))))))

  (benchmarks
    (benchmark "dynamic-config-models-wait-free-read" (spec)
      (iters: 800)
      (warmup: 40)
      (samples: 3)
      (setup: () (make-dynamic-config-runtime DefaultConfigInterface.))
      (op: (rt)
        (dynamic-config-with-pinned rt 'models
          (lambda (gen _p desc)
            (fx+ gen (model-catalog-desc-max-active-models desc))))))))

(define-algorithm-test-suite dynamic-config-model-catalog-pbt-test
  "Unified POO Dynamic Configuration & Model Catalog PBT"
  DynamicConfigModelCatalogSpec.)

(def dynamic-config-model-catalog-extra-unit-test
  (test-suite "Unified Dynamic Configuration Models Domain & Gateway Wiring"
    (test-case "Declarative vLLM/SGLang aliases, reactive Scheme $computed, HTTP dispatch, and gateway /v1/models live sync"
      (let* ((rt      (make-dynamic-config-runtime DefaultConfigInterface.))
             (gw-ctrl (new-mesh-gateway-ctrl max-conns: 8))
             (gw      (.o ctrl: gw-ctrl))
             (http    (make-dynamic-config-http-dispatch rt)))
        ;; 1. Auto-discovered `models` domain + attached gateway starts synchronized
        (check (and (memq 'models (dynamic-config-domain-ids rt)) #t) => #t)
        (check (mesh-gateway-attach-dynamic-config! gw-ctrl rt) => #t)
        (check (mesh-gateway-default-model-id gw-ctrl) => "qwen4-35b-a3b-moe")

        ;; 2. Declarative domain alias `model-catalog` + vLLM/SGLang slot aliases
        (let-values (((ok? gen _us)
                      (dynamic-config-reload-json!
                        rt 'model-catalog
                        "{\"served-model-name\": \"gemma4-26b-a4b-moe\", \"served-models\": [\"gemma4-26b-a4b-moe\", \"llama4-scout-17b-16e\"], \"max-loaded-models\": 6}")))
          (check ok? => #t)
          (check gen => 2)
          (check (dynamic-config-default-model-id rt) => "gemma4-26b-a4b-moe")
          (check (length (dynamic-config-active-model-profiles rt)) => 2)
          (check (mesh-gateway-sync-dynamic-config! gw-ctrl) => #t)
          (check (mesh-gateway-default-model-id gw-ctrl) => "gemma4-26b-a4b-moe")
          (let ((mj (mesh-gateway-models-json (mesh-gateway-active-models gw-ctrl))))
            (check (length (hash-ref mj "data")) => 2)))

        ;; 3. Native Scheme POO `$computed(self, super)` dynamically derives `default-model-id`
        (let-values (((ok-s _gs _uss)
                      (dynamic-config-reload-scheme!
                        rt 'models
                        "(poo-overlay
                           ($computed default-model-id
                             (lambda (self super)
                               (let ((xs (.@ self active-profile-ids)))
                                 (if (pair? xs) (symbol->string (car (reverse xs))) (super))))))")))
          (check ok-s => #t)
          (check (dynamic-config-default-model-id rt) => "llama4-scout-17b-16e"))

        ;; 4. Admin-gated `/v1/admin/config/*` route rejects non-admin (`403`) and updates on admin (`200`)
        (let ((r-deny (mesh-gateway-handle-dynamic-config-route!
                        gw "POST /v1/admin/config/models/json HTTP/1.1"
                        "{\"active-profile-ids\": [\"deepseek-v3-671b-mla-moe\"]}"
                        '((is-admin . #f)))))
          (check (car r-deny) => "403 Forbidden"))
        (let ((r-ok (mesh-gateway-handle-dynamic-config-route!
                      gw "POST /v1/admin/config/models/json HTTP/1.1"
                      "{\"active-profile-ids\": [\"deepseek-v3-671b-mla-moe\"]}"
                      '((is-admin . #t)))))
          (check (car r-ok) => "200 OK")
          (check (mesh-gateway-default-model-id gw-ctrl) => "deepseek-v3-671b-mla-moe"))

        ;; 5. Admin HTTP `/v1/admin/config/domains` and `/v1/admin/config/models/catalog` return 200
        (let-values (((c-dom _ct1 b-dom) (http "GET" "/v1/admin/config/domains" ""))
                     ((c-cat _ct2 b-cat) (http "GET" "/v1/admin/config/models/catalog" "")))
          (check c-dom => 200)
          (check c-cat => 200)
          (let* ((jopts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
                 (dh (string->json b-dom jopts))
                 (ch (string->json b-cat jopts)))
            (check (hash-ref dh "ok") => #t)
            (check (hash-ref ch "default_model_id") => "deepseek-v3-671b-mla-moe")))

        ;; 6. Rollback via admin HTTP restores previous catalog and auto-syncs gateway
        (let ((r-rb (mesh-gateway-handle-dynamic-config-route!
                      gw "POST /v1/admin/config/models/rollback HTTP/1.1"
                      ""
                      '((is-admin . #t)))))
          (check (car r-rb) => "200 OK")
          (check (mesh-gateway-default-model-id gw-ctrl) => "llama4-scout-17b-16e"))))))
