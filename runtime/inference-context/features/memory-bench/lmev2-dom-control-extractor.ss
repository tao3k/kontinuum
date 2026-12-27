;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-dom-control-extractor
;;;
;;; Zero-Hardcoding, Multilingual Structural W3C-ARIA AXTree Compactor,
;;; Pre-Strip Bid Resolver, Ordered Contiguous Control-Group Selector, and
;;; Closed-World Observed-UI Inventory Projector (`Theorems 103, 105, 109, 124, 126`).
;;;
;;; Architectural Purity:
;;;   - ZERO natural-language keyword/phrase tables (no English/domain/site/widget
;;;     heuristics whatsoever!), ZERO stopwords, ZERO regex, ZERO oracle peeking.
;;;   - Classifies DOM lines strictly by standard W3C ARIA structural role prefixes
;;;     (`button`, `checkbox`, `radio`, `combobox`, `option`, `textbox`, `columnheader`,
;;;     `alert`, `status`, etc.) — invariant across ALL sites and human languages!
;;;   - Delegates multilingual token extraction directly to Core Reasoning
;;;     `epistemic-multilingual-structural-atoms`.

(import (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms)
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
;; 1. Pure Structural W3C-ARIA AXTree Sanitizer & Compactor (`Theorem 103`)
;; ============================================================================

(def (%first-token-lower (ln : :string)) => :string
  (let ((n (string-length ln)))
    (let lp ((i 0))
      (if (or (fx>= i n)
              (let ((c (string-ref ln i)))
                (or (char=? c #\space) (char=? c #\,) (char=? c #\') (char=? c #\tab))))
        (string-downcase (substring ln 0 i))
        (lp (fx+ i 1))))))

(def (%is-empty-structural-line? (ln : :string)) => :boolean
  (let ((n (string-length ln)))
    (or (fx< n 3)
        (string-ci=? ln "StaticText ''")
        (string-ci=? ln "status ''"))))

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
;; 2. Pre-Strip Action-Bid -> Structural ARIA Target Resolver (`Theorem 109`)
;; ============================================================================

(def (%extract-role-and-label (body : :string)) => :string
  (let* ((clean (%sanitize-axtree-line body))
         (n     (string-length clean))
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
                  (let chk-sol ((p (fx- i 1)))
                    (cond ((fx< p 0) #t)
                          ((char=? (string-ref ax p) #\newline) #t)
                          ((or (char=? (string-ref ax p) #\space)
                               (char=? (string-ref ax p) #\tab))
                           (chk-sol (fx- p 1)))
                          (else #f))))
             (let find-eol ((e (fx+ i nl)))
               (if (or (fx>= e n) (char=? (string-ref ax e) #\newline))
                 (let ((rest (string-trim (substring ax (fx+ i nl) e))))
                   (if (fx> (string-length rest) 0)
                     (%extract-role-and-label rest)
                     #f))
                 (find-eol (fx+ e 1)))))
            (else (lp (fx+ i 1)))))))))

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

(def (ics-lmev2-resolve-action-with-bid-maps (act : :string) prev-bmap cur-bmap) => :string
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
             ((#\s) (or (and (fx= len 10) (char-ci=? (string-ref s (fx+ st 1)) #\t) (char-ci=? (string-ref s (fx+ st 6)) #\t))
                        (and (fx= len 6)  (char-ci=? (string-ref s (fx+ st 1)) #\t) (char-ci=? (string-ref s (fx+ st 5)) #\s))
                        (and (fx= len 9)  (char-ci=? (string-ref s (fx+ st 1)) #\e))
                        (and (fx= len 10) (char-ci=? (string-ref s (fx+ st 1)) #\p))))
             ((#\b) (and (fx= len 6)  (char-ci=? (string-ref s (fx+ st 1)) #\u)))
             ((#\l) (or (and (fx= len 4)  (char-ci=? (string-ref s (fx+ st 1)) #\i))
                        (and (fx= len 5)  (char-ci=? (string-ref s (fx+ st 1)) #\a))
                        (and (fx= len 7)  (char-ci=? (string-ref s (fx+ st 1)) #\i))))
             ((#\h) (and (fx= len 7)  (char-ci=? (string-ref s (fx+ st 1)) #\e)))
             ((#\t) (or (and (fx= len 3)  (char-ci=? (string-ref s (fx+ st 1)) #\a))
                        (and (fx= len 7)  (char-ci=? (string-ref s (fx+ st 1)) #\e))
                        (and (fx= len 8)  (char-ci=? (string-ref s (fx+ st 1)) #\e))))
             ((#\c) (or (and (fx= len 4)  (char-ci=? (string-ref s (fx+ st 1)) #\e))
                        (and (fx= len 8)  (char-ci=? (string-ref s (fx+ st 1)) #\o))
                        (and (fx= len 8)  (char-ci=? (string-ref s (fx+ st 1)) #\h))
                        (and (fx= len 12) (char-ci=? (string-ref s (fx+ st 1)) #\o))))
             ((#\o) (and (fx= len 6)  (char-ci=? (string-ref s (fx+ st 1)) #\p)))
             ((#\r) (or (and (fx= len 5)  (char-ci=? (string-ref s (fx+ st 1)) #\a))
                        (and (fx= len 10) (char-ci=? (string-ref s (fx+ st 1)) #\a))
                        (and (fx= len 11) (char-ci=? (string-ref s (fx+ st 1)) #\o))))
             ((#\m) (and (fx>= len 8) (char-ci=? (string-ref s (fx+ st 1)) #\e) (char-ci=? (string-ref s (fx+ st 4)) #\i)))
             ((#\g) (and (fx= len 8)  (char-ci=? (string-ref s (fx+ st 1)) #\r)))
             ((#\a) (and (fx>= len 5) (char-ci=? (string-ref s (fx+ st 1)) #\l)))
             ((#\d) (and (fx= len 6)  (char-ci=? (string-ref s (fx+ st 1)) #\i)))
             (else #f))))))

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
                   (s0  (let skip-ws ((i pos))
                          (if (and (fx< i eol)
                                   (let ((c (string-ref ax i))) (or (char=? c #\space) (char=? c #\tab))))
                            (skip-ws (fx+ i 1)) i)))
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
                   (r-end (let scan-r ((i s1))
                            (if (or (fx>= i eol)
                                    (let ((c (string-ref ax i)))
                                      (or (char=? c #\space) (char=? c #\,) (char=? c #\') (char=? c #\tab))))
                              i (scan-r (fx+ i 1))))))
              (when (and (fx>= (fx- eol s1) 3)
                         (%ui-role-slice-admitted? ax s1 r-end))
                (let ((ln (%sanitize-axtree-line (substring ax s1 eol))))
                  (when (not (%is-empty-structural-line? ln))
                    (let* ((is-st?  (and (fx>= (string-length ln) 11)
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
;; 3. Pure W3C-ARIA Structural Role Classification (ZERO NL Hardcoding!)
;; ============================================================================

;;; Classifies a DOM line strictly by its W3C ARIA structural role prefix
;;; (zero natural-language words, zero currency/hardware/site assumptions!).
(def (ics-lmev2-line-control-roles (ln : :string)) => :list
  (let ((tok (%first-token-lower ln)))
    (cond
      ((or (string=? tok "option") (string=? tok "listbox")
           (string=? tok "menuitem") (string=? tok "menuitemcheckbox")
           (string=? tok "menuitemradio"))
       '(dropdown-option))
      ((string=? tok "combobox")
       '(dropdown-option form-field))
      ((or (string=? tok "checkbox") (string=? tok "radio") (string=? tok "radiogroup"))
       '(checkbox-radio))
      ((or (string=? tok "textbox") (string=? tok "textarea") (string=? tok "label")
           (string=? tok "spinbutton") (string=? tok "searchbox"))
       '(form-field))
      ((string=? tok "columnheader")
       '(column-header))
      ((string=? tok "button")
       '(toolbar-button))
      ((or (string=? tok "alert") (string=? tok "alertdialog")
           (string=? tok "status") (string=? tok "dialog"))
       '(status-banner))
      (else '(other)))))

(def (ics-lmev2-line-control-role (ln : :string)) => :symbol
  (car (ics-lmev2-line-control-roles ln)))

;;; Zero-Hardcoding Policy (`Theorem 126`):
;;; Never guess query intent via hardcoded English keyword lists — let the LLM
;;; reason directly over the complete structured ARIA inventory & state diffs!
(def (ics-lmev2-detect-query-roles (_question : :string)) => :list '())
(def (ics-lmev2-detect-procedure-query? (_question : :string)) => :boolean #f)
(def (ics-lmev2-detect-gotcha-query? (_question : :string)) => :boolean #f)
(def (ics-lmev2-split-comparative-query (_question : :string)) #f)

;; ============================================================================
;; 4. Ordered Contiguous Control-Group Selection & Observed-UI Inventory
;; ============================================================================

;;; Selects relevant UI lines via multilingual structural atom matching while
;;; preserving entire contiguous W3C-ARIA control groups (`Theorem 103`) and
;;; hoisting W3C-ARIA `alert`/`status`/`dialog` banners & matched `radiogroup`
;;; option trees in exact relative DOM order — ZERO language/domain hardcoding!
(def (ics-lmev2-select-control-group-lines
       (lines : :list)
       (q-ht : :t)
       (anc-ht : :t)
       (_q-roles : :list)
       (max-out : :fixnum := 44)) => :list
  (let* ((vec   (list->vector lines))
         (n     (vector-length vec))
         (roles (make-vector n '(other)))
         (prio  (make-vector n 0)))
    (def (set-prio! idx p)
      (when (and (fx>= idx 0) (fx< idx n) (fx> p (vector-ref prio idx)))
        (vector-set! prio idx p)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (vector-set! roles i (ics-lmev2-line-control-roles (vector-ref vec i))))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let* ((ln   (vector-ref vec i))
             (rs   (vector-ref roles i))
             (r0   (car rs))
             (toks (epistemic-extract-multilingual-atoms ln min-len: 3))
             (hit? (let lp ((ts toks))
                     (cond ((null? ts) #f)
                           ((or (hash-key? anc-ht (car ts)) (hash-key? q-ht (car ts))) #t)
                           (else (lp (cdr ts))))))
             (is-banner? (and (memq 'status-banner rs) #t))
             (is-rg?     (string=? (%first-token-lower ln) "radiogroup")))
        (when (and is-banner? hit?)
          (set-prio! i 3))
        (when (and is-rg? hit?)
          (set-prio! i 3)
          (let lp-rg ((f (fx+ i 1)) (steps 0))
            (when (and (fx< f n) (fx< steps 14))
              (let ((ftok (%first-token-lower (vector-ref vec f))))
                (when (or (string=? ftok "radio") (string=? ftok "radiogroup")
                          (string=? ftok "statictext") (string=? ftok "label"))
                  (set-prio! f 3)
                  (lp-rg (fx+ f 1) (fx+ steps 1)))))))
        (when hit?
          (let ((lo (max 0 (fx- i 3)))
                (hi (min (fx- n 1) (fx+ i 4))))
            (do ((j lo (fx+ j 1))) ((fx> j hi))
              (set-prio! j (if (fx= j i) 2 1))))
          (when (not (eq? r0 'other))
            (let lp-back ((b (fx- i 1)) (steps 0))
              (when (and (fx>= b 0) (fx< steps 24) (memq r0 (vector-ref roles b)))
                (set-prio! b 1)
                (lp-back (fx- b 1) (fx+ steps 1))))
            (let lp-fwd ((f (fx+ i 1)) (steps 0))
              (when (and (fx< f n) (fx< steps 24) (memq r0 (vector-ref roles f)))
                (set-prio! f 1)
                (lp-fwd (fx+ f 1) (fx+ steps 1))))))))
    (let ((out '()) (cnt 0))
      (for-each
        (lambda (tier)
          (do ((i 0 (fx+ i 1))) ((or (fx>= i n) (fx>= cnt max-out)))
            (when (fx= (vector-ref prio i) tier)
              (set! out (cons (vector-ref vec i) out))
              (set! cnt (fx+ cnt 1)))))
        '(3 2 1))
      (when (fx< cnt 10)
        (do ((i 0 (fx+ i 1))) ((or (fx>= i n) (fx>= cnt (min max-out 20))))
          (when (fx= (vector-ref prio i) 0)
            (set! out (cons (vector-ref vec i) out))
            (set! cnt (fx+ cnt 1)))))
      (reverse out))))

(def (ics-lmev2-extract-observed-inventory
       (lines : :list)
       (q-roles : :list)
       max-per-role: (cap : :fixnum := 24)
       priority-terms: (pterms : :list := '())) => :list
  (let ((target-roles (if (pair? q-roles)
                        q-roles
                        '(dropdown-option checkbox-radio form-field column-header toolbar-button status-banner))))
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
    ((checkbox-radio)  "CHECKBOXES_AND_RADIOS")
    ((form-field)      "FORM_FIELDS")
    ((toolbar-button)  "BUTTONS")
    ((column-header)   "COLUMN_HEADERS")
    ((status-banner)   "STATUS_BANNERS")
    (else              "CONTROLS")))

;;; Renders structured observed inventory cleanly as plain lines (NO Org-heading `display`!).
(def (ics-lmev2-render-observed-inventory (inv : :list)) => :string
  (if (null? inv)
    ""
    (string-append
      "OBSERVED_UI_INVENTORY (EXACT DOM ORDER):\n"
      (string-join
        (map (lambda (pr)
               (string-append "- " (%role->inventory-header (car pr))
                              " (" (number->string (length (cdr pr))) "): "
                              (string-join (cdr pr) " | ")))
             inv)
        "\n")
      "\n")))
