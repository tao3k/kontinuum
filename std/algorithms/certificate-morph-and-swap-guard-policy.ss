;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure SSOT Policy for Closed-Loop Certificate Morphing, Swap-Pressure
;;; Residency Admission, and Trace-JIT Stage Commit Accounting
;;; (`std/algorithms/certificate-morph-and-swap-guard-policy.ss`).
;;;
;;; Formal Verification:
;;;   - Quint:  `dev/proofs/quint/certificate_morph_and_swap_guard_spec.qnt`
;;;   - Lean 4: `dev/proofs/lean/CertificateMorphAndSwapGuardSafety.lean`
;;;   - ITF:    `t/conformance/certificate-morph-and-swap-guard-itf-conformance.ss`

(export
  +cert-rank-bounded-kl+
  +cert-rank-argmax+
  +cert-rank-zero-ulp+
  +cert-morph-min-margin-milli+
  +cert-morph-h-lo-mbits+
  +cert-morph-h-hi-mbits+
  +cert-morph-hyst-mbits+
  +cert-morph-min-dwell+
  +swap-guard-arena-max-swap-mb+
  +swap-guard-wiring-max-swap-mb+
  certificate-morph-next-rank
  certificate-morph-sync-pair?
  swap-guard-admit-arena-pack?
  swap-guard-admit-wiring?
  trace-jit-stage-commit-decision)

(def +cert-rank-bounded-kl+          0)
(def +cert-rank-argmax+              1)
(def +cert-rank-zero-ulp+            2)
(def +cert-morph-min-margin-milli+ 250)
(def +cert-morph-h-lo-mbits+      1000)
(def +cert-morph-h-hi-mbits+      3500)
(def +cert-morph-hyst-mbits+       250)
(def +cert-morph-min-dwell+          2)
(def +swap-guard-arena-max-swap-mb+ 4096)
(def +swap-guard-wiring-max-swap-mb+ 6144)

;; Closed-loop certificate rank transition with immediate 0-wave snap-back
;; to `ZeroUlpExact` (rank 2) on stale readings, invalid entropy, surprisal
;; spikes (`h > 3.50b`), or narrow top1-top2 logit margins (`margin < 0.25`),
;; anti-thrash hysteresis + dwell guard on relaxation, and immutable caller floor.
;; Returns `(values next-gov-rank next-eff-rank next-dwell)`.
(def (certificate-morph-next-rank
       (cur-rank : :fixnum)
       (floor-rank : :fixnum)
       (calm-dwell : :fixnum)
       (fresh? : :boolean)
       (h-mbits : :fixnum)
       (margin-milli : :fixnum))
  (let ((c  (fxmax +cert-rank-bounded-kl+ (fxmin +cert-rank-zero-ulp+ cur-rank)))
        (f  (fxmax +cert-rank-bounded-kl+ (fxmin +cert-rank-zero-ulp+ floor-rank)))
        (dw (fxmax 0 calm-dwell)))
    (if (or (not fresh?)
            (fx< h-mbits 0)
            (fx> h-mbits +cert-morph-h-hi-mbits+)
            (fx< margin-milli +cert-morph-min-margin-milli+))
      (values +cert-rank-zero-ulp+ +cert-rank-zero-ulp+ 0)
      (let-values (((nxt-gov nxt-dw)
                    (if (fx> h-mbits +cert-morph-h-lo-mbits+)
                      (cond
                        ((fx< c +cert-rank-argmax+)
                         (values +cert-rank-argmax+ 0))
                        ((and (fx= c +cert-rank-zero-ulp+)
                              (fx<= (fx+ h-mbits +cert-morph-hyst-mbits+) +cert-morph-h-hi-mbits+))
                         (if (fx>= dw +cert-morph-min-dwell+)
                           (values +cert-rank-argmax+ 0)
                           (values +cert-rank-zero-ulp+ (fx+ dw 1))))
                        (else
                         (values c 0)))
                      (cond
                        ((fx= c +cert-rank-bounded-kl+)
                         (values +cert-rank-bounded-kl+ (fx+ dw 1)))
                        ((fx<= (fx+ h-mbits +cert-morph-hyst-mbits+) +cert-morph-h-lo-mbits+)
                         (if (fx>= dw +cert-morph-min-dwell+)
                           (values (fx- c 1) 0)
                           (values c (fx+ dw 1))))
                        (else
                         (values c 0))))))
        (values nxt-gov (fxmax f nxt-gov) nxt-dw)))))

;; Dual-accelerator parity invariant: every attached accelerator (`CertifiedSuper32`
;; and `HolographicMoeCoRouter`) must match the effective certificate rank.
(def (certificate-morph-sync-pair?
       (eff-rank : :fixnum)
       (cs32-rank : :fixnum)
       (holo-rank : :fixnum)
       (cs32-attached? : :boolean)
       (holo-attached? : :boolean)) => :boolean
  (and (or (not cs32-attached?) (fx= cs32-rank eff-rank))
       (or (not holo-attached?) (fx= holo-rank eff-rank))))

;; Swap-pressure-aware admission for heavy wired dense `Q4_0_GPU` arena packing.
(def (swap-guard-admit-arena-pack?
       (avail-ram-mb : :fixnum)
       (est-pack-mb : :fixnum)
       (floor-ram-mb : :fixnum)
       (swap-used-mb : :fixnum)
       (pressure-level : :fixnum)) => :boolean
  (and (fx> est-pack-mb 0)
       (fx>= avail-ram-mb (fx+ est-pack-mb floor-ram-mb))
       (fx= pressure-level 0)
       (fx< swap-used-mb +swap-guard-arena-max-swap-mb+)))

;; Swap-pressure-aware admission for background MAP_SHARED weight PTE wiring.
(def (swap-guard-admit-wiring?
       (avail-ram-mb : :fixnum)
       (floor-ram-mb : :fixnum)
       (swap-used-mb : :fixnum)
       (pressure-level : :fixnum)) => :boolean
  (and (fx>= avail-ram-mb floor-ram-mb)
       (fx< pressure-level 2)
       (or (fx= pressure-level 0)
           (fx< swap-used-mb +swap-guard-wiring-max-swap-mb+))))

;; Sound Trace-JIT hit commit decision covering both tree-graft and linear paths.
(def (trace-jit-stage-commit-decision
       (peek-hit? : :boolean)
       (use-tree? : :boolean)
       (tree-grew? : :boolean)
       (linear-used? : :boolean)) => :boolean
  (and peek-hit? (if use-tree? tree-grew? linear-used?)))
