;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigScientificInterfaceTest
;;;
;;; Fast zero-GPU `Std.Testing` verification suite (PBT + O-const complexity +
;;; microbenchmark + HTTP/CLI/gateway integration) for Kontinuum's Scientific
;;; User-Facing POO Dynamic Configuration Interface (`REQ-DCSI-1` .. `REQ-DCSI-6`).

(export DynamicConfigScientificSpec.
        dynamic-config-scientific-interface-pbt-test
        dynamic-config-scientific-interface-extra-unit-test)

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/profiles/config/types
        :tao3k/kontinuum/profiles/config/objects
        (only-in :tao3k/kontinuum/profiles/inference/objects list-model-profiles)
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/config/dynamic-config-cli
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-routes)

(def %dcsi-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%dcsi-find-slot-row rows slot-name)
  (let lp ((xs rows))
    (cond
     ((null? xs) #f)
     ((equal? (hash-get (car xs) "slot") slot-name) (car xs))
     (else (lp (cdr xs))))))

(.def (DynamicConfigScientificEngine. @ [AlgorithmEngineBase.])
  feature-name: 'dynamic-config-scientific-interface
  execute: (lambda (rt)
             (dynamic-config-explain-domain-hash rt 'models)))

(define-algorithm-spec DynamicConfigScientificSpec. [AlgorithmVerificationSpec.]
  (engine: DynamicConfigScientificEngine.)
  (feature: 'dynamic-config-scientific-interface)

  (properties
    (property "dry-run-plan-strictly-read-only-and-exact-diff"
      (spec)
      (trials: 24)
      (seed: 621)
      ((sl      (gen-fixnum-range 100 1500))
       (bad?    (gen-bool)))
      (let* ((rt     (make-dynamic-config-runtime DefaultConfigInterface.))
             (g0-s   (dynamic-config-active-gen rt 'serving))
             (g0-m   (dynamic-config-active-gen rt 'models))
             (h0-s   (hash-get (dynamic-config-history-hash rt 'serving) "history_len"))
             (patch  (if bad?
                       "{\"policy-bits\": 7}"
                       (string-append "{\"slice-us\": " (number->string sl) "}")))
             (plan   (dynamic-config-plan-json-hash rt 'serving patch))
             (ok?    (hash-get plan "ok"))
             (g1-s   (dynamic-config-active-gen rt 'serving))
             (g1-m   (dynamic-config-active-gen rt 'models))
             (h1-s   (hash-get (dynamic-config-history-hash rt 'serving) "history_len")))
        (and (fx= g0-s g1-s)
             (fx= g0-m g1-m)
             (fx= h0-s h1-s)
             (eq? (hash-get plan "dry_run") #t)
             (if bad?
               (not ok?)
               (and ok?
                    (if (fx= sl 1200)
                      (fx= (hash-get plan "changed_count") 0)
                      (and (fx= (hash-get plan "changed_count") 1)
                           (equal? (hash-get (car (hash-get plan "changes")) "after") sl))))))))

    (property "five-layer-provenance-matches-exact-precedence-and-computed"
      (spec)
      (trials: 24)
      (seed: 622)
      ((use-j  (gen-bool))
       (use-e  (gen-bool))
       (use-s  (gen-bool))
       (use-c  (gen-bool)))
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (when use-j
          (dynamic-config-reload-json! rt 'serving "{\"slice-us\": 900}"))
        (when use-e
          (dynamic-config-reload-evolution-json! rt 'serving "{\"slice-us\": 850}"))
        (when use-s
          (dynamic-config-reload-scheme! rt 'serving
            "(poo-overlay ($computed slice-us (lambda (self super) (- (super) 50))))"))
        (when use-c
          (dynamic-config-reload-case-json! rt 'serving "{\"slice-us\": 777}"))
        (let* ((exp    (dynamic-config-explain-domain-hash rt 'serving))
               (row    (%dcsi-find-slot-row (hash-get exp "slots") "slice-us"))
               (origin (hash-get row "origin_layer"))
               (comp?  (hash-get row "computed"))
               (val    (hash-get row "value"))
               (expect-origin (cond
                               (use-c "user-case")
                               (use-s "user-scheme")
                               (use-e "evolution")
                               (use-j "domain-json")
                               (else  "base-profile")))
               (expect-comp   (and (not use-c) use-s))
               (expect-val    (cond
                               (use-c 777)
                               (use-s (- (cond (use-e 850) (use-j 900) (else 1200)) 50))
                               (use-e 850)
                               (use-j 900)
                               (else  1200))))
          (and (equal? origin expect-origin)
               (eq? comp? expect-comp)
               (equal? val expect-val)))))

    (property "atomic-bundle-all-or-nothing-across-coupled-domains"
      (spec)
      (trials: 24)
      (seed: 623)
      ((m-ok?  (gen-bool))
       (s-ok?  (gen-bool))
       (sl     (gen-fixnum-range 200 1400)))
      (let* ((rt     (make-dynamic-config-runtime DefaultConfigInterface.))
             (gm0    (dynamic-config-active-gen rt 'models))
             (gs0    (dynamic-config-active-gen rt 'serving))
             (m-json (if m-ok?
                       "{\"default-model-id\":\"gemma4-31b-dense\",\"active-profile-ids\":[\"gemma4-31b-dense\"],\"fallback-profile-id\":\"gemma4-31b-dense\"}"
                       "{\"default-model-id\":\"missing-model-xyz\",\"active-profile-ids\":[\"missing-model-xyz\"],\"fallback-profile-id\":\"missing-model-xyz\"}"))
             (s-json (if s-ok?
                       (string-append "{\"slice-us\":" (number->string sl) "}")
                       "{\"slice-us\":99999}"))
             (bundle (string-append "{\"domains\":{\"serving\":" s-json ",\"models\":" m-json "}}")))
        (let-values (((ok? res) (dynamic-config-apply-bundle! rt bundle)))
          (let ((gm1 (dynamic-config-active-gen rt 'models))
                (gs1 (dynamic-config-active-gen rt 'serving)))
            (if (and m-ok? s-ok?)
              (and ok?
                   (eq? (hash-get res "committed") #t)
                   (fx= gm1 (fx+ gm0 1))
                   (fx= gs1 (fx+ gs0 1))
                   (equal? (dynamic-config-default-model-id rt) "gemma4-31b-dense"))
              (and (not ok?)
                   (eq? (hash-get res "committed") #f)
                   (fx= gm1 gm0)
                   (fx= gs1 gs0)))))))

    (property "single-source-schema-reflects-proto-record-and-mutability"
      (spec)
      (trials: 12)
      (seed: 624)
      ((idx (gen-fixnum-range 0 3)))
      (let* ((rt   (make-dynamic-config-runtime DefaultConfigInterface.))
             (doms '(models serving headroom concurrency))
             (did  (list-ref doms idx))
             (sch  (dynamic-config-domain-schema-hash rt did))
             (flds (hash-get sch "fields"))
             (hots (hash-get sch "hot_slots"))
             (clds (hash-get sch "cold_slots")))
        (and (eq? (hash-get sch "ok") #t)
             (equal? (hash-get sch "domain") (symbol->string did))
             (fx= (length flds) (fx+ (length hots) (length clds)))
             (if (eq? did 'models)
               (fx= (length (hash-get sch "supported_profiles"))
                    (length (list-model-profiles)))
               #t)))))

  (complexity
    (law "introspect-explain-const-time"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
          (dynamic-config-reload-json! rt 'serving "{\"slice-us\": 950}")
          rt))
      (op: (rt _sz)
        (hash-get (dynamic-config-explain-domain-hash rt 'serving) "active_gen"))))

  (benchmarks
    (benchmark "dynamic-config-plan-and-explain"
      (spec)
      (iters: 300)
      (warmup: 20)
      (samples: 3)
      (setup: ()
        (make-dynamic-config-runtime DefaultConfigInterface.))
      (op: (rt)
        (dynamic-config-explain-domain-hash rt 'models)))))

(define-algorithm-test-suite dynamic-config-scientific-interface-pbt-test
  "Runtime.Config Scientific User-Facing POO Introspection, Dry-Run Plan & Atomic Bundle PBT"
  DynamicConfigScientificSpec.)

(def dynamic-config-scientific-interface-extra-unit-test
  (test-suite "Runtime.Config Scientific User-Facing POO Introspection, Dry-Run Plan & Atomic Multi-Domain Bundle"

    (test-case "HTTP Admin Dispatch serves schema, explain, history, plan, plan-scheme ($computed cascade), and atomic bundle"
      (let* ((rt       (make-dynamic-config-runtime DefaultConfigInterface.))
             (dispatch (make-dynamic-config-http-dispatch rt)))
        ;; 1. Single-source schema reflection on models domain
        (let-values (((c _ct body) (dispatch "GET" "/v1/admin/config/models/schema" "")))
          (let ((h (string->json body %dcsi-json-opts)))
            (check c => 200)
            (check (hash-get h "domain") => "models")
            (check (and (member "pinned-weight-dtype" (hash-get h "cold_slots")) #t) => #t)
            (check (and (member "gemma4-31b-dense" (hash-get h "supported_profiles")) #t) => #t)))

        ;; 2. Strictly read-only plan-scheme captures reactive `$computed(self, super)` cascade without mutating active-gen!
        (let-values (((c _ct body)
                      (dispatch "POST" "/v1/admin/config/serving/plan-scheme"
                        "(poo-overlay ($computed slice-us (lambda (self super) (- (super) 200))))")))
          (let ((h (string->json body %dcsi-json-opts)))
            (check c => 200)
            (check (hash-get h "dry_run") => #t)
            (check (hash-get h "base_gen") => 1)
            (check (hash-get h "projected_gen") => 2)
            (check (hash-get h "changed_count") => 1)
            (check (hash-get (car (hash-get h "changes")) "before") => 1200)
            (check (hash-get (car (hash-get h "changes")) "after") => 1000)
            ;; Still gen 1!
            (check (dynamic-config-active-gen rt 'serving) => 1)))

        ;; 3. Cold-slot mutation via plan-scheme is rejected fail-closed (422)
        (let-values (((c _ct body)
                      (dispatch "POST" "/v1/admin/config/serving/plan-scheme"
                        "(poo-overlay (policy-bits 4))")))
          (let ((h (string->json body %dcsi-json-opts)))
            (check c => 422)
            (check (hash-get h "ok") => #f)
            (check (dynamic-config-active-gen rt 'serving) => 1)))

        ;; 4. Bundle plan previews both coupled domains without mutating either
        (let ((bundle-ok
                (string-append
                  "{\"domains\":{"
                  "\"models\":{\"default-model-id\":\"gemma4-31b-dense\",\"active-profile-ids\":[\"gemma4-31b-dense\"],\"fallback-profile-id\":\"gemma4-31b-dense\"},"
                  "\"serving\":{\"json\":{\"slice-us\":880},\"scheme\":\"(poo-overlay ($computed vsync-yield-us (lambda (self super) (+ (super) 50))))\"}"
                  "}}")))
          (let-values (((c _ct body) (dispatch "POST" "/v1/admin/config/bundle/plan" bundle-ok)))
            (let ((h (string->json body %dcsi-json-opts)))
              (check c => 200)
              (check (hash-get h "ok") => #t)
              (check (hash-get h "dry_run") => #t)
              (check (hash-get h "domain_count") => 2)
              (check (dynamic-config-active-gen rt 'models) => 1)
              (check (dynamic-config-active-gen rt 'serving) => 1)))

          ;; 5. Bundle apply commits BOTH domains atomically and explain/history reflect it
          (let-values (((c _ct body) (dispatch "POST" "/v1/admin/config/bundle/apply" bundle-ok)))
            (let ((h (string->json body %dcsi-json-opts)))
              (check c => 200)
              (check (hash-get h "committed") => #t)
              (check (dynamic-config-active-gen rt 'models) => 2)
              (check (dynamic-config-active-gen rt 'serving) => 2)))

          ;; 6. Explain shows exact winning origin & computed flag
          (let-values (((c _ct body) (dispatch "GET" "/v1/admin/config/serving/explain" "")))
            (let* ((h   (string->json body %dcsi-json-opts))
                   (r-s (%dcsi-find-slot-row (hash-get h "slots") "slice-us"))
                   (r-y (%dcsi-find-slot-row (hash-get h "slots") "vsync-yield-us")))
              (check c => 200)
              (check (hash-get r-s "origin_layer") => "domain-json")
              (check (hash-get r-s "value") => 880)
              (check (hash-get r-y "origin_layer") => "user-scheme")
              (check (hash-get r-y "computed") => #t)
              (check (hash-get r-y "value") => 250)))

          ;; 7. History ring shows both generations and `can_rollback = #t`
          (let-values (((c _ct body) (dispatch "GET" "/v1/admin/config/models/history" "")))
            (let ((h (string->json body %dcsi-json-opts)))
              (check c => 200)
              (check (hash-get h "history_len") => 2)
              (check (hash-get h "can_rollback") => #t))))))

    (test-case "Live mesh-gateway admin bundle apply atomically updates serving + models and syncs active catalog"
      (let* ((rt      (make-dynamic-config-runtime DefaultConfigInterface.))
             (gw-ctrl (new-mesh-gateway-ctrl max-conns: 16))
             (gw      (.o ctrl: gw-ctrl))
             (admin   '((ok . #t) (is-admin . #t)))
             (guest   '((ok . #t) (is-admin . #f)))
             (bundle  (string-append
                        "{\"models\":{\"default-model-id\":\"gemma4-31b-dense\","
                        "\"active-profile-ids\":[\"gemma4-31b-dense\",\"gemma4-26b-a4b-moe\"],"
                        "\"fallback-profile-id\":\"gemma4-31b-dense\"},"
                        "\"serving\":{\"slice-us\":720}}")))
        (mesh-gateway-attach-dynamic-config! gw-ctrl rt)
        ;; Non-admin rejected 403
        (let ((r403 (mesh-gateway-handle-dynamic-config-route!
                      gw "POST /v1/admin/config/bundle/apply HTTP/1.1" bundle guest)))
          (check (car r403) => "403 Forbidden"))
        ;; Admin bundle apply returns 200 OK AND immediately syncs gateway catalog!
        (let ((r200 (mesh-gateway-handle-dynamic-config-route!
                      gw "POST /v1/admin/config/bundle/apply HTTP/1.1" bundle admin)))
          (check (car r200) => "200 OK")
          (check (hash-get (cdr r200) "committed") => #t)
          (check (mesh-gateway-default-model-id gw-ctrl) => "gemma4-31b-dense")
          (check (length (mesh-gateway-active-models gw-ctrl)) => 2)
          (check (dynamic-config-active-gen rt 'serving) => 2))))

    (test-case "CLI subcommands domains|schema|explain|history|plan work end-to-end"
      (let ((tmp-dir "/tmp/kontinuum-dcsi-cli-test"))
        (check (run-kontinuum-config-subcommand! (list "sync" "--config-dir" tmp-dir)) => 0)
        (check (run-kontinuum-config-subcommand! (list "domains" "--config-dir" tmp-dir)) => 0)
        (check (run-kontinuum-config-subcommand! (list "schema" "--config-dir" tmp-dir "--domain" "models")) => 0)
        (check (run-kontinuum-config-subcommand! (list "explain" "--config-dir" tmp-dir "--domain" "serving")) => 0)
        (check (run-kontinuum-config-subcommand! (list "history" "--config-dir" tmp-dir "--domain" "models")) => 0)
        (check (run-kontinuum-config-subcommand!
                 (list "plan" "--config-dir" tmp-dir "--domain" "serving" "--patch-json" "{\"slice-us\":910}"))
               => 0)
        (check (run-kontinuum-config-subcommand!
                 (list "plan" "--config-dir" tmp-dir "--domain" "serving" "--patch-json" "{\"policy-bits\":9}"))
               => 2)))))
