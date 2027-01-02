;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure 8D Endogenous Spectral-Paged Co-Governance Policy & Live
;;; 3-Engine Hardware Capability Matrix
;;; (`runtime/residency/microkernel-cogov-async-policy.ss`, ADR-0125 / REQ-SUSP-3..4).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`) and ZERO new
;;; C / Metal / CUDA lines (`C_METAL_CUDA_FILES_CHANGED=0`).
;;; Queries Lever-E `csrc/ffi-*` capability functions directly (`tpr-cap-mask`,
;;; `czw-cap-mask`, `e2e-cap-mask`) without importing legacy `runtime/emmu-kv/*`
;;; wrappers affected by Audit F7* (`superwave-unify.ss:71`, `vpt-megawave.ss:66`,
;;; `tiered-pyramid-ring.ss:64`).

(import (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability tpr-cap-mask czw-cap-mask e2e-cap-mask)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-microkernel-policy
                 +microkernel-os-page-bytes-16k+
                 +microkernel-default-cbf-floor-mb+
                 plan-microkernel-co-governance
                 verify-microkernel-wave-identity)
        (only-in :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
                 +lookahead-cpu-slack-us+) :std/sync/atomic)

(export +default-escape-thresh-milli+
        +default-exit-conf-thresh-milli+
        +default-cegar-margin-tau-milli+
        +default-mincore-floor-bps+
        +async-pin-detach-thresh-ms+
        probe-all-upstream-emmu-caps
        causal-leaf-tail-index
        compute-causal-leaf-tail-cut
        plan-8d-endogenous-microkernel
        verify-async-wave-conservation microkernel-cogov-async-policy-fault-count reset-microkernel-cogov-async-policy-fault-count!)
(def *microkernel-cogov-async-policy-fault-count* (make-atomic-fxbox 0)) (def (microkernel-cogov-async-policy-fault-count) => :fixnum (atomic-fxbox-ref *microkernel-cogov-async-policy-fault-count* (memory-order acquire))) (def (reset-microkernel-cogov-async-policy-fault-count!) => :void (atomic-fxbox-set! *microkernel-cogov-async-policy-fault-count* 0 (memory-order release)) (void)) (def (%microkernel-cogov-async-policy-record-fault-zero! _e) => :fixnum (atomic-fxbox-fetch-add! *microkernel-cogov-async-policy-fault-count* 1 (memory-order relaxed)) 0)

(def +default-escape-thresh-milli+     450)
(def +default-exit-conf-thresh-milli+  600)
(def +default-cegar-margin-tau-milli+  250)
(def +default-mincore-floor-bps+      8500)
(def +async-pin-detach-thresh-ms+       10)

;; Live read-only 3-engine upstream capability query (`ADR-0111` + `ADR-0112` + `ADR-0113`).
(def (probe-all-upstream-emmu-caps)
  (let* ((raw-tpr (with-catch %microkernel-cogov-async-policy-record-fault-zero! (lambda () (tpr-cap-mask))))
         (raw-czw (with-catch %microkernel-cogov-async-policy-record-fault-zero! (lambda () (czw-cap-mask))))
         (raw-e2e (with-catch %microkernel-cogov-async-policy-record-fault-zero! (lambda () (e2e-cap-mask))))
         (tpr     (if (integer? raw-tpr) raw-tpr 0))
         (czw     (if (integer? raw-czw) raw-czw 0))
         (e2e     (if (integer? raw-e2e) raw-e2e 0)))
    (hash ("engine_count" 3)
          ("adr0111_tpr_mask" tpr)
          ("adr0111_tpr_available" (> tpr 0))
          ("adr0112_czw_mask" czw)
          ("adr0112_czw_available" (> czw 0))
          ("adr0113_e2e_mask" e2e)
          ("adr0113_e2e_available" (> e2e 0))
          ("all_three_live" (and (> tpr 0) (> czw 0) (> e2e 0))))))

;; Exact causal leaf-tail extraction index (`ADR-0113`: `tail(r) = (r + 1) * seq_len - 1`).
(def (causal-leaf-tail-index (req-idx : :integer) (seq-len : :integer))
  (if (or (< req-idx 0) (<= seq-len 0))
    (values #f 400 "invalid-leaf-tail-params")
    (values #t 200 (- (* (+ req-idx 1) seq-len) 1))))

(def (compute-causal-leaf-tail-cut (n-reqs : :integer) (seq-len : :integer))
  (if (or (<= n-reqs 0) (<= seq-len 0))
    (values #f 400 "invalid-batch-params")
    (let ((logical (* n-reqs seq-len)))
      (values #t 200
              (hash ("n_reqs" n-reqs)
                    ("seq_len" seq-len)
                    ("logical_tokens" logical)
                    ("tail_tokens" n-reqs)
                    ("first_tail_idx" (- seq-len 1))
                    ("last_tail_idx" (- logical 1))
                    ("reduction_factor_x" seq-len))))))

(def (%clamp-int x lo hi)
  (cond ((< x lo) lo) ((> x hi) hi) (else x)))

;; Unified 8D Endogenous Spectral-Paged Co-Governance Planner (`REQ-SUSP-3`).
;; Composes `ADR-0124` (`ADR-0111` + `REQ-IDWR-67..68`) with:
;;   - `ADR-0112`: adaptive convergence-skip (`conv_skip_tau_bps`, forced `0` under `audit_exact`/NaN)
;;   - `REQ-EMMU-78..79`: graded-`K` routing (`k_min <= k_active <= k_max`)
;;   - `REQ-IDWR-69`: 7D `mincore` OS page-residency predictive pager gate
;;   - `REQ-IDWR-70..71`: 8D online session-context spectral orthogonal escape & early-exit gate
;;   - `ADR-0113`: surgical CEGAR margin gate (`audit_exact` / NaN / escape / low margin -> dirty)
(def (plan-8d-endogenous-microkernel
       audit-exact?: (audit-exact? #f)
       pressure-level: (plvl 0)
       req-ring-banks: (req-banks 2)
       cbf-headroom-mb: (cbf-mb 4096)
       cbf-floor-mb: (cbf-floor +microkernel-default-cbf-floor-mb+)
       lyapunov-contracting?: (lyap-ok? #t)
       req-wavefront-width: (req-w 4)
       kbp-available?: (kbp? #t)
       kbp-tensor-bytes: (kbp-bytes 0)
       req-spec-us: (req-spec-us 16600)
       cpu-slack-us: (slack-us +lookahead-cpu-slack-us+)
       ;; 7D / 8D / ADR-0112..0113 / REQ-EMMU-78..79 parameters
       req-conv-skip-tau-bps: (req-conv-tau 150)
       k-min: (k-min 2)
       k-max: (k-max 8)
       req-k: (req-k 4)
       escape-milli: (esc-m 100)
       escape-thresh-milli: (esc-th +default-escape-thresh-milli+)
       endo-conf-milli: (conf-m 800)
       exit-conf-thresh-milli: (conf-th +default-exit-conf-thresh-milli+)
       margin-milli: (marg-m 500)
       margin-tau-milli: (marg-tau +default-cegar-margin-tau-milli+)
       mincore-bps: (mc-bps 9500)
       mincore-floor-bps: (mc-floor +default-mincore-floor-bps+)
       nan-inf-count: (nans 0)
       caps-override: (caps-ov #f))
  (cond
   ((or (not (integer? req-conv-tau)) (< req-conv-tau 0) (> req-conv-tau 10000)
        (not (integer? k-min)) (< k-min 1)
        (not (integer? k-max)) (< k-max k-min)
        (not (integer? req-k)) (< req-k 0)
        (not (integer? esc-m)) (< esc-m 0)
        (not (integer? esc-th)) (<= esc-th 0) (> esc-th 1000)
        (not (integer? conf-m)) (< conf-m 0) (> conf-m 1000)
        (not (integer? conf-th)) (<= conf-th 0) (> conf-th 1000)
        (not (integer? marg-m)) (< marg-m 0)
        (not (integer? marg-tau)) (< marg-tau 0)
        (not (integer? mc-bps)) (< mc-bps 0) (> mc-bps 10000)
        (not (integer? mc-floor)) (< mc-floor 0) (> mc-floor 10000)
        (not (integer? nans)) (< nans 0))
    (values #f 400 "invalid-8d-co-governance-params"))
   (else
    (let-values (((bok? bcode base-plan)
                  (plan-microkernel-co-governance
                    audit-exact?: audit-exact?
                    pressure-level: plvl
                    req-ring-banks: req-banks
                    cbf-headroom-mb: cbf-mb
                    cbf-floor-mb: cbf-floor
                    lyapunov-contracting?: lyap-ok?
                    req-wavefront-width: req-w
                    kbp-available?: kbp?
                    kbp-tensor-bytes: kbp-bytes
                    req-spec-us: req-spec-us
                    cpu-slack-us: slack-us)))
      (if (not bok?)
        (values #f bcode base-plan)
        (let* ((nan-bad?  (> nans 0))
               (ortho?    (>= esc-m esc-th))
               (c-tau     (if (or audit-exact? nan-bad?) 0 req-conv-tau))
               (eff-k     (if (or audit-exact? ortho? nan-bad?)
                            k-max
                            (%clamp-int req-k k-min k-max)))
               (e-exit?   (and (not audit-exact?) (not ortho?) (not nan-bad?)
                               (>= conf-m conf-th)))
               (dirty?    (or audit-exact? nan-bad? ortho? (< marg-m marg-tau)))
               (kbp-pre?  (and kbp? (< mc-bps mc-floor)))
               (spec-ok?  (and (hash-get base-plan "spec_lookahead_admitted")
                               (not nan-bad?)))
               (caps      (or caps-ov (probe-all-upstream-emmu-caps)))
               (reasons   (let ((r (reverse (hash-get base-plan "throttle_reasons"))))
                            (when nan-bad? (set! r (cons "nan-inf-fail-closed" r)))
                            (when ortho?   (set! r (cons "spectral-orthogonal-escape-upgrade" r)))
                            (when kbp-pre? (set! r (cons "mincore-below-floor-kbp-prefetch" r)))
                            (when (and dirty? (not audit-exact?) (not nan-bad?) (not ortho?))
                              (set! r (cons "cegar-low-margin-dirty" r)))
                            (reverse r))))
          (values #t 200
                  (hash ("base_plan" base-plan)
                        ("precision_mode" (hash-get base-plan "precision_mode"))
                        ("audit_exact" (if audit-exact? #t #f))
                        ("effective_ring_banks" (hash-get base-plan "effective_ring_banks"))
                        ("effective_wavefront_width" (hash-get base-plan "effective_wavefront_width"))
                        ("spec_lookahead_admitted" spec-ok?)
                        ;; 8D / ADR-0112..0113 / REQ-EMMU-78..79 outputs
                        ("effective_conv_skip_tau_bps" c-tau)
                        ("graded_k_min" k-min)
                        ("graded_k_max" k-max)
                        ("effective_graded_k" eff-k)
                        ("escape_milli" esc-m)
                        ("escape_thresh_milli" esc-th)
                        ("orthogonal_escape_upgrade" ortho?)
                        ("endo_conf_milli" conf-m)
                        ("early_exit_admitted" e-exit?)
                        ("margin_milli" marg-m)
                        ("margin_tau_milli" marg-tau)
                        ("cegar_dirty" dirty?)
                        ("cegar_clean_slot_frozen_0ulp" (not dirty?))
                        ("mincore_bps" mc-bps)
                        ("mincore_floor_bps" mc-floor)
                        ("kbp_predictive_prefetch" kbp-pre?)
                        ("nan_inf_count" nans)
                        ("throttle_reasons" reasons)
                        ("upstream_emmu_caps" caps)))))))))

;; Exact conservation verifier for the two-phase async microkernel wave ledger (`REQ-SUSP-1`).
(def (verify-async-wave-conservation (issued : :integer)
                                     (suspended : :integer)
                                     (committed : :integer)
                                     (aborted : :integer)
                                     (expired : :integer)
                                     (active-pins : :integer)
                                     (leaked-k : :integer))
  (let* ((sum-ok? (= (+ suspended committed aborted expired) issued))
         (pin-ok? (and (>= active-pins 0) (<= active-pins suspended)))
         (lk-ok?  (= leaked-k 0)))
    (hash ("conservation_ok" (and sum-ok? pin-ok? lk-ok?))
          ("sum_ok" sum-ok?)
          ("pins_ok" pin-ok?)
          ("zero_leaked_k" lk-ok?))))
