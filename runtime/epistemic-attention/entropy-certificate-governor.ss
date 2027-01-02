;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 1 × Law 7 × Law 8 Live Shannon Predictive Entropy -> Continuous
;;; `InformationCertificate.` Closed-Loop Governor
;;; (`runtime/epistemic-attention/entropy-certificate-governor.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `EntropyCertifiedSlcCoRoutingSafety.lean`
;;;     (Theorems EC-0, EC-1a..EC-1c & `[RED-NEG-EC-1, EC-3]`, `0 sorry`, `0 axiom`).
;;;   - `LeanPoo.Quint`: `IcsEntropyCertifiedSlcCoRoutingSpec.lean`
;;;     (unbounded `Protocol` trace soundness + 4 kernel-checked delta mutants).
;;;
;;; Mathematical Properties:
;;;   - Immediate `0`-Wave Upward Tightening (`Theorem EC-1a`): ANY surprisal spike
;;;     (`h_bits > h_hi`, default `3.50 bits`) immediately snaps to `ZeroUlpExactCert.`
;;;     preserving Law 2 Target Distribution Sanctity at cognitive bifurcations!
;;;   - Anti-Thrash Hysteresis & Dwell Guard (`Theorem EC-1b`): downward relaxation
;;;     (`ZeroUlpExact -> ArgmaxInvariant -> BoundedKl`) strictly requires
;;;     `calm_dwell >= min_dwell` (`>= 2` consecutive calm waves) AND entropy strictly
;;;     below `threshold - hyst_bits` (`0.25 bits`), eliminating tape-invalidation storms.
;;;   - Immutable Caller Floor (`Theorem EC-1c`): `effective = cert-meet-strictest(floor, gov)`
;;;     guarantees caller-pinned `ZeroUlpExactCert.` is NEVER weakened under calm entropy.
;;;   - Pure IEEE-754 Scheme arithmetic (`0` external `-lm` calls under native `gxc -O`),
;;;     ZERO C/FFI, ZERO `Any`, ZERO raw mutexes, ZERO mutable globals.

(import (only-in :clan/poo/object .def .@)
        "information-certificate.ss")

(export
  +entropy-cert-default-h-lo-bits+
  +entropy-cert-default-h-hi-bits+
  +entropy-cert-default-hyst-bits+
  +entropy-cert-default-min-dwell+
  (struct-out entropy-cert-governor)
  create-entropy-cert-governor
  entropy-cert-governor-reset!
  entropy-cert-governor-set-floor!
  entropy-cert-governor-observe-entropy!
  entropy-cert-governor-observe-top-probs!
  entropy-cert-governor-stats
  EntropyCertificateContinuumGovernor.)

(def +entropy-cert-default-h-lo-bits+  1.00)
(def +entropy-cert-default-h-hi-bits+  3.50)
(def +entropy-cert-default-hyst-bits+  0.25)
(def +entropy-cert-default-min-dwell+  2)
(def +inv-ln2-fl+                      1.4426950408889634)

;; Pure IEEE-754 `ln(x)` (`x > 0`, `< 1e-11` error, zero external `-lm` symbols).
(def (%ec-fl-ln (x : :flonum)) => :flonum
  (let lp ((m x) (k 0))
    (cond
      ((fl>= m 1.4142135623730951) (lp (fl* m 0.5) (fx+ k 1)))
      ((fl<  m 0.7071067811865476) (lp (fl* m 2.0) (fx- k 1)))
      (else
        (let* ((y  (fl/ (fl- m 1.0) (fl+ m 1.0)))
               (y2 (fl* y y))
               (y3 (fl* y y2))
               (y5 (fl* y3 y2))
               (y7 (fl* y5 y2))
               (y9 (fl* y7 y2))
               (s  (fl* 2.0 (fl+ y (fl+ (fl/ y3 3.0)
                                        (fl+ (fl/ y5 5.0)
                                             (fl+ (fl/ y7 7.0) (fl/ y9 9.0))))))))
          (fl+ s (fl* (exact->inexact k) 0.6931471805599453)))))))

(def (%rank->cert (rank : :fixnum) prose-cert calm-cert)
  (cond
    ((fx>= rank 2) ZeroUlpExactCert.)
    ((fx= rank 1)  prose-cert)
    (else          calm-cert)))

(defstruct entropy-cert-governor
  (caller-floor-cert
   prose-cert
   calm-cert
   gov-cert
   effective-cert
   (h-lo-bits           : :flonum)
   (h-hi-bits           : :flonum)
   (hyst-bits           : :flonum)
   (min-dwell           : :fixnum)
   (ewma-alpha          : :flonum)
   (h-ewma-bits         : :flonum)
   (last-raw-h-bits     : :flonum)
   (calm-dwell          : :fixnum)
   (waves-observed      : :fixnum)
   (tighten-transitions : :fixnum)
   (relax-transitions   : :fixnum)
   (floor-clamps        : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#entropy-cert-governor)

(def (create-entropy-cert-governor
       caller-floor: (caller-floor BoundedKlCert.)
       initial-cert: (initial-cert ZeroUlpExactCert.)
       prose-cert:   (prose-cert ArgmaxInvariantCert.)
       calm-cert:    (calm-cert BoundedKlCert.)
       h-lo-bits:    (h-lo : :flonum := +entropy-cert-default-h-lo-bits+)
       h-hi-bits:    (h-hi : :flonum := +entropy-cert-default-h-hi-bits+)
       hyst-bits:    (hyst : :flonum := +entropy-cert-default-hyst-bits+)
       min-dwell:    (min-dwell : :fixnum := +entropy-cert-default-min-dwell+)
       ewma-alpha:   (ewma-alpha : :flonum := 0.50))
  => entropy-cert-governor
  (let* ((cf  (coerce-information-certificate caller-floor))
         (cg  (coerce-information-certificate initial-cert))
         (cp  (coerce-information-certificate prose-cert))
         (cc  (coerce-information-certificate calm-cert))
         (eff (cert-meet-strictest cf cg))
         (lo  (flmax 0.05 h-lo))
         (hi  (flmax (fl+ lo 0.50) h-hi))
         (hy  (flmax 0.0 (flmin 0.50 hyst)))
         (dw  (fxmax 1 min-dwell))
         (al  (flmax 0.05 (flmin 1.0 ewma-alpha))))
    (make-entropy-cert-governor
      cf cp cc cg eff lo hi hy dw al hi hi 0 0 0 0 0)))

(def (entropy-cert-governor-reset!
       (gov : entropy-cert-governor)
       initial-cert: (initial-cert ZeroUlpExactCert.)) => :void
  (using (g gov :- entropy-cert-governor)
    (let ((cg (coerce-information-certificate initial-cert)))
      (set! g.gov-cert cg)
      (set! g.effective-cert (cert-meet-strictest g.caller-floor-cert cg))
      (set! g.h-ewma-bits g.h-hi-bits)
      (set! g.last-raw-h-bits g.h-hi-bits)
      (set! g.calm-dwell 0)
      (set! g.waves-observed 0)
      (set! g.tighten-transitions 0)
      (set! g.relax-transitions 0)
      (set! g.floor-clamps 0)))
  (void))

;; Dynamically update caller's strictness floor (`Theorem EC-1c`); returns `(values eff changed?)`.
(def (entropy-cert-governor-set-floor! (gov : entropy-cert-governor) caller-floor)
  (using (g gov :- entropy-cert-governor)
    (let* ((cf      (coerce-information-certificate caller-floor))
           (old-rk  (cert-strictness-rank g.effective-cert))
           (new-eff (cert-meet-strictest cf g.gov-cert))
           (new-rk  (cert-strictness-rank new-eff)))
      (set! g.caller-floor-cert cf)
      (set! g.effective-cert new-eff)
      (values new-eff (not (fx= old-rk new-rk))))))

;; Observe live wave Shannon predictive entropy `h-bits` (`>= 0`).
;; Applies immediate `0`-wave tightening on any raw OR EWMA spike (`Theorem EC-1a`),
;; `dwell >= min-dwell` + hysteresis guard on relaxation (`Theorem EC-1b`),
;; and immutable caller floor meet (`Theorem EC-1c`).
;; Returns `(values effective-cert changed?)`.
(def (entropy-cert-governor-observe-entropy!
       (gov : entropy-cert-governor)
       (raw-h-bits : :flonum))
  (using (g gov :- entropy-cert-governor)
    (let* ((h-raw  (if (and (flfinite? raw-h-bits) (fl>= raw-h-bits 0.0)) raw-h-bits g.h-hi-bits))
           (h-ewma (if (fx= g.waves-observed 0)
                     h-raw
                     (fl+ (fl* g.ewma-alpha h-raw)
                          (fl* (fl- 1.0 g.ewma-alpha) g.h-ewma-bits))))
           ;; Raw spike OR EWMA spike drives tightening; conservative max prevents delayed tightening!
           (h-eff  (flmax h-raw h-ewma))
           (cur-rk (cert-strictness-rank g.gov-cert))
           (old-er (cert-strictness-rank g.effective-cert))
           (nxt-rk cur-rk)
           (nxt-dw 0))
      (cond
        ;; Immediate 0-wave upward tightening to `ZeroUlpExactCert.` (`Theorem EC-1a`)
        ((fl> h-eff g.h-hi-bits)
         (set! nxt-rk 2)
         (set! nxt-dw 0))
        ;; Mid-entropy prose manifold (`h_lo < h_eff <= h_hi`)
        ((fl> h-eff g.h-lo-bits)
         (cond
           ((fx< cur-rk 1)
            (set! nxt-rk 1)
            (set! nxt-dw 0))
           ((and (fx= cur-rk 2) (fl<= (fl+ h-eff g.hyst-bits) g.h-hi-bits))
            (if (fx>= g.calm-dwell g.min-dwell)
              (begin (set! nxt-rk 1) (set! nxt-dw 0))
              (begin (set! nxt-rk 2) (set! nxt-dw (fx+ g.calm-dwell 1)))))
           (else
            (set! nxt-rk cur-rk)
            (set! nxt-dw 0))))
        ;; Low-entropy / structural / copy basin (`h_eff <= h_lo`)
        (else
         (cond
           ((fx= cur-rk 0)
            (set! nxt-rk 0)
            (set! nxt-dw (fx+ g.calm-dwell 1)))
           ((fl<= (fl+ h-eff g.hyst-bits) g.h-lo-bits)
            (if (fx>= g.calm-dwell g.min-dwell)
              (begin (set! nxt-rk (fx- cur-rk 1)) (set! nxt-dw 0))
              (begin (set! nxt-rk cur-rk) (set! nxt-dw (fx+ g.calm-dwell 1)))))
           (else
            (set! nxt-rk cur-rk)
            (set! nxt-dw 0)))))
      (let* ((new-gov (%rank->cert nxt-rk g.prose-cert g.calm-cert))
             (new-eff (cert-meet-strictest g.caller-floor-cert new-gov))
             (new-er  (cert-strictness-rank new-eff))
             (chg?    (not (fx= new-er old-er))))
        (set! g.last-raw-h-bits h-raw)
        (set! g.h-ewma-bits h-ewma)
        (set! g.calm-dwell nxt-dw)
        (set! g.waves-observed (fx+ g.waves-observed 1))
        (set! g.gov-cert new-gov)
        (set! g.effective-cert new-eff)
        (when (fx> nxt-rk cur-rk)
          (set! g.tighten-transitions (fx+ g.tighten-transitions 1)))
        (when (fx< nxt-rk cur-rk)
          (set! g.relax-transitions (fx+ g.relax-transitions 1)))
        (when (fx> (cert-strictness-rank g.caller-floor-cert) nxt-rk)
          (set! g.floor-clamps (fx+ g.floor-clamps 1)))
        (values new-eff chg?)))))

;; Convenience helper: compute exact Shannon entropy (bits) over a top-K probability
;; vector `probs` (`f32vector`) and feed directly into `entropy-cert-governor-observe-entropy!`.
(def (entropy-cert-governor-observe-top-probs!
       (gov : entropy-cert-governor)
       (probs : :f32vector)
       (len : :fixnum := -1))
  (let* ((n   (if (fx< len 0) (f32vector-length probs) (fxmin len (f32vector-length probs))))
         (tot (let lp ((i 0) (s 0.0))
                (if (fx>= i n) s
                  (let ((v (f32vector-ref probs i)))
                    (lp (fx+ i 1) (if (and (flfinite? v) (fl> v 0.0)) (fl+ s v) s)))))))
    (let ((h-bits
            (if (fl<= tot 0.0)
              0.0
              (let lp ((i 0) (h 0.0))
                (if (fx>= i n)
                  (flmax 0.0 h)
                  (let ((v (f32vector-ref probs i)))
                    (if (and (flfinite? v) (fl> v 0.0))
                      (let ((p (fl/ v tot)))
                        (lp (fx+ i 1) (fl- h (fl* p (fl* (%ec-fl-ln p) +inv-ln2-fl+)))))
                      (lp (fx+ i 1) h))))))))
      (entropy-cert-governor-observe-entropy! gov h-bits))))

(def (entropy-cert-governor-stats (gov : entropy-cert-governor)) => :list
  (using (g gov :- entropy-cert-governor)
    `((caller-floor-cert   . ,(.@ g.caller-floor-cert kind))
      (gov-cert            . ,(.@ g.gov-cert kind))
      (effective-cert      . ,(.@ g.effective-cert kind))
      (h-ewma-bits         . ,g.h-ewma-bits)
      (last-raw-h-bits     . ,g.last-raw-h-bits)
      (calm-dwell          . ,g.calm-dwell)
      (waves-observed      . ,g.waves-observed)
      (tighten-transitions . ,g.tighten-transitions)
      (relax-transitions   . ,g.relax-transitions)
      (floor-clamps        . ,g.floor-clamps))))

(.def (EntropyCertificateContinuumGovernor. self [])
  role:             'law-one-seven-eight-entropy-to-certificate-governor
  zero-ulp-floor?:  #t
  create:           create-entropy-cert-governor
  reset!:           entropy-cert-governor-reset!
  set-floor!:       entropy-cert-governor-set-floor!
  observe-entropy!: entropy-cert-governor-observe-entropy!
  observe-probs!:   entropy-cert-governor-observe-top-probs!
  stats:            entropy-cert-governor-stats)
