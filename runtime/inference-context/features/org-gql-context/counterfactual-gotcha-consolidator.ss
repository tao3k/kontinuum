;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain-agnostic `:gerbil-ascent` counterfactual FAIL vs PASS relational join
;;; consolidator emitting native Org-tables (`counterfactual_witnesses` and
;;; `dusa_gotcha_choice`) with zero ad-hoc warning prose or `string-append` framing.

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
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-minimal-transition-path
                 epistemic-call-arg-list)
        "./open-ontology-gql-contract.ss"
        "./org-fold-atomic-store.ss"
        "./org-fold-lineage-router.ss")

(export CounterfactualGotchaConsolidator.
        (struct-out ics-gotcha-contrast-witness)
        (struct-out ics-gotcha-consolidation-receipt)
        ics-is-admitted-gotcha-contrast?
        ics-consolidate-counterfactual-gotchas
        ics-render-counterfactual-gotcha-section)

(declare (block) (standard-bindings) (extended-bindings))

(.def CounterfactualGotchaConsolidator.
  feature-name: 'counterfactual-gotcha-consolidator
  lean-submodule: 'AbductiveMultiWaveGqlPremiseAndGotchaSafety
  ascent-ontology-gotcha-join?: #t
  irreflexive-fail-pass-contrast?: #t
  post-action-transition-witness?: #t
  state-transition-witness-invariant?: #t
  zero-nl-phrase-hardcoding?: #t
  zero-regex?: #t)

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
       (fail-doc-id : :string) (pass-doc-id : :string) (fail-outcome-pass? : :boolean)
       (pass-outcome-pass? : :boolean) (same-env-and-sig? : :boolean) (has-divergence? : :boolean)) => :boolean
  (and (not fail-outcome-pass?) pass-outcome-pass? same-env-and-sig? has-divergence?
       (fx> (string-length fail-doc-id) 0)
       (fx> (string-length pass-doc-id) 0)
       (not (string=? fail-doc-id pass-doc-id))))

(def (%doc-is-failure? (d : ics-org-fold-document)) => :boolean
  (ormap (lambda (t) (or (string-ci=? t "outcome_failure") (string-ci=? t "environment_gotcha")))
         (ics-org-fold-document-tags d)))

(def (%doc-is-success? (d : ics-org-fold-document)) => :boolean
  (ormap (cut string-ci=? <> "outcome_success") (ics-org-fold-document-tags d)))

(def (%anchor-page-title (anc : :string)) => :string
  (def s (string-trim anc))
  (def n (string-length s))
  (def cut-pos
    (let scan ((i 0))
      (cond ((fx>= (fx+ i 2) n) n)
            ((and (char=? (string-ref s i) #\space)
                  (char=? (string-ref s (fx1+ i)) #\|)
                  (char=? (string-ref s (fx+ i 2)) #\space)) i)
            (else (scan (fx1+ i))))))
  (string-downcase (string-trim (substring s 0 cut-pos))))

(def (%nonempty-action-heading? (s : :string)) => :boolean
  (let ((t (string-trim s)))
    (and (fx>= (string-length t) 3) (fx<= (string-length t) 96))))

(def (%shared-informative-atoms (sa : :list) (sb : :list) (dfht : :t) (max-df : :fixnum)) => :fixnum
  (def hb (make-hash-table))
  (def seen (make-hash-table))
  (for-each (lambda (w) (when (fx<= (hash-ref dfht w 999999) max-df) (hash-put! hb w #t))) sb)
  (for-each (lambda (w) (when (hash-key? hb w) (hash-put! seen w #t))) sa)
  (hash-length seen))

(def (%text-idf-score (s : :string) (idf-ht : :t)) => :fixnum
  (def seen (make-hash-table))
  (def tot 0)
  (for-each
    (lambda (w)
      (when (and (hash-key? idf-ht w) (not (hash-key? seen w)))
        (hash-put! seen w #t)
        (set! tot (fx+ tot (hash-ref idf-ht w 0)))))
    (epistemic-extract-multilingual-atoms s))
  tot)

(def (%best-matching-line (lines : :list) (idf-ht : :t)) => :string
  (let loop ((xs lines) (best "") (best-sc -1))
    (match xs
      ([] (org-fold-clip-str best 132))
      ([raw . tail]
       (def ln (string-trim raw))
       (def sc (%text-idf-score ln idf-ht))
       (if (and (fx> (string-length ln) 2) (fx> sc best-sc))
         (loop tail ln sc)
         (loop tail best best-sc))))))

;; Composes a verified destination recovery sequence when the contrasting success
;; step (`pact`) lands on a scope exposing a novel high-IDF evidence line not yet
;; named in `pact`, plus its observed follow-up step (`idx+1`). Strictly domain-agnostic.
(def (%compose-verified-recovery-action
       (sht : :t) (pdoc : ics-org-fold-document) (psec : ics-org-fold-section)
       (pact : :string) (idf-ht : :t)) => :string
  (using ((pd pdoc :- ics-org-fold-document) (ps psec :- ics-org-fold-section))
    (def base-a (org-fold-clip-str pact 72))
    (def pact-ht
      (let ((h (make-hash-table)))
        (for-each (lambda (w) (hash-put! h w #t)) (epistemic-extract-multilingual-atoms pact))
        h))
    (def min-ctrl-sc
      (let ((mx 0))
        (hash-for-each (lambda (_k v) (when (fx> v mx) (set! mx v))) idf-ht)
        (fxmax 32 (fxmin 200 (fxquotient mx 2)))))
    (def best-ev
      (let lp ((xs (append ps.appeared ps.lines)) (best "") (bsc 0))
        (match xs
          ([] best)
          ([raw . tail]
           (def t (string-trim raw))
           (if (or (fx< (string-length t) 4) (fx> (string-length t) 140))
             (lp tail best bsc)
             (let ((sc 0) (seen (make-hash-table)))
               (for-each
                 (lambda (w)
                   (when (and (hash-key? idf-ht w) (not (hash-key? pact-ht w)) (not (hash-key? seen w)))
                     (hash-put! seen w #t)
                     (set! sc (fx+ sc (hash-ref idf-ht w 0)))))
                 (epistemic-extract-multilingual-atoms t))
               (if (and (fx>= sc min-ctrl-sc) (fx> sc bsc))
                 (lp tail (org-fold-clip-str t 56) sc)
                 (lp tail best bsc))))))))
    (if (fx= (string-length best-ev) 0)
      (org-fold-clip-str pact 96)
      (let* ((anc   (org-fold-clip-str (%anchor-page-title ps.anchor) 32))
             (nxt   (hash-ref sht (org-fold-sec-key pd.doc-id (fx1+ ps.sec-idx)) #f))
             (nhdg  (if (and (ics-org-fold-section? nxt)
                             (%nonempty-action-heading? (ics-org-fold-section-heading nxt)))
                      (org-fold-clip-str (string-trim (ics-org-fold-section-heading nxt)) 40)
                      ""))
             (mid   (if (fx> (string-length anc) 0)
                      (string-join ["[" anc ": " best-ev "]"] "")
                      (string-join ["[" best-ev "]"] ""))))
        (if (fx> (string-length nhdg) 0)
          (string-join [base-a mid nhdg] " -> ")
          (string-join [base-a mid] " -> "))))))

(def (%best-section-evidence (sec : ics-org-fold-section) (idf-ht : :t)) => :string
  (using (s sec :- ics-org-fold-section)
    (def nt   (string-trim s.note))
    (def bl   (%best-matching-line (append s.appeared s.lines) idf-ht))
    (def nsc  (if (fx> (string-length nt) 0) (%text-idf-score nt idf-ht) -1))
    (def bsc  (if (fx> (string-length bl) 0) (%text-idf-score bl idf-ht) -1))
    (def anc  (org-fold-clip-str (string-trim s.anchor) 42))
    (def body (if (and (fx> (string-length bl) 0) (or (fx= (string-length nt) 0) (fx> bsc (fx+ nsc 80))))
                bl (org-fold-clip-str nt 160)))
    (if (and (fx> (string-length anc) 0) (fx> (string-length body) 0) (not (org-fold-ci-contains? body anc)))
      (string-join ["[" anc "] " body] "")
      body)))

;; Pure structural state-transition baseline, prose-corruption, and terminal-noop filter.
(def (%pre-transition-baseline? (sht : :t) (doc : ics-org-fold-document) (sec : ics-org-fold-section)) => :boolean
  (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section))
    (def multi? (and (pair? d.sections) (pair? (cdr d.sections))))
    (def anc    (string-trim s.anchor))
    (def nxt    (hash-ref sht (org-fold-sec-key d.doc-id (fx1+ s.sec-idx)) #f))
    (def prev   (and (fx> s.sec-idx 0) (hash-ref sht (org-fold-sec-key d.doc-id (fx1- s.sec-idx)) #f)))
    (and multi?
         (or (and (fx= s.sec-idx 0)
                  (or (null? (epistemic-call-arg-list s.heading))
                      (and (null? s.appeared)
                           (fx= (string-length (string-trim s.note)) 0)
                           (ics-org-fold-section? nxt)
                           (using (ns nxt :- ics-org-fold-section)
                             (or (pair? ns.appeared)
                                 (fx> (string-length (string-trim ns.note)) 0)
                                 (not (string-ci=? anc (string-trim ns.anchor))))))))
             (and (not (%nonempty-action-heading? s.heading))
                  (ormap (lambda (sd) (%nonempty-action-heading? (ics-org-fold-section-heading sd))) d.sections))
             (and (not nxt) (ics-org-fold-section? prev) (null? s.appeared)
                  (string-ci=? anc (string-trim (ics-org-fold-section-anchor prev))))))))

(def (%has-local-state-transition? (sht : :t) (doc : ics-org-fold-document) (sec : ics-org-fold-section)) => :boolean
  (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section))
    (def anc    (string-trim s.anchor))
    (def nxt    (hash-ref sht (org-fold-sec-key d.doc-id (fx1+ s.sec-idx)) #f))
    (def prev   (and (fx> s.sec-idx 0) (hash-ref sht (org-fold-sec-key d.doc-id (fx1- s.sec-idx)) #f)))
    (def multi? (and (pair? d.sections) (pair? (cdr d.sections))))
    (and (fx> (string-length (string-trim s.heading)) 0)
         (not (%pre-transition-baseline? sht doc sec))
         (or (pair? s.appeared)
             (and (ics-org-fold-section? nxt)
                  (using (ns nxt :- ics-org-fold-section)
                    (or (pair? ns.appeared) (not (string-ci=? anc (string-trim ns.anchor))))))
             (and (ics-org-fold-section? prev)
                  (or (not (string-ci=? anc (string-trim (ics-org-fold-section-anchor prev))))
                      (fx> (string-length (string-trim s.note)) 0)))
             (not multi?)))))

(def (%pass-has-grounded-divergence? (sht : :t) (fsec : ics-org-fold-section)
                                     (pdoc : ics-org-fold-document) (psec : ics-org-fold-section)) => :boolean
  (using ((pd pdoc :- ics-org-fold-document) (ps psec :- ics-org-fold-section))
    (def panc   (string-trim ps.anchor))
    (def fanc   (string-trim (ics-org-fold-section-anchor fsec)))
    (def nxt    (hash-ref sht (org-fold-sec-key pd.doc-id (fx1+ ps.sec-idx)) #f))
    (def multi? (and (pair? pd.sections) (pair? (cdr pd.sections))))
    (or (pair? ps.appeared)
        (and (ics-org-fold-section? nxt)
             (using (ns nxt :- ics-org-fold-section)
               (or (pair? ns.appeared) (not (string-ci=? panc (string-trim ns.anchor))))))
        (and (not multi?) (fx> (string-length panc) 0) (not (string-ci=? panc fanc)))
        (and multi? (fx> ps.sec-idx 0)
             (alet (prev (hash-ref sht (org-fold-sec-key pd.doc-id (fx1- ps.sec-idx)) #f))
               (not (string-ci=? panc (string-trim (ics-org-fold-section-anchor prev)))))))))

(def (%witness-grounded-recovery? (w : ics-gotcha-contrast-witness)) => :boolean
  (using (gw w :- ics-gotcha-contrast-witness)
    (and (fx> (string-length (string-trim gw.pass-action)) 0)
         (fx> (string-length (string-trim gw.pass-evidence)) 0)
         (not (string-ci=? (string-trim gw.fail-action) (string-trim gw.pass-action))))))

(def (%extract-query-phrases (question : :string)) => :list
  (let-values (((phs0 _a) (epistemic-extract-quoted-anchors question))
               ((pbgs _b) (epistemic-extract-structural-bigrams question)))
    (def (strip-template-brace p)
      (def n (string-length p))
      (let scan ((i 0))
        (cond ((fx>= i n) p)
              ((char=? (string-ref p i) #\{)
               (if (fx>= i 3) (string-trim (substring p 0 i)) p))
              (else (scan (fx1+ i))))))
    (append (map strip-template-brace phs0) pbgs)))

(def (%majority-ranked-domain (ranked-secs : :list) (sht : :t) (dht : :t))
  (def doms
    (let take5 ((xs ranked-secs) (k 0) (acc []))
      (match xs
        ([[sk . _] . tail]
         (if (fx>= k 5)
           (reverse acc)
           (let* ((sec (hash-ref sht sk #f))
                  (doc (and sec (hash-ref dht (ics-org-fold-section-doc-id sec) #f))))
             (take5 tail (fx1+ k)
                    (if doc (cons (string-downcase (ics-org-fold-document-domain doc)) acc) acc)))))
        (_ (reverse acc)))))
  (and (pair? doms)
       (fx>= (length (filter (cut string=? <> (car doms)) doms)) 2)
       (car doms)))

;; Automaton fixed-point self-loop bonus: repeated `(page-title, heading)` with `prev-title == cur-title`.
(def (%self-loop-bonus (sht : :t) (doc : ics-org-fold-document) (sec : ics-org-fold-section) (idf-ht : :t)) => :fixnum
  (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section))
    (def hl (string-downcase (string-trim s.heading)))
    (def al (%anchor-page-title s.anchor))
    (def prv (and (fx> s.sec-idx 0) (hash-ref sht (org-fold-sec-key d.doc-id (fx1- s.sec-idx)) #f)))
    (if (not (and (ics-org-fold-section? prv) (string=? al (%anchor-page-title (ics-org-fold-section-anchor prv)))))
      0
      (let ((hf (length (filter (lambda (sd)
                                  (and (string=? hl (string-downcase (string-trim (ics-org-fold-section-heading sd))))
                                       (string=? al (%anchor-page-title (ics-org-fold-section-anchor sd)))))
                                d.sections))))
        (if (and (fx>= hf 2)
                 (ormap (lambda (a) (fx>= (hash-ref idf-ht a 0) 48))
                        (epistemic-extract-multilingual-atoms s.heading)))
          (fx* (min 4 (fx1- hf)) 900)
          0)))))

;; Law CG-1 (Retrieved-Frontier Grounding) + Law CG-2 (Success-Dominance & Loop-Trap Precision).
(def (%select-failure-candidates (st : ics-unified-org-fold-store) (ranked-secs : :list)
                                 (q-atoms : :list) (q-phs : :list) (idf-ht : :t) (max-w : :fixnum)) => :list
  (using (store st :- ics-unified-org-fold-store)
    (def dht store.doc-by-id)
    (def sht store.section-by-key)
    (def saht store.sec-atoms-ht)
    (def finv store.fail-inv-by-atom)
    (def dfht store.df-table)
    (def n-sec (fxmax 1 store.total-sections))
    (def rare-df (fxmax 16 (fxquotient n-sec 20)))
    (def rk-fail-docs (make-hash-table))
    (def fsc-ht (make-hash-table))
    (def fhit-ht (make-hash-table))
    (def best-by-fdoc (make-hash-table))
    (def top1-ok?
      (match ranked-secs
        ([[sk0 . _] . _]
         (alet* ((s0 (hash-ref sht sk0 #f))
                 (d0 (hash-ref dht (ics-org-fold-section-doc-id s0) #f)))
           (%doc-is-success? d0)))
        (else #f)))
    (def dom-cons (%majority-ranked-domain ranked-secs sht dht))
    (for-each
      (lambda (pr)
        (alet* ((s (hash-ref sht (car pr) #f))
                (did (ics-org-fold-section-doc-id s))
                (d (hash-ref dht did #f)))
          (when (%doc-is-failure? d)
            (hash-put! rk-fail-docs did #t)
            (hash-put! fsc-ht (car pr) (fxmax (hash-ref fsc-ht (car pr) 0) (fxmax 1 (fxquotient (cdr pr) 3)))))))
      ranked-secs)
    (when (and (hash-table? finv) (fx> (hash-length finv) 0))
      (for-each
        (lambda (w)
          (def wt (hash-ref idf-ht w 0))
          (def rare? (fx<= (hash-ref dfht w 999999) rare-df))
          (when (fx> wt 0)
            (for-each
              (lambda (sk)
                (hash-put! fsc-ht sk (fx+ wt (hash-ref fsc-ht sk 0)))
                (when rare? (hash-put! fhit-ht sk (fx1+ (hash-ref fhit-ht sk 0)))))
              (hash-ref finv w []))))
        q-atoms))
    (hash-for-each
      (lambda (sk sc0)
        (alet* ((sec (hash-ref sht sk #f))
                (did (ics-org-fold-section-doc-id sec))
                (doc (hash-ref dht did #f)))
          ;; Cross-trajectory failure recall: admit failure trajectories present in `ranked-secs`
          ;; OR strongly matched by rare query atoms / explicit phrases inside the active domain.
          (when (and (%doc-is-failure? doc)
                     (or (not dom-cons) (string=? dom-cons (string-downcase (ics-org-fold-document-domain doc))))
                     (not (%pre-transition-baseline? sht doc sec)))
            (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section))
              (def flen (fxmax 48 (length (hash-ref saht sk []))))
              (def sc-n (fxmax 1 (fxquotient (fx* sc0 96) (fx+ 48 flen))))
              (def hd-ph-hit? #f)
              (def ph-b 0)
              (def blob-lc #f)
              (for-each
                (lambda (p)
                  (def pas (epistemic-extract-multilingual-atoms p))
                  (def pw  (fxmax 96 (apply + 0 (map (lambda (t) (hash-ref idf-ht t 32)) pas))))
                  (def mul (if (and (pair? pas) (pair? (cdr pas))) 4 3))
                  (def hd? (org-fold-ci-contains? s.heading p))
                  (when hd? (set! hd-ph-hit? #t))
                  (when (or hd? (org-fold-ci-contains? d.title p) (org-fold-ci-contains? s.note p)
                            (begin
                              (unless blob-lc (set! blob-lc (org-fold-store-section-lc-blob st sk)))
                              (org-fold-lc-contains? blob-lc (string-downcase p))))
                    (set! ph-b (fx+ ph-b (fx* pw mul) (if hd? 1200 0)))))
                q-phs)
              (let ()
                (def loop-b (%self-loop-bonus sht doc sec idf-ht))
                (def rh (min 4 (hash-ref fhit-ht sk 0)))
                (def in-rk? (or (null? ranked-secs) (hash-key? rk-fail-docs did)))
                (def rel-ok? (if in-rk?
                               (or (fx<= n-sec 32) (fx>= rh 2) (fx> ph-b 0))
                               (and (fx> n-sec 32)
                                    (or (and (fx>= rh 2) (fx> ph-b 0)) (fx>= rh 3) hd-ph-hit?))))
                (def dom-ok? (or (not top1-ok?) hd-ph-hit? (fx> loop-b 0)
                                 (and (fx> n-sec 32) (fx> ph-b 0) (fx>= rh 2))))
                (def sc (if (or (not rel-ok?) (not dom-ok?))
                          0 (fx+ (fxquotient (fx* sc-n (fx+ 3 rh)) 4) ph-b loop-b)))
                (def cur (hash-ref best-by-fdoc did #f))
                (when (and (fx> sc 0) (or (not cur) (fx> sc (list-ref cur 2))))
                  (hash-put! best-by-fdoc did [doc sec sc])))))))
      fsc-ht)
    (let ((sorted (c4-stable-sort (map cdr (hash->list best-by-fdoc)) (lambda (a b) (fx> (list-ref a 2) (list-ref b 2))))))
      (let take-pool ((xs sorted) (cap (fxmax 4 (fx* max-w 2))) (acc []))
        (if (or (null? xs) (fx<= cap 0)) (reverse acc) (take-pool (cdr xs) (fx1- cap) (cons (car xs) acc)))))))

;; Finds a non-looping recovery pivot strictly for verified loop traps (local or same-domain cross-doc).
(def (%find-loop-pivot (sht : :t) (dht : :t) (dfht : :t) (n-sec : :fixnum) (ranked-secs : :list)
                       (fdoc : ics-org-fold-document) (fsec : ics-org-fold-section) (afreq : :t) (idf-ht : :t))
  (using ((fd fdoc :- ics-org-fold-document) (fs fsec :- ics-org-fold-section))
    (def local-piv
      (let scan ((k 1))
        (and (fx<= k 3)
             (let* ((csk (org-fold-sec-key fd.doc-id (fx+ fs.sec-idx k)))
                    (cand (hash-ref sht csk #f)))
               (and (ics-org-fold-section? cand)
                    (using (cs cand :- ics-org-fold-section)
                      (def ch (string-trim cs.heading))
                      (if (and (%has-local-state-transition? sht fdoc cand)
                               (not (string-ci=? ch fs.heading))
                               (fx<= (hash-ref afreq (string-downcase ch) 0) 1))
                        [csk ch (%best-section-evidence cand idf-ht)]
                        (scan (fx1+ k)))))))))
    (or local-piv
        (let ((f-aa (epistemic-extract-multilingual-atoms fs.heading))
              (fdom (string-downcase fd.domain)))
          (let scan-x ((rs ranked-secs))
            (match rs
              ([] #f)
              ([[qsk . _] . tail]
               (def qsec (hash-ref sht qsk #f))
               (def qdid (and qsec (ics-org-fold-section-doc-id qsec)))
               (def qdoc (and qdid (hash-ref dht qdid #f)))
               (if (and qsec qdoc (not (string=? qdid fd.doc-id))
                        (string=? fdom (string-downcase (ics-org-fold-document-domain qdoc)))
                        (fx>= (%shared-informative-atoms f-aa (epistemic-extract-multilingual-atoms (ics-org-fold-section-heading qsec)) dfht n-sec) 2))
                 (let* ((nsk  (org-fold-sec-key qdid (fx1+ (ics-org-fold-section-sec-idx qsec))))
                        (cand (hash-ref sht nsk #f)))
                   (if (and cand (%has-local-state-transition? sht qdoc cand)
                            (let ((ch (string-trim (ics-org-fold-section-heading cand))))
                              (and (not (string-ci=? ch fs.heading))
                                   (not (string-ci=? ch (ics-org-fold-section-heading qsec)))
                                   (fx<= (length (filter (lambda (s) (string-ci=? ch (string-trim (ics-org-fold-section-heading s))))
                                                         (ics-org-fold-document-sections qdoc))) 1))))
                     [nsk (string-trim (ics-org-fold-section-heading cand)) (%best-section-evidence qsec idf-ht)]
                     (scan-x tail)))
                 (scan-x tail)))))))))

;; Finds direct `(pre_anchor, action) -> landed_post_anchor` transition witnesses for
;; explicitly quoted action labels when no failure-trajectory contrast already covers them.
(def (%find-action-transition-witnesses
       (st : ics-unified-org-fold-store) (question : :string) (ranked-secs : :list)
       (idf-ht : :t) (max-w : :fixnum)) => :list
  (using (store st :- ics-unified-org-fold-store)
    (let-values (((q-quoted _a) (epistemic-extract-quoted-anchors question)))
      (def dom-cons (%majority-ranked-domain ranked-secs store.section-by-key store.doc-by-id))
      (def cands [])
      (def seen-pair (make-hash-table))
      (for-each
        (lambda (ph)
          (let* ((pt (string-trim ph))
                 (as (epistemic-extract-multilingual-atoms pt)))
            (when (and (fx>= (string-length pt) 3) (fx<= (string-length pt) 48) (pair? as))
              (let* ((sp (c4-stable-sort as (lambda (a b) (fx< (hash-ref store.df-table a 999999)
                                                               (hash-ref store.df-table b 999999)))))
                     (postings (hash-ref store.inv-sec-by-atom (car sp) [])))
                (when (fx<= (length postings) 300)
                  (for-each
                    (lambda (sk)
                      (alet* ((sec (hash-ref store.section-by-key sk #f))
                              (did (ics-org-fold-section-doc-id sec))
                              (doc (hash-ref store.doc-by-id did #f))
                              (nxt (hash-ref store.section-by-key (org-fold-sec-key did (fx1+ (ics-org-fold-section-sec-idx sec))) #f)))
                        (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section) (ns nxt :- ics-org-fold-section))
                          (def pre-a  (%anchor-page-title s.anchor))
                          (def post-a (%anchor-page-title ns.anchor))
                          (when (and (or (not dom-cons) (string=? dom-cons (string-downcase d.domain)))
                                     (org-fold-ci-contains? s.heading pt)
                                     (fx> (string-length pre-a) 0)
                                     (fx> (string-length post-a) 0)
                                     (not (string-ci=? pre-a post-a)))
                            (let ((pk (string-join [pre-a (string-downcase (string-trim s.heading)) post-a] "|")))
                              (unless (hash-key? seen-pair pk)
                                (hash-put! seen-pair pk #t)
                                (let ((sc (fx+ (%text-idf-score s.anchor idf-ht)
                                               (%text-idf-score ns.anchor idf-ht)
                                               (%text-idf-score d.title idf-ht))))
                                  (set! cands (cons (cons sc [doc sec nxt]) cands)))))))))
                    postings))))))
        q-quoted)
      (let ((ord (c4-stable-sort cands (lambda (a b) (fx> (car a) (car b))))))
        (let take ((xs ord) (k 0) (acc []))
          (if (or (null? xs) (fx>= k max-w))
            (reverse acc)
            (with ([sc doc sec nxt] (car xs))
              (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section) (ns nxt :- ics-org-fold-section))
                (def sk (org-fold-sec-key d.doc-id s.sec-idx))
                (def pre-a (org-fold-clip-str (%anchor-page-title s.anchor) 44))
                (def post-a (org-fold-clip-str (%anchor-page-title ns.anchor) 48))
                (def pnote (org-fold-clip-str
                             (string-trim (string-join (filter (lambda (x) (fx> (string-length x) 0)) [s.note ns.note]) " -> "))
                             140))
                (def ev (string-join ["[" pre-a " -> " post-a "] " pnote] ""))
                (take (cdr xs) (fx1+ k)
                      (cons (make-ics-gotcha-contrast-witness
                              d.doc-id sk (org-fold-clip-str d.title 96) (org-fold-clip-str s.heading 96)
                              post-a ev "" "" "" "OBSERVED_ACTION_TRANSITION" "" "" sc)
                            acc))))))))))

;; Derives counterfactual FAIL vs PASS contrast pairs strictly via `:gerbil-ascent` relational join.
(def (ics-consolidate-counterfactual-gotchas
       (st : ics-unified-org-fold-store) (question : :string) (ranked-secs : :list)
       (idf-ht : :t) max-witnesses: (max-w : :fixnum := 3)) => ics-gotcha-consolidation-receipt
  (using (store st :- ics-unified-org-fold-store)
    (def dht store.doc-by-id)
    (def sht store.section-by-key)
    (def saht store.sec-atoms-ht)
    (def inv store.inv-sec-by-atom)
    (def dfht store.df-table)
    (def n-sec (fxmax 1 store.total-sections))
    (def q-phs (%extract-query-phrases question))
    (def q-atoms
      (filter (lambda (a)
                (and (fx> (hash-ref idf-ht a 0) 0)
                     (or (fx<= n-sec 8) (fx<= (fx* (hash-ref dfht a 0) 5) (fx* n-sec 3)))))
              (epistemic-extract-multilingual-atoms question)))
    (def fail-cands (%select-failure-candidates st ranked-secs q-atoms q-phs idf-ht max-w))
    (if (null? fail-cands)
      (let* ((trans-w (%find-action-transition-witnesses st question ranked-secs idf-ht (min 2 max-w)))
             (txt     (if (pair? trans-w) (ics-render-counterfactual-gotcha-section trans-w max-bpe: 240) ""))
             (bpe     (if (fx> (string-length txt) 0) (epistemic-estimate-calibrated-bpe-tokens txt) 0)))
        (make-ics-gotcha-consolidation-receipt trans-w 0 (length trans-w) bpe))
      (let ((q-ht (make-hash-table)) (fdom-ht (make-hash-table)) (sec-sc-ht (make-hash-table))
            (rk-ok-ht (make-hash-table)) (psec-ht (make-hash-table)) (finfo-ht (make-hash-table))
            (best-join (make-hash-table)) (f-rows []) (p-rows []) (p-cands []))
        (for-each (lambda (a) (hash-put! q-ht a #t)) q-atoms)
        (for-each (lambda (w)
                    (def wt (hash-ref idf-ht w 0))
                    (when (fx> wt 0)
                      (for-each (lambda (sk) (hash-put! sec-sc-ht sk (fx+ wt (hash-ref sec-sc-ht sk 0))))
                                (hash-ref inv w []))))
                  q-atoms)
        (for-each
          (lambda (fc)
            (with ([fdoc fsec _] fc)
              (using ((fd fdoc :- ics-org-fold-document) (fs fsec :- ics-org-fold-section))
                (def fdom (string-downcase fd.domain))
                (def fsk (org-fold-sec-key fd.doc-id fs.sec-idx))
                (hash-put! fdom-ht fdom #t)
                (hash-put! finfo-ht fd.doc-id fc)
                (for-each
                  (lambda (w)
                    (when (or (hash-key? q-ht w) (fx= (hash-length q-ht) 0))
                      (set! f-rows (cons [fd.doc-id (string-join [fdom w] "::") fs.heading] f-rows))))
                  (append (epistemic-extract-multilingual-atoms fd.title) (hash-ref saht fsk []))))))
          fail-cands)
        (for-each
          (lambda (pr)
            (alet* ((psec (hash-ref sht (car pr) #f))
                    (pdoc (hash-ref dht (ics-org-fold-section-doc-id psec) #f)))
              (when (and (%doc-is-success? pdoc) (%has-local-state-transition? sht pdoc psec)
                         (hash-key? fdom-ht (string-downcase (ics-org-fold-document-domain pdoc))))
                (hash-put! rk-ok-ht (car pr) #t)
                (hash-put! sec-sc-ht (car pr) (fxmax (hash-ref sec-sc-ht (car pr) 0) (fx+ 2000 (cdr pr)))))))
          ranked-secs)
        (hash-for-each
          (lambda (psk sc)
            (when (fx> sc 0)
              (alet* ((psec (hash-ref sht psk #f))
                      (pdoc (hash-ref dht (ics-org-fold-section-doc-id psec) #f)))
                (when (and (%doc-is-success? pdoc) (%has-local-state-transition? sht pdoc psec)
                           (hash-key? fdom-ht (string-downcase (ics-org-fold-document-domain pdoc))))
                  (set! p-cands (cons [pdoc psec psk sc] p-cands))))))
          sec-sc-ht)
        (let take-p ((xs (c4-stable-sort p-cands (lambda (a b) (fx> (list-ref a 3) (list-ref b 3))))) (k 0))
          (when (and (pair? xs) (fx< k 20))
            (with ([pdoc psec psk _] (car xs))
              (using ((pd pdoc :- ics-org-fold-document) (ps psec :- ics-org-fold-section))
                (def pdom (string-downcase pd.domain))
                (hash-put! psec-ht (string-join [pd.doc-id ps.heading] "\t") (car xs))
                (for-each
                  (lambda (w)
                    (when (or (hash-key? q-ht w) (fx= (hash-length q-ht) 0))
                      (set! p-rows (cons [pd.doc-id (string-join [pdom w] "::") ps.heading] p-rows))))
                  (append (epistemic-extract-multilingual-atoms pd.title) (hash-ref saht psk [])))))
            (take-p (cdr xs) (fx1+ k))))
        (let ()
          (def crec (evaluate-ascent-ontology-closure (make-base-ascent-ontology-spec)
                      traj-fail-steps: f-rows traj-pass-steps: p-rows))
          (def align-df (fxmax 12 (fxquotient n-sec 20)))
          (def (build-witness fc)
            (with ([fdoc fsec fscr] fc)
              (using ((fd fdoc :- ics-org-fold-document) (fs fsec :- ics-org-fold-section))
                (def fsk  (org-fold-sec-key fd.doc-id fs.sec-idx))
                (def nxt1 (hash-ref sht (org-fold-sec-key fd.doc-id (fx1+ fs.sec-idx)) #f))
                (def nxt2 (hash-ref sht (org-fold-sec-key fd.doc-id (fx+ fs.sec-idx 2)) #f))
                (def panc (if (ics-org-fold-section? nxt1) (ics-org-fold-section-anchor nxt1) fs.anchor))
                (def notes (filter (lambda (s) (fx> (string-length s) 0))
                                   [fs.note (if (ics-org-fold-section? nxt1) (ics-org-fold-section-note nxt1) "")
                                            (if (ics-org-fold-section? nxt2) (ics-org-fold-section-note nxt2) "")]))
                (def pnote0 (string-trim (string-join notes " -> ")))
                (def ap     (if (ics-org-fold-section? nxt1) (ics-org-fold-section-appeared nxt1) fs.appeared))
                (def pdiff  (if (pair? ap) (org-fold-clip-str (string-join ap " ; ") 180) ""))
                (def afreq  (make-hash-table))
                (for-each (lambda (s) (def k (string-downcase (string-trim (ics-org-fold-section-heading s))))
                                      (hash-put! afreq k (fx1+ (hash-ref afreq k 0)))) fd.sections)
                (let ()
                  (def loop-trap? (fx>= (hash-ref afreq (string-downcase (string-trim fs.heading)) 0) 2))
                  (def piv (and loop-trap? (%find-loop-pivot sht dht dfht n-sec ranked-secs fdoc fsec afreq idf-ht)))
                  (def hit (hash-ref best-join fd.doc-id #f))
                  (defvalues (pdoc psec psk pscr)
                    (match hit ([pd ps pk sc] (values pd ps pk sc)) (else (values #f #f "" 0))))
                  (def pdid (if pdoc (ics-org-fold-document-doc-id pdoc) ""))
                  (def pact (if psec (ics-org-fold-section-heading psec) ""))
                  (def ok0? (and pdoc psec (ics-is-admitted-gotcha-contrast? fd.doc-id pdid #f #t #t (not (string-ci=? fs.heading pact)))))
                  (def ok?  (and ok0? (not (and loop-trap? piv))))
                  (def nclip (if (or ok? piv) 200 280))
                  (def comp-pact (if ok? (%compose-verified-recovery-action sht pdoc psec pact idf-ht) ""))
                  (def w (make-ics-gotcha-contrast-witness
                           fd.doc-id fsk (org-fold-clip-str fd.title 96) (org-fold-clip-str fs.heading 96)
                           (org-fold-clip-str panc 96) (org-fold-clip-str pnote0 nclip) pdiff
                           (if ok? pdid "")
                           (cond (ok? psk) (piv (car piv)) (else ""))
                           (if ok? (org-fold-clip-str (ics-org-fold-document-title pdoc) 96) "")
                           (cond (ok? comp-pact) (piv (org-fold-clip-str (cadr piv) 96)) (else ""))
                           (cond (ok? (%best-section-evidence psec idf-ht)) (piv (caddr piv)) (else ""))
                           (fxmax fscr pscr)))
                  [ok? (and (or ok? piv) #t) w]))))
          (for-each
            (lambda (jr)
              (match jr
                ([fdid pdid _ _ pact]
                 (alet* ((info (hash-ref psec-ht (string-join [pdid pact] "\t") #f))
                         (fc   (hash-ref finfo-ht fdid #f)))
                   (with (([_ fsec _] fc) ([pdoc psec psk pscr] info))
                     (def fsk (org-fold-sec-key fdid (ics-org-fold-section-sec-idx fsec)))
                     (def fanc (string-trim (ics-org-fold-section-anchor fsec)))
                     (def panc (string-trim (ics-org-fold-section-anchor psec)))
                     (def fq-a (filter (lambda (w) (or (hash-key? q-ht w) (fx= (hash-length q-ht) 0)))
                                       (append (epistemic-extract-multilingual-atoms (ics-org-fold-document-title (car fc)))
                                               (hash-ref saht fsk []))))
                     (def pq-a (append (epistemic-extract-multilingual-atoms (ics-org-fold-document-title pdoc))
                                       (hash-ref saht psk [])))
                     (def sh-n (%shared-informative-atoms fq-a pq-a dfht align-df))
                     (when (and (%pass-has-grounded-divergence? sht fsec pdoc psec)
                                (or (and (fx> (string-length fanc) 0) (string-ci=? fanc panc))
                                    (fx>= sh-n 2)
                                    (and (fx>= sh-n 1) (hash-key? rk-ok-ht psk))))
                       (let (cur (hash-ref best-join fdid #f))
                         (when (or (not cur) (fx> pscr (list-ref cur 3)))
                           (hash-put! best-join fdid info)))))))
                (_ (void))))
            (ascent-ontology-closure-receipt-gotcha-contrasts crec))
          (let ()
            (def cand-w (map build-witness fail-cands))
            (def inf-w  (filter cadr cand-w))
            (def sel0
              (match cand-w
                ([] [])
                ([first-w . rest-w]
                 (if (and (fx>= max-w 2) (not (cadr first-w)) (pair? inf-w))
                   [first-w (car inf-w) (filter (lambda (x) (not (eq? x (car inf-w)))) rest-w) ...]
                   cand-w))))
            (def chosen
              (let ((seen-p (make-hash-table)))
                (let take-w ((xs sel0) (k 0) (acc []))
                  (if (or (null? xs) (fx>= k max-w))
                    (reverse acc)
                    (let* ((it (car xs)) (pk (ics-gotcha-contrast-witness-pass-sec-key (caddr it))))
                      (if (and (fx> (string-length pk) 0) (hash-key? seen-p pk))
                        (take-w (cdr xs) k acc)
                        (begin (when (fx> (string-length pk) 0) (hash-put! seen-p pk #t))
                               (take-w (cdr xs) (fx1+ k) (cons it acc)))))))))
            (def wlist0 (map caddr chosen))
            ;; Always augment with direct quoted-action `(pre_anchor, action) -> landed_post_anchor`
            ;; transition witnesses when not already covered by `wlist0`!
            (def trans-w (%find-action-transition-witnesses st question ranked-secs idf-ht 1))
            (def wlist
              (if (and (pair? trans-w)
                       (not (ormap (lambda (w)
                                     (string-ci=? (ics-gotcha-contrast-witness-fail-sec-key w)
                                                  (ics-gotcha-contrast-witness-fail-sec-key (car trans-w))))
                                   wlist0)))
                (let ((cap-n (fxmax 1 (fx1- max-w))))
                  (cons (car trans-w)
                        (let take ((xs wlist0) (k 0) (a []))
                          (if (or (null? xs) (fx>= k cap-n)) (reverse a) (take (cdr xs) (fx1+ k) (cons (car xs) a))))))
                wlist0))
            (def n-pairs (length (filter car chosen)))
            (def txt (ics-render-counterfactual-gotcha-section wlist max-bpe: 480))
            (def bpe (if (fx> (string-length txt) 0) (epistemic-estimate-calibrated-bpe-tokens txt) 0))
            (make-ics-gotcha-consolidation-receipt wlist n-pairs (fx- (length wlist) n-pairs) bpe)))))))

(def (%render-dusa-gotcha-choice-table (witnesses : :list)) => :string
  (def cand-rows [])
  (def fail-rows [])
  (for-each
    (lambda (w)
      (using (gw w :- ics-gotcha-contrast-witness)
        (when (%witness-grounded-recovery? gw)
          (set! cand-rows (cons [gw.fail-sec-key gw.fail-action] (cons [gw.fail-sec-key gw.pass-action] cand-rows)))
          (set! fail-rows (cons [gw.fail-sec-key gw.fail-action] fail-rows)))))
    witnesses)
  (if (null? cand-rows)
    ""
    (let (crec (solve-ascent-ontology-finite-choice
                 (make-base-ascent-ontology-spec)
                 source-facts: `((traj_succeeded_action 2 ,(reverse cand-rows))
                                 (traj_failed_action    2 ,(reverse fail-rows)))
                 state-budget: 32))
      (if (and (ascent-ontology-choice-receipt-admitted? crec)
               (pair? (ascent-ontology-choice-receipt-forced-deductions crec)))
        (string-trim (format-ontology-proofs-org-table #f crec results-for: "dusa_gotcha_choice"))
        ""))))

;; Renders counterfactual FAIL vs PASS/PIVOT witnesses as native Org-tables
;; (`#+RESULTS: counterfactual_witnesses` + `#+RESULTS: dusa_gotcha_choice`).
(def (ics-render-counterfactual-gotcha-section (witnesses : :list) max-bpe: (cap : :fixnum := 480)) => :string
  (if (null? witnesses)
    ""
    (let* ((dtbl (%render-dusa-gotcha-choice-table witnesses))
           (dbpe (if (fx> (string-length dtbl) 0) (epistemic-estimate-calibrated-bpe-tokens dtbl) 0))
           (use-d? (and (fx> dbpe 0) (fx<= dbpe (fxquotient (fx* cap 40) 100))))
           (wcap (fxmax 120 (if use-d? (fx- cap (fx+ dbpe 4)) cap)))
           (rows
            (map (lambda (w)
                   (using (gw w :- ics-gotcha-contrast-witness)
                     (def rec? (%witness-grounded-recovery? gw))
                     (def kind
                       (cond ((and (fx> (string-length gw.pass-doc-id) 0) rec?) "CONTRASTS_WITH_VERIFIED_SUCCESS")
                             (rec? "EMPIRICAL_PIVOT_RECOVERY")
                             ((string=? gw.pass-goal "OBSERVED_ACTION_TRANSITION") "OBSERVED_ACTION_TRANSITION")
                             (else "EMPIRICAL_FAILURE_TRAP")))
                     (def f-sym
                       (string-join
                         (filter (lambda (s) (fx> (string-length s) 0))
                                 [(org-fold-clip-str gw.fail-post-note (if rec? 110 170))
                                  (if (and (fx> (string-length gw.fail-post-diff) 0)
                                           (not (org-fold-ci-contains? gw.fail-post-note gw.fail-post-diff)))
                                    (string-append "+DIFF: " (org-fold-clip-str gw.fail-post-diff (if rec? 90 130)))
                                    "")])
                         " ; "))
                     (def obs
                       (cond (rec?
                              (if (fx> (string-length f-sym) 0)
                                (string-join [f-sym (org-fold-clip-str gw.pass-evidence 160)] " | OK: ")
                                (org-fold-clip-str gw.pass-evidence 190)))
                             ((fx> (string-length f-sym) 0) f-sym)
                             (else (org-fold-clip-str gw.fail-post-diff 160))))
                     [kind gw.fail-sec-key gw.fail-action (org-fold-clip-str gw.fail-post-anchor 52)
                      (if rec? gw.pass-sec-key "") (if rec? gw.pass-action "") obs]))
                 witnesses))
           (wtbl (string-trim
                   (format-org-table
                     (make-org-table-spec
                       headers: '("kind" "fail_id" "vetoed_failed_action" "landed_anchor" "contrast_id" "verified_action" "evidence")
                       rows: rows
                       results-for: "counterfactual_witnesses")))))
      (let-values (((wtxt _r _f) (epistemic-truncate-to-calibrated-bpe wtbl wcap)))
        (def full (if use-d? (string-join [wtxt dtbl] "\n") wtxt))
        (let-values (((cl _r2 _f2) (epistemic-truncate-to-calibrated-bpe full cap))) cl)))))
