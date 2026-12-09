;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigIo
;;;
;;; Free-layout `<config-dir>/interface.ss` sync, load, watch/poll, JSON export,
;;; and composable HTTP Admin Dispatch (`/v1/admin/config/*`, including
;;; `/v1/admin/config/domains` and `/v1/admin/config/models/catalog`) for
;;; Kontinuum's unified POO Dynamic Configuration interface.
;;; 100% pure Gerbil/Gambit Scheme, ZERO raw mutex locking, ZERO C/FFI.

(import :std/encoding/json
        (only-in :std/misc/ports read-file-string)
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/config/objects
        "config-guard.ss"
        "dynamic-config-codec.ss"
        "dynamic-config-state.ss"
        "dynamic-config-coupled.ss"
        "dynamic-config-introspect.ss")

(export
  dynamic-config-export-json-hash
  dynamic-config-export-json-string
  dynamic-config-domains-manifest-hash
  dynamic-config-sync-dir!
  dynamic-config-load-dir!
  dynamic-config-watch-dir!
  dynamic-config-poll-watched!
  make-dynamic-config-http-dispatch)

(def (dynamic-config-export-json-hash rt domain-id)
  (let-values (((_c ent _n) (dc-resolve-rt-domain rt domain-id)))
    (let ((dom   (dc-domain-entry-domain-obj ent))
          (proto (dynamic-config-active-proto rt domain-id)))
      (proto->json-hash (.@ dom contract) proto))))

(def (dynamic-config-export-json-string rt domain-id)
  (json->string (dynamic-config-export-json-hash rt domain-id)))

(def (dynamic-config-domains-manifest-hash rt)
  (let ((iface    (dynamic-config-interface rt))
        (manifest (make-hash-table)))
    (for-each
      (lambda (did)
        (let-values (((kind canon obj _notes) (resolve-config-domain-entry iface did)))
          (cond
           ((and (eq? kind 'active) (eq? canon did))
            (hash-put! manifest (symbol->string did)
                       (hash ("kind" "active")
                             ("schema-version" (.@ obj schema-version))
                             ("active-gen" (dynamic-config-active-gen rt did))
                             ("cold-slots" (map symbol->string (.@ obj cold-slots))))))
           ((eq? kind 'retired)
            (hash-put! manifest (symbol->string did)
                       (hash ("kind" "retired")
                             ("reason" (.@ obj reason))
                             ("replacement" (if (.@ obj replacement)
                                              (symbol->string (.@ obj replacement))
                                              #f)))))
           ((and (eq? kind 'active) (not (eq? canon did)))
            (hash-put! manifest (symbol->string did)
                       (hash ("kind" "alias")
                             ("target" (symbol->string canon))))))))
      (config-interface-domain-ids iface))
    manifest))

;; Sync `.synced-domains.json`, read-only `defaults/<id>.json`, and generate a
;; starter `<config-dir>/interface.ss` ONLY if one does not already exist.
(def (dynamic-config-sync-dir! rt (dir-override #f))
  (let ((dir (or dir-override (dynamic-config-dir rt))))
    (unless (and (string? dir) (fx> (string-length dir) 0))
      (error "dynamic-config-sync-dir!: no --config-dir configured"))
    (dc-ensure-dir! dir)
    (let ((dflt-root  (path-expand "defaults" dir))
          (manifest   (make-hash-table))
          (active-ids '())
          (iface      (dynamic-config-interface rt)))
      (dc-ensure-dir! dflt-root)
      (for-each
        (lambda (did)
          (let-values (((kind canon obj _notes) (resolve-config-domain-entry iface did)))
            (cond
             ((and (eq? kind 'active) (eq? canon did))
              (set! active-ids (cons did active-ids))
              (let ((dflt (path-expand (string-append (symbol->string did) ".json") dflt-root)))
                (config-atomic-write-string! dflt (dynamic-config-export-json-string rt did))
                (hash-put! manifest (symbol->string did)
                           (hash ("kind" "active")
                                 ("schema-version" (.@ obj schema-version))))))
             ((eq? kind 'retired)
              (hash-put! manifest (symbol->string did)
                         (hash ("kind" "retired")
                               ("reason" (.@ obj reason))
                               ("replacement" (if (.@ obj replacement)
                                                (symbol->string (.@ obj replacement))
                                                #f)))))
             ((and (eq? kind 'active) (not (eq? canon did)))
              (hash-put! manifest (symbol->string did)
                         (hash ("kind" "alias")
                               ("target" (symbol->string canon))))))))
        (config-interface-domain-ids iface))
      (config-atomic-write-string! (path-expand ".synced-domains.json" dir)
                                   (json->string manifest))
      (let ((ifile (path-expand "interface.ss" dir)))
        (unless (file-exists? ifile)
          (config-atomic-write-string!
            ifile
            (call-with-output-string
              (lambda (p)
                (display ";;; Declarative Dynamic Configuration Interface (free folder layout)\n" p)
                (display ";;; Declare any relative .json / .ss paths for each logical domain.\n" p)
                (display "(config-interface\n" p)
                (for-each
                  (lambda (did)
                    (display "  (domain " p)
                    (display (symbol->string did) p)
                    (display "\n    (json \"./defaults/" p)
                    (display (symbol->string did) p)
                    (display ".json\"))\n" p))
                  (reverse active-ids))
                (display ")\n" p))))))
      (dynamic-config-set-dir! rt dir)
      dir)))

;; Load all bindings declared in `<config-dir>/interface.ss` via declarative
;; `Profiles.Config` aliases/tombstones (zero hardcoded user folder assumptions).
(def (dynamic-config-load-dir! rt (dir-override #f))
  (let ((dir (or dir-override (dynamic-config-dir rt)))
        (loaded 0))
    (when (and (string? dir) (file-exists? dir))
      (let* ((ifile   (path-expand "interface.ss" dir))
             (entries (dynamic-config-parse-dir-interface dir)))
        (dynamic-config-set-dir! rt dir)
        (dynamic-config-set-dir-interface-mtime! rt (dc-file-mtime-sec ifile))
        (for-each
          (lambda (dom-entry)
            (let ((did      (car dom-entry))
                  (bindings (cdr dom-entry)))
              (with-catch void
                (lambda ()
                  (let-values (((canon _ent _n) (dc-resolve-rt-domain rt did)))
                    (for-each
                      (lambda (b)
                        (when (eq? (car b) 'evolution)
                          (dynamic-config-set-declared-evolution-path! rt canon (cdr b))))
                      bindings))))
              (for-each
                (lambda (b)
                  (let ((kind (car b))
                        (path (cdr b)))
                    (when (file-exists? path)
                      (let-values (((ok? _g _i)
                                    (case kind
                                      ((json)      (dynamic-config-reload-json-file! rt did path hot-swap?: #f))
                                      ((scheme)    (dynamic-config-reload-scheme-file! rt did path hot-swap?: #f))
                                      ((evolution) (dynamic-config-reload-evolution-json! rt did (read-file-string path) path))
                                      ((case)      (dynamic-config-reload-case-json! rt did (read-file-string path) path))
                                      (else (values #f 0 "unknown binding kind")))))
                        (when ok? (set! loaded (fx+ loaded 1)))))))
                bindings)))
          entries)))
    loaded))

;; Watch `<config-dir>/interface.ss` AND every file declared inside it (atomic watch lists!).
(def (dynamic-config-watch-dir! rt (dir-override #f))
  (let ((dir (or dir-override (dynamic-config-dir rt))))
    (when (and (string? dir) (file-exists? dir))
      (let* ((ifile   (path-expand "interface.ss" dir))
             (entries (dynamic-config-parse-dir-interface dir)))
        (dynamic-config-set-dir! rt dir)
        (dynamic-config-set-dir-interface-mtime! rt (dc-file-mtime-sec ifile))
        (for-each
          (lambda (did)
            (let-values (((_c ent _n) (dc-resolve-rt-domain rt did)))
              (dc-entry-set-watches! ent '())))
          (dynamic-config-domain-ids rt))
        (for-each
          (lambda (dom-entry)
            (let ((did      (car dom-entry))
                  (bindings (cdr dom-entry)))
              (with-catch void
                (lambda ()
                  (let-values (((_c ent _n) (dc-resolve-rt-domain rt did)))
                    (let ((added (map (lambda (b)
                                        (vector (cdr b) (car b) (dc-file-mtime-sec (cdr b))))
                                      bindings)))
                      (dc-entry-set-watches! ent (append added (dc-entry-watches ent)))))))))
          entries)))
    #t))

;; Poll `<config-dir>/interface.ss` AND every declared `.json` / `.ss` file for zero-restart updates.
(def (dynamic-config-poll-watched! rt)
  (let* ((dir     (dynamic-config-dir rt))
         (applied 0))
    (when (and (string? dir) (file-exists? dir))
      (let* ((ifile (path-expand "interface.ss" dir))
             (cur-m (dc-file-mtime-sec ifile)))
        (when (> cur-m (dynamic-config-dir-interface-mtime rt))
          (set! applied (fx+ applied (dynamic-config-load-dir! rt dir)))
          (dynamic-config-watch-dir! rt dir))))
    (for-each
      (lambda (did)
        (let-values (((_c ent _n) (dc-resolve-rt-domain rt did)))
          (let ((ws (dc-entry-watches ent)))
            (for-each
              (lambda (w)
                (let* ((path (vector-ref w 0))
                       (kind (vector-ref w 1))
                       (prev (vector-ref w 2))
                       (cur  (dc-file-mtime-sec path)))
                  (when (> cur prev)
                    (vector-set! w 2 cur)
                    (let-values (((ok? _g _i)
                                  (case kind
                                    ((json)      (dynamic-config-reload-json-file! rt did path hot-swap?: #t))
                                    ((scheme)    (dynamic-config-reload-scheme-file! rt did path))
                                    ((evolution) (dynamic-config-reload-evolution-json! rt did (read-file-string path) path))
                                    ((case)      (dynamic-config-reload-case-json! rt did (read-file-string path) path))
                                    (else (values #f 0 "unknown kind")))))
                      (when ok? (set! applied (fx+ applied 1)))))))
              ws))))
      (dynamic-config-domain-ids rt))
    applied))

(def (%dcio-extract-expected-digest body-str)
  (if (and (string? body-str) (fx> (string-length body-str) 0))
    (with-catch
      (lambda (_e) #f)
      (lambda ()
        (let ((obj (string->json body-str %dc-json-read-opts)))
          (and (hash-table? obj)
               (let ((d (hash-get obj "expected_digest")))
                 (and (string? d) (fx> (string-length d) 0) d))))))
    #f))

;; Composable HTTP Admin Dispatch for `kontinuum serve --config-dir <DIR>` & `mesh-gateway`:
;;   - `GET  /v1/admin/config/domains`
;;   - `GET  /v1/admin/config/doctor`
;;   - `GET  /v1/admin/config/presets`
;;   - `POST /v1/admin/config/presets/<id>/plan`
;;   - `POST /v1/admin/config/presets/<id>/apply`
;;   - `GET  /v1/admin/config/models/catalog`
;;   - `GET  /v1/admin/config/bundle/export`
;;   - `POST /v1/admin/config/bundle/plan`
;;   - `POST /v1/admin/config/bundle/apply`
;;   - `GET  /v1/admin/config/<domain>`
;;   - `GET  /v1/admin/config/<domain>/schema`
;;   - `GET  /v1/admin/config/<domain>/explain`
;;   - `GET  /v1/admin/config/<domain>/history`
;;   - `POST /v1/admin/config/<domain>/plan`
;;   - `POST /v1/admin/config/<domain>/plan-scheme`
;;   - `POST /v1/admin/config/<domain>/json`
;;   - `POST /v1/admin/config/<domain>/scheme`
;;   - `POST /v1/admin/config/<domain>/rollback`
;;   - `POST /v1/admin/config/sync`
(def (make-dynamic-config-http-dispatch rt)
  (lambda (method path body-str)
    (let ((segs (dc-str-split-slash path)))
      (cond
       ((and (string=? method "POST") (equal? segs '("v1" "admin" "config" "sync")))
        (with-catch
          (lambda (e)
            (values 409 "application/json"
                    (json->string (hash ("ok" #f)
                                        ("detail" (call-with-output-string (lambda (p) (display-exception e p))))))))
          (lambda ()
            (let ((d (dynamic-config-sync-dir! rt)))
              (values 200 "application/json" (json->string (hash ("ok" #t) ("config_dir" d))))))))
       ((and (string=? method "GET") (equal? segs '("v1" "admin" "config" "domains")))
        (values 200 "application/json"
                (json->string (hash ("ok" #t) ("domains" (dynamic-config-domains-manifest-hash rt))))))
       ((and (string=? method "GET") (equal? segs '("v1" "admin" "config" "doctor")))
        (let* ((res (dynamic-config-doctor-hash rt))
               (ok? (hash-get res "ok")))
          (values (if ok? 200 422) "application/json" (json->string res))))
       ((and (string=? method "GET") (equal? segs '("v1" "admin" "config" "presets")))
        (values 200 "application/json"
                (json->string (dynamic-config-presets-catalog-hash))))
       ((and (string=? method "POST")
             (fx= (length segs) 6)
             (string=? (car segs) "v1")
             (string=? (cadr segs) "admin")
             (string=? (caddr segs) "config")
             (string=? (cadddr segs) "presets"))
        (let* ((pid  (car (cddddr segs)))
               (act  (cadr (cddddr segs)))
               (edig (%dcio-extract-expected-digest body-str)))
          (cond
           ((string=? act "plan")
            (let* ((res  (dynamic-config-plan-preset-hash rt pid expected-digest: edig))
                   (code (cond
                          ((hash-get res "not_found") 404)
                          ((hash-get res "ok") 200)
                          (else 422))))
              (values code "application/json" (json->string res))))
           ((string=? act "apply")
            (let-values (((ok? res) (dynamic-config-apply-preset! rt pid expected-digest: edig)))
              (let ((code (cond
                           (ok? 200)
                           ((hash-get res "not_found") 404)
                           ((hash-get res "conflict") 409)
                           (else 422))))
                (values code "application/json" (json->string res)))))
           (else #f))))
       ((and (string=? method "GET") (equal? segs '("v1" "admin" "config" "models" "catalog")))
        (values 200 "application/json"
                (json->string (dynamic-config-active-model-catalog-hash rt))))
       ((and (string=? method "GET") (equal? segs '("v1" "admin" "config" "bundle" "export")))
        (values 200 "application/json"
                (json->string (dynamic-config-bundle-export-hash rt))))
       ((and (string=? method "POST") (equal? segs '("v1" "admin" "config" "bundle" "plan")))
        (let* ((res (dynamic-config-plan-bundle-hash rt body-str))
               (ok? (hash-get res "ok")))
          (values (if ok? 200 422) "application/json" (json->string res))))
       ((and (string=? method "POST") (equal? segs '("v1" "admin" "config" "bundle" "apply")))
        (let-values (((ok? res) (dynamic-config-apply-bundle! rt body-str)))
          (let ((code (cond
                       (ok? 200)
                       ((hash-get res "conflict") 409)
                       (else 422))))
            (values code "application/json" (json->string res)))))
       ((and (fx>= (length segs) 4)
             (string=? (car segs) "v1")
             (string=? (cadr segs) "admin")
             (string=? (caddr segs) "config"))
        (let* ((did (string->symbol (cadddr segs)))
               (sub (if (fx>= (length segs) 5) (car (cddddr segs)) #f)))
          (let-values (((_canon ent dom-err)
                        (with-catch
                          (lambda (e)
                            (values #f #f (call-with-output-string (lambda (p) (display-exception e p)))))
                          (lambda ()
                            (let-values (((c e _n) (dc-resolve-rt-domain rt did)))
                              (values c e #f))))))
            (if (not ent)
              (values 404 "application/json"
                      (json->string (hash ("ok" #f) ("error" dom-err) ("detail" dom-err))))
              (cond
               ((and (string=? method "GET") (not sub))
                (values 200 "application/json" (dynamic-config-export-json-string rt did)))
               ((and (string=? method "GET") (equal? sub "schema"))
                (values 200 "application/json" (json->string (dynamic-config-domain-schema-hash rt did))))
               ((and (string=? method "GET") (equal? sub "explain"))
                (values 200 "application/json" (json->string (dynamic-config-explain-domain-hash rt did))))
               ((and (string=? method "GET") (equal? sub "history"))
                (values 200 "application/json" (json->string (dynamic-config-history-hash rt did))))
               ((and (string=? method "POST") (equal? sub "plan"))
                (let* ((res (dynamic-config-plan-json-hash rt did body-str))
                       (ok? (hash-get res "ok")))
                  (values (if ok? 200 422) "application/json" (json->string res))))
               ((and (string=? method "POST") (equal? sub "plan-scheme"))
                (let* ((res (dynamic-config-plan-scheme-hash rt did body-str))
                       (ok? (hash-get res "ok")))
                  (values (if ok? 200 422) "application/json" (json->string res))))
               ((and (string=? method "POST") (equal? sub "json"))
                (let-values (((ok? gen info) (dynamic-config-reload-json! rt did body-str)))
                  (values (if ok? 200 422) "application/json"
                          (json->string (hash ("ok" ok?) ("active_gen" gen)
                                              ("detail" (if ok? "json-swapped" info)))))))
               ((and (string=? method "POST") (equal? sub "scheme"))
                (let-values (((ok? gen info) (dynamic-config-reload-scheme! rt did body-str)))
                  (values (if ok? 200 422) "application/json"
                          (json->string (hash ("ok" ok?) ("active_gen" gen)
                                              ("detail" (if ok? "scheme-swapped" info)))))))
               ((and (string=? method "POST") (equal? sub "rollback"))
                (let-values (((ok? gen info) (dynamic-config-rollback! rt did)))
                  (values (if ok? 200 409) "application/json"
                          (json->string (hash ("ok" ok?) ("active_gen" gen)
                                              ("detail" (if ok? "rolled-back" info)))))))
               (else #f))))))
       (else #f)))))
