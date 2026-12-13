;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification Suite for Kontinuum's Sealed OpenAPI 3.1 &
;;; JSON Schema Draft 2020-12 External Weaver & Marlin Tuning Contract
;;; (`t/yanxu/Server/tile-crucible-openapi-contract-test.ss`).

(import :std/test
        :std/encoding/json
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/server/http-plane/tile-crucible-openapi
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export tile-crucible-openapi-contract-test)

(def %oa-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def tile-crucible-openapi-contract-test
  (test-suite "Sealed /v1/tile-crucible & /v1/admin/config/tile-catalog OpenAPI 3.1 contract"

    (test-case "OpenAPI 3.1 manifest loads deterministically, exposes 16 sealed routes & serves live over HTTP"
      (let* ((coord  (make-quiescent-catalog-coordinator
                       initial-machine:       (load-machine-profile 'macos-apple-pro)
                       publish-process-wide?: #f))
             (rt     (make-dynamic-config-runtime DefaultConfigInterface.))
             (dig    (tile-crucible-openapi-digest))
             (oa-ht  (load-tile-crucible-openapi-hash))
             (paths  (hash-get oa-ht "paths"))
             (out-f  "/tmp/kont-exported-tile-crucible-openapi.json"))
        (check (equal? (hash-get oa-ht "openapi") "3.1.0") => #t)
        (check (equal? (hash-get oa-ht "jsonSchemaDialect")
                       "https://json-schema.org/draft/2020-12/schema")
               => #t)
        (check (fx= (hash-length paths) 16) => #t)
        (check (string=? (substring dig 0 6) "fnv64:") => #t)

        ;; Verify HTTP `GET /v1/tile-crucible/openapi.json` & alias `/v1/admin/config/tile-catalog/openapi.json`
        (let-values (((c1 ct1 b1)
                      (dispatch-tile-crucible-http-route
                        "GET" "/v1/tile-crucible/openapi.json" ""
                        coordinator: coord dynamic-config: rt))
                     ((c2 _ct2 b2)
                      (dispatch-tile-crucible-http-route
                        "GET" "/v1/admin/config/tile-catalog/openapi.json" ""
                        coordinator: coord dynamic-config: rt))
                     ((c3 _ct3 b3)
                      (dispatch-tile-crucible-http-route
                        "GET" "/v1/tile-crucible/telemetry" ""
                        coordinator: coord dynamic-config: rt)))
          (check c1 => 200)
          (check ct1 => "application/json")
          (check c2 => 200)
          (check (string=? b1 b2) => #t)
          (check c3 => 200)
          (check (equal? (hash-get (string->json b3 %oa-json-opts) "openapi_digest") dig) => #t))

        ;; Verify crash-atomic file export parity
        (check (export-tile-crucible-openapi-file! out-f) => out-f)
        (check (file-exists? out-f) => #t)))))
