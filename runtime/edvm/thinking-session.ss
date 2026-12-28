;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/thinking-session
;;; Feature:   Beyond-Transformer Long-Thinking Causal Clause Session Controller
;;;
;;; Unifies hierarchical causal DAG clause stamping, non-chronological dead-branch
;;; DRed excision + logical RoPE compaction, ephemeral `<think>` scratchpad fold
;;; with dual-view audit conservation, exact-lossless firewall + unboxed rolling
;;; periodicity spin breaker, and clause-coupled elastic MoE expert unloading.
;;;
;;; Zero C/FFI, zero OS mutexes (128B `still` telemetry sink), strictly typed, `< 340` LOC.

(import :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        "./manifold-state.ss"
        "./intent-moe-bank-core.ss"
        "./precision-tier-gate.ss")

(export
  (import: "./precision-tier-gate.ss")
  (struct-out edvm-thinking-policy) (struct-out edvm-thinking-session)
  (struct-out edvm-thinking-step-decision)
  create-edvm-thinking-policy create-edvm-thinking-session
  edvm-thinking-enter-think! edvm-thinking-open-clause! edvm-thinking-switch-clause!
  edvm-thinking-observe-step! edvm-thinking-observe-logits!
  edvm-thinking-prewarm-clause-priors! edvm-thinking-refute-clause!
  edvm-thinking-close-and-fold! edvm-thinking-set-audit-view!
  edvm-thinking-session-stats default-edvm-thinking-session-telemetry-sink
  edvm-thinking-session-metrics reset-edvm-thinking-session-metrics!)

(declare (block) (standard-bindings) (extended-bindings))

(def +edvm-think-spin-ring-cap+ 32)
(def +edvm-think-max-clauses+   62)

;; 128B zero-mutex `still` telemetry sink:
;;   0=sessions-created   1=clauses-opened     2=clauses-refuted
;;   3=think-steps        4=spin-closes        5=certified-closes
;;   6=budget-closes      7=scratchpad-folds
(def default-edvm-thinking-session-telemetry-sink
  (make-still-telemetry-sink
    8 '(eth-sessions-created eth-clauses-opened eth-clauses-refuted eth-think-steps
        eth-spin-closes eth-certified-closes eth-budget-closes eth-scratchpad-folds)))

(def (%eth-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-edvm-thinking-session-telemetry-sink slot delta))
  (void))

(def (%eth-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-edvm-thinking-session-telemetry-sink slot)))
    s))

(def (reset-edvm-thinking-session-metrics!) => :void
  (telemetry-sink-reset! default-edvm-thinking-session-telemetry-sink)
  (void))

(def (edvm-thinking-session-metrics) => :list
  (list (cons 'sessions-created (%eth-tel-ref 0)) (cons 'clauses-opened (%eth-tel-ref 1))
        (cons 'clauses-refuted (%eth-tel-ref 2))  (cons 'think-steps (%eth-tel-ref 3))
        (cons 'spin-closes (%eth-tel-ref 4))      (cons 'certified-closes (%eth-tel-ref 5))
        (cons 'budget-closes (%eth-tel-ref 6))    (cons 'scratchpad-folds (%eth-tel-ref 7))))

(defstruct edvm-thinking-policy
  ((mode             : :symbol)   ;; 'exact-lossless | 'certified-shortcircuit
   (min-think-budget : :fixnum)
   (max-think-budget : :fixnum)   ;; 0 = unbounded
   (spin-period-max  : :fixnum)
   (spin-threshold   : :fixnum)
   (boundary-grace   : :fixnum)
   (ephemeral-fold?  : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#edvm-thinking-policy)

(defstruct edvm-thinking-step-decision
  ((action          : :symbol)   ;; 'keep-thinking | 'force-close-budget | 'force-close-certified | 'force-close-spin
   (force-close?    : :boolean)
   (spin-streak     : :fixnum)
   (detected-period : :fixnum)
   (think-tokens    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#edvm-thinking-step-decision)

(defstruct edvm-thinking-session
  ((policy               : edvm-thinking-policy)
   (manifold             : edvm-seq-manifold)
   (bi-layout            : :t)       ;; optional block-isolated-kv-layout or #f
   (in-thinking?         : :boolean)
   (closed?              : :boolean)
   (folded?              : :boolean)
   (close-reason         : :symbol)
   (think-root-clause    : :fixnum)
   (next-clause-id       : :fixnum)
   (active-clause-id     : :fixnum)
   (clause-anc-masks     : :s64vector)
   (clause-parent-ids    : :s32vector)
   (think-clauses        : :list)
   (refuted-clauses      : :list)
   (think-tokens         : :fixnum)
   (spin-ring            : :s32vector)
   (spin-head            : :fixnum)
   (spin-count           : :fixnum)
   (spin-streak          : :fixnum)
   (detected-period      : :fixnum)
   (moe-unloads-total    : :fixnum)
   (precision-policy     : precision-tier-policy)
   (precision-state      : precision-tier-state)
   (logit-cell           : :f64vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#edvm-thinking-session)

(def (create-edvm-thinking-policy
       mode:             (mode : :symbol := 'certified-shortcircuit)
       min-think-budget: (min-b : :fixnum := 32)
       max-think-budget: (max-b : :fixnum := 0)
       spin-period-max:  (pmax  : :fixnum := 8)
       spin-threshold:   (sthr  : :fixnum := 4)
       boundary-grace:   (grace : :fixnum := 8)
       ephemeral-fold?:  (efold : :boolean := #t))
  => edvm-thinking-policy
  (let ((m (if (eq? mode 'exact-lossless) 'exact-lossless 'certified-shortcircuit)))
    (make-edvm-thinking-policy
      m (fxmax 1 min-b) (fxmax 0 max-b)
      (fxmax 1 (fxmin 8 pmax)) (fxmax 2 sthr) (fxmax 0 grace) efold)))

(def (create-edvm-thinking-session (mf : edvm-seq-manifold)
                                   policy:           (pol : edvm-thinking-policy := (create-edvm-thinking-policy))
                                   precision-policy: (ppol : precision-tier-policy := (create-precision-tier-policy))
                                   bi-layout:        (bi-lay : :t := #f))
  => edvm-thinking-session
  (let ((anc (make-s64vector +edvm-think-max-clauses+ 0))
        (par (make-s32vector +edvm-think-max-clauses+ 0))
        (pst (create-precision-tier-state
               initial-tier: (if (eq? (edvm-thinking-policy-mode pol) 'exact-lossless)
                               'exact-window-0ulp 'exact-window-0ulp))))
    (s64vector-set! anc 0 1)
    (s32vector-set! par 0 0)
    (edvm-manifold-set-active-clause! mf 0 1)
    (edvm-manifold-set-force-exact-precision! mf #t)
    (%eth-tel! 0 1)
    (make-edvm-thinking-session
      pol mf (and (block-isolated-kv-layout? bi-lay) bi-lay)
      #f #f #f 'idle
      0 1 0 anc par '() '()
      0 (make-s32vector +edvm-think-spin-ring-cap+ -1) 0 0 0 0 0
      ppol pst (make-f64vector 4 0.0))))

(def (%sync-session-precision! (sess : edvm-thinking-session) (phase-sym : :symbol)) => :void
  (using (s sess :- edvm-thinking-session)
    (let* ((lossless? (eq? (edvm-thinking-policy-mode s.policy) 'exact-lossless))
           (exact?    (or lossless?
                          (not s.in-thinking?)
                          s.closed?
                          (eq? phase-sym 'verify)
                          (eq? phase-sym 'answer)
                          (edvm-precision-gate-exact? s.precision-state))))
      (edvm-manifold-set-force-exact-precision! s.manifold exact?)))
  (void))

(def (edvm-thinking-open-clause! (sess : edvm-thinking-session)
                                 (parent-cid : :fixnum)
                                 phase:             (phase-sym : :symbol := 'thinking)
                                 predicted-experts: (preds : :list := '()))
  => :fixnum
  (using (s sess :- edvm-thinking-session)
    (let ((cid s.next-clause-id))
      (when (fx>= cid +edvm-think-max-clauses+)
        (error "edvm-thinking-open-clause!: clause capacity exhausted" cid))
      (unless (and (fx>= parent-cid 0) (fx< parent-cid cid))
        (error "edvm-thinking-open-clause!: invalid parent clause" parent-cid cid))
      (let* ((pmask (s64vector-ref s.clause-anc-masks parent-cid))
             (amask (bitwise-ior pmask (arithmetic-shift 1 cid))))
        (s64vector-set! s.clause-anc-masks cid amask)
        (s32vector-set! s.clause-parent-ids cid parent-cid)
        (set! s.next-clause-id (fx+ cid 1))
        (set! s.active-clause-id cid)
        (when s.in-thinking?
          (set! s.think-clauses (cons cid s.think-clauses)))
        (edvm-manifold-enter-reasoning-phase! s.manifold cid amask phase-sym preds)
        (%sync-session-precision! sess phase-sym)
        (%eth-tel! 1 1)
        cid))))

(def (edvm-thinking-enter-think! (sess : edvm-thinking-session)
                                 (start-pos : :fixnum)
                                 predicted-experts: (preds : :list := '()))
  => :fixnum
  (using (s sess :- edvm-thinking-session)
    (set! s.in-thinking? #t)
    (set! s.closed? #f)
    (set! s.folded? #f)
    (set! s.close-reason 'active)
    (when (block-isolated-kv-layout? s.bi-layout)
      (block-isolated-begin-think-span! s.bi-layout start-pos))
    (let ((cid (edvm-thinking-open-clause! sess 0 phase: 'thinking predicted-experts: preds)))
      (set! s.think-root-clause cid)
      cid)))

(def (edvm-thinking-switch-clause! (sess : edvm-thinking-session)
                                   (cid : :fixnum)
                                   phase:             (phase-sym : :symbol := 'thinking)
                                   predicted-experts: (preds : :list := '()))
  => :void
  (using (s sess :- edvm-thinking-session)
    (unless (and (fx>= cid 0) (fx< cid s.next-clause-id))
      (error "edvm-thinking-switch-clause!: unknown clause" cid))
    (when (and (fx> cid 0) (edvm-manifold-clause-retracted? s.manifold cid))
      (error "edvm-thinking-switch-clause!: cannot activate retracted clause" cid))
    (let ((amask (s64vector-ref s.clause-anc-masks cid)))
      (set! s.active-clause-id cid)
      (edvm-manifold-enter-reasoning-phase! s.manifold cid amask phase-sym preds)
      (%sync-session-precision! sess phase-sym)))
  (void))

;; Unboxed entropy/margin-gated adaptive precision update for the active session.
;; Immediately propagates `force-exact-precision?` to `edvm-seq-manifold`.
(def (edvm-thinking-observe-logits! (sess : edvm-thinking-session)
                                    (logits : :f32vector) (n : :fixnum)
                                    grammar-constrained?: (gram? : :boolean := #f)
                                    verify-step?:         (ver? : :boolean := #f)) => :symbol
  (using (s sess :- edvm-thinking-session)
    (let* ((cell      s.logit-cell)
           (lossless? (eq? (edvm-thinking-policy-mode s.policy) 'exact-lossless))
           (in-ver?   (or ver? (not s.in-thinking?) s.closed?
                          (eq? (edvm-seq-manifold-reasoning-phase s.manifold) 'verify)
                          (eq? (edvm-seq-manifold-reasoning-phase s.manifold) 'answer)))
           (in-exp?   (and s.in-thinking? (not s.closed?) (not in-ver?))))
      (edvm-logits-entropy-and-margin/cell! logits n cell)
      (let ((tier (edvm-precision-gate-step!
                    s.precision-policy s.precision-state
                    lossless? gram? in-exp? in-ver?
                    (f64vector-ref cell 0) (f64vector-ref cell 1))))
        (edvm-manifold-set-force-exact-precision! s.manifold (eq? tier 'exact-window-0ulp))
        tier))))

;; Pre-warm per-layer routing priors (e.g. from `nd13-topic-sediment.sexp`) on the
;; attached `intent-moe-bank` so cyclic wave-wrap async lookahead stages Exact-Window slots.
(def (edvm-thinking-prewarm-clause-priors! (sess : edvm-thinking-session) expert-hints) => :fixnum
  (using (s sess :- edvm-thinking-session)
    (let ((bk (edvm-seq-manifold-moe-residency-bank s.manifold)))
      (if (not (intent-moe-bank? bk))
        0
        (let ((pv (intent-moe-bank-predicted-by-layer bk))
              (nl (intent-moe-bank-n-layers bk)))
          (let lp ((l 0) (cnt 0))
            (if (fx>= l nl) cnt
              (let ((h (cond
                         ((and (vector? expert-hints) (fx< l (vector-length expert-hints)))
                          (let ((x (vector-ref expert-hints l))) (if (list? x) x '())))
                         ((list? expert-hints) expert-hints)
                         (else '()))))
                (vector-set! pv l h)
                (lp (fx+ l 1) (fx+ cnt (length h)))))))))))

;; Unboxed `O(P)` rolling periodicity detection on power-of-two `s32vector` ring.
(def (%detect-spin-period (ring : :s32vector) (head : :fixnum) (cnt : :fixnum) (pmax : :fixnum)) => :fixnum
  (declare (not safe))
  (let ((cap +edvm-think-spin-ring-cap+)
        (mask (##fx- +edvm-think-spin-ring-cap+ 1)))
    (let plp ((p 1))
      (if (##fx> p pmax)
        0
        (if (##fx< cnt (##fx* 2 p))
          (plp (##fx+ p 1))
          (let clp ((k 0))
            (if (##fx>= k p)
              p
              (let* ((i1 (##fxand (##fx- (##fx+ head cap) (##fx+ 1 k)) mask))
                     (i2 (##fxand (##fx- (##fx+ head cap) (##fx+ 1 (##fx+ k p))) mask)))
                (if (##fx= (##s32vector-ref ring i1) (##s32vector-ref ring i2))
                  (clp (##fx+ k 1))
                  (plp (##fx+ p 1)))))))))))

(def (edvm-thinking-observe-step! (sess : edvm-thinking-session)
                                  (tok-id : :fixnum)
                                  goal-certified?:   (goal-cert? : :boolean := #f)
                                  sentence-boundary?: (boundary? : :boolean := #f))
  => edvm-thinking-step-decision
  (using (s sess :- edvm-thinking-session)
    (using (pol s.policy :- edvm-thinking-policy)
      (let* ((mask (##fx- +edvm-think-spin-ring-cap+ 1))
             (h    s.spin-head))
        (s32vector-set! s.spin-ring h tok-id)
        (set! s.spin-head (##fxand (##fx+ h 1) mask))
        (set! s.spin-count (fxmin +edvm-think-spin-ring-cap+ (fx+ s.spin-count 1)))
        (when s.in-thinking?
          (set! s.think-tokens (fx+ s.think-tokens 1))
          (%eth-tel! 3 1))
        (let* ((per (%detect-spin-period s.spin-ring s.spin-head s.spin-count pol.spin-period-max))
               (stk (if (fx> per 0) (fx+ s.spin-streak 1) 0)))
          (set! s.detected-period per)
          (set! s.spin-streak stk)
          (let* ((lossless? (eq? pol.mode 'exact-lossless))
                 (act (cond
                        ((or (not s.in-thinking?) s.closed? lossless?) 'keep-thinking)
                        ((and (fx> pol.max-think-budget 0) (fx>= s.think-tokens pol.max-think-budget))
                         (%eth-tel! 6 1) 'force-close-budget)
                        ((fx< s.think-tokens pol.min-think-budget) 'keep-thinking)
                        (goal-cert?
                         (%eth-tel! 5 1) 'force-close-certified)
                        ((or (and boundary? (fx>= stk pol.spin-threshold))
                             (fx>= stk (fx+ pol.spin-threshold pol.boundary-grace)))
                         (%eth-tel! 4 1) 'force-close-spin)
                        (else 'keep-thinking)))
                 (fc? (not (eq? act 'keep-thinking))))
            (make-edvm-thinking-step-decision act fc? stk per s.think-tokens)))))))

(def (edvm-thinking-refute-clause! (sess : edvm-thinking-session)
                                   (cid : :fixnum)
                                   resume-clause: (resume-cid : :fixnum := -1)
                                   discharged-mask: (discharged #f))
  => :boolean
  (using (s sess :- edvm-thinking-session)
    (unless (and (fx> cid 0) (fx< cid s.next-clause-id))
      (error "edvm-thinking-refute-clause!: cannot refute root or unknown clause" cid))
    (if (edvm-manifold-clause-retracted? s.manifold cid)
      #f
      (let* ((ok? (edvm-manifold-dred-retract-clause! s.manifold cid discharged-mask: discharged))
             (unl (edvm-manifold-fold-think-unload! s.manifold cid))
             (fallback (if (and (fx>= resume-cid 0) (fx< resume-cid s.next-clause-id)
                                (not (edvm-manifold-clause-retracted? s.manifold resume-cid)))
                         resume-cid
                         (let ((p (s32vector-ref s.clause-parent-ids cid)))
                           (if (and (fx> p 0) (edvm-manifold-clause-retracted? s.manifold p)) 0 p)))))
        (set! s.refuted-clauses (cons cid s.refuted-clauses))
        (set! s.moe-unloads-total (fx+ s.moe-unloads-total unl))
        (%eth-tel! 2 1)
        (when (fx= s.active-clause-id cid)
          (edvm-thinking-switch-clause! sess fallback phase: (if s.in-thinking? 'thinking 'answer)))
        ok?))))

(def (edvm-thinking-close-and-fold! (sess : edvm-thinking-session)
                                    (end-pos : :fixnum)
                                    reason:          (reason : :symbol := 'natural)
                                    retract-scratch?: (retract-override : :t := 'policy)
                                    discharged-mask: (discharged #f))
  => :fixnum
  (using (s sess :- edvm-thinking-session)
    (using (pol s.policy :- edvm-thinking-policy)
      (let* ((do-fold? (if (boolean? retract-override) retract-override pol.ephemeral-fold?))
             (unloaded 0))
        (set! s.in-thinking? #f)
        (set! s.closed? #t)
        (set! s.close-reason reason)
        (when (block-isolated-kv-layout? s.bi-layout)
          (block-isolated-close-think-span! s.bi-layout end-pos retract?: do-fold?))
        (when do-fold?
          (set! s.folded? #t)
          (%eth-tel! 7 1)
          (for-each
            (lambda (cid)
              (when (and (fx> cid 0) (not (edvm-manifold-clause-retracted? s.manifold cid)))
                (edvm-manifold-dred-retract-clause! s.manifold cid discharged-mask: discharged))
              (set! unloaded (fx+ unloaded (edvm-manifold-fold-think-unload! s.manifold cid))))
            s.think-clauses))
        (set! s.moe-unloads-total (fx+ s.moe-unloads-total unloaded))
        (edvm-thinking-switch-clause! sess 0 phase: 'answer)
        unloaded))))

(def (edvm-thinking-set-audit-view! (sess : edvm-thinking-session) (on? : :boolean)) => :boolean
  (using (s sess :- edvm-thinking-session)
    (if (block-isolated-kv-layout? s.bi-layout)
      (begin (block-isolated-set-audit-view! s.bi-layout on?) #t)
      #f)))

(def (edvm-thinking-session-stats (sess : edvm-thinking-session)) => :list
  (using (s sess :- edvm-thinking-session)
    (append
      (list (cons 'in-thinking?      s.in-thinking?)
            (cons 'closed?           s.closed?)
            (cons 'folded?           s.folded?)
            (cons 'close-reason      s.close-reason)
            (cons 'think-tokens      s.think-tokens)
            (cons 'clauses-opened    (fx- s.next-clause-id 1))
            (cons 'clauses-refuted   (length s.refuted-clauses))
            (cons 'active-clause-id  s.active-clause-id)
            (cons 'moe-unloads-total s.moe-unloads-total))
      (edvm-precision-gate-stats s.precision-state)
      (edvm-manifold-stats s.manifold))))
