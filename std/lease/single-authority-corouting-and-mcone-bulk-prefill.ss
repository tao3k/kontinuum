;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies `ND-9a..9e`: Single-Authority MoE Co-Routing
;;; Non-Stacking, Host-Slab Jacobi Lookahead Expert Confinement, M-Cone
;;; Multi-Lane Bulk Suffix Prefill & Zero-CPU Blit Scatter, Pool-Free Tight-MoE
;;; Tail-Verify Co-Routing, and Symmetric MAP Prior-Confirmation Style Hysteresis
;;; (`std/lease/single-authority-corouting-and-mcone-bulk-prefill.ss`).
;;;
;;; Formal Grounding:
;;;   - Pure Lean 4:
;;;     `dev/proofs/lean/InferenceContextSystem/SingleAuthorityCoroutingAndMconeBulkPrefillSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint` (`IcsRegistry` 61/61, 8 mutants):
;;;     `dev/proofs/lean/QuintProjection/IcsSingleAuthorityCoroutingAndMconeBulkPrefillSpec.lean`
;;;
;;; Strictly pure Tier-1 Std SSOT: ZERO `reasoning/*`, ZERO `runtime/*`,
;;; ZERO `models/*`, ZERO C/FFI, ZERO I/O, ZERO domain/model hardcodes.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/holographic-residency-corouting
        :tao3k/kontinuum/std/lease/belady-moe-envelope-residency
        :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
        :tao3k/kontinuum/std/lease/hotcore-invariant-prefix-and-cold-fpv
        :tao3k/kontinuum/std/lease/tight-causality-cold-convergence
        :tao3k/kontinuum/std/lease/tight-moe-zero-spill-and-title-cold-subslice)

(export
  +nd9-q16-one+
  +nd9-certified-floor-q16+
  +nd9-verify-floor-q16+
  +nd9-tight-env-threshold+
  +nd9-max-tree-nodes+
  +nd9-min-gpu-coroute-batch+
  +nd9-max-gpu-coroute-batch+
  +nd9-max-banked-gdn-lanes+
  +nd9-min-gdn-bulk-slen+
  +nd9-default-prior-weight+
  nd9-gpu-corouter-admissible?
  nd9-composed-mass-floor-q16
  nd9-arbitrated-gpu-floor-q16
  nd9-lookahead-confinement-admissible?
  nd9-mcone-tree-scatter-admissible?
  nd9-mcone-gdn-bulk-prefill-admissible?
  nd9-tight-tail-verify-pool-free-admissible?
  nd9-tight-tail-row-floor-q16
  nd9-prior-confirm-displace?
  nd9-confine-lookahead-rows-to-verify-union!
  nd9-dispatch-tight-moe-batch-prune!
  SingleAuthorityMconeNoDecodePolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd9-q16-one+             65536)
(def +nd9-certified-floor-q16+ 52428)
(def +nd9-verify-floor-q16+    63488)
(def +nd9-tight-env-threshold+ 48)
(def +nd9-max-tree-nodes+      64)
(def +nd9-min-gpu-coroute-batch+ 3)
(def +nd9-max-gpu-coroute-batch+ 16)
(def +nd9-max-banked-gdn-lanes+  8)
(def +nd9-min-gdn-bulk-slen+     4)
(def +nd9-default-prior-weight+  1)

;; ============================================================================
;; 1. `ND-9a`: Single-Authority MoE Co-Routing Non-Stacking Predicates
;; ============================================================================

;; Bit-identical to Lean 4 `nd9GpuCorouterAdmissible`.
;; GPU post-op co-router (`kont_holo_moe_coroute_b`) is admissible ONLY when no
;; host-slab co-routing driver owns `b-top-ids`/`b-top-w` and `3 <= B <= 16`.
(def (nd9-gpu-corouter-admissible? (host-slab-active? : :boolean) (B : :fixnum)) => :boolean
  (and (not host-slab-active?)
       (fx>= B +nd9-min-gpu-coroute-batch+)
       (fx<= B +nd9-max-gpu-coroute-batch+)))

;; Bit-identical to Lean 4 `nd9ComposedMassFloorQ16`.
(def (nd9-composed-mass-floor-q16 (gpu-floor-q16 : :fixnum) (host-floor-q16 : :fixnum)) => :fixnum
  (quotient (* (max 0 gpu-floor-q16) (max 0 host-floor-q16)) +nd9-q16-one+))

;; Bit-identical to Lean 4 `nd9ArbitratedGpuFloorQ16`.
(def (nd9-arbitrated-gpu-floor-q16 (host-slab-active? : :boolean) (raw-gpu-floor-q16 : :fixnum)) => :fixnum
  (if host-slab-active? +nd9-q16-one+ (fxmax 0 raw-gpu-floor-q16)))

;; ============================================================================
;; 2. `ND-9b`: Host-Slab Jacobi Lookahead Expert Confinement (`J ⊆ V`)
;; ============================================================================

;; Bit-identical to Lean 4 `nd9LookaheadConfinementAdmissible`.
(def (nd9-lookahead-confinement-admissible?
       (host-slab-active? : :boolean) (vc : :fixnum) (B : :fixnum)) => :boolean
  (and host-slab-active? (fx> vc 0) (fx< vc B)))

;; In-place zero-extra-expert confinement of non-committable lookahead rows
;; `J = [vc .. B-1]` strictly into committable verification rows `V = [0 .. vc-1]`.
;; Verification rows `b < vc` are NEVER mutated (`0-ULP` exact preservation!).
;; Returns `(values dropped-slots any-renorm?)`.
(def (nd9-confine-lookahead-rows-to-verify-union!
       (B : :fixnum)
       (K : :fixnum)
       (n-experts : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (vc : :fixnum))
  (if (or (not (nd9-lookahead-confinement-admissible? #t vc B))
          (fx<= K 0) (fx<= n-experts 0))
    (values 0 #f)
    (let ((v-mask (make-u8vector n-experts 0))
          (fb-eid -1)
          (fb-w   -1.0)
          (drops  0)
          (any-r? #f))
      ;; Scan verification cone `V = [0 .. vc)` strictly read-only.
      (do ((b 0 (fx+ b 1))) ((fx>= b vc))
        (let ((base (fx* b K)))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let* ((idx (fx+ base k))
                   (eid (u32vector-ref ids-u32 idx))
                   (w   (f32vector-ref ws-f32 idx)))
              (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
                (u8vector-set! v-mask eid 1)
                (when (and (fx= b 0) (fl> w fb-w))
                  (set! fb-w w)
                  (set! fb-eid eid)))))))
      (when (fx< fb-eid 0)
        (let scan ((e 0))
          (when (and (fx< e n-experts) (fx< fb-eid 0))
            (if (fx> (u8vector-ref v-mask e) 0)
              (set! fb-eid e)
              (scan (fx+ e 1))))))
      (if (fx< fb-eid 0)
        (values 0 #f)
        (begin
          ;; Confine every non-committable lookahead row `b in [vc .. B)` to `V`.
          (do ((b vc (fx+ b 1))) ((fx>= b B))
            (let ((base (fx* b K))
                  (orig-s 0.0)
                  (surv-s 0.0)
                  (row-dr 0))
              (do ((k 0 (fx+ k 1))) ((fx>= k K))
                (let* ((idx (fx+ base k))
                       (eid (u32vector-ref ids-u32 idx))
                       (w   (f32vector-ref ws-f32 idx)))
                  (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
                    (set! orig-s (fl+ orig-s w))
                    (if (fx> (u8vector-ref v-mask eid) 0)
                      (set! surv-s (fl+ surv-s w))
                      (set! row-dr (fx+ row-dr 1))))))
              (when (fx> row-dr 0)
                (set! drops (fx+ drops row-dr))
                (set! any-r? #t)
                (if (fl> surv-s 1e-12)
                  (let ((scale (fl/ orig-s surv-s)))
                    (do ((k 0 (fx+ k 1))) ((fx>= k K))
                      (let* ((idx (fx+ base k))
                             (eid (u32vector-ref ids-u32 idx))
                             (w   (f32vector-ref ws-f32 idx)))
                        (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
                          (if (fx> (u8vector-ref v-mask eid) 0)
                            (f32vector-set! ws-f32 idx (fl* w scale))
                            (begin
                              (u32vector-set! ids-u32 idx n-experts)
                              (f32vector-set! ws-f32 idx 0.0)))))))
                  ;; Completely disjoint lookahead row: assign `V` fallback expert on slot 0.
                  (begin
                    (u32vector-set! ids-u32 base fb-eid)
                    (f32vector-set! ws-f32 base orig-s)
                    (do ((k 1 (fx+ k 1))) ((fx>= k K))
                      (let ((idx (fx+ base k)))
                        (u32vector-set! ids-u32 idx n-experts)
                        (f32vector-set! ws-f32 idx 0.0))))))))
          (values drops any-r?))))))

;; ============================================================================
;; 3. `ND-9c`: M-Cone Multi-Lane Bulk Suffix Prefill & Blit-Scatter Gates
;; ============================================================================

;; Bit-identical to Lean 4 `nd9MconeTreeScatterAdmissible`.
(def (nd9-mcone-tree-scatter-admissible?
       (has-rec? : :boolean)
       (has-ple? : :boolean)
       (K : :fixnum)
       (N : :fixnum)
       (lcp-keep : :fixnum)
       (sum-slen : :fixnum)
       (max-slen : :fixnum)
       (S : :fixnum)
       (P0 : :fixnum)
       (min-cap : :fixnum)) => :boolean
  (and (not has-rec?) (not has-ple?)
       (fx>= K 2) (fx= N K)
       (fx>= lcp-keep 1)
       (fx<= (fx+ lcp-keep sum-slen) +nd9-max-tree-nodes+)
       (fx>= max-slen 2)
       (fx<= sum-slen S)
       (fx<= (fx+ P0 lcp-keep (fx* K S)) min-cap)))

;; Bit-identical to Lean 4 `nd9MconeGdnBulkPrefillAdmissible`.
(def (nd9-mcone-gdn-bulk-prefill-admissible?
       (has-rec? : :boolean)
       (has-ple? : :boolean)
       (banked? : :boolean)
       (K : :fixnum)
       (N : :fixnum)
       (max-slen : :fixnum)
       (S : :fixnum)
       (P : :fixnum)
       (min-cap : :fixnum)) => :boolean
  (and has-rec? (not has-ple?) banked?
       (fx>= K 2) (fx<= K +nd9-max-banked-gdn-lanes+) (fx= N K)
       (fx>= max-slen +nd9-min-gdn-bulk-slen+)
       (fx< K max-slen)
       (fx<= max-slen S)
       (fx<= (fx+ P (fx* K S)) min-cap)))

;; ============================================================================
;; 4. `ND-9d`: Pool-Free Tight-MoE Tail-Verify Co-Routing (`2 <= B <= 16`)
;; ============================================================================

;; Bit-identical to Lean 4 `nd9TightTailVerifyPoolFreeAdmissible`.
(def (nd9-tight-tail-verify-pool-free-admissible?
       (fused? : :boolean)
       (alpha-q16 : :fixnum)
       (B : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)) => :boolean
  (and (not fused?)
       (fx> alpha-q16 0)
       (fx>= B 2)
       (fx<= B +nd9-max-gpu-coroute-batch+)
       (fx> env-cap 0)
       (fx< env-cap +nd9-tight-env-threshold+)
       (fx> stage-cap 0)))

;; Bit-identical to Lean 4 `nd9TightTailRowFloorQ16`.
(def (nd9-tight-tail-row-floor-q16
       (alpha-q16 : :fixnum) (row : :fixnum) (vc : :fixnum)) => :fixnum
  (cond
    ((fx<= alpha-q16 0) +nd9-q16-one+)
    ((fx= row 0)        +nd9-q16-one+)
    ((fx< row vc)       +nd9-verify-floor-q16+)
    (else               +nd9-certified-floor-q16+)))

;; ============================================================================
;; 5. `ND-9e`: Symmetric MAP Prior-Confirmation Style Hysteresis
;; ============================================================================

;; Bit-identical to Lean 4 `nd9PriorConfirmDisplace`.
(def (nd9-prior-confirm-displace?
       (is-default-prior? : :boolean)
       (observed-count : :fixnum)
       (prior-weight : :fixnum := +nd9-default-prior-weight+)) => :boolean
  (or is-default-prior?
      (fx>= observed-count (fx+ (fxmax 0 prior-weight) 1))))

;; ============================================================================
;; 6. Unified Tier-1 Host-Slab Co-Routing Dispatcher (`ND-8a/8b` + `ND-9b/9d`)
;; ============================================================================

;; Returns `(values zero-w-skipped cold-dropped rows-pruned rows-exact any-renorm? prefill-pruned)`.
(def (nd9-dispatch-tight-moe-batch-prune!
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (B : :fixnum)
       (K : :fixnum)
       (n-experts : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (alpha-q16 : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)
       (fused? : :boolean)
       (pf? : :boolean)
       (sp-row : :fixnum)
       (sp-mask : :integer := 0)
       (verify-count : :fixnum := 0))
  (let ((conf? (nd9-lookahead-confinement-admissible? #t verify-count B)))
    (cond
      ((or fused? (nd8-tight-prefill-union-admissible? #f alpha-q16 B env-cap stage-cap))
       (nd8-dispatch-tight-moe-batch-prune!
         pool li B K n-experts ids-u32 ws-f32 alpha-q16
         live-hot-slots env-cap stage-cap fused? pf? sp-row sp-mask))
      ((nd9-tight-tail-verify-pool-free-admissible? fused? alpha-q16 B env-cap stage-cap)
       (let ((k-min (hr-default-k-min K)))
         (let-values (((zw cd rp re ren? pfp)
                       (parameterize ((current-nd5-spine-adj-window +nd7-tight-spine-adj-window+)
                                      (current-nd5-verify-exact? #f)
                                      (current-nd5-prefix-union-cap-override (nd7-tight-prefix-union-cap env-cap stage-cap)))
                         (nd5-prune-causal-fused-envelope-batch!
                           B K n-experts ids-u32 ws-f32 alpha-q16 env-cap stage-cap k-min 0 0))))
           (let-values (((jcd jren?)
                         (if conf?
                           (nd9-confine-lookahead-rows-to-verify-union!
                             B K n-experts ids-u32 ws-f32 verify-count)
                           (values 0 #f))))
             (let-values (((vcd vren? _vshed)
                           (nd8-compact-verify-tail-union!
                             B K n-experts ids-u32 ws-f32 alpha-q16 env-cap stage-cap 0 0)))
               (values zw (fx+ cd jcd vcd) rp re (or ren? jren? vren?) pfp))))))
      (else
       (let-values (((zw cd rp re ren? pfp)
                     (nd8-dispatch-tight-moe-batch-prune!
                       pool li B K n-experts ids-u32 ws-f32 alpha-q16
                       live-hot-slots env-cap stage-cap fused? pf? sp-row sp-mask)))
         (if conf?
           (let-values (((jcd jren?)
                         (nd9-confine-lookahead-rows-to-verify-union!
                           B K n-experts ids-u32 ws-f32 verify-count)))
             (values zw (fx+ cd jcd) rp re (or ren? jren?) pfp))
           (values zw cd rp re ren? pfp)))))))

;; ============================================================================
;; 7. POO Policy Object (Extending `TightMoeZeroSpillColdPolicy.`)
;; ============================================================================

(.def (SingleAuthorityMconeNoDecodePolicy. self [TightMoeZeroSpillColdPolicy.])
  policy-name:                 'single-authority-corouting-and-mcone-bulk-prefill-nd-9a-9e
  default-prior-weight:        +nd9-default-prior-weight+
  gpu-corouter-admissible?:    nd9-gpu-corouter-admissible?
  composed-mass-floor-q16:     nd9-composed-mass-floor-q16
  arbitrated-gpu-floor-q16:    nd9-arbitrated-gpu-floor-q16
  lookahead-confine-admissible?: nd9-lookahead-confinement-admissible?
  mcone-tree-scatter-admissible?: nd9-mcone-tree-scatter-admissible?
  mcone-gdn-bulk-admissible?:  nd9-mcone-gdn-bulk-prefill-admissible?
  tight-tail-pool-free-admissible?: nd9-tight-tail-verify-pool-free-admissible?
  tight-tail-row-floor-q16:    nd9-tight-tail-row-floor-q16
  prior-confirm-displace?:     nd9-prior-confirm-displace?
  confine-lookahead-rows!:     nd9-confine-lookahead-rows-to-verify-union!
  dispatch-tight-moe-prune!:   nd9-dispatch-tight-moe-batch-prune!)
