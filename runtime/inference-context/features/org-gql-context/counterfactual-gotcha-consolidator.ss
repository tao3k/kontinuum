;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
;;;
;;; Domain-Agnostic Metaprogrammed `:gerbil-ascent` Counterfactual `FAIL` vs `PASS`
;;; Relational Join Consolidator with Pure Structural State-Transition Witness Invariance.

(import (only-in :clan/poo/object .def) (only-in :std/list/list filter) (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-extract-quoted-anchors epistemic-extract-structural-bigrams
                 epistemic-estimate-calibrated-bpe-tokens epistemic-truncate-to-calibrated-bpe)
        "./open-ontology-gql-contract.ss" "./org-fold-atomic-store.ss" "./org-fold-lineage-router.ss")

(export CounterfactualGotchaConsolidator. (struct-out ics-gotcha-contrast-witness) (struct-out ics-gotcha-consolidation-receipt)
        ics-is-admitted-gotcha-contrast? ics-consolidate-counterfactual-gotchas ics-render-counterfactual-gotcha-section)

(declare (block) (standard-bindings) (extended-bindings))

(.def CounterfactualGotchaConsolidator.
  feature-name: 'counterfactual-gotcha-consolidator lean-submodule: 'AbductiveMultiWaveGqlPremiseAndGotchaSafety
  ascent-ontology-gotcha-join?: #t irreflexive-fail-pass-contrast?: #t post-action-transition-witness?: #t
  state-transition-witness-invariant?: #t zero-nl-phrase-hardcoding?: #t zero-regex?: #t)

(defstruct ics-gotcha-contrast-witness
  ((fail-doc-id : :string) (fail-sec-key : :string) (fail-goal : :string) (fail-action : :string)
   (fail-post-anchor : :string) (fail-post-note : :string) (fail-post-diff : :string)
   (pass-doc-id : :string) (pass-sec-key : :string) (pass-goal : :string) (pass-action : :string)
   (pass-evidence : :string) (shared-idf-score : :fixnum)) transparent: #t final: #t)

(defstruct ics-gotcha-consolidation-receipt
  ((admitted-contrasts : :list) (contrasted-pairs : :fixnum) (empirical-traps : :fixnum) (rendered-bpe : :fixnum)) transparent: #t final: #t)

(def (ics-is-admitted-gotcha-contrast?
       (fail-doc-id : :string) (pass-doc-id : :string) (fail-outcome-pass? : :boolean)
       (pass-outcome-pass? : :boolean) (same-env-and-sig? : :boolean) (has-divergence? : :boolean)) => :boolean
  (and (not fail-outcome-pass?) pass-outcome-pass? same-env-and-sig? has-divergence?
       (fx> (string-length fail-doc-id) 0) (fx> (string-length pass-doc-id) 0) (not (string=? fail-doc-id pass-doc-id))))

(def (%doc-is-failure? (d : ics-org-fold-document)) => :boolean
  (let lp ((ts (ics-org-fold-document-tags d)))
    (and (pair? ts) (or (string-ci=? (car ts) "outcome_failure") (string-ci=? (car ts) "environment_gotcha") (lp (cdr ts))))))

(def (%doc-is-success? (d : ics-org-fold-document)) => :boolean
  (let lp ((ts (ics-org-fold-document-tags d)))
    (and (pair? ts) (or (string-ci=? (car ts) "outcome_success") (lp (cdr ts))))))

(def (%shared-informative-atoms (sa : :list) (sb : :list) (dfht : :t) (max-df : :fixnum)) => :fixnum
  (let ((hb (make-hash-table)) (seen (make-hash-table)) (c 0))
    (for-each (lambda (w) (when (fx<= (hash-ref dfht w 999999) max-df) (hash-put! hb w #t))) sb)
    (for-each (lambda (w) (when (and (hash-key? hb w) (not (hash-key? seen w))) (hash-put! seen w #t) (set! c (fx+ c 1)))) sa)
    c))

(def (%best-matching-line (lines : :list) (idf-ht : :t)) => :string
  (let lp ((xs lines) (best "") (best-sc -1))
    (if (null? xs) (org-fold-clip-str best 132)
      (let* ((ln (string-trim (car xs)))
             (sc (let sum ((ws (epistemic-extract-multilingual-atoms ln)) (s 0))
                   (if (null? ws) s (sum (cdr ws) (fx+ s (hash-ref idf-ht (car ws) 0)))))))
        (if (and (fx> (string-length ln) 2) (fx> sc best-sc))
          (lp (cdr xs) ln sc)
          (lp (cdr xs) best best-sc))))))

(def (%best-section-evidence (sec : ics-org-fold-section) (idf-ht : :t)) => :string
  (let ((nt (string-trim (ics-org-fold-section-note sec))))
    (if (fx> (string-length nt) 0) (org-fold-clip-str nt 175)
      (%best-matching-line (ics-org-fold-section-lines sec) idf-ht))))

;;; Pure Structural State-Transition Witness Invariance (ZERO domain verb lists):
;;;   1. Pre-transition initial baseline: `sec-idx = 0` in a multi-section doc with
;;;      empty `appeared` and empty `note`, when a subsequent section records a transition.
;;;   2. Substantive state-changing transition: non-empty heading AND an observed state
;;;      delta (`appeared != ()`, anchor transition to/from adjacent section, or
;;;      distinct-anchor / grounded-diff single-section recovery).
(def (%pre-transition-baseline? (sht : :t) (doc : ics-org-fold-document) (sec : ics-org-fold-section)) => :boolean
  (let ((idx (ics-org-fold-section-sec-idx sec)) (did (ics-org-fold-document-doc-id doc)))
    (and (fx= idx 0) (pair? (cdr (ics-org-fold-document-sections doc)))
         (null? (ics-org-fold-section-appeared sec)) (fx= (string-length (string-trim (ics-org-fold-section-note sec))) 0)
         (let ((nxt (hash-ref sht (org-fold-sec-key did 1) #f)))
           (and (ics-org-fold-section? nxt)
                (or (pair? (ics-org-fold-section-appeared nxt)) (fx> (string-length (string-trim (ics-org-fold-section-note nxt))) 0)
                    (not (string-ci=? (string-trim (ics-org-fold-section-anchor sec)) (string-trim (ics-org-fold-section-anchor nxt))))))))))

(def (%has-local-state-transition? (sht : :t) (doc : ics-org-fold-document) (sec : ics-org-fold-section)) => :boolean
  (let* ((hdg (string-trim (ics-org-fold-section-heading sec))) (did (ics-org-fold-document-doc-id doc))
         (idx (ics-org-fold-section-sec-idx sec)) (anc (string-trim (ics-org-fold-section-anchor sec)))
         (nxt (hash-ref sht (org-fold-sec-key did (fx+ idx 1)) #f))
         (prev (and (fx> idx 0) (hash-ref sht (org-fold-sec-key did (fx- idx 1)) #f)))
         (multi? (pair? (cdr (ics-org-fold-document-sections doc)))))
    (and (fx> (string-length hdg) 0) (not (%pre-transition-baseline? sht doc sec))
         (or (pair? (ics-org-fold-section-appeared sec))
             (and (ics-org-fold-section? nxt) (or (pair? (ics-org-fold-section-appeared nxt)) (not (string-ci=? anc (string-trim (ics-org-fold-section-anchor nxt))))))
             (and (ics-org-fold-section? prev) (or (not (string-ci=? anc (string-trim (ics-org-fold-section-anchor prev)))) (fx> (string-length (string-trim (ics-org-fold-section-note sec))) 0)))
             (not multi?)))))

(def (%pass-has-grounded-divergence? (sht : :t) (fsec : ics-org-fold-section) (pdoc : ics-org-fold-document) (psec : ics-org-fold-section)) => :boolean
  (let* ((did (ics-org-fold-document-doc-id pdoc)) (idx (ics-org-fold-section-sec-idx psec))
         (panc (string-trim (ics-org-fold-section-anchor psec))) (fanc (string-trim (ics-org-fold-section-anchor fsec)))
         (nxt (hash-ref sht (org-fold-sec-key did (fx+ idx 1)) #f)) (multi? (pair? (cdr (ics-org-fold-document-sections pdoc)))))
    (or (pair? (ics-org-fold-section-appeared psec))
        (and (ics-org-fold-section? nxt) (or (pair? (ics-org-fold-section-appeared nxt)) (not (string-ci=? panc (string-trim (ics-org-fold-section-anchor nxt))))))
        (and (not multi?) (fx> (string-length panc) 0) (not (string-ci=? panc fanc)))
        (and multi? (fx> idx 0)
             (let ((prev (hash-ref sht (org-fold-sec-key did (fx- idx 1)) #f)))
               (and (ics-org-fold-section? prev) (not (string-ci=? panc (string-trim (ics-org-fold-section-anchor prev))))))))))

(def (%witness-grounded-recovery? (w : ics-gotcha-contrast-witness)) => :boolean
  (using (gw w :- ics-gotcha-contrast-witness)
    (and (fx> (string-length (string-trim gw.pass-action)) 0) (fx> (string-length (string-trim gw.pass-evidence)) 0)
         (not (string-ci=? (string-trim gw.fail-action) (string-trim gw.pass-action))))))

;;; Derives counterfactual `[:CONTRASTS_WITH]` pairs strictly via `:gerbil-ascent`
;;; `gotcha_contrast(?fd, ?pd, ?anchor, ?fa, ?pa)` relational join using `O(|query-atoms|)`
;;; inverted-index postings, multi-atom rare alignment, and pure state-transition invariance.
(def (ics-consolidate-counterfactual-gotchas
       (st : ics-unified-org-fold-store) (question : :string) (ranked-secs : :list)
       (idf-ht : :t) max-witnesses: (max-w : :fixnum := 3)) => ics-gotcha-consolidation-receipt
  (let* ((dht (ics-unified-org-fold-store-doc-by-id st)) (sht (ics-unified-org-fold-store-section-by-key st))
         (saht (ics-unified-org-fold-store-sec-atoms-ht st)) (inv (ics-unified-org-fold-store-inv-sec-by-atom st))
         (finv (ics-unified-org-fold-store-fail-inv-by-atom st)) (dfht (ics-unified-org-fold-store-df-table st))
         (n-sec (max 1 (ics-unified-org-fold-store-total-sections st))) (q-raw (epistemic-extract-multilingual-atoms question))
         (q-phs (let-values (((phs0 _a) (epistemic-extract-quoted-anchors question)) ((pbgs _abgs) (epistemic-extract-structural-bigrams question)))
                  (append (map (lambda (p) (let* ((n (string-length p)) (bp (let f ((i 0)) (cond ((fx>= i n) #f) ((char=? (string-ref p i) #\{) i) (else (f (fx+ i 1)))))))
                                             (if (and bp (fx>= bp 3)) (string-trim (substring p 0 bp)) p))) phs0) pbgs)))
         (q-atoms (filter (lambda (a) (let ((df (hash-ref dfht a 0))) (and (fx> (hash-ref idf-ht a 0) 0) (or (fx<= n-sec 8) (fx<= (fx* df 5) (fx* n-sec 3)))))) q-raw))
         (sec-sc-ht (let ((h (make-hash-table)))
                      (for-each (lambda (w) (let ((wt (hash-ref idf-ht w 0)))
                                              (when (fx> wt 0) (for-each (lambda (sk) (hash-put! h sk (fx+ wt (hash-ref h sk 0)))) (hash-ref inv w '()))))) q-atoms) h))
         (fail-cands '()) (seen-fdoc (make-hash-table)))
    (let* ((fsc-ht (make-hash-table))
           (fhit-ht (make-hash-table))
           (best-by-fdoc (make-hash-table))
           (rare-df (max 16 (fxquotient n-sec 20))))
      (when (and (hash-table? finv) (fx> (hash-length finv) 0))
        (for-each
          (lambda (w)
            (let ((wt (hash-ref idf-ht w 0))
                  (rare? (fx<= (hash-ref dfht w 999999) rare-df)))
              (when (fx> wt 0)
                (for-each (lambda (sk)
                            (hash-put! fsc-ht sk (fx+ wt (hash-ref fsc-ht sk 0)))
                            (when rare? (hash-put! fhit-ht sk (fx+ 1 (hash-ref fhit-ht sk 0)))))
                          (hash-ref finv w '())))))
          q-atoms))
      (for-each
        (lambda (pr)
          (let* ((sk (car pr)) (sec (hash-ref sht sk #f))
                 (doc (and sec (hash-ref dht (ics-org-fold-section-doc-id sec) #f))))
            (when (and sec doc (%doc-is-failure? doc) (not (hash-key? fsc-ht sk)))
              (hash-put! fsc-ht sk (max 1 (fxquotient (cdr pr) 4))))))
        ranked-secs)
      (hash-for-each
        (lambda (sk sc0)
          (let* ((sec (hash-ref sht sk #f))
                 (doc (and sec (hash-ref dht (ics-org-fold-section-doc-id sec) #f)))
                 (did (and doc (ics-org-fold-document-doc-id doc))))
            (when (and sec doc (%doc-is-failure? doc))
              (let* ((ttl (ics-org-fold-document-title doc))
                     (hdg (ics-org-fold-section-heading sec))
                     (nt  (ics-org-fold-section-note sec))
                     (blob (org-fold-section-searchable-blob doc sec))
                     (base0? (%pre-transition-baseline? sht doc sec))
                     (flen (max 16 (length (hash-ref saht sk '()))))
                     (sc-n (max 1 (fxquotient (fx* sc0 48) (fx+ 16 flen))))
                     (ph-b (let lp ((ps q-phs) (b 0))
                             (if (null? ps) b
                               (let* ((p (car ps))
                                      (pas (epistemic-extract-multilingual-atoms p))
                                      (pw (let sum ((ts pas) (s 0))
                                            (if (null? ts) (max 96 s) (sum (cdr ts) (fx+ s (hash-ref idf-ht (car ts) 32))))))
                                      (mul (if (and (pair? pas) (pair? (cdr pas))) 4 3)))
                                 (lp (cdr ps)
                                     (if (or (org-fold-ci-contains? ttl p)
                                             (org-fold-ci-contains? hdg p)
                                             (org-fold-ci-contains? nt p)
                                             (org-fold-ci-contains? blob p))
                                       (fx+ b (fx* pw mul)) b))))))
                     (rh  (min 4 (hash-ref fhit-ht sk 0)))
                     (rel-ok? (or (fx<= n-sec 32) (fx>= rh 2) (fx> ph-b 0)))
                     (sc  (if (or base0? (not rel-ok?)) 0 (fx+ (fxquotient (fx* sc-n (fx+ 3 rh)) 4) ph-b)))
                     (cur (hash-ref best-by-fdoc did #f)))
                (when (and (fx> sc 0) (or (not cur) (fx> sc (caddr cur))))
                  (hash-put! best-by-fdoc did (list doc sec sc)))))))
        fsc-ht)
      (let ((pool-cap (max 4 (fx* max-w 2))))
        (for-each (lambda (it)
                    (when (fx< (length fail-cands) pool-cap)
                      (hash-put! seen-fdoc (ics-org-fold-document-doc-id (car it)) #t)
                      (set! fail-cands (cons it fail-cands))))
                  (c4-stable-sort (map cdr (hash->list best-by-fdoc))
                                  (lambda (a b) (fx> (caddr a) (caddr b)))))))
    (set! fail-cands (reverse fail-cands))
    (if (null? fail-cands)
      (make-ics-gotcha-consolidation-receipt '() 0 0 0)
      (let* ((q-ht (let ((h (make-hash-table))) (for-each (lambda (a) (hash-put! h a #t)) q-atoms) h))
             (fdom-ht (let ((h (make-hash-table)))
                        (for-each (lambda (fc) (hash-put! h (string-downcase (ics-org-fold-document-domain (car fc))) #t))
                                  fail-cands)
                        h))
             (f-rows '()) (p-cands '()) (p-rows '()) (psec-ht (make-hash-table)))
        (for-each
          (lambda (fc)
            (let* ((fdoc (car fc)) (fsec (cadr fc))
                   (fdid (ics-org-fold-document-doc-id fdoc))
                   (fsk  (org-fold-sec-key fdid (ics-org-fold-section-sec-idx fsec)))
                   (fdom (string-downcase (ics-org-fold-document-domain fdoc)))
                   (fact (ics-org-fold-section-heading fsec)))
              (for-each
                (lambda (w)
                  (when (or (hash-key? q-ht w) (fx= (hash-length q-ht) 0))
                    (set! f-rows (cons (list fdid (string-append fdom "::" w) fact) f-rows))))
                (append (epistemic-extract-multilingual-atoms (ics-org-fold-document-title fdoc))
                        (hash-ref saht fsk '())))))
          fail-cands)
        (hash-for-each
          (lambda (psk sc)
            (when (fx> sc 0)
              (let* ((psec (hash-ref sht psk #f))
                     (pdoc (and psec (hash-ref dht (ics-org-fold-section-doc-id psec) #f))))
                (when (and psec pdoc (%doc-is-success? pdoc)
                           (%has-local-state-transition? sht pdoc psec)
                           (hash-key? fdom-ht (string-downcase (ics-org-fold-document-domain pdoc))))
                  (set! p-cands (cons (list pdoc psec psk sc) p-cands))))))
          sec-sc-ht)
        (let lp-top ((xs (c4-stable-sort p-cands (lambda (a b) (fx> (cadddr a) (cadddr b))))) (k 0))
          (when (and (pair? xs) (fx< k 12))
            (let* ((it   (car xs)) (pdoc (car it)) (psec (cadr it)) (psk (caddr it))
                   (pdid (ics-org-fold-document-doc-id pdoc))
                   (pdom (string-downcase (ics-org-fold-document-domain pdoc)))
                   (pact (ics-org-fold-section-heading psec)))
              (hash-put! psec-ht (string-append pdid "\t" pact) it)
              (for-each
                (lambda (w)
                  (when (or (hash-key? q-ht w) (fx= (hash-length q-ht) 0))
                    (set! p-rows (cons (list pdid (string-append pdom "::" w) pact) p-rows))))
                (append (epistemic-extract-multilingual-atoms (ics-org-fold-document-title pdoc))
                        (hash-ref saht psk '()))))
            (lp-top (cdr xs) (fx+ k 1))))
        (let* ((crec  (evaluate-ascent-ontology-closure
                        (make-base-ascent-ontology-spec)
                        traj-fail-steps: f-rows
                        traj-pass-steps: p-rows))
               (joins (ascent-ontology-closure-receipt-gotcha-contrasts crec))
               (best-join (make-hash-table))
               (finfo-ht  (let ((h (make-hash-table))) (for-each (lambda (fc) (hash-put! h (ics-org-fold-document-doc-id (car fc)) fc)) fail-cands) h))
               (align-df  (max 12 (fxquotient n-sec 10))))
          (for-each
            (lambda (jr)
              (let* ((fdid (car jr)) (pdid (cadr jr)) (pact (car (cddddr jr)))
                     (info (hash-ref psec-ht (string-append pdid "\t" pact) #f))
                     (fc   (hash-ref finfo-ht fdid #f)))
                (when (and info fc)
                  (let* ((fsec (cadr fc)) (pdoc (car info)) (psec (cadr info))
                         (fsk  (org-fold-sec-key fdid (ics-org-fold-section-sec-idx fsec)))
                         (psk  (caddr info))
                         (fanc (string-trim (ics-org-fold-section-anchor fsec)))
                         (panc (string-trim (ics-org-fold-section-anchor psec)))
                         (same-a? (and (fx> (string-length fanc) 0) (string-ci=? fanc panc)))
                         (fq-a (filter (lambda (w) (or (hash-key? q-ht w) (fx= (hash-length q-ht) 0))) (hash-ref saht fsk '())))
                         (sh-n (%shared-informative-atoms fq-a (hash-ref saht psk '()) dfht align-df)))
                    (when (and (%pass-has-grounded-divergence? sht fsec pdoc psec)
                               (or same-a? (fx>= sh-n 2)))
                      (let ((cur (hash-ref best-join fdid #f)))
                        (when (or (not cur) (fx> (cadddr info) (cadddr cur))) (hash-put! best-join fdid info))))))))
            joins)
          (let ((all-w '()))
            (for-each
              (lambda (fc)
                (let* ((fdoc (car fc)) (fsec (cadr fc))
                       (fdid (ics-org-fold-document-doc-id fdoc))
                       (fidx (ics-org-fold-section-sec-idx fsec))
                       (fsk  (org-fold-sec-key fdid fidx))
                       (nxt1 (hash-ref sht (org-fold-sec-key fdid (fx+ fidx 1)) #f))
                       (nxt2 (hash-ref sht (org-fold-sec-key fdid (fx+ fidx 2)) #f))
                       (panc (if (ics-org-fold-section? nxt1) (ics-org-fold-section-anchor nxt1) (ics-org-fold-section-anchor fsec)))
                       (pnote0 (string-trim (string-join (filter (lambda (s) (fx> (string-length s) 0))
                                                                 (list (ics-org-fold-section-note fsec)
                                                                       (if (ics-org-fold-section? nxt1) (ics-org-fold-section-note nxt1) "")
                                                                       (if (ics-org-fold-section? nxt2) (ics-org-fold-section-note nxt2) ""))) " -> ")))
                       (pdiff (let ((ap (if (ics-org-fold-section? nxt1) (ics-org-fold-section-appeared nxt1) (ics-org-fold-section-appeared fsec))))
                                (if (pair? ap) (org-fold-clip-str (string-join ap " ; ") 140) "")))
                       (hit   (hash-ref best-join fdid #f))
                       (pdoc  (and hit (car hit))) (psec (and hit (cadr hit)))
                       (psk   (if hit (caddr hit) "")) (pscr (if hit (cadddr hit) 0))
                       (pdid  (if pdoc (ics-org-fold-document-doc-id pdoc) ""))
                       (pact  (if psec (ics-org-fold-section-heading psec) ""))
                       (pevd  (if psec (%best-section-evidence psec idf-ht) ""))
                       (afreq (let ((h (make-hash-table)))
                                (for-each (lambda (s) (let ((k (string-downcase (string-trim (ics-org-fold-section-heading s))))) (hash-put! h k (fx+ 1 (hash-ref h k 0)))))
                                          (ics-org-fold-document-sections fdoc)) h))
                       (loop-trap? (fx>= (hash-ref afreq (string-downcase (string-trim (ics-org-fold-section-heading fsec))) 0) 2))
                       (ok0?  (and pdoc psec (ics-is-admitted-gotcha-contrast? fdid pdid #f #t #t (not (string-ci=? (ics-org-fold-section-heading fsec) pact)))))
                       (piv1  (and (or (not ok0?) loop-trap?)
                                   (let lp-p ((k 1))
                                     (and (fx<= k 3)
                                          (let* ((cand-sk (org-fold-sec-key fdid (fx+ fidx k))) (cand (hash-ref sht cand-sk #f)))
                                            (if (not (ics-org-fold-section? cand)) #f
                                              (let* ((ch (string-trim (ics-org-fold-section-heading cand))) (cl (string-downcase ch)))
                                                (if (and (%has-local-state-transition? sht fdoc cand)
                                                         (not (string-ci=? ch (ics-org-fold-section-heading fsec)))
                                                         (fx<= (hash-ref afreq cl 0) 1))
                                                  (list cand-sk ch (%best-section-evidence cand idf-ht))
                                                  (lp-p (fx+ k 1))))))))))
                       (piv   (or piv1
                                  (and (or (not ok0?) loop-trap?)
                                       (let ((f-aa (epistemic-extract-multilingual-atoms (ics-org-fold-section-heading fsec)))
                                             (fdom (string-downcase (ics-org-fold-document-domain fdoc))))
                                         (let lp-x ((rs ranked-secs))
                                           (and (pair? rs)
                                                (let* ((qsec (hash-ref sht (caar rs) #f)) (qdid (and qsec (ics-org-fold-section-doc-id qsec)))
                                                       (qdoc (and qdid (hash-ref dht qdid #f))))
                                                  (if (and qsec qdoc (not (string=? qdid fdid)) (string=? fdom (string-downcase (ics-org-fold-document-domain qdoc)))
                                                           (fx>= (%shared-informative-atoms f-aa (epistemic-extract-multilingual-atoms (ics-org-fold-section-heading qsec)) dfht n-sec) 2))
                                                    (let* ((nsk (org-fold-sec-key qdid (fx+ (ics-org-fold-section-sec-idx qsec) 1))) (cand (hash-ref sht nsk #f)))
                                                      (if (and cand (%has-local-state-transition? sht qdoc cand)
                                                               (not (string-ci=? (ics-org-fold-section-heading cand) (ics-org-fold-section-heading fsec)))
                                                               (not (string-ci=? (ics-org-fold-section-heading cand) (ics-org-fold-section-heading qsec)))
                                                               (let ((cf 0) (cl (string-downcase (string-trim (ics-org-fold-section-heading cand)))))
                                                                 (for-each (lambda (s) (when (string=? cl (string-downcase (string-trim (ics-org-fold-section-heading s)))) (set! cf (fx+ cf 1)))) (ics-org-fold-document-sections qdoc))
                                                                 (fx<= cf 1)))
                                                        (list nsk (string-trim (ics-org-fold-section-heading cand)) (%best-section-evidence qsec idf-ht))
                                                        (lp-x (cdr rs))))
                                                    (lp-x (cdr rs))))))))))
                       (ok?   (and ok0? (not (and loop-trap? piv))))
                       (nclip (if (or ok? piv) 140 220))
                       (w     (make-ics-gotcha-contrast-witness
                                fdid fsk (org-fold-clip-str (ics-org-fold-document-title fdoc) 96)
                                (org-fold-clip-str (ics-org-fold-section-heading fsec) 96)
                                (org-fold-clip-str panc 96) (org-fold-clip-str pnote0 nclip) pdiff
                                (if ok? pdid "") (cond (ok? psk) (piv (car piv)) (else ""))
                                (if ok? (org-fold-clip-str (ics-org-fold-document-title pdoc) 96) "")
                                (cond (ok? (org-fold-clip-str pact 96)) (piv (org-fold-clip-str (cadr piv) 96)) (else ""))
                                (cond (ok? pevd) (piv (caddr piv)) (else "")) (max (caddr fc) pscr))))
                  (set! all-w (cons (list ok? (and (or ok? piv) #t) w) all-w))))
              fail-cands)
            (let* ((cand-w (reverse all-w))
                   (inf-w  (filter cadr cand-w))
                   (sel0   (if (null? cand-w) '()
                             (let* ((first-w (car cand-w))
                                    (rest-w  (cdr cand-w))
                                    (need-i? (and (fx>= max-w 2) (not (cadr first-w)) (pair? inf-w))))
                               (if need-i?
                                 (cons first-w (cons (car inf-w) (filter (lambda (x) (not (eq? x (car inf-w)))) rest-w)))
                                 cand-w))))
                   (chosen (let lp-c ((xs sel0) (k 0) (acc '())) (if (or (null? xs) (fx>= k max-w)) (reverse acc) (lp-c (cdr xs) (fx+ k 1) (cons (car xs) acc)))))
                   (wlist  (map caddr chosen))
                   (n-pairs (length (filter car chosen)))
                   (n-traps (fx- (length chosen) n-pairs))
                   (txt   (ics-render-counterfactual-gotcha-section wlist max-bpe: 300))
                   (bpe   (if (fx> (string-length txt) 0) (epistemic-estimate-calibrated-bpe-tokens txt) 0)))
              (make-ics-gotcha-consolidation-receipt wlist n-pairs n-traps bpe))))))))

(def (%render-dusa-gotcha-choice-table (witnesses : :list)) => :string
  (let ((cand-rows '()) (fail-rows '()))
    (for-each
      (lambda (w)
        (using (gw w :- ics-gotcha-contrast-witness)
          (when (%witness-grounded-recovery? gw)
            (set! cand-rows (cons (list gw.fail-sec-key gw.fail-action) (cons (list gw.fail-sec-key gw.pass-action) cand-rows)))
            (set! fail-rows (cons (list gw.fail-sec-key gw.fail-action) fail-rows)))))
      witnesses)
    (if (null? cand-rows) ""
      (let* ((spec (make-base-ascent-ontology-spec))
             (crec (solve-ascent-ontology-finite-choice
                     spec
                     source-facts: `((traj_succeeded_action 2 ,(reverse cand-rows))
                                     (traj_failed_action    2 ,(reverse fail-rows)))
                     state-budget: 32)))
        (if (and (ascent-ontology-choice-receipt-admitted? crec)
                 (pair? (ascent-ontology-choice-receipt-forced-deductions crec)))
          (string-trim (format-ontology-proofs-org-table #f crec results-for: "dusa_gotcha_choice")) "")))))

(def (ics-render-counterfactual-gotcha-section (witnesses : :list) max-bpe: (cap : :fixnum := 300)) => :string
  (if (null? witnesses) ""
    (let ((lines '()) (dtbl (%render-dusa-gotcha-choice-table witnesses)))
      (for-each
        (lambda (w)
          (using (gw w :- ics-gotcha-contrast-witness)
            (let ((trap (string-append
                          "- [EMPIRICAL_FAILURE_TRAP VETOED_FAILED_ACTION id='" gw.fail-sec-key "'] FAILED_ACTION=" gw.fail-action
                          " (DO NOT RECOMMEND)"
                          (if (fx> (string-length gw.fail-post-note) 0) (string-append " | obs=" gw.fail-post-note) "")
                          (if (fx> (string-length gw.fail-post-anchor) 0) (string-append " => landed_on=" gw.fail-post-anchor) "")
                          (if (fx> (string-length gw.fail-post-diff) 0) (string-append " | +diff=" gw.fail-post-diff) "")))
                  (res  (cond
                          ((and (fx> (string-length gw.pass-doc-id) 0) (%witness-grounded-recovery? gw))
                           (string-append "\n  [CONTRASTS_WITH_VERIFIED_SUCCESS id='" gw.pass-sec-key "'] action=" gw.pass-action
                                          " | evidence=" gw.pass-evidence))
                          ((%witness-grounded-recovery? gw)
                           (string-append "\n  [EMPIRICAL_PIVOT_RECOVERY id='" gw.pass-sec-key "'] pivot_action=" gw.pass-action
                                          " | evidence=" gw.pass-evidence))
                          (else ""))))
              (set! lines (cons (string-append trap res) lines)))))
        witnesses)
      (when (fx> (string-length dtbl) 0) (set! lines (cons dtbl lines)))
      (let-values (((cl _r _f) (epistemic-truncate-to-calibrated-bpe (string-join (reverse lines) "\n") cap))) cl))))
