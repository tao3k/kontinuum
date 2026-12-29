;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
;;;
;;; Phase 22 Layer-4/5 Lyapunov-Bounded Multi-Wave Abductive GQL Unfold,
;;; W3C-ARIA Sibling-Ordinal AST Inventory Extractor & `Theorem 122` Premise Verifier (`Theorems 166a, 166b, 166d`).

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-extract-quoted-anchors
                 epistemic-estimate-calibrated-bpe-tokens epistemic-truncate-to-calibrated-bpe)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
                 epistemic-verify-closed-world-premise closed-world-premise-receipt-verdict closed-world-premise-receipt-missing-witnesses)
        "./org-fold-atomic-store.ss"
        (only-in "./org-fold-lineage-router.ss" org-fold-shannon-idf)
        (prefix-in "./memory-math-kernel.ss" math.)
        "./open-ontology-gql-contract.ss" "./org-babel-gql-eval.ss" "./epistemic-dred-unfold.ss" "./interactive-gql-unfold-controller.ss")

(export AbductiveMultiWaveGqlController. (struct-out ics-abductive-multiwave-receipt)
        ics-extract-aria-ast-role-inventory ics-render-aria-ast-role-inventory
        ics-rank-and-enrich-unfold-rows ics-eval-abductive-gql-unfold-wave ics-run-abductive-multiwave-gql-loop)

(declare (block) (standard-bindings) (extended-bindings))

(.def AbductiveMultiWaveGqlController.
  feature-name: 'abductive-multiwave-gql-controller lean-submodule: 'AbductiveMultiWaveGqlPremiseAndGotchaSafety
  max-waves-ceiling: 3 max-wave-bpe-ceiling: 650 complete-ast-premise-trichotomy?: #t
  aria-sibling-ordinal-conserved?: #t emuu-kv-prefix-conserving?: #t zero-nl-phrase-hardcoding?: #t zero-regex?: #t)

(defstruct ics-abductive-multiwave-receipt
  ((waves-used : :fixnum) (turns-used : :fixnum) (max-waves : :fixnum) (unfolded? : :boolean)
   (prefix-conserved? : :boolean) (swa-slack-preserved? : :boolean) (premise-verdict : :symbol)
   (missing-witnesses : :list) (total-unfold-tokens : :fixnum) (unfolded-entity-ids : :list)
   (cold-cut-sections : :fixnum) (final-answer : :string)) transparent: #t final: #t)

(def (%first-aria-role (ln : :string)) => :string
  (let* ((t (string-trim ln)) (n (string-length t)))
    (let lp ((i 0))
      (if (or (fx>= i n) (memv (string-ref t i) '(#\space #\, #\' #\tab #\:)))
        (string-downcase (substring t 0 i)) (lp (fx+ i 1))))))

(def (%quoted-aria-label (ln : :string)) => :string
  (let ((n (string-length ln)))
    (let lp1 ((i 0))
      (cond ((fx>= i n) "")
            ((char=? (string-ref ln i) #\')
             (let lp2 ((j (fx+ i 1)))
               (cond ((fx>= j n) "") ((char=? (string-ref ln j) #\') (string-trim (substring ln (fx+ i 1) j))) (else (lp2 (fx+ j 1))))))
            (else (lp1 (fx+ i 1)))))))

(def (%strip-pua-escapes (s : :string)) => :string
  (let ((n (string-length s)) (os (open-output-string)))
    (let lp ((i 0))
      (cond ((fx>= i n) (string-trim (get-output-string os)))
            ((and (fx<= (fx+ i 6) n) (char=? (string-ref s i) #\\) (char-ci=? (string-ref s (fx+ i 1)) #\u)
                  (memv (char-downcase (string-ref s (fx+ i 2))) '(#\e #\f)))
             (lp (fx+ i 6)))
            ((let ((cp (char->integer (string-ref s i)))) (and (fx>= cp #xe000) (fx<= cp #xf8ff)))
             (lp (fx+ i 1)))
            (else (write-char (string-ref s i) os) (lp (fx+ i 1)))))))

(def (%aria-state-tags (ln : :string)) => :string
  (let ((parts (string-split ln #\,)) (acc '()))
    (for-each (lambda (seg)
                (let ((t (string-trim seg)))
                  (when (or (org-fold-ci-contains? t "checked=")
                            (and (not (org-fold-ci-contains? t "false"))
                                 (or (org-fold-ci-contains? t "selected=")
                                     (org-fold-ci-contains? t "disabled=") (org-fold-ci-contains? t "value="))))
                    (set! acc (cons t acc)))))
              (if (pair? parts) (cdr parts) '()))
    (if (pair? acc) (string-append " [" (string-join (reverse acc) ",") "]") "")))

(def (%classify-w3c-aria-bucket (role-tok : :string))
  (cond
    ((string=? role-tok "heading")                                         'headings)
    ((or (string=? role-tok "alert") (string=? role-tok "status")
         (string=? role-tok "alertdialog") (string=? role-tok "dialog"))   'status-banners)
    ((or (string=? role-tok "option") (string=? role-tok "menuitem")
         (string=? role-tok "menuitemcheckbox") (string=? role-tok "menuitemradio")
         (string=? role-tok "combobox") (string=? role-tok "listbox")
         (string=? role-tok "menu") (string=? role-tok "menubar"))         'dropdown-options)
    ((or (string=? role-tok "radio") (string=? role-tok "checkbox")
         (string=? role-tok "radiogroup"))                                 'choices-and-checks)
    ((or (string=? role-tok "tab") (string=? role-tok "tablist"))          'tabs)
    ((string=? role-tok "columnheader")                                    'column-headers)
    ((or (string=? role-tok "textbox") (string=? role-tok "searchbox")
         (string=? role-tok "spinbutton"))                                 'form-fields)
    ((string=? role-tok "button")                                          'buttons)
    ((string=? role-tok "link")                                            'links)
    (else #f)))

(def (%aria-container-role? (rtok : :string)) => :boolean
  (and (member rtok '("combobox" "listbox" "menu" "menubar" "radiogroup" "tablist" "dialog")) #t))

(def (ics-extract-aria-ast-role-inventory (lines : :list) max-per-role: (cap : :fixnum := 256)) => :list
  (let* ((vec (list->vector lines)) (n (vector-length vec)) (bht (make-hash-table))
         (order '(status-banners headings tabs column-headers dropdown-options choices-and-checks form-fields buttons links)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((ln (vector-ref vec i)) (rtok (%first-aria-role ln))
             (nav-strong? (and (string=? rtok "strong")
                               (or (and (fx> i 0) (string=? (%first-aria-role (vector-ref vec (fx- i 1))) "link"))
                                   (and (fx< (fx+ i 1) n) (string=? (%first-aria-role (vector-ref vec (fx+ i 1))) "link")))))
             (bkt (if nav-strong? 'links (%classify-w3c-aria-bucket rtok))))
        (when bkt
          (let* ((lbl0 (%strip-pua-escapes (%quoted-aria-label ln)))
                 (stgs (string-append (%aria-state-tags ln) (if nav-strong? " [active/strong]" "")))
                 (lbl-p (if (or (string=? rtok "searchbox") (string=? rtok "spinbutton")) (string-append rtok ": ") ""))
                 (lbl1 (if (fx> (string-length lbl0) 0) (string-append lbl-p lbl0)
                         (if (memq bkt '(status-banners headings)) "" (org-fold-clip-str (%strip-pua-escapes (string-trim ln)) 48))))
                 (adj  (if (and (fx> (string-length lbl1) 0) (memq bkt '(choices-and-checks dropdown-options form-fields))
                                (fx< (fx+ i 1) n) (string=? (%first-aria-role (vector-ref vec (fx+ i 1))) "statictext"))
                         (let ((sl (%strip-pua-escapes (%quoted-aria-label (vector-ref vec (fx+ i 1))))))
                           (if (and (fx> (string-length sl) 0) (fx<= (string-length sl) 36) (not (string-ci=? sl lbl1)))
                             (string-append " (" sl ")") ""))
                         ""))
                 (entry (if (fx> (string-length lbl1) 0)
                          (org-fold-clip-str
                            (if (%aria-container-role? rtok)
                              (string-append "[" rtok ":" lbl1 stgs "]")
                              (string-append lbl1 stgs adj))
                            72)
                          ""))
                 (cur   (hash-ref bht bkt '())))
            (when (and (fx>= (string-length entry) 1) (fx< (length cur) cap)
                       (not (let lp ((xs cur)) (and (pair? xs) (or (string=? (car xs) entry) (lp (cdr xs)))))))
              (hash-put! bht bkt (cons entry cur)))))))
    (let lp ((ks order) (acc '()))
      (if (null? ks) (reverse acc)
        (let ((vs (reverse (hash-ref bht (car ks) '()))))
          (lp (cdr ks) (if (pair? vs) (cons (cons (car ks) vs) acc) acc)))))))

(def (%bucket-title (b : :symbol)) => :string
  (case b
    ((status-banners)     "STATUS_BANNERS")
    ((headings)           "HEADINGS")
    ((tabs)               "TABS_IN_DOM_ORDER")
    ((column-headers)     "COLUMNS_IN_DOM_ORDER")
    ((dropdown-options)   "DROPDOWN_AND_MENU_OPTIONS")
    ((choices-and-checks) "RADIOS_AND_CHECKBOXES")
    ((form-fields)        "TEXTBOX_AND_FORM_FIELDS")
    ((buttons)            "BUTTONS_IN_DOM_ORDER")
    ((links)              "NAV_LINKS_IN_DOM_ORDER")
    (else                 "CONTROLS")))

(def (ics-render-aria-ast-role-inventory
       (inv : :list) max-bpe: (cap : :fixnum := 240) idf-ht: (idf-opt : :t := #f) phrases: (phs : :list := '())) => :string
  (if (null? inv) ""
    (let* ((flt-inv (filter (lambda (pr)
                              (or (not (eq? (car pr) 'links))
                                  (let ((joined (string-join (cdr pr) " | ")))
                                    (let lp ((ps phs)) (and (pair? ps) (or (org-fold-ci-contains? joined (car ps)) (lp (cdr ps))))))))
                            inv))
           (ord-inv
            (map cdr (c4-stable-sort
                       (map (lambda (pr)
                              (let* ((rk (car pr)) (its (cdr pr)) (joined (string-join its " | "))
                                     (ph-hit (let lp ((ps phs) (h 0)) (if (null? ps) h (lp (cdr ps) (if (org-fold-ci-contains? joined (car ps)) (fx+ h 1200) h)))))
                                     (idf-s  (if (not (hash-table? idf-opt)) 0
                                               (let ((sc 0) (seen (make-hash-table)))
                                                 (for-each (lambda (it)
                                                             (for-each (lambda (w) (when (and (hash-key? idf-opt w) (not (hash-key? seen w))) (hash-put! seen w #t) (set! sc (fx+ sc (hash-ref idf-opt w 0)))))
                                                                       (epistemic-extract-multilingual-atoms it))) its)
                                                 (fxquotient sc (max 3 (length its))))))
                                     (role-b (if (memq rk '(dropdown-options choices-and-checks form-fields status-banners column-headers tabs)) 60 0)))
                                (cons (fx+ ph-hit idf-s role-b) pr))) flt-inv)
                       (lambda (a b) (fx> (car a) (car b))))))
           (win-idf (let ((h (make-hash-table)))
                      (when (hash-table? idf-opt) (hash-for-each (lambda (k v) (hash-put! h k v)) idf-opt))
                      (for-each (lambda (p) (for-each (lambda (a) (hash-put! h a (fx+ 500 (hash-ref h a 0)))) (epistemic-extract-multilingual-atoms p))) phs) h))
           (nr (max 1 (length ord-inv)))
           (top-cap (min (max 32 (fx- cap 6)) (max 74 (fxquotient (fx* cap 76) 100))))
           (oth-cap (min (max 24 (fx- cap 6)) (max 44 (fxquotient cap (max 2 (fx- nr 1))))))
           (rlines (let lp ((xs ord-inv) (idx 0) (acc '()))
                     (if (null? xs) (reverse acc)
                       (let* ((pr (car xs)) (its (cdr pr)) (rc (if (fx= idx 0) top-cap oth-cap))
                              (pfx (string-append "  " (%bucket-title (car pr)) " (" (number->string (length its)) "): "))
                              (full-ln (string-append pfx (string-join its " | ")))
                              (full-b  (epistemic-estimate-calibrated-bpe-tokens full-ln)))
                         (if (or (fx<= full-b rc) (fx<= full-b 44))
                           (lp (cdr xs) (fx+ idx 1) (cons full-ln acc))
                           (let* ((padded (map (lambda (it) (string-append it " | ")) its))
                                  (pfx-b  (epistemic-estimate-calibrated-bpe-tokens pfx)))
                             (let-values (((win0 _l _r _v _c)
                                           (math.optimal-density-window-select
                                             padded (max 20 (fx- rc (fx+ pfx-b 2))) idf-table: win-idf phrases: phs)))
                               (let ((win (map (lambda (s) (substring s 0 (fx- (string-length s) 3))) win0)))
                                 (let-values (((cl _rb _fb)
                                               (epistemic-truncate-to-calibrated-bpe
                                                 (string-append pfx (string-join (if (pair? win) win its) " | ")) rc)))
                                   (lp (cdr xs) (fx+ idx 1) (cons cl acc)))))))))))
           (raw (string-append "COMPLETE_PAGE_AST_CONTROLS:\n" (string-join rlines "\n"))))
      (let-values (((cl _r _f) (epistemic-truncate-to-calibrated-bpe raw cap))) cl))))

(def (%promote-unknown-box-explanation (txt : :string)) => :string
  (if (not (%has-bare-boxed-unknown? txt)) txt
    (let* ((n (string-length txt))
           (close-p (let lp ((i 0)) (cond ((fx>= i n) #f) ((char=? (string-ref txt i) #\}) (fx+ i 1)) (else (lp (fx+ i 1))))))
           (rest (if (and close-p (fx< close-p n)) (string-trim (substring txt close-p n)) "")))
      (if (fx>= (string-length rest) 12)
        (let ((first-ln (car (string-split rest #\newline))))
          (string-append "\\boxed{" (org-fold-clip-str (string-trim first-ln) 180) "}\n" rest))
        txt))))

(def (%prev-sec-id (rid : :string))
  (let ((n (string-length rid)))
    (let lp ((i (fx- n 1)))
      (cond ((fx<= i 0) #f)
            ((char=? (string-ref rid i) #\#)
             (let ((idx (string->number (substring rid (fx+ i 1) n))))
               (and (fixnum? idx) (fx> idx 0)
                    (string-append (substring rid 0 (fx+ i 1)) (number->string (fx- idx 1))))))
            ((char-numeric? (string-ref rid i)) (lp (fx- i 1)))
            (else #f)))))

(def (%row-seen-in-org? (rid : :string) (mounted-org : :string)) => :boolean
  (and (fx> (string-length mounted-org) 0) (fx> (string-length rid) 0)
       (org-fold-ci-contains? mounted-org (string-append "[id='" rid "'"))))

(def (%score-unfold-row (row : :list) (row-atoms : :list) (idf-ht : :t) (phrases : :list) (anc-ht : :t) (mounted-org : :string)) => :fixnum
  (let* ((kind (if (pair? row) (car row) ""))
         (rid  (if (fx>= (length row) 2) (cadr row) ""))
         (val  (if (fx>= (length row) 3) (caddr row) ""))
         (prev (%prev-sec-id rid))
         (succ-of-turn1? (and (string? prev) (%row-seen-in-org? prev mounted-org)))
         (sc   (cond ((string=? kind "L1_OUTLINE") -6000)
                     (succ-of-turn1? 900)
                     (else 20))))
    (for-each (lambda (ph) (when (org-fold-ci-contains? val ph) (set! sc (fx+ sc 600)))) phrases)
    (for-each (lambda (w) (when (hash-key? idf-ht w)
                            (let ((wt (hash-ref idf-ht w 0)))
                              (set! sc (fx+ sc (if (hash-key? anc-ht w) (fx* wt 2) wt)))))) row-atoms)
    sc))

(def (%enrich-l2-row-with-ast-inventory (row : :list) (idf-opt : :t := #f) (phs : :list := '())) => :list
  (if (not (and (fx>= (length row) 4) (string=? (car row) "L2_SECTION") (string? (caddr row)))) row
    (let* ((val (caddr row)) (lines (string-split val #\newline))
           (inv (ics-extract-aria-ast-role-inventory lines))
           (itxt (ics-render-aria-ast-role-inventory inv max-bpe: 185 idf-ht: idf-opt phrases: phs)))
      (if (fx= (string-length itxt) 0) row
        (let ((hdr (if (pair? lines) (car lines) "")) (rst (if (pair? lines) (string-join (cdr lines) "\n") "")))
          (cons (car row) (cons (cadr row) (cons (string-append hdr "\n" itxt "\n" rst) (cdddr row)))))))))

(def (ics-rank-and-enrich-unfold-rows
       (rows : :list) (question : :string) max-l2: (max-l2 : :fixnum := 4) mounted-org: (mounted-org : :string := "")) => :list
  (let-values (((phrases ancs) (epistemic-extract-quoted-anchors question)))
    (let* ((unseen-l2 (filter (lambda (r) (and (string=? (car r) "L2_SECTION") (fx>= (length r) 2)
                                               (not (%row-seen-in-org? (cadr r) mounted-org)))) rows))
           (eff-rows  (if (pair? unseen-l2)
                        (filter (lambda (r) (or (not (string=? (car r) "L2_SECTION"))
                                                (not (%row-seen-in-org? (cadr r) mounted-org)))) rows)
                        rows)))
      (if (fx<= (length eff-rows) 1)
        (map (lambda (r) (%enrich-l2-row-with-ast-inventory r #f phrases)) eff-rows)
        (let* ((q-atoms (epistemic-extract-multilingual-atoms question))
               (anc-ht  (let ((h (make-hash-table))) (for-each (lambda (a) (hash-put! h a #t)) ancs) h))
               (n-rows  (max 1 (length eff-rows))) (dfht (make-hash-table))
               (r-atms  (map (lambda (r)
                               (let ((as (epistemic-extract-multilingual-atoms (if (fx>= (length r) 3) (caddr r) ""))))
                                 (for-each (lambda (w) (hash-put! dfht w (fx+ 1 (hash-ref dfht w 0)))) as) as)) eff-rows))
               (idf-ht  (let ((h (make-hash-table)))
                          (for-each (lambda (w) (unless (hash-key? h w) (hash-put! h w (max 1 (org-fold-shannon-idf n-rows (hash-ref dfht w 0))))))
                                    (append ancs q-atoms)) h))
               (scored  (map (lambda (r as) (cons (%score-unfold-row r as idf-ht phrases anc-ht mounted-org) r)) eff-rows r-atms))
               (sorted  (c4-stable-sort scored (lambda (a b) (fx> (car a) (car b)))))
               (l2-top  (let lp ((xs sorted) (k 0) (acc '()))
                          (cond ((or (null? xs) (fx>= k max-l2)) (reverse acc))
                                ((string=? (cadr (car xs)) "L2_SECTION")
                                 (lp (cdr xs) (fx+ k 1) (cons (%enrich-l2-row-with-ast-inventory (cdar xs) idf-ht phrases) acc)))
                                (else (lp (cdr xs) k acc)))))
               (others  (filter (lambda (r) (not (or (string=? (car r) "L2_SECTION") (string=? (car r) "L1_OUTLINE")))) (map cdr sorted))))
          (if (pair? l2-top) (append others l2-top)
            (map (lambda (r) (%enrich-l2-row-with-ast-inventory r idf-ht phrases)) (map cdr sorted))))))))

;;; Evaluates ONE query-ranked, AST-inventory-enriched GQL unfold wave (`<= 650` BPE)
;;; and computes the `Theorem 122` Complete-AST Closed-World Premise verdict!
(def (ics-eval-abductive-gql-unfold-wave
       (records : :list) (tombs : :list) (dep-edges : :list)
       (base-context-org : :string) (query-org : :string)
       question:          (qtext : :string := "")
       wave-idx:          (widx : :fixnum := 1)
       unfold-budget:     (budget : :fixnum := 580)
       active-tenant:     (tenant : :string := "tenant_primary")
       ontology-contract: (ont-opt : :t := #f))
  (let* ((eff-bud  (min 650 (max 240 budget)))
         (bname    (string-append "unfold_wave_" (number->string widx))))
    (let-values (((_edoc mrec)
                  (ics-org-babel-eval-gql-match-unfold
                    query-org records tombs dep-edges
                    block-name: bname active-tenant: tenant
                    ontology-contract: ont-opt attach-results?: #f)))
      (let* ((raw-rows (ics-gql-match-unfold-receipt-matched-rows mrec))
             (ranked   (ics-rank-and-enrich-unfold-rows raw-rows qtext max-l2: 2 mounted-org: base-context-org))
             (cut-cnt  (length ranked)))
        (let-values (((full-ctx full-urec)
                      (if (null? ranked)
                        (ics-eval-gql-match-unfold-records-into-context
                          '() tombs dep-edges base-context-org query-org
                          block-name: bname active-tenant: tenant
                          unfold-budget: eff-bud ontology-contract: ont-opt query-text: qtext)
                        (ics-eval-gql-match-unfold-records-into-context
                          (map (lambda (r)
                                 (list (car r) (cadr r) (caddr r) (cadddr r) tenant "abductive_ranked_scope"))
                               ranked)
                          tombs dep-edges base-context-org
                          (string-append "#+NAME: " bname "\n"
                                         "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results table\n"
                                         "MATCH (n:Entity {scope_id: 'abductive_ranked_scope'}) RETURN n;\n"
                                         "#+END_SRC\n")
                          block-name: bname active-tenant: tenant
                          unfold-budget: eff-bud ontology-contract: ont-opt query-text: qtext))))
          (let-values (((_phs ancs) (epistemic-extract-quoted-anchors qtext)))
            (let* ((obs-atoms (epistemic-extract-multilingual-atoms full-ctx))
                   (cw-rec (epistemic-verify-closed-world-premise
                             (if (pair? ranked) '("unfolded_ast_scope") '())
                             ancs
                             (if (pair? ranked) '("unfolded_ast_scope") '())
                             obs-atoms)))
              (values full-ctx full-urec cw-rec cut-cnt))))))))

(def (%has-bare-boxed-unknown? (txt : :string)) => :boolean
  (let* ((n (string-length txt))
         (p (let lp ((i 0))
              (cond ((fx> (fx+ i 7) n) #f)
                    ((string=? (substring txt i (fx+ i 7)) "\\boxed{") (fx+ i 7))
                    (else (lp (fx+ i 1)))))))
    (if (not p) #f
      (let lp2 ((j p))
        (cond ((fx>= j n) #f)
              ((char=? (string-ref txt j) #\})
               (string-ci=? (string-trim (substring txt p j)) "unknown"))
              (else (lp2 (fx+ j 1))))))))

;;; Lyapunov-Bounded (`<= 3` waves) Abductive Multi-Wave GQL Unfold Loop (`Theorem 166a`).
(def (ics-run-abductive-multiwave-gql-loop
       (base-context-org : :string) (question : :string) (llm-turn-fn : :t) (wave-unfold-fn : :t)
       max-waves: (max-w : :fixnum := 2) unfold-budget: (ubud : :fixnum := 580)
       swa-ring-slack: (swa-slack : :fixnum := 1024) prefix-bpe: (pfx-bpe : :fixnum := 1400))
  (let ((eff-max (min 3 (max 1 max-w))) (pfx-h0 (c4-fnv1a-64-string base-context-org)) (pfx-len (string-length base-context-org)))
    (let lp ((cur-ctx base-context-org) (wave 0) (tot-utoks 0) (all-ids '()) (tot-cut 0) (last-verdict 'insufficient-scope) (last-miss '()) (pfx-ok-all? #t))
      (let* ((allow-unfold? (and (fx< wave eff-max) (eq? last-verdict 'insufficient-scope)))
             (turn-idx (if allow-unfold? 1 2))
             (raw-reply (string-trim (llm-turn-fn cur-ctx question turn-idx))))
        (let-values (((kind gql-blk diag) (if allow-unfold? (ics-inspect-gql-unfold-turn raw-reply) (values 'none "" ""))))
          (cond
            ((and allow-unfold? (eq? kind 'valid-unfold))
             (let-values (((nxt-ctx urec cw-rec cut-n)
                           (wave-unfold-fn cur-ctx gql-blk (fx+ wave 1) (min 650 ubud))))
               (let* ((p-ok?  (and pfx-ok-all?
                                   (fx>= (string-length nxt-ctx) pfx-len)
                                   (= pfx-h0 (c4-fnv1a-64-string (substring nxt-ctx 0 pfx-len)))))
                      (v      (closed-world-premise-receipt-verdict cw-rec))
                      (miss   (closed-world-premise-receipt-missing-witnesses cw-rec))
                      (ut     (ics-dred-gql-unfold-context-receipt-unfold-tokens urec))
                      (uids   (ics-dred-gql-unfold-context-receipt-unfolded-entity-ids urec))
                      (new?   (and (fx> ut 0)
                                   (let lp-u ((xs uids))
                                     (and (pair? xs)
                                          (or (not (member (car xs) all-ids))
                                              (lp-u (cdr xs))))))))
                 (if new?
                   (lp nxt-ctx (fx+ wave 1) (fx+ tot-utoks ut)
                       (append all-ids uids) (fx+ tot-cut cut-n)
                       (if (fx< (fx+ wave 1) eff-max) 'insufficient-scope v)
                       miss p-ok?)
                   (lp cur-ctx eff-max tot-utoks all-ids tot-cut v miss pfx-ok-all?)))))
            ((and allow-unfold? (eq? kind 'invalid-gql-block))
             (let* ((rep-q (string-append question
                             "\n[ORG_CONTRACT_GQL_REPAIR: Invalid GQL (" diag "). Output your final grounded answer directly inside \\boxed{...}.]"))
                    (ans2  (string-trim (llm-turn-fn cur-ctx rep-q 2))))
               (values ans2
                       (make-ics-abductive-multiwave-receipt
                         wave (fx+ wave 2) eff-max (fx> wave 0) pfx-ok-all?
                         (fx<= tot-utoks swa-slack) last-verdict last-miss tot-utoks all-ids tot-cut ans2))))
            (else
             (let-values (((fk _fp _fd) (ics-inspect-gql-unfold-turn raw-reply)))
               (if (or (not (eq? fk 'no-unfold)) (%has-bare-boxed-unknown? raw-reply))
                 (let ((ans-fin
                        (%promote-unknown-box-explanation
                          (string-trim
                            (llm-turn-fn cur-ctx
                              (string-append question
                                "\n[ORG_CONTRACT_FINALIZE: Unfold budget complete. Output your final grounded answer (or 1-sentence specific absent-premise explanation, NEVER bare unknown and NO GQL block) directly inside \\boxed{...}.]")
                              2)))))
                   (values ans-fin
                           (make-ics-abductive-multiwave-receipt wave (fx+ wave 2) eff-max (fx> wave 0) pfx-ok-all?
                             (fx<= tot-utoks swa-slack) (if (and (fx> wave 0) (pair? last-miss)) 'premise-refuted 'supported)
                             last-miss tot-utoks all-ids tot-cut ans-fin)))
                 (values raw-reply
                         (make-ics-abductive-multiwave-receipt wave (fx+ wave 1) eff-max (fx> wave 0) pfx-ok-all?
                           (fx<= tot-utoks swa-slack) (if (and (fx> wave 0) (pair? last-miss)) 'premise-refuted 'supported)
                           last-miss tot-utoks all-ids tot-cut raw-reply)))))))))))
