;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Agent-Core Co-Designed C4-Linearized Graph-Native KV Compiler (ADR-0007).
;;;
;;; Delegates pure canonicalization, FNV-1a hashing, wire projection, native
;;; Gerbil `:gerbil/runtime/c3` (`c4-linearize*`) linearization, and lossless
;;; epoch-rebase parent-lifting to the single-source `compiler/stratum-graph-kv/core.ss`
;;; module shared directly with `server/graph-kv-serve.ss`, and layers sealed
;;; Gerbil-POO contracts (`types.ss`) + Gerbil-Ascent Datalog analysis (`relations.ss`).

(import "./core.ss"
        "./types.ss"
        "./relations.ss")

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

(def (c4-render-node-wire (node : c4-ctx-node) (wire-format : :symbol))
  => :string
  (using (nd node :- c4-ctx-node)
    (c4-render-node-wire-fields nd.id nd.version nd.supersedes nd.sexpr-ast wire-format)))

;; ============================================================================
;; 1. Versioned Agent-Core DAG Construction & Stratified C4 Linearization
;; ============================================================================

(def (create-c4-ctx-graph (opts : :list))
  => c4-ctx-graph
  (let ((fmt (cond ((assq 'wire-format opts) => cdr) (else 'compact-canonical)))
        (mdr (cond ((assq 'max-dead-ratio opts) => cdr) (else 0.20))))
    (unless (memq fmt '(compact-canonical sorted-json canonical-sexpr))
      (error "Invalid C4 wire-format" fmt))
    (unless (and (real? mdr) (finite? mdr) (> mdr 0.0) (<= mdr 1.0))
      (error "Invalid C4 max-dead-ratio (must be finite in (0, 1])" mdr))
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
  (when (fx< version 0)
    (error "Invalid C4 node version (must be non-negative)" id version))
  (when (fx< stratum 0)
    (error "Invalid C4 node stratum (must be non-negative)" id stratum))
  (when (and supersedes (equal? supersedes id))
    (error "C4 node cannot supersede itself" id))
  (using (gr g :- c4-ctx-graph)
    (let* ((existing (hash-get gr.nodes id))
           (epoch (if (c4-ctx-node? existing)
                    (c4-ctx-node-birth-epoch existing)
                    (let ((e gr.next-epoch))
                      (set! gr.next-epoch (fx+ e 1))
                      e)))
           (canon (string-append (c4-id->canonical-str id)
                                 "@v" (number->string version)
                                 "|" (c4-sexpr->canonical-string sexpr-ast)))
           (chash (c4-fnv1a-64-string canon))
           (node (c4-ctx-node id version stratum epoch suffix? parents deps sexpr-ast chash supersedes)))
      (hash-put! gr.nodes id node)
      node)))

(def (c4-graph-override-node! (g : c4-ctx-graph)
                              delta-id
                              target-id
                              (version : :fixnum)
                              (parents : :list)
                              sexpr-ast)
  => c4-ctx-node
  (when (equal? delta-id target-id)
    (error "C4 override delta-id cannot equal target-id" delta-id))
  (using (gr g :- c4-ctx-graph)
    (let ((target (hash-get gr.nodes target-id)))
      (unless (c4-ctx-node? target)
        (error "Cannot override unknown C4 graph node" target-id))
      (let* ((eff-parents (if (member target-id parents) parents (cons target-id parents)))
             (deps (list target-id)))
        (c4-graph-add-node! g delta-id version 4 #f eff-parents deps sexpr-ast target-id)))))

(def (lookup-node (g : c4-ctx-graph) id)
  => c4-ctx-node
  (using (gr g :- c4-ctx-graph)
    (let ((nd (hash-get gr.nodes id)))
      (unless (c4-ctx-node? nd)
        (error "Unknown node referenced in C4 context DAG" id))
      nd)))

(def (compute-c4-precedence-list (g : c4-ctx-graph) root-id)
  => :list
  (using (gr g :- c4-ctx-graph)
    (c4-linearize-node-table
      gr.nodes root-id
      c4-ctx-node-id c4-ctx-node-stratum c4-ctx-node-birth-epoch
      c4-ctx-node-content-hash c4-ctx-node-suffix? c4-ctx-node-parents)))

;; ============================================================================
;; 2. Gerbil-Ascent Relational Graph Analysis (Invalidation & PIC Gate)
;; ============================================================================

(def (c4-graph-analyze-relations (g : c4-ctx-graph)
                                 (mutated-ids : :list)
                                 (view-bindings : :list)
                                 (session-spines : :list))
  => c4-relational-report
  (c4-ascent-analyze-graph g mutated-ids view-bindings session-spines))

(def (c4-graph-invalidated-nodes (g : c4-ctx-graph) (changed-ids : :list))
  => :list
  (c4-relational-report-invalidated-nodes
    (c4-ascent-analyze-graph g changed-ids '() '())))

(def (c4-graph-pic-eligible-nodes (g : c4-ctx-graph))
  => :list
  (c4-relational-report-pic-eligible-nodes
    (c4-ascent-analyze-graph g '() '() '())))

;; ============================================================================
;; 3. View Compilation, Transition Diff Planning & Lossless Epoch Rebase
;; ============================================================================

(def (c4-graph-compile-view (g : c4-ctx-graph) root-id)
  => c4-compiled-view
  (using (gr g :- c4-ctx-graph)
    (let* ((mro-ids (compute-c4-precedence-list g root-id))
           (emit-ids (reverse mro-ids))
           (emit-nodes (map (lambda (id) (lookup-node g id)) emit-ids))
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
              root-id gr.wire-format emit-nodes spine-len (reverse segs)
              (apply string-append (reverse parts)) dead-cnt live-cnt needs-rebase? pic-ids)
            (let* ((nd (car ns))
                   (txt (c4-render-node-wire nd gr.wire-format))
                   (tlen (string-length txt))
                   (seg (c4-rendered-segment
                          (c4-ctx-node-id nd) (c4-ctx-node-version nd)
                          (c4-ctx-node-stratum nd) (c4-ctx-node-suffix? nd)
                          (c4-ctx-node-content-hash nd) txt offset tlen)))
              (loop (cdr ns) (fx+ offset tlen) (cons seg segs) (cons txt parts)))))))))

(def (c4-graph-plan-transition (g : c4-ctx-graph) prev-view (next-view : c4-compiled-view) (mutated-ids : :list))
  => c4-kv-diff-plan
  (using (nv next-view :- c4-compiled-view)
    (cond
     ((not (c4-compiled-view? prev-view))
      (c4-kv-diff-plan 'cold-prefill 0 0 '() nv.segments #f #t))
     ((pair? mutated-ids)
      (let* ((inv-ids (c4-graph-invalidated-nodes g mutated-ids))
             (inv-tbl (make-hash-table)))
        (for-each (lambda (id) (hash-put! inv-tbl id #t)) inv-ids)
        (using (pv prev-view :- c4-compiled-view)
          (let loop ((psegs pv.segments) (nsegs nv.segments) (reused 0) (rchars 0))
            (if (and (pair? psegs) (pair? nsegs)
                     (let ((ps (car psegs)) (ns (car nsegs)))
                       (and (not (hash-get inv-tbl (c4-rendered-segment-node-id ps)))
                            (equal? (c4-rendered-segment-node-id ps) (c4-rendered-segment-node-id ns))
                            (= (c4-rendered-segment-content-hash ps) (c4-rendered-segment-content-hash ns))
                            (string=? (c4-rendered-segment-text ps) (c4-rendered-segment-text ns)))))
              (loop (cdr psegs) (cdr nsegs) (fx+ reused 1) (fx+ rchars (c4-rendered-segment-char-len (car psegs))))
              (c4-kv-diff-plan 'selective-rollback reused rchars
                               (map c4-rendered-segment-node-id psegs) nsegs
                               (if (pair? psegs) (c4-rendered-segment-node-id (car psegs)) #f) #t))))))
     (else
      (using (pv prev-view :- c4-compiled-view)
        (let loop ((psegs pv.segments) (nsegs nv.segments) (reused 0) (rchars 0))
          (if (and (pair? psegs) (pair? nsegs)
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
                               (if (pair? psegs) (c4-rendered-segment-node-id (car psegs)) #f) #t)))))))))

(def (c4-graph-epoch-rebase! (g : c4-ctx-graph) root-id)
  => c4-compiled-view
  (using (gr g :- c4-ctx-graph)
    (let* ((before (c4-graph-compile-view g root-id))
           (emit-ids (map c4-ctx-node-id (c4-compiled-view-emission-order before))))
      (let-values (((rewritten did-rebase?)
                    (c4-epoch-rebase-node-table
                      gr.nodes emit-ids
                      c4-ctx-node-parents c4-ctx-node-deps c4-ctx-node-supersedes
                      (lambda (nd parents deps sup)
                        (using (n nd :- c4-ctx-node)
                          (c4-ctx-node n.id n.version n.stratum n.birth-epoch
                                       n.suffix? parents deps n.sexpr-ast n.content-hash sup))))))
        (when did-rebase?
          (set! gr.nodes rewritten)
          (set! gr.rebase-count (fx+ gr.rebase-count 1))))
      (c4-graph-compile-view g root-id))))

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
              (let ((ph (c4-fnv1a-64-string (substring full 0 end-char))))
                (loop next-xs next-cnt s
                      (cons (c4-stratum-prefix s next-cnt end-char ph) acc)))
              (loop next-xs next-cnt (fxmax cur-stratum s) acc))))))))

(def (c4-optimal-rebase-threshold (prefill-ms-per-tok : :real)
                                  (attn-ms-per-tok : :real)
                                  (live-toks : :fixnum)
                                  (delta-toks : :fixnum))
  => :flonum
  (let ((cp (exact->inexact prefill-ms-per-tok))
        (ca (exact->inexact attn-ms-per-tok))
        (lv (exact->inexact (fxmax 1 live-toks)))
        (dl (exact->inexact (fxmax 1 delta-toks))))
    (if (or (not (finite? cp)) (not (finite? ca)) (<= cp 0.0) (<= ca 0.0))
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
