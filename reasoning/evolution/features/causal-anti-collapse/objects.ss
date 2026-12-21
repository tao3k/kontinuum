;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level `Reasoning` Live Causal Anti-Collapse Governor
;;; (`reasoning/evolution/features/causal-anti-collapse/objects.ss`).
;;;
;;; Unites all four top-level `reasoning/` strata along the strict cycle-free DAG
;;; (`temporal-causality -> evidence -> lineage -> evolution`) with ZERO extra GPU
;;; waves and ZERO C/FFI:
;;;   1. `temporal-causality`:
;;;        - `epistemic-causal-admission-gate` (`epistemic-fnv1a-64-normalized` +
;;;          digit-stripped structural skeleton digest catching template-incrementing
;;;          loops even at high token diversity)
;;;        - `think-risk-semiring` (unboxed 60-bit `(epoch12, cutPos16, risk32)`
;;;          conformal tropical risk accumulation)
;;;   2. `evidence`:
;;;        - `confidence-gradient` (live causal credence & gradient guaranteeing
;;;          0.0 logit perturbation on healthy prose)
;;;   3. `lineage`:
;;;        - `nonlinear-coupling-governor` (`EpistemicKnowledgeLyapunovPolicy.`
;;;          knowledge-stratified lexicographic Lyapunov + `axiom-ban-store`
;;;          axiom-conditioned decaying repulsion & surgical premise rehabilitation)
;;;   4. `evolution`:
;;;        - `lineage-replay-guard` (`lineage-guard-hysteresis-admit?` anti-oscillation
;;;          cooldown guard preventing adjacent-wave regime flapping)
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/ReasoningCausalAntiCollapseSafety.lean` (9/9 theorems)
;;;   - Quint:  `dev/proofs/quint/reasoning-causal-anti-collapse/reasoning_causal_anti_collapse_spec.qnt` (15/15 mutants)

(import (only-in :clan/poo/object .def .o .mix)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate
                 epistemic-fnv1a-64-normalized)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
                 ascent-pack-provenance-60
                 ascent-provenance-epoch
                 ascent-provenance-cut-pos
                 ascent-provenance-risk-milli
                 ascent-risk-otimes)
        (only-in :tao3k/kontinuum/reasoning/evidence/confidence-gradient
                 evidence-confidence-gradient-gradient-bp
                 evidence-confidence-gradient-open-defeaters
                 evidence-make-confidence-gradient
                 evidence-update-confidence-gradient
                 evidence-attach-defeater)
        (only-in :tao3k/kontinuum/reasoning/lineage/nonlinear-coupling-governor
                 create-axiom-ban-store
                 axiom-store-set-premise!
                 axiom-store-ban-action!
                 axiom-store-action-banned?
                 axiom-store-retract-premise!
                 make-epistemic-lyapunov-state
                 EpistemicKnowledgeLyapunovPolicy.
                 epistemic-lyapunov-admit-step?)
        (only-in :tao3k/kontinuum/reasoning/evolution/lineage-replay-guard
                 lineage-guard-hysteresis-admit?)
        "types.ss"
        "policy-spec.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  +causal-tau-escalate-milli+
  +causal-tau-close-think-milli+
  +causal-tau-hard-stop-milli+
  +causal-hard-stall-limit+
  +causal-collapse-debt-limit+
  +causal-confirmed-attractor-delta+
  +causal-lyapunov-stall-delta+
  +causal-soft-warning-delta+
  causal-skeleton-normalize
  causal-decaying-repulsion-delta
  causal-clause-genuinely-novel?
  causal-clause-fuzzy-collapse?
  causal-next-collapse-debt
  causal-classify-regime
  causal-liveness-hard-stop?
  causal-anti-collapse-extract-suffix-echo-bans
  causal-anti-collapse-mark-clean-checkpoint!
  create-causal-anti-collapse-session
  causal-anti-collapse-reset-turn!
  causal-anti-collapse-on-phase-exit!
  causal-anti-collapse-observe-token!
  causal-anti-collapse-observe-piece!
  causal-anti-collapse-register-attractor-tok!
  causal-anti-collapse-extract-subspace-bans
  causal-anti-collapse-step-wave!
  causal-anti-collapse-stats
  CausalAntiCollapsePolicySpec.
  current-causal-anti-collapse-policy
  causal-policy-project-tunable-json
  causal-policy-apply-json-patch!
  causal-policy-coherent-for-llm-patch?
  causal-policy-apply-coherent-json-patch!
  causal-policy-self-adapt-margin
  causal-policy-tunable-field-tuples
  causal-policy-reset-default!
  causal-policy-adaptive-delta
  causal-policy-patch-stats
  CausalAntiCollapseGovernor.
  CausalAntiCollapseExports
  EnableCausalAntiCollapse)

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

(def (causal-anti-collapse-mark-clean-checkpoint!
       (sess : causal-anti-collapse-session)
       (kv-pos : :fixnum)) => :void
  (using (s sess :- causal-anti-collapse-session)
    (when (and (fx>= kv-pos 0)
               (fx>= s.rolling-d3-bp 6200)
               (fx>= s.recent32-d3-bp 6200)
               (fx< s.echo-rate-bp 2200))
      (set! s.clean-kv-pos kv-pos)))
  (void))

(def (create-causal-anti-collapse-session (in-think? : :boolean := #t)) => causal-anti-collapse-session
  (let* ((bs   (create-axiom-ban-store))
         (pkey (if in-think? 'phase-think 'phase-answer))
         (pver (axiom-store-set-premise! bs pkey 'active-clause-0))
         (lyap (make-epistemic-lyapunov-state +causal-k-max-default+ 0 0 0))
         (grad (%make-fresh-grad 9000 3000))
         (p60  (ascent-pack-provenance-60 pver 0 0)))
    (make-causal-anti-collapse-session
      0 in-think? pkey pver +causal-k-max-default+ 0 0 0
      lyap bs grad p60 0 0 0.0 ""
      (make-hash-table) (make-hash-table) '()
      0 0 0 0 0 0 0 #f #f #f
      (make-s32vector +causal-tok-ring-cap+ -1) 0 0 '() 10000 0 0 0 #f
      10000 10000 0 0 'healthy
      (causal-anti-collapse-policy-damping-margin-nats (current-causal-anti-collapse-policy))
      -1 0
      (make-s64vector +causal-scratch-slots+ 0)
      (make-u32vector +causal-scratch-slots+ 0)
      0 -1 10000 10000)))

(def (causal-anti-collapse-reset-turn! (sess : causal-anti-collapse-session)
                                       (in-think? : :boolean := #t))
  => causal-anti-collapse-session
  (using (s sess :- causal-anti-collapse-session)
    (let* ((bs   (create-axiom-ban-store))
           (pkey (if in-think? 'phase-think 'phase-answer))
           (pver (axiom-store-set-premise! bs pkey 'active-clause-0)))
      (set! s.wave 0)
      (set! s.in-think? in-think?)
      (set! s.premise-key pkey)
      (set! s.premise-ver pver)
      (set! s.known-k 0)
      (set! s.hardness 0)
      (set! s.loop-core 0)
      (set! s.lyap-state (make-epistemic-lyapunov-state s.k-max 0 0 0))
      (set! s.ban-store bs)
      (set! s.confidence-grad (%make-fresh-grad 9000 3000))
      (set! s.prov60 (ascent-pack-provenance-60 pver 0 0))
      (set! s.consec-stalls 0)
      (set! s.last-transition-wave 0)
      (set! s.last-damping-delta 0.0)
      (set! s.clause-buf "")
      (set! s.seen-exact-ht (make-hash-table))
      (set! s.seen-skeleton-ht (make-hash-table))
      (set! s.decaying-bans '())
      (set! s.clause-novel-this-wave? #f)
      (set! s.clause-dup-this-wave? #f)
      (set! s.clause-skel-this-wave? #f)
      (set! s.tok-ring-len 0)
      (set! s.tok-ring-pos 0)
      (set! s.clause-toks-rev '())
      (set! s.rolling-d3-bp 10000)
      (set! s.collapse-debt 0)
      (set! s.clause-fuzzy-this-wave? #f)
      (set! s.recent32-d3-bp 10000)
      (set! s.prev-d3-bp 10000)
      (set! s.echo-hit-bits 0)
      (set! s.echo-rate-bp 0)
      (set! s.regime 'healthy)
      (set! s.live-margin-nats (causal-anti-collapse-policy-damping-margin-nats (current-causal-anti-collapse-policy)))
      (set! s.clean-kv-pos -1)
      (set! s.excises-used 0)
      (set! s.cached-d3-ring-len -1)
      (set! s.cached-d3-bp 10000)
      (set! s.cached-r32-bp 10000))
    sess))

(def (%rehabilitate-active-premise! (sess : causal-anti-collapse-session) (reason-val : :symbol)) => :fixnum
  (using (s sess :- causal-anti-collapse-session)
    (let* ((live-before (length s.decaying-bans))
           (_rep (axiom-store-retract-premise! s.ban-store s.premise-key reason-val))
           (nver (axiom-store-set-premise! s.ban-store s.premise-key reason-val)))
      (set! s.premise-ver nver)
      (set! s.decaying-bans '())
      (when (fx> live-before 0)
        (set! s.bans-rehabilitated (fx+ s.bans-rehabilitated live-before)))
      live-before)))

;; Called immediately when generation exits `<think>` into Answer:
;; surgically retracts all think-phase bans so zero stale constraints poison Answer CJK syntax.
(def (causal-anti-collapse-on-phase-exit! (sess : causal-anti-collapse-session)) => :fixnum
  (using (s sess :- causal-anti-collapse-session)
    (let ((rehab (%rehabilitate-active-premise! sess 'phase-answer-entered)))
      (set! s.in-think? #f)
      (set! s.premise-key 'phase-answer)
      (set! s.premise-ver (axiom-store-set-premise! s.ban-store 'phase-answer 'phase-answer-entered))
      (set! s.hardness 0)
      (set! s.loop-core 0)
      (set! s.consec-stalls 0)
      (set! s.prov60 (ascent-pack-provenance-60 s.premise-ver 0 0))
      (set! s.confidence-grad (%make-fresh-grad 9000 3000))
      (set! s.last-damping-delta 0.0)
      (set! s.clause-buf "")
      (set! s.tok-ring-len 0)
      (set! s.tok-ring-pos 0)
      (set! s.clause-toks-rev '())
      (set! s.rolling-d3-bp 10000)
      (set! s.collapse-debt 0)
      (set! s.clause-fuzzy-this-wave? #f)
      (set! s.recent32-d3-bp 10000)
      (set! s.prev-d3-bp 10000)
      (set! s.echo-hit-bits 0)
      (set! s.echo-rate-bp 0)
      (set! s.regime 'healthy)
      (set! s.live-margin-nats (causal-anti-collapse-policy-damping-margin-nats (current-causal-anti-collapse-policy)))
      (set! s.clean-kv-pos -1)
      (set! s.excises-used 0)
      (set! s.cached-d3-ring-len -1)
      (set! s.cached-d3-bp 10000)
      (set! s.cached-r32-bp 10000)
      rehab)))

;; O(1) per-token ring observer (`768 B`, zero heap allocs) feeding rolling Shannon
;; trigram distinctness, recent-32 liveness, and 16-token suffix-echo hit rate.
(def (causal-anti-collapse-observe-token! (sess : causal-anti-collapse-session) (tok-id : :fixnum)) => :void
  (using (s sess :- causal-anti-collapse-session)
    (when (fx>= tok-id 0)
      ;; Check if `tok-id` matches an exact L=3 prior suffix echo BEFORE pushing it!
      (let* ((cap   (s32vector-length s.tok-ring))
             (avail (fxmin s.tok-ring-len cap))
             (echo? (and (fx>= avail 8)
                         (let ((ts (fx- avail 3))
                               (lim (fx- avail 4)))
                           (let lp ((j (fx- lim 1)))
                             (cond
                               ((fx< j 0) #f)
                               ((and (%suffix-matches? s.tok-ring s.tok-ring-pos s.tok-ring-len j ts 3)
                                     (fx= (%ring-tok-at s.tok-ring s.tok-ring-pos s.tok-ring-len (fx+ j 3)) tok-id))
                                #t)
                               (else (lp (fx- j 1))))))))
             (nbits (fxand (fxior (fxarithmetic-shift-left s.echo-hit-bits 1) (if echo? 1 0)) #xFFFF))
             (er    (fxquotient (fx* (%popcount16 nbits) 10000) 16)))
        (set! s.echo-hit-bits nbits)
        (set! s.echo-rate-bp er)
        (s32vector-set! s.tok-ring s.tok-ring-pos tok-id)
        (set! s.tok-ring-pos (fxmodulo (fx+ s.tok-ring-pos 1) cap))
        (set! s.tok-ring-len (fx+ s.tok-ring-len 1))
        (set! s.clause-toks-rev (cons tok-id s.clause-toks-rev)))))
  (void))

;; Evaluate one completed clause through Stratum 1 (`epistemic-fnv1a-64-normalized` +
;; structural skeleton digest), Stratum 2 (`confidence-gradient`), and Stratum 3
;; (`EpistemicKnowledgeLyapunovPolicy.` + `axiom-ban-store`).
(def (%evaluate-completed-clause! (sess : causal-anti-collapse-session) (raw-clause : :string)) => :void
  (using (s sess :- causal-anti-collapse-session)
    (let ((tr (string-trim raw-clause)))
      ;; Ignore tiny punctuation-only fragments (< 4 chars) to avoid false skeleton collisions.
      (when (fx>= (string-length tr) 4)
            (let* ((ex-dig   (epistemic-fnv1a-64-normalized tr))
                   (sk-str   (causal-skeleton-normalize tr))
                   (sk-dig   (epistemic-fnv1a-64-normalized sk-str))
                   (ex-cnt   (hash-ref s.seen-exact-ht ex-dig 0))
                   (sk-cnt   (hash-ref s.seen-skeleton-ht sk-dig 0))
                   (exact-dup? (fx> ex-cnt 0))
                   ;; Require >= 8 chars on skeleton to prevent short connector phrases colliding.
                   (skel-dup?  (and (fx>= (string-length sk-str) 8)
                                    (fx> sk-cnt 0)
                                    (not exact-dup?)))
                   (cl-cnt   (length s.clause-toks-rev))
                   (nov-bi   (%compute-clause-novel-bigram-bp! s s.clause-toks-rev)))
              (let-values (((d3-bp r32-bp) (%cac-get-d3-and-r32-bp! s)))
                (let* ((fuzzy?   (causal-clause-fuzzy-collapse? exact-dup? skel-dup? cl-cnt d3-bp r32-bp nov-bi))
                       (gen-nov? (and (not exact-dup?) (not skel-dup?) (not fuzzy?) (fx>= d3-bp 5800))))
                  (set! s.rolling-d3-bp d3-bp)
                  (set! s.clause-toks-rev '())
                  (hash-put! s.seen-exact-ht ex-dig (fx+ ex-cnt 1))
                  (when (fx>= (string-length sk-str) 8)
                    (hash-put! s.seen-skeleton-ht sk-dig (fx+ sk-cnt 1)))
                  (cond
                    ((or exact-dup? skel-dup? fuzzy?)
                     (cond
                       (skel-dup?
                        (set! s.skeleton-loops (fx+ s.skeleton-loops 1))
                        (set! s.clause-skel-this-wave? #t))
                       (exact-dup?
                        (set! s.duplicate-clauses (fx+ s.duplicate-clauses 1))
                        (set! s.clause-dup-this-wave? #t))
                       (else
                        ;; Fuzzy / 1-char / synonym-mutation repetition: NEVER resets stalls or rehabilitates bans!
                        (set! s.fuzzy-loops (fx+ s.fuzzy-loops 1))
                        (set! s.clause-fuzzy-this-wave? #t)))
                     (set! s.confidence-grad
                           (evidence-attach-defeater
                             (evidence-update-confidence-gradient s.confidence-grad 'stagnant 4200 600)
                             (cond (skel-dup? "structural-skeleton-template-loop")
                                   (exact-dup? "duplicate-causal-clause")
                                   (else "fuzzy-paraphrase-novelty-collapse")))))
                    (gen-nov?
                     ;; Genuinely novel causal clause discovered: advance |K_r| and surgically rehabilitate!
                     (let* ((next-k    (fxmin s.k-max (fx+ s.known-k 1)))
                            (next-lyap (make-epistemic-lyapunov-state s.k-max next-k 0 0)))
                       (when (epistemic-lyapunov-admit-step? EpistemicKnowledgeLyapunovPolicy. s.lyap-state next-lyap)
                         (set! s.lyapunov-admitted (fx+ s.lyapunov-admitted 1)))
                       (set! s.known-k next-k)
                       (set! s.hardness 0)
                       (set! s.loop-core 0)
                       (set! s.lyap-state next-lyap)
                       (set! s.novel-clauses (fx+ s.novel-clauses 1))
                       (set! s.clause-novel-this-wave? #t)
                       (set! s.consec-stalls 0)
                       (set! s.prov60 (ascent-pack-provenance-60 s.premise-ver 0 0))
                       (set! s.confidence-grad (%make-fresh-grad 9200 3200))
                       (when (pair? s.decaying-bans)
                         (%rehabilitate-active-premise! sess 'novel-causal-clause-admitted))))))))))
    (void)))

;; Observe decoded UTF-8 piece from the live wave loop (ZERO extra GPU waves).
(def (causal-anti-collapse-observe-piece! (sess : causal-anti-collapse-session) (piece : :string)) => :void
  (using (s sess :- causal-anti-collapse-session)
    (when (and (string? piece) (fx> (string-length piece) 0))
      (let ((buf (string-append s.clause-buf piece)))
        (if (or (%string-ends-clause? piece)
                (fx>= (string-length buf) 48))
          (begin
            (set! s.clause-buf "")
            (%evaluate-completed-clause! sess buf))
          (set! s.clause-buf buf)))))
  (void))

;; Bind an attractor token into `axiom-ban-store` at the active premise version with
;; age = 0 (`14.0 -> 7.0 -> 4.5 -> 2.5 -> 0.0` decaying repulsion across waves).
(def (causal-anti-collapse-register-attractor-tok! (sess : causal-anti-collapse-session)
                                                   (tok-id : :fixnum)
                                                   (reason : :string := "attractor-basin-escape"))
  => :void
  (using (s sess :- causal-anti-collapse-session)
    (when (fx>= tok-id 0)
      (axiom-store-ban-action! s.ban-store (%tok-action-sym tok-id) s.premise-key reason)
      ;; Replace any older entry for `tok-id` with fresh `age = 0`, bounded to <= 6 tokens.
      (let lp ((xs s.decaying-bans) (acc '()) (cnt 0))
        (cond
          ((or (null? xs) (fx>= cnt 5))
           (set! s.decaying-bans (cons (list tok-id 0 s.premise-ver) (reverse acc))))
          ((fx= (caar xs) tok-id)
           (lp (cdr xs) acc cnt))
          (else
           (lp (cdr xs) (cons (car xs) acc) (fx+ cnt 1)))))))
  (void))

;; Age active axiom-conditioned decaying bans by 1 wave and return `(values active-toks max-delta)`.
;; Any ban whose premise version was retracted is unconditionally dropped (`false_pruned = 0`).
(def (%age-and-collect-decaying-bans! (sess : causal-anti-collapse-session))
  (using (s sess :- causal-anti-collapse-session)
    (let lp ((xs s.decaying-bans) (kept '()) (toks '()) (max-d 0.0))
      (if (null? xs)
        (begin
          (set! s.decaying-bans (reverse kept))
          (values (reverse toks) max-d))
        (let* ((e    (car xs))
               (tid  (car e))
               (age  (cadr e))
               (pver (caddr e))
               (act? (and (fx= pver s.premise-ver)
                          (axiom-store-action-banned? s.ban-store (%tok-action-sym tid))))
               (d    (causal-decaying-repulsion-delta age act?)))
          (if (fl> d 0.0)
            (lp (cdr xs)
                (cons (list tid (fx+ age 1) pver) kept)
                (cons tid toks)
                (if (fl> d max-d) d max-d))
            (lp (cdr xs) kept toks max-d)))))))

;; Step the unified 4-stratum Reasoning Causal Anti-Collapse Governor for one wave.
;; Pure CPU microsecond evaluation (`extraGpuWaves == 0`).
(def (causal-anti-collapse-step-wave!
       (sess : causal-anti-collapse-session)
       (syntax-periodic? : :boolean)
       (syntax-hard-stop? : :boolean)
       (uniq16 : :fixnum)
       (attractor-tok-opt : :fixnum := -1)
       silicon-min-margin: (min-margin -1.0)
       cur-kv-pos: (cur-kv-pos -1)
       can-excise?: (can-excise? #f))
  => causal-anti-collapse-verdict
  (using (s sess :- causal-anti-collapse-session)
    (set! s.wave (fx+ s.wave 1))
    (let* ((pol      (current-causal-anti-collapse-policy))
           (d3-sev-t (causal-anti-collapse-policy-hard-min-d3-severe-bp pol))
           (d3-mod-t (causal-anti-collapse-policy-rolling-d3-moderate-bp pol))
           (debt-lim (causal-anti-collapse-policy-collapse-debt-limit pol))
           (th-lim   (causal-anti-collapse-policy-think-close-debt-limit pol))
           (max-del  (causal-anti-collapse-policy-hard-max-delta-nats pol))
           (novel?   s.clause-novel-this-wave?)
           (cdup?    s.clause-dup-this-wave?)
           (cskel?   s.clause-skel-this-wave?)
           (cfuzzy?  s.clause-fuzzy-this-wave?))
      (let-values (((d3-bp r32-bp) (%cac-get-d3-and-r32-bp! s)))
        (let* ((d3-drop  (fxmax 0 (fx- s.prev-d3-bp d3-bp)))
               (reg-sym  (causal-classify-regime d3-bp r32-bp s.echo-rate-bp d3-drop))
           (pre-col? (eq? reg-sym 'pre-collapse-tendency))
           (min-d3-n (if s.in-think? 32 48))
           ;; Recent-32 liveness gate: stale 96-token window NEVER fires once recent 32 tokens recovered!
           (low-d3-sev? (and (fx>= s.tok-ring-len min-d3-n) (fx< d3-bp d3-sev-t) (fx< r32-bp 4200)))
           (low-d3-mod? (and (fx>= s.tok-ring-len min-d3-n) (fx< d3-bp d3-mod-t) (fx< r32-bp 5000)))
           (stag?    (or syntax-periodic? cdup? cskel? cfuzzy? low-d3-mod?))
           (next-debt (causal-next-collapse-debt
                        s.collapse-debt
                        (or syntax-hard-stop? low-d3-sev?)
                        (or cskel? cfuzzy? low-d3-mod?)
                        (and novel? (not stag?))
                        d3-bp
                        pol
                        recent32-d3-bp: r32-bp))
           ;; Online coherent pre-collapse self-adaptation strictly inside Tier-1 envelope [0.5, 4.0]
           (next-m   (causal-policy-self-adapt-margin s.live-margin-nats reg-sym pol))
           (cur-r    (ascent-provenance-risk-milli s.prov60))
           (cur-cut  (ascent-provenance-cut-pos s.prov60)))
      (set! s.prev-d3-bp s.rolling-d3-bp)
      (set! s.rolling-d3-bp d3-bp)
      (set! s.recent32-d3-bp r32-bp)
      (set! s.regime reg-sym)
      (set! s.live-margin-nats next-m)
      (set! s.collapse-debt next-debt)
      ;; Advance clean-history checkpoint on every healthy novel clause
      (when (and novel? (not stag?) (fx>= cur-kv-pos 0))
        (causal-anti-collapse-mark-clean-checkpoint! sess cur-kv-pos))
      ;; Clear single-wave clause latches immediately
      (set! s.clause-novel-this-wave? #f)
      (set! s.clause-dup-this-wave? #f)
      (set! s.clause-skel-this-wave? #f)
      (set! s.clause-fuzzy-this-wave? #f)
      (when (and stag? (fx>= attractor-tok-opt 0))
        (causal-anti-collapse-register-attractor-tok!
          sess attractor-tok-opt
          (cond (cskel? "structural-skeleton-loop")
                ((or cfuzzy? low-d3-mod?) "fuzzy-novelty-collapse")
                (else "periodic-attractor-escape"))))
      (let-values (((active-toks decay-delta) (%age-and-collect-decaying-bans! sess)))
        (cond
          ;; Healthy wave OR pre-collapse tendency BEFORE full stagnation:
          ;; - If `'healthy`: 0.0 new risk, zero perturbation (only active decaying bans if any).
          ;; - If `'pre-collapse-tendency`: proactively extract exact `L >= 3` suffix echoes
          ;;   with bounded self-adapted margin BEFORE history ever corrupts!
          ((not stag?)
           (let* ((pre-echo (if pre-col?
                              (causal-anti-collapse-extract-suffix-echo-bans sess min-suffix-len: 3)
                              '()))
                  (pre-del  (if (pair? pre-echo)
                              (causal-policy-adaptive-delta
                                #t (if (and (real? min-margin) (fl> (exact->inexact min-margin) 0.0))
                                     (exact->inexact min-margin)
                                     3.5)
                                pol
                                margin-override: next-m)
                              0.0))
                  (eff-delta (flmax pre-del (if (null? active-toks) 0.0 decay-delta))))
             (when (and novel? (fx>= uniq16 6) (fx>= r32-bp 5800))
               (set! s.consec-stalls 0))
             (set! s.last-damping-delta eff-delta)
             (make-causal-anti-collapse-verdict
               #f #f #t novel? novel? #f #f
               eff-delta active-toks cur-r cur-cut s.consec-stalls
               d3-bp next-debt pre-echo r32-bp reg-sym -1)))
          (else
           ;; Stagnant / periodic / skeleton-loop / fuzzy-collapse wave:
           ;; 1. Accumulate unboxed 60-bit tropical conformal risk
           (let* ((add-r     (cond ((or syntax-hard-stop? low-d3-sev?) 650)
                                   ((or cskel? cfuzzy? low-d3-mod?)    550)
                                   (syntax-periodic?                   450)
                                   (else                               350)))
                  (next-r    (ascent-risk-otimes cur-r add-r))
                  (next-cut  (if (fx= cur-cut 0) (fxmin 65535 s.wave) cur-cut))
                  ;; 2. Evaluate Knowledge-Stratified Lexicographic Lyapunov
                  (next-h    (fx+ s.hardness 1))
                  (next-c    (fx+ s.loop-core 1))
                  (next-lyap (make-epistemic-lyapunov-state s.k-max s.known-k next-h next-c))
                  (lyap-ok?  (epistemic-lyapunov-admit-step?
                               EpistemicKnowledgeLyapunovPolicy. s.lyap-state next-lyap))
                  ;; 3. Update Confidence Gradient
                  (ngrad     (evidence-attach-defeater
                               (evidence-update-confidence-gradient
                                 s.confidence-grad 'stagnant (if (fx< uniq16 6) 3500 5000) 500)
                               (cond (cskel? "skeleton-loop")
                                     ((or cfuzzy? low-d3-mod?) "fuzzy-novelty-collapse")
                                     (else "periodic-attractor"))))
                  (open-defs (length (evidence-confidence-gradient-open-defeaters ngrad)))
                  (grad-np?  (fx<= (evidence-confidence-gradient-gradient-bp ngrad) 0))
                  ;; 4. Compute silicon-adaptive bounded logit damping delta within sealed ceiling!
                  (adapt-del (if (and (real? min-margin) (fl> (exact->inexact min-margin) 0.0))
                               (flmax +causal-lyapunov-stall-delta+
                                      (causal-policy-adaptive-delta
                                        #t (exact->inexact min-margin) pol
                                        margin-override: next-m))
                               max-del))
                  (raw-delta (cond
                               ((or syntax-periodic? cskel? cfuzzy? low-d3-mod?
                                    (fx>= next-r +causal-tau-escalate-milli+))
                                adapt-del)
                               ((not lyap-ok?)
                                (flmin max-del +causal-lyapunov-stall-delta+))
                               ((or (fx> open-defs 0) grad-np?)
                                (flmin max-del +causal-soft-warning-delta+))
                               (else 0.0)))
                  ;; 5. Anti-oscillation hysteresis guard on escalation transitions
                  (hyst-ok?  (or syntax-periodic? cskel? cfuzzy? low-d3-mod?
                                 (fl> s.last-damping-delta 0.0)
                                 (lineage-guard-hysteresis-admit?
                                   (:- (min 1000000 next-r) :fixnum)
                                   +causal-hysteresis-min-margin+
                                   s.wave
                                   s.last-transition-wave
                                   +causal-hysteresis-cooldown+)))
                  (eff-delta (if hyst-ok? (flmax raw-delta decay-delta) decay-delta))
                  (next-st   (if (or syntax-hard-stop? cskel? cfuzzy? low-d3-sev?
                                     (and (not lyap-ok?) (fx>= next-r +causal-tau-escalate-milli+)))
                               (fx+ s.consec-stalls 1)
                               s.consec-stalls))
                  ;; Extract ONLY exact induction-head suffix echoes (`L in 2..5`) — ZERO function-word bans!
                  (sub-bans  (if (or cskel? cfuzzy? low-d3-mod? syntax-periodic?)
                               (causal-anti-collapse-extract-suffix-echo-bans sess min-suffix-len: 2)
                               '()))
                  ;; Clean-History KV Excise (`clean_history_checkpoint_excise_preserves_prefix_and_terminates`):
                  ;; excise looping tail back to `clean-kv-pos` before corrupted tokens poison attention!
                  (do-excise? (and can-excise?
                                   (not s.in-think?)
                                   (or cskel? cfuzzy? low-d3-sev?)
                                   (fx>= next-st 2)
                                   (fx>= s.clean-kv-pos 0)
                                   (fx> cur-kv-pos s.clean-kv-pos)
                                   (fx<= (fx- cur-kv-pos s.clean-kv-pos) 96)
                                   (fx< s.excises-used 6)))
                  (exc-pos   (if do-excise? s.clean-kv-pos -1))
                  (close-th? (and s.in-think?
                                  (or cskel?
                                      (fx>= next-debt th-lim)
                                      (and (fx>= next-r +causal-tau-close-think-milli+)
                                           (fx>= next-st 2)))))
                  ;; Liveness-gated hard-stop: NEVER truncates if recent 32 tokens recovered!
                  (hard-stp? (and (not s.in-think?)
                                  (not do-excise?)
                                  (or (causal-liveness-hard-stop? s.in-think? next-debt debt-lim r32-bp)
                                      (and (or (and syntax-hard-stop? (fx<= uniq16 4)) low-d3-sev?)
                                           (or (fx< r32-bp 4200) (and syntax-hard-stop? (fx<= uniq16 4)))
                                           (fx>= next-st +causal-hard-stall-limit+)
                                           (fx>= next-r +causal-tau-hard-stop-milli+))))))
             (when do-excise?
               (set! s.excises-used (fx+ s.excises-used 1))
               (set! s.consec-stalls 0)
               (set! s.clause-buf "")
               (set! s.clause-toks-rev '()))
             (when (pair? sub-bans)
               (set! s.subspace-escapes (fx+ s.subspace-escapes 1)))
             (unless lyap-ok?
               (set! s.lyapunov-stalls (fx+ s.lyapunov-stalls 1)))
             (unless hyst-ok?
               (set! s.hysteresis-suppressed (fx+ s.hysteresis-suppressed 1)))
             (when (and hyst-ok? (fl> eff-delta 0.0))
               (set! s.last-transition-wave s.wave))
             (set! s.hardness next-h)
             (set! s.loop-core next-c)
             (set! s.lyap-state next-lyap)
             (set! s.confidence-grad ngrad)
             (set! s.prov60 (ascent-pack-provenance-60 s.premise-ver next-cut next-r))
             (unless do-excise?
               (set! s.consec-stalls next-st))
             (set! s.last-damping-delta eff-delta)
             (make-causal-anti-collapse-verdict
               #t (or cskel? cfuzzy? low-d3-mod?) lyap-ok? #f #f close-th? hard-stp?
               eff-delta active-toks next-r next-cut (if do-excise? 0 next-st)
               d3-bp next-debt sub-bans r32-bp reg-sym exc-pos))))))))))

(def (causal-anti-collapse-stats (sess : causal-anti-collapse-session)) => :list
  (using (s sess :- causal-anti-collapse-session)
    (list (cons 'waves                 s.wave)
          (cons 'novel-clauses         s.novel-clauses)
          (cons 'duplicate-clauses     s.duplicate-clauses)
          (cons 'skeleton-loops        s.skeleton-loops)
          (cons 'fuzzy-loops           s.fuzzy-loops)
          (cons 'subspace-escapes      s.subspace-escapes)
          (cons 'rolling-d3-bp         s.rolling-d3-bp)
          (cons 'recent32-d3-bp        s.recent32-d3-bp)
          (cons 'echo-rate-bp          s.echo-rate-bp)
          (cons 'regime                s.regime)
          (cons 'live-margin-nats      s.live-margin-nats)
          (cons 'excises-used          s.excises-used)
          (cons 'collapse-debt         s.collapse-debt)
          (cons 'lyapunov-admitted     s.lyapunov-admitted)
          (cons 'lyapunov-stalls       s.lyapunov-stalls)
          (cons 'bans-rehabilitated    s.bans-rehabilitated)
          (cons 'hysteresis-suppressed s.hysteresis-suppressed)
          (cons 'risk-milli            (ascent-provenance-risk-milli s.prov60))
          (cons 'culprit-cut-pos       (ascent-provenance-cut-pos s.prov60))
          (cons 'consec-stalls         s.consec-stalls)
          (cons 'damping-delta         s.last-damping-delta))))

(.def CausalAntiCollapseGovernor.
  feature:                   'causal-anti-collapse
  implementation:            'four-stratum-reasoning-causal-anti-collapse-governor
  feature-name:              'causal-anti-collapse
  implementation-name:       'four-stratum-reasoning-causal-anti-collapse-governor
  zero-extra-gpu-waves?:     #t
  zero-ffi?:                 #t
  create-session:            create-causal-anti-collapse-session
  reset-turn!:               causal-anti-collapse-reset-turn!
  on-phase-exit!:            causal-anti-collapse-on-phase-exit!
  observe-token!:            causal-anti-collapse-observe-token!
  observe-piece!:            causal-anti-collapse-observe-piece!
  register-attractor-tok!:   causal-anti-collapse-register-attractor-tok!
  extract-subspace-bans:     causal-anti-collapse-extract-subspace-bans
  extract-suffix-echo-bans:  causal-anti-collapse-extract-suffix-echo-bans
  mark-clean-checkpoint!:    causal-anti-collapse-mark-clean-checkpoint!
  step-wave!:                causal-anti-collapse-step-wave!
  stats:                     causal-anti-collapse-stats
  skeleton-normalize:        causal-skeleton-normalize
  decaying-repulsion-delta:  causal-decaying-repulsion-delta
  clause-genuinely-novel?:   causal-clause-genuinely-novel?
  next-collapse-debt:        causal-next-collapse-debt
  classify-regime:           causal-classify-regime
  liveness-hard-stop?:       causal-liveness-hard-stop?
  verdict-stagnant?:         causal-anti-collapse-verdict-stagnant?
  verdict-skeleton-loop?:    causal-anti-collapse-verdict-skeleton-loop?
  verdict-novel-clause?:     causal-anti-collapse-verdict-novel-clause?
  verdict-rehabilitated?:    causal-anti-collapse-verdict-rehabilitated?
  verdict-close-think?:      causal-anti-collapse-verdict-close-think-recommended?
  verdict-unrecoverable-stop?: causal-anti-collapse-verdict-unrecoverable-stop?
  verdict-damping-delta:     causal-anti-collapse-verdict-damping-delta
  verdict-active-damped-toks: causal-anti-collapse-verdict-active-damped-toks
  verdict-risk-milli:        causal-anti-collapse-verdict-risk-milli
  verdict-consec-stalls:     causal-anti-collapse-verdict-consec-stalls
  verdict-rolling-d3-bp:     causal-anti-collapse-verdict-rolling-d3-bp
  verdict-recent32-d3-bp:    causal-anti-collapse-verdict-recent32-d3-bp
  verdict-regime:            causal-anti-collapse-verdict-regime
  verdict-excise-to-pos:     causal-anti-collapse-verdict-excise-to-pos
  verdict-collapse-debt:     causal-anti-collapse-verdict-collapse-debt
  verdict-subspace-ban-toks: causal-anti-collapse-verdict-subspace-ban-toks
  ;; Two-Tier POO JSON Prototype Dynamic Config API (Tier-1 tunable projection + SRFI-230 patch)
  current-policy:            current-causal-anti-collapse-policy
  policy-subspace-ttl:       (lambda () (causal-anti-collapse-policy-subspace-ttl-waves (current-causal-anti-collapse-policy)))
  project-tunable-json:      causal-policy-project-tunable-json
  apply-json-patch!:         causal-policy-apply-json-patch!
  coherent-for-llm-patch?:   causal-policy-coherent-for-llm-patch?
  apply-coherent-json-patch!: causal-policy-apply-coherent-json-patch!
  self-adapt-margin:         causal-policy-self-adapt-margin
  tunable-field-tuples:      causal-policy-tunable-field-tuples
  reset-policy-default!:     causal-policy-reset-default!
  patch-stats:               causal-policy-patch-stats)

(def CausalAntiCollapseExports CausalAntiCollapseGovernor.)

(def (EnableCausalAntiCollapse inherited)
  (.mix (.o (causal-anti-collapse := CausalAntiCollapseExports))
        inherited))
