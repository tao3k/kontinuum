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

    (test-case "Wave D15 [RED-NEG 101]: Variance-inflation inversion cured by centroid-proxy & hybrid-ucb"
      ;; Build 8 blocks (256 tokens, d=128):
      ;;   - Block 3 (tight high-signal): all 32 tokens strongly aligned (+1.1) on slow dims [64..96)
      ;;   - Blocks 1,2,4,5,6 (noisy variance traps): alternating +0.75 / -1.25 on slow dims
      ;;     and high-amplitude +/- 3.0 jitter on fast pairs -> huge `ub0`, weak centroid!
      (let* ((n-toks 256)
             (hd     128)
             (keys   (make-f32vector (fx* n-toks hd) 0.0))
             (q      (make-f32vector hd 0.0))
             (scale  (fl/ 1.0 (flsqrt (exact->inexact hd)))))
        (do ((d 0 (fx+ d 1))) ((fx>= d hd))
          (f32vector-set!
            q d
            (cond ((fx< d 64) 0.8)
                  ((fx< d 96) 1.0)
                  (else 0.0))))
        (do ((t 0 (fx+ t 1))) ((fx>= t n-toks))
          (let* ((blk (fxquotient t 32))
                 (off (fx* t hd))
                 (sgn (if (fx= (fxmodulo t 2) 0) 1.0 -1.0)))
            (do ((d 0 (fx+ d 1))) ((fx>= d hd))
              (f32vector-set!
                keys (fx+ off d)
                (cond
                  ((fx= blk 3)
                   (cond ((fx< d 64) 0.05)
                         ((fx< d 96) 1.15)
                         (else 0.0)))
                  ((and (fx>= blk 1) (fx<= blk 6))
                   (cond ((fx< d 64)
                          ;; Orthogonal fast-pair jitter: exact dot == 0, fast-mid == 0,
                          ;; yet `r_max` & box half-width inflate `ub0` > 112!
                          (fl* sgn (if (fx= (fxmodulo d 2) 0) 2.2 -2.2)))
                         ((fx< d 96) (fl* sgn 0.25))
                         (else 0.0)))
                  (else -0.2))))))
        (let* ((idx    (ics-build-pyramidal-index keys n-toks hd rotary-dim: 64 rope-theta: 1000000.0))
               (rt-ub  (ics-pyramidal-stage-one-route
                         idx q scale 3
                         score-mode: +ics-stage-one-score-upper-bound+))
               (rt-cp  (ics-pyramidal-stage-one-route
                         idx q scale 3
                         score-mode: +ics-stage-one-score-centroid-proxy+))
               (rt-ucb (ics-pyramidal-stage-one-route
                         idx q scale 3
                         score-mode: +ics-stage-one-score-hybrid-ucb+
                         ucb-beta: 0.15))
               (c-ub   (ics-pyramidal-certify-thermodynamic-route idx keys q scale rt-ub))
               (c-cp   (ics-pyramidal-certify-thermodynamic-route idx keys q scale rt-cp))
               (c-ucb  (ics-pyramidal-certify-thermodynamic-route idx keys q scale rt-ucb)))
          ;; Pure upper-bound falls into variance-inflation trap (misses block 3);
          ;; centroid-proxy & hybrid-ucb(0.15) both capture block 3 & beat retained-mass/L1!
          (check (ics-silicon-thermo-cert-argmax-block c-cp) => 3)
          (check (ics-silicon-thermo-cert-argmax-preserved? c-ub) => #f)
          (check (ics-silicon-thermo-cert-argmax-preserved? c-cp) => #t)
          (check (ics-silicon-thermo-cert-argmax-preserved? c-ucb) => #t)
          (check (fl> (ics-silicon-thermo-cert-retained-mass c-cp)
                      (ics-silicon-thermo-cert-retained-mass c-ub)) => #t)
          (check (fl< (ics-silicon-thermo-cert-l1-error-bound c-cp)
                      (ics-silicon-thermo-cert-l1-error-bound c-ub)) => #t)
          ;; Convex Sandwich & Beta-Monotonicity (`Theorem 2`):
          (let* ((nd3 (vector-ref (ics-pyramid-index-level-zero idx) 3))
                 (nd1 (vector-ref (ics-pyramid-index-level-zero idx) 1))
                 (c3  ((.@ PyramidalSuperBlockIndex. centroid-proxy-score) idx nd3 q 999.0))
                 (u0  ((.@ PyramidalSuperBlockIndex. hybrid-ucb-score) 10.0 50.0 0.0))
                 (u15 ((.@ PyramidalSuperBlockIndex. hybrid-ucb-score) 10.0 50.0 0.15))
                 (u50 ((.@ PyramidalSuperBlockIndex. hybrid-ucb-score) 10.0 50.0 0.50))
                 (u10 ((.@ PyramidalSuperBlockIndex. hybrid-ucb-score) 10.0 50.0 1.0)))
            (check (fl> c3 ((.@ PyramidalSuperBlockIndex. centroid-proxy-score) idx nd1 q 999.0)) => #t)
            (check (fl= u0 10.0) => #t)
            (check (fl= u10 50.0) => #t)
            (check (and (fl<= u0 u15) (fl<= u15 u50) (fl<= u50 u10)) => #t)))))

    (test-case "Wave D15 [RED-NEG 102..103]: Strict track fail-closed mode lock & invalid beta rejection"
      (let-values (((keys q) (%make-peaked-keys-and-query 256 128 140 303)))
        (let* ((idx   (ics-build-pyramidal-index keys 256 128 rotary-dim: 64 rope-theta: 1000000.0))
               (scale (fl/ 1.0 (flsqrt 128.0)))
               ;; `[RED-NEG 102]`: `flat-strict-zero-ulp` MUST reject centroid-proxy & hybrid-ucb!
               (r-sc  (ics-pyramidal-stage-one-route
                        idx q scale 4
                        routing-track: +ics-routing-flat-strict-zero-ulp+
                        score-mode: +ics-stage-one-score-centroid-proxy+))
               (r-su  (ics-pyramidal-stage-one-route
                        idx q scale 4
                        routing-track: +ics-routing-flat-strict-zero-ulp+
                        score-mode: +ics-stage-one-score-hybrid-ucb+
                        ucb-beta: 0.15))
               ;; `[RED-NEG 103]`: out-of-range `ucb-beta` (`< 0` or `> 1`) rejected fail-closed!
               (r-neg (ics-pyramidal-stage-one-route
                        idx q scale 4
                        score-mode: +ics-stage-one-score-hybrid-ucb+
                        ucb-beta: -0.05))
               (r-hi  (ics-pyramidal-stage-one-route
                        idx q scale 4
                        score-mode: +ics-stage-one-score-hybrid-ucb+
                        ucb-beta: 1.25))
               (r-bad (ics-pyramidal-stage-one-route
                        idx q scale 4
                        score-mode: 'unknown-mode)))
          (check (ics-silicon-thermo-route-admitted? r-sc) => #f)
          (check (ics-silicon-thermo-route-reason r-sc) => 'strict-track-requires-upper-bound)
          (check (ics-silicon-thermo-route-admitted? r-su) => #f)
          (check (ics-silicon-thermo-route-reason r-su) => 'strict-track-requires-upper-bound)
          (check (ics-silicon-thermo-route-admitted? r-neg) => #f)
          (check (ics-silicon-thermo-route-reason r-neg) => 'invalid-ucb-beta)
          (check (ics-silicon-thermo-route-admitted? r-hi) => #f)
          (check (ics-silicon-thermo-route-reason r-hi) => 'invalid-ucb-beta)
          (check (ics-silicon-thermo-route-admitted? r-bad) => #f)
          (check (ics-silicon-thermo-route-reason r-bad) => 'unsupported-score-mode))))

    (test-case "EpistemicChatIcsBridge offline live-thermo-audit! & live-thermo-sweep! fail-safe"
      (let* ((bridge (open-epistemic-chat-ics-bridge #f))
             (audit  ((.@ EpistemicChatIcsBridge. live-thermo-audit!)
                      bridge 1024 8 score-mode: +ics-stage-one-score-centroid-proxy+))
             (sweep  ((.@ EpistemicChatIcsBridge. live-thermo-sweep!)
                      bridge 1024
                      (list (list +ics-routing-flat-strict-zero-ulp+ 8 +ics-stage-one-score-upper-bound+ 1.0)
                            (list +ics-routing-star-causal-routed-top-m+ 8 +ics-stage-one-score-centroid-proxy+ 0.0)))))
        (check (epistemic-chat-ics-thermo-audit? audit) => #t)
        (check (epistemic-chat-ics-thermo-audit-audited-layers audit) => 0)
        (check (epistemic-chat-ics-thermo-audit-score-mode audit)
               => +ics-stage-one-score-centroid-proxy+)
        (check (length sweep) => 2)
        (check (epistemic-chat-ics-thermo-audit-score-mode (cadr sweep))
               => +ics-stage-one-score-centroid-proxy+)))))
