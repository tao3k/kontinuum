;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live On-Chip Continuous Latent Loop (`gdnRoMode = 1`), Division-Free Bellman
;;; Optimal Stopping, Period-`p` (`p <= 3`) Residual-Tap Limit-Cycle `M-Cone`
;;; Bifurcation, and Atomic Tri-Epoch `Latent -> DFlash` Handoff Controller
;;; (`runtime/beyond-transformer/latent-loop-controller.ss`).
;;;
;;; Unifies `RFC-0009` (`01.09`), `RFC-0011` (`01.11`), `RFC-0018` (`01.18`),
;;; and `RFC-0023` (`FLFS-4a`) with live `f32vector` residual hidden states,
;;; zero OS mutexes (128B `still` telemetry sink), and zero new C11 primitives.

(import :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
        :tao3k/kontinuum/std/decoding/features/latent-bellman/objects
        :tao3k/kontinuum/std/telemetry/objects)

(export
  (struct-out latent-loop-controller)
  (struct-out latent-step-outcome)
  (struct-out dflash-handoff-outcome)
  default-latent-loop-telemetry-sink
  reset-latent-loop-metrics!
  latent-loop-metrics
  create-latent-loop-controller
  f32vector-rms-norm
  f32vector-l2-sq-dist
  latent-loop-controller-step!
  latent-loop-handoff-to-dflash!)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Zero-Mutex 128B `still` Telemetry Sink
;; ============================================================================
;; Slots:
;;   0 = latent-steps-executed   1 = bellman-early-stops     2 = entropy-exits
;;   3 = mcone-cycle-bifurcs     4 = sphere-drift-fallbacks  5 = dflash-handoffs
;;   6 = dflash-delta-faults     7 = sub-depth-moe-bytes-kib
(def default-latent-loop-telemetry-sink
  (make-still-telemetry-sink
    8
    '(ll-latent-steps-executed
      ll-bellman-early-stops
      ll-entropy-exits
      ll-mcone-cycle-bifurcs
      ll-sphere-drift-fallbacks
      ll-dflash-handoffs
      ll-dflash-delta-faults
      ll-sub-depth-moe-bytes-kib)))

(def (%ll-tel-add! slot (delta 1))
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-latent-loop-telemetry-sink slot delta))
  (void))

(def (%ll-tel-ref slot)
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-latent-loop-telemetry-sink slot)))
    s))

(def (reset-latent-loop-metrics!)
  (telemetry-sink-reset! default-latent-loop-telemetry-sink)
  (void))

(def (latent-loop-metrics)
  (list (cons 'latent-steps-executed   (%ll-tel-ref 0))
        (cons 'bellman-early-stops     (%ll-tel-ref 1))
        (cons 'entropy-exits           (%ll-tel-ref 2))
        (cons 'mcone-cycle-bifurcs     (%ll-tel-ref 3))
        (cons 'sphere-drift-fallbacks  (%ll-tel-ref 4))
        (cons 'dflash-handoffs         (%ll-tel-ref 5))
        (cons 'dflash-delta-faults     (%ll-tel-ref 6))
        (cons 'sub-depth-moe-bytes-kib (%ll-tel-ref 7))))

;; ============================================================================
;; 2. Controller & Outcome Structures
;; ============================================================================

(defstruct latent-loop-controller
  (trained-adapter?
   max-steps
   max-drift-ratio
   cycle-eps-sq
   calm-floor-mbits
   tap-dim
   rms-anchor
   step-idx
   cumulative-latent-cost
   gdn-ro-mode
   kv-epoch
   gdn-epoch
   dflash-epoch
   lower-rec-steps
   upper-rec-steps
   kv-pos
   rope-pos
   tap-ring
   mcone-forks-emitted
   dflash-delta-faults
   moe-bytes-saved)
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/beyond-transformer#latent-loop-controller)

(defstruct latent-step-outcome
  (verdict
   reason
   step-idx
   gdn-ro-mode
   rms-cur
   d1-sq
   d2-sq
   d3-sq
   coordinates-frozen?)
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/beyond-transformer#latent-step-outcome)

(defstruct dflash-handoff-outcome
  (tri-epoch
   aligned?
   delta-fault-triggered?
   mounted-blocks
   unmask-misses
   lower-rec-steps
   upper-rec-steps
   kv-pos
   rope-pos
   moe-bytes-saved)
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/beyond-transformer#dflash-handoff-outcome)

;; ============================================================================
;; 3. IEEE-754 `f32vector` RMS-Norm & Residual-Tap Circular Ring
;; ============================================================================

(def (f32vector-rms-norm vec)
  (let ((n (f32vector-length vec)))
    (if (fx<= n 0)
      0.0
      (let lp ((i 0) (ss 0.0))
        (if (fx>= i n)
          (flsqrt (fl/ ss (fixnum->flonum n)))
          (let ((x (f32vector-ref vec i)))
            (lp (fx+ i 1) (fl+ ss (fl* x x)))))))))

(def (f32vector-l2-sq-dist a a-off b b-off len)
  (let lp ((i 0) (acc 0.0))
    (if (fx>= i len)
      acc
      (let ((d (fl- (f32vector-ref a (fx+ a-off i))
                    (f32vector-ref b (fx+ b-off i)))))
        (lp (fx+ i 1) (fl+ acc (fl* d d)))))))

(def (%copy-tap-into-ring! ring slot tap-dim hidden)
  (let ((dst-off (fx* slot tap-dim))
        (eff-d   (fxmin tap-dim (f32vector-length hidden))))
    (let lp ((i 0))
      (when (fx< i eff-d)
        (f32vector-set! ring (fx+ dst-off i) (f32vector-ref hidden i))
        (lp (fx+ i 1))))))

(def (%sphere-safe-fl? trained-adapter? rms-cur rms-anchor max-drift-ratio)
  (or trained-adapter?
      (and (fl> rms-cur 0.0)
           (fl> rms-anchor 0.0)
           (fl>= max-drift-ratio 1.0)
           (fl<= rms-cur (fl* rms-anchor max-drift-ratio))
           (fl<= rms-anchor (fl* rms-cur max-drift-ratio)))))

(def (create-latent-loop-controller
       trained-adapter?:  (trained-adapter? #f)
       max-steps:         (max-steps 6)
       max-drift-ratio:   (max-drift-ratio 1.15)
       cycle-eps-sq:      (cycle-eps-sq 1.0e-4)
       calm-floor-mbits:  (calm-floor-mbits 900)
       tap-dim:           (tap-dim 16)
       initial-epoch:     (initial-epoch 0))
  (let ((d (fxmax 1 tap-dim))
        (e (fxmax 0 initial-epoch)))
    (make-latent-loop-controller
      trained-adapter?
      (fxmax 1 max-steps)
      (exact->inexact max-drift-ratio)
      (exact->inexact cycle-eps-sq)
      (fxmax 0 calm-floor-mbits)
      d
      0.0
      0
      0
      1 ;; Always enters on-chip continuous latent loop in `gdnRoMode = 1`
      e e e
      e e e e
      (make-f32vector (fx* 4 d) 0.0)
      0 0 0)))

;; ============================================================================
;; 4. Live Coordinate-Frozen (`gdnRoMode = 1`) Continuous Latent Step
;; ============================================================================

(def (latent-loop-controller-step!
       ctrl
       hidden-f32
       live-entropy-mbits
       verify-wave-cost
       sram-step-cost
       current-accepted
       marginal-token-gain
       block-width)
  (unless (f32vector? hidden-f32)
    (error "latent-loop-controller-step!: expected f32vector hidden state" hidden-f32))
  (let* ((sidx    (latent-loop-controller-step-idx ctrl))
         (d       (latent-loop-controller-tap-dim ctrl))
         (eff-d   (fxmin d (f32vector-length hidden-f32)))
         (ring    (latent-loop-controller-tap-ring ctrl))
         (rms-cur (f32vector-rms-norm hidden-f32))
         (anchor  (if (and (fx= sidx 0) (fl<= (latent-loop-controller-rms-anchor ctrl) 0.0))
                    (begin
                      (latent-loop-controller-rms-anchor-set! ctrl rms-cur)
                      rms-cur)
                    (latent-loop-controller-rms-anchor ctrl)))
         (slot-c  (bitwise-and sidx 3))
         (slot-p1 (bitwise-and (fx- (fx+ sidx 4) 1) 3))
         (slot-p2 (bitwise-and (fx- (fx+ sidx 4) 2) 3))
         (slot-p3 (bitwise-and (fx- (fx+ sidx 4) 3) 3))
         (d1-sq   (if (fx>= sidx 1)
                    (f32vector-l2-sq-dist hidden-f32 0 ring (fx* slot-p1 d) eff-d)
                    +inf.0))
         (d2-sq   (if (fx>= sidx 2)
                    (f32vector-l2-sq-dist hidden-f32 0 ring (fx* slot-p2 d) eff-d)
                    +inf.0))
         (d3-sq   (if (fx>= sidx 3)
                    (f32vector-l2-sq-dist hidden-f32 0 ring (fx* slot-p3 d) eff-d)
                    +inf.0))
         (eps-sq  (latent-loop-controller-cycle-eps-sq ctrl))
         (max-st  (latent-loop-controller-max-steps ctrl))
         (calm-fl (latent-loop-controller-calm-floor-mbits ctrl))
         (trained? (latent-loop-controller-trained-adapter? ctrl))
         (max-dr  (latent-loop-controller-max-drift-ratio ctrl))
         (cum-c   (latent-loop-controller-cumulative-latent-cost ctrl))
         (bell?   (bellman-latent-step-admissible?
                    verify-wave-cost cum-c sram-step-cost
                    current-accepted marginal-token-gain block-width)))
    (%copy-tap-into-ring! ring slot-c d hidden-f32)
    (%ll-tel-add! 0 1)
    ;; Coordinate-frozen `gdnRoMode = 1`: `kv-pos`, `rope-pos`, `lower/upper-rec-steps`,
    ;; and `(kv-epoch gdn-epoch dflash-epoch)` NEVER advance during intermediate latent steps!
    (latent-loop-controller-gdn-ro-mode-set! ctrl 1)
    (let-values (((verdict reason)
                  (cond
                    ((not (%sphere-safe-fl? trained? rms-cur anchor max-dr))
                     (%ll-tel-add! 4 1)
                     (values 'fallback-discrete-token 'mode-b-rms-sphere-drift))
                    ((fx<= live-entropy-mbits calm-fl)
                     (%ll-tel-add! 2 1)
                     (values 'exit-to-dflash 'entropy-collapsed))
                    ((or (and (fx>= sidx 1) (fl<= d1-sq eps-sq))
                         (and (fx>= sidx 2) (fl<= d2-sq eps-sq))
                         (and (fx>= sidx 3) (fl<= d3-sq eps-sq))
                         (fx>= (fx+ sidx 1) max-st))
                     (%ll-tel-add! 3 1)
                     (latent-loop-controller-mcone-forks-emitted-set!
                       ctrl (fx+ (latent-loop-controller-mcone-forks-emitted ctrl) 1))
                     (values 'bifurcate-mcone
                             (cond
                               ((and (fx>= sidx 1) (fl<= d1-sq eps-sq)) 'period-one-limit-cycle)
                               ((and (fx>= sidx 2) (fl<= d2-sq eps-sq)) 'period-two-limit-cycle)
                               ((and (fx>= sidx 3) (fl<= d3-sq eps-sq)) 'period-three-limit-cycle)
                               (else 'max-latent-depth-reached))))
                    ((not bell?)
                     (%ll-tel-add! 1 1)
                     (values 'exit-to-dflash 'bellman-stopping-knee))
                    (else
                     (latent-loop-controller-cumulative-latent-cost-set!
                       ctrl (fx+ cum-c (fxmax 0 sram-step-cost)))
                     (values 'continue-latent 'bellman-admissible)))))
      (latent-loop-controller-step-idx-set! ctrl (fx+ sidx 1))
      (make-latent-step-outcome
        verdict reason sidx 1 rms-cur d1-sq d2-sq d3-sq #t))))

;; ============================================================================
;; 5. Atomic Tri-Epoch `Latent -> DFlash` Handoff + `RFC-0023 FLFS-4a` Drift
;; ============================================================================

(def (latent-loop-handoff-to-dflash!
       ctrl
       accepted-block-toks
       total-layers
       exit-layer
       moe-layer-bytes
       step-query-drift-milli
       seed-plan-radius-milli
       seed-mounted-blocks
       required-delta-blocks
       total-prefix-blocks
       preserve-upper-spine?: (preserve-upper-spine? #t))
  (let* ((iters (fxmax 1 (latent-loop-controller-step-idx ctrl)))
         (ro-m  (latent-loop-controller-gdn-ro-mode ctrl))
         (spine-ok? (two-sided-depth-spine-admissible?
                      total-layers exit-layer iters ro-m preserve-upper-spine?)))
    (unless spine-ok?
      (error "Fail-closed BEL-1/BEL-F2a/EDVM-F2a: invalid two-sided depth or gdnRoMode"
             total-layers exit-layer iters ro-m preserve-upper-spine?))
    (let* ((tri-in   (list (latent-loop-controller-kv-epoch ctrl)
                           (latent-loop-controller-gdn-epoch ctrl)
                           (latent-loop-controller-dflash-epoch ctrl)))
           (tri-out  (dflash-tri-epoch-handoff tri-in accepted-block-toks))
           (aligned? (dflash-tri-epoch-aligned? tri-out))
           (delta?   (dflash-midstep-delta-fault-required?
                       step-query-drift-milli seed-plan-radius-milli
                       seed-mounted-blocks total-prefix-blocks))
           (mounted  (if delta?
                       (fxmin total-prefix-blocks
                              (fx+ seed-mounted-blocks (fxmax 0 required-delta-blocks)))
                       seed-mounted-blocks))
           (eff-exit (fxmin exit-layer total-layers))
           (saved-b  (* (fx- total-layers eff-exit) (fxmax 0 moe-layer-bytes)))
           (new-ep   (car tri-out)))
      (latent-loop-controller-kv-epoch-set! ctrl new-ep)
      (latent-loop-controller-gdn-epoch-set! ctrl new-ep)
      (latent-loop-controller-dflash-epoch-set! ctrl new-ep)
      (latent-loop-controller-lower-rec-steps-set! ctrl new-ep)
      (latent-loop-controller-upper-rec-steps-set! ctrl new-ep)
      (latent-loop-controller-kv-pos-set! ctrl new-ep)
      (latent-loop-controller-rope-pos-set! ctrl new-ep)
      (latent-loop-controller-step-idx-set! ctrl 0)
      (latent-loop-controller-cumulative-latent-cost-set! ctrl 0)
      (latent-loop-controller-rms-anchor-set! ctrl 0.0)
      (latent-loop-controller-moe-bytes-saved-set!
        ctrl (+ (latent-loop-controller-moe-bytes-saved ctrl) saved-b))
      (%ll-tel-add! 5 1)
      (when delta?
        (%ll-tel-add! 6 1)
        (latent-loop-controller-dflash-delta-faults-set!
          ctrl (fx+ (latent-loop-controller-dflash-delta-faults ctrl) 1)))
      (when (> saved-b 0)
        (%ll-tel-add! 7 (quotient (+ saved-b 1023) 1024)))
      (make-dflash-handoff-outcome
        tri-out aligned? delta? mounted 0
        new-ep new-ep new-ep new-ep saved-b))))
