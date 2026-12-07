;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu-compatible `json-proto` L1 JSON <-> POO Record Contract
;;; Decoder & Typed Serializer (`server/idwr-mesh/protocol-json-proto.ss`,
;;; upgraded via `tao3k/gerbil-poo#25` to real `:clan/poo/type` Contracts
;;; WITHOUT importing `:clan/poo/mop` CLOS overhead).
;;;
;;; Semantics:
;;;   - Uses real `:clan/poo/type` `Record`, `String`, `Bool`, `List`, `Union`,
;;;     `Exactly`, `OrFalse`, `validate`, `element?`, `<-json`, `json<-` and
;;;     `:clan/poo/number` `Integer`, `Real` — zero `:clan/poo/mop` CLOS bloat!
;;;   - Decodes a JSON object into a partial POO prototype over a `Record`
;;;     Contract's `effective-slots` and slot Types (`(validate type (<-json type val))`).
;;;   - Absent keys define NO slot, so values inherit cleanly via ordinary POO
;;;     prototype composition (`proto-compose` / `.+`).
;;;   - `(json-proto Contract "./protocols/foo.json")` embeds L1 JSON at expand
;;;     time so `gxi` and AOT binaries behave identically.
;;;   - `(json-proto-at Contract path dir)` loads external cloud-platform / user
;;;     JSON extension files at runtime with strict algebraic Type validation.
;;;   - `(proto->json-hash Contract proto)` projects any composed POO prototype
;;;     back through `json<-` into a `:std/encoding/json`-serializable hash table.

(import :std/encoding/json
        (only-in :clan/poo/object
                 object? .+ .o .ref .slot? .all-slots make-object
                 $constant-slot-spec $computed-slot-spec
                 NoApplicableMethod? NoApplicableMethod-slot)
        (only-in :clan/poo/type
                 Record String Bool List Union Exactly OrFalse Enum
                 validate element? TypeError?
                 <-json json<- sexp<- :sexp)
        (only-in :clan/poo/number Integer Real))

(export Record
        String
        Bool
        Integer
        Real
        List
        Union
        Exactly
        OrFalse
        Enum
        validate
        element?
        TypeError?
        <-json
        json<-
        sexp<-
        :sexp
        json-proto
        json-proto-at
        json-proto-datum
        json-proto-text
        proto-compose
        proto->json-hash)

(def %jp-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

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
  (try (validate type (<-json type val))
       (catch (e)
         (error "json-proto: value does not satisfy Contract Type"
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
   ((and (object? type) (.slot? type '.json<-))
    (let ((j (json<- type val)))
      (if (or (string? j) (number? j) (boolean? j) (list? j) (hash-table? j))
        j
        val)))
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
