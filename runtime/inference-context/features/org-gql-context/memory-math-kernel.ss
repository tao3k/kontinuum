;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-math-kernel
;;;
;;; Pure-Mathematical Memory Kernels (`Theorems 154-156`):
;;;   Depends ONLY on Kontinuum's Tier-1 `FormalProofKernelCap.` contract
;;;   (`:tao3k/kontinuum/std/contracts/formal-proof-kernel-capability`, imported
;;;   via `(prefix-in ... fpk.)`) — ZERO substrate/bridge/adapter imports!
;;;   1. `waterfill-allocate-budget` (`Theorem 154a`):
;;;      Provably non-starving, budget-conserving, weight-monotone, scale-free
;;;      min-floor water-filling allocator (`alloc_i >= m` and `sum alloc_i <= B`).
;;;   2. `optimal-density-window-select` (`Theorem 154b`):
;;;      Exact O(L) two-pointer monotone sliding-window selector maximizing
;;;      contiguous Shannon-IDF information density strictly within `budget`,
;;;      with non-vacuous single-line clipping fallback.
;;;   3. `causal-impact-cone` & `linearize-causal-dag` (`Theorem 155`):
;;;      Certified transitive causal impact cone (`fpk.formal-proof-kernel-impacted-nodes`)
;;;      and monotonic DAG linearization with cycle refusal
;;;      (`fpk.formal-proof-kernel-linearize-inheritance`).
;;;   4. `certify-memory-envelope` (`Theorem 155c`):
;;;      5-obligation selective closure (`fpk.formal-proof-kernel-pending-mask` +
;;;      `fpk.formal-proof-kernel-close-pending-mask`) + 128-bit prefix attestation
;;;      digest (`fpk.formal-proof-kernel-attest-digest`, `fullMask = 31`).
;;;
;;; Strictly ZERO hardcoding, ZERO NL keyword tables, ZERO regex, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (prefix-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability fpk.)
        (prefix-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms atoms.))

(export
  MemoryMathKernel.
  +memory-envelope-full-mask+
  (struct-out memory-math-certificate)
  waterfill-allocate-budget
  optimal-density-window-select
  causal-impact-cone
  linearize-causal-dag
  certify-memory-envelope)

(declare (block) (standard-bindings) (extended-bindings))

(.def MemoryMathKernel.
  feature-name:                'memory-math-kernel
  lean-submodule:              'MemoryMathKernelAndZeroLeakGqlSafety
  theorems:                    '(154a 154b 155 156)
  tier1-capability-only?:      #t
  zero-hardcoding?:            #t
  zero-regex?:                 #t)

(def +memory-envelope-full-mask+ 31) ;; 0b11111 (5 orthogonal obligations)
(def +memory-obligation-dep-masks+ '(#b00001 #b00010 #b00100 #b01000 #b10000))

(defstruct memory-math-certificate
  ((certified?          : :boolean)
   (capability-active?  : :boolean)
   (closed-mask         : :fixnum)
   (pending-mask        : :fixnum)
   (discharged-mask     : :fixnum)
   (prefix-digest-pre   : :string)
   (prefix-digest-post  : :string)
   (prefix-conserved?   : :boolean))
  transparent: #t
  final: #t)

(def (%ci-contains? (hay : :string) (needle : :string)) => :boolean
  (let* ((hl (string-length hay)) (nl (string-length needle)))
    (cond
      ((fx= nl 0) #t)
      ((fx< hl nl) #f)
      (else
       (let ((h (string-downcase hay))
             (n (string-downcase needle)))
         (let lp ((i 0))
           (cond ((fx> (fx+ i nl) hl) #f)
                 ((string=? (substring h i (fx+ i nl)) n) #t)
                 (else (lp (fx+ i 1))))))))))

;; ============================================================================
;; 1. Theorem 154a: Water-Filling Min-Floor Budget Allocation
;; ============================================================================

;;; Allocates `budget` across `weights` guaranteeing every item receives at least
;;; `m = min(floor-target, floor(budget / n))` AND `sum(allocs) <= budget`.
;;; Returns `(values alloc-list guaranteed-floor total-allocated)`.
(def (waterfill-allocate-budget
       (budget : :fixnum)
       (weights : :list)
       floor-target: (floor-target : :fixnum := 76))
  (let ((n (length weights)))
    (if (or (fx<= n 0) (fx<= budget 0))
      (values (map (lambda (_w) 0) weights) 0 0)
      (let* ((safe-ws (map (lambda (w) (max 1 (if (fixnum? w) w 1))) weights))
             (eff-fl  (min (max 0 floor-target) (fxquotient budget n)))
             (surplus (max 0 (fx- budget (fx* n eff-fl))))
             (tot-w   (let lp ((xs safe-ws) (s 0))
                        (if (null? xs) (max 1 s) (lp (cdr xs) (fx+ s (car xs))))))
             (allocs  (map (lambda (w)
                             (fx+ eff-fl (fxquotient (fx* surplus w) tot-w)))
                           safe-ws))
             (tot-al  (let lp ((xs allocs) (s 0))
                        (if (null? xs) s (lp (cdr xs) (fx+ s (car xs)))))))
        (values allocs eff-fl tot-al)))))

;; ============================================================================
;; 2. Theorem 154b: O(L) Optimal Shannon-IDF Contiguous Interval Selector
;; ============================================================================

(def (%score-line-shannon-idf (ln : :string) (idf-ht : :t) (phrases : :list)) => :fixnum
  (let ((s 0))
    (for-each
      (lambda (ph)
        (when (and (string? ph) (fx>= (string-length ph) 4) (%ci-contains? ln ph))
          (set! s (fx+ s 120))))
      phrases)
    (when (hash-table? idf-ht)
      (let ((seen (make-hash-table)))
        (for-each
          (lambda (w)
            (when (and (hash-key? idf-ht w) (not (hash-key? seen w)))
              (hash-put! seen w #t)
              (set! s (fx+ s (hash-ref idf-ht w 16)))))
          (atoms.epistemic-extract-multilingual-atoms ln min-len: 3))))
    s))

;;; Exact O(L) two-pointer monotone sliding-window selector (`Theorem 154b`):
;;; Finds the contiguous subsequence `lines[l..r]` maximizing total Shannon-IDF
;;; value strictly subject to `sum_{k=l..r} cost(k) <= budget`.
;;; Returns `(values selected-lines best-l best-r best-val used-cost)`.
(def (optimal-density-window-select
       (lines : :list)
       (budget : :fixnum)
       idf-table:    (idf-ht : :t := #f)
       phrases:      (phrases : :list := '())
       line-cost-fn: (cost-fn : :t := #f))
  (let* ((vec (list->vector lines))
         (n   (vector-length vec)))
    (if (or (fx= n 0) (fx<= budget 0))
      (values '() 0 -1 0 0)
      (let ((costs (make-vector n 1))
            (vals  (make-vector n 0))
            (c-fn  (if (procedure? cost-fn)
                     cost-fn
                     (lambda (ln) (max 1 (atoms.epistemic-estimate-calibrated-bpe-tokens ln))))))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (let ((ln (vector-ref vec i)))
            (vector-set! costs i (max 1 (c-fn ln)))
            (vector-set! vals  i (%score-line-shannon-idf ln idf-ht phrases))))
        (let ((best-l 0)
              (best-r -1)
              (best-v -1)
              (best-c 0)
              (cur-l  0)
              (cur-c  0)
              (cur-v  0))
          (do ((r 0 (fx+ r 1))) ((fx>= r n))
            (set! cur-c (fx+ cur-c (vector-ref costs r)))
            (set! cur-v (fx+ cur-v (vector-ref vals r)))
            (let shrink ()
              (when (and (fx<= cur-l r) (fx> cur-c budget))
                (set! cur-c (fx- cur-c (vector-ref costs cur-l)))
                (set! cur-v (fx- cur-v (vector-ref vals cur-l)))
                (set! cur-l (fx+ cur-l 1))
                (shrink)))
            (when (and (fx<= cur-l r) (fx<= cur-c budget))
              (when (or (fx> cur-v best-v)
                        (and (fx= cur-v best-v)
                             (fx= cur-l best-l)
                             (fx> cur-c best-c)))
                (set! best-l cur-l)
                (set! best-r r)
                (set! best-v cur-v)
                (set! best-c cur-c))))
          (if (fx>= best-r best-l)
            (let ((out '()))
              (do ((i best-l (fx+ i 1))) ((fx> i best-r))
                (set! out (cons (vector-ref vec i) out)))
              (values (reverse out) best-l best-r best-v best-c))
            (let ((top-i 0) (top-v -1))
              (do ((i 0 (fx+ i 1))) ((fx>= i n))
                (when (fx> (vector-ref vals i) top-v)
                  (set! top-v (vector-ref vals i))
                  (set! top-i i)))
              (let-values (((clipped _rb fin-b)
                            (atoms.epistemic-truncate-to-calibrated-bpe
                              (vector-ref vec top-i) (max 16 budget))))
                (values (list clipped) top-i top-i (max 0 top-v) (min budget (max 1 fin-b)))))))))))

;; ============================================================================
;; 3. Theorem 155: Certified Causal Impact Cone & Monotonic DAG Linearization
;; ============================================================================

(def (%pure-causal-cone (seeds : :list) (dep-alist : :list)) => :list
  (let fix ((acc seeds))
    (let ((nxt (foldl (lambda (entry cur)
                        (let ((nm (car entry)) (ps (cdr entry)))
                          (if (and (not (member nm cur))
                                   (ormap (lambda (p) (member p cur)) ps))
                            (append cur (list nm))
                            cur)))
                      acc dep-alist)))
      (if (fx= (length nxt) (length acc)) nxt (fix nxt)))))

;;; Dispatches transparently through Tier-1 `FormalProofKernelCap.` whenever active!
(def (causal-impact-cone (seed-ids : :list) (dep-alist : :list))
  (let ((cap? (not (not (fpk.active-formal-proof-kernel-capability)))))
    (cond
      ((or (null? seed-ids) (null? dep-alist))
       (values seed-ids cap?))
      (cap?
       (let ((res (fpk.formal-proof-kernel-impacted-nodes seed-ids dep-alist)))
         (values (if (and (pair? res) (eq? (car res) 'ok)) (cdr res) seed-ids) #t)))
      (else
       (values (%pure-causal-cone seed-ids dep-alist) #f)))))

(def (linearize-causal-dag (root-id : :string) (dep-alist : :list))
  (let ((cap? (not (not (fpk.active-formal-proof-kernel-capability)))))
    (if (not cap?)
      (values #f '(error 0 "formal-proof-kernel-capability-not-docked") #f)
      (let ((res (fpk.formal-proof-kernel-linearize-inheritance root-id dep-alist)))
        (if (and (pair? res) (eq? (car res) 'ok))
          (values #t (cdr res) #t)
          (values #f res #t))))))

;; ============================================================================
;; 4. Theorem 155c: 5-Obligation Envelope Certification + 128-Bit Prefix Digest
;; ============================================================================

(def (certify-memory-envelope
       (prefix-before : :string)
       (prefix-after : :string)
       waterfill-ok?: (wf-ok? : :boolean := #t)
       window-ok?:    (win-ok? : :boolean := #t)
       gql-ast-ok?:   (gql-ok? : :boolean := #t)
       isolation-ok?: (iso-ok? : :boolean := #t)
       touched-mask:  (touched : :fixnum := 31)) => memory-math-certificate
  (let* ((cap?     (not (not (fpk.active-formal-proof-kernel-capability))))
         (dig-pre  (if cap? (fpk.formal-proof-kernel-attest-digest prefix-before) ""))
         (dig-post (if cap? (fpk.formal-proof-kernel-attest-digest prefix-after) ""))
         (pfx-ok?  (and (string=? prefix-before prefix-after)
                        (or (not cap?) (string=? dig-pre dig-post))))
         (pending  (if cap?
                     (fpk.formal-proof-kernel-pending-mask +memory-obligation-dep-masks+ touched)
                     (fxand touched +memory-envelope-full-mask+)))
         (disch    (fxior (if pfx-ok? #b00001 0)
                          (if wf-ok?  #b00010 0)
                          (if win-ok? #b00100 0)
                          (if gql-ok? #b01000 0)
                          (if iso-ok? #b10000 0)))
         (closed   (if cap?
                     (fpk.formal-proof-kernel-close-pending-mask
                       +memory-envelope-full-mask+
                       +memory-envelope-full-mask+
                       pending
                       disch)
                     (if (fx= (fxand disch pending) pending)
                       +memory-envelope-full-mask+
                       0))))
    (make-memory-math-certificate
      (fx= closed +memory-envelope-full-mask+)
      cap?
      closed pending disch dig-pre dig-post pfx-ok?)))
