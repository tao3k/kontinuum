;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: C4 Precedence JSON Manifest Exporter &
;;; Digest-Verified Rehydrator (`runtime/residency/stratum-lazy-exporter.ss`).
;;;
;;; Split cleanly out of `c4-lazy-loader.ss` to keep every runtime module
;;; strictly below the 800-line ceiling (`RUNTIME_IMPORTS_SERVER=0`).

(import :std/encoding/json
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-path-expand host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid))

(export c4-manifest-write!
        c4-manifest-read-digests
        stratum-exporter-tmp-cleanup-fault-count
        reset-stratum-exporter-tmp-cleanup-fault-count!)

(def %c4-manifest-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%id->str id)
  (if (symbol? id) (symbol->string id) (object->string id)))

(def %c4-manifest-atomic-seq-b (make-atomic-fxbox 0))
(def %stratum-exporter-tmp-cleanup-faults (make-atomic-fxbox 0))
(def (stratum-exporter-tmp-cleanup-fault-count) => :fixnum
  (atomic-fxbox-ref %stratum-exporter-tmp-cleanup-faults (memory-order acquire)))
(def (reset-stratum-exporter-tmp-cleanup-fault-count!) => :void
  (atomic-fxbox-set! %stratum-exporter-tmp-cleanup-faults 0 (memory-order release)) (void))

(def (%c4-manifest-write-atomic! (path : :string) (content : :string)) => :void
  (let* ((seq (fx+ (atomic-fxbox-fetch-add! %c4-manifest-atomic-seq-b 1 (memory-order relaxed)) 1))
         (tmp (string-append path ".c4m." (number->string (host-process-current-pid)) "."
                             (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (p)
          (display content p)
          (newline p)
          (force-output p)))
      (host-storage-rename-file tmp path)
      (set! renamed? #t)
      (finally
        (unless renamed?
          (with-catch
            (lambda (_e)
              (atomic-fxbox-fetch-add! %stratum-exporter-tmp-cleanup-faults 1 (memory-order relaxed))
              (void))
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def (c4-manifest-write! (load-order : :list)
                         (unload-order : :list)
                         telemetry
                         (ordered-entries : :list)
                         (dir : :string)
                         (filename : :string := "c4-residency-manifest.json"))
  => :string
  (let* ((manifest-path (host-storage-path-expand filename dir))
         (payload
          (hash ("schema"       "kontinuum.c4-lazy-residency.v2")
                ("load_order"   (map %id->str load-order))
                ("unload_order" (map %id->str unload-order))
                ("telemetry"    telemetry)
                ("entries"      ordered-entries))))
    (%c4-manifest-write-atomic! manifest-path (json->string payload))
    (:- manifest-path :string)))

(def (c4-manifest-read-digests (manifest-path : :string))
  (let* ((raw-str (host-storage-call-with-input-file manifest-path (lambda (p) (read-line p #f))))
         (doc     (string->json raw-str %c4-manifest-json-read-opts))
         (entries (hash-get doc "entries"))
         (digests (make-hash-table)))
    (when (list? entries)
      (for-each
        (lambda (e)
          (hash-put! digests (string->symbol (hash-get e "id")) (hash-get e "digest")))
        entries))
    digests))
