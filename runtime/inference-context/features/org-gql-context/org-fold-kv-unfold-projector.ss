;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Prefix-conserving Stratum-0/1/2 EMUU-KV projector emitting native Org-mode
;;; sub-headings, `:PROPERTIES:` drawers, and `OrgTable` blocks via upstream
;;; `orgize` (`:orgize/languages/org/modules/org-edit/func`) and `OrgTableSpec`.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
                 epistemic-verify-closed-world-premise
                 closed-world-premise-receipt-verdict
                 closed-world-premise-receipt-missing-witnesses)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-minimal-transition-path
                 epistemic-compress-minimal-transition-path)
        "./org-fold-atomic-store.ss"
        "./org-fold-lineage-router.ss"
        (only-in "./conjunctive-transition-recall.ss" ics-extract-query-centered-title-excerpt)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec format-org-section
                 +org-edit-default-done-keywords+)
        (only-in "./open-ontology-gql-contract.ss"
                 ascent-ontology-spec? make-base-ascent-ontology-spec
                 render-ascent-ontology-spec-babel-block make-org-table-spec format-org-table)
        (only-in "./structural-ast-scope-projector.ss"
                 ics-extract-structural-ast-inventory ics-render-structural-ast-inventory)
        (only-in "./ascent-closed-ast-auditor.ss" ics-evaluate-ascent-closed-ast-audit)
        "./counterfactual-gotcha-consolidator.ss"
        "./star-causal-org-kv-projector.ss"
        (only-in "./symbolic-dred-proof-projector.ss" ics-symbolic-dred-redact-secrets)
        (prefix-in "./memory-math-kernel.ss" math.)
        (prefix-in "./swa-envelope-policy.ss" swa.)
        (prefix-in "./epistemic-causal-lineage-frontier.ss" lin.))

(export OrgFoldKvUnfoldProjector.
        ics-unified-org-fold-query
        ics-unified-org-fold-store->unfold-records)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgFoldKvUnfoldProjector.
  feature-name: 'org-fold-kv-unfold-projector
  emuu-kv-prefix-conserving?: #t
  atomic-verbatim-block-conserved?: #t
  swa-dual-turn-calibrated?: #t
  zero-nl-phrase-hardcoding?: #t
  zero-regex?: #t)

;; Delegates all Level-2 Org section emission directly to upstream `orgize`
;; (`make-org-section-spec` + `format-org-section`) and `agentic-ai-lab` `OrgTableSpec`.
(def (%clean-prop-val (raw : :string)) => :string
  (string-join (filter (lambda (s) (fx> (string-length s) 0))
                       (map string-trim (string-split raw #\newline)))
               " "))

(def (%emit-orgize-subsection (title : :string) (todo : :t) (tags : :list) (props : :list) (body : :string)) => :string
  (def clean-title
    (let (t (%clean-prop-val title))
      (if (fx> (string-length t) 0) t "section")))
  (def clean-props
    (filter pair?
      (map (lambda (pr)
             (with ([k . v] pr)
               (def sv (%clean-prop-val v))
               (if (fx> (string-length sv) 0) (cons k sv) [])))
           props)))
  (string-trim
    (format-org-section
      (make-org-section-spec 2 clean-title
        todo: todo tags: tags properties: clean-props body: body))))

(def (%join-nonempty (parts : :list) (sep : :string := "\n")) => :string
  (string-join (filter (lambda (s) (fx> (string-length s) 0)) parts) sep))

(def (%doc-chron-less? (a : ics-org-fold-document) (b : ics-org-fold-document)) => :boolean
  (def ta (ics-org-fold-document-timestamp a))
  (def tb (ics-org-fold-document-timestamp b))
  (if (= ta tb) (string<? (ics-org-fold-document-doc-id a) (ics-org-fold-document-doc-id b)) (< ta tb)))

(def (%build-l0-corpus-directory (st : ics-unified-org-fold-store) (max-bpe : :fixnum))
  (using (store st :- ics-unified-org-fold-store)
    (def cht store.l0-atlas-cache)
    (cond
      ((and (hash-table? cht) (hash-ref cht max-bpe #f))
       => (lambda (cached) (with ([secs cov used] cached) (values secs cov used))))
      (else
       (def docs (c4-stable-sort store.documents %doc-chron-less?))
       (def n-docs (fxmax 1 (length docs)))
       (def topic-k (if (fx<= n-docs 32) 4 0))
       (def rows [])
       (def used 18)
       (def cov (make-hash-table))
       (for-each
         (lambda (doc)
           (when (fx< used max-bpe)
             (using (d doc :- ics-org-fold-document)
               (def ol (swa.doc-outcome-label d.tags))
               (def out-s (cond ((org-fold-ci-contains? ol "fail") "FAILED")
                                ((org-fold-ci-contains? ol "succ") "DONE")
                                (else (org-fold-clip-str d.date-str 10))))
               (def sum-s
                 (if (fx> topic-k 0)
                   (let (ta (swa.compute-doc-shannon-topic-atoms
                              (map (lambda (s) (org-fold-sec-key d.doc-id (ics-org-fold-section-sec-idx s))) d.sections)
                              store.sec-atoms-ht store.doc-df-table n-docs max-atoms: topic-k))
                     (if (pair? ta) (string-join ta ",") (org-fold-clip-str d.title 34)))
                   (org-fold-clip-str d.title 36)))
               (def row [d.doc-id (org-fold-clip-str d.domain 14) out-s sum-s])
               (def rbpe (fxmax 5 (epistemic-estimate-calibrated-bpe-tokens (string-join row " | "))))
               (when (fx<= (fx+ used rbpe) max-bpe)
                 (set! rows (cons row rows))
                 (set! used (fx+ used rbpe))
                 (hash-put! cov d.doc-id #t)))))
         docs)
       (let ()
         (def tbl-txt
           (if (pair? rows)
             (string-trim (format-org-table (make-org-table-spec
                                              headers: '("doc_id" "env" "status" "summary")
                                              rows: (reverse rows)
                                              name: "l0_corpus_directory")))
             ""))
         (def act-used (if (fx> (string-length tbl-txt) 0) (fx+ 38 (epistemic-estimate-calibrated-bpe-tokens tbl-txt)) 0))
         (def secs
           (if (fx> (string-length tbl-txt) 0)
             [(make-ics-star-causal-section-input "l0_folded_corpus_directory" "FOLDED L0 CORPUS DIRECTORY (GQL UNFOLDABLE)" tbl-txt 10 [])]
             []))
         (when (hash-table? cht) (hash-put! cht max-bpe [secs cov act-used]))
         (values secs cov act-used))))))

(def (%clean-anchor-title (anc : :string) (dstr : :string) (cap : :fixnum := 18)) => :string
  (if (or (fx= (string-length anc) 0) (string=? anc dstr))
    ""
    (let* ((n  (string-length anc))
           (q1 (let scan ((i 0)) (cond ((fx>= i n) #f) ((char=? (string-ref anc i) #\') (fx1+ i)) (else (scan (fx1+ i))))))
           (q2 (and q1 (let scan ((j q1)) (cond ((fx>= j n) #f) ((char=? (string-ref anc j) #\') j) (else (scan (fx1+ j)))))))
           (r0 (if (and q1 q2 (fx> q2 q1)) (substring anc q1 q2) anc))
           (rn (string-length r0))
           (rw (let scan ((k 0))
                 (cond ((fx> (fx+ k 3) rn) r0)
                       ((string=? (substring r0 k (fx+ k 3)) " | ") (substring r0 0 k))
                       (else (scan (fx1+ k)))))))
      (org-fold-clip-str (string-trim rw) cap))))

(def (%clip-action-ends (s : :string) (cap : :fixnum)) => :string
  (def sn (string-length s))
  (def os (open-output-string))
  (def cl
    (let scan ((i 0))
      (cond ((fx>= i sn) (string-trim (get-output-string os)))
            ((and (fx<= (fx+ i 6) sn) (char=? (string-ref s i) #\\)
                  (char-ci=? (string-ref s (fx1+ i)) #\u) (memv (char-downcase (string-ref s (fx+ i 2))) '(#\e #\f)))
             (scan (fx+ i (if (and (fx< (fx+ i 6) sn) (char=? (string-ref s (fx+ i 6)) #\space)) 7 6))))
            ((let (cp (char->integer (string-ref s i))) (and (fx>= cp #xe000) (fx<= cp #xf8ff))) (scan (fx1+ i)))
            (else (write-char (string-ref s i) os) (scan (fx1+ i))))))
  (def n (string-length cl))
  (if (or (fx<= n cap) (fx< cap 20))
    (org-fold-clip-str cl cap)
    (string-join [(substring cl 0 (fx- cap 10)) (substring cl (fx- n 8) n)] "..")))

;; Renders a document L1 outline as a native `orgize` subsection + `:PROPERTIES:` drawer.
(def (%render-doc-l1-outline (doc : ics-org-fold-document) (idf-opt : :t := #f) (phs-opt : :list := [])
                             full-steps?: (full? : :boolean := #f)) => :string
  (using (d doc :- ics-org-fold-document)
    (def dstr (org-fold-clip-str d.date-str 10))
    (def out-l (swa.doc-outcome-label d.tags))
    (def t-disp
      (if (or (hash-table? idf-opt) (pair? phs-opt))
        (ics-extract-query-centered-title-excerpt d.title idf-opt phs-opt (if full? 96 48))
        (org-fold-clip-str d.title (if full? 96 48))))
    (def runs0
      (let scan ((xs d.sections) (cur-t #f) (s0 0) (s1 0) (acc []))
        (match xs
          ([] (reverse (if cur-t (cons [s0 s1 cur-t] acc) acc)))
          ([sec . tail]
           (using (s sec :- ics-org-fold-section)
             (def pt  (%clean-anchor-title s.anchor d.date-str 26))
             (def lbl (if (fx> (string-length pt) 0) pt (org-fold-clip-str s.heading 22)))
             (cond ((not cur-t)          (scan tail lbl s.sec-idx s.sec-idx acc))
                   ((string=? lbl cur-t) (scan tail cur-t s0 s.sec-idx acc))
                   (else                 (scan tail lbl s.sec-idx s.sec-idx (cons [s0 s1 cur-t] acc)))))))))
    (def runs
      (if (or full? (fx<= (length runs0) 8))
        runs0
        (let (seen-l (make-hash-table))
          (filter (lambda (r)
                    (and (not (hash-key? seen-l (caddr r)))
                         (begin (hash-put! seen-l (caddr r) #t) #t)))
                  runs0))))
    (def flow
      (string-join
        (map (lambda (r)
               (with ([a b lbl] r)
                 (def rng (if (fx> b a) (string-join [(number->string a) (number->string b)] "-") (number->string a)))
                 (string-join ["s" rng ":" lbl] "")))
             runs)
        ">"))
    (def act-all
      (epistemic-compress-minimal-transition-path
        (map (lambda (s)
               (using (ss s :- ics-org-fold-section)
                 [ss.sec-idx ss.heading (%clean-anchor-title ss.anchor d.date-str 24) (pair? ss.appeared)]))
             d.sections)))
    (def n-act (length act-all))
    (def step-cap (if full? 40 16))
    (def act-l
      (let pick ((xs act-all) (pos 0) (k 0) (acc []))
        (match xs
          ([] (reverse acc))
          ([[idx h chg?] . tail]
           (cond ((fx>= k step-cap) (reverse acc))
                 ((or full? (fx<= n-act step-cap) (fx< pos 8) chg? (fx>= pos (fx- n-act 4)))
                  (pick tail (fx1+ pos) (fx1+ k)
                        (cons (string-join ["s" (number->string idx) ":" (%clip-action-ends h (if full? 48 36))] "") acc)))
                 (else (pick tail (fx1+ pos) k acc)))))))
    (def todo
      (cond ((org-fold-ci-contains? out-l "succ") (car (or (member "DONE" +org-edit-default-done-keywords+) '("DONE"))))
            ((org-fold-ci-contains? out-l "fail") (car (or (member "FAILED" +org-edit-default-done-keywords+) '("FAILED"))))
            (else #f)))
    (def steps-s (string-join act-l ">"))
    (%emit-orgize-subsection
      t-disp todo []
      (append (list (cons "ID" d.doc-id) (cons "DATE" dstr) (cons "FLOW" flow) (cons "STEPS" steps-s))
              (if full? (list (cons "TOTAL_STEPS" (number->string n-act))) '()))
      "")))

(def (%format-next-state-desc (nxt-sec : :t) (dstr : :string) (idf-ht : :t) (phrases : :list)) => :string
  (if (not (ics-org-fold-section? nxt-sec))
    ""
    (using (ns nxt-sec :- ics-org-fold-section)
      (def nxt-a (%clean-anchor-title ns.anchor dstr 28))
      (def (score-line ln)
        (def sc (fx* 400 (length (filter (cut org-fold-ci-contains? ln <>) phrases))))
        (for-each (lambda (w) (set! sc (fx+ sc (hash-ref idf-ht w 0)))) (epistemic-extract-multilingual-atoms ln))
        (cons sc ln))
      (def nap-ord (if (pair? ns.appeared) (map cdr (c4-stable-sort (map score-line ns.appeared) (lambda (a b) (fx> (car a) (car b))))) []))
      (def nap-s
        (let take3 ((xs nap-ord) (k 0) (acc []))
          (if (or (null? xs) (fx>= k 3)) (string-join (reverse acc) " ; ")
            (take3 (cdr xs) (fx1+ k) (cons (%clip-action-ends (car xs) 54) acc)))))
      (if (or (fx> (string-length nxt-a) 0) (fx> (string-length nap-s) 0))
        (%join-nonempty [(%clip-action-ends ns.heading 32)
                         (if (fx> (string-length nxt-a) 0) (string-join ["->" nxt-a] " ") "")
                         (if (fx> (string-length nap-s) 0) (string-join ["+" nap-s] " ") "")] " ")
        ""))))

;; Renders an L2 evidence leaf as a native `orgize` subsection + `:PROPERTIES:` drawer + `ast_inventory` Org-table.
(def (%select-l2-section-body
       (doc : ics-org-fold-document) (sec : ics-org-fold-section)
       (idf-ht : :t) (phrases : :list) (max-bpe : :fixnum)
       dred-banner: (dred-ban : :string := "") next-sec: (nxt-sec : :t := #f)
       suppress-fail-note?: (sup-fn? : :boolean := #f)) => :string
  (using ((d doc :- ics-org-fold-document) (s sec :- ics-org-fold-section))
    (def sk      (org-fold-sec-key d.doc-id s.sec-idx))
    (def blks    (org-fold-group-atomic-blocks s.lines))
    (def out-l   (swa.doc-outcome-label d.tags))
    (def fail-tr? (string=? out-l "OUTCOME:failure"))
    (def anc-s   (%clean-anchor-title s.anchor d.date-str 28))
    (def todo #f)
    (def tags
      (cond ((string=? out-l "OUTCOME:success") '("outcome_success"))
            (fail-tr? '("outcome_failure"))
            (else [])))
    (def nxt-nt (if (ics-org-fold-section? nxt-sec) (string-trim (ics-org-fold-section-note nxt-sec)) ""))
    (def note-v (if (and (fx> (string-length s.note) 0) (not (and fail-tr? sup-fn?))) (org-fold-clip-str s.note 190) ""))
    (def next-obs-v (if (and (not (and fail-tr? sup-fn?)) (fx> (string-length nxt-nt) 0) (not (string=? nxt-nt s.note))) (org-fold-clip-str nxt-nt 160) ""))
    (def nxt-val (%format-next-state-desc nxt-sec d.date-str idf-ht phrases))
    (def leaf-title (%join-nonempty [(org-fold-clip-str s.heading 36) (string-trim dred-ban)] " "))
    (def nxt-clip (org-fold-clip-str nxt-val 96))
    (def base-props [["ID" . sk] ["ANCHOR" . anc-s]])
    (def base-hdr (%emit-orgize-subsection leaf-title todo tags base-props ""))
    (def meta-cap (min (fxmax 52 (fxquotient (fx* max-bpe 34) 100)) (fx- max-bpe 44)))
    (def note-clip (org-fold-clip-str note-v 150))
    (def nobs-clip (org-fold-clip-str next-obs-v 140))
    (def opt-props
      (append (if (fx> (string-length nxt-clip) 0) [["NEXT_STATE" . nxt-clip]] [])
              (if (fx> (string-length note-clip) 0) [["NOTE" . note-clip]] [])
              (if (fx> (string-length nobs-clip) 0) [["NEXT_OBS" . nobs-clip]] [])))
    (def meta-c
      (let admit ((rem opt-props) (acc base-props) (best base-hdr))
        (match rem
          ([] best)
          ([pr . tail]
           (let* ((cand-p (append acc [pr]))
                  (cand-s (%emit-orgize-subsection leaf-title todo tags cand-p "")))
             (if (fx<= (epistemic-estimate-calibrated-bpe-tokens cand-s) meta-cap)
               (admit tail cand-p cand-s)
               (let* ((best-b (epistemic-estimate-calibrated-bpe-tokens best))
                      (slack  (fx- meta-cap (fx+ best-b 6)))
                      (v      (cdr pr)))
                 (if (and (fx>= slack 14) (fx> (string-length v) 44))
                   (let* ((sh-pr (cons (car pr) (org-fold-clip-str v (min (string-length v) (fx* slack 3)))))
                          (sh-p  (append acc [sh-pr]))
                          (sh-s  (%emit-orgize-subsection leaf-title todo tags sh-p "")))
                     (if (fx<= (epistemic-estimate-calibrated-bpe-tokens sh-s) meta-cap)
                       (admit tail sh-p sh-s)
                       (admit tail acc best)))
                   (admit tail acc best)))))))))
    (def rem-b    (fx- max-bpe (fx+ (epistemic-estimate-calibrated-bpe-tokens meta-c) 4)))
    (def aria-b   (cond ((fx>= rem-b 110) (min 240 (fxmax 88 (fxquotient (fx* rem-b 54) 100))))
                        ((fx>= rem-b 68)  (min 76 (fx- rem-b 12)))
                        (else 0)))
    (def aria-txt
      (if (and (fx>= aria-b 24) (pair? s.lines))
        (let (inv (ics-extract-structural-ast-inventory s.lines))
          (if (pair? inv)
            (ics-render-structural-ast-inventory inv max-bpe: aria-b idf-ht: idf-ht phrases: phrases compact-high-signal?: (fx< rem-b 88))
            ""))
        ""))
    (def hdr (%join-nonempty [meta-c aria-txt]))
    (def diff-full (if (pair? s.appeared) (string-join ["+DIFF:" (string-join s.appeared " ; ")] " ") ""))
    (def full-raw (%join-nonempty [hdr diff-full (if (pair? blks) (string-join blks "\n") "")]))
    (if (fx<= (epistemic-estimate-calibrated-bpe-tokens full-raw) max-bpe)
      full-raw
      (let* ((vec (list->vector blks)) (n (vector-length vec)) (sc (make-vector n 0)) (keep (make-vector n #f)))
        (do ((i 0 (fx1+ i))) ((fx>= i n))
          (let* ((blk  (vector-ref vec i))
                 (seen (make-hash-table))
                 (bsc  (fx* 120 (length (filter (cut org-fold-ci-contains? blk <>) phrases)))))
            (for-each (lambda (w) (when (and (hash-key? idf-ht w) (not (hash-key? seen w)))
                                    (hash-put! seen w #t) (set! bsc (fx+ bsc (hash-ref idf-ht w 16)))))
                      (epistemic-extract-multilingual-atoms blk))
            (vector-set! sc i bsc)))
        (let ()
          (def ord
            (c4-stable-sort
              (let collect ((i 0) (acc [])) (if (fx>= i n) acc (collect (fx1+ i) (cons (cons i (vector-ref sc i)) acc))))
              (lambda (a b) (fx> (cdr a) (cdr b)))))
          (def used (epistemic-estimate-calibrated-bpe-tokens hdr))
          (def (rank-diff-line ln)
            (def score (apply + 0 (map (lambda (w) (hash-ref idf-ht w 0)) (epistemic-extract-multilingual-atoms ln))))
            (cons score ln))
          (def app-txt
            (if (pair? s.appeared)
              (let ((s-app  (map cdr (c4-stable-sort (map rank-diff-line s.appeared) (lambda (a b) (fx> (car a) (car b))))))
                    (d-cap  (min 110 (fxmax 36 (fxquotient (fx* max-bpe 24) 100)))))
                ;; Whole-item `+DIFF` packing: never cut an item mid-label!
                (let pack ((xs s-app) (u 0) (acc []))
                  (if (null? xs)
                    (begin (set! used (fx+ used u)) (string-join (reverse acc) " ; "))
                    (let* ((it (%clip-action-ends (car xs) 168))
                           (ib (fx+ 2 (epistemic-estimate-calibrated-bpe-tokens it))))
                      (if (or (null? acc) (fx<= (fx+ u ib) d-cap))
                        (pack (cdr xs) (fx+ u ib) (cons it acc))
                        (begin (set! used (fx+ used u)) (string-join (reverse acc) " ; ")))))))
              ""))
          (def chosen [])
          (for-each
            (lambda (pr)
              (when (fx< used max-bpe)
                (let* ((i    (car pr))
                       (lo   (fxmax 0 (fx1- i)))
                       (hi   (min (fx1- n) (fx1+ i)))
                       (nbrs (let rng ((k lo) (a [])) (if (fx> k hi) (reverse a) (rng (fx1+ k) (cons k a))))))
                  (for-each
                    (lambda (j)
                      (when (and (not (vector-ref keep j)) (fx< used max-bpe))
                        (let (lb (fxmax 2 (epistemic-estimate-calibrated-bpe-tokens (vector-ref vec j))))
                          (when (fx<= (fx+ used lb) max-bpe)
                            (vector-set! keep j #t) (set! used (fx+ used lb))))))
                    (cons i (filter (lambda (x) (not (fx= x i))) nbrs))))))
            ord)
          (do ((i 0 (fx1+ i))) ((fx>= i n)) (when (vector-ref keep i) (set! chosen (cons (vector-ref vec i) chosen))))
          (when (and (null? chosen) (pair? ord) (fx> n 0))
            (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe (vector-ref vec (caar ord)) (fxmax 24 (fx- max-bpe used)))))
              (set! chosen [cl])))
          (let ((assembled
                 (%join-nonempty [hdr
                                  (if (fx> (string-length app-txt) 0) (string-join ["+DIFF:" app-txt] " ") "")
                                  (if (pair? chosen) (string-join (reverse chosen) "\n") "")])))
            (let-values (((clipped _rb _fb) (epistemic-truncate-to-calibrated-bpe assembled max-bpe))) clipped)))))))

(def (%phrase-observed-in-store? (st : ics-unified-org-fold-store) (p : :string)) => :boolean
  (using (store st :- ics-unified-org-fold-store)
    (or (ormap (lambda (d) (org-fold-ci-contains? (ics-org-fold-document-title d) p)) store.documents)
        (let (as (epistemic-extract-multilingual-atoms p))
          (and (pair? as)
               (andmap (lambda (a) (fx> (hash-ref store.df-table a 0) 0)) as)
               (let* ((sp (c4-stable-sort as (lambda (a b) (fx< (hash-ref store.df-table a 99999999)
                                                                (hash-ref store.df-table b 99999999)))))
                      (osets (map (lambda (a)
                                    (def h (make-hash-table))
                                    (for-each (lambda (sk) (hash-put! h sk #t)) (hash-ref store.inv-sec-by-atom a []))
                                    h)
                                  (cdr sp)))
                      (cands (filter (lambda (sk) (andmap (cut hash-key? <> sk) osets))
                                     (hash-ref store.inv-sec-by-atom (car sp) []))))
                 (let ((p-lc (string-downcase p)))
                   (let scan ((xs cands) (k 0))
                     (cond ((null? xs) #f)
                           ((fx>= k 2000) #t)
                           (else
                            (or (org-fold-lc-contains? (org-fold-store-section-lc-blob st (car xs)) p-lc)
                                (scan (cdr xs) (fx1+ k)))))))))))))

;; Queries Unified Org-Fold memory and projects a prefix-conserving native Org document.
(def (ics-unified-org-fold-query
       (st : ics-unified-org-fold-store) (question : :string)
       ctx-budget: (budget : :integer := 3200) top-docs: (top-d : :fixnum := 4) top-secs: (top-s : :fixnum := 6)
       l0-cap-bpe: (l0-cap : :fixnum := 620) stratum2-cap-bpe: (s2-cap : :fixnum := 1350)
       swa-tail-cap-bpe: (swa-cap : :t := #f) dred-ctx-opt: (dred-ctx : :t := #f)
       ontology-spec-opt: (ont-opt : :t := #f) scrub-secrets: (secrets : :list := []))
  (using (store st :- ics-unified-org-fold-store)
    (def eff-bud (fxmax 1400 (min (:- budget :fixnum) 8000)))
    (def ont-txt
      (render-ascent-ontology-spec-babel-block
        (if (ascent-ontology-spec? ont-opt) ont-opt (make-base-ascent-ontology-spec))
        block-name: "active_ascent_dusa_ontology" compact?: #t))
    (def ont-bpe (fx+ 42 (epistemic-estimate-calibrated-bpe-tokens ont-txt)))
    (def eff-l0  (fxmax 160 (min l0-cap (fxmax 180 (fx- eff-bud (fx+ s2-cap ont-bpe 200))))))
    (def dht  store.doc-by-id)
    (def sht  store.section-by-key)
    (def dfht store.df-table)
    (let-values (((ranked-docs ranked-secs idf-ht phrases ancs lin-rec)
                  (org-fold-route-with-lineage st question top-docs: top-d top-secs: top-s expand-1hop?: #t))
                 ((l0-secs _l0-cov l0-used) (%build-l0-corpus-directory st eff-l0)))
      (def ret-dids (map car ranked-docs))
      (def chron-docs
        (c4-stable-sort (filter ics-org-fold-document? (map (lambda (did) (hash-ref dht did #f)) ret-dids)) %doc-chron-less?))
      (def cw-phs (filter (lambda (p) (and (fx>= (string-length p) 4) (not (org-fold-ci-contains? p "{")))) phrases))
      (def cw-reqs
        (append cw-phs
                (filter (lambda (a) (not (ormap (cut org-fold-ci-contains? a <>) '("{" "}" "_")))) ancs)))
      (def cw-obs
        (append (filter (cut %phrase-observed-in-store? st <>) cw-phs)
                (filter (lambda (a) (fx> (hash-ref dfht a 0) 0)) ancs)))
      (def cw-rec
        (epistemic-verify-closed-world-premise
          '("unified_org_fold") cw-reqs (if (fx> (hash-length dfht) 0) '("unified_org_fold") []) cw-obs))
      (def swa-mode? (and (fixnum? swa-cap) (fx> swa-cap 0)))
      (def scored-ds
        (filter pair?
          (map (lambda (pr)
                 (alet* ((sec (hash-ref sht (car pr) #f))
                         (doc (hash-ref dht (ics-org-fold-section-doc-id sec) #f)))
                   [doc sec (fxmax 1 (cdr pr))]))
               ranked-secs)))
      (def cw-rows
        (append
          (if (and (eq? (closed-world-premise-receipt-verdict cw-rec) 'premise-refuted)
                   (pair? (closed-world-premise-receipt-missing-witnesses cw-rec)))
            [["WHY_NOT_NONMEMBERSHIP" "unified_org_fold" "ABSENT_FROM_MEMORY"
              (string-join ["not_observed={" (string-join (closed-world-premise-receipt-missing-witnesses cw-rec) ", ") "}"] "")]]
            [])
          (ics-evaluate-ascent-closed-ast-audit scored-ds question phrases max-scopes: 5 sec-by-key: sht idf-ht: idf-ht)))
      (def cw-secs
        (if (pair? cw-rows)
          [(make-ics-star-causal-section-input
             "closed_world_premise_audit" "CLOSED-WORLD PREMISE VERIFICATION"
             (string-trim (format-org-table (make-org-table-spec
                                              headers: '("proof_kind" "scope" "verdict" "witnessed_ast")
                                              rows: cw-rows results-for: "closed_ast_whynot")))
             900 [])]
          []))
      (def d-s1 (if (and (pair? dred-ctx) (string? (car dred-ctx))) (string-trim (car dred-ctx)) ""))
      (def d-s2 (cond ((and (pair? dred-ctx) (string? (cdr dred-ctx))) (string-trim (cdr dred-ctx)))
                      ((string? dred-ctx) (string-trim dred-ctx))
                      (else "")))
      (def d-s2-b (if (fx> (string-length d-s2) 0) (min 420 (epistemic-estimate-calibrated-bpe-tokens d-s2)) 0))
      (def cw-b   (if (pair? cw-secs) (fx+ 42 (epistemic-estimate-calibrated-bpe-tokens (ics-star-causal-section-input-body (car cw-secs)))) 0))
      ;; Closed-world Ascent proof subsumes counterfactual gotcha rules.
      (def cw-ref?
        (ormap (lambda (r)
                 (let (v (caddr r))
                   (or (org-fold-ci-contains? v "ABSENT_FROM_MEMORY")
                       (org-fold-ci-contains? v "REFUTED_FALSE_PREMISE")
                       (org-fold-ci-contains? v "REFUTED_DIRECTLY_ADJACENT")
                       (org-fold-ci-contains? v "ONLY_1_MEMBER_IN_SCOPE")
                       (org-fold-ci-contains? v "ABSENT_BEFORE_SUCCESSOR"))))
               cw-rows))
      (def got-rec (if cw-ref? (make-ics-gotcha-consolidation-receipt [] 0 0 0)
                     (ics-consolidate-counterfactual-gotchas st question ranked-secs idf-ht max-witnesses: 2)))
      (def got-txt (ics-render-counterfactual-gotcha-section
                     (ics-gotcha-consolidation-receipt-admitted-contrasts got-rec)
                     max-bpe: (if swa-mode? 190 260)))
      (def got-b   (if (fx> (string-length got-txt) 0) (fx+ 42 (epistemic-estimate-calibrated-bpe-tokens got-txt)) 0))
      (def got-secs
        (if (fx> (string-length got-txt) 0)
          [(make-ics-star-causal-section-input "counterfactual_gotcha_rules" "COUNTERFACTUAL GOTCHA & FAILURE-TO-SUCCESS CONTRASTS" got-txt 35 [])]
          []))
      ;; Complete-Coverage Query-Invariant Stratum-1 Canonical L1 Atlas:
      ;; Only populate when the entire corpus fits (`n_docs <= 24`, e.g. chat/MEME)
      ;; so Stratum-1 delivers 60-75% EMUU-KV reuse without starving L2 leaves or
      ;; exceeding Host-RAM EMKV2 anchor limits on 100+ document haystacks!
      (def atlas-cap (if (and (not swa-mode?) (fx>= eff-bud 3400)
                              (fx= (string-length d-s1) 0)
                              (fx<= (length store.documents) 24))
                       (min 1100 (fxquotient (fx* eff-bud 26) 100))
                       0))
      (defvalues (l1-atlas-secs l1-atlas-cov l1-atlas-used)
        (if (fx<= atlas-cap 0)
          (values [] (make-hash-table) 0)
          (let* ((cht store.l0-atlas-cache)
                 (ck  (cons 'l1-atlas atlas-cap)))
            (cond
              ((and (hash-table? cht) (hash-ref cht ck #f))
               => (lambda (c) (values (car c) (cadr c) (caddr c))))
              (else
               (let* ((docs (c4-stable-sort store.documents %doc-chron-less?))
                      (cov  (make-hash-table))
                      (blks [])
                      (used 24))
                 (for-each
                   (lambda (doc)
                     (when (fx< used atlas-cap)
                       (let* ((raw (%render-doc-l1-outline doc))
                              (one (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe raw 92))) cl))
                              (ob  (fx+ 4 (epistemic-estimate-calibrated-bpe-tokens one))))
                         (when (fx<= (fx+ used ob) atlas-cap)
                           (set! blks (cons one blks))
                           (set! used (fx+ used ob))
                           (hash-put! cov (ics-org-fold-document-doc-id doc) #t)))))
                   docs)
                 (let* ((txt  (string-join (reverse blks) "\n\n"))
                        (secs (if (fx> (string-length txt) 0)
                                [(make-ics-star-causal-section-input
                                   "stratum1_canonical_l1_atlas"
                                   "CANONICAL L1 CORPUS OUTLINES (QUERY-INVARIANT EMUU-KV PREFIX)"
                                   txt 14 [])]
                                []))
                        (act  (if (pair? secs) (fx+ 38 (epistemic-estimate-calibrated-bpe-tokens txt)) 0)))
                   (when (hash-table? cht) (hash-put! cht ck (list secs cov act)))
                   (values secs cov act))))))))
      (def var-bud
        (if swa-mode?
          (let* ((samp (map (lambda (t) (string-join (ics-org-fold-section-lines (cadr t)) "\n")) scored-ds))
                 (cal-s2 (swa.epistemic-swa-calibrate-bpe-budget swa-cap samp)))
            (let-values (((s2c _l1 _l2 _uc) (swa.epistemic-compute-swa-dual-turn-budgets cal-s2)))
              (fxmax 460 (fx- (min cal-s2 s2c) (fx+ (fxquotient d-s2-b 2) (fxquotient got-b 2))))))
          (fxmax 560 (fx- eff-bud (fx+ l0-used l1-atlas-used ont-bpe got-b cw-b d-s2-b 240)))))
      (def unc-chron-docs
        (filter (lambda (d) (not (hash-key? l1-atlas-cov (ics-org-fold-document-doc-id d)))) chron-docs))
      (def l1-bud (cond ((null? unc-chron-docs) 0)
                        (swa-mode? (min 220 (fxquotient (fx* var-bud 28) 100)))
                        (else (min 460 (fxquotient (fx* var-bud 26) 100)))))
      (def l2-bud (fxmax (if swa-mode? 380 480) (fx- var-bud l1-bud)))
      (def n-docs (fxmax 1 (length unc-chron-docs)))
      (def rk-map (make-hash-table))
      (def rendered-sk-ht (make-hash-table))
      (def veto-ok-ht (make-hash-table))
      (let idx-r ((ds ret-dids) (i 0)) (unless (null? ds) (hash-put! rk-map (car ds) i) (idx-r (cdr ds) (fx1+ i))))
      (for-each (lambda (t) (hash-put! rendered-sk-ht (org-fold-sec-key (ics-org-fold-document-doc-id (car t))
                                                                        (ics-org-fold-section-sec-idx (cadr t))) #t)) scored-ds)
      (for-each (lambda (w)
                  (when (fx> (string-length (ics-gotcha-contrast-witness-pass-doc-id w)) 0)
                    (hash-put! veto-ok-ht (ics-gotcha-contrast-witness-fail-sec-key w) #t)))
                (ics-gotcha-consolidation-receipt-admitted-contrasts got-rec))
      (let ()
        (def base-l1 (fxmax (if swa-mode? 44 72) (fxquotient (fxmax 1 l1-bud) n-docs)))
        (def l1-blocks
          (map (lambda (d)
                 (def rk (hash-ref rk-map (ics-org-fold-document-doc-id d) n-docs))
                 (def dl1 (if (fx< rk 2) (fxmax 220 (fxquotient (fx* base-l1 3) 2))
                              (if (fx< rk 3) (fxmax 168 (fxquotient (fx* base-l1 5) 4)) (fxmax 88 base-l1))))
                 (def raw (if (fx< rk 2) (%render-doc-l1-outline d idf-ht phrases) (%render-doc-l1-outline d)))
                 (let-values (((ot _rb _fb) (epistemic-truncate-to-calibrated-bpe raw dl1))) ot))
               unc-chron-docs))
        (def l1-secs
          (if (pair? l1-blocks)
            [(make-ics-star-causal-section-input
               "l1_matched_outlines" "L1 STRUCTURAL OUTLINES (CHRONOLOGICAL, GQL UNFOLDABLE)"
               (string-join l1-blocks "\n\n") 50 [])]
            []))
        (def ont-sec  [(make-ics-star-causal-section-input "stratum1_ascent_dusa_ontology" "ASCENT & DUSA FINITE-CHOICE ONTOLOGY" ont-txt 12 [])])
        (def s1-secs  (append l0-secs ont-sec l1-atlas-secs
                              (if (fx> (string-length d-s1) 0)
                                [(make-ics-star-causal-section-input "stratum1_three_plane_ledger" "THREE-PLANE EPISTEMIC STATE LEDGER" d-s1 15 [])] [])))
        (def dred-secs
          (if (fx> (string-length d-s2) 0)
            [(make-ics-star-causal-section-input "dred_epistemic_overlay" "SYMBOLIC PROOF-AST CERTIFICATES (AUTHORITATIVE CURRENT STATE)" d-s2 20 [])] []))
        (def anc-body
          (%join-nonempty
            [(string-join ["UNIFIED_ORG_FOLD: entries=" (number->string (length store.documents))
                           " sections=" (number->string store.total-sections)] "")
             "Lossless 3-Level Org-Fold Memory (L0 Directory -> L1 Outlines -> L2 Exact Leaves). Stratum-0/1 is query-invariant for EMUU-KV prefix reuse; to unfold any id/doc_id emit a #+BEGIN_SRC gql block: MATCH (n:Entity {id: '<id>'}) RETURN n;"]))
        (def lin-hdr (if (lin.ics-reasoning-lineage-receipt? lin-rec)
                       (lin.render-lineage-evidence-header lin-rec rendered-sk-ht: rendered-sk-ht) ""))
        (def lin-bpe (if (fx> (string-length lin-hdr) 0) (epistemic-estimate-calibrated-bpe-tokens lin-hdr) 0))
        ;; Single-pass exact prefix-measured BPE budget (eliminates redundant double Org projection!)
        (def s1-bpe-est
          (fx+ 110 l0-used ont-bpe l1-atlas-used
               (if (fx> (string-length d-s1) 0)
                 (fx+ 38 (epistemic-estimate-calibrated-bpe-tokens d-s1))
                 0)))
        (def s2-pre-bpe
          (fx+ 48 cw-b got-b
               (if (pair? l1-secs) (fx+ 36 (epistemic-estimate-calibrated-bpe-tokens (ics-star-causal-section-input-body (car l1-secs)))) 0)
               (if (pair? dred-secs) (fx+ 36 (epistemic-estimate-calibrated-bpe-tokens (ics-star-causal-section-input-body (car dred-secs)))) 0)))
        (def pre-used (fx+ s1-bpe-est s2-pre-bpe))
        (def n-sd-eff (fxmax 1 (length scored-ds)))
        (def l2-eff
          (if swa-mode?
            (fxmax 320 (fx- l2-bud (fx+ lin-bpe (fx* 8 n-sd-eff))))
            (fxmax 380 (fx- eff-bud (fx+ pre-used lin-bpe 48 (fx* 8 n-sd-eff))))))
        (def sec-floor (fxmax 64 (min 110 (fxquotient l2-eff n-sd-eff))))
        (def l2-secs
          (if (null? scored-ds)
            []
            (let* ((n-sd   n-sd-eff)
                   (fl-tgt (fxmax sec-floor (min 180 (fxquotient l2-eff (fx* 2 n-sd)))))
                   (max-sc (apply fxmax 1 (map caddr scored-ds)))
                   (lin-wts
                    (let mk-w ((xs scored-ds) (rk 0) (acc []))
                      (if (null? xs) (reverse acc)
                        (let* ((s  (fxmax 1 (fxquotient (fx* 1000 (caddr (car xs))) max-sc)))
                               (wt (if (fx= rk 0) (fxquotient (fx* s 5) 4) s)))
                          (mk-w (cdr xs) (fx1+ rk) (cons wt acc)))))))
              (let-values (((allocs _wf-fl _wf-tot) (math.waterfill-allocate-budget l2-eff lin-wts floor-target: fl-tgt)))
                (def rendered
                  (map (lambda (t share)
                         (with ([doc sec _] t)
                           (def did (ics-org-fold-document-doc-id doc))
                           (def idx (ics-org-fold-section-sec-idx sec))
                           (def sk  (org-fold-sec-key did idx))
                           (def nxt (hash-ref sht (org-fold-sec-key did (fx1+ idx)) #f))
                           (def ban (lin.format-l2-dred-status-banner sk lin-rec rendered-sk-ht: rendered-sk-ht))
                           [doc sec (%select-l2-section-body doc sec idf-ht phrases (fxmax sec-floor share)
                                      dred-banner: ban next-sec: nxt suppress-fail-note?: (hash-key? veto-ok-ht sk))]))
                       scored-ds allocs))
                (def chron-rendered
                  (c4-stable-sort rendered
                    (lambda (a b)
                      (def ta (ics-org-fold-document-timestamp (car a)))
                      (def tb (ics-org-fold-document-timestamp (car b)))
                      (if (= ta tb) (fx< (ics-org-fold-section-sec-idx (cadr a)) (ics-org-fold-section-sec-idx (cadr b))) (< ta tb)))))
                [(make-ics-star-causal-section-input
                   "l2_matched_evidence" "L2 LOSSLESS EVIDENCE LEAVES (CHRONOLOGICAL + CAUSAL LINEAGE)"
                   (%join-nonempty [lin-hdr (string-join (map caddr chron-rendered) "\n\n")] "\n\n") 200 [])]))))
        (def raw-org
          (ics-project-star-causal-org-context
            "anchor_unified_org_fold_memory" "KONTINUUM UNIFIED LOSSLESS ORG-FOLD ANCHOR" anc-body
            (append l1-secs dred-secs cw-secs got-secs l2-secs)
            canonical-prefix-levels: (if (pair? s1-secs) [(cons 1 s1-secs)] [])
            tenant-domain: "kontinuum-unified-org-fold" verify-track: "measure-conserving-splice"))
        (def scrubbed (if (pair? secrets) (ics-symbolic-dred-redact-secrets raw-org secrets) raw-org))
        (let-values (((trunc raw-t fin-t) (epistemic-truncate-to-calibrated-bpe scrubbed eff-bud)))
          (values trunc ret-dids
                  [(cons 'context-tokens raw-t) (cons 'truncated-tokens fin-t) (cons 'l0-prefix-tokens l0-used)
                   (cons 'matched-docs (length chron-docs)) (cons 'matched-sections (length scored-ds)) (cons 'oopp-comp-1-count 0)
                   (cons 'lineage-dag-valid? (and (lin.ics-reasoning-lineage-receipt? lin-rec) (lin.ics-reasoning-lineage-receipt-lineage-dag-valid? lin-rec)))
                   (cons 'evidence-seal (if (lin.ics-reasoning-lineage-receipt? lin-rec) (lin.ics-reasoning-lineage-receipt-evidence-seal lin-rec) ""))
                   (cons 'unified-org-fold? #t)]))))))

;; Exports all L1 outlines and L2 sections as canonical GQL-unfoldable records.
(def (ics-unified-org-fold-store->unfold-records
       (st : ics-unified-org-fold-store) tenant: (default-tenant : :string := "tenant_primary")
       extra-records: (extras : :list := []))
  (using (store st :- ics-unified-org-fold-store)
    (def rows [])
    (def edges [])
    (for-each
      (lambda (did)
        (alet (doc (hash-ref store.doc-by-id did #f))
          (using (d doc :- ics-org-fold-document)
            (def ten (if (fx> (string-length d.tenant) 0) d.tenant default-tenant))
            (set! rows (cons ["L1_OUTLINE" did (%render-doc-l1-outline doc #f [] full-steps?: #t) d.domain ten did] rows))
            (for-each
              (lambda (sec)
                (using (s sec :- ics-org-fold-section)
                  (def sk (org-fold-sec-key did s.sec-idx))
                  (def nxt1 (hash-ref store.section-by-key (org-fold-sec-key did (fx1+ s.sec-idx)) #f))
                  (def nxt2 (hash-ref store.section-by-key (org-fold-sec-key did (fx+ s.sec-idx 2)) #f))
                  (def papp (append (if (ics-org-fold-section? nxt1) (ics-org-fold-section-appeared nxt1) [])
                                    (if (ics-org-fold-section? nxt2) (ics-org-fold-section-appeared nxt2) [])))
                  (def val
                    (%emit-orgize-subsection
                      s.heading #f []
                      [["ID" . sk] ["ANCHOR" . s.anchor] ["NOTE" . s.note]]
                      (%join-nonempty
                        [(if (pair? s.appeared) (%join-nonempty (cons "APPEARED:" s.appeared)) "")
                         (if (pair? papp) (%join-nonempty (cons "NEXT_STEP_APPEARED:" papp)) "")
                         (if (pair? s.lines) (%join-nonempty (cons "FULL_L2_CONTENT:" s.lines)) "")])))
                  (set! rows (cons ["L2_SECTION" sk val d.domain ten did] rows))
                  (set! edges (cons (cons sk did) edges))
                  (when (fx> s.sec-idx 0)
                    (set! edges (cons (cons sk (org-fold-sec-key did (fx1- s.sec-idx))) edges)))))
              d.sections))))
      (c4-stable-sort (hash-keys store.doc-by-id) string<?))
    (values (append (reverse rows) extras) [] (reverse edges))))
