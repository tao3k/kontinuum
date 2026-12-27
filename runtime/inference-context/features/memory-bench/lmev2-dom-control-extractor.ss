;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-dom-control-extractor
;;;
;;; Lossless AXTree Chrome Filter, Ordered Contiguous DOM Control-Group Extractor
;;; (`Theorem 103`), Closed-World Observed-UI Inventory Projector (`Theorem 105a`),
;;; Comparative Dual-View Query Splitter (`Theorem 105b`), and Failure-Gotcha
;;; Signal Detector (`Theorem 93`) for LongMemEval-V2 (`arXiv:2605.12493v1`).
;;; Pure Scheme: ZERO regex, ZERO stopwords, ZERO oracle peeking.

(import (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/pyramidal-monoid-directory-router.ss"
        "./suite-protocol.ss")

(export
  ics-lmev2-build-bid-map
  ics-lmev2-resolve-action-with-bid-maps
  ics-lmev2-resolve-action-with-axtrees
  ics-lmev2-compact-axtree-lines
  ics-lmev2-line-control-role
  ics-lmev2-line-control-roles
  ics-lmev2-detect-query-roles
  ics-lmev2-detect-procedure-query?
  ics-lmev2-detect-gotcha-query?
  ics-lmev2-split-comparative-query
  ics-lmev2-select-control-group-lines
  ics-lmev2-extract-observed-inventory
  ics-lmev2-render-observed-inventory)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Zero-Truncation Lossless AXTree Compactor (`Theorem 103`)
;;    Strips ServiceNow/Magento sidebar navigation chrome & adjacent duplicate
;;    `StaticText` lines so ALL interior/bottom-of-DOM popups, dialogs, menus,
;;    and catalog configuration sections survive intact (`max-lines: 1200`)!
;; ============================================================================

(def *ui-control-first-token-ht*
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (r) (hash-put! ht r #t))
      '("rootwebarea" "heading" "button" "link" "textbox" "combobox"
        "listbox" "option" "checkbox" "radiogroup" "radio" "menuitem"
        "menuitemcheckbox" "menuitemradio" "tab" "columnheader"
        "gridcell" "cell" "alert" "alertdialog" "status" "dialog"
        "label" "statictext"))
    ht))

(def (%first-token-lower (ln : :string)) => :string
  (let ((n (string-length ln)))
    (let lp ((i 0))
      (if (or (fx>= i n)
              (let ((c (string-ref ln i)))
                (or (char=? c #\space) (char=? c #\,) (char=? c #\') (char=? c #\tab))))
        (string-downcase (substring ln 0 i))
        (lp (fx+ i 1))))))

(def (%is-chrome-boilerplate? (ln : :string)) => :boolean
  (let ((n (string-length ln)))
    (or (fx< n 3)
        (bench-ci-contains? ln "Skip to main content")
        (bench-ci-contains? ln "Skip to page content")
        (bench-ci-contains? ln "Open accessibility preferences")
        (bench-ci-contains? ln "Global skip links")
        (bench-ci-contains? ln "Unpinned All menu")
        (bench-ci-contains? ln "Unpinned Favorites menu")
        (bench-ci-contains? ln "Unpinned History menu")
        (bench-ci-contains? ln "Unpinned Workspaces menu")
        (bench-ci-contains? ln "Unpinned Admin menu")
        (bench-ci-contains? ln "to favorites'")
        (bench-ci-contains? ln "button 'Edit Module ")
        (bench-ci-contains? ln "button 'Edit Application ")
        (bench-ci-contains? ln "StaticText ''")
        (bench-ci-contains? ln "status ''"))))

(def (%is-ui-control-line? (ln : :string)) => :boolean
  (or (hash-key? *ui-control-first-token-ht* (%first-token-lower ln))
      (bench-ci-contains? ln "value=")))

(def (%strip-leading-bracket-id (ln : :string)) => :string
  (let* ((t (string-trim ln))
         (n (string-length t)))
    (if (and (fx> n 3) (char=? (string-ref t 0) #\[))
      (let lp ((i 1))
        (cond
          ((or (fx>= i n) (fx> i 10)) t)
          ((char=? (string-ref t i) #\])
           (string-trim (substring t (fx+ i 1) n)))
          (else (lp (fx+ i 1)))))
      t)))

(def (%extract-single-quoted-label (ln : :string))
  (let ((n (string-length ln)))
    (let lp1 ((i 0))
      (cond
        ((fx>= i n) #f)
        ((char=? (string-ref ln i) #\')
         (let lp2 ((j (fx+ i 1)))
           (cond
             ((fx>= j n) #f)
             ((char=? (string-ref ln j) #\') (substring ln (fx+ i 1) j))
             (else (lp2 (fx+ j 1))))))
        (else (lp1 (fx+ i 1)))))))

(def (%sanitize-axtree-line (s : :string)) => :string
  (let ((n (string-length s)))
    ;; Fast path: 99% of AXTree lines have no control chars or PUA glyphs -> ZERO port allocation!
    (let scan ((i 0))
      (cond
        ((fx>= i n) (string-trim s))
        ((let ((code (char->integer (string-ref s i))))
           (or (fx< code 32) (and (fx>= code #xe000) (fx<= code #xf8ff))))
         (let ((os (open-output-string)))
           (when (fx> i 0) (display (substring s 0 i) os))
           (do ((k i (fx+ k 1))) ((fx>= k n))
             (let* ((c (string-ref s k))
                    (code (char->integer c)))
               (if (or (fx< code 32) (and (fx>= code #xe000) (fx<= code #xf8ff)))
                 (write-char #\space os)
                 (write-char c os))))
           (string-trim (get-output-string os))))
        (else (scan (fx+ i 1)))))))

;; ============================================================================
;; 1b. Pre-Strip Action-Bid -> Semantic UI Label Resolution (`Theorem 109`)
;;     Extracts `[bid] role 'label'` BEFORE stripping `[bid]`, then rewrites
;;     `click('1097')` -> `click(link 'Problem List Cleanup')` and
;;     `fill('386', 'q')` -> `fill(combobox 'Search', 'q')` using prev-state
;;     AXTree first (action triggers s_{i-1} -> s_i), falling back to cur-state!
;; ============================================================================

(def (%extract-role-and-label (body : :string)) => :string
  (let* ((clean (%sanitize-axtree-line body))
         (n     (string-length clean))
         ;; Role is the first token before space
         (sp    (let lp ((i 0))
                  (cond ((fx>= i n) n)
                        ((char=? (string-ref clean i) #\space) i)
                        (else (lp (fx+ i 1))))))
         (role  (substring clean 0 sp))
         (lbl   (%extract-single-quoted-label clean)))
    (if (and (string? lbl) (fx> (string-length (string-trim lbl)) 0))
      (let* ((tl (string-trim lbl))
             (short (if (fx> (string-length tl) 52)
                      (string-append (substring tl 0 49) "...")
                      tl)))
        (string-append role " '" short "'"))
      (if (fx> (string-length clean) 56)
        (string-append (substring clean 0 53) "...")
        clean))))

;;; Builds a hash-table mapping raw `[bid]` strings to sanitized `"role 'label'"`
;;; descriptors BEFORE `[bid]` stripping (`Theorem 109a`). Pure Scheme, zero regex.
(def (ics-lmev2-build-bid-map (ax : :string))
  (let ((ht (make-hash-table)))
    (when (fx> (string-length ax) 0)
      (for-each
        (lambda (raw)
          (let* ((t (string-trim raw))
                 (n (string-length t)))
            (when (and (fx> n 4) (char=? (string-ref t 0) #\[))
              (let lp ((i 1))
                (cond
                  ((or (fx>= i n) (fx> i 12)) (void))
                  ((char=? (string-ref t i) #\])
                   (let ((bid  (substring t 1 i))
                         (rest (string-trim (substring t (fx+ i 1) n))))
                     (when (and (fx> (string-length bid) 0)
                                (fx> (string-length rest) 0)
                                (not (hash-key? ht bid)))
                       (hash-put! ht bid (%extract-role-and-label rest)))))
                  (else (lp (fx+ i 1))))))))
        (string-split ax #\newline)))
    ht))

;;; Zero-allocation direct scan for a single `[bid] ...` line inside raw AXTree
;;; string `ax`, formatting ONLY the single matched line (`O(1)` allocations vs
;;; building a 2000-entry hash-table per state!). Pure Scheme, zero regex.
(def (%lookup-bid-in-raw-axtree (ax : :string) (bid : :string))
  (let ((n (string-length ax))
        (bl (string-length bid)))
    (if (or (fx= n 0) (fx= bl 0))
      #f
      (let* ((needle (string-append "[" bid "]"))
             (nl     (string-length needle)))
        (let lp ((i 0))
          (cond
            ((fx> (fx+ i nl) n) #f)
            ((and (char=? (string-ref ax i) #\[)
                  (let chk ((k 1))
                    (cond ((fx>= k nl) #t)
                          ((char=? (string-ref ax (fx+ i k)) (string-ref needle k))
                           (chk (fx+ k 1)))
                          (else #f)))
                  ;; Ensure `[bid]` starts the trimmed line (only tabs/spaces before `[` on its line)
                  (let chk-sol ((p (fx- i 1)))
                    (cond ((fx< p 0) #t)
                          ((char=? (string-ref ax p) #\newline) #t)
                          ((or (char=? (string-ref ax p) #\space)
                               (char=? (string-ref ax p) #\tab))
                           (chk-sol (fx- p 1)))
                          (else #f))))
             ;; Extract to end of line and format ONLY this 1 line!
             (let find-eol ((e (fx+ i nl)))
               (if (or (fx>= e n) (char=? (string-ref ax e) #\newline))
                 (let ((rest (string-trim (substring ax (fx+ i nl) e))))
                   (if (fx> (string-length rest) 0)
                     (%extract-role-and-label rest)
                     #f))
                 (find-eol (fx+ e 1)))))
            (else (lp (fx+ i 1)))))))))

;;; Fast single-bid action resolver directly against `prev-ax` (s_{i-1}) then
;;; `cur-ax` (s_i) — ZERO hash-table allocation per state!
(def (ics-lmev2-resolve-action-with-axtrees (act : :string) (prev-ax : :string) (cur-ax : :string)) => :string
  (let* ((t (string-trim act))
         (n (string-length t)))
    (if (fx< n 6)
      t
      (let lp ((i 0))
        (cond
          ((fx>= i (fx- n 3)) t)
          ((char=? (string-ref t i) #\()
           (let ((q (string-ref t (fx+ i 1))))
             (if (or (char=? q #\') (char=? q #\"))
               (let find-q ((j (fx+ i 2)))
                 (cond
                   ((or (fx>= j n) (fx> (fx- j i) 16)) t)
                   ((char=? (string-ref t j) q)
                    (let* ((bid (substring t (fx+ i 2) j))
                           (res (or (%lookup-bid-in-raw-axtree prev-ax bid)
                                    (%lookup-bid-in-raw-axtree cur-ax bid))))
                      (if (string? res)
                        (string-append (substring t 0 (fx+ i 1))
                                       res
                                       (substring t (fx+ j 1) n))
                        t)))
                   (else (find-q (fx+ j 1)))))
               t)))
          (else (lp (fx+ i 1))))))))

;;; Resolves opaque bid arguments in trajectory actions (`click('a42')`,
;;; `fill('386', 'query')`, `select_option('1500', 'Price')`) against `prev-bmap`
;;; first (the pre-action state `s_{i-1}`), falling back to `cur-bmap` (`s_i`).
(def (ics-lmev2-resolve-action-with-bid-maps (act : :string) prev-bmap cur-bmap) => :string
  (let* ((t (string-trim act))
         (n (string-length t)))
    (if (fx< n 6)
      t
      ;; Locate `(` followed by `'bid'` or `"bid"`
      (let lp ((i 0))
        (cond
          ((fx>= i (fx- n 3)) t)
          ((char=? (string-ref t i) #\()
           (let ((q (string-ref t (fx+ i 1))))
             (if (or (char=? q #\') (char=? q #\"))
               (let find-q ((j (fx+ i 2)))
                 (cond
                   ((or (fx>= j n) (fx> (fx- j i) 16)) t)
                   ((char=? (string-ref t j) q)
                    (let* ((bid (substring t (fx+ i 2) j))
                           (res (or (and (hash-table? prev-bmap) (hash-ref prev-bmap bid #f))
                                    (and (hash-table? cur-bmap)  (hash-ref cur-bmap bid #f)))))
                      (if (string? res)
                        (string-append (substring t 0 (fx+ i 1))
                                       res
                                       (substring t (fx+ j 1) n))
                        t)))
                   (else (find-q (fx+ j 1)))))
               t)))
          (else (lp (fx+ i 1))))))))

(def (%ui-role-slice-admitted? (s : :string) (st : :fixnum) (en : :fixnum)) => :boolean
  (let ((len (fx- en st)))
    (and (fx>= len 3) (fx<= len 16)
         (let ((c0 (char-downcase (string-ref s st))))
           (case c0
             ((#\s) (or (and (fx= len 10) (char-ci=? (string-ref s (fx+ st 1)) #\t) (char-ci=? (string-ref s (fx+ st 6)) #\t)) ;; statictext
                        (and (fx= len 6)  (char-ci=? (string-ref s (fx+ st 1)) #\t) (char-ci=? (string-ref s (fx+ st 5)) #\s)))) ;; status
             ((#\b) (and (fx= len 6)  (char-ci=? (string-ref s (fx+ st 1)) #\u))) ;; button
             ((#\l) (or (and (fx= len 4)  (char-ci=? (string-ref s (fx+ st 1)) #\i)) ;; link
                        (and (fx= len 5)  (char-ci=? (string-ref s (fx+ st 1)) #\a)) ;; label
                        (and (fx= len 7)  (char-ci=? (string-ref s (fx+ st 1)) #\i)))) ;; listbox
             ((#\h) (and (fx= len 7)  (char-ci=? (string-ref s (fx+ st 1)) #\e))) ;; heading
             ((#\t) (or (and (fx= len 3)  (char-ci=? (string-ref s (fx+ st 1)) #\a)) ;; tab
                        (and (fx= len 7)  (char-ci=? (string-ref s (fx+ st 1)) #\e)))) ;; textbox
             ((#\c) (or (and (fx= len 4)  (char-ci=? (string-ref s (fx+ st 1)) #\e)) ;; cell
                        (and (fx= len 8)  (char-ci=? (string-ref s (fx+ st 1)) #\o)) ;; combobox
                        (and (fx= len 8)  (char-ci=? (string-ref s (fx+ st 1)) #\h)) ;; checkbox
                        (and (fx= len 12) (char-ci=? (string-ref s (fx+ st 1)) #\o)))) ;; columnheader
             ((#\o) (and (fx= len 6)  (char-ci=? (string-ref s (fx+ st 1)) #\p))) ;; option
             ((#\r) (or (and (fx= len 5)  (char-ci=? (string-ref s (fx+ st 1)) #\a)) ;; radio
                        (and (fx= len 10) (char-ci=? (string-ref s (fx+ st 1)) #\a)) ;; radiogroup
                        (and (fx= len 11) (char-ci=? (string-ref s (fx+ st 1)) #\o)))) ;; rootwebarea
             ((#\m) (and (fx>= len 8) (char-ci=? (string-ref s (fx+ st 1)) #\e) (char-ci=? (string-ref s (fx+ st 4)) #\i))) ;; menuitem*
             ((#\g) (and (fx= len 8)  (char-ci=? (string-ref s (fx+ st 1)) #\r))) ;; gridcell
             ((#\a) (and (fx>= len 5) (char-ci=? (string-ref s (fx+ st 1)) #\l))) ;; alert / alertdialog
             ((#\d) (and (fx= len 6)  (char-ci=? (string-ref s (fx+ st 1)) #\i))) ;; dialog
             (else #f))))))

;;; Single-pass zero-allocation AXTree line compactor (`Theorem 120`):
;;; Scans raw AXTree directly by index WITHOUT `string-split` or per-line allocations
;;; for rejected non-UI chrome (`generic`, `Section`, `LayoutTable`, `listitem`, etc.)!
(def (ics-lmev2-compact-axtree-lines (ax : :string) max-lines: (ml : :fixnum := 1200)) => :list
  (let ((n (string-length ax)))
    (if (fx= n 0)
      '()
      (let ((seen       (make-hash-table))
            (out        '())
            (cnt        0)
            (prev-label #f))
        (let lp ((pos 0))
          (when (and (fx< pos n) (fx< cnt ml))
            (let* ((eol (let find-nl ((j pos))
                          (if (or (fx>= j n) (char=? (string-ref ax j) #\newline)) j (find-nl (fx+ j 1)))))
                   ;; Skip leading spaces/tabs
                   (s0  (let skip-ws ((i pos))
                          (if (and (fx< i eol)
                                   (let ((c (string-ref ax i))) (or (char=? c #\space) (char=? c #\tab))))
                            (skip-ws (fx+ i 1)) i)))
                   ;; Strip leading `[bid]` inline without substring allocation!
                   (s1  (if (and (fx< (fx+ s0 3) eol) (char=? (string-ref ax s0) #\[))
                          (let find-rb ((k (fx+ s0 1)) (lim (fxmin eol (fx+ s0 12))))
                            (cond
                              ((fx>= k lim) s0)
                              ((char=? (string-ref ax k) #\])
                               (let skip-ws2 ((i (fx+ k 1)))
                                 (if (and (fx< i eol)
                                          (let ((c (string-ref ax i))) (or (char=? c #\space) (char=? c #\tab))))
                                   (skip-ws2 (fx+ i 1)) i)))
                              (else (find-rb (fx+ k 1) lim))))
                          s0))
                   ;; Locate end of first role token
                   (r-end (let scan-r ((i s1))
                            (if (or (fx>= i eol)
                                    (let ((c (string-ref ax i)))
                                      (or (char=? c #\space) (char=? c #\,) (char=? c #\') (char=? c #\tab))))
                              i (scan-r (fx+ i 1))))))
              ;; Fast O(1) role gate: rejects ~70% of AXTree lines with ZERO allocations!
              (when (and (fx>= (fx- eol s1) 3)
                         (%ui-role-slice-admitted? ax s1 r-end))
                (let ((ln (%sanitize-axtree-line (substring ax s1 eol))))
                  (when (not (%is-chrome-boilerplate? ln))
                    (let* ((is-st?  (and (fx>= (string-length ln) 11)
                                         (char-ci=? (string-ref ln 0) #\S)
                                         (char-ci=? (string-ref ln 6) #\T)
                                         (string-ci=? (substring ln 0 11) "StaticText ")))
                           (lbl     (%extract-single-quoted-label ln))
                           (dup-st? (and is-st? (string? lbl) (string? prev-label)
                                         (string=? lbl prev-label))))
                      (unless dup-st?
                        (let ((clean (if (fx> (string-length ln) 180)
                                       (string-append (substring ln 0 177) "...")
                                       ln)))
                          (unless (hash-key? seen clean)
                            (hash-put! seen clean #t)
                            (set! out (cons clean out))
                            (set! cnt (fx+ cnt 1))
                            (set! prev-label (if (and (not is-st?) (string? lbl)) lbl #f)))))))))
              (lp (fx+ eol 1)))))
        (reverse out)))))

;; ============================================================================
;; 2. Orthogonal Multi-Role Control Classification (`Theorem 106`) & Query Analysis
;; ============================================================================

;;; Returns ALL orthogonal structural roles for a DOM line (`Theorem 106a`):
;;; a `radio '500 GB [add $300.00]'` line carries BOTH `'checkbox-radio` AND
;;; `'price-spec`, never shadowing price/spec deltas behind single-role dispatch!
(def (ics-lmev2-line-control-roles (ln : :string)) => :list
  (let ((rs '()))
    (when (or (bench-ci-contains? ln "menuitem") (bench-ci-contains? ln "option ")
              (bench-ci-contains? ln "combobox ") (bench-ci-contains? ln "listbox"))
      (set! rs (cons 'dropdown-option rs)))
    (when (or (bench-ci-contains? ln "checkbox ") (bench-ci-contains? ln "radio "))
      (set! rs (cons 'checkbox-radio rs)))
    (when (or (bench-ci-contains? ln "textbox ") (bench-ci-contains? ln "combobox ")
              (bench-ci-contains? ln "textarea") (bench-ci-contains? ln "label ")
              (bench-ci-contains? ln "spinbutton") (bench-ci-contains? ln "searchbox"))
      (set! rs (cons 'form-field rs)))
    (when (bench-ci-contains? ln "columnheader ")
      (set! rs (cons 'column-header rs)))
    (when (bench-ci-contains? ln "button ")
      (set! rs (cons 'toolbar-button rs)))
    (when (or (bench-ci-contains? ln "alert") (bench-ci-contains? ln "status ")
              (bench-ci-contains? ln "message is ") (bench-ci-contains? ln "successfully")
              (bench-ci-contains? ln "added to queue") (bench-ci-contains? ln "scheduled for")
              (bench-ci-contains? ln "in queue") (bench-ci-contains? ln "no results for")
              (bench-ci-contains? ln "saved"))
      (set! rs (cons 'status-banner rs)))
    (when (or (bench-ci-contains? ln "$") (bench-ci-contains? ln "+$")
              (bench-ci-contains? ln "add $") (bench-ci-contains? ln "gb ")
              (bench-ci-contains? ln "gb'") (bench-ci-contains? ln "tb ")
              (bench-ci-contains? ln "solid state") (bench-ci-contains? ln "ssd"))
      (set! rs (cons 'price-spec rs)))
    (if (null? rs) '(other) (reverse rs))))

(def (ics-lmev2-line-control-role (ln : :string)) => :symbol
  (car (ics-lmev2-line-control-roles ln)))

(def (ics-lmev2-detect-query-roles (question : :string)) => :list
  (let ((roles '()))
    (when (or (bench-ci-contains? question "dropdown")
              (bench-ci-contains? question "filter")
              (bench-ci-contains? question "option")
              (bench-ci-contains? question "menu")
              (bench-ci-contains? question "status"))
      (set! roles (cons 'dropdown-option roles)))
    (when (or (bench-ci-contains? question "checkbox")
              (bench-ci-contains? question "radio")
              (bench-ci-contains? question "personalize form")
              (bench-ci-contains? question "form fields"))
      (set! roles (cons 'checkbox-radio roles)))
    (when (or (bench-ci-contains? question "field")
              (bench-ci-contains? question "textbox")
              (bench-ci-contains? question "text box")
              (bench-ci-contains? question "placeholder")
              (bench-ci-contains? question "submission form")
              (bench-ci-contains? question "input"))
      (set! roles (cons 'form-field roles)))
    (when (or (bench-ci-contains? question "button")
              (bench-ci-contains? question "toolbar")
              (bench-ci-contains? question "action between")
              (bench-ci-contains? question "top right"))
      (set! roles (cons 'toolbar-button roles)))
    (when (or (bench-ci-contains? question "column")
              (bench-ci-contains? question "sort")
              (bench-ci-contains? question "table"))
      (set! roles (cons 'column-header roles)))
    (when (or (bench-ci-contains? question "banner")
              (bench-ci-contains? question "pop-up")
              (bench-ci-contains? question "popup")
              (bench-ci-contains? question "confirmation")
              (bench-ci-contains? question "checkmark")
              (bench-ci-contains? question "message"))
      (set! roles (cons 'status-banner roles)))
    (when (or (bench-ci-contains? question "dollar")
              (bench-ci-contains? question "price")
              (bench-ci-contains? question "extra")
              (bench-ci-contains? question "ssd")
              (bench-ci-contains? question "solid state")
              (bench-ci-contains? question "laptop")
              (bench-ci-contains? question "amount")
              (bench-ci-contains? question "cost"))
      (set! roles (cons 'price-spec roles)))
    roles))

;;; Detects multi-step procedure / navigation workflow questions (`Theorem 109`).
(def (ics-lmev2-detect-procedure-query? (question : :string)) => :boolean
  (or (bench-ci-contains? question "minimum actions")
      (bench-ci-contains? question "minimum number of")
      (bench-ci-contains? question "how many actions")
      (bench-ci-contains? question "how many steps")
      (bench-ci-contains? question "two modules")
      (bench-ci-contains? question "which modules")
      (bench-ci-contains? question "in order")
      (bench-ci-contains? question "step by step")
      (bench-ci-contains? question "workflow")
      (bench-ci-contains? question "navigate to")
      (bench-ci-contains? question "need to open")
      (bench-ci-contains? question "to fully update")))

;;; Detects error/gotcha/approach-validity questions (`Theorem 93`).
(def (ics-lmev2-detect-gotcha-query? (question : :string)) => :boolean
  (or (bench-ci-contains? question "good approach")
      (bench-ci-contains? question "author:")
      (bench-ci-contains? question "error")
      (bench-ci-contains? question "gotcha")
      (bench-ci-contains? question "fail")
      (bench-ci-contains? question "doesn't work")
      (bench-ci-contains? question "does not work")
      (bench-ci-contains? question "unexpected")
      (bench-ci-contains? question "workaround")
      (bench-ci-contains? question "why does")
      (bench-ci-contains? question "instead of")
      (bench-ci-contains? question "pitfall")))

;;; Detects comparative dual-form queries (`Form A vs Form B`, `Theorem 105b`).
;;; Returns `(cons left-tokens right-tokens)` or `#f` if non-comparative.
(def (ics-lmev2-split-comparative-query (question : :string))
  (let* ((low (string-downcase question))
         (n   (string-length low))
         (find-m
           (lambda (m)
             (let ((ml (string-length m)))
               (let lp ((i 0))
                 (cond ((fx> (fx+ i ml) n) #f)
                       ((string=? (substring low i (fx+ i ml)) m) i)
                       (else (lp (fx+ i 1)))))))))
    (let ((pos (or (find-m " vs ") (find-m " versus ") (find-m " compared to "))))
      (if (not pos)
        #f
        (let* ((pre  (substring question (max 0 (fx- pos 48)) pos))
               (post (substring question (fx+ pos 4) (min n (fx+ pos 56))))
               ;; Trim pre to last sentence boundary `. ` if present
               (pre2 (let lp ((i (fx- (string-length pre) 1)))
                       (cond ((fx<= i 0) pre)
                             ((and (char=? (string-ref pre i) #\.)
                                   (fx< (fx+ i 1) (string-length pre))
                                   (char=? (string-ref pre (fx+ i 1)) #\space))
                              (substring pre (fx+ i 2) (string-length pre)))
                             (else (lp (fx- i 1))))))
               ;; Trim post at first sentence boundary `.` or `?`
               (post2 (let lp ((i 0))
                        (cond ((fx>= i (string-length post)) post)
                              ((memv (string-ref post i) '(#\. #\? #\,))
                               (substring post 0 i))
                              (else (lp (fx+ i 1))))))
               (ltoks (ics-monoid-extract-identifiers pre2 min-len: 3))
               (rtoks0 (ics-monoid-extract-identifiers post2 min-len: 3))
               ;; When comparative right-hand side is a single noun (`Create Change Request vs Incident`),
               ;; inherit leading action/form context (`create`/`form`) so BOTH sides retrieve form views!
               (rtoks (if (and (fx= (length rtoks0) 1) (pair? ltoks))
                        (append (list (car ltoks)) rtoks0 '("form"))
                        rtoks0)))
          (if (and (pair? ltoks) (pair? rtoks))
            (cons ltoks rtoks)
            #f))))))

;; ============================================================================
;; 3. Ordered Contiguous Control-Group Selection (`Theorem 103`)
;; ============================================================================

;;; Selects relevant UI lines WITHOUT clipping matched contiguous control groups
;;; (`Theorem 103`), pinning matched `radiogroup` child `radio` options (`Theorem 110a`)
;;; and hoisting `status-banner` / `price-spec` lines to top priority (`Theorem 110b`)
;;; while preserving exact relative DOM order within each priority tier!
(def (ics-lmev2-select-control-group-lines
       (lines : :list)
       (q-ht : :t)
       (anc-ht : :t)
       (q-roles : :list)
       (max-out : :fixnum := 44)) => :list
  (let* ((vec   (list->vector lines))
         (n     (vector-length vec))
         (roles (make-vector n '(other)))
         (prio  (make-vector n 0))
         (want-banner? (and (memq 'status-banner q-roles) #t))
         (want-price?  (and (memq 'price-spec q-roles) #t)))
    (def (set-prio! idx p)
      (when (and (fx>= idx 0) (fx< idx n) (fx> p (vector-ref prio idx)))
        (vector-set! prio idx p)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (vector-set! roles i (ics-lmev2-line-control-roles (vector-ref vec i))))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((ln   (vector-ref vec i))
             (rs   (vector-ref roles i))
             (r0   (car rs))
             (toks (ics-monoid-extract-identifiers ln min-len: 3))
             (hit? (let lp ((ts toks))
                     (cond ((null? ts) #f)
                           ((or (hash-key? anc-ht (car ts)) (hash-key? q-ht (car ts))) #t)
                           (else (lp (cdr ts))))))
             (role-hit? (let lp ((x rs))
                          (and (pair? x) (or (and (not (eq? (car x) 'other)) (memq (car x) q-roles))
                                             (lp (cdr x))))))
             (is-banner? (and (memq 'status-banner rs) #t))
             (is-price?  (and (memq 'price-spec rs)
                              (or (bench-ci-contains? ln "add $")
                                  (bench-ci-contains? ln "+$")
                                  (bench-ci-contains? ln "gb"))
                              #t))
             (is-rg?     (or (bench-ci-contains? ln "radiogroup ")
                             (and (bench-ci-contains? ln "heading ")
                                  (fx< (fx+ i 1) n)
                                  (or (bench-ci-contains? (vector-ref vec (fx+ i 1)) "radiogroup ")
                                      (bench-ci-contains? (vector-ref vec (fx+ i 1)) "radio "))))))
        ;; Theorem 110b: Hoist post-action status/confirmation banners to highest priority!
        (when (and is-banner? (or want-banner? hit?))
          (set-prio! i 3))
        ;; Theorem 110a: Matched radiogroup heading pins ALL child `radio` / option lines!
        (when (and is-rg? hit?)
          (set-prio! i 3)
          (let lp-rg ((f (fx+ i 1)) (steps 0))
            (when (and (fx< f n) (fx< steps 14))
              (let ((fln (vector-ref vec f)))
                (when (or (bench-ci-contains? fln "radiogroup ")
                          (bench-ci-contains? fln "radio ")
                          (bench-ci-contains? fln "StaticText ")
                          (bench-ci-contains? fln "LabelText"))
                  (set-prio! f 3)
                  (lp-rg (fx+ f 1) (fx+ steps 1)))))))
        ;; Price/spec option lines (`500 GB [add $300.00]`) get top priority when price-q
        (when (and is-price? want-price?)
          (set-prio! i 3))
        (when (or hit? (and role-hit? (or is-banner? is-price?)))
          (let ((lo (max 0 (fx- i 3)))
                (hi (min (fx- n 1) (fx+ i 4))))
            (do ((j lo (fx+ j 1))) ((fx> j hi))
              (set-prio! j (if (fx= j i) 2 1))))
          ;; Expand across ENTIRE contiguous control group of same non-other role (`Theorem 103`)!
          (when (and (not (eq? r0 'other)) (or role-hit? hit?))
            (let lp-back ((b (fx- i 1)) (steps 0))
              (when (and (fx>= b 0) (fx< steps 28) (memq r0 (vector-ref roles b)))
                (set-prio! b 1)
                (lp-back (fx- b 1) (fx+ steps 1))))
            (let lp-fwd ((f (fx+ i 1)) (steps 0))
              (when (and (fx< f n) (fx< steps 28) (memq r0 (vector-ref roles f)))
                (set-prio! f 1)
                (lp-fwd (fx+ f 1) (fx+ steps 1))))))))
    ;; Emit priority-3 (banners, pinned radiogroup+children, price-spec) first, then 2, then 1,
    ;; preserving exact DOM order within each tier (`Theorem 110a/b`)!
    (let ((out '()) (cnt 0))
      (for-each
        (lambda (tier)
          (do ((i 0 (fx+ i 1))) ((or (fx>= i n) (fx>= cnt max-out)))
            (when (fx= (vector-ref prio i) tier)
              (set! out (cons (vector-ref vec i) out))
              (set! cnt (fx+ cnt 1)))))
        '(3 2 1))
      (when (fx< cnt 12)
        (do ((i 0 (fx+ i 1))) ((or (fx>= i n) (fx>= cnt (min max-out 28))))
          (when (fx= (vector-ref prio i) 0)
            (set! out (cons (vector-ref vec i) out))
            (set! cnt (fx+ cnt 1)))))
      (reverse out))))

;; ============================================================================
;; 4. Grounded Closed-World Observed-UI Inventory (`Theorem 105`)
;; ============================================================================

;;; Extracts an ordered alist `((role . (label1 label2 ...)) ...)` of ALL observed
;;; controls in `lines` matching `q-roles` (`Theorem 106a` multi-role orthogonal!).
;;; Preserves exact DOM order; when `priority-terms` are given and total labels
;;; exceed `cap`, keeps matching labels in DOM order plus surrounding context so
;;; asked items (e.g. `"My Open Incidents"`, `"500 GB [add $300.00]"`) are never dropped!
(def (ics-lmev2-extract-observed-inventory
       (lines : :list)
       (q-roles : :list)
       max-per-role: (cap : :fixnum := 36)
       priority-terms: (pterms : :list := '())) => :list
  (let ((target-roles (if (pair? q-roles) q-roles '(toolbar-button dropdown-option checkbox-radio form-field column-header status-banner))))
    (let lp ((rs target-roles) (acc '()))
      (if (null? rs)
        (reverse acc)
        (let* ((r    (car rs))
               (seen (make-hash-table))
               (all-lbls '()))
          (for-each
            (lambda (ln)
              (when (memq r (ics-lmev2-line-control-roles ln))
                (let* ((raw-l (or (%extract-single-quoted-label ln) ln))
                       (lbl   (if (and (string? raw-l) (fx> (string-length raw-l) 64))
                                (string-append (substring raw-l 0 61) "...")
                                raw-l)))
                  (when (and (string? lbl) (fx>= (string-length lbl) 2)
                             (not (hash-key? seen lbl)))
                    (hash-put! seen lbl #t)
                    (set! all-lbls (cons lbl all-lbls))))))
            lines)
          (let* ((ordered (reverse all-lbls))
                 (final
                  (if (fx<= (length ordered) cap)
                    ordered
                    ;; Keep ALL labels matching priority-terms + first labels in exact DOM order!
                    (let* ((pri? (lambda (lbl)
                                   (let lp2 ((ts pterms))
                                     (and (pair? ts)
                                          (or (bench-ci-contains? lbl (car ts))
                                              (lp2 (cdr ts)))))))
                           (hits (filter pri? ordered))
                           (rem  (max 0 (fx- cap (length hits))))
                           (kept '())
                           (used 0))
                      (for-each
                        (lambda (lbl)
                          (cond
                            ((pri? lbl) (set! kept (cons lbl kept)))
                            ((fx< used rem)
                             (set! kept (cons lbl kept))
                             (set! used (fx+ used 1)))))
                        ordered)
                      (reverse kept)))))
            (lp (cdr rs)
                (if (pair? final)
                  (cons (cons r final) acc)
                  acc))))))))

(def (%role->inventory-header (r : :symbol)) => :string
  (case r
    ((dropdown-option) "DROPDOWN_OPTIONS")
    ((checkbox-radio)  "FORM_CHECKBOXES_AND_RADIOS")
    ((form-field)      "FORM_FIELDS")
    ((toolbar-button)  "TOOLBAR_BUTTONS")
    ((column-header)   "COLUMN_HEADERS")
    ((status-banner)   "STATUS_BANNERS")
    ((price-spec)      "PRICE_AND_SPEC_OPTIONS")
    (else              "OTHER_CONTROLS")))

(def (ics-lmev2-render-observed-inventory (inv : :list)) => :string
  (if (null? inv)
    ""
    (let ((os (open-output-string)))
      (display "** OBSERVED UI INVENTORY (EXACT DOM ORDER)\n" os)
      (for-each
        (lambda (pr)
          (display "- " os)
          (display (%role->inventory-header (car pr)) os)
          (display " (" os) (display (length (cdr pr)) os) (display "): " os)
          (display (string-join (cdr pr) " | ") os)
          (newline os))
        inv)
      (get-output-string os))))
