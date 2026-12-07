;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-1 Canonical Yuanxu `json-proto` L1 JSON -> Partial POO Prototype
;;; Decoder & Typed Recursive Serializer
;;; (`profiles/inference/json-proto-codec.ss`, `ADR-0137..0138`, `REQ-JPROTO-1`,
;;; `REQ-JPROTO-6`).
;;;
;;; Lives in Plane 1 (`mount: Profiles`, lowest mount in `init.ss`) with ZERO
;;; repo imports — imports ONLY `:std/encoding/json` and `:clan/poo/object` —
;;; so `profiles/` (Plane 1), `runtime/` (Plane 2, via transparent re-export in
;;; `runtime/residency/json-proto-codec.ss`), and `server/` (Plane 3) share one
;;; lightweight codec with zero upward mount dependencies:
;;;   - `ProtoString`, `ProtoNonEmptyString`, `ProtoSymbol`, `ProtoBool`,
;;;     `ProtoInteger`, `ProtoReal`, `ProtoEnum`, `ProtoSymbolEnum`;
;;;   - First-class `(ProtoList (ProtoRecord ...))` nested prototype arrays
;;;     with default hydration and recursive `proto->json-hash` projection;
;;;   - Compile-time L1 JSON embedding via `(json-proto Contract "./file.json")`
;;;     so `gxi` and AOT True-SMP binaries behave identically;
;;;   - Fail-closed rejection of invalid JSON, non-object roots, unknown slot
;;;     keys, empty non-empty strings/symbols, out-of-enum values, and type
;;;     mismatches;
;;;   - Absent keys define NO slot, enabling clean POO prototype composition
;;;     `(.def (Child. @ [JsonLayer Parent.]))` and `(proto-compose child base)`.

(import :std/encoding/json
        (only-in :clan/poo/object
                 object? .+ .o .ref .slot? .all-slots make-object
                 $constant-slot-spec $computed-slot-spec
                 NoApplicableMethod? NoApplicableMethod-slot))

(export ProtoString
        ProtoNonEmptyString
        ProtoSymbol
        ProtoBool
        ProtoInteger
        ProtoReal
        ProtoEnum
        ProtoSymbolEnum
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
                  (if (string? v)
                    v
                    (error "json-proto: expected string" v)))))

(def ProtoNonEmptyString
  (.o kind: 'non-empty-string
      validate: (lambda (v)
                  (if (and (string? v) (fx> (string-length v) 0))
                    v
                    (error "json-proto: expected non-empty string" v)))))

(def ProtoSymbol
  (.o kind: 'symbol
      validate: (lambda (v)
                  (cond
                   ((and (string? v) (fx> (string-length v) 0))
                    (string->symbol v))
                   ((symbol? v) v)
                   (else
                    (error "json-proto: expected non-empty symbol string" v))))))

(def ProtoBool
  (.o kind: 'bool
      validate: (lambda (v)
                  (if (boolean? v)
                    v
                    (error "json-proto: expected bool" v)))))

(def ProtoInteger
  (.o kind: 'integer
      validate: (lambda (v)
                  (if (and (integer? v) (exact? v))
                    v
                    (error "json-proto: expected exact integer" v)))))

(def ProtoReal
  (.o kind: 'real
      validate: (lambda (v)
                  (if (and (real? v) (finite? v))
                    v
                    (error "json-proto: expected finite real" v)))))

;; Note: in `:clan/poo/object`, parameter names MUST NOT shadow `.o` slot names
;; (self-referential `.o` bindings would raise `#<CyclicSlot>` at runtime).
(def (ProtoEnum allowed-vals)
  (unless (and (list? allowed-vals) (pair? allowed-vals))
    (error "json-proto: ProtoEnum requires non-empty allowed list" allowed-vals))
  (.o kind: 'enum
      allowed: allowed-vals
      validate: (lambda (v)
                  (if (and (string? v) (member v allowed-vals))
                    v
                    (error "json-proto: value not in allowed enum"
                           (list 'value v) (list 'allowed allowed-vals))))))

(def (ProtoSymbolEnum allowed-entries)
  (unless (and (list? allowed-entries) (pair? allowed-entries))
    (error "json-proto: ProtoSymbolEnum requires non-empty allowed list" allowed-entries))
  (let ((allowed-strs (map (lambda (x)
                             (cond
                              ((string? x) x)
                              ((symbol? x) (symbol->string x))
                              (else (error "json-proto: invalid enum member" x))))
                           allowed-entries)))
    (.o kind: 'symbol-enum
        allowed: allowed-strs
        validate: (lambda (v)
                    (let ((s (cond ((string? v) v)
                                   ((symbol? v) (symbol->string v))
                                   (else #f))))
                      (if (and s (member s allowed-strs))
                        (string->symbol s)
                        (error "json-proto: symbol value not in allowed enum"
                               (list 'value v) (list 'allowed allowed-strs))))))))

(def (%record-type? type)
  (and (object? type) (.slot? type 'effective-slots) (.slot? type 'proto)))

(def (%inherited-or superfun slot fallback)
  (try (superfun)
       (catch (NoApplicableMethod? cause)
         (if (eq? (NoApplicableMethod-slot cause) slot)
           (fallback)
           (raise cause)))))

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

;; Build a POO list contract supporting both scalar/enum/symbol elements and
;; nested `ProtoRecord` elements (each record element hydrates defaults).
(def (ProtoList elem-type)
  (.o kind: 'list
      elem: elem-type
      validate: (lambda (v)
                  (unless (list? v)
                    (error "json-proto: expected JSON array" v))
                  (if (%record-type? elem-type)
                    (let ((base (%record-defaults elem-type)))
                      (map (lambda (item)
                             (.+ base (%record-proto elem-type item "<array-element>")))
                           v))
                    (let ((ev (.ref elem-type 'validate)))
                      (map ev v))))))

;; Build a POO Record Contract with `effective-slots` matching `:clan/poo/type`
;; `Record`. `specs` is a list of `(slot-symbol type default-val)`.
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

(def (json-proto-datum contract datum source: (source "<datum>"))
  (%record-proto contract datum source))

(def (json-proto-text contract (text : :string) source: (source "<text>"))
  (let ((datum (try (string->json text %jp-read-opts)
                    (catch (e)
                      (error "json-proto: invalid JSON"
                             (list 'source source) (list 'cause e))))))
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
   ((and (object? type) (.slot? type 'kind) (eq? (.ref type 'kind) 'list) (list? val))
    (let ((et (.ref type 'elem)))
      (map (lambda (it) (%encode-slot-val et it)) val)))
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
