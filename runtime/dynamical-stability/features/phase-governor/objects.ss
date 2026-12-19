;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature: Zero-Extra-Wave Centered Spectral Recurrence & Two-Tier Monotone
;;; Phase-Space Governor (`ADS-2`, `ADS-4`, `ADS-5`).
;;;
;;; Bound 1-to-1 with Lean 4 `AbliteratedDynamicalStabilityAndDampingSafety.lean`:
;;;   - `ADS-2a`: Single-pass zero-extra-wave observer conservation (`extraWaves = 0`, `cpuLayerSyncs = 0`).
;;;   - `ADS-2b`: Scale-invariant centered relative recurrence (`100 * dObs <= loopRatioPct * dBase`).
;;;   - `ADS-2c`: Healthy-only frozen EMA calibration baseline (`dBase >= dBaseHealthyFloor > 0`).
;;;   - `ADS-4a`: Causal egress frontier (`committedEgress <= cursorPos`), dual KV+GDN epoch atomicity
;;;               (`kvEpoch == gdnEpoch`), bounded escapes, and `headKernelForks == 0`.
;;;   - `ADS-4b`: Well-founded strictly decreasing `stability-termination-measure`.
;;;   - `ADS-5a/5b`: Two-Tier stopping lattice (Tier-A graceful stop + Tier-B structure-independent
;;;               hard breaker + zero-extra-wave deterministic delimiter closure trailer).

(import (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/runtime/dynamical-stability/types
        :tao3k/kontinuum/runtime/dynamical-stability/features/budget-envelope/objects)

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out centered-spectral-ring)
  create-centered-spectral-ring
  centered-spectral-ring-reset!
  centered-spectral-ring-observe!
  observed-tps
  observer-within-budget?
  centered-relative-recurrence?
  update-calibration-baseline
  make-initial-governor-state
  stability-governor-invariant?
  stability-termination-measure
  classify-stability-regime
  step-stability-governor
  governor-advance-egress
  synthesize-structural-closure-trailer
  PhaseGovernor.
  PhaseGovernorExports
  EnablePhaseGovernor)

;; Zero-allocation 256-bit (4 x uint64) rolling spectral signature ring (`O(W_rec)`).
(defstruct centered-spectral-ring
  ((capacity : :fixnum)
   (count    : :fixnum)
   (head     : :fixnum)
   (words    : :u64vector)   ;; length = 4 * capacity
   (steps    : :s32vector))  ;; length = capacity (logical step index per slot)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#centered-spectral-ring)

(def (create-centered-spectral-ring (capacity : :fixnum)) => centered-spectral-ring
  (let ((cap (fxmax 1 capacity)))
    (make-centered-spectral-ring cap 0 0 (make-u64vector (fx* cap 4) 0) (make-s32vector cap -1))))

(def (centered-spectral-ring-reset! (ring : centered-spectral-ring)) => centered-spectral-ring
  (set! ring.count 0)
  (set! ring.head 0)
  ring)

(def (%sig256-hamming (words : :u64vector) (slot : :fixnum) w0 w1 w2 w3) => :fixnum
  (let ((base (fx* slot 4)))
    (fx+ (fx+ (bit-count (bitwise-xor (u64vector-ref words base) w0))
              (bit-count (bitwise-xor (u64vector-ref words (fx+ base 1)) w1)))
         (fx+ (bit-count (bitwise-xor (u64vector-ref words (fx+ base 2)) w2))
              (bit-count (bitwise-xor (u64vector-ref words (fx+ base 3)) w3))))))

;; Compares a newly centered 256-bit signature `(w0 w1 w2 w3)` against the rolling window
;; `O(W_rec)` and inserts it into the ring. Returns `(values min-hamming origin-step)`.
;; When the ring is empty, returns `(values 256 step-idx)`.
(def (centered-spectral-ring-observe!
       (ring : centered-spectral-ring)
       (step-idx : :fixnum)
       w0 w1 w2 w3)
  (let* ((cap   ring.capacity)
         (cnt   ring.count)
         (words ring.words)
         (steps ring.steps))
    (let-values (((best-dist best-step)
                  (if (fx<= cnt 0)
                    (values 256 step-idx)
                    (let lp ((i 0) (bd 256) (bs step-idx))
                      (if (fx>= i cnt)
                        (values bd bs)
                        (let* ((slot (fxmodulo (fx- (fx+ ring.head cap) (fx+ i 1)) cap))
                               (d    (%sig256-hamming words slot w0 w1 w2 w3)))
                          (if (fx< d bd)
                            (lp (fx+ i 1) d (s32vector-ref steps slot))
                            (lp (fx+ i 1) bd bs))))))))
      (let ((wbase (fx* ring.head 4)))
        (u64vector-set! words wbase w0)
        (u64vector-set! words (fx+ wbase 1) w1)
        (u64vector-set! words (fx+ wbase 2) w2)
        (u64vector-set! words (fx+ wbase 3) w3)
        (s32vector-set! steps ring.head step-idx)
        (set! ring.head (fxmodulo (fx+ ring.head 1) cap))
        (when (fx< cnt cap)
          (set! ring.count (fx+ cnt 1))))
      (values best-dist best-step))))

;; Bit-identical to Lean 4 `observedTps` (`ADS-2a`, `RED-NEG-ADS-4`).
(def (observed-tps (bw : :integer) (w-act : :integer) (extra-waves : :fixnum) (obs-bytes : :integer))
  (let ((den (+ (* (+ 1 (fxmax 0 extra-waves)) w-act) (max 0 obs-bytes))))
    (if (<= den 0) 0 (quotient bw den))))

;; Bit-identical to Lean 4 `ADS-2a` zero-extra-wave observer conservation check.
(def (observer-within-budget?
       (w-act : :integer)
       (obs-bytes : :integer)
       (extra-waves : :fixnum)
       (cpu-layer-syncs : :fixnum)
       (max-observer-pct : :fixnum)) => :boolean
  (and (> w-act 0)
       (>= obs-bytes 0)
       (fx= extra-waves 0)
       (fx= cpu-layer-syncs 0)
       (fx>= max-observer-pct 0)
       (fx< max-observer-pct 100)
       (<= (* 100 obs-bytes) (* max-observer-pct w-act))))

;; Bit-identical to Lean 4 `ADS-2b` scale-invariant centered relative recurrence check:
;;   `100 * dObs <= loopRatioPct * dBase` (ZERO magic Hamming thresholds!).
(def (centered-relative-recurrence?
       (d-obs : :fixnum)
       (d-base : :fixnum)
       (loop-ratio-pct : :fixnum)) => :boolean
  (and (fx> d-base 0)
       (fx>= d-obs 0)
       (fx> loop-ratio-pct 0)
       (fx< loop-ratio-pct 100)
       (<= (* 100 d-obs) (* loop-ratio-pct d-base))))

;; Bit-identical to Lean 4 `updateCalibrationBaseline` (`ADS-2c`, `RED-NEG-ADS-12`):
;; freezes `dBase` on non-healthy steps and clamps against `dBaseHealthyFloor > 0`.
(def (update-calibration-baseline
       (healthy-step? : :boolean)
       (d-base : :fixnum)
       (d-obs : :fixnum)
       (d-base-healthy-floor : :fixnum)) => :fixnum
  (if healthy-step?
    (fxmax d-base-healthy-floor
           (:- (quotient (+ (* 3 d-base) (fxmax 0 d-obs)) 4) :fixnum))
    (fxmax d-base-healthy-floor d-base)))

(def (make-initial-governor-state
       (budget : dynamic-stability-budget)
       (initial-cursor : :fixnum := 0)) => stability-governor-state
  (validate-dynamic-stability-budget! budget)
  (let ((c (fxmax 0 initial-cursor)))
    (make-stability-governor-state
      c c c c 0 0 #f 0 (fxmax 128 budget.d-base-healthy-floor))))

;; Bit-identical to Lean 4 `governorInvariant` (`ADS-4a`).
(def (stability-governor-invariant?
       (b : dynamic-stability-budget)
       (s : stability-governor-state)) => :boolean
  (and (admissible-dynamic-stability-budget? b)
       (fx<= s.committed-egress s.cursor-pos)
       (fx= s.kv-epoch s.gdn-epoch)
       (fx<= s.escapes-used b.max-escapes)
       (fx<= s.total-steps b.max-total-steps)
       (fx= s.head-kernel-forks 0)
       (fx>= s.d-base-ema b.d-base-healthy-floor)))

;; Bit-identical to Lean 4 `terminationMeasure` (`ADS-4b`):
;; strictly decreasing natural number on every active transition.
(def (stability-termination-measure
       (b : dynamic-stability-budget)
       (s : stability-governor-state)) => :fixnum
  (fx+ (fx+ (fxmax 0 (fx- b.max-total-steps s.total-steps))
            (fxmax 0 (fx- b.max-escapes s.escapes-used)))
       (if s.stopped? 0 1)))

;; Bit-identical to Lean 4 `classifyScientificRegime` (`ADS-4` x `ADS-5`).
;; Returns `(values regime rollback-t0)` where `rollback-t0 = -1` unless `regime == 'rollback-excise-and-ban`.
(def (classify-stability-regime
       (b : dynamic-stability-budget)
       (s : stability-governor-state)
       (ev : stability-step-evidence))
  (cond
    ((fx>= s.total-steps b.max-total-steps)
     (values 'clean-stop-with-closure -1))
    ((and ev.legal-close? ev.eos-hazard-active? ev.innovation-exhausted?)
     (values 'clean-stop-graceful -1))
    ((fx>= ev.sustained-loop-periods b.max-loop-periods)
     (values 'clean-stop-with-closure -1))
    ((and ev.centered-recurrence?
          (or (not ev.ast-cursor-advanced?) ev.innovation-exhausted?))
     (cond
       ((fx>= s.escapes-used b.max-escapes)
        (values 'clean-stop-with-closure -1))
       ((and (fx<= s.committed-egress ev.recurrence-origin)
             ev.has-matching-gdn-snap?)
        (values 'rollback-excise-and-ban ev.recurrence-origin))
       (else
        (values 'forward-span-mask-and-ban -1))))
    (else
     (values 'healthy-zero-ulp-continue -1))))

;; Bit-identical to Lean 4 `stepGovernor` (`ADS-4a`, `ADS-4b`) + `ADS-2c` EMA baseline update.
;; Optional `d-obs` (default `s.d-base-ema`) updates the frozen-on-loop calibration baseline.
;; Returns `(values next-state regime rollback-t0)`.
(def (step-stability-governor
       (b : dynamic-stability-budget)
       (s : stability-governor-state)
       (ev : stability-step-evidence)
       (d-obs : :fixnum := -1))
  (if s.stopped?
    (values s 'clean-stop-graceful -1)
    (let-values (((regime t0) (classify-stability-regime b s ev)))
      (let* ((obs-d   (if (fx< d-obs 0) s.d-base-ema d-obs))
             (healthy? (eq? regime 'healthy-zero-ulp-continue))
             (next-db (update-calibration-baseline healthy? s.d-base-ema obs-d b.d-base-healthy-floor)))
        (case regime
          ((clean-stop-graceful clean-stop-with-closure)
           (values (make-stability-governor-state
                     s.cursor-pos s.committed-egress s.kv-epoch s.gdn-epoch
                     s.escapes-used s.total-steps #t s.head-kernel-forks next-db)
                   regime -1))
          ((rollback-excise-and-ban)
           (values (make-stability-governor-state
                     t0 s.committed-egress t0 t0
                     (fx+ s.escapes-used 1) s.total-steps #f s.head-kernel-forks next-db)
                   regime t0))
          ((forward-span-mask-and-ban)
           (values (make-stability-governor-state
                     s.cursor-pos s.committed-egress s.kv-epoch s.gdn-epoch
                     (fx+ s.escapes-used 1) s.total-steps #f s.head-kernel-forks next-db)
                   regime -1))
          (else
           (let ((nc (fx+ s.cursor-pos 1)))
             (values (make-stability-governor-state
                       nc s.committed-egress nc nc
                       s.escapes-used (fx+ s.total-steps 1) #f s.head-kernel-forks next-db)
                     'healthy-zero-ulp-continue -1))))))))

;; Monotonically advances the causal egress frontier (`committed-egress <= cursor-pos`)
;; after tokens have been flushed to the client transport.
(def (governor-advance-egress
       (s : stability-governor-state)
       (new-egress : :fixnum)) => stability-governor-state
  (let ((clamped (fxmin s.cursor-pos (fxmax s.committed-egress new-egress))))
    (make-stability-governor-state
      s.cursor-pos clamped s.kv-epoch s.gdn-epoch
      s.escapes-used s.total-steps s.stopped? s.head-kernel-forks s.d-base-ema)))

;; Deterministic zero-extra-wave structural closure trailer (`ADS-5b`, `RED-NEG-ADS-14`).
;; Accepts a LIFO stack (list) of unclosed opening delimiters (`#\{`, `#\[`, `#\(`, `#\"`, `'fence`)
;; and emits the exact closing sequence draining `openDelimDepth -> 0` with `extraForwardWaves = 0`.
(def (%close-delim d) => :string
  (cond
    ((eqv? d #\{) "}")
    ((eqv? d #\[) "]")
    ((eqv? d #\() ")")
    ((eqv? d #\") "\"")
    ((eq? d 'fence) "\n```")
    ((string? d) d)
    (else "")))

(def (synthesize-structural-closure-trailer (open-delim-stack : :list)) => :string
  (if (null? open-delim-stack)
    ""
    (let lp ((xs open-delim-stack) (acc '()))
      (if (null? xs)
        (apply string-append (reverse acc))
        (lp (cdr xs) (cons (%close-delim (car xs)) acc))))))

(.def PhaseGovernor.
  feature-name:                'dynamical-stability-phase-governor
  implementation-name:         'centered-recurrence-two-tier-well-founded-governor
  make-ring:                   create-centered-spectral-ring
  observe-ring!:               centered-spectral-ring-observe!
  observed-tps:                observed-tps
  observer-within-budget?:     observer-within-budget?
  centered-relative-recurrence?: centered-relative-recurrence?
  update-calibration-baseline: update-calibration-baseline
  make-initial-state:          make-initial-governor-state
  invariant?:                  stability-governor-invariant?
  termination-measure:         stability-termination-measure
  classify-regime:             classify-stability-regime
  step:                        step-stability-governor
  advance-egress:              governor-advance-egress
  closure-trailer:             synthesize-structural-closure-trailer)

(def PhaseGovernorExports
  (.o (feature := 'dynamical-stability-phase-governor)
      (implementation := 'centered-recurrence-two-tier-well-founded-governor)
      (library := 'tao3k/kontinuum/runtime/dynamical-stability/features/phase-governor/interface)
      (governor-prototype := PhaseGovernor.)
      (make-ring := create-centered-spectral-ring)
      (observe-ring! := centered-spectral-ring-observe!)
      (observed-tps := observed-tps)
      (observer-within-budget? := observer-within-budget?)
      (centered-relative-recurrence? := centered-relative-recurrence?)
      (update-calibration-baseline := update-calibration-baseline)
      (make-initial-state := make-initial-governor-state)
      (invariant? := stability-governor-invariant?)
      (termination-measure := stability-termination-measure)
      (classify-regime := classify-stability-regime)
      (step := step-stability-governor)
      (advance-egress := governor-advance-egress)
      (closure-trailer := synthesize-structural-closure-trailer)))

(def (EnablePhaseGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (phase-governor := PhaseGovernorExports)))
