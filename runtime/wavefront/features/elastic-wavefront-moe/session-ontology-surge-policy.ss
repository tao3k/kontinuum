;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/session-ontology-surge-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Split-MoE Ontology-Surge
;;;            Single-CB Admission, Zero-Deferral LUMI Mid-Decode Eviction,
;;;            Session-Coherent Ontology Surge Lease Retention, and Wave-Union
;;;            Cold NVMe Amortization Contract.
;;;
;;; POO-composed directly on `[AdaptiveElasticResidencyPolicy.]` (extending
;;; `LumiBoundedResidencyContract.` -> `ShannonSourceChannelContractMixin.`).
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/SplitSurgeAndSessionOntologyLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/split-surge-session-ontology-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_sso_*`)
;;;
;;; Strictly pure Gerbil Scheme (`< 180 LOC`, ZERO C/FFI, ZERO hardcoded memory
;;; floors, ZERO hardcoded model names or domain keywords).

(import (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        "./adaptive-elastic-residency-policy.ss")

(export
  SessionOntologySurgePolicy.
  sso-split-surge-single-cb-admissible?
  sso-lumi-mid-decode-defer-evict?
  sso-adaptive-lease-ttl-sec
  sso-session-surge-lease-action
  sso-session-lease-pack
  sso-split-surge-expert-resident?
  sso-wave-union-cold-kib-per-tok
  resolve-live-sso-lease-ttl-sec)

(declare (block) (standard-bindings) (extended-bindings))

;; Pure Yuanxu POO Prototype refining `AdaptiveElasticResidencyPolicy.` ->
;; `LumiBoundedResidencyContract.` -> `ShannonSourceChannelContractMixin.`.
(.def (SessionOntologySurgePolicy. self [AdaptiveElasticResidencyPolicy.])
  feature-name:                    'wavefront-session-ontology-surge-residency
  implementation-name:             'split-surge-single-cb-and-session-coherent-ontology-lease
  split-surge-min-targeted-pct:    15
  split-surge-max-batch:           8
  lease-ttl-min-sec:               5
  lease-ttl-max-sec:               120
  lease-ttl-avail-scale-num:       150
  zero-lumi-decode-deferral?:      #t
  zero-redundant-same-turn-load?:  #t
  zero-zombie-pressure-contract?:  #t)

(force-object SessionOntologySurgePolicy.)

;; ── Split-MoE Ontology-Surge Checkpointed Single-CB Admission ─────────────────

(def (sso-split-surge-single-cb-admissible?
       (closed? : :boolean) (split-ind-ready? : :boolean) (t2-ready? : :boolean)
       (ind-gate-ready? : :boolean) (compact-plan-ready? : :boolean) (has-save-res? : :boolean)
       (has-recurrent? : :boolean) (gated-rec-ready? : :boolean) (gated-batch-rec-ready? : :boolean)
       (batch : :fixnum) (max-ind-b : :fixnum) (gdn-ro : :fixnum)
       (cooldown-left : :fixnum) (surge-live : :fixnum) (eff-live : :fixnum)
       (n-experts : :fixnum) (top-k : :fixnum)) => :boolean
  (and (not closed?)
       split-ind-ready?
       t2-ready?
       ind-gate-ready?
       compact-plan-ready?
       has-save-res?
       (or (not has-recurrent?) gated-rec-ready?)
       (fx>= batch 1)
       (fx<= batch (fxmin 8 max-ind-b))
       (or (fx= batch 1) (not has-recurrent?) (fx> gdn-ro 0) gated-batch-rec-ready?)
       (fx= cooldown-left 0)
       (fx> surge-live 0)
       (fx> n-experts 0)
       (fx> top-k 0)
       (fx>= eff-live top-k)
       (or (>= (* (max 0 eff-live) 100) (* (max 0 n-experts) 15))
           (and (fx>= surge-live top-k)
                (>= (max 0 eff-live) (* (max 0 top-k) 2))))))

;; ── Zero Mid-Decode Eviction Deferral on Fixed-Buffer LUMI Slabs ────────────

(def (sso-lumi-mid-decode-defer-evict?
       (has-lumi-slab? : :boolean)
       (split-t2-direct? : :boolean)
       (is-prefill? : :boolean)) => :boolean
  (if has-lumi-slab?
    #f
    (and split-t2-direct? (not is-prefill?))))

;; ── Machine-Adaptive Calm Surge Lease TTL & Session Coherence State Machine ─

(def (sso-adaptive-lease-ttl-sec
       (avail-ram-mib : :fixnum) (total-ram-mib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (if (or (fx> pressure-level 0) (fx> swapout-pps 0) (fx<= total-ram-mib 0))
    0
    (let* ((av     (max 0 avail-ram-mib))
           (tot    (max 1 total-ram-mib))
           (scaled (quotient (* av 150) tot)))
      (:- (min 120 (max 5 scaled)) :fixnum))))

;; Event kinds: 0=turn-begin, 1=turn-end, 2=quiescent-tick, 3=close-or-switch, 4=invalidate.
;; Actions:     0=NOOP, 1=RETAIN_AND_REFRESH, 2=MOUNT_FOR_CONCEPT, 3=CONTRACT_IMMEDIATE.
(def (sso-session-surge-lease-action
       (event-kind : :fixnum) (same-concept? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (idle-sec : :fixnum) (lease-ttl-sec : :fixnum)
       (surge-active? : :boolean) (has-learned-affinity? : :boolean)) => :fixnum
  (cond
    ((or (fx> pressure-level 0) (fx> swapout-pps 0))
     (if surge-active? 3 0))
    ((or (fx= event-kind 3) (fx= event-kind 4))
     (if surge-active? 3 0))
    ((fx= event-kind 2)
     (if (and surge-active? (fx> idle-sec lease-ttl-sec)) 3 0))
    ((fx= event-kind 1)
     (cond
       (surge-active? 1)
       ((and has-learned-affinity? (fx> lease-ttl-sec 0)) 2)
       (else 0)))
    ((fx= event-kind 0)
     (cond
       (surge-active? (if same-concept? 1 3))
       ((and has-learned-affinity? (fx> lease-ttl-sec 0)) 2)
       (else 0)))
    (else 0)))

(def (sso-session-lease-pack
       (event-kind : :fixnum) (same-concept? : :boolean)
       (avail-ram-mib : :fixnum) (total-ram-mib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (idle-sec : :fixnum)
       (surge-active? : :boolean) (has-learned-affinity? : :boolean)) => :fixnum
  (let* ((ttl (sso-adaptive-lease-ttl-sec avail-ram-mib total-ram-mib pressure-level swapout-pps))
         (act (sso-session-surge-lease-action
                event-kind same-concept? pressure-level swapout-pps
                idle-sec ttl surge-active? has-learned-affinity?)))
    (fx+ ttl (fx* act 256))))

;; ── Surge-Aware Residency Indicator & Wave-Union Cold Amortization ──────────

(def (sso-split-surge-expert-resident?
       (in-t1? : :boolean) (in-surge? : :boolean) (in-t2? : :boolean)) => :boolean
  (or in-t1? in-surge? in-t2?))

(def (sso-wave-union-cold-kib-per-tok
       (batch-width : :fixnum) (unique-cold-experts : :fixnum)
       (slice-kib : :fixnum) (all-resident? : :boolean)) => :integer
  (if (or all-resident? (fx<= batch-width 0))
    0
    (quotient (* (max 0 unique-cold-experts) (max 0 slice-kib)) batch-width)))

;; ── Live Host-Adaptive Lease TTL Resolver ───────────────────────────────────

(def (resolve-live-sso-lease-ttl-sec) => :fixnum
  (let* ((tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (avail (host-memory-telemetry-effective-avail-mib tel))
         (prs   (host-memory-telemetry-kernel-pressure-level tel))
         (swp   (host-memory-telemetry-swapout-pages-per-s tel)))
    (sso-adaptive-lease-ttl-sec avail tram prs swp)))
