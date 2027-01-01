;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Calm-Entry Backoff Sanctity, Dual-Sensor Non-Polluting Poll Ordering,
;;; Fused-Tail Tap Prefill Isolation, Roofline Survivor Pruner Gate, &
;;; Calibrated Resident Sunk-Cost `B = 2` Dominance (`EBC-1..EBC-4`).
;;; Bound 1-to-1 with `EntropyBackoffSanctityAndPrunerCoherenceLaw.lean` and CBMC C11.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./pyramid-conserving-swap-policy.ss")

(export
  EntropyBackoffSanctityPolicy.
  ebc-wakeup-h-cap-mbits
  ebc-calm-backoff-wakeup-admissible?
  ebc-resident-backoff-emit-pause
  ebc-resident-backoff-next
  ebc-dual-sensor-poll-source
  ebc-tap-prefill-pending-admissible?
  ebc-pruner-max-roofline-survivors
  ebc-pruner-roofline-survivor-admissible?
  ebc-calibrated-sunk-cost-b2-admissible?)

(.def (EntropyBackoffSanctityPolicy. self [PyramidConservingSwapPolicy.])
  feature-name:                    'wavefront-entropy-backoff-sanctity-and-pruner-coherence
  implementation-name:             'calm-backoff-sanctity-dual-sensor-parity-and-calibrated-sunk-b2
  calm-backoff-sanctity?:          #t
  dual-sensor-pruner-first?:       #t
  fused-tail-tap-prefill-guard?:   #t
  roofline-survivor-pruner-gate?:  #t
  calibrated-sunk-cost-b2?:        #t)

(force-object EntropyBackoffSanctityPolicy.)

;; EBC-1: Calm-Entry Backoff Sanctity & True Entropy-Drop Probation Wakeup.
(def (ebc-wakeup-h-cap-mbits (backoff-cur : :fixnum)) => :fixnum
  (if (fx>= (fxmax 0 backoff-cur) 6) 650 900))

(def (ebc-calm-backoff-wakeup-admissible?
       (pause-rem : :fixnum)
       (backoff-cur : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (backoff-h-mbits : :fixnum)) => :boolean
  (let* ((pr  (fxmax 0 pause-rem))
         (cap (ebc-wakeup-h-cap-mbits backoff-cur))
         (lh  (fxmax 0 live-h-mbits))
         (bh  (fxmax 0 backoff-h-mbits)))
    (and (fx> pr 0)
         live-h-valid?
         (fx> bh cap)
         (fx<= lh cap)
         (<= (+ lh 250) bh))))

;; EBC-1b: Bounded Short-Pause Resident Backoff (`2 -> 3`, <= 3 waves max!).
(def (ebc-resident-backoff-emit-pause
       (is-eblk? : :boolean)
       (consec : :fixnum)
       (cur-pause : :fixnum)) => :fixnum
  (if (not is-eblk?)
    0
    (let ((nc (fx+ (fxmax 0 consec) 1))
          (cp (fxmax 0 cur-pause)))
      (if (fx>= nc 2)
        (if (fx= cp 0) 2 3)
        0))))

(def (ebc-resident-backoff-next
       (is-eblk? : :boolean)
       (consec : :fixnum)
       (cur-pause : :fixnum))
  (if (not is-eblk?)
    (values 0 0 0)
    (let ((nc (fx+ (fxmax 0 consec) 1))
          (cp (fxmax 0 cur-pause))
          (np (ebc-resident-backoff-emit-pause #t consec cur-pause)))
      (if (fx> np 0)
        (values 0 np np)
        (values nc 0 cp)))))

;; EBC-2a: Dual-Sensor Non-Polluting Poll Source Selector.
;; Returns `2` (`pruner-primary`), `1` (`logit-sensor`), or `0` (`none`).
(def (ebc-dual-sensor-poll-source
       (has-logit-sensor? : :boolean)
       (pruner-present? : :boolean)
       (pruner-nonce : :fixnum)
       (last-pruner-nonce : :fixnum)) => :fixnum
  (let ((pn  (fxmax 0 pruner-nonce))
        (lpn (fxmax 0 last-pruner-nonce)))
    (cond
      ((and pruner-present? (fx> pn lpn)) 2)
      (has-logit-sensor? 1)
      (else 0))))

;; EBC-2b: Fused-Tail Decode vs Prefill Tap-Pending Isolation.
(def (ebc-tap-prefill-pending-admissible?
       (run-lm? : :boolean)
       (batch-size : :fixnum)
       (fused-lmhead-tail-active? : :boolean)) => :boolean
  (and (not run-lm?)
       (fx> batch-size 0)
       (not fused-lmhead-tail-active?)))

;; EBC-3: Vocab-Proportional Roofline Survivor Gate for Bitplane Pruner.
(def (ebc-pruner-max-roofline-survivors (vocab-size : :fixnum)) => :fixnum
  (fxmax 1024 (fxquotient (fxmax 0 vocab-size) 64)))

(def (ebc-pruner-roofline-survivor-admissible?
       (overflow-full? : :boolean)
       (survivors : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (let ((sv (fxmax 0 survivors))
        (vs (fxmax 0 vocab-size)))
    (and (not overflow-full?)
         (fx> vs 0)
         (fx<= sv (ebc-pruner-max-roofline-survivors vs)))))

;; EBC-4: Calibrated Resident Zero-Miss Sunk-Cost `B = 2` Algebraic Dominance.
(def (ebc-calibrated-sunk-cost-b2-admissible?
       (resident-zero-miss? : :boolean)
       (post-diff-sunk? : :boolean)
       (avail-width : :fixnum)
       (p1-milli : :fixnum)
       (cal-b2-q16 : :fixnum)
       (tau2-milli : :fixnum)
       (c-obs-milli : :fixnum)) => :boolean
  (let* ((aw      (fxmax 0 avail-width))
         (p1      (fxmax 0 p1-milli))
         (cal     (fxmax 0 cal-b2-q16))
         (t2      (fxmax 0 tau2-milli))
         (co      (fxmax 0 c-obs-milli))
         (eff-cal (fxmax 32768 (fxmin 81920 cal)))
         (cal-p1  (min 1000 (quotient (* p1 eff-cal) 65536))))
    (and resident-zero-miss?
         post-diff-sunk?
         (fx>= aw 2)
         (fx>= p1 200)
         (fx>= t2 1000)
         (>= (* (+ 1000 cal-p1) (+ 1000 co))
             (* 1020 (+ t2 co))))))
