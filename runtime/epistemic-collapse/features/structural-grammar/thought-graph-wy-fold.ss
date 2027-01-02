;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-wy-fold.ss` (RFC-0004 §3.1, §3.2 & §3.3 Online Closure)
;;;
;;; Pure-Scheme Axiom II + Axiom III+ Online Subgoal Condensation & `L2 -> L0`
;;; Upward Compilation Bridge for `ThoughtGraphAST <-> ASCENT`:
;;;   1. Complete Ternary Subgoal Markov Cut-Set (`Sigma_c = (S_c^rec, R_c^conv, T_c^emuu)`):
;;;      Snapshots and restores fast-weight GDN matrix `S_c`, `(c_k - 1) * D`
;;;      `Short-Conv1D` shift-register ring `R_c^conv`, and `EMUU-KV` span-contiguous
;;;      logical offset + Axiom I+ post-softcap second-order Boltzmann log-mass `mu_C^(2)`,
;;;      eliminating the 72-token `Short-Conv1D` seam shock (`rb2b`) at `0-ULP`.
;;;   2. Associative Left-Affine `WY-Fold` Monoid (`(A2, B2) o (A1, B1) = (A2 A1, A2 B1 + B2)`):
;;;      Discards `N_dirty` exploratory `<think>` tokens in `O(1)` upon `ASCENT` subgoal
;;;      certification and folds only the compact verified lemma `C_k*` with disjoint
;;;      prediction buffers (`out_y != out_u`).
;;;   3. Online `think-trap/governor` Triple-Barrier + `ShortCircuitEmmu.` `L2 -> L0`
;;;      Conformal Graduation Firewall (`bts3d`):
;;;      Couples `execute-thought-graph-ascent-cegar-step!` with `think-trap-session`
;;;      and gates `ShortCircuitEmmu.` `L0 Morphism TLB` installation strictly on
;;;      `R^LCB(G) <= tau_cert`, `SpecComplete`, `CompletenessWitness`, `!OOD`,
;;;      `fwht_dist <= 16`, `fact_epoch == lineage_epoch`, and `clean_hits >= 3`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/` imports, ZERO `Any`.

(import (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/continuation/features/think-trap/types
        :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss")

(export
  (struct-out thought-ternary-cut-state)
  (struct-out thought-wy-fold-outcome)
  (struct-out thought-trap-governed-outcome)
  (struct-out thought-l0-graduation-outcome)
  compute-post-softcap-boltzmann-mu2
  apply-softcap-with-post-mu2
  apply-softcap-with-pre-ln-naive
  make-thought-ternary-cut-root
  snapshot-thought-ternary-cut
  restore-gdn-only-without-conv-mutant
  step-thought-ternary-cut!
  max-f32-abs-diff
  compile-thought-wy-affine-step
  compose-thought-wy-affine-monoid
  apply-thought-wy-affine-monoid
  condense-certified-subgoal-wy-fold!
  govern-thought-graph-trap-step!
  promote-certified-thought-to-emmu-l0!)

;; ============================================================================
;; 1. Typed `final: #t` Domain Records
;; ============================================================================

(defstruct thought-ternary-cut-state
  ((cut-byte-pos          : :fixnum)
   (lineage-epoch         : :fixnum)
   (gdn-dim               : :fixnum)
   (gdn-state             : :f32vector)
   (gdn-gamma             : :flonum)
   (conv-kernel           : :fixnum)
   (conv-dim              : :fixnum)
   (conv-ring             : :f32vector)
   (emuu-logical-pos      : :fixnum)
   (emuu-logmass-mu2      : :flonum)
   (emuu-reclaimed-tokens : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-ternary-cut-state)

(defstruct thought-wy-fold-outcome
  ((admitted?          : :boolean)
   (reason             : :symbol)
   (folded-cut         : thought-ternary-cut-state)
   (dirty-discarded    : :fixnum)
   (net-lemma-tokens   : :fixnum)
   (reclaimed-kv-slots : :fixnum)
   (post-softcap-mu2   : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-wy-fold-outcome)

(defstruct thought-trap-governed-outcome
  ((force-close-think? : :boolean)
   (close-text         : :string)
   (action             : :symbol)
   (reason             : :symbol)
   (cegar-outcome      : thought-ascent-cegar-outcome)
   (trap-decision      : think-convergence-decision))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-trap-governed-outcome)

(defstruct thought-l0-graduation-outcome
  ((admitted?     : :boolean)
   (graduated-l0? : :boolean)
   (slot          : :fixnum)
   (clean-hits    : :fixnum)
   (reason        : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-l0-graduation-outcome)

;; ============================================================================
;; 2. Axiom I+ Post-Softcap Second-Order Boltzmann Log-Mass (`mu_C^(2)`)
;; ============================================================================

(def (%fl-tanh (x : :flonum)) => :flonum
  (cond
    ((fl> x 20.0)  1.0)
    ((fl< x -20.0) -1.0)
    (else
     (let ((e2 (flexp (fl* 2.0 x))))
       (fl/ (fl- e2 1.0) (fl+ e2 1.0))))))

(def (%fl-sech4 (x : :flonum)) => :flonum
  (let* ((th (%fl-tanh x))
         (s2 (flmax 0.0 (fl- 1.0 (fl* th th)))))
    (fl* s2 s2)))

;; Axiom I+ `mu_C^(2) = ln|C| + 0.5 * sigma_z^2 * sech^4(mean_logit / gamma)`.
(def (compute-post-softcap-boltzmann-mu2 (cluster-size : :fixnum)
                                         (logit-var    : :flonum := 0.0)
                                         (mean-logit   : :flonum := 0.0)
                                         (gamma        : :flonum := 30.0))
  => :flonum
  (if (fx<= cluster-size 1)
    0.0
    (let* ((eff-g (if (fl> gamma 0.0) gamma 30.0))
           (ln-c  (fllog (exact->inexact cluster-size)))
           (corr  (fl* 0.5 (fl* (flmax 0.0 logit-var)
                                (%fl-sech4 (fl/ mean-logit eff-g))))))
      (fl+ ln-c corr))))

;; Post-softcap mass injection (`s = gamma * tanh(u / gamma) + mu_C^(2)`):
;; strictly preserves Boltzmann partition mass even near softcap saturation!
(def (apply-softcap-with-post-mu2 (raw-logit : :flonum)
                                  (mu2       : :flonum)
                                  (gamma     : :flonum := 30.0))
  => :flonum
  (let ((eff-g (if (fl> gamma 0.0) gamma 30.0)))
    (fl+ (fl* eff-g (%fl-tanh (fl/ raw-logit eff-g))) mu2)))

;; Red-Team Mutant `rb1b` baseline: pre-softcap `+ln|C|` saturates strictly <= `gamma`.
(def (apply-softcap-with-pre-ln-naive (raw-logit    : :flonum)
                                      (cluster-size : :fixnum)
                                      (gamma        : :flonum := 30.0))
  => :flonum
  (let* ((eff-g (if (fl> gamma 0.0) gamma 30.0))
         (ln-c  (if (fx> cluster-size 1) (fllog (exact->inexact cluster-size)) 0.0)))
    (fl* eff-g (%fl-tanh (fl/ (fl+ raw-logit ln-c) eff-g)))))

;; ============================================================================
;; 3. Complete Ternary Markov Cut-Set (`S_c^rec, R_c^conv, T_c^emuu`) & `WY-Fold`
;; ============================================================================

(def (%clone-f32vec (src : :f32vector)) => :f32vector
  (let* ((n   (f32vector-length src))
         (dst (make-f32vector n 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (f32vector-set! dst i (f32vector-ref src i)))
    dst))

(def (max-f32-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (:- (let lp ((i 0) (mx 0.0))
          (if (fx>= i n)
            mx
            (let ((df (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
              (lp (fx+ i 1) (if (fl> df mx) df mx)))))
        :flonum)))

(def (make-thought-ternary-cut-root (dim            : :fixnum := 8)
                                    (conv-kernel    : :fixnum := 4)
                                    (cut-byte-pos   : :fixnum := 0)
                                    (lineage-epoch  : :fixnum := 1)
                                    (logical-pos    : :fixnum := 0))
  => thought-ternary-cut-state
  (let* ((eff-d (fxmax 2 dim))
         (eff-k (fxmax 2 conv-kernel))
         (s-len (fx* eff-d eff-d))
         (r-len (fx* (fx- eff-k 1) eff-d))
         (s-vec (make-f32vector s-len 0.0))
         (r-vec (make-f32vector r-len 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i s-len))
      (f32vector-set! s-vec i (fl* 0.04 (flsin (exact->inexact (fx+ i 1))))))
    (do ((j 0 (fx+ j 1))) ((fx>= j r-len))
      (f32vector-set! r-vec j (fl* 0.02 (flcos (exact->inexact (fx+ j 1))))))
    (make-thought-ternary-cut-state
      cut-byte-pos lineage-epoch eff-d s-vec 1.0 eff-k eff-d r-vec logical-pos 0.0 0)))

(def (snapshot-thought-ternary-cut (cut : thought-ternary-cut-state))
  => thought-ternary-cut-state
  (using (c cut :- thought-ternary-cut-state)
    (make-thought-ternary-cut-state
      c.cut-byte-pos
      c.lineage-epoch
      c.gdn-dim
      (%clone-f32vec c.gdn-state)
      c.gdn-gamma
      c.conv-kernel
      c.conv-dim
      (%clone-f32vec c.conv-ring)
      c.emuu-logical-pos
      c.emuu-logmass-mu2
      c.emuu-reclaimed-tokens)))

;; Red-Team Mutant `rb2b` helper: restores ONLY `S_c` while leaking the dirty
;; `Short-Conv1D` shift-register ring `R_dirty^conv` across the subgoal boundary!
(def (restore-gdn-only-without-conv-mutant (saved-cut : thought-ternary-cut-state)
                                           (dirty-cut : thought-ternary-cut-state))
  => thought-ternary-cut-state
  (using ((s saved-cut :- thought-ternary-cut-state)
          (d dirty-cut :- thought-ternary-cut-state))
    (make-thought-ternary-cut-state
      s.cut-byte-pos
      s.lineage-epoch
      s.gdn-dim
      (%clone-f32vec s.gdn-state)
      s.gdn-gamma
      s.conv-kernel
      s.conv-dim
      (%clone-f32vec d.conv-ring)
      s.emuu-logical-pos
      s.emuu-logmass-mu2
      s.emuu-reclaimed-tokens)))

;; Advance one causal token `x-vec` through:
;;   (1) `(c_k - 1)`-tap causal `Short-Conv1D` shift-register ring `R_t^conv`, AND
;;   (2) Rank-1 GDN Delta-Rule `S_t = alpha * S_{t-1} + k_t * (beta * (v_t - S_{t-1}^T k_t))^T`
;;       using strictly disjoint `pred` buffer (`out_y != out_u`).
(def (step-thought-ternary-cut! (cut   : thought-ternary-cut-state)
                                (x-vec : :f32vector)
                                (alpha : :flonum := 0.96)
                                (beta  : :flonum := 0.18))
  => thought-ternary-cut-state
  (using (c cut :- thought-ternary-cut-state)
    (let* ((d     c.gdn-dim)
           (taps  (fx- c.conv-kernel 1))
           (ring  c.conv-ring)
           (S     c.gdn-state)
           (c-out (make-f32vector d 0.0))
           (k-vec (make-f32vector d 0.0))
           (v-vec (make-f32vector d 0.0))
           (pred  (make-f32vector d 0.0)))
      ;; 1. Causal `Short-Conv1D` tap blend (`w_0 = 0.55`, tap weights `0.25 / tap_idx`)
      (do ((i 0 (fx+ i 1))) ((fx>= i d))
        (let ((xi (if (fx< i (f32vector-length x-vec)) (f32vector-ref x-vec i) 0.0)))
          (let lp ((t 0) (acc (fl* 0.55 xi)))
            (if (fx>= t taps)
              (begin
                (f32vector-set! c-out i acc)
                (f32vector-set! k-vec i acc)
                (f32vector-set! v-vec i (fl- (fl* 1.25 xi) (fl* 0.35 acc))))
              (let* ((w   (fl/ 0.25 (exact->inexact (fx+ t 1))))
                     (rv  (f32vector-ref ring (fx+ (fx* t d) i))))
                (lp (fx+ t 1) (fl+ acc (fl* w rv))))))))
      ;; Shift `Short-Conv1D` ring (`tap_{t} <- tap_{t-1}`, `tap_0 <- x_t`)
      (let shift-taps ((t (fx- taps 1)))
        (when (fx> t 0)
          (let ((dst-off (fx* t d))
                (src-off (fx* (fx- t 1) d)))
            (do ((i 0 (fx+ i 1))) ((fx>= i d))
              (f32vector-set! ring (fx+ dst-off i) (f32vector-ref ring (fx+ src-off i)))))
          (shift-taps (fx- t 1))))
      (do ((i 0 (fx+ i 1))) ((fx>= i d))
        (f32vector-set! ring i (if (fx< i (f32vector-length x-vec)) (f32vector-ref x-vec i) 0.0)))
      ;; 2. Disjoint prediction `pred = S_{t-1}^T k_t` (`pred` strictly separate from `S` & `k-vec`!)
      (do ((col 0 (fx+ col 1))) ((fx>= col d))
        (let rlp ((row 0) (acc 0.0))
          (if (fx>= row d)
            (f32vector-set! pred col acc)
            (rlp (fx+ row 1)
                 (fl+ acc (fl* (f32vector-ref S (fx+ (fx* row d) col))
                               (f32vector-ref k-vec row)))))))
      ;; 3. Rank-1 Delta-Rule update on `S`
      (do ((row 0 (fx+ row 1))) ((fx>= row d))
        (let ((kr (f32vector-ref k-vec row))
              (rb (fx* row d)))
          (do ((col 0 (fx+ col 1))) ((fx>= col d))
            (let ((res (fl* beta (fl- (f32vector-ref v-vec col) (f32vector-ref pred col)))))
              (f32vector-set! S (fx+ rb col)
                              (fl+ (fl* alpha (f32vector-ref S (fx+ rb col)))
                                   (fl* kr res)))))))
      (set! c.gdn-gamma (fl* c.gdn-gamma alpha))
      (set! c.emuu-logical-pos (fx+ c.emuu-logical-pos 1))
      cut)))

;; Left-affine GDN representation `S_t = S_{t-1} A_t + B_t` for associative `WY-Fold` proof:
;; Since `(S_{t-1}^T k)^T = k^T S_{t-1}`, row-major `S_t = alpha S_{t-1} - beta (k k^T) S_{t-1} + beta k v^T`
;; = `(alpha I - beta k k^T) S_{t-1} + beta k v^T` = `A_t S_{t-1} + B_t`!
(def (%mat-mul-f32 (A : :f32vector) (B : :f32vector) (d : :fixnum)) => :f32vector
  (let ((C (make-f32vector (fx* d d) 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i d))
      (let ((ib (fx* i d)))
        (do ((j 0 (fx+ j 1))) ((fx>= j d))
          (let klp ((k 0) (acc 0.0))
            (if (fx>= k d)
              (f32vector-set! C (fx+ ib j) acc)
              (klp (fx+ k 1)
                   (fl+ acc (fl* (f32vector-ref A (fx+ ib k))
                                 (f32vector-ref B (fx+ (fx* k d) j))))))))))
    C))

(def (compile-thought-wy-affine-step (d     : :fixnum)
                                     (alpha : :flonum)
                                     (beta  : :flonum)
                                     (k-vec : :f32vector)
                                     (v-vec : :f32vector))
  => :pair
  (let ((A (make-f32vector (fx* d d) 0.0))
        (B (make-f32vector (fx* d d) 0.0)))
    (do ((r 0 (fx+ r 1))) ((fx>= r d))
      (let ((rb (fx* r d))
            (kr (f32vector-ref k-vec r)))
        (do ((c 0 (fx+ c 1))) ((fx>= c d))
          (let ((diag (if (fx= r c) alpha 0.0)))
            (f32vector-set! A (fx+ rb c)
                            (fl- diag (fl* beta (fl* kr (f32vector-ref k-vec c)))))
            (f32vector-set! B (fx+ rb c)
                            (fl* beta (fl* kr (f32vector-ref v-vec c))))))))
    (cons A B)))

;; Associative composition `(A2, B2) o (A1, B1) = (A2 A1, A2 B1 + B2)`.
(def (compose-thought-wy-affine-monoid (op2 : :pair) (op1 : :pair) (d : :fixnum)) => :pair
  (let* ((A2 (:- (car op2) :f32vector))
         (B2 (:- (cdr op2) :f32vector))
         (A1 (:- (car op1) :f32vector))
         (B1 (:- (cdr op1) :f32vector))
         (A  (%mat-mul-f32 A2 A1 d))
         (AB (%mat-mul-f32 A2 B1 d))
         (sz (fx* d d)))
    (do ((i 0 (fx+ i 1))) ((fx>= i sz))
      (f32vector-set! AB i (fl+ (f32vector-ref AB i) (f32vector-ref B2 i))))
    (cons A AB)))

(def (apply-thought-wy-affine-monoid (op : :pair) (S0 : :f32vector) (d : :fixnum)) => :f32vector
  (let* ((A  (:- (car op) :f32vector))
         (B  (:- (cdr op) :f32vector))
         (AS (%mat-mul-f32 A S0 d))
         (sz (fx* d d)))
    (do ((i 0 (fx+ i 1))) ((fx>= i sz))
      (f32vector-set! AS i (fl+ (f32vector-ref AS i) (f32vector-ref B i))))
    AS))

;; Axiom II Transactional Subgoal Condensation (`WY-Fold`):
;; Discards `dirty-token-count` exploratory tokens in `O(1)` by restoring the
;; complete ternary cut `saved-cut`, folds only `lemma-token-vecs` (`C_k*`), and
;; mounts the post-softcap second-order Boltzmann log-mass `mu_C^(2)`.
(def (condense-certified-subgoal-wy-fold!
       (saved-cut          : thought-ternary-cut-state)
       (dirty-token-count  : :fixnum)
       (lemma-token-vecs   : :list)
       (subgoal-risk-milli : :integer)
       unified-floor-byte: (unified-floor-byte : :fixnum := 0)
       tau-cert-milli:     (tau-cert-milli     : :integer := +ascent-tau-cert-default-milli+)
       alpha:              (alpha              : :flonum := 0.96)
       beta:               (beta               : :flonum := 0.18)
       logit-var:          (logit-var          : :flonum := 0.36)
       mean-logit:         (mean-logit         : :flonum := 18.0)
       softcap-gamma:      (softcap-gamma      : :flonum := 30.0))
  => thought-wy-fold-outcome
  (using (s saved-cut :- thought-ternary-cut-state)
    (let ((net-n (length lemma-token-vecs)))
      (cond
        ((fx< s.cut-byte-pos unified-floor-byte)
         (make-thought-wy-fold-outcome
           #f 'cut-below-unified-irreversible-floor
           (snapshot-thought-ternary-cut saved-cut) 0 0 0 0.0))
        ((> subgoal-risk-milli tau-cert-milli)
         (make-thought-wy-fold-outcome
           #f 'conformal-risk-exceeds-tau-cert
           (snapshot-thought-ternary-cut saved-cut) 0 0 0 0.0))
        ((or (fx<= net-n 0) (fx>= net-n dirty-token-count))
         (make-thought-wy-fold-outcome
           #f 'no-net-condensation-gain
           (snapshot-thought-ternary-cut saved-cut) 0 net-n 0 0.0))
        (else
         (let* ((restored  (snapshot-thought-ternary-cut saved-cut))
                (reclaimed (fx- dirty-token-count net-n))
                (mu2       (compute-post-softcap-boltzmann-mu2
                             reclaimed logit-var mean-logit softcap-gamma)))
           (for-each
             (lambda (xv)
               (step-thought-ternary-cut! restored (:- xv :f32vector) alpha beta))
             lemma-token-vecs)
           (using (r restored :- thought-ternary-cut-state)
             ;; Span-contiguous logical jump >= 2 across excised `reclaimed` span (`bts1b`)
             (set! r.emuu-logical-pos (fx+ s.emuu-logical-pos (fx+ net-n 2)))
             (set! r.emuu-logmass-mu2 (fl+ s.emuu-logmass-mu2 mu2))
             (set! r.emuu-reclaimed-tokens (fx+ s.emuu-reclaimed-tokens reclaimed)))
           (make-thought-wy-fold-outcome
             #t 'ternary-wy-fold-committed restored
             dirty-token-count net-n reclaimed mu2)))))))

;; ============================================================================
;; 4. Online `think-trap/governor` + `ShortCircuitEmmu.` `L2 -> L0` Graduation
;; ============================================================================

;; Couple `execute-thought-graph-ascent-cegar-step!` directly with `think-trap-session`
;; (`runtime/continuation/features/think-trap/governor.ss`):
;; Emits `" </think>\n\n"` (`'force-close-think-r1-hard`) IFF BOTH:
;;   (A) `ASCENT` 60-bit Conformal Semiring returns `'short-circuit-think` (`R^LCB <= tau_cert`), AND
;;   (B) `think-trap-session` satisfies the Triple-Barrier (`mode = 'certified-shortcircuit`,
;;       `think_steps >= min_think_budget`, `stable_count >= min_stable_k`, `open_fact_traps == 0`)!
(def (govern-thought-graph-trap-step!
       (trap-sess      : think-trap-session)
       (source         : :string)
       (spec           : ascent-think-spec)
       answer-vote
       meta-holes:           (meta-holes           : :list    := '())
       risk-profiles:        (risk-profiles        : :list    := '())
       lineage-epoch:        (lineage-epoch        : :fixnum  := 1)
       unified-floor-byte:   (unified-floor-byte   : :fixnum  := 0)
       tau-cert-milli:       (tau-cert-milli       : :integer := +ascent-tau-cert-default-milli+)
       completeness-witness?: (completeness-witness? : :boolean := #t))
  => thought-trap-governed-outcome
  (let* ((trap-dec (think-trap-session-record-step! trap-sess answer-vote))
         (cegar    (execute-thought-graph-ascent-cegar-step!
                     source spec
                     meta-holes: meta-holes
                     risk-profiles: risk-profiles
                     lineage-epoch: lineage-epoch
                     unified-floor-byte: unified-floor-byte
                     tau-cert-milli: tau-cert-milli
                     completeness-witness?: completeness-witness?))
         (c-act    (thought-ascent-cegar-outcome-action cegar))
         (t-close? (think-convergence-decision-force-close-think? trap-dec)))
    (cond
      ((and (eq? c-act 'short-circuit-think) t-close?)
       (think-trap-session-record-shortcircuit!
         trap-sess
         'ascent-conformal-and-triple-barrier
         (think-convergence-decision-think-steps trap-dec)
         (think-convergence-decision-stable-count trap-dec))
       (make-thought-trap-governed-outcome
         #t "</think>\n\n" 'force-close-think-r1-hard
         'ascent-conformal-and-triple-barrier cegar trap-dec))
      ((eq? c-act 'cegar-culprit-repaired)
       (make-thought-trap-governed-outcome
         #f "" 'cegar-culprit-repaired 'culprit-cone-invalidated cegar trap-dec))
      ((and t-close? (not (eq? c-act 'short-circuit-think)))
       ;; Block dogmatic early `</think>` closure when `ASCENT` conformal risk is uncertified!
       (make-thought-trap-governed-outcome
         #f "" 'blocked-by-ascent-conformal-risk c-act cegar trap-dec))
      (else
       (make-thought-trap-governed-outcome
         #f "" 'continue (think-convergence-decision-reason trap-dec) cegar trap-dec)))))

;; Axiom III+ `bts3d` `L2 -> L0 Morphism TLB` Upward Compilation Gate:
;; Promotes a certified `<think>` trajectory into `ShortCircuitEmmu.` `L0 Morphism TLB`
;; strictly when ALL 7 formal firewall conditions hold!
(def (promote-certified-thought-to-emmu-l0!
       emmu
       (slot                  : :fixnum)
       eva
       (morphism-handler      : :procedure)
       (conformal-report      : ascent-conformal-report)
       (active-lineage-epoch  : :fixnum)
       (fact-lineage-epoch    : :fixnum)
       spec-complete?:        (spec-complete?        : :boolean := #t)
       completeness-witness?: (completeness-witness? : :boolean := #t)
       ood-detected?:         (ood-detected?         : :boolean := #f)
       fwht-distance:         (fwht-distance         : :fixnum  := 4)
       observed-clean-hits:   (observed-clean-hits   : :fixnum  := 3)
       tau-cert-milli:        (tau-cert-milli        : :integer := +ascent-tau-cert-default-milli+))
  => thought-l0-graduation-outcome
  (using (r conformal-report :- ascent-conformal-report)
    (cond
      ((pair? r.conflicts)
       (make-thought-l0-graduation-outcome #f #f -1 0 'unsat-conflict-tainted))
      (ood-detected?
       (make-thought-l0-graduation-outcome #f #f -1 0 'ood-mahalanobis-rejected))
      ((not completeness-witness?)
       (make-thought-l0-graduation-outcome #f #f -1 0 'missing-open-world-completeness-witness))
      ((not spec-complete?)
       (make-thought-l0-graduation-outcome #f #f -1 0 'grammar-spec-incomplete))
      ((not (fx= fact-lineage-epoch active-lineage-epoch))
       (make-thought-l0-graduation-outcome #f #f -1 0 'stale-lineage-epoch-mismatch))
      ((> r.total-risk-milli tau-cert-milli)
       (make-thought-l0-graduation-outcome #f #f -1 0 'conformal-risk-exceeds-tau-cert))
      ((or (fx< fwht-distance 0) (fx> fwht-distance +policy-max-trust-radius+))
       (make-thought-l0-graduation-outcome #f #f -1 0 'fwht-trust-radius-exceeded))
      ((fx< observed-clean-hits +jit-min-hotness+)
       (make-thought-l0-graduation-outcome #f #f -1 observed-clean-hits 'below-probationary-hotness-k3))
      (else
       (let ((installed-slot (.call emmu install-l0! slot eva morphism-handler #f fwht-distance)))
         (if (fx< installed-slot 0)
           (make-thought-l0-graduation-outcome #f #f -1 0 'emmu-slab-slot-out-of-range)
           (let lp ((i 0) (grad? #f))
             (if (fx>= i observed-clean-hits)
               (make-thought-l0-graduation-outcome
                 #t (and grad? #t) installed-slot observed-clean-hits 'graduated-l0-morphism-tlb)
               (lp (fx+ i 1) (.call emmu confirm-hit! installed-slot))))))))))
