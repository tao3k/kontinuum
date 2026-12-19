;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Unified Stateful Epistemic Microkernel Co-Governance Policy,
;;; Disjoint 7-Effect Registry, Cross-Plane Conservation & ROI Aggregator
;;; (`runtime/residency/epistemic-microkernel-policy.ss`, ADR-0124 / REQ-MICRO-1..5).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`) and ZERO new
;;; C / Metal / CUDA lines (`C_METAL_CUDA_FILES_CHANGED=0`).
;;; Bridges read-only hardware capability inspection from upstream `ADR-0111`
;;; (`runtime/emmu-kv/tiered-pyramid-ring.ss`) alongside pure co-governance rules for:
;;;   - `ADR-0111` (`REQ-EMMUTPR-1`): `audit_exact` lock & `plvl >= 2` -> ring concurrency 1
;;;   - `REQ-IDWR-67`: CBF dual-model co-residency headroom barrier & Lyapunov contraction clamp
;;;   - `REQ-IDWR-68`: 16 KiB OS page-aligned `.kbp` 5D bit-plane zero-recompute upgrade
;;;   - `ADR-0120..0123`: 7 pairwise-disjoint SRFI-226 algebraic effects + 4 pressure effects

(import (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability tpr-cap-mask)
        (only-in :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
                 gdn-u32-low)
        (only-in :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
                 compute-subspace-bpat-savings)
        (only-in :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
                 compute-handoff-tax-savings)
        (only-in :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
                 +lookahead-cpu-slack-us+
                 compute-lookahead-slack-budget
                 compute-ep-barrier-overlap) :std/sync/atomic)

(export +microkernel-effect-tags+
        +pressure-policy-effect-tags+
        +microkernel-os-page-bytes-16k+
        +microkernel-pressure-degrade-lvl+
        +microkernel-default-cbf-floor-mb+
        microkernel-effects-disjoint?
        probe-tiered-pyramid-ring-caps
        verify-microkernel-wave-identity
        kbp-aligned-16k-pages
        plan-microkernel-co-governance
        verify-microkernel-conservation
        compute-microkernel-wave-roi epistemic-microkernel-policy-fault-count reset-epistemic-microkernel-policy-fault-count!)
(def *epistemic-microkernel-policy-fault-count* (make-atomic-fxbox 0)) (def (epistemic-microkernel-policy-fault-count) => :fixnum (atomic-fxbox-ref *epistemic-microkernel-policy-fault-count* (memory-order acquire))) (def (reset-epistemic-microkernel-policy-fault-count!) => :void (atomic-fxbox-set! *epistemic-microkernel-policy-fault-count* 0 (memory-order release)) (void)) (def (%epistemic-microkernel-policy-record-fault-zero! _e) => :fixnum (atomic-fxbox-fetch-add! *epistemic-microkernel-policy-fault-count* 1 (memory-order relaxed)) 0)

(def +microkernel-effect-tags+
  '(emmu/mount-cartridge
    emmu/lookahead-predict-experts
    emmu/lookahead-prefetch-dispatch
    emmu/trap-syscall-suspend
    emmu/graft-latent-capsule
    emmu/narrow-vocab-subspace
    emmu/fork-wavefront-branches))

(def +pressure-policy-effect-tags+
  '(emmu/select-kv-tier
    emmu/migrate-block-tiers
    emmu/select-tdp-qos
    emmu/select-zerocopy-mode))

(def +microkernel-os-page-bytes-16k+    16384)
(def +microkernel-pressure-degrade-lvl+     2)
(def +microkernel-default-cbf-floor-mb+  2048)
(def +u64-max+              #xFFFFFFFFFFFFFFFF)

(def (microkernel-effects-disjoint?)
  (let ((seen (make-hash-table-eq))
        (all  (append +microkernel-effect-tags+ +pressure-policy-effect-tags+)))
    (let lp ((xs all))
      (cond
       ((null? xs) (fx= (hash-length seen) 11))
       ((hash-key? seen (car xs)) #f)
       (else (hash-put! seen (car xs) #t) (lp (cdr xs)))))))

(def +tpr-cap-on-gpu-q2-requant+ 1)
(def +tpr-cap-pyramid-merkle+    2)
(def +tpr-cap-open-nbank-ring+   4)
(def +tpr-cap-audit-q4k-lock+    8)

;; Live read-only capability query into upstream `ADR-0111` (`kont_substrate_tpr_caps`).
;; Imports `csrc/ffi-tiered-pyramid-ring` directly to avoid sibling type-signature bug F7
;; in `runtime/emmu-kv/tiered-pyramid-ring.ss:64-65` without touching `runtime/emmu-kv/*`.
(def (probe-tiered-pyramid-ring-caps)
  (let* ((raw    (with-catch %epistemic-microkernel-policy-record-fault-zero! (lambda () (tpr-cap-mask))))
         (mask   (if (integer? raw) raw 0))
         (avail? (> mask 0)))
    (hash ("available" avail?)
          ("caps_mask" mask)
          ("on_gpu_q2_requant" (not (= (bitwise-and mask +tpr-cap-on-gpu-q2-requant+) 0)))
          ("pyramid_merkle"    (not (= (bitwise-and mask +tpr-cap-pyramid-merkle+) 0)))
          ("open_nbank_ring"   (not (= (bitwise-and mask +tpr-cap-open-nbank-ring+) 0)))
          ("audit_q4k_lock"    (not (= (bitwise-and mask +tpr-cap-audit-q4k-lock+) 0))))))

;; Full 64-bit cross-stage `(domain_tag, policy_seal)` validator (`REQ-MICRO-2`).
;; Rejects `0`, out-of-range `> u64`, empty policy, and `uint32_t` modular collisions (`403`).
(def (verify-microkernel-wave-identity exp-domain act-domain exp-policy act-policy)
  (cond
   ((not (and (integer? exp-domain) (> exp-domain 0) (<= exp-domain +u64-max+)
              (integer? act-domain) (> act-domain 0) (<= act-domain +u64-max+)
              (string? exp-policy) (fx> (string-length exp-policy) 0)
              (string? act-policy) (fx> (string-length act-policy) 0)))
    (values #f 403 "invalid-or-zero-wave-identity"))
   ((not (= exp-domain act-domain))
    (if (= (gdn-u32-low exp-domain) (gdn-u32-low act-domain))
      (values #f 403 "domain-tag-u32-collision-rejected")
      (values #f 403 "domain-tag-mismatch")))
   ((not (equal? exp-policy act-policy))
    (values #f 403 "policy-seal-mismatch"))
   (else
    (values #t 200 "ok"))))

;; Exact ceiling page count for 16 KiB OS page-aligned `.kbp` 5D bit-plane files (`REQ-IDWR-68`).
(def (kbp-aligned-16k-pages (bytes : :integer))
  (if (<= bytes 0)
    0
    (quotient (+ bytes (- +microkernel-os-page-bytes-16k+ 1))
              +microkernel-os-page-bytes-16k+)))

;; Joint Zero-C Upstream Hardware Co-Governance Planner (`REQ-MICRO-4`).
;; Directly matches Lean 4 theorems `audit_exact_locks_full_q4k`,
;; `elevated_pressure_degrades_ring_to_one`, `elevated_pressure_blocks_spec_warmup`,
;; `cbf_breach_blocks_spec_warmup`, `cbf_breach_selects_kbp_when_not_audit`, and
;; `lyapunov_divergence_clamps_wavefront_to_one`.
(def (plan-microkernel-co-governance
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
       tpr-caps: (tpr-caps #f))
  (cond
   ((or (not (integer? plvl)) (< plvl 0) (> plvl 3)
        (not (integer? req-banks)) (< req-banks 1) (> req-banks 4)
        (not (integer? cbf-mb)) (< cbf-mb 0)
        (not (integer? cbf-floor)) (< cbf-floor 0)
        (not (integer? req-w)) (< req-w 1) (> req-w 16)
        (not (integer? kbp-bytes)) (< kbp-bytes 0)
        (not (integer? req-spec-us)) (< req-spec-us 0)
        (not (integer? slack-us)) (< slack-us 0))
    (values #f 400 "invalid-co-governance-params"))
   (else
    (let* ((live-tpr   (or tpr-caps (probe-tiered-pyramid-ring-caps)))
           (press-hi?  (>= plvl +microkernel-pressure-degrade-lvl+))
           (cbf-low?   (< cbf-mb cbf-floor))
           (slack-ok?  (<= req-spec-us slack-us))
           (eff-banks  (if press-hi? 1 req-banks))
           (eff-w      (if lyap-ok? req-w 1))
           (prec-mode  (cond
                        (audit-exact?         "full-q4k-flat")
                        ((and cbf-low? kbp?)  "kbp-plane0-stream")
                        (else                 "tiered-q4k-q2")))
           (spec-ok?   (and (not press-hi?) (not cbf-low?) lyap-ok? slack-ok?))
           (kbp-pages  (kbp-aligned-16k-pages kbp-bytes))
           (kbp-cover  (* kbp-pages +microkernel-os-page-bytes-16k+))
           (reasons    (let ((r '()))
                         (when audit-exact?   (set! r (cons "audit-exact-q4k-lock" r)))
                         (when press-hi?      (set! r (cons "pressure-plvl-ge-2-degrade" r)))
                         (when cbf-low?       (set! r (cons "cbf-dual-model-breathe" r)))
                         (when (not lyap-ok?) (set! r (cons "lyapunov-divergence-clamp" r)))
                         (when (not slack-ok?)(set! r (cons "cpu-slack-budget-exceeded" r)))
                         (reverse r))))
      (values #t 200
              (hash ("precision_mode" prec-mode)
                    ("audit_exact" (if audit-exact? #t #f))
                    ("pressure_level" plvl)
                    ("effective_ring_banks" eff-banks)
                    ("effective_wavefront_width" eff-w)
                    ("spec_lookahead_admitted" spec-ok?)
                    ("cbf_headroom_mb" cbf-mb)
                    ("cbf_floor_mb" cbf-floor)
                    ("cbf_breathe_active" cbf-low?)
                    ("lyapunov_contracting" (if lyap-ok? #t #f))
                    ("kbp_available" (if kbp? #t #f))
                    ("kbp_os_page_bytes" +microkernel-os-page-bytes-16k+)
                    ("kbp_plane_pages" kbp-pages)
                    ("kbp_covered_bytes" kbp-cover)
                    ("kbp_zero_recompute_upgrade_eligible" (and kbp? (not audit-exact?)))
                    ("req_spec_us" req-spec-us)
                    ("cpu_slack_us" slack-us)
                    ("slack_headroom_us" (max 0 (- slack-us req-spec-us)))
                    ("throttle_reasons" reasons)
                    ("adr0111_tpr_caps" live-tpr)))))))

;; Joint cross-plane accounting conservation verifier (`REQ-MICRO-2 & REQ-MICRO-5`).
(def (verify-microkernel-conservation (waves-total : :integer)
                                      (waves-committed : :integer)
                                      (waves-aborted : :integer)
                                      lookahead-tel
                                      trap-tel
                                      (wf-forked : :integer)
                                      (wf-disposed : :integer))
  (let* ((w-ok?  (= (+ waves-committed waves-aborted) waves-total))
         (la-ok? (and (hash-table? lookahead-tel)
                      (eq? (hash-get lookahead-tel "conservation_ok") #t)))
         (tr-iss (if (hash-table? trap-tel) (or (hash-get trap-tel "issued") 0) 0))
         (tr-act (if (hash-table? trap-tel) (or (hash-get trap-tel "active") 0) 0))
         (tr-res (if (hash-table? trap-tel) (or (hash-get trap-tel "resumed") 0) 0))
         (tr-abt (if (hash-table? trap-tel) (or (hash-get trap-tel "aborted") 0) 0))
         (tr-exp (if (hash-table? trap-tel) (or (hash-get trap-tel "expired") 0) 0))
         (tr-lk  (if (hash-table? trap-tel) (or (hash-get trap-tel "leaked_k") 0) 0))
         (tr-ok? (and (= (+ tr-act tr-res tr-abt tr-exp) tr-iss) (= tr-lk 0)))
         (wf-ok? (= wf-disposed wf-forked)))
    (hash ("conservation_ok" (and w-ok? la-ok? tr-ok? wf-ok?))
          ("waves_ok" w-ok?)
          ("lookahead_ok" la-ok?)
          ("traps_ok" tr-ok?)
          ("wavefront_clones_ok" wf-ok?)
          ("effects_disjoint" (microkernel-effects-disjoint?)))))

;; End-to-end 5-direction ROI savings aggregator across ADR-0120..0123.
(def (compute-microkernel-wave-roi
       cart-tokens-avoided: (cart-toks 2048)
       vocab-size: (vocab-v 152064)
       active-cands: (cand-c 128)
       hidden-dim: (h-dim 2048)
       n-thoughts: (n-th 4)
       d-dst: (d-dst 3840)
       baseline-json-bytes: (json-b 4096)
       baseline-reprefill-tokens: (reprefill-t 1024)
       n-layers: (n-layers 40)
       horizon-delta: (delta 2)
       layer-compute-us: (layer-us 4459)
       ep-xfer-us: (ep-us 6400)
       probe-us: (probe-us 1800)
       warmup-us: (warmup-us 14200)
       ep-issue-us: (ep-issue-us 600))
  (let* ((subw (compute-subspace-bpat-savings vocab-v cand-c h-dim))
         (htax (compute-handoff-tax-savings n-th h-dim json-b reprefill-t d-dst n-layers))
         (ep   (compute-ep-barrier-overlap n-layers delta layer-us ep-us))
         (slk  (compute-lookahead-slack-budget probe-us warmup-us ep-issue-us))
         (lm-saved (or (hash-get subw "saved_weight_bytes")
                       (max 0 (- (hash-get subw "dense_weight_bytes")
                                 (or (hash-get subw "sparse_weight_bytes") 0)))))
         (tok-saved (+ (max 0 cart-toks) (max 0 reprefill-t)))
         (byte-saved (+ lm-saved (max 0 json-b))))
    (hash ("cartridge_tokens_avoided" (max 0 cart-toks))
          ("kltc_reprefill_tokens_avoided" (max 0 reprefill-t))
          ("total_prefill_tokens_saved" tok-saved)
          ("subspace_lmhead_bytes_saved" lm-saved)
          ("kltc_json_bytes_eliminated" (max 0 json-b))
          ("total_bytes_saved_per_step" byte-saved)
          ("ep_barrier_us_saved" (hash-get ep "saved_barrier_us"))
          ("ep_fully_folded" (hash-get ep "fully_folded"))
          ("zero_wave_stall" (hash-get slk "zero_wave_stall"))
          ("remaining_cpu_slack_us" (hash-get slk "remaining_slack_us"))
          ("details" (hash ("subspace" subw) ("handoff" htax)
                           ("ep_overlap" ep) ("slack" slk))))))
