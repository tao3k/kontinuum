;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-ast.ss` (RFC-0004 §3.4 `:gerbil-parser` Native Public Surface)
;;;
;;; End-to-End Two-Stage Structural Coarse-to-Fine `<think>` Engine built 100% on
;;; `:gerbil-parser`'s official contract-validated public surface (ZERO hand-rolled
;;; string formatters, ZERO character-length span counters, ZERO `substring` byte bugs,
;;; ZERO 1-hop ad-hoc recursion):
;;;   1. Official `LanguageLoader.` & Conformance Corpus (`:gerbil-parser/language-support/*`):
;;;      `deflanguage-parser-loader thought-graph-language` (`parse-thought-graph`,
;;;      `LanguageLoaderContract`), `parse-iso-bnf-source`, and `defsyntax-corpus
;;;      thought-graph-fixtures` (including multi-byte UTF-8 `<think>` lemmas).
;;;   2. Native POO/MOP Unparser Policy (`:gerbil-parser/execution/unparse` &
;;;      `:gerbil-parser/language-support/unparse/objects`):
;;;      `ThoughtGraphUnparserPolicy.` (`@ CStyleUnparserPolicy.`, validated by
;;;      `UnparserPolicyClass`), `cst-node` / `cst-field` / `cst-tok`, `cst->string`,
;;;      `unparse-artifact`, and `verify-cst-roundtrip!` (`cst-structural-equal?`).
;;;   3. Native CST Projection & Exact UTF-8 Byte Spans (`parse-artifact->cst`):
;;;      `parse-thought-graph->holes` and `render-thought-graph-ast-document` extract
;;;      exact UTF-8 `[syntax-node-start, syntax-node-end)` spans via `cst-node-of?`,
;;;      `cst-find-field`, `cst-field-first-sym`, and `cst-field-first-lex`.
;;;   4. Contract-Admitted Fold-Graph Projection (`:gerbil-parser/graph-support/projection`):
;;;      `ThoughtGraphProjection` (`make-graph-projection` / `make-graph-node` /
;;;      `make-graph-field`), `fold-graph-catalog`, and `graph-projection-digest`.
;;;   5. POO Graph Query & Transitive Lineage (`:gerbil-parser/graph-support/{query,syntax}`):
;;;      `make-graph-query-context`, `graph-query-lineage?` (multi-hop cycle-safe DAG
;;;      ancestry), `graph-query-select` (`'descendant-of`), `graph-query-map`, and
;;;      `GraphSyntaxProgram.` / `graph-syntax-program->source`.
;;;   6. Verified UTF-8 Span Editing & Bi-Directional Incremental CST `R0`
;;;      (`:gerbil-parser/graph-support/edit` + `derive-incremental-r0-cst-spans`):
;;;      `span-edit-replace`, `span-edits-normalize`, `utf8-byte-slice`, and
;;;      `apply-span-edits/verified` (`SpanEditResult`) driving 6-Guard `R0` prefix +
;;;      causally-orthogonal suffix preservation at 0-DRAM.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving imports, ZERO `Any`.

(import :std/encoding/json
        (only-in :clan/poo/object .def .o .@ .cc .call)
        (only-in :clan/poo/mop .defmethod)
        (only-in :clan/poo/type define-type Type. Symbol Or Exactly)
        (only-in :gerbil-parser/language-support/entry
                 deflanguage-parser-loader
                 language-parser-entry-ref
                 language-metadata-ref)
        (only-in :gerbil-parser/language-support/fixture
                 defsyntax-corpus
                 syntax-fixture-source
                 syntax-fixture-expected-status)
        (only-in :gerbil-parser/language-support/interface
                 parse-iso-bnf-source
                 iso-bnf-source?
                 iso-bnf-source-digest)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success?
                 parse-artifact-valid-for-source?)
        (only-in :gerbil-parser/execution/unparse
                 syntax-node?
                 syntax-node-kind
                 syntax-node-start
                 syntax-node-end
                 syntax-node-children
                 syntax-field?
                 syntax-field-children
                 cst-node
                 cst-field
                 cst-tok
                 cst-node-of?
                 cst-find-field
                 cst-field-first-lex
                 cst-field-first-sym
                 cst-structural-equal?
                 parse-artifact->cst
                 CStyleUnparserPolicy.
                 emit-cst-node
                 emit-cst-node$clos-generic
                 emit-cst-item
                 emit-cst-inline-items
                 cst->string
                 unparse-artifact
                 verify-cst-roundtrip!)
        (only-in :gerbil-parser/graph-support/projection
                 make-graph-field
                 make-graph-node
                 make-graph-projection
                 graph-projection?
                 fold-graph-catalog
                 graph-projection-digest)
        (only-in :gerbil-parser/graph-support/query
                 make-graph-query-context
                 graph-query-context?
                 graph-query-lineage?
                 graph-query-select
                 graph-query-map)
        (only-in :gerbil-parser/graph-support/syntax
                 GraphSyntaxNode.
                 GraphSyntaxStep.
                 GraphSyntaxPath.
                 GraphSyntaxProperty.
                 GraphSyntaxLiteral.
                 GraphSyntaxEquals.
                 GraphSyntaxProjection.
                 GraphSyntaxProgram.
                 graph-syntax-program?
                 graph-syntax-program->source)
        (only-in :gerbil-parser/graph-support/edit
                 span-edit-replace
                 span-edits-normalize
                 utf8-byte-slice
                 apply-span-edits/verified
                 span-edit-result?)
        "packs.ss"
        "types.ss"
        "registry.ss"
        "engine.ss"
        "grammar-frontends.ss" :std/sync/atomic)

(export
  thought-graph-language
  thought-graph-language-grammar
  +thought-graph-language-version+
  +thought-graph-syntax-contract+
  parse-thought-graph
  +thought-graph-ast-iso-bnf+
  thought-graph-iso-bnf-catalog
  +thought-graph-iso-bnf-digest+
  thought-graph-fixtures
  +thought-graph-ast-corpus-samples+
  compile-thought-graph-ast-r1-grammar!
  (struct-out thought-ast-hole)
  (struct-out thought-ast-r0-splice-plan)
  ThoughtAstHoleType
  ThoughtHoleKindType
  ThoughtGraphUnparserPolicy.
  thought-hole->cst-node
  thought-goal->cst-node
  thought-holes->cst
  format-thought-ast-hole-clause
  unparse-thought-graph-cst
  unparse-thought-graph-artifact
  verify-thought-graph-roundtrip!
  parse-thought-graph->holes
  render-thought-graph-ast-document
  ThoughtGraphProjection
  thought-graph-fold-catalog
  +thought-graph-projection-digest+
  build-thought-graph-query-context
  thought-hole-depends-transitively?
  select-thought-culprit-descendants
  select-thought-holes-by-status
  thought-culprit-cone-query-program
  thought-culprit-cone-query-source
  thought-holes-disjoint-mcone?
  partition-thought-ast-mcone-waves
  verify-thought-ast-suffix-cone-orthogonality
  apply-thought-ast-culprit-edit/verified
  repair-thought-ast-culprit-r0 thought-graph-ast-fault-count reset-thought-graph-ast-fault-count!)
(def *thought-graph-ast-fault-count* (make-atomic-fxbox 0)) (def (thought-graph-ast-fault-count) => :fixnum (atomic-fxbox-ref *thought-graph-ast-fault-count* (memory-order acquire))) (def (reset-thought-graph-ast-fault-count!) => :void (atomic-fxbox-set! *thought-graph-ast-fault-count* 0 (memory-order release)) (void)) (def (%thought-graph-ast-record-fault! _e) (atomic-fxbox-fetch-add! *thought-graph-ast-fault-count* 1 (memory-order relaxed)) (void))

;; ============================================================================
;; 1. Official `:gerbil-parser` LanguageLoader, ISO-BNF Catalog & Syntax Corpus
;; ============================================================================

(deflanguage-parser-loader thought-graph-language
  (grammar thought-graph-ast-syntax)
  (parse parse-thought-graph)
  (slots metadata: '((language . "thought-graph-ast")
                     (version . "rfc-0004")
                     (contract . "thought-graph-ast")
                     (grammar-format . concise-dsl))))

(def thought-graph-language-grammar
  (language-parser-entry-ref thought-graph-language 'descriptor))

(def +thought-graph-language-version+
  (language-metadata-ref (language-parser-entry-ref thought-graph-language 'metadata) 'version))

(def +thought-graph-syntax-contract+
  (language-metadata-ref (language-parser-entry-ref thought-graph-language 'metadata) 'contract))

(def +thought-graph-ast-iso-bnf+
  (string-append
    "<thought_doc> ::= thought <lbrace> <hole_list> <goal_decl> <rbrace>\n"
    "<hole_list> ::= <hole_decl> <hole_list> | <hole_decl>\n"
    "<hole_decl> ::= hole <identifier> = <lbrack> <dep_list> <rbrack> : <hole_state> ;\n"
    "<dep_list> ::= <identifier> , <dep_list> | <identifier>\n"
    "<hole_state> ::= pending | solved ( <str> ) | culprit ( <str> )\n"
    "<goal_decl> ::= goal <identifier> = <lbrack> <dep_list> <rbrack> ;\n"
    "<lbrace> ::= LBRACE\n"
    "<rbrace> ::= RBRACE\n"
    "<lbrack> ::= LBRACK\n"
    "<rbrack> ::= RBRACK\n"
    "<identifier> ::= IDENT\n"
    "<str> ::= STR\n"))

(def +thought-graph-ast-iso-bnf-overrides+
  '((lbrace     . (literal "{"))
    (rbrace     . (literal "}"))
    (lbrack     . (literal "["))
    (rbrack     . (literal "]"))
    (identifier . (token ident))
    (str        . (token str))))

(def thought-graph-iso-bnf-catalog
  (parse-iso-bnf-source
    "thought-graph-ast"
    +thought-graph-language-version+
    "rfc-0004"
    +thought-graph-ast-iso-bnf+))

(def +thought-graph-iso-bnf-digest+
  (iso-bnf-source-digest thought-graph-iso-bnf-catalog))

(defsyntax-corpus thought-graph-fixtures
  (identity "thought-graph-ast" "rfc-0004" "thought-graph-ast")
  (accepted
    ("thought/coarse-skeleton-pending" coarse-skeleton-pending
     (text "thought {\n  hole g1 = [root] : pending;\n  goal g2 = [g1];\n}")
     ThoughtDoc (HoleDecl PendingHole GoalDecl))
    ("thought/culprit-and-disjoint-suffix" culprit-and-disjoint-suffix
     (text "thought {\n  hole g1 = [root] : solved(\"x_nonzero\");\n  hole g2 = [g1] : culprit(\"div_zero\");\n  hole g3 = [g1] : solved(\"bound_ok\");\n  goal g4 = [g1, g2, g3];\n}")
     ThoughtDoc (HoleDecl SolvedHole CulpritHole GoalDecl))
    ("thought/utf8-math-cjk-lemma" utf8-math-cjk-lemma
     (text "thought {\n  hole g1 = [root] : solved(\"分母 x ≠ 0 ∧ ΔlnZ = 0\");\n  hole g2 = [g1] : culprit(\"零除冲突 ⊥\");\n  hole g3 = [g1] : solved(\"上界收敛 ≤ 152KiB\");\n  goal g4 = [g2, g3];\n}")
     ThoughtDoc (HoleDecl SolvedHole CulpritHole GoalDecl)))
  (rejected
    ("thought/reject-missing-goal" reject-missing-goal
     (text "thought { hole g1 = [root] : pending; }"))
    ("thought/reject-prose-monologue" reject-prose-monologue
     (text "Wait, let me rethink step 1 before concluding..."))))

(def +thought-graph-ast-corpus-samples+
  (let lp ((xs thought-graph-fixtures) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let ((fx (car xs)))
        (if (eq? (syntax-fixture-expected-status fx) 'accepted)
          (lp (cdr xs) (cons (syntax-fixture-source fx) acc))
          (lp (cdr xs) acc))))))

(def (compile-thought-graph-ast-r1-grammar!
       (gid : :symbol := 'thought-graph-ast-bnf)
       promote-hard?: (promote-hard? : :boolean := #t)
       reg:           (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (compile-iso-bnf-r1-grammar!
    gid
    +thought-graph-ast-iso-bnf+
    entrypoint:     'thought_doc
    rule-overrides: +thought-graph-ast-iso-bnf-overrides+
    corpus-samples: +thought-graph-ast-corpus-samples+
    promote-hard?:  promote-hard?
    source-layer:   'base-profile
    reg:            reg))

;; ============================================================================
;; 2. Domain Records & Native POO/MOP Unparser (`ThoughtGraphUnparserPolicy.`)
;; ============================================================================

(defstruct thought-ast-hole
  ((id                   : :symbol)
   (deps                 : :list)
   (cone-mask            : :fixnum)
   (effect-irreversible? : :boolean)
   (byte-start           : :fixnum)
   (byte-end             : :fixnum)
   (status               : :symbol)
   (payload              : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-ast-hole)

(defstruct thought-ast-r0-splice-plan
  ((admitted?               : :boolean)
   (prefix-admitted?        : :boolean)
   (suffix-admitted?        : :boolean)
   (reject-reason           : :symbol)
   (reused-prefix-tokens    : :fixnum)
   (preserved-suffix-tokens : :fixnum)
   (edit-start-byte         : :fixnum)
   (edit-delete-len         : :fixnum)
   (prefix-str              : :string)
   (suffix-str              : :string)
   (repaired-source         : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-ast-r0-splice-plan)

(define-type (ThoughtAstHoleType @ Type.)
  identity: 'runtime.decode/thought-ast-hole
  .element?: thought-ast-hole?)

(define-type ThoughtHoleKindType
  (Or (Exactly 'root) (Exactly 'pending) (Exactly 'solved) (Exactly 'culprit)))

(.def (ThoughtGraphUnparserPolicy. @ CStyleUnparserPolicy.)
  policy-id: 'kontinuum-thought-graph-ast
  indent-width: 2
  word-kinds: '(identifier str keyword)
  punct-kind: 'punctuation
  spaced-ops: '("=" ":")
  kw-space-after: '("thought" "hole" "goal")
  skip-extras: '(whitespace)
  block-nodes: '()
  line-nodes: '(HoleDecl GoalDecl)
  unary-nodes: '())

(.defmethod (emit-cst-node (policy (prototype ThoughtGraphUnparserPolicy.))
                           (kind (eql 'ThoughtDoc))
                           node depth out)
  (let ((pad   (.call policy .indent-str depth))
        (inner (fx+ depth 1)))
    (write-string pad out)
    (write-string "thought {\n" out)
    (for-each
      (lambda (ch)
        (when (or (syntax-field? ch) (syntax-node? ch))
          (emit-cst-item policy ch inner out)))
      (syntax-node-children node))
    (write-string pad out)
    (write-string "}" out)))

(def (%deps->cst-items (deps : :list)) => :list
  (let ((eff (if (pair? deps) deps '(root))))
    (:- (let lp ((xs (cdr eff))
                 (acc (list (cst-tok 'identifier (symbol->string (:- (car eff) :symbol))))))
          (if (null? xs)
            (reverse acc)
            (lp (cdr xs)
                (cons (cst-tok 'identifier (symbol->string (:- (car xs) :symbol)))
                      (cons (cst-tok 'punctuation ",") acc)))))
        :list)))

(def (%hole-state->cst-node (status : :symbol) (payload : :string))
  (cond
    ((eq? status 'solved)
     (cst-node 'SolvedHole
               (list (cst-tok 'identifier "solved")
                     (cst-tok 'punctuation "(")
                     (cst-field 'lemma (list (cst-tok 'str (:- (write-json 'string payload) :string))))
                     (cst-tok 'punctuation ")"))))
    ((eq? status 'culprit)
     (cst-node 'CulpritHole
               (list (cst-tok 'identifier "culprit")
                     (cst-tok 'punctuation "(")
                     (cst-field 'conflict (list (cst-tok 'str (:- (write-json 'string payload) :string))))
                     (cst-tok 'punctuation ")"))))
    (else
     (cst-node 'PendingHole (list (cst-tok 'identifier "pending"))))))

(def (thought-hole->cst-node (h : thought-ast-hole))
  (using (x h :- thought-ast-hole)
    (cst-node 'HoleDecl
              (list (cst-tok 'identifier "hole")
                    (cst-field 'id (list (cst-tok 'identifier (symbol->string x.id))))
                    (cst-tok 'punctuation "=")
                    (cst-tok 'punctuation "[")
                    (cst-field 'deps (%deps->cst-items x.deps))
                    (cst-tok 'punctuation "]")
                    (cst-tok 'punctuation ":")
                    (cst-field 'state (list (%hole-state->cst-node x.status x.payload)))
                    (cst-tok 'punctuation ";")))))

(def (thought-goal->cst-node (goal-id : :symbol) (goal-deps : :list))
  (cst-node 'GoalDecl
            (list (cst-tok 'identifier "goal")
                  (cst-field 'id (list (cst-tok 'identifier (symbol->string goal-id))))
                  (cst-tok 'punctuation "=")
                  (cst-tok 'punctuation "[")
                  (cst-field 'deps (%deps->cst-items goal-deps))
                  (cst-tok 'punctuation "]")
                  (cst-tok 'punctuation ";"))))

(def (thought-holes->cst (holes : :list) (goal-id : :symbol) (goal-deps : :list))
  (cst-node 'ThoughtDoc
            (list (cst-tok 'identifier "thought")
                  (cst-tok 'punctuation "{")
                  (cst-field 'holes (map thought-hole->cst-node holes))
                  (cst-field 'target (list (thought-goal->cst-node goal-id goal-deps)))
                  (cst-tok 'punctuation "}"))))

(def (format-thought-ast-hole-clause (h : thought-ast-hole)
                                     (policy ThoughtGraphUnparserPolicy.)) => :string
  (let ((out (open-output-string)))
    (emit-cst-inline-items policy (list (thought-hole->cst-node h)) out)
    (get-output-string out)))

(def (unparse-thought-graph-cst cst (policy ThoughtGraphUnparserPolicy.)) => :string
  (:- (cst->string cst policy) :string))

(def (unparse-thought-graph-artifact artifact (policy ThoughtGraphUnparserPolicy.)) => :string
  (:- (unparse-artifact artifact policy) :string))

(def (verify-thought-graph-roundtrip! source-or-cst
                                      (policy ThoughtGraphUnparserPolicy.)) => :string
  (:- (verify-cst-roundtrip! parse-thought-graph source-or-cst policy) :string))

;; ============================================================================
;; 3. Native CST Projection & Exact UTF-8 `[syntax-node-start, syntax-node-end)` Spans
;; ============================================================================

(def (%decode-quoted-str-lexeme lex-opt) => :string
  (if (and (string? lex-opt) (fx>= (string-length lex-opt) 2))
    (:- (with-catch
          (lambda (_e) (%thought-graph-ast-record-fault! _e) (substring lex-opt 1 (fx- (string-length lex-opt) 1)))
          (lambda ()
            (let ((v (read-json (open-input-string lex-opt))))
              (if (string? v) (:- v :string) ""))))
        :string)
    ""))

(def (%extract-cst-deps-syms deps-fld) => :list
  (if (not (syntax-field? deps-fld))
    '()
    (:- (let lp ((xs (syntax-field-children deps-fld)) (acc '()))
          (if (null? xs)
            (reverse acc)
            (let ((ch (car xs)))
              (if (and (vector? ch)
                       (fx= (vector-length ch) 4)
                       (eq? (vector-ref ch 0) 'identifier)
                       (string? (vector-ref ch 1)))
                (lp (cdr xs) (cons (string->symbol (vector-ref ch 1)) acc))
                (lp (cdr xs) acc)))))
        :list)))

(def (%extract-hole-state-from-cst state-fld)
  (let ((st-node (and (syntax-field? state-fld)
                      (let lp ((xs (syntax-field-children state-fld)))
                        (cond
                          ((null? xs) #f)
                          ((syntax-node? (car xs)) (car xs))
                          (else (lp (cdr xs))))))))
    (cond
      ((and st-node (cst-node-of? st-node 'SolvedHole))
       (let ((lf (cst-find-field (syntax-node-children st-node) 'lemma)))
         (values 'solved (%decode-quoted-str-lexeme (cst-field-first-lex lf)))))
      ((and st-node (cst-node-of? st-node 'CulpritHole))
       (let ((cf (cst-find-field (syntax-node-children st-node) 'conflict)))
         (values 'culprit (%decode-quoted-str-lexeme (cst-field-first-lex cf)))))
      (else
       (values 'pending "")))))

(def (parse-thought-graph->holes (source : :string)
                                 (meta-holes : :list := '()))
  (let ((art (parse-thought-graph source)))
    (unless (and (parse-artifact-success? art)
                 (parse-artifact-valid-for-source? art source))
      (error "gerbil-parser thought-graph-language rejected source" source))
    (let* ((root       (parse-artifact->cst art))
           (r-children (syntax-node-children root))
           (holes-fld  (cst-find-field r-children 'holes))
           (target-fld (cst-find-field r-children 'target))
           (meta-tbl   (let ((ht (make-hash-table-eq)))
                         (for-each
                           (lambda (mh)
                             (when (thought-ast-hole? mh)
                               (hash-put! ht (thought-ast-hole-id (:- mh thought-ast-hole)) mh)))
                           meta-holes)
                         ht))
           (holes
             (if (not (syntax-field? holes-fld))
               '()
               (let lp ((xs (syntax-field-children holes-fld)) (acc '()))
                 (if (null? xs)
                   (reverse acc)
                   (let ((nd (car xs)))
                     (if (not (cst-node-of? nd 'HoleDecl))
                       (lp (cdr xs) acc)
                       (let* ((chs   (syntax-node-children nd))
                              (hid   (or (cst-field-first-sym (cst-find-field chs 'id)) 'unknown))
                              (deps  (%extract-cst-deps-syms (cst-find-field chs 'deps)))
                              (prev  (hash-get meta-tbl hid))
                              (cmask (if prev (thought-ast-hole-cone-mask (:- prev thought-ast-hole)) 0))
                              (irrev (if prev (thought-ast-hole-effect-irreversible? (:- prev thought-ast-hole)) #f)))
                         (let-values (((st pay)
                                       (%extract-hole-state-from-cst (cst-find-field chs 'state))))
                           (lp (cdr xs)
                               (cons (make-thought-ast-hole
                                       hid deps cmask irrev
                                       (:- (syntax-node-start nd) :fixnum)
                                       (:- (syntax-node-end nd) :fixnum)
                                       st pay)
                                     acc)))))))))))
      (let* ((goal-nd   (and (syntax-field? target-fld)
                             (let lp ((xs (syntax-field-children target-fld)))
                               (cond
                                 ((null? xs) #f)
                                 ((cst-node-of? (car xs) 'GoalDecl) (car xs))
                                 (else (lp (cdr xs)))))))
             (g-chs     (if goal-nd (syntax-node-children goal-nd) '()))
             (goal-id   (or (and goal-nd (cst-field-first-sym (cst-find-field g-chs 'id))) 'goal))
             (goal-deps (if goal-nd (%extract-cst-deps-syms (cst-find-field g-chs 'deps)) '())))
        (values holes goal-id goal-deps root)))))

(def (render-thought-graph-ast-document (holes : :list)
                                        (goal-id : :symbol)
                                        (goal-deps : :list)
                                        (policy ThoughtGraphUnparserPolicy.))
  (let* ((doc-cst (thought-holes->cst holes goal-id goal-deps))
         (doc-str (verify-thought-graph-roundtrip! doc-cst policy)))
    (let-values (((spanned _gid _gdeps _root)
                  (parse-thought-graph->holes doc-str holes)))
      (values doc-str spanned))))

;; ============================================================================
;; 4. Contract-Admitted Fold-Graph Projection (`:gerbil-parser/graph-support/projection`)
;; ============================================================================

(def ThoughtGraphProjection
  (make-graph-projection
    (list
      (make-graph-node 'ThoughtDoc "thought" "document" '())
      (make-graph-node 'HoleDecl "subgoal" "hole"
        (list (make-graph-field 'Identifier "hole_ids" 'each)
              (make-graph-field 'String "payload" 'append-or-empty)))
      (make-graph-node 'PendingHole "state" "pending" '())
      (make-graph-node 'SolvedHole "state" "solved"
        (list (make-graph-field 'String "lemma" 'append)))
      (make-graph-node 'CulpritHole "state" "culprit"
        (list (make-graph-field 'String "conflict" 'append)))
      (make-graph-node 'GoalDecl "target" "goal"
        (list (make-graph-field 'Identifier "goal_ids" 'each))))))

(def thought-graph-fold-catalog
  (fold-graph-catalog thought-graph-language-grammar ThoughtGraphProjection))

(def +thought-graph-projection-digest+
  (graph-projection-digest thought-graph-language-grammar ThoughtGraphProjection))

;; ============================================================================
;; 5. POO Graph Query, Transitive DAG Lineage & `M-Cone` Wave Packing
;; ============================================================================

(def (%compute-anchor-cone-ids (holes : :list) anchor-opt)
  (let ((ht (make-hash-table-eq)))
    (when (symbol? anchor-opt)
      (hash-put! ht anchor-opt #t)
      (let fixpoint ()
        (let ((changed? #f))
          (for-each
            (lambda (x)
              (using (h (:- x thought-ast-hole) :- thought-ast-hole)
                (when (and (not (hash-get ht h.id))
                           (let lp ((ds h.deps))
                             (cond
                               ((null? ds) #f)
                               ((hash-get ht (car ds)) #t)
                               (else (lp (cdr ds))))))
                  (hash-put! ht h.id #t)
                  (set! changed? #t))))
            holes)
          (when changed? (fixpoint)))))
    ht))

(def (build-thought-graph-query-context (holes : :list)
                                        anchor: (anchor-opt #f))
  (let* ((known-tbl (let ((ht (make-hash-table-eq)))
                      (hash-put! ht 'root #t)
                      (for-each
                        (lambda (x)
                          (hash-put! ht (thought-ast-hole-id (:- x thought-ast-hole)) #t))
                        holes)
                      ht))
         (cone-tbl  (%compute-anchor-cone-ids holes anchor-opt))
         (root-rec  (make-thought-ast-hole 'root '() 0 #f 0 0 'root ""))
         (records   (cons root-rec
                          (filter
                            (lambda (x)
                              (not (eq? (thought-ast-hole-id (:- x thought-ast-hole)) 'root)))
                            holes)))
         (choose-parent
           (lambda (rec)
             (using (h (:- rec thought-ast-hole) :- thought-ast-hole)
               (if (eq? h.id 'root)
                 #f
                 (let* ((valid-deps (filter (lambda (d) (and (symbol? d) (hash-get known-tbl d)))
                                            h.deps))
                        (cone-hit   (let lp ((ds valid-deps))
                                      (cond
                                        ((null? ds) #f)
                                        ((hash-get cone-tbl (car ds)) (car ds))
                                        (else (lp (cdr ds)))))))
                   (cond
                     (cone-hit cone-hit)
                     ((pair? valid-deps) (car valid-deps))
                     (else 'root))))))))
    (make-graph-query-context
      ThoughtAstHoleType
      Symbol
      ThoughtHoleKindType
      (.o (records := records)
          (id-of := thought-ast-hole-id)
          (parent-of := choose-parent)
          (kind-of := thought-ast-hole-status)))))

(def (thought-hole-depends-transitively? (holes : :list)
                                         (ancestor-id : :symbol)
                                         (descendant-id : :symbol)) => :boolean
  (if (eq? ancestor-id descendant-id)
    #f
    (let ((ctx (build-thought-graph-query-context holes anchor: ancestor-id)))
      (and (graph-query-lineage? ctx ancestor-id descendant-id) #t))))

(def (select-thought-culprit-descendants (holes : :list)
                                         (culprit-id : :symbol)
                                         (status-kind : :symbol := 'solved)) => :list
  (let ((ctx (build-thought-graph-query-context holes anchor: culprit-id)))
    (:- (graph-query-select ctx status-kind 'root 'descendant-of (list culprit-id) (lambda (_r) #t)) :list)))

(def (select-thought-holes-by-status (holes : :list)
                                     (status-kind : :symbol)
                                     (pred (lambda (_r) #t))) => :list
  (:- (graph-query-map (build-thought-graph-query-context holes) status-kind pred) :list))

(def (thought-culprit-cone-query-program (culprit-id : :symbol))
  (let* ((c-node (.cc GraphSyntaxNode. binding: 'c label: 'HoleDecl))
         (s-node (.cc GraphSyntaxNode. binding: 's label: 'HoleDecl))
         (step   (.cc GraphSyntaxStep. relation: 'DEPENDS_ON target: s-node next: #f))
         (path   (.cc GraphSyntaxPath. start: c-node next: step))
         (whr    (.cc GraphSyntaxEquals.
                      left:  (.cc GraphSyntaxProperty. binding: 'c property: 'id)
                      right: (.cc GraphSyntaxLiteral. literal-kind: 'symbol value: culprit-id)))
         (proj2  (.cc GraphSyntaxProjection.
                      expression: (.cc GraphSyntaxProperty. binding: 's property: 'status)
                      next: #f))
         (proj1  (.cc GraphSyntaxProjection.
                      expression: (.cc GraphSyntaxProperty. binding: 's property: 'id)
                      next: proj2)))
    (.cc GraphSyntaxProgram. match: path where: whr project: proj1)))

(def (thought-culprit-cone-query-source (culprit-id : :symbol)) => :string
  (:- (graph-syntax-program->source (thought-culprit-cone-query-program culprit-id)) :string))

(def (thought-holes-disjoint-mcone? (h1 : thought-ast-hole)
                                    (h2 : thought-ast-hole)
                                    (all-holes : :list := '())) => :boolean
  (using ((a h1 :- thought-ast-hole)
          (b h2 :- thought-ast-hole))
    (let ((scope (if (pair? all-holes) all-holes (list h1 h2))))
      (and (not (eq? a.id b.id))
           (not (thought-hole-depends-transitively? scope a.id b.id))
           (not (thought-hole-depends-transitively? scope b.id a.id))
           (fx= (bitwise-and a.cone-mask b.cone-mask) 0)
           (not (and a.effect-irreversible? b.effect-irreversible?))))))

(def (partition-thought-ast-mcone-waves (holes : :list)) => :list
  (let* ((ctx        (build-thought-graph-query-context holes))
         (solved-ids (cons 'root
                           (map (lambda (r) (thought-ast-hole-id (:- r thought-ast-hole)))
                                (graph-query-map ctx 'solved (lambda (_r) #t)))))
         (ready      (graph-query-map
                       ctx 'pending
                       (lambda (x)
                         (using (h (:- x thought-ast-hole) :- thought-ast-hole)
                           (let dep-ok? ((ds h.deps))
                             (cond
                               ((null? ds) #t)
                               ((memq (car ds) solved-ids) (dep-ok? (cdr ds)))
                               (else #f))))))))
    (:- (let pack-waves ((rem ready) (waves '()))
          (if (null? rem)
            (reverse waves)
            (let pick ((xs rem) (wave '()) (deferred '()))
              (if (null? xs)
                (pack-waves (reverse deferred) (cons (reverse wave) waves))
                (let ((cand (:- (car xs) thought-ast-hole)))
                  (if (let all-disjoint? ((ws wave))
                        (cond
                          ((null? ws) #t)
                          ((thought-holes-disjoint-mcone? cand (:- (car ws) thought-ast-hole) holes)
                           (all-disjoint? (cdr ws)))
                          (else #f)))
                    (pick (cdr xs) (cons cand wave) deferred)
                    (pick (cdr xs) wave (cons cand deferred))))))))
        :list)))

(def (verify-thought-ast-suffix-cone-orthogonality (culprit : thought-ast-hole)
                                                   (suffix-holes : :list)
                                                   (all-holes : :list := '())) => :boolean
  (using (c culprit :- thought-ast-hole)
    (let* ((scope (if (pair? all-holes) all-holes (cons culprit suffix-holes)))
           (ctx   (build-thought-graph-query-context scope anchor: c.id)))
      (:- (let lp ((xs suffix-holes))
            (if (null? xs)
              #t
              (using (sh (:- (car xs) thought-ast-hole) :- thought-ast-hole)
                (if (and (not (eq? c.id sh.id))
                         (not (graph-query-lineage? ctx c.id sh.id))
                         (fx= (bitwise-and c.cone-mask sh.cone-mask) 0))
                  (lp (cdr xs))
                  #f))))
          :boolean))))

;; ============================================================================
;; 6. Verified UTF-8 `SpanEdit` & Bi-Directional Incremental CST `R0` Repair
;; ============================================================================

(def (apply-thought-ast-culprit-edit/verified (prev-source : :string)
                                              (culprit : thought-ast-hole)
                                              replacement-hole-or-clause
                                              (policy ThoughtGraphUnparserPolicy.))
  (using (c culprit :- thought-ast-hole)
    (let* ((rep-str (if (thought-ast-hole? replacement-hole-or-clause)
                      (format-thought-ast-hole-clause
                        (:- replacement-hole-or-clause thought-ast-hole) policy)
                      (:- replacement-hole-or-clause :string)))
           (u8      (string->utf8 prev-source))
           (total   (u8vector-length u8)))
      (if (or (fx< c.byte-start 0)
              (fx< c.byte-end c.byte-start)
              (fx> c.byte-end total))
        (values #f -1 0 rep-str #f)
        (with-catch
          (lambda (_e) (%thought-graph-ast-record-fault! _e) (values #f -1 0 rep-str #f))
          (lambda ()
            (let* ((ed    (span-edit-replace c.byte-start c.byte-end rep-str
                                             label: (symbol->string c.id)))
                   (eds   (span-edits-normalize total (list ed)))
                   (res   (apply-span-edits/verified
                            prev-source eds
                            (lambda (next-src)
                              (let ((art (parse-thought-graph next-src)))
                                (unless (and (parse-artifact-success? art)
                                             (parse-artifact-valid-for-source? art next-src))
                                  (error "ThoughtGraphAST SpanEdit failed parse verification"
                                         next-src))
                                art)))))
              (values (and (span-edit-result? res) (.@ res verified?) #t)
                      c.byte-start
                      (fx- c.byte-end c.byte-start)
                      rep-str
                      res))))))))

(def (repair-thought-ast-culprit-r0
       parser-mach
       (prev-source : :string)
       (culprit-hole : thought-ast-hole)
       replacement-hole-or-clause
       (suffix-holes : :list)
       (pinned-snapshot : grammar-turn-snapshot)
       bpe-codec
       (overlay : AspMarlinSnapshotIface)
       (cone-id : :string := "thought-ast-cone")
       all-holes:    (all-holes : :list := '())
       world-epoch:  (world-epoch : :fixnum := 1)
       policy-epoch: (policy-epoch : :fixnum := 1)
       asp-gen:      (asp-gen : :fixnum := 1)
       sealed-vt:    (sealed-vt : :fixnum := 100)
       sealed-kt:    (sealed-kt : :fixnum := 100)
       from-0ulp?:   (from-0ulp? : :boolean := #t))
  => thought-ast-r0-splice-plan
  (let-values (((edit-ok? edit-start edit-del rep-str edit-res)
                (apply-thought-ast-culprit-edit/verified
                  prev-source culprit-hole replacement-hole-or-clause)))
    (if (not edit-ok?)
      (make-thought-ast-r0-splice-plan
        #f #f #f 'invalid-culprit-byte-span 0 0 -1 0 "" "" prev-source)
      (let ((repaired-src (:- (.@ edit-res source) :string))
            (cone-orth?   (verify-thought-ast-suffix-cone-orthogonality
                            culprit-hole suffix-holes all-holes)))
        (let-values (((pfx-rcpt sfx-rcpt _inc-alist pfx-str sfx-str)
                      (derive-incremental-r0-cst-spans
                        parser-mach prev-source edit-start edit-del rep-str
                        pinned-snapshot bpe-codec cone-id
                        world-epoch: world-epoch policy-epoch: policy-epoch asp-gen: asp-gen
                        sealed-vt: sealed-vt sealed-kt: sealed-kt from-0ulp?: from-0ulp?)))
          (let* ((pfx-vd (and pfx-rcpt (verify-six-guard-cst-r0-reuse pfx-rcpt pinned-snapshot overlay)))
                 (pfx-ok? (and pfx-vd (cst-r0-reuse-verdict-admitted? pfx-vd) #t))
                 (pfx-n   (if pfx-ok? (s32vector-length (cst-r0-reuse-verdict-tokens pfx-vd)) 0))
                 (sfx-vd  (and cone-orth? sfx-rcpt
                               (verify-six-guard-cst-r0-reuse sfx-rcpt pinned-snapshot overlay)))
                 (sfx-ok? (and cone-orth? sfx-vd (cst-r0-reuse-verdict-admitted? sfx-vd) #t))
                 (sfx-n   (if sfx-ok? (s32vector-length (cst-r0-reuse-verdict-tokens sfx-vd)) 0))
                 (reason  (cond
                            ((and pfx-ok? sfx-ok?) 'bi-directional-r0-admitted)
                            ((not cone-orth?)      'suffix-cone-overlaps-culprit)
                            (pfx-ok?               'prefix-only-r0-admitted)
                            (pfx-vd                (cst-r0-reuse-verdict-reason pfx-vd))
                            (else                  'incremental-r0-rejected))))
            (make-thought-ast-r0-splice-plan
              (or pfx-ok? sfx-ok?) pfx-ok? sfx-ok? reason pfx-n sfx-n edit-start edit-del
              (if pfx-ok? pfx-str "") (if sfx-ok? sfx-str "") repaired-src)))))))
