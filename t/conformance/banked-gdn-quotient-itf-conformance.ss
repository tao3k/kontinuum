;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Anti-Confirmation-Bias ITF Differential Conformance Oracle:
;;; Replays concrete Quint ITF JSON trajectories generated from
;;; `dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt`
;;; directly against REAL production Gerbil Scheme modules:
;;;   - `:tao3k/kontinuum/runtime/wavefront/banked-gdn-pool`
;;;   - `:tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier`
;;;
;;; Verifies:
;;;   1. Exact step-for-step state equivalence on all 9 pool telemetry fields,
;;;      free-before-grow peak UMA ceiling (<= 512 MiB at every alloc callback),
;;;      and mandatory pre-Wave-0 prefix-blit guard.
;;;   2. Exact canonical quotient projection, idempotence, non-canonical draft
;;;      rejection, and sibling-order invariance (`[root, 1, 0]` vs `[root, 0, 1]`)
;;;      with zero duplicate `(parent, tok)` siblings.

(import (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/runtime/wavefront/banked-gdn-pool
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier)

(def +lane-bytes+ 53477376)

(def (jref obj key (default #f))
  (let* ((al (if (pair? obj) obj (json->alist obj)))
         (p  (assoc key al)))
    (if p (cdr p) default)))

(def (itf-int x)
  (cond
    ((integer? x) x)
    ((or (pair? x) (object? x))
     (let ((bi (jref x "#bigint" #f)))
       (if bi (string->number bi) (error "Unexpected ITF int object" x))))
    (else (error "Expected ITF int" x))))

(def (prog-sym prog-id)
  (cond
    ((fx= prog-id 1) 'prog-1)
    ((fx= prog-id 2) 'prog-2)
    (else #f)))

(def (stat-ref al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "Missing stat key" k))))

(def (assert-pool-match! step-idx st pool live-gpu-bytes live-gpu-count)
  (let* ((stats (banked-gdn-pool-stats pool))
         (exp-has    (jref st "hasBank"))
         (exp-prog   (prog-sym (itf-int (jref st "ownerProgId"))))
         (exp-capk   (itf-int (jref st "capK")))
         (exp-active (itf-int (jref st "activeBytes")))
         (exp-blit   (itf-int (jref st "blittedLanes")))
         (exp-allocs (itf-int (jref st "allocCount")))
         (exp-reuses (itf-int (jref st "reuseCount")))
         (exp-frees  (itf-int (jref st "freeCount")))
         (exp-peak   (itf-int (jref st "peakBytes")))
         (checks
          (list
           (list 'hasBank       exp-has    (stat-ref stats 'has-bank?))
           (list 'ownerProg     exp-prog   (banked-gdn-pool-owner-prog pool))
           (list 'capK          exp-capk   (stat-ref stats 'cap-k))
           (list 'activeBytes   exp-active (stat-ref stats 'active-bytes))
           (list 'blittedLanes  exp-blit   (stat-ref stats 'blitted-lanes))
           (list 'allocCount    exp-allocs (stat-ref stats 'allocs))
           (list 'reuseCount    exp-reuses (stat-ref stats 'reuses))
           (list 'freeCount     exp-frees  (stat-ref stats 'frees))
           (list 'peakBytes     exp-peak   (stat-ref stats 'peak-bytes))
           (list 'liveGpuBytes  exp-active live-gpu-bytes)
           (list 'liveGpuCount  (if exp-has 1 0) live-gpu-count))))
    (for-each
     (lambda (chk)
       (let ((fld (car chk)) (e (cadr chk)) (a (caddr chk)))
         (unless (equal? e a)
           (displayln "CONFORMANCE_MISMATCH step=" step-idx
                      " field=" fld " expected=" e " actual=" a)
           (exit 1))))
     checks)))

(def (assert-no-duplicate-siblings! step-idx toks pars v-n label)
  (do ((i 1 (fx+ i 1))) ((fx>= i v-n))
    (do ((j (fx+ i 1) (fx+ j 1))) ((fx>= j v-n))
      (when (and (fx= (s32vector-ref pars i) (s32vector-ref pars j))
                 (fx= (s32vector-ref toks i) (s32vector-ref toks j)))
        (displayln "CONFORMANCE_QUOTIENT_DUP_SIBLING step=" step-idx
                   " case=" label
                   " i=" i " j=" j
                   " par=" (s32vector-ref pars i)
                   " tok=" (s32vector-ref toks i))
        (exit 1)))))

(def (verify-quotient-step! step-idx cur qs)
  (let* ((winner (jref cur "lastFedWinner"))
         (staged (itf-int (jref cur "lastStagedTok")))
         (qmode  (jref cur "quotientMode")))
    (unless (quotient-verify-table-idempotent? qs)
      (displayln "CONFORMANCE_QUOTIENT_TABLE_NOT_IDEMPOTENT step=" step-idx)
      (exit 1))
    (when (and qmode (not (string=? winner "none")))
      (let ((norm-staged (quotient-normalize-token qs staged)))
        (unless (fx= norm-staged staged)
          (displayln "CONFORMANCE_QUOTIENT_NON_CANONICAL_STAGED step=" step-idx
                     " staged=" staged " norm=" norm-staged)
          (exit 1))
        ;; Canonical draft must admit matching equivalent target; non-canonical must reject.
        (let ((equiv-target (cond ((fx= staged 0) 1) ((fx= staged 2) 3) (else staged))))
          (unless (quotient-admit-token-match! qs staged equiv-target)
            (displayln "CONFORMANCE_QUOTIENT_ADMIT_FAILED step=" step-idx
                       " draft=" staged " target=" equiv-target)
            (exit 1))
          (unless (fx= equiv-target staged)
            (when (quotient-admit-token-match! qs equiv-target equiv-target)
              (displayln "CONFORMANCE_QUOTIENT_BYZANTINE_BYPASS step=" step-idx
                         " non-canonical-draft=" equiv-target)
              (exit 1)))))
      ;; Adversarial draft-tree projection order invariance: [root, non-canon, canon] vs [root, canon, non-canon]
      (let ((t-a (s32vector 5 1 0))
            (p-a (s32vector -1 0 0))
            (t-b (s32vector 5 0 1))
            (p-b (s32vector -1 0 0)))
        (quotient-project-draft-tree! qs t-a p-a 3)
        (assert-no-duplicate-siblings! step-idx t-a p-a 3 'non-canon-before-canon)
        (quotient-project-draft-tree! qs t-b p-b 3)
        (assert-no-duplicate-siblings! step-idx t-b p-b 3 'canon-before-non-canon)
        (displayln "[REFUTE-PROBE] kind=permutation id=canonical-quotient:sibling-order-invariance")))))

(def (probe-bpe-structural-quotient!)
  (let* ((pieces #(" " "  " "\n" "hello"))
         (bqs    (make-bpe-quotient-session 4 (lambda (t) (vector-ref pieces t)))))
    (unless (and (quotient-verify-table-idempotent? bqs)
                 (fx= (quotient-normalize-token bqs 0) 0)
                 (fx= (quotient-normalize-token bqs 1) 0)
                 (fx= (quotient-normalize-token bqs 2) 2)
                 (fx= (quotient-normalize-token bqs 3) 3))
      (displayln "CONFORMANCE_BPE_STRUCTURAL_QUOTIENT_MISMATCH"
                 " n0=" (quotient-normalize-token bqs 0)
                 " n1=" (quotient-normalize-token bqs 1)
                 " n2=" (quotient-normalize-token bqs 2)
                 " n3=" (quotient-normalize-token bqs 3))
      (exit 1)))
  ;; CLOS-MOP sub-prototype inheriting `StrictIdentityNormalizer.`'s `"ID:<piece>"`
  ;; `quotient-piece-key` under active `'whitespace-punct` policy: exercises the
  ;; `len >= 3` `"ID:"` sentinel skip guard directly!
  (let* ((sent-pieces #("same" "same" "x" "x"))
         (id-sub-norm (.o (:: @ [StrictIdentityNormalizer.]) policy: 'whitespace-punct))
         (sqs (make-bpe-quotient-session 4 (lambda (t) (vector-ref sent-pieces t))
                normalizer: id-sub-norm)))
    (unless (and (fx= (quotient-normalize-token sqs 0) 0)
                 (fx= (quotient-normalize-token sqs 1) 1)
                 (fx= (quotient-normalize-token sqs 2) 2)
                 (fx= (quotient-normalize-token sqs 3) 3))
      (displayln "CONFORMANCE_BPE_ID_SENTINEL_MISMATCH")
      (exit 1)))
  ;; Model-intrinsic embedding cosine quotient (`cos >= threshold` merges, orthogonal stays separate)
  (let* ((embs (vector (f32vector 1.0 0.0 0.0 0.0)
                       (f32vector 0.99 0.1 0.0 0.0)
                       (f32vector 0.0 1.0 0.0 0.0)))
         (eqs  (make-embedding-quotient-session 3 (lambda (t) (vector-ref embs t))
                 cosine-threshold-milli: 950)))
    (unless (and (quotient-verify-table-idempotent? eqs)
                 (fx= (quotient-normalize-token eqs 0) 0)
                 (fx= (quotient-normalize-token eqs 1) 0)
                 (fx= (quotient-normalize-token eqs 2) 2))
      (displayln "CONFORMANCE_EMBEDDING_COSINE_QUOTIENT_MISMATCH")
      (exit 1)))
  ;; List-form multi-member equivalence group `'(2 5 9)` MUST collapse all valid non-negative members to min-id 2
  (let ((lqs (make-equivalence-quotient-session 12 '((2 5 9 -1 99)))))
    (unless (and (quotient-verify-table-idempotent? lqs)
                 (fx= (quotient-normalize-token lqs 2) 2)
                 (fx= (quotient-normalize-token lqs 5) 2)
                 (fx= (quotient-normalize-token lqs 9) 2)
                 (fx= (quotient-normalize-token lqs 4) 4))
      (displayln "CONFORMANCE_LIST_EQUIVALENCE_GROUP_MISMATCH")
      (exit 1))))

(def (replay-trace! path)
  (let* ((doc    (call-with-input-file path read-json))
         (states (jref doc "states" '()))
         (pool   (create-banked-gdn-pool max-uma-bytes: +banked-gdn-pool-max-uma-bytes+))
         (qs     (make-equivalence-quotient-session 8 '((0 . 1) (2 . 3)) kl-limit-milli: 50))
         (live-gpu-bytes 0)
         (live-gpu-count 0)
         (alloc-fn
          (lambda (prog req-k)
            (let ((bytes (* req-k +lane-bytes+)))
              (set! live-gpu-bytes (+ live-gpu-bytes bytes))
              (set! live-gpu-count (+ live-gpu-count 1))
              (when (> live-gpu-bytes +banked-gdn-pool-max-uma-bytes+)
                (displayln "CONFORMANCE_UMA_SPIKE_VIOLATION live_bytes=" live-gpu-bytes
                           " max=" +banked-gdn-pool-max-uma-bytes+)
                (exit 1))
              (vector req-k 0 0 #f #f '() bytes))))
         (free-fn
          (lambda (prog bank)
            (let ((bytes (vector-ref bank 6)))
              (set! live-gpu-bytes (- live-gpu-bytes bytes))
              (set! live-gpu-count (- live-gpu-count 1))
              (when (or (< live-gpu-bytes 0) (< live-gpu-count 0))
                (displayln "CONFORMANCE_DOUBLE_FREE live_bytes=" live-gpu-bytes
                           " live_count=" live-gpu-count)
                (exit 1))))))
    (when (null? states)
      (displayln "CONFORMANCE_EMPTY_TRACE path=" path)
      (exit 1))
    (assert-pool-match! 0 (car states) pool live-gpu-bytes live-gpu-count)
    (let lp ((idx 1) (prev (car states)) (rest (cdr states)))
      (unless (null? rest)
        (let* ((cur       (car rest))
               (p-has     (jref prev "hasBank"))
               (c-has     (jref cur "hasBank"))
               (p-allocs  (itf-int (jref prev "allocCount")))
               (c-allocs  (itf-int (jref cur "allocCount")))
               (p-reuses  (itf-int (jref prev "reuseCount")))
               (c-reuses  (itf-int (jref cur "reuseCount")))
               (p-frees   (itf-int (jref prev "freeCount")))
               (c-frees   (itf-int (jref cur "freeCount")))
               (p-blit    (itf-int (jref prev "blittedLanes")))
               (c-blit    (itf-int (jref cur "blittedLanes")))
               (p-w0      (itf-int (jref prev "waveZeroRuns")))
               (c-w0      (itf-int (jref cur "waveZeroRuns")))
               (c-red     (jref cur "lastRejectedRed"))
               (c-prog    (prog-sym (itf-int (jref cur "ownerProgId"))))
               (c-capk    (itf-int (jref cur "capK")))
               (c-lw-prog (prog-sym (itf-int (jref cur "lastWaveProg"))))
               (c-lw-k    (itf-int (jref cur "lastWaveK"))))
          (cond
            ;; acquirePool (alloc miss or reuse hit)
            ((or (fx> c-allocs p-allocs) (fx> c-reuses p-reuses))
             (let ((req-k (if (fx> c-allocs p-allocs) c-capk (fxmin 2 c-capk))))
               (let-values (((bank reused?) (banked-gdn-pool-acquire! pool c-prog req-k alloc-fn free-fn)))
                 (unless (and bank (eq? reused? (fx> c-reuses p-reuses)))
                   (displayln "CONFORMANCE_ACQUIRE_MISMATCH step=" idx
                              " expected-reuse=" (fx> c-reuses p-reuses)
                              " actual-reuse=" reused?)
                   (exit 1)))))
            ;; releasePool
            ((and p-has (not c-has) (fx> c-frees p-frees))
             (banked-gdn-pool-release! pool free-fn))
            ;; runWaveZero
            ((fx> c-w0 p-w0)
             (unless (banked-gdn-pool-wave-zero-admissible? pool c-lw-prog c-lw-k)
               (displayln "CONFORMANCE_WAVE_ZERO_REJECTED step=" idx
                          " prog=" c-lw-prog " req-k=" c-lw-k)
               (exit 1))
             (banked-gdn-pool-mark-dirty! pool))
            ;; blitPrefixLanes
            ((and c-has (fx> c-blit 0) (not (fx= c-blit p-blit)))
             (banked-gdn-pool-mark-blitted! pool c-prog c-blit))
            ;; redRejectUnblittedWave: verify real pool rejects unblitted Wave 0!
            (c-red
             (let ((req-k (fxmin +banked-gdn-pool-max-lanes+ (fx+ p-blit 1))))
               (when (banked-gdn-pool-wave-zero-admissible? pool c-prog req-k)
                 (displayln "CONFORMANCE_RED_UNBLITTED_ADMITTED step=" idx
                            " blitted=" p-blit " req-k=" req-k)
                 (exit 1))))
            ;; federateWave or idempotent blitPrefixLanes(same lanes)
            (else
             (when (and c-has (fx> c-blit 0))
               (banked-gdn-pool-mark-blitted! pool c-prog c-blit))))
          (assert-pool-match! idx cur pool live-gpu-bytes live-gpu-count)
          (verify-quotient-step! idx cur qs)
          (lp (fx+ idx 1) cur (cdr rest)))))
    (probe-bpe-structural-quotient!)
    ;; Verify upper-bound UMA clamp, multi-token Byzantine digest folding & StrictIdentityNormalizer "ID:" guard.
    (let* ((clamped (create-banked-gdn-pool max-uma-bytes: (+ +banked-gdn-pool-max-uma-bytes+ 4096)))
           (qs-obs  (make-bpe-quotient-session 4 (lambda (t) (vector-ref '#("a" " a" "b" "c") t))))
           (qs-id   (make-bpe-quotient-session 2 (lambda (_) "x") normalizer: StrictIdentityNormalizer.))
           (h0      (canonical-quotient-session-byzantine-digest qs-obs)))
      (unless (= (banked-gdn-pool-max-uma-bytes clamped) +banked-gdn-pool-max-uma-bytes+)
        (displayln "CONFORMANCE_UMA_CLAMP_FAILED got=" (banked-gdn-pool-max-uma-bytes clamped))
        (exit 1))
      (unless (= (quotient-normalize-token qs-id 1) 1)
        (displayln "CONFORMANCE_ID_PREFIX_GUARD_FAILED")
        (exit 1))
      (quotient-session-observe-tokens! qs-obs (s32vector 7 11 19) 3)
      (when (= h0 (canonical-quotient-session-byzantine-digest qs-obs))
        (displayln "CONFORMANCE_OBSERVE_TOKENS_NOOP")
        (exit 1)))
    (displayln "BANKED_GDN_QUOTIENT_ITF_CONFORMANCE_OK steps=" (length states))))

(def (main . args)
  (when (null? args)
    (displayln "usage: banked-gdn-quotient-itf-conformance.ss <trace.itf.json>")
    (exit 2))
  (replay-trace! (car args)))
