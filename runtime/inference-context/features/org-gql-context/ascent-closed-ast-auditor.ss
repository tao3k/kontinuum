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
;;;     - `WHY_NOT_NONMEMBERSHIP`   (explicitly quoted premise absent from closed scope)
;;;     - `CLOSED_ATOMIC_CONTAINER` (grammar-marked `atomic: #t` complete observed set)
;;;     - `BETWEEN_WITNESS`         (exact element strictly between two queried siblings)
;;;     - `ADJACENT_WHY_NOT`        (0 elements between directly adjacent queried siblings)
;;;     - `ACTIVE_ORDINAL`          (exact 1-based ordinal of active member in scope)
;;;     - `SINGLETON_SCOPE`         (exact cardinality == 1 scope witness)
;;;     - `SUCCESSOR_BOUNDARY`      (member absent in scope s, introduced in s+1)
;;;   ZERO hardcoded UI/ARIA/domain literals, ZERO benchmark-shaped special cases!

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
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
  atomic-container-witness?:     #t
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

(def (%high-idf-matches-query? (txt : :string) (q-ht : :t) (q-phs : :list) (idf : :t)) => :boolean
  (def t (string-trim txt))
  (and (fx>= (string-length t) 2)
       (or (ormap (lambda (p) (and (fx>= (string-length p) 3) (org-fold-ci-contains? t p))) q-phs)
           (ormap (lambda (w)
                    (and (fx>= (string-length w) 3)
                         (hash-key? q-ht w)
                         (or (not (hash-table? idf))
                             (fx>= (hash-ref idf w 0) 32))))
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

;;; Returns all starting positions in `q-vec` where the complete ordered word
;;; sequence of `lbl` occurs contiguously (strict whole-label token match!).
(def (%label-query-positions (lbl : :string) (q-vec : :vector) (q-phs : :list)) => :list
  (def t (string-trim lbl))
  (def tn (string-length t))
  (if (or (fx< tn 2) (fx> tn 48))
    []
    (let* ((lvec (%extract-ordered-words t))
           (ln   (vector-length lvec))
           (qn   (vector-length q-vec)))
      (if (or (fx= ln 0) (fx> ln 6) (fx> ln qn))
        []
        (let ((exact-ph? (ormap (lambda (p) (string-ci=? (string-trim p) t)) q-phs))
              (hits []))
          (do ((i 0 (fx1+ i))) ((fx> (fx+ i ln) qn))
            (when (let cmp ((k 0))
                    (or (fx>= k ln)
                        (and (string=? (vector-ref q-vec (fx+ i k)) (vector-ref lvec k))
                             (cmp (fx1+ k)))))
              (set! hits (cons i hits))))
          (if (and (null? hits) exact-ph?)
            ;; Quoted phrase present in question even if punctuation-split
            '(0)
            (reverse hits)))))))

(def (%min-pos-distance (ps1 : :list) (ps2 : :list)) => :fixnum
  (let lp1 ((xs ps1) (best 999999))
    (if (null? xs)
      best
      (let ((a (car xs)))
        (let lp2 ((ys ps2) (b best))
          (if (null? ys)
            (lp1 (cdr xs) b)
            (let ((d (abs (fx- a (car ys)))))
              (lp2 (cdr ys) (if (and (fx> d 0) (fx< d b)) d b)))))))))

;;; Marks all closed scopes driven by grammar-declared `atomic: #t` rules from `proj`.
;;; Strictly grammar-metadata driven (ZERO hardcoded UI/ARIA role names!).
(def (%record-atomic-scopes-from-proj! (proj : :t) (sid : :string) (atomic-ht : :t))
  (when (ontology-ast-projection? proj)
    (let ((nht (ontology-ast-projection-node-by-id proj)))
      (for-each
        (lambda (nd)
          (using (n nd :- ontology-ast-node)
            (when n.atomic-verbatim?
              (let ((sk (string-downcase n.syntax-kind))
                    (lb (string-trim n.label)))
                (unless (or (string=? sk "streamroot")
                            (string=? sk "discourseline")
                            (string=? sk "codesignaturespec")
                            (string=? sk "verbatimblock"))
                  ;; Flat kind-grouped scope (`sid/<kind>`)
                  (hash-put! atomic-ht (string-append sid "/" sk) #t)
                  ;; Container scope (`sid/<kind>:<label>` or `#<ord>`)
                  (when (and (eq? n.algebraic-role 'subsumes) (pair? n.child-ids))
                    (let ((sc-id (if (fx> (string-length lb) 0)
                                   (string-append sid "/" sk ":" lb)
                                   (string-append sid "/" sk "#" (number->string n.sibling-ordinal)))))
                      (hash-put! atomic-ht sc-id #t)))
                  ;; Parent container hosting `atomic: #t` choice members
                  (when (string? n.parent-id)
                    (alet (par (hash-ref nht n.parent-id #f))
                      (when (and (ontology-ast-node? par)
                                 (eq? (ontology-ast-node-algebraic-role par) 'subsumes))
                        (let ((psk (string-downcase (ontology-ast-node-syntax-kind par)))
                              (plb (string-trim (ontology-ast-node-label par))))
                          (unless (string=? psk "streamroot")
                            (hash-put! atomic-ht
                              (if (fx> (string-length plb) 0)
                                (string-append sid "/" psk ":" plb)
                                (string-append sid "/" psk "#" (number->string (ontology-ast-node-sibling-ordinal par))))
                              #t)))))))))))
        (ontology-ast-projection-nodes proj)))))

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
  (def smem-n  0)
  (def amems   [])
  (def nsibs   [])
  (def ssuccs  [])
  (def rprems  [])
  (def global-lbls (make-hash-table))
  (def scope-lbls  (make-hash-table))
  (def scope-meta  (make-hash-table))
  (def scope-rank  (make-hash-table))
  (def scope-cnt   (make-hash-table))
  (def atomic-ht   (make-hash-table))
  (def pos-cache   (make-hash-table))

  (def (lbl-positions lbl)
    (let ((k (string-downcase (string-trim lbl))))
      (or (hash-ref pos-cache k #f)
          (let ((ps (%label-query-positions lbl q-vec phrases)))
            (hash-put! pos-cache k ps)
            ps))))

  (def (add-smem! q)
    (let* ((sc  (car q))
           (lbl (cadddr q))
           (cur (hash-ref scope-cnt sc 0)))
      (hash-put! global-lbls (string-downcase lbl) #t)
      (when (and (fx< cur 64) (fx< smem-n 9600))
        (hash-put! scope-cnt sc (fx1+ cur))
        (set! smem-n (fx1+ smem-n))
        (set! smems (cons q smems))
        (hash-put! scope-lbls sc (cons lbl (hash-ref scope-lbls sc []))))))

  (def (record-facts! sid rk cs sm am ns proj)
    (%record-atomic-scopes-from-proj! proj sid atomic-ht)
    (for-each (lambda (sc)
                (set! cscopes (cons sc cscopes))
                (hash-put! scope-meta sc sid)
                (hash-put! scope-rank sc rk))
              cs)
    (for-each add-smem! sm)
    (for-each (lambda (q) (set! amems (cons q amems))) am)
    (for-each (lambda (t)
                (when (or (pair? (lbl-positions (cadr t)))
                          (pair? (lbl-positions (caddr t))))
                  (set! nsibs (cons t nsibs))))
              ns))

  (def (%subject-both-endpoints-match? (subj : :string)) => :boolean
    (let* ((n (string-length subj))
           (pos (let scan ((i 0))
                  (cond ((fx> (fx+ i 4) n) #f)
                        ((string=? (substring subj i (fx+ i 4)) " .. ") i)
                        (else (scan (fx1+ i)))))))
      (and (fixnum? pos)
           (let* ((l   (string-trim (substring subj 0 pos)))
                  (r   (string-trim (substring subj (fx+ pos 4) n)))
                  (ps1 (lbl-positions l))
                  (ps2 (lbl-positions r)))
             (and (pair? ps1) (pair? ps2)
                  (not (string-ci=? l r))
                  (fx<= (%min-pos-distance ps1 ps2) 8))))))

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
               (let-values (((cs sm am ns proj) (ics-project-stream-to-closed-scope-facts s.lines stream-id: sid grammar-receipt: grec-opt)))
                 (if (null? cs)
                   (loop (cdr xs) k)
                   (begin
                     (record-facts! sid k cs sm am ns proj)
                     ;; Record immediate predecessor & successor transitions strictly for top-3 scopes
                     (when (and (hash-table? sht) (fx< k 3))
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
                                       (for-each (lambda (sc0) (set! cscopes (cons sc0 cscopes))) cs0)
                                       (for-each add-smem! sm0)
                                       (for-each
                                         (lambda (sc0)
                                           (let ((k0 (%extract-scope-label sc0)))
                                             (for-each
                                               (lambda (sc1)
                                                 (when (string-ci=? k0 (%extract-scope-label sc1))
                                                   (set! ssuccs (cons (cons sc0 sc1) ssuccs))))
                                               cs)))
                                         cs0)))))))))
                       (alet (nxt (hash-ref sht (org-fold-sec-key d.doc-id (fx1+ s.sec-idx)) #f))
                         (using (ns2 nxt :- ics-org-fold-section)
                           (let ((nanc (%anchor-title-only ns2.anchor 28)))
                             (when (and (pair? ns2.lines) (not (string-ci=? anc nanc)))
                               (let* ((nskey (org-fold-sec-key d.doc-id ns2.sec-idx))
                                      (nsid  (if (fx> (string-length nanc) 0) (string-join [nskey nanc] ":") nskey)))
                                 (let-values (((cs2 sm2 _am2 _ns2 _p2)
                                               (ics-project-stream-to-closed-scope-facts ns2.lines stream-id: nsid grammar-receipt: grec-opt)))
                                   (for-each (lambda (sc2) (set! cscopes (cons sc2 cscopes))) cs2)
                                   (for-each add-smem! sm2)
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
      ;; 2. Derive `ast_required_premise(scope, quoted_literal)` STRICTLY for explicitly
      ;;    quoted/backticked phrases (NEVER unquoted prose adjectives/OOV modifiers!)
      ;;    absent globally and from matching closed scopes.
      (def clean-phs
        (filter (lambda (ph)
                  (and (fx>= (string-length ph) 4)
                       (not (org-fold-ci-contains? ph "{"))
                       (not (org-fold-ci-contains? ph "}"))))
                phrases))
      (for-each
        (lambda (sc)
          (let* ((sclbl (%extract-scope-label sc))
                 (mlbls (hash-ref scope-lbls sc []))
                 (n-mem (length mlbls))
                 (sc-hit? (or (%text-matches-query? sclbl q-ht clean-phs q-atoms)
                              (and (fx>= n-mem 2)
                                   (fx>= (length (filter (cut %text-matches-query? <> q-ht clean-phs q-atoms) mlbls)) 1)))))
            (when (and sc-hit? (fx>= n-mem 2))
              (for-each
                (lambda (ph)
                  (when (and (not (org-fold-ci-contains? sclbl ph))
                             (not (hash-key? global-lbls (string-downcase ph)))
                             (not (ormap (cut org-fold-ci-contains? <> ph) mlbls)))
                    (set! rprems (cons (cons sc ph) rprems))))
                clean-phs))))
        cscopes)
      ;; 3. Collect top grammar-declared `atomic: #t` complete closed container witnesses
      ;;    (`CLOSED_ATOMIC_CONTAINER`, ZERO hardcoded ARIA/UI role names!).
      (def atomic-cands [])
      (def seen-atom-sig (make-hash-table))
      (for-each
        (lambda (sc)
          (when (hash-key? atomic-ht sc)
            (let* ((mlist (reverse (hash-ref scope-lbls sc [])))
                   (n-mem (length mlist))
                   (rk    (hash-ref scope-rank sc 99)))
              (when (and (fx>= n-mem 2) (fx<= n-mem 24) (fx<= rk 3))
                (let* ((sclbl  (%extract-scope-label sc))
                       (joined (string-join (cons sclbl mlist) " "))
                       (sig    (string-downcase (string-join mlist "|")))
                       (sc-idf 0)
                       (seen-w (make-hash-table)))
                  (unless (hash-key? seen-atom-sig sig)
                    (for-each (lambda (p)
                                (when (org-fold-ci-contains? joined p) (set! sc-idf (fx+ sc-idf 400))))
                              clean-phs)
                    (for-each (lambda (w)
                                (when (and (hash-key? q-ht w) (not (hash-key? seen-w w)))
                                  (hash-put! seen-w w #t)
                                  (set! sc-idf (fx+ sc-idf (if (hash-table? idf) (hash-ref idf w 24) 24)))))
                              (epistemic-extract-multilingual-atoms joined))
                    ;; Admit compact atomic containers in top-2 scopes or query-matched atomic containers
                    (when (or (fx> sc-idf 0) (and (fx<= rk 1) (fx<= n-mem 14)))
                      (hash-put! seen-atom-sig sig #t)
                      (let ((pri (fx+ sc-idf (if (fx= rk 0) 80 (if (fx= rk 1) 40 0)))))
                        (set! atomic-cands
                          (cons (cons pri
                                      ["CLOSED_ATOMIC_CONTAINER" sc
                                       (string-append "COMPLETE_ENUMERATED_SET (" (number->string n-mem) " items)")
                                       (string-append "closed_ast_scope=" sc "; complete_observed_members={" (string-join mlist ", ") "}")])
                                atomic-cands))))))))))
        cscopes)
      (def atomic-rows
        (let take ((xs (c4-stable-sort atomic-cands (lambda (a b) (fx> (car a) (car b))))) (k 0) (acc []))
          (if (or (null? xs) (fx>= k 3)) (reverse acc) (take (cdr xs) (fx1+ k) (cons (cdar xs) acc)))))
      ;; 4. Evaluate ALL closed-scope proofs inside ONE stratified `:gerbil-ascent` run!
      (let* ((crec (with-catch
                     (lambda (_e) #f)
                     (lambda ()
                       (evaluate-ascent-ontology-closure
                         (make-base-ascent-ontology-spec)
                         ast-closed-scopes:    (reverse cscopes)
                         ast-scope-members:    (reverse smems)
                         ast-active-members:   (reverse amems)
                         ast-scope-successors: (reverse ssuccs)
                         ast-req-premises:     (reverse rprems)
                         dom-next-siblings:    (reverse nsibs)))))
             (seen  (make-hash-table))
             (exact-rows [])
             (qwn-rows   []))
        (when (ascent-ontology-closure-receipt? crec)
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
                                   (%high-idf-matches-query? p.subject q-ht clean-phs idf))
                                  ((ACTIVE_ORDINAL SUCCESSOR_BOUNDARY)
                                   (or (%high-idf-matches-query? p.scope q-ht clean-phs idf)
                                       (%high-idf-matches-query? p.subject q-ht clean-phs idf)))
                                  (else #f)))
                         (dk    (string-join [k-str (string-downcase p.subject) (string-downcase p.verdict)] "|")))
                    (when (and rel? (not (hash-key? seen dk)))
                      (hash-put! seen dk #t)
                      (let* ((mlist (reverse (hash-ref scope-lbls p.scope [])))
                             (ctx-w (if (and (eq? p.kind 'WHY_NOT_NONMEMBERSHIP) (pair? mlist) (fx<= (length mlist) 24))
                                      (string-join [p.witness "; complete_observed_members={" (string-join mlist ", ") "}"] "")
                                      p.witness))
                             (row   [k-str p.scope p.verdict ctx-w]))
                        (cond
                          ((not (eq? p.kind 'WHY_NOT_NONMEMBERSHIP))
                           (when (fx< (length exact-rows) 4) (set! exact-rows (cons row exact-rows))))
                          (else
                           (when (fx< (length qwn-rows) 3) (set! qwn-rows (cons row qwn-rows)))))))))))
            (ascent-ontology-closure-receipt-whynot-proofs crec)))
        ;; Prioritize explicit WHY_NOT_NONMEMBERSHIP and complete CLOSED_ATOMIC_CONTAINER sets
        ;; ahead of secondary structural proofs so complete option/column sets are never crowded out!
        (let lp ((xs (append (reverse qwn-rows) atomic-rows (reverse exact-rows))) (k 0) (acc []))
          (if (or (null? xs) (fx>= k 9)) (reverse acc) (lp (cdr xs) (fx1+ k) (cons (car xs) acc))))))))
