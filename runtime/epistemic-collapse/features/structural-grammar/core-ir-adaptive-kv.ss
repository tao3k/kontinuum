;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir-adaptive-kv
;;;
;;; Adaptive KV-cache / repeated-content self-synthesizing grammar prototype
;;; (`SG-5`, `SG-8d`) and unidirectional `:gerbil-parser` -> `Runtime.Jepa` port
;;; (extracted from `core-ir.ss` to keep each module concise).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :std/encoding/json read-json write-json)
        (only-in :std/encoding/json/util json->alist)
        (only-in :std/list/walist WAList? walist)
        (only-in :clan/poo/object .def .o .mix force-object)
        (only-in :gerbil-parser/src/runtime/identity sha256-text)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/runtime/jepa/selective-discharge JepaGrammarSynthesizerPort.)
        "types.ss"
        "registry.ss"
        "grammar-compiler-frontend.ss")

(export
  kv-synth-grammar-admissible?
  kv-synth-execution-hard-force?
  kv-synth-prefix-invariant-field-admissible?
  AdaptiveKvGrammarSynthesizer.
  adaptive-kv-extract-json-object-snippet
  adaptive-kv-shared-prefix-len
  adaptive-kv-prompt-prefix-key
  adaptive-kv-grammar-observe-and-synthesize!
  adaptive-kv-grammar-observe-turn!
  adaptive-kv-grammar-lookup-for-prompt
  adaptive-kv-grammar-stats
  reset-adaptive-kv-grammar-bank!
  make-gerbil-parser-jepa-synthesizer-port
  GerbilParserJepaSynthesizerPort.)

;; `SG-5` (`kvSynthGrammarAdmissible`): two-hit amortized ROI admission strictly on
;; unschema'd requests (`explicit-schema? = #f`).
(def (kv-synth-grammar-admissible?
       (explicit-schema? : :boolean)
       (seen-count : :fixnum)
       (expected-saved-toks : :fixnum)
       (synthesis-cost-toks : :fixnum)) => :boolean
  (and (not explicit-schema?)
       (fx>= seen-count 2)
       (>= (* seen-count expected-saved-toks) synthesis-cost-toks)))

;; `SG-5` (`kvSynthExecutionHardForce`): auto-synthesized grammars NEVER hard-force (`#f`).
(def (kv-synth-execution-hard-force? (is-auto-synthesized? : :boolean)) => :boolean
  (not is-auto-synthesized?))

;; `SG-8d` (`kvSynthPrefixInvariantFieldAdmissible`): empirical prefix-invariant scalar `const`
;; strictly in soft-shadow (`hard-r1? = #f`) when absent from both variable turn suffixes.
(def (kv-synth-prefix-invariant-field-admissible?
       (val-eq-t1-t2? : :boolean)
       (is-scalar? : :boolean)
       (in-suffix-t1? : :boolean)
       (in-suffix-t2? : :boolean)
       (hard-r1? : :boolean)) => :boolean
  (and val-eq-t1-t2? is-scalar? (not in-suffix-t1?) (not in-suffix-t2?) (not hard-r1?)))

;; ============================================================================
;; Adaptive KV-Cache / Repeated-Content Self-Synthesizing Grammar Prototype (`SG-5`)
;; ============================================================================

(def +adaptive-kv-prompt-grammars+ (make-atomic-box (make-concurrent-table 64 equal? equal?-hash)))
(def +adaptive-kv-turn1-samples+   (make-atomic-box (make-concurrent-table 64 equal? equal?-hash)))
(def +adaptive-kv-max-entries+     64)
(def *adaptive-kv-synth-count*     (make-atomic-fxbox 0))
(def *adaptive-kv-lookup-count*    (make-atomic-fxbox 0))
(def *adaptive-kv-hit-count*       (make-atomic-fxbox 0))

(def (%kv-bank-tbl) (atomic-box-ref +adaptive-kv-prompt-grammars+))
(def (%kv-t1-tbl)   (atomic-box-ref +adaptive-kv-turn1-samples+))

(def (%short-digest (s : :string)) => :string
  (let* ((raw (sha256-text s))
         (n   (string-length raw))
         (off (if (and (fx>= n 7) (string=? (substring raw 0 7) "sha256:")) 7 0)))
    (substring raw off (fxmin n (fx+ off 16)))))

(def (%trim-ws (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0)) (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n)) (if (and (fx> j lo) (char-whitespace? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (substring s lo hi)))

(def (%strip-json-fence (s : :string)) => :string
  (let* ((t (%trim-ws s))
         (n (string-length t)))
    (if (and (fx>= n 6) (string=? (substring t 0 3) "```"))
      (let ((nl (let lp ((i 3))
                  (cond ((fx>= i n) -1)
                        ((char=? (string-ref t i) #\newline) i)
                        (else (lp (fx+ i 1)))))))
        (if (fx< nl 0)
          t
          (let* ((body (%trim-ws (substring t (fx+ nl 1) n)))
                 (bn   (string-length body)))
            (if (and (fx>= bn 3) (string=? (substring body (fx- bn 3) bn) "```"))
              (%trim-ws (substring body 0 (fx- bn 3)))
              body))))
      t)))

(def (%json-val-type-tag v) => :string
  (cond
    ((or (WAList? v) (hash-table? v)) "O")
    ((list? v)    "A")
    ((boolean? v) "B")
    ((number? v)  "N")
    ((string? v)  "S")
    (else         "X")))

(def (%extract-first-json-object (s : :string)) => :string
  (let ((n (string-length s)))
    (let find-start ((i 0))
      (cond
        ((fx>= i n) "")
        ((char=? (string-ref s i) #\{)
         (let scan ((j i) (depth 0) (in-q? #f) (esc? #f))
           (if (fx>= j n)
             ""
             (let ((c (string-ref s j)))
               (cond
                 (in-q?
                  (cond
                    (esc? (scan (fx+ j 1) depth #t #f))
                    ((char=? c #\\) (scan (fx+ j 1) depth #t #t))
                    ((char=? c #\") (scan (fx+ j 1) depth #f #f))
                    (else (scan (fx+ j 1) depth #t #f))))
                 ((char=? c #\") (scan (fx+ j 1) depth #t #f))
                 ((char=? c #\{) (scan (fx+ j 1) (fx+ depth 1) #f #f))
                 ((char=? c #\})
                  (let ((nd (fx- depth 1)))
                    (if (fx= nd 0)
                      (substring s i (fx+ j 1))
                      (scan (fx+ j 1) nd #f #f))))
                 (else (scan (fx+ j 1) depth #f #f)))))))
        (else (find-start (fx+ i 1)))))))

;; Pure-Scheme JSON object snippet & structural shape signature extractor.
(def (adaptive-kv-extract-json-object-snippet (raw-text : :string))
  (let ((len (string-length raw-text)))
    (if (or (fx< len 8) (fx> len 4096))
      (values #f #f)
      (let* ((clean (%extract-first-json-object (%strip-json-fence raw-text)))
             (cn    (string-length clean)))
        (if (fx< cn 8)
          (values #f #f)
          (with-catch
            (lambda (_e) (values #f #f))
            (lambda ()
              (let ((val (read-json (open-input-string clean))))
                (let ((al (cond ((WAList? val) (:- (json->alist val) :list))
                                ((hash-table? val) (hash->list val))
                                (else #f))))
                  (if (or (not (list? al)) (fx< (length al) 2))
                    (values #f #f)
                    (let ((out (open-output-string)))
                      (let lp ((xs al) (first? #t))
                        (if (null? xs)
                          (values clean (get-output-string out))
                          (let ((p (car xs)))
                            (if (not (and (pair? p) (string? (car p))))
                              (values #f #f)
                              (begin
                                (unless first? (write-char #\, out))
                                (display (car p) out)
                                (write-char #\: out)
                                (display (%json-val-type-tag (cdr p)) out)
                                (lp (cdr xs) #f)))))))))))))))))

(def (adaptive-kv-shared-prefix-len (prompt-ids : :list)) => :fixnum
  (let ((n (length prompt-ids)))
    (fxmin n (fxmax 4 (fxmin 16 (fxquotient (fx* n 2) 3))))))

(def (adaptive-kv-prompt-prefix-key (prompt-ids : :list)) => :string
  (let* ((take (adaptive-kv-shared-prefix-len prompt-ids))
         (out  (open-output-string)))
    (let lp ((xs prompt-ids) (i 0))
      (when (and (pair? xs) (fx< i take))
        (when (fx> i 0) (write-char #\, out))
        (display (car xs) out)
        (lp (cdr xs) (fx+ i 1))))
    (%short-digest (get-output-string out))))

(def (%kv-str-downcase (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%kv-str-contains-ci? (hay-lc : :string) (needle : :string)) => :boolean
  (let* ((nd (%kv-str-downcase needle))
         (hn (string-length hay-lc))
         (nn (string-length nd)))
    (if (or (fx<= nn 0) (fx> nn hn))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((let chk ((j 0))
             (or (fx>= j nn)
                 (and (char=? (string-ref hay-lc (fx+ i j)) (string-ref nd j))
                      (chk (fx+ j 1)))))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%kv-scalar->needle v) => :string
  (cond
    ((string? v)    v)
    ((number? v)    (number->string v))
    ((boolean? v)   (if v "true" "false"))
    ((eq? v #!void) "null")
    (else           "")))

(def (%kv-json-val->open-schema v)
  (cond
    ((or (WAList? v) (hash-table? v))
     (let* ((al   (if (WAList? v) (:- (json->alist v) :list) (hash->list v)))
            (keys (map car al))
            (prps (walist (map (lambda (p) (cons (car p) (%kv-json-val->open-schema (cdr p)))) al))))
       (walist (list (cons "type" "object") (cons "properties" prps) (cons "required" keys)))))
    ((boolean? v) (walist (list (cons "type" "boolean"))))
    ((number? v)  (walist (list (cons "type" "integer"))))
    ((string? v)  (walist (list (cons "type" "string"))))
    (else         (walist (list (cons "type" "null"))))))

(def (%kv-build-prefix-invariant-schema-json (al1 : :list) (al2 : :list)
                                             (sfx1-lc : :string) (sfx2-lc : :string)) => :string
  (let* ((keys (map car al2))
         (props
           (walist
             (map (lambda (p2)
                    (let* ((k    (:- (car p2) :string))
                           (v2   (cdr p2))
                           (p1   (assoc k al1))
                           (v1   (if p1 (cdr p1) #f))
                           (sc?  (or (string? v2) (number? v2) (boolean? v2)))
                           (eqv? (and p1 sc? (equal? v1 v2)))
                           (ndl  (if eqv? (%kv-scalar->needle v2) ""))
                           (in1? (and eqv? (fx> (string-length ndl) 0) (%kv-str-contains-ci? sfx1-lc ndl)))
                           (in2? (and eqv? (fx> (string-length ndl) 0) (%kv-str-contains-ci? sfx2-lc ndl))))
                      (cons k
                            (if (kv-synth-prefix-invariant-field-admissible? eqv? sc? in1? in2? #f)
                              (walist (list (cons "const" v2)))
                              (%kv-json-val->open-schema v2)))))
                  al2))))
    (:- (write-json 'string
          (walist (list (cons "type" "object")
                        (cons "properties" props)
                        (cons "required" keys))))
        :string)))

(def (adaptive-kv-grammar-observe-and-synthesize!
       (format-key : :string)
       (sample-json-str : :string)
       expected-saved-tokens: (expected-saved-tokens : :fixnum := 64)
       synthesis-cost-tokens: (synthesis-cost-tokens : :fixnum := 96)
       promote-hard?:         (promote-hard? : :boolean := #f)
       explicit-schema?:      (explicit-schema? : :boolean := #f)
       reg:                   (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let* ((gid (string->symbol (string-append "kv_synth_" (%short-digest format-key))))
         (hit (pin-turn-grammar-snapshot gid 0 reg)))
    (if (grammar-turn-snapshot? hit)
      (values #t gid hit)
      (let ((seen (record-grammar-format-observation! format-key reg)))
        (if (not (kv-synth-grammar-admissible? explicit-schema? seen expected-saved-tokens synthesis-cost-tokens))
          (values #f gid #f)
          (let-values (((ok? _r _e)
                        (compile-json-template-r1-grammar!
                          gid sample-json-str
                          mode: 'object
                          promote-hard?: (and promote-hard? (kv-synth-execution-hard-force? #t))
                          source-layer: 'evolution
                          reg: reg)))
            (let ((snap (and ok? (pin-turn-grammar-snapshot gid 0 reg))))
              (values (grammar-turn-snapshot? snap) gid snap))))))))

(def (%list-lcp-len (a : :list) (b : :list)) => :fixnum
  (let lp ((xs a) (ys b) (n 0 :- :fixnum)) => :fixnum
    (if (and (pair? xs) (pair? ys) (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum)))
      (lp (cdr xs) (cdr ys) (fx+ n 1))
      n)))

(def (%list-drop-n (xs : :list) (k : :fixnum)) => :list
  (:- (let lp ((cur xs) (i k))
        (if (or (fx<= i 0) (null? cur)) cur (lp (cdr cur) (fx- i 1))))
      :list))

(def (adaptive-kv-grammar-observe-turn!
       (prompt-ids : :list)
       (emitted-text : :string)
       (explicit-schema? : :boolean := #f)
       (suffix-text-opt #f)
       (decode-toks-opt #f)
       reg: (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (if (or explicit-schema? (null? prompt-ids))
    (values #f #f #f)
    (let-values (((clean-json shape-sig) (adaptive-kv-extract-json-object-snippet emitted-text)))
      (if (not (and (string? clean-json) (string? shape-sig)))
        (values #f #f #f)
        (let* ((pkey   (adaptive-kv-prompt-prefix-key prompt-ids))
               (fkey   (string-append pkey ":" shape-sig))
               (sfx-lc (if (string? suffix-text-opt) (%kv-str-downcase suffix-text-opt) ""))
               (cur-al (with-catch (lambda (_e) #f)
                         (lambda ()
                           (let ((v (read-json (open-input-string clean-json))))
                             (cond ((WAList? v) (:- (json->alist v) :list))
                                   ((hash-table? v) (hash->list v))
                                   (else #f))))))
               (t1-tbl (%kv-t1-tbl))
               (t1-rec (concurrent-table-ref t1-tbl fkey #f)))
          (when (and (not t1-rec) (list? cur-al))
            (when (fx>= (concurrent-table-size t1-tbl) +adaptive-kv-max-entries+)
              (set! t1-tbl (make-concurrent-table 64 equal? equal?-hash))
              (atomic-box-set! +adaptive-kv-turn1-samples+ t1-tbl))
            (concurrent-table-set! t1-tbl fkey (vector cur-al sfx-lc prompt-ids)))
          (let-values (((ok? _gid snap)
                        (if (and (vector? t1-rec) (list? cur-al)
                                 (or (procedure? decode-toks-opt)
                                     (and (string? suffix-text-opt) (fx> (string-length sfx-lc) 0))))
                          (let* ((gid (string->symbol (string-append "kv_synth_" (%short-digest fkey))))
                                 (hit (pin-turn-grammar-snapshot gid 0 reg)))
                            (if (grammar-turn-snapshot? hit)
                              (values #t gid hit)
                              (let ((seen (record-grammar-format-observation! fkey reg)))
                                (if (not (kv-synth-grammar-admissible? #f seen 64 96))
                                  (values #f gid #f)
                                  (let-values (((eff-s1 eff-s2)
                                                (if (and (procedure? decode-toks-opt)
                                                         (fx>= (vector-length t1-rec) 3)
                                                         (list? (vector-ref t1-rec 2)))
                                                  (let* ((p1  (:- (vector-ref t1-rec 2) :list))
                                                         (lcp (%list-lcp-len p1 prompt-ids))
                                                         (t1s (%list-drop-n p1 lcp))
                                                         (t2s (%list-drop-n prompt-ids lcp)))
                                                    (values
                                                      (if (pair? t1s) (%kv-str-downcase (:- (decode-toks-opt t1s) :string)) "")
                                                      (if (pair? t2s) (%kv-str-downcase (:- (decode-toks-opt t2s) :string)) "")))
                                                  (values (:- (vector-ref t1-rec 1) :string) sfx-lc))))
                                    (let ((sjson (%kv-build-prefix-invariant-schema-json
                                                   (:- (vector-ref t1-rec 0) :list) cur-al
                                                   eff-s1 eff-s2)))
                                      (let-values (((cok? _r _e)
                                                    (compile-json-schema-r1-grammar!
                                                      gid sjson
                                                      mode: 'object
                                                      promote-hard?: #f
                                                      source-layer: 'evolution
                                                      reg: reg)))
                                        (let ((sn (and cok? (pin-turn-grammar-snapshot gid 0 reg))))
                                          (values (grammar-turn-snapshot? sn) gid sn)))))))))
                          (adaptive-kv-grammar-observe-and-synthesize!
                            fkey clean-json
                            promote-hard?: #f
                            explicit-schema?: #f
                            reg: reg))))
            (when (and ok? (grammar-turn-snapshot? snap))
              (let ((tbl (%kv-bank-tbl)))
                (unless (concurrent-table-ref tbl pkey #f)
                  (when (fx>= (concurrent-table-size tbl) +adaptive-kv-max-entries+)
                    (set! tbl (make-concurrent-table 64 equal? equal?-hash))
                    (atomic-box-set! +adaptive-kv-prompt-grammars+ tbl))
                  (atomic-fxbox-fetch-add! *adaptive-kv-synth-count* 1 (memory-order relaxed)))
                (concurrent-table-set! tbl pkey snap)))
            (values (and ok? (grammar-turn-snapshot? snap)) pkey snap)))))))

(def (adaptive-kv-grammar-lookup-for-prompt (prompt-ids : :list))
  (let ((tbl (%kv-bank-tbl)))
    (if (or (null? prompt-ids) (fx= (concurrent-table-size tbl) 0))
      #f
      (begin
        (atomic-fxbox-fetch-add! *adaptive-kv-lookup-count* 1 (memory-order relaxed))
        (let* ((pkey (adaptive-kv-prompt-prefix-key prompt-ids))
               (hit  (concurrent-table-ref tbl pkey #f)))
          (when (grammar-turn-snapshot? hit)
            (atomic-fxbox-fetch-add! *adaptive-kv-hit-count* 1 (memory-order relaxed)))
          (and (grammar-turn-snapshot? hit) hit))))))

(def (adaptive-kv-grammar-stats)
  (list (cons 'synthesized (atomic-fxbox-ref *adaptive-kv-synth-count* (memory-order acquire)))
        (cons 'lookups     (atomic-fxbox-ref *adaptive-kv-lookup-count* (memory-order acquire)))
        (cons 'hits        (atomic-fxbox-ref *adaptive-kv-hit-count* (memory-order acquire)))
        (cons 'cached-keys (concurrent-table-size (%kv-bank-tbl)))))

(def (reset-adaptive-kv-grammar-bank!) => :void
  (atomic-box-set! +adaptive-kv-prompt-grammars+ (make-concurrent-table 64 equal? equal?-hash))
  (atomic-box-set! +adaptive-kv-turn1-samples+ (make-concurrent-table 64 equal? equal?-hash))
  (atomic-fxbox-set! *adaptive-kv-synth-count* 0 (memory-order release))
  (atomic-fxbox-set! *adaptive-kv-lookup-count* 0 (memory-order release))
  (atomic-fxbox-set! *adaptive-kv-hit-count* 0 (memory-order release))
  (void))

(.def (AdaptiveKvGrammarSynthesizer. self [AlgorithmEngineBase.])
  feature-name:        'adaptive-kv-cache-grammar-synthesizer
  implementation-name: 'roi-gated-gerbil-parser-self-synthesizing-grammar-prototype
  zero-ulp-exact?:     #t
  extract-json-shape:      adaptive-kv-extract-json-object-snippet
  shared-prefix-len:       adaptive-kv-shared-prefix-len
  prompt-prefix-key:       adaptive-kv-prompt-prefix-key
  observe-and-synthesize!: adaptive-kv-grammar-observe-and-synthesize!
  observe-turn!:           adaptive-kv-grammar-observe-turn!
  lookup-for-prompt:       adaptive-kv-grammar-lookup-for-prompt
  stats:                   adaptive-kv-grammar-stats
  reset-bank!:             reset-adaptive-kv-grammar-bank!
  roi-admissible?:         kv-synth-grammar-admissible?
  prefix-invariant-admissible?: kv-synth-prefix-invariant-field-admissible?)

(def (make-gerbil-parser-jepa-synthesizer-port
       (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let ((p (.mix (.o synthesizer-id: 'gerbil-parser-poo-lalr-synthesizer
                     extract-shape-fn: adaptive-kv-extract-json-object-snippet
                     observe-and-synthesize-fn:
                       (lambda (format-key clean-json)
                         (adaptive-kv-grammar-observe-and-synthesize!
                           format-key clean-json
                           promote-hard?: #f
                           explicit-schema?: #f
                           reg: reg))
                     hard-force-fn: kv-synth-execution-hard-force?)
                 JepaGrammarSynthesizerPort.)))
    (force-object p)
    p))

(def GerbilParserJepaSynthesizerPort.
  (make-gerbil-parser-jepa-synthesizer-port default-grammar-catalog-registry))
