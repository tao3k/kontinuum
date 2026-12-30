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
        (only-in :std/string/misc string-trim)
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

(def (ics-evaluate-ascent-closed-ast-audit
       (scored-ds : :list) (question : :string) (phrases : :list)
       max-scopes: (max-sc : :fixnum := 3)) => :list
  (let* ((q-ht (let ((h (make-hash-table)))
                 (for-each (lambda (w) (hash-put! h w #t)) (epistemic-extract-multilingual-atoms question))
                 h))
         (cscopes '()) (schilds '()) (dsibs '()))
    (let lp ((xs scored-ds) (k 0))
      (when (and (pair? xs) (fx< k max-sc))
        (let* ((t (car xs)) (doc (car t)) (sec (cadr t))
               (lns (ics-org-fold-section-lines sec))
               (inv (if (pair? lns) (ics-extract-structural-ast-inventory lns) '()))
               (flds-p (assq 'fields inv))
               (flds (if (and flds-p (pair? (cdr flds-p))) (map %strip-field-bracket-suffix (cdr flds-p)) '())))
          (if (fx>= (length flds) 2)
            (let* ((did (ics-org-fold-document-doc-id doc))
                   (idx (ics-org-fold-section-sec-idx sec))
                   (anc (org-fold-clip-str (string-trim (ics-org-fold-section-anchor sec)) 28))
                   (sid (if (fx> (string-length anc) 0) (string-append did "#" (number->string idx) ":" anc) (string-append did "#" (number->string idx)))))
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
