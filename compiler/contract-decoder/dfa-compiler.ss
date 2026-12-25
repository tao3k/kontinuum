;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Byte-Level Regular Expression & JSON Schema -> C11 `kont_dfa_t` Compiler
;;; for `compiler/contract-decoder` and `kontinuum-serve` (Foundation A, RFC 0002).
;;;
;;; Compiles standard OpenAI `response_format` contracts:
;;;   - `{"type": "text"}`         -> unconstrained (#f)
;;;   - `{"type": "json_object"}`  -> RFC 8259 bounded-depth JSON Object Byte DFA
;;;   - `{"type": "json_schema", "json_schema": {"name": ..., "schema": ...}}`
;;;                                -> exact JSON Schema Byte DFA
;;;   - `{"type": "regex", "pattern": "..."}`
;;;                                -> exact Byte-Level Regex DFA
;;;
;;; Pipeline:
;;;   Schema/Regex -> Byte-Range Regex AST -> Thompson NFA ->
;;;   Byte Equivalence Classes -> Subset Construction -> Reverse-BFS Liveness
;;;   Pruning (dead-state free) -> C11 `kont_dfa_t*` with lazy per-state 152k
;;;   BPE vocabulary bitset masks.

(import :tao3k/kontinuum/std/algorithms/byte-dfa
        :tao3k/kontinuum/compiler/contract-decoder/regex-ast)

(export (struct-out response-format-spec)
        canonical-json-string
        make-json-lines-rf-spec
        parse-response-format
        parse-regex-string
        json-schema->regex
        compile-regex->c-dfa
        compile-response-format->c-dfa)

(def %max-dfa-states 4096)

;;; Immutable parsed OpenAI `response_format` specification.
(defstruct response-format-spec
  ((kind    : :symbol)   ; 'json-object | 'json-schema | 'regex
   (key     : :string)   ; canonical deterministic key (MergeKey & DFA cache)
   payload)              ; schema hash-table, regex string, or #f
  final: #t)

;;; -------------------------------------------------------------------------
;;; JSON Schema -> Byte-Range Regex AST Compiler (RFC 8259 Compliant)
;;; -------------------------------------------------------------------------

(def %re-ws (re-star (re-ranges '((9 . 10) (13 . 13) (32 . 32)))))

;; RFC 8259 JSON string character: printable ASCII (except " and \), valid escape,
;; or valid multi-byte UTF-8 sequence (2-, 3-, or 4-byte).
(def %re-utf8-cont (re-ranges '((#x80 . #xBF))))
(def %re-hex-digit (re-ranges '((48 . 57) (65 . 70) (97 . 102))))
(def %re-json-escape
  (re-seq (re-byte 92)
          (re-alt (re-ranges '((34 . 34) (47 . 47) (92 . 92) (98 . 98)
                               (102 . 102) (110 . 110) (114 . 114) (116 . 116)))
                  (re-seq (re-byte 117) %re-hex-digit %re-hex-digit %re-hex-digit %re-hex-digit))))

(def %re-json-str-char
  (re-alt (re-ranges '((32 . 33) (35 . 91) (93 . 126)))
          %re-json-escape
          (re-seq (re-ranges '((#xC2 . #xDF))) %re-utf8-cont)
          (re-seq (re-ranges '((#xE0 . #xEF))) %re-utf8-cont %re-utf8-cont)
          (re-seq (re-ranges '((#xF0 . #xF4))) %re-utf8-cont %re-utf8-cont %re-utf8-cont)))

(def %re-json-string
  (re-seq (re-byte 34) (re-star %re-json-str-char) (re-byte 34)))

(def (re-json-integer)
  (let ((d09 (re-ranges '((48 . 57))))
        (d19 (re-ranges '((49 . 57)))))
    (re-seq (re-opt (re-byte 45))
            (re-alt (re-byte 48) (re-seq d19 (re-star d09))))))

(def (re-json-number)
  (let ((d09 (re-ranges '((48 . 57)))))
    (re-seq (re-json-integer)
            (re-opt (re-seq (re-byte 46) (re-plus d09)))
            (re-opt (re-seq (re-ranges '((69 . 69) (101 . 101)))
                            (re-opt (re-ranges '((43 . 43) (45 . 45))))
                            (re-plus d09))))))

(def (re-json-boolean)
  (re-alt (re-literal "true") (re-literal "false")))

(def (re-json-null)
  (re-literal "null"))

(def (re-json-primitive)
  (re-alt %re-json-string (re-json-number) (re-json-boolean) (re-json-null)))

(def (re-json-any-array (elem-re : :list))
  (re-seq (re-byte 91) %re-ws
          (re-opt (re-seq elem-re
                          (re-star (re-seq %re-ws (re-byte 44) %re-ws elem-re))))
          %re-ws (re-byte 93)))

(def (re-json-any-object (val-re : :list))
  (let ((pair-re (re-seq %re-json-string %re-ws (re-byte 58) %re-ws val-re)))
    (re-seq (re-byte 123) %re-ws
            (re-opt (re-seq pair-re
                            (re-star (re-seq %re-ws (re-byte 44) %re-ws pair-re))))
            %re-ws (re-byte 125))))

;;; Bounded-depth RFC 8259 JSON Object grammar (supports nested objects & arrays).
(def (re-json-object-grammar (depth : :fixnum := 2))
  (def (val-at (d : :fixnum))
    (if (fx<= d 0)
      (re-json-primitive)
      (let ((sub (val-at (fx- d 1))))
        (re-alt (re-json-primitive)
                (re-json-any-array sub)
                (re-json-any-object sub)))))
  (re-json-any-object (val-at (fxmax 0 (fx- depth 1)))))

;;; Strict single-line RFC 8259 JSONL (NDJSON) grammar: one or more single-line
;;; JSON objects separated by `\n` (no embedded newlines inside an object).
(def (re-json-lines-grammar)
  (let* ((inline-ws (re-star (re-byte 32)))
         (prim (re-json-primitive))
         (pair-re (re-seq %re-json-string inline-ws (re-byte 58) inline-ws prim))
         (line-obj (re-seq (re-byte 123) inline-ws
                           (re-opt (re-seq pair-re
                                           (re-star (re-seq inline-ws (re-byte 44) inline-ws pair-re))))
                           inline-ws (re-byte 125))))
    (re-seq line-obj
            (re-star (re-seq (re-byte 10) line-obj))
            (re-opt (re-byte 10)))))

(def (make-json-lines-rf-spec)
  => response-format-spec
  (make-response-format-spec 'json-lines "json_lines:v1" #f))

(def (resolve-json-ref root (ref-str : :string))
  (if (and (hash-table? root) (string? ref-str))
    (let* ((pfx1 "#/$defs/")
           (pfx2 "#/definitions/")
           (l1 (string-length pfx1))
           (l2 (string-length pfx2))
           (rn (string-length ref-str)))
      (cond
       ((and (fx> rn l1) (string-prefix? pfx1 ref-str))
        (let ((defs (%hget root "$defs")))
          (and (hash-table? defs) (%hget defs (substring ref-str l1 rn)))))
       ((and (fx> rn l2) (string-prefix? pfx2 ref-str))
        (let ((defs (%hget root "definitions")))
          (and (hash-table? defs) (%hget defs (substring ref-str l2 rn)))))
       (else #f)))
    #f))

(def (%dedup-strings-preserve-order xs)
  (let lp ((cur xs) (seen '()) (acc '()))
    (cond
     ((null? cur) (reverse acc))
     ((member (car cur) seen) (lp (cdr cur) seen acc))
     (else (lp (cdr cur) (cons (car cur) seen) (cons (car cur) acc))))))

(def (%valid-byte-range? r) => :boolean
  (if (and (pair? r)
           (fixnum? (car r))
           (fixnum? (cdr r))
           (fx>= (car r) 0)
           (fx<= (car r) (cdr r))
           (fx<= (cdr r) 255))
    #t
    #f))

(def (json-schema->regex schema (root #f) (depth : :fixnum := 0))
  (when (or (fx< depth 0) (fx> depth 12))
    (error "JSON schema nesting depth out of [0, 12] range" depth))
  (let ((root-s (or root schema)))
    (unless (hash-table? schema)
      (error "JSON schema node must be an object"))
    (let ((ref (%hget schema "$ref")))
      (cond
       ((string? ref)
        (let ((target (resolve-json-ref root-s ref)))
          (if target
            (json-schema->regex target root-s (fx+ depth 1))
            (error "unresolved $ref in JSON schema" ref))))
       ((eq? (%hget schema "nullable") #t)
        (let ((copy (hash-copy schema)))
          (hash-remove! copy "nullable")
          (re-alt (re-json-null) (json-schema->regex copy root-s (fx+ depth 1)))))
       (else
        (let ((has-const? (hash-key? schema "const"))
              (const-v (hash-get schema "const"))
              (has-enum? (hash-key? schema "enum"))
              (enum-v  (%hget schema "enum"))
              (has-any-of? (or (hash-key? schema "anyOf") (hash-key? schema "oneOf")))
              (any-of  (or (%hget schema "anyOf") (%hget schema "oneOf")))
              (type-v  (%hget schema "type")))
          (cond
           (has-const?
            (re-literal (canonical-json-string const-v)))
           (has-enum?
            (unless (and (list? enum-v) (pair? enum-v))
              (error "JSON schema enum must be a non-empty list" enum-v))
            (apply re-alt (map (lambda (v) (re-literal (canonical-json-string v))) enum-v)))
           (has-any-of?
            (unless (and (list? any-of) (pair? any-of))
              (error "JSON schema anyOf/oneOf must be a non-empty list" any-of))
            (apply re-alt (map (lambda (s) (json-schema->regex s root-s (fx+ depth 1))) any-of)))
           ((list? type-v)
            (unless (pair? type-v)
              (error "JSON schema type list must be non-empty"))
            (apply re-alt
                   (map (lambda (tname)
                          (unless (string? tname)
                            (error "JSON schema type list entry must be a string" tname))
                          (let ((copy (hash-copy schema)))
                            (hash-put! copy "type" tname)
                            (json-schema->regex copy root-s (fx+ depth 1))))
                        type-v)))
           ((equal? type-v "string")
            (let ((pat (%hget schema "pattern"))
                  (has-minl? (hash-key? schema "minLength"))
                  (has-maxl? (hash-key? schema "maxLength"))
                  (minl (%hget schema "minLength"))
                  (maxl (%hget schema "maxLength")))
              (when (and has-minl? (not (and (integer? minl) (>= minl 0))))
                (error "JSON schema string minLength must be a non-negative integer" minl))
              (when (and has-maxl? (not (and (integer? maxl) (>= maxl 0))))
                (error "JSON schema string maxLength must be a non-negative integer" maxl))
              (when (and has-minl? has-maxl? (< maxl minl))
                (error "JSON schema string maxLength < minLength" minl maxl))
              (cond
               ((and (string? pat) (fx> (string-length pat) 0))
                (re-seq (re-byte 34) (parse-regex-string pat #t) (re-byte 34)))
               ((or (and has-minl? (> minl 0)) has-maxl?)
                (let ((lo (if (and has-minl? (> minl 0)) (min 64 (inexact->exact minl)) 0))
                      (hi (and has-maxl? (min 64 (inexact->exact maxl)))))
                  (re-seq (re-byte 34) (re-repeat %re-json-str-char lo hi) (re-byte 34))))
               (else %re-json-string))))
           ((equal? type-v "integer") (re-json-integer))
           ((equal? type-v "number")  (re-json-number))
           ((equal? type-v "boolean") (re-json-boolean))
           ((equal? type-v "null")    (re-json-null))
           ((equal? type-v "array")
            (let* ((items-s (%hget schema "items"))
                   (elem-re (if (hash-table? items-s)
                              (json-schema->regex items-s root-s (fx+ depth 1))
                              (re-json-primitive)))
                   (has-mini? (hash-key? schema "minItems"))
                   (has-maxi? (hash-key? schema "maxItems"))
                   (min-i (%hget schema "minItems"))
                   (max-i (%hget schema "maxItems")))
              (when (and has-mini? (not (and (integer? min-i) (>= min-i 0))))
                (error "JSON schema array minItems must be a non-negative integer" min-i))
              (when (and has-maxi? (not (and (integer? max-i) (>= max-i 0))))
                (error "JSON schema array maxItems must be a non-negative integer" max-i))
              (when (and has-mini? has-maxi? (< max-i min-i))
                (error "JSON schema array maxItems < minItems" min-i max-i))
              (let ((lo (if (and has-mini? (> min-i 0)) (min 16 (inexact->exact min-i)) 0))
                    (hi (and has-maxi? (min 16 (inexact->exact max-i)))))
                (if (and (fx= lo 0) (not hi))
                  (re-json-any-array elem-re)
                  (let* ((sep-elem (re-seq %re-ws (re-byte 44) %re-ws elem-re))
                         (body (cond
                                ((and hi (fx= hi 0)) (re-empty))
                                ((fx= lo 0)
                                 (re-opt (re-seq elem-re
                                                 (re-repeat sep-elem 0 (and hi (fx- hi 1))))))
                                (else
                                 (re-seq elem-re
                                         (re-repeat sep-elem (fx- lo 1) (and hi (fx- hi 1))))))))
                    (re-seq (re-byte 91) %re-ws body %re-ws (re-byte 93)))))))
           ((or (equal? type-v "object") (hash-table? (%hget schema "properties")))
            (let ((props (%hget schema "properties"))
                  (addl  (%hget schema "additionalProperties")))
              (if (or (not (hash-table? props)) (fx= (hash-length props) 0))
                (if (hash-table? addl)
                  (re-json-any-object (json-schema->regex addl root-s (fx+ depth 1)))
                  (re-json-object-grammar 2))
                (let* ((req-raw (%hget schema "required"))
                       (req-list (if (list? req-raw)
                                   (%dedup-strings-preserve-order
                                     (filter (lambda (k) (and (string? k) (hash-key? props k))) req-raw))
                                   '()))
                       (opt-list (sort-list
                                   (filter (lambda (k) (and (string? k) (not (member k req-list))))
                                           (hash-keys props))
                                   string<?))
                       (mk-pair (lambda (k)
                                  (re-seq (re-literal (json-escape-string k))
                                          %re-ws (re-byte 58) %re-ws
                                          (json-schema->regex (hash-ref props k) root-s (fx+ depth 1)))))
                       (req-res (map mk-pair req-list))
                       (opt-res (map mk-pair opt-list))
                       (comma-re (re-seq %re-ws (re-byte 44) %re-ws))
                       (opt-tail (lambda (xs)
                                   (apply re-seq (map (lambda (p) (re-opt (re-seq comma-re p))) xs)))))
                  (cond
                   ((pair? req-res)
                    ;; Strictly O(m + k) linear AST: enforce ALL required fields, then optional fields.
                    (let ((req-body (apply re-seq
                                           (cons (car req-res)
                                                 (map (lambda (p) (re-seq comma-re p)) (cdr req-res))))))
                      (re-seq (re-byte 123) %re-ws req-body (opt-tail opt-res) %re-ws (re-byte 125))))
                   ((fx<= (length opt-res) 12)
                    ;; Strictly O(k^2) AST: empty or first present optional field + linear optional tail.
                    (let ((branches
                           (let lp ((cur opt-res) (acc (list (re-empty))))
                             (if (null? cur)
                               (reverse acc)
                               (lp (cdr cur)
                                   (cons (re-seq (car cur) (opt-tail (cdr cur))) acc))))))
                      (re-seq (re-byte 123) %re-ws (apply re-alt branches) %re-ws (re-byte 125))))
                   (else
                    (let ((any-pair (apply re-alt opt-res)))
                      (re-seq (re-byte 123) %re-ws
                              (re-opt (re-seq any-pair (re-star (re-seq comma-re any-pair))))
                              %re-ws (re-byte 125)))))))))
           (else (re-json-primitive)))))))))

;;; -------------------------------------------------------------------------
;;; Thompson NFA -> Equivalence Classes -> Subset Construction -> Live C11 DFA
;;; -------------------------------------------------------------------------

(def (build-thompson-nfa ast)
  ;; Each NFA state has:
  ;;   eps-v[s] : list of epsilon target states
  ;;   tr-v[s]  : #f or (cons ranges target-state)
  (let ((count 0)
        (cap 64)
        (eps-v (make-vector 64 '()))
        (tr-v  (make-vector 64 #f)))
      (def (ensure-cap! need)
        (when (fx>= need cap)
          (let* ((ncap (fx* cap 2))
                 (ne (make-vector ncap '()))
                 (nt (make-vector ncap #f)))
            (let lp ((i 0 :- :fixnum))
              (when (fx< i count)
                (vector-set! ne i (vector-ref eps-v i))
                (vector-set! nt i (vector-ref tr-v i))
                (lp (fx+ i 1))))
            (set! eps-v ne)
            (set! tr-v nt)
            (set! cap ncap))))
      (def (alloc-st!)
        (ensure-cap! count)
        (let ((id count))
          (set! count (fx+ count 1))
          (vector-set! eps-v id '())
          (vector-set! tr-v id #f)
          id))
      (def (add-eps! u v)
        (vector-set! eps-v u (cons v (vector-ref eps-v u))))
      (def (compile node)
        (unless (pair? node)
          (error "regex AST node must be a non-empty list" node))
        (let ((tag (car node)))
          (cond
           ((eq? tag 'empty)
            (let ((s (alloc-st!)) (e (alloc-st!)))
              (add-eps! s e)
              (cons s e)))
           ((eq? tag 'ranges)
            (unless (and (pair? (cdr node)) (list? (cadr node)))
              (error "ranges AST node must carry a list of byte intervals" node))
            (let ((s (alloc-st!)) (e (alloc-st!)) (rs (cadr node)))
              (for-each
                (lambda (r)
                  (unless (%valid-byte-range? r)
                    (error "invalid byte range in regex AST (must satisfy 0 <= lo <= hi <= 255)" r)))
                rs)
              (when (pair? rs)
                (vector-set! tr-v s (cons rs e)))
              (cons s e)))
           ((eq? tag 'seq)
            (unless (pair? (cdr node))
              (error "seq regex AST node must have at least one child" node))
            (let ((parts (map compile (cdr node))))
              (let lp ((cur parts))
                (when (and (pair? cur) (pair? (cdr cur)))
                  (add-eps! (cdar cur) (caadr cur))
                  (lp (cdr cur))))
              (cons (caar parts) (cdr (let last ((xs parts))
                                        (if (null? (cdr xs)) (car xs) (last (cdr xs))))))))
           ((eq? tag 'alt)
            (unless (pair? (cdr node))
              (error "alt regex AST node must have at least one branch" node))
            (let ((s (alloc-st!)) (e (alloc-st!)))
              (for-each
                (lambda (sub)
                  (let ((p (compile sub)))
                    (add-eps! s (car p))
                    (add-eps! (cdr p) e)))
                (cdr node))
              (cons s e)))
           ((eq? tag 'star)
            (let ((s (alloc-st!)) (e (alloc-st!)) (p (compile (cadr node))))
              (add-eps! s (car p))
              (add-eps! s e)
              (add-eps! (cdr p) (car p))
              (add-eps! (cdr p) e)
              (cons s e)))
           ((eq? tag 'plus)
            (let ((s (alloc-st!)) (e (alloc-st!)) (p (compile (cadr node))))
              (add-eps! s (car p))
              (add-eps! (cdr p) (car p))
              (add-eps! (cdr p) e)
              (cons s e)))
           ((eq? tag 'opt)
            (let ((s (alloc-st!)) (e (alloc-st!)) (p (compile (cadr node))))
              (add-eps! s (car p))
              (add-eps! s e)
              (add-eps! (cdr p) e)
              (cons s e)))
           (else (error "unknown regex AST node" tag)))))
      (let ((se (compile ast)))
        (values count (car se) (cdr se) eps-v tr-v))))

(def (compute-byte-classes (nfa-n : :fixnum) (tr-v : :vector))
  ;; Partition [0..255] into disjoint intervals induced by all NFA range endpoints.
  (let ((pts (list 0 256)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i nfa-n)
        (let ((t (vector-ref tr-v i)))
          (when t
            (for-each
              (lambda (r)
                (set! pts (cons (car r) (cons (fx+ (cdr r) 1) pts))))
              (car t))))
        (lp (fx+ i 1))))
    (let ((uniq (dedup-sorted-fixnums (sort-list pts fx<))))
      (let lp ((cur uniq) (acc '()))
        (if (or (null? cur) (null? (cdr cur)))
          (reverse acc)
          (lp (cdr cur) (cons (cons (car cur) (fx- (cadr cur) 1)) acc)))))))

(def (ranges-contain-byte? (rs : :list) (b : :fixnum))
  => :boolean
  (let lp ((cur rs))
    (cond
     ((null? cur) #f)
     ((and (fx>= b (caar cur)) (fx<= b (cdar cur))) #t)
     (else (lp (cdr cur))))))

(def (compile-regex->c-dfa ast)
  (let-values (((nfa-n nfa-start nfa-accept eps-v tr-v) (build-thompson-nfa ast)))
    (let* ((classes (compute-byte-classes nfa-n tr-v))
           (vis (make-vector nfa-n 0))
           (gen 0)
           ;; Subset construction tables:
           (set->id (make-hash-table))
           (queue-sets (make-vector %max-dfa-states #f))
           (dfa-trans  (make-vector %max-dfa-states '())) ; list of (lo hi . to-id)
           (dfa-acc    (make-vector %max-dfa-states #f))
           (num-dfa    0)
           (qhead      0))
      (def (eps-closure (seeds : :list))
        (set! gen (fx+ gen 1))
        (let ((stack '())
              (res '()))
          (for-each
            (lambda (s)
              (when (not (fx= (vector-ref vis s) gen))
                (vector-set! vis s gen)
                (set! stack (cons s stack))))
            seeds)
          (let lp ()
            (when (pair? stack)
              (let ((u (car stack)))
                (set! stack (cdr stack))
                (set! res (cons u res))
                (for-each
                  (lambda (v)
                    (when (not (fx= (vector-ref vis v) gen))
                      (vector-set! vis v gen)
                      (set! stack (cons v stack))))
                  (vector-ref eps-v u)))
              (lp)))
          (sort-list res fx<)))
      (def (intern-set! (st-set : :list))
        (let ((existing (hash-get set->id st-set)))
          (if existing
            existing
            (begin
              (when (fx>= num-dfa %max-dfa-states)
                (error "compiled DFA exceeds max state budget" %max-dfa-states))
              (let ((id num-dfa))
                (set! num-dfa (fx+ num-dfa 1))
                (hash-put! set->id st-set id)
                (vector-set! queue-sets id st-set)
                (vector-set! dfa-acc id (if (memv nfa-accept st-set) #t #f))
                id)))))
      ;; Seed start state
      (let ((start-set (eps-closure (list nfa-start))))
        (intern-set! start-set)
        ;; BFS subset construction
        (let bfs ()
          (when (fx< qhead num-dfa)
            (let* ((u qhead)
                   (uset (vector-ref queue-sets u))
                   (edges '()))
              (set! qhead (fx+ qhead 1))
              (for-each
                (lambda (cls)
                  (let* ((lo (car cls))
                         (hi (cdr cls))
                         (moved
                          (let lp ((xs uset) (acc '()))
                            (if (null? xs) acc
                              (let ((tr (vector-ref tr-v (car xs))))
                                (lp (cdr xs)
                                    (if (and tr (ranges-contain-byte? (car tr) lo))
                                      (cons (cdr tr) acc)
                                      acc)))))))
                    (when (pair? moved)
                      (let* ((tgt-set (eps-closure moved))
                             (v (intern-set! tgt-set)))
                        (set! edges (cons (list lo hi v) edges))))))
                classes)
              (vector-set! dfa-trans u edges)
              (bfs))))
        ;; Reverse-BFS liveness pruning: retain ONLY states that can reach an accepting state!
        (let ((rev-adj (make-vector num-dfa '()))
              (live (make-vector num-dfa #f))
              (rstack '()))
          (let lp ((u 0 :- :fixnum))
            (when (fx< u num-dfa)
              (when (vector-ref dfa-acc u)
                (vector-set! live u #t)
                (set! rstack (cons u rstack)))
              (for-each
                (lambda (e)
                  (let ((v (caddr e)))
                    (vector-set! rev-adj v (cons u (vector-ref rev-adj v)))))
                (vector-ref dfa-trans u))
              (lp (fx+ u 1))))
          (let rbfs ()
            (when (pair? rstack)
              (let ((v (car rstack)))
                (set! rstack (cdr rstack))
                (for-each
                  (lambda (u)
                    (unless (vector-ref live u)
                      (vector-set! live u #t)
                      (set! rstack (cons u rstack))))
                  (vector-ref rev-adj v)))
              (rbfs)))
          (unless (vector-ref live 0)
            (error "compiled DFA has no valid accepting path"))
          ;; Compact live states to dense [0..live-count-1]
          (let ((remap (make-vector num-dfa -1))
                (live-count 0))
            (let lp ((u 0 :- :fixnum))
              (when (fx< u num-dfa)
                (when (vector-ref live u)
                  (vector-set! remap u live-count)
                  (set! live-count (fx+ live-count 1)))
                (lp (fx+ u 1))))
            (let* ((start-id (vector-ref remap 0))
                   (cdfa (byte-dfa-create live-count start-id)))
              (unless cdfa
                (error "failed to allocate C11 kont_dfa_t"))
              (let lp ((u 0 :- :fixnum))
                (when (fx< u num-dfa)
                  (let ((ru (vector-ref remap u)))
                    (when (fx>= ru 0)
                      (when (vector-ref dfa-acc u)
                        (byte-dfa-set-accept! cdfa ru 1))
                      (for-each
                        (lambda (e)
                          (let ((rv (vector-ref remap (caddr e))))
                            (when (fx>= rv 0)
                              (byte-dfa-set-trans-range! cdfa ru (car e) (cadr e) rv))))
                        (vector-ref dfa-trans u))))
                  (lp (fx+ u 1))))
              cdfa)))))))

;;; -------------------------------------------------------------------------
;;; OpenAI `response_format` Parsing & End-to-End Compilation
;;; -------------------------------------------------------------------------

(def (parse-response-format rf-obj)
  ;; Returns:
  ;;   #f                       -> unconstrained ("text" or omitted)
  ;;   response-format-spec     -> valid structured constraint
  ;;   raises error             -> malformed response_format (caller maps to HTTP 400)
  (cond
   ((or (not rf-obj) (void? rf-obj)) #f)
   ((not (hash-table? rf-obj))
    (error "response_format must be a JSON object"))
   (else
    (let ((t (%hget rf-obj "type")))
      (cond
       ((or (not t) (equal? t "text")) #f)
       ((equal? t "json_object")
        (make-response-format-spec 'json-object "json_object:v1" #f))
       ((equal? t "json_lines")
        (make-json-lines-rf-spec))
       ((equal? t "json_schema")
        (let* ((js (%hget rf-obj "json_schema"))
               (schema (if (hash-table? js)
                         (or (%hget js "schema") js)
                         (%hget rf-obj "schema"))))
          (unless (hash-table? schema)
            (error "response_format.json_schema.schema must be an object"))
          (make-response-format-spec
            'json-schema
            (string-append "json_schema:" (canonical-json-string schema))
            schema)))
       ((equal? t "regex")
        (let ((pat (or (%hget rf-obj "pattern") (%hget rf-obj "regex"))))
          (unless (and (string? pat) (fx> (string-length pat) 0))
            (error "response_format.pattern must be a non-empty string"))
          (make-response-format-spec
            'regex
            (string-append "regex:" pat)
            pat)))
       ((equal? t "grammar")
        (let ((pk (or (%hget rf-obj "pack") (%hget rf-obj "language")))
              (g4 (or (%hget rf-obj "antlr4") (%hget rf-obj "grammar"))))
          (cond
           ((and (string? pk) (fx> (string-length pk) 0))
            (make-response-format-spec
              'grammar-pack
              (string-append "grammar_pack:" pk)
              pk))
           ((and (string? g4) (fx> (string-length g4) 0))
            (make-response-format-spec
              'antlr4
              (string-append "antlr4:" (number->string (string-length g4)))
              g4))
           (else
            (error "response_format.grammar requires non-empty pack or antlr4")))))
       (else
        (error "unsupported response_format.type" t)))))))

(def (compile-response-format->c-dfa (spec : response-format-spec))
  (using (rf spec :- response-format-spec)
    (let ((ast (cond
                ((eq? rf.kind 'json-object)
                 (re-json-object-grammar 2))
                ((eq? rf.kind 'json-lines)
                 (re-json-lines-grammar))
                ((eq? rf.kind 'json-schema)
                 (json-schema->regex rf.payload rf.payload 0))
                ((eq? rf.kind 'regex)
                 (parse-regex-string rf.payload))
                (else
                 (error "unknown response-format-spec kind" rf.kind)))))
      (compile-regex->c-dfa ast))))
