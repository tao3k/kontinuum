;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Standard Decoding Algorithms & Shannon/BPAT Governance Core (`Std.Decoding`,
;;; `InramHeadroomQ4ArenaAndStdDecodingPurityLaw.lean` Theorems 9-15).
;;;
;;; Strictly ZERO upward imports (`Std` plane only), ZERO C/FFI, 1-to-1 with Lean 4.

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "types.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  +std-decoding-quantum-4to8-max-bps+
  +std-decoding-cal-q16-min+
  +std-decoding-cal-b2-init+
  +std-decoding-cal-b2-max+
  +std-decoding-cal-obs-floor+
  +std-decoding-prefetch-static-h-cap-mbits+
  decoding-ratio-bps
  decoding-quantum-step-4-to-8-admitted?
  std-decoding-unbiased-b2-cal-q16
  std-decoding-hw-tau-bucket
  std-decoding-quantum-ceiling
  std-decoding-adaptive-quantum-ratio-bps
  std-decoding-quantum-fill-width
  std-decoding-predraft-h-cap-mbits
  std-decoding-prefetch-h-cap-mbits
  std-decoding-prefetch-launch-admissible?
  eagle-adaptive-tree-width
  bpat-renewal-reward-admits?
  jacobi-adaptive-window-width
  BpatGovernorDecodingProto.
  DflashDecodingProto.
  Eagle3DecodingProto.
  Eagle4DecodingProto.
  JacobiDecodingProto.
  canonical-std-decoding-specs)

(def +std-decoding-quantum-4to8-max-bps+        11800)
(def +std-decoding-cal-q16-min+                 65536) ;; 1.00x
(def +std-decoding-cal-b2-init+                 75366) ;; 1.15x (unbiased Bernoulli r=1 prior)
(def +std-decoding-cal-b2-max+                  95027) ;; 1.45x (eliminates 2.25x B=2 saturation trap)
(def +std-decoding-cal-obs-floor+               55705) ;; 0.85x
(def +std-decoding-prefetch-static-h-cap-mbits+  1950)

;; Pure Lean-bound Unbiased Bernoulli `r = 1` (`B = 2`) Calibration Update
;; (`stdDecodingUnbiasedB2CalQ16` in `UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw.lean`):
;; Slot `r = 1` is an uncensored Bernoulli indicator `acc1 in {0, 1}`, NEVER right-censored.
;; Bounded strictly in `[1.00x, 1.45x]`, zero upward drift when calibrated, monotone retreat on misses.
(def (std-decoding-unbiased-b2-cal-q16
       (prev-q16 : :fixnum)
       (real-acc : :fixnum)
       (p1-milli : :fixnum)
       (prop-width : :fixnum)) => :fixnum
  (let ((pq (fxmax +std-decoding-cal-q16-min+ (fxmin +std-decoding-cal-b2-max+ prev-q16))))
    (if (fx< prop-width 2)
      pq
      (let* ((acc1-m (if (fx>= real-acc 2) 1000 0))
             (p1-c   (fxmax 0 (fxmin 1000 p1-milli)))
             (num    (* (+ acc1-m 250) 65536))
             (den    (fx+ p1-c 250))
             (obs    (quotient (+ num (fxquotient den 2)) den))
             (oc     (fxmax +std-decoding-cal-obs-floor+ (fxmin +std-decoding-cal-b2-max+ obs)))
             (nxt    (fxquotient (fx+ (fx* 3 pq) oc) 4)))
        (fxmax +std-decoding-cal-q16-min+ (fxmin +std-decoding-cal-b2-max+ nxt))))))

;; Pure Lean-bound Hardware Tile Tau Bucket (`hwTauBucket` in Lean 4).
(def (std-decoding-hw-tau-bucket (b : :fixnum)) => :fixnum
  (cond
    ((fx<= b 1) 0)
    ((fx= b 2)  2)
    ((fx<= b 4) 4)
    ((fx<= b 8) 8)
    (else       16)))

;; Pure Lean-bound Hardware Tile Quantum Ceiling (`stdDecodingQuantumCeiling` in Lean 4).
(def (std-decoding-quantum-ceiling (k : :fixnum) (added : :fixnum)) => :fixnum
  (cond
    ((and (fx>= k 3) (fx<= k 8))  (fxmin added 8))
    ((and (fx>= k 9) (fx<= k 16)) (fxmin added 16))
    (else k)))

;; Pure Lean-bound Complete Bucket-4 -> Bucket-8 Adaptive Quantum Ratio Ceiling in bps
;; (`stdDecodingAdaptiveQuantumRatioBps` in Lean 4):
;; admits BOTH `3 -> 8` and `4 -> 8` (identical hardware bucket 4) up to `11800` bps (`1.18x`)
;; strictly under Renewal-Reward dominance, while rejecting Over-RAM spikes (`> 1.18x`).
(def (std-decoding-adaptive-quantum-ratio-bps (best-k : :fixnum) (ceil-k : :fixnum)) => :fixnum
  (let ((bb (if (fx<= best-k 2) 2 (if (fx<= best-k 4) 4 (if (fx<= best-k 8) 8 16))))
        (cb (if (fx<= ceil-k 2) 2 (if (fx<= ceil-k 4) 4 (if (fx<= ceil-k 8) 8 16)))))
    (cond
      ((fx= bb cb) 10800)
      ((and (fx= bb 4) (fx= cb 8)) +std-decoding-quantum-4to8-max-bps+)
      (else 10800))))

;; Pure Lean-bound Exact Integer Renewal-Reward Quantum Dark-Slot Fill Selector
;; (`stdDecodingQuantumFillWidth` in Lean 4).
(def (std-decoding-quantum-fill-width
       (best-k : :fixnum)
       (added : :fixnum)
       (tau-best-milli : :fixnum)
       (tau-ceil-milli : :fixnum)
       (el-best-milli : :fixnum)
       (el-ceil-milli : :fixnum)
       (c-obs-milli : :fixnum)
       (quantum-ratio-bps : :fixnum := -1)) => :fixnum
  (let* ((q-ceil (std-decoding-quantum-ceiling best-k added))
         (r-bps  (if (fx> quantum-ratio-bps 0)
                   quantum-ratio-bps
                   (std-decoding-adaptive-quantum-ratio-bps best-k q-ceil))))
    (if (and (fx> q-ceil best-k)
             (<= (* tau-ceil-milli 10000) (* tau-best-milli r-bps))
             (> (* el-ceil-milli (+ tau-best-milli c-obs-milli))
                (* el-best-milli (+ tau-ceil-milli c-obs-milli))))
      q-ceil
      best-k)))

;; Pure Lean-bound Antitone Pre-Draft & Prefetch Entropy Ceilings (`shannonPredraftHCapMbits`,
;; `stdDecodingPrefetchHCapMbits`, `stdDecodingPrefetchLaunchAdmissible` in Lean 4):
;; Guarantees zero aux-preempted prefetch discards and zero commit-vs-predraft mismatch.
(def (std-decoding-predraft-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (cond
    ((fx<= tau2-milli 1350) 2100)
    ((fx>= tau2-milli 1500) 1750)
    (else (fx- 2100 (fxquotient (fx* (fx- tau2-milli 1350) 350) 150)))))

(def (std-decoding-prefetch-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (fxmin +std-decoding-prefetch-static-h-cap-mbits+
         (std-decoding-predraft-h-cap-mbits tau2-milli)))

(def (std-decoding-prefetch-launch-admissible?
       (preempted-by-aux? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (tau2-milli : :fixnum)) => :boolean
  (and (not preempted-by-aux?)
       (or (not live-h-valid?)
           (fx<= live-h-mbits (std-decoding-prefetch-h-cap-mbits tau2-milli)))))

;; Pure integer basis-point ratio (`ratioBps` in Lean 4).
(def (decoding-ratio-bps (num : :fixnum) (den : :fixnum)) => :fixnum
  (if (fx<= den 0)
    999999
    (fxquotient (fx* num 10000) den)))

;; Pure `4 -> 8` quantum fill admission (`quantumStep4To8Admitted` in Lean 4):
;; admits stepping from `B = 4` to `B = 8` iff `tau(8)/tau(4) <= 1.18` (`11800 bps`).
(def (decoding-quantum-step-4-to-8-admitted? (b4-us : :fixnum) (b8-us : :fixnum)) => :boolean
  (fx<= (decoding-ratio-bps b8-us b4-us) +std-decoding-quantum-4to8-max-bps+))

;; Pure EAGLE-3 / EAGLE-4 0-regret Shannon renewal-reward tree width governor
;; (`eagleAdaptiveTreeWidth` in Lean 4, Theorems 12-13):
;; collapses strictly to `B = 1` whenever `E[N(2)] <= tau(2)`, and bounds width
;; within `[1, min(max-draft-width, hw-cap)]`.
(def (eagle-adaptive-tree-width
       (exp-tokens-b2-milli : :fixnum)
       (tau2-milli : :fixnum)
       (desired-width : :fixnum)
       (max-draft-width : :fixnum)
       (hw-cap : :fixnum)) => :fixnum
  (let ((cap (fxmin max-draft-width hw-cap)))
    (cond
      ((fx<= cap 1) 1)
      ((fx<= exp-tokens-b2-milli tau2-milli) 1)
      (else (fxmax 2 (fxmin cap desired-width))))))

;; Pure Shannon/BPAT renewal-reward admission: admits speculative wave iff
;; expected committed tokens per wave strictly exceeds relative wave cost `tau(B)`.
(def (bpat-renewal-reward-admits?
       (exp-tokens-milli : :fixnum)
       (tau-milli : :fixnum)
       (margin-milli : :fixnum := 0)) => :boolean
  (fx> exp-tokens-milli (fx+ tau-milli (fxmax 0 margin-milli))))

;; Pure Jacobi fixed-point lookahead window sizing (0-regret bounded in `[1, cap]`).
(def (jacobi-adaptive-window-width
       (ngram-hit-len : :fixnum)
       (accept-streak : :fixnum)
       (hw-cap : :fixnum)) => :fixnum
  (let ((cap (fxmax 1 (fxmin 16 hw-cap))))
    (cond
      ((fx<= ngram-hit-len 0) 1)
      ((fx>= accept-streak 2) (fxmin cap (fx+ 1 ngram-hit-len)))
      (else (fxmin (fxmin 8 cap) (fx+ 1 ngram-hit-len))))))

;; Canonical POO Prototypes for Standard Exact Decoding Algorithms (all validated fail-closed).
(.def (BpatGovernorDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'bpat-governor
  paper-family:      'shannon-bpat
  owner-plane:       'std
  verification-mode: 'governor
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  admits?:           bpat-renewal-reward-admits?
  step-4-to-8?:      decoding-quantum-step-4-to-8-admitted?
  quantum-ratio-bps: std-decoding-adaptive-quantum-ratio-bps
  quantum-fill:      std-decoding-quantum-fill-width)

(.def (DflashDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'dflash
  paper-family:      'block-diffusion
  owner-plane:       'std
  verification-mode: 'block-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  initial-active-block-size: (lambda ((eff-blk : :fixnum)) (if (fx>= eff-blk 8) 8 4))
  step-4-to-8?:      decoding-quantum-step-4-to-8-admitted?
  unbiased-b2-cal:   std-decoding-unbiased-b2-cal-q16
  quantum-fill:      std-decoding-quantum-fill-width
  prefetch-admit?:   std-decoding-prefetch-launch-admissible?)

(.def (Eagle3DecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'eagle3
  paper-family:      'feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  tap-layer-count:   3
  select-width:      eagle-adaptive-tree-width)

;; EAGLE-4 extends EAGLE-3 via open-recursive POO inheritance (wider adaptive multi-branch tree).
(.def (Eagle4DecodingProto. self [Eagle3DecodingProto.])
  algorithm-id:      'eagle4
  paper-family:      'scalable-feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   32
  adaptive-depth?:   #t
  select-width:      eagle-adaptive-tree-width)

(.def (JacobiDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'jacobi
  paper-family:      'fixed-point-jacobi
  owner-plane:       'std
  verification-mode: 'fixed-point-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  select-width:      jacobi-adaptive-window-width)

(def (canonical-std-decoding-specs)
  (list DflashDecodingProto.
        Eagle3DecodingProto.
        Eagle4DecodingProto.
        JacobiDecodingProto.
        BpatGovernorDecodingProto.))

(for-each validate-decoding-algorithm! (canonical-std-decoding-specs))
