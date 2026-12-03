;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official Production POO `LanguageLoader.` Entry for C11 / Apple Metal MSL /
;;; NVIDIA CUDA C++ (`compiler/abi/c/parser.ss`).
;;;
;;;   Publishes contract-admitted `c-language` (`LanguageLoaderContract`),
;;;   `parse-c`, ISO C11 §5.1.1.2 Phase-2 `parse-c-phase2` (splicing `\<LF>`
;;;   macro continuations for `.h` headers), `parse-artifact->c-tree`,
;;;   `parse-c->tree`, and `verify-c-tree-roundtrip!` (literal `equal?` CST
;;;   isomorphism proof).

(import (only-in :gerbil-parser/language-support/entry
                 deflanguage-parser-loader
                 language-parser-entry-ref
                 language-metadata-ref)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success?
                 parse-artifact-valid-for-source?
                 parse-artifact-roundtrip
                 parse-artifact-events
                 event-kind
                 token-event-token-kind
                 token-event-lexeme)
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

;;; ISO C11 §5.1.1.2 Translation Phase 2: splice `\<newline>` line continuations
;;; so headers containing multi-line `#define` masks parse cleanly as single directives.
(def (c-splice-line-continuations (src : :string)) => :string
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
  (parse-c (c-splice-line-continuations source)))

;;; =========================================================================
;;; Canonical Replay: `ParseArtifact v1` -> Unified `c/tree.ss` CST
;;; =========================================================================

(def +c-extra-token-kinds+ '(whitespace line-cmt block-cmt))

(def (parse-artifact->c-tree artifact) => c-node
  (unless (parse-artifact-success? artifact)
    (error "Cannot project failed ParseArtifact to c/tree CST" (assq 'diagnostics artifact)))
  (let ((stack '()) (root #f))
    (def (push-child! v)
      (if (pair? stack)
        (let ((top (car stack)))
          (set-car! (cddr top) (cons v (caddr top))))
        (set! root v)))
    (for-each
      (lambda (ev)
        (case (event-kind ev)
          ((start-node)
           (set! stack (cons (list 'node (vector-ref ev 2) '()) stack)))
          ((finish-node)
           (let* ((top (car stack)) (k (cadr top)) (cs (reverse (caddr top))))
             (set! stack (cdr stack))
             (push-child! (make-c-node k cs))))
          ((start-field)
           (set! stack (cons (list 'field (vector-ref ev 1) '()) stack)))
          ((finish-field)
           (let* ((top (car stack)) (fn (cadr top)) (cs (reverse (caddr top))))
             (set! stack (cdr stack))
             (push-child! (make-c-field fn cs))))
          ((token)
           (let ((tk (token-event-token-kind ev))
                 (lx (token-event-lexeme ev)))
             (unless (memq tk +c-extra-token-kinds+)
               (push-child! (make-c-tok tk lx)))))))
      (parse-artifact-events artifact))
    (unless (and (null? stack) (c-node? root))
      (error "ParseArtifact replay did not yield single c-node root"))
    (using (r root :- c-node) r)))

(def (parse-c->tree (source : :string) (phase2? : :boolean := #f)) => c-node
  (let* ((eff (if phase2? (c-splice-line-continuations source) source))
         (art (parse-c eff)))
    (unless (and (parse-artifact-success? art)
                 (parse-artifact-valid-for-source? art eff))
      (error "gerbil-parser c-language rejected source" (assq 'diagnostics art)))
    (parse-artifact->c-tree art)))

;;; Exact tree-level roundtrip proof: Forward `c-node` == Reverse `parse-c` `c-node`!
(def (verify-c-tree-roundtrip! (forward-tree : c-node)) => c-node
  (let* ((src (c-tree->string forward-tree))
         (art (parse-c src)))
    (unless (and (parse-artifact-success? art)
                 (parse-artifact-valid-for-source? art src)
                 (string=? (parse-artifact-roundtrip art) src))
      (error "c/grammar.ss lossless roundtrip failed" (assq 'diagnostics art)))
    (let ((reverse-tree (parse-artifact->c-tree art)))
      (unless (equal? forward-tree reverse-tree)
        (error "Forward c/tree CST and reverse gerbil-parser CST diverged"))
      reverse-tree)))
