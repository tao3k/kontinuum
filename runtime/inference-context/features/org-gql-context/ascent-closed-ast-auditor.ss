;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/ascent-closed-ast-auditor
;;;
;;; Native `:gerbil-ascent` Closed-AST Direct-Adjacency (`adjacent_no_mid`) Verifier:
;;;   - Inspects top matched L2 sections carrying structured AST `fields`,
;;;   - Feeds `ast_closed_scope`, `ast_scope_child`, and ordered `dom_next_sibling`
;;;     directly into `$LAB`'s `evaluate-ascent-ontology-closure`,
;;;   - Emits `ADJACENT_WHY_NOT` proof rows ONLY when BOTH adjacent field names
;;;     match distinct atoms/phrases in the query (0 bloat on ordinary queries,
;;;     0 execution on plain multilingual chat).

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms)
        "./org-fold-atomic-store.ss"
        "./open-ontology-gql-contract.ss"
        "./structural-ast-scope-projector.ss")

(export AscentClosedAstAuditor. ics-evaluate-ascent-closed-ast-audit)
(declare (block) (standard-bindings) (extended-bindings))

(.def AscentClosedAstAuditor.
  feature-name: 'ascent-closed-ast-auditor
  lean-submodule: 'HierarchicalAstScopeClosureSafety
  ascent-adjacent-whynot-backed?: #t
  plain-prose-identity?: #t
  zero-nl-phrase-hardcoding?: #t
  zero-regex?: #t)

(def (%strip-field-bracket-suffix (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0))
      (cond ((fx>= i n) (string-trim s))
            ((char=? (string-ref s i) #\[) (string-trim (substring s 0 i)))
            (else (lp (fx+ i 1)))))))

(def (%field-matches-query? (fld : :string) (q-atoms-ht : :t) (q-phs : :list)) => :boolean
  (let* ((clean (%strip-field-bracket-suffix fld))
         (as (epistemic-extract-multilingual-atoms clean))
         (tot (length as))
         (hit (let lp ((xs as) (c 0))
                (if (null? xs) c
                  (lp (cdr xs) (if (and (fx>= (string-length (car xs)) 3) (hash-key? q-atoms-ht (car xs))) (fx+ c 1) c))))))
    (and (fx>= (string-length clean) 2) (fx> tot 0)
         (or (let lp ((ps q-phs))
               (and (pair? ps)
                    (or (string-ci=? clean (car ps))
                        (and (fx>= (string-length (car ps)) 3) (fx<= (string-length clean) (fx+ (string-length (car ps)) 6))
                             (org-fold-ci-contains? clean (car ps)))
                        (lp (cdr ps)))))
             (and (fx> hit 0) (fx>= (fx* hit 2) tot))))))

(def (%extract-closed-option-rows (sid : :string) (inv : :list) (q-ht : :t) (q-phs : :list)) => :list
  (let ((opt-p (assq 'options inv)))
    (if (not (and opt-p (pair? (cdr opt-p))))
      '()
      (let lp ((xs (cdr opt-p)) (cur-hdr #f) (cur-its '()) (rows '()))
        (let ((flush (lambda (hdr its acc)
                       (if (and hdr (fx>= (length its) 2) (fx<= (length its) 10))
                         (let* ((n (string-length hdr))
                                (cpos (let sc ((i 1)) (cond ((fx>= i n) #f) ((char=? (string-ref hdr i) #\:) i) (else (sc (fx+ i 1))))))
                                (lbl  (if (and cpos (fx< (fx+ cpos 1) (fx- n 1))) (string-trim (substring hdr (fx+ cpos 1) (fx- n 1))) ""))
                                (named? (and (fx>= (string-length lbl) 2)
                                             (not (org-fold-ci-contains? lbl "combobox '"))
                                             (not (org-fold-ci-contains? lbl "disabled=true"))))
                                (lbl-hit? (or (let lm ((as (epistemic-extract-multilingual-atoms lbl)))
                                                (and (pair? as)
                                                     (let ((a (car as)))
                                                       (or (and (fx>= (string-length a) 3) (hash-key? q-ht a))
                                                           (and (fx>= (string-length a) 4)
                                                                (let ((ok #f)) (hash-for-each (lambda (qw _v) (when (and (fx>= (string-length qw) (string-length a)) (string-ci=? (substring qw 0 (string-length a)) a)) (set! ok #t))) q-ht) ok))
                                                           (lm (cdr as))))))
                                              (let lp2 ((ps q-phs)) (and (pair? ps) (or (org-fold-ci-contains? lbl (car ps)) (lp2 (cdr ps)))))))
                                (opt-hits (let ((seen (make-hash-table)) (c 0))
                                            (for-each (lambda (it) (for-each (lambda (w) (when (and (fx>= (string-length w) 4) (hash-key? q-ht w) (not (hash-key? seen w))) (hash-put! seen w #t) (set! c (fx+ c 1)))) (epistemic-extract-multilingual-atoms (%strip-field-bracket-suffix it)))) its) c))
                                (hit? (and named? (or lbl-hit? (fx>= opt-hits 2)))))
                           (if hit?
                             (cons (list "CLOSED_OPTION_SET" sid
                                         (string-append "EXHAUSTIVE_DOM_OPTIONS (" (number->string (length its)) ")")
                                         (string-append hdr " ONLY has: " (string-join (reverse its) " | ") " (no other options exist in this control)"))
                                   acc)
                             acc))
                         acc))))
          (cond
            ((null? xs) (reverse (flush cur-hdr cur-its rows)))
            ((and (fx>= (string-length (car xs)) 3) (char=? (string-ref (car xs) 0) #\[)
                  (or (org-fold-ci-contains? (car xs) "[combobox:") (org-fold-ci-contains? (car xs) "[menu:")))
             (lp (cdr xs) (car xs) '() (flush cur-hdr cur-its rows)))
            ((and (fx>= (string-length (car xs)) 3) (char=? (string-ref (car xs) 0) #\[))
             (lp (cdr xs) #f '() (flush cur-hdr cur-its rows)))
            (cur-hdr (lp (cdr xs) cur-hdr (cons (car xs) cur-its) rows))
            (else (lp (cdr xs) #f '() rows))))))))

(def (ics-evaluate-ascent-closed-ast-audit
       (scored-ds : :list) (question : :string) (phrases : :list)
       max-scopes: (max-sc : :fixnum := 3) sec-by-key: (sht : :t := #f)) => :list
  (let* ((q-ht (let ((h (make-hash-table)))
                 (for-each (lambda (w) (hash-put! h w #t)) (epistemic-extract-multilingual-atoms question))
                 h))
         (cscopes '()) (schilds '()) (dsibs '()) (opt-rows '()) (fld-rows '()) (seen-opt (make-hash-table)))
    (let lp ((xs scored-ds) (k 0))
      (when (pair? xs)
        (let* ((t (car xs)) (doc (car t)) (sec (cadr t))
               (lns (ics-org-fold-section-lines sec))
               (inv (if (pair? lns) (ics-extract-structural-ast-inventory lns) '()))
               (did (ics-org-fold-document-doc-id doc))
               (idx (ics-org-fold-section-sec-idx sec))
               (anc (org-fold-clip-str (string-trim (ics-org-fold-section-anchor sec)) 28))
               (sid (if (fx> (string-length anc) 0) (string-append did "#" (number->string idx) ":" anc) (string-append did "#" (number->string idx))))
               (flds-p (assq 'fields inv))
               (flds (if (and flds-p (pair? (cdr flds-p))) (map %strip-field-bracket-suffix (cdr flds-p)) '())))
          (for-each (lambda (r)
                      (let ((rk (string-downcase (cadddr r))))
                        (when (and (not (hash-key? seen-opt rk)) (fx< (length opt-rows) 1))
                          (hash-put! seen-opt rk #t)
                          (set! opt-rows (cons r opt-rows)))))
                    (%extract-closed-option-rows sid inv q-ht phrases))
          ;; Pure W3C-ARIA Closed Field-Boundary Certificate: when current page has exact cardinality 1 field
          ;; and its immediate navigation successor has >=3 fields on a DIFFERENT page anchor, certify the boundary!
          (when (and (hash-table? sht) (null? fld-rows) (fx= (length flds) 1))
            (let* ((nxt (hash-ref sht (org-fold-sec-key did (fx+ idx 1)) #f))
                   (nlns (and nxt (ics-org-fold-section-lines nxt)))
                   (nanc (if nxt (org-fold-clip-str (string-trim (ics-org-fold-section-anchor nxt)) 28) "")))
              (when (and nxt (pair? nlns) (not (string-ci=? anc nanc)))
                (let* ((ninv (ics-extract-structural-ast-inventory nlns))
                       (nf-p (assq 'fields ninv))
                       (nflds (if (and nf-p (pair? (cdr nf-p))) (cdr nf-p) '())))
                  (when (fx>= (length nflds) 3)
                    (set! fld-rows
                      (list (list "CLOSED_FIELD_BOUNDARY" sid "EXACT_PAGE_FIELDS (1)"
                                  (string-append "Current page ONLY has 1 textbox: '" (car flds)
                                                 "' (the " (number->string (length nflds)) " form fields appear ONLY on separate page ["
                                                 nanc "] after " (org-fold-clip-str (ics-org-fold-section-heading nxt) 28) ")")))))))))
          (if (and (fx< k max-sc) (fx>= (length flds) 2))
            (begin
              (set! cscopes (cons sid cscopes))
              (for-each (lambda (f) (set! schilds (cons (cons sid f) schilds))) flds)
              (let lp-s ((fs flds))
                (when (and (pair? fs) (pair? (cdr fs)))
                  (when (and (not (string-ci=? (car fs) (cadr fs)))
                             (%field-matches-query? (car fs) q-ht phrases)
                             (%field-matches-query? (cadr fs) q-ht phrases))
                    (set! dsibs (cons (list sid (car fs) (cadr fs)) dsibs)))
                  (lp-s (cdr fs))))
              (lp (cdr xs) (fx+ k 1)))
            (lp (cdr xs) k)))))
    (let ((adj-rows
           (if (null? dsibs) '()
             (let* ((crec (evaluate-ascent-ontology-closure
                            (make-base-ascent-ontology-spec)
                            ast-closed-scopes: (reverse cscopes)
                            ast-scope-children: (reverse schilds)
                            dom-next-siblings: (reverse dsibs)))
                    (adjs (ascent-ontology-closure-receipt-adjacent-whynot-pairs crec))
                    (seen (make-hash-table)) (rows '()))
               (for-each
                 (lambda (a)
                   (let ((k (string-append (string-downcase (cadr a)) "|" (string-downcase (caddr a)))))
                     (unless (hash-key? seen k)
                       (hash-put! seen k #t)
                       (set! rows (cons (list "ADJACENT_WHY_NOT" (car a) "REFUTED_DIRECTLY_ADJACENT"
                                              (string-append "0 fields between '" (cadr a) "' and '" (caddr a) "' (directly adjacent)"))
                                        rows)))))
                 adjs)
               (reverse rows)))))
      (append adj-rows (reverse opt-rows) fld-rows))))
