;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-fact-skeleton-drafter
;;;
;;; Constitutional Law 34 — Prefix-Monotonic C4 Causal-Cut LCP Delta Mounting,
;;; Model-Native Grounded Empty-Thought Closure & Defeat-Fenced ORG/GQL Fact-Skeleton
;;; Copula-Bridge OOPP Speculative Drafter (`FG-1a..1e`, `[RED-NEG-FG-1..8]`).
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4: `FactSeededOoppAndLcpCutSafety.lean` (`0 sorry`, `0 axiom`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsFactSeededOoppAndLcpCutSpec.lean` (`9/9` PASS).
;;;
;;; Strictly pure Reasoning Tier-3 SSOT: ZERO `runtime/*`, ZERO `models/*`,
;;; ZERO I/O, ZERO Org parser, ZERO C/FFI, ZERO `eval`, ZERO raw `box`.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +fg-max-extracted-facts+ +fg-max-miss-streak+ +fg-min-prompt-prefix-match+
  (struct-out cut-prefix-entry) (struct-out extracted-fact-clause)
  (struct-out indexed-focal-fact) (struct-out epistemic-fact-skeleton-drafter)
  fg-section-entry-reusable? fg-compute-lcp-len fg-empty-thought-closure-delta
  fg-fact-node-admissible? fg-extract-focal-fact-clauses
  create-epistemic-fact-skeleton-drafter epistemic-fact-skeleton-reset!
  epistemic-fact-skeleton-begin-turn! epistemic-fact-skeleton-set-thought-delimiters!
  epistemic-fact-skeleton-index-focal-node! epistemic-fact-skeleton-propose-tree!
  epistemic-fact-skeleton-observe-committed! epistemic-fact-skeleton-stats
  EpistemicFactSkeletonDrafter.)

(def +fg-max-extracted-facts+      8)
(def +fg-max-miss-streak+          2)
(def +fg-min-prompt-prefix-match+  2)

;; ============================================================================
;; 1. `FG-1a`: Prefix-Monotonic C4 Causal-Cut LCP Delta Matching
;; ============================================================================

(defstruct cut-prefix-entry
  ((section-id     : :string)
   (content-digest : :integer)
   (corpus-epoch   : :fixnum)
   (end-tok-pos    : :fixnum)
   (gdn-slot-id    : :fixnum))
  transparent: #t
  final: #t)

(def (fg-section-entry-reusable? (mounted : cut-prefix-entry)
                                 (target-sid : :string)
                                 (target-digest : :integer)
                                 (target-epoch : :fixnum)
                                 (target-defeated? : :boolean)
                                 (target-shadowed? : :boolean)) => :boolean
  (using (m mounted :- cut-prefix-entry)
    (and (string=? m.section-id target-sid)
         (= m.content-digest target-digest)
         (fx= m.corpus-epoch target-epoch)
         (not target-defeated?)
         (not target-shadowed?))))

;; Compute exact Longest Common Prefix length across `mounted-entries` and
;; `target-specs`, where each target spec is `(vector sid digest defeated? shadowed?)`.
;; When `require-gdn-slot?` is `#t`, backs off to the largest prefix index `k` whose
;; boundary entry holds a valid GDN snapshot slot (`gdn-slot-id >= 0`).
(def (fg-compute-lcp-len (mounted-entries : :list)
                         (target-specs : :list)
                         (corpus-epoch : :fixnum)
                         require-gdn-slot?: (req-gdn? : :boolean := #f)) => :fixnum
  (let lp ((ms mounted-entries) (ts target-specs) (k 0) (best-valid 0))
    (if (or (null? ms) (null? ts))
      (if req-gdn? best-valid k)
      (let* ((m   (:- (car ms) cut-prefix-entry))
             (tv  (:- (car ts) :vector))
             (ok? (fg-section-entry-reusable?
                    m
                    (:- (vector-ref tv 0) :string)
                    (:- (vector-ref tv 1) :integer)
                    corpus-epoch
                    (:- (vector-ref tv 2) :boolean)
                    (:- (vector-ref tv 3) :boolean))))
        (if (not ok?)
          (if req-gdn? best-valid k)
          (let* ((nk  (fx+ k 1))
                 (nbv (if (or (not req-gdn?) (fx>= (cut-prefix-entry-gdn-slot-id m) 0))
                        nk
                        best-valid)))
            (lp (cdr ms) (cdr ts) nk nbv)))))))

;; ============================================================================
;; 2. `FG-1b`: Model-Native Algebraic Grounded Empty-Thought Closure
;; ============================================================================

(def (%list-tail-matches-prefix? (hay : :list) (pfx : :list) (pfx-len : :fixnum)) => :boolean
  (let ((hlen (length hay)))
    (and (fx> pfx-len 0) (fx<= pfx-len hlen)
         (let drop ((cur hay) (skip (fx- hlen pfx-len)))
           (if (fx> skip 0) (drop (cdr cur) (fx- skip 1))
             (let eq-lp ((a cur) (b pfx) (rem pfx-len))
               (cond ((fx<= rem 0) #t) ((or (null? a) (null? b)) #f)
                     ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (eq-lp (cdr a) (cdr b) (fx- rem 1)))
                     (else #f))))))))

(def (%list-drop (xs : :list) (n : :fixnum)) => :list
  (let lp ((cur xs) (k n)) (if (or (fx<= k 0) (null? cur)) cur (lp (cdr cur) (fx- k 1)))))

(def (%list-common-prefix-len (a : :list) (b : :list)) => :fixnum
  (let lp ((x a) (y b) (k 0))
    (if (or (null? x) (null? y) (not (fx= (:- (car x) :fixnum) (:- (car y) :fixnum)))) k (lp (cdr x) (cdr y) (fx+ k 1)))))

;; Compute exact token delta to append to `prompt-toks` to close an empty
;; model-native thinking channel (`FG-1b`). Matches either a full prefix OR any
;; contiguous `>= 2`-token role-header slice inside `common-prefix(think, no-think)`.
;; Returns `'()` on ANY guard failure, non-thinking model, plain prompt, or closed prompt.
(def (fg-empty-thought-closure-delta (cut-admitted? : :boolean)
                                     (stale-in-cut : :fixnum)
                                     (enable-thinking? : :boolean)
                                     (think-suffix : :list)
                                     (no-think-suffix : :list)
                                     (prompt-toks : :list)) => :list
  (let ((ns-len (length no-think-suffix)))
    (cond
      ((or (not cut-admitted?)
           (fx> stale-in-cut 0)
           enable-thinking?
           (fx<= ns-len +fg-min-prompt-prefix-match+))
       '())
      ;; Idempotency: if `prompt-toks` already ends with the closing tail (`>= 2` toks ending at `ns-len`), return `'()`.
      ((let closed-lp ((j 0))
         (cond
           ((fx> (fx+ j +fg-min-prompt-prefix-match+) ns-len) #f)
           ((%list-tail-matches-prefix? prompt-toks (%list-drop no-think-suffix j) (fx- ns-len j)) #t)
           (else (closed-lp (fx+ j 1)))))
       '())
      (else
       (let* ((cp-len     (%list-common-prefix-len think-suffix no-think-suffix))
              (common-cap (fxmin (fx- ns-len 1) (if (fx> cp-len 0) cp-len (fx- ns-len 1)))))
         ;; Search longest contiguous slice `no-think-suffix[j .. k-1]` (`k <= common-cap`, `len >= 2`)
         ;; matching the tail of `prompt-toks`, preferring largest end index `k` then longest `len`.
         (let lp-k ((k common-cap))
           (if (fx< k +fg-min-prompt-prefix-match+)
             '()
             (let lp-j ((j 0))
               (let ((mlen (fx- k j)))
                 (cond
                   ((fx< mlen +fg-min-prompt-prefix-match+) (lp-k (fx- k 1)))
                   ((%list-tail-matches-prefix? prompt-toks (%list-drop no-think-suffix j) mlen)
                    (%list-drop no-think-suffix k))
                   (else (lp-j (fx+ j 1)))))))))))))

;; ============================================================================
;; 3. `FG-1c`: Defeat-Fenced Structural Focal Fact Clause Extraction
;; ============================================================================

(def (fg-fact-node-admissible? (active-tenant : :string)
                               (node-tenant : :string)
                               (focal? : :boolean)
                               (defeated? : :boolean)
                               (shadowed? : :boolean)) => :boolean
  (and (string=? active-tenant node-tenant)
       focal?
       (not defeated?)
       (not shadowed?)))

(defstruct extracted-fact-clause
  ((key-phrase   : :string)
   (key-tail     : :string)
   (value-phrase : :string)
   (cap-lead     : :string)
   (low-lead     : :string))
  transparent: #t
  final: #t)

(def (%ws-char? (c : :char)) => :boolean
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return)))

(def (%trim-str (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (%ws-char? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n))
               (if (and (fx> j lo) (%ws-char? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (if (fx<= hi lo) "" (substring s lo hi))))

(def (%strip-trailing-punct (s : :string)) => :string
  (let* ((t (%trim-str s))
         (n (string-length t)))
    (let lp ((j n))
      (if (and (fx> j 0)
               (let ((c (string-ref t (fx- j 1))))
                 (or (char=? c #\.) (char=? c #\,) (char=? c #\;) (char=? c #\:))))
        (lp (fx- j 1))
        (if (fx= j n) t (substring t 0 j))))))

(def (%find-substr-from (s : :string) (sub : :string) (start : :fixnum))
  (let ((n (string-length s)) (m (string-length sub)))
    (and (fx> m 0) (fx<= (fx+ start m) n)
         (let lp ((i start))
           (cond ((fx> (fx+ i m) n) #f)
                 ((let eq-lp ((k 0))
                    (or (fx>= k m)
                        (and (char=? (string-ref s (fx+ i k)) (string-ref sub k)) (eq-lp (fx+ k 1))))) i)
                 (else (lp (fx+ i 1))))))))

(def (%find-last-substr (s : :string) (sub : :string))
  (let lp ((pos 0) (last-hit #f))
    (let ((hit (%find-substr-from s sub pos))) (if hit (lp (fx+ hit 1) hit) last-hit))))

(def (%string-starts-with? (s : :string) (pfx : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length pfx)))
    (and (fx>= n m)
         (let lp ((i 0)) (or (fx>= i m) (and (char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1))))))))

(def (%split-lines (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (st 0) (acc '()))
      (cond
        ((fx>= i n)
         (reverse (cons (substring s st n) acc)))
        ((char=? (string-ref s i) #\newline)
         (lp (fx+ i 1) (fx+ i 1) (cons (substring s st i) acc)))
        (else (lp (fx+ i 1) st acc))))))

(def (%capitalize-first (s : :string)) => :string
  (let ((n (string-length s)))
    (if (fx= n 0)
      ""
      (let ((c0 (string-ref s 0)))
        (if (char-lower-case? c0)
          (string-append (string (char-upcase c0)) (substring s 1 n))
          s)))))

(def (%tail-two-words (s : :string)) => :string
  (let* ((t (%strip-trailing-punct s)) (n (string-length t)))
    (let lp ((i (fx- n 1)) (sp 0))
      (cond ((fx< i 0) t)
            ((%ws-char? (string-ref t i))
             (if (fx>= sp 1) (substring t (fx+ i 1) n) (lp (fx- i 1) (fx+ sp 1))))
            (else (lp (fx- i 1) sp))))))

(def (%last-word (s : :string)) => :string
  (let* ((t (%strip-trailing-punct s))
         (n (string-length t)))
    (if (fx= n 0)
      ""
      (let lp ((i (fx- n 1)))
        (cond
          ((fx< i 0) t)
          ((or (%ws-char? (string-ref t i)) (char=? (string-ref t i) #\:))
           (substring t (fx+ i 1) n))
          (else (lp (fx- i 1))))))))

(def (%split-on-delim (s : :string) (delim : :string)) => :list
  (let ((dlen (string-length delim))
        (n    (string-length s)))
    (let lp ((st 0) (acc '()))
      (let ((hit (%find-substr-from s delim st)))
        (if (not hit)
          (reverse (cons (substring s st n) acc))
          (lp (fx+ hit dlen) (cons (substring s st hit) acc)))))))

(def (%split-clauses-multi (line : :string)) => :list
  (let ((step1 (%split-on-delim line "; "))
        (out   '()))
    (for-each
      (lambda (p1)
        (for-each
          (lambda (p2)
            (for-each
              (lambda (p3)
                (for-each
                  (lambda (p4)
                    (let ((t (%trim-str p4)))
                      (when (fx> (string-length t) 3)
                        (set! out (cons t out)))))
                  (%split-on-delim p3 ", ")))
              (%split-on-delim p2 " and ")))
          (%split-on-delim p1 ", and ")))
      step1)
    (reverse out)))

(def (%extract-clause-kv (clause : :string))
  (let* ((clean (%strip-trailing-punct clause))
         (cops  '(" is " " are " " was " " were " " = ")))
    (let lp ((cs cops))
      (if (null? cs)
        #f
        (let* ((cop (car cs))
               (pos (%find-substr-from clean cop 0)))
          (if (not pos)
            (lp (cdr cs))
            (let* ((raw-lhs (%trim-str (substring clean 0 pos)))
                   (raw-rhs (%strip-trailing-punct
                              (substring clean (fx+ pos (string-length cop))
                                         (string-length clean))))
                   ;; Strip leading `"Header: "` prefix if present before the copula subject
                   (colon-p (%find-last-substr raw-lhs ": "))
                   (lhs     (if colon-p
                              (%trim-str (substring raw-lhs (fx+ colon-p 2)
                                                    (string-length raw-lhs)))
                              raw-lhs))
                   (ktail   (%last-word lhs)))
              (if (and (fx>= (string-length lhs) 2)
                       (fx>= (string-length raw-rhs) 1)
                       (fx<= (string-length raw-rhs) 48)
                       (fx>= (string-length ktail) 2))
                (make-extracted-fact-clause
                  lhs ktail raw-rhs
                  (%capitalize-first lhs)
                  (string-append " " lhs))
                #f))))))))

;; Pure structural extractor: strips Org `:PROPERTIES: ... :END:` drawers and
;; Org headline lines (`* ...`), prioritizes declarative non-bullet prose before
;; repetitive `- ` / `+ ` bullet logs, and extracts up to `+fg-max-extracted-facts+`
;; grounded `(key-phrase, key-tail, value-phrase)` clauses.
(def (fg-extract-focal-fact-clauses (raw-text : :string)) => :list
  (let ((lines (%split-lines raw-text))
        (in-props? #f)
        (facts '()))
    (let lp ((ls lines))
      (when (and (pair? ls) (fx< (length facts) +fg-max-extracted-facts+))
        (let ((ln (%trim-str (car ls))))
          (cond
            ((string=? ln ":PROPERTIES:") (set! in-props? #t) (lp (cdr ls)))
            ((string=? ln ":END:")        (set! in-props? #f) (lp (cdr ls)))
            (in-props?                    (lp (cdr ls)))
            ((or (fx= (string-length ln) 0)
                 (%string-starts-with? ln "*")
                 (%string-starts-with? ln "#+")
                 (%string-starts-with? ln "- ")
                 (%string-starts-with? ln "+ "))
             (lp (cdr ls)))
            (else
             (for-each
               (lambda (cl)
                 (when (fx< (length facts) +fg-max-extracted-facts+)
                   (let ((kv (%extract-clause-kv cl)))
                     (when kv (set! facts (cons kv facts))))))
               (%split-clauses-multi ln))
             (lp (cdr ls)))))))
    (reverse facts)))

;; ============================================================================
;; 4. `FG-1d` & `FG-1e`: Token-Indexed Fact-Skeleton Multi-Branch Drafter
;; ============================================================================

(defstruct indexed-focal-fact
  ((fact-idx           : :fixnum)
   (key-tail-toks      : :list)
   (val-space-toks     : :s32vector)
   (val-bare-toks      : :s32vector)
   (cap-lead-toks      : :s32vector)
   (short-lead-toks    : :s32vector)  ;; Law 37 (`EG-1c`): capitalized 2-word tail lead
   (sp-cap-lead-toks   : :s32vector)  ;; Law 37 (`EG-1c`): `" " + CapLead + ":"` after `;` / `,`
   (low-lead-toks      : :s32vector)
   (val-marker-prev    : :fixnum)
   (val-marker-tok     : :fixnum))
  transparent: #t
  final: #t)

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%last-elem (xs : :list)) => :fixnum
  (if (null? xs) -1
    (let lp ((cur xs))
      (if (null? (cdr cur)) (:- (car cur) :fixnum) (lp (cdr cur))))))

(def (%safe-encode (encode-fn : :procedure) (s : :string)) => :list
  (if (fx= (string-length s) 0) '()
    (let ((res (encode-fn s)))
      (if (list? res) res '()))))

(defstruct epistemic-fact-skeleton-drafter
  ((active-tenant      : :string)
   (has-rec?           : :boolean)
   (has-moe?           : :boolean)
   (facts-vec          : :vector)    ;; vector of `indexed-focal-fact`
   (n-facts            : :fixnum)
   ;; Model-native punctuation / separator token tables (ZERO hardcoded IDs!)
   (copula-sep-ht      : :t)         ;; `:` / ` is` / ` =` -> #t
   (clause-sep-ht      : :t)         ;; `,` / `;` / `\n` / ` and` -> #t
   (newline-tok-ht     : :t)         ;; `\n` -> #t
   (dot-tok-id         : :fixnum)
   (comma-tok-id       : :fixnum)
   (semi-tok-id        : :fixnum)
   (nl-tok-id          : :fixnum)
   (open-think-tok     : :fixnum)
   (close-think-tok    : :fixnum)
   (in-thought?        : :boolean)
   (turn-step          : :fixnum)
   (emitted-mask       : :fixnum)
   (prev3-tok          : :fixnum)
   (prev2-tok          : :fixnum)
   (prev1-tok          : :fixnum)
   (last-wave-was-fact? : :boolean)
   (miss-streak        : :fixnum)
   (circuit-open?      : :boolean)
   ;; Telemetry
   (admitted-nodes     : :fixnum)
   (blocked-zombies    : :fixnum)
   (blocked-foreign    : :fixnum)
   (extracted-facts    : :fixnum)
   (proposed-waves     : :fixnum)
   (turn0-proposals    : :fixnum)
   (copula-proposals   : :fixnum)
   (next-fact-proposals : :fixnum)
   (prefix-proposals   : :fixnum)
   (circuit-trips      : :fixnum)
   (total-proposed-tok : :fixnum)
   (total-accepted-tok : :fixnum))
  transparent: #t
  final: #t)

(def (create-epistemic-fact-skeleton-drafter
       active-tenant: (active-tenant : :string := "default")
       has-rec?:      (has-rec? : :boolean := #f)
       has-moe?:      (has-moe? : :boolean := #f)) => epistemic-fact-skeleton-drafter
  (make-epistemic-fact-skeleton-drafter
    active-tenant has-rec? has-moe?
    (make-vector +fg-max-extracted-facts+ #f) 0
    (make-hash-table-eqv) (make-hash-table-eqv) (make-hash-table-eqv)
    -1 -1 -1 -1 -1 -1 #f
    0 0 -1 -1 -1 #f 0 #f
    0 0 0 0 0 0 0 0 0 0 0 0))

(def (epistemic-fact-skeleton-set-thought-delimiters!
       (drv : epistemic-fact-skeleton-drafter)
       (open-tok : :fixnum)
       (close-tok : :fixnum)) => :void
  (using (d drv :- epistemic-fact-skeleton-drafter)
    (set! d.open-think-tok open-tok)
    (set! d.close-think-tok close-tok))
  (void))

(def (epistemic-fact-skeleton-begin-turn! (drv : epistemic-fact-skeleton-drafter)) => :void
  (using (d drv :- epistemic-fact-skeleton-drafter)
    (set! d.in-thought? #f)
    (set! d.turn-step 0)
    (set! d.emitted-mask 0)
    (set! d.prev3-tok -1)
    (set! d.prev2-tok -1)
    (set! d.prev1-tok -1)
    (set! d.last-wave-was-fact? #f)
    (set! d.miss-streak 0)
    (set! d.circuit-open? #f))
  (void))

(def (epistemic-fact-skeleton-reset! (drv : epistemic-fact-skeleton-drafter)) => :void
  (using (d drv :- epistemic-fact-skeleton-drafter)
    (set! d.n-facts 0)
    (epistemic-fact-skeleton-begin-turn! d))
  (void))

(def (%init-sep-tables! (d : epistemic-fact-skeleton-drafter) (encode-fn : :procedure)) => :void
  (when (fx< d.dot-tok-id 0)
    (let ((add-tail! (lambda (ht s)
                       (let ((tk (%last-elem (%safe-encode encode-fn s))))
                         (when (fx>= tk 0) (hash-put! ht tk #t))))))
      (for-each (lambda (s) (add-tail! d.copula-sep-ht s)) '(":" " :" " is" " are" " ="))
      (for-each (lambda (s) (add-tail! d.clause-sep-ht s)) '("," ";" "\n" " and"))
      (add-tail! d.newline-tok-ht "\n")
      (set! d.dot-tok-id (%last-elem (%safe-encode encode-fn ".")))
      (set! d.comma-tok-id (%last-elem (%safe-encode encode-fn ",")))
      (set! d.semi-tok-id (%last-elem (%safe-encode encode-fn ";")))
      (set! d.nl-tok-id (%last-elem (%safe-encode encode-fn "\n")))))
  (void))

;; `FG-1c`: Index a focal node's structural facts strictly through Defeat + Tenant Fence!
(def (epistemic-fact-skeleton-index-focal-node!
       (drv : epistemic-fact-skeleton-drafter)
       (node-tenant : :string)
       (focal? : :boolean)
       (defeated? : :boolean)
       (shadowed? : :boolean)
       (raw-text : :string)
       (encode-fn : :procedure)) => :boolean
  (using (d drv :- epistemic-fact-skeleton-drafter)
    (cond
      ((not (string=? d.active-tenant node-tenant))
       (set! d.blocked-foreign (fx+ d.blocked-foreign 1))
       #f)
      ((or defeated? shadowed?)
       (set! d.blocked-zombies (fx+ d.blocked-zombies 1))
       #f)
      ((not focal?)
       #f)
      (else
       (%init-sep-tables! d encode-fn)
       (let ((clauses (fg-extract-focal-fact-clauses raw-text)))
         (for-each
           (lambda (cl)
             (when (fx< d.n-facts +fg-max-extracted-facts+)
               (let* ((c   (:- cl extracted-fact-clause))
                      (kt  (extracted-fact-clause-key-tail c))
                      (kt1 (%last-elem (%safe-encode encode-fn (string-append " " kt))))
                      (kt2 (%last-elem (%safe-encode encode-fn kt)))
                      (kt3 (%last-elem (%safe-encode encode-fn (%capitalize-first kt))))
                      (kts (let ((a '()))
                             (when (fx>= kt1 0) (set! a (cons kt1 a)))
                             (when (and (fx>= kt2 0) (not (memv kt2 a))) (set! a (cons kt2 a)))
                             (when (and (fx>= kt3 0) (not (memv kt3 a))) (set! a (cons kt3 a)))
                             a))
                      (vs  (%list->s32 (%safe-encode encode-fn
                                         (string-append " " (extracted-fact-clause-value-phrase c)))))
                      (vb  (%list->s32 (%safe-encode encode-fn
                                         (extracted-fact-clause-value-phrase c))))
                      (cap (%list->s32 (%safe-encode encode-fn
                                         (string-append (extracted-fact-clause-cap-lead c) ":"))))
                      (sht (let ((tw (%capitalize-first (%tail-two-words (extracted-fact-clause-key-phrase c)))))
                             (if (string=? tw (extracted-fact-clause-cap-lead c)) '#s32()
                               (%list->s32 (%safe-encode encode-fn (string-append tw ":"))))))
                      (spc (%list->s32 (%safe-encode encode-fn
                                         (string-append " " (extracted-fact-clause-cap-lead c) ":"))))
                      (low (%list->s32 (%safe-encode encode-fn
                                         (string-append (extracted-fact-clause-low-lead c) ":"))))
                      (vlen (s32vector-length vs))
                      (mkp  (if (fx>= vlen 2) (s32vector-ref vs (fx- vlen 2)) -1))
                      (mk   (if (fx>= vlen 1) (s32vector-ref vs (fx- vlen 1)) -1)))
                 (when (fx> vlen 0)
                   (vector-set! d.facts-vec d.n-facts
                     (make-indexed-focal-fact d.n-facts kts vs vb cap sht spc low mkp mk))
                   (set! d.n-facts (fx+ d.n-facts 1))
                   (set! d.extracted-facts (fx+ d.extracted-facts 1))))))
           clauses)
         (set! d.admitted-nodes (fx+ d.admitted-nodes 1))
         #t)))))

(def (%fact-emitted? (mask : :fixnum) (idx : :fixnum)) => :boolean
  (not (fx= (fxand mask (fxarithmetic-shift-left 1 idx)) 0)))

(def (%find-fact-by-key-tail (d : epistemic-fact-skeleton-drafter) (tok : :fixnum))
  (if (fx< tok 0)
    #f
    (let lp ((i 0))
      (if (fx>= i d.n-facts)
        #f
        (let ((f (:- (vector-ref d.facts-vec i) indexed-focal-fact)))
          (if (memv tok (indexed-focal-fact-key-tail-toks f))
            f
            (lp (fx+ i 1))))))))

(def (%first-unemitted-fact (d : epistemic-fact-skeleton-drafter) (skip-idx : :fixnum := -1))
  (let lp ((i 0))
    (if (fx>= i d.n-facts)
      #f
      (if (and (not (fx= i skip-idx))
               (not (%fact-emitted? d.emitted-mask i)))
        (:- (vector-ref d.facts-vec i) indexed-focal-fact)
        (lp (fx+ i 1))))))

;; `FG-1d` & `FG-1e`: Build strictly valid topological multi-branch tree `V`
;; (`parent[0] = -1`, `0 <= parent[i] < i`, `1 <= |V| <= hw-cap`, zero duplicate
;; `(parent, tok)` siblings). Unconditionally `0-ULP` verified by target GPU!
;; Returns `(values v-n branch-count source-sym)`.
(def (epistemic-fact-skeleton-propose-tree!
       (drv : epistemic-fact-skeleton-drafter)
       (cur-tok : :fixnum)
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (requested-cap : :fixnum := 8))
  (using (d drv :- epistemic-fact-skeleton-drafter)
    (let* ((hw-lim (if d.has-rec? 8 16))
           (lim    (fxmax 1 (fxmin (fxmin hw-lim requested-cap)
                                   (fxmin (s32vector-length out-toks)
                                          (s32vector-length out-pars))))))
      (s32vector-set! out-toks 0 cur-tok)
      (s32vector-set! out-pars 0 -1)
      (set! d.last-wave-was-fact? #f)
      (cond
        ((or d.circuit-open? d.in-thought? (fx<= lim 1) (fx< cur-tok 0) (fx<= d.n-facts 0))
         (values 1 0 'none))
        (else
         (let* ((n 1)
                (branches 0)
                (has-child?
                  (lambda ((par : :fixnum) (tok : :fixnum)) => :boolean
                    (let lp ((i (fx+ par 1))) => :boolean
                      (cond ((fx>= i n) #f)
                            ((and (fx= (s32vector-ref out-pars i) par)
                                  (fx= (s32vector-ref out-toks i) tok)) #t)
                            (else (lp (fx+ i 1)))))))
                (child-count
                  (lambda ((par : :fixnum)) => :fixnum
                    (let lp ((i (fx+ par 1)) (c 0 :- :fixnum)) => :fixnum
                      (if (fx>= i n) c
                        (lp (fx+ i 1) (if (fx= (s32vector-ref out-pars i) par) (fx+ c 1) c))))))
                (add-node!
                  (lambda ((par : :fixnum) (tok : :fixnum))
                    (if (or (fx>= n lim) (fx< par 0) (fx>= par n) (fx< tok 0) (has-child? par tok))
                      #f
                      (let ((idx n) (pc (child-count par)))
                        (s32vector-set! out-toks idx tok)
                        (s32vector-set! out-pars idx par)
                        (set! n (fx+ n 1))
                        (when (fx> pc 0) (set! branches (fx+ branches 1)))
                        idx))))
                (append-s32!
                  (lambda ((start-par : :fixnum) (sv : :s32vector) (start-i : :fixnum) (max-k : :fixnum)) => :fixnum
                    (let ((vlen (fxmin (s32vector-length sv) (fx+ start-i max-k))))
                      (let lp ((i start-i) (par start-par :- :fixnum)) => :fixnum
                        (if (or (fx>= i vlen) (fx>= n lim))
                          par
                          (let ((idx (add-node! par (s32vector-ref sv i))))
                            (if idx (lp (fx+ i 1) (:- idx :fixnum)) par)))))))
                (src 'none))
           (cond
             ;; Mode 1 (`EG-1c`): Turn-0 Suffix-Polymorphic Grounded Root Multi-Branch Skeleton!
             ((fx= d.turn-step 0)
              (let* ((f0   (:- (vector-ref d.facts-vec 0) indexed-focal-fact))
                     (vs0  (indexed-focal-fact-val-space-toks f0))
                     (cap0 (indexed-focal-fact-cap-lead-toks f0))
                     (sht0 (indexed-focal-fact-short-lead-toks f0)))
                (if (fx> (s32vector-length sht0) 0)
                  (begin
                    ;; Branch 1: 2-word short suffix lead (e.g. `Bus voltage:`), Branch 2: full `CapLead`, Branch 3: `val`
                    (append-s32! 0 sht0 0 (fxmin 3 (fx- lim n)))
                    (append-s32! 0 cap0 0 (fxmin 4 (fx- lim n)))
                    (append-s32! 0 vs0  0 (fx- lim n)))
                  (let* ((b1-k (if (fx>= lim 8) 4 (fxmax 1 (fxquotient (fx- lim 1) 2))))
                         (tip1 (append-s32! 0 vs0 0 b1-k)))
                    (when (and (fx> d.n-facts 1) (fx>= d.comma-tok-id 0) (fx< (s32vector-length vs0) b1-k))
                      (add-node! tip1 d.comma-tok-id))
                    (append-s32! 0 cap0 0 (fx- lim n))))
                (when (fx> n 1)
                  (set! src 'fact-skeleton-turn0)
                  (set! d.turn0-proposals (fx+ d.turn0-proposals 1)))))

             ;; Mode 2 (`EG-1c`): Multi-Fact Chained Copula-Bridge (`<val>` -> `; NextLead:` / `\nNextLead:`)!
             ((hash-key? d.copula-sep-ht cur-tok)
              (let* ((pre1 (if (fx= d.prev1-tok cur-tok) d.prev2-tok d.prev1-tok))
                     (pre2 (if (fx= d.prev1-tok cur-tok) d.prev3-tok d.prev2-tok))
                     (mf   (or (%find-fact-by-key-tail d pre1)
                               (%find-fact-by-key-tail d pre2)
                               (%first-unemitted-fact d))))
                (when mf
                  (let* ((vs  (indexed-focal-fact-val-space-toks mf))
                         (tip (append-s32! 0 vs 0 (fxmin 6 (fx- lim 1))))
                         (nf  (%first-unemitted-fact d (indexed-focal-fact-fact-idx mf))))
                    (when (and (fx> tip 0) (fx< n lim))
                      (if nf
                        (let ((s-id (and (fx>= d.semi-tok-id 0) (add-node! tip d.semi-tok-id))))
                          (when s-id
                            (append-s32! (:- s-id :fixnum) (indexed-focal-fact-sp-cap-lead-toks nf) 0 (fxmin 5 (fx- lim n))))
                          (when (and (fx< n lim) (fx>= d.nl-tok-id 0))
                            (let ((n-id (add-node! tip d.nl-tok-id)))
                              (when n-id
                                (append-s32! (:- n-id :fixnum) (indexed-focal-fact-cap-lead-toks nf) 0 (fx- lim n)))))
                          (when (and (fx< n lim) (fx>= d.comma-tok-id 0)) (add-node! tip d.comma-tok-id)))
                        (when (fx>= d.dot-tok-id 0) (add-node! tip d.dot-tok-id))))
                    (when (fx> n 1)
                      (set! src 'fact-skeleton-copula)
                      (set! d.copula-proposals (fx+ d.copula-proposals 1)))))))

             ;; Mode 3 (`EG-1c`): Sequential Un-Emitted Fact Bridge (branches `SpaceCapLead` + `val` + `low-lead`)!
             ((hash-key? d.clause-sep-ht cur-tok)
              (let ((nf (%first-unemitted-fact d)))
                (when nf
                  (let* ((nl? (hash-key? d.newline-tok-ht cur-tok))
                         (vs  (indexed-focal-fact-val-space-toks nf))
                         (cap (indexed-focal-fact-cap-lead-toks nf))
                         (spc (indexed-focal-fact-sp-cap-lead-toks nf))
                         (low (indexed-focal-fact-low-lead-toks nf)))
                    (if nl?
                      (let ((t1 (append-s32! 0 cap 0 (fxmin 5 (fx- lim n)))))
                        (when (and (fx> t1 0) (fx< n lim)) (append-s32! t1 vs 0 (fxmin 4 (fx- lim n))))
                        (append-s32! 0 vs 0 (fx- lim n)))
                      (let ((t1 (append-s32! 0 spc 0 (fxmin 4 (fx- lim n)))))
                        (when (and (fx> t1 0) (fx< n lim)) (append-s32! t1 vs 0 (fxmin 3 (fx- lim n))))
                        (let ((tv (append-s32! 0 vs 0 (fxmin 3 (fx- lim n)))))
                          (when (and (fx> tv 0) (fx< n lim) (fx>= d.dot-tok-id 0)) (add-node! tv d.dot-tok-id)))
                        (append-s32! 0 low 0 (fx- lim n))))
                    (when (fx> n 1)
                      (set! src 'fact-skeleton-next)
                      (set! d.next-fact-proposals (fx+ d.next-fact-proposals 1)))))))

             ;; Mode 4 (`EG-1c`): Full Mid-Phrase (`0 .. len-2`) Continuation + Key->Value Chaining!
             (else
              (let lp ((i 0))
                (when (and (fx< i d.n-facts) (fx= n 1))
                  (let ((f (:- (vector-ref d.facts-vec i) indexed-focal-fact)))
                    (if (%fact-emitted? d.emitted-mask i)
                      (lp (fx+ i 1))
                      (let ((try-mid
                              (lambda (sv chain-val?)
                                (let ((len (s32vector-length sv)))
                                  (let scan ((k 0))
                                    (cond
                                      ((fx>= (fx+ k 1) len) #f)
                                      ((fx= (s32vector-ref sv k) cur-tok)
                                       (let ((tip (append-s32! 0 sv (fx+ k 1) (fx- lim 1))))
                                         (when (and chain-val? (fx> tip 0) (fx< n lim)
                                                    (fx= (fx- len (fx+ k 1)) (fx- n 1)))
                                           (append-s32! tip (indexed-focal-fact-val-space-toks f) 0 (fx- lim n)))
                                         tip))
                                      (else (scan (fx+ k 1)))))))))
                        (or (try-mid (indexed-focal-fact-val-space-toks f) #f)
                            (try-mid (indexed-focal-fact-val-bare-toks f) #f)
                            (try-mid (indexed-focal-fact-cap-lead-toks f) #t)
                            (try-mid (indexed-focal-fact-short-lead-toks f) #t)
                            (try-mid (indexed-focal-fact-sp-cap-lead-toks f) #t)
                            (try-mid (indexed-focal-fact-low-lead-toks f) #t)
                            (lp (fx+ i 1))))))))
              (when (fx> n 1)
                (set! src 'fact-skeleton-prefix)
                (set! d.prefix-proposals (fx+ d.prefix-proposals 1)))))

           (if (fx> n 1)
             (begin
               (set! d.last-wave-was-fact? #t)
               (set! d.proposed-waves (fx+ d.proposed-waves 1))
               (set! d.total-proposed-tok (fx+ d.total-proposed-tok (fx- n 1)))
               (values n branches src))
             (values 1 0 'none))))))))

;; Record exact `0-ULP` GPU-verified committed tokens, update emitted-fact bitmask,
;; and maintain `FG-1e` Maxwell's Demon online ROI circuit-breaker!
(def (epistemic-fact-skeleton-observe-committed!
       (drv : epistemic-fact-skeleton-drafter)
       (out-accepted : :s32vector)
       (n-acc : :fixnum)) => :void
  (using (d drv :- epistemic-fact-skeleton-drafter)
    (when d.last-wave-was-fact?
      (set! d.last-wave-was-fact? #f)
      (set! d.total-accepted-tok (fx+ d.total-accepted-tok (fxmax 0 n-acc)))
      (if (fx>= n-acc 2)
        (set! d.miss-streak 0)
        (let ((ns (fx+ d.miss-streak 1)))
          (set! d.miss-streak ns)
          (when (fx>= ns +fg-max-miss-streak+)
            (set! d.circuit-open? #t)
            (set! d.circuit-trips (fx+ d.circuit-trips 1))))))
    (when (fx> n-acc 0)
      (set! d.turn-step (fx+ d.turn-step n-acc))
      (do ((i 0 (fx+ i 1))) ((fx>= i n-acc))
        (let ((tk (s32vector-ref out-accepted i))
              (p1 d.prev1-tok))
          (when (and (fx>= d.open-think-tok 0) (fx= tk d.open-think-tok))
            (set! d.in-thought? #t))
          (when (and (fx>= d.close-think-tok 0) (fx= tk d.close-think-tok))
            (set! d.in-thought? #f)
            (set! d.turn-step 0)
            (set! d.miss-streak 0)
            (set! d.circuit-open? #f))
          (set! d.prev3-tok d.prev2-tok)
          (set! d.prev2-tok p1)
          (set! d.prev1-tok tk)
          ;; Mark any focal fact whose exact value-tail `(mk-prev, mk)` was just committed!
          (do ((fi 0 (fx+ fi 1))) ((fx>= fi d.n-facts))
            (let* ((f   (:- (vector-ref d.facts-vec fi) indexed-focal-fact))
                   (mk  (indexed-focal-fact-val-marker-tok f))
                   (mkp (indexed-focal-fact-val-marker-prev f)))
              (when (and (fx>= mk 0) (fx= tk mk)
                         (or (fx< mkp 0) (fx= p1 mkp)))
                (set! d.emitted-mask
                  (fxior d.emitted-mask (fxarithmetic-shift-left 1 fi))))))))))
  (void))

(def (epistemic-fact-skeleton-stats (drv : epistemic-fact-skeleton-drafter)) => :list
  (using (d drv :- epistemic-fact-skeleton-drafter)
    `((active-facts       . ,d.n-facts)
      (admitted-nodes     . ,d.admitted-nodes)
      (blocked-zombies    . ,d.blocked-zombies)
      (blocked-foreign    . ,d.blocked-foreign)
      (extracted-facts    . ,d.extracted-facts)
      (proposed-waves     . ,d.proposed-waves)
      (turn0-proposals    . ,d.turn0-proposals)
      (copula-proposals   . ,d.copula-proposals)
      (next-fact-proposals . ,d.next-fact-proposals)
      (prefix-proposals   . ,d.prefix-proposals)
      (circuit-open?      . ,d.circuit-open?)
      (circuit-trips      . ,d.circuit-trips)
      (total-proposed-tok . ,d.total-proposed-tok)
      (total-accepted-tok . ,d.total-accepted-tok))))

(.def (EpistemicFactSkeletonDrafter. self [AlgorithmEngineBase.])
  feature-name:        'law34-epistemic-fact-skeleton-copula-drafter
  implementation-name: 'defeat-fenced-focal-fact-skeleton-and-lcp-cut-drafter
  zero-ulp-exact?:     #t
  create:              create-epistemic-fact-skeleton-drafter
  index-focal-node!:   epistemic-fact-skeleton-index-focal-node!
  propose-tree!:       epistemic-fact-skeleton-propose-tree!
  observe-committed!:  epistemic-fact-skeleton-observe-committed!
  stats:               epistemic-fact-skeleton-stats)
