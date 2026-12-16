;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Single-Source-of-Truth C4-Linearized Graph-Native KV Core (`compiler/stratum-graph-kv/core.ss`):
;;;   Shared directly by BOTH the Yuanxu POO/Ascent compiler (`compiler/stratum-graph-kv/objects.ss`)
;;;   and the Actor-Fanout OpenAI HTTP server (`server/graph-kv-serve.ss`) — zero duplicated
;;;   canonicalization, FNV-1a hashing, wire projection, C4 linearization, transitive
;;;   invalidation, Tier-2 PIC gate, or lossless epoch-rebase logic.
;;;   Imports ONLY `:gerbil/runtime/c3` (zero external package deps, zero `Any` types).

(import :gerbil/runtime/c3)

(export c4-stable-sort
        c4-id->canonical-str
        c4-escape-str
        c4-alist-like?
        c4-sort-kv-pairs
        c4-hash-table->sorted-pairs
        c4-sexpr->canonical-string
        c4-fnv1a-64-string
        c4-emit-sorted-json
        c4-emit-compact-value
        c4-render-node-wire-fields
        c4-linearize-node-table
        c4-transitive-invalidated-ids
        c4-pic-eligible-ids
        c4-epoch-rebase-node-table
        c4-compact-tail-node-table)

;; Deterministic stable merge-sort (portable across all Gerbil v0.19 builds).
(def (c4-stable-sort (xs : :list) (less? : :procedure))
  => :list
  (def (merge a b)
    (cond
     ((null? a) b)
     ((null? b) a)
     ((less? (car b) (car a)) (cons (car b) (merge a (cdr b))))
     (else (cons (car a) (merge (cdr a) b)))))
  (let ((n (length xs)))
    (if (fx<= n 1)
      xs
      (let* ((half (fxquotient n 2))
             (left (let lp ((k half :- :fixnum) (cur xs :- :list) (acc '() :- :list))
                     => :list
                     (if (fx<= k 0) (reverse acc) (lp (fx- k 1) (cdr cur) (cons (car cur) acc)))))
             (right (list-tail xs half)))
        (merge (c4-stable-sort left less?) (c4-stable-sort right less?))))))

(def (c4-id->canonical-str x)
  => :string
  (cond
   ((string? x) x)
   ((symbol? x) (symbol->string x))
   ((number? x) (number->string x))
   ((boolean? x) (if x "true" "false"))
   (else (call-with-output-string (lambda (p) (write x p))))))

(def (c4-escape-str (s : :string))
  => :string
  (:- (call-with-output-string
        (lambda (p)
          (let ((n (string-length s)))
            (let loop ((i 0 :- :fixnum))
              (when (fx< i n)
                (let ((ch (string-ref s i)))
                  (cond
                   ((char=? ch #\\) (display "\\\\" p))
                   ((char=? ch #\") (display "\\\"" p))
                   ((char=? ch #\newline) (display "\\n" p))
                   ((char=? ch #\return) (display "\\r" p))
                   ((char=? ch #\tab) (display "\\t" p))
                   (else (write-char ch p))))
                (loop (fx+ i 1)))))))
      :string))

(def (c4-alist-like? x)
  => :boolean
  (and (pair? x)
       (let loop ((xs x))
         => :boolean
         (cond
          ((null? xs) #t)
          ((and (pair? xs)
                (pair? (car xs))
                (or (symbol? (caar xs)) (string? (caar xs)))
                (not (pair? (caar xs))))
           (loop (cdr xs)))
          (else #f)))))

(def (c4-sort-kv-pairs (pairs : :list))
  => :list
  (c4-stable-sort pairs
                  (lambda (a b)
                    (string<? (c4-id->canonical-str (car a))
                              (c4-id->canonical-str (car b))))))

(def (c4-hash-table->sorted-pairs (ht :~ hash-table?))
  => :list
  (let ((acc '()))
    (hash-for-each (lambda (k v) (set! acc (cons (cons k v) acc))) ht)
    (c4-sort-kv-pairs acc)))

(def (c4-sexpr->canonical-string x)
  => :string
  (:- (call-with-output-string
        (lambda (p)
          (let emit ((v x))
            (cond
             ((or (null? v) (void? v)) (display "()" p))
             ((boolean? v) (display (if v "#t" "#f") p))
             ((number? v) (display v p))
             ((symbol? v) (display (symbol->string v) p))
             ((string? v)
              (write-char #\" p)
              (display (c4-escape-str v) p)
              (write-char #\" p))
             ((hash-table? v)
              (display "(map" p)
              (for-each
                (lambda (kv)
                  (display " (" p)
                  (display (c4-id->canonical-str (car kv)) p)
                  (write-char #\space p)
                  (emit (cdr kv))
                  (write-char #\) p))
                (c4-hash-table->sorted-pairs v))
              (write-char #\) p))
             ((and (pair? v) (eq? (car v) 'kv) (c4-alist-like? (cdr v)))
              (display "(kv" p)
              (for-each
                (lambda (kv)
                  (display " (" p)
                  (display (c4-id->canonical-str (car kv)) p)
                  (write-char #\space p)
                  (emit (cdr kv))
                  (write-char #\) p))
                (c4-sort-kv-pairs (cdr v)))
              (write-char #\) p))
             ((list? v)
              (write-char #\( p)
              (let loop ((xs v) (first? #t))
                (when (pair? xs)
                  (unless first? (write-char #\space p))
                  (emit (car xs))
                  (loop (cdr xs) #f)))
              (write-char #\) p))
             ((pair? v)
              (write-char #\( p)
              (emit (car v))
              (display " . " p)
              (emit (cdr v))
              (write-char #\) p))
             (else (write v p))))))
      :string))

(def (c4-fnv1a-64-string (s : :string))
  => :integer
  (let ((n (string-length s)))
    (let loop ((i 0 :- :fixnum) (h 1469598103934665603 :- :integer))
      => :integer
      (if (fx< i n)
        (loop (fx+ i 1)
              (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i)))
                              1099511628211)
                           #x7fffffffffffffff))
        h))))

(def (c4-emit-sorted-json v p)
  (cond
   ((void? v) (display "null" p))
   ((null? v) (display "[]" p))
   ((boolean? v) (display (if v "true" "false") p))
   ((number? v) (display v p))
   ((symbol? v)
    (write-char #\" p) (display (c4-escape-str (symbol->string v)) p) (write-char #\" p))
   ((string? v)
    (write-char #\" p) (display (c4-escape-str v) p) (write-char #\" p))
   ((hash-table? v)
    (write-char #\{ p)
    (let loop ((xs (c4-hash-table->sorted-pairs v)) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (write-char #\" p)
        (display (c4-escape-str (c4-id->canonical-str (caar xs))) p)
        (display "\":" p)
        (c4-emit-sorted-json (cdar xs) p)
        (loop (cdr xs) #f)))
    (write-char #\} p))
   ((and (pair? v) (eq? (car v) 'kv) (c4-alist-like? (cdr v)))
    (write-char #\{ p)
    (let loop ((xs (c4-sort-kv-pairs (cdr v))) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (write-char #\" p)
        (display (c4-escape-str (c4-id->canonical-str (caar xs))) p)
        (display "\":" p)
        (c4-emit-sorted-json (cdar xs) p)
        (loop (cdr xs) #f)))
    (write-char #\} p))
   ((list? v)
    (write-char #\[ p)
    (let loop ((xs v) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (c4-emit-sorted-json (car xs) p)
        (loop (cdr xs) #f)))
    (write-char #\] p))
   (else
    (write-char #\" p) (display (c4-escape-str (c4-sexpr->canonical-string v)) p) (write-char #\" p))))

(def (c4-emit-compact-value v p)
  (cond
   ((or (null? v) (void? v)) (display "none" p))
   ((boolean? v) (display (if v "true" "false") p))
   ((number? v) (display v p))
   ((symbol? v) (display (symbol->string v) p))
   ((string? v) (display v p))
   ((hash-table? v)
    (let loop ((xs (c4-hash-table->sorted-pairs v)) (first? #t))
      (when (pair? xs)
        (unless first? (display "; " p))
        (display (c4-id->canonical-str (caar xs)) p)
        (display "=" p)
        (c4-emit-compact-value (cdar xs) p)
        (loop (cdr xs) #f))))
   ((and (pair? v) (eq? (car v) 'kv) (c4-alist-like? (cdr v)))
    (let loop ((xs (c4-sort-kv-pairs (cdr v))) (first? #t))
      (when (pair? xs)
        (unless first? (display "; " p))
        (display (c4-id->canonical-str (caar xs)) p)
        (display "=" p)
        (c4-emit-compact-value (cdar xs) p)
        (loop (cdr xs) #f))))
   ((list? v)
    (let loop ((xs v) (first? #t))
      (when (pair? xs)
        (unless first? (display ", " p))
        (c4-emit-compact-value (car xs) p)
        (loop (cdr xs) #f))))
   (else (display (c4-sexpr->canonical-string v) p))))

;; Render one C4 node into its deterministic model-facing wire text.
;; Accepts either symbol (`compact-canonical | sorted-json | canonical-sexpr`) or string wire format.
(def (c4-render-node-wire-fields id (version : :fixnum) supersedes payload wire-format)
  => :string
  (let ((fmt-sym (if (string? wire-format) (string->symbol wire-format) wire-format))
        (id-str (c4-id->canonical-str id)))
    (:- (call-with-output-string
          (lambda (p)
            (case fmt-sym
              ((compact-canonical)
               (display "[" p) (display id-str p) (display "@v" p) (display version p)
               (when supersedes
                 (display " overrides " p) (display (c4-id->canonical-str supersedes) p))
               (display "] " p) (c4-emit-compact-value payload p)
               (write-char #\newline p))
              ((sorted-json)
               (display "{\"id\":\"" p) (display (c4-escape-str id-str) p)
               (display "\",\"v\":" p) (display version p)
               (when supersedes
                 (display ",\"overrides\":\"" p)
                 (display (c4-escape-str (c4-id->canonical-str supersedes)) p)
                 (write-char #\" p))
               (display ",\"data\":" p) (c4-emit-sorted-json payload p)
               (display "}\n" p))
              ((canonical-sexpr)
               (display "(node " p) (display id-str p) (display " :v " p) (display version p)
               (when supersedes
                 (display " :overrides " p) (display (c4-id->canonical-str supersedes) p))
               (write-char #\space p) (display (c4-sexpr->canonical-string payload) p)
               (display ")\n" p))
              (else
               (error "Unsupported C4 wire projection format" wire-format)))))
        :string)))

;; Parametric C4 MRO precedence list using Gerbil's native `:gerbil/runtime/c3` (`c4-linearize*`).
;; Returns the C4 MRO precedence list (caller reverses for KV emission order).
(def (c4-linearize-node-table (nodes-tbl :~ hash-table?)
                              root-id
                              (get-id : :procedure)
                              (get-stratum : :procedure)
                              (get-epoch : :procedure)
                              (get-hash : :procedure)
                              (get-suffix? : :procedure)
                              (get-parents : :procedure))
  => :list
  (let ((memo (make-hash-table))
        (visiting (make-hash-table)))
    (def (lookup id)
      (let ((nd (hash-get nodes-tbl id)))
        (unless nd (error "Unknown node referenced in C4 context DAG" id))
        nd))
    (def (mixin-precedes? a b)
      (let ((sa (get-stratum a)) (sb (get-stratum b))
            (ea (get-epoch a))   (eb (get-epoch b))
            (ha (get-hash a))    (hb (get-hash b)))
        (cond
         ((not (fx= sa sb)) (fx> sa sb))
         ((not (fx= ea eb)) (fx> ea eb))
         ((not (= ha hb)) (> ha hb))
         (else (string>? (c4-id->canonical-str (get-id a))
                         (c4-id->canonical-str (get-id b)))))))
    (def (resolve id)
      (cond
       ((hash-get memo id) => identity)
       ((hash-get visiting id) (error "Cycle detected in Agent-Core C4 context DAG" id))
       (else
        (hash-put! visiting id #t)
        (let* ((nd (lookup id))
               (pnodes (map lookup (get-parents nd)))
               (mixins (c4-stable-sort (filter (lambda (p) (not (get-suffix? p))) pnodes)
                                       mixin-precedes?))
               (spines (filter get-suffix? pnodes))
               (ordered (map get-id (append mixins spines))))
          (for-each resolve ordered)
          (let-values (((pl _ss)
                        (c4-linearize*
                          (list id)
                          (if (null? ordered) '() (list ordered))
                          get-precedence-list: (lambda (pid) (hash-get memo pid))
                          suffix: (lambda (pid) (get-suffix? (lookup pid)))
                          eq: equal?
                          get-name: c4-id->canonical-str)))
            (hash-remove! visiting id)
            (hash-put! memo id pl)
            pl)))))
    (resolve root-id)))

;; Transitive dependency invalidation closure (`LeanPoo` CertifiedInvalidation).
(def (c4-transitive-invalidated-ids (nodes-tbl :~ hash-table?)
                                    (changed-ids : :list)
                                    (get-deps : :procedure)
                                    (get-supersedes : :procedure))
  => :list
  (let ((dirty (make-hash-table)))
    (for-each (lambda (c) (hash-put! dirty c #t)) changed-ids)
    (let fixpoint ()
      (let ((added? #f))
        (hash-for-each
          (lambda (nid nd)
            (unless (hash-get dirty nid)
              (let* ((sup (get-supersedes nd))
                     (hit? (or (and sup (hash-get dirty sup))
                               (let lp ((ds (get-deps nd)))
                                 (cond ((null? ds) #f)
                                       ((hash-get dirty (car ds)) #t)
                                       (else (lp (cdr ds))))))))
                (when hit?
                  (hash-put! dirty nid #t)
                  (set! added? #t)))))
          nodes-tbl)
        (when added? (fixpoint))))
    (let ((res '()))
      (hash-for-each (lambda (k _v) (set! res (cons k res))) dirty)
      (c4-stable-sort res (lambda (a b) (string<? (c4-id->canonical-str a)
                                                  (c4-id->canonical-str b)))))))

;; Static Tier-2 PIC causal-independence leaf gate (stratum >= 3, non-spine, uncoupled).
(def (c4-pic-eligible-ids (nodes-tbl :~ hash-table?)
                          (emit-ids : :list)
                          (get-stratum : :procedure)
                          (get-suffix? : :procedure)
                          (get-deps : :procedure)
                          (get-supersedes : :procedure))
  => :list
  (let ((depended-on (make-hash-table)))
    (hash-for-each
      (lambda (_nid nd)
        (for-each (lambda (d) (hash-put! depended-on d #t)) (get-deps nd))
        (let ((sup (get-supersedes nd)))
          (when sup (hash-put! depended-on sup #t))))
      nodes-tbl)
    (filter
      (lambda (id)
        (let ((nd (hash-get nodes-tbl id)))
          (and nd
               (not (get-suffix? nd))
               (fx>= (get-stratum nd) 3)
               (null? (get-deps nd))
               (not (get-supersedes nd))
               (not (hash-get depended-on id)))))
      emit-ids)))

;; Lossless Epoch Rebase parent-lifting rewrite (Lean Theorem 21):
;; drops dead superseded nodes while lifting their non-superseded parents so the C4 Spine
;; remains intact. Returns `(values rewritten-hash-table did-rebase?)`.
(def (c4-epoch-rebase-node-table (nodes-tbl :~ hash-table?)
                                 (emit-ids : :list)
                                 (get-parents : :procedure)
                                 (get-deps : :procedure)
                                 (get-supersedes : :procedure)
                                 (rebuild-node : :procedure))
  (let ((sup-map (make-hash-table)))
    (for-each
      (lambda (id)
        (let* ((nd (hash-get nodes-tbl id))
               (sup (and nd (get-supersedes nd))))
          (when sup (hash-put! sup-map sup id))))
      emit-ids)
    (if (fx= (hash-length sup-map) 0)
      (values nodes-tbl #f)
      (let ((rewritten (make-hash-table)))
        (hash-for-each
          (lambda (nid nd)
            (unless (hash-get sup-map nid)
              (let* ((lifted
                      (let ((seen-dead (make-hash-table)))
                        (let lp ((ps (get-parents nd)) (acc '()))
                          (if (null? ps)
                            (reverse acc)
                            (let ((p (car ps)))
                              (if (hash-get sup-map p)
                                (if (hash-get seen-dead p)
                                  (lp (cdr ps) acc)
                                  (begin
                                    (hash-put! seen-dead p #t)
                                    (let* ((dead (hash-get nodes-tbl p))
                                           (gps (if dead (get-parents dead) '())))
                                      (lp (append gps (cdr ps)) acc))))
                                (lp (cdr ps) (cons p acc))))))))
                     (dedup
                      (let lp ((ps lifted) (seen '()) (acc '()))
                        (cond
                         ((null? ps) (reverse acc))
                         ((or (equal? (car ps) nid) (member (car ps) seen))
                          (lp (cdr ps) seen acc))
                         (else (lp (cdr ps) (cons (car ps) seen) (cons (car ps) acc))))))
                     (cdeps (filter (lambda (d) (not (hash-get sup-map d))) (get-deps nd)))
                     (old-sup (get-supersedes nd))
                     (csup (if (and old-sup (hash-get sup-map old-sup)) #f old-sup)))
                (hash-put! rewritten nid (rebuild-node nd dedup cdeps csup)))))
          nodes-tbl)
        (values rewritten #t)))))

;; Fail-closed C4 Stratified Tail Compaction GC (Charter Lean Theorem 5
;; `c4_stratified_spine_immune_to_tail_compaction`):
;;   - Refuses (fail-closed) any explicit request to drop an immutable Spine
;;     node (`suffix? == #t` or `stratum <= 1`).
;;   - Evicts unreachable non-spine dynamic tail nodes (`suffix? == #f` and
;;     `stratum >= 2`) not present in `live-emit-ids` (or explicitly listed in
;;     `drop-ids` once detached from the live DAG), keeping 100% of Stratum-0/1
;;     Spine nodes intact.
;; Returns `(values compacted-hash-table dropped-count)`.
(def (c4-compact-tail-node-table (nodes-tbl :~ hash-table?)
                                 (live-emit-ids : :list)
                                 (drop-ids : :list)
                                 (get-stratum : :procedure)
                                 (get-suffix? : :procedure))
  (let ((live-set (make-hash-table))
        (drop-set (make-hash-table)))
    (for-each (lambda (id) (hash-put! live-set id #t)) live-emit-ids)
    (for-each
      (lambda (id)
        (let ((nd (hash-get nodes-tbl id)))
          (when (and nd (or (get-suffix? nd) (fx<= (get-stratum nd) 1)))
            (error "Refusing to compact immutable C4 Stratum-0/1 Spine node" id))
          (hash-put! drop-set id #t)))
      drop-ids)
    (let ((compacted (make-hash-table))
          (dropped 0))
      (hash-for-each
        (lambda (nid nd)
          (let ((is-spine? (or (get-suffix? nd) (fx<= (get-stratum nd) 1))))
            (cond
             (is-spine?
              (hash-put! compacted nid nd))
             ((and (hash-get live-set nid) (not (hash-get drop-set nid)))
              (hash-put! compacted nid nd))
             (else
              (set! dropped (fx+ dropped 1))))))
        nodes-tbl)
      (values compacted dropped))))
