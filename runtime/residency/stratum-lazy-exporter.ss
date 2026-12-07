;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: C4 Precedence JSON Manifest Exporter &
;;; Digest-Verified Rehydrator (`runtime/residency/stratum-lazy-exporter.ss`).
;;;
;;; Split cleanly out of `c4-lazy-loader.ss` to keep every runtime module
;;; strictly below the 800-line ceiling (`RUNTIME_IMPORTS_SERVER=0`).

(import :std/encoding/json)

(export c4-manifest-write!
        c4-manifest-read-digests)

(def %c4-manifest-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%id->str id)
  (if (symbol? id) (symbol->string id) (object->string id)))

(def (c4-manifest-write! (load-order : :list)
                         (unload-order : :list)
                         telemetry
                         (ordered-entries : :list)
                         (dir : :string)
                         (filename : :string := "c4-residency-manifest.json"))
  => :string
  (let* ((manifest-path (path-expand filename dir))
         (payload
          (hash ("schema"       "kontinuum.c4-lazy-residency.v2")
                ("load_order"   (map %id->str load-order))
                ("unload_order" (map %id->str unload-order))
                ("telemetry"    telemetry)
                ("entries"      ordered-entries))))
    (call-with-output-file (list path: manifest-path create: 'maybe truncate: #t)
      (lambda (p)
        (display (json->string payload) p)
        (newline p)))
    (:- manifest-path :string)))

(def (c4-manifest-read-digests (manifest-path : :string))
  (let* ((raw-str (call-with-input-file manifest-path (lambda (p) (read-line p #f))))
         (doc     (string->json raw-str %c4-manifest-json-read-opts))
         (entries (hash-get doc "entries"))
         (digests (make-hash-table)))
    (when (list? entries)
      (for-each
        (lambda (e)
          (hash-put! digests (string->symbol (hash-get e "id")) (hash-get e "digest")))
        entries))
    digests))
