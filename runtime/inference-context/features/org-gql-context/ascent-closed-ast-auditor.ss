;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Declarative `:gerbil-ascent` Closed-AST Proof Auditor:
;;;   Projects ANY grammar-parsed stream (`ast-grammar-parser.ss`) into universal
;;;   closed-scope relations (`ast_closed_scope`, `ast_scope_member`,
;;;   `ast_active_member`, `dom_next_sibling`, `ast_scope_successor`,
;;;   `ast_required_premise`) and evaluates ALL proofs inside ONE stratified
;;;   `:gerbil-ascent` closure (`evaluate-ascent-ontology-closure`):
;;;     - `WHY_NOT_NONMEMBERSHIP` (queried premise absent from closed scope)
;;;     - `ADJACENT_WHY_NOT`      (0 elements between directly adjacent siblings)
;;;     - `ACTIVE_ORDINAL`        (exact 1-based ordinal of active member in scope)
;;;     - `SINGLETON_SCOPE`       (exact cardinality == 1 scope witness)
;;;     - `SUCCESSOR_BOUNDARY`    (member absent in scope s, introduced in s+1)
;;;   ZERO hardcoded UI/ARIA/domain literals, ZERO benchmark-shaped special cases!

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-strip-code-signature-specs)
        "./org-fold-atomic-store.ss"
        "./open-ontology-gql-contract.ss"
        "./structural-ast-scope-projector.ss")

(export AscentClosedAstAuditor. ics-evaluate-ascent-closed-ast-audit)
(declare (block) (standard-bindings) (extended-bindings))

(.def AscentClosedAstAuditor.
  feature-name:                  'ascent-closed-ast-auditor
  lean-submodule:                'HierarchicalAstScopeClosureSafety
  ascent-unified-closed-scope?:  #t
  gerbil-parser-grammar-driven?: #t
  plain-prose-identity?:         #t
  zero-modality-hardcoding?:     #t
  zero-nl-phrase-hardcoding?:    #t
  zero-regex?:                   #t)

(def (%anchor-title-only (anc : :string) (cap : :fixnum := 28)) => :string
  (def t (string-trim anc))
  (def n (string-length t))
  (def base
    (let scan ((i 0))
      (cond ((fx> (fx+ i 3) n) t)
            ((string=? (substring t i (fx+ i 3)) " | ") (string-trim (substring t 0 i)))
            (else (scan (fx1+ i))))))
  (org-fold-clip-str base cap))

(def (%text-matches-query? (txt : :string) (q-ht : :t) (q-phs : :list) (q-atoms : :list := [])) => :boolean
  (def t (string-trim txt))
  (and (fx>= (string-length t) 2)
       (or (ormap (lambda (p) (and (fx>= (string-length p) 3) (org-fold-ci-contains? t p))) q-phs)
           (ormap (lambda (w)
                    (and (fx>= (string-length w) 3)
                         (or (hash-key? q-ht w)
                             (and (fx>= (string-length w) 4)
                                  (ormap (lambda (qa)
                                           (and (fx>= (string-length qa) 4)
                                                (or (org-fold-ci-contains? qa w)
                                                    (org-fold-ci-contains? w qa))))
                                         q-atoms)))))
                  (epistemic-extract-multilingual-atoms t)))))

(def (%extract-scope-label (sc : :string)) => :string
  (def n (string-length sc))
  (let scan ((i (fx1- n)))
    (cond ((fx< i 0) sc)
          ((char=? (string-ref sc i) #\:) (string-trim (substring sc (fx1+ i) n)))
          ((char=? (string-ref sc i) #\/) (string-trim (substring sc (fx1+ i) n)))
          (else (scan (fx1- i))))))

(def (%extract-ordered-words (s : :string)) => :vector
  (def n (string-length s))
  (def (wch? c) (or (char-alphabetic? c) (char-numeric? c) (fx>= (char->integer c) 128)))
  (let lp ((i 0) (acc []))
    (cond ((fx>= i n) (list->vector (reverse acc)))
          ((wch? (string-ref s i))
           (let end ((j (fx1+ i)))
             (if (and (fx< j n) (wch? (string-ref s j)))
               (end (fx1+ j))
               (lp j (cons (string-downcase (substring s i j)) acc)))))
          (else (lp (fx1+ i) acc)))))

;;; Evaluates ALL closed-AST proofs strictly inside `:gerbil-ascent`
;;; (`evaluate-ascent-ontology-closure`) over grammar-projected scope relations.
(def (ics-evaluate-ascent-closed-ast-audit
       (scored-ds : :list) (question : :string) (phrases : :list)
       max-scopes:      (max-sc : :fixnum := 5)
       sec-by-key:      (sht : :t := #f)
       idf-ht:          (idf : :t := #f)
       grammar-receipt: (grec-opt : :t := #f)) => :list
  (def eff-q (epistemic-strip-code-signature-specs question))
  (def q-atoms (epistemic-extract-multilingual-atoms eff-q))
  (def q-vec (%extract-ordered-words eff-q))
  (def q-ht (let ((h (make-hash-table))) (for-each (lambda (w) (hash-put! h w #t)) q-atoms) h))
  (def cscopes [])
  (def smems   [])
  (def amems   [])
  (def nsibs   [])
  (def ssuccs  [])
  (def rprems  [])
  (def global-lbls (make-hash-table))
  (def scope-lbls  (make-hash-table))
  (def scope-meta  (make-hash-table))

  (def (record-facts! sid cs sm am ns)
    (for-each (lambda (sc)
                (set! cscopes (cons sc cscopes))
                (hash-put! scope-meta sc sid))
              cs)
    (for-each (lambda (q)
                (let ((sc (car q)) (lbl (cadddr q)))
                  (set! smems (cons q smems))
                  (hash-put! global-lbls (string-downcase lbl) #t)
                  (hash-put! scope-lbls sc (cons lbl (hash-ref scope-lbls sc [])))))
              sm)
    (for-each (lambda (q) (set! amems (cons q amems))) am)
    (for-each (lambda (t)
                (when (or (%text-matches-query? (cadr t) q-ht phrases q-atoms)
                          (%text-matches-query? (caddr t) q-ht phrases q-atoms))
                  (set! nsibs (cons t nsibs))))
              ns))

  (def (%subject-both-endpoints-match? (subj : :string)) => :boolean
    (let* ((n (string-length subj))
           (pos (let scan ((i 0))
                  (cond ((fx> (fx+ i 4) n) #f)
                        ((string=? (substring subj i (fx+ i 4)) " .. ") i)
                        (else (scan (fx1+ i)))))))
      (and (fixnum? pos)
           (let ((l (string-trim (substring subj 0 pos)))
                 (r (string-trim (substring subj (fx+ pos 4) n))))
             (and (%text-matches-query? l q-ht phrases q-atoms)
                  (%text-matches-query? r q-ht phrases q-atoms))))))

  ;; 1. Project top retrieved scopes (plus immediate predecessor & successor scopes) via `:gerbil-parser`
  (let loop ((xs scored-ds) (k 0))
    (when (and (pair? xs) (fx< k max-sc))
      (match (car xs)
        ([doc sec _]
         (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section))
           (if (null? s.lines)
             (loop (cdr xs) k)
             (let* ((anc  (%anchor-title-only s.anchor 28))
                    (skey (org-fold-sec-key d.doc-id s.sec-idx))
                    (sid  (if (fx> (string-length anc) 0) (string-join [skey anc] ":") skey)))
               (let-values (((cs sm am ns _p) (ics-project-stream-to-closed-scope-facts s.lines stream-id: sid grammar-receipt: grec-opt)))
                 (if (null? cs)
                   (loop (cdr xs) k)
                   (begin
                     (record-facts! sid cs sm am ns)
                     ;; Record stream-level closed scope + immediate predecessor & successor transitions
                     (set! cscopes (cons sid cscopes))
                     (for-each (lambda (q) (set! smems (cons (list sid (cadr q) (caddr q) (cadddr q)) smems))) sm)
                     (when (hash-table? sht)
                       ;; Immediate predecessor transition (`prev -> cur`) for post-transition retrieval hits
                       (when (fx> s.sec-idx 0)
                         (alet (prv (hash-ref sht (org-fold-sec-key d.doc-id (fx1- s.sec-idx)) #f))
                           (using (ps2 prv :- ics-org-fold-section)
                             (let ((panc (%anchor-title-only ps2.anchor 28)))
                               (when (and (pair? ps2.lines) (not (string-ci=? anc panc)))
                                 (let* ((pskey (org-fold-sec-key d.doc-id ps2.sec-idx))
                                        (psid  (if (fx> (string-length panc) 0) (string-join [pskey panc] ":") pskey)))
                                   (let-values (((cs0 sm0 _am0 _ns0 _p0)
                                                 (ics-project-stream-to-closed-scope-facts ps2.lines stream-id: psid grammar-receipt: grec-opt)))
                                     (when (pair? cs0)
                                       (set! cscopes (cons psid cscopes))
                                       (for-each (lambda (sc0) (set! cscopes (cons sc0 cscopes))) cs0)
                                       (set! ssuccs (cons (cons psid sid) ssuccs))
                                       (for-each (lambda (q)
                                                   (set! smems (cons q smems))
                                                   (set! smems (cons (list psid (cadr q) (caddr q) (cadddr q)) smems)))
                                                 sm0)
                                       (for-each
                                         (lambda (sc0)
                                           (let ((k0 (%extract-scope-label sc0)))
                                             (for-each
                                               (lambda (sc1)
                                                 (when (string-ci=? k0 (%extract-scope-label sc1))
                                                   (set! ssuccs (cons (cons sc0 sc1) ssuccs))))
                                               cs)))
                                         cs0)))))))))
                       ;; Immediate successor transition (`cur -> next`)
                       (alet (nxt (hash-ref sht (org-fold-sec-key d.doc-id (fx1+ s.sec-idx)) #f))
                         (using (ns2 nxt :- ics-org-fold-section)
                           (let ((nanc (%anchor-title-only ns2.anchor 28)))
                             (when (and (pair? ns2.lines) (not (string-ci=? anc nanc)))
                               (let* ((nskey (org-fold-sec-key d.doc-id ns2.sec-idx))
                                      (nsid  (if (fx> (string-length nanc) 0) (string-join [nskey nanc] ":") nskey)))
                                 (let-values (((cs2 sm2 _am2 _ns2 _p2)
                                               (ics-project-stream-to-closed-scope-facts ns2.lines stream-id: nsid grammar-receipt: grec-opt)))
                                   (set! ssuccs (cons (cons sid nsid) ssuccs))
                                   (for-each (lambda (q)
                                               (set! smems (cons q smems))
                                               (set! smems (cons (list nsid (cadr q) (caddr q) (cadddr q)) smems)))
                                             sm2)
                                   (for-each
                                     (lambda (sc1)
                                       (let ((k1 (%extract-scope-label sc1)))
                                         (for-each
                                           (lambda (sc2)
                                             (when (string-ci=? k1 (%extract-scope-label sc2))
                                               (set! ssuccs (cons (cons sc1 sc2) ssuccs))))
                                           cs2)))
                                     cs))))))))
                     (loop (cdr xs) (fx1+ k)))))))))
        (_ (loop (cdr xs) k)))))

  (if (null? cscopes)
    []
    (let ()
      ;; 2. Derive `ast_required_premise(scope, queried_term)` strictly for scopes whose
      ;;    name/members match the query, checking OOV (`idf == 0`) or absent quoted phrases
      ;;    (strictly rejecting false positives when the label already exists globally).
      (for-each
        (lambda (sc)
          (let* ((sclbl (%extract-scope-label sc))
                 (mlbls (hash-ref scope-lbls sc []))
                 (n-mem (length mlbls))
                 (sc-hit? (or (%text-matches-query? sclbl q-ht phrases q-atoms)
                              (and (fx>= n-mem 2)
                                   (fx>= (length (filter (cut %text-matches-query? <> q-ht phrases q-atoms) mlbls)) 1)))))
            (when (and sc-hit? (fx>= n-mem 2))
              ;; Check quoted phrases absent globally and from this closed scope
              (for-each
                (lambda (ph)
                  (when (and (fx>= (string-length ph) 4)
                             (not (org-fold-ci-contains? sclbl ph))
                             (not (hash-key? global-lbls (string-downcase ph)))
                             (not (ormap (cut org-fold-ci-contains? <> ph) mlbls)))
                    (set! rprems (cons (cons sc ph) rprems))))
                phrases)
              ;; Check OOV (`idf == 0`) query words AND rare-IDF compound bigrams adjacent (±5 tokens)
              ;; to compact bounded scopes (`<= 20` members — never giant page roots!)
              (when (and (hash-table? idf) (fx<= n-mem 20))
                (let ((sc-as (epistemic-extract-multilingual-atoms sclbl))
                      (qn    (vector-length q-vec)))
                  (when (pair? sc-as)
                    (do ((pos 0 (fx1+ pos))) ((fx>= pos qn))
                      (when (let ((qw (vector-ref q-vec pos)))
                              (ormap (lambda (sa)
                                       (or (string=? qw sa)
                                           (and (fx>= (string-length sa) 4)
                                                (fx>= (string-length qw) 4)
                                                (or (org-fold-ci-contains? qw sa)
                                                    (org-fold-ci-contains? sa qw)))))
                                     sc-as))
                        (let ((lo (fxmax 0 (fx- pos 5))) (hi (min (fx1- qn) (fx+ pos 5))))
                          (do ((j lo (fx1+ j))) ((fx> j hi))
                            (let ((w (vector-ref q-vec j)))
                              (when (and (fx>= (string-length w) 5)
                                         (fx= (hash-ref idf w -1) 0)
                                         (not (member w sc-as))
                                         (not (ormap (cut org-fold-ci-contains? <> w) mlbls)))
                                (set! rprems (cons (cons sc w) rprems)))
                              ;; Compound bigram `(w_j w_{j+1})` absent from compact closed scope & global labels
                              (when (fx< (fx1+ j) qn)
                                (let* ((w2  (vector-ref q-vec (fx1+ j)))
                                       (bg  (string-join [w w2] " "))
                                       (i1  (hash-ref idf w -1))
                                       (i2  (hash-ref idf w2 -1)))
                                  (when (and (fx>= (string-length w) 4)
                                             (fx>= (string-length w2) 4)
                                             (or (fx= i1 0) (fx= i2 0))
                                             (not (member w sc-as)) (not (member w2 sc-as))
                                             (not (org-fold-ci-contains? sclbl bg))
                                             (not (hash-key? global-lbls bg))
                                             (not (ormap (cut org-fold-ci-contains? <> bg) mlbls))
                                             (not (ormap (lambda (m) (and (org-fold-ci-contains? m w) (org-fold-ci-contains? m w2))) mlbls)))
                                    (set! rprems (cons (cons sc bg) rprems))))))))))))))))
        cscopes)
      ;; 3. Evaluate ALL closed-scope proofs inside ONE stratified `:gerbil-ascent` run!
      ;;    Strict Proof Priority: exact structural witnesses (`BETWEEN_WITNESS`, `ADJACENT_WHY_NOT`,
      ;;    `ACTIVE_ORDINAL`, `SINGLETON_SCOPE`, `SUCCESSOR_BOUNDARY`) ALWAYS precede
      ;;    `WHY_NOT_NONMEMBERSHIP` (quoted phrases before unquoted OOV) so unquoted OOV terms
      ;;    never crowd out exact structural proofs!
      (let* ((crec (evaluate-ascent-ontology-closure
                     (make-base-ascent-ontology-spec)
                     ast-closed-scopes:    (reverse cscopes)
                     ast-scope-members:    (reverse smems)
                     ast-active-members:   (reverse amems)
                     ast-scope-successors: (reverse ssuccs)
                     ast-req-premises:     (reverse rprems)
                     dom-next-siblings:    (reverse nsibs)))
             (ph-ht (let ((h (make-hash-table))) (for-each (lambda (ph) (hash-put! h (string-downcase ph) #t)) phrases) h))
             (seen  (make-hash-table))
             (exact-rows [])
             (qwn-rows   [])
             (oov-rows   []))
        (for-each
          (lambda (wp)
            (when (whynot-nonmembership-proof? wp)
              (using (p wp :- whynot-nonmembership-proof)
                (let* ((k-str (symbol->string p.kind))
                       (rel?  (case p.kind
                                ((WHY_NOT_NONMEMBERSHIP) #t)
                                ((ADJACENT_WHY_NOT BETWEEN_WITNESS)
                                 (%subject-both-endpoints-match? p.subject))
                                ((SINGLETON_SCOPE)
                                 (%text-matches-query? p.subject q-ht phrases))
                                ((ACTIVE_ORDINAL SUCCESSOR_BOUNDARY)
                                 (or (%text-matches-query? p.scope q-ht phrases)
                                     (%text-matches-query? p.subject q-ht phrases)))
                                (else #f)))
                       (dk    (string-join [k-str (string-downcase p.subject) (string-downcase p.verdict)] "|")))
                  (when (and rel? (not (hash-key? seen dk)))
                    (hash-put! seen dk #t)
                    (let* ((mlist (reverse (hash-ref scope-lbls p.scope [])))
                           (ctx-w (if (and (eq? p.kind 'WHY_NOT_NONMEMBERSHIP) (pair? mlist) (fx<= (length mlist) 24))
                                    (string-join [p.witness "; observed_closed_set={" (string-join mlist ", ") "}"] "")
                                    p.witness))
                           (row   [k-str p.scope p.verdict ctx-w]))
                      (cond
                        ((not (eq? p.kind 'WHY_NOT_NONMEMBERSHIP))
                         (when (fx< (length exact-rows) 6) (set! exact-rows (cons row exact-rows))))
                        ((hash-key? ph-ht (string-downcase p.subject))
                         (when (fx< (length qwn-rows) 3) (set! qwn-rows (cons row qwn-rows))))
                        (else
                         (when (fx< (length oov-rows) 2) (set! oov-rows (cons row oov-rows)))))))))))
          (ascent-ontology-closure-receipt-whynot-proofs crec))
        (let lp ((xs (append (reverse exact-rows) (reverse qwn-rows) (reverse oov-rows))) (k 0) (acc []))
          (if (or (null? xs) (fx>= k 8)) (reverse acc) (lp (cdr xs) (fx1+ k) (cons (car xs) acc))))))))
