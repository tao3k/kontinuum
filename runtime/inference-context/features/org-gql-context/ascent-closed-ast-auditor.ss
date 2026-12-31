;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native `:gerbil-ascent` Closed-AST Verifier emitting structured Org-table
;;; proof rows (`ADJACENT_WHY_NOT`, `CLOSED_OPTION_SET`, `CLOSED_FIELD_BOUNDARY`)
;;; with zero hardcoded prose warnings or natural-language dictionaries.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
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

(def (%index-of-char (s : :string) (ch : :char) (start : :fixnum := 0))
  (def n (string-length s))
  (let scan ((i start))
    (cond ((fx>= i n) #f)
          ((char=? (string-ref s i) ch) i)
          (else (scan (fx1+ i))))))

(def (%strip-bracket-suffix (s : :string)) => :string
  (cond ((%index-of-char s #\[) => (lambda (pos) (string-trim (substring s 0 pos))))
        (else (string-trim s))))

(def (%anchor-title-only (anc : :string) (cap : :fixnum := 28)) => :string
  (def t (string-trim anc))
  (def n (string-length t))
  (def base
    (let scan ((i 0))
      (cond ((fx> (fx+ i 3) n) t)
            ((string=? (substring t i (fx+ i 3)) " | ") (string-trim (substring t 0 i)))
            (else (scan (fx1+ i))))))
  (org-fold-clip-str base cap))

(def (%atom-matches-query? (atom : :string) (q-ht : :t)) => :boolean
  (or (hash-key? q-ht atom)
      (and (fx>= (string-length atom) 4)
           (let ((alen (string-length atom)) (hit? #f))
             (hash-for-each
               (lambda (qw _v)
                 (when (and (fx>= (string-length qw) alen)
                            (string-ci=? (substring qw 0 alen) atom))
                   (set! hit? #t)))
               q-ht)
             hit?))))

(def (%field-matches-query? (fld : :string) (q-ht : :t) (q-phs : :list)) => :boolean
  (def clean (%strip-bracket-suffix fld))
  (def atoms (epistemic-extract-multilingual-atoms clean))
  (def tot (length atoms))
  (def (phrase-hit? p)
    (or (string-ci=? clean p)
        (and (fx>= (string-length p) 3)
             (fx<= (string-length clean) (fx+ (string-length p) 6))
             (org-fold-ci-contains? clean p))))
  (def hit
    (length (filter (lambda (a) (and (fx>= (string-length a) 3) (hash-key? q-ht a))) atoms)))
  (and (fx>= (string-length clean) 2)
       (fx> tot 0)
       (or (ormap phrase-hit? q-phs)
           (and (fx> hit 0) (fx>= (fx* hit 2) tot)))))

;; Extracts closed option sets (`[combobox:...]` / `[menu:...]`) as pure structured AST rows.
(def (%extract-closed-option-rows (sid : :string) (inv : :list) (q-ht : :t) (q-phs : :list)) => :list
  (def (header-label hdr)
    (def n (string-length hdr))
    (alet (cpos (%index-of-char hdr #\: 1))
      (and (fx< (fx1+ cpos) (fx1- n))
           (string-trim (substring hdr (fx1+ cpos) (fx1- n))))))
  (def (count-opt-hits its)
    (def seen (make-hash-table))
    (for-each
      (lambda (it)
        (for-each
          (lambda (w)
            (when (and (fx>= (string-length w) 4) (hash-key? q-ht w))
              (hash-put! seen w #t)))
          (epistemic-extract-multilingual-atoms (%strip-bracket-suffix it))))
      its)
    (hash-length seen))
  (def (flush hdr its acc)
    (def n-its (length its))
    (if (not (and hdr (fx>= n-its 2) (fx<= n-its 10)))
      acc
      (let* ((lbl    (or (header-label hdr) ""))
             (named? (and (fx>= (string-length lbl) 2)
                          (not (org-fold-ci-contains? lbl "combobox '"))
                          (not (org-fold-ci-contains? lbl "disabled=true"))))
             (lbl-as (filter (lambda (a) (fx>= (string-length a) 3))
                             (epistemic-extract-multilingual-atoms lbl)))
             (lbl-hit? (or (and (pair? lbl-as) (andmap (cut %atom-matches-query? <> q-ht) lbl-as))
                           (ormap (cut org-fold-ci-contains? lbl <>) q-phs))))
        (if (and named? (or lbl-hit? (fx>= (count-opt-hits its) 2)))
          (let ((verdict (string-join ["ONLY_" (number->string n-its) "_OPTIONS"] ""))
                (fact    (string-join [hdr " has ONLY " (number->string n-its) " options: {" (string-join (reverse its) ", ") "}"] "")))
            (cons ["CLOSED_OPTION_SET" sid verdict fact] acc))
          acc))))
  (def (option-container? s)
    (and (fx>= (string-length s) 3)
         (char=? (string-ref s 0) #\[)
         (or (org-fold-ci-contains? s "[combobox:") (org-fold-ci-contains? s "[menu:"))))
  (let loop ((xs (or (agetq 'options inv) [])) (hdr #f) (its []) (rows []))
    (match xs
      ([] (reverse (flush hdr its rows)))
      ([x . tail]
       (cond ((option-container? x) (loop tail x [] (flush hdr its rows)))
             ((and (fx>= (string-length x) 3) (char=? (string-ref x 0) #\[))
              (loop tail #f [] (flush hdr its rows)))
             (hdr  (loop tail hdr (cons x its) rows))
             (else (loop tail #f [] rows)))))))

(def (%option-scope-query-score (doc : ics-org-fold-document) (sec : ics-org-fold-section)
                                (q-ht : :t) (q-phs : :list)) => :fixnum
  (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section))
    (def sc 0)
    (def seen (make-hash-table))
    (def (score-atoms! text wt)
      (for-each
        (lambda (w)
          (when (and (fx>= (string-length w) 4) (hash-key? q-ht w) (not (hash-key? seen w)))
            (hash-put! seen w #t)
            (set! sc (fx+ sc wt))))
        (epistemic-extract-multilingual-atoms text)))
    (for-each (lambda (p) (when (org-fold-ci-contains? s.anchor p) (set! sc (fx+ sc 8)))) q-phs)
    (score-atoms! s.anchor 3)
    (score-atoms! d.title 1)
    sc))

;; Dynamically extracts AST role identifiers of fields introduced on the successor page.
(def (%extract-extra-field-roles (nlns : :list) (extra-flds : :list)) => :list
  (def ext-ht (make-hash-table))
  (def seen (make-hash-table))
  (for-each (lambda (f) (hash-put! ext-ht (string-downcase (%strip-bracket-suffix f)) #t)) extra-flds)
  (for-each
    (lambda (ln)
      (def t (string-trim ln))
      (alet (sp (%index-of-char t #\space))
        (when (fx>= sp 4)
          (let (rk (string-downcase (substring t 0 sp)))
            (unless (hash-key? seen rk)
              (alet* ((q1 (%index-of-char t #\' sp))
                      (q2 (%index-of-char t #\' (fx1+ q1))))
                (let (lbl (string-downcase (string-trim (substring t (fx1+ q1) q2))))
                  (when (and (fx> (string-length lbl) 0) (hash-key? ext-ht lbl))
                    (hash-put! seen rk #t)))))))))
    nlns)
  (hash-keys seen))

(def (%field-boundary-matches-query? (nlns : :list) (flds : :list) (nflds : :list)
                                     (nxt-hdg : :string) (q-ht : :t) (q-phs : :list)) => :boolean
  (def cur-ht (make-hash-table))
  (for-each (lambda (f) (hash-put! cur-ht (string-downcase f) #t)) flds)
  (let ()
    (def extra-flds
      (filter (lambda (f) (not (hash-key? cur-ht (string-downcase (%strip-bracket-suffix f))))) nflds))
    (def role-hit? (ormap (cut hash-key? q-ht <>) (%extract-extra-field-roles nlns extra-flds)))
    (def hdg-hit?
      (ormap (lambda (a) (and (fx>= (string-length a) 4) (hash-key? q-ht a)))
             (epistemic-extract-multilingual-atoms nxt-hdg)))
    (or role-hit? (and hdg-hit? (ormap (cut %field-matches-query? <> q-ht q-phs) extra-flds)))))

(def (%certify-field-boundary (sid : :string) (did : :string) (idx : :fixnum)
                              (anc : :string) (flds : :list) (sht : :t)
                              (q-ht : :t) (q-phs : :list)) => :list
  (if (not (and (hash-table? sht) (fx= (length flds) 1)))
    []
    (or (alet (nxt (hash-ref sht (org-fold-sec-key did (fx1+ idx)) #f))
          (using (ns nxt :- ics-org-fold-section)
            (def nanc (%anchor-title-only ns.anchor 28))
            (if (or (null? ns.lines) (string-ci=? anc nanc))
              []
              (let* ((ninv  (ics-extract-structural-ast-inventory ns.lines))
                     (nflds (or (agetq 'fields ninv) [])))
                (if (and (fx>= (length nflds) 3)
                         (%field-boundary-matches-query? ns.lines flds nflds ns.heading q-ht q-phs))
                  (let* ((c0    (string-downcase (%strip-bracket-suffix (car flds))))
                         (extras (map %strip-bracket-suffix
                                      (filter (lambda (f) (not (string=? (string-downcase (%strip-bracket-suffix f)) c0))) nflds)))
                         (fact  (string-join
                                  ["fields(1) = ONLY {'" (car flds) "'}; absent_here_only_after["
                                   (org-fold-clip-str ns.heading 28) " -> " nanc "] = {"
                                   (string-join extras ", ") "}"] "")))
                    [["CLOSED_FIELD_BOUNDARY" sid "ONLY_1_FIELD_HERE" fact]])
                  [])))))
        [])))

(def (%certify-ascent-adjacency (cscopes : :list) (schilds : :list) (dsibs : :list)) => :list
  (if (null? dsibs)
    []
    (let* ((crec (evaluate-ascent-ontology-closure
                   (make-base-ascent-ontology-spec)
                   ast-closed-scopes: (reverse cscopes)
                   ast-scope-children: (reverse schilds)
                   dom-next-siblings: (reverse dsibs)))
           (seen (make-hash-table))
           (rows []))
      (for-each
        (lambda (a)
          (match a
            ([sc left right]
             (def k (string-join [(string-downcase left) (string-downcase right)] "|"))
             (unless (hash-key? seen k)
               (hash-put! seen k #t)
               (set! rows
                 (cons ["ADJACENT_WHY_NOT" sc "ZERO_ELEMENTS_BETWEEN"
                        (string-join ["'" left "' and '" right "' are directly adjacent (0 elements between)"] "")]
                       rows))))
            (_ (void))))
        (ascent-ontology-closure-receipt-adjacent-whynot-pairs crec))
      (reverse rows))))

(def (%certify-active-list-ordinal (sid : :string) (inv : :list)) => :list
  (def lits (or (agetq 'lists inv) []))
  (def n (length lits))
  (if (or (fx< n 4) (fx> n 16))
    []
    (let find-act ((xs lits) (idx 1) (bef []))
      (match xs
        ([] [])
        ([it . tail]
         (if (org-fold-ci-contains? it "[active]")
           (let* ((nb    (fx1- idx))
                  (na    (fx- n idx))
                  (b-lbl (string-join (reverse bef) ", "))
                  (a-lbl (let take3 ((ys tail) (j (fx1+ idx)) (k 0) (acc []))
                           (if (or (null? ys) (fx>= k 3)) (string-join (reverse acc) ", ")
                             (take3 (cdr ys) (fx1+ j) (fx1+ k)
                                    (cons (string-join [(number->string j) ":" (car ys)] "") acc)))))
                  (ver   (string-join ["ACTIVE_POS_" (number->string idx) "_OF_" (number->string n)] ""))
                  (fact  (string-join
                           ["active=" (number->string idx) ":'" (%strip-bracket-suffix it)
                            "' (only " (number->string nb) " before: {" b-lbl
                            "}; " (number->string na) " after: {" a-lbl "})"] "")))
             [["CLOSED_LIST_ORDINAL" sid ver fact]])
           (find-act tail (fx1+ idx) (cons (string-join [(number->string idx) ":" it] "") bef))))))))

;; Evaluates native `:gerbil-ascent` closed-AST adjacency, closed option sets,
;; active list ordinal bounds, and closed field boundaries over retrieved L2 sections.
(def (ics-evaluate-ascent-closed-ast-audit
       (scored-ds : :list) (question : :string) (phrases : :list)
       max-scopes: (max-sc : :fixnum := 3) sec-by-key: (sht : :t := #f) idf-ht: (_idf : :t := #f)) => :list
  (def q-ht (make-hash-table))
  (def cscopes [])
  (def schilds [])
  (def dsibs [])
  (def fld-rows [])
  (def lst-rows [])
  (def seen-opt (make-hash-table))
  (def (collect-siblings! sc-id items)
    (set! cscopes (cons sc-id cscopes))
    (for-each (lambda (f) (set! schilds (cons (cons sc-id f) schilds))) items)
    (let scan ((fs items))
      (match fs
        ([a b . tail]
         (when (and (not (string-ci=? a b))
                    (%field-matches-query? a q-ht phrases)
                    (%field-matches-query? b q-ht phrases))
           (set! dsibs (cons [sc-id a b] dsibs)))
         (scan (cons b tail)))
        (_ (void)))))
  (for-each (lambda (w) (hash-put! q-ht w #t)) (epistemic-extract-multilingual-atoms question))
  (let loop ((xs scored-ds) (k 0))
    (match xs
      ([] (void))
      ([[doc sec _] . tail]
       (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section))
         (def inv  (if (pair? s.lines) (ics-extract-structural-ast-inventory s.lines) []))
         (def anc  (%anchor-title-only s.anchor 28))
         (def skey (org-fold-sec-key d.doc-id s.sec-idx))
         (def sid  (if (fx> (string-length anc) 0) (string-join [skey anc] ":") skey))
         (def flds (map %strip-bracket-suffix (or (agetq 'fields inv) [])))
         (def cols (map %strip-bracket-suffix (or (agetq 'columns inv) [])))
         (def osc  (%option-scope-query-score doc sec q-ht phrases))
         (def used? #f)
         (for-each
           (lambda (r)
             (def rk (string-downcase (list-ref r 3)))
             (def prev (hash-ref seen-opt rk #f))
             (when (or (not prev) (fx> osc (car prev)))
               (hash-put! seen-opt rk (cons osc r))))
           (%extract-closed-option-rows sid inv q-ht phrases))
         (when (null? fld-rows)
           (set! fld-rows (%certify-field-boundary sid d.doc-id s.sec-idx anc flds sht q-ht phrases)))
         (when (null? lst-rows)
           (set! lst-rows (%certify-active-list-ordinal sid inv)))
         (when (fx< k max-sc)
           (for-each
             (lambda (pr)
               (match pr
                 ([tag . items]
                  (when (fx>= (length items) 2)
                    (set! used? #t)
                    (collect-siblings! (string-join [sid tag] "/") items)))))
             [["fields" . flds] ["columns" . cols]]))
         (loop tail (if used? (fx1+ k) k))))
      ([_ . tail] (loop tail k))))
  (let ()
    (def opt-ord (c4-stable-sort (map cdr (hash->list seen-opt)) (lambda (a b) (fx> (car a) (car b)))))
    (def opt-rows
      (let take2 ((xs opt-ord) (n 0) (acc []))
        (if (or (null? xs) (fx>= n 2)) (reverse acc) (take2 (cdr xs) (fx1+ n) (cons (cdar xs) acc)))))
    (append (%certify-ascent-adjacency cscopes schilds dsibs) opt-rows fld-rows lst-rows)))
