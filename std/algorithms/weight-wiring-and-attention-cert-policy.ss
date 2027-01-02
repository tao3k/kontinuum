;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Policy for Shared Weight Mapping, Generation-Guarded
;;; Background PTE Wiring, Zero-UAF Session Teardown, and Quiescent Exact
;;; Certified Attention & In-Silicon Logit Entropy Attachment
;;; (`std/algorithms/weight-wiring-and-attention-cert-policy.ss`).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO mutable globals, ZERO host paths.

(export
  +weight-advise-default-slice-mb+
  +weight-advise-guard-mb+
  +entropy-sensor-max-bytes+
  weight-map-shared-admissible?
  prefetch-slice-admissible?
  session-close-admissible?
  certified-attention-upgrade-admissible?
  entropy-sensor-attach-admissible?
  weight-advise-slice-plan)

(def +weight-advise-default-slice-mb+ 32)
(def +weight-advise-guard-mb+         512)
(def +entropy-sensor-max-bytes+       1024)

;; Immutable read-only weight files MUST be mapped `MAP_SHARED` whenever
;; `file-bytes > 0` and `read-only?` holds so XNU/Metal shares Unified Buffer
;; Cache pages without private COW/shadow-object page-fault amplification.
(def (weight-map-shared-admissible?
       (file-bytes : :integer)
       (read-only? : :boolean))
  => :boolean
  (and read-only? (> file-bytes 0)))

;; Admit one background `MADV_WILLNEED` PTE-wiring slice ONLY when:
;;   - generation matches (`my-gen == cur-gen`, no swap/close cancellation),
;;   - worker has zero in-flight chat turns (`active-turns == 0`),
;;   - available RAM stays strictly above `floor-ram-mb + 512 MiB`,
;;   - slice range `[slice-off-mb, slice-off-mb + slice-mb)` lies inside `file-mb`.
(def (prefetch-slice-admissible?
       (my-gen : :fixnum)
       (cur-gen : :fixnum)
       (active-turns : :fixnum)
       (avail-ram-mb : :fixnum)
       (floor-ram-mb : :fixnum)
       (file-mb : :fixnum)
       (slice-off-mb : :fixnum)
       (slice-mb : :fixnum))
  => :boolean
  (and (fx> my-gen 0)
       (fx= my-gen cur-gen)
       (fx= active-turns 0)
       (fx>= floor-ram-mb 0)
       (fx> avail-ram-mb (fx+ floor-ram-mb +weight-advise-guard-mb+))
       (fx> file-mb 0)
       (fx> slice-mb 0)
       (fx>= slice-off-mb 0)
       (fx< slice-off-mb file-mb)))

;; Zero-UAF teardown gate: `model-session-close!` (which unmaps `MAP_SHARED`
;; weight regions and frees `kont_gpu_device_t`) is admissible ONLY AFTER
;; `cur-gen > spawned-gen` (cancellation published) AND `prefetch-active == 0`
;; (all background PTE-wiring workers have drained cleanly).
(def (session-close-admissible?
       (cur-gen : :fixnum)
       (spawned-gen : :fixnum)
       (prefetch-active : :fixnum))
  => :boolean
  (and (fx= prefetch-active 0)
       (or (fx= spawned-gen 0)
           (fx> cur-gen spawned-gen))))

;; Quiescent exact certified attention (`ZeroUlpExactCert.` IEEE-754 machine-epsilon
;; dead-KV block skipping) upgrade gate. Admits BOTH dense and MoE models whenever
;; global FP16 GQA layers exist (`global-layers > 0`), the bank is not yet attached,
;; worker is quiescent (`active-turns == 0`), certificate is strictly `0-ULP`
;; (`strict-zero-ulp? = #t`), and unified RAM headroom covers `est-env-mb + floor`.
(def (certified-attention-upgrade-admissible?
       (global-layers : :fixnum)
       (cert-attached? : :boolean)
       (active-turns : :fixnum)
       (strict-zero-ulp? : :boolean)
       (avail-ram-mb : :fixnum)
       (est-env-mb : :fixnum)
       (floor-ram-mb : :fixnum))
  => :boolean
  (and (fx> global-layers 0)
       (not cert-attached?)
       (fx= active-turns 0)
       strict-zero-ulp?
       (fx>= est-env-mb 0)
       (fx>= floor-ram-mb 0)
       (fx>= avail-ram-mb (fx+ est-env-mb floor-ram-mb))))

;; Read-only in-silicon logit entropy sensor admission gate (`<= 1 KiB` GPU
;; footprint, strictly zero weight DRAM overhead, zero mutation of target logits).
(def (entropy-sensor-attach-admissible?
       (has-lm-head? : :boolean)
       (sensor-attached? : :boolean)
       (observer-bytes : :fixnum))
  => :boolean
  (and has-lm-head?
       (not sensor-attached?)
       (fx> observer-bytes 0)
       (fx<= observer-bytes +entropy-sensor-max-bytes+)))

;; Deterministic strictly increasing slice offsets (in MiB) covering `[0, file-mb)`
;; in `slice-mb` strides strictly bounded by `min(file-mb, budget-mb)`.
(def (weight-advise-slice-plan
       (file-mb : :fixnum)
       (budget-mb : :fixnum)
       (slice-mb : :fixnum))
  => :list
  (if (or (fx<= file-mb 0) (fx<= budget-mb 0) (fx<= slice-mb 0))
    '()
    (let* ((eff-bud  (fxmin file-mb budget-mb))
           (max-cnt  (fxmax 1 (fxquotient eff-bud slice-mb))))
      (if (fx>= eff-bud file-mb)
        ;; Full file fits within budget: sequential contiguous PTE wiring
        (let lp ((off 0) (acc '()))
          (if (fx>= off file-mb)
            (reverse acc)
            (lp (fx+ off slice-mb) (cons off acc))))
        ;; Partial budget: deterministic head/interior/tail strided coverage
        (let ((last-off (fxmax 0 (fx- file-mb slice-mb))))
          (if (fx<= max-cnt 1)
            (list 0)
            (let ((step (fxmax slice-mb (fxquotient last-off (fx- max-cnt 1)))))
              (let lp ((i 0) (acc '()))
                (if (fx>= i max-cnt)
                  (reverse acc)
                  (let ((off (fxmin last-off (fx* i step))))
                    (if (and (pair? acc) (fx<= off (car acc)))
                      (reverse acc)
                      (lp (fx+ i 1) (cons off acc)))))))))))))
