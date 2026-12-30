;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/structural-ast-scope-projector
;;;
;;; Indentation-Aware Hierarchical Structural AST Scope Projector:
;;;   - Tracks indentation depth stack for container-disjoint landmark scoping,
;;;   - Binds same-depth preceding `LabelText` to following composite/input controls,
;;;   - Guards nested child text annotations against sibling-row label bleed,
;;;   - Returns `'()` on plain multilingual prose/chat/code (zero Track A impact).

(import (only-in :clan/poo/object .def) (only-in :std/list/list filter) (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-estimate-calibrated-bpe-tokens epistemic-truncate-to-calibrated-bpe)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-aria-trajectory-ast-contract-org)
        "./org-fold-atomic-store.ss" (prefix-in "./memory-math-kernel.ss" math.) "./open-ontology-gql-contract.ss")

(export StructuralAstScopeProjector. ics-extract-structural-ast-inventory ics-render-structural-ast-inventory
        ics-extract-aria-ast-role-inventory ics-render-aria-ast-role-inventory)
(declare (block) (standard-bindings) (extended-bindings))

(.def StructuralAstScopeProjector.
  feature-name: 'structural-ast-scope-projector lean-submodule: 'HierarchicalAstScopeClosureSafety
  indentation-container-scoped?: #t sibling-label-bound?: #t plain-prose-identity?: #t
  zero-nl-phrase-hardcoding?: #t zero-regex?: #t)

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

(def (%line-indent-depth (ln : :string)) => :fixnum
  (let ((n (string-length ln)))
    (let lp ((i 0) (d 0))
      (if (fx>= i n) d
        (let ((c (string-ref ln i)))
          (cond ((char=? c #\tab) (lp (fx+ i 1) (fx+ d 4))) ((char=? c #\space) (lp (fx+ i 1) (fx+ d 1))) (else d)))))))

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

(def (%extract-value-attr (ln : :string)) => :string
  (let ((n (string-length ln)) (pat "value='") (pn 7))
    (let lp ((i 0))
      (cond ((fx> (fx+ i pn) n) "")
            ((string=? (substring ln i (fx+ i pn)) pat)
             (let lp2 ((j (fx+ i pn))) (cond ((fx>= j n) "") ((char=? (string-ref ln j) #\') (string-trim (substring ln (fx+ i pn) j))) (else (lp2 (fx+ j 1))))))
            (else (lp (fx+ i 1)))))))

;; Standard Unicode General Category `Co` (Private Use Area U+E000..U+F8FF) sanitization only.
(def (%sanitize-unicode-pua (s : :string)) => :string
  (let ((n (string-length s)) (os (open-output-string)))
    (let lp ((i 0))
      (cond ((fx>= i n) (string-trim (get-output-string os)))
            ((and (fx<= (fx+ i 6) n) (char=? (string-ref s i) #\\) (char-ci=? (string-ref s (fx+ i 1)) #\u) (memv (char-downcase (string-ref s (fx+ i 2))) '(#\e #\f))) (lp (fx+ i 6)))
            ((let ((cp (char->integer (string-ref s i)))) (and (fx>= cp #xe000) (fx<= cp #xf8ff))) (lp (fx+ i 1)))
            (else (write-char (string-ref s i) os) (lp (fx+ i 1)))))))

(def (%standalone-pua-icon? (raw-lbl : :string)) => :boolean
  (and (fx> (string-length raw-lbl) 0)
       (fx= (string-length (%sanitize-unicode-pua raw-lbl)) 0)))

(def (%multiword-or-cjk-status? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (and (fx>= n 6) (fx<= n 96)
         (let lp ((i 0) (sp 0) (non-ascii 0))
           (if (fx>= i n)
             (or (fx>= sp 2) (fx>= non-ascii 6))
             (let ((cp (char->integer (string-ref s i))))
               (lp (fx+ i 1)
                   (if (fx= cp 32) (fx+ sp 1) sp)
                   (if (fx> cp 127) (fx+ non-ascii 1) non-ascii))))))))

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
        ((member kind '("option" "combobox" "listbox")) 'options)
        ((member kind '("menuitem" "menuitemcheckbox" "menuitemradio" "menu" "menubar")) 'menus)
        ((member kind '("radio" "checkbox" "radiogroup")) 'choices) ((member kind '("textbox" "searchbox" "spinbutton")) 'fields)
        ((string=? kind "button") 'buttons) ((string=? kind "link") 'links) ((string=? kind "statictext") 'text)
        ((and (hash-table? k-ht) (hash-key? k-ht kind) (not (member kind '("rootwebarea" "toolbar" "verbatimblock")))) (string->symbol kind))
        (else #f)))

(def (%container-kind? (kind : :string) (c-ht : :t)) => :boolean
  (or (and (hash-table? c-ht) (hash-key? c-ht kind)) (and (member kind '("combobox" "listbox" "menu" "menubar" "radiogroup" "tablist" "dialog" "scope")) #t)))

(def (%landmark-container-kind? (kind : :string)) => :boolean
  (and (member kind '("navigation" "banner" "main" "complementary" "dialog" "alertdialog" "alert" "status" "region" "contentinfo")) #t))

(def (%container-header-entry? (it : :string) (c-ht : :t)) => :boolean
  (let ((n (string-length it)))
    (and (fx>= n 4) (char=? (string-ref it 0) #\[)
         (let lp ((i 1)) (cond ((fx>= i (fx- n 1)) #f) ((char=? (string-ref it i) #\:) (%container-kind? (substring it 1 i) c-ht)) ((char=? (string-ref it i) #\]) #f) (else (lp (fx+ i 1))))))))

(def (%canonical-content-slice (lines : :list)) => :list
  (let lp ((xs lines)) (cond ((null? xs) lines) ((string=? (string-trim (car xs)) "FULL_L2_CONTENT:") (cdr xs)) (else (lp (cdr xs))))))

(def (%collect-labeltext-children (vec : :vector) (start : :fixnum) (base-d : :fixnum)) => :string
  (let ((n (vector-length vec)) (parts '()))
    (let lp ((k (fx+ start 1)))
      (if (or (fx>= k n) (fx<= (%line-indent-depth (vector-ref vec k)) base-d))
        (string-trim (string-join (reverse parts) " "))
        (let ((ln (vector-ref vec k)))
          (when (string=? (%leading-node-kind ln) "statictext")
            (let ((s (%sanitize-unicode-pua (%quoted-node-label ln))))
              (when (and (fx>= (string-length s) 2) (not (member s '("*" "+" ":" "-")))) (set! parts (cons s parts)))))
          (lp (fx+ k 1)))))))

(def (%current-landmark-scope (lm-stack : :list)) => :string
  (if (null? lm-stack) "root"
    (let ((top (car lm-stack)))
      (if (fx> (string-length (caddr top)) 0) (string-append (cadr top) ":" (org-fold-clip-str (caddr top) 20)) (cadr top)))))

(def (%build-scoped-link-list (raw-links : :list)) => :list
  (if (null? raw-links) '()
    (let ((runs (let lp ((xs raw-links) (cur-sc #f) (cur-its '()) (acc '()))
                  (cond ((null? xs) (reverse (if cur-sc (cons (cons cur-sc (reverse cur-its)) acc) acc)))
                        ((and cur-sc (string=? (caar xs) cur-sc)) (lp (cdr xs) cur-sc (cons (cdar xs) cur-its) acc))
                        (else (lp (cdr xs) (caar xs) (list (cdar xs)) (if cur-sc (cons (cons cur-sc (reverse cur-its)) acc) acc)))))))
      (if (fx<= (length runs) 1) (map cdr raw-links)
        (let ((out '()))
          (for-each (lambda (run)
                      (let ((sc (car run)) (items (cdr run)))
                        (set! out (cons (string-append "[scope:" sc " (" (number->string (length items)) ")]") out))
                        (for-each (lambda (it) (set! out (cons it out))) items))) runs)
          (reverse out))))))

(def (ics-extract-structural-ast-inventory
       (lines : :list) max-per-role: (cap : :fixnum := 256) projection-rules: (rules-opt : :t := #f)) => :list
  (let-values (((c-ht k-ht) (%build-contract-role-tables (if (pair? rules-opt) rules-opt (%default-ast-projection-rules)))))
    (let* ((vec (list->vector (%canonical-content-slice lines))) (n (vector-length vec)) (bht (make-hash-table))
           (base-order '(status headings lists tabs columns options choices fields buttons links menus text))
           (custom-keys '()) (raw-links '()) (seen-link-sc (make-hash-table))
           (push-b! (lambda (bkt entry)
                      (let ((cur (hash-ref bht bkt '())))
                        (when (and (fx>= (string-length entry) 1) (fx< (length cur) cap)
                                   (not (let lp ((xs cur)) (and (pair? xs) (or (string=? (car xs) entry) (lp (cdr xs)))))))
                          (unless (or (memq bkt base-order) (memq bkt custom-keys)) (set! custom-keys (cons bkt custom-keys)))
                          (hash-put! bht bkt (cons entry cur))))))
           (lm-stack '()) (anc-stack '()) (pend-lbl #f) (skip-nested-field-d -1) (popup-rem 0) (active-cb-d -1) (cb-saw-opt? #f) (in-list? #f) (list-items '()) (list-has-act? #f)
           (main-pua-status '()) (root-pua-status '())
           (flush-list! (lambda ()
                          (when (and list-has-act? (fx>= (length list-items) 2) (null? (hash-ref bht 'lists '()))) (hash-put! bht 'lists list-items))
                          (set! in-list? #f) (set! list-items '()) (set! list-has-act? #f))))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (let* ((ln (vector-ref vec i)) (dep (%line-indent-depth ln)) (kind (%leading-node-kind ln))
               (next-d (if (fx< (fx+ i 1) n) (%line-indent-depth (vector-ref vec (fx+ i 1))) -1))
               (next-st (if (and (fx< (fx+ i 1) n) (string=? (%leading-node-kind (vector-ref vec (fx+ i 1))) "statictext"))
                          (%sanitize-unicode-pua (%quoted-node-label (vector-ref vec (fx+ i 1)))) ""))
               (exp-menu? (and (string=? kind "button") (org-fold-ci-contains? ln "expanded=true")))
               (bkt (%classify-node-group kind k-ht)))
          (let pop-lm () (when (and (pair? lm-stack) (fx<= dep (caar lm-stack))) (set! lm-stack (cdr lm-stack)) (pop-lm)))
          (let pop-anc () (when (and (pair? anc-stack) (fx<= dep (caar anc-stack))) (set! anc-stack (cdr anc-stack)) (pop-anc)))
          (let ((parent-kind (if (pair? anc-stack) (cdar anc-stack) "")))
            (set! anc-stack (cons (cons dep kind) anc-stack))
            ;; Stage 10B: Pure Unicode `Co` (PUA) standalone icon -> immediately following same-depth StaticText status capture.
            ;; Strictly scoped to primary `main` content landmark (excludes site-chrome `root`/`navigation`/`banner` headers and
            ;; icon+label children nested inside `link`/`button` controls).
            (when (and (string=? kind "statictext") (%standalone-pua-icon? (%quoted-node-label ln))
                       (fx= next-d dep) (%multiword-or-cjk-status? next-st)
                       (not (member parent-kind '("link" "button" "menuitem" "tab" "option")))
                       (let lp-m ((xs lm-stack)) (and (pair? xs) (or (string=? (cadar xs) "main") (lp-m (cdr xs)))))
                       (not (member (cadar lm-stack) '("navigation" "banner"))))
              (let ((ent (org-fold-clip-str next-st 124)))
                (unless (member ent main-pua-status) (set! main-pua-status (cons ent main-pua-status))))))
          (when (and (fx>= skip-nested-field-d 0) (fx<= dep skip-nested-field-d)) (set! skip-nested-field-d -1))
          (when (and (pair? pend-lbl) (fx< dep (car pend-lbl))) (set! pend-lbl #f))
          (when (%landmark-container-kind? kind) (set! lm-stack (cons (list dep kind (%sanitize-unicode-pua (%quoted-node-label ln))) lm-stack)))
          (when (and (string=? kind "heading") (pair? lm-stack) (fx= (string-length (caddr (car lm-stack))) 0))
            (let ((hl (%sanitize-unicode-pua (%quoted-node-label ln))))
              (when (fx> (string-length hl) 0) (set! lm-stack (cons (list (caar lm-stack) (cadar lm-stack) hl) (cdr lm-stack))))))
          (when (string=? kind "labeltext")
            (let* ((own (%sanitize-unicode-pua (%quoted-node-label ln))) (cl (if (fx> (string-length own) 0) own (%collect-labeltext-children vec i dep))))
              (when (fx> (string-length cl) 0) (set! pend-lbl (cons dep cl)))))
          (cond
            ((string=? kind "list") (flush-list!) (set! in-list? #t))
            ((and in-list? (string=? kind "link"))
             (let ((ll (%sanitize-unicode-pua (%quoted-node-label ln))))
               (when (fx> (string-length ll) 0)
                 (let ((act? (or (org-fold-ci-contains? ln "selected=true") (org-fold-ci-contains? ln "current="))))
                   (when act? (set! list-has-act? #t)) (set! list-items (cons (if act? (string-append ll " [active]") ll) list-items))))))
            ((and in-list? (string=? kind "strong"))
             (let* ((sl0 (%sanitize-unicode-pua (%quoted-node-label ln))) (sl (if (fx> (string-length sl0) 0) sl0 next-st)))
               (when (fx> (string-length sl) 0)
                 (set! list-has-act? #t)
                 (if (and (pair? list-items) (string-ci=? (car list-items) sl))
                   (set! list-items (cons (string-append (car list-items) " [active]") (cdr list-items)))
                   (set! list-items (cons (string-append sl " [active]") list-items))))))
            ((and in-list? (not (member kind '("listitem" "statictext" "generic" "labeltext")))) (flush-list!)))
          (when (and (string=? kind "heading") (fx< (fx+ i 2) n)
                     (string=? (%leading-node-kind (vector-ref vec (fx+ i 1))) "strong")
                     (string=? (%leading-node-kind (vector-ref vec (fx+ i 2))) "statictext"))
            (let ((sub (%sanitize-unicode-pua (%quoted-node-label (vector-ref vec (fx+ i 2))))))
              (when (and (fx>= (string-length sub) 4) (fx<= (string-length sub) 64)) (push-b! 'headings sub))))
          (cond
            (exp-menu? (let ((ml (%sanitize-unicode-pua (%quoted-node-label ln))))
                         (when (fx> (string-length ml) 0) (push-b! 'options (org-fold-clip-str (string-append "[menu:" ml "]") 72)) (set! popup-rem 12))))
            ((and (fx> popup-rem 0) (member kind '("link" "menuitem" "option")))
             (let ((pl (%sanitize-unicode-pua (%quoted-node-label ln))))
               (when (fx> (string-length pl) 0) (push-b! 'options (org-fold-clip-str pl 72))) (set! popup-rem (fx- popup-rem 1))))
            ((and (fx> popup-rem 0) (not (member kind '("statictext" "list" "listitem" "generic" "labeltext" "navigation" "banner" "main" "complementary" "region")))) (set! popup-rem 0)))
          (when (and (fx>= active-cb-d 0) (fx<= dep active-cb-d) (not (string=? kind "combobox")))
            (when (and cb-saw-opt? (fx= dep active-cb-d) (member kind '("link" "button")))
              (let ((ml (%sanitize-unicode-pua (%quoted-node-label ln))))
                (when (fx> (string-length ml) 0) (push-b! 'options (org-fold-clip-str ml 72)))))
            (set! active-cb-d -1) (set! cb-saw-opt? #f))
          (when (string=? kind "combobox") (set! active-cb-d dep) (set! cb-saw-opt? #f))
          (when (and (fx>= active-cb-d 0) (fx> dep active-cb-d) (string=? kind "option")) (set! cb-saw-opt? #t))
          (when (and (string=? kind "combobox") (pair? pend-lbl) (fx= (car pend-lbl) dep))
            (let* ((plbl (cdr pend-lbl)) (val (%extract-value-attr ln)) (own (%sanitize-unicode-pua (%quoted-node-label ln)))
                   (f-ent (if (fx> (string-length val) 0) (string-append plbl " [value='" (org-fold-clip-str val 36) "']") plbl)))
              (when (or (fx= (string-length own) 0) (string-ci=? own val) (not (string-ci=? own plbl)))
                (push-b! 'fields (org-fold-clip-str f-ent 124)) (set! skip-nested-field-d dep))
              (set! pend-lbl #f)))
          (when bkt
            (let* ((skip-f? (and (eq? bkt 'fields) (fx>= skip-nested-field-d 0) (fx> dep skip-nested-field-d)))
                   (lbl0 (%sanitize-unicode-pua (%quoted-node-label ln))) (val0 (%extract-value-attr ln))
                   (bound-lbl (and (eq? bkt 'fields) (not skip-f?) (pair? pend-lbl) (fx= (car pend-lbl) dep)
                                   (or (fx= (string-length lbl0) 0) (and (fx> (string-length val0) 0) (string-ci=? lbl0 val0))) (cdr pend-lbl)))
                   (stgs (%node-state-tags ln))
                   (lbl1 (cond (skip-f? "") ((string? bound-lbl) (set! pend-lbl #f) bound-lbl)
                               ((eq? bkt 'text) (if (and (fx>= (string-length lbl0) 4) (fx<= (string-length lbl0) 96)) lbl0 ""))
                               ((fx> (string-length lbl0) 0) (when (and (eq? bkt 'fields) (pair? pend-lbl) (fx= (car pend-lbl) dep)) (set! pend-lbl #f)) lbl0)
                               ((memq bkt '(status headings)) "")
                               (else (org-fold-clip-str (%sanitize-unicode-pua (string-trim ln)) 48))))
                   (adj-ok? (and (fx> (string-length lbl1) 0) (memq bkt '(choices options))
                                 (fx> (string-length next-st) 0) (fx<= (string-length next-st) 36) (not (string-ci=? next-st lbl1))
                                 (or (fx> next-d dep) (memv (string-ref next-st 0) '(#\$ #\+ #\( #\[)))))
                   (adj  (if adj-ok? (string-append " (" next-st ")") ""))
                   (ecap (if (memq bkt '(status fields text)) 124 72))
                   (entry (if (fx> (string-length lbl1) 0)
                            (org-fold-clip-str (if (%container-kind? kind c-ht) (string-append "[" kind ":" lbl1 stgs "]") (string-append lbl1 stgs adj)) ecap) "")))
              (if (and (eq? bkt 'links) (fx> (string-length entry) 0))
                (let* ((sc (%current-landmark-scope lm-stack)) (dk (string-append sc "\t" entry)))
                  (when (and (not (hash-key? seen-link-sc dk)) (fx< (length raw-links) cap))
                    (hash-put! seen-link-sc dk #t) (set! raw-links (cons (cons sc entry) raw-links))))
                (push-b! bkt entry))))))
      (flush-list!)
      (for-each (lambda (e) (push-b! 'status e)) (reverse main-pua-status))
      (when (pair? raw-links) (hash-put! bht 'links (reverse (%build-scoped-link-list (reverse raw-links)))))
      (let lp ((ks (append base-order (reverse custom-keys))) (acc '()))
        (if (null? ks) (reverse acc) (let ((vs (reverse (hash-ref bht (car ks) '())))) (lp (cdr ks) (if (pair? vs) (cons (cons (car ks) vs) acc) acc))))))))

(def (%select-best-container-subtree (its : :list) (win-idf : :t) (phs : :list) (c-ht : :t)) => :list
  (let lp ((xs its) (cur '()) (cur-h? #f) (blks '()) (any-h? #f))
    (cond
      ((null? xs)
       (let ((all-blks (reverse (if (pair? cur) (cons (cons cur-h? (reverse cur)) blks) blks))))
         (if (not any-h?) its
           (let ((best-it #f) (best-sc 0) (best-hdr? #f) (named-it #f) (scoped-match '()))
             (for-each (lambda (blk)
                         (let* ((h? (car blk)) (bs (cdr blk)) (hdr-s (if (and h? (pair? bs)) (car bs) "")) (joined (string-join bs " | ")) (sc 0) (seen (make-hash-table)))
                           (when (and h? (not named-it) (fx>= (length bs) 2) (not (org-fold-ci-contains? hdr-s "''"))) (set! named-it bs))
                           (for-each (lambda (p) (when (and h? (org-fold-ci-contains? hdr-s p)) (set! sc (fx+ sc 1400))) (when (org-fold-ci-contains? joined p) (set! sc (fx+ sc 400)))) phs)
                           (when (hash-table? win-idf)
                             (when h? (for-each (lambda (w) (when (and (hash-key? win-idf w) (not (hash-key? seen w))) (hash-put! seen w #t) (set! sc (fx+ sc (fx* 3 (hash-ref win-idf w 0)))))) (epistemic-extract-multilingual-atoms hdr-s)))
                             (for-each (lambda (w) (when (and (hash-key? win-idf w) (not (hash-key? seen w))) (hash-put! seen w #t) (set! sc (fx+ sc (hash-ref win-idf w 0))))) (epistemic-extract-multilingual-atoms joined)))
                           (when (and (fx> sc 0) h? (org-fold-ci-contains? hdr-s "[scope:")) (set! scoped-match (cons (cons sc bs) scoped-match)))
                           (when (and (fx> sc 0) (fx>= (length bs) 2) (or (fx> sc best-sc) (and (fx= sc best-sc) h? (not best-hdr?))))
                             (set! best-sc sc) (set! best-it bs) (set! best-hdr? h?)))) all-blks)
             (cond ((pair? scoped-match)
                    (let* ((ord (c4-stable-sort scoped-match (lambda (a b) (fx> (car a) (car b)))))
                           (top-gs (if (and (pair? (cdr ord)) (fx< (caar ord) (fx* 2 (caadr ord))))
                                     (list (cdar ord) (cdadr ord)) (list (cdar ord)))))
                      (let flat ((gs top-gs) (acc '()))
                        (if (null? gs) (reverse acc) (flat (cdr gs) (append (reverse (if (pair? acc) (cons "||" (car gs)) (car gs))) acc))))))
                   ((and best-it best-hdr?) best-it) (named-it named-it) (else its))))))
      ((%container-header-entry? (car xs) c-ht) (lp (cdr xs) (list (car xs)) #t (if (pair? cur) (cons (cons cur-h? (reverse cur)) blks) blks) #t))
      (else (lp (cdr xs) (cons (car xs) cur) cur-h? blks any-h?)))))

(def (ics-render-structural-ast-inventory
       (inv : :list) max-bpe: (cap : :fixnum := 240) idf-ht: (idf-opt : :t := #f)
       phrases: (phs : :list := '()) projection-rules: (rules-opt : :t := #f)
       scope-label: (sc-lbl : :string := "") compact-high-signal?: (compact-hi? : :boolean := #f)) => :string
  (let ((inv (if compact-hi?
               (filter (lambda (pr) (memq (car pr) '(status options choices))) inv)
               inv)))
  (if (null? inv) ""
    (let-values (((c-ht _k-ht) (%build-contract-role-tables (if (pair? rules-opt) rules-opt (%default-ast-projection-rules)))))
      (let* ((has-sig? (lambda (its)
                         (let ((joined (string-join its " | ")))
                           (or (let lp ((ps phs)) (and (pair? ps) (or (org-fold-ci-contains? joined (car ps)) (lp (cdr ps)))))
                               (and (hash-table? idf-opt) (let lp ((as (epistemic-extract-multilingual-atoms joined))) (and (pair? as) (or (fx>= (hash-ref idf-opt (car as) 0) 60) (lp (cdr as))))))))))
             (flt-inv (filter (lambda (pr) (or (not (memq (car pr) '(links menus text))) (has-sig? (cdr pr)))) inv))
             (ord-inv
              (map cdr (c4-stable-sort
                         (map (lambda (pr)
                                (let* ((rk (car pr)) (its (cdr pr)) (joined (string-join its " | "))
                                       (ph-hit (let lp ((ps phs) (h 0)) (if (null? ps) h (lp (cdr ps) (if (org-fold-ci-contains? joined (car ps)) (fx+ h 1200) h)))))
                                       (idf-s  (if (not (hash-table? idf-opt)) 0
                                                 (let ((sc 0) (seen (make-hash-table)))
                                                   (for-each (lambda (it) (for-each (lambda (w) (when (and (hash-key? idf-opt w) (not (hash-key? seen w))) (hash-put! seen w #t) (set! sc (fx+ sc (hash-ref idf-opt w 0))))) (epistemic-extract-multilingual-atoms it))) its)
                                                   (let ((base (fxquotient sc (min 4 (max 2 (length its))))))
                                                     (if (eq? rk 'headings) (fxquotient base 3) base)))))
                                       (pri (cond ((eq? rk 'status) 150) ((memq rk '(options choices)) 140) ((memq rk '(lists fields columns tabs)) 120) ((eq? rk 'headings) 20) ((eq? rk 'text) -80) ((eq? rk 'menus) -40) ((eq? rk 'links) -20) (else 60))))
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
                         (let* ((pr (car xs)) (rk (car pr)) (its (cdr pr)) (rc0 (if (fx= idx 0) top-cap oth-cap))
                                (rc (cond ((eq? rk 'text) (min 40 rc0)) ((eq? rk 'headings) (min 48 rc0)) ((eq? rk 'menus) (min 56 rc0)) ((eq? rk 'links) (min 64 rc0)) (else rc0)))
                                (cnt (if (eq? rk 'links) (length (filter (lambda (it) (not (%container-header-entry? it c-ht))) its)) (length its)))
                                (pfx (string-append "  " (symbol->string rk) " (" (number->string cnt) "): "))
                                (disp-its (if (memq rk '(lists fields))
                                            (let lp-n ((ys its) (i 1) (a '())) (if (null? ys) (reverse a) (lp-n (cdr ys) (fx+ i 1) (cons (string-append (number->string i) ":" (car ys)) a)))) its))
                                (full-ln (string-append pfx (string-join disp-its " | "))) (full-b (epistemic-estimate-calibrated-bpe-tokens full-ln)))
                           (if (fx<= full-b rc) (lp (cdr xs) (fx+ idx 1) (cons full-ln acc))
                             (let* ((sc-its (%select-best-container-subtree disp-its win-idf phs c-ht))
                                    (sc-full (string-append pfx (string-join sc-its " | "))) (sc-b (epistemic-estimate-calibrated-bpe-tokens sc-full)))
                               (if (fx<= sc-b rc) (lp (cdr xs) (fx+ idx 1) (cons sc-full acc))
                                 (let* ((padded (map (lambda (it) (string-append it " | ")) sc-its)) (pfx-b (epistemic-estimate-calibrated-bpe-tokens pfx)))
                                   (let-values (((win0 _l _r _v _c) (math.optimal-density-window-select padded (max 20 (fx- rc (fx+ pfx-b 2))) idf-table: win-idf phrases: phs)))
                                     (let ((win (map (lambda (s) (substring s 0 (fx- (string-length s) 3))) win0)))
                                       (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe (string-append pfx (string-join (if (pair? win) win sc-its) " | ")) rc)))
                                         (lp (cdr xs) (fx+ idx 1) (cons cl acc)))))))))))))
             (packed (let lp-p ((xs rlines) (used 6) (acc '()))
                       (if (or (null? xs) (fx>= used cap)) (reverse acc)
                         (let* ((ln (car xs)) (lb (max 1 (epistemic-estimate-calibrated-bpe-tokens ln))))
                           (cond ((fx<= (fx+ used lb) cap) (lp-p (cdr xs) (fx+ used lb) (cons ln acc)))
                                 ((fx>= (fx- cap used) 22) (let-values (((cl _r _f) (epistemic-truncate-to-calibrated-bpe ln (fx- cap used)))) (reverse (cons cl acc))))
                                 (else (reverse acc))))))))
        (if (null? rlines) ""
          (string-append "STRUCTURAL_AST_SUMMARY:\n"
                         (string-join (if (pair? packed) packed (list (car rlines))) "\n"))))))))

(def ics-extract-aria-ast-role-inventory ics-extract-structural-ast-inventory)
(def ics-render-aria-ast-role-inventory ics-render-structural-ast-inventory)
