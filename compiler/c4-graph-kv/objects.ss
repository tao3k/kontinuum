;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Agent-Core Co-Designed C4-Linearized Graph-Native KV Compiler (ADR-0007).
;;;
;;; Built directly on Gerbil's native `:gerbil/runtime/c3` (`c4-linearize*`)
;;; and aligned with `tao3k/lean-poo` (`MergeInvariant`, `ComputeInvariant`,
;;; `CertifiedInvalidation`) plus Kontinuum's Lean 4 Theorems 19-22 and
;;; Quint Spec #6 (`c4_graph_kv_cache.qnt`).
;;;
;;; Six red-teamed engineering invariants enforced live:
;;;   1. Internal Canonical S-expr AST strictly separated from model-in-distribution
;;;      deterministic wire projection (`compact-canonical` | `sorted-json` | `canonical-sexpr`).
;;;   2. Immutable Stratum-0 Attention-Sink Anchor pinned at index 0 + Ascent-bounded
;;;      lossless Epoch Rebase (zero lossy LLM compaction, zero unbounded Context Rot).
;;;   3. Tier-1 exact 0-ULP dependency-driven selective rollback (zero Stale State Poisoning)
;;;      strictly separated from Tier-2 PIC leaf eligibility (DAG causal-independence gate).
;;;   4. Two-stage Stratified C4 Linearization: single-chain `suffix: #t` spine +
;;;      `(stratum, birth_epoch, content_hash)` pre-sorted `suffix: #f` diamond mixins.
;;;   5. Zero mid-sequence `<pad>` token bloat (compact contiguous stratum packing with
;;;      1-token `\n` delimiter; mid-block forks use Kontinuum's -97% COW split).
;;;   6. Fully orthogonal to ADR-0006 model/format/quantization/backend plugins.

(import :gerbil/runtime/c3
        "types.ss"
        "relations.ss")

;; Deterministic stable merge-sort (portable across all Gerbil v0.19 builds).
(def (stable-sort xs less?)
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
             (left (let lp ((k half) (cur xs) (acc '()))
                     (if (fx<= k 0) (reverse acc) (lp (fx- k 1) (cdr cur) (cons (car cur) acc)))))
             (right (list-tail xs half)))
        (merge (stable-sort left less?) (stable-sort right less?))))))

(export create-c4-ctx-graph
        c4-graph-add-node!
        c4-graph-override-node!
        c4-graph-compile-view
        c4-graph-invalidated-nodes
        c4-graph-pic-eligible-nodes
        c4-graph-analyze-relations
        c4-graph-plan-transition
        c4-graph-epoch-rebase!
        c4-sexpr->canonical-string
        c4-render-node-wire
        c4-view-stratum-prefixes
        c4-optimal-rebase-threshold
        c4-graph-view-stats)

;; ============================================================================
;; 1. Canonical S-Expression Serializer & Deterministic Content Hashing
;; ============================================================================

(def (id->canonical-str x)
  => :string
  (cond
   ((string? x) x)
   ((symbol? x) (symbol->string x))
   ((number? x) (number->string x))
   (else (call-with-output-string (lambda (p) (write x p))))))

(def (escape-str (s : :string))
  => :string
  (:- (call-with-output-string
        (lambda (p)
          (let ((n (string-length s)))
            (let loop ((i 0))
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

(def (alist-like? x)
  (and (pair? x)
       (let loop ((xs x))
         (cond
          ((null? xs) #t)
          ((and (pair? xs)
                (pair? (car xs))
                (or (symbol? (caar xs)) (string? (caar xs)))
                (not (pair? (caar xs))))
           (loop (cdr xs)))
          (else #f)))))

(def (sort-kv-pairs pairs)
  (stable-sort pairs
               (lambda (a b)
                 (string<? (id->canonical-str (car a))
                           (id->canonical-str (car b))))))

(def (hash-table->sorted-pairs ht)
  (let ((acc '()))
    (hash-for-each (lambda (k v) (set! acc (cons (cons k v) acc))) ht)
    (sort-kv-pairs acc)))

;; Canonical S-expression string representation:
;;   - Hash-tables and associative key-value lists are sorted lexicographically by key
;;   - Zero whitespace jitter, zero map-order non-determinism
(def (c4-sexpr->canonical-string x)
  => :string
  (:- (call-with-output-string
        (lambda (p)
          (let emit ((v x))
            (cond
             ((null? v) (display "()" p))
             ((boolean? v) (display (if v "#t" "#f") p))
             ((number? v) (display v p))
             ((symbol? v) (display (symbol->string v) p))
             ((string? v)
              (write-char #\" p)
              (display (escape-str v) p)
              (write-char #\" p))
             ((hash-table? v)
              (display "(map" p)
              (for-each
                (lambda (kv)
                  (display " (" p)
                  (display (id->canonical-str (car kv)) p)
                  (write-char #\space p)
                  (emit (cdr kv))
                  (write-char #\) p))
                (hash-table->sorted-pairs v))
              (write-char #\) p))
             ((and (pair? v) (eq? (car v) 'kv) (alist-like? (cdr v)))
              (display "(kv" p)
              (for-each
                (lambda (kv)
                  (display " (" p)
                  (display (id->canonical-str (car kv)) p)
                  (write-char #\space p)
                  (emit (cdr kv))
                  (write-char #\) p))
                (sort-kv-pairs (cdr v)))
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

(def (fnv1a-64-string (s : :string))
  => :integer
  (let ((n (string-length s)))
    (let loop ((i 0) (h 1469598103934665603))
      (if (fx< i n)
        (loop (fx+ i 1)
              (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i)))
                              1099511628211)
                           #x7fffffffffffffff))
        h))))

;; ============================================================================
;; 2. Deterministic Model-in-Distribution Wire Projectors (Adversarial Fix #1)
;; ============================================================================

(def (emit-sorted-json v p)
  (cond
   ((null? v) (display "[]" p))
   ((boolean? v) (display (if v "true" "false") p))
   ((number? v) (display v p))
   ((symbol? v)
    (write-char #\" p)
    (display (escape-str (symbol->string v)) p)
    (write-char #\" p))
   ((string? v)
    (write-char #\" p)
    (display (escape-str v) p)
    (write-char #\" p))
   ((hash-table? v)
    (write-char #\{ p)
    (let loop ((xs (hash-table->sorted-pairs v)) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (write-char #\" p)
        (display (escape-str (id->canonical-str (caar xs))) p)
        (display "\":" p)
        (emit-sorted-json (cdar xs) p)
        (loop (cdr xs) #f)))
    (write-char #\} p))
   ((and (pair? v) (eq? (car v) 'kv) (alist-like? (cdr v)))
    (write-char #\{ p)
    (let loop ((xs (sort-kv-pairs (cdr v))) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (write-char #\" p)
        (display (escape-str (id->canonical-str (caar xs))) p)
        (display "\":" p)
        (emit-sorted-json (cdar xs) p)
        (loop (cdr xs) #f)))
    (write-char #\} p))
   ((list? v)
    (write-char #\[ p)
    (let loop ((xs v) (first? #t))
      (when (pair? xs)
        (unless first? (write-char #\, p))
        (emit-sorted-json (car xs) p)
        (loop (cdr xs) #f)))
    (write-char #\] p))
   (else
    (write-char #\" p)
    (display (escape-str (c4-sexpr->canonical-string v)) p)
    (write-char #\" p))))

(def (emit-compact-value v p)
  (cond
   ((null? v) (display "none" p))
   ((boolean? v) (display (if v "true" "false") p))
   ((number? v) (display v p))
   ((symbol? v) (display (symbol->string v) p))
   ((string? v) (display v p))
   ((hash-table? v)
    (let loop ((xs (hash-table->sorted-pairs v)) (first? #t))
      (when (pair? xs)
        (unless first? (display "; " p))
        (display (id->canonical-str (caar xs)) p)
        (display "=" p)
        (emit-compact-value (cdar xs) p)
        (loop (cdr xs) #f))))
   ((and (pair? v) (eq? (car v) 'kv) (alist-like? (cdr v)))
    (let loop ((xs (sort-kv-pairs (cdr v))) (first? #t))
      (when (pair? xs)
        (unless first? (display "; " p))
        (display (id->canonical-str (caar xs)) p)
        (display "=" p)
        (emit-compact-value (cdar xs) p)
        (loop (cdr xs) #f))))
   ((list? v)
    (let loop ((xs v) (first? #t))
      (when (pair? xs)
        (unless first? (display ", " p))
        (emit-compact-value (car xs) p)
        (loop (cdr xs) #f))))
   (else (display (c4-sexpr->canonical-string v) p))))

;; Render one C4 graph node into its deterministic model-facing wire text.
;; Always ends with a single newline (`\n`) so adjacent segments do not trigger
;; cross-node BPE token merges, with ZERO mid-sequence `<pad>` inflation.
(def (c4-render-node-wire (node : c4-ctx-node) (wire-format : :symbol))
  => :string
  (using (nd node :- c4-ctx-node)
    (:- (call-with-output-string
          (lambda (p)
            (case wire-format
              ((compact-canonical)
               (display "[" p)
               (display (id->canonical-str nd.id) p)
               (display "@v" p)
               (display nd.version p)
               (when nd.supersedes
                 (display " overrides " p)
                 (display (id->canonical-str nd.supersedes) p))
               (display "] " p)
               (emit-compact-value nd.sexpr-ast p)
               (write-char #\newline p))
              ((sorted-json)
               (display "{\"id\":\"" p)
               (display (escape-str (id->canonical-str nd.id)) p)
               (display "\",\"v\":" p)
               (display nd.version p)
               (when nd.supersedes
                 (display ",\"overrides\":\"" p)
                 (display (escape-str (id->canonical-str nd.supersedes)) p)
                 (write-char #\" p))
               (display ",\"data\":" p)
               (emit-sorted-json nd.sexpr-ast p)
               (display "}\n" p))
              ((canonical-sexpr)
               (display "(node " p)
               (display (id->canonical-str nd.id) p)
               (display " :v " p)
               (display nd.version p)
               (when nd.supersedes
                 (display " :overrides " p)
                 (display (id->canonical-str nd.supersedes) p))
               (write-char #\space p)
               (display (c4-sexpr->canonical-string nd.sexpr-ast) p)
               (display ")\n" p))
              (else
               (error "Unsupported C4 wire projection format" wire-format)))))
        :string)))

;; ============================================================================
;; 3. Versioned Agent-Core DAG Construction & Stratified C4 Linearization
;; ============================================================================

(def (create-c4-ctx-graph (opts : :list))
  => c4-ctx-graph
  (let ((fmt (cond ((assq 'wire-format opts) => cdr) (else 'compact-canonical)))
        (mdr (cond ((assq 'max-dead-ratio opts) => cdr) (else 0.20))))
    (unless (memq fmt '(compact-canonical sorted-json canonical-sexpr))
      (error "Invalid C4 wire-format" fmt))
    (make-c4-ctx-graph (make-hash-table) 1 fmt (exact->inexact mdr) 0)))

(def (c4-graph-add-node! (g : c4-ctx-graph)
                         id
                         (version : :fixnum)
                         (stratum : :fixnum)
                         (suffix? : :boolean)
                         (parents : :list)
                         (deps : :list)
                         sexpr-ast
                         supersedes)
  => c4-ctx-node
  (using (gr g :- c4-ctx-graph)
    (let* ((existing (hash-get gr.nodes id))
           (epoch (if (c4-ctx-node? existing)
                    (c4-ctx-node-birth-epoch existing)
                    (let ((e gr.next-epoch))
                      (set! gr.next-epoch (fx+ e 1))
                      e)))
           (canon (string-append (id->canonical-str id)
                                 "@v" (number->string version)
                                 "|" (c4-sexpr->canonical-string sexpr-ast)))
           (chash (fnv1a-64-string canon))
           (node (c4-ctx-node id version stratum epoch suffix? parents deps sexpr-ast chash supersedes)))
      (hash-put! gr.nodes id node)
      node)))

;; Append a `PolicyObject.overrideBy` tail delta superseding `target-id` while
;; preserving the prior prefix intact (`stratum = 4`, `suffix? = #f`).
(def (c4-graph-override-node! (g : c4-ctx-graph)
                              delta-id
                              target-id
                              (version : :fixnum)
                              (parents : :list)
                              sexpr-ast)
  => c4-ctx-node
  (using (gr g :- c4-ctx-graph)
    (let ((target (hash-get gr.nodes target-id)))
      (unless (c4-ctx-node? target)
        (error "Cannot override unknown C4 graph node" target-id))
      (let* ((eff-parents (if (member target-id parents) parents (cons target-id parents)))
             (deps (list target-id)))
        (c4-graph-add-node! g delta-id version 4 #f eff-parents deps sexpr-ast target-id)))))

;; Canonical mixin parent comparator:
;;   1. Higher stratum first in OOP precedence (so AFTER reversal, LOWER stratum emits first!)
;;   2. Later birth_epoch first in OOP precedence (so AFTER reversal, OLDER nodes emit first!)
;;   3. Lexicographic content-hash / ID tie-breaker (100% deterministic!)
(def (mixin-precedes-in-mro? (a : c4-ctx-node) (b : c4-ctx-node))
  => :boolean
  (using ((na a :- c4-ctx-node)
          (nb b :- c4-ctx-node))
    (cond
     ((not (fx= na.stratum nb.stratum)) (fx> na.stratum nb.stratum))
     ((not (fx= na.birth-epoch nb.birth-epoch)) (fx> na.birth-epoch nb.birth-epoch))
     ((not (= na.content-hash nb.content-hash)) (> na.content-hash nb.content-hash))
     (else (string>? (id->canonical-str na.id) (id->canonical-str nb.id))))))

(def (lookup-node (g : c4-ctx-graph) id)
  => c4-ctx-node
  (using (gr g :- c4-ctx-graph)
    (let ((nd (hash-get gr.nodes id)))
      (unless (c4-ctx-node? nd)
        (error "Unknown node referenced in C4 context DAG" id))
      nd)))

;; Compute C4 precedence list using Gerbil's native `:gerbil/runtime/c3` (`c4-linearize*`).
;; Enforces cycle rejection, single-chain `suffix: #t` spine consistency, and
;; deterministic `(stratum, birth_epoch, content_hash)` tie-breaking across diamond mixins.
(def (compute-c4-precedence-list (g : c4-ctx-graph) root-id)
  => :list
  (let ((memo (make-hash-table))
        (visiting (make-hash-table)))
    (def (resolve id)
      (cond
       ((hash-get memo id) => identity)
       ((hash-get visiting id)
        (error "Cycle detected in Agent-Core C4 context DAG" id))
       (else
        (hash-put! visiting id #t)
        (let* ((nd (lookup-node g id))
               (raw-parent-ids (c4-ctx-node-parents nd))
               (parent-nodes (map (lambda (pid) (lookup-node g pid)) raw-parent-ids))
               ;; Separate `suffix: #f` mixins (canonically sorted) and `suffix: #t` spine parents
               (mixins (stable-sort (filter (lambda (p) (not (c4-ctx-node-suffix? p))) parent-nodes)
                                    mixin-precedes-in-mro?))
               (spines (filter c4-ctx-node-suffix? parent-nodes))
               (ordered-parent-ids (map c4-ctx-node-id (append mixins spines))))
          ;; Ensure all parents have memoized precedence lists before calling `c4-linearize*`
          (for-each resolve ordered-parent-ids)
          (let-values (((pl _super-suffix)
                        (c4-linearize*
                          (list id)
                          (if (null? ordered-parent-ids) '() (list ordered-parent-ids))
                          get-precedence-list: (lambda (pid) (hash-get memo pid))
                          suffix: (lambda (pid) (c4-ctx-node-suffix? (lookup-node g pid)))
                          eq: equal?
                          get-name: id->canonical-str)))
            (hash-remove! visiting id)
            (hash-put! memo id pl)
            pl)))))
    (resolve root-id)))

;; ============================================================================
;; 4. Transitive Dependency Invalidation (`LeanPoo` CertifiedInvalidation),
;;    Tier-2 PIC Causal-Independence Gate & Multi-Branch / Multi-Session
;;    Relational Graph Analysis — Powered Directly by Gerbil-Ascent Datalog!
;; ============================================================================

(def (c4-graph-analyze-relations (g : c4-ctx-graph)
                                 (mutated-ids : :list)
                                 (view-bindings : :list)
                                 (session-spines : :list))
  => c4-relational-report
  (c4-ascent-analyze-graph g mutated-ids view-bindings session-spines))

;; Transitive closure of all nodes in `g` that are in `changed-ids` or causally
;; depend (directly or transitively) on any node in `changed-ids` (via `deps` or `supersedes`).
;; Executed declaratively via Gerbil-Ascent Datalog (`invalidated` IDB relation).
(def (c4-graph-invalidated-nodes (g : c4-ctx-graph) (changed-ids : :list))
  => :list
  (c4-relational-report-invalidated-nodes
    (c4-ascent-analyze-graph g changed-ids '() '())))

;; Statically determine which nodes are provably causally independent leaves
;; eligible for Tier-2 Position-Independent KV Caching (`assurance.pic-recomposed`).
;; Executed declaratively via Gerbil-Ascent stratified negation (`pic_eligible` IDB relation).
(def (c4-graph-pic-eligible-nodes (g : c4-ctx-graph))
  => :list
  (c4-relational-report-pic-eligible-nodes
    (c4-ascent-analyze-graph g '() '() '())))

;; ============================================================================
;; 5. View Compilation, Transition Diff Planning & Lossless Epoch Rebase
;; ============================================================================

(def (c4-graph-compile-view (g : c4-ctx-graph) root-id)
  => c4-compiled-view
  (using (gr g :- c4-ctx-graph)
    (let* ((mro-ids (compute-c4-precedence-list g root-id))
           ;; Reverse C4 MRO -> Context Emission Order (base suffix spine becomes exact KV prefix!)
           (emit-ids (reverse mro-ids))
           (emit-nodes (map (lambda (id) (lookup-node g id)) emit-ids))
           ;; Verify Stratum-0 Attention-Sink anchor is at exact index 0 when present
           (spine-len
            (let loop ((ns emit-nodes) (cnt 0))
              (if (and (pair? ns) (c4-ctx-node-suffix? (car ns)))
                (loop (cdr ns) (fx+ cnt 1))
                cnt)))
           (superseded-tbl (make-hash-table)))
      (when (and (pair? emit-nodes)
                 (c4-ctx-node-suffix? (car emit-nodes))
                 (not (fx= (c4-ctx-node-stratum (car emit-nodes)) 0)))
        (error "C4 Spine prefix invariant violated: Stratum-0 Attention-Sink anchor must lead"
               (c4-ctx-node-id (car emit-nodes))))
      (for-each
        (lambda (nd)
          (let ((sup (c4-ctx-node-supersedes nd)))
            (when sup (hash-put! superseded-tbl sup #t))))
        emit-nodes)
      (let* ((dead-cnt
              (let loop ((ns emit-nodes) (c 0))
                (if (null? ns)
                  c
                  (loop (cdr ns)
                        (if (hash-get superseded-tbl (c4-ctx-node-id (car ns)))
                          (fx+ c 1)
                          c)))))
             (live-cnt (length emit-nodes))
             (dead-ratio (if (fx> live-cnt 0)
                           (/ (exact->inexact dead-cnt) (exact->inexact live-cnt))
                           0.0))
             (needs-rebase? (and (fx> dead-cnt 0) (>= dead-ratio gr.max-dead-ratio)))
             (pic-ids (filter (lambda (pid) (member pid emit-ids))
                              (c4-graph-pic-eligible-nodes g))))
        (let loop ((ns emit-nodes) (offset 0) (segs '()) (parts '()))
          (if (null? ns)
            (c4-compiled-view
              root-id
              gr.wire-format
              emit-nodes
              spine-len
              (reverse segs)
              (apply string-append (reverse parts))
              dead-cnt
              live-cnt
              needs-rebase?
              pic-ids)
            (let* ((nd (car ns))
                   (txt (c4-render-node-wire nd gr.wire-format))
                   (tlen (string-length txt))
                   (seg (c4-rendered-segment
                          (c4-ctx-node-id nd)
                          (c4-ctx-node-version nd)
                          (c4-ctx-node-stratum nd)
                          (c4-ctx-node-suffix? nd)
                          (c4-ctx-node-content-hash nd)
                          txt
                          offset
                          tlen)))
              (loop (cdr ns) (fx+ offset tlen) (cons seg segs) (cons txt parts)))))))))

;; Compute exact physical KV transition plan from `prev-view` (#f on cold start)
;; to `next-view` under optional `mutated-ids` (Tier-1 0-ULP guaranteed zero Stale Poisoning).
(def (c4-graph-plan-transition (g : c4-ctx-graph) prev-view (next-view : c4-compiled-view) (mutated-ids : :list))
  => c4-kv-diff-plan
  (using (nv next-view :- c4-compiled-view)
    (cond
     ((not (c4-compiled-view? prev-view))
      (c4-kv-diff-plan 'cold-prefill 0 0 '() nv.segments #f #t))
     ((pair? mutated-ids)
      ;; Tier-1 Selective Rollback (Lean Theorem 22): rewind strictly before earliest
      ;; node in `prev-view` hit by transitive `invalidated-nodes`!
      (let* ((inv-ids (c4-graph-invalidated-nodes g mutated-ids))
             (inv-tbl (make-hash-table)))
        (for-each (lambda (id) (hash-put! inv-tbl id #t)) inv-ids)
        (using (pv prev-view :- c4-compiled-view)
          (let loop ((psegs pv.segments) (nsegs nv.segments) (reused 0) (rchars 0))
            (if (and (pair? psegs)
                     (pair? nsegs)
                     (let ((ps (car psegs)) (ns (car nsegs)))
                       (and (not (hash-get inv-tbl (c4-rendered-segment-node-id ps)))
                            (equal? (c4-rendered-segment-node-id ps) (c4-rendered-segment-node-id ns))
                            (= (c4-rendered-segment-content-hash ps) (c4-rendered-segment-content-hash ns))
                            (string=? (c4-rendered-segment-text ps) (c4-rendered-segment-text ns)))))
              (loop (cdr psegs) (cdr nsegs) (fx+ reused 1) (fx+ rchars (c4-rendered-segment-char-len (car psegs))))
              (let ((rollback-id (if (pair? psegs) (c4-rendered-segment-node-id (car psegs)) #f))
                    (dropped (map c4-rendered-segment-node-id psegs)))
                (c4-kv-diff-plan 'selective-rollback reused rchars dropped nsegs rollback-id #t)))))))
     (else
      (using (pv prev-view :- c4-compiled-view)
        (let loop ((psegs pv.segments) (nsegs nv.segments) (reused 0) (rchars 0))
          (if (and (pair? psegs)
                   (pair? nsegs)
                   (let ((ps (car psegs)) (ns (car nsegs)))
                     (and (equal? (c4-rendered-segment-node-id ps) (c4-rendered-segment-node-id ns))
                          (= (c4-rendered-segment-content-hash ps) (c4-rendered-segment-content-hash ns))
                          (string=? (c4-rendered-segment-text ps) (c4-rendered-segment-text ns)))))
            (loop (cdr psegs) (cdr nsegs) (fx+ reused 1) (fx+ rchars (c4-rendered-segment-char-len (car psegs))))
            (let* ((dropped (map c4-rendered-segment-node-id psegs))
                   (act (cond
                         ((null? psegs) 'prefix-append)
                         (nv.needs-epoch-rebase? 'epoch-rebase)
                         ((fx>= reused pv.spine-len) 'epoch-rebase)
                         (else 'cold-prefill))))
              (c4-kv-diff-plan act reused rchars dropped nsegs
                               (if (pair? psegs) (c4-rendered-segment-node-id (car psegs)) #f)
                               #t)))))))))

;; Perform Lossless Epoch Rebase on `g` for `root-id` (Adversarial Fix #2, Lean Theorem 21):
;;   - Deterministically drops every superseded dead node from parent edges while
;;     keeping the winning override's payload and preserving the immutable C4 Spine!
;;   - Zero lossy LLM compaction; returns the freshly compiled clean `c4-compiled-view`.
(def (c4-graph-epoch-rebase! (g : c4-ctx-graph) root-id)
  => c4-compiled-view
  (using (gr g :- c4-ctx-graph)
    (let* ((before (c4-graph-compile-view g root-id))
           (sup-map (make-hash-table)))
      ;; Map superseded node ID -> winning override node ID (in emission order, later overrides win)
      (for-each
        (lambda (nd)
          (let ((sup (c4-ctx-node-supersedes nd)))
            (when sup (hash-put! sup-map sup (c4-ctx-node-id nd)))))
        (c4-compiled-view-emission-order before))
      (when (fx> (hash-length sup-map) 0)
        ;; Rewrite non-superseded nodes: bypass superseded parents with their parents (spine stays intact!)
        (let ((rewritten (make-hash-table)))
          (hash-for-each
            (lambda (nid nd)
              (unless (hash-get sup-map nid)
                (using (n nd :- c4-ctx-node)
                  (let* ((clean-parents
                          (let loop ((ps n.parents) (acc '()))
                            (if (null? ps)
                              (reverse acc)
                              (let ((p (car ps)))
                                (if (hash-get sup-map p)
                                  ;; Lift superseded node's non-superseded parents so spine remains connected
                                  (let* ((dead-nd (hash-get gr.nodes p))
                                         (lifted (if (c4-ctx-node? dead-nd)
                                                   (filter (lambda (gp) (not (hash-get sup-map gp)))
                                                           (c4-ctx-node-parents dead-nd))
                                                   '())))
                                    (loop (cdr ps) (append (reverse lifted) acc)))
                                  (loop (cdr ps) (cons p acc)))))))
                         (dedup-parents
                          (let loop ((ps clean-parents) (seen '()) (acc '()))
                            (cond
                             ((null? ps) (reverse acc))
                             ((or (equal? (car ps) nid) (member (car ps) seen))
                              (loop (cdr ps) seen acc))
                             (else (loop (cdr ps) (cons (car ps) seen) (cons (car ps) acc))))))
                         (clean-deps (filter (lambda (d) (not (hash-get sup-map d))) n.deps))
                         (clean-sup (if (and n.supersedes (hash-get sup-map n.supersedes)) #f n.supersedes)))
                    (hash-put! rewritten nid
                               (c4-ctx-node n.id n.version n.stratum n.birth-epoch
                                            n.suffix? dedup-parents clean-deps
                                            n.sexpr-ast n.content-hash clean-sup))))))
            gr.nodes)
          (set! gr.nodes rewritten)
          (set! gr.rebase-count (fx+ gr.rebase-count 1))))
      (c4-graph-compile-view g root-id))))

;; Compute hierarchical cumulative content-addressed stratum prefixes for multi-level
;; COW prefix-tree sharing across Sub-Agent swarms (ADR-0008 Model 1 & Lean Thms 24-25).
;; Emits one `c4-stratum-prefix` at each maximal monotone stratum boundary (0, 1, 2, ...).
(def (c4-view-stratum-prefixes (v : c4-compiled-view))
  => :list
  (using (cv v :- c4-compiled-view)
    (let ((segs cv.segments)
          (full cv.full-text))
      (let loop ((xs segs) (cnt 0) (cur-stratum -1) (acc '()))
        (if (null? xs)
          (reverse acc)
          (let* ((seg (car xs))
                 (s (c4-rendered-segment-stratum seg))
                 (end-char (fx+ (c4-rendered-segment-char-offset seg)
                                (c4-rendered-segment-char-len seg)))
                 (next-cnt (fx+ cnt 1))
                 (next-xs (cdr xs))
                 (boundary? (or (null? next-xs)
                                (not (fx= (c4-rendered-segment-stratum (car next-xs)) s)))))
            (if (and boundary? (fx>= s cur-stratum))
              (let ((ph (fnv1a-64-string (substring full 0 end-char))))
                (loop next-xs next-cnt s
                      (cons (c4-stratum-prefix s next-cnt end-char ph) acc)))
              (loop next-xs next-cnt (fxmax cur-stratum s) acc))))))))

;; Closed-form optimal Lossless Epoch-Rebase dead-override trigger ratio (ADR-0008 Model 2):
;;   T* = sqrt(2 * c_p * L_live / (c_a * delta))
;;   r_dead* = (T* * delta) / (L_live + T* * delta), clamped to [0.05, 0.80].
(def (c4-optimal-rebase-threshold (prefill-ms-per-tok : :real)
                                  (attn-ms-per-tok : :real)
                                  (live-toks : :fixnum)
                                  (delta-toks : :fixnum))
  => :flonum
  (let ((cp (exact->inexact prefill-ms-per-tok))
        (ca (exact->inexact attn-ms-per-tok))
        (lv (exact->inexact (fxmax 1 live-toks)))
        (dl (exact->inexact (fxmax 1 delta-toks))))
    (if (or (<= cp 0.0) (<= ca 0.0))
      0.20
      (let* ((t-star (sqrt (/ (* 2.0 cp lv) (* ca dl))))
             (num (* t-star dl))
             (ratio (/ num (+ lv num))))
        (max 0.05 (min 0.80 ratio))))))

(def (c4-graph-view-stats (v : c4-compiled-view))
  (using (cv v :- c4-compiled-view)
    (list (cons 'root-id cv.root-id)
          (cons 'wire-format cv.wire-format)
          (cons 'live-nodes cv.live-node-count)
          (cons 'spine-len cv.spine-len)
          (cons 'dead-overrides cv.dead-override-count)
          (cons 'needs-epoch-rebase cv.needs-epoch-rebase?)
          (cons 'pic-eligible-count (length cv.pic-eligible-ids))
          (cons 'total-chars (string-length cv.full-text)))))
