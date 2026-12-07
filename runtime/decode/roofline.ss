;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; First-Principles Hardware Roofline & Coupon-Collector MoE Analytical Solver
;;; (`runtime/decode/roofline.ss`).
;;;
;;; Implements the closed-form physics equations proved in
;;; `dev/proofs/lean/SpeculativeDecodeEngine.lean` (Theorems 2-5):
;;;   1. Coupon-Collector + Zipf MoE unique-expert scaling U(B)
;;;   2. Memory-bandwidth verification floor T_verify(B) = M(U(B)) / BW_eff
;;;   3. Sparse-bucket regime detector (mean tokens/expert <= 4 -> coalesced GEMV)
;;;   4. Amdahl speculative effective throughput E[tau(gamma, alpha)] / T_total
;;;   5. Optimal horizon gamma* selector for any (model, alpha, T_draft, BW)

(import (only-in :clan/poo/object .@)
        "types.ss")

(export
  +hw-spec-gemma4-26b+
  +hw-spec-qwen4-35b+
  moe-expected-unique-experts
  moe-active-bytes-mb
  expected-accept-length
  estimate-decode-roofline
  estimate-platform-roofline
  select-optimal-gamma
  select-platform-optimal-gamma
  required-tau-for-tps)

;; Silicon-calibrated active-weight profiles (M2 Pro, empirically validated U(B)):
;;   Gemma-4-26B-A4B: 30L Q4_0 + Q6_K LM-head (E=128, k=8), U(1)=8, U(8)=39, U(16)=55, U(32)=66
;;   Qwen4-35B-A3B:   40L IQ4_XS/Q4_K/Q8_0 + Q6_K LM-head (E=256, k=8), U(1)=8, U(8)=51, U(16)=76, U(32)=93
(def +hw-spec-gemma4-26b+
  (make-moe-model-hw-spec "gemma-4-26b-a4b" 128 8 885.0 605.0 100.4 0.62))

(def +hw-spec-qwen4-35b+
  (make-moe-model-hw-spec "qwen4-35b-a3b" 256 8 250.0 417.0 85.0 0.64))

;; Expected unique experts U(B) across B tokens with Zipf skew factor in (0, 1].
;; Clamped strictly to [k, min(E, B * k)] matching Lean Theorem 3.
(def (moe-expected-unique-experts (spec : moe-model-hw-spec) (B : :fixnum) (eff-k 0))
  (let* ((E (exact->inexact (moe-model-hw-spec-num-experts spec)))
         (k (exact->inexact (if (> eff-k 0) (min eff-k (moe-model-hw-spec-top-k spec))
                                (moe-model-hw-spec-top-k spec))))
         (zf (moe-model-hw-spec-zipf-factor spec))
         (bf (exact->inexact (max 1 B))))
    (if (<= B 1)
      k
      (let* ((uniform-u (* E (- 1.0 (expt (- 1.0 (/ k E)) bf))))
             ;; Empirical Zipf skew pulls unique count smoothly down from uniform coupon-collector
             (skewed-u  (+ k (* zf (- uniform-u k)))))
        (min E (* bf k) (max k skewed-u))))))

;; Total active weights read (MB) for one coalesced verification batch with U unique experts.
(def (moe-active-bytes-mb (spec : moe-model-hw-spec) (U : :flonum))
  (+ (moe-model-hw-spec-dense-mb spec)
     (moe-model-hw-spec-lm-head-mb spec)
     (* U (moe-model-hw-spec-expert-mb spec))))

;; Expected accepted tokens per wave for linear chain of horizon gamma and per-token acceptance alpha:
;;   E[tau(gamma, alpha)] = (1 - alpha^(gamma + 1)) / (1 - alpha)
(def (expected-accept-length (gamma : :fixnum) (alpha : :flonum))
  (let ((g (max 0 gamma))
        (a (min 0.999999 (max 0.0 alpha))))
    (if (= g 0)
      1.0
      (if (> a 0.9999)
        (exact->inexact (+ g 1))
        (/ (- 1.0 (expt a (exact->inexact (+ g 1)))) (- 1.0 a))))))

;; Minimum accepted tokens tau* needed to achieve target-tps given total wave wall time (ms).
;; Directly implements Lean Theorem 4: tau >= ceil(target_tps * total_ms / 1000).
(def (required-tau-for-tps (target-tps : :flonum) (total-ms : :flonum))
  (/ (* target-tps total-ms) 1000.0))

;; Full closed-form roofline & speculative throughput estimate at batch size B = gamma + 1.
(def (estimate-decode-roofline (spec : moe-model-hw-spec)
                               (B : :fixnum)
                               (alpha : :flonum)
                               (t-draft-ms : :flonum)
                               (bw-gbps 165.0)
                               (eff-k 0))
  (let* ((b-clamped (max 1 B))
         (k-used (if (> eff-k 0) (min eff-k (moe-model-hw-spec-top-k spec))
                     (moe-model-hw-spec-top-k spec)))
         (U (moe-expected-unique-experts spec b-clamped k-used))
         (m-bar (/ (exact->inexact (* b-clamped k-used)) (max 1.0 U)))
         (active-mb (moe-active-bytes-mb spec U))
         ;; bw-gbps GB/s = bw-gbps MB/ms
         (verify-ms (/ active-mb (max 1.0 bw-gbps)))
         (verify-tps (/ (* (exact->inexact b-clamped) 1000.0) (max 1e-6 verify-ms)))
         (tau (expected-accept-length (- b-clamped 1) alpha))
         (total-ms (+ (max 0.0 t-draft-ms) verify-ms))
         (eff-tps (/ (* tau 1000.0) (max 1e-6 total-ms))))
    (make-roofline-estimate
     b-clamped U m-bar active-mb verify-ms verify-tps tau eff-tps (<= m-bar 4.0))))

;; Multi-platform profile-driven roofline (ADR-0154, Lean Thms 26-28):
;; reads `bandwidth-gbps` and `dma-h2d-us` from any `AcceleratorProfileContract`
;; (Apple Metal, NVIDIA CUDA, Huawei Ascend CANN, AMD ROCm, Vulkan, CPU SIMD).
;; When `overlap?` is true, Wave `t+1` drafting + H2D DMA hides behind Wave `t` verify:
;;   `total_ms = max(verify_ms, t_draft_ms + dma_h2d_ms)`.
(def (estimate-platform-roofline profile
                                 (spec : moe-model-hw-spec)
                                 (B : :fixnum)
                                 (alpha : :flonum)
                                 (t-draft-ms : :flonum)
                                 (eff-k 0)
                                 (overlap? #t))
  (let* ((bw-gbps   (exact->inexact (max 1 (.@ profile bandwidth-gbps))))
         (dma-ms    (* 0.001 (exact->inexact (max 0 (.@ profile dma-h2d-us)))))
         (b-clamped (max 1 B))
         (k-used    (if (> eff-k 0) (min eff-k (moe-model-hw-spec-top-k spec))
                        (moe-model-hw-spec-top-k spec)))
         (U         (moe-expected-unique-experts spec b-clamped k-used))
         (m-bar     (/ (exact->inexact (* b-clamped k-used)) (max 1.0 U)))
         (active-mb (moe-active-bytes-mb spec U))
         (verify-ms (/ active-mb bw-gbps))
         (verify-tps (/ (* (exact->inexact b-clamped) 1000.0) (max 1e-6 verify-ms)))
         (tau       (expected-accept-length (- b-clamped 1) alpha))
         (draft+dma (+ (max 0.0 t-draft-ms) dma-ms))
         (total-ms  (if overlap?
                      (max verify-ms draft+dma)
                      (+ draft+dma verify-ms)))
         (eff-tps   (/ (* tau 1000.0) (max 1e-6 total-ms))))
    (make-roofline-estimate
      b-clamped U m-bar active-mb verify-ms verify-tps tau eff-tps (<= m-bar 4.0))))

;; Sweep gamma in [0 .. max-gamma] using a declarative `AcceleratorProfileContract`.
(def (select-platform-optimal-gamma profile
                                    (spec : moe-model-hw-spec)
                                    (alpha : :flonum)
                                    (t-draft-per-tok-ms : :flonum)
                                    (max-gamma 31)
                                    (eff-k 0)
                                    (overlap? #t))
  (let lp ((g 0) (best-g 0) (best-est #f))
    (if (> g max-gamma)
      (values best-g best-est)
      (let* ((td  (* (exact->inexact g) (max 0.0 t-draft-per-tok-ms)))
             (est (estimate-platform-roofline profile spec (+ g 1) alpha td eff-k overlap?)))
        (if (or (not best-est)
                (> (roofline-estimate-effective-tps est)
                   (roofline-estimate-effective-tps best-est)))
          (lp (+ g 1) g est)
          (lp (+ g 1) best-g best-est))))))

;; Sweep gamma in [0 .. max-gamma] and return `(values best-gamma best-estimate)` maximizing effective TPS.
(def (select-optimal-gamma (spec : moe-model-hw-spec)
                           (alpha : :flonum)
                           (t-draft-per-tok-ms : :flonum)
                           (bw-gbps 165.0)
                           (max-gamma 31)
                           (eff-k 0))
  (let lp ((g 0) (best-g 0) (best-est #f))
    (if (> g max-gamma)
      (values best-g best-est)
      (let* ((td (* (exact->inexact g) (max 0.0 t-draft-per-tok-ms)))
             (est (estimate-decode-roofline spec (+ g 1) alpha td bw-gbps eff-k)))
        (if (or (not best-est)
                (> (roofline-estimate-effective-tps est)
                   (roofline-estimate-effective-tps best-est)))
          (lp (+ g 1) g est)
          (lp (+ g 1) best-g best-est))))))
