;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Compile-Time Specialized Kernel Selector (`ADR-0163`).
;;;
;;; Maps `(op-kind, quant-type, batch-size)` to zero-spill single-pass
;;; `spec-quant-tiles` PSO names & rows-per-threadgroup (`M in {1, 2, 4, 8}`,
;;; `NR * M <= 16` scalar accumulators, 1-pass W read for `B <= 8`).
;;; ZERO FFI, ZERO vendor syntax, ZERO side effects.

(export
  spec-qmm-plan
  spec-glu-plan
  spec-hc-down-plan
  spec-hc-up-plan
  spec-shexp-down-plan
  spec-lmhead-q6k-plan
  spec-moe-gu-fast-name
  spec-moe-dn-fast-name)

(def (%bucket-m (B : :fixnum) (has-m1? : :boolean))
  (cond
    ((and has-m1? (= B 1)) 1)
    ((<= B 2) 2)
    ((<= B 4) 4)
    ((<= B 8) 8)
    (else #f)))

;; Returns `(cons pso-name rows-per-tg)` or `#f` when unspecialized fallback needed.
(def (spec-qmm-plan (tt : :fixnum) (eff-B : :fixnum))
  (let ((qname (case tt
                 ((2)  "q4_0")
                 ((8)  "q8_0")
                 ((12) "q4_k")
                 ((13) "q5_k")
                 (else #f))))
    (and qname (<= eff-B 8)
         (let* ((has-m1? (and (memv tt '(2 8 13)) #t))
                (m (%bucket-m eff-B has-m1?)))
           (and m
                (let ((nr (if (<= m 4) 4 2)))
                  (cons (string-append "mg_qmm_spec_" qname "_m" (number->string m))
                        (* 4 nr))))))))

(def (spec-glu-plan (tt : :fixnum) (B : :fixnum))
  (let ((qname (case tt ((2) "q4_0") ((8) "q8_0") (else #f))))
    (and qname (>= B 2) (<= B 8)
         (let* ((m (%bucket-m B #f))
                (nr (if (<= m 4) 2 1)))
           (cons (string-append "mg_glu_spec_" qname "_m" (number->string m))
                 (* 4 nr))))))

(def (spec-hc-down-plan (tt : :fixnum) (B : :fixnum))
  (and (= tt 8) (<= B 8)
       (let ((m (cond ((= B 1) 1) ((<= B 4) 4) (else 8))))
         ;; NR=1 -> 4 rows/TG -> 65 TGs saturating all GPU cores on N=260!
         (cons (string-append "mg_hc_down_spec_q8_0_m" (number->string m)) 4))))

(def (spec-hc-up-plan (tt : :fixnum) (B : :fixnum))
  (and (= tt 14) (<= B 8)
       (let* ((m (cond ((= B 1) 1) ((<= B 4) 4) (else 8)))
              (nr (if (<= m 4) 2 1)))
         (cons (string-append "mg_hc_up_spec_q6_k_m" (number->string m)) (* 4 nr)))))

(def (spec-shexp-down-plan (tt : :fixnum) (B : :fixnum))
  (and (= tt 8) (>= B 2) (<= B 8)
       (let* ((m (if (<= B 4) 4 8))
              (nr (if (<= m 4) 4 2)))
         (cons (string-append "mg_shexp_down_spec_q8_0_m" (number->string m)) (* 4 nr)))))

(def (spec-lmhead-q6k-plan (tt : :fixnum) (B : :fixnum))
  (and (= tt 14) (<= B 8)
       (let* ((m (cond ((= B 1) 1) ((<= B 4) 4) (else 8)))
              (nr (if (<= m 4) 4 2)))
         (cons (string-append "mg_lmhead_spec_q6_k_m" (number->string m)) (* 4 nr)))))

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
