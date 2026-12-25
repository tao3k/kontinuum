;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Causal Anti-Collapse Signal Math, Zero-Allocation Stamped Scratchpad,
;;; and Induction-Head Suffix-Echo Ban Extraction
;;; (`reasoning/evolution/features/causal-anti-collapse/signals.ss`).

(import (only-in :tao3k/kontinuum/reasoning/evidence/confidence-gradient
                 evidence-make-confidence-gradient)
        "types.ss"
        "policy-spec.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  +causal-tau-escalate-milli+
  +causal-tau-close-think-milli+
  +causal-tau-hard-stop-milli+
  +causal-hard-stall-limit+
  +causal-collapse-debt-limit+
  +causal-tok-ring-cap+
  +causal-scratch-slots+
  +causal-scratch-mask+
  +causal-stamp-wrap-limit+
  +causal-confirmed-attractor-delta+
  +causal-lyapunov-stall-delta+
  +causal-soft-warning-delta+
  +causal-hysteresis-min-margin+
  +causal-hysteresis-cooldown+
  +causal-k-max-default+
  causal-skeleton-normalize
  causal-decaying-repulsion-delta
  %clause-boundary-char?
  %string-ends-clause?
  %tok-action-sym
  %make-fresh-grad
  causal-clause-genuinely-novel?
  causal-clause-fuzzy-collapse?
  causal-next-collapse-debt
  causal-classify-regime
  causal-liveness-hard-stop?
  %ring-tok-at
  %pack-trigram57
  %pack-bigram38
  %cac-scratch-reset!
  %cac-scratch-hash
  %cac-scratch-insert-new?!
  %cac-scratch-contains?
  %compute-window-d3-bp!
  %cac-get-d3-and-r32-bp!
  %popcount16
  %compute-clause-novel-bigram-bp!
  %suffix-matches?
  causal-anti-collapse-extract-suffix-echo-bans
  causal-anti-collapse-extract-subspace-bans)

(def +causal-tau-escalate-milli+     500)
(def +causal-tau-close-think-milli+  1200)
(def +causal-tau-hard-stop-milli+    2400)
(def +causal-hard-stall-limit+       5)
(def +causal-collapse-debt-limit+    24)
(def +causal-tok-ring-cap+           192)
(def +causal-scratch-slots+          512)
(def +causal-scratch-mask+           511)
(def +causal-stamp-wrap-limit+       1073741823)
(def +causal-confirmed-attractor-delta+ 14.0)
(def +causal-lyapunov-stall-delta+   7.5)
(def +causal-soft-warning-delta+     3.0)
(def +causal-hysteresis-min-margin+  200)
(def +causal-hysteresis-cooldown+    2)
(def +causal-k-max-default+          4096)

;; Strip contiguous ASCII/fullwidth digits into a single `#` placeholder so
;; template-incrementing loops (`L1-s29-s30-s31`, `### 4 -> ### 5 -> ### 6`)
;; collapse onto the same structural skeleton digest even when raw token IDs differ.
(def (causal-skeleton-normalize (s : :string)) => :string
  (let* ((n (string-length s))
         (os (open-output-string)))
    (let lp ((i 0 :- :fixnum) (in-dig? #f))
      (if (fx>= i n)
        (get-output-string os)
        (let* ((c  (string-ref s i))
               (cp (char->integer c))
               (dg (or (and (fx>= cp 48) (fx<= cp 57))
                       (and (fx>= cp #xFF10) (fx<= cp #xFF19)))))
          (cond
            (dg
             (unless in-dig? (write-char #\# os))
             (lp (fx+ i 1) #t))
            (else
             (write-char (char-downcase c) os)
             (lp (fx+ i 1) #f))))))))

;; Decaying repulsion schedule matched 1-to-1 with Lean 4 `decayingRepulsionMilli`:
;; resists immediate wave t+1 induction-head snap-back (`14 -> 7 -> 4.5 -> 2.5 -> 0`)
;; and instantly drops to `0.0` upon axiom-premise retraction.
(def (causal-decaying-repulsion-delta (age-waves : :fixnum) (premise-matches? : :boolean)) => :flonum
  (if (not premise-matches?)
    0.0
    (case age-waves
      ((0) 14.0)
      ((1) 7.0)
      ((2) 4.5)
      ((3) 2.5)
      (else 0.0))))

(def (%clause-boundary-char? (c : :char)) => :boolean
  (let ((cp (char->integer c)))
    (or (fx= cp 10)      ;; \n
        (fx= cp 13)      ;; \r
        (fx= cp 46)      ;; .
        (fx= cp 33)      ;; !
        (fx= cp 63)      ;; ?
        (fx= cp 59)      ;; ;
        (fx= cp #x3002)  ;; 。
        (fx= cp #xFF01)  ;; ！
        (fx= cp #xFF1F)  ;; ？
        (fx= cp #xFF1B)  ;; ；
        (fx= cp #xFF0C)))) ;; ，

(def (%string-ends-clause? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (and (fx> n 0)
         (let lp ((i (fx- n 1)))
           (cond
             ((fx< i 0) #f)
             ((%clause-boundary-char? (string-ref s i)) #t)
             ((char-whitespace? (string-ref s i)) (lp (fx- i 1)))
             (else #f))))))

(def (%tok-action-sym (tid : :fixnum)) => :symbol
  (string->symbol (string-append "tok:" (number->string tid))))

(def (%make-fresh-grad (cred-bp : :fixnum) (margin-bp : :fixnum))
  (evidence-make-confidence-gradient
    'causal-anti-collapse-stream 'active-turn 'causal-progression
    'progressing 'stagnant 'observed 'trusted-internal 'recallable
    cred-bp margin-bp))

;; Bit-identical to Lean 4 `clauseGenuinelyNovel`:
;; blocks 1-char / synonym-mutation loops from resetting `consec-stalls` or rehabilitating bans.
(def (causal-clause-genuinely-novel?
       (exact-dup? : :boolean)
       (skel-dup? : :boolean)
       (rolling-d3-bp : :fixnum)
       (novel-bigram-bp : :fixnum)
       (pol : causal-anti-collapse-policy := (current-causal-anti-collapse-policy))) => :boolean
  (and (not exact-dup?)
       (not skel-dup?)
       (fx>= rolling-d3-bp 5800)
       (fx>= novel-bigram-bp (causal-anti-collapse-policy-novel-bigram-min-bp pol))))

;; Bit-identical to Lean 4 `calibratedFuzzyCollapse` (`RegShareGqaAsyncEgressAndCacFuzzySafety.lean`):
;; short comma-separated CJK sub-clauses (`< 6` tokens) and healthy diverse prose
;; (`rolling-d3-bp >= 7200` AND `recent32-d3-bp >= 7200`) NEVER trigger false fuzzy loops,
;; while real low-diversity paraphrase collapse remains 100% caught.
(def (causal-clause-fuzzy-collapse?
       (exact-dup? : :boolean)
       (skel-dup? : :boolean)
       (clause-tokens : :fixnum)
       (rolling-d3-bp : :fixnum)
       (recent32-d3-bp : :fixnum)
       (novel-bigram-bp : :fixnum)
       (pol : causal-anti-collapse-policy := (current-causal-anti-collapse-policy))) => :boolean
  (and (not exact-dup?)
       (not skel-dup?)
       (fx>= clause-tokens 6)
       (fx< novel-bigram-bp (causal-anti-collapse-policy-novel-bigram-min-bp pol))
       (or (fx< rolling-d3-bp 7200)
           (fx< recent32-d3-bp 7200))))

;; Bit-identical to Lean 4 `nextLivenessGatedDebt`:
;; Recent-32 liveness gate prevents stale 96-token sliding-window false truncations
;; while guaranteeing strict monotone termination on unrecoverable recent collapse.
(def (causal-next-collapse-debt
       (debt : :fixnum)
       (syntax-hard? : :boolean)
       (skel-loop? : :boolean)
       (genuinely-novel? : :boolean)
       (rolling-d3-bp : :fixnum)
       (pol : causal-anti-collapse-policy := (current-causal-anti-collapse-policy))
       recent32-d3-bp: (recent32-bp -1)) => :fixnum
  (let ((d3-sev (causal-anti-collapse-policy-hard-min-d3-severe-bp pol))
        (d3-mod (causal-anti-collapse-policy-rolling-d3-moderate-bp pol))
        (r32    (if (fx>= recent32-bp 0) recent32-bp rolling-d3-bp)))
    (cond
      ;; Recent 32 tokens are healthy (`>= 5800`): NEVER increment debt from stale window!
      ((and (fx>= r32 5800) (not syntax-hard?) (not skel-loop?))
       (if genuinely-novel? (fxmax 0 (fx- debt 2)) debt))
      ((or syntax-hard? (and (fx< rolling-d3-bp d3-sev) (fx< r32 4200)))
       (fxmin 64 (fx+ debt 2)))
      ((or skel-loop? (and (fx< rolling-d3-bp d3-mod) (fx< r32 5000)))
       (fxmin 64 (fx+ debt 1)))
      ((and genuinely-novel? (fx>= rolling-d3-bp 6500))
       (fxmax 0 (fx- debt 1)))
      (else debt))))

;; Bit-identical to Lean 4 `classifyCausalRegime`:
;; 3 disjoint regimes (`'healthy`, `'pre-collapse-tendency`, `'collapsed`).
(def (causal-classify-regime
       (rolling-d3-bp : :fixnum)
       (recent32-d3-bp : :fixnum)
       (echo-rate-bp : :fixnum)
       (d3-drop-bp : :fixnum)) => :symbol
  (cond
    ((and (fx< rolling-d3-bp 5000) (fx< recent32-d3-bp 5200))
     'collapsed)
    ((or (fx>= echo-rate-bp 2200) (fx>= d3-drop-bp 1000) (fx< recent32-d3-bp 5800))
     'pre-collapse-tendency)
    (else 'healthy)))

;; Bit-identical to Lean 4 `livenessGatedHardStop`:
;; NEVER halts inside `<think>` AND NEVER halts if recent 32 tokens have already escaped!
(def (causal-liveness-hard-stop?
       (in-think? : :boolean)
       (debt : :fixnum)
       (debt-limit : :fixnum)
       (recent32-d3-bp : :fixnum)) => :boolean
  (and (not in-think?)
       (fx>= debt debt-limit)
       (fx< recent32-d3-bp 5000)))

(def (%ring-tok-at (ring : :s32vector) (pos : :fixnum) (len : :fixnum) (idx : :fixnum)) => :fixnum
  (let* ((cap (s32vector-length ring))
         (n   (fxmin len cap))
         (st  (fxmodulo (fx+ (fx- pos n) cap) cap)))
    (s32vector-ref ring (fxmodulo (fx+ st idx) cap))))

;; Exact 57-bit packed token trigram key (zero collisions up to V = 524,287, zero bignums).
(def (%pack-trigram57 (a : :fixnum) (b : :fixnum) (c : :fixnum)) => :fixnum
  (fxior (fxand a #x7FFFF)
         (fxarithmetic-shift-left (fxand b #x7FFFF) 19)
         (fxarithmetic-shift-left (fxand c #x7FFFF) 38)))

(def (%pack-bigram38 (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxior (fxand a #x7FFFF)
         (fxarithmetic-shift-left (fxand b #x7FFFF) 19)))

;; Zero-allocation 512-slot stamped open-addressed scratch table (`load <= 192/512 = 37.5%`,
;; `ZeroAllocCacSlotRegistryAndTwoBarrierCoalescerLaw.lean` Section 1):
;; O(1) epoch reset via monotonic stamp bump; clears `stamps` strictly on `#x3FFFFFFF` wrap.
(def (%cac-scratch-reset! (s : causal-anti-collapse-session)) => :fixnum
  (let ((cur s.scratch-stamp))
    (if (fx< cur +causal-stamp-wrap-limit+)
      (let ((nxt (fx+ cur 1)))
        (set! s.scratch-stamp nxt)
        nxt)
      (let ((stamps s.scratch-stamps))
        (do ((i 0 (fx+ i 1))) ((fx>= i +causal-scratch-slots+))
          (u32vector-set! stamps i 0))
        (set! s.scratch-stamp 1)
        1))))

(def (%cac-scratch-hash (k : :fixnum)) => :fixnum
  (fxand (fxxor k (fxarithmetic-shift-right k 17)) +causal-scratch-mask+))

(def (%cac-scratch-insert-new?! (keys : :s64vector) (stamps : :u32vector)
                                (stamp : :fixnum) (k : :fixnum)) => :boolean
  (let lp ((idx (%cac-scratch-hash k)) (probes 0))
    (if (fx>= probes +causal-scratch-slots+)
      #f
      (let ((st (u32vector-ref stamps idx)))
        (cond
          ((not (fx= st stamp))
           (u32vector-set! stamps idx stamp)
           (s64vector-set! keys idx k)
           #t)
          ((= (s64vector-ref keys idx) k)
           #f)
          (else
           (lp (fxand (fx+ idx 1) +causal-scratch-mask+) (fx+ probes 1))))))))

(def (%cac-scratch-contains? (keys : :s64vector) (stamps : :u32vector)
                             (stamp : :fixnum) (k : :fixnum)) => :boolean
  (let lp ((idx (%cac-scratch-hash k)) (probes 0))
    (if (fx>= probes +causal-scratch-slots+)
      #f
      (let ((st (u32vector-ref stamps idx)))
        (cond
          ((not (fx= st stamp)) #f)
          ((= (s64vector-ref keys idx) k) #t)
          (else (lp (fxand (fx+ idx 1) +causal-scratch-mask+) (fx+ probes 1))))))))

;; Zero-allocation rolling unique token-trigram distinctness in basis points (`0..10000`)
;; over last `<= win` tokens (bit-identical to reference set cardinality).
(def (%compute-window-d3-bp! (s : causal-anti-collapse-session)
                             (win : :fixnum) (min-n : :fixnum)) => :fixnum
  (let* ((ring  s.tok-ring)
         (pos   s.tok-ring-pos)
         (len   s.tok-ring-len)
         (cap   (s32vector-length ring))
         (avail (fxmin len cap)))
    (if (fx< avail min-n)
      10000
      (let* ((w      (fxmin avail win))
             (off    (fx- avail w))
             (tot    (fx- w 2))
             (keys   s.scratch-keys)
             (stamps s.scratch-stamps)
             (stamp  (%cac-scratch-reset! s)))
        (let lp ((i 0) (uniq 0))
          (if (fx>= i tot)
            (fxquotient (fx* uniq 10000) tot)
            (let* ((a (%ring-tok-at ring pos len (fx+ off i)))
                   (b (%ring-tok-at ring pos len (fx+ off i 1)))
                   (c (%ring-tok-at ring pos len (fx+ off i 2)))
                   (k (%pack-trigram57 a b c)))
              (lp (fx+ i 1)
                  (if (%cac-scratch-insert-new?! keys stamps stamp k)
                    (fx+ uniq 1)
                    uniq)))))))))

;; Ring-length-keyed `(d3-bp, r32-bp)` cache: computes each window at most ONCE per
;; unique `tok-ring-len` across both `%evaluate-completed-clause!` and `step-wave!`.
(def (%cac-get-d3-and-r32-bp! (s : causal-anti-collapse-session))
  (let ((len s.tok-ring-len))
    (if (and (fx> s.cached-d3-ring-len 0) (fx= s.cached-d3-ring-len len))
      (values s.cached-d3-bp s.cached-r32-bp)
      (let ((d3  (%compute-window-d3-bp! s 96 32))
            (r32 (%compute-window-d3-bp! s 32 18)))
        (set! s.cached-d3-ring-len (if (fx> len 0) len -1))
        (set! s.cached-d3-bp d3)
        (set! s.cached-r32-bp r32)
        (values d3 r32)))))

(def (%popcount16 (bits : :fixnum)) => :fixnum
  (let lp ((x (fxand bits #xFFFF)) (c 0))
    (if (fx= x 0)
      c
      (lp (fxand x (fx- x 1)) (fx+ c 1)))))

;; Zero-allocation fraction of token bigrams in `clause-toks-rev` not in preceding ring history.
(def (%compute-clause-novel-bigram-bp!
       (s : causal-anti-collapse-session) (clause-toks-rev : :list)) => :fixnum
  (let* ((ctoks  (reverse clause-toks-rev))
         (cn     (length ctoks))
         (ring   s.tok-ring)
         (pos    s.tok-ring-pos)
         (len    s.tok-ring-len)
         (cap    (s32vector-length ring))
         (avail  (fxmin len cap))
         (hist-n (fxmax 0 (fx- avail cn))))
    (if (or (fx< cn 6) (fx< hist-n 16))
      10000
      (let ((keys   s.scratch-keys)
            (stamps s.scratch-stamps)
            (stamp  (%cac-scratch-reset! s)))
        (let lp-h ((i 0))
          (when (fx< (fx+ i 1) hist-n)
            (%cac-scratch-insert-new?!
              keys stamps stamp
              (%pack-bigram38 (%ring-tok-at ring pos len i)
                              (%ring-tok-at ring pos len (fx+ i 1))))
            (lp-h (fx+ i 1))))
        (let lp-c ((xs ctoks) (tot 0) (nov 0))
          (if (or (null? xs) (null? (cdr xs)))
            (if (fx<= tot 0) 10000 (fxquotient (fx* nov 10000) tot))
            (let ((k (%pack-bigram38 (car xs) (cadr xs))))
              (lp-c (cdr xs)
                    (fx+ tot 1)
                    (if (%cac-scratch-contains? keys stamps stamp k) nov (fx+ nov 1))))))))))

;; Exact Induction-Head Suffix-Echo Predictor (`suffix_echo_never_bans_non_echo_function_words`):
;; Matches exact suffixes `W[n-L .. n-1]` for `L in (5 4 3 2)` against prior ring history
;; and returns ONLY the exact predicted echo continuation token(s) `W[j + L]` (plus any
;; verified period-P echo `W[n - P] == W[n - 2P]` for `P in 1..24`).
;; NEVER mass-bans high-frequency CJK function words / punctuation (`的`, `，`, `。`, `了`, `\n`).
(def (%suffix-matches? (ring : :s32vector) (pos : :fixnum) (len : :fixnum)
                       (j : :fixnum) (tail-start : :fixnum) (sl : :fixnum)) => :boolean
  (let lp ((k 0))
    (cond
      ((fx>= k sl) #t)
      ((fx= (%ring-tok-at ring pos len (fx+ j k))
            (%ring-tok-at ring pos len (fx+ tail-start k)))
       (lp (fx+ k 1)))
      (else #f))))

(def (causal-anti-collapse-extract-suffix-echo-bans
       (sess : causal-anti-collapse-session)
       min-suffix-len: (min-sl 3)) => :list
  (using (s sess :- causal-anti-collapse-session)
    (let* ((cap   (s32vector-length s.tok-ring))
           (avail (fxmin s.tok-ring-len cap)))
      (if (fx< avail 8)
        '()
        (let ((out '()))
          (let lp-sl ((sl 5))
            (when (and (fx>= sl min-sl) (fx< (length out) 6))
              (when (fx>= avail (fx+ sl 2))
                (let ((tail-start (fx- avail sl))
                      (limit      (fx- avail (fx+ sl 1))))
                  (let lp-j ((j (fx- limit 1)))
                    (when (and (fx>= j 0) (fx< (length out) 6))
                      (when (%suffix-matches? s.tok-ring s.tok-ring-pos s.tok-ring-len j tail-start sl)
                        (let ((nxt (%ring-tok-at s.tok-ring s.tok-ring-pos s.tok-ring-len (fx+ j sl))))
                          (when (and (fx>= nxt 0) (not (memv nxt out)))
                            (set! out (cons nxt out)))))
                      (lp-j (fx- j 1))))))
              (lp-sl (fx- sl 1))))
          ;; Also catch immediate strict period-P echo (`W[n-P] == W[n-2P]` for `P in 1..24`)
          (when (fx< (length out) 6)
            (let lp-p ((p 1))
              (when (and (fx<= p 24) (fx>= avail (fx* p 2)) (fx< (length out) 6))
                (let ((a (%ring-tok-at s.tok-ring s.tok-ring-pos s.tok-ring-len (fx- avail p)))
                      (b (%ring-tok-at s.tok-ring s.tok-ring-pos s.tok-ring-len (fx- avail (fx* p 2)))))
                  (when (and (fx>= a 0) (fx= a b)
                             (or (fx<= p 3)
                                 (fx= (%ring-tok-at s.tok-ring s.tok-ring-pos s.tok-ring-len (fx- avail (fx- p 1)))
                                      (%ring-tok-at s.tok-ring s.tok-ring-pos s.tok-ring-len (fx- avail (fx- (fx* p 2) 1))))))
                    (unless (memv a out)
                      (set! out (cons a out)))))
                (lp-p (fx+ p 1)))))
          (reverse out))))))

;; Backward-compatible alias backed by exact suffix-echo precision (ZERO function-word collateral bans).
(def (causal-anti-collapse-extract-subspace-bans (sess : causal-anti-collapse-session)) => :list
  (causal-anti-collapse-extract-suffix-echo-bans sess min-suffix-len: 2))
