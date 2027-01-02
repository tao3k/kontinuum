;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Opt-In RFC-0005 Dim I-B Zero-Hardcoding Idempotent Canonical Quotient-Space
;;; Verifier (`runtime/epistemic-collapse/canonical-quotient-verifier.ss`, 01.05 / REQ-RFC-0005-2).
;;;
;;; Architectural Guarantees (Rule 4a Zero Hardcoding + Lean Theorem 51 & [RED-NEG 49]):
;;;   - ZERO hardcoded natural-language word lists or language-specific dictionaries!
;;;   - Strictly separates default `strict-bit-zero-ulp` (`N = id`, zero overhead)
;;;     from opt-in `canonical-quotient-zero-ulp` (`H(Y / ~)`).
;;;   - Supports three 100% language-agnostic, data-driven quotient constructions:
;;;       1. `BpeStructuralQuotientNormalizer.` (`'whitespace-punct`): pure BPE/Unicode
;;;          surface algebra (exact duplicate decoded pieces, ASCII whitespace runs,
;;;          typographic punctuation -> ASCII).
;;;       2. `EquivalencePartitionNormalizer.` (`make-equivalence-quotient-session`):
;;;          union-find transitive closure -> minimum token ID `min_id` over arbitrary
;;;          caller/Datalog/ontology token-ID equivalence pairs or classes.
;;;       3. `ModelEmbeddingQuotientNormalizer.` (`make-embedding-quotient-session`):
;;;          union-find transitive closure -> `min_id` derived directly from the target
;;;          model's own embedding/LM-Head cosine geometry (`cos(v_i, v_j) >= tau`).
;;;       4. Open POO + CLOS-MOP `CanonicalQuotientNormalizerBase.` (`quotient-piece-key`)
;;;          for domain-specific surface projection resolved ONCE at table-build time
;;;          (`0 ns` per-token hot-loop overhead!).
;;;   - Enforces RFC-0005 Gap-Free Law 1B on every wave (`N(N(t)) == N(t)`, `N(t) <= t`,
;;;     `0` KV rewrite waves, `0` state-transcript schizophrenia, exact FNV-1a parity).
;;;   - Pure Gerbil Scheme + native POO/CLOS-MOP (`slot-observation` safe):
;;;     ZERO C/FFI, ZERO `Any`, ZERO raw locks, ZERO top-level raw `box` globals.

(import (only-in :clan/poo/object .def .o .@ .cc)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 QuotientSyscallModeSymbol
                 fnv1a-token-chain-digest
                 verify-idempotent-quotient-wave) :std/sync/atomic)

(export
  (struct-out canonical-quotient-session)
  make-strict-quotient-session
  make-bpe-quotient-session
  make-equivalence-quotient-session
  make-embedding-quotient-session
  quotient-session-active?
  quotient-normalize-token
  quotient-token-idempotent?
  quotient-verify-table-idempotent?
  quotient-project-draft-tree!
  quotient-admit-token-match!
  quotient-session-observe-tokens!
  quotient-session-reset!
  quotient-session-stats
  quotient-piece-key              quotient-piece-key$clos-generic
  CanonicalQuotientNormalizerBase.
  StrictIdentityNormalizer.
  BpeStructuralQuotientNormalizer.
  BpeCanonicalQuotientNormalizer.
  EquivalencePartitionNormalizer.
  ModelEmbeddingQuotientNormalizer. canonical-quotient-verifier-fault-count reset-canonical-quotient-verifier-fault-count!)
(def *canonical-quotient-verifier-fault-count* (make-atomic-fxbox 0)) (def (canonical-quotient-verifier-fault-count) => :fixnum (atomic-fxbox-ref *canonical-quotient-verifier-fault-count* (memory-order acquire))) (def (reset-canonical-quotient-verifier-fault-count!) => :void (atomic-fxbox-set! *canonical-quotient-verifier-fault-count* 0 (memory-order release)) (void)) (def (%canonical-quotient-verifier-record-fault-empty-str! _e) => :string (atomic-fxbox-fetch-add! *canonical-quotient-verifier-fault-count* 1 (memory-order relaxed)) "")

(def +fnv1a-offset-basis+ 1469598103934665603)
(def +fnv1a-prime+        1099511628211)

(def (%fnv1a-step (h : :integer) (tok : :fixnum)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and tok #xFFFFFFFF)) +fnv1a-prime+)
               #x7FFFFFFFFFFFFFFF))

;; Pure BPE / Unicode structural surface key (`0` natural-language word lists!):
;;   - Collapses pure ASCII whitespace runs (`" "`/`"  "`/`"\t"` -> `WS:SP`, CR/LF -> `WS:NL`).
;;   - Normalizes Unicode typographic quotes/dashes to ASCII canonical punctuation.
;;   - Maps every other non-empty piece to `"EXACT:" + s` so duplicate BPE token IDs
;;     decoding to identical UTF-8 strings collapse to `min_id`, while distinct strings
;;     remain strict fixed points (`N(t) == t`) across ALL languages & scripts!
(def (%structural-bpe-piece-key (s : :string)) => :string
  (let ((n (string-length s)))
    (cond
      ((fx= n 0) "")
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
      ((or (string=? s "\x201C;") (string=? s "\x201D;")) "PUNCT:\"")
      ((or (string=? s "\x2018;") (string=? s "\x2019;")) "PUNCT:'")
      ((or (string=? s "\x2014;") (string=? s "\x2013;") (string=? s "--")) "PUNCT:-")
      (else (string-append "EXACT:" s)))))

;; Deterministic min-ID Union-Find (`Lean Theorem 51` & `[RED-NEG 49]`):
;; Every union attaches the larger root under the smaller root, followed by full
;; path compression, guaranteeing `N(N(t)) == N(t)` and `N(t) <= t` unconditionally!
(def (%uf-find! (par : :s32vector) (x : :fixnum)) => :fixnum
  (let ((r (let lp ((cur x))
             (let ((p (s32vector-ref par cur)))
               (if (fx= p cur) cur (lp p))))))
    (let comp ((cur x))
      (let ((p (s32vector-ref par cur)))
        (unless (fx= p r)
          (s32vector-set! par cur r)
          (comp p))))
    r))

(def (%uf-union-min! (par : :s32vector) (a : :fixnum) (b : :fixnum)) => :void
  (let ((ra (%uf-find! par a))
        (rb (%uf-find! par b)))
    (cond
      ((fx< ra rb) (s32vector-set! par rb ra))
      ((fx< rb ra) (s32vector-set! par ra rb))))
  (void))

(def (%uf-finalize-min-id-table! (par : :s32vector) (V : :fixnum)) => :fixnum
  (let ((coll 0))
    (do ((t 0 (fx+ t 1))) ((fx>= t V) coll)
      (let ((r (%uf-find! par t)))
        (s32vector-set! par t r)
        (unless (fx= r t)
          (set! coll (fx+ coll 1)))))))

(defstruct canonical-quotient-session
  ((mode                 : :symbol)     ;; `'strict-bit-zero-ulp` | `'canonical-quotient-zero-ulp`
   (policy               : :symbol)     ;; `'strict` | `'whitespace-punct` | `'data-equivalence` | `'model-embedding` | custom
   (vocab-size           : :fixnum)
   (canon-table          : :s32vector)  ;; `N(t)`: strictly idempotent `N(N(t)) == N(t)` & `N(t) <= t`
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

;; Build an O(1) strictly idempotent BPE structural quotient table from any live
;; tokenizer's `decode-tok-fn : (tok-id) -> string` (`0` hardcoded word lists!).
;; Optional `normalizer:` accepts ANY POO subclass of `CanonicalQuotientNormalizerBase.`
;; whose CLOS-MOP `quotient-piece-key` method computes equivalence keys ONCE at table
;; build time (`0 ns` per-token decode overhead!).
(def (make-bpe-quotient-session (vocab-size : :fixnum)
                                decode-tok-fn
                                policy:         (policy : :symbol := 'whitespace-punct)
                                kl-limit-milli: (kl-limit-milli : :fixnum := 50)
                                max-scan:       (max-scan : :fixnum := 0)
                                normalizer:     (normalizer #f))
  => canonical-quotient-session
  (let* ((V       (fxmax 0 vocab-size))
         (lim     (if (and (fx> max-scan 0) (fx< max-scan V)) max-scan V))
         (tbl     (make-s32vector V 0))
         (seen    (make-hash-table))
         (eff-pol (if normalizer (.@ normalizer policy) policy))
         (custom? (and normalizer
                       (not (eq? normalizer CanonicalQuotientNormalizerBase.))
                       (not (eq? normalizer StrictIdentityNormalizer.))
                       (not (eq? normalizer BpeStructuralQuotientNormalizer.))
                       (not (eq? normalizer BpeCanonicalQuotientNormalizer.)))))
    (do ((t 0 (fx+ t 1))) ((fx>= t V))
      (s32vector-set! tbl t t))
    (unless (eq? eff-pol 'strict)
      (do ((t 0 (fx+ t 1))) ((fx>= t lim))
        (let* ((piece (with-catch %canonical-quotient-verifier-record-fault-empty-str! (lambda () (decode-tok-fn t))))
               (key   (if (string? piece)
                        (if custom?
                          (:- (quotient-piece-key normalizer piece) :string)
                          (%structural-bpe-piece-key piece))
                        "")))
          (when (and (fx> (string-length key) 0)
                     (not (and (fx>= (string-length key) 3)
                               (char=? (string-ref key 0) #\I)
                               (char=? (string-ref key 1) #\D)
                               (char=? (string-ref key 2) #\:))))
            (let ((rep (hash-get seen key)))
              (if rep
                (%uf-union-min! tbl t (:- rep :fixnum))
                (hash-put! seen key t)))))))
    (let ((coll (%uf-finalize-min-id-table! tbl V)))
      (make-canonical-quotient-session
        'canonical-quotient-zero-ulp eff-pol V tbl coll
        (fxmax 0 kl-limit-milli) 0 0 0 0 0 +fnv1a-offset-basis+))))

;; Build a zero-hardcoding idempotent quotient session from arbitrary data-driven
;; token-ID equivalence pairs `(t1 . t2)` or classes `(t1 t2 ...)` (e.g. from a
;; Datalog KB, domain ontology, or offline geometry pass) via min-ID Union-Find
;; (`Lean Theorem 51` & `[RED-NEG 49]`).
(def (make-equivalence-quotient-session (vocab-size : :fixnum)
                                        (equivalence-groups : :list)
                                        kl-limit-milli: (kl-limit-milli : :fixnum := 50)
                                        policy:         (policy : :symbol := 'data-equivalence))
  => canonical-quotient-session
  (let* ((V   (fxmax 0 vocab-size))
         (tbl (make-s32vector V 0)))
    (do ((t 0 (fx+ t 1))) ((fx>= t V))
      (s32vector-set! tbl t t))
    (for-each
      (lambda (grp)
        (cond
          ((and (pair? grp) (fixnum? (car grp)) (fixnum? (cdr grp)))
           (let ((a (:- (car grp) :fixnum))
                 (b (:- (cdr grp) :fixnum)))
             (when (and (fx>= a 0) (fx< a V) (fx>= b 0) (fx< b V))
               (%uf-union-min! tbl a b))))
          ((and (pair? grp) (list? grp))
           (let ((head (car grp)))
             (when (and (fixnum? head) (fx>= head 0) (fx< head V))
               (for-each
                 (lambda (m)
                   (when (and (fixnum? m) (fx>= m 0) (fx< m V))
                     (%uf-union-min! tbl (:- head :fixnum) (:- m :fixnum))))
                 (cdr grp)))))))
      equivalence-groups)
    (let ((coll (%uf-finalize-min-id-table! tbl V)))
      (make-canonical-quotient-session
        'canonical-quotient-zero-ulp policy V tbl coll
        (fxmax 0 kl-limit-milli) 0 0 0 0 0 +fnv1a-offset-basis+))))

(def (%f32-cosine-milli (u : :f32vector) (v : :f32vector)) => :fixnum
  (let ((n (fxmin (f32vector-length u) (f32vector-length v))))
    (if (fx<= n 0)
      0
      (let lp ((i 0) (dot 0.0) (nu 0.0) (nv 0.0))
        (if (fx>= i n)
          (let ((den (flsqrt (fl* nu nv))))
            (if (fl<= den 1e-12)
              0
              (inexact->exact (flround (fl* 1000.0 (fl/ dot den))))))
          (let ((a (f32vector-ref u i))
                (b (f32vector-ref v i)))
            (lp (fx+ i 1)
                (fl+ dot (fl* a b))
                (fl+ nu (fl* a a))
                (fl+ nv (fl* b b)))))))))

;; Build a model-intrinsic, 100% language-agnostic quotient session directly from
;; the target model's own embedding/LM-Head `f32vector` rows (`cos(v_i, v_j) >= tau`,
;; optionally restricted by a caller predicate `(same-boundary-fn ti tj)`).
;; Uses min-ID Union-Find closure so `N(N(t)) == N(t)` holds unconditionally!
(def (make-embedding-quotient-session (vocab-size : :fixnum)
                                      get-vec-fn
                                      candidate-ids:          (candidate-ids #f)
                                      cosine-threshold-milli: (cosine-threshold-milli : :fixnum := 920)
                                      same-boundary-fn:       (same-boundary-fn #f)
                                      kl-limit-milli:         (kl-limit-milli : :fixnum := 50))
  => canonical-quotient-session
  (let* ((V   (fxmax 0 vocab-size))
         (tbl (make-s32vector V 0))
         (cands (cond
                  ((vector? candidate-ids) candidate-ids)
                  ((list? candidate-ids) (list->vector candidate-ids))
                  (else (let ((v (make-vector V 0)))
                          (do ((i 0 (fx+ i 1))) ((fx>= i V) v)
                            (vector-set! v i i))))))
         (nc    (vector-length cands))
         (vecs  (make-vector nc #f)))
    (do ((t 0 (fx+ t 1))) ((fx>= t V))
      (s32vector-set! tbl t t))
    (do ((i 0 (fx+ i 1))) ((fx>= i nc))
      (let ((tid (vector-ref cands i)))
        (when (and (fixnum? tid) (fx>= tid 0) (fx< tid V))
          (let ((fv (get-vec-fn tid)))
            (when (f32vector? fv)
              (vector-set! vecs i fv))))))
    (do ((i 0 (fx+ i 1))) ((fx>= i nc))
      (let ((vi (vector-ref vecs i)))
        (when vi
          (let ((ti (:- (vector-ref cands i) :fixnum)))
            (do ((j (fx+ i 1) (fx+ j 1))) ((fx>= j nc))
              (let ((vj (vector-ref vecs j)))
                (when vj
                  (let ((tj (:- (vector-ref cands j) :fixnum)))
                    (when (and (or (not (procedure? same-boundary-fn))
                                   (same-boundary-fn ti tj))
                               (fx>= (%f32-cosine-milli vi vj) cosine-threshold-milli))
                      (%uf-union-min! tbl ti tj))))))))))
    (let ((coll (%uf-finalize-min-id-table! tbl V)))
      (make-canonical-quotient-session
        'canonical-quotient-zero-ulp 'model-embedding V tbl coll
        (fxmax 0 kl-limit-milli) 0 0 0 0 0 +fnv1a-offset-basis+))))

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
              ((let ((r (s32vector-ref q.canon-table t)))
                 (and (fx>= r 0) (fx< r len)
                      (fx<= r t)
                      (fx= (s32vector-ref q.canon-table r) r)))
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
              (let ((pi (s32vector-ref pars i)))
                (unless (let dup? ((j 1))
                          (and (fx< j v-n)
                               (or (and (not (fx= j i))
                                        (fx= (s32vector-ref pars j) pi)
                                        (fx= (s32vector-ref toks j) can))
                                   (dup? (fx+ j 1)))))
                  (s32vector-set! toks i can)
                  (set! proj (fx+ proj 1))
                  (set! q.projected-draft-toks (fx+ q.projected-draft-toks 1)))))))))))

;; Live commit-time quotient match predicate for `emmu-kv-commit-greedy-path!`
;; (Lean 4 Theorem 42).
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
;; Composable POO + CLOS-MOP Prototypes (`RFC-0005` Zero-Hardcoding Contract)
;; ---------------------------------------------------------------------------

(.def (CanonicalQuotientNormalizerBase. self [AlgorithmEngineBase. ReactiveConfigLensMixin.])
  feature-name:        'rfc-0005-idempotent-canonical-quotient-verifier
  implementation-name: 'zero-hardcoding-dual-syscall-quotient-verifier
  mode-type:           QuotientSyscallModeSymbol
  mode:                'strict-bit-zero-ulp
  policy:              'strict
  verify-wave-ref:     verify-idempotent-quotient-wave
  digest-fn:           fnv1a-token-chain-digest
  project-draft-tree!: quotient-project-draft-tree!
  admit-match!:        quotient-admit-token-match!
  stats:               quotient-session-stats)

(.def (StrictIdentityNormalizer. self [CanonicalQuotientNormalizerBase.])
  mode:   'strict-bit-zero-ulp
  policy: 'strict
  create: make-strict-quotient-session)

(.def (BpeStructuralQuotientNormalizer. self [CanonicalQuotientNormalizerBase.])
  feature-name:        'rfc-0005-bpe-structural-surface-quotient-verifier
  implementation-name: 'zero-hardcoding-bpe-surface-algebra-quotient-verifier
  mode:                'canonical-quotient-zero-ulp
  policy:              'whitespace-punct
  create:              make-bpe-quotient-session)

(.def (BpeCanonicalQuotientNormalizer. self [BpeStructuralQuotientNormalizer.]))

(.def (EquivalencePartitionNormalizer. self [CanonicalQuotientNormalizerBase.])
  feature-name:        'rfc-0005-data-equivalence-partition-quotient-verifier
  implementation-name: 'min-id-union-find-equivalence-quotient-verifier
  mode:                'canonical-quotient-zero-ulp
  policy:              'data-equivalence
  create:              make-equivalence-quotient-session)

(.def (ModelEmbeddingQuotientNormalizer. self [CanonicalQuotientNormalizerBase.])
  feature-name:        'rfc-0005-model-intrinsic-embedding-quotient-verifier
  implementation-name: 'cosine-geometry-union-find-embedding-quotient-verifier
  mode:                'canonical-quotient-zero-ulp
  policy:              'model-embedding
  create:              make-embedding-quotient-session)

(.defgeneric quotient-piece-key (normalizer piece))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (e (prototype BpeStructuralQuotientNormalizer.)))
      (qualifier policy-append)
      '(zero-hardcoding-bpe-structural-quotient language-agnostic-surface-algebra))

    (.defmethod (engine-capabilities (e (prototype EquivalencePartitionNormalizer.)))
      (qualifier policy-append)
      '(zero-hardcoding-union-find-min-id-quotient))

    (.defmethod (engine-capabilities (e (prototype ModelEmbeddingQuotientNormalizer.)))
      (qualifier policy-append)
      '(model-intrinsic-embedding-geometry-quotient))

    (.defmethod (quotient-piece-key (n (prototype CanonicalQuotientNormalizerBase.)) piece)
      (%structural-bpe-piece-key (:- piece :string)))

    (.defmethod (quotient-piece-key (n (prototype StrictIdentityNormalizer.)) piece)
      (string-append "ID:" (:- piece :string)))))
