;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu-compatible `json-proto` L1 JSON -> Partial POO Prototype Decoder
;;; (`models/mtl-graph/json-proto.ss`).
;;;
;;; Mirrors `:tao3k/yuanxu/modules/json-schema/json-proto` semantics:
;;;   - Decodes a JSON object into a partial POO prototype over a `Record`
;;;     Contract's `effective-slots` and slot Types (`<-json` + `validate`).
;;;   - Absent keys define NO slot, so values inherit cleanly via ordinary POO
;;;     prototype parent composition `(.def (Child. @ [JsonLayer Parent.]))`!
;;;   - `(json-proto Contract "./model.json")` resolves relative to the calling
;;;     source file directory and embeds the L1 JSON text at expand time so
;;;     both `gxi` and AOT compiled binaries work identically.
;;;   - `(json-proto-at Contract path dir)` loads arbitrary user JSON files at runtime.

(import :std/encoding/json
        (only-in :clan/poo/object
                 object? .+ .ref .slot? .all-slots make-object
                 $constant-slot-spec $computed-slot-spec
                 NoApplicableMethod? NoApplicableMethod-slot)
        (only-in :clan/poo/mop <-json)
        (only-in :clan/poo/type validate))

(export json-proto json-proto-at json-proto-datum json-proto-text)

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
