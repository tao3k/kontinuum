;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/depth-exit-waterfill-continuum-policy
;;; Feature:   SSOT Policy for Certified Mid-Layer Depth Early-Exit (`0L` Resume
;;;            + Lipschitz Tail-Flip Immunity + Recurrent KV Hygiene), Live Tier 2
;;;            Shannon Water-Filling Conservation (`J/VCA`), and Surgical DReD
;;;            Transitive Cone Revocation (`0%` Stale Bleed, `0%` Collateral Eviction)
;;;            (`ECC-9..14`).
;;;
;;; Formal Grounding:
;;;   - Lean 4 + LeanPoo `BackwardSearch` & `bind_code_contract`:
;;;       `dev/proofs/lean/DepthExitWaterfillContinuumSafety.lean`
;;;   - Quint Spec:
;;;       `dev/proofs/quint/depth_exit_waterfill_continuum_safety_spec.qnt`
;;;
;;; Strictly ZERO C/FFI, ZERO mutable globals, O(1) pure.

(import (only-in :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
                 +ecc-max-mimo-tile-rows+
                 +ecc-max-vsync-slice-us+
                 +max-risk-lcb-milli-nats+
                 +min-epistemic-milli-nats-per-mj+
                 ecc-dpi-sufficiency-satisfied?))

(export
  +dewc-default-tail-lip-milli+
  +dewc-max-layers+
  +dewc-max-cone-bits+
  +dewc-max-waterfill-probes+
  dewc-tail-flip-bound-milli
  dewc-depth-exit-admissible?
  dewc-depth-exit-certified?
  dewc-depth-exit-zero-recompute-resume-valid?
  dewc-waterfill-partition-conserved?
  dewc-jvca-density-admissible?
  dewc-jvca-uj-per-verified-action
  dewc-fact-bit-index
  dewc-dred-entry-survives?
  dewc-dred-revocation-sound?
  dewc-dred-cone-conservation-valid?)

;; Calibrated from real Apple M2 Pro silicon (`OpenJEV-4B` 32L):
;; L30 -> L32 differential logit shift ~3.06 across 2 layers => 2.2 logit units/layer
;; (`2200` milli-logits/layer), requiring strict gap > `2 * (L_max - l*) * 2200`.
(def +dewc-default-tail-lip-milli+ 2200)
(def +dewc-max-layers+              256)
(def +dewc-max-cone-bits+            52)
(def +dewc-max-waterfill-probes+     32)

;; Exact 2 * (total_layers - exit_layer) * tail_lip_milli Lipschitz flip envelope.
;; Returns -1 (fail-closed) for invalid depth or non-positive Lipschitz constant.
(def (dewc-tail-flip-bound-milli (exit-layer : :fixnum)
                                 (total-layers : :fixnum)
                                 (tail-lip-milli : :fixnum)) => :fixnum
  (if (and (fx> exit-layer 0)
           (fx> total-layers exit-layer)
           (fx<= total-layers +dewc-max-layers+)
           (fx> tail-lip-milli 0))
    (fx* 2 (fx* (fx- total-layers exit-layer) tail-lip-milli))
    -1))

;; Structural pre-check before probing `[0..exit_op) + [norm_op..nops)`:
;;   - Strictly interior cut `0 < exit_layer < total_layers <= 256`
;;   - Non-destructive residual buffer (`bx_buf != bnorm_buf`) guaranteeing `0L` resume
;;   - Raw uncapped logits (`softcap_u32 == 0`) so tanh compression cannot mask margin
;;   - Zero trailing Hole-DAG holes (intermediate holes need full KV/GDN)
;;   - Recurrent GDN hygiene: if model has recurrent layers, KV cache MUST NOT retain pos0
(def (dewc-depth-exit-admissible? (exit-layer : :fixnum)
                                  (total-layers : :fixnum)
                                  (bx-buf : :fixnum)
                                  (bnorm-buf : :fixnum)
                                  (softcap-u32 : :fixnum)
                                  (has-recurrent? : :boolean)
                                  (preserve-kv-cache? : :boolean)
                                  (has-later-hole? : :boolean)) => :boolean
  (and (fx> exit-layer 0)
       (fx> total-layers exit-layer)
       (fx<= total-layers +dewc-max-layers+)
       (fx>= bx-buf 0)
       (fx>= bnorm-buf 0)
       (not (fx= bx-buf bnorm-buf))
       (fx= softcap-u32 0)
       (not has-later-hole?)
       (or (not has-recurrent?) (not preserve-kv-cache?))))

;; Certified Mid-Layer Depth Early-Exit Law:
;; Skipping tail layers `[exit_layer .. total_layers)` is legal IFF:
;;   1. Structural pre-check passed (`bx != bnorm`, uncapped, recurrent-safe)
;;   2. Strict Lipschitz tail-flip margin: `raw_logit_margin_milli > 2 * (L - l*) * lip`
;;   3. Shannon DPI Sufficiency: `R^LCB <= max_risk_mnats <= 105` and `open_defeaters == 0`
;;   4. Basis-point softmax margin: `winner_bp - runner_up_bp >= min_margin_bp`
(def (dewc-depth-exit-certified? (exit-layer : :fixnum)
                                 (total-layers : :fixnum)
                                 (tail-lip-milli : :fixnum)
                                 (raw-logit-margin-milli : :fixnum)
                                 (winner-bp : :fixnum)
                                 (runner-up-bp : :fixnum)
                                 (risk-lcb-mnats : :fixnum)
                                 (open-defeaters : :fixnum)
                                 (max-risk-mnats : :fixnum)
                                 (min-margin-bp : :fixnum)
                                 (structural-ok? : :boolean)) => :boolean
  (let ((bound (dewc-tail-flip-bound-milli exit-layer total-layers tail-lip-milli)))
    (and structural-ok?
         (fx> bound 0)
         (fx> raw-logit-margin-milli bound)
         (ecc-dpi-sufficiency-satisfied? risk-lcb-mnats open-defeaters max-risk-mnats)
         (fx>= winner-bp 0)
         (fx<= winner-bp 10000)
         (fx>= runner-up-bp 0)
         (fx<= runner-up-bp winner-bp)
         (fx>= min-margin-bp 0)
         (fx<= min-margin-bp 10000)
         (fx>= (fx- winner-bp runner-up-bp) min-margin-bp))))

;; Zero-Recompute (`0L`) SRFI-226 Tail-Resume Accounting Law:
;; Prefix recomputation is ALWAYS 0 layers; early exit runs 0 tail layers;
;; fail-closed resume runs exact remaining `total_layers - exit_layer` tail layers.
(def (dewc-depth-exit-zero-recompute-resume-valid? (prefix-recomp-layers : :fixnum)
                                                   (tail-layers-run : :fixnum)
                                                   (exit-layer : :fixnum)
                                                   (total-layers : :fixnum)
                                                   (early-exited? : :boolean)) => :boolean
  (and (fx= prefix-recomp-layers 0)
       (fx> exit-layer 0)
       (fx> total-layers exit-layer)
       (fx<= total-layers +dewc-max-layers+)
       (if early-exited?
         (fx= tail-layers-run 0)
         (fx= (fx+ exit-layer tail-layers-run) total-layers))))

;; Tier 2 Live Shannon Water-Filling Partition & MIMO 8-Row Tile Conservation Law:
;; Every candidate probe lands in exactly ONE partition (admitted / dpi / parked / silent);
;; admitted dark probes + active decode rows + silent dark slots == 8;
;; predicted VSync slice strictly respects `<= cap_us <= 1500 us`.
(def (dewc-waterfill-partition-conserved? (total-probes : :fixnum)
                                          (n-admitted : :fixnum)
                                          (n-dpi : :fixnum)
                                          (n-parked : :fixnum)
                                          (n-silent : :fixnum)
                                          (b-decode : :fixnum)
                                          (silent-slots : :fixnum)
                                          (pred-slice-us : :fixnum)
                                          (cap-us : :fixnum)) => :boolean
  (and (fx>= total-probes 0)
       (fx<= total-probes +dewc-max-waterfill-probes+)
       (fx>= n-admitted 0)
       (fx>= n-dpi 0)
       (fx>= n-parked 0)
       (fx>= n-silent 0)
       (fx= (fx+ n-admitted (fx+ n-dpi (fx+ n-parked n-silent))) total-probes)
       (fx>= b-decode 1)
       (fx<= b-decode +ecc-max-mimo-tile-rows+)
       (fx>= silent-slots 0)
       (fx= (fx+ b-decode (fx+ n-admitted silent-slots)) +ecc-max-mimo-tile-rows+)
       (fx>= pred-slice-us 0)
       (fx>= cap-us 0)
       (fx<= cap-us +ecc-max-vsync-slice-us+)
       (fx<= pred-slice-us cap-us)))

;; Anti-Hacking J/VCA Energy Density Law for Tier 2 Dark-Slot Admission:
;; Rejects low-gain slot stuffing (`< 150 milli-nats/mJ`) and thermal/power-cap breaches.
(def (dewc-jvca-density-admissible? (certified-mnats : :fixnum)
                                    (energy-uj : :fixnum)
                                    (active-power-mw : :fixnum)
                                    (power-cap-mw : :fixnum)) => :boolean
  (and (fx> certified-mnats 0)
       (fx> energy-uj 0)
       (fx>= active-power-mw 0)
       (fx> power-cap-mw 0)
       (fx< active-power-mw power-cap-mw)
       (fx>= (fxquotient (fx* certified-mnats 1000) energy-uj)
             +min-epistemic-milli-nats-per-mj+)))

;; Exact micro-Joules per Verified Causal Action (`uJ / VCA`), fail-closed to 0.
(def (dewc-jvca-uj-per-verified-action (total-energy-uj : :fixnum)
                                       (verified-actions : :fixnum)) => :fixnum
  (if (and (fx>= total-energy-uj 0) (fx> verified-actions 0))
    (fxquotient total-energy-uj verified-actions)
    0))

;; 52-bit unboxed fixnum cone bit index for DReD fact IDs.
(def (dewc-fact-bit-index (hash60 : :fixnum)) => :fixnum
  (fxmodulo (fxmax 0 hash60) +dewc-max-cone-bits+))

;; Surgical DReD Cone Survival Predicate:
;; Entry survives IFF its cone mask is bitwise-disjoint from the defeated cone mask.
(def (dewc-dred-entry-survives? (entry-cone-mask : :fixnum)
                                (defeated-cone-mask : :fixnum)) => :boolean
  (and (fx>= entry-cone-mask 0)
       (fx>= defeated-cone-mask 0)
       (fx= (fxand entry-cone-mask defeated-cone-mask) 0)))

;; Surgical DReD Soundness (0% Stale Bleed AND 0% Collateral Eviction):
;; Overlapping cone MUST be revoked (`entry-kept? == #f`);
;; Disjoint cone MUST be preserved (`entry-kept? == #t`).
(def (dewc-dred-revocation-sound? (entry-cone-mask : :fixnum)
                                  (defeated-cone-mask : :fixnum)
                                  (entry-kept? : :boolean)) => :boolean
  (and (fx>= entry-cone-mask 0)
       (fx>= defeated-cone-mask 0)
       (eq? entry-kept? (dewc-dred-entry-survives? entry-cone-mask defeated-cone-mask))))

;; DReD Cone Revocation Accounting Conservation (`revoked + kept == before`, `stale == 0`).
(def (dewc-dred-cone-conservation-valid? (before-count : :fixnum)
                                         (revoked-count : :fixnum)
                                         (kept-count : :fixnum)
                                         (stale-bleed : :fixnum)) => :boolean
  (and (fx>= before-count 0)
       (fx>= revoked-count 0)
       (fx>= kept-count 0)
       (fx= stale-bleed 0)
       (fx= (fx+ revoked-count kept-count) before-count)))
