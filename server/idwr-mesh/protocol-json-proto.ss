;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu-compatible `json-proto` L1 JSON -> Partial POO Prototype Decoder &
;;; Typed Serializer for Distributed Serving Protocols
;;; (`server/idwr-mesh/protocol-json-proto.ss`, `REQ-IDWR-94`).
;;;
;;; Uses ONLY `:std/encoding/json` and `:clan/poo/object` (already resident in
;;; every `server/idwr-mesh` process, adding 0 MiB of extra module bloat while
;;; preserving 100% Yuanxu `json-proto` / `models/mtl-graph/json-proto.ss`
;;; semantics):
;;;   - Decodes a JSON object into a partial POO prototype over a `ProtoRecord`
;;;     Contract's `effective-slots` and slot Types (`decode` + `validate`).
;;;   - Absent keys define NO slot, so values inherit cleanly via ordinary POO
;;;     prototype composition `(.def (Child. @ [JsonLayer Parent.]))` or runtime
;;;     `(proto-compose JsonLayer Parent.)`!
;;;   - `(json-proto Contract "./protocols/openai-responses.json")` embeds L1
;;;     JSON at expand time so `gxi` and AOT binaries behave identically.
;;;   - `(json-proto-at Contract path dir)` loads external cloud-platform / user
;;;     JSON extension files at runtime with strict schema validation.
;;;   - `(proto->json-hash Contract proto)` projects any composed POO prototype
;;;     back to a `:std/encoding/json`-serializable hash-table for HTTP discovery.

(import :std/encoding/json
        (only-in :clan/poo/object
                 object? .+ .o .ref .slot? .all-slots make-object
                 $constant-slot-spec $computed-slot-spec
                 NoApplicableMethod? NoApplicableMethod-slot))

(export ProtoString
        ProtoBool
        ProtoInteger
        ProtoReal
        ProtoList
        ProtoRecord
        json-proto
        json-proto-at
        json-proto-datum
        json-proto-text
        proto-compose
        proto->json-hash)

(def %jp-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def ProtoString
  (.o kind: 'string
      validate: (lambda (v)
                  (if (string? v) v (error "json-proto: expected string" v)))))

(def ProtoBool
  (.o kind: 'bool
      validate: (lambda (v)
                  (if (boolean? v) v (error "json-proto: expected bool" v)))))

(def ProtoInteger
  (.o kind: 'integer
      validate: (lambda (v)
                  (if (and (integer? v) (exact? v)) v
                    (error "json-proto: expected integer" v)))))

(def ProtoReal
  (.o kind: 'real
      validate: (lambda (v)
                  (if (real? v) v (error "json-proto: expected real" v)))))

(def (ProtoList elem-type)
  (let ((ev (.ref elem-type 'validate)))
    (.o kind: 'list
        elem: elem-type
        validate: (lambda (v)
                    (unless (list? v)
                      (error "json-proto: expected JSON array" v))
                    (map ev v)))))

;; Build a POO Record Contract with `effective-slots` (matching `:clan/poo/type` Record).
;; `specs` is a list of `(slot-symbol type default-val)`.
(def (ProtoRecord specs)
  (let ((slot-objs
          (map (lambda (sp)
                 (let ((name (car sp))
                       (typ  (cadr sp))
                       (dflt (caddr sp)))
                   (cons name ($constant-slot-spec (.o type: typ default: dflt)))))
               specs)))
    (.o kind: 'record
        proto: #t
        effective-slots: (make-object slots: slot-objs supers: '() defaults: '()))))

(def (%record-type? type)
  (and (object? type) (.slot? type 'effective-slots) (.slot? type 'proto)))

(def (%inherited-or superfun slot fallback)
  (try (superfun)
       (catch (NoApplicableMethod? cause)
         (if (eq? (NoApplicableMethod-slot cause) slot) (fallback) (raise cause)))))

(def (%record-defaults type)
  (let ((slots (.ref type 'effective-slots)))
    (make-object
     slots: (let lp ((names (.all-slots slots)) (rows '()))
              (cond
               ((null? names) (reverse rows))
               ((let ((desc (.ref slots (car names))))
                  (and (.slot? desc 'default) (not (void? (.ref desc 'default)))))
                (lp (cdr names)
                    (cons (cons (car names)
                                ($constant-slot-spec (.ref (.ref slots (car names)) 'default)))
                          rows)))
               (else (lp (cdr names) rows))))
     supers: '() defaults: '())))

(def (%decode-leaf type val source slot)
  (try ((.ref type 'validate) val)
       (catch (e)
         (error "json-proto: value does not satisfy slot Type"
                (list 'source source) (list 'slot slot) (list 'value val) (list 'cause e)))))

(def (%slot-spec type datum source slot)
  (if (%record-type? type)
    (let ((nested (%record-proto type datum source)))
      ($computed-slot-spec
       (lambda (_self superfun)
         (.+ (%inherited-or superfun slot (lambda () (%record-defaults type))) nested))))
    ($constant-slot-spec (%decode-leaf type datum source slot))))

(def (%record-proto contract datum source)
  (unless (hash-table? datum)
    (error "json-proto: expected JSON object" (list 'source source)))
  (let ((slots (.ref contract 'effective-slots)))
    (make-object
     slots: (map (lambda (key)
                   (let ((slot (string->symbol key)))
                     (unless (.slot? slots slot)
                       (error "json-proto: unknown slot for Contract"
                              (list 'source source) (list 'slot slot)))
                     (let ((desc (.ref slots slot)))
                       (unless (.slot? desc 'type)
                         (error "json-proto: slot declares no Type"
                                (list 'source source) (list 'slot slot)))
                       (cons slot (%slot-spec (.ref desc 'type) (hash-ref datum key) source slot)))))
                 (hash-keys datum))
     supers: '() defaults: '())))

(def (json-proto-datum contract datum source: (source "<datum>"))
  (%record-proto contract datum source))

(def (json-proto-text contract (text : :string) source: (source "<text>"))
  (let ((datum (try (string->json text %jp-read-opts)
                    (catch (e) (error "json-proto: invalid JSON" (list 'source source) (list 'cause e))))))
    (json-proto-datum contract datum source: source)))

(def (json-proto-at contract (path : :string) (directory : :string))
  (let* ((file (path-expand path directory))
         (text (call-with-input-file file (lambda (p) (read-line p #f)))))
    (unless (string? text)
      (error "json-proto: failed to read JSON file" file))
    (json-proto-text contract text source: file)))

(defsyntax (json-proto stx)
  (syntax-case stx ()
    ((_ contract path)
     (let* ((rel (syntax->datum #'path))
            (loc (stx-source stx))
            (cnt (and loc (##locat-container loc)))
            (src-file (and cnt (##container->path cnt)))
            (dir (and (string? src-file) (path-directory src-file))))
       (unless (and (string? rel) dir)
         (raise-syntax-error #f "json-proto requires string literal path with source location" stx))
       (let* ((file (path-expand rel dir))
              (text (call-with-input-file file (lambda (p) (read-line p #f)))))
         (unless (string? text)
           (raise-syntax-error #f (string-append "json-proto: cannot read " file) stx))
         (with-syntax ((txt text) (src file))
           #'(json-proto-text contract 'txt source: 'src)))))))

(def (proto-compose child-layer parent)
  (.+ parent child-layer))

(def (%encode-slot-val type val)
  (cond
   ((and (%record-type? type) (object? val))
    (proto->json-hash type val))
   ((list? val)
    (map (lambda (it) (if (symbol? it) (symbol->string it) it)) val))
   ((symbol? val) (symbol->string val))
   (else val)))

(def (proto->json-hash contract proto)
  (let ((slots (.ref contract 'effective-slots))
        (out   (make-hash-table)))
    (for-each
      (lambda (slot)
        (when (.slot? proto slot)
          (let* ((desc (.ref slots slot))
                 (typ  (and (.slot? desc 'type) (.ref desc 'type)))
                 (val  (.ref proto slot)))
            (hash-put! out (symbol->string slot) (%encode-slot-val typ val)))))
      (.all-slots slots))
    out))
