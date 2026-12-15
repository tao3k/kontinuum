;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Feature:   `gerbil-parser` Native Meta-Grammar & Incremental CST R0 Frontends
;;;
;;; Amplifies `:gerbil-parser` and standard-library `:std/encoding/json` +
;;; `:std/list/walist` end-to-end (ZERO hand-rolled JSON escaping or raw IR
;;; boilerplate):
;;;   1. `compile-antlr4-r1-grammar!`: compiles ANY ANTLR4 `.g4` grammar
;;;      (including runtime LLM-synthesized business formats) via
;;;      `:gerbil-parser/language-support/antlr4-source` + `compile-grammar`
;;;      into a bounded-sandbox LALR(1) `R1` zero-DRAM forced-stride machine.
;;;   2. `compile-json-schema-r1-grammar!` & `compile-json-template-r1-grammar!`:
;;;      parses real JSON Schema / JSON template strings using `:std/encoding/json`
;;;      (`read-json` -> order-preserving `WAList`), lowers nested objects,
;;;      `enum`, `const`, arrays, and NDJSON streams directly into ANTLR4 `.g4`
;;;      for `gerbil-parser`, and serializes positive verification samples via
;;;      `:std/encoding/json` (`write-json 'string (walist ...)`).
;;;   3. `derive-incremental-r0-cst-receipt`: runs `gerbil-parser`'s native
;;;      incremental CST engine (`make-incremental-session` + `make-edit` +
;;;      `parse-incremental-session`) to certify unchanged multi-turn prefixes
;;;      directly into `cst-r0-reuse-receipt` for zero-DRAM `R0` execution.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving imports, ZERO `Any`.

(import :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :std/string/misc string-join)
        (only-in :clan/poo/object .def)
        ;; ANTLR4 + ISO-BNF source adapters through the stable public facade of
        ;; `gerbil-parser` (never its private `antlr4-source` / `iso-bnf` files).
        (only-in :gerbil-parser/language-support/interface
                 parse-antlr4-source
                 antlr4-source?
                 antlr4-source-rules
                 antlr4-rule-name
                 antlr4-rule-kind
                 antlr4-source-parser-grammar-rules
                 antlr4-source-parser-literals
                 antlr4-source-parser-syntax-kinds
                 +iso-bnf-rule-overlay-schema+
                 parse-iso-bnf-source
                 iso-bnf-source-grammar-rules
                 iso-bnf-source-grammar-rules/overrides
                 iso-bnf-source-literals
                 iso-bnf-source-syntax-kinds)
        (only-in :gerbil-parser/graph-support/edit utf8-byte-slice)
        (only-in :gerbil-parser/src/compiler/normalize compile-grammar)
        (only-in :gerbil-parser/src/runtime/machine parser-machine? parser-machine-grammar-digest)
        (only-in :gerbil-parser/src/runtime/incremental/session make-incremental-session)
        (only-in :gerbil-parser/src/runtime/incremental/driver parse-incremental-session)
        (only-in :gerbil-parser/src/runtime/incremental/support make-edit apply-edit)
        :tao3k/kontinuum/std/contracts/objects
        "types.ss"
        "registry.ss"
        "engine.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port) :std/sync/atomic)

(export
  ;; 1. Generic ANTLR4 `.g4` & ISO-BNF -> `gerbil-parser` -> `R1` LALR(1) Compilers
  antlr4-source->grammar-ir
  compile-antlr4-r1-grammar!
  iso-bnf-source->grammar-ir
  compile-iso-bnf-r1-grammar!

  ;; 2. Standard-Library `:std/encoding/json` Schema / Template -> `gerbil-parser` `R1`
  json-schema-doc->antlr4-source
  json-schema-doc->sample-walist
  json-template->schema-doc
  compile-json-schema-r1-grammar!
  compile-json-template-r1-grammar!

  ;; 3. Native `gerbil-parser` Incremental CST -> Six-Guard `R0` Receipt Bridges (Prefix + Suffix)
  derive-incremental-r0-cst-receipt
  derive-incremental-r0-cst-spans
  GerbilParserR1R0Frontends. grammar-frontends-fault-count reset-grammar-frontends-fault-count!)
(def *grammar-frontends-fault-count* (make-atomic-fxbox 0)) (def (grammar-frontends-fault-count) => :fixnum (atomic-fxbox-ref *grammar-frontends-fault-count* (memory-order acquire))) (def (reset-grammar-frontends-fault-count!) => :void (atomic-fxbox-set! *grammar-frontends-fault-count* 0 (memory-order release)) (void)) (def (%grammar-frontends-record-fault-mv-json-schema! _e) (atomic-fxbox-fetch-add! *grammar-frontends-fault-count* 1 (memory-order relaxed)) (values #f 'invalid-json-schema #f)) (def (%grammar-frontends-record-fault-mv-json-template! _e) (atomic-fxbox-fetch-add! *grammar-frontends-fault-count* 1 (memory-order relaxed)) (values #f 'invalid-json-template #f)) (def (%grammar-frontends-record-fault-mv-empty5! _e) (atomic-fxbox-fetch-add! *grammar-frontends-fault-count* 1 (memory-order relaxed)) (values #f #f #f "" ""))

;; ============================================================================
;; 1. Generic ANTLR4 `.g4` -> `gerbil-parser` -> `R1` LALR(1) Compiler
;; ============================================================================

(def (%default-antlr4-token-binding (name : :string))
  (cond
    ((or (string=? name "STR") (string=? name "STRING")) '(token str))
    ((or (string=? name "NUM") (string=? name "NUMBER") (string=? name "INT")) '(token number))
    ((or (string=? name "ID") (string=? name "IDENT") (string=? name "IDENTIFIER")) '(token ident))
    (else '(token ident))))

(def (%build-antlr4-token-bindings g4 (custom-bindings : :list)) => :list
  (let ((acc custom-bindings))
    (for-each
      (lambda (r)
        (when (eq? (antlr4-rule-kind r) 'lexer)
          (let ((nm (antlr4-rule-name r)))
            (unless (assoc nm acc)
              (set! acc (cons (cons nm (%default-antlr4-token-binding nm)) acc))))))
      (antlr4-source-rules g4))
    (reverse acc)))

(def (%dedup-strings (xs : :list)) => :list
  (let lp ((rest xs) (seen '() :- :list)) => :list
    (if (null? rest)
      (reverse seen)
      (let ((s (car rest)))
        (if (and (string? s) (fx> (string-length s) 0) (not (member s seen)))
          (lp (cdr rest) (cons s seen))
          (lp (cdr rest) seen))))))

(def (%is-word-literal? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (and (fx> n 0)
         (let ((c0 (string-ref s 0)))
           (or (char-alphabetic? c0) (char=? c0 #\_)))
         (let lp ((i 1)) => :boolean
           (if (fx>= i n)
             #t
             (let ((c (string-ref s i)))
               (if (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-))
                 (lp (fx+ i 1))
                 #f)))))))

(def (%is-quoted-literal? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (and (fx>= n 2)
         (char=? (string-ref s 0) #\")
         (char=? (string-ref s (fx- n 1)) #\"))))

(def (%normalize-literal-strings (xs : :list)) => :list
  (%dedup-strings
    (map (lambda (x) (cond ((string? x) x) ((symbol? x) (symbol->string x)) (else ""))) xs)))

(def (%compile-normalized-grammar-ir (gid : :symbol)
                                     (rules : :list)
                                     (kinds : :list)
                                     (raw-lits : :list)
                                     entrypoint-opt)
  (let* ((lits    (%normalize-literal-strings raw-lits))
         (entry   (cond
                    ((symbol? entrypoint-opt) entrypoint-opt)
                    ((and (pair? rules) (pair? (car rules)) (symbol? (caar rules))) (caar rules))
                    (else 'root)))
         (kws     (%dedup-strings (filter %is-word-literal? lits)))
         (puncts  (%dedup-strings
                    (append (filter (lambda (s)
                                      (and (not (%is-word-literal? s))
                                           (not (%is-quoted-literal? s))))
                                    lits)
                            '("{" "}" "[" "]" ":" "," "=" ";" "(" ")"))))
         (raw-ir  `((schema . "gerbil-parser.grammar-ir.v1")
                    (grammar . ,gid)
                    (syntax-kinds
                      ,@kinds
                      (Whitespace token (text))
                      (String token (text))
                      (Number token (text))
                      (Identifier token (text))
                      (Punctuation token (text))
                      (Unknown token (text)))
                    (terminals
                      (whitespace Whitespace)
                      (str String)
                      (number Number)
                      (ident Identifier)
                      (punctuation Punctuation)
                      (unknown Unknown))
                    (lexical-rules
                      (whitespace (whitespace+))
                      (str (quoted-string "\""))
                      (number (decimal-digit+))
                      (ident (identifier))
                      (punctuation (literals ,@puncts))
                      (unknown (fallback)))
                    (rules ,@rules)
                    (extras (whitespace))
                    (keywords ,@kws)
                    (parser-entrypoints (,entry parse pure))
                    (recoveries)
                    (conflict-policy . reject)
                    (case-insensitive? . #f)
                    (flow (source lexical) (lexical parser) (parser cst)))))
    (compile-grammar raw-ir)))

;; Lower any ANTLR4 `.g4` source string through `:gerbil-parser/language-support/antlr4-source`
;; and `:gerbil-parser/src/compiler/normalize` (`compile-grammar`) into a
;; normalized `gerbil-parser.grammar-ir.v1` ready for `compile-grammar-ir-sandboxed`.
(def (antlr4-source->grammar-ir (gid : :symbol)
                                (g4-source : :string)
                                (entrypoint-opt #f)
                                (custom-bindings : :list := '()))
  (let* ((gname (symbol->string gid))
         (g4    (parse-antlr4-source gname "v1" "live" g4-source))
         (binds (%build-antlr4-token-bindings g4 custom-bindings)))
    (%compile-normalized-grammar-ir
      gid
      (antlr4-source-parser-grammar-rules g4 binds)
      (antlr4-source-parser-syntax-kinds g4)
      (antlr4-source-parser-literals g4 binds)
      entrypoint-opt)))

;; Build `+iso-bnf-rule-overlay-schema+` rule overrides from concise `(rule-sym . replacement-ir)` pairs.
(def (%expand-iso-bnf-overrides (gid : :symbol) bnf (raw-overrides : :list)) => :list
  (if (null? raw-overrides)
    '()
    (let* ((base-rules (iso-bnf-source-grammar-rules bnf))
           (meta       `((schema . ,+iso-bnf-rule-overlay-schema+)
                         (namespace . ,gid)
                         (name . ,gid)
                         (sourceVersion . "v1")
                         (upstreamCommit . "live"))))
      (let lp ((xs raw-overrides) (acc '()))
        (if (null? xs)
          (reverse acc)
          (let ((ov (car xs)))
            (if (and (list? ov) (fx= (length ov) 4))
              (lp (cdr xs) (cons ov acc))
              (let* ((rsym (:- (car ov) :symbol))
                     (repl (cdr ov))
                     (row  (assq rsym base-rules))
                     (exp  (and row (pair? (cdr row)) (cadr row)))
                     (kind (if (and (pair? exp) (eq? (car exp) 'alias) (pair? (cdr exp)))
                             (cadr exp)
                             rsym)))
                (lp (cdr xs)
                    (if exp
                      (cons (list rsym meta exp `(alias ,kind ,repl)) acc)
                      acc))))))))))

;; Lower any ISO/WG3 BNF grammar (`<rule> ::= ...`) through
;; `:gerbil-parser/language-support/interface` + `compile-grammar` into `R1` IR.
(def (iso-bnf-source->grammar-ir (gid : :symbol)
                                 (bnf-source : :string)
                                 (entrypoint-opt #f)
                                 (rule-overrides : :list := '()))
  (let* ((gname (symbol->string gid))
         (bnf   (parse-iso-bnf-source gname "v1" "live" bnf-source))
         (ovs   (%expand-iso-bnf-overrides gid bnf rule-overrides))
         (rules (if (pair? ovs)
                  (iso-bnf-source-grammar-rules/overrides bnf ovs)
                  (iso-bnf-source-grammar-rules bnf)))
         (lits  (if (pair? ovs)
                  (iso-bnf-source-literals bnf ovs)
                  (iso-bnf-source-literals bnf))))
    (%compile-normalized-grammar-ir
      gid
      rules
      (iso-bnf-source-syntax-kinds bnf)
      lits
      entrypoint-opt)))

(def (%register-and-promote-ir! (gid : :symbol) ir (corpus-samples : :list)
                                (promote-hard? : :boolean) (source-layer : :symbol)
                                (reg : grammar-catalog-registry))
  (let-values (((ok? why entry-or-out) (register-operator-grammar! gid ir source-layer reg)))
    (if (not ok?)
      (values #f why entry-or-out)
      (if (and promote-hard? (pair? corpus-samples))
        (promote-grammar-to-r1-hard! gid corpus-samples "" "" reg)
        (values #t why entry-or-out)))))

;; Compile any ANTLR4 `.g4` grammar via `gerbil-parser`, register it in
;; `grammar-catalog-registry`, and optionally promote it to `'r1-hard-certified`
;; when `corpus-samples` pass full parse verification!
(def (compile-antlr4-r1-grammar! (gid : :symbol)
                                 (g4-source : :string)
                                 entrypoint:      (entrypoint-opt #f)
                                 token-bindings:  (custom-bindings : :list := '())
                                 corpus-samples:  (corpus-samples : :list := '())
                                 promote-hard?:   (promote-hard? : :boolean := #t)
                                 source-layer:    (source-layer : :symbol := 'domain-json)
                                 reg:             (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (with-catch
    (lambda (e) (display-exception e (host-console-error-port)) (values #f 'antlr4-compile-error #f))
    (lambda ()
      (%register-and-promote-ir!
        gid (antlr4-source->grammar-ir gid g4-source entrypoint-opt custom-bindings)
        corpus-samples promote-hard? source-layer reg))))

;; Compile any ISO-BNF grammar via `gerbil-parser` into a zero-DRAM `R1` machine!
(def (compile-iso-bnf-r1-grammar! (gid : :symbol)
                                  (bnf-source : :string)
                                  entrypoint:     (entrypoint-opt #f)
                                  rule-overrides: (rule-overrides : :list := '())
                                  corpus-samples: (corpus-samples : :list := '())
                                  promote-hard?:  (promote-hard? : :boolean := #t)
                                  source-layer:   (source-layer : :symbol := 'domain-json)
                                  reg:            (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (with-catch
    (lambda (e) (display-exception e (host-console-error-port)) (values #f 'iso-bnf-compile-error #f))
    (lambda ()
      (%register-and-promote-ir!
        gid (iso-bnf-source->grammar-ir gid bnf-source entrypoint-opt rule-overrides)
        corpus-samples promote-hard? source-layer reg))))

;; ============================================================================
;; 2. Standard-Library `:std/encoding/json` Schema / Template -> ANTLR4 -> `R1`
;; ============================================================================

(def (%json-obj->alist obj) => :list
  (cond
    ((WAList? obj) (:- (json->alist obj) :list))
    ((hash-table? obj) (hash->list obj))
    ((list? obj) obj)
    (else '())))

(def (%json-ref obj (key : :string) (default #f))
  (let ((p (assoc key (%json-obj->alist obj))))
    (if p (cdr p) default)))

;; Quote any JSON scalar via standard library `:std/encoding/json` (`write-json`)
;; and wrap as an ANTLR4 single-quoted literal (`'...'`).
(def (%json-val->antlr4-lit val) => :string
  (let* ((js (:- (write-json 'string val) :string))
         (n  (string-length js))
         (out (open-output-string)))
    (write-char #\' out)
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref js i)))
        (cond
          ((char=? c #\') (display "\\'" out))
          ((char=? c #\\) (display "\\\\" out))
          (else (write-char c out)))))
    (write-char #\' out)
    (get-output-string out)))

;; Lower a parsed JSON Schema document (produced by `:std/encoding/json` `read-json`,
;; preserving exact `WAList` property order!) into an ANTLR4 `.g4` grammar string
;; for `:gerbil-parser/language-support/antlr4-source`.
;; Supports nested `object` schemas, `required` ordering, `const`, `enum`,
;; `string`, `integer`/`number`, `boolean`, `null`, and `'object | 'stream | 'array` modes!
(def (%sanitize-antlr4-ident (s : :string)) => :string
  (let* ((n (string-length s))
         (out (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (if (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_))
          (write-char c out)
          (write-char #\_ out))))
    (let ((r (get-output-string out)))
      (if (and (fx> (string-length r) 0) (char-alphabetic? (string-ref r 0)))
        r
        (string-append "G_" r)))))

(def (json-schema-doc->antlr4-source (grammar-name : :symbol)
                                     schema-doc
                                     (mode : :symbol := 'stream)) => :string
  (let ((rule-defs '())
        (rule-counter 0))
    (letrec ((fresh-rule
               (lambda ((prefix : :string)) => :string
                 (set! rule-counter (fx+ rule-counter 1))
                 (string-append prefix "_" (number->string rule-counter))))
             (emit-schema
               (lambda (doc (hint : :string)) => :string
                 (let ((cval  (%json-ref doc "const" #!void))
                       (evals (%json-ref doc "enum" #f))
                       (typ   (%json-ref doc "type" "string"))
                       (props (%json-ref doc "properties" #f)))
                   (cond
                     ((not (eq? cval #!void))
                      (%json-val->antlr4-lit cval))
                     ((and (list? evals) (pair? evals))
                      (let ((rname (fresh-rule (string-append hint "_enum"))))
                        (let ((alts (let lp ((xs evals) (acc '()))
                                      (if (null? xs)
                                        (reverse acc)
                                        (lp (cdr xs) (cons (%json-val->antlr4-lit (car xs)) acc))))))
                          (set! rule-defs
                            (cons (string-append rname " : " (string-join alts " | ") " ;")
                                  rule-defs))
                          rname)))
                     ((or (equal? typ "object") props)
                      (let* ((rname   (fresh-rule hint))
                             (palist  (%json-obj->alist props))
                             (req     (%json-ref doc "required" #f))
                             (ordered (if (and (list? req) (pair? req))
                                        (let lp ((ks req) (acc '()))
                                          (if (null? ks)
                                            (reverse acc)
                                            (let ((p (assoc (car ks) palist)))
                                              (lp (cdr ks) (if p (cons p acc) acc)))))
                                        palist))
                             (parts
                               (let lp ((fs ordered) (idx 0) (acc (list "'{'")))
                                 (if (null? fs)
                                   (reverse (cons "'}'" acc))
                                   (let* ((k     (:- (caar fs) :string))
                                          (vdoc  (cdar fs))
                                          (vexpr (emit-schema vdoc (string-append rname "_f" (number->string idx))))
                                          (acc1  (if (fx> idx 0) (cons "','" acc) acc))
                                          (acc2  (cons vexpr
                                                       (cons "':'"
                                                             (cons (%json-val->antlr4-lit k) acc1)))))
                                     (lp (cdr fs) (fx+ idx 1) acc2))))))
                        (set! rule-defs
                          (cons (string-append rname " : " (string-join parts " ") " ;")
                                rule-defs))
                        rname))
                     ((or (equal? typ "integer") (equal? typ "number")) "NUM")
                     ((equal? typ "boolean") "bool_val")
                     ((equal? typ "null") "'null'")
                     (else "STR"))))))
      (let* ((obj-rule (emit-schema schema-doc "json_obj"))
             (top-rules
               (cond
                 ((eq? mode 'stream)
                  (list (string-append "json_stream : " obj-rule " json_stream | " obj-rule " ;")))
                 ((eq? mode 'array)
                  (list "json_array : '[' json_items ']' ;"
                        (string-append "json_items : " obj-rule " ',' json_items | " obj-rule " ;")))
                 (else
                  (list (string-append "json_doc : " obj-rule " ;")))))
             (all-rules
               (append top-rules
                       (reverse rule-defs)
                       (list "bool_val : 'true' | 'false' ;"
                             "STR : '\"' ~'\"'* '\"' ;"
                             "NUM : [0-9]+ ;"))))
        (string-append
          "grammar " (%sanitize-antlr4-ident (symbol->string grammar-name)) ";\n"
          (string-join all-rules "\n")
          "\n")))))

;; Synthesize a positive verification `:std/list/walist` sample value directly
;; from a parsed JSON Schema (serialized with `:std/encoding/json` `write-json`).
(def (json-schema-doc->sample-walist schema-doc)
  (let ((cval  (%json-ref schema-doc "const" #!void))
        (evals (%json-ref schema-doc "enum" #f))
        (typ   (%json-ref schema-doc "type" "string"))
        (props (%json-ref schema-doc "properties" #f)))
    (cond
      ((not (eq? cval #!void)) cval)
      ((and (list? evals) (pair? evals)) (car evals))
      ((or (equal? typ "object") props)
       (let* ((palist  (%json-obj->alist props))
              (req     (%json-ref schema-doc "required" #f))
              (ordered (if (and (list? req) (pair? req))
                         (let lp ((ks req) (acc '()))
                           (if (null? ks)
                             (reverse acc)
                             (let ((p (assoc (car ks) palist)))
                               (lp (cdr ks) (if p (cons p acc) acc)))))
                         palist)))
         (walist
           (map (lambda (p) (cons (car p) (json-schema-doc->sample-walist (cdr p))))
                ordered))))
      ((or (equal? typ "integer") (equal? typ "number")) 1)
      ((equal? typ "boolean") #t)
      ((equal? typ "null") #!void)
      (else "sample"))))

;; Infer a standard JSON Schema `WAList` directly from any concrete JSON value
;; parsed by `:std/encoding/json` (`read-json`).
(def (json-template->schema-doc sample-val)
  (cond
    ((or (WAList? sample-val) (hash-table? sample-val))
     (let* ((al    (%json-obj->alist sample-val))
            (keys  (map car al))
            (props (walist (map (lambda (p) (cons (car p) (json-template->schema-doc (cdr p)))) al))))
       (walist (list (cons "type" "object")
                     (cons "properties" props)
                     (cons "required" keys)))))
    ((boolean? sample-val) (walist (list (cons "type" "boolean"))))
    ((number? sample-val)  (walist (list (cons "type" "integer"))))
    ((string? sample-val)  (walist (list (cons "type" "string"))))
    (else                  (walist (list (cons "type" "null"))))))

(def (%schema-sample-text schema-doc (mode : :symbol)) => :string
  (let* ((obj-w (json-schema-doc->sample-walist schema-doc))
         (obj-s (:- (write-json 'string obj-w) :string)))
    (cond
      ((eq? mode 'array)  (:- (write-json 'string (list obj-w obj-w)) :string))
      ((eq? mode 'stream) (string-append obj-s "\n" obj-s))
      (else               obj-s))))

;; Parse a real JSON Schema string with `:std/encoding/json` (`read-json`),
;; lower it to ANTLR4 `.g4`, compile via `:gerbil-parser`, verify with a
;; `write-json`-serialized sample, and register/promote in `grammar-catalog-registry`!
(def (compile-json-schema-r1-grammar! (gid : :symbol)
                                      (json-schema-str : :string)
                                      mode:          (mode : :symbol := 'stream)
                                      promote-hard?: (promote-hard? : :boolean := #t)
                                      source-layer:  (source-layer : :symbol := 'domain-json)
                                      reg:           (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (with-catch
    %grammar-frontends-record-fault-mv-json-schema!
    (lambda ()
      (let* ((doc    (read-json (open-input-string json-schema-str)))
             (g4-src (json-schema-doc->antlr4-source gid doc mode))
             (sample (%schema-sample-text doc mode)))
        (compile-antlr4-r1-grammar!
          gid g4-src
          corpus-samples: (list sample)
          promote-hard?:  promote-hard?
          source-layer:   source-layer
          reg:            reg)))))

;; Infer a JSON Schema directly from a concrete JSON example string via
;; `:std/encoding/json` (`read-json`) and compile it via `gerbil-parser` into `R1`!
(def (compile-json-template-r1-grammar! (gid : :symbol)
                                        (json-example-str : :string)
                                        mode:          (mode : :symbol := 'stream)
                                        promote-hard?: (promote-hard? : :boolean := #t)
                                        source-layer:  (source-layer : :symbol := 'domain-json)
                                        reg:           (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (with-catch
    %grammar-frontends-record-fault-mv-json-template!
    (lambda ()
      (let* ((val    (read-json (open-input-string json-example-str)))
             (doc    (json-template->schema-doc val))
             (g4-src (json-schema-doc->antlr4-source gid doc mode))
             (sample (%schema-sample-text doc mode)))
        (compile-antlr4-r1-grammar!
          gid g4-src
          corpus-samples: (list sample)
          promote-hard?:  promote-hard?
          source-layer:   source-layer
          reg:            reg)))))

;; ============================================================================
;; 3. Native `gerbil-parser` Incremental CST -> Six-Guard `R0` Receipt Bridge
;; ============================================================================

(def (%build-verified-r0-receipt (span-str : :string)
                                 (cone-id : :string)
                                 (g-dig : :string)
                                 (src-dig : :string)
                                 (pinned-snapshot : grammar-turn-snapshot)
                                 bpe-codec
                                 (world-epoch : :fixnum)
                                 (policy-epoch : :fixnum)
                                 (asp-gen : :fixnum)
                                 (sealed-vt : :fixnum)
                                 (sealed-kt : :fixnum)
                                 (from-0ulp? : :boolean))
  (let ((toks-lst (if (fx> (string-length span-str) 0)
                    (verify-bpe-roundtrip-forced-chain span-str bpe-codec)
                    '())))
    (if (null? toks-lst)
      #f
      (let* ((nt (length toks-lst))
             (sv (make-s32vector nt 0)))
        (let lp ((xs toks-lst) (i 0))
          (when (pair? xs)
            (s32vector-set! sv i (:- (car xs) :fixnum))
            (lp (cdr xs) (fx+ i 1))))
        (make-cst-r0-reuse-receipt
          cone-id
          g-dig
          src-dig
          (eq? (grammar-turn-snapshot-promotion-stage pinned-snapshot) 'r1-hard-certified)
          #t
          from-0ulp?
          world-epoch
          policy-epoch
          asp-gen
          sealed-vt
          sealed-kt
          sv)))))

;; Run `gerbil-parser`'s native incremental CST session over `(prev-source, edit)`
;; and emit cryptographically grounded `cst-r0-reuse-receipt`s for BOTH:
;;   - certified unchanged prefix `[0 .. relexStartByte)`, AND
;;   - certified converged suffix `[relexStopByte .. end)` when `gerbil-parser`
;;     certifies suffix convergence/relocation (`convergedSuffixTokenCount` or
;;     `relocatedSuffixTokenCount > 0`)!
;; Returns `(values prefix-rcpt-opt suffix-rcpt-opt inc-rcpt-alist-opt prefix-str suffix-str)`.
(def (derive-incremental-r0-cst-spans parser-mach
                                      (prev-source : :string)
                                      (edit-start-byte : :fixnum)
                                      (edit-delete-len : :fixnum)
                                      (edit-inserted : :string)
                                      (pinned-snapshot : grammar-turn-snapshot)
                                      bpe-codec
                                      (cone-id : :string)
                                      world-epoch:  (world-epoch : :fixnum := 1)
                                      policy-epoch: (policy-epoch : :fixnum := 1)
                                      asp-gen:      (asp-gen : :fixnum := 1)
                                      sealed-vt:    (sealed-vt : :fixnum := 100)
                                      sealed-kt:    (sealed-kt : :fixnum := 100)
                                      from-0ulp?:   (from-0ulp? : :boolean := #t))
  (if (or (not (parser-machine? parser-mach))
          (not (BpeCodecIface? bpe-codec))
          (fx<= (string-length prev-source) 0)
          (fx< edit-start-byte 0)
          (fx< edit-delete-len 0))
    (values #f #f #f "" "")
    (with-catch
      %grammar-frontends-record-fault-mv-empty5!
      (lambda ()
        (let* ((sess0     (make-incremental-session parser-mach prev-source))
               (ed        (make-edit edit-start-byte edit-delete-len edit-inserted))
               (new-s     (apply-edit prev-source ed))
               (new-bytes (string->utf8 new-s))
               (new-n     (u8vector-length new-bytes)))
          (let-values (((_sess1 inc-rcpt) (parse-incremental-session sess0 ed)))
            (let* ((get-fx    (lambda (k) (let ((p (assq k inc-rcpt))) (if (and p (fixnum? (cdr p))) (cdr p) 0))))
                   (get-str   (lambda (k) (let ((p (assq k inc-rcpt))) (if (and p (string? (cdr p))) (cdr p) ""))))
                   (reused-n  (get-fx 'reusedTokenCount))
                   (conv-n    (get-fx 'convergedSuffixTokenCount))
                   (reloc-n   (get-fx 'relocatedSuffixTokenCount))
                   (relex-s   (get-fx 'relexStartByte))
                   (relex-e   (get-fx 'relexStopByte))
                   (relex-cnt (get-fx 'relexedByteCount))
                   (g-dig     (get-str 'grammarDigest))
                   (src-dig   (get-str 'sourceDigest))
                   (pfx-edge  (if (and (fx> reused-n 0) (fx> relex-s 0))
                                (fxmin relex-s edit-start-byte)
                                edit-start-byte))
                   (pfx-len   (fxmax 0 (fxmin pfx-edge new-n)))
                   (prefix    (if (and (fx> (string-length src-dig) 0) (fx> pfx-len 0))
                                (utf8-byte-slice new-bytes 0 pfx-len)
                                ""))
                   (sfx-edge  (if (and (fx> relex-cnt 0) (fx< (fx+ relex-s relex-cnt) relex-e))
                                (fx+ relex-s relex-cnt)
                                relex-e))
                   (sfx-start (fxmax pfx-len (fxmin sfx-edge new-n)))
                   (suffix    (if (and (or (fx> conv-n 0) (fx> reloc-n 0)) (fx< sfx-start new-n))
                                (utf8-byte-slice new-bytes sfx-start new-n)
                                ""))
                   (pfx-rcpt  (and (fx> (string-length prefix) 0)
                                   (%build-verified-r0-receipt
                                     prefix cone-id g-dig src-dig pinned-snapshot bpe-codec
                                     world-epoch policy-epoch asp-gen sealed-vt sealed-kt from-0ulp?)))
                   (sfx-rcpt  (and (fx> (string-length suffix) 0)
                                   (%build-verified-r0-receipt
                                     suffix (string-append cone-id ":suffix") g-dig src-dig pinned-snapshot bpe-codec
                                     world-epoch policy-epoch asp-gen sealed-vt sealed-kt from-0ulp?))))
              (values pfx-rcpt sfx-rcpt inc-rcpt prefix suffix))))))))

;; Prefix-only convenience wrapper over `derive-incremental-r0-cst-spans`.
(def (derive-incremental-r0-cst-receipt parser-mach
                                        (prev-source : :string)
                                        (edit-start-byte : :fixnum)
                                        (edit-delete-len : :fixnum)
                                        (edit-inserted : :string)
                                        (pinned-snapshot : grammar-turn-snapshot)
                                        bpe-codec
                                        (cone-id : :string)
                                        world-epoch:  (world-epoch : :fixnum := 1)
                                        policy-epoch: (policy-epoch : :fixnum := 1)
                                        asp-gen:      (asp-gen : :fixnum := 1)
                                        sealed-vt:    (sealed-vt : :fixnum := 100)
                                        sealed-kt:    (sealed-kt : :fixnum := 100)
                                        from-0ulp?:   (from-0ulp? : :boolean := #t))
  (let-values (((pfx _sfx inc pfx-s _sfx-s)
                (derive-incremental-r0-cst-spans
                  parser-mach prev-source edit-start-byte edit-delete-len edit-inserted
                  pinned-snapshot bpe-codec cone-id
                  world-epoch: world-epoch policy-epoch: policy-epoch asp-gen: asp-gen
                  sealed-vt: sealed-vt sealed-kt: sealed-kt from-0ulp?: from-0ulp?)))
    (values pfx inc pfx-s)))

(.def (GerbilParserR1R0Frontends. self [AlgorithmEngineBase.])
  feature-name:        'structural-grammar-gerbil-parser-frontends
  implementation-name: 'antlr4-isobnf-stdlib-json-schema-and-incremental-cst-r0-frontends
  zero-ulp-exact?:     #t
  antlr4->ir:          antlr4-source->grammar-ir
  compile-antlr4!:     compile-antlr4-r1-grammar!
  iso-bnf->ir:         iso-bnf-source->grammar-ir
  compile-iso-bnf!:    compile-iso-bnf-r1-grammar!
  compile-json-schema!: compile-json-schema-r1-grammar!
  compile-json-template!: compile-json-template-r1-grammar!
  derive-r0-receipt:   derive-incremental-r0-cst-receipt
  derive-r0-spans:     derive-incremental-r0-cst-spans)
