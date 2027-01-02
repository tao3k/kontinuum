;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified POO-Parameterized Zero-Regret Online Speculative ROI Gate
;;; (`runtime/epistemic-collapse/speculative-roi-gate.ss`).
;;;
;;; Composes `speculative-roi-policies.ss` (POO policies & Lean-bound pure
;;; horizon predicates) with the stateful online Renewal-Reward ROI gate.

(import (only-in :clan/poo/object .@ .has?)
        "speculative-roi-policies.ss")

(export
  (import: "speculative-roi-policies.ss")
  (struct-out speculative-roi-gate)
  make-speculative-roi-gate-from-policy
  speculative-roi-gate-reset!
  speculative-roi-gate-begin-turn!
  speculative-roi-gate-begin-turn-with-peer!
  speculative-roi-gate-arm-canary!
  speculative-roi-gate-admit?
  speculative-roi-gate-observe!
  speculative-roi-gate-sync-overram-infeasible!
  speculative-roi-gate-in-cooldown?)

(declare (block) (standard-bindings) (extended-bindings))

;; mode: 0 = active, 1 = canary, 2 = probe/probation
(defstruct speculative-roi-gate
  ((min-obs     : :fixnum)
   (margin-mult : :flonum)
   (min-backoff : :fixnum)
   (max-backoff : :fixnum)
   (probe-waves : :fixnum)
   (eff-us      : :flonum)
   (time-ewma   : :flonum)
   (toks-ewma   : :flonum)
   (probe-cnt   : :fixnum)
   (probe-time  : :flonum)
   (probe-toks  : :flonum)
   (obs-cnt     : :fixnum)
   (skip-rem    : :fixnum)
   (backoff-cur : :fixnum)
   (roi-skips   : :fixnum)
   (mode        : :fixnum))
  transparent: #t final: #t)

(def (make-speculative-roi-gate-from-policy (pol : :t := MtpSpeculativeRoiPolicy.))
  => speculative-roi-gate
  (let* ((mo  (:- (.@ pol min-obs) :fixnum))
         (mbp (:- (.@ pol margin-bp) :fixnum))
         (lo  (:- (.@ pol min-backoff) :fixnum))
         (hi  (:- (.@ pol max-backoff) :fixnum))
         (pw0 (if (.has? pol probe-waves) (:- (.@ pol probe-waves) :fixnum) 2))
         (ok? (speculative-roi-policy-valid? mo mbp lo hi))
         (e-mo (if ok? mo 4))
         (e-bp (if ok? mbp 10200))
         (e-lo (if ok? lo 16))
         (e-hi (if ok? hi 64))
         (e-pw (fxmax 1 (fxmin 8 pw0))))
    (make-speculative-roi-gate
      e-mo (fl/ (exact->inexact e-bp) 10000.0) e-lo e-hi e-pw
      0.0 0.0 1.0 0 0.0 0.0
      0 0 e-lo 0 0)))

(def (speculative-roi-gate-reset! (g : speculative-roi-gate)) => :void
  (using (s g :- speculative-roi-gate)
    (set! s.eff-us 0.0)
    (set! s.time-ewma 0.0)
    (set! s.toks-ewma 1.0)
    (set! s.probe-cnt 0)
    (set! s.probe-time 0.0)
    (set! s.probe-toks 0.0)
    (set! s.obs-cnt 0)
    (set! s.skip-rem 0)
    (set! s.backoff-cur s.min-backoff)
    (set! s.roi-skips 0)
    (set! s.mode 0))
  (void))

(def (speculative-roi-gate-begin-turn-with-peer!
       (g : speculative-roi-gate)
       (over-ram? : :boolean)
       (residency-improved? : :boolean)
       (peer-skip-rem : :fixnum)) => :void
  (using (s g :- speculative-roi-gate)
    (let ((next-skip (speculative-roi-cross-drafter-turn-skip
                       over-ram? residency-improved? s.skip-rem peer-skip-rem s.min-backoff s.max-backoff)))
      (if (fx> next-skip 0)
        (begin
          (set! s.probe-cnt 0)
          (set! s.probe-time 0.0)
          (set! s.probe-toks 0.0)
          (set! s.backoff-cur (fxmax s.backoff-cur next-skip))
          (set! s.skip-rem next-skip)
          (set! s.mode 0))
        (speculative-roi-gate-reset! g))))
  (void))

(def (speculative-roi-gate-begin-turn!
       (g : speculative-roi-gate)
       (over-ram? : :boolean)
       (residency-improved? : :boolean := #f)) => :void
  (speculative-roi-gate-begin-turn-with-peer! g over-ram? residency-improved? 0))

(def (speculative-roi-gate-arm-canary! (g : speculative-roi-gate)) => :void
  (using (s g :- speculative-roi-gate)
    (set! s.probe-cnt 0)
    (set! s.probe-time 0.0)
    (set! s.probe-toks 0.0)
    (set! s.skip-rem 0)
    (set! s.mode 1))
  (void))

(def (speculative-roi-gate-in-cooldown? (g : speculative-roi-gate)) => :boolean
  (fx> (speculative-roi-gate-skip-rem g) 0))

(def (speculative-roi-gate-sync-overram-infeasible!
       (g : speculative-roi-gate)
       (backoff-waves : :fixnum)) => :void
  (using (s g :- speculative-roi-gate)
    (let ((bk (fxmin s.max-backoff (fxmax s.min-backoff backoff-waves))))
      (when (fx< s.skip-rem bk)
        (set! s.backoff-cur (fxmax s.backoff-cur bk))
        (set! s.skip-rem bk)
        (set! s.probe-cnt 0)
        (set! s.probe-time 0.0)
        (set! s.probe-toks 0.0)
        (set! s.mode 0))))
  (void))

(def (speculative-roi-gate-admit?
       (g : speculative-roi-gate)
       (calibrated? : :boolean := #t)) => :boolean
  (using (s g :- speculative-roi-gate)
    (cond
      ((not calibrated?) #f)
      ((fx> s.skip-rem 0)
       (let ((rem1 (fx- s.skip-rem 1)))
         (set! s.skip-rem rem1)
         (set! s.roi-skips (fx+ s.roi-skips 1))
         (set! s.mode (if (fx= rem1 0) 1 0))
         #f))
      (else #t))))

(def (speculative-roi-gate-observe!
       (g : speculative-roi-gate)
       (admitted? : :boolean)
       (n-acc : :fixnum)
       (draft-t : :flonum)
       (verify-t : :flonum)
       (extra-t : :flonum)
       (base-b1-t : :flonum)
       (cold-tape? : :boolean := #f)
       (calibrated? : :boolean := #t)
       (proposed-width : :fixnum := 4)
       (transient-miss-burst? : :boolean := #f)) => :void
  (using (s g :- speculative-roi-gate)
    (when (and (not cold-tape?) calibrated? (fl> base-b1-t 0.0) (fx> n-acc 0))
      (let* ((w-toks (if admitted? (exact->inexact n-acc) 1.0))
             (raw-t  (if admitted?
                       (flmax 1e-3 (fl+ (flmax 0.0 draft-t)
                                        (fl+ (flmax 0.0 verify-t) (flmax 0.0 extra-t))))
                       (fl+ (flmax 0.0 draft-t) base-b1-t)))
             (w-t    (flmin raw-t (fl* 3.0 (fl* base-b1-t w-toks))))
             (obs    (speculative-roi-gate-renewal-reward-cost w-t w-toks))
             (thr    (fl* s.margin-mult base-b1-t)))
        (cond
          ((fx= s.mode 1)
           (if (fx<= s.probe-waves 2)
             (if (fl<= obs thr)
               (begin
                 (set! s.probe-cnt 1)
                 (set! s.probe-time w-t)
                 (set! s.probe-toks w-toks)
                 (set! s.time-ewma w-t)
                 (set! s.toks-ewma w-toks)
                 (set! s.eff-us obs)
                 (set! s.obs-cnt 1)
                 (set! s.skip-rem 0)
                 (set! s.mode (if (fx<= s.probe-waves 1) 0 2)))
               (let ((nxt (fxmin s.max-backoff (fxmax s.min-backoff (fx* s.backoff-cur 2)))))
                 (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                 (set! s.backoff-cur nxt)
                 (set! s.skip-rem nxt)
                 (set! s.mode 0)))
             (if (and admitted?
                      (speculative-roi-oracle-impossible-fast-exit?
                        1 s.min-obs raw-t w-toks thr proposed-width transient-miss-burst?))
               (let ((nxt (fxmin s.max-backoff (fxmax s.min-backoff (fx* s.backoff-cur 2)))))
                 (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                 (set! s.backoff-cur nxt)
                 (set! s.skip-rem nxt)
                 (set! s.mode 0))
               (begin
                 (set! s.probe-cnt 1)
                 (set! s.probe-time w-t)
                 (set! s.probe-toks w-toks)
                 (set! s.skip-rem 0)
                 (set! s.mode 2)))))
          ((fx= s.mode 2)
           (if (fx<= s.probe-waves 2)
             (if (fl<= obs thr)
               (let* ((te1 (if (fx= s.obs-cnt 0) w-t    (fl+ (fl* 0.75 s.time-ewma) (fl* 0.25 w-t))))
                      (ke1 (if (fx= s.obs-cnt 0) w-toks (fl+ (fl* 0.75 s.toks-ewma) (fl* 0.25 w-toks)))))
                 (set! s.time-ewma te1)
                 (set! s.toks-ewma ke1)
                 (set! s.eff-us    (speculative-roi-gate-renewal-reward-cost te1 ke1))
                 (set! s.obs-cnt   (fx+ s.obs-cnt 1))
                 (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                 (set! s.backoff-cur s.min-backoff)
                 (set! s.skip-rem 0)
                 (set! s.mode 0))
               (begin
                 (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                 (set! s.skip-rem s.backoff-cur)
                 (set! s.mode 0)))
             (let ((pc1 (fx+ s.probe-cnt 1))
                   (pt1 (fl+ s.probe-time w-t))
                   (pk1 (fl+ s.probe-toks w-toks)))
               (set! s.probe-cnt pc1)
               (set! s.probe-time pt1)
               (set! s.probe-toks pk1)
               (when (fx>= pc1 s.probe-waves)
                 (let ((agg-eff (speculative-roi-gate-renewal-reward-cost pt1 pk1)))
                   (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                   (if (fl<= pt1 (fl* thr pk1))
                     (let ((inv-n (fl/ 1.0 (exact->inexact pc1))))
                       (set! s.time-ewma (fl* pt1 inv-n))
                       (set! s.toks-ewma (fl* pk1 inv-n))
                       (set! s.eff-us    agg-eff)
                       (set! s.obs-cnt   2)
                       (set! s.backoff-cur s.min-backoff)
                       (set! s.skip-rem  0)
                       (set! s.mode      0))
                     (let ((nxt (fxmin s.max-backoff (fxmax s.min-backoff (fx* s.backoff-cur 2)))))
                       (set! s.backoff-cur nxt)
                       (set! s.skip-rem nxt)
                       (set! s.mode 0))))))))
          (else
           (let* ((cnt1   (fx+ s.obs-cnt 1))
                  (base-a (if (fx>= s.min-obs 8) 0.125 0.25))
                  (alpha  (flmax base-a (fl/ 1.0 (exact->inexact cnt1))))
                  (keep   (fl- 1.0 alpha))
                  (te1    (if (fx= s.obs-cnt 0) w-t    (fl+ (fl* keep s.time-ewma) (fl* alpha w-t))))
                  (ke1    (if (fx= s.obs-cnt 0) w-toks (fl+ (fl* keep s.toks-ewma) (fl* alpha w-toks))))
                  (eff1   (speculative-roi-gate-renewal-reward-cost te1 ke1)))
             (set! s.time-ewma te1)
             (set! s.toks-ewma ke1)
             (set! s.eff-us    eff1)
             (set! s.obs-cnt   cnt1)
             (cond
               ((and (fx>= cnt1 s.min-obs) (fl> te1 (fl* thr ke1)))
                (set! s.backoff-cur s.min-backoff)
                (set! s.skip-rem s.min-backoff)
                (set! s.mode 0))
               (else
                (let ((ora? (and admitted?
                                 (speculative-roi-oracle-impossible-fast-exit?
                                   cnt1 s.min-obs raw-t w-toks thr proposed-width transient-miss-burst?))))
                  (when (or ora?
                            (speculative-roi-catastrophic-loss-fast-exit? cnt1 s.min-obs te1 ke1 thr s.probe-waves))
                    (let ((fast-bk (speculative-roi-fast-exit-backoff ora? s.min-backoff s.max-backoff)))
                      (set! s.backoff-cur fast-bk)
                      (set! s.skip-rem fast-bk)
                      (set! s.mode 0))))))))))))
  (void))
