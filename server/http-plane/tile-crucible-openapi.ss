;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed OpenAPI 3.1 & JSON Schema Draft 2020-12 Contract Loader & Exporter
;;; for Kontinuum's `/v1/tile-crucible/*` and `/v1/admin/config/tile-catalog/*`
;;; External Weaver & Marlin Open-Tuning Protocol
;;; (`server/http-plane/tile-crucible-openapi.ss`).
;;;
;;; Strictly ZERO raw mutexes (`:std/sync/atomic`), ZERO `Any`, ZERO `eval`.

(import :std/encoding/json
        (only-in :std/misc/ports read-file-string)
        (only-in :std/source this-source-path)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        :tao3k/kontinuum/runtime/config/config-guard
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-read-file-string))

(export
  tile-crucible-openapi-manifest-path
  load-tile-crucible-openapi-json
  load-tile-crucible-openapi-hash
  tile-crucible-openapi-digest
  export-tile-crucible-openapi-file!)

(def %openapi-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def %openapi-manifest-path
  (path-normalize
    (this-source-path
      this-source-path
      "../../runtime/residency/manifests/tile-crucible-open-tuning-openapi.json")))

;; Lock-free single-snapshot cache storing `(vector raw-json parsed-hash fnv64-digest)`.
(def %openapi-cache-ab (make-atomic-box #f))

(def (%fnv64-hex (s : :string)) => :string
  (let* ((h   (fnv64-u8vector (string->bytes s)))
         (hex (number->string h 16))
         (pad (fxmax 0 (fx- 16 (string-length hex)))))
    (string-append "fnv64:" (make-string pad #\0) hex)))

(def (tile-crucible-openapi-manifest-path) => :string
  %openapi-manifest-path)

(def (%ensure-openapi-bundle!)
  (or (atomic-box-ref %openapi-cache-ab (memory-order acquire))
      (let* ((raw (host-storage-read-file-string %openapi-manifest-path))
             (ht  (string->json raw %openapi-json-opts)))
        (unless (and (hash-table? ht)
                     (equal? (hash-get ht "openapi") "3.1.0")
                     (hash-table? (hash-get ht "paths"))
                     (hash-table? (hash-get ht "components")))
          (error "tile-crucible-openapi: invalid OpenAPI 3.1 manifest"
                 %openapi-manifest-path))
        (let ((bundle (vector raw ht (%fnv64-hex raw))))
          (atomic-box-set! %openapi-cache-ab bundle (memory-order release))
          bundle))))

(def (load-tile-crucible-openapi-json) => :string
  (:- (vector-ref (%ensure-openapi-bundle!) 0) :string))

(def (load-tile-crucible-openapi-hash)
  (vector-ref (%ensure-openapi-bundle!) 1))

(def (tile-crucible-openapi-digest) => :string
  (:- (vector-ref (%ensure-openapi-bundle!) 2) :string))

(def (export-tile-crucible-openapi-file! (out-path : :string)) => :string
  (let ((raw (load-tile-crucible-openapi-json)))
    (config-atomic-write-string! out-path raw)
    out-path))
