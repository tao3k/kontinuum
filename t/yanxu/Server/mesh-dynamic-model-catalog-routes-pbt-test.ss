;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/mesh-dynamic-model-catalog-routes-pbt-test
;;; Feature:   Zero-GPU PBT verifying that `/v1/models`, `/health`, `/readyz`,
;;;            `/v1/8d/telemetry`, `/get_model_info`, and dynamic config reloads
;;;            reflect the active POO `ModelProfileCatalog` with zero hardcoded
;;;            model lists or static `co_resident_gb` constants.

(import :std/test
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-cloud-daemon
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-routes
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot)

(export mesh-dynamic-model-catalog-routes-pbt-test)

(def (%make-minimal-mock-gw gw-ctrl)
  (let* ((lc (make-gateway-lifecycle-state "/tmp/mock-dynamic-catalog.kpack" -1))
         (gw (.o ctrl: gw-ctrl
                 lifecycle: lc
                 model-slots: '())))
    (for-each (lambda (_v) (void))
      (list (.@ gw ctrl) (.@ gw lifecycle) (.@ gw model-slots)))
    gw))

(def (%full-telemetry-alist ctrl)
  (append
    (mesh-gateway-sync-telemetry-alist ctrl)
    '((emmu-cache-native-only . #t) (planes-disjoint . #t)
      (emmu-publishes . 0) (emmu-ghost-hits . 0) (emmu-forks . 0)
      (emmu-parks . 0) (emmu-recalls . 0) (pack-dedup-hits . 0)
      (pack-dedup-saved-bytes . 0) (pack-restore-syscalls . 0)
      (pack-compacts . 0) (pack-generation . 1) (pack-retracted-after . 0)
      (tenant-rejects . 0) (emmu-absorbs . 0) (emmu-reject-rollbacks . 0)
      (emmu-dred-invalidations . 0) (emmu-firewall-rollbacks . 0)
      (emmu-rollback-restore-syscalls . 0) (emmu-s32-neon-parity . #t)
      (emmu-s32-last-pruned . 0) (emmu-s32-last-sink-local-kept . 0)
      (emmu-s32-last-iso-excluded . 0) (ub-transfers . 0)
      (ub-qwen-capture-bps . 0) (ub-gemma-capture-bps . 0)
      (ub-ood-offset-bps . 0) (ub-disk-reads . 0) (cm-transfer-runs . 0)
      (cm-gemma-ood-before . 0) (cm-gemma-ood-after . 0)
      (cm-domain-a-retain-ood . 0) (cm-early-exit-unlocked . 0)
      (cm-rollback-ok . 0) (cm-disk-gguf-reads . 0) (mc-transfer-runs . 0)
      (mc-total-unique-subwords . 0) (mc-active-clusters-gemma . 0)
      (mc-active-clusters-qwen . 0) (mc-single-overflow-ood . 0)
      (mc-gemma-all3-ood-after . 0) (mc-qwen-all3-ood-after . 0)
      (mc-cluster-recall-ok . 0) (mc-cluster-recall-syscalls . 0)
      (pm-chat-turns . 0) (pm-k-max-cap . 4) (pm-total-clusters . 0)
      (pm-peak-active-clusters . 0) (pm-total-unique-subwords . 0)
      (pm-cold-clusters-parked . 0) (pm-revisit-recalled . 0)
      (pm-revisit-recalls-total . 0) (pm-revisit-syscalls . 0)
      (pm-revisit-ood-after . 0) (pm-revisit-early-exit . 0)
      (pm-tenant-rejects . 0) (pm-distinct-tenants . 0)
      (pm-online-compactions . 0) (pm-retracted-clusters . 0)
      (pm-pack-generation . 1) (pm-pack-retracted-after . 0))))

(def (%read-file-text path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (apply string-append (reverse acc))
            (lp (cons (string-append ln "\n") acc))))))))

(def (%contains-substr? hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (let lp ((i 0))
      (cond
        ((> (+ i nlen) hlen) #f)
        ((string=? (substring hay i (+ i nlen)) needle) #t)
        (else (lp (+ i 1)))))))

(def mesh-dynamic-model-catalog-routes-pbt-test
  (test-suite "Profile-Driven Dynamic Multi-Model Catalog Routes"

    (test-case "1. Single custom profile propagates across /v1/models, /health, /readyz, /v1/8d/telemetry, /get_model_info"
      (let* ((sp1  (mesh-gateway-resolve-model-spec
                     'deepseek-v3-671b-mla-moe
                     id: "deepseek-v3-custom"
                     gguf-path: "/models/deepseek-v3.gguf"
                     kidx-path: "/models/deepseek-v3.kidx"
                     size-gb: 11.25))
             (ctrl (new-mesh-gateway-ctrl active-models: (list sp1)))
             (gw   (%make-minimal-mock-gw ctrl))
             (tel  (%full-telemetry-alist ctrl))
             (mj   (mesh-gateway-models-json (mesh-gateway-active-models ctrl)))
             (hj   (mesh-gateway-health-json (mesh-gateway-active-models ctrl)))
             (rz   (cloud-daemon-readyz-response gw telemetry: tel))
             (tj   (http-json-parse (http-format-mesh-telemetry-json tel)))
             (mi   (standard-protocol-try-http-route!
                     gw "GET /get_model_info HTTP/1.1" "" '((is-admin . #t))
                     (lambda _a '())
                     (lambda () tel))))
        ;; /v1/models
        (check (length (hash-ref mj "data")) => 1)
        (check (hash-ref (car (hash-ref mj "data")) "id") => "deepseek-v3-custom")
        ;; /health
        (check (hash-ref hj "co_resident_models") => 1)
        (check (hash-ref hj "co_resident_gb") => 11.25)
        (check (hash-ref hj "models") => '("deepseek-v3-custom"))
        ;; /readyz
        (check (car rz) => "200 OK")
        (check (hash-ref (cdr rz) "co_resident_models") => 1)
        (check (hash-ref (cdr rz) "co_resident_gb") => 11.25)
        (check (hash-ref (cdr rz) "models") => '("deepseek-v3-custom"))
        ;; /v1/8d/telemetry
        (check (hash-ref tj "co_resident_models") => 1)
        (check (hash-ref tj "co_resident_gb") => 11.25)
        (check (hash-ref tj "models") => '("deepseek-v3-custom"))
        ;; /get_model_info
        (check (car mi) => "200 OK")
        (check (hash-ref (cadr mi) "co_resident_models") => 1)
        (check (hash-ref (cadr mi) "co_resident_gb") => 11.25)
        (check (hash-ref (cadr mi) "models") => '("deepseek-v3-custom"))))

    (test-case "2. Hot-swap to 3 active profiles updates all endpoints atomically"
      (let* ((sp-a (mesh-gateway-resolve-model-spec
                     'llama4-scout-17b-16e id: "llama4-scout" size-gb: 6.5))
             (sp-b (mesh-gateway-resolve-model-spec
                     'gemma4-31b-dense id: "gemma4-31b" size-gb: 8.25))
             (sp-c (mesh-gateway-resolve-model-spec
                     'gemma4-26b-a4b-moe id: "gemma4-26b" size-gb: 4.5))
             (ctrl (new-mesh-gateway-ctrl active-models: (list sp-a)))
             (gw   (%make-minimal-mock-gw ctrl)))
        (mesh-gateway-set-active-models! ctrl (list sp-a sp-b sp-c))
        (let* ((tel (%full-telemetry-alist ctrl))
               (rz  (cloud-daemon-readyz-response gw telemetry: tel))
               (tj  (http-json-parse (http-format-mesh-telemetry-json tel)))
               (mi  (standard-protocol-try-http-route!
                      gw "GET /get_model_info HTTP/1.1" "" '((is-admin . #t))
                      (lambda _a '())
                      (lambda () tel))))
          (check (hash-ref (cdr rz) "co_resident_models") => 3)
          (check (hash-ref (cdr rz) "co_resident_gb") => 19.25)
          (check (hash-ref (cdr rz) "models") => '("llama4-scout" "gemma4-31b" "gemma4-26b"))
          (check (hash-ref tj "co_resident_models") => 3)
          (check (hash-ref tj "co_resident_gb") => 19.25)
          (check (hash-ref (cadr mi) "co_resident_models") => 3)
          (check (hash-ref (cadr mi) "co_resident_gb") => 19.25)
          (check (hash-ref (cadr mi) "models") => '("llama4-scout" "gemma4-31b" "gemma4-26b")))))

    (test-case "3. Zero static 42.66 or hardcoded dual-model list in route/daemon modules"
      (for-each
        (lambda (f)
          (let ((src (%read-file-text f)))
            (check (%contains-substr? src "42.66") => #f)
            (check (%contains-substr? src "(\"qwen4-35b-a3b\" \"gemma-4-26b-a4b\")") => #f)))
        '("server/http-plane/features/cluster-gateway/standard-serving-routes.ss"
          "server/http-plane/features/cluster-gateway/packstore-cloud-daemon.ss"
          "server/http-plane/features/cluster-gateway/packstore-observability-quota.ss"
          "server/http-plane/features/cluster-gateway/mesh-http-router.ss")))

    (test-case "4. standard-canonical-model & standard-default-model-id follow active POO ModelCatalog"
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (let-values (((ok? _res) (dynamic-config-apply-preset! rt "dense-high-throughput")))
          (check ok? => #t)
          (unwind-protect
            (begin
              (refresh-serve-dynamic-config-cache! rt)
              (check (standard-default-model-id) => "gemma4-31b-dense")
              (check (standard-canonical-model "") => "gemma4-31b-dense")
              (check (standard-canonical-model "deepseek-v3-custom") => "deepseek-v3-custom")
              (check (standard-canonical-model "gemma") => "gemma-4-26b-a4b")
              (check (standard-canonical-model "qwen") => "qwen4-35b-a3b"))
            (begin
              (dynamic-config-apply-preset! rt "interactive-low-latency")
              (refresh-serve-dynamic-config-cache! rt))))))))
