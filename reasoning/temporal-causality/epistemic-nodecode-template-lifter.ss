;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-nodecode-template-lifter
;;;
;;; Engineering Rules (`ND-1a`, `ND-1b`, `ND-1e`):
;;;   - Native ORG `:PROPERTIES:` Drawer + Body Clause Defeat-Fenced Fact Extraction
;;;   - Query-Lexical Relevance Ranking & Mention-Order Alignment
;;;   - Online Relational Quotient Anti-Unification (`ParametricStyleLifter.`)
;;;     storing ZERO corpus values (strictly finite structural enum tags only!)
;;;   - Prefix-Shared Topological `Cold-FPV` Linear/Tree Plan Builder (`B <= 64`)
;;;   - Maxwell's Demon Anti-Tax ROI Miss-Streak Circuit Breaker
;;;
;;; Strictly pure Reasoning Tier-3 SSOT: ZERO `runtime/*`, ZERO `models/*`,
;;; ZERO I/O, ZERO C/FFI, ZERO prompt injection, ZERO hardcoded model/domain tables.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/lease/full-line-nodecode-closure
        :tao3k/kontinuum/std/lease/granular-list-fold-and-cold-subslice
        :tao3k/kontinuum/std/lease/tight-causality-cold-convergence
        (only-in :tao3k/kontinuum/std/lease/single-authority-corouting-and-mcone-bulk-prefill
                 +nd9-default-prior-weight+ nd9-prior-confirm-displace?))

(export (struct-out nd-grounded-clause) (struct-out nd-style-template) (struct-out nd-style-lifter)
        nd-extract-grounded-clauses nd-rank-clauses-for-query create-nd-style-lifter
        nd-style-lifter-reset-epoch! nd-style-lifter-observe-turn! nd-style-lifter-record-cold-outcome!
        nd-style-lifter-synthesize-candidates nd-build-cold-fpv-plan! nd-style-lifter-stats
        ParametricStyleLifter.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd-stop-words+
  '("the" "and" "for" "are" "was" "were" "what" "which" "who" "how" "when" "where"
    "report" "state" "exact" "only" "concisely" "please" "give" "list" "show"
    "tell" "from" "with" "this" "that" "these" "those" "about" "into" "values"
    "value" "status" "of" "in" "on" "to" "by" "at" "is" "be" "as" "or" "an"))

(def +nd-internal-org-props+
  '("ID" "AFTER" "BEFORE" "VALID_FROM" "VALID_TO" "EMUU_STRATUM" "TENANT_DOMAIN"
    "SUPERSEDES" "SUPPORTS" "BRANCH" "MODE" "CUSTOM_ID"))

(defstruct nd-grounded-clause
  ((key-phrase : :string) (short-key : :string) (val-phrase : :string) (is-prop? : :boolean) (query-key : :string))
  transparent: #t final: #t)

;; Strict `ND-1b` Zero-Value-Leakage Template: ONLY finite structural enum tags!
(defstruct nd-style-template
  ((model-fp : :integer) (tenant-id : :integer) (thinking? : :boolean) (arity : :fixnum)
   (prop-mode? : :boolean) (carries-raw-values? : :boolean)
   (casing-mode : :symbol) (key-style : :symbol) (kv-sep-kind : :symbol)
   (clause-sep-kind : :symbol) (clause2-casing : :symbol) (terminator-kind : :symbol))
  transparent: #t final: #t)

(defstruct nd-style-lifter
  ((model-fp : :integer) (tenant-id : :integer) (live-epoch : :fixnum) (templates-ht : :t) (hyst-ht : :t)
   (miss-streak : :fixnum) (lifted-count : :fixnum) (cold-proposals : :fixnum)
   (cold-hits : :fixnum) (cold-misses : :fixnum) (breaker-skips : :fixnum) (ungrounded-skips : :fixnum))
  transparent: #t final: #t)

(def (create-nd-style-lifter (model-fp : :integer := 0)
                             (tenant-id : :integer := 0)
                             (live-epoch : :fixnum := 1)) => nd-style-lifter
  (make-nd-style-lifter model-fp tenant-id live-epoch (make-hash-table) (make-hash-table) 0 0 0 0 0 0 0))

(def (nd-style-lifter-reset-epoch! (l : nd-style-lifter) (new-epoch : :fixnum)) => :void
  (set! (nd-style-lifter-live-epoch l) new-epoch)
  (set! (nd-style-lifter-miss-streak l) 0)
  (void))

;; ============================================================================
;; 1. Pure String & Lexical Helpers (Zero I/O, Zero Regex)
;; ============================================================================

(def (%ws? (c : :char)) => :boolean
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return)))

(def (%word-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-)))

(def (%trim (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0)) (if (and (fx< i n) (%ws? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n)) (if (and (fx> j lo) (%ws? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (if (fx<= hi lo) "" (substring s lo hi))))

(def (%strip-punct (s : :string)) => :string
  (let* ((t (%trim s)) (n (string-length t)))
    (let lp ((j n))
      (if (and (fx> j 0)
               (let ((c (string-ref t (fx- j 1))))
                 (or (char=? c #\.) (char=? c #\,) (char=? c #\;) (char=? c #\:))))
        (lp (fx- j 1))
        (if (fx= j n) t (substring t 0 j))))))

(def (%downcase (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%upcase-first (s : :string)) => :string
  (let ((n (string-length s)))
    (if (fx= n 0) ""
      (let ((c0 (string-ref s 0)))
        (if (char-lower-case? c0)
          (string-append (string (char-upcase c0)) (substring s 1 n))
          s)))))

(def (%sentence-case (s : :string)) => :string
  (let ((n (string-length s)))
    (if (fx= n 0) ""
      (let ((out (make-string n)))
        (string-set! out 0 (char-upcase (string-ref s 0)))
        (do ((i 1 (fx+ i 1))) ((fx>= i n) out)
          (string-set! out i (char-downcase (string-ref s i))))))))

(def (%title-case (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (let lp ((i 0) (new-w? #t))
      (if (fx>= i n) out
        (let ((c (string-ref s i)))
          (cond
            ((or (%ws? c) (char=? c #\/) (char=? c #\-))
             (string-set! out i c) (lp (fx+ i 1) #t))
            (new-w?
             (string-set! out i (char-upcase c)) (lp (fx+ i 1) #f))
            (else
             (string-set! out i (char-downcase c)) (lp (fx+ i 1) #f))))))))

(def (%find-sub (s : :string) (sub : :string) (start : :fixnum))
  (let ((n (string-length s)) (m (string-length sub)))
    (and (fx> m 0) (fx<= (fx+ start m) n)
         (let lp ((i start))
           (cond ((fx> (fx+ i m) n) #f)
                 ((let eq ((k 0))
                    (or (fx>= k m)
                        (and (char=? (string-ref s (fx+ i k)) (string-ref sub k)) (eq (fx+ k 1))))) i)
                 (else (lp (fx+ i 1))))))))

(def (%find-sub-ci (s : :string) (sub : :string) (start : :fixnum))
  (%find-sub (%downcase s) (%downcase sub) start))

(def (%find-last-sub (s : :string) (sub : :string))
  (let lp ((pos 0) (hit #f))
    (let ((p (%find-sub s sub pos))) (if p (lp (fx+ p 1) p) hit))))

(def (%split-lines (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (st 0) (acc '()))
      (cond ((fx>= i n) (reverse (cons (substring s st n) acc)))
            ((char=? (string-ref s i) #\newline)
             (lp (fx+ i 1) (fx+ i 1) (cons (substring s st i) acc)))
            (else (lp (fx+ i 1) st acc))))))

(def (%split-delim (s : :string) (delim : :string)) => :list
  (let ((dl (string-length delim)) (n (string-length s)))
    (let lp ((st 0) (acc '()))
      (let ((p (%find-sub s delim st)))
        (if (not p) (reverse (cons (substring s st n) acc))
          (lp (fx+ p dl) (cons (substring s st p) acc)))))))

(def (%tail-two-words (s : :string)) => :string
  (let* ((t (%strip-punct s)) (n (string-length t)))
    (let lp ((i (fx- n 1)) (sp 0))
      (cond ((fx< i 0) t)
            ((%ws? (string-ref t i))
             (if (fx>= sp 1) (substring t (fx+ i 1) n) (lp (fx- i 1) (fx+ sp 1))))
            (else (lp (fx- i 1) sp))))))

(def (%tokenize-words-ci (s : :string)) => :list
  (let* ((ls (%downcase s)) (n (string-length ls)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n)
        (reverse acc)
        (if (not (%word-char? (string-ref ls i)))
          (lp (fx+ i 1) acc)
          (let end ((j (fx+ i 1)))
            (if (and (fx< j n) (%word-char? (string-ref ls j)))
              (end (fx+ j 1))
              (let ((w (substring ls i j)))
                (lp j (if (and (fx>= (string-length w) 2) (not (member w +nd-stop-words+)))
                        (cons (cons w i) acc)
                        acc))))))))))

;; ============================================================================
;; 2. Native ORG `:PROPERTIES:` + Body Clause Extraction (`ND-1a`/`ND-1b`)
;; ============================================================================

(def (%strip-lead-bullet (s : :string)) => :string
  (let ((t (%trim s)))
    (cond
      ((and (fx>= (string-length t) 2)
            (or (char=? (string-ref t 0) #\-) (char=? (string-ref t 0) #\*))
            (char=? (string-ref t 1) #\space))
       (%trim (substring t 2 (string-length t))))
      (else t))))

(def (%strip-lead-article (s : :string)) => :string
  (let ((t (%trim s)))
    (let ((lt (%downcase t)))
      (cond
        ((and (fx> (string-length t) 4) (string=? (substring lt 0 4) "the "))
         (%trim (substring t 4 (string-length t))))
        ((and (fx> (string-length t) 2) (string=? (substring lt 0 2) "a "))
         (%trim (substring t 2 (string-length t))))
        (else t)))))

(def (%parse-body-clause (raw : :string))
  (let* ((clean (%strip-punct (%strip-lead-bullet raw)))
         (cops  '(" is " " are " " was " " were " " = " ": ")))
    (let lp ((cs cops))
      (if (null? cs)
        #f
        (let* ((cop (car cs))
               (pos (%find-sub clean cop 0)))
          (if (not pos)
            (lp (cdr cs))
            (let* ((raw-lhs (%trim (substring clean 0 pos)))
                   (rhs     (%strip-punct (substring clean (fx+ pos (string-length cop))
                                                     (string-length clean))))
                   ;; If we matched a verbal copula (`is/are/was/were/=`) after `"Header: "`, trim header!
                   (lhs0    (if (not (string=? cop ": "))
                              (let ((cp (%find-last-sub raw-lhs ": ")))
                                (if cp (%trim (substring raw-lhs (fx+ cp 2) (string-length raw-lhs))) raw-lhs))
                              raw-lhs))
                   (lhs     (%strip-lead-article lhs0)))
              (if (and (fx> (string-length lhs) 0)
                       (fx<= (string-length lhs) 64)
                       (fx> (string-length rhs) 0)
                       (fx<= (string-length rhs) 48))
                (make-nd-grounded-clause lhs (%tail-two-words lhs) rhs #f lhs)
                #f))))))))

;; Extract defeat-fenced, tenant-fenced grounded clauses from focal section specs:
;; each spec is `(vector tenant-id focal? defeated? shadowed? raw-text)`.
(def (nd-extract-grounded-clauses
       (active-tenant-id : :integer)
       (focal-specs : :list)) => :list
  (let ((out '()))
    (for-each
      (lambda (sp)
        (let ((v (:- sp :vector)))
          (when (nd-fact-clause-admissible?
                  active-tenant-id
                  (:- (vector-ref v 0) :integer)
                  (:- (vector-ref v 1) :boolean)
                  (:- (vector-ref v 2) :boolean)
                  (:- (vector-ref v 3) :boolean))
            (let ((lines (%split-lines (:- (vector-ref v 4) :string)))
                  (in-props? #f))
              (for-each
                (lambda (ln)
                  (let ((t (%trim ln)))
                    (cond
                      ((fx= (string-length t) 0) (void))
                      ((string-ci=? t ":PROPERTIES:") (set! in-props? #t))
                      ((string-ci=? t ":END:")        (set! in-props? #f))
                      (in-props?
                       (when (and (fx> (string-length t) 3) (char=? (string-ref t 0) #\:))
                         (let ((c2 (%find-sub t ":" 1)))
                           (when (and c2 (fx> c2 1))
                             (let ((k (%trim (substring t 1 c2)))
                                   (val (%trim (substring t (fx+ c2 1) (string-length t)))))
                               (when (and (fx> (string-length k) 0) (fx> (string-length val) 0))
                                 (set! out
                                   (cons (make-nd-grounded-clause k k val #t k)
                                         out))))))))
                      ((or (char=? (string-ref t 0) #\*) (char=? (string-ref t 0) #\#))
                       (void))
                      (else
                       (for-each
                         (lambda (p0)
                           (for-each
                             (lambda (p1)
                               (for-each
                                 (lambda (p2)
                                   (for-each
                                     (lambda (p3)
                                       (for-each
                                         (lambda (p4)
                                           (let ((cl (%parse-body-clause p4)))
                                             (when cl (set! out (cons cl out)))))
                                         (%split-delim p3 ", ")))
                                     (%split-delim p2 " and ")))
                                 (%split-delim p1 ", and ")))
                             (%split-delim p0 "; ")))
                         (%split-delim t ". "))))))
                lines)))))
      focal-specs)
    (reverse out)))

;; ============================================================================
;; 3. Query-Lexical Relevance Ranking & Query Mention-Order Alignment
;; ============================================================================

(def (%insert-sorted-scored (item : :pair) (xs : :list)) => :list
  ;; item = `(list score first-pos clause)` -> sort by score desc, first-pos asc
  (if (null? xs)
    (list item)
    (let ((h (car xs)))
      (if (or (fx> (car item) (car h))
              (and (fx= (car item) (car h)) (fx<= (cadr item) (cadr h))))
        (cons item xs)
        (cons h (%insert-sorted-scored item (cdr xs)))))))

(def (%insert-sorted-pos (item : :pair) (xs : :list)) => :list
  ;; sort by query mention offset ascending
  (if (null? xs)
    (list item)
    (let ((h (car xs)))
      (if (fx<= (cadr item) (cadr h))
        (cons item xs)
        (cons h (%insert-sorted-pos item (cdr xs)))))))

(def (%word-count (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0) (in-w? #f) (c 0))
      (if (fx>= i n) c
        (if (%ws? (string-ref s i))
          (lp (fx+ i 1) #f c)
          (lp (fx+ i 1) #t (if in-w? c (fx+ c 1))))))))

(def (%ends-with-word-suffix? (whole : :string) (suf : :string)) => :boolean
  (let ((nw (string-length whole)) (ns (string-length suf)))
    (and (fx> ns 0) (fx> nw (fx+ ns 1))
         (char=? (string-ref whole (fx- nw (fx+ ns 1))) #\space)
         (string=? (substring whole (fx- nw ns) nw) suf))))

(def (%query-subject-spans (query-text : :string)) => :list
  (let* ((clean (%strip-punct (%downcase query-text)))
         (parts (let lp ((xs (%split-delim clean " and ")) (acc '()))
                  (if (null? xs) (reverse acc)
                    (lp (cdr xs) (append (reverse (%split-delim (car xs) ", ")) acc))))))
    (let norm ((ps parts) (acc '()))
      (if (null? ps) (reverse acc)
        (let* ((ws (let sp ((s (%trim (car ps))) (i 0) (st 0) (a '()))
                     (cond ((fx>= i (string-length s))
                            (reverse (if (fx> i st) (cons (substring s st i) a) a)))
                           ((%ws? (string-ref s i))
                            (sp s (fx+ i 1) (fx+ i 1) (if (fx> i st) (cons (substring s st i) a) a)))
                           (else (sp s (fx+ i 1) st a)))))
               (t1 (let drop-l ((r ws))
                     (if (and (pair? r) (member (car r) +nd-stop-words+)) (drop-l (cdr r)) r)))
               (t2 (reverse (let drop-r ((r (reverse t1)))
                              (if (and (pair? r) (member (car r) +nd-stop-words+)) (drop-r (cdr r)) r))))
               (ph (if (null? t2) ""
                     (let j ((r (cdr t2)) (a (:- (car t2) :string)))
                       (if (null? r) a (j (cdr r) (string-append a " " (:- (car r) :string))))))))
          (norm (cdr ps) (if (fx> (string-length ph) 0) (cons ph acc) acc)))))))

(def (%align-clause-query-key (c : nd-grounded-clause) (qspans : :list)) => nd-grounded-clause
  (if (nd-grounded-clause-is-prop? c)
    c
    (let* ((kp (nd-grounded-clause-key-phrase c))
           (kl (%downcase kp))
           (kw (%word-count kl))
           (best
             (let lp ((xs qspans))
               (if (null? xs) kp
                 (let ((ql (:- (car xs) :string)))
                   (cond
                     ((string=? ql kl) kp)
                     ((and (%ends-with-word-suffix? ql kl) (fx= (%word-count ql) (fx+ kw 1))) ql)
                     ((and (%ends-with-word-suffix? kl ql) (fx>= (string-length ql) 4)) ql)
                     ((nd7-elide-non-adjacent-topic-prefix #f kl ql) => (lambda (el) el))
                     (else (lp (cdr xs)))))))))
      (if (string=? best kp) c
        (make-nd-grounded-clause kp (nd-grounded-clause-short-key c)
                                 (nd-grounded-clause-val-phrase c) #f best)))))

(def (nd-rank-clauses-for-query (clauses : :list) (query-text : :string) (max-k : :fixnum := 3)) => :list
  (let* ((qwords (%tokenize-words-ci query-text))
         (qspans (%query-subject-spans query-text))
         (qlow   (%downcase query-text))
         (scored '())
         (body-fallback '()))
    (for-each
      (lambda (cl)
        (let* ((c    (:- cl nd-grounded-clause))
               (kl   (%downcase (nd-grounded-clause-key-phrase c)))
               (vl   (%downcase (nd-grounded-clause-val-phrase c)))
               (prp? (nd-grounded-clause-is-prop? c))
               (exact-prop? (and prp? (%find-sub qlow kl 0) #t)))
          (unless prp? (set! body-fallback (cons c body-fallback)))
          (when (or (not prp?)
                    exact-prop?
                    (not (member (string-upcase (nd-grounded-clause-key-phrase c)) +nd-internal-org-props+)))
            (let lp ((ws qwords) (sc (if exact-prop? 6 0)) (fpos (if exact-prop? (:- (%find-sub qlow kl 0) :fixnum) 999999)))
              (if (null? ws)
                (when (fx> sc 0)
                  (set! scored (%insert-sorted-scored (list sc fpos c) scored)))
                (let* ((w   (:- (caar ws) :string))
                       (wp  (:- (cdar ws) :fixnum))
                       (ink (%find-sub kl w 0))
                       (inv (and (not ink) (%find-sub vl w 0))))
                  (cond
                    (ink (lp (cdr ws) (fx+ sc 2) (fxmin fpos wp)))
                    (inv (lp (cdr ws) (fx+ sc 1) (fxmin fpos wp)))
                    (else (lp (cdr ws) sc fpos)))))))))
      clauses)
    (if (null? scored)
      ;; Fallback: preserve first `max-k` non-property body clauses in document order
      (let take ((xs (reverse body-fallback)) (k 0) (acc '()))
        (if (or (null? xs) (fx>= k max-k)) (reverse acc)
          (take (cdr xs) (fx+ k 1) (cons (car xs) acc))))
      ;; If exact `:PROPERTIES:` matched the query, keep matched props; else keep top scoring clauses!
      (let* ((has-prop-hit? (let chk ((xs scored))
                              (and (pair? xs)
                                   (or (and (nd-grounded-clause-is-prop? (:- (caddar xs) nd-grounded-clause))
                                            (fx>= (caar xs) 6))
                                       (chk (cdr xs))))))
             (top-sc (caar scored))
             (min-sc (if has-prop-hit? 6 (fxmax 2 (fxquotient top-sc 2))))
             (kept
               (let lp ((xs scored) (seen '()) (acc '()) (cnt 0))
                 (if (or (null? xs) (fx>= cnt max-k))
                   acc
                   (let* ((it (car xs))
                          (sc (car it))
                          (c  (:- (caddr it) nd-grounded-clause))
                          (dk (string-append (nd-grounded-clause-key-phrase c) "|" (nd-grounded-clause-val-phrase c))))
                     (cond
                       ((fx< sc min-sc) (lp (cdr xs) seen acc cnt))
                       ((and has-prop-hit? (not (nd-grounded-clause-is-prop? c))) (lp (cdr xs) seen acc cnt))
                       ((member dk seen) (lp (cdr xs) seen acc cnt))
                       (else (lp (cdr xs) (cons dk seen) (%insert-sorted-pos it acc) (fx+ cnt 1)))))))))
        (map (lambda (it) (%align-clause-query-key (:- (caddr it) nd-grounded-clause) qspans)) kept)))))

;; ============================================================================
;; 4. Online Relational Quotient Anti-Unification (`ND-1b`: Zero Raw Values!)
;; ============================================================================

(def (%infer-casing-mode (s : :string)) => :symbol
  (let ((n (string-length s)))
    (if (fx= n 0)
      'sentence
      (let lp ((i 0) (new-w? #t) (w-cnt 0) (cap-w 0) (all-up? #t) (all-lo? #t))
        (if (fx>= i n)
          (cond
            ((and all-up? (fx> n 1)) 'verbatim)
            (all-lo? 'lower)
            ((and (fx>= w-cnt 2) (fx= cap-w w-cnt)) 'title)
            (else 'sentence))
          (let ((c (string-ref s i)))
            (cond
              ((or (%ws? c) (char=? c #\/) (char=? c #\-))
               (lp (fx+ i 1) #t w-cnt cap-w all-up? all-lo?))
              ((char-alphabetic? c)
               (let ((up? (char-upper-case? c)))
                 (lp (fx+ i 1) #f
                     (if new-w? (fx+ w-cnt 1) w-cnt)
                     (if (and new-w? up?) (fx+ cap-w 1) cap-w)
                     (and all-up? up?)
                     (and all-lo? (not up?)))))
              (else
               (lp (fx+ i 1) #f w-cnt cap-w all-up? all-lo?)))))))))

(def (%classify-kv-sep (s : :string)) => :symbol
  (cond
    ((%find-sub s ":" 0)  'colon-space)
    ((%find-sub s "=" 0)  'eq-space)
    ((%find-sub-ci s "is" 0) 'is-space)
    (else 'colon-space)))

(def (%classify-clause-sep (s : :string)) => :symbol
  (cond
    ((%find-sub s "\n" 0) 'newline)
    ((%find-sub s ";" 0)  'semi-space)
    ((%find-sub s "," 0)  'comma-space)
    ((%find-sub s "." 0)  'period-space)
    ((%find-sub-ci s "and" 0) 'and-space)
    (else 'semi-space)))

(def (%render-key (k : :string) (casing : :symbol)) => :string
  (case casing
    ((title)    (%title-case k))
    ((sentence) (%sentence-case k))
    ((lower)    (%downcase k))
    (else       k)))

(def (%render-sep (kind : :symbol)) => :string
  (case kind
    ((colon-space) ": ")
    ((is-space)    " is ")
    ((eq-space)    " = ")
    ((comma-space) ", ")
    ((semi-space)  "; ")
    ((period-space) ". ")
    ((newline)     "\n")
    ((and-space)   " and ")
    (else          "; ")))

;; Algebraically anti-unify a committed `0-ULP` reply against its ordered grounded
;; clauses to lift ONLY pure structural enum tags (ZERO corpus values retained!).
(def (nd-style-lifter-observe-turn!
       (lifter : nd-style-lifter)
       (thinking? : :boolean)
       (clauses : :list)
       (reply-txt : :string)) => :boolean
  (let* ((rt (%trim reply-txt))
         (rn (string-length rt))
         (m  (length clauses)))
    (if (or (fx= m 0) (fx= rn 0))
      #f
      (let* ((c0    (:- (car clauses) nd-grounded-clause))
             (prp?  (nd-grounded-clause-is-prop? c0))
             (v0    (nd-grounded-clause-val-phrase c0))
             (p-v0  (%find-sub-ci rt v0 0)))
        (if (not p-v0)
          #f
          (let* ((v0-end (fx+ p-v0 (string-length v0)))
                 (pre0   (%trim (substring rt 0 p-v0)))
                 (term   (if (and (fx> rn 0) (char=? (string-ref rt (fx- rn 1)) #\.)) 'period 'none))
                 (kstyle (cond
                           ((fx= (string-length pre0) 0) 'value-only)
                           ((fx< (string-length pre0)
                                 (fx- (string-length (nd-grounded-clause-key-phrase c0)) 4))
                            'short-2w)
                           (else 'full)))
                 (kv-sep (if (fx> p-v0 0)
                           (%classify-kv-sep (substring rt (fxmax 0 (fx- p-v0 5)) p-v0))
                           'colon-space))
                 (k0-str (%strip-punct pre0))
                 (cmode  (if prp? 'verbatim (%infer-casing-mode k0-str)))
                 (csep   'semi-space)
                 (c2cas  'same))
            (when (and (fx>= m 2) (fx< v0-end rn))
              (let* ((c1   (:- (cadr clauses) nd-grounded-clause))
                     (v1   (nd-grounded-clause-val-phrase c1))
                     (p-v1 (%find-sub-ci rt v1 v0-end)))
                (when (and p-v1 (fx> p-v1 v0-end))
                  (let* ((mid  (substring rt v0-end p-v1))
                         (midn (string-length mid)))
                    (set! csep (%classify-clause-sep mid))
                    ;; Find start of second key inside `mid` (after separator char)
                    (let ((k2-st (let lp ((i 0))
                                   (if (or (fx>= i midn) (char-alphabetic? (string-ref mid i)))
                                     i (lp (fx+ i 1))))))
                      (when (fx< k2-st midn)
                        (let* ((ch2 (string-ref mid k2-st))
                               (k2-str (%strip-punct (%trim (substring mid k2-st midn)))))
                          (set! c2cas (if (char-lower-case? ch2) 'lower 'same))
                          ;; Multi-clause full-key check: if clause 2 used its full key (`>= len(k1) - 4`),
                          ;; prefer `'full` over `'short-2w` so subsequent cold turns keep full subject keys!
                          (when (and (eq? kstyle 'short-2w)
                                     (fx>= (string-length k2-str)
                                           (fx- (string-length (nd-grounded-clause-key-phrase c1)) 4)))
                            (set! kstyle 'full)))))))))
            (let* ((tpl (make-nd-style-template
                          (nd-style-lifter-model-fp lifter)
                          (nd-style-lifter-tenant-id lifter)
                          thinking? m prp? #f
                          cmode kstyle kv-sep csep c2cas term))
                   (tht (nd-style-lifter-templates-ht lifter))
                   (hht (nd-style-lifter-hyst-ht lifter))
                   (def-p? (or prp? (fx= m 1) (and (eq? cmode 'sentence) (eq? kv-sep 'colon-space))))
                   (put-hyst!
                     (lambda (bk)
                       (let ((st (hash-ref hht bk #f)))
                         (if (not st)
                           (begin
                             (hash-put! hht bk (vector tpl 1 #f 0))
                             (when (nd9-prior-confirm-displace? def-p? 1 +nd9-default-prior-weight+) (hash-put! tht bk tpl)))
                           (let* ((dom  (:- (vector-ref st 0) nd-style-template)) (dv (:- (vector-ref st 1) :fixnum))
                                  (same? (and (eq? (nd-style-template-clause-sep-kind dom) csep)
                                              (eq? (nd-style-template-casing-mode dom) cmode)
                                              (eq? (nd-style-template-kv-sep-kind dom) kv-sep))))
                             (cond
                               (same? (vector-set! st 0 tpl) (vector-set! st 1 (fx+ dv 1)) (hash-put! tht bk tpl))
                               ((and def-p? (not (hash-ref tht bk #f))) (hash-put! hht bk (vector tpl 2 dom dv)) (hash-put! tht bk tpl))
                               (else
                                (let* ((ch (vector-ref st 2)) (cv0 (:- (vector-ref st 3) :fixnum))
                                       (cv (if (and (nd-style-template? ch) (eq? (nd-style-template-clause-sep-kind (:- ch nd-style-template)) csep)) (fx+ cv0 1) 1)))
                                  (if (nd7-style-hysteresis-switch? #f dv cv #f)
                                    (begin (hash-put! hht bk (vector tpl cv dom dv)) (hash-put! tht bk tpl))
                                    (begin (vector-set! st 2 tpl) (vector-set! st 3 cv))))))))))))
              (put-hyst! (list thinking? m prp?))
              (when (fx> m 2) (put-hyst! (list thinking? 2 prp?)))
              (set! (nd-style-lifter-lifted-count lifter)
                (fx+ (nd-style-lifter-lifted-count lifter) 1))
              (set! (nd-style-lifter-miss-streak lifter) 0)
              #t)))))))

(def (nd-style-lifter-record-cold-outcome!
       (lifter : nd-style-lifter)
       (proposed-draft-n : :fixnum)
       (accepted-gen-n : :fixnum)) => :void
  (when (fx> proposed-draft-n 0)
    (set! (nd-style-lifter-cold-proposals lifter)
      (fx+ (nd-style-lifter-cold-proposals lifter) 1))
    (if (fx>= accepted-gen-n 2)
      (begin
        (set! (nd-style-lifter-miss-streak lifter) 0)
        (set! (nd-style-lifter-cold-hits lifter)
          (fx+ (nd-style-lifter-cold-hits lifter) 1)))
      (begin
        (set! (nd-style-lifter-miss-streak lifter)
          (fx+ (nd-style-lifter-miss-streak lifter) 1))
        (set! (nd-style-lifter-cold-misses lifter)
          (fx+ (nd-style-lifter-cold-misses lifter) 1)))))
  (void))

;; Render a list of grounded clauses using purely structural enum template descriptors.
(def (%render-clauses-with-style
       (clauses : :list)
       (casing : :symbol)
       (key-style : :symbol)
       (kv-sep : :symbol)
       (cl-sep : :symbol)
       (c2-casing : :symbol)
       (term : :symbol)) => :string
  (let* ((kvs (%render-sep kv-sep))
         (cls (%render-sep cl-sep))
         (parts
           (let lp ((xs clauses) (idx 0) (acc '()))
             (if (null? xs)
               (reverse acc)
               (let* ((c   (:- (car xs) nd-grounded-clause))
                      (val (nd-grounded-clause-val-phrase c))
                      (eff-c (if (and (fx> idx 0) (eq? c2-casing 'lower)) 'lower casing))
                      (txt (cond
                             ((eq? key-style 'value-only) (%upcase-first val))
                             (else
                              (let* ((raw-k (cond
                                              ((eq? key-style 'short-2w) (nd-grounded-clause-short-key c))
                                              ((eq? key-style 'head-1w)
                                               (if (fx= idx 0) (nd7-tail-one-word (nd-grounded-clause-query-key c))
                                                   (nd-grounded-clause-query-key c)))
                                              ((eq? key-style 'query-aligned) (nd-grounded-clause-query-key c))
                                              (else (nd-grounded-clause-key-phrase c))))
                                     (rk    (if (nd-grounded-clause-is-prop? c)
                                              raw-k
                                              (%render-key raw-k eff-c))))
                                (string-append rk kvs val))))))
                 (lp (cdr xs) (fx+ idx 1) (cons txt acc))))))
         (body (if (null? parts) ""
                 (let jn ((xs (cdr parts)) (acc (:- (car parts) :string)))
                   (if (null? xs) acc
                     (jn (cdr xs) (string-append acc cls (:- (car xs) :string))))))))
    (if (and (eq? term 'period) (fx> (string-length body) 0)
             (not (char=? (string-ref body (fx- (string-length body) 1)) #\.)))
      (string-append body ".")
      body)))

;; Synthesize `1` (linear GDN) or up to `4` (prefix-shared pure-Attention tree)
;; candidate cold-start answer strings grounded SOLELY in defeat-fenced clauses!
(def (nd-style-lifter-synthesize-candidates
       (lifter : nd-style-lifter)
       (thinking? : :boolean)
       (clauses : :list)
       (max-branches : :fixnum)) => :list
  (let ((m (length clauses)))
    (cond
      ((or (fx<= m 0) (fx<= max-branches 0)) '())
      (else
       (let* ((c0    (:- (car clauses) nd-grounded-clause))
              (prp?  (nd-grounded-clause-is-prop? c0))
              (htk   (list thinking? m prp?))
              (tht   (nd-style-lifter-templates-ht lifter))
              (hit   (or (hash-ref tht htk #f)
                         (and (fx>= m 2) (hash-ref tht (list thinking? 2 prp?) #f))))
              (ok?   (and (nd-style-template? hit)
                          (nd6-multiclause-style-reusable?
                            (nd-style-template-model-fp hit) (nd-style-lifter-model-fp lifter)
                            (nd-style-template-tenant-id hit) (nd-style-lifter-tenant-id lifter)
                            (nd-style-template-arity hit) m
                            (nd-style-template-thinking? hit) thinking?
                            (nd-style-template-carries-raw-values? hit))))
              (cands '())
              (add!  (lambda (s)
                       (when (and (fx> (string-length s) 0) (not (member s cands)))
                         (set! cands (append cands (list s)))))))
         ;; Branch 1 (Highest Priority): Online anti-unified model-native style template!
         ;; For Tree mode (`max-branches >= 2`), immediately pair Branch 1 with a prefix-sharing
         ;; alternate clause separator (`newline` <-> `semi-space`) using the SAME key prefix!
         (when ok?
           (let* ((t   (:- hit nd-style-template))
                  (ks0 (if (eq? (nd-style-template-key-style t) 'full) 'query-aligned (nd-style-template-key-style t))))
             (add! (%render-clauses-with-style
                     clauses
                     (nd-style-template-casing-mode t) ks0
                     (nd-style-template-kv-sep-kind t)
                     (nd-style-template-clause-sep-kind t)
                     (nd-style-template-clause2-casing t)
                     (nd-style-template-terminator-kind t)))
             (when (and (fx>= max-branches 2) (fx>= m 2))
               (let* ((cur-sep (nd-style-template-clause-sep-kind t))
                      (alt-sep (if (eq? cur-sep 'newline) 'semi-space 'newline))
                      (alt-trm (if (eq? alt-sep 'newline) 'none 'period)))
                 (add! (%render-clauses-with-style
                         clauses
                         (nd-style-template-casing-mode t) ks0
                         (nd-style-template-kv-sep-kind t)
                         alt-sep
                         (nd-style-template-clause2-casing t)
                         alt-trm))))))
         ;; Structural Priors (strictly grounded in ORG/GQL clauses; zero domain hardcodes!):
         (cond
           (prp?
            (add! (%render-clauses-with-style clauses 'verbatim 'full 'colon-space 'comma-space 'same 'none))
            (add! (%render-clauses-with-style clauses 'verbatim 'full 'colon-space 'newline 'same 'none)))
           ((fx= m 1)
            (add! (%render-clauses-with-style clauses 'sentence 'value-only 'colon-space 'semi-space 'same 'period))
            (add! (%render-clauses-with-style clauses 'sentence 'full 'is-space 'semi-space 'same 'period))
            (add! (%render-clauses-with-style clauses 'sentence 'full 'colon-space 'semi-space 'same 'period)))
           (else
            ;; Multi-clause grounded answers: query-aligned `; `, query-aligned `\n`, head-1w tree (`ND-7a`), short `; `, title `, `
            (add! (%render-clauses-with-style clauses 'sentence 'query-aligned 'colon-space 'semi-space 'same 'period))
            (add! (%render-clauses-with-style clauses 'sentence 'query-aligned 'colon-space 'newline 'same 'none))
            (when (nd7-head-noun-tree-branch-admissible? prp? #f max-branches (%word-count (nd-grounded-clause-query-key c0)))
              (add! (%render-clauses-with-style clauses 'sentence 'head-1w 'colon-space 'newline 'same 'none)))
            (add! (%render-clauses-with-style clauses 'sentence 'short-2w 'colon-space 'semi-space 'same 'period))
            (add! (%render-clauses-with-style clauses 'title 'query-aligned 'colon-space 'comma-space 'same 'none))))
         (let take ((xs cands) (k 0) (acc '()))
           (if (or (null? xs) (fx>= k max-branches)) (reverse acc)
             (take (cdr xs) (fx+ k 1) (cons (car xs) acc)))))))))

;; ============================================================================
;; 5. Prefix-Shared Topological `Cold-FPV` Plan Builder (`ND-1a`, `B <= 64`)
;; ============================================================================

;; Pack query tokens `[0 .. q-len - 1]` as strict spine chain (`parent[i] = i - 1`),
;; then insert `cand-tok-lists` rooted at `fpl = q-len - 1` sharing all common prefixes!
;; Strictly guarantees `nd-draft-node-parent-valid?` and `tot <= node-cap <= 64`.
;; Returns `(values total-nodes draft-nodes is-tree?)`.
(def (nd-build-cold-fpv-plan!
       (q-toks : :list)
       (cand-tok-lists : :list)
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (node-cap : :fixnum)
       (allow-tree? : :boolean))
  (let* ((q-len (length q-toks))
         (fpl   (nd-forced-prefix-len q-len))
         (cap   (fxmin (fxmin +nd-max-fused-nodes+ node-cap)
                       (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
    (if (or (fx< q-len 2) (fx> q-len cap))
      (values 0 0 #f)
      (begin
        ;; 1. Write exact query spine `[0 .. fpl]`
        (let qlp ((xs q-toks) (i 0))
          (when (pair? xs)
            (s32vector-set! out-toks i (:- (car xs) :fixnum))
            (s32vector-set! out-pars i (fx- i 1))
            (qlp (cdr xs) (fx+ i 1))))
        (let ((n q-len)
              (is-tree? #f))
          (let ((find-child
                  (lambda ((par : :fixnum) (tok : :fixnum))
                    (let lp ((i (fx+ par 1)))
                      (cond ((fx>= i n) -1)
                            ((and (fx= (s32vector-ref out-pars i) par)
                                  (fx= (s32vector-ref out-toks i) tok)) i)
                            (else (lp (fx+ i 1)))))))
                (has-any-child?
                  (lambda ((par : :fixnum))
                    (let lp ((i (fx+ par 1)))
                      (cond ((fx>= i n) #f)
                            ((fx= (s32vector-ref out-pars i) par) #t)
                            (else (lp (fx+ i 1))))))))
            (let blp ((cands cand-tok-lists) (b-idx 0))
              (when (and (pair? cands) (fx< n cap) (or (fx= b-idx 0) allow-tree?))
                (let ins ((ts (car cands)) (cur fpl))
                  (when (and (pair? ts) (fx< n cap))
                    (let* ((tk  (:- (car ts) :fixnum))
                           (ex  (find-child cur tk)))
                      (cond
                        ((fx>= ex 0) (ins (cdr ts) ex))
                        ((and (not allow-tree?) (has-any-child? cur)) (void))
                        (else
                         (let ((idx n))
                           (when (nd-draft-node-parent-valid? q-len idx cur)
                             (when (or (has-any-child? cur) (not (fx= cur (fx- idx 1))))
                               (set! is-tree? #t))
                             (s32vector-set! out-toks idx tk)
                             (s32vector-set! out-pars idx cur)
                             (set! n (fx+ n 1))
                             (ins (cdr ts) idx))))))))
                (blp (cdr cands) (fx+ b-idx 1)))))
          (values n (fx- n q-len) is-tree?))))))

(def (nd-style-lifter-stats (l : nd-style-lifter)) => :list
  `((live-epoch . ,(nd-style-lifter-live-epoch l)) (templates-cached . ,(hash-length (nd-style-lifter-templates-ht l)))
    (lifted-count . ,(nd-style-lifter-lifted-count l)) (cold-proposals . ,(nd-style-lifter-cold-proposals l))
    (cold-hits . ,(nd-style-lifter-cold-hits l)) (cold-misses . ,(nd-style-lifter-cold-misses l))
    (miss-streak . ,(nd-style-lifter-miss-streak l)) (breaker-skips . ,(nd-style-lifter-breaker-skips l))
    (ungrounded-skips . ,(nd-style-lifter-ungrounded-skips l))))

(.def (ParametricStyleLifter. self [AlgorithmEngineBase.])
  feature-name: 'nd-1b-online-relational-quotient-style-lifter
  implementation-name: 'zero-value-leakage-parametric-cold-fpv-lifter
  zero-ulp-exact?: #t zero-value-leakage?: #t
  create: create-nd-style-lifter extract-clauses: nd-extract-grounded-clauses
  rank-clauses: nd-rank-clauses-for-query observe-turn!: nd-style-lifter-observe-turn!
  record-cold-outcome!: nd-style-lifter-record-cold-outcome!
  synthesize-candidates: nd-style-lifter-synthesize-candidates
  build-cold-fpv-plan!: nd-build-cold-fpv-plan! stats: nd-style-lifter-stats)
