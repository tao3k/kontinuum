;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Compile-Time Specialized & Bank-Free `sX`-Half Kernel Selector
;;; (`ADR-0163` / `ADR-0165`).
;;;
;;; Maps `(op-kind, quant-type, batch-size, sxhalf?)` to a 4-element dispatch plan:
;;;   `(list pso-name rows-per-tg grid-y tg-threads)`
;;;   - `B <= 4`:  zero-spill FP32 `spec-quant-tiles` (`128` threads, `grid-y = 1`)
;;;   - `5..16`:   bank-conflict-free `sX[8][264]` `sxhalf-quant-tiles` (`256` threads,
;;;                `grid-y = ceil(B/8)`, `4.2 KiB` local SRAM, `100%` coalesced W!)
;;; ZERO FFI, ZERO vendor syntax, ZERO side effects.

(export
  plan-name
  plan-rpt
  plan-gy
  plan-tg
  spec-gemv-b1-name
  spec-qmm-plan
  spec-glu-plan
  spec-hc-down-plan
  spec-hc-up-plan
  spec-shexp-down-plan
  spec-lmhead-q6k-plan
  spec-moe-gu-fast-name
  spec-moe-dn-fast-name
  spec-moe-gu-sx-name
  spec-moe-dn-sx-name)

(def (plan-name p) (car p))
(def (plan-rpt  p) (cadr p))
(def (plan-gy   p) (caddr p))
(def (plan-tg   p) (cadddr p))

(def (%cdiv8 b)  (quotient (+ b 7) 8))
(def (%cdiv16 b) (quotient (+ b 15) 16))
(def (%cdiv32 b) (quotient (+ b 31) 32))
(def (%cdiv64 b) (quotient (+ b 63) 64))

(def (%bucket-m (B : :fixnum) (has-m1? : :boolean))
  (cond
    ((and has-m1? (= B 1)) 1)
    ((<= B 2) 2)
    ((<= B 4) 4)
    ((<= B 8) 8)
    (else #f)))

;; ADR-0167 5-Regime 128t Compact-SRAM BK=32 Matrix-Engine Selector (`BM in {8, 16, 32, 64}`):
;;   - `B=1..4`:   FP32 zero-spill `spec-quant-tiles` (or 8-lane TG-LUT for PTQ1_0)
;;   - `B=5..8`:   `128t` Compact-SRAM `BM=8` AMX (`5.2 KiB`, `6 TGs/core`, FP32 acc)
;;   - `B=9..16`:  `128t` Compact-SRAM `BM=16` AMX (`5.8 KiB`, `5 TGs/core`, FP32 acc)
;;   - `B=17..32`: `128t` Compact-SRAM `BM=32` AMX (`6.9 KiB`, `4 TGs/core`, FP32 acc)
;;   - `B=33..64`: `128t` Compact-SRAM `BM=32` FP32-acc on body (`0.798ms`, zero 30L FP16 drift!),
;;                 `BM=64` single-pass on `LM_HEAD` (avoids double-reading 605 MB vocab weights!).
(def (%camx-plan prefix qname (B : :fixnum) (bn : :fixnum) (use-m64? #f))
  (cond
    ((<= B 8)  (list (string-append prefix "m8_"  qname) bn (%cdiv8  B) 128))
    ((<= B 16) (list (string-append prefix "m16_" qname) bn (%cdiv16 B) 128))
    ((or (<= B 32) (not use-m64?))
               (list (string-append prefix "m32_" qname) bn (%cdiv32 B) 128))
    (else      (list (string-append prefix "m64_" qname) bn (%cdiv64 B) 128))))

;; Returns `(list pso-name rows-per-tg grid-y tg-threads)` or `#f`.
(def (spec-qmm-plan (tt : :fixnum) (eff-B : :fixnum) (sxhalf? #t))
  (let ((ca-name (case tt ((2) "q4_0") ((8) "q8_0") ((13) "q5_k") (else #f)))
        (sx-name (case tt
                   ((2)  "q4_0") ((8)  "q8_0") ((12) "q4_k")
                   ((13) "q5_k") ((14) "q6_k") ((30) "bf16") ((143) "ptq1")
                   (else #f)))
        (sp-name (case tt
                   ((2) "q4_0") ((8) "q8_0") ((12) "q4_k") ((13) "q5_k")
                   (else #f))))
    (cond
      ;; PTQ1_0 (tt=143, 1.75bpw): 8-lane 2.5 KiB TG-LUT for B=1..4, bank-free sX-half 256t for B >= 5!
      ((and (= tt 143) (<= eff-B 4))
       (let ((m (%bucket-m eff-B #t)))
         (list (string-append "mg_qmm_tglut_ptq1_m" (number->string m)) 16 1 128)))
      ((and (= tt 143) sxhalf? (>= eff-B 5))
       (list "mg_qmm_sx_ptq1_m8" 16 (%cdiv8 eff-B) 256))
      ;; B >= 5 (`Q4_0`, `Q8_0`, `Q5_K`): 128t Compact-SRAM BK=32 Matrix-Engine (`BM=8/16/32/64`)!
      ;; (`B = 1..4` stays on zero-spill FP32 `spec-quant-tiles` -> `-11ms` faster at `B=4`!)
      ((and sxhalf? ca-name (>= eff-B 5))
       (%camx-plan "mg_qmm_camx_" ca-name eff-B 64))
      ((and sxhalf? sx-name (>= eff-B 5) (<= eff-B 8))
       (list (string-append "mg_qmm_sx_" sx-name "_m8") 16 1 256))
      ((and sp-name (<= eff-B 8))
       (let* ((has-m1? (and (memv tt '(2 8 13)) #t))
              (m (%bucket-m eff-B has-m1?)))
         (and m
              (let ((nr (if (<= m 4) 4 2)))
                (list (string-append "mg_qmm_spec_" sp-name "_m" (number->string m))
                      (* 4 nr) 1 128)))))
      (else #f))))

(def (spec-glu-plan (tt : :fixnum) (B : :fixnum) (sxhalf? #t))
  (let ((qname (case tt ((2) "q4_0") ((8) "q8_0") (else #f))))
    (cond
      ((and (= tt 143) (<= B 4))
       (let ((m (%bucket-m B #t)))
         (list (string-append "mg_glu_tglut_ptq1_m" (number->string m)) 8 1 128)))
      ((and (= tt 143) sxhalf? (>= B 5))
       (list "mg_glu_sx_ptq1_m8" 8 (%cdiv8 B) 256))
      ;; B >= 5 (`Q4_0`, `Q8_0`): 128t Compact-SRAM Dual-Stream `Wg+Wu` Matrix-Engine (`BM=8/16/32/64`)!
      ((and sxhalf? qname (>= B 5))
       (%camx-plan "mg_glu_camx_" qname B 32))
      ((and sxhalf? qname (>= B 5) (<= B 8))
       (list (string-append "mg_glu_sx_" qname "_m8") 8 1 256))
      ((and qname (<= B 8))
       (let* ((m (%bucket-m B #t))
              (nr (if (<= m 4) 2 1)))
         (list (string-append "mg_glu_spec_" qname "_m" (number->string m))
               (* 4 nr) 1 128)))
      (else #f))))

(def (spec-hc-down-plan (tt : :fixnum) (B : :fixnum) (sxhalf? #t))
  (cond
    ((and sxhalf? (= tt 8) (>= B 5) (<= B 8))
     (list "mg_hc_dn_sx_q8_0_m8" 8 1 256))
    ((and (= tt 8) (<= B 8))
     (let ((m (cond ((= B 1) 1) ((<= B 4) 4) (else 8))))
       (list (string-append "mg_hc_down_spec_q8_0_m" (number->string m)) 4 1 128)))
    (else #f)))

(def (spec-hc-up-plan (tt : :fixnum) (B : :fixnum) (sxhalf? #t))
  (cond
    ((and sxhalf? (= tt 14) (>= B 5) (<= B 8))
     (list "mg_hc_up_sx_q6_k_m8" 8 1 256))
    ((and (= tt 14) (<= B 8))
     (let* ((m (cond ((= B 1) 1) ((<= B 4) 4) (else 8)))
            (nr (if (<= m 4) 2 1)))
       (list (string-append "mg_hc_up_spec_q6_k_m" (number->string m)) (* 4 nr) 1 128)))
    (else #f)))

(def (spec-shexp-down-plan (tt : :fixnum) (B : :fixnum) (sxhalf? #t))
  (cond
    ((and sxhalf? (= tt 8) (>= B 5) (<= B 8))
     (list "mg_shexp_dn_sx_q8_0_m8" 16 1 256))
    ((and (= tt 8) (<= B 8))
     (let* ((m (cond ((= B 1) 1) ((<= B 4) 4) (else 8)))
            (nr (if (<= m 4) 4 2)))
       (list (string-append "mg_shexp_down_spec_q8_0_m" (number->string m)) (* 4 nr) 1 128)))
    (else #f)))

(def (spec-lmhead-q6k-plan (tt : :fixnum) (B : :fixnum) (sxhalf? #t))
  (let ((qname (case tt ((14) "q6_k") ((2) "q4_0") (else #f))))
    (cond
      ((and sxhalf? qname (>= B 5))
       (%camx-plan "mg_lmhead_camx_" qname B 64 #t))
      ((and (= tt 14) (<= B 8))
       (let* ((m (cond ((= B 1) 1) ((<= B 4) 4) (else 8)))
              (nr (if (<= m 4) 4 2)))
         (list (string-append "mg_lmhead_spec_q6_k_m" (number->string m)) (* 4 nr) 1 128)))
      ((and (= tt 2) (<= B 4))
       (let ((m (if (= B 1) 1 4)))
         (list (string-append "mg_lmhead_spec_q4_0_m" (number->string m)) 16 1 128)))
      (else #f))))

(def (spec-moe-gu-fast-name (split? : :boolean) (tt : :fixnum))
  (cond
    ((and (not split?) (= tt 2)) "mg_moe_gu_fast_q4_0")
    ((and split? (= tt 23))      "mg_moe_gu_fast_iq4xs")
    (else #f)))

(def (spec-moe-dn-fast-name (tt : :fixnum))
  (case tt
    ((2)  "mg_moe_dn_fast_q4_0")
    ((12) "mg_moe_dn_fast_q4_k")
    (else #f)))

(def (spec-moe-gu-sx-name (split? : :boolean) (tt : :fixnum))
  (cond
    ((and (not split?) (= tt 2)) "mg_moe_gu_sx_q4_0")
    ((and split? (= tt 23))      "mg_moe_gu_sx_iq4xs")
    (else #f)))

(def (spec-gemv-b1-name (tt : :fixnum))
  (case tt
    ((2)  "mg_gemv_q4_0") ((8)  "mg_gemv_q8_0") ((12) "mg_gemv_q4_k")
    ((13) "mg_gemv_q5_k") ((14) "mg_gemv_q6_k") ((30) "mg_gemv_bf16")
    ((1)  "mg_gemv_f16")  (else "mg_gemv_f32")))

(def (spec-moe-dn-sx-name (tt : :fixnum))
  (case tt
    ((2)  "mg_moe_dn_sx_q4_0")
    ((12) "mg_moe_dn_sx_q4_k")
    (else #f)))
