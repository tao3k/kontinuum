;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Indentation-aware hierarchical structural AST scope projector emitting native
;;; Org-tables (`#+NAME: ast_inventory`) with strict plain-prose identity (`()` on
;;; plain multilingual chat/code) and zero hardcoded prose strings.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-aria-trajectory-ast-contract-org)
        "./org-fold-atomic-store.ss"
        (prefix-in "./memory-math-kernel.ss" math.)
        "./open-ontology-gql-contract.ss")

(export StructuralAstScopeProjector.
        ics-extract-structural-ast-inventory
        ics-render-structural-ast-inventory
        ics-extract-aria-ast-role-inventory
        ics-render-aria-ast-role-inventory)

(declare (block) (standard-bindings) (extended-bindings))

(.def StructuralAstScopeProjector.
  feature-name: 'structural-ast-scope-projector
  lean-submodule: 'HierarchicalAstScopeClosureSafety
  indentation-container-scoped?: #t
  sibling-label-bound?: #t
  plain-prose-identity?: #t
  zero-nl-phrase-hardcoding?: #t
  zero-regex?: #t)

(def *default-ast-projection-rules* #f)

(def (%default-ast-projection-rules) => :list
  (let (cached *default-ast-projection-rules*)
    (if (list? cached)
      cached
      (let* ((raw (with-catch (lambda (_e) [])
                    (lambda () (ics-parse-org-ast-ontology-projection-rules (epistemic-memory-aria-trajectory-ast-contract-org)))))
             (rs  (if (list? raw) raw [])))
        (set! *default-ast-projection-rules* rs)
        rs))))

(def (%build-contract-role-tables (rules : :list))
  (def c-ht (make-hash-table))
  (def k-ht (make-hash-table))
  (for-each
    (lambda (r)
      (when (ast-ontology-projection-rule? r)
        (let ((k    (string-downcase (string-trim (ast-ontology-projection-rule-syntax-kind r))))
              (role (ast-ontology-projection-rule-algebraic-role r)))
          (when (fx> (string-length k) 0)
            (hash-put! k-ht k role)
            (when (and (eq? role 'subsumes) (not (member k '("rootwebarea" "heading" "toolbar"))))
              (hash-put! c-ht k #t))))))
    rules)
  (values c-ht k-ht))

(def (%line-indent-depth (ln : :string)) => :fixnum
  (def n (string-length ln))
  (let scan ((i 0) (d 0))
    (if (fx>= i n)
      d
      (case (string-ref ln i)
        ((#\tab)   (scan (fx1+ i) (fx+ d 4)))
        ((#\space) (scan (fx1+ i) (fx1+ d)))
        (else d)))))

(def (%leading-node-kind (ln : :string)) => :string
  (def t0 (string-trim ln))
  (def n0 (string-length t0))
  (def t
    (if (and (fx> n0 2) (char=? (string-ref t0 0) #\[))
      (let scan ((k 1))
        (cond ((fx>= k n0) t0)
              ((char=? (string-ref t0 k) #\]) (string-trim (substring t0 (fx1+ k) n0)))
              (else (scan (fx1+ k)))))
      t0))
  (let scan ((i 0))
    (if (or (fx>= i (string-length t)) (memv (string-ref t i) '(#\space #\, #\' #\tab #\:)))
      (string-downcase (substring t 0 i))
      (scan (fx1+ i)))))

(def (%quoted-slice-after (ln : :string) (start : :fixnum)) => :string
  (def n (string-length ln))
  (let scan ((j start))
    (cond ((fx>= j n) "")
          ((char=? (string-ref ln j) #\') (string-trim (substring ln start j)))
          (else (scan (fx1+ j))))))

(def (%quoted-node-label (ln : :string)) => :string
  (def n (string-length ln))
  (let scan ((i 0))
    (cond ((fx>= i n) "")
          ((char=? (string-ref ln i) #\') (%quoted-slice-after ln (fx1+ i)))
          (else (scan (fx1+ i))))))

(def (%extract-value-attr (ln : :string)) => :string
  (def n (string-length ln))
  (let scan ((i 0))
    (cond ((fx> (fx+ i 7) n) "")
          ((string=? (substring ln i (fx+ i 7)) "value='") (%quoted-slice-after ln (fx+ i 7)))
          (else (scan (fx1+ i))))))

;; Standard Unicode General Category `Co` (Private Use Area U+E000..U+F8FF) filter.
(def (%sanitize-unicode-pua (s : :string)) => :string
  (def n (string-length s))
  (def os (open-output-string))
  (let scan ((i 0))
    (cond
      ((fx>= i n) (string-trim (get-output-string os)))
      ((and (fx<= (fx+ i 6) n)
            (char=? (string-ref s i) #\\)
            (char-ci=? (string-ref s (fx1+ i)) #\u)
            (memv (char-downcase (string-ref s (fx+ i 2))) '(#\e #\f)))
       (scan (fx+ i 6)))
      ((let (cp (char->integer (string-ref s i))) (and (fx>= cp #xe000) (fx<= cp #xf8ff)))
       (scan (fx1+ i)))
      (else (write-char (string-ref s i) os) (scan (fx1+ i))))))

(def (%standalone-pua-icon? (raw-lbl : :string)) => :boolean
  (and (fx> (string-length raw-lbl) 0) (fx= (string-length (%sanitize-unicode-pua raw-lbl)) 0)))

(def (%multiword-or-cjk-status? (s : :string)) => :boolean
  (def n (string-length s))
  (and (fx>= n 6) (fx<= n 96)
       (let scan ((i 0) (sp 0) (non-ascii 0))
         (if (fx>= i n)
           (or (fx>= sp 2) (fx>= non-ascii 6))
           (let (cp (char->integer (string-ref s i)))
             (scan (fx1+ i)
                   (if (fx= cp 32) (fx1+ sp) sp)
                   (if (fx> cp 127) (fx1+ non-ascii) non-ascii)))))))

(def (%node-state-tags (ln : :string)) => :string
  (def parts (string-split ln #\,))
  (def kept
    (filter (lambda (t)
              (or (org-fold-ci-contains? t "checked=")
                  (and (not (org-fold-ci-contains? t "false"))
                       (ormap (cut org-fold-ci-contains? t <>) '("selected=" "disabled=" "value=" "current=")))))
            (map string-trim (if (pair? parts) (cdr parts) []))))
  (if (pair? kept) (string-join [" [" (string-join kept ",") "]"] "") ""))

(def (%classify-node-group (kind : :string) (k-ht : :t))
  (cond ((member kind '("alert" "status" "alertdialog" "dialog")) 'status)
        ((string=? kind "heading") 'headings)
        ((member kind '("tab" "tablist")) 'tabs)
        ((string=? kind "columnheader") 'columns)
        ((member kind '("option" "combobox" "listbox")) 'options)
        ((member kind '("menuitem" "menuitemcheckbox" "menuitemradio" "menu" "menubar")) 'menus)
        ((member kind '("radio" "checkbox" "radiogroup")) 'choices)
        ((member kind '("textbox" "searchbox" "spinbutton")) 'fields)
        ((string=? kind "button") 'buttons)
        ((string=? kind "link") 'links)
        ((string=? kind "statictext") 'text)
        ((and (hash-table? k-ht) (hash-key? k-ht kind)
              (not (member kind '("rootwebarea" "toolbar" "verbatimblock"))))
         (string->symbol kind))
        (else #f)))

(def (%container-kind? (kind : :string) (c-ht : :t)) => :boolean
  (or (and (hash-table? c-ht) (hash-key? c-ht kind))
      (and (member kind '("combobox" "listbox" "menu" "menubar" "radiogroup" "tablist" "dialog" "scope")) #t)))

(def (%landmark-container-kind? (kind : :string)) => :boolean
  (and (member kind '("navigation" "banner" "main" "complementary" "dialog" "alertdialog" "alert" "status" "region" "contentinfo")) #t))

(def (%container-header-entry? (it : :string) (c-ht : :t)) => :boolean
  (def n (string-length it))
  (and (fx>= n 4) (char=? (string-ref it 0) #\[)
       (let scan ((i 1))
         (cond ((fx>= i (fx1- n)) #f)
               ((char=? (string-ref it i) #\:) (%container-kind? (substring it 1 i) c-ht))
               ((char=? (string-ref it i) #\]) #f)
               (else (scan (fx1+ i)))))))

(def (%canonical-content-slice (lines : :list)) => :list
  (let scan ((xs lines))
    (match xs
      ([] lines)
      ([hd . tail] (if (string=? (string-trim hd) "FULL_L2_CONTENT:") tail (scan tail))))))

(def (%collect-labeltext-children (vec : :vector) (start : :fixnum) (base-d : :fixnum)) => :string
  (def n (vector-length vec))
  (let scan ((k (fx1+ start)) (parts []))
    (if (or (fx>= k n) (fx<= (%line-indent-depth (vector-ref vec k)) base-d))
      (string-trim (string-join (reverse parts) " "))
      (let (ln (vector-ref vec k))
        (if (string=? (%leading-node-kind ln) "statictext")
          (let (s (%sanitize-unicode-pua (%quoted-node-label ln)))
            (scan (fx1+ k) (if (and (fx>= (string-length s) 2) (not (member s '("*" "+" ":" "-")))) (cons s parts) parts)))
          (scan (fx1+ k) parts))))))

(def (%current-landmark-scope (lm-stack : :list)) => :string
  (match lm-stack
    ([] "root")
    ([[_ kind ""] . _] kind)
    ([[_ kind lbl] . _] (string-join [kind (org-fold-clip-str lbl 20)] ":"))))

(def (%build-scoped-link-list (raw-links : :list)) => :list
  (if (null? raw-links)
    []
    (let ((runs
           (let scan ((xs raw-links) (cur-sc #f) (cur-its []) (acc []))
             (match xs
               ([] (reverse (if cur-sc (cons (cons cur-sc (reverse cur-its)) acc) acc)))
               ([[sc . it] . tail]
                (if (and cur-sc (string=? sc cur-sc))
                  (scan tail cur-sc (cons it cur-its) acc)
                  (scan tail sc [it] (if cur-sc (cons (cons cur-sc (reverse cur-its)) acc) acc))))))))
      (if (fx<= (length runs) 1)
        (map cdr raw-links)
        (let (out [])
          (for-each
            (lambda (run)
              (with ([sc . items] run)
                (set! out (cons (string-join ["[scope:" sc " (" (number->string (length items)) ")]"] "") out))
                (for-each (lambda (it) (set! out (cons it out))) items)))
            runs)
          (reverse out))))))

(def (%opaque-synthetic-id-label? (s : :string)) => :boolean
  (def t (string-trim s))
  (def n (string-length t))
  (or (fx= n 0)
      (and (fx>= n 6)
           (let scan ((i 0) (has-sep? #f) (has-up? #f) (has-dig? #f) (has-sp? #f))
             (if (fx>= i n)
               (and (not has-sp?) has-sep? has-up? has-dig?)
               (let ((c (string-ref t i)))
                 (scan (fx1+ i)
                       (or has-sep? (char=? c #\-) (char=? c #\_))
                       (or has-up? (char-upper-case? c))
                       (or has-dig? (char-numeric? c))
                       (or has-sp? (char=? c #\space)))))))))

;; Extracts W3C-ARIA / AST role inventory; returns `()` on plain prose.
(def (ics-extract-structural-ast-inventory
       (lines : :list) max-per-role: (cap : :fixnum := 256) projection-rules: (rules-opt : :t := #f)) => :list
  (let-values (((c-ht k-ht) (%build-contract-role-tables (if (pair? rules-opt) rules-opt (%default-ast-projection-rules)))))
    (def vec (list->vector (%canonical-content-slice lines)))
    (def n (vector-length vec))
    (def bht (make-hash-table))
    (def base-order '(status headings lists tabs columns options choices fields buttons links menus text))
    (def custom-keys [])
    (def raw-links [])
    (def seen-link-sc (make-hash-table))
    (def lm-stack [])
    (def anc-stack [])
    (def pend-lbl #f)
    (def last-st-lbl #f)
    (def skip-nested-field-d -1)
    (def popup-rem 0)
    (def active-cb-d -1)
    (def cb-saw-opt? #f)
    (def in-list? #f)
    (def list-items [])
    (def list-has-act? #f)
    (def main-pua-status [])
    (def (push-b! bkt entry)
      (def cur (hash-ref bht bkt []))
      (when (and (fx>= (string-length entry) 1) (fx< (length cur) cap) (not (member entry cur)))
        (unless (or (memq bkt base-order) (memq bkt custom-keys))
          (set! custom-keys (cons bkt custom-keys)))
        (hash-put! bht bkt (cons entry cur))))
    (def (flush-list!)
      (when (and list-has-act? (fx>= (length list-items) 2) (null? (hash-ref bht 'lists [])))
        (hash-put! bht 'lists list-items))
      (set! in-list? #f) (set! list-items []) (set! list-has-act? #f))
    (def (visit-line! i)
      (def ln (vector-ref vec i))
      (def dep (%line-indent-depth ln))
      (def kind (%leading-node-kind ln))
      (def next-d (if (fx< (fx1+ i) n) (%line-indent-depth (vector-ref vec (fx1+ i))) -1))
      (def next-st
        (if (and (fx< (fx1+ i) n) (string=? (%leading-node-kind (vector-ref vec (fx1+ i))) "statictext"))
          (%sanitize-unicode-pua (%quoted-node-label (vector-ref vec (fx1+ i)))) ""))
      (def exp-menu? (and (string=? kind "button") (org-fold-ci-contains? ln "expanded=true")))
      (def bkt (%classify-node-group kind k-ht))
      (let pop-lm () (when (and (pair? lm-stack) (fx<= dep (caar lm-stack))) (set! lm-stack (cdr lm-stack)) (pop-lm)))
      (let pop-anc () (when (and (pair? anc-stack) (fx<= dep (caar anc-stack))) (set! anc-stack (cdr anc-stack)) (pop-anc)))
      (let ((parent-kind (if (pair? anc-stack) (cdar anc-stack) "")))
        (set! anc-stack (cons (cons dep kind) anc-stack))
        ;; Capture main-landmark standalone Unicode PUA icon -> immediately adjacent StaticText status.
        (when (and (string=? kind "statictext") (%standalone-pua-icon? (%quoted-node-label ln))
                   (fx= next-d dep) (%multiword-or-cjk-status? next-st)
                   (not (member parent-kind '("link" "button" "menuitem" "tab" "option")))
                   (ormap (lambda (lm) (string=? (cadr lm) "main")) lm-stack)
                   (not (member (cadar lm-stack) '("navigation" "banner"))))
          (let* ((raw-ic (org-fold-clip-str (%quoted-node-label ln) 12))
                 (ent    (string-join ["[main:icon=" raw-ic "] '" (org-fold-clip-str next-st 112) "'"] "")))
            (unless (member ent main-pua-status) (set! main-pua-status (cons ent main-pua-status))))))
      (when (and (fx>= skip-nested-field-d 0) (fx<= dep skip-nested-field-d)) (set! skip-nested-field-d -1))
      (when (and (pair? pend-lbl) (fx< dep (car pend-lbl))) (set! pend-lbl #f))
      (when (%landmark-container-kind? kind)
        (set! lm-stack (cons [dep kind (%sanitize-unicode-pua (%quoted-node-label ln))] lm-stack)))
      (when (and (string=? kind "heading") (pair? lm-stack) (fx= (string-length (caddr (car lm-stack))) 0))
        (let (hl (%sanitize-unicode-pua (%quoted-node-label ln)))
          (when (fx> (string-length hl) 0)
            (set! lm-stack (cons [(caar lm-stack) (cadar lm-stack) hl] (cdr lm-stack))))))
      (when (string=? kind "statictext")
        (let ((st-s (%sanitize-unicode-pua (%quoted-node-label ln))))
          (when (and (fx>= (string-length st-s) 2) (fx<= (string-length st-s) 36)
                     (not (member st-s '("*" "+" ":" "-"))))
            (set! last-st-lbl (cons i st-s)))))
      (when (string=? kind "labeltext")
        (let* ((own (%sanitize-unicode-pua (%quoted-node-label ln)))
               (cl (if (fx> (string-length own) 0) own (%collect-labeltext-children vec i dep))))
          (when (fx> (string-length cl) 0) (set! pend-lbl (cons dep cl)))))
      (cond
        ((string=? kind "list") (flush-list!) (set! in-list? #t))
        ((and in-list? (string=? kind "link"))
         (let (ll (%sanitize-unicode-pua (%quoted-node-label ln)))
           (when (fx> (string-length ll) 0)
             (let (act? (or (org-fold-ci-contains? ln "selected=true") (org-fold-ci-contains? ln "current=")))
               (when act? (set! list-has-act? #t))
               (set! list-items (cons (if act? (string-join [ll "[active]"] " ") ll) list-items))))))
        ((and in-list? (string=? kind "strong"))
         (let* ((sl0 (%sanitize-unicode-pua (%quoted-node-label ln)))
                (sl  (if (fx> (string-length sl0) 0) sl0 next-st)))
           (when (fx> (string-length sl) 0)
             (set! list-has-act? #t)
             (if (and (pair? list-items) (string-ci=? (car list-items) sl))
               (set! list-items (cons (string-join [(car list-items) "[active]"] " ") (cdr list-items)))
               (set! list-items (cons (string-join [sl "[active]"] " ") list-items))))))
        ((and in-list? (not (member kind '("listitem" "statictext" "generic" "labeltext")))) (flush-list!)))
      (when (and (string=? kind "heading") (fx< (fx+ i 2) n)
                 (string=? (%leading-node-kind (vector-ref vec (fx1+ i))) "strong")
                 (string=? (%leading-node-kind (vector-ref vec (fx+ i 2))) "statictext"))
        (let (sub (%sanitize-unicode-pua (%quoted-node-label (vector-ref vec (fx+ i 2)))))
          (when (and (fx>= (string-length sub) 4) (fx<= (string-length sub) 64)) (push-b! 'headings sub))))
      (cond
        (exp-menu?
         (let (ml (%sanitize-unicode-pua (%quoted-node-label ln)))
           (when (fx> (string-length ml) 0)
             (push-b! 'options (org-fold-clip-str (string-join ["[menu:" ml "]"] "") 72))
             (set! popup-rem 12))))
        ((and (fx> popup-rem 0) (member kind '("link" "menuitem" "option")))
         (let (pl (%sanitize-unicode-pua (%quoted-node-label ln)))
           (when (fx> (string-length pl) 0) (push-b! 'options (org-fold-clip-str pl 72)))
           (set! popup-rem (fx1- popup-rem))))
        ((and (fx> popup-rem 0) (not (member kind '("statictext" "list" "listitem" "generic" "labeltext" "navigation" "banner" "main" "complementary" "region"))))
         (set! popup-rem 0)))
      (when (and (fx>= active-cb-d 0) (fx<= dep active-cb-d) (not (string=? kind "combobox")))
        (when (and cb-saw-opt? (fx= dep active-cb-d) (member kind '("link" "button")))
          (let (ml (%sanitize-unicode-pua (%quoted-node-label ln)))
            (when (fx> (string-length ml) 0)
              (push-b! 'options (org-fold-clip-str (string-join ["[" kind ":" ml "]"] "") 72)))))
        (set! active-cb-d -1) (set! cb-saw-opt? #f))
      (when (string=? kind "combobox") (set! active-cb-d dep) (set! cb-saw-opt? #f))
      (when (and (fx>= active-cb-d 0) (fx> dep active-cb-d) (string=? kind "option")) (set! cb-saw-opt? #t))
      (when (and (string=? kind "combobox") (pair? pend-lbl) (fx= (car pend-lbl) dep))
        (let* ((plbl (cdr pend-lbl)) (val (%extract-value-attr ln)) (own (%sanitize-unicode-pua (%quoted-node-label ln)))
               (f-ent (if (fx> (string-length val) 0)
                        (string-join [plbl " [value='" (org-fold-clip-str val 36) "']"] "") plbl)))
          (when (or (fx= (string-length own) 0) (string-ci=? own val) (not (string-ci=? own plbl)))
            (push-b! 'fields (org-fold-clip-str f-ent 124)) (set! skip-nested-field-d dep))
          (set! pend-lbl #f)))
      (when bkt
        (let* ((skip-f? (and (eq? bkt 'fields) (fx>= skip-nested-field-d 0) (fx> dep skip-nested-field-d)))
               (lbl0 (%sanitize-unicode-pua (%quoted-node-label ln))) (val0 (%extract-value-attr ln))
               (bound-lbl (cond
                            ((and (eq? bkt 'fields) (not skip-f?) (pair? pend-lbl) (fx= (car pend-lbl) dep)
                                  (or (fx= (string-length lbl0) 0) (and (fx> (string-length val0) 0) (string-ci=? lbl0 val0))))
                             (cdr pend-lbl))
                            ((and (string=? kind "combobox") (%opaque-synthetic-id-label? lbl0)
                                  (pair? last-st-lbl) (fx<= (fx- i (car last-st-lbl)) 2))
                             (cdr last-st-lbl))
                            (else #f)))
               (stgs (%node-state-tags ln))
               (lbl1 (cond (skip-f? "")
                           ((string? bound-lbl) (set! pend-lbl #f) bound-lbl)
                           ((eq? bkt 'text) (if (and (fx>= (string-length lbl0) 4) (fx<= (string-length lbl0) 96)) lbl0 ""))
                           ((fx> (string-length lbl0) 0)
                            (when (and (eq? bkt 'fields) (pair? pend-lbl) (fx= (car pend-lbl) dep)) (set! pend-lbl #f))
                            lbl0)
                           ((or (memq bkt '(status headings))
                                (and (eq? bkt 'options) (string=? kind "option"))) "")
                           (else (org-fold-clip-str (%sanitize-unicode-pua (string-trim ln)) 48))))
               (adj-ok? (and (fx> (string-length lbl1) 0) (memq bkt '(choices options))
                             (fx> (string-length next-st) 0) (fx<= (string-length next-st) 36) (not (string-ci=? next-st lbl1))
                             (or (fx> next-d dep) (memv (string-ref next-st 0) '(#\$ #\+ #\( #\[)))))
               (adj   (if adj-ok? (string-join [" (" next-st ")"] "") ""))
               (ecap  (if (memq bkt '(status fields text)) 124 72))
               (entry (if (fx> (string-length lbl1) 0)
                        (org-fold-clip-str
                          (if (%container-kind? kind c-ht)
                            (string-join ["[" kind ":" lbl1 stgs "]"] "")
                            (string-join [lbl1 stgs adj] ""))
                          ecap) "")))
          (if (and (eq? bkt 'links) (fx> (string-length entry) 0))
            (let* ((sc (%current-landmark-scope lm-stack)) (dk (string-join [sc entry] "\t")))
              (when (and (not (hash-key? seen-link-sc dk)) (fx< (length raw-links) cap))
                (hash-put! seen-link-sc dk #t) (set! raw-links (cons (cons sc entry) raw-links))))
            (push-b! bkt entry)))))
    (do ((i 0 (fx1+ i))) ((fx>= i n)) (visit-line! i))
    (flush-list!)
    (for-each (cut push-b! 'status <>) (reverse main-pua-status))
    (when (pair? raw-links) (hash-put! bht 'links (reverse (%build-scoped-link-list (reverse raw-links)))))
    (filter pair?
      (map (lambda (k) (let (vs (reverse (hash-ref bht k []))) (if (pair? vs) (cons k vs) [])))
           (append base-order (reverse custom-keys))))))

(def (%select-best-container-subtree (its : :list) (win-idf : :t) (phs : :list) (c-ht : :t)) => :list
  (let scan ((xs its) (cur []) (cur-h? #f) (blks []) (any-h? #f))
    (match xs
      ([]
       (def all-blks (reverse (if (pair? cur) (cons (cons cur-h? (reverse cur)) blks) blks)))
       (if (not any-h?)
         its
         (let ((best-it #f) (best-sc 0) (best-hdr? #f) (named-it #f) (scoped-match []))
           (for-each
             (lambda (blk)
               (with ([h? . bs] blk)
                 (def hdr-s (if (and h? (pair? bs)) (car bs) ""))
                 (def joined (string-join bs " ; "))
                 (def sc 0)
                 (def seen (make-hash-table))
                 (when (and h? (not named-it) (fx>= (length bs) 2) (not (org-fold-ci-contains? hdr-s "''")))
                   (set! named-it bs))
                 (for-each (lambda (p)
                             (when (and h? (org-fold-ci-contains? hdr-s p)) (set! sc (fx+ sc 1400)))
                             (when (org-fold-ci-contains? joined p) (set! sc (fx+ sc 400))))
                           phs)
                 (when (hash-table? win-idf)
                   (when h?
                     (for-each (lambda (w) (when (and (hash-key? win-idf w) (not (hash-key? seen w)))
                                             (hash-put! seen w #t) (set! sc (fx+ sc (fx* 3 (hash-ref win-idf w 0))))))
                               (epistemic-extract-multilingual-atoms hdr-s)))
                   (for-each (lambda (w) (when (and (hash-key? win-idf w) (not (hash-key? seen w)))
                                           (hash-put! seen w #t) (set! sc (fx+ sc (hash-ref win-idf w 0)))))
                             (epistemic-extract-multilingual-atoms joined)))
                 (when (and (fx> sc 0) h? (org-fold-ci-contains? hdr-s "[scope:"))
                   (set! scoped-match (cons (cons sc bs) scoped-match)))
                 (when (and (fx> sc 0) (fx>= (length bs) 2) (or (fx> sc best-sc) (and (fx= sc best-sc) h? (not best-hdr?))))
                   (set! best-sc sc) (set! best-it bs) (set! best-hdr? h?))))
             all-blks)
           (cond ((pair? scoped-match)
                  (let* ((ord (c4-stable-sort scoped-match (lambda (a b) (fx> (car a) (car b)))))
                         (top-gs (if (and (pair? (cdr ord)) (fx< (caar ord) (fx* 2 (caadr ord))))
                                   [(cdar ord) (cdadr ord)] [(cdar ord)])))
                    (let flat ((gs top-gs) (acc []))
                      (if (null? gs) (reverse acc)
                        (flat (cdr gs) (append (reverse (if (pair? acc) (cons "//" (car gs)) (car gs))) acc))))))
                 ((and best-it best-hdr?) best-it)
                 (named-it named-it)
                 (else its)))))
      ([x . tail]
       (if (%container-header-entry? x c-ht)
         (scan tail [x] #t (if (pair? cur) (cons (cons cur-h? (reverse cur)) blks) blks) #t)
         (scan tail (cons x cur) cur-h? blks any-h?))))))

;; Renders W3C-ARIA AST inventory as a native Org-table (`#+NAME: ast_inventory`).
(def (ics-render-structural-ast-inventory
       (inv0 : :list) max-bpe: (cap : :fixnum := 240) idf-ht: (idf-opt : :t := #f)
       phrases: (phs : :list := []) projection-rules: (rules-opt : :t := #f)
       scope-label: (_sc : :string := "") compact-high-signal?: (compact-hi? : :boolean := #f)) => :string
  (def inv (if compact-hi? (filter (lambda (pr) (memq (car pr) '(status options choices))) inv0) inv0))
  (if (null? inv)
    ""
    (let-values (((c-ht _k-ht) (%build-contract-role-tables (if (pair? rules-opt) rules-opt (%default-ast-projection-rules)))))
      (def (has-sig? its)
        (def joined (string-join its " ; "))
        (or (ormap (cut org-fold-ci-contains? joined <>) phs)
            (and (hash-table? idf-opt)
                 (ormap (lambda (a) (fx>= (hash-ref idf-opt a 0) 60))
                        (epistemic-extract-multilingual-atoms joined)))))
      (def (role-score pr)
        (with ([rk . its] pr)
          (def joined (string-join its " ; "))
          (def ph-hit (fx* 1200 (length (filter (cut org-fold-ci-contains? joined <>) phs))))
          (def idf-s
            (if (not (hash-table? idf-opt)) 0
              (let ((sc 0) (seen (make-hash-table)))
                (for-each (lambda (it)
                            (for-each (lambda (w) (when (and (hash-key? idf-opt w) (not (hash-key? seen w)))
                                                    (hash-put! seen w #t) (set! sc (fx+ sc (hash-ref idf-opt w 0)))))
                                      (epistemic-extract-multilingual-atoms it)))
                          its)
                (let (base (fxquotient sc (min 4 (fxmax 2 (length its)))))
                  (if (eq? rk 'headings) (fxquotient base 3) base)))))
          (def pri (cond ((eq? rk 'status) 2400) ((eq? rk 'columns) 320) ((memq rk '(options choices)) 140)
                         ((memq rk '(lists fields tabs)) 120) ((eq? rk 'headings) 20)
                         ((eq? rk 'text) -80) ((eq? rk 'menus) -40) ((eq? rk 'links) -20) (else 60)))
          (cons (fx+ ph-hit idf-s pri) pr)))
      (def flt-inv (filter (lambda (pr) (or (not (memq (car pr) '(links menus text))) (has-sig? (cdr pr)))) inv))
      (def ord-inv (map cdr (c4-stable-sort (map role-score flt-inv) (lambda (a b) (fx> (car a) (car b))))))
      (def win-idf (make-hash-table))
      (def nr (fxmax 1 (length ord-inv)))
      (def top-cap (min (fxmax 32 (fx- cap 12)) (fxmax 74 (fxquotient (fx* cap 76) 100))))
      (def oth-cap (min (fxmax 24 (fx- cap 12)) (fxmax 44 (fxquotient cap (fxmax 2 (fx1- nr))))))
      (def (%join-cell-items xs)
        (let group ((rem xs) (cur-sc #f) (cur-its []) (out []))
          (def (flush-sc out0)
            (if cur-sc
              (cons (string-join [cur-sc "={" (string-join (reverse cur-its) ", ") "}"] "") out0)
              out0))
          (match rem
            ([] (string-join (reverse (flush-sc out)) " ; "))
            ([x . tail]
             (cond ((and (fx>= (string-length x) 7) (org-fold-ci-contains? x "[scope:"))
                    (group tail x [] (flush-sc out)))
                   ((string=? x "//")
                    (group tail #f [] (flush-sc out)))
                   (cur-sc (group tail cur-sc (cons x cur-its) out))
                   (else   (group tail #f [] (cons x out))))))))
      (def (pack-cell rk its rc)
        (def disp-its
          (if (memq rk '(lists fields))
            (let num ((ys its) (i 1) (a []))
              (if (null? ys) (reverse a)
                (num (cdr ys) (fx1+ i) (cons (string-join [(number->string i) (car ys)] ":") a))))
            its))
        (def full (%join-cell-items disp-its))
        (def tot-cnt (if (eq? rk 'links) (length (filter (lambda (it) (not (%container-header-entry? it c-ht))) its)) (length its)))
        (if (fx<= (epistemic-estimate-calibrated-bpe-tokens full) rc)
          (values full tot-cnt)
          (let* ((sc-its (%select-best-container-subtree disp-its win-idf phs c-ht))
                 (sc-cnt (if (eq? rk 'links)
                           (length (filter (lambda (it) (not (%container-header-entry? it c-ht))) sc-its))
                           tot-cnt))
                 (sc-full (%join-cell-items sc-its)))
            (if (fx<= (epistemic-estimate-calibrated-bpe-tokens sc-full) rc)
              (values sc-full sc-cnt)
              (let ((padded (map (lambda (it) (string-join [it " ; "] "")) sc-its)))
                (let-values (((win0 _l _r _v _c) (math.optimal-density-window-select padded (fxmax 18 (fx- rc 4)) idf-table: win-idf phrases: phs)))
                  (def win (map (lambda (s) (substring s 0 (fx- (string-length s) 3))) win0))
                  (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe (%join-cell-items (if (pair? win) win sc-its)) rc)))
                    (values cl sc-cnt))))))))
      (when (hash-table? idf-opt)
        (hash-for-each (lambda (k v) (hash-put! win-idf k (if (fx>= v 180) (fx+ v 400) v))) idf-opt))
      (for-each (lambda (p) (for-each (lambda (a) (hash-put! win-idf a (fx+ 500 (hash-ref win-idf a 0))))
                                      (epistemic-extract-multilingual-atoms p))) phs)
      (let ()
        (def rows
          (let build ((xs ord-inv) (idx 0) (used 14) (acc []))
            (match xs
              ([] (reverse acc))
              ([[rk . its] . tail]
               (if (fx>= used cap)
                 (reverse acc)
                 (let* ((rc0 (if (fx= idx 0) top-cap oth-cap))
                        (rc  (case rk ((text) (min 40 rc0)) ((headings) (min 48 rc0)) ((menus) (min 96 rc0)) ((links) (min 64 rc0)) (else rc0))))
                   (let-values (((cell cnt) (pack-cell rk its (min rc (fxmax 20 (fx- cap used 6))))))
                     (let ((row  [(symbol->string rk) (number->string cnt) cell])
                           (rbpe (fx+ 5 (epistemic-estimate-calibrated-bpe-tokens cell))))
                       (if (or (null? acc) (fx<= (fx+ used rbpe) cap))
                         (build tail (fx1+ idx) (fx+ used rbpe) (cons row acc))
                         (reverse acc))))))))))
        (if (null? rows)
          ""
          (string-trim
            (format-org-table
              (make-org-table-spec
                headers: '("ast_role" "n" "items")
                rows: rows
                name: "ast_inventory"))))))))

(def ics-extract-aria-ast-role-inventory ics-extract-structural-ast-inventory)
(def ics-render-aria-ast-role-inventory ics-render-structural-ast-inventory)
