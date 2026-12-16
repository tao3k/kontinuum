;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official Production POO `LanguageLoader.` & POO/MOP Reverse-Parser (Unparser)
;;; Entry for C11 / Apple Metal MSL / NVIDIA CUDA C++ (`compiler/abi/c/parser.ss`).
;;;
;;;   Publishes contract-admitted `c-language` (`LanguageLoaderContract`),
;;;   `parse-c`, ISO C11 §5.1.1.2 Phase-2 `parse-c-phase2` (splicing `\<LF>`
;;;   macro continuations for `.h` headers), native `gerbil-parser` POO/MOP
;;;   `KontCUnparserPolicy.` (`UnparserPolicyClass` over `CStyleUnparserPolicy.`),
;;;   1:1 bijection `c-tree->syntax-node` / `syntax-node->c-tree`,
;;;   `unparse-c-tree`, `unparse-c-artifact`, `parse-artifact->c-tree`,
;;;   `parse-c->tree`, and `verify-c-tree-roundtrip!` (dual `c-tree` + native
;;;   `gerbil-parser` CST isomorphism proof).

(import (only-in :clan/poo/object .def .@ .call object? force-object)
        (only-in :clan/poo/mop .defmethod)
        (only-in :gerbil-parser/language-support/entry
                 deflanguage-parser-loader
                 language-parser-entry-ref
                 language-metadata-ref)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success?
                 parse-artifact-valid-for-source?
                 parse-artifact-roundtrip)
        (only-in :gerbil-parser/src/runtime/token
                 token? token-kind token-lexeme)
        (only-in :gerbil-parser/execution/unparse
                 syntax-node? syntax-node-kind syntax-node-children
                 syntax-field? syntax-field-name syntax-field-children
                 cst-node cst-field cst-tok
                 cst-strip-extras cst-structural-equal?
                 parse-artifact->cst parse-artifact->source-fast
                 CStyleUnparserPolicy.
                 emit-cst-node emit-cst-node$clos-generic emit-cst-inline-items
                 cst->string unparse-artifact verify-cst-roundtrip!)
        (only-in :gerbil-parser/language-support/unparse/objects
                 UnparserPolicyClass)
        ./grammar
        ./tree)

(export (import: ./grammar)
        c-language
        c-language-grammar
        +c-language-version+
        +c-syntax-contract+
        parse-c
        c-splice-line-continuations
        parse-c-phase2
        ;; Native `gerbil-parser` POO/MOP Reverse-Parser (Unparser) surface
        c-syntax-item?
        KontCUnparserPolicy.
        c-tree->syntax-node
        syntax-node->c-tree
        unparse-c-tree
        unparse-c-artifact
        parse-artifact->c-tree
        parse-c->tree
        verify-c-tree-roundtrip!)

(deflanguage-parser-loader c-language
  (grammar c-syntax)
  (parse parse-c)
  (slots metadata: '((language . "c")
                     (version . "c11-msl-cuda-v1")
                     (contract . "c11-msl-cuda.v1")
                     (grammar-format . concise-dsl))))

(def c-language-grammar
  (language-parser-entry-ref c-language 'descriptor))

(def +c-language-version+
  (language-metadata-ref (language-parser-entry-ref c-language 'metadata) 'version))

(def +c-syntax-contract+
  (language-metadata-ref (language-parser-entry-ref c-language 'metadata) 'contract))

(def (%assert-safe-c-source! src (ctx : :string)) => :string
  (unless (string? src)
    (error (string-append ctx ": expected C source string") src))
  (let ((n (string-length src)))
    (let lp ((i 0))
      (when (fx< i n)
        (when (char=? (string-ref src i) #\nul)
          (error (string-append ctx ": embedded NUL byte in C source") i))
        (lp (fx+ i 1)))))
  src)

;;; ISO C11 §5.1.1.2 Translation Stage 2: splice `\<newline>` line continuations
;;; so headers containing multi-line `#define` masks parse cleanly as single directives.
(def (c-splice-line-continuations (src : :string)) => :string
  (%assert-safe-c-source! src "c-splice-line-continuations")
  (let ((n (string-length src))
        (out (open-output-string)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref src i)))
          (cond
            ((and (char=? ch #\\) (fx< (fx+ i 1) n) (char=? (string-ref src (fx+ i 1)) #\newline))
             (lp (fx+ i 2)))
            ((and (char=? ch #\\) (fx< (fx+ i 2) n)
                  (char=? (string-ref src (fx+ i 1)) #\return)
                  (char=? (string-ref src (fx+ i 2)) #\newline))
             (lp (fx+ i 3)))
            (else
             (write-char ch out)
             (lp (fx+ i 1)))))))
    (get-output-string out)))

(def (parse-c-phase2 (source : :string))
  (%assert-safe-c-source! source "parse-c-phase2")
  (parse-c (c-splice-line-continuations source)))

;;; =========================================================================
;;; Native `gerbil-parser` POO/MOP Unparser Policy (`KontCUnparserPolicy.`)
;;; =========================================================================

(.def (KontCUnparserPolicy. @ CStyleUnparserPolicy.)
  policy-id: 'kontinuum-c11-msl-cuda
  indent-width: 4
  word-kinds: '(identifier number keyword)
  punct-kind: 'punctuation
  skip-extras: '(whitespace line-cmt block-cmt)
  block-nodes: '(Block)
  line-nodes: '(DirectiveItem CommentItem BlankLine UsingDecl StructDecl
                TypedefStructDecl StaticAssertDecl SharedDecl ConstStaticArrayStmt
                VarDeclStmt IfStmt ForStmt WhileStmt ReturnStmt ContinueStmt
                BreakStmt ExprStmt InlineFnDecl KernelDecl)
  unary-nodes: '(UnaryExpr))

;; Validate `KontCUnparserPolicy.` against `gerbil-parser`'s `UnparserPolicyContract`
;; and eagerly materialize all POO slots for race-free concurrent reads.
((.@ UnparserPolicyClass .validate) KontCUnparserPolicy.)
(force-object KontCUnparserPolicy.)

(def (%emit-kont-struct-node policy node depth out)
  (let ((pad   (.call policy .indent-str depth))
        (ipad  (.call policy .indent-str (fx+ depth 1))))
    (write-string pad out)
    (let lp ((rem (syntax-node-children node)))
      (when (pair? rem)
        (let ((x (car rem)))
          (cond
            ((and (syntax-node? x) (eq? (syntax-node-kind x) 'StructField))
             (write-string ipad out)
             (emit-cst-inline-items policy (syntax-node-children x) out)
             (write-char #\newline out)
             (lp (cdr rem)))
            ((and (token? x) (string=? (token-lexeme x) "{"))
             (write-string " {\n" out)
             (lp (cdr rem)))
            ((and (token? x) (string=? (token-lexeme x) "}"))
             (write-string pad out)
             (emit-cst-inline-items policy rem out)
             (write-char #\newline out))
            (else
             (emit-cst-inline-items policy (list x) out)
             (when (and (pair? (cdr rem))
                        (not (and (token? (cadr rem))
                                  (string=? (token-lexeme (cadr rem)) "{"))))
               (write-char #\space out))
             (lp (cdr rem)))))))))

(.defmethod (emit-cst-node (policy (prototype KontCUnparserPolicy.))
                           (kind (eql 'StructDecl))
                           node depth out)
  (%emit-kont-struct-node policy node depth out))

(.defmethod (emit-cst-node (policy (prototype KontCUnparserPolicy.))
                           (kind (eql 'TypedefStructDecl))
                           node depth out)
  (%emit-kont-struct-node policy node depth out))

;;; =========================================================================
;;; Lossless 1:1 Bijection: Kontinuum `c/tree` CST <-> `gerbil-parser` CST
;;; =========================================================================

(def +c-extra-token-kinds+ '(whitespace line-cmt block-cmt))

(def (c-syntax-item? item) => :boolean
  (if (or (c-node? item) (c-field? item) (c-tok? item)
          (syntax-node? item) (syntax-field? item) (token? item))
    #t #f))

(def (c-tree->syntax-node item)
  (cond
    ((c-node? item)
     (let ((chs (c-node-children item)))
       (unless (list? chs)
         (error "c-tree->syntax-node: c-node children must be a list" chs))
       (cst-node (c-node-kind item)
                 (map c-tree->syntax-node chs))))
    ((c-field? item)
     (let ((chs (c-field-children item)))
       (unless (list? chs)
         (error "c-tree->syntax-node: c-field children must be a list" chs))
       (cst-field (c-field-name item)
                  (map c-tree->syntax-node chs))))
    ((c-tok? item)
     (cst-tok (c-tok-kind item) (c-tok-lexeme item)))
    ((or (syntax-node? item) (syntax-field? item) (token? item))
     item)
    (else
     (error "Expected c-tree or gerbil-parser CST item" item))))

(def (syntax-node->c-tree item)
  (cond
    ((syntax-node? item)
     (let ((chs (syntax-node-children item)))
       (unless (list? chs)
         (error "syntax-node->c-tree: syntax-node children must be a list" chs))
       (make-c-node (syntax-node-kind item)
                    (let lp ((xs chs) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (let ((ch (car xs)))
                          (if (and (token? ch) (memq (token-kind ch) +c-extra-token-kinds+))
                            (lp (cdr xs) acc)
                            (lp (cdr xs) (cons (syntax-node->c-tree ch) acc)))))))))
    ((syntax-field? item)
     (let ((chs (syntax-field-children item)))
       (unless (list? chs)
         (error "syntax-node->c-tree: syntax-field children must be a list" chs))
       (make-c-field (syntax-field-name item)
                     (let lp ((xs chs) (acc '()))
                       (if (null? xs)
                         (reverse acc)
                         (let ((ch (car xs)))
                           (if (and (token? ch) (memq (token-kind ch) +c-extra-token-kinds+))
                             (lp (cdr xs) acc)
                             (lp (cdr xs) (cons (syntax-node->c-tree ch) acc)))))))))
    ((token? item)
     (make-c-tok (token-kind item) (token-lexeme item)))
    ((or (c-node? item) (c-field? item) (c-tok? item))
     item)
    (else
     (error "Expected gerbil-parser CST item" item))))

;;; Canonical Replay via `gerbil-parser`'s native `parse-artifact->cst`!
(def (parse-artifact->c-tree artifact) => c-node
  (unless (and (pair? artifact) (parse-artifact-success? artifact))
    (error "Cannot project failed ParseArtifact to c/tree CST"
           (if (pair? artifact) (assq 'diagnostics artifact) artifact)))
  (let ((root (syntax-node->c-tree (.call KontCUnparserPolicy. .from-artifact artifact))))
    (unless (c-node? root)
      (error "ParseArtifact replay did not yield single c-node root"))
    (using (r root :- c-node) r)))

(def (parse-c->tree (source : :string) (phase2? : :boolean := #f)) => c-node
  (%assert-safe-c-source! source "parse-c->tree")
  (let* ((eff (if phase2? (c-splice-line-continuations source) source))
         (art (parse-c eff)))
    (unless (and (parse-artifact-success? art)
                 (parse-artifact-valid-for-source? art eff))
      (error "gerbil-parser c-language rejected source" (assq 'diagnostics art)))
    (parse-artifact->c-tree art)))

;;; Reverse-parse (unparse) ANY `c-node` or `gerbil-parser` `syntax-node` via POO/MOP `KontCUnparserPolicy.`.
(def (unparse-c-tree tree (policy KontCUnparserPolicy.)) => :string
  (unless (or (c-node? tree) (syntax-node? tree))
    (error "unparse-c-tree: expected c-node or syntax-node root" tree))
  (unless (object? policy)
    (error "unparse-c-tree: expected unparser policy object" policy))
  (let ((cst (if (c-node? tree) (c-tree->syntax-node tree) tree)))
    (:- (.call policy .unparse cst) :string)))

(def (unparse-c-artifact artifact (policy KontCUnparserPolicy.)) => :string
  (unless (and (pair? artifact) (parse-artifact-success? artifact))
    (error "unparse-c-artifact: expected successful ParseArtifact" artifact))
  (unless (object? policy)
    (error "unparse-c-artifact: expected unparser policy object" policy))
  (:- (unparse-artifact artifact policy) :string))

;;; Dual exact tree-level roundtrip proof:
;;;   1. Forward `c-tree->string` -> `parse-c` -> literal `equal?` `c-tree` isomorphism
;;;   2. Native `gerbil-parser` POO/MOP `KontCUnparserPolicy.` (`unparse-c-tree`) ->
;;;      `parse-c` -> `cst-structural-equal?` isomorphism!
(def (verify-c-tree-roundtrip! (forward-tree : c-node)) => c-node
  (let* ((src (c-tree->string forward-tree))
         (art (parse-c src)))
    (unless (and (parse-artifact-success? art)
                 (parse-artifact-valid-for-source? art src)
                 (string=? (parse-artifact->source-fast art) src))
      (error "c/grammar.ss lossless roundtrip failed" (assq 'diagnostics art)))
    (let ((reverse-tree (parse-artifact->c-tree art)))
      (unless (equal? forward-tree reverse-tree)
        (error "Forward c/tree CST and reverse gerbil-parser CST diverged"))
      ;; Prove native `gerbil-parser` POO/MOP reverse-parse (`KontCUnparserPolicy.`) roundtrip!
      (let* ((native-cst (c-tree->syntax-node reverse-tree))
             (unparsed   (unparse-c-tree native-cst KontCUnparserPolicy.))
             (art2       (parse-c unparsed)))
        (unless (and (parse-artifact-success? art2)
                     (parse-artifact-valid-for-source? art2 unparsed))
          (error "gerbil-parser KontCUnparserPolicy. unparse failed re-parse"
                 (assq 'diagnostics art2)))
        (let ((native-cst2 (.call KontCUnparserPolicy. .from-artifact art2)))
          (unless (cst-structural-equal? native-cst native-cst2)
            (error "gerbil-parser KontCUnparserPolicy. CST structural roundtrip diverged"))))
      reverse-tree)))
