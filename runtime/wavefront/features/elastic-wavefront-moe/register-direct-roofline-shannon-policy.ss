;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-`sB` Register-Direct Hardware Roofline Saturation, Zero-SRAM `Q4_0`
;;; Hot-MoE Hoisting, & Shannon Ultra-Low-Entropy Velocity Multiplication Policy
;;; (`runtime/wavefront/features/elastic-wavefront-moe/register-direct-roofline-shannon-policy.ss`).
;;; Bound 1-to-1 with `RegisterDirectRooflineAndShannonVelocityLaw.lean`,
;;; `LeanPoo.Quint.Emit` SSOT model, CBMC C11 (`register-direct-roofline-shannon-c11`),
;;; and the zero-JSON Lean-Scheme C-ABI differential equivalence oracle.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./hardware-roofline-shannon-policy.ss")

(export
  RegisterDirectRooflineShannonPolicy.
  reg-direct-dense-sram-bytes
  reg-direct-dense-live-gpr-words
  reg-direct-dense-admissible?
  hot-moe-reg-q40-admissible?
  dflash-reg-direct-admissible?
  shannon-ultra-low-entropy-union-cap-pct
  shannon-calibrated-superwave-block
  roofline-to-shannon-effective-toks-x10)

(.def (RegisterDirectRooflineShannonPolicy. self [HardwareRooflineShannonPolicy.])
  feature-name:                    'register-direct-roofline-shannon-velocity-policy
  implementation-name:             'zero-sb-reg-direct-dense-hot-moe-q40-and-ultra-low-entropy-union
  reg-direct-linear-sram-bytes:    4096
  reg-direct-glu-sram-bytes:       8192
  reg-direct-max-gpr-words:        64
  hot-moe-reg-q40-sram-bytes:      0
  ultra-low-entropy-h-max-mbits:   600
  ultra-low-entropy-emp-p-min:     700)

(force-object RegisterDirectRooflineShannonPolicy.)

;; Epilogue-only `sRed` shared-memory footprint (bytes) of zero-`sB` register-direct
;; `Q4_0_GPU` multi-row kernels (`0 B` `sA`, `0 B` `sB`, `0` K-loop barriers).
(def (reg-direct-dense-sram-bytes (is-glu? : :boolean) (bm : :fixnum)) => :fixnum
  (let ((b (max 0 bm)))
    (cond
      ((= b 0) 0)
      (is-glu? 8192)
      (else    4096))))

;; Exact upper bound on live 32-bit GPR words per thread (`half4` weights `8` + `xv` `2`
;; + base/loop state `12` + `bm * (2 if FP16 else 4)` accumulator words).
(def (reg-direct-dense-live-gpr-words (is-fp16? : :boolean) (bm : :fixnum)) => :fixnum
  (let ((b (max 0 bm)))
    (:- (+ 22 (* b (if is-fp16? 2 4))) :fixnum)))

;; Unified certificate-, occupancy-, and register-spill-gated admission predicate for
;; zero-`sB` register-direct `Q4_0_GPU` multi-row dense kernels (`B in [3..16]`).
(def (reg-direct-dense-admissible?
       (cert-rank : :fixnum) (B : :fixnum)
       (is-fp16? : :boolean) (is-glu? : :boolean) (is-lmhead? : :boolean)
       (max-sram-bytes : :fixnum) (max-gpr-words : :fixnum)) => :boolean
  (let ((rk (max 0 cert-rank))
        (b  (max 0 B))
        (ms (max 0 max-sram-bytes))
        (mg (max 0 max-gpr-words)))
    (if (or is-lmhead? (< b 3) (> b 16))
      #f
      (let* ((bm      (if (<= b 8) 8 16))
             (cert-ok (or (not is-fp16?) (= rk 0)))
             (sram-ok (<= (reg-direct-dense-sram-bytes is-glu? bm) ms))
             (gpr-ok  (<= (reg-direct-dense-live-gpr-words is-fp16? bm) mg)))
        (and cert-ok sram-ok gpr-ok)))))

;; Zero-SRAM (`0 B`), zero-barrier (`0`) register-hoisted `Q4_0` Hot-MoE admission.
(def (hot-moe-reg-q40-admissible?
       (dtype-id : :fixnum) (B : :fixnum) (H : :fixnum) (ff-e : :fixnum)) => :boolean
  (let ((dt (max 0 dtype-id))
        (b  (max 0 B))
        (h  (max 0 H))
        (fe (max 0 ff-e)))
    (and (= dt 2)
         (>= b 2) (<= b 16)
         (> h 0) (= (modulo h 32) 0)
         (> fe 0) (= (modulo fe 32) 0))))

;; Admission predicate for zero-`sB` register-direct `Q4_0_GPU` inside `DFlash` diffusion.
(def (dflash-reg-direct-admissible?
       (packed-q4gpu? : :boolean) (bd : :fixnum) (K : :fixnum)
       (is-fp16? : :boolean) (cert-rank : :fixnum)) => :boolean
  (let ((b (max 0 bd))
        (k (max 0 K))
        (rk (max 0 cert-rank)))
    (and packed-q4gpu?
         (or (= b 8) (= b 16))
         (>= k 64) (= (modulo k 64) 0)
         (reg-direct-dense-admissible? rk b is-fp16? #f #f 12288 64))))

;; Ultra-low-entropy speculative MoE union-cap percentage (`0..500%`):
;; Row `0` keeps `100%` exact `Q4_0`; strictly fail-closed on `ZeroUlpExact`,
;; `ArgmaxInvariant`, `Over-RAM`, `liveH > 600`, or `empP < 700`.
(def (shannon-ultra-low-entropy-union-cap-pct
       (B : :fixnum) (cert-rank : :fixnum)
       (res-zm? : :boolean) (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum) (emp-p-milli : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (let ((b  (max 0 B))
        (rk (max 0 cert-rank))
        (lh (max 0 live-h-mbits))
        (ep (max 0 emp-p-milli))
        (bp (max 0 base-pct)))
    (if (or (>= rk 2) (= bp 0) (<= b 1) (> b 32))
      0
      (let ((base (shannon-roofline-union-cap-pct b rk live-h-valid? lh bp)))
        (if (and res-zm? (= rk 0) live-h-valid? (<= lh 600) (>= ep 700))
          (let ((uf (cond
                      ((= b 2)   125)
                      ((<= b 4)  150)
                      ((<= b 8)  150)
                      ((<= b 16) 200)
                      (else      275))))
            (:- (min base uf) :fixnum))
          base)))))

;; Calibrated super-wave promotion & self-healing demotion under zero-`sB` `BM=16` roofline.
(def (shannon-calibrated-superwave-block
       (res-zm? : :boolean)
       (cur-blk : :fixnum) (max-blk : :fixnum)
       (emp-p-milli : :fixnum) (tau-b8-milli : :fixnum) (tau-b16-milli : :fixnum)) => :fixnum
  (let* ((cb     (max 0 cur-blk))
         (mb     (max 0 max-blk))
         (ep     (max 0 emp-p-milli))
         (t8     (max 0 tau-b8-milli))
         (t16    (max 0 tau-b16-milli))
         (capped (min cb mb)))
    (cond
      ((not res-zm?)
       (:- (min capped 4) :fixnum))
      ((and (>= mb 16) (>= ep 780) (> t8 0) (> t16 0)
            (<= t16 1950) (<= (* 100 t16) (* 125 t8)))
       16)
      ((and (>= mb 8) (> capped 8) (> t16 0))
       8)
      ((and (>= mb 8) (< capped 8) (>= ep 400))
       8)
      (else
       (:- capped :fixnum)))))

;; Exact integer throughput (`tok/s * 10`) from expected accepted tokens & wave latency.
(def (roofline-to-shannon-effective-toks-x10
       (expected-acc-milli : :fixnum) (wave-ms-x10 : :fixnum)) => :fixnum
  (let ((ea (max 0 expected-acc-milli))
        (wm (max 0 wave-ms-x10)))
    (if (= wm 0)
      0
      (:- (quotient (* ea 100) wm) :fixnum))))
