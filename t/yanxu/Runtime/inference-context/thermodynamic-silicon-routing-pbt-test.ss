;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Wave D14 Live Two-Stage Pyramidal-to-Thermodynamic Silicon Routing
;;; (`TwoStageThermodynamicSiliconRoutingSafety.lean`, Theorems 1-7 & `[RED-NEG 96..100]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/pyramidal-index
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/thermodynamic-router
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/objects
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge)

(export thermodynamic-silicon-routing-pbt-test)

(def (%lcg-next (st : :integer)) => :integer
  (modulo (+ (* st 1103515245) 12345) 2147483648))

;; Build a synthetic `n-toks x head-dim` key tensor with a sharp interior attention peak
;; at `peak-tok` and colder background keys across the remaining blocks.
(def (%make-peaked-keys-and-query
       (n-toks : :fixnum)
       (head-dim : :fixnum)
       (peak-tok : :fixnum)
       (seed : :integer))
  (let* ((keys (make-f32vector (fx* n-toks head-dim) 0.0))
         (q    (make-f32vector head-dim 0.0))
         (st   seed))
    (do ((d 0 (fx+ d 1))) ((fx>= d head-dim))
      (set! st (%lcg-next st))
      (let ((u (fl- (fl* 2.0 (fl/ (exact->inexact (modulo st 10000)) 10000.0)) 1.0)))
        (f32vector-set!
          q d
          (if (and (fx>= d 64) (fx< d 96))
            (fl+ 2.4 (fl* 0.25 u))
            (fl* 0.15 u)))))
    (do ((t 0 (fx+ t 1))) ((fx>= t n-toks))
      (let ((off (fx* t head-dim))
            (peak? (fx= t peak-tok)))
        (do ((d 0 (fx+ d 1))) ((fx>= d head-dim))
          (set! st (%lcg-next st))
          (let ((u (fl- (fl* 2.0 (fl/ (exact->inexact (modulo st 10000)) 10000.0)) 1.0)))
            (f32vector-set!
              keys (fx+ off d)
              (cond
                ((and peak? (fx>= d 64) (fx< d 96))
                 (fl+ 2.6 (fl* 0.1 u)))
                ((and (fx>= d 64) (fx< d 96))
                 (fl- -0.35 (fl* 0.15 (flabs u))))
                (else
                 (fl* 0.12 u))))))))
    (values keys q)))

(def thermodynamic-silicon-routing-pbt-test
  (test-suite "Wave D14: Two-Stage Pyramidal-to-Thermodynamic Silicon Routing PBT"

    (test-case "Theorem 6 & [RED-NEG 99]: Budget-capped sink & recent anchor pinning"
      (check (ics-budgeted-anchor-pins 0 4) => '())
      (check (ics-budgeted-anchor-pins 8 0) => '())
      ;; `[RED-NEG 99]`: under `M = 1`, pinning MUST cap at 1 (never overflow to 2!).
      (let ((p1 (ics-budgeted-anchor-pins 12 1 pin-sink?: #t pin-recent?: #t)))
        (check (length p1) => 1)
        (check p1 => '(0)))
      ;; Single block: no duplicate `(0 0)`.
      (check (ics-budgeted-anchor-pins 1 4 pin-sink?: #t pin-recent?: #t) => '(0))
      ;; `M >= 2`, `n-blocks >= 2`: pins BOTH sink `0` and most-recent `n-blocks - 1`.
      (let ((p2 (ics-budgeted-anchor-pins 16 4 pin-sink?: #t pin-recent?: #t)))
        (check (length p2) => 2)
        (check p2 => '(0 15)))
      ;; Optional toggles work cleanly.
      (check (ics-budgeted-anchor-pins 16 4 pin-sink?: #f pin-recent?: #t) => '(15))
      (check (ics-budgeted-anchor-pins 16 4 pin-sink?: #f pin-recent?: #f) => '()))

    (test-case "[RED-NEG 98]: Strict track separation & invalid top-m boundary rejection"
      (let-values (((keys q) (%make-peaked-keys-and-query 256 128 140 101)))
        (let* ((idx   (ics-build-pyramidal-index keys 256 128 rotary-dim: 64 rope-theta: 1000000.0))
               (scale (fl/ 1.0 (flsqrt 128.0)))
               (r-zero (ics-pyramidal-stage-one-route idx q scale 0))
               (r-over (ics-pyramidal-stage-one-route idx q scale 9))
               (r-bad  (ics-pyramidal-stage-one-route idx q scale 4 routing-track: 'bogus-track)))
          (check (ics-silicon-thermo-route-admitted? r-zero) => #f)
          (check (ics-silicon-thermo-route-reason r-zero) => 'invalid-top-m)
          (check (ics-silicon-thermo-route-admitted? r-over) => #f)
          (check (ics-silicon-thermo-route-reason r-over) => 'invalid-top-m)
          (check (ics-silicon-thermo-route-admitted? r-bad) => #f)
          (check (ics-silicon-thermo-route-reason r-bad) => 'unsupported-routing-track)
          ;; Flat strict track without running-max retains ALL blocks (`0` dropped mass).
          (let* ((r-flat (ics-pyramidal-stage-one-route
                           idx q scale 2
                           routing-track: +ics-routing-flat-strict-zero-ulp+))
                 (c-flat (ics-pyramidal-certify-thermodynamic-route idx keys q scale r-flat)))
            (check (ics-silicon-thermo-route-admitted? r-flat) => #t)
            (check (length (ics-silicon-thermo-route-selected-leaves r-flat)) => 8)
            (check (ics-silicon-thermo-cert-argmax-preserved? c-flat) => #t)
            (check (fl= (ics-silicon-thermo-cert-dropped-mass c-flat) 0.0) => #t)
            (check (fl= (ics-silicon-thermo-cert-l1-error-bound c-flat) 0.0) => #t)
            (check (ics-silicon-thermo-cert-strict-track-admissible? c-flat) => #t)))))

    (test-case "Theorems 2-5: Stage-1 Pyramidal Top-M + Stage-2 Mass, L1, Concentration & O(M) Ceiling"
      (let* ((n-toks 512)
             (hd     128)
             (scale  (fl/ 1.0 (flsqrt (exact->inexact hd)))))
        (for-each
          (lambda (trial)
            (let* ((seed     (car trial))
                   (peak-tok (cdr trial)))
              (let-values (((keys q) (%make-peaked-keys-and-query n-toks hd peak-tok seed)))
                (let* ((idx  ((.@ PyramidalSuperBlockIndex. build)
                              keys n-toks hd rotary-dim: 64 rope-theta: 1000000.0))
                       (rt   ((.@ PyramidalSuperBlockIndex. stage-one-route)
                              idx q scale 4
                              routing-track: +ics-routing-star-causal-routed-top-m+
                              pin-sink?: #t pin-recent?: #t))
                       (cert ((.@ PyramidalSuperBlockIndex. certify-thermodynamic-route)
                              idx keys q scale rt)))
                  (check (ics-silicon-thermo-route-admitted? rt) => #t)
                  (check (ics-silicon-thermo-route-total-blocks rt) => 16)
                  (check (length (ics-silicon-thermo-route-selected-leaves rt)) => 4)
                  (check (fl= (ics-silicon-thermo-route-kv-block-reduction rt) 4.0) => #t)
                  ;; Sink `0` & recent `15` both pinned, AND interior peak block captured!
                  (check (not (not (memv 0 (ics-silicon-thermo-route-selected-leaves rt)))) => #t)
                  (check (not (not (memv 15 (ics-silicon-thermo-route-selected-leaves rt)))) => #t)
                  (check (ics-silicon-thermo-cert-argmax-token cert) => peak-tok)
                  (check (ics-silicon-thermo-cert-argmax-preserved? cert) => #t)
                  ;; Exact mass conservation & L1 identity (`Theorem 5`):
                  (let ((ret (ics-silicon-thermo-cert-retained-mass cert))
                        (drp (ics-silicon-thermo-cert-dropped-mass cert))
                        (l1  (ics-silicon-thermo-cert-l1-error-bound cert)))
                    (check (fl> ret 0.999) => #t)
                    (check (fl< (flabs (fl- (fl+ ret drp) 1.0)) 1e-12) => #t)
                    (check (fl< (flabs (fl- l1 (fl* 2.0 drp))) 1e-12) => #t))
                  ;; Monotone anti-dilution concentration gain (`Theorem 3`) & `O(M)` ceiling (`Theorem 4`):
                  (check (fl>= (ics-silicon-thermo-cert-concentration-gain cert) 1.0) => #t)
                  (check (fl<= (ics-silicon-thermo-cert-routed-bg-mass cert)
                               (fl+ (ics-silicon-thermo-cert-anti-dilution-ceiling cert) 1e-9))
                         => #t)
                  (check (ics-silicon-thermo-cert-strict-track-admissible? cert) => #t)))))
          '((2026 . 173) (4099 . 295) (7717 . 410) (9001 . 68)))))

    (test-case "EpistemicChatIcsBridge offline live-thermo-audit! fail-safe"
      (let* ((bridge (open-epistemic-chat-ics-bridge #f))
             (audit  ((.@ EpistemicChatIcsBridge. live-thermo-audit!) bridge 1024 8)))
        (check (epistemic-chat-ics-thermo-audit? audit) => #t)
        (check (epistemic-chat-ics-thermo-audit-audited-layers audit) => 0)
        (check (epistemic-chat-ics-thermo-audit-routing-track audit)
               => +ics-routing-star-causal-routed-top-m+)))))
