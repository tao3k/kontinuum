;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/precision-tier-gate
;;; Feature:   Shannon Entropy & Margin-Gated Adaptive Precision Tier Controller
;;;
;;; Separates low-entropy exploratory `<think>` clauses (executing on elastic
;;; low-bit + EoRA slabs for ~85-92% MoE RAM reclamation) from high-entropy
;;; math/logic forks, verification clauses, grammar-constrained steps, and
;;; final answers (fail-closed escalated to 0-ULP Exact-Window + async cold-ring
;;; lookahead), with hysteresis-damped de-escalation to prevent oscillation.
;;;
;;; Zero C/FFI, zero OS mutexes, unboxed flonum cell estimator, `< 180` LOC.

(export
  (struct-out precision-tier-policy)
  (struct-out precision-tier-state)
  create-precision-tier-policy
  create-precision-tier-state
  edvm-logits-entropy-and-margin/cell!
  edvm-precision-requires-exact?
  edvm-precision-gate-step!
  edvm-precision-gate-exact?
  edvm-precision-gate-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct precision-tier-policy
  ((margin-floor     : :flonum)  ;; escalate when top1 - top2 logit margin < margin-floor
   (entropy-ceiling  : :flonum)  ;; escalate when Shannon entropy (nats) > entropy-ceiling
   (hysteresis-steps : :fixnum)) ;; consecutive calm steps required before de-escalation
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#precision-tier-policy)

(defstruct precision-tier-state
  ((current-tier      : :symbol) ;; 'elastic-low-bit-eora | 'exact-window-0ulp
   (low-entropy-streak : :fixnum)
   (escalations       : :fixnum)
   (deescalations     : :fixnum)
   (exact-steps       : :fixnum)
   (elastic-steps     : :fixnum)
   (last-margin       : :flonum)
   (last-entropy      : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#precision-tier-state)

(def (create-precision-tier-policy
       margin-floor:     (mfloor : :flonum := 1.5)
       entropy-ceiling:  (eceil  : :flonum := 1.2)
       hysteresis-steps: (hyst   : :fixnum := 3))
  => precision-tier-policy
  (make-precision-tier-policy
    (flmax 0.0 (exact->inexact mfloor))
    (flmax 0.0 (exact->inexact eceil))
    (fxmax 1 hyst)))

(def (create-precision-tier-state
       initial-tier: (tier : :symbol := 'exact-window-0ulp))
  => precision-tier-state
  (let ((t (if (eq? tier 'elastic-low-bit-eora) 'elastic-low-bit-eora 'exact-window-0ulp)))
    (make-precision-tier-state t 0 0 0 0 0 0.0 0.0)))

;; Unboxed zero-allocation 2-pass exact Shannon entropy (nats) and top1-top2
;; logit margin written into `cell[0] = margin`, `cell[1] = entropy`.
;; Uses `cell[2]` as max1, `cell[3]` as max2 scratch (requires len >= 4).
(def (edvm-logits-entropy-and-margin/cell! (logits : :f32vector) (n : :fixnum)
                                           (cell : :f64vector)) => :void
  (declare (not safe))
  (if (##fx<= n 0)
    (begin
      (##f64vector-set! cell 0 0.0)
      (##f64vector-set! cell 1 0.0))
    (begin
      (##f64vector-set! cell 2 -inf.0) ;; top1
      (##f64vector-set! cell 3 -inf.0) ;; top2
      (let lp1 ((i 0))
        (when (##fx< i n)
          (let ((v (##f32vector-ref logits i)))
            (if (##fl> v (##f64vector-ref cell 2))
              (begin
                (##f64vector-set! cell 3 (##f64vector-ref cell 2))
                (##f64vector-set! cell 2 v))
              (when (##fl> v (##f64vector-ref cell 3))
                (##f64vector-set! cell 3 v))))
          (lp1 (##fx+ i 1))))
      (let ((m1 (##f64vector-ref cell 2))
            (m2 (##f64vector-ref cell 3)))
        ;; Margin = top1 - top2 (0.0 if single element or non-finite)
        (##f64vector-set! cell 0
          (if (and (##fx>= n 2) (##fl> m2 -inf.0)) (##fl- m1 m2) 0.0))
        ;; Pass 2: sum_i exp(x_i - m1) and sum_i (x_i - m1) * exp(x_i - m1)
        ;; Exact Shannon entropy: H = log(Z) - (sum (x_i - m1) * exp(x_i - m1)) / Z
        (##f64vector-set! cell 2 0.0) ;; Z
        (##f64vector-set! cell 3 0.0) ;; weighted shifted logit sum
        (let lp2 ((i 0))
          (when (##fx< i n)
            (let* ((d (##fl- (##f32vector-ref logits i) m1))
                   (w (##flexp d)))
              (##f64vector-set! cell 2 (##fl+ (##f64vector-ref cell 2) w))
              (##f64vector-set! cell 3 (##fl+ (##f64vector-ref cell 3) (##fl* d w))))
            (lp2 (##fx+ i 1))))
        (let ((z (##f64vector-ref cell 2)))
          (if (##fl> z 0.0)
            (let ((h (##fl- (##fllog z) (##fl/ (##f64vector-ref cell 3) z))))
              (##f64vector-set! cell 1 (if (##fl> h 0.0) h 0.0)))
            (##f64vector-set! cell 1 0.0))))))
  (void))

;; Pure fail-closed escalation predicate matching Lean 4 `requiresExactPrecision`.
(def (edvm-precision-requires-exact? (pol : precision-tier-policy)
                                     (exact-lossless? : :boolean)
                                     (grammar-constrained? : :boolean)
                                     (in-thinking-explore? : :boolean)
                                     (in-verify-or-answer? : :boolean)
                                     (margin : :flonum)
                                     (entropy : :flonum)) => :boolean
  (using (p pol :- precision-tier-policy)
    (or exact-lossless?
        grammar-constrained?
        in-verify-or-answer?
        (not in-thinking-explore?)
        (fl< margin p.margin-floor)
        (fl> entropy p.entropy-ceiling))))

;; Hysteresis-damped adaptive precision transition matching Lean 4 `stepPrecisionGate`.
(def (edvm-precision-gate-step! (pol : precision-tier-policy)
                                (st : precision-tier-state)
                                (exact-lossless? : :boolean)
                                (grammar-constrained? : :boolean)
                                (in-thinking-explore? : :boolean)
                                (in-verify-or-answer? : :boolean)
                                (margin : :flonum)
                                (entropy : :flonum)) => :symbol
  (using (p pol :- precision-tier-policy)
    (using (s st :- precision-tier-state)
      (set! s.last-margin margin)
      (set! s.last-entropy entropy)
      (if (edvm-precision-requires-exact?
            pol exact-lossless? grammar-constrained?
            in-thinking-explore? in-verify-or-answer? margin entropy)
        (begin
          (when (eq? s.current-tier 'elastic-low-bit-eora)
            (set! s.escalations (fx+ s.escalations 1)))
          (set! s.current-tier 'exact-window-0ulp)
          (set! s.low-entropy-streak 0)
          (set! s.exact-steps (fx+ s.exact-steps 1))
          'exact-window-0ulp)
        (let ((nxt-streak (fx+ s.low-entropy-streak 1))
              (min-h      (fxmax 1 p.hysteresis-steps)))
          (if (eq? s.current-tier 'elastic-low-bit-eora)
            (begin
              (set! s.low-entropy-streak nxt-streak)
              (set! s.elastic-steps (fx+ s.elastic-steps 1))
              'elastic-low-bit-eora)
            (if (fx>= nxt-streak min-h)
              (begin
                (set! s.current-tier 'elastic-low-bit-eora)
                (set! s.low-entropy-streak 0)
                (set! s.deescalations (fx+ s.deescalations 1))
                (set! s.elastic-steps (fx+ s.elastic-steps 1))
                'elastic-low-bit-eora)
              (begin
                (set! s.low-entropy-streak nxt-streak)
                (set! s.exact-steps (fx+ s.exact-steps 1))
                'exact-window-0ulp))))))))

(def (edvm-precision-gate-exact? (st : precision-tier-state)) => :boolean
  (eq? (precision-tier-state-current-tier st) 'exact-window-0ulp))

(def (edvm-precision-gate-stats (st : precision-tier-state)) => :list
  (using (s st :- precision-tier-state)
    (list (cons 'precision-tier        s.current-tier)
          (cons 'low-entropy-streak    s.low-entropy-streak)
          (cons 'precision-escalations s.escalations)
          (cons 'precision-deescalations s.deescalations)
          (cons 'precision-exact-steps s.exact-steps)
          (cons 'precision-elastic-steps s.elastic-steps)
          (cons 'last-logit-margin     s.last-margin)
          (cons 'last-logit-entropy    s.last-entropy))))
