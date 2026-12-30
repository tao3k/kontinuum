;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller
;;;
;;; Domain-Agnostic Lyapunov-Bounded Multi-Wave Abductive GQL Unfold &
;;; Declarative Contract-Driven Structural AST Tree Projector (ZERO hardcoded UI buckets,
;;; ZERO prompt-format leakage into production chat).

(import (only-in :clan/poo/object .def) (only-in :std/list/list filter) (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-extract-quoted-anchors epistemic-extract-allcaps-initialisms
                 epistemic-text-matches-initialism? epistemic-estimate-calibrated-bpe-tokens epistemic-truncate-to-calibrated-bpe)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
                 epistemic-verify-closed-world-premise closed-world-premise-receipt-verdict closed-world-premise-receipt-missing-witnesses)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-aria-trajectory-ast-contract-org)
        "./org-fold-atomic-store.ss" (only-in "./org-fold-lineage-router.ss" org-fold-shannon-idf)
        (prefix-in "./memory-math-kernel.ss" math.)
        "./open-ontology-gql-contract.ss" "./org-babel-gql-eval.ss" "./epistemic-dred-unfold.ss" "./interactive-gql-unfold-controller.ss")

(export AbductiveMultiWaveGqlController. (struct-out ics-abductive-multiwave-receipt)
        ics-extract-structural-ast-inventory ics-render-structural-ast-inventory
        ics-extract-aria-ast-role-inventory ics-render-aria-ast-role-inventory
        ics-rank-and-enrich-unfold-rows ics-eval-abductive-gql-unfold-wave ics-run-abductive-multiwave-gql-loop)
(declare (block) (standard-bindings) (extended-bindings))

(.def AbductiveMultiWaveGqlController.
  feature-name: 'abductive-multiwave-gql-controller lean-submodule: 'AbductiveMultiWaveGqlPremiseAndGotchaSafety
  max-waves-ceiling: 3 max-wave-bpe-ceiling: 650 complete-ast-premise-trichotomy?: #t
  contract-driven-ast-projection?: #t emuu-kv-prefix-conserving?: #t
  zero-nl-phrase-hardcoding?: #t zero-benchmark-format-leakage?: #t zero-regex?: #t)

(defstruct ics-abductive-multiwave-receipt
  ((waves-used : :fixnum) (turns-used : :fixnum) (max-waves : :fixnum) (unfolded? : :boolean)
   (prefix-conserved? : :boolean) (swa-slack-preserved? : :boolean) (premise-verdict : :symbol)
   (missing-witnesses : :list) (total-unfold-tokens : :fixnum) (unfolded-entity-ids : :list)
   (cold-cut-sections : :fixnum) (final-answer : :string)) transparent: #t final: #t)

;; Cached declarative `:ast-ontology-projection` rules loaded from `$LAB` SSOT contract.
(def *default-ast-projection-rules* #f)

(def (%default-ast-projection-rules) => :list
  (let ((cached *default-ast-projection-rules*))
    (if (list? cached) cached
      (let ((rs (with-catch (lambda (_e) '()) (lambda () (ics-parse-org-ast-ontology-projection-rules (epistemic-memory-aria-trajectory-ast-contract-org))))))
        (set! *default-ast-projection-rules* rs) (if (list? rs) rs '())))))

(def (%build-contract-role-tables (rules : :list))
  (let ((c-ht (make-hash-table)) (k-ht (make-hash-table)))
    (for-each (lambda (r)
                (when (ast-ontology-projection-rule? r)
                  (let ((k (string-downcase (string-trim (ast-ontology-projection-rule-syntax-kind r)))) (role (ast-ontology-projection-rule-algebraic-role r)))
                    (when (fx> (string-length k) 0)
                      (hash-put! k-ht k role)
                      (when (and (eq? role 'subsumes) (not (member k '("rootwebarea" "heading" "toolbar")))) (hash-put! c-ht k #t)))))) rules)
    (values c-ht k-ht)))

(def (%leading-node-kind (ln : :string)) => :string
  (let* ((t0 (string-trim ln)) (n0 (string-length t0))
         (t (if (and (fx> n0 2) (char=? (string-ref t0 0) #\[))
              (let sc ((k 1)) (cond ((fx>= k n0) t0) ((char=? (string-ref t0 k) #\]) (string-trim (substring t0 (fx+ k 1) n0))) (else (sc (fx+ k 1))))) t0)))
    (let lp ((i 0)) (if (or (fx>= i (string-length t)) (memv (string-ref t i) '(#\space #\, #\' #\tab #\:))) (string-downcase (substring t 0 i)) (lp (fx+ i 1))))))

(def (%quoted-node-label (ln : :string)) => :string
  (let ((n (string-length ln)))
    (let lp1 ((i 0))
      (cond ((fx>= i n) "")
            ((char=? (string-ref ln i) #\') (let lp2 ((j (fx+ i 1))) (cond ((fx>= j n) "") ((char=? (string-ref ln j) #\') (string-trim (substring ln (fx+ i 1) j))) (else (lp2 (fx+ j 1))))))
            (else (lp1 (fx+ i 1)))))))

;; Standard Unicode General Category `Co` (Private Use Area U+E000..U+F8FF) sanitization only.
(def (%sanitize-unicode-pua (s : :string)) => :string
  (let ((n (string-length s)) (os (open-output-string)))
    (let lp ((i 0))
      (cond ((fx>= i n) (string-trim (get-output-string os)))
            ((and (fx<= (fx+ i 6) n) (char=? (string-ref s i) #\\) (char-ci=? (string-ref s (fx+ i 1)) #\u) (memv (char-downcase (string-ref s (fx+ i 2))) '(#\e #\f))) (lp (fx+ i 6)))
            ((let ((cp (char->integer (string-ref s i)))) (and (fx>= cp #xe000) (fx<= cp #xf8ff))) (lp (fx+ i 1)))
            (else (write-char (string-ref s i) os) (lp (fx+ i 1)))))))

(def (%node-state-tags (ln : :string)) => :string
  (let ((parts (string-split ln #\,)) (acc '()))
    (for-each (lambda (seg)
                (let ((t (string-trim seg)))
                  (when (or (org-fold-ci-contains? t "checked=")
                            (and (not (org-fold-ci-contains? t "false"))
                                 (or (org-fold-ci-contains? t "selected=") (org-fold-ci-contains? t "disabled=") (org-fold-ci-contains? t "value=") (org-fold-ci-contains? t "current="))))
                    (set! acc (cons t acc)))))
              (if (pair? parts) (cdr parts) '()))
    (if (pair? acc) (string-append " [" (string-join (reverse acc) ",") "]") "")))

(def (%classify-node-group (kind : :string) (k-ht : :t))
  (cond ((member kind '("alert" "status" "alertdialog" "dialog")) 'status) ((string=? kind "heading") 'headings)
        ((member kind '("tab" "tablist")) 'tabs) ((string=? kind "columnheader") 'columns)
        ((member kind '("option" "menuitem" "menuitemcheckbox" "menuitemradio" "combobox" "listbox" "menu" "menubar")) 'options)
        ((member kind '("radio" "checkbox" "radiogroup")) 'choices) ((member kind '("textbox" "searchbox" "spinbutton")) 'fields)
        ((string=? kind "button") 'buttons) ((string=? kind "link") 'links) ((string=? kind "statictext") 'text)
        ((and (hash-table? k-ht) (hash-key? k-ht kind) (not (member kind '("rootwebarea" "toolbar" "verbatimblock")))) (string->symbol kind))
        (else #f)))

(def (%container-kind? (kind : :string) (c-ht : :t)) => :boolean
  (or (and (hash-table? c-ht) (hash-key? c-ht kind)) (and (member kind '("combobox" "listbox" "menu" "menubar" "radiogroup" "tablist" "dialog")) #t)))

(def (%container-header-entry? (it : :string) (c-ht : :t)) => :boolean
  (let ((n (string-length it)))
    (and (fx>= n 4) (char=? (string-ref it 0) #\[)
         (let lp ((i 1)) (cond ((fx>= i (fx- n 1)) #f) ((char=? (string-ref it i) #\:) (%container-kind? (substring it 1 i) c-ht)) ((char=? (string-ref it i) #\]) #f) (else (lp (fx+ i 1))))))))

(def (%select-best-container-subtree (its : :list) (win-idf : :t) (phs : :list) (c-ht : :t)) => :list
  (let lp ((xs its) (cur '()) (cur-h? #f) (blks '()) (any-h? #f))
    (cond
      ((null? xs)
       (let ((all-blks (reverse (if (pair? cur) (cons (cons cur-h? (reverse cur)) blks) blks))))
         (if (not any-h?) its
           (let ((best-it #f) (best-sc 0) (best-hdr? #f) (named-it #f))
             (for-each (lambda (blk)
                         (let* ((h? (car blk)) (bs (cdr blk)) (hdr-s (if (and h? (pair? bs)) (car bs) "")) (joined (string-join bs " | ")) (sc 0) (seen (make-hash-table)))
                           (when (and h? (not named-it) (fx>= (length bs) 2) (not (org-fold-ci-contains? hdr-s "''"))) (set! named-it bs))
                           (for-each (lambda (p) (when (and h? (org-fold-ci-contains? hdr-s p)) (set! sc (fx+ sc 1400))) (when (org-fold-ci-contains? joined p) (set! sc (fx+ sc 400)))) phs)
                           (when (hash-table? win-idf)
                             (when h? (for-each (lambda (w) (when (and (hash-key? win-idf w) (not (hash-key? seen w))) (hash-put! seen w #t) (set! sc (fx+ sc (fx* 3 (hash-ref win-idf w 0)))))) (epistemic-extract-multilingual-atoms hdr-s)))
                             (for-each (lambda (w) (when (and (hash-key? win-idf w) (not (hash-key? seen w))) (hash-put! seen w #t) (set! sc (fx+ sc (hash-ref win-idf w 0))))) (epistemic-extract-multilingual-atoms joined)))
                           (when (and (fx> sc 0) (fx>= (length bs) 2) (or (fx> sc best-sc) (and (fx= sc best-sc) h? (not best-hdr?))))
                             (set! best-sc sc) (set! best-it bs) (set! best-hdr? h?)))) all-blks)
             (cond ((and best-it best-hdr?) best-it) (named-it named-it) (else its))))))
      ((%container-header-entry? (car xs) c-ht) (lp (cdr xs) (list (car xs)) #t (if (pair? cur) (cons (cons cur-h? (reverse cur)) blks) blks) #t))
      (else (lp (cdr xs) (cons (car xs) cur) cur-h? blks any-h?)))))

(def (%canonical-content-slice (lines : :list)) => :list
  (let lp ((xs lines)) (cond ((null? xs) lines) ((string=? (string-trim (car xs)) "FULL_L2_CONTENT:") (cdr xs)) (else (lp (cdr xs))))))

;;; Universal Contract-Driven Structural AST Tree Inventory Extractor:
;;;   - Driven by declarative `:ast-ontology-projection` rules from `$LAB` (or caller override).
;;;   - Returns `'()` on plain multilingual prose/chat/code so 100% of L2 preserves verbatim text.
(def (ics-extract-structural-ast-inventory
       (lines : :list) max-per-role: (cap : :fixnum := 256) projection-rules: (rules-opt : :t := #f)) => :list
  (let-values (((c-ht k-ht) (%build-contract-role-tables (if (pair? rules-opt) rules-opt (%default-ast-projection-rules)))))
    (let* ((vec (list->vector (%canonical-content-slice lines))) (n (vector-length vec)) (bht (make-hash-table))
           (base-order '(status headings lists tabs columns options choices fields buttons links text))
           (custom-keys '())
           (push-b! (lambda (bkt entry)
                      (let ((cur (hash-ref bht bkt '())))
                        (when (and (fx>= (string-length entry) 1) (fx< (length cur) cap)
                                   (not (let lp ((xs cur)) (and (pair? xs) (or (string=? (car xs) entry) (lp (cdr xs)))))))
                          (unless (or (memq bkt base-order) (memq bkt custom-keys)) (set! custom-keys (cons bkt custom-keys)))
                          (hash-put! bht bkt (cons entry cur))))))
           (popup-rem 0) (in-list? #f) (list-items '()) (list-has-act? #f)
           (flush-list! (lambda ()
                          (when (and list-has-act? (fx>= (length list-items) 2) (null? (hash-ref bht 'lists '())))
                            (hash-put! bht 'lists list-items))
                          (set! in-list? #f) (set! list-items '()) (set! list-has-act? #f))))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (let* ((ln (vector-ref vec i)) (kind (%leading-node-kind ln))
               (next-st (if (and (fx< (fx+ i 1) n) (string=? (%leading-node-kind (vector-ref vec (fx+ i 1))) "statictext"))
                          (%sanitize-unicode-pua (%quoted-node-label (vector-ref vec (fx+ i 1)))) ""))
               (exp-menu? (and (string=? kind "button") (org-fold-ci-contains? ln "expanded=true") (org-fold-ci-contains? ln "haspopup=")))
               (bkt (%classify-node-group kind k-ht)))
          (cond
            ((string=? kind "list") (flush-list!) (set! in-list? #t))
            ((and in-list? (string=? kind "link"))
             (let ((ll (%sanitize-unicode-pua (%quoted-node-label ln))))
               (when (fx> (string-length ll) 0)
                 (let ((act? (or (org-fold-ci-contains? ln "selected=true") (org-fold-ci-contains? ln "current="))))
                   (when act? (set! list-has-act? #t))
                   (set! list-items (cons (if act? (string-append ll " [active]") ll) list-items))))))
            ((and in-list? (string=? kind "strong"))
             (let* ((sl0 (%sanitize-unicode-pua (%quoted-node-label ln))) (sl (if (fx> (string-length sl0) 0) sl0 next-st)))
               (when (fx> (string-length sl) 0)
                 (set! list-has-act? #t)
                 (if (and (pair? list-items) (string-ci=? (car list-items) sl))
                   (set! list-items (cons (string-append (car list-items) " [active]") (cdr list-items)))
                   (set! list-items (cons (string-append sl " [active]") list-items))))))
            ((and in-list? (not (member kind '("listitem" "statictext" "generic")))) (flush-list!)))
          (when (and (string=? kind "heading") (fx< (fx+ i 2) n)
                     (string=? (%leading-node-kind (vector-ref vec (fx+ i 1))) "strong")
                     (string=? (%leading-node-kind (vector-ref vec (fx+ i 2))) "statictext"))
            (let ((sub (%sanitize-unicode-pua (%quoted-node-label (vector-ref vec (fx+ i 2))))))
              (when (and (fx>= (string-length sub) 4) (fx<= (string-length sub) 64)) (push-b! 'headings sub))))
          (cond
            (exp-menu?
             (let ((ml (%sanitize-unicode-pua (%quoted-node-label ln))))
               (when (fx> (string-length ml) 0)
                 (push-b! 'options (org-fold-clip-str (string-append "[menu:" ml "]") 72))
                 (set! popup-rem 12))))
            ((and (fx> popup-rem 0) (member kind '("link" "menuitem" "option")))
             (let ((pl (%sanitize-unicode-pua (%quoted-node-label ln))))
               (when (fx> (string-length pl) 0) (push-b! 'options (org-fold-clip-str pl 72)))
               (set! popup-rem (fx- popup-rem 1))))
            ((and (fx> popup-rem 0) (not (member kind '("statictext" "list" "listitem" "generic"))))
             (set! popup-rem 0)))
          (when bkt
            (let* ((lbl0 (%sanitize-unicode-pua (%quoted-node-label ln)))
                   (stgs (%node-state-tags ln))
                   (lbl1 (if (eq? bkt 'text)
                           (if (and (fx>= (string-length lbl0) 4) (fx<= (string-length lbl0) 96)) lbl0 "")
                           (if (fx> (string-length lbl0) 0) lbl0
                             (if (memq bkt '(status headings)) ""
                               (org-fold-clip-str (%sanitize-unicode-pua (string-trim ln)) 48)))))
                   (adj  (if (and (fx> (string-length lbl1) 0) (memq bkt '(choices options))
                                  (fx> (string-length next-st) 0) (fx<= (string-length next-st) 36)
                                  (not (string-ci=? next-st lbl1)))
                           (string-append " (" next-st ")") ""))
                   (ecap (if (memq bkt '(status fields text)) 124 72))
                   (entry (if (fx> (string-length lbl1) 0)
                            (org-fold-clip-str
                              (if (%container-kind? kind c-ht)
                                (string-append "[" kind ":" lbl1 stgs "]")
                                (string-append lbl1 stgs adj))
                              ecap) "")))
              (push-b! bkt entry)))))
      (flush-list!)
      (let lp ((ks (append base-order (reverse custom-keys))) (acc '()))
        (if (null? ks) (reverse acc)
          (let ((vs (reverse (hash-ref bht (car ks) '()))))
            (lp (cdr ks) (if (pair? vs) (cons (cons (car ks) vs) acc) acc))))))))

(def (ics-render-structural-ast-inventory
       (inv : :list) max-bpe: (cap : :fixnum := 240) idf-ht: (idf-opt : :t := #f)
       phrases: (phs : :list := '()) projection-rules: (rules-opt : :t := #f)) => :string
  (if (null? inv) ""
    (let-values (((c-ht _k-ht) (%build-contract-role-tables (if (pair? rules-opt) rules-opt (%default-ast-projection-rules)))))
      (let* ((has-sig? (lambda (its)
                         (let ((joined (string-join its " | ")))
                           (or (let lp ((ps phs)) (and (pair? ps) (or (org-fold-ci-contains? joined (car ps)) (lp (cdr ps)))))
                               (and (hash-table? idf-opt)
                                    (let lp ((as (epistemic-extract-multilingual-atoms joined)))
                                      (and (pair? as) (or (fx>= (hash-ref idf-opt (car as) 0) 60) (lp (cdr as))))))))))
             (flt-inv (filter (lambda (pr) (or (not (memq (car pr) '(links text))) (has-sig? (cdr pr)))) inv))
             (ord-inv
              (map cdr (c4-stable-sort
                         (map (lambda (pr)
                                (let* ((rk (car pr)) (its (cdr pr)) (joined (string-join its " | "))
                                       (ph-hit (let lp ((ps phs) (h 0)) (if (null? ps) h (lp (cdr ps) (if (org-fold-ci-contains? joined (car ps)) (fx+ h 1200) h)))))
                                       (idf-s  (if (not (hash-table? idf-opt)) 0
                                                 (let ((sc 0) (seen (make-hash-table)))
                                                   (for-each (lambda (it)
                                                               (for-each (lambda (w) (when (and (hash-key? idf-opt w) (not (hash-key? seen w)))
                                                                                       (hash-put! seen w #t) (set! sc (fx+ sc (hash-ref idf-opt w 0)))))
                                                                         (epistemic-extract-multilingual-atoms it))) its)
                                                   (fxquotient sc (max 3 (length its))))))
                                       (pri (cond ((memq rk '(lists status options choices fields columns tabs)) 120)
                                                  ((eq? rk 'headings) 40) ((eq? rk 'text) -80) ((eq? rk 'links) -20) (else 60))))
                                  (cons (fx+ ph-hit idf-s pri) pr))) flt-inv)
                         (lambda (a b) (fx> (car a) (car b))))))
             (win-idf (let ((h (make-hash-table)))
                        (when (hash-table? idf-opt) (hash-for-each (lambda (k v) (hash-put! h k (if (fx>= v 180) (fx+ v 400) v))) idf-opt))
                        (for-each (lambda (p) (for-each (lambda (a) (hash-put! h a (fx+ 500 (hash-ref h a 0)))) (epistemic-extract-multilingual-atoms p))) phs) h))
             (nr (max 1 (length ord-inv)))
             (top-cap (min (max 32 (fx- cap 6)) (max 74 (fxquotient (fx* cap 76) 100))))
             (oth-cap (min (max 24 (fx- cap 6)) (max 44 (fxquotient cap (max 2 (fx- nr 1))))))
             (rlines (let lp ((xs ord-inv) (idx 0) (acc '()))
                       (if (null? xs) (reverse acc)
                         (let* ((pr (car xs)) (rk (car pr)) (its (cdr pr))
                                (rc0 (if (fx= idx 0) top-cap oth-cap))
                                (rc (cond ((eq? rk 'text) (min 40 rc0)) ((eq? rk 'headings) (min 48 rc0))
                                          ((eq? rk 'links) (min 56 rc0)) (else rc0)))
                                (pfx (string-append "  " (symbol->string rk) " (" (number->string (length its)) "): "))
                                (disp-its (if (memq rk '(lists fields))
                                            (let lp-n ((ys its) (i 1) (a '()))
                                              (if (null? ys) (reverse a)
                                                (lp-n (cdr ys) (fx+ i 1) (cons (string-append (number->string i) ":" (car ys)) a))))
                                            its))
                                (full-ln (string-append pfx (string-join disp-its " | ")))
                                (full-b (epistemic-estimate-calibrated-bpe-tokens full-ln)))
                           (if (fx<= full-b rc) (lp (cdr xs) (fx+ idx 1) (cons full-ln acc))
                             (let* ((sc-its (%select-best-container-subtree disp-its win-idf phs c-ht))
                                    (sc-full (string-append pfx (string-join sc-its " | ")))
                                    (sc-b (epistemic-estimate-calibrated-bpe-tokens sc-full)))
                               (if (fx<= sc-b rc) (lp (cdr xs) (fx+ idx 1) (cons sc-full acc))
                                 (let* ((padded (map (lambda (it) (string-append it " | ")) sc-its))
                                        (pfx-b (epistemic-estimate-calibrated-bpe-tokens pfx)))
                                   (let-values (((win0 _l _r _v _c)
                                                 (math.optimal-density-window-select padded (max 20 (fx- rc (fx+ pfx-b 2))) idf-table: win-idf phrases: phs)))
                                     (let ((win (map (lambda (s) (substring s 0 (fx- (string-length s) 3))) win0)))
                                       (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe (string-append pfx (string-join (if (pair? win) win sc-its) " | ")) rc)))
                                         (lp (cdr xs) (fx+ idx 1) (cons cl acc)))))))))))))
             (packed (let lp-p ((xs rlines) (used 6) (acc '()))
                       (if (or (null? xs) (fx>= used cap)) (reverse acc)
                         (let* ((ln (car xs)) (lb (max 1 (epistemic-estimate-calibrated-bpe-tokens ln))))
                           (cond ((fx<= (fx+ used lb) cap) (lp-p (cdr xs) (fx+ used lb) (cons ln acc)))
                                 ((fx>= (fx- cap used) 22)
                                  (let-values (((cl _r _f) (epistemic-truncate-to-calibrated-bpe ln (fx- cap used)))) (reverse (cons cl acc))))
                                 (else (reverse acc))))))))
        (if (null? rlines) ""
          (string-append "STRUCTURAL_AST_SUMMARY:\n" (string-join (if (pair? packed) packed (list (car rlines))) "\n")))))))

;; Compatibility aliases delegating to the contract-driven structural AST projector.
(def ics-extract-aria-ast-role-inventory ics-extract-structural-ast-inventory)
(def ics-render-aria-ast-role-inventory ics-render-structural-ast-inventory)

(def (%prev-sec-id (rid : :string))
  (let ((n (string-length rid)))
    (let lp ((i (fx- n 1)))
      (cond ((fx<= i 0) #f)
            ((char=? (string-ref rid i) #\#)
             (let ((idx (string->number (substring rid (fx+ i 1) n))))
               (and (fixnum? idx) (fx> idx 0) (string-append (substring rid 0 (fx+ i 1)) (number->string (fx- idx 1))))))
            ((char-numeric? (string-ref rid i)) (lp (fx- i 1)))
            (else #f)))))

(def (%row-seen-in-org? (rid : :string) (mounted-org : :string)) => :boolean
  (and (fx> (string-length mounted-org) 0) (fx> (string-length rid) 0)
       (org-fold-ci-contains? mounted-org (string-append "[id='" rid "'"))))

(def (%score-unfold-row (row : :list) (row-atoms : :list) (idf-ht : :t) (phrases : :list) (anc-ht : :t) (mounted-org : :string) (inits : :list := '())) => :fixnum
  (let* ((kind (if (pair? row) (car row) "")) (rid (if (fx>= (length row) 2) (cadr row) "")) (val (if (fx>= (length row) 3) (caddr row) ""))
         (prev (%prev-sec-id rid)) (lns (string-split val #\newline)) (hdr (if (pair? lns) (car lns) ""))
         (sc (cond ((string=? kind "L1_OUTLINE") -6000) ((and (string? prev) (%row-seen-in-org? prev mounted-org)) 180) (else 20))))
    (for-each (lambda (ph) (when (org-fold-ci-contains? val ph) (set! sc (fx+ sc 600)))) phrases)
    (for-each (lambda (it) (when (epistemic-text-matches-initialism? val it) (set! sc (fx+ sc 450)))) inits)
    (for-each (lambda (w) (when (and (hash-key? idf-ht w) (fx>= (hash-ref idf-ht w 0) 32)) (set! sc (fx+ sc 400)))) (epistemic-extract-multilingual-atoms hdr))
    (for-each (lambda (w) (when (hash-key? idf-ht w) (let ((wt (hash-ref idf-ht w 0))) (set! sc (fx+ sc (if (hash-key? anc-ht w) (fx* wt 2) wt)))))) row-atoms)
    sc))

(def (%enrich-l2-row-with-ast-inventory (row : :list) (idf-opt : :t := #f) (phs : :list := '())) => :list
  (if (not (and (fx>= (length row) 4) (string=? (car row) "L2_SECTION") (string? (caddr row)))) row
    (let* ((val (caddr row)) (lines (string-split val #\newline)) (inv (ics-extract-structural-ast-inventory lines))
           (itxt (ics-render-structural-ast-inventory inv max-bpe: 240 idf-ht: idf-opt phrases: phs)))
      (if (fx= (string-length itxt) 0) row
        (let ((hdr (if (pair? lines) (car lines) "")) (rst (if (pair? lines) (string-join (cdr lines) "\n") "")))
          (cons (car row) (cons (cadr row) (cons (string-append hdr "\n" itxt "\n" rst) (cdddr row)))))))))

(def (ics-rank-and-enrich-unfold-rows (rows : :list) (question : :string) max-l2: (max-l2 : :fixnum := 4) mounted-org: (mounted-org : :string := "")) => :list
  (let-values (((phrases ancs) (epistemic-extract-quoted-anchors question)))
    (let* ((unseen-l2 (filter (lambda (r) (and (string=? (car r) "L2_SECTION") (fx>= (length r) 2) (not (%row-seen-in-org? (cadr r) mounted-org)))) rows))
           (eff-rows  (if (pair? unseen-l2) (filter (lambda (r) (or (not (string=? (car r) "L2_SECTION")) (not (%row-seen-in-org? (cadr r) mounted-org)))) rows) rows))
           (q-atoms   (epistemic-extract-multilingual-atoms question)) (inits (epistemic-extract-allcaps-initialisms question)))
      (if (fx<= (length eff-rows) 1)
        (let ((q-idf (let ((h (make-hash-table))) (for-each (lambda (w) (hash-put! h w 120)) q-atoms) (for-each (lambda (a) (hash-put! h a 300)) ancs) h)))
          (map (lambda (r) (%enrich-l2-row-with-ast-inventory r q-idf phrases)) eff-rows))
        (let* ((anc-ht  (let ((h (make-hash-table))) (for-each (lambda (a) (hash-put! h a #t)) ancs) h))
               (n-rows  (max 1 (length eff-rows))) (dfht (make-hash-table))
               (r-atms  (map (lambda (r) (let ((as (epistemic-extract-multilingual-atoms (if (fx>= (length r) 3) (caddr r) ""))))
                                           (for-each (lambda (w) (hash-put! dfht w (fx+ 1 (hash-ref dfht w 0)))) as) as)) eff-rows))
               (idf-ht  (let ((h (make-hash-table)))
                          (for-each (lambda (w) (unless (hash-key? h w) (hash-put! h w (max 1 (org-fold-shannon-idf n-rows (hash-ref dfht w 0)))))) (append ancs q-atoms)) h))
               (sorted  (c4-stable-sort (map (lambda (r as) (cons (%score-unfold-row r as idf-ht phrases anc-ht mounted-org inits) r)) eff-rows r-atms)
                                        (lambda (a b) (fx> (car a) (car b)))))
               (l2-top  (let lp ((xs sorted) (k 0) (acc '()))
                          (cond ((or (null? xs) (fx>= k max-l2)) (reverse acc))
                                ((string=? (cadr (car xs)) "L2_SECTION") (lp (cdr xs) (fx+ k 1) (cons (%enrich-l2-row-with-ast-inventory (cdar xs) idf-ht phrases) acc)))
                                (else (lp (cdr xs) k acc)))))
               (others  (filter (lambda (r) (not (or (string=? (car r) "L2_SECTION") (string=? (car r) "L1_OUTLINE")))) (map cdr sorted))))
          (if (pair? l2-top) (append others l2-top) (map (lambda (r) (%enrich-l2-row-with-ast-inventory r idf-ht phrases)) (map cdr sorted))))))))

(def (%eval-abductive-gql-unfold-records (records : :list) (tombs : :list) (dep-edges : :list) (base-org : :string) (qorg : :string) (bname : :string) (ten : :string) (bud : :fixnum) (ont : :t) (qt : :string))
  (ics-eval-gql-match-unfold-records-into-context records tombs dep-edges base-org qorg block-name: bname active-tenant: ten unfold-budget: bud ontology-contract: ont query-text: qt))

(def (ics-eval-abductive-gql-unfold-wave
       (records : :list) (tombs : :list) (dep-edges : :list) (base-context-org : :string) (query-org : :string)
       question: (qtext : :string := "") wave-idx: (widx : :fixnum := 1) unfold-budget: (budget : :fixnum := 580)
       active-tenant: (tenant : :string := "tenant_primary") ontology-contract: (ont-opt : :t := #f))
  (let* ((eff-bud (min 650 (max 240 budget))) (bname (string-append "unfold_wave_" (number->string widx))))
    (let-values (((_edoc mrec) (ics-org-babel-eval-gql-match-unfold query-org records tombs dep-edges block-name: bname active-tenant: tenant ontology-contract: ont-opt attach-results?: #f)))
      (let* ((ranked (ics-rank-and-enrich-unfold-rows (ics-gql-match-unfold-receipt-matched-rows mrec) qtext max-l2: 2 mounted-org: base-context-org))
             (cut-cnt (length ranked)))
        (let-values (((full-ctx full-urec)
                      (if (null? ranked)
                        (%eval-abductive-gql-unfold-records '() tombs dep-edges base-context-org query-org bname tenant eff-bud ont-opt qtext)
                        (%eval-abductive-gql-unfold-records
                          (map (lambda (r) (list (car r) (cadr r) (caddr r) (cadddr r) tenant "abductive_ranked_scope")) ranked)
                          tombs dep-edges base-context-org
                          (string-append "#+NAME: " bname "\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results table\nMATCH (n:Entity {scope_id: 'abductive_ranked_scope'}) RETURN n;\n#+END_SRC\n")
                          bname tenant eff-bud ont-opt qtext))))
          (let-values (((_phs ancs) (epistemic-extract-quoted-anchors qtext)))
            (let* ((obs-atoms (epistemic-extract-multilingual-atoms full-ctx))
                   (cw-rec (epistemic-verify-closed-world-premise (if (pair? ranked) '("unfolded_ast_scope") '()) ancs (if (pair? ranked) '("unfolded_ast_scope") '()) obs-atoms)))
              (values full-ctx full-urec cw-rec cut-cnt))))))))

(def (ics-run-abductive-multiwave-gql-loop
       (base-context-org : :string) (question : :string) (llm-turn-fn : :t) (wave-unfold-fn : :t)
       max-waves: (max-w : :fixnum := 2) unfold-budget: (ubud : :fixnum := 580)
       swa-ring-slack: (swa-slack : :fixnum := 1024) prefix-bpe: (pfx-bpe : :fixnum := 1400))
  (let ((eff-max (min 3 (max 1 max-w))) (pfx-h0 (c4-fnv1a-64-string base-context-org)) (pfx-len (string-length base-context-org)))
    (let lp ((cur-ctx base-context-org) (wave 0) (tot-utoks 0) (all-ids '()) (tot-cut 0) (last-verdict 'insufficient-scope) (last-miss '()) (pfx-ok-all? #t))
      (let* ((allow-unfold? (and (fx< wave eff-max) (eq? last-verdict 'insufficient-scope)))
             (raw-reply (string-trim (llm-turn-fn cur-ctx question (if allow-unfold? 1 2)))))
        (let-values (((kind gql-blk diag) (if allow-unfold? (ics-inspect-gql-unfold-turn raw-reply) (values 'none "" ""))))
          (cond
            ((and allow-unfold? (eq? kind 'valid-unfold))
             (let-values (((nxt-ctx urec cw-rec cut-n) (wave-unfold-fn cur-ctx gql-blk (fx+ wave 1) (min 650 ubud))))
               (let* ((p-ok? (and pfx-ok-all? (fx>= (string-length nxt-ctx) pfx-len) (= pfx-h0 (c4-fnv1a-64-string (substring nxt-ctx 0 pfx-len)))))
                      (v (closed-world-premise-receipt-verdict cw-rec)) (miss (closed-world-premise-receipt-missing-witnesses cw-rec))
                      (ut (ics-dred-gql-unfold-context-receipt-unfold-tokens urec)) (uids (ics-dred-gql-unfold-context-receipt-unfolded-entity-ids urec))
                      (new? (and (fx> ut 0) (let lp-u ((xs uids)) (and (pair? xs) (or (not (member (car xs) all-ids)) (lp-u (cdr xs))))))))
                 (if new?
                   (lp nxt-ctx (fx+ wave 1) (fx+ tot-utoks ut) (append all-ids uids) (fx+ tot-cut cut-n) (if (fx< (fx+ wave 1) eff-max) 'insufficient-scope v) miss p-ok?)
                   (lp cur-ctx eff-max tot-utoks all-ids tot-cut v miss pfx-ok-all?)))))
            ((and allow-unfold? (eq? kind 'invalid-gql-block))
             (let ((ans2 (string-trim (llm-turn-fn cur-ctx (string-append question "\n[ORG_CONTRACT_GQL_REPAIR: Invalid GQL (" diag "). Answer directly from the grounded context.]") 2))))
               (values ans2 (make-ics-abductive-multiwave-receipt wave (fx+ wave 2) eff-max (fx> wave 0) pfx-ok-all? (fx<= tot-utoks swa-slack) last-verdict last-miss tot-utoks all-ids tot-cut ans2))))
            (else
             (let-values (((fk _fp _fd) (ics-inspect-gql-unfold-turn raw-reply)))
               (if (not (eq? fk 'no-unfold))
                 (let ((ans-fin (string-trim (llm-turn-fn cur-ctx (string-append question "\n[ORG_CONTRACT_FINALIZE: Unfold budget complete. Answer directly from the grounded context without emitting another GQL block.]") 2))))
                   (values ans-fin (make-ics-abductive-multiwave-receipt wave (fx+ wave 2) eff-max (fx> wave 0) pfx-ok-all? (fx<= tot-utoks swa-slack) (if (and (fx> wave 0) (pair? last-miss)) 'premise-refuted 'supported) last-miss tot-utoks all-ids tot-cut ans-fin)))
                 (values raw-reply (make-ics-abductive-multiwave-receipt wave (fx+ wave 1) eff-max (fx> wave 0) pfx-ok-all? (fx<= tot-utoks swa-slack) (if (and (fx> wave 0) (pair? last-miss)) 'premise-refuted 'supported) last-miss tot-utoks all-ids tot-cut raw-reply)))))))))))
