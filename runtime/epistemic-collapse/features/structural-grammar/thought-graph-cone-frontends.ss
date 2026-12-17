;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Prompt POO + CLOS-MOP Algebraic Cone Frontends & Live Natural-Stream Fork
;;; (`runtime/epistemic-collapse/features/structural-grammar/thought-graph-cone-frontends.ss`).
;;;
;;; Extends `StructuralConeCompiler.` + `MconeSubgoalEngine.` (from
;;; `thought-graph-schema-mcone-compiler.ss`) purely through `:clan/poo/object`,
;;; `:clan/poo/mop`, `:clan/poo/object/slot-observation`, `:std/encoding/json`,
;;; and `:gerbil-parser/language-support/interface` — ZERO rigid `defstruct`s,
;;; ZERO prompt rewriting, ZERO Stage-1 LLM planning tax, ZERO extra model weights!
;;;
;;; Formal Grounding (`Lean Theorems 43-46` + `[RED-NEG 42..44]` + Quint 9/9 + 2000 sim):
;;;   1. `ToolCallMconeCompiler.`: compiles `W >= 2` parallel agent tool-call
;;;      manifests (with optional `"depends_on"` / `"x-depends-on"` causal edges)
;;;      into stratified `Temporal Causality` PCC `M-Cone` waves, rejecting cycles
;;;      fail-closed (`[RED-NEG 43]`) and assembling strict RFC-8259 JSON via
;;;      `:std/encoding/json` (`0` syntax DRAM bytes).
;;;   2. `Antlr4ProductMconeCompiler.`: consumes `:gerbil-parser/language-support/interface`
;;;      (`parse-antlr4-source` + `antlr4-source-parser-grammar-rules`) natively to
;;;      lower top-level product sequences (`root : lit_0 slot_1 lit_1 ... slot_W ;`)
;;;      into parallel `M-Cone` slots while assembling `H = 0` literal delimiters in CPU.
;;;   3. `StreamingNaturalForkCompiler.` + `ReactiveStreamForkObserver.`:
;;;      zero-prompt-injection parallelizer for UNCONSTRAINED natural prose (`K = 1`):
;;;        - Trigger A: detects when the user's OWN unmodified prompt enumerates
;;;          `W >= 2` numbered/bulleted sections/questions (`0 ms` LLM planning).
;;;        - Trigger B: monitors the model's OWN unmodified `B = 1` token stream on
;;;          newline boundaries (`< 0.01 ms`, Maxwell's Demon compliant) and forks
;;;          live into `W >= 2` GPU `is_tree = 2` cones the instant natural outline
;;;          items emerge, failing closed to bit-identical `B = 1` on single paragraphs!
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO `defstruct`,
;;; ZERO `server/` imports, ZERO `residency/` imports, ZERO `Any`.

(import :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :clan/poo/object .def .o .@ .ref .slot? object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :gerbil-parser/language-support/interface
                 parse-antlr4-source
                 antlr4-source-rules
                 antlr4-rule-name
                 antlr4-rule-kind
                 antlr4-source-parser-grammar-rules)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
                 mimo-discover-min-kv-cap
                 mimo-live-root-reuse-admissible?)
        "thought-graph-mcone-engine.ss"
        "thought-graph-schema-mcone-compiler.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s) :std/sync/atomic)

(export
  ;; Open POO Prototypes (ZERO `defstruct`!)
  ToolCallFieldType.
  Antlr4GrammarSlotType.
  NaturalProseSectionType.
  ReactiveStreamForkObserver.
  ToolCallMconeCompiler.
  Antlr4ProductMconeCompiler.
  StreamingNaturalForkCompiler.

  ;; Open CLOS-MOP Generics
  stream-fork-observe-text       stream-fork-observe-text$clos-generic
  extract-prompt-enumerated-items
  observe-natural-stream-fork-boundary
  execute-streaming-natural-fork! thought-graph-cone-frontends-fault-count reset-thought-graph-cone-frontends-fault-count!)
(def *thought-graph-cone-frontends-fault-count* (make-atomic-fxbox 0)) (def (thought-graph-cone-frontends-fault-count) => :fixnum (atomic-fxbox-ref *thought-graph-cone-frontends-fault-count* (memory-order acquire))) (def (reset-thought-graph-cone-frontends-fault-count!) => :void (atomic-fxbox-set! *thought-graph-cone-frontends-fault-count* 0 (memory-order release)) (void)) (def (%thought-graph-cone-frontends-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *thought-graph-cone-frontends-fault-count* 1 (memory-order relaxed)) #f)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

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

(def (%str-index-from (s : :string) (ch : :char) (start : :fixnum))
  (let ((n (string-length s)))
    (let lp ((i start))
      (cond ((fx>= i n) -1)
            ((char=? (string-ref s i) ch) i)
            (else (lp (fx+ i 1)))))))

(def (%first-nonempty-line (raw : :string) (max-chars : :fixnum := 220)) => :string
  (let* ((s (trim-ascii-str raw))
         (n (string-length s)))
    (if (fx= n 0)
      ""
      (let* ((nl (%str-index-from s #\newline 0))
             (cut (if (fx>= nl 0) (fxmin nl max-chars) (fxmin n max-chars))))
        (trim-ascii-str (substring s 0 cut))))))

;; Deterministic 60-bit FNV-1a digest for verifying bit-exact zero prompt mutation (Lean Thm 43).
(def (%prompt-fnv-digest (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0) (h 1469598103934665603))
      (if (fx>= i n)
        h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i))) 1099511628211)
                         #x0FFFFFFFFFFFFFFF))))))

;; ============================================================================
;; 1. Open Field-Type Prototype Extensions (CLOS-MOP `.defmethod`, ZERO `cond`)
;; ============================================================================

(.def (ToolCallFieldType. self [JsonStringFieldType.])
  type-name: 'tool-call)

(.def (Antlr4GrammarSlotType. self [JsonStringFieldType.])
  type-name: 'antlr4-slot)

(.def (NaturalProseSectionType. self [JsonStringFieldType.])
  type-name: 'natural-prose-section)

;; ============================================================================
;; 2. `ToolCallMconeCompiler.` (Parallel Agent Tool Calls + Acyclic Causal DAG)
;; ============================================================================

(.def (ToolCallMconeCompiler. self [StructuralConeCompiler. MconeSubgoalEngine.])
  feature-name:        'rfc0004-zero-prompt-tool-call-mcone-compiler
  implementation-name: 'poo-mop-parallel-tool-call-temporal-causality-mcone
  zero-ulp-exact?:     #t
  prompt-injected?:    #f
  plan-llm-tokens:     0
  plan-llm-ms:         0.0)

(def (%parse-dep-names obj) => :list
  (let ((xs (cond ((list? obj) obj) ((vector? obj) (vector->list obj)) (else '()))))
    (filter (lambda (x) (and (string? x) (fx> (string-length x) 0))) xs)))

(def (%compile-tool-call-manifest compiler spec)
  (let ((t0 (%now-ms)))
    (let* ((parsed (with-catch %thought-graph-cone-frontends-record-fault-false!
                               (lambda ()
                                 (if (string? spec)
                                   (read-json (open-input-string (:- spec :string)))
                                   spec))))
           (items  (cond
                     ((list? parsed) parsed)
                     ((vector? parsed) (vector->list parsed))
                     ((or (WAList? parsed) (hash-table? parsed))
                      (let ((ts (%alist-str-ref (%json-obj->alist parsed) "tools" #f)))
                        (cond ((list? ts) ts) ((vector? ts) (vector->list ts)) (else '()))))
                     (else '()))))
      (if (null? items)
        (make-failed-cone-dag 'empty-tool-manifest t0)
        (let* ((reg (.@ compiler field-type-registry))
               (raw-specs
                 (let lp ((xs items) (idx 0) (acc '()))
                   (if (null? xs)
                     (reverse acc)
                     (let* ((al   (%json-obj->alist (car xs)))
                            (nm   (%alist-str-ref al "name" ""))
                            (desc (%alist-str-ref al "description" ""))
                            (tstr (%alist-str-ref al "type" "string"))
                            (deps (append (%parse-dep-names (%alist-str-ref al "depends_on" '()))
                                          (%parse-dep-names (%alist-str-ref al "x-depends-on" '()))))
                            (ft   (if (and (string? tstr) (not (string=? tstr "string")))
                                    (resolve-schema-field-type tstr reg)
                                    ToolCallFieldType.)))
                       (if (not (and (string? nm) (fx> (string-length nm) 0)))
                         (lp (cdr xs) idx acc)
                         (lp (cdr xs) (fx+ idx 1)
                             (cons (vector nm (cone-key->hole-symbol nm idx) ft
                                           (if (string? desc) desc "") deps idx)
                                   acc))))))))
          (if (null? raw-specs)
            (make-failed-cone-dag 'no-named-tools t0)
            (stratify-cone-specs->dag raw-specs t0)))))))

(def (%assemble-tool-call-json dag hole-outputs)
  (let* ((fields (.@ dag fields))
         (st0    (.@ dag field-state-proto))
         (out-ht (make-hash-table-eq)))
    (for-each (lambda (ent) (when (pair? ent) (hash-put! out-ht (car ent) (cadr ent)))) hole-outputs)
    (let* ((%calls
             (map (lambda (f)
                    (let* ((nm  (.@ f key))
                           (hid (.@ f hole-id))
                           (ft  (.@ f field-type-proto))
                           (raw (or (hash-get out-ht hid) ""))
                           (val (schema-field-extract ft raw)))
                      (walist (list (cons "tool" nm)
                                    (cons "arguments" (walist (list (cons "value" val))))))))
                  fields))
           (%next-st
             (foldl (lambda (f acc)
                      (let* ((hid (.@ f hole-id))
                             (ft  (.@ f field-type-proto))
                             (raw (or (hash-get out-ht hid) "")))
                        (derive-prototype-with-lens acc hid (schema-field-extract ft raw))))
                    st0 fields))
           (json-str (write-json 'string %calls))
           (valid?   (with-catch %thought-graph-cone-frontends-record-fault-false!
                                 (lambda () (begin (read-json (open-input-string json-str)) #t)))))
      (values json-str %calls valid? %next-st))))

;; ============================================================================
;; 3. `Antlr4ProductMconeCompiler.` (Native `:gerbil-parser` Product Rules!)
;; ============================================================================

(.def (Antlr4ProductMconeCompiler. self [StructuralConeCompiler. MconeSubgoalEngine.])
  feature-name:        'rfc0004-zero-prompt-antlr4-product-mcone-compiler
  implementation-name: 'gerbil-parser-native-antlr4-product-mcone-compiler
  zero-ulp-exact?:     #t
  prompt-injected?:    #f
  plan-llm-tokens:     0
  plan-llm-ms:         0.0)

(def (%antlr4-lexer-bindings g4)
  (let lp ((rs (antlr4-source-rules g4)) (acc '()))
    (if (null? rs)
      (reverse acc)
      (let ((r (car rs)))
        (if (eq? (antlr4-rule-kind r) 'lexer)
          (let* ((nm (antlr4-rule-name r))
                 (tb (cond
                       ((or (string=? nm "STR") (string=? nm "STRING")) '(token str))
                       ((or (string=? nm "INT") (string=? nm "INTEGER")) '(token int))
                       ((or (string=? nm "NUM") (string=? nm "NUMBER")) '(token number))
                       (else '(token ident)))))
            (lp (cdr rs) (cons (cons nm tb) acc)))
          (lp (cdr rs) acc))))))

(def (%unwrap-alias expr)
  (if (and (pair? expr) (eq? (car expr) 'alias) (pair? (cdr expr)) (pair? (cddr expr)))
    (caddr expr)
    expr))

(def (%antlr4-slot-field-type slot-sym rule-ht)
  (let ((body (hash-get rule-ht slot-sym)))
    (cond
      ((and (pair? body) (eq? (car body) 'token) (pair? (cdr body)))
       (let ((tk (cadr body)))
         (cond ((eq? tk 'int) JsonIntegerFieldType.)
               ((eq? tk 'number) JsonNumberFieldType.)
               (else Antlr4GrammarSlotType.))))
      (else Antlr4GrammarSlotType.))))

(def (%compile-antlr4-product-grammar g4-src)
  (let ((t0 (%now-ms)))
    (let ((parsed (with-catch %thought-graph-cone-frontends-record-fault-false!
                              (lambda ()
                                (let* ((g4    (parse-antlr4-source "ProductGrammar" "v1" "live" (:- g4-src :string)))
                                       (binds (%antlr4-lexer-bindings g4))
                                       (rules (antlr4-source-parser-grammar-rules g4 binds)))
                                  (cons g4 rules))))))
      (if (or (not parsed) (null? (cdr parsed)))
        (make-failed-cone-dag 'antlr4-parse-failed t0)
        (let* ((rules   (cdr parsed))
               (rule-ht (let ((ht (make-hash-table-eq)))
                          (for-each (lambda (r)
                                      (when (and (pair? r) (symbol? (car r)) (pair? (cdr r)))
                                        (hash-put! ht (car r) (%unwrap-alias (cadr r)))))
                                    rules)
                          ht))
               (entry   (car rules))
               (ebody   (%unwrap-alias (cadr entry))))
          (if (not (and (pair? ebody) (eq? (car ebody) 'sequence)))
            (make-failed-cone-dag 'antlr4-entry-not-product-sequence t0)
            (let lp ((items (cdr ebody)) (idx 0) (skel '()) (specs '()) (seen (make-hash-table-eq)))
              (if (null? items)
                (let ((rev-specs (reverse specs))
                      (%rev-skel (reverse skel)))
                  (if (fx< (length rev-specs) 2)
                    (make-failed-cone-dag 'antlr4-fewer-than-two-product-slots t0)
                    (let ((base-dag (stratify-cone-specs->dag rev-specs t0)))
                      (if (not (.@ base-dag valid?))
                        base-dag
                        (.o (:: self [base-dag])
                            skeleton-items: %rev-skel
                            syntax-literal-count:
                              (length (filter (lambda (x) (eq? (car x) 'lit)) %rev-skel)))))))
                (let ((it (car items)))
                  (cond
                    ((and (pair? it) (eq? (car it) 'literal) (pair? (cdr it)))
                     (let ((ls (if (symbol? (cadr it)) (symbol->string (cadr it)) (:- (cadr it) :string))))
                       (lp (cdr items) idx (cons (cons 'lit ls) skel) specs seen)))
                    ((and (pair? it) (eq? (car it) 'reference) (pair? (cdr it)) (symbol? (cadr it)))
                     (let* ((sym (:- (cadr it) :symbol))
                            (k0  (symbol->string sym))
                            (key (if (hash-get seen sym)
                                   (string-append k0 "_" (number->string idx))
                                   k0))
                            (hid (cone-key->hole-symbol key idx))
                            (ft  (%antlr4-slot-field-type sym rule-ht)))
                       (hash-put! seen sym #t)
                       (lp (cdr items) (fx+ idx 1)
                           (cons (cons 'slot hid) skel)
                           (cons (vector key hid ft "" '() idx) specs)
                           seen)))
                    (else
                     (make-failed-cone-dag 'antlr4-unsupported-non-product-item t0))))))))))))

(def (%assemble-antlr4-product dag hole-outputs)
  (let* ((fields (.@ dag fields))
         (st0    (.@ dag field-state-proto))
         (skel   (if (.slot? dag 'skeleton-items) (.@ dag skeleton-items) '()))
         (out-ht (make-hash-table-eq))
         (val-ht (make-hash-table-eq)))
    (for-each (lambda (ent) (when (pair? ent) (hash-put! out-ht (car ent) (cadr ent)))) hole-outputs)
    (let* ((%next-st
             (foldl (lambda (f acc)
                      (let* ((hid (.@ f hole-id))
                             (ft  (.@ f field-type-proto))
                             (raw (or (hash-get out-ht hid) ""))
                             (val (schema-field-extract ft raw)))
                        (hash-put! val-ht hid val)
                        (derive-prototype-with-lens acc hid val)))
                    st0 fields))
           (os (open-output-string)))
      (for-each
        (lambda (it)
          (cond
            ((eq? (car it) 'lit)
             (display (cdr it) os)
             (display " " os))
            ((eq? (car it) 'slot)
             (let ((v (or (hash-get val-ht (cdr it)) "")))
               (if (string? v)
                 (display (write-json 'string v) os)
                 (display v os))
               (display "\n" os)))))
        skel)
      (let* ((txt (trim-ascii-str (get-output-string os)))
             (ok? (and (fx> (string-length txt) 0)
                       (fx= (hash-length val-ht) (length fields)))))
        (values txt (hash->list val-ht) ok? %next-st)))))

;; ============================================================================
;; 4. Live Zero-Prompt Natural-Prose Streaming Fork (`Lean Theorem 43`)
;; ============================================================================

(def (%strip-heading-prefix (line : :string))
  (let ((ln (string-length line)))
    (cond
      ;; Markdown heading: `## Title` / `### Title`
      ((and (fx>= ln 3) (char=? (string-ref line 0) #\#))
       (let s ((k 0))
         (if (and (fx< k ln) (or (char=? (string-ref line k) #\#) (char=? (string-ref line k) #\space)))
           (s (fx+ k 1))
           (trim-ascii-str (substring line k ln)))))
      ;; Bullet item: `- Topic` or `* Topic`
      ((and (fx>= ln 4)
            (or (char=? (string-ref line 0) #\-) (char=? (string-ref line 0) #\*))
            (char=? (string-ref line 1) #\space))
       (trim-ascii-str (substring line 2 ln)))
      ;; Numbered item: `1. Topic` or `1) Topic`
      ((and (fx>= ln 4)
            (let d ((k 0))
              (and (fx< k ln)
                   (let ((c (string-ref line k)))
                     (cond
                       ((and (fx>= (char->integer c) 48) (fx<= (char->integer c) 57)) (d (fx+ k 1)))
                       ((and (fx> k 0) (or (char=? c #\.) (char=? c #\)))
                             (fx< (fx+ k 1) ln) (char=? (string-ref line (fx+ k 1)) #\space)) #t)
                       (else #f))))))
       (let d ((k 0))
         (let ((c (string-ref line k)))
           (if (or (char=? c #\.) (char=? c #\)))
             (trim-ascii-str (substring line (fx+ k 1) ln))
             (d (fx+ k 1))))))
      (else #f))))

(def (%strip-md-bold (s : :string)) => :string
  (let* ((t (trim-ascii-str s))
         (n (string-length t)))
    (if (and (fx>= n 4) (string=? (substring t 0 2) "**"))
      (let lp ((i 2))
        (cond
          ((fx>= (fx+ i 1) n) t)
          ((and (char=? (string-ref t i) #\*) (char=? (string-ref t (fx+ i 1)) #\*))
           (trim-ascii-str (substring t 2 i)))
          (else (lp (fx+ i 1)))))
      t)))

;; Fallback for single-line ascending enumerations (`1. A 2. B` or `1) A 2) B`).
(def (%extract-inline-numbered-items (s : :string) (max-items : :fixnum))
  (let* ((n (string-length s))
         (find-num
           (lambda (k from)
             (let* ((ds (number->string k)) (dl (string-length ds)))
               (let lp ((i from))
                 (if (fx> (fx+ i dl 1) n) -1
                   (let ((pc (if (fx= i 0) #\space (string-ref s (fx- i 1))))
                         (sep (string-ref s (fx+ i dl))))
                     (if (and (or (char=? pc #\space) (char=? pc #\tab) (char=? pc #\:) (char=? pc #\;) (char=? pc #\,))
                              (or (char=? sep #\.) (char=? sep #\)))
                              (fx< (fx+ i dl 1) n) (char=? (string-ref s (fx+ i dl 1)) #\space)
                              (string=? (substring s i (fx+ i dl)) ds))
                       i (lp (fx+ i 1))))))))))
    (let ((p1 (find-num 1 0)))
      (if (fx< p1 0) '()
        (let ((seen (make-hash-table)))
          (let lp ((k 1) (cur p1) (acc '()))
            (if (or (fx< cur 0) (fx>= (length acc) max-items))
              (if (fx>= (length acc) 2) (reverse acc) '())
              (let* ((bs  (fx+ cur (string-length (number->string k)) 2))
                     (nxt (find-num (fx+ k 1) bs))
                     (raw (trim-ascii-str (substring s (fxmin bs (if (fx>= nxt 0) nxt n)) (if (fx>= nxt 0) nxt n))))
                     (rl  (string-length raw))
                     (tr  (if (and (fx> rl 0) (let ((lc (string-ref raw (fx- rl 1)))) (or (char=? lc #\,) (char=? lc #\;))))
                            (trim-ascii-str (substring raw 0 (fx- rl 1))) raw))
                     (cln (%strip-md-bold tr)))
                (if (and (fx>= (string-length cln) 3) (fx<= (string-length cln) 120) (not (hash-get seen cln)))
                  (begin (hash-put! seen cln #t) (lp (fx+ k 1) nxt (cons cln acc)))
                  (lp (fx+ k 1) nxt acc))))))))))

;; Pure read-only extraction of explicit user-enumerated items from an unmodified prompt
;; (ZERO prompt rewriting!). Returns list of `>= 0` distinct item strings.
(def (extract-prompt-enumerated-items (raw-prompt : :string) (max-items : :fixnum := 16))
  (let* ((n (string-length raw-prompt))
         (seen (make-hash-table))
         (multi
           (let lp ((pos 0) (acc '()))
             (if (or (fx>= pos n) (fx>= (length acc) max-items))
               (reverse acc)
               (let* ((nl   (%str-index-from raw-prompt #\newline pos))
                      (eol  (if (fx>= nl 0) nl n))
                      (line (trim-ascii-str (substring raw-prompt pos eol)))
                      (hdg  (%strip-heading-prefix line)))
                 (if (and hdg (fx>= (string-length hdg) 3) (not (hash-get seen hdg)))
                   (let ((clean (%strip-md-bold hdg)))
                     (hash-put! seen hdg #t)
                     (lp (fx+ eol 1) (cons clean acc)))
                   (lp (fx+ eol 1) acc)))))))
    (if (fx>= (length multi) 2)
      multi
      (%extract-inline-numbered-items raw-prompt max-items))))

;; Observe a model's OWN naturally generated streaming prefix on newline boundaries (`< 0.01 ms`).
;; Returns an open POO observation object signaling `ready?: #t` ONLY when `W >= 2` distinct
;; outline headings exist AND either a blank-line body transition occurred OR `W >= min-headings`
;; concise outline lines have completed (`Lean Theorem 43`, fail-closed on single paragraphs!).
(def (observe-natural-stream-fork-boundary
       (stream-text : :string)
       min-headings: (min-headings : :fixnum := 2)
       max-headings: (max-headings : :fixnum := 16))
  (let* ((n (string-length stream-text))
         (seen (make-hash-table)))
    (let lp ((pos 0) (hdgs '()) (saw-blank-after? #f) (saw-body-repeat? #f))
      (if (fx>= pos n)
        (let* ((%hs    (reverse hdgs))
               (cnt    (length %hs))
               (%ready (and (fx>= cnt (fxmax 2 min-headings))
                            (or saw-blank-after? saw-body-repeat? (fx>= cnt 8)))))
          (.o (:: self [ReactiveConfigLensMixin.])
              ready?:           %ready
              heading-count:    cnt
              headings:         %hs
              saw-blank-after?: saw-blank-after?))
        (let* ((nl   (%str-index-from stream-text #\newline pos))
               (eol  (if (fx>= nl 0) nl n))
               (line (trim-ascii-str (substring stream-text pos eol)))
               (hdg  (and (fx< (length hdgs) max-headings) (%strip-heading-prefix line)))
               (cln  (and hdg (%strip-md-bold hdg))))
          (cond
            ((and cln (fx>= (string-length cln) 3) (fx<= (string-length cln) 120))
             (if (hash-get seen cln)
               (lp (fx+ eol 1) hdgs saw-blank-after? (or saw-body-repeat? (fx>= (length hdgs) (fxmax 2 min-headings))))
               (begin
                 (hash-put! seen cln #t)
                 (lp (fx+ eol 1) (cons cln hdgs) #f saw-body-repeat?))))
            ((and (fx= (string-length line) 0) (fx>= (length hdgs) (fxmax 2 min-headings)))
             (lp (fx+ eol 1) hdgs #t saw-body-repeat?))
            (else
             (lp (fx+ eol 1) hdgs saw-blank-after? saw-body-repeat?))))))))

(.def (ReactiveStreamForkObserver. self [ReactiveConfigLensMixin.])
  min-headings:     2
  max-headings:     16
  probe-max-tokens: 96)

(.def (StreamingNaturalForkCompiler. self [NaturalStreamForkCompiler. MconeSubgoalEngine.])
  feature-name:        'rfc0004-live-streaming-zero-prompt-natural-fork-compiler
  implementation-name: 'poo-mop-reactive-streaming-natural-prose-mcone-compiler
  zero-ulp-exact?:     #t
  prompt-injected?:    #f
  plan-llm-tokens:     0
  plan-llm-ms:         0.0
  stream-observer:     ReactiveStreamForkObserver.)

(.defgeneric stream-fork-observe-text (observer text))

(def (%headings->cone-dag headings t0)
  (if (fx< (length headings) 2)
    (make-failed-cone-dag 'singleton-natural-stream t0)
    (let ((raw-specs
            (let lp ((hs headings) (idx 0) (acc '()))
              (if (null? hs)
                (reverse acc)
                (let* ((h   (:- (car hs) :string))
                       (hid (cone-key->hole-symbol h idx)))
                  (lp (cdr hs) (fx+ idx 1)
                      (cons (vector h hid NaturalProseSectionType. "" '() idx) acc)))))))
      (stratify-cone-specs->dag raw-specs t0))))

(def (%assemble-natural-markdown dag hole-outputs (prefix-text : :string := ""))
  (let* ((fields (.@ dag fields))
         (st0    (.@ dag field-state-proto))
         (out-ht (make-hash-table-eq))
         (os     (open-output-string)))
    (for-each (lambda (ent) (when (pair? ent) (hash-put! out-ht (car ent) (cadr ent)))) hole-outputs)
    (when (fx> (string-length prefix-text) 0)
      (display prefix-text os)
      (unless (char=? (string-ref prefix-text (fx- (string-length prefix-text) 1)) #\newline)
        (newline os))
      (newline os))
    (let ((%next-st
            (foldl (lambda (f acc)
                     (let* ((title (.@ f key))
                            (hid   (.@ f hole-id))
                            (ft    (.@ f field-type-proto))
                            (raw   (or (hash-get out-ht hid) ""))
                            (body  (schema-field-extract ft raw)))
                       (display "## " os)
                       (display title os)
                       (newline os)
                       (display body os)
                       (display "\n\n" os)
                       (derive-prototype-with-lens acc hid body)))
                   st0 fields)))
      (let* ((md  (trim-ascii-str (get-output-string os)))
             (ok? (fx> (string-length md) 0)))
        (values md hole-outputs ok? %next-st)))))

;; Execute a LIVE `K = 1` unconstrained natural-prose turn with ZERO prompt rewriting!
;;   1. Verifies Constitutional CLOS-MOP `contract-and` guard (`prompt-injected? = #f`).
;;   2. Trigger A: checks unmodified `raw-prompt` for `W >= 2` user-enumerated items.
;;   3. Trigger B: otherwise streams unmodified `raw-prompt` at exact `B = 1` via
;;      `stream-probe-fn` `(raw-prompt max-probe observer-fn)` -> `(values forked? pfx-txt pfx-toks pfx-ms full-txt full-toks full-ms nan)`.
;;      If `W >= 2` natural headings emerge, forks LIVE into GPU `is_tree = 2` `M-Cone`
;;      sharing exact immutable prefix `raw-prompt ++ pfx-txt` (`Lean Theorem 43`);
;;      otherwise returns exact `B = 1` prose with `fallback-b1?: #t`!
(def (execute-streaming-natural-fork!
       prog tenc (raw-prompt : :string)
       encode-fn decode-fn stream-probe-fn
       compiler:            (compiler StreamingNaturalForkCompiler.)
       max-gen-per-hole:    (max-gen-per-hole : :fixnum := 48)
       max-lanes:           (max-lanes : :fixnum := 0)
       eos-ids:             (eos-ids '())
       b1-bytes:            (b1-bytes : :flonum := 2380000000.0)
       serial-b1-ref-tps:   (serial-b1-ref-tps : :flonum := 50.0)
       live-root-commit-fn: (live-root-commit-fn #f)
       pending-dirty-fn:    (pending-dirty-fn #f)
       gdn-pool-opt:        (gdn-pool-opt #f))
  (unless (engine-contract-admissible? compiler raw-prompt)
    (error "StreamingNaturalForkCompiler constitutional contract violation" (.@ compiler feature-name)))
  (let* ((d-before (%prompt-fnv-digest raw-prompt))
         (t0       (%now-ms))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (b1-gb    (fl/ b1-bytes 1000000000.0))
         (obs      (.@ compiler stream-observer))
         (p-items  (extract-prompt-enumerated-items raw-prompt (.@ obs max-headings))))
    (if (fx>= (length p-items) (.@ obs min-headings))
      ;; Trigger A: User's OWN unmodified prompt enumerated `W >= 2` topics -> `0 ms` LLM planning!
      (let* ((dag (cone-compile-spec compiler p-items)))
        (let-values (((fb? eff-w) (cone-route-lanes compiler (length p-items) has-rec? max-lanes)))
          (if (or (not (.@ dag valid?)) fb?)
            (let-values (((_fk _pt _pn _pm ftxt ftoks fms fnan)
                          (stream-probe-fn raw-prompt 0 (lambda (_txt) #f))))
              (let ((tps (fl/ (fl* (exact->inexact ftoks) 1000.0) (flmax 0.01 fms))))
                (.o (:: self [ConeExecReportBase.])
                    fallback-b1?: #t trigger-kind: 'b1-fallback
                    prompt-digest-preserved?: (= d-before (%prompt-fnv-digest raw-prompt))
                    compile-cpu-ms: (.@ dag compile-cpu-ms)
                    schema-field-count: (length p-items) eff-lanes: 1 wave-count: 0
                    mcone-elapsed-ms: fms mcone-decode-ms: fms mcone-tokens: ftoks
                    eff-tok-s: tps bpat-gb: b1-gb bpat-reduction-x: 1.0
                    maxwell-net-gain?: #f output-valid?: (fx> (string-length ftxt) 0)
                    nan-count: fnan assembled-output: ftxt)))
            (let* ((fields (.@ dag fields))
                   (pfx    (encode-fn raw-prompt))
                   (stems  (map (lambda (f) (cons (:- (.@ f hole-id) :symbol)
                                                  (encode-fn (:- (.@ f stem-text) :string))))
                                fields))
                   (rep    (execute-mcone-single-request!
                             prog tenc pfx stems decode-fn
                             encode-text-fn: encode-fn
                             initial-source: (.@ dag thought-ast-src)
                             meta-holes: (.@ dag meta-holes)
                             max-gen-per-hole: max-gen-per-hole
                             max-lanes: eff-w eos-ids: eos-ids b1-bytes: b1-bytes
                             gdn-pool-opt: gdn-pool-opt
                             engine: compiler)))
              (let-values (((md vals ok? next-st)
                            (cone-assemble-output compiler dag (thought-mcone-report-hole-outputs rep))))
                (let* ((mc-ms  (thought-mcone-report-elapsed-ms rep))
                       (mc-dms (thought-mcone-report-decode-ms rep))
                       (mc-tk  (thought-mcone-report-total-tokens rep))
                       (tot-ms (flmax 0.01 (fl+ (.@ dag compile-cpu-ms) mc-ms)))
                       (tps    (fl/ (fl* (exact->inexact mc-tk) 1000.0) tot-ms))
                       (bpat   (thought-mcone-report-bpat-gb rep))
                       (bpat-x (thought-mcone-report-bpat-reduction-x rep)))
                  (.o (:: self [ConeExecReportBase.])
                      fallback-b1?: #f trigger-kind: 'prompt-enumerated
                      prompt-digest-preserved?: (= d-before (%prompt-fnv-digest raw-prompt))
                      compile-cpu-ms: (.@ dag compile-cpu-ms)
                      schema-field-count: (length fields) eff-lanes: eff-w
                      wave-count: (thought-mcone-report-waves-executed rep)
                      mcone-elapsed-ms: mc-ms mcone-decode-ms: mc-dms mcone-tokens: mc-tk
                      eff-tok-s: tps bpat-gb: bpat bpat-reduction-x: bpat-x
                      maxwell-net-gain?: (and (fx> mc-tk 0) (fl> tps serial-b1-ref-tps))
                      output-valid?: ok? nan-count: (thought-mcone-report-nan-count rep)
                      assembled-output: md field-values: vals field-state-proto: next-st
                      live-report: rep)))))))
      ;; Trigger B: Stream unmodified `raw-prompt` at exact `B = 1`; fork LIVE if natural outline emerges!
      (let ((fork-obs #f))
        (let-values (((forked? pfx-txt pfx-toks pfx-ms full-txt full-toks full-ms nan-c)
                      (stream-probe-fn
                        raw-prompt
                        (.@ obs probe-max-tokens)
                        (lambda (cur-txt)
                          (let ((o (stream-fork-observe-text obs cur-txt)))
                            (if (.@ o ready?) (begin (set! fork-obs o) #t) #f))))))
          (if (or (not forked?) (not fork-obs))
            ;; Single-paragraph natural prose -> 100% untouched exact `B = 1`!
            (let ((tps (fl/ (fl* (exact->inexact full-toks) 1000.0) (flmax 0.01 full-ms))))
              (.o (:: self [ConeExecReportBase.])
                  fallback-b1?: #t trigger-kind: 'singleton-b1-preserved
                  prompt-digest-preserved?: (= d-before (%prompt-fnv-digest raw-prompt))
                  compile-cpu-ms: 0.0 schema-field-count: 0 eff-lanes: 1 wave-count: 0
                  mcone-elapsed-ms: full-ms mcone-decode-ms: full-ms mcone-tokens: full-toks
                  eff-tok-s: tps bpat-gb: b1-gb bpat-reduction-x: 1.0
                  maxwell-net-gain?: #f output-valid?: (fx> (string-length full-txt) 0)
                  nan-count: nan-c assembled-output: full-txt))
            ;; Live Mid-Stream Fork! Reuse ALREADY-MATERIALIZED GPU KV/GDN root state (`0` re-prefill,
            ;; Lean Theorem 47) whenever `live-root-commit-fn` passes fail-closed gate, else fall back cleanly!
            (let* ((hdgs    (.@ fork-obs headings))
                   (dag     (cone-compile-spec compiler hdgs))
                   (dirty?  (and (procedure? pending-dirty-fn) (pending-dirty-fn) #t)))
              (let-values (((_fb? eff-w) (cone-route-lanes compiler (length hdgs) has-rec? max-lanes)))
                (let* ((fields (.@ dag fields))
                       (stems  (map (lambda (f) (cons (:- (.@ f hole-id) :symbol)
                                                      (encode-fn (:- (.@ f stem-text) :string))))
                                    fields))
                       (max-st (foldl (lambda (pr m) (fxmax m (length (cdr pr)))) 1 stems)))
                  (let-values (((live-pos f-nan)
                                (if (and (procedure? live-root-commit-fn) (not dirty?))
                                  (live-root-commit-fn)
                                  (values #f 0))))
                    (let* ((can-reuse? (and (fixnum? live-pos) (fx= f-nan 0)
                                            (mimo-live-root-reuse-admissible?
                                              (:- (gpu-prog-pos prog) :fixnum)
                                              (:- live-pos :fixnum)
                                              dirty? has-rec? eff-w
                                              (fx+ max-st max-gen-per-hole)
                                              (mimo-discover-min-kv-cap prog)
                                              gdn-banked?: has-rec?)))
                           (pfx        (if can-reuse?
                                         '()
                                         (encode-fn (string-append raw-prompt "\n\n" pfx-txt "\n"))))
                           (reused-b   (make-atomic-box #f))
                           (repref-b   (make-atomic-box (length pfx)))
                           (rep        (execute-mcone-single-request!
                                         prog tenc pfx stems decode-fn
                                         encode-text-fn: encode-fn
                                         initial-source: (.@ dag thought-ast-src)
                                         meta-holes: (.@ dag meta-holes)
                                         max-gen-per-hole: max-gen-per-hole
                                         max-lanes: eff-w eos-ids: eos-ids b1-bytes: b1-bytes
                                         reuse-live-prefix-pos: (and can-reuse? live-pos)
                                         pending-dirty?: dirty?
                                         on-prefix-plan: (lambda (u? rp _ep)
                                                           (atomic-box-set! reused-b u?)
                                                           (atomic-box-set! repref-b rp))
                                         gdn-pool-opt: gdn-pool-opt
                                         engine: compiler)))
                      (let-values (((md vals ok? next-st)
                                    (%assemble-natural-markdown dag (thought-mcone-report-hole-outputs rep) pfx-txt)))
                        (let* ((mc-ms   (thought-mcone-report-elapsed-ms rep))
                               (mc-dms  (thought-mcone-report-decode-ms rep))
                               (mc-tk   (thought-mcone-report-total-tokens rep))
                               (tot-tk  (fx+ pfx-toks mc-tk))
                               (tot-ms  (flmax 0.01 (fl+ pfx-ms (fl+ (.@ dag compile-cpu-ms) mc-ms))))
                               (tps     (fl/ (fl* (exact->inexact tot-tk) 1000.0) tot-ms))
                               (bpat-w  (fl/ (fl+ (fl* b1-gb (exact->inexact pfx-toks))
                                                  (fl* (thought-mcone-report-bpat-gb rep) (exact->inexact mc-tk)))
                                             (exact->inexact (fxmax 1 tot-tk))))
                               (bpat-x  (fl/ b1-gb (flmax 0.001 bpat-w))))
                          (.o (:: self [ConeExecReportBase.])
                              fallback-b1?: #f trigger-kind: 'mid-stream-natural-fork
                              prompt-digest-preserved?: (= d-before (%prompt-fnv-digest raw-prompt))
                              reused-live-root?: (atomic-box-ref reused-b)
                              re-prefill-tokens: (atomic-box-ref repref-b)
                              compile-cpu-ms: (.@ dag compile-cpu-ms)
                              schema-field-count: (length fields) eff-lanes: eff-w
                              wave-count: (thought-mcone-report-waves-executed rep)
                              mcone-elapsed-ms: tot-ms mcone-decode-ms: (fl+ pfx-ms mc-dms)
                              mcone-tokens: tot-tk eff-tok-s: tps
                              bpat-gb: bpat-w bpat-reduction-x: bpat-x
                              maxwell-net-gain?: (and (fx> tot-tk 0) (fl> tps serial-b1-ref-tps))
                              output-valid?: ok? nan-count: (fx+ nan-c (fx+ f-nan (thought-mcone-report-nan-count rep)))
                              assembled-output: md field-values: vals field-state-proto: next-st
                              live-report: rep))))))))))))))

;; ============================================================================
;; 5. CLOS-MOP Method Registration (Wrapped in `without-observation`!)
;; ============================================================================

(without-observation
  (lambda ()
    ;; Field-type stems & extractors
    (.defmethod (schema-field-stem (ft (prototype ToolCallFieldType.)) key desc)
      (string-append "\nTool `" key "`"
                     (if (fx> (string-length desc) 0) (string-append " (" desc ")") "")
                     " argument: "))

    (.defmethod (schema-field-extract (ft (prototype ToolCallFieldType.)) raw-text)
      (%first-nonempty-line raw-text 180))

    (.defmethod (schema-field-stem (ft (prototype Antlr4GrammarSlotType.)) key _desc)
      (string-append "\n" key ": "))

    (.defmethod (schema-field-extract (ft (prototype Antlr4GrammarSlotType.)) raw-text)
      (%first-nonempty-line raw-text 180))

    (.defmethod (schema-field-stem (ft (prototype NaturalProseSectionType.)) key _desc)
      (string-append "\n## " key "\n"))

    (.defmethod (schema-field-extract (ft (prototype NaturalProseSectionType.)) raw-text)
      (trim-ascii-str raw-text))

    ;; Stream observer open generic
    (.defmethod (stream-fork-observe-text (obs (prototype ReactiveStreamForkObserver.)) text)
      (observe-natural-stream-fork-boundary
        (:- text :string)
        min-headings: (.@ obs min-headings)
        max-headings: (.@ obs max-headings)))

    ;; Compiler open generics (`cone-compile-spec`, `cone-assemble-output`)
    (.defmethod (cone-compile-spec (c (prototype ToolCallMconeCompiler.)) spec)
      (%compile-tool-call-manifest c spec))

    (.defmethod (cone-assemble-output (c (prototype ToolCallMconeCompiler.)) dag hole-outputs)
      (%assemble-tool-call-json dag hole-outputs))

    (.defmethod (cone-compile-spec (c (prototype Antlr4ProductMconeCompiler.)) spec)
      (%compile-antlr4-product-grammar spec))

    (.defmethod (cone-assemble-output (c (prototype Antlr4ProductMconeCompiler.)) dag hole-outputs)
      (%assemble-antlr4-product dag hole-outputs))

    (.defmethod (cone-compile-spec (c (prototype StreamingNaturalForkCompiler.)) spec)
      (let ((t0 (%now-ms)))
        (cond
          ((list? spec) (%headings->cone-dag spec t0))
          ((string? spec)
           (let ((items (extract-prompt-enumerated-items (:- spec :string) (.@ (.@ c stream-observer) max-headings))))
             (if (fx>= (length items) 2)
               (%headings->cone-dag items t0)
               (%headings->cone-dag (detect-natural-stream-headings (:- spec :string)) t0))))
          (else (make-failed-cone-dag 'invalid-natural-fork-spec t0)))))

    (.defmethod (cone-assemble-output (c (prototype StreamingNaturalForkCompiler.)) dag hole-outputs)
      (%assemble-natural-markdown dag hole-outputs ""))

    ;; `Std.Contracts` CLOS-MOP capabilities (`policy-append`)
    (.defmethod (engine-capabilities (e (prototype ToolCallMconeCompiler.)))
      (qualifier policy-append)
      '(zero-prompt-parallel-tool-call-mcone))

    (.defmethod (engine-capabilities (e (prototype Antlr4ProductMconeCompiler.)))
      (qualifier policy-append)
      '(gerbil-parser-antlr4-product-mcone))

    (.defmethod (engine-capabilities (e (prototype StreamingNaturalForkCompiler.)))
      (qualifier policy-append)
      '(live-streaming-zero-prompt-natural-prose-fork))))
