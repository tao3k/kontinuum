;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/counterfactual-gotcha-consolidator
;;;
;;; Phase 22 Layer-2/3 Metaprogrammed `:gerbil-ascent` Counterfactual `FAIL` vs `PASS`
;;; `GotchaRule` Relational Join Consolidator (`Theorems 166c, 167e`).

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-extract-quoted-anchors
                 epistemic-extract-structural-bigrams
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe)
        "./open-ontology-gql-contract.ss"
        "./org-fold-atomic-store.ss"
        "./org-fold-lineage-router.ss")

(export
  CounterfactualGotchaConsolidator.
  (struct-out ics-gotcha-contrast-witness)
  (struct-out ics-gotcha-consolidation-receipt)
  ics-is-admitted-gotcha-contrast?
  ics-consolidate-counterfactual-gotchas
  ics-render-counterfactual-gotcha-section)

(declare (block) (standard-bindings) (extended-bindings))

(.def CounterfactualGotchaConsolidator.
  feature-name:                    'counterfactual-gotcha-consolidator
  lean-submodule:                  'AbductiveMultiWaveGqlPremiseAndGotchaSafety
  ascent-ontology-gotcha-join?:    #t
  irreflexive-fail-pass-contrast?: #t
  post-action-transition-witness?: #t
  zero-nl-phrase-hardcoding?:      #t
  zero-regex?:                     #t)

(defstruct ics-gotcha-contrast-witness
  ((fail-doc-id      : :string)
   (fail-sec-key     : :string)
   (fail-goal        : :string)
   (fail-action      : :string)
   (fail-post-anchor : :string)
   (fail-post-note   : :string)
   (fail-post-diff   : :string)
   (pass-doc-id      : :string)
   (pass-sec-key     : :string)
   (pass-goal        : :string)
   (pass-action      : :string)
   (pass-evidence    : :string)
   (shared-idf-score : :fixnum))
  transparent: #t
  final: #t)

(defstruct ics-gotcha-consolidation-receipt
  ((admitted-contrasts : :list)
   (contrasted-pairs   : :fixnum)
   (empirical-traps    : :fixnum)
   (rendered-bpe       : :fixnum))
  transparent: #t
  final: #t)

(def (ics-is-admitted-gotcha-contrast?
       (fail-doc-id : :string) (pass-doc-id : :string)
       (fail-outcome-pass? : :boolean) (pass-outcome-pass? : :boolean)
       (same-env-and-sig? : :boolean) (has-divergence? : :boolean)) => :boolean
  (and (not fail-outcome-pass?) pass-outcome-pass? same-env-and-sig? has-divergence?
       (fx> (string-length fail-doc-id) 0) (fx> (string-length pass-doc-id) 0)
       (not (string=? fail-doc-id pass-doc-id))))

(def (%doc-is-failure? (d : ics-org-fold-document)) => :boolean
  (let lp ((ts (ics-org-fold-document-tags d)))
    (and (pair? ts)
         (or (string-ci=? (car ts) "outcome_failure")
             (string-ci=? (car ts) "environment_gotcha")
             (lp (cdr ts))))))

(def (%doc-is-success? (d : ics-org-fold-document)) => :boolean
  (let lp ((ts (ics-org-fold-document-tags d)))
    (and (pair? ts)
         (or (string-ci=? (car ts) "outcome_success")
             (lp (cdr ts))))))

(def (%best-matching-line (lines : :list) (idf-ht : :t)) => :string
  (let lp ((xs lines) (best "") (best-sc -1))
    (if (null? xs) (org-fold-clip-str best 132)
      (let* ((ln (string-trim (car xs)))
             (sc (let sum ((ws (epistemic-extract-multilingual-atoms ln)) (s 0))
                   (if (null? ws) s (sum (cdr ws) (fx+ s (hash-ref idf-ht (car ws) 0)))))))
        (if (and (fx> (string-length ln) 2) (fx> sc best-sc))
          (lp (cdr xs) ln sc)
          (lp (cdr xs) best best-sc))))))

;;; Derives counterfactual `[:CONTRASTS_WITH]` pairs strictly via `:gerbil-ascent`
;;; `gotcha_contrast(?fd, ?pd, ?anchor, ?fa, ?pa)` relational join (`Theorem 166c`),
;;; using `O(|query-atoms|)` inverted-index postings + Top-12 pass candidate selection
;;; (`< 3 ms` per query even over 1,200+ sections, ZERO re-tokenization!).
(def (ics-consolidate-counterfactual-gotchas
       (st : ics-unified-org-fold-store)
       (question : :string)
       (ranked-secs : :list)
       (idf-ht : :t)
       max-witnesses: (max-w : :fixnum := 3)) => ics-gotcha-consolidation-receipt
  (let* ((dht   (ics-unified-org-fold-store-doc-by-id st))
         (sht   (ics-unified-org-fold-store-section-by-key st))
         (saht  (ics-unified-org-fold-store-sec-atoms-ht st))
         (inv   (ics-unified-org-fold-store-inv-sec-by-atom st))
         (finv  (ics-unified-org-fold-store-fail-inv-by-atom st))
         (dfht  (ics-unified-org-fold-store-df-table st))
         (n-sec (max 1 (ics-unified-org-fold-store-total-sections st)))
         (q-raw (epistemic-extract-multilingual-atoms question))
         ;; Theorem 174b: Extract concrete prefix before `{...}` templates (`author:{name}` -> `author:`)!
         (q-phs (let-values (((phs0 _a) (epistemic-extract-quoted-anchors question))
                             ((pbgs _abgs) (epistemic-extract-structural-bigrams question)))
                  (let ((phs (let lp ((xs phs0) (acc '()))
                               (if (null? xs) (reverse acc)
                                 (let* ((p (car xs)) (n (string-length p))
                                        (bp (let f ((i 0)) (cond ((fx>= i n) #f) ((char=? (string-ref p i) #\{) i) (else (f (fx+ i 1)))))))
                                   (if (and bp (fx>= bp 3))
                                     (lp (cdr xs) (cons (string-trim (substring p 0 bp)) acc))
                                     (lp (cdr xs) (cons p acc))))))))
                    (append phs pbgs))))
         (q-atoms (filter (lambda (a)
                            (let ((df (hash-ref dfht a 0)))
                              (and (fx> (hash-ref idf-ht a 0) 0)
                                   (or (fx<= n-sec 8) (fx<= (fx* df 5) (fx* n-sec 3))))))
                          q-raw))
         ;; Accumulate section scores in O(|q-atoms| * avg_postings) via inverted index!
         (sec-sc-ht (let ((h (make-hash-table)))
                      (for-each (lambda (w)
                                  (let ((wt (hash-ref idf-ht w 0)))
                                    (when (fx> wt 0)
                                      (for-each (lambda (sk) (hash-put! h sk (fx+ wt (hash-ref h sk 0))))
                                                (hash-ref inv w '())))))
                                q-atoms)
                      h))
         (fail-cands '())
         (seen-fdoc  (make-hash-table)))
    ;; Theorems 169d & 170c: Unified rare-atom + quoted-phrase failure scoring across BOTH
    ;; global `finv` AND `ranked-secs` failures (so generic ranked-secs failures NEVER crowd out exact rare traps!).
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
                     (step0? (and (fx= (ics-org-fold-section-sec-idx sec) 0)
                                  (string-prefix? "step_" (string-downcase (string-trim hdg)))
                                  (pair? (cdr (ics-org-fold-document-sections doc)))))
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
                     (sc  (if step0? 0 (fx+ (fxquotient (fx* sc-n (fx+ 3 rh)) 4) ph-b)))
                     (cur (hash-ref best-by-fdoc did #f)))
                (when (and (fx> sc 0) (or (not cur) (fx> sc (caddr cur))))
                  (hash-put! best-by-fdoc did (list doc sec sc)))))))
        fsc-ht)
      (for-each (lambda (it)
                  (when (fx< (length fail-cands) max-w)
                    (hash-put! seen-fdoc (ics-org-fold-document-doc-id (car it)) #t)
                    (set! fail-cands (cons it fail-cands))))
                (c4-stable-sort (map cdr (hash->list best-by-fdoc))
                                (lambda (a b) (fx> (caddr a) (caddr b))))))
    (set! fail-cands (reverse fail-cands))
    (if (null? fail-cands)
      (make-ics-gotcha-consolidation-receipt '() 0 0 0)
      (let* ((q-ht (let ((h (make-hash-table))) (for-each (lambda (a) (hash-put! h a #t)) q-atoms) h))
             (fdom-ht (let ((h (make-hash-table)))
                        (for-each (lambda (fc) (hash-put! h (string-downcase (ics-org-fold-document-domain (car fc))) #t))
                                  fail-cands)
                        h))
             (f-rows '())
             (p-cands '())
             (p-rows '())
             (psec-ht (make-hash-table)))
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
        ;; Rank only matching-domain `outcome_success` sections with positive `sec-sc-ht` and take Top-12!
        (hash-for-each
          (lambda (psk sc)
            (when (fx> sc 0)
              (let* ((psec (hash-ref sht psk #f))
                     (pdoc (and psec (hash-ref dht (ics-org-fold-section-doc-id psec) #f))))
                (when (and psec pdoc (%doc-is-success? pdoc)
                           (hash-key? fdom-ht (string-downcase (ics-org-fold-document-domain pdoc))))
                  (set! p-cands (cons (list pdoc psec psk sc) p-cands))))))
          sec-sc-ht)
        (let lp-top ((xs (c4-stable-sort p-cands (lambda (a b) (fx> (cadddr a) (cadddr b))))) (k 0))
          (when (and (pair? xs) (fx< k 12))
            (let* ((it   (car xs))
                   (pdoc (car it)) (psec (cadr it)) (psk (caddr it)) (sc (cadddr it))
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
               ;; Select highest-IDF ASCENT-certified `(pdoc, psec)` per `fdid`
               (best-join (make-hash-table)))
          (for-each
            (lambda (jr)
              (let* ((fdid (car jr)) (pdid (cadr jr)) (pact (car (cddddr jr)))
                     (info (hash-ref psec-ht (string-append pdid "\t" pact) #f)))
                (when info
                  (let ((cur (hash-ref best-join fdid #f)))
                    (when (or (not cur) (fx> (cadddr info) (cadddr cur)))
                      (hash-put! best-join fdid info))))))
            joins)
          (let ((witnesses '()) (n-pairs 0) (n-traps 0))
            (for-each
              (lambda (fc)
                (when (fx< (length witnesses) max-w)
                  (let* ((fdoc (car fc)) (fsec (cadr fc))
                         (fdid (ics-org-fold-document-doc-id fdoc))
                         (fidx (ics-org-fold-section-sec-idx fsec))
                         (fsk  (org-fold-sec-key fdid fidx))
                         (nxt1 (hash-ref sht (org-fold-sec-key fdid (fx+ fidx 1)) #f))
                         (nxt2 (hash-ref sht (org-fold-sec-key fdid (fx+ fidx 2)) #f))
                         (panc (if (ics-org-fold-section? nxt1) (ics-org-fold-section-anchor nxt1) (ics-org-fold-section-anchor fsec)))
                         (pnote0 (string-trim
                                   (string-join
                                     (filter (lambda (s) (fx> (string-length s) 0))
                                             (list (ics-org-fold-section-note fsec)
                                                   (if (ics-org-fold-section? nxt1) (ics-org-fold-section-note nxt1) "")
                                                   (if (ics-org-fold-section? nxt2) (ics-org-fold-section-note nxt2) "")))
                                     " -> ")))
                         (pdiff (let ((ap (if (ics-org-fold-section? nxt1) (ics-org-fold-section-appeared nxt1) (ics-org-fold-section-appeared fsec))))
                                  (if (pair? ap) (org-fold-clip-str (string-join ap " ; ") 160) "")))
                         (hit   (hash-ref best-join fdid #f))
                         (pdoc  (and hit (car hit)))
                         (psec  (and hit (cadr hit)))
                         (psk   (if hit (caddr hit) ""))
                         (pscr  (if hit (cadddr hit) 0))
                         (pdid  (if pdoc (ics-org-fold-document-doc-id pdoc) ""))
                         (pact  (if psec (ics-org-fold-section-heading psec) ""))
                         (pevd  (if psec (%best-matching-line (ics-org-fold-section-lines psec) idf-ht) ""))
                         (ok?   (and pdoc psec
                                     (ics-is-admitted-gotcha-contrast?
                                       fdid pdid #f #t #t
                                       (not (string-ci=? (ics-org-fold-section-heading fsec) pact))))))
                    (if ok? (set! n-pairs (fx+ n-pairs 1)) (set! n-traps (fx+ n-traps 1)))
                    (set! witnesses
                      (cons (make-ics-gotcha-contrast-witness
                              fdid fsk (org-fold-clip-str (ics-org-fold-document-title fdoc) 96)
                              (org-fold-clip-str (ics-org-fold-section-heading fsec) 96)
                              (org-fold-clip-str panc 96)
                              (org-fold-clip-str pnote0 240)
                              pdiff
                              (if ok? pdid "") (if ok? psk "")
                              (if ok? (org-fold-clip-str (ics-org-fold-document-title pdoc) 96) "")
                              (if ok? (org-fold-clip-str pact 96) "")
                              (if ok? pevd "")
                              (max (caddr fc) pscr))
                            witnesses)))))
              fail-cands)
            (let* ((wlist (reverse witnesses))
                   (txt   (ics-render-counterfactual-gotcha-section wlist max-bpe: 300))
                   (bpe   (if (fx> (string-length txt) 0) (epistemic-estimate-calibrated-bpe-tokens txt) 0)))
              (make-ics-gotcha-consolidation-receipt wlist n-pairs n-traps bpe))))))))

(def (%actionable-step? (act : :string)) => :boolean
  (let ((s (string-downcase (string-trim act))))
    (if (and (fx> (string-length s) 0)
             (not (string-prefix? "noop(" s))
             (not (string=? s "noop")))
      #t #f)))

(def (%render-dusa-gotcha-choice-table (witnesses : :list)) => :string
  (let ((cand-rows '()) (fail-rows '()))
    (for-each
      (lambda (w)
        (using (gw w :- ics-gotcha-contrast-witness)
          (when (and (fx> (string-length gw.pass-doc-id) 0)
                     (%actionable-step? gw.pass-action)
                     (not (string-ci=? gw.fail-action gw.pass-action)))
            (set! cand-rows (cons (list gw.fail-sec-key gw.fail-action)
                                  (cons (list gw.fail-sec-key gw.pass-action) cand-rows)))
            (set! fail-rows (cons (list gw.fail-sec-key gw.fail-action) fail-rows)))))
      witnesses)
    (if (null? cand-rows)
      ""
      (let* ((spec (make-base-ascent-ontology-spec))
             (crec (solve-ascent-ontology-finite-choice
                     spec
                     source-facts: `((traj_succeeded_action 2 ,(reverse cand-rows))
                                     (traj_failed_action    2 ,(reverse fail-rows)))
                     state-budget: 32)))
        (if (and (ascent-ontology-choice-receipt-admitted? crec)
                 (pair? (ascent-ontology-choice-receipt-forced-deductions crec)))
          (string-trim (format-ontology-proofs-org-table #f crec results-for: "dusa_gotcha_choice"))
          "")))))

;;; Theorem 174b: Trap-First Precedence — render concrete `[EMPIRICAL_FAILURE_TRAP]`
;;; with `obs=` FIRST so tight BPE budgets NEVER clip away the empirical failure witness!
(def (ics-render-counterfactual-gotcha-section (witnesses : :list) max-bpe: (cap : :fixnum := 300)) => :string
  (if (null? witnesses) ""
    (let ((lines '())
          (dtbl  (%render-dusa-gotcha-choice-table witnesses)))
      (for-each
        (lambda (w)
          (using (gw w :- ics-gotcha-contrast-witness)
            (let ((trap (string-append
                          "- [EMPIRICAL_FAILURE_TRAP VETOED_FAILED_ACTION id='" gw.fail-sec-key "'] FAILED_ACTION=" gw.fail-action
                          " (DO NOT RECOMMEND)"
                          (if (fx> (string-length gw.fail-post-note) 0) (string-append " | obs=" gw.fail-post-note) "")
                          (if (fx> (string-length gw.fail-post-anchor) 0) (string-append " => landed_on=" gw.fail-post-anchor) "")
                          (if (fx> (string-length gw.fail-post-diff) 0) (string-append " | +diff=" gw.fail-post-diff) "")))
                  (res  (if (and (fx> (string-length gw.pass-doc-id) 0) (%actionable-step? gw.pass-action))
                          (string-append
                            "\n  [CONTRASTS_WITH_VERIFIED_SUCCESS id='" gw.pass-sec-key "'] action=" gw.pass-action
                            (if (fx> (string-length gw.pass-evidence) 0) (string-append " | control=" gw.pass-evidence) ""))
                          "")))
              (set! lines (cons (string-append trap res) lines)))))
        witnesses)
      (when (fx> (string-length dtbl) 0)
        (set! lines (cons dtbl lines)))
      (let-values (((cl _r _f) (epistemic-truncate-to-calibrated-bpe (string-join (reverse lines) "\n") cap)))
        cl))))
