;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Feature:   Pure `:gerbil-parser` ANTLR4 / ISO-BNF / JSON-Schema -> LALR(1)
;;;            R1 Compiler Frontend (decoupled from incremental CST & `engine.ss`
;;;            so Coordinator & Worker schema compilation loads zero incremental
;;;            CST drivers, zero `bitemporal-cone-eval`, and zero `std/contracts/objects`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving imports, ZERO `Any`.

(import :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :std/string/misc string-join)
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
        (only-in :gerbil-parser/src/compiler/normalize compile-grammar)
        "types.ss"
        "registry.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        :std/sync/atomic)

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

  ;; Shared atomic fault telemetry
  *grammar-frontends-fault-count*
  grammar-frontends-fault-count
  reset-grammar-frontends-fault-count!)

(def *grammar-frontends-fault-count* (make-atomic-fxbox 0))
(def (grammar-frontends-fault-count) => :fixnum
  (atomic-fxbox-ref *grammar-frontends-fault-count* (memory-order acquire)))
(def (reset-grammar-frontends-fault-count!) => :void
  (atomic-fxbox-set! *grammar-frontends-fault-count* 0 (memory-order release))
  (void))
(def (%grammar-frontends-record-fault-mv-json-schema! _e)
  (atomic-fxbox-fetch-add! *grammar-frontends-fault-count* 1 (memory-order relaxed))
  (values #f 'invalid-json-schema #f))
(def (%grammar-frontends-record-fault-mv-json-template! _e)
  (atomic-fxbox-fetch-add! *grammar-frontends-fault-count* 1 (memory-order relaxed))
  (values #f 'invalid-json-template #f))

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

;; Lower any ANTLR4 `.g4` source string through `:gerbil-parser/language-support/interface`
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
