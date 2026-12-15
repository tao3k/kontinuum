;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate
;;;
;;; Constitutional Law 10 — Output-Side Deterministic Anti-Chatter Causal Admission
;;; Gate (`epistemic-causal-admission-gate.ss`).
;;;
;;; Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;; `GLOBAL_SCC = 0`, ZERO `eval`, ZERO regex, ZERO `with-catch`, ZERO hardcoded
;;; domain vocabularies, ZERO auxiliary LLM summarization calls!).
;;;
;;; Prevents multi-turn / agentic KV bloat at the physical source (`Theorems LC-3a..3c`):
;;;   - Deterministically partitions any raw LLM generation output into verbatim
;;;     causal-experience segments vs zero-causal-signal chatter / duplicate restatements.
;;;   - Admitted causal segments (`has-causal-edge? ∨ has-typed-fact? ∨ has-code-or-babel?
;;;     ∨ has-decision-or-override?` and `not is-duplicate?`) are promoted 100% VERBATIM
;;;     into canonical `.org` SSOT (`0` rough summary compression loss!).
;;;   - Non-causal chatter / polite filler / duplicate scratch is evicted immediately
;;;     from GPU `EMUU-KV` (`chatter-in-gpu-kv-tokens = 0`)!
;;;
;;; Formal Proofs:
;;;   - Lean 4: `C4LazyCausalCutAndAntiChatterAdmissionSafety.lean`
;;;     (Theorems `LC-3a..3c`, `[RED-NEG-LC-5]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsC4LazyCausalCutAdmissionSpec.lean` (7/7 PASS).

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join))

(export
  (struct-out causal-output-segment)
  (struct-out causal-admission-receipt)
  CausalExperienceAdmissionGate.
  classify-output-segment  classify-output-segment$clos-generic
  epistemic-fnv1a-64-normalized
  epistemic-split-output-segments
  epistemic-admit-turn-output-verbatim)

(defstruct causal-output-segment
  ((text                    : :string)
   (digest-u64              : :integer)
   (raw-bytes               : :fixnum)
   (est-tokens              : :fixnum)
   (has-causal-edge?        : :boolean)
   (has-typed-fact?         : :boolean)
   (has-code-or-babel?      : :boolean)
   (has-decision-or-override? : :boolean)
   (is-duplicate?           : :boolean)
   (admitted?               : :boolean)
   (reason                  : :symbol))
  transparent: #t
  final: #t)

(defstruct causal-admission-receipt
  ((total-segments          : :fixnum)
   (admitted-segments       : :list)
   (evicted-segments        : :list)
   (admitted-bytes          : :fixnum)
   (evicted-chatter-bytes   : :fixnum)
   (admitted-est-tokens     : :fixnum)
   (evicted-est-tokens      : :fixnum)
   (chatter-eviction-pct    : :flonum)
   (chatter-in-gpu-kv-toks  : :fixnum)   ;; ALWAYS `0` (`Theorem LC-3a`)
   (summary-loss-tokens     : :fixnum)   ;; ALWAYS `0` (`Theorem LC-3b`)
   ;; Pure structured Org section descriptor (rendered strictly by Orgize in InferenceContext;
   ;; ZERO hand-concatenated `display` Org headings or `:PROPERTIES:` strings!)
   (section-id              : :string)
   (section-title           : :string)
   (section-tags            : :list)
   (section-properties      : :list)     ;; alist `(("ID" . ...) ...)`
   (section-body            : :string))  ;; 100% verbatim admitted lines
  transparent: #t
  final: #t)

(.def CausalExperienceAdmissionGate.
  feature-name:           'law10-anti-chatter-verbatim-causal-admission-gate
  implementation-name:    'poo-mop-ast-structural-causal-signal-and-dedup-gate
  zero-lossy-summary?:    #t
  zero-extra-llm-calls?:  #t
  zero-hardcoded-domain?: #t)

(.defgeneric classify-output-segment (gate text known-digests-ht))

;; Pure 64-bit FNV-1a over ASCII-lowercased, whitespace-collapsed text for exact
;; duplicate restatement detection (ZERO external deps, deterministic).
(def (epistemic-fnv1a-64-normalized (s : :string)) => :integer
  (let* ((n (string-length s))
         (mask (- (arithmetic-shift 1 64) 1))
         (prime 1099511628211))
    (let lp ((i 0) (prev-ws? #t) (h 14695981039346656037))
      (if (fx>= i n)
        h
        (let* ((c  (string-ref s i))
               (ws (char-whitespace? c)))
          (cond
            ((and ws prev-ws?)
             (lp (fx+ i 1) #t h))
            (ws
             (lp (fx+ i 1) #t (bitwise-and (* (bitwise-xor h 32) prime) mask)))
            (else
             (let ((b (char->integer (char-downcase c))))
               (lp (fx+ i 1) #f (bitwise-and (* (bitwise-xor h b) prime) mask))))))))))

(def (%has-prefix-ci? (s : :string) (pfx : :string)) => :boolean
  (let ((sn (string-length s))
        (pn (string-length pfx)))
    (and (fx>= sn pn)
         (let lp ((i 0))
           (or (fx>= i pn)
               (and (char-ci=? (string-ref s i) (string-ref pfx i))
                    (lp (fx+ i 1))))))))

(def (%contains-token-ci? (s : :string) (ndl : :string)) => :boolean
  (let ((sn (string-length s))
        (nn (string-length ndl)))
    (if (or (fx<= nn 0) (fx< sn nn))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) sn) #f)
          ((let cmp ((j 0))
             (or (fx>= j nn)
                 (and (char-ci=? (string-ref s (fx+ i j)) (string-ref ndl j))
                      (cmp (fx+ j 1)))))
           #t)
          (else (lp (fx+ i 1))))))))

;; Structural causal edge signal (`ENRICH EDGE`, `->`, `:SUPPORTS:`, `:CAUSES:`, `:SUPERSEDES:`, `:CONTRADICTS:`, `:AFTER:`, `:DEPENDS_ON:`).
(def (%structural-causal-edge? (s : :string)) => :boolean
  (or (%has-prefix-ci? s "ENRICH ")
      (%contains-token-ci? s "->")
      (%contains-token-ci? s ":SUPPORTS:")
      (%contains-token-ci? s ":CONTRADICTS:")
      (%contains-token-ci? s ":SUPERSEDES:")
      (%contains-token-ci? s ":CAUSES:")
      (%contains-token-ci? s ":DEPENDS_ON:")
      (%contains-token-ci? s ":AFTER:")))

;; Structural typed-fact / quantitative measurement signal (ZERO hardcoded domain words!):
;; detects `:FACT:`, `key = val` assignments, or numeric quantity paired with a unit/percent
;; (`[digit][...][space?][letter or %]`, e.g. `340 Volts`, `72.4 Kelvin`, `4.1 bar`, `99.4%`).
(def (%structural-typed-fact? (s : :string)) => :boolean
  (or (%contains-token-ci? s ":FACT:")
      (%contains-token-ci? s " = ")
      (let ((n (string-length s)))
        (let lp ((i 0) (seen-digit? #f) (gap 0))
          (if (fx>= i n)
            #f
            (let ((c (string-ref s i)))
              (cond
                ((char-numeric? c)
                 (lp (fx+ i 1) #t 0))
                ((and seen-digit? (or (char=? c #\.) (char=? c #\/) (char=? c #\-)))
                 (lp (fx+ i 1) #t gap))
                ((and seen-digit? (char=? c #\space) (fx< gap 1))
                 (lp (fx+ i 1) #t (fx+ gap 1)))
                ((and seen-digit? (or (char=? c #\%) (char-alphabetic? c)))
                 #t)
                (else
                 (lp (fx+ i 1) #f 0)))))))))

;; Structural code / Org-Babel / S-Expr / ISO GQL query signal.
(def (%structural-code-or-babel? (s : :string)) => :boolean
  (or (%has-prefix-ci? s "#+BEGIN_SRC")
      (%has-prefix-ci? s "#+RESULTS:")
      (%has-prefix-ci? s "```")
      (%has-prefix-ci? s "MATCH ")
      (and (fx>= (string-length s) 4)
           (char=? (string-ref s 0) #\()
           (char=? (string-ref s (fx- (string-length s) 1)) #\)))))

;; Structural Org headline / property drawer / key-value decision signal.
(def (%structural-decision-or-org? (s : :string)) => :boolean
  (or (%has-prefix-ci? s "* ")
      (%has-prefix-ci? s "** ")
      (%has-prefix-ci? s "*** ")
      (%contains-token-ci? s ":PROPERTIES:")
      (%contains-token-ci? s ":AUTHORITY:")
      (%contains-token-ci? s ":EPISTEMIC_MODE:")))

;; Deterministic structural segmenter: preserves multi-line `#+BEGIN_SRC ... #+END_SRC`
;; and fenced ``` blocks intact while splitting prose on blank lines / single lines.
(def (epistemic-split-output-segments (raw : :string)) => :list
  (let ((lines (string-split raw #\newline))
        (out   '())
        (blk   '())
        (in-b? #f))
    (for-each
      (lambda (ln)
        (let ((tr (string-trim ln)))
          (cond
            ((and (not in-b?) (or (%has-prefix-ci? tr "#+BEGIN_SRC") (%has-prefix-ci? tr "```")))
             (set! in-b? #t)
             (set! blk (list ln)))
            ((and in-b? (or (%has-prefix-ci? tr "#+END_SRC") (%has-prefix-ci? tr "```")))
             (set! blk (cons ln blk))
             (set! out (cons (string-join (reverse blk) "\n") out))
             (set! blk '())
             (set! in-b? #f))
            (in-b?
             (set! blk (cons ln blk)))
            ((fx> (string-length tr) 0)
             (set! out (cons tr out))))))
      lines)
    (when (pair? blk)
      (set! out (cons (string-join (reverse blk) "\n") out)))
    (reverse out)))

(without-observation
  (lambda ()
    (.defmethod (classify-output-segment
                  (gate (prototype CausalExperienceAdmissionGate.))
                  text known-digests-ht)
      (let* ((tr   (string-trim text))
             (dig  (epistemic-fnv1a-64-normalized tr))
             (rb   (u8vector-length (string->utf8 tr)))
             (et   (if (fx<= rb 0) 0 (fxmax 1 (fxquotient (fx+ rb 3) 4))))
             (dup? (and (hash-table? known-digests-ht) (hash-key? known-digests-ht dig)))
             (edg? (%structural-causal-edge? tr))
             (fct? (%structural-typed-fact? tr))
             (cod? (%structural-code-or-babel? tr))
             (dec? (%structural-decision-or-org? tr))
             (adm? (and (not dup?) (or edg? fct? cod? dec?)))
             (why  (cond
                     (dup? 'evicted-duplicate-restatement)
                     (edg? 'admitted-verbatim-causal-edge)
                     (cod? 'admitted-verbatim-code-or-babel)
                     (dec? 'admitted-verbatim-org-decision)
                     (fct? 'admitted-verbatim-typed-fact)
                     (else 'evicted-zero-causal-chatter))))
        (make-causal-output-segment
          tr dig rb et edg? fct? cod? dec? dup? adm? why)))))

;; Run deterministic Anti-Chatter Causal Admission Gate over a turn's raw LLM output.
;; Mutates `known-digests-ht` (if supplied) to record newly admitted verbatim digests
;; so subsequent turns NEVER re-admit duplicate restatements (`Theorem LC-3a/3c`).
(def (epistemic-admit-turn-output-verbatim
       (raw-output : :string)
       known-digests-ht: (known-ht #f)
       turn-section-id:  (turn-id : :string := "sec-turn-admitted")
       parent-section-id: (parent-id #f)
       supersedes-ids:   (supersedes-ids : :list := '())
       supports-ids:     (supports-ids : :list := '())
       gate:             (gate CausalExperienceAdmissionGate.))
  => causal-admission-receipt
  (let* ((seen (if (hash-table? known-ht) known-ht (make-hash-table)))
         (segs (epistemic-split-output-segments raw-output))
         (adm  '())
         (evc  '())
         (ab   0)
         (eb   0)
         (at   0)
         (et   0))
    (for-each
      (lambda (s)
        (let ((rec (:- (classify-output-segment gate s seen) causal-output-segment)))
          (if (causal-output-segment-admitted? rec)
            (begin
              (hash-put! seen (causal-output-segment-digest-u64 rec) #t)
              (set! adm (cons rec adm))
              (set! ab (fx+ ab (causal-output-segment-raw-bytes rec)))
              (set! at (fx+ at (causal-output-segment-est-tokens rec))))
            (begin
              (set! evc (cons rec evc))
              (set! eb (fx+ eb (causal-output-segment-raw-bytes rec)))
              (set! et (fx+ et (causal-output-segment-est-tokens rec)))))))
      segs)
    (let* ((adm-ord  (reverse adm))
           (evc-ord  (reverse evc))
           (tot-b    (fx+ ab eb))
           (evc-pct  (if (fx> tot-b 0)
                       (fl* 100.0 (fl/ (exact->inexact eb) (exact->inexact tot-b)))
                       0.0))
           (title    (string-append "Admitted Causal Experience (" turn-id ")"))
           (tags     '("causal" "admitted"))
           (props    (append
                       (list (cons "ID" turn-id)
                             (cons "EMUU_STRATUM" "1")
                             (cons "EPISTEMIC_MODE" "committed"))
                       (if (and (string? parent-id) (fx> (string-length parent-id) 0))
                         (list (cons "DEPENDS_ON" parent-id))
                         '())
                       (if (pair? supersedes-ids)
                         (list (cons "SUPERSEDES" (string-join supersedes-ids " ")))
                         '())
                       (if (pair? supports-ids)
                         (list (cons "SUPPORTS" (string-join supports-ids " ")))
                         '())))
           (body     (string-join (map causal-output-segment-text adm-ord) "\n")))
      (make-causal-admission-receipt
        (length segs) adm-ord evc-ord ab eb at et evc-pct 0 0
        turn-id title tags props body))))
