;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-1 Canonical Yuanxu `json-proto` L1 JSON -> Partial POO Prototype
;;; Decoder & Typed Recursive Serializer
;;; (`profiles/inference/json-proto-codec.ss`, `ADR-0137..0138`, `ADR-0142`,
;;; `REQ-JPROTO-1`, `REQ-JPROTO-6`, `REQ-JPROTO-17`).
;;;
;;; Lives in Plane 1 (`mount: Profiles`, lowest mount in `init.ss`) with ZERO
;;; repo imports and ZERO `:clan/poo/mop` CLOS overhead — backed directly by
;;; `tao3k/gerbil-poo#24` (`bec01433`, via `agentic-ai-lab@0ce15a63`):
;;;   - Re-exports real `:clan/poo/type` algebraic contracts (`Record`,
;;;     `String`, `Bool`, `List`, `Union`, `Exactly`, `OrFalse`, `Enum`,
;;;     `validate`, `element?`, `TypeError?`, `<-json`, `json<-`, `sexp<-`,
;;;     `:sexp`) and `:clan/poo/number` (`Integer`, `Real`);
;;;   - Backs Plane-1 helpers (`ProtoString`, `ProtoNonEmptyString`,
;;;     `ProtoSymbol`, `ProtoBool`, `ProtoInteger`, `ProtoReal`, `ProtoEnum`,
;;;     `ProtoSymbolEnum`, `ProtoList`, `ProtoRecord`) directly on `:clan/poo/type`
;;;     with uniform `.element?` / `.validate` / `.<-json` / `.json<-` / `validate:`
;;;     protocol slots, keeping strict `finite?` guards on `ProtoReal` (since
;;;     `:clan/poo/number` `Real` permits non-finite floats) and exact
;;;     string/symbol preservation on `ProtoEnum`/`ProtoSymbolEnum`;
;;;   - Accepts BOTH raw `:clan/poo/type` `Record` contracts AND `ProtoRecord`
;;;     contracts seamlessly across `json-proto`, `json-proto-at`,
;;;     `json-proto-datum`, `json-proto-text`, and recursive `proto->json-hash`;
;;;   - Absent keys define NO slot, enabling clean POO prototype composition
;;;     `(.def (Child. @ [JsonLayer Parent.]))` and `(proto-compose child base)`.

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object
                 object? .+ .o .ref .slot? .all-slots make-object
                 $constant-slot-spec $computed-slot-spec
                 NoApplicableMethod? NoApplicableMethod-slot)
        (only-in :clan/poo/type
                 Record String Bool List Union Exactly OrFalse Enum
                 validate element? TypeError?
                 <-json json<- sexp<- :sexp)
        (only-in :clan/poo/number Integer Real)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-mtime-s host-storage-call-with-input-file host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-path-expand)
        (for-syntax (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-path-expand))
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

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
        ProtoString
        ProtoNonEmptyString
        ProtoSymbol
        ProtoBool
        ProtoInteger
        ProtoReal
        ProtoEnum
        ProtoSymbolEnum
        ProtoList
        ProtoRecord
        define-proto-struct
        record-defaults
        record-extend
        json-proto
        json-proto-at
        json-proto-file
        json-proto-datum
        json-proto-text
        json-proto-decode
        scan-json-proto!
        invalidate-stale-json-protos!
        attach-json-proto-extra-inputs
        proto-compose
        proto->json-hash json-proto-codec-fault-count reset-json-proto-codec-fault-count!)

(def *json-proto-codec-fault-count* (make-atomic-fxbox 0))
(def (json-proto-codec-fault-count) => :fixnum (atomic-fxbox-ref *json-proto-codec-fault-count* (memory-order acquire)))
(def (reset-json-proto-codec-fault-count!) => :void (atomic-fxbox-set! *json-proto-codec-fault-count* 0 (memory-order release)) (void))
(def (%json-proto-codec-record-fault! _e)
  (atomic-fxbox-fetch-add! *json-proto-codec-fault-count* 1 (memory-order acquire-release))
  (void))

(def %jp-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; Wrap a `:clan/poo/type` algebraic base contract with uniform Plane-1
;; `.element?` / `.validate` / `.<-json` / `.json<-` / `validate:` slots.
;; Parameter names intentionally avoid `.o` slot names (`#<CyclicSlot>` guard).
(def (%make-proto-scalar kind-sym base-type pred-fn decode-fn encode-fn err-msg)
  (let ((vfn (lambda (raw)
               (let ((decoded (decode-fn raw)))
                 (if (pred-fn decoded)
                   decoded
                   (error err-msg raw))))))
    (.o kind: kind-sym
        base: base-type
        .element?: pred-fn
        .validate: (lambda (x (ctx '()))
                     (if (pred-fn x) x (error err-msg x ctx)))
        .<-json: vfn
        .json<-: encode-fn
        validate: vfn)))

(def ProtoString
  (%make-proto-scalar
    'string
    String
    (lambda (v) (element? String v))
    (lambda (v) (validate String (<-json String v)))
    (lambda (v) (json<- String v))
    "json-proto: expected string"))

(def ProtoNonEmptyString
  (%make-proto-scalar
    'non-empty-string
    String
    (lambda (v) (and (element? String v) (fx> (string-length v) 0)))
    (lambda (v) (validate String (<-json String v)))
    (lambda (v) (json<- String v))
    "json-proto: expected non-empty string"))

(def ProtoSymbol
  (%make-proto-scalar
    'symbol
    String
    symbol?
    (lambda (v)
      (cond
       ((and (element? String v) (fx> (string-length v) 0))
        (string->symbol (validate String (<-json String v))))
       ((symbol? v) v)
       (else (error "json-proto: expected non-empty symbol string" v))))
    (lambda (v) (if (symbol? v) (symbol->string v) (json<- String v)))
    "json-proto: expected non-empty symbol string"))

(def ProtoBool
  (%make-proto-scalar
    'bool
    Bool
    (lambda (v) (element? Bool v))
    (lambda (v) (validate Bool (<-json Bool v)))
    (lambda (v) (json<- Bool v))
    "json-proto: expected bool"))

(def ProtoInteger
  (%make-proto-scalar
    'integer
    Integer
    (lambda (v) (and (element? Integer v) (exact? v)))
    (lambda (v)
      (unless (and (integer? v) (exact? v))
        (error "json-proto: expected exact integer" v))
      (validate Integer (<-json Integer v)))
    (lambda (v) (json<- Integer v))
    "json-proto: expected exact integer"))

;; `:clan/poo/number` `Real` permits `+inf.0`/`-inf.0`/`+nan.0`, so enforce
;; strict `finite?` fail-closed here while delegating base validation to `Real`.
(def ProtoReal
  (%make-proto-scalar
    'real
    Real
    (lambda (v) (and (element? Real v) (finite? v)))
    (lambda (v)
      (unless (and (real? v) (finite? v))
        (error "json-proto: expected finite real" v))
      (validate Real (<-json Real v)))
    (lambda (v) (json<- Real v))
    "json-proto: expected finite real"))

(def (ProtoEnum allowed-vals)
  (unless (and (list? allowed-vals) (pair? allowed-vals))
    (error "json-proto: ProtoEnum requires non-empty allowed list" allowed-vals))
  (let* ((union-type (apply Union (map Exactly allowed-vals)))
         (pred (lambda (v) (and (string? v) (element? union-type v))))
         (vfn  (lambda (v)
                 (if (and (string? v) (element? union-type v))
                   (validate union-type (<-json union-type v))
                   (error "json-proto: value not in allowed enum"
                          (list 'value v) (list 'allowed allowed-vals))))))
    (.o kind: 'enum
        base: union-type
        allowed: allowed-vals
        .element?: pred
        .validate: (lambda (x (ctx '())) (if (pred x) x (vfn x)))
        .<-json: vfn
        .json<-: (lambda (v) (json<- union-type v))
        validate: vfn)))

(def (ProtoSymbolEnum allowed-entries)
  (unless (and (list? allowed-entries) (pair? allowed-entries))
    (error "json-proto: ProtoSymbolEnum requires non-empty allowed list" allowed-entries))
  (let* ((allowed-strs (map (lambda (x)
                              (cond
                               ((string? x) x)
                               ((symbol? x) (symbol->string x))
                               (else (error "json-proto: invalid enum member" x))))
                            allowed-entries))
         (union-type (apply Union (map Exactly allowed-strs)))
         (pred (lambda (v) (and (symbol? v) (element? union-type (symbol->string v)))))
         (vfn  (lambda (v)
                 (let ((s (cond ((string? v) v)
                                ((symbol? v) (symbol->string v))
                                (else #f))))
                   (if (and s (element? union-type s))
                     (string->symbol (validate union-type (<-json union-type s)))
                     (error "json-proto: symbol value not in allowed enum"
                            (list 'value v) (list 'allowed allowed-strs)))))))
    (.o kind: 'symbol-enum
        base: union-type
        allowed: allowed-strs
        .element?: pred
        .validate: (lambda (x (ctx '())) (if (pred x) x (vfn x)))
        .<-json: vfn
        .json<-: (lambda (v) (if (symbol? v) (symbol->string v) (json<- union-type v)))
        validate: vfn)))

(def (%record-type? type)
  (and (object? type) (.slot? type 'effective-slots) (.slot? type 'proto)))

(def (%list-elem-type type)
  (cond
   ((and (object? type) (.slot? type 'kind) (eq? (.ref type 'kind) 'list) (.slot? type 'elem))
    (.ref type 'elem))
   ((and (object? type) (.slot? type 'type) (.slot? type '.Length))
    (.ref type 'type))
   (else #f)))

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

(def (%decode-value type val source slot)
  (cond
   ((%record-type? type)
    (.+ (%record-defaults type) (%record-proto type val source)))
   ((and (object? type) (.slot? type 'validate))
    ((.ref type 'validate) val))
   (else
    (let ((et (%list-elem-type type)))
      (if (and et (%record-type? et))
        (begin
          (unless (list? val)
            (error "json-proto: expected JSON array" val))
          (let ((base (%record-defaults et)))
            (map (lambda (item) (.+ base (%record-proto et item source))) val)))
        (validate type (<-json type val)))))))

(def (%decode-leaf type val source slot)
  (try (%decode-value type val source slot)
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
                   (unless (string? key)
                     (error "json-proto: expected string key in JSON object"
                            (list 'source source) (list 'key key)))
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

;; Build a POO list contract supporting scalar, enum, symbol, raw `:clan/poo/type`,
;; and nested `ProtoRecord`/`Record` elements (each record element hydrates defaults).
(def (ProtoList elem-type)
  (let ((vfn (lambda (v)
               (unless (list? v)
                 (error "json-proto: expected JSON array" v))
               (if (%record-type? elem-type)
                 (let ((base (%record-defaults elem-type)))
                   (map (lambda (item)
                          (.+ base (%record-proto elem-type item "<array-element>")))
                        v))
                 (map (lambda (item) (%decode-value elem-type item "<array-element>" 'element)) v))))
        (pred (lambda (v)
                (and (list? v)
                     (let lp ((xs v))
                       (cond
                        ((null? xs) #t)
                        ((%record-type? elem-type) (and (object? (car xs)) (lp (cdr xs))))
                        ((and (object? elem-type) (.slot? elem-type '.element?))
                         (and (element? elem-type (car xs)) (lp (cdr xs))))
                        (else #f)))))))
    (.o kind: 'list
        elem: elem-type
        .element?: pred
        .validate: (lambda (x (ctx '())) (if (pred x) x (error "json-proto: invalid list" x ctx)))
        .<-json: vfn
        .json<-: (lambda (v) (map (lambda (it) (%encode-slot-val elem-type it)) v))
        validate: vfn)))

;; Build a POO Record Contract with `effective-slots` aligned with `:clan/poo/type`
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

;; Single-source typed `defstruct` + `ProtoRecord` + POO lowering generator
;; (`ADR-0149`, `REQ-JPROTO-38`, zero CLOS/MOP overhead):
;;   (define-proto-struct (struct-name ContractName lower-fn type-id)
;;     ((field :gerbil-type proto-type default-expr [convert-fn]) ...))
(defsyntax (define-proto-struct stx)
  (syntax-case stx ()
    ((_ (sname cname lower-fn tid) (field ...))
     (let* ((parse (lambda (f)
                     (syntax-case f ()
                       ((fn gt pt dv cv) (list #'fn #'gt #'pt #'dv #'cv))
                       ((fn gt pt dv)    (list #'fn #'gt #'pt #'dv #f)))))
            (rows  (map parse (syntax->list #'(field ...))))
            (ctor  (datum->syntax #'sname
                     (string->symbol
                       (string-append "make-" (symbol->string (syntax->datum #'sname))))))
            (pid   (datum->syntax #'lower-fn (gensym 'proto)))
            (dflds (map (lambda (r)
                          (with-syntax ((fn (car r)) (gt (cadr r)))
                            #'(fn : gt)))
                        rows))
            (cflds (map (lambda (r)
                          (with-syntax ((fn (car r)) (pt (caddr r)) (dv (cadddr r)))
                            #'(list 'fn pt dv)))
                        rows))
            (largs (map (lambda (r)
                          (let ((cv (car (cddddr r))))
                            (with-syntax ((fn (car r)) (gt (cadr r)) (p pid))
                              (if cv
                                (with-syntax ((conv cv))
                                  #'(:- (conv (.ref p 'fn)) gt))
                                #'(:- (.ref p 'fn) gt)))))
                        rows)))
       (with-syntax ((ctor ctor)
                     (p pid)
                     ((df ...) dflds)
                     ((cf ...) cflds)
                     ((la ...) largs))
         #'(begin
             (defstruct sname (df ...) transparent: #t final: #t id: tid)
             (def cname (ProtoRecord (list cf ...)))
             (def (lower-fn p) => sname (ctor la ...))))))))

(def (json-proto-datum contract datum source: (source "<datum>"))
  (%record-proto contract datum source))

(def (json-proto-text contract (text : :string) source: (source "<text>"))
  (let ((datum (try (string->json text %jp-read-opts)
                    (catch (e)
                      (error "json-proto: invalid JSON"
                             (list 'source source) (list 'cause e))))))
    (json-proto-datum contract datum source: source)))

(def (json-proto-at contract (path : :string) (directory : :string))
  (let* ((file (host-storage-path-expand path directory))
         (text (host-storage-call-with-input-file file (lambda (p) (read-line p #f)))))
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
       (let* ((file (host-storage-path-expand rel dir))
              (text (host-storage-call-with-input-file file (lambda (p) (read-line p #f)))))
         (unless (string? text)
           (raise-syntax-error #f (string-append "json-proto: cannot read " file) stx))
         (with-syntax ((txt text) (src file))
           #'(json-proto-text contract 'txt source: 'src)))))))

(def (proto-compose child-layer parent)
  (.+ parent child-layer))

;; Derive default POO prototype directly from a `Record` / `ProtoRecord`
;; contract's declared slot `default:` values (eliminating duplicate `*Base.`).
(def (record-defaults type)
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

;; Incremental POO `Record` contract extension via `(.+ ...)`.
(def (record-extend parent-contract extra-contract)
  (unless (and (%record-type? parent-contract) (%record-type? extra-contract))
    (error "json-proto: record-extend requires two record contracts"
           parent-contract extra-contract))
  (.o kind: 'record
      proto: #t
      effective-slots: (.+ (.ref parent-contract 'effective-slots)
                           (.ref extra-contract 'effective-slots))))

(def (json-proto-file contract (path : :string))
  (let ((dir (path-directory path))
        (fn  (path-strip-directory path)))
    (json-proto-at contract fn (if (string=? dir "") "." dir))))

;; Unified 3-in-1 runtime decoder (hash datum, JSON text, or `file?: #t`).
(def (json-proto-decode contract input
                        base: (base #f)
                        file?: (file? #f)
                        source: (source "<decode>"))
  (let* ((parent (or base (record-defaults contract)))
         (layer  (cond
                  ((and file? (string? input)) (json-proto-file contract input))
                  ((hash-table? input) (json-proto-datum contract input source: source))
                  ((string? input)
                   (if (fx= (string-length input) 0)
                     (make-object slots: '() supers: '() defaults: '())
                     (json-proto-text contract input source: source)))
                  (else (error "json-proto-decode: expected hash-table, JSON text, or file path" input)))))
    (.+ parent layer)))

;; Compile-time `(json-proto Contract "rel.json")` dependency scanner (owned beside the macro).
(def (scan-json-proto! expr src-dir acc-box)
  (when (pair? expr)
    (if (and (eq? (car expr) 'json-proto)
             (pair? (cdr expr))
             (pair? (cddr expr))
             (string? (caddr expr)))
      (atomic-box-update! acc-box (lambda (cur) (cons (host-storage-path-expand (caddr expr) src-dir) cur)))
      (begin
        (scan-json-proto! (car expr) src-dir acc-box)
        (scan-json-proto! (cdr expr) src-dir acc-box)))))

(def (%jp-file-mtime (p : :string))
  (and (host-storage-file-exists? p)
       (host-file-info-mtime-s (host-storage-file-info p))))

(def (%jp-entry-mod entry)
  (cond ((string? entry) entry)
        ((and (pair? entry) (memq (car entry) '(gxc gxc:))
              (pair? (cdr entry)) (string? (cadr entry)))
         (cadr entry))
        (else #f)))

;; Collect deduped absolute `.json` paths embedded by `(json-proto ...)` in `src`.
(def (%module-json-proto-files (src : :string))
  (if (not (host-storage-file-exists? src))
    '()
    (let ((incs (make-atomic-box '()))
          (sdir (path-directory src)))
      (with-catch %json-proto-codec-record-fault!
        (lambda ()
          (host-storage-call-with-input-file src
            (lambda (p)
              (let lp ()
                (let ((form (read p)))
                  (unless (eof-object? form)
                    (scan-json-proto! form sdir incs)
                    (lp))))))))
      (let lp ((xs (reverse (atomic-box-ref incs))) (seen '()) (out '()))
        (cond ((null? xs) (reverse out))
              ((member (car xs) seen) (lp (cdr xs) seen out))
              (else (lp (cdr xs) (cons (car xs) seen) (cons (car xs) out))))))))

;; Delete a module's `.ssi` when any embedded `(json-proto ...)` JSON file is newer,
;; so legacy `:std/make` rebuilds it automatically.
(def (invalidate-stale-json-protos! (spec : :list) (srcdir : :string) (libdir : :string))
  (for-each
    (lambda (entry)
      (let ((m (%jp-entry-mod entry)))
        (when m
          (let* ((src   (host-storage-path-expand (string-append m ".ss") srcdir))
                 (ssi   (host-storage-path-expand (string-append "tao3k/kontinuum/" m ".ssi") libdir))
                 (ssi-t (%jp-file-mtime ssi)))
            (when ssi-t
              (when (ormap (lambda (jf) (let ((jt (%jp-file-mtime jf))) (or (not jt) (> jt ssi-t))))
                           (%module-json-proto-files src))
                (with-catch %json-proto-codec-record-fault! (lambda () (host-storage-delete-file ssi)))))))))
    spec))

;; Attach `(extra-inputs: (json-paths ...))` to `(gxc: ...)` rows for Actor-Fanout CAS
;; (`:std/make/compiler-graph` `inv_NoStaleIncludeCasHit`), hashing every compile-time
;; `(json-proto ...)` JSON file directly into each module's Merkle Action Key.
(def (attach-json-proto-extra-inputs (spec : :list) (srcdir : :string))
  (map
    (lambda (entry)
      (let ((m (%jp-entry-mod entry)))
        (if (not m)
          entry
          (let ((jfs (%module-json-proto-files (host-storage-path-expand (string-append m ".ss") srcdir))))
            (if (null? jfs)
              entry
              (let* ((rest  (if (pair? entry) (cddr entry) '()))
                     (plist (if (and (pair? rest) (pair? (car rest)) (keyword? (caar rest))) (car rest) '()))
                     (opts  (if (pair? plist) (cdr rest) rest))
                     (prev  (let ((p (memq extra-inputs: plist))) (if (and p (pair? (cdr p))) (cadr p) '())))
                     (all   (append prev jfs)))
                `(gxc: ,m (extra-inputs: ,all) ,@opts)))))))
    spec))

(def (%encode-slot-val type val)
  (let ((et (%list-elem-type type)))
    (cond
     ((and (%record-type? type) (object? val))
      (proto->json-hash type val))
     ((and et (list? val))
      (map (lambda (it) (%encode-slot-val et it)) val))
     ((list? val)
      (map (lambda (it) (if (symbol? it) (symbol->string it) it)) val))
     ((symbol? val) (symbol->string val))
     ((and (object? type) (.slot? type '.json<-))
      (let ((j (json<- type val)))
        (if (or (string? j) (number? j) (boolean? j) (list? j) (hash-table? j))
          j
          val)))
     (else val))))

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
