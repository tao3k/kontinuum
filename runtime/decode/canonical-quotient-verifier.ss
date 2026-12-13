;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Opt-In RFC-0005 Dim I-B Idempotent Canonical Quotient-Space Verifier
;;; (`runtime/decode/canonical-quotient-verifier.ss`, 01.05 / REQ-RFC-0005-2).
;;;
;;; Architectural Guarantees:
;;;   - Strictly separates default `strict-bit-zero-ulp` (`N = id`, zero overhead)
;;;     from opt-in `canonical-quotient-zero-ulp` (`H(Y / ~)`).
;;;   - Enforces RFC-0005 Gap-Free Law 1B on every wave:
;;;       1. Precomputed O(1) `canon-table` proves `N(N(t)) == N(t)` for all `t < V`.
;;;       2. `quotient-project-draft-tree!` projects drafted tokens onto the
;;;          canonical sub-alphabet `V_N = {v : N(v) == v}` prior to GPU staging.
;;;       3. `quotient-admit-token-match!` rejects non-idempotent drafts fail-closed
;;;          (`N(y_d) != y_d -> #f`) and admits `y_d` strictly when `N(y_d) == N(y_t)`.
;;;       4. On admission, the exact canonical draft token `y_d` residing in the
;;;          verified GPU KV/GDN slot is emitted to BOTH KV state and transcript
;;;          (`0` KV rewrite waves, `0` state-transcript schizophrenia, exact
;;;          Byzantine FNV-1a chain digest convergence).
;;;   - Pure Gerbil Scheme + native POO, ZERO C/FFI, ZERO `Any`, ZERO raw locks.

(import (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 QuotientSyscallModeSymbol
                 fnv1a-token-chain-digest
                 verify-idempotent-quotient-wave))

(export
  (struct-out canonical-quotient-session)
  make-strict-quotient-session
  make-bpe-quotient-session
  quotient-session-active?
  quotient-normalize-token
  quotient-token-idempotent?
  quotient-verify-table-idempotent?
  quotient-project-draft-tree!
  quotient-admit-token-match!
  quotient-session-observe-tokens!
  quotient-session-reset!
  quotient-session-stats
  CanonicalQuotientNormalizerBase.
  StrictIdentityNormalizer.
  BpeCanonicalQuotientNormalizer.)

(def +fnv1a-offset-basis+ 1469598103934665603)
(def +fnv1a-prime+        1099511628211)

(def (%fnv1a-step (h : :integer) (tok : :fixnum)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and tok #xFFFFFFFF)) +fnv1a-prime+)
               #x7FFFFFFFFFFFFFFF))

;; Curated semantic-preserving lexical equivalence pairs for opt-in `'prose-lexical`
;; quotient classes (strictly ASCII lowercase trimmed stems -> single canonical key).
(def +prose-lexical-synonyms+
  '(("however" . "but") ("nevertheless" . "but") ("nonetheless" . "but")
    ("therefore" . "thus") ("consequently" . "thus") ("hence" . "thus")
    ("additionally" . "also") ("furthermore" . "also") ("moreover" . "also")
    ("utilize" . "use") ("utilizes" . "uses") ("utilized" . "used") ("utilizing" . "using")
    ("demonstrate" . "show") ("demonstrates" . "shows") ("demonstrated" . "shown")
    ("enables" . "allows") ("enable" . "allow") ("enabled" . "allowed")
    ("provides" . "offers") ("provide" . "offer")
    ("significant" . "important") ("essential" . "important") ("crucial" . "important")
    ("rapid" . "fast") ("swift" . "fast") ("quick" . "fast")
    ("large" . "big") ("compact" . "small") ("tiny" . "small")
    ("construct" . "build") ("constructs" . "builds")
    ("compute" . "calculate") ("computes" . "calculates")
    ("since" . "because")))

(def (%ascii-lower-char (c : :char)) => :char
  (let ((i (char->integer c)))
    (if (and (fx>= i 65) (fx<= i 90)) (integer->char (fx+ i 32)) c)))

;; Compute canonical equivalence key for one decoded BPE token piece.
;; Preserves leading-space boundary (`lead-sp?`) so joining decoded pieces never
;; corrupts word spacing, while collapsing duplicate spaces/newlines, typographic
;; quotes/dashes, and (under `'prose-lexical`) ASCII case + lexical synonym classes.
(def (%canonical-piece-key (s : :string) (policy : :symbol)) => :string
  (let ((n (string-length s)))
    (cond
      ((fx= n 0) "")
      ;; Pure ASCII whitespace -> collapse runs of spaces/tabs vs newlines
      ((let all-ws? ((i 0))
         (or (fx>= i n)
             (let ((c (string-ref s i)))
               (and (or (char=? c #\space) (char=? c #\tab)
                        (char=? c #\newline) (char=? c #\return))
                    (all-ws? (fx+ i 1))))))
       (let has-nl? ((i 0))
         (cond
           ((fx>= i n) "WS:SP")
           ((or (char=? (string-ref s i) #\newline) (char=? (string-ref s i) #\return)) "WS:NL")
           (else (has-nl? (fx+ i 1))))))
      (else
       ;; Normalize smart quotes/dashes; under `'prose-lexical`, also lowercase pure ASCII words
       (let* ((lead-sp? (char=? (string-ref s 0) #\space))
              (start    (if lead-sp? 1 0))
              (body-len (fx- n start)))
         (cond
           ;; Smart typography -> ASCII canonical punctuation
           ((or (string=? s "\x201C;") (string=? s "\x201D;")) "\"")
           ((or (string=? s "\x2018;") (string=? s "\x2019;")) "'")
           ((or (string=? s "\x2014;") (string=? s "\x2013;") (string=? s "--")) "-")
           ((and (eq? policy 'prose-lexical) (fx>= body-len 2)
                 (let alpha? ((i start))
                   (or (fx>= i n)
                       (let ((ci (char->integer (string-ref s i))))
                         (and (or (and (fx>= ci 65) (fx<= ci 90))
                                  (and (fx>= ci 97) (fx<= ci 122)))
                              (alpha? (fx+ i 1)))))))
            (let ((low (make-string body-len #\space)))
              (do ((i 0 (fx+ i 1))) ((fx>= i body-len))
                (string-set! low i (%ascii-lower-char (string-ref s (fx+ start i)))))
              (let* ((syn  (assoc low +prose-lexical-synonyms+))
                     (stem (if syn (cdr syn) low)))
                (string-append (if lead-sp? "LSP:" "RAW:") stem))))
           (else (string-append "ID:" s))))))))

(defstruct canonical-quotient-session
  ((mode                 : :symbol)     ;; `'strict-bit-zero-ulp` | `'canonical-quotient-zero-ulp`
   (policy               : :symbol)     ;; `'strict` | `'whitespace-punct` | `'prose-lexical`
   (vocab-size           : :fixnum)
   (canon-table          : :s32vector)  ;; `N(t)`: strictly idempotent `N(N(t)) == N(t)`
   (collapsed-tokens     : :fixnum)     ;; count of tokens with `N(t) != t`
   (kl-limit-milli       : :fixnum)
   (strict-accepts       : :fixnum)
   (quotient-accepts     : :fixnum)
   (non-idempotent-rej   : :fixnum)
   (kl-budget-rej        : :fixnum)
   (projected-draft-toks : :fixnum)
   (byzantine-digest     : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#canonical-quotient-session)

(def (make-strict-quotient-session (vocab-size : :fixnum := 0)) => canonical-quotient-session
  (make-canonical-quotient-session
    'strict-bit-zero-ulp 'strict (fxmax 0 vocab-size) '#s32() 0 0 0 0 0 0 0 +fnv1a-offset-basis+))

;; Build an O(1) strictly idempotent BPE quotient table from any live tokenizer's
;; `decode-tok-fn : (tok-id) -> string`.
;; Every equivalence class elects its smallest token ID `min_id` as canonical
;; representative, guaranteeing `N(N(t)) == N(t)` across ALL `t in [0 .. vocab-size - 1]`.
(def (make-bpe-quotient-session (vocab-size : :fixnum)
                                decode-tok-fn
                                policy:         (policy : :symbol := 'whitespace-punct)
                                kl-limit-milli: (kl-limit-milli : :fixnum := 50)
                                max-scan:       (max-scan : :fixnum := 0))
  => canonical-quotient-session
  (let* ((V    (fxmax 0 vocab-size))
         (lim  (if (and (fx> max-scan 0) (fx< max-scan V)) max-scan V))
         (tbl  (make-s32vector V 0))
         (seen (make-hash-table))
         (coll 0))
    (do ((t 0 (fx+ t 1))) ((fx>= t V))
      (s32vector-set! tbl t t))
    (do ((t 0 (fx+ t 1))) ((fx>= t lim))
      (let* ((piece (with-catch (lambda (_e) "") (lambda () (decode-tok-fn t))))
             (key   (if (string? piece) (%canonical-piece-key piece policy) "")))
        (when (and (fx> (string-length key) 0)
                   (not (and (fx>= (string-length key) 3)
                             (char=? (string-ref key 0) #\I)
                             (char=? (string-ref key 1) #\D)
                             (char=? (string-ref key 2) #\:))))
          (let ((rep (hash-get seen key)))
            (if rep
              (begin
                (s32vector-set! tbl t (:- rep :fixnum))
                (set! coll (fx+ coll 1)))
              (hash-put! seen key t))))))
    ;; Second pass: enforce mathematical idempotency `N(N(t)) == N(t)` unconditionally
    (do ((t 0 (fx+ t 1))) ((fx>= t V))
      (let* ((r1 (s32vector-ref tbl t))
             (r2 (s32vector-ref tbl r1)))
        (unless (fx= r1 r2) (s32vector-set! tbl t r2))))
    (make-canonical-quotient-session
      'canonical-quotient-zero-ulp policy V tbl coll
      (fxmax 0 kl-limit-milli) 0 0 0 0 0 +fnv1a-offset-basis+)))

(def (quotient-session-active? (qs : canonical-quotient-session)) => :boolean
  (using (q qs :- canonical-quotient-session)
    (and (eq? q.mode 'canonical-quotient-zero-ulp)
         (fx> (s32vector-length q.canon-table) 0))))

(def (quotient-normalize-token (qs : canonical-quotient-session) (tok : :fixnum)) => :fixnum
  (using (q qs :- canonical-quotient-session)
    (let ((len (s32vector-length q.canon-table)))
      (if (and (fx>= tok 0) (fx< tok len))
        (s32vector-ref q.canon-table tok)
        tok))))

(def (quotient-token-idempotent? (qs : canonical-quotient-session) (tok : :fixnum)) => :boolean
  (fx= (quotient-normalize-token qs tok) tok))

(def (quotient-verify-table-idempotent? (qs : canonical-quotient-session)) => :boolean
  (using (q qs :- canonical-quotient-session)
    (let ((len (s32vector-length q.canon-table)))
      (if (let lp ((t 0))
            (cond
              ((fx>= t len) #t)
              ((fx= (s32vector-ref q.canon-table (s32vector-ref q.canon-table t))
                    (s32vector-ref q.canon-table t))
               (lp (fx+ t 1)))
              (else #f)))
        #t #f))))

;; Project non-root draft tokens `[1 .. v-n-1]` into `V_N = {v : N(v) == v}` prior to
;; GPU verification (RFC-0005 Gap-Free Law 1B), avoiding duplicate sibling `(parent, tok)`
;; pairs in `out-toks` / `out-pars`.
(def (quotient-project-draft-tree! (qs : canonical-quotient-session)
                                   (toks : :s32vector)
                                   (pars : :s32vector)
                                   (v-n : :fixnum)) => :fixnum
  (using (q qs :- canonical-quotient-session)
    (if (not (quotient-session-active? q))
      0
      (let ((proj 0))
        (do ((i 1 (fx+ i 1))) ((fx>= i v-n) proj)
          (let* ((raw (s32vector-ref toks i))
                 (can (quotient-normalize-token q raw)))
            (unless (fx= raw can)
              ;; Only project if no earlier sibling under the same parent already holds `can`
              (let ((pi (s32vector-ref pars i)))
                (unless (let dup? ((j 1))
                          (and (fx< j i)
                               (or (and (fx= (s32vector-ref pars j) pi)
                                        (fx= (s32vector-ref toks j) can))
                                   (dup? (fx+ j 1)))))
                  (s32vector-set! toks i can)
                  (set! proj (fx+ proj 1))
                  (set! q.projected-draft-toks (fx+ q.projected-draft-toks 1)))))))))))

;; Live commit-time quotient match predicate for `emmu-kv-commit-greedy-path!`
;; (Lean 4 Theorem 42).
;; In `canonical-quotient-zero-ulp` mode, checks idempotence (`N(d_tok) == d_tok`)
;; FIRST so non-canonical drafts left by sibling collisions NEVER slip through even
;; on exact equality (`d_tok == t_tok`), preserving canonical sub-alphabet closure
;; `V_N` and Byzantine digest convergence; enforces `kl-limit-milli` on quotient
;; substitutions whenever `kl-limit-milli > 0`.
(def (quotient-admit-token-match! (qs : canonical-quotient-session)
                                  (draft-tok : :fixnum)
                                  (target-tok : :fixnum)
                                  logprob-delta-milli: (kl-delta-milli : :fixnum := 0)) => :boolean
  (using (q qs :- canonical-quotient-session)
    (if (not (quotient-session-active? q))
      (if (fx= draft-tok target-tok)
        (begin
          (set! q.strict-accepts (fx+ q.strict-accepts 1))
          #t)
        #f)
      (let ((nd (quotient-normalize-token q draft-tok)))
        (cond
          ((not (fx= nd draft-tok))
           (set! q.non-idempotent-rej (fx+ q.non-idempotent-rej 1))
           #f)
          ((fx= draft-tok target-tok)
           (set! q.strict-accepts (fx+ q.strict-accepts 1))
           #t)
          (else
           (let ((nt (quotient-normalize-token q target-tok)))
             (if (not (fx= nd nt))
               #f
               (if (and (fx> q.kl-limit-milli 0)
                        (fx> kl-delta-milli q.kl-limit-milli))
                 (begin
                   (set! q.kl-budget-rej (fx+ q.kl-budget-rej 1))
                   #f)
                 (begin
                   (set! q.quotient-accepts (fx+ q.quotient-accepts 1))
                   #t))))))))))

(def (quotient-session-observe-tokens! (qs : canonical-quotient-session)
                                       (toks : :s32vector)
                                       (n : :fixnum)) => :void
  (using (q qs :- canonical-quotient-session)
    (let ((h q.byzantine-digest))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (set! h (%fnv1a-step h (s32vector-ref toks i))))
      (set! q.byzantine-digest h)))
  (void))

(def (quotient-session-reset! (qs : canonical-quotient-session)) => :void
  (using (q qs :- canonical-quotient-session)
    (set! q.strict-accepts 0)
    (set! q.quotient-accepts 0)
    (set! q.non-idempotent-rej 0)
    (set! q.kl-budget-rej 0)
    (set! q.projected-draft-toks 0)
    (set! q.byzantine-digest +fnv1a-offset-basis+))
  (void))

(def (quotient-session-stats (qs : canonical-quotient-session)) => :list
  (using (q qs :- canonical-quotient-session)
    `((mode                   . ,q.mode)
      (policy                 . ,q.policy)
      (vocab-size             . ,q.vocab-size)
      (collapsed-tokens       . ,q.collapsed-tokens)
      (kl-limit-milli         . ,q.kl-limit-milli)
      (strict-accepts         . ,q.strict-accepts)
      (quotient-accepts       . ,q.quotient-accepts)
      (non-idempotent-rejects . ,q.non-idempotent-rej)
      (kl-budget-rejects      . ,q.kl-budget-rej)
      (projected-draft-toks   . ,q.projected-draft-toks)
      (byzantine-digest       . ,q.byzantine-digest))))

;; ---------------------------------------------------------------------------
;; Composable POO Prototypes (`RFC-0005` Dual-Syscall Contract)
;; ---------------------------------------------------------------------------

(.def (CanonicalQuotientNormalizerBase. self [AlgorithmEngineBase.])
  feature-name:        'rfc-0005-idempotent-canonical-quotient-verifier
  implementation-name: 'dual-syscall-zero-schizophrenia-quotient-verifier
  mode-type:           QuotientSyscallModeSymbol
  mode:                'strict-bit-zero-ulp
  verify-wave-ref:     verify-idempotent-quotient-wave
  digest-fn:           fnv1a-token-chain-digest
  project-draft-tree!: quotient-project-draft-tree!
  admit-match!:        quotient-admit-token-match!
  stats:               quotient-session-stats)

(.def (StrictIdentityNormalizer. self [CanonicalQuotientNormalizerBase.])
  mode:   'strict-bit-zero-ulp
  policy: 'strict
  create: make-strict-quotient-session)

(.def (BpeCanonicalQuotientNormalizer. self [CanonicalQuotientNormalizerBase.])
  mode:   'canonical-quotient-zero-ulp
  policy: 'prose-lexical
  create: make-bpe-quotient-session)
