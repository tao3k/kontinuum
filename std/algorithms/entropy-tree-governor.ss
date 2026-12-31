;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shannon Predictive Entropy Law Governor, BPAT Accounting, Maxwell's Demon
;;; Observer Cost Guard, and Entropy-Gated Dynamic Tree Width Optimizer
;;; (`std/algorithms/entropy-tree-governor.ss`, ADR-0246).
;;;
;;; Mathematical Core (Shannon Predictive Entropy & Pareto Micro-Quantum Law):
;;;   - Exact Linearity-of-Expectation Tree Gain:
;;;       pi_0 = 1.0,  pi_v = pi_{parent(v)} * clip(kappa * p(v | parent), 0, 1)
;;;       E[L(T)] = 1 + sum_{v in T \ {0}} pi_v
;;;   - MoE Affinity-Union Marginal-Byte Priority:
;;;       score(v) = pi_v / (1 + lambda_moe * delta_unique_experts(v))
;;;   - Optimal Entropy-Gated Tree Width `B* in {1, 2, 4, 8, 16}`:
;;;       B* = argmax_B E[L(T_B)] / (tau(B) + c_obs(K(B)) / t_1)
;;;       falling back cleanly to B* = 1 unless gain >= 1 + margin_eps.
;;;   - Maxwell's Demon Observer Cost Guard:
;;;       C_obs / C_full <= max_obs_frac * ((E[L] - 1) / E[L])
;;;   - Primary Metric of Truth:
;;;       BPAT = (wave_bytes + observer_bytes) / accepted_tokens
;;;
;;; Strictly ZERO C/FFI, ZERO `Any`, ZERO raw mutexes, pure native POO.

(import (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/type define-type Or Exactly)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/decoding/objects
                 silicon-entropy-ewma-next-mbits
                 robust-t1-obs-us
                 next-t1-us-ewma))

(export
  +entropy-tier0-max-bits+
  +entropy-tier1-max-bits+
  +entropy-tier2-max-bits+
  +entropy-default-margin-eps+
  +entropy-default-max-obs-frac+
  QuotientSyscallModeSymbol
  (struct-out entropy-tree-node)
  (struct-out entropy-width-decision)
  (struct-out entropy-tree-governor)
  shannon-entropy-bits-from-probs
  shannon-entropy-bits-from-logits
  classify-entropy-tier
  entropy-observer-admissible?
  entropy-tree-expected-length
  entropy-tree-score-node
  entropy-build-optimal-tree!
  fnv1a-token-chain-digest
  verify-idempotent-quotient-wave
  create-entropy-tree-governor
  entropy-governor-reset!
  entropy-governor-set-b1-bytes!
  entropy-governor-next-t1-ms-ewma
  entropy-governor-calibrate-t1!
  entropy-governor-seed-t1!
  entropy-governor-invalidate-t1!
  entropy-governor-clear-live-h!
  entropy-governor-tau-for-width
  entropy-governor-select-width
  entropy-governor-observe-silicon-entropy!
  entropy-governor-admit-cold-probe?
  entropy-governor-observe-wave!
  entropy-governor-verify-and-observe-quotient-wave!
  entropy-governor-bpat-bytes
  entropy-governor-bpat-gb
  entropy-governor-stats
  EntropyTreeGovernor.)

(define-type QuotientSyscallModeSymbol
  (Or (Exactly 'strict-bit-zero-ulp)
      (Exactly 'canonical-quotient-zero-ulp)))

(def +entropy-tier0-max-bits+       0.05)
(def +entropy-tier1-max-bits+       1.00)
(def +entropy-tier2-max-bits+       3.50)
(def +entropy-default-margin-eps+   0.04)
(def +entropy-default-max-obs-frac+ 0.25)
(def +inv-ln2+                      1.4426950408889634)

(def (%clamp-fl (x : :flonum) (lo : :flonum) (hi : :flonum)) => :flonum
  (cond ((not (flfinite? x)) lo)
        ((fl< x lo) lo)
        ((fl> x hi) hi)
        (else x)))

;; ---------------------------------------------------------------------------
;; 1. Exact Shannon Predictive Entropy & Four-Tier Cascade Classification
;; ---------------------------------------------------------------------------

;; Compute Shannon entropy `H(p) = -sum p_i log2(p_i)` (bits) over a finite
;; probability vector `probs` (auto-normalizes if unnormalized positive mass).
(def (shannon-entropy-bits-from-probs (probs : :f32vector) (len : :fixnum := -1)) => :flonum
  (let* ((n   (if (fx< len 0) (f32vector-length probs) (fxmin len (f32vector-length probs))))
         (tot (let lp ((i 0) (s 0.0))
                (if (fx>= i n) s
                  (let ((v (f32vector-ref probs i)))
                    (lp (fx+ i 1) (if (and (flfinite? v) (fl> v 0.0)) (fl+ s v) s)))))))
    (if (fl<= tot 0.0)
      0.0
      (let lp ((i 0) (h 0.0))
        (if (fx>= i n)
          (flmax 0.0 h)
          (let ((v (f32vector-ref probs i)))
            (if (and (flfinite? v) (fl> v 0.0))
              (let ((p (fl/ v tot)))
                (lp (fx+ i 1) (fl- h (fl* p (fl* (:- (log p) :flonum) +inv-ln2+)))))
              (lp (fx+ i 1) h))))))))

;; Numerically stable softmax Shannon entropy `H(softmax(logits))` (bits).
(def (shannon-entropy-bits-from-logits (logits : :f32vector) (len : :fixnum := -1)) => :flonum
  (let ((n (if (fx< len 0) (f32vector-length logits) (fxmin len (f32vector-length logits)))))
    (if (fx<= n 1)
      0.0
      (let ((mx (let lp ((i 0) (m -inf.0))
                  (if (fx>= i n) m
                    (let ((v (f32vector-ref logits i)))
                      (lp (fx+ i 1) (if (and (flfinite? v) (fl> v m)) v m)))))))
        (if (not (flfinite? mx))
          0.0
          (let lp ((i 0) (z 0.0) (ez 0.0))
            (if (fx>= i n)
              (if (fl<= z 0.0)
                0.0
                (flmax 0.0 (fl* (fl- (:- (log z) :flonum) (fl/ ez z)) +inv-ln2+)))
              (let ((v (f32vector-ref logits i)))
                (if (flfinite? v)
                  (let* ((d (fl- v mx))
                         (w (if (fl< d -60.0) 0.0 (:- (exp d) :flonum))))
                    (lp (fx+ i 1) (fl+ z w) (fl+ ez (fl* w d))))
                  (lp (fx+ i 1) z ez))))))))))

;; Classify local conditional predictive entropy `H_t` into the 4-tier cascade.
(def (classify-entropy-tier (h-bits : :flonum)) => :symbol
  (let ((h (if (flfinite? h-bits) (flmax 0.0 h-bits) 10.0)))
    (cond
      ((fl<= h +entropy-tier0-max-bits+) 'tier0-deterministic)
      ((fl<= h +entropy-tier1-max-bits+) 'tier1-low-entropy-copy)
      ((fl<= h +entropy-tier2-max-bits+) 'tier2-prose-manifold)
      (else                              'tier3-high-surprisal))))

;; Maxwell's Demon Observer Cost Guard (ADR-0246 Guardrail 2):
;; An observer/drafter with fractional cost `obs-ratio = C_obs / C_full` is
;; thermodynamically admissible iff `obs-ratio <= max_obs_frac * ((E[L] - 1) / E[L])`
;; and strict speedup `E[L] / (verify_tau + obs_ratio) > 1.0`.
(def (entropy-observer-admissible? (obs-ratio : :flonum)
                                   (expected-l : :flonum)
                                   (verify-tau : :flonum := 1.0)
                                   (max-obs-frac : :flonum := +entropy-default-max-obs-frac+))
  => :boolean
  (and (flfinite? obs-ratio) (flfinite? expected-l) (flfinite? verify-tau)
       (fl>= obs-ratio 0.0) (fl> expected-l 1.0) (fl> verify-tau 0.0)
       (let ((rel-gain (fl/ (fl- expected-l 1.0) expected-l))
             (net-gain (fl/ expected-l (fl+ verify-tau obs-ratio))))
         (and (fl<= obs-ratio (fl* max-obs-frac rel-gain))
              (fl> net-gain 1.0)))))

;; ---------------------------------------------------------------------------
;; 2. Exact Linearity-of-Expectation Tree Gain & MoE Marginal-Byte Builder
;; ---------------------------------------------------------------------------

(defstruct entropy-tree-node
  ((parent-slot   : :fixnum)   ;; index into selected tree (`>= 0`)
   (tok-id        : :fixnum)   ;; candidate token ID
   (cond-prob     : :flonum)   ;; draft conditional probability `p(v | parent)`
   (path-prob     : :flonum)   ;; exact path acceptance prob `pi_v`
   (delta-experts : :fixnum)   ;; marginal new unique MoE experts added (`0` on dense)
   (depth         : :fixnum))  ;; tree depth (`>= 1`)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#entropy-tree-node)

;; Exact expected accepted length of any topologically ordered tree with path
;; probabilities `pi[0..n-1]` (`pi[0] = 1.0`): `E[L(T)] = 1 + sum_{i=1..n-1} pi[i]`.
(def (entropy-tree-expected-length (path-probs : :f32vector) (n : :fixnum)) => :flonum
  (let ((lim (fxmin n (f32vector-length path-probs))))
    (if (fx<= lim 1)
      1.0
      (let lp ((i 1) (acc 1.0))
        (if (fx>= i lim) acc
          (lp (fx+ i 1) (fl+ acc (%clamp-fl (f32vector-ref path-probs i) 0.0 1.0))))))))

;; Marginal expected-token gain per marginal MoE expert byte weight.
(def (entropy-tree-score-node (path-prob : :flonum)
                              (delta-experts : :fixnum)
                              (moe-lambda : :flonum := 0.0)) => :flonum
  (let ((p (%clamp-fl path-prob 0.0 1.0))
        (de (exact->inexact (fxmax 0 delta-experts)))
        (lm (if (and (flfinite? moe-lambda) (fl> moe-lambda 0.0)) moe-lambda 0.0)))
    (fl/ p (fl+ 1.0 (fl* lm de)))))

;; Build an optimal topologically sorted tree of up to `max-nodes` slots anchored
;; at `root-tok` from a list of `entropy-tree-node` candidates (whose `parent-slot`
;; refers to indices in the *candidate list* shifted by `+1`, or `0` for root).
;; Here `candidates` is a list of `(cand-parent-idx tok-id raw-prob delta-experts)`
;; where `cand-parent-idx = -1` attaches to root slot `0`, and `>= 0` attaches to
;; earlier candidate `cand-parent-idx`. Greedily selects the highest-scoring
;; reachable frontier nodes under `kappa` calibration and `moe-lambda` penalty.
;; Writes `(out-toks, out-pars, out-pis)` and returns `(values n-nodes expected-l branches)`.
(def (entropy-build-optimal-tree! (root-tok : :fixnum)
                                  candidates
                                  (max-nodes : :fixnum)
                                  (kappa : :flonum)
                                  (moe-lambda : :flonum)
                                  (out-toks : :s32vector)
                                  (out-pars : :s32vector)
                                  (out-pis  : :f32vector))
  (let* ((cap (fxmax 1 (fxmin max-nodes
                              (fxmin (s32vector-length out-toks)
                                     (fxmin (s32vector-length out-pars)
                                            (f32vector-length out-pis))))))
         (kap (%clamp-fl kappa 0.05 1.0))
         (cvec (list->vector candidates))
         (nc   (vector-length cvec))
         (sel-slot (make-s32vector nc -1))
         (n    1)
         (br   0))
    (s32vector-set! out-toks 0 root-tok)
    (s32vector-set! out-pars 0 -1)
    (f32vector-set! out-pis  0 1.0)
    (letrec ((has-sibling?
               (lambda ((ps : :fixnum) (tk : :fixnum)) => :boolean
                 (let lp ((i (fx+ ps 1))) => :boolean
                   (cond
                     ((fx>= i n) #f)
                     ((and (fx= (s32vector-ref out-pars i) ps)
                           (fx= (s32vector-ref out-toks i) tk)) #t)
                     (else (lp (fx+ i 1)))))))
             (child-cnt
               (lambda ((ps : :fixnum)) => :fixnum
                 (let lp ((i (fx+ ps 1)) (c 0 :- :fixnum)) => :fixnum
                   (if (fx>= i n) c
                     (lp (fx+ i 1) (if (fx= (s32vector-ref out-pars i) ps) (fx+ c 1) c)))))))
      (let pick ()
        (when (fx< n cap)
          (let lp ((i 0) (best-i -1) (best-sc -1.0) (best-ps -1) (best-pi 0.0) (best-tk -1))
            (if (fx>= i nc)
              (when (and (fx>= best-i 0) (fl> best-sc 0.0))
                (let ((pc (child-cnt best-ps)))
                  (s32vector-set! out-toks n best-tk)
                  (s32vector-set! out-pars n best-ps)
                  (f32vector-set! out-pis  n best-pi)
                  (s32vector-set! sel-slot best-i n)
                  (set! n (fx+ n 1))
                  (when (fx> pc 0) (set! br (fx+ br 1)))
                  (pick)))
              (if (fx>= (s32vector-ref sel-slot i) 0)
                (lp (fx+ i 1) best-i best-sc best-ps best-pi best-tk)
                (let* ((it  (vector-ref cvec i))
                       (cp  (:- (car it) :fixnum))
                       (tk  (:- (cadr it) :fixnum))
                       (rp  (:- (caddr it) :flonum))
                       (de  (:- (cadddr it) :fixnum))
                       (ps  (cond ((fx< cp 0) 0)
                                  ((fx< cp nc) (s32vector-ref sel-slot cp))
                                  (else -1))))
                  (if (or (fx< ps 0) (fx< tk 0) (has-sibling? ps tk))
                    (lp (fx+ i 1) best-i best-sc best-ps best-pi best-tk)
                    (let* ((pi (fl* (f32vector-ref out-pis ps) (%clamp-fl (fl* kap rp) 0.0 1.0)))
                           (sc (entropy-tree-score-node pi de moe-lambda)))
                      (if (fl> sc best-sc)
                        (lp (fx+ i 1) i sc ps pi tk)
                        (lp (fx+ i 1) best-i best-sc best-ps best-pi best-tk)))))))))))
    (values n (entropy-tree-expected-length out-pis n) br)))

;; ---------------------------------------------------------------------------
;; 3. Entropy-Gated Dynamic Width Selector & Live BPAT Governor
;; ---------------------------------------------------------------------------

(defstruct entropy-width-decision
  ((chosen-width   : :fixnum)
   (entropy-bits   : :flonum)
   (tier           : :symbol)
   (expected-l     : :flonum)
   (cost-ratio     : :flonum)
   (speedup-gain   : :flonum)
   (bpat-ratio     : :flonum)
   (observer-ok?   : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#entropy-width-decision)

(defstruct entropy-tree-governor
  ((b1-bytes          : :flonum)   ;; full B=1 wave bytes (for BPAT accounting)
   (has-moe?          : :boolean)
   (has-rec?          : :boolean)
   (moe-lambda        : :flonum)
   (margin-eps        : :flonum)
   (max-obs-frac      : :flonum)
   ;; Online calibrated acceptance multiplier `kappa` and latency ratios `tau(B)`
   (kappa-ewma        : :flonum)
   (t1-ms-ewma        : :flonum)
   (tau-b2            : :flonum)
   (tau-b4            : :flonum)
   (tau-b8            : :flonum)
   (tau-b16           : :flonum)
   ;; Live BPAT, Quotient Rate-Distortion & Maxwell's Demon telemetry
   (waves-observed        : :fixnum)
   (total-acc-toks        : :fixnum)
   (total-wave-bytes      : :flonum)
   (total-obs-bytes       : :flonum)
   (total-wave-ms         : :flonum)
   (total-obs-ms          : :flonum)
   (high-surprisal-b1     : :fixnum)
   (observer-throttles    : :fixnum)
   (quotient-waves        : :fixnum)
   (quotient-rejected     : :fixnum)
   (quotient-extra-toks   : :fixnum)
   (last-byzantine-digest : :fixnum)
   ;; Live silicon Shannon entropy feedback (`Theorems IE-3a..3c`, appended at tail for ABI!)
   (live-h-valid?         : :boolean)
   (live-h-ewma           : :flonum)
   (live-h-throttles      : :fixnum)
   ;; Count of clean live `B=1` silicon timing observations (preserved across turn resets!)
   (t1-obs-count          : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#entropy-tree-governor)

(def (create-entropy-tree-governor
       (b1-bytes   : :flonum  := 2380000000.0)
       (has-moe?   : :boolean := #f)
       (has-rec?   : :boolean := #f)
       (moe-lambda : :flonum  := 0.08)
       (margin-eps : :flonum  := +entropy-default-margin-eps+)
       (max-obs-f  : :flonum  := +entropy-default-max-obs-frac+))
  => entropy-tree-governor
  (make-entropy-tree-governor
    (flmax 1.0 b1-bytes) has-moe? has-rec?
    (if has-moe? (flmax 0.0 moe-lambda) 0.0)
    (flmax 0.0 margin-eps)
    (%clamp-fl max-obs-f 0.01 0.50)
    1.0
    (if has-moe? 22.5 16.7)
    (if has-moe? 1.55 1.42)
    (if has-moe? 2.15 2.00)
    (if has-moe? 2.60 1.90)
    (if has-moe? 3.85 2.75)
    0 0 0.0 0.0 0.0 0.0 0 0 0 0 0 0 #f 0.0 0 0))

;; Pure Lean-bound zero-hardcode jitter-robust `t1-ms-ewma` calibration
;; (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean` Theorems 14-19):
;;   - `obs-count == 0`: snap `100%` to the first live warm silicon `B=1` timing.
;;   - `w > 3.0 * p`: hard-reject `> 3x` thermal/OS spike.
;;   - `obs-count >= 1`, `w <= 3.0 * p`: clamp transient `[1.5x..3x]` swap stutters to
;;     `[0.65 * p, 1.50 * p]` before `0.50/0.50` (`obs == 1`) or `0.80/0.20` (`obs >= 2`),
;;     preventing single-wave swap jitter from collapsing `tau(B=4/8)`.
(def (entropy-governor-next-t1-ms-ewma
       (prev-t1 : :flonum)
       (wms : :flonum)
       (obs-count : :fixnum)) => :flonum
  (let ((w (flmax 0.5 (if (flfinite? wms) wms 1.0)))
        (p (flmax 0.5 (if (flfinite? prev-t1) prev-t1 1.0))))
    (cond
      ((fx<= obs-count 0) w)
      ((fl> w (fl* 3.0 p)) p)
      (else
       (let* ((lo (flmax 0.5 (fl* 0.65 p)))
              (hi (fl* 1.50 p))
              (cw (flmin hi (flmax lo w))))
         (if (fx= obs-count 1)
           (fl+ (fl* 0.50 p) (fl* 0.50 cw))
           (fl+ (fl* 0.80 p) (fl* 0.20 cw))))))))

(def (entropy-governor-calibrate-t1! (gov : entropy-tree-governor) (wms : :flonum)) => :void
  (when (and (flfinite? wms) (fl> wms 0.5))
    (using (g gov :- entropy-tree-governor)
      (set! g.t1-ms-ewma (entropy-governor-next-t1-ms-ewma g.t1-ms-ewma wms g.t1-obs-count))
      (set! g.t1-obs-count (fx+ g.t1-obs-count 1))))
  (void))

;; Direct regime-transition `t1-ms-ewma` seed (`MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
;; snaps immediately to the first warm shortlist `B=1` observation without dragging a
;; prior full-vocab `ZeroUlpExact` bootstrap across 8+ waves.
(def (entropy-governor-seed-t1! (gov : entropy-tree-governor) (wms : :flonum)) => :void
  (when (and (flfinite? wms) (fl> wms 0.5))
    (using (g gov :- entropy-tree-governor)
      (set! g.t1-ms-ewma (flmax 0.5 wms))
      (set! g.t1-obs-count (fxmax 1 (fx+ g.t1-obs-count 1)))))
  (void))

;; Invalidate `t1-obs-count` on bidirectional KV-regime shift (`SMH-4b`) so the next
;; clean warm `B=1` observation snaps `t1-ms-ewma` 100% to the new context bucket.
(def (entropy-governor-invalidate-t1! (gov : entropy-tree-governor)) => :void
  (set! (entropy-tree-governor-t1-obs-count gov) 0)
  (void))

;; Clear stale cross-turn live entropy latch (`AQS-3a`) while preserving calibrated
;; `t1-ms-ewma` and `tau-b{2,4,8,16}` so prior-turn spikes never throttle a new turn.
(def (entropy-governor-clear-live-h! (gov : entropy-tree-governor)) => :void
  (using (g gov :- entropy-tree-governor)
    (set! g.live-h-valid? #f)
    (set! g.live-h-ewma 0.0))
  (void))

(def (entropy-governor-reset! (gov : entropy-tree-governor)) => :void
  (using (g gov :- entropy-tree-governor)
    (set! g.waves-observed 0) (set! g.total-acc-toks 0)
    (set! g.total-wave-bytes 0.0) (set! g.total-obs-bytes 0.0)
    (set! g.total-wave-ms 0.0) (set! g.total-obs-ms 0.0)
    (set! g.high-surprisal-b1 0) (set! g.observer-throttles 0)
    (set! g.quotient-waves 0) (set! g.quotient-rejected 0)
    (set! g.quotient-extra-toks 0) (set! g.last-byzantine-digest 0)
    (set! g.live-h-valid? #f) (set! g.live-h-ewma 0.0) (set! g.live-h-throttles 0))
  (void))

(def (entropy-governor-set-b1-bytes! (gov : entropy-tree-governor) (bytes : :flonum)) => :void
  (set! (entropy-tree-governor-b1-bytes gov) (flmax 1.0 bytes))
  (void))

(def (entropy-governor-tau-for-width (gov : entropy-tree-governor) (B : :fixnum)) => :flonum
  (using (g gov :- entropy-tree-governor)
    (cond
      ((fx<= B 1)  1.0)
      ((fx= B 2)   g.tau-b2)
      ((fx< B 4)   (fl+ g.tau-b2 (fl* 0.5 (fl- g.tau-b4 g.tau-b2))))
      ((fx= B 4)   g.tau-b4)
      ((fx< B 8)   (fl+ g.tau-b4 (fl* (fl/ (exact->inexact (fx- B 4)) 4.0) (fl- g.tau-b8 g.tau-b4))))
      ((fx= B 8)   g.tau-b8)
      ((fx< B 16)  (fl+ g.tau-b8 (fl* (fl/ (exact->inexact (fx- B 8)) 8.0) (fl- g.tau-b16 g.tau-b8))))
      (else        g.tau-b16))))

;; Select optimal tree width `B* in [1..avail-n]` from prefix path probabilities
;; `path-probs[0..avail-n-1]` (sorted in greedy priority order!) and per-width
;; observer cost ratio `obs-ratio-fn : (B) -> C_obs(B) / t_1`.
(def (entropy-governor-select-width (gov : entropy-tree-governor)
                                    (root-h-bits : :flonum)
                                    (path-probs : :f32vector)
                                    (avail-n : :fixnum)
                                    (max-hw-b : :fixnum)
                                    (obs-ratio-fn : :procedure := (lambda (_b) 0.0)))
  => entropy-width-decision
  (using (g gov :- entropy-tree-governor)
    (let* ((tier (classify-entropy-tier root-h-bits))
           (cap  (fxmax 1 (fxmin avail-n max-hw-b))))
      ;; Tier-3 high-surprisal guardrail: never gamble wide verify waves when
      ;; local predictive entropy exceeds 3.5 bits and no strong child exists!
      (if (or (fx<= cap 1)
              (and (eq? tier 'tier3-high-surprisal)
                   (fl< (f32vector-ref path-probs 1) 0.35)
                   (fl<= (entropy-tree-expected-length path-probs (fxmin 4 cap))
                         (entropy-governor-tau-for-width g (fxmin 4 cap)))))
        (begin
          (when (eq? tier 'tier3-high-surprisal)
            (set! g.high-surprisal-b1 (fx+ g.high-surprisal-b1 1)))
          (make-entropy-width-decision 1 root-h-bits tier 1.0 1.0 1.0 1.0 #t))
        ;; Single-pass zero-allocation prefix-sum evaluation across candidate
        ;; tree widths B in {2, 3, 4, 8, 16} (plus exact `cap`).
        (let* ((plen   (f32vector-length path-probs))
               (lim    (fxmin cap plen))
               (obs0   (flmax 0.0 (:- (obs-ratio-fn 2) :flonum)))
               ;; Marginal baseline: if observer rollout already ran (`obs0 > 0`),
               ;; throwing away a valid tree still pays `1 + obs0` on `B = 1`!
               (best-g (if (fl> obs0 0.001)
                         (fl/ (fl+ 1.0 (fl* 0.5 g.margin-eps)) (fl+ 1.0 obs0))
                         (fl+ 1.0 g.margin-eps)))
               (best-b 1)
               (best-el 1.0)
               (best-c 1.0)
               (best-ok? #t))
          (let lp ((i 1) (acc 1.0))
            (when (fx< i cap)
              (let* ((el  (if (fx< i lim)
                            (fl+ acc (%clamp-fl (f32vector-ref path-probs i) 0.0 1.0))
                            acc))
                     (B   (fx+ i 1)))
                (when (or (fx= B 2) (fx= B 3) (fx= B 4) (fx= B 8) (fx= B 16) (fx= B cap))
                  (let* ((tau      (entropy-governor-tau-for-width g B))
                         (obs      (if (fx= B 2) obs0 (flmax 0.0 (:- (obs-ratio-fn B) :flonum))))
                         (obs-frac (fl/ obs (flmax 1.0 tau)))
                         (ok?      (or (fl<= obs 0.0001)
                                       (and (fl<= obs-frac g.max-obs-frac)
                                            (fl> (fl/ el (fl+ tau obs)) (fl/ 1.0 (fl+ 1.0 obs))))))
                         (c        (fl+ tau obs))
                         (gn       (fl/ el (flmax 0.001 c))))
                    (when (not ok?)
                      (set! g.observer-throttles (fx+ g.observer-throttles 1)))
                    (when (and ok? (fl> gn best-g))
                      (set! best-b B)
                      (set! best-g gn)
                      (set! best-el el)
                      (set! best-c c)
                      (set! best-ok? #t))))
                (lp (fx+ i 1) el))))
          (if (fx= best-b 1)
            (make-entropy-width-decision 1 root-h-bits tier 1.0 1.0 1.0 1.0 best-ok?)
            (make-entropy-width-decision
              best-b root-h-bits tier best-el best-c best-g (fl/ best-c best-el) best-ok?)))))))

;; Feed fresh live silicon Shannon entropy (from `LogitEntropySensor.` or
;; `ExactBitplaneLmHeadPruner.` exact margin) with calm-accelerated asymmetric
;; fail-closed EWMA (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean` Theorems 7-13):
;;   - Non-finite or `< 0.0` fails closed to `16.0 bits`.
;;   - High surprisal (`> 3.50 bits`) snaps upward in `0` waves.
;;   - Tier-1 calm (`<= 1.00 bits`) decays at half-life (`0.50 * old + 0.50 * h`) so
;;     punctuated 1-token surprisal spikes recover within 2 calm waves instead of 5.
;;   - Tier-2 prose (`1.00 < h <= 3.50 bits`) smooths at (`0.75 * old + 0.25 * h`).
(def (entropy-governor-observe-silicon-entropy!
       (gov : entropy-tree-governor)
       (h-bits : :flonum)) => :flonum
  (using (g gov :- entropy-tree-governor)
    (let* ((valid? (and (flfinite? h-bits) (fl>= h-bits 0.0)))
           (eff-h  (if valid? h-bits 16.0))
           (next   (cond
                     ((not valid?) 16.0)
                     ((not g.live-h-valid?) eff-h)
                     ((fl> eff-h +entropy-tier2-max-bits+) (flmax g.live-h-ewma eff-h))
                     ((fl<= eff-h +entropy-tier1-max-bits+) (fl+ (fl* 0.50 g.live-h-ewma) (fl* 0.50 eff-h)))
                     (else (fl+ (fl* 0.75 g.live-h-ewma) (fl* 0.25 eff-h))))))
      (set! g.live-h-valid? #t)
      (set! g.live-h-ewma next)
      next)))

;; Fast cold-probe gate for suffix/n-gram waves (eliminates negative-ROI cold
;; probes on high-surprisal creative prose — `Theorems IE-3a..3c`):
;;   - Unconditionally preserves `cand-width <= 1`, `hot-streak?`, `strong-cons?`.
;;   - Rejects negative-ROI cold probes (`match-len < 3`, i.e., weak unigram/bigram)
;;     whenever live silicon entropy exceeds `3.50 bits` (`tier3-high-surprisal`),
;;     while preserving exact `match-len >= 3` verbatim trigram matches!
;;   - Continuously modulates `match-len <= 2` cold acceptance prior when live
;;     silicon entropy is in `(1.00, 3.50] bits`.
(def (entropy-governor-admit-cold-probe? (gov : entropy-tree-governor)
                                         (match-len : :fixnum)
                                         (cand-width : :fixnum)
                                         (hot-streak? : :boolean)
                                         (strong-cons? : :boolean))
  => :boolean
  (using (g gov :- entropy-tree-governor)
    (cond
      ((or (fx<= cand-width 1) hot-streak? strong-cons?)
       #t)
      ((and g.live-h-valid? (fl> g.live-h-ewma +entropy-tier2-max-bits+) (fx< match-len 3))
       (set! g.live-h-throttles (fx+ g.live-h-throttles 1))
       #f)
      ((fx>= match-len 3)
       #t)
      (else
       (let* ((h-scale (if (and g.live-h-valid? (fl> g.live-h-ewma +entropy-tier1-max-bits+))
                         (flmax 0.25 (fl- 1.0 (fl* 0.15 g.live-h-ewma)))
                         1.0))
              (alpha   (fl* (fl* g.kappa-ewma h-scale) (if (fx>= match-len 2) 0.58 0.35)))
              (el      (if (fl>= alpha 0.999)
                         (exact->inexact cand-width)
                         (fl/ (fl- 1.0 (:- (expt alpha (exact->inexact cand-width)) :flonum))
                              (fl- 1.0 alpha))))
              (tau     (entropy-governor-tau-for-width g cand-width)))
         (fl> el (fl* tau (fl+ 1.0 g.margin-eps))))))))

;; Observe actual wave execution outcome, updating online `tau(B)`, calibration
;; `kappa`, and cumulative `BPAT` (Bytes-per-Accepted-Token) telemetry.
(def (entropy-governor-observe-wave! (gov : entropy-tree-governor)
                                     (B : :fixnum)
                                     (n-acc : :fixnum)
                                     (wave-ms : :flonum)
                                     (obs-ms : :flonum := 0.0)
                                     (wave-bytes-override : :flonum := -1.0)
                                     (obs-bytes : :flonum := 0.0)
                                     (predicted-el : :flonum := 0.0))
  => :void
  (using (g gov :- entropy-tree-governor)
    (let* ((wms   (flmax 0.01 (if (flfinite? wave-ms) wave-ms 1.0)))
           (oms   (flmax 0.0 (if (flfinite? obs-ms) obs-ms 0.0)))
           (na    (fxmax 1 n-acc))
           (wby   (if (fl>= wave-bytes-override 0.0)
                    wave-bytes-override
                    ;; Default effective wave bytes proportional to observed relative cost
                    (fl* g.b1-bytes (if (fx<= B 1) 1.0 (flmax 1.0 (fl/ wms (flmax 1.0 g.t1-ms-ewma))))))))
      (set! g.waves-observed (fx+ g.waves-observed 1))
      (set! g.total-acc-toks (fx+ g.total-acc-toks na))
      (set! g.total-wave-bytes (fl+ g.total-wave-bytes wby))
      (set! g.total-obs-bytes (fl+ g.total-obs-bytes (flmax 0.0 obs-bytes)))
      (set! g.total-wave-ms (fl+ g.total-wave-ms wms))
      (set! g.total-obs-ms (fl+ g.total-obs-ms oms))
      ;; Update EWMA latency ratios `tau(B)` from live GPU waves (skip 0-DRAM R1 lazy waves)
      (when (fl> wby 0.0)
        (if (fx<= B 1)
          (begin
            (set! g.t1-ms-ewma (entropy-governor-next-t1-ms-ewma g.t1-ms-ewma wms g.t1-obs-count))
            (set! g.t1-obs-count (fx+ g.t1-obs-count 1)))
          (let ((r (%clamp-fl (fl/ wms (flmax 1.0 g.t1-ms-ewma)) 0.85 6.0)))
            (cond
              ((fx<= B 2) (set! g.tau-b2 (fl+ (fl* 0.80 g.tau-b2) (fl* 0.20 r))))
              ((fx<= B 4) (set! g.tau-b4 (fl+ (fl* 0.80 g.tau-b4) (fl* 0.20 r))))
              ((fx<= B 8) (set! g.tau-b8 (fl+ (fl* 0.80 g.tau-b8) (fl* 0.20 r))))
              (else       (set! g.tau-b16 (fl+ (fl* 0.80 g.tau-b16) (fl* 0.20 r))))))))
      ;; Online acceptance calibration `kappa` (clamped `[0.65, 1.15]` to prevent
      ;; transient single-token entropy spikes from triggering a permanent throttle spiral)
      (when (and (fx> B 1) (fl> predicted-el 1.05))
        (let ((ratio (%clamp-fl (fl/ (exact->inexact na) predicted-el) 0.50 1.25)))
          (set! g.kappa-ewma (%clamp-fl (fl+ (fl* 0.85 g.kappa-ewma)
                                             (fl* 0.15 (fl* g.kappa-ewma ratio)))
                                        0.65 1.15))))))
  (void))

;; ---------------------------------------------------------------------------
;; 4. Idempotent Canonical Quotient-Space Verification (`H(Y / ~)`) & BPAT Hook
;;    Enforces dual syscall separation (`strict-bit-zero-ulp` vs
;;    `canonical-quotient-zero-ulp`), rejecting non-idempotent raw draft tokens
;;    (`N(y_d) != y_d`) fail-closed so KV/GDN hidden state and Byzantine
;;    transcripts remain identically synchronized with zero rewrite waves.
;; ---------------------------------------------------------------------------

(def (fnv1a-token-chain-digest toks)
  (let lp ((xs toks) (h 1469598103934665603))
    (if (null? xs)
      h
      (let* ((x (car xs))
             (h1 (bitwise-and (* (bitwise-xor h (bitwise-and x #xFFFFFFFF))
                                 1099511628211)
                              #x7FFFFFFFFFFFFFFF)))
        (lp (cdr xs) h1)))))

(def (verify-idempotent-quotient-wave
      syscall-mode norm-fn draft-tokens target-tokens kl-milli-list delta-kl-limit-milli)
  (cond
   ((eq? syscall-mode 'strict-bit-zero-ulp)
    (let lp ((ds draft-tokens) (ts target-tokens) (accepted '()))
      (cond
       ((or (null? ds) (null? ts))
        (let ((comm (reverse accepted)))
          (.o mode:                    syscall-mode
              status:                  'admitted-strict-chain
              accepted-count:          (length comm)
              kv-state-tokens:         comm
              transcript-tokens:       comm
              state-transcript-match?: #t
              byzantine-state-digest:  (fnv1a-token-chain-digest comm))))
       ((= (car ds) (car ts))
        (lp (cdr ds) (cdr ts) (cons (car ds) accepted)))
       (else
        (let ((comm (reverse (cons (car ts) accepted))))
          (.o mode:                    syscall-mode
              status:                  'strict-mismatch-fallback-to-target
              accepted-count:          (length comm)
              kv-state-tokens:         comm
              transcript-tokens:       comm
              state-transcript-match?: #t
              byzantine-state-digest:  (fnv1a-token-chain-digest comm)))))))
   ((eq? syscall-mode 'canonical-quotient-zero-ulp)
    ;; Fail-closed idempotence guard: EVERY draft token MUST satisfy N(y_d) == y_d.
    (if (let bad-lp ((ds draft-tokens))
          (if (null? ds) #f (or (not (= (car ds) (norm-fn (car ds)))) (bad-lp (cdr ds)))))
      (.o mode:                    syscall-mode
          status:                  'non-idempotent-raw-draft-rejected
          accepted-count:          0
          kv-state-tokens:         '()
          transcript-tokens:       '()
          state-transcript-match?: #t
          byzantine-state-digest:  (fnv1a-token-chain-digest '()))
      (let lp ((ds draft-tokens) (ts target-tokens) (kls kl-milli-list) (accepted '()))
        (cond
         ((or (null? ds) (null? ts) (null? kls))
          (let ((comm (reverse accepted)))
            (.o mode:                    syscall-mode
                status:                  'admitted-canonical-quotient-chain
                accepted-count:          (length comm)
                kv-state-tokens:         comm
                transcript-tokens:       comm
                state-transcript-match?: #t
                byzantine-state-digest:  (fnv1a-token-chain-digest comm))))
         ((and (= (car ds) (norm-fn (car ts)))
               (<= (car kls) delta-kl-limit-milli))
          (lp (cdr ds) (cdr ts) (cdr kls) (cons (car ds) accepted)))
         (else
          (let* ((can-t (norm-fn (car ts)))
                 (comm  (reverse (cons can-t accepted))))
            (.o mode:                    syscall-mode
                status:                  'quotient-divergence-rewound-to-canonical-target
                accepted-count:          (length comm)
                kv-state-tokens:         comm
                transcript-tokens:       comm
                state-transcript-match?: #t
                byzantine-state-digest:  (fnv1a-token-chain-digest comm))))))))
   (else
    (error "Unsupported quotient syscall mode" syscall-mode))))

;; Verify a speculative draft wave under `syscall-mode` and feed exact accepted
;; token count + observer telemetry directly into the governor's BPAT ledger.
(def (entropy-governor-verify-and-observe-quotient-wave!
      (gov : entropy-tree-governor)
      (syscall-mode : :symbol)
      norm-fn
      draft-tokens
      target-tokens
      kl-milli-list
      (delta-kl-limit-milli : :fixnum)
      (wave-ms : :flonum)
      (obs-ms : :flonum := 0.0)
      (wave-bytes-override : :flonum := -1.0)
      (obs-bytes : :flonum := 0.0)
      (predicted-el : :flonum := 0.0))
  (let* ((res    (verify-idempotent-quotient-wave
                   syscall-mode norm-fn draft-tokens target-tokens
                   kl-milli-list delta-kl-limit-milli))
         (status (.@ res status))
         (n-acc  (.@ res accepted-count))
         (digest (.@ res byzantine-state-digest))
         (B      (fxmax 1 (length draft-tokens))))
    (using (g gov :- entropy-tree-governor)
      (set! g.last-byzantine-digest (bitwise-and digest #x1FFFFFFFFFFFFFFF))
      (if (eq? status 'non-idempotent-raw-draft-rejected)
        (set! g.quotient-rejected (fx+ g.quotient-rejected 1))
        (begin
          (when (eq? syscall-mode 'canonical-quotient-zero-ulp)
            (set! g.quotient-waves (fx+ g.quotient-waves 1))
            (let ((strict-n (.@ (verify-idempotent-quotient-wave
                                  'strict-bit-zero-ulp norm-fn draft-tokens target-tokens
                                  kl-milli-list delta-kl-limit-milli)
                                accepted-count)))
              (when (fx> n-acc strict-n)
                (set! g.quotient-extra-toks (fx+ g.quotient-extra-toks (fx- n-acc strict-n))))))
          (entropy-governor-observe-wave!
            gov B n-acc wave-ms obs-ms wave-bytes-override obs-bytes predicted-el))))
    res))

(def (entropy-governor-bpat-bytes (gov : entropy-tree-governor)) => :flonum
  (using (g gov :- entropy-tree-governor)
    (if (fx<= g.total-acc-toks 0)
      g.b1-bytes
      (fl/ (fl+ g.total-wave-bytes g.total-obs-bytes)
           (exact->inexact g.total-acc-toks)))))

(def (entropy-governor-bpat-gb (gov : entropy-tree-governor)) => :flonum
  (fl/ (entropy-governor-bpat-bytes gov) 1000000000.0))

(def (entropy-governor-stats (gov : entropy-tree-governor)) => :list
  (using (g gov :- entropy-tree-governor)
    (let* ((bpat (entropy-governor-bpat-bytes g))
           (comp (if (fl> bpat 0.0) (fl/ g.b1-bytes bpat) 1.0)))
      `((waves-observed        . ,g.waves-observed)
        (total-acc-toks        . ,g.total-acc-toks)
        (bpat-gb               . ,(fl/ bpat 1000000000.0))
        (bpat-reduction-x      . ,comp)
        (kappa-ewma            . ,g.kappa-ewma)
        (t1-ms-ewma            . ,g.t1-ms-ewma)
        (tau-b2                . ,g.tau-b2)
        (tau-b4                . ,g.tau-b4)
        (tau-b8                . ,g.tau-b8)
        (tau-b16               . ,g.tau-b16)
        (high-surprisal-b1     . ,g.high-surprisal-b1)
        (observer-throttles    . ,g.observer-throttles)
        (quotient-waves        . ,g.quotient-waves)
        (quotient-rejected     . ,g.quotient-rejected)
        (quotient-extra-toks   . ,g.quotient-extra-toks)
        (last-byzantine-digest . ,g.last-byzantine-digest)
        (live-h-valid?         . ,g.live-h-valid?)
        (live-h-ewma           . ,g.live-h-ewma)
        (live-h-throttles      . ,g.live-h-throttles)
        (obs-time-ratio        . ,(if (fl> g.total-wave-ms 0.0)
                                    (fl/ g.total-obs-ms g.total-wave-ms)
                                    0.0))))))

(.def (EntropyTreeGovernor. self [AlgorithmEngineBase.])
  feature-name:                  'shannon-predictive-entropy-tree-governor
  implementation-name:           'exact-linearity-bpat-maxwell-demon-governor
  zero-ulp-exact?:               #t
  create:                        create-entropy-tree-governor
  entropy-probs:                 shannon-entropy-bits-from-probs
  entropy-logits:                shannon-entropy-bits-from-logits
  classify-tier:                 classify-entropy-tier
  observer-ok?:                  entropy-observer-admissible?
  build-tree!:                   entropy-build-optimal-tree!
  select-width:                  entropy-governor-select-width
  observe-silicon-entropy!:      entropy-governor-observe-silicon-entropy!
  observe-wave!:                 entropy-governor-observe-wave!
  token-chain-digest:            fnv1a-token-chain-digest
  quotient-verify:               verify-idempotent-quotient-wave
  verify-and-observe-quotient!:  entropy-governor-verify-and-observe-quotient-wave!
  bpat-gb:                       entropy-governor-bpat-gb
  stats:                         entropy-governor-stats)
