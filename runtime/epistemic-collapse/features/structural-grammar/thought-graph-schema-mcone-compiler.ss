;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native POO + CLOS-MOP + Reactive `slot-observation` Algebraic Structural Grammar
;;; -> `Temporal Causality` -> `M-Cone` Compiler
;;; (`runtime/epistemic-collapse/features/structural-grammar/thought-graph-schema-mcone-compiler.ss`).
;;;
;;; Constitutional & Object-System Grounding (ADR `54.02` + `RFC-0004` + `RFC-0005`
;;; + `Std.Contracts` CLOS-MOP + `Lean Theorems 39 & 42`):
;;;   ZERO rigid `defstruct`s, ZERO `cond` type-switch boilerplate, ZERO English
;;;   meta-prompt injection! Built natively on `:clan/poo/object`, `:clan/poo/mop`,
;;;   and `Std.Contracts` (`ReactiveConfigLensMixin.`, `trace-slot-dependencies`,
;;;   `slot-lens`, `causal-cone-affected?`, `without-observation`, `contract-and`,
;;;   `policy-append`, `epistemic-lifecycle`):
;;;     1. Open Field-Type Prototype Lattice (`SchemaFieldType.` -> `JsonStringFieldType.`,
;;;        `JsonBooleanFieldType.`, `JsonIntegerFieldType.`, `JsonNumberFieldType.`) with
;;;        open CLOS generics (`schema-field-stem`, `schema-field-extract`) extensible by
;;;        any downstream grammar/domain prototype without touching core compiler code.
;;;     2. Two Zero-Prompt Algebraic Frontends inheriting `[StructuralConeCompiler.
;;;        MconeSubgoalEngine.]` (which itself extends `[AlgorithmEngineBase.
;;;        CausalIRKernel. IndependentPCCVerifier.]` from `reasoning/temporal-causality`):
;;;          - `JsonSchemaMconeCompiler.`: compiles ANY standard JSON Schema object
;;;            (`{"type":"object","properties":{...}}` + optional `"x-depends-on"`)
;;;            via `:std/encoding/json` (`read-json` / `write-json`).
;;;          - `PooReactiveSchemaCompiler.`: compiles a native POO `ReactiveConfigLensMixin.`
;;;            prototype directly by running `trace-slot-dependencies`
;;;            (`call-with-slot-read-observer`) on each slot to AUTOMATICALLY discover
;;;            the exact causal dependency DAG (`deps`) with ZERO manual `"x-depends-on"`
;;;            annotations, and pairs with `derive-prototype-with-lens` (`slot-lens`) +
;;;            `causal-cone-affected?` for zero-boilerplate `O(blast_radius)` CEGAR!
;;;          - `NaturalStreamForkCompiler.`: zero-prompt-rewrite structural fork detector
;;;            over a model's OWN unmodified output prefix.
;;;     3. Fail-Closed Constitutional MOP Guard (`contract-and` + `epistemic-lifecycle`):
;;;        any subclass violating `prompt-injected? = #f` or `plan-llm-tokens = 0` or
;;;        `zero-ulp-exact? = #t` is automatically rejected BEFORE touching GPU silicon!
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO `defstruct`,
;;; ZERO `server/` imports, ZERO `residency/` imports, ZERO `Any`, ZERO raw mutexes.

(import :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .cc .call .ref .slot? object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/device-program
        "thought-graph-ast.ss"
        "thought-graph-mcone-engine.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s) :std/sync/atomic)

(export
  ;; Open Field-Type Prototype Lattice & CLOS-MOP Generics
  SchemaFieldType.
  JsonStringFieldType.
  JsonBooleanFieldType.
  JsonIntegerFieldType.
  JsonNumberFieldType.
  SchemaFieldTypeRegistry.
  schema-field-stem         schema-field-stem$clos-generic
  schema-field-extract      schema-field-extract$clos-generic
  resolve-schema-field-type

  ;; Open POO Domain Object Prototypes (ZERO `defstruct`!)
  SchemaFieldNodeBase.
  CompiledConeDagBase.
  ConeExecReportBase.

  ;; Open Compiler Prototype Lattice & CLOS-MOP Generics
  StructuralConeCompiler.
  JsonSchemaMconeCompiler.
  PooReactiveSchemaCompiler.
  NaturalStreamForkCompiler.
  cone-compile-spec         cone-compile-spec$clos-generic
  cone-route-lanes          cone-route-lanes$clos-generic
  cone-assemble-output      cone-assemble-output$clos-generic
  cone-execute-request!     cone-execute-request!$clos-generic

  ;; Reactive `slot-observation` Causal-Cone Discovery & Functional Lens Repair
  observe-poo-schema-slot-deps
  compile-poo-prototype->mcone-dag
  compile-json-schema->mcone-dag
  plan-schema-mcone-route
  assemble-schema-mcone-json
  detect-natural-stream-headings
  execute-schema-mcone-request!
  ;; Single-Source-of-Truth Helpers for Downstream `StructuralConeCompiler.` Subclasses
  trim-ascii-str
  cone-key->hole-symbol
  make-failed-cone-dag
  stratify-cone-specs->dag thought-graph-schema-mcone-compiler-fault-count reset-thought-graph-schema-mcone-compiler-fault-count!)
(def *thought-graph-schema-mcone-compiler-fault-count* (make-atomic-fxbox 0)) (def (thought-graph-schema-mcone-compiler-fault-count) => :fixnum (atomic-fxbox-ref *thought-graph-schema-mcone-compiler-fault-count* (memory-order acquire))) (def (reset-thought-graph-schema-mcone-compiler-fault-count!) => :void (atomic-fxbox-set! *thought-graph-schema-mcone-compiler-fault-count* 0 (memory-order release)) (void)) (def (%thought-graph-schema-mcone-compiler-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *thought-graph-schema-mcone-compiler-fault-count* 1 (memory-order relaxed)) #f)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%trim-ascii (s : :string)) => :string
  (let* ((n   (string-length s))
         (ws? (lambda (c) (or (char=? c #\space) (char=? c #\tab)
                              (char=? c #\newline) (char=? c #\return)))))
    (let lp-l ((i 0))
      (if (or (fx>= i n) (not (ws? (string-ref s i))))
        (let lp-r ((j n))
          (if (or (fx<= j i) (not (ws? (string-ref s (fx- j 1)))))
            (substring s i j)
            (lp-r (fx- j 1))))
        (lp-l (fx+ i 1))))))

(def trim-ascii-str %trim-ascii)

(def (%json-obj->alist obj) => :list
  (cond
    ((WAList? obj) (:- (json->alist obj) :list))
    ((hash-table? obj) (hash->list obj))
    ((list? obj) obj)
    (else '())))

(def (%alist-str-ref (al : :list) (k : :string) (default #f))
  (let lp ((xs al))
    (cond
      ((null? xs) default)
      ((and (pair? (car xs)) (string? (caar xs)) (string=? (caar xs) k)) (cdar xs))
      ((and (pair? (car xs)) (symbol? (caar xs)) (string=? (symbol->string (caar xs)) k)) (cdar xs))
      (else (lp (cdr xs))))))

;; Sanitize an arbitrary property name into a valid `:gerbil-parser` `Thought-Graph-AST` symbol.
(def (%key->hole-symbol (key : :string) (idx : :fixnum)) => :symbol
  (let ((os (open-output-string))
        (n  (string-length key)))
    (display "f_" os)
    (display (number->string idx) os)
    (display "_" os)
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((c  (string-ref key i))
             (ci (char->integer c)))
        (if (or (and (fx>= ci 97) (fx<= ci 122))
                (and (fx>= ci 65) (fx<= ci 90))
                (and (fx>= ci 48) (fx<= ci 57))
                (char=? c #\_))
          (write-char c os)
          (write-char #\_ os))))
    (string->symbol (get-output-string os))))

;; ============================================================================
;; 1. Open Field-Type Prototype Lattice & CLOS-MOP Generics (ZERO `cond`!)
;; ============================================================================

(.def (SchemaFieldType. self [ContractProtocolMixin.])
  feature-name:        'structural-schema-field-type
  implementation-name: 'open-poo-schema-field-type-base
  zero-ulp-exact?:     #t
  type-tag:            "string"
  quote-delimited?:    #f)

(.def (JsonStringFieldType. self [SchemaFieldType.])
  implementation-name: 'json-string-field-type
  type-tag:            "string"
  quote-delimited?:    #t)

(.def (JsonBooleanFieldType. self [SchemaFieldType.])
  implementation-name: 'json-boolean-field-type
  type-tag:            "boolean"
  quote-delimited?:    #f)

(.def (JsonIntegerFieldType. self [SchemaFieldType.])
  implementation-name: 'json-integer-field-type
  type-tag:            "integer"
  quote-delimited?:    #f)

(.def (JsonNumberFieldType. self [SchemaFieldType.])
  implementation-name: 'json-number-field-type
  type-tag:            "number"
  quote-delimited?:    #f)

;; Open POO registry mapping JSON Schema type names to `SchemaFieldType.` prototypes.
;; Downstream modules extend via `(derive-prototype-with-lens SchemaFieldTypeRegistry. 'my-type MyType.)`.
(.def (SchemaFieldTypeRegistry. self [ReactiveConfigLensMixin.])
  feature-name:        'schema-field-type-registry
  implementation-name: 'reactive-lens-field-type-registry
  zero-ulp-exact?:     #t
  string:              JsonStringFieldType.
  boolean:             JsonBooleanFieldType.
  integer:             JsonIntegerFieldType.
  number:              JsonNumberFieldType.
  default-type:        JsonStringFieldType.)

(def (resolve-schema-field-type (type-name : :string)
                                (registry SchemaFieldTypeRegistry.))
  (let ((sym (string->symbol type-name)))
    (if (.slot? registry sym)
      (.ref registry sym)
      (.@ registry default-type))))

(def (%scalar-token-prefix (raw-text : :string)) => :string
  (let ((n (string-length raw-text)))
    (let lp ((i 0))
      (if (fx>= i n)
        (%trim-ascii raw-text)
        (let ((c (string-ref raw-text i)))
          (if (or (char=? c #\,) (char=? c #\}) (char=? c #\newline))
            (%trim-ascii (substring raw-text 0 i))
            (lp (fx+ i 1))))))))

(.defgeneric schema-field-stem (field-type key desc))
(.defgeneric schema-field-extract (field-type raw-text))

(without-observation
  (lambda ()
    ;; Default pure schema-syntax stem (ZERO engine-invented English meta-prompts!)
    (.defmethod (schema-field-stem (ft (prototype SchemaFieldType.)) key desc)
      (let ((hdr (if (fx> (string-length desc) 0)
                   (string-append "\n// " desc "\n\"" key "\": ")
                   (string-append "\n\"" key "\": "))))
        (if (.@ ft quote-delimited?) (string-append hdr "\"") hdr)))

    (.defmethod (schema-field-extract (ft (prototype SchemaFieldType.)) raw-text)
      (%trim-ascii raw-text))

    (.defmethod (schema-field-extract (ft (prototype JsonStringFieldType.)) raw-text)
      (let ((n  (string-length raw-text))
            (os (open-output-string)))
        (let lp ((i 0) (esc? #f))
          (if (fx>= i n)
            (%trim-ascii (get-output-string os))
            (let ((c (string-ref raw-text i)))
              (cond
                (esc?
                 (cond
                   ((char=? c #\n) (write-char #\newline os))
                   ((char=? c #\t) (write-char #\tab os))
                   ((char=? c #\") (write-char #\" os))
                   ((char=? c #\\) (write-char #\\ os))
                   (else (write-char c os)))
                 (lp (fx+ i 1) #f))
                ((char=? c #\\) (lp (fx+ i 1) #t))
                ((char=? c #\") (%trim-ascii (get-output-string os)))
                (else (write-char c os) (lp (fx+ i 1) #f))))))))

    (.defmethod (schema-field-extract (ft (prototype JsonBooleanFieldType.)) raw-text)
      (let ((tok (%scalar-token-prefix raw-text)))
        (cond ((string=? tok "true") #t)
              ((string=? tok "false") #f)
              (else tok))))

    (.defmethod (schema-field-extract (ft (prototype JsonIntegerFieldType.)) raw-text)
      (let* ((tok (%scalar-token-prefix raw-text))
             (num (string->number tok)))
        (if (and num (integer? num)) (inexact->exact num) (or num tok))))

    (.defmethod (schema-field-extract (ft (prototype JsonNumberFieldType.)) raw-text)
      (let ((tok (%scalar-token-prefix raw-text)))
        (or (string->number tok) tok)))))

;; ============================================================================
;; 2. First-Class Open POO Domain Object Prototypes (ZERO `defstruct`!)
;; ============================================================================

(.def (SchemaFieldNodeBase. self [ReactiveConfigLensMixin.])
  feature-name: 'schema-mcone-field-node implementation-name: 'poo-reactive-schema-field-node
  zero-ulp-exact?: #t key: "" hole-id: 'unset field-type-proto: JsonStringFieldType.
  description: "" dep-keys: '() dep-ids: '() wave-depth: 0 cone-mask: 1
  stem-text: (schema-field-stem (.@ self field-type-proto) (.@ self key) (.@ self description)))

(.def (CompiledConeDagBase. self [ReactiveConfigLensMixin.])
  feature-name: 'compiled-schema-mcone-dag implementation-name: 'poo-reactive-compiled-cone-dag
  zero-ulp-exact?: #t valid?: #f error-reason: 'uncompiled fields: '()
  wave-count: 0 max-wave-width: 0 meta-holes: '() thought-ast-src: ""
  compile-cpu-ms: 0.0 prompt-injected?: #f plan-llm-tokens: 0 plan-llm-ms: 0.0
  field-state-proto: ReactiveConfigLensMixin.)

(.def (ConeExecReportBase. self [ReactiveConfigLensMixin.])
  feature-name: 'schema-mcone-execution-report implementation-name: 'poo-reactive-cone-exec-report
  zero-ulp-exact?: #t fallback-b1?: #t prompt-injected?: #f
  reused-live-root?: #f re-prefill-tokens: 0
  plan-llm-tokens: 0 plan-llm-ms: 0.0 compile-cpu-ms: 0.0
  schema-field-count: 0 eff-lanes: 1 wave-count: 0
  mcone-elapsed-ms: 0.0 mcone-decode-ms: 0.0 mcone-tokens: 0 eff-tok-s: 0.0
  bpat-gb: 0.0 bpat-reduction-x: 1.0 extra-weight-bytes: 0
  maxwell-net-gain?: #f output-valid?: #f nan-count: 0
  assembled-output: "" field-values: '() field-state-proto: ReactiveConfigLensMixin.
  live-report: #f)

(def (%make-failed-dag (reason : :symbol) (t0 : :flonum))
  (let ((%ms (flmax 0.001 (fl- (%now-ms) t0))))
    (.o (:: self [CompiledConeDagBase.]) valid?: #f error-reason: reason compile-cpu-ms: %ms)))

;; Stratify raw field specs `(vector key hole-id type-proto desc dep-keys idx)` into
;; a verified acyclic `CompiledConeDagBase.` POO prototype with reactive `field-state-proto`!
(def (%stratify-specs->compiled-dag (raw-specs : :list) (t0 : :flonum))
  (let* ((key->sym (make-hash-table))
         (_reg     (for-each (lambda (sp) (hash-put! key->sym (vector-ref sp 0) (vector-ref sp 1)))
                             raw-specs))
         (unknown? #f))
    (for-each
      (lambda (sp)
        (for-each (lambda (dk) (unless (hash-get key->sym dk) (set! unknown? #t)))
                  (vector-ref sp 4)))
      raw-specs)
    (if unknown?
      (%make-failed-dag 'unknown-dependency-key t0)
      (let* ((n           (length raw-specs))
             (depth-ht    (make-hash-table))
             (mask-ht     (make-hash-table))
             (wave-cnt-ht (make-hash-table-eq)))
        (let strat ((iter 0) (resolved 0))
          (when (and (fx< resolved n) (fx<= iter n))
            (let ((progressed 0))
              (for-each
                (lambda (sp)
                  (let ((k (vector-ref sp 0)))
                    (unless (hash-get depth-ht k)
                      (let ((dks (vector-ref sp 4)))
                        (when (let all-ok ((xs dks))
                                (or (null? xs)
                                    (and (hash-get depth-ht (car xs)) (all-ok (cdr xs)))))
                          (let ((d (if (null? dks)
                                     0
                                     (fx+ 1 (let mx ((xs dks) (m 0))
                                              (if (null? xs) m
                                                (mx (cdr xs) (fxmax m (:- (hash-get depth-ht (car xs)) :fixnum)))))))))
                            (hash-put! depth-ht k d)
                            (hash-put! wave-cnt-ht d (fx+ 1 (or (hash-get wave-cnt-ht d) 0)))
                            (set! progressed (fx+ progressed 1))))))))
                raw-specs)
              (when (fx> progressed 0)
                (strat (fx+ iter 1) (fx+ resolved progressed))))))
        (if (fx< (hash-length depth-ht) n)
          (%make-failed-dag 'cyclic-schema-dependency t0)
          (let* ((max-d   (let lp ((xs raw-specs) (m 0))
                            (if (null? xs) m
                              (lp (cdr xs) (fxmax m (:- (hash-get depth-ht (vector-ref (car xs) 0)) :fixnum))))))
                 (max-w   (let lp ((d 0) (mw 0))
                            (if (fx> d max-d) mw
                              (lp (fx+ d 1) (fxmax mw (or (hash-get wave-cnt-ht d) 0))))))
                 (_m0     (for-each
                            (lambda (sp)
                              (let ((k (vector-ref sp 0)) (idx (vector-ref sp 5)))
                                (when (fx= (:- (hash-get depth-ht k) :fixnum) 0)
                                  (hash-put! mask-ht k (arithmetic-shift 1 (fxmodulo idx 58))))))
                            raw-specs))
                 (_mrest  (do ((wd 1 (fx+ wd 1))) ((fx> wd max-d))
                            (for-each
                              (lambda (sp)
                                (let ((k (vector-ref sp 0)))
                                  (when (fx= (:- (hash-get depth-ht k) :fixnum) wd)
                                    (let ((um (let lp ((xs (vector-ref sp 4)) (acc 0))
                                                (if (null? xs) acc
                                                  (lp (cdr xs) (bitwise-ior acc (or (hash-get mask-ht (car xs)) 1)))))))
                                      (hash-put! mask-ht k (if (= um 0) 1 um))))))
                              raw-specs)))
                 (%fields  (map (lambda (sp)
                                  (let* ((k     (vector-ref sp 0))
                                         (hid   (vector-ref sp 1))
                                         (ft-p  (vector-ref sp 2))
                                         (desc  (vector-ref sp 3))
                                         (dks   (vector-ref sp 4))
                                         (dids  (map (lambda (dk) (:- (hash-get key->sym dk) :symbol)) dks))
                                         (wd    (:- (hash-get depth-ht k) :fixnum))
                                         (cm    (or (hash-get mask-ht k) 1)))
                                    (.o (:: self [SchemaFieldNodeBase.])
                                        key:              k
                                        hole-id:          hid
                                        field-type-proto: ft-p
                                        description:      desc
                                        dep-keys:         dks
                                        dep-ids:          dids
                                        wave-depth:       wd
                                        cone-mask:        cm)))
                                raw-specs))
                 (%mholes  (map (lambda (f)
                                  (make-thought-ast-hole
                                    (.@ f hole-id) (.@ f dep-ids) (.@ f cone-mask)
                                    #f 0 0 'pending ""))
                                %fields))
                 (gdeps    (map (lambda (f) (.@ f hole-id)) %fields))
                 ;; Reactive POO prototype holding every field slot for `slot-lens` + `trace-slot-dependencies`!
                 (%init-st (derive-prototype-with-slots
                             ReactiveConfigLensMixin.
                             (map (lambda (f) (cons (.@ f hole-id) "")) %fields))))
            (let-values (((%doc-src _spanned)
                          (render-thought-graph-ast-document %mholes 'schema_product_goal gdeps)))
              (let ((%compile-ms (flmax 0.001 (fl- (%now-ms) t0))))
                (.o (:: self [CompiledConeDagBase.])
                    valid?:            #t
                    error-reason:      'ok
                    fields:            %fields
                    wave-count:        (fx+ max-d 1)
                    max-wave-width:    max-w
                    meta-holes:        %mholes
                    thought-ast-src:   %doc-src
                    compile-cpu-ms:    %compile-ms
                    field-state-proto: %init-st)))))))))

;; ============================================================================
;; 3. Reactive `slot-observation` Automatic Causal-Cone Discovery & Compilers
;; ============================================================================

;; Use native `:clan/poo/mop` `trace-slot-dependencies` (`call-with-slot-read-observer`)
;; to AUTOMATICALLY observe which sibling field slots in `proto` are read when evaluating
;; `slot-sym` — zero manual `"x-depends-on"` annotations required!
(def (observe-poo-schema-slot-deps proto (slot-sym : :symbol) (field-syms : :list)) => :list
  (let ((%fresh (.o (:: self [proto]))))
    (let-values (((_val raw-reads)
                  (trace-slot-dependencies
                    (lambda ()
                      (let ((v (.ref %fresh slot-sym)))
                        (if (procedure? v) (v) v))))))
      (filter (lambda (k) (and (not (eq? k slot-sym)) (memq k field-syms)))
              raw-reads))))

;; Compile a native POO `ReactiveConfigLensMixin.` schema prototype directly into a
;; `CompiledConeDagBase.` by discovering its exact causal DAG via `slot-observation`!
;; `field-specs`: list of `slot-sym` OR `(list slot-sym type-proto description)`.
(def (compile-poo-prototype->mcone-dag proto (field-specs : :list))
  (let ((t0 (%now-ms)))
    (if (or (not (object? proto)) (null? field-specs))
      (%make-failed-dag 'empty-poo-schema t0)
      (let* ((norm-specs
               (map (lambda (fs)
                      (cond
                        ((symbol? fs) (list fs JsonStringFieldType. ""))
                        ((and (pair? fs) (symbol? (car fs)))
                         (list (car fs)
                               (if (and (pair? (cdr fs)) (object? (cadr fs))) (cadr fs) JsonStringFieldType.)
                               (if (and (pair? (cdr fs)) (pair? (cddr fs)) (string? (caddr fs))) (caddr fs) "")))
                        (else (error "compile-poo-prototype->mcone-dag: invalid field spec" fs))))
                    field-specs))
             (all-syms (map car norm-specs))
             (raw-specs
               (let lp ((xs norm-specs) (idx 0) (acc '()))
                 (if (null? xs)
                   (reverse acc)
                   (let* ((ns   (car xs))
                          (sym  (:- (car ns) :symbol))
                          (ft-p (cadr ns))
                          (desc (caddr ns))
                          (deps (observe-poo-schema-slot-deps proto sym all-syms))
                          (k    (symbol->string sym))
                          (dks  (map symbol->string deps))
                          (hid  (%key->hole-symbol k idx)))
                     (lp (cdr xs) (fx+ idx 1)
                         (cons (vector k hid ft-p desc dks idx) acc)))))))
        (%stratify-specs->compiled-dag raw-specs t0)))))

;; Compile ANY standard JSON Schema object via `:std/encoding/json` + open `SchemaFieldTypeRegistry.`.
(def (compile-json-schema->mcone-dag (schema-json : :string)
                                     type-registry: (type-registry SchemaFieldTypeRegistry.))
  (let ((t0 (%now-ms)))
    (with-catch
      (lambda (_e) (%make-failed-dag 'malformed-json-schema t0))
      (lambda ()
        (let* ((doc   (read-json (open-input-string schema-json)))
               (al    (%json-obj->alist doc))
               (stype (%alist-str-ref al "type" "object"))
               (props (%json-obj->alist (%alist-str-ref al "properties" '()))))
          (cond
            ((not (and (string? stype) (string=? stype "object")))
             (%make-failed-dag 'non-object-schema t0))
            ((null? props)
             (%make-failed-dag 'empty-schema-properties t0))
            (else
             (let ((raw-specs
                     (let lp ((ps props) (idx 0) (acc '()))
                       (if (null? ps)
                         (reverse acc)
                         (let* ((entry (car ps))
                                (k     (if (string? (car entry)) (car entry) (symbol->string (car entry))))
                                (pal   (%json-obj->alist (cdr entry)))
                                (ft0   (%alist-str-ref pal "type" "string"))
                                (ftype (if (string? ft0) ft0 "string"))
                                (ft-p  (resolve-schema-field-type ftype type-registry))
                                (d0    (%alist-str-ref pal "description" ""))
                                (desc  (if (string? d0) (%trim-ascii d0) ""))
                                (dep0  (%alist-str-ref pal "x-depends-on" '()))
                                (deps  (cond
                                         ((list? dep0) (filter string? dep0))
                                         ((vector? dep0) (filter string? (vector->list dep0)))
                                         (else '())))
                                (hid   (%key->hole-symbol k idx)))
                           (lp (cdr ps) (fx+ idx 1)
                               (cons (vector k hid ft-p desc deps idx) acc)))))))
               (%stratify-specs->compiled-dag raw-specs t0)))))))))

;; Pure formal routing gate matching `Lean Theorem 39` (`schemaMconeRoute`).
(def (plan-schema-mcone-route (field-count : :fixnum)
                              (has-recurrent? : :boolean)
                              (max-lanes : :fixnum := 0))
  (if (fx<= field-count 1)
    (values #t 1)
    (let* ((hw-cap  (if has-recurrent? 8 16))
           (eff-cap (if (fx> max-lanes 0) (fxmin hw-cap max-lanes) hw-cap)))
      (values #f (fxmin field-count eff-cap)))))

;; Polymorphic JSON assembly via open CLOS-MOP `schema-field-extract` + `:std/encoding/json`
;; + reactive functional `derive-prototype-with-slots` updating `field-state-proto`!
(def (assemble-schema-mcone-json (fields : :list) (hole-outputs : :list)
                                 (base-state ReactiveConfigLensMixin.))
  (let* ((ht    (let ((t (make-hash-table-eq)))
                  (for-each (lambda (ho) (hash-put! t (car ho) (cadr ho))) hole-outputs)
                  t))
         (pairs (map (lambda (f)
                       (let* ((hid (:- (.@ f hole-id) :symbol))
                              (raw (or (hash-get ht hid) ""))
                              (val (schema-field-extract (.@ f field-type-proto) raw)))
                         (cons (:- (.@ f key) :string) val)))
                     fields))
         (st-kv (map (lambda (f p) (cons (:- (.@ f hole-id) :symbol) (cdr p)))
                     fields pairs))
         (next-st (derive-prototype-with-slots base-state st-kv))
         (jstr  (:- (write-json 'string (walist pairs)) :string))
         (ok?   (with-catch %thought-graph-schema-mcone-compiler-record-fault-false!
                            (lambda () (begin (read-json (open-input-string jstr)) #t)))))
    (values jstr pairs ok? next-st)))

;; Zero-Prompt-Rewrite Natural Stream Structural Fork Detector (pure read-only inspection!).
(def (detect-natural-stream-headings (stream-prefix : :string)) => :list
  (let* ((n    (string-length stream-prefix))
         (seen (make-hash-table)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n)
        (reverse acc)
        (let* ((eol  (let f ((j i))
                       (if (or (fx>= j n) (char=? (string-ref stream-prefix j) #\newline)) j (f (fx+ j 1)))))
               (line (%trim-ascii (substring stream-prefix i eol)))
               (ln   (string-length line))
               (hdg  (cond
                       ((and (fx>= ln 3) (char=? (string-ref line 0) #\#) (char=? (string-ref line 1) #\#))
                        (let s ((k 2))
                          (if (and (fx< k ln) (or (char=? (string-ref line k) #\#) (char=? (string-ref line k) #\space)))
                            (s (fx+ k 1))
                            (%trim-ascii (substring line k ln)))))
                       ((and (fx>= ln 4)
                             (let d ((k 0))
                               (and (fx< k ln)
                                    (let ((c (string-ref line k)))
                                      (cond
                                        ((and (fx>= (char->integer c) 48) (fx<= (char->integer c) 57)) (d (fx+ k 1)))
                                        ((and (fx> k 0) (char=? c #\.) (fx< (fx+ k 1) ln) (char=? (string-ref line (fx+ k 1)) #\space)) #t)
                                        (else #f))))))
                        (let d ((k 0))
                          (if (char=? (string-ref line k) #\.)
                            (%trim-ascii (substring line (fx+ k 1) ln))
                            (d (fx+ k 1)))))
                       (else #f))))
          (if (and hdg (fx>= (string-length hdg) 2) (not (hash-get seen hdg)))
            (begin (hash-put! seen hdg #t) (lp (fx+ eol 1) (cons hdg acc)))
            (lp (fx+ eol 1) acc)))))))

;; ============================================================================
;; 4. Open Compiler Prototype Lattice + `Std.Contracts` CLOS-MOP Integration
;; ============================================================================

(.def (StructuralConeCompiler. self [AlgorithmEngineBase. ReactiveConfigLensMixin.])
  feature-name: 'rfc0004-zero-prompt-algebraic-schema-mcone-compiler
  implementation-name: 'open-poo-mop-reactive-structural-cone-compiler
  zero-ulp-exact?: #t prompt-injected?: #f plan-llm-tokens: 0 plan-llm-ms: 0.0
  field-type-registry: SchemaFieldTypeRegistry. recurrent-lane-cap: 8 dense-lane-cap: 16)

(.def (JsonSchemaMconeCompiler. self [StructuralConeCompiler. MconeSubgoalEngine.])
  feature-name: 'rfc0004-zero-prompt-json-schema-mcone-compiler
  implementation-name: 'poo-mop-json-schema-temporal-causality-mcone-compiler
  zero-ulp-exact?: #t prompt-injected?: #f)

(.def (PooReactiveSchemaCompiler. self [StructuralConeCompiler. MconeSubgoalEngine.])
  feature-name: 'rfc0004-reactive-slot-observed-poo-schema-mcone-compiler
  implementation-name: 'poo-slot-observation-temporal-causality-mcone-compiler
  zero-ulp-exact?: #t prompt-injected?: #f)

(.def (NaturalStreamForkCompiler. self [StructuralConeCompiler. MconeSubgoalEngine.])
  feature-name: 'rfc0004-zero-prompt-natural-stream-fork-compiler
  implementation-name: 'read-only-natural-stream-structural-fork-compiler
  zero-ulp-exact?: #t prompt-injected?: #f)

(.defgeneric cone-compile-spec (compiler spec))
(.defgeneric cone-route-lanes (compiler field-count has-recurrent? max-lanes))
(.defgeneric cone-assemble-output (compiler dag hole-outputs))
(.defgeneric cone-execute-request! (compiler ctx))

(def (%run-compiler-request! compiler prog tenc raw-prompt spec
                             encode-fn decode-fn run-fallback-fn
                             max-gen-per-hole boundary-check-fn
                             max-cegar-rewinds max-lanes eos-ids
                             b1-bytes serial-b1-ref-tps (gdn-pool-opt #f))
  ;; Enforce Constitutional Fail-Closed CLOS-MOP `contract-and` guard BEFORE touching GPU!
  (unless (engine-contract-admissible? compiler spec)
    (error "StructuralConeCompiler constitutional contract violation (prompt-injection or non-0-ULP forbidden)"
           (.@ compiler feature-name)))
  (let* ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (b1-gb    (fl/ b1-bytes 1000000000.0))
         (dag      (cone-compile-spec compiler spec))
         (valid?   (.@ dag valid?))
         (fields   (.@ dag fields))
         (n-fields (if valid? (length fields) 0)))
    (let-values (((fb? eff-w) (cone-route-lanes compiler n-fields has-rec? max-lanes)))
      (if (or (not valid?) fb?)
        (let-values (((fb-txt fb-toks fb-ms fb-nan)
                      (run-fallback-fn raw-prompt spec (fxmax 64 max-gen-per-hole))))
          (let* ((ok? (with-catch %thought-graph-schema-mcone-compiler-record-fault-false!
                                  (lambda () (begin (read-json (open-input-string fb-txt)) #t))))
                 (tps (fl/ (fl* (exact->inexact fb-toks) 1000.0) (flmax 0.01 fb-ms))))
            (.o (:: self [ConeExecReportBase.])
                fallback-b1?: #t compile-cpu-ms: (.@ dag compile-cpu-ms)
                schema-field-count: n-fields eff-lanes: 1
                wave-count: (if valid? (.@ dag wave-count) 0)
                mcone-elapsed-ms: fb-ms mcone-decode-ms: fb-ms mcone-tokens: fb-toks
                eff-tok-s: tps bpat-gb: b1-gb bpat-reduction-x: 1.0
                maxwell-net-gain?: #f output-valid?: ok? nan-count: fb-nan
                assembled-output: fb-txt field-state-proto: (.@ dag field-state-proto))))
        (let* ((pfx-toks (encode-fn raw-prompt))
               (stems    (map (lambda (f)
                                (cons (:- (.@ f hole-id) :symbol)
                                      (encode-fn (:- (.@ f stem-text) :string))))
                              fields))
               (rep      (execute-mcone-single-request!
                           prog tenc pfx-toks stems decode-fn
                           encode-text-fn: encode-fn
                           initial-source: (.@ dag thought-ast-src)
                           meta-holes: (.@ dag meta-holes)
                           boundary-check-fn: boundary-check-fn
                           max-cegar-rewinds: max-cegar-rewinds
                           max-gen-per-hole: max-gen-per-hole
                           max-lanes: eff-w
                           eos-ids: eos-ids
                           b1-bytes: b1-bytes
                           gdn-pool-opt: gdn-pool-opt
                           engine: compiler)))
          (let-values (((out-str fvals ok? next-st)
                        (cone-assemble-output compiler dag (thought-mcone-report-hole-outputs rep))))
            (let* ((mc-ms   (thought-mcone-report-elapsed-ms rep))
                   (mc-dms  (thought-mcone-report-decode-ms rep))
                   (mc-toks (thought-mcone-report-total-tokens rep))
                   (tot-ms  (flmax 0.01 (fl+ (.@ dag compile-cpu-ms) mc-ms)))
                   (tps     (fl/ (fl* (exact->inexact mc-toks) 1000.0) tot-ms))
                   (bpat    (thought-mcone-report-bpat-gb rep))
                   (bpat-x  (thought-mcone-report-bpat-reduction-x rep))
                   (gain?   (and (fx> mc-toks 0) (fl> tps serial-b1-ref-tps))))
              (.o (:: self [ConeExecReportBase.])
                  fallback-b1?: #f compile-cpu-ms: (.@ dag compile-cpu-ms)
                  schema-field-count: n-fields eff-lanes: eff-w
                  wave-count: (thought-mcone-report-waves-executed rep)
                  mcone-elapsed-ms: mc-ms mcone-decode-ms: mc-dms mcone-tokens: mc-toks
                  eff-tok-s: tps bpat-gb: bpat bpat-reduction-x: bpat-x
                  maxwell-net-gain?: gain? output-valid?: ok?
                  nan-count: (thought-mcone-report-nan-count rep)
                  assembled-output: out-str field-values: fvals
                  field-state-proto: next-st live-report: rep))))))))

;; Convenience aliases for downstream `StructuralConeCompiler.` subclasses (Single Source of Truth).
(def cone-key->hole-symbol %key->hole-symbol)
(def make-failed-cone-dag %make-failed-dag)
(def stratify-cone-specs->dag %stratify-specs->compiled-dag)

;; Convenience dispatcher preserving ergonomic keyword arguments over any `StructuralConeCompiler.`.
(def (execute-schema-mcone-request!
       prog tenc (raw-prompt : :string) spec
       encode-fn decode-fn run-fallback-fn
       compiler:          (compiler JsonSchemaMconeCompiler.)
       max-gen-per-hole:  (max-gen-per-hole : :fixnum := 48)
       boundary-check-fn: (boundary-check-fn #f)
       max-cegar-rewinds: (max-cegar-rewinds : :fixnum := 2)
       max-lanes:         (max-lanes : :fixnum := 0)
       eos-ids:           (eos-ids '())
       b1-bytes:          (b1-bytes : :flonum := 2380000000.0)
       serial-b1-ref-tps: (serial-b1-ref-tps : :flonum := 50.0))
  (%run-compiler-request!
    compiler prog tenc raw-prompt spec encode-fn decode-fn run-fallback-fn
    max-gen-per-hole boundary-check-fn max-cegar-rewinds max-lanes
    eos-ids b1-bytes serial-b1-ref-tps))

(without-observation
  (lambda ()
    ;; Constitutional fail-closed `contract-and` guard: rejects ANY prompt-injected or non-0-ULP subclass!
    (.defmethod (engine-contract-admissible? (e (prototype StructuralConeCompiler.)) _ctx)
      (qualifier (contract-and))
      (and (not (.@ e prompt-injected?))
           (fx= (.@ e plan-llm-tokens) 0)
           (fl= (.@ e plan-llm-ms) 0.0)
           (.@ e zero-ulp-exact?)))

    (.defmethod (engine-capabilities (e (prototype StructuralConeCompiler.)))
      (qualifier policy-append)
      '(zero-prompt-algebraic-schema-mcone
        reactive-slot-cone-observation
        temporal-causality-pcc))

    (.defmethod (engine-capabilities (e (prototype JsonSchemaMconeCompiler.)))
      (qualifier policy-append)
      '(json-schema-product-type-mcone))

    (.defmethod (engine-capabilities (e (prototype PooReactiveSchemaCompiler.)))
      (qualifier policy-append)
      '(poo-slot-observation-auto-dag))

    ;; `epistemic-lifecycle` primary method: executes `cone-compile-spec` safely under `contract-and` guard!
    (.defmethod (engine-execute (e (prototype StructuralConeCompiler.)) ctx)
      (let ((dag (cone-compile-spec e ctx)))
        (make-lifecycle-result (.@ dag valid?) (.@ dag error-reason) dag (engine-diagnostics e ctx))))

    ;; Open 2-arg CLOS multi-dispatch `(StructuralConeCompiler., ServingRegimeBase.)`
    (.defmethod (engine-specialize (e (prototype StructuralConeCompiler.))
                                   (r (prototype EpistemicServingRegime.)))
      (list (cons 'engine (.@ e feature-name))
            (cons 'regime 'epistemic)
            (cons 'strategy 'zero-prompt-algebraic-mcone-parallel-fields)))

    (.defmethod (engine-specialize (e (prototype StructuralConeCompiler.))
                                   (r (prototype RecurrentBarrierServingRegime.)))
      (list (cons 'engine (.@ e feature-name))
            (cons 'regime 'recurrent-barrier)
            (cons 'strategy 'banked-gdn-8lane-mcone-with-causal-pcc)))

    ;; Compiler open generics
    (.defmethod (cone-route-lanes (c (prototype StructuralConeCompiler.)) field-count has-recurrent? max-lanes)
      (if (fx<= field-count 1)
        (values #t 1)
        (let* ((hw-cap  (if has-recurrent? (.@ c recurrent-lane-cap) (.@ c dense-lane-cap)))
               (eff-cap (if (fx> max-lanes 0) (fxmin hw-cap max-lanes) hw-cap)))
          (values #f (fxmin field-count eff-cap)))))

    (.defmethod (cone-compile-spec (c (prototype JsonSchemaMconeCompiler.)) spec)
      (compile-json-schema->mcone-dag (:- spec :string)
                                      type-registry: (.@ c field-type-registry)))

    (.defmethod (cone-compile-spec (c (prototype PooReactiveSchemaCompiler.)) spec)
      ;; `spec` = `(cons poo-proto field-specs)`
      (compile-poo-prototype->mcone-dag (car spec) (cdr spec)))

    (.defmethod (cone-compile-spec (c (prototype NaturalStreamForkCompiler.)) spec)
      (let* ((t0       (%now-ms))
             (headings (detect-natural-stream-headings (:- spec :string))))
        (if (fx< (length headings) 2)
          (%make-failed-dag 'singleton-natural-stream t0)
          (let ((raw-specs
                  (let lp ((hs headings) (idx 0) (acc '()))
                    (if (null? hs)
                      (reverse acc)
                      (let* ((h   (:- (car hs) :string))
                             (hid (%key->hole-symbol h idx)))
                        (lp (cdr hs) (fx+ idx 1)
                            (cons (vector h hid JsonStringFieldType. "" '() idx) acc)))))))
            (%stratify-specs->compiled-dag raw-specs t0)))))

    (.defmethod (cone-assemble-output (c (prototype StructuralConeCompiler.)) dag hole-outputs)
      (assemble-schema-mcone-json (.@ dag fields) hole-outputs (.@ dag field-state-proto)))

    (.defmethod (cone-execute-request! (c (prototype StructuralConeCompiler.)) ctx)
      ;; `ctx` is an open POO object (`.o prog: ... tenc: ... raw-prompt: ... spec: ...`)
      (%run-compiler-request!
        c
        (.@ ctx prog) (.@ ctx tenc) (.@ ctx raw-prompt) (.@ ctx spec)
        (.@ ctx encode-fn) (.@ ctx decode-fn) (.@ ctx run-fallback-fn)
        (if (.slot? ctx 'max-gen-per-hole) (.@ ctx max-gen-per-hole) 48)
        (if (.slot? ctx 'boundary-check-fn) (.@ ctx boundary-check-fn) #f)
        (if (.slot? ctx 'max-cegar-rewinds) (.@ ctx max-cegar-rewinds) 2)
        (if (.slot? ctx 'max-lanes) (.@ ctx max-lanes) 0)
        (if (.slot? ctx 'eos-ids) (.@ ctx eos-ids) '())
        (if (.slot? ctx 'b1-bytes) (.@ ctx b1-bytes) 2380000000.0)
        (if (.slot? ctx 'serial-b1-ref-tps) (.@ ctx serial-b1-ref-tps) 50.0)
        (if (.slot? ctx 'gdn-pool-opt) (.@ ctx gdn-pool-opt) #f)))))
