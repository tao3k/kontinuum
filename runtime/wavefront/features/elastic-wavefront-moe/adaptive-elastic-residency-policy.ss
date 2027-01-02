;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/adaptive-elastic-residency-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Hardware-Adaptive Base Floor,
;;;            Elastic Intent Surge Band, Ontology-Memory 3-Plane Residency Action,
;;;            Prefill-Squatter-Free Continuous Hot-Reload, and Async Overlap /
;;;            Wave-Union Amortization Contract (`OEH-1..OEH-4`).
;;;
;;; POO-composed directly on `[LumiBoundedResidencyContract.]` (which extends
;;; `Std.Contracts` `ShannonSourceChannelContractMixin.` -> `RateDistortionContractMixin.`).
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/OntologyIntentElasticHotloadLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/ontology-intent-elastic-hotload-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_oeh_*`)
;;;
;;; Strictly pure Gerbil Scheme (`< 240 LOC`, ZERO C/FFI, ZERO hardcoded `4G` ceiling,
;;; ZERO hardcoded model names or domain keywords).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        "./lumi-bounded-residency-policy.ss")

(export
  AdaptiveElasticResidencyPolicy.
  (struct-out oeh-adaptive-envelope-plan)
  current-oeh-elastic-surge-enabled?
  current-oeh-intent-demand-bps
  oeh-ceil-mib-from-kib
  oeh-base-floor-mib
  oeh-t2-slots
  oeh-base-t1-cap
  oeh-adaptive-envelope
  oeh-adaptive-envelope-pack
  oeh-ontology-residency-action
  oeh-continuous-hotreload-decision
  oeh-effective-wave-latency-us
  oeh-cold-nvme-kib-per-token
  oeh-overlap-amortization-pack
  resolve-live-oeh-adaptive-envelope)

(declare (block) (standard-bindings) (extended-bindings))

;; Runtime parameters controlling elastic intent surge without any hardcoded RAM ceiling:
;;   - `current-oeh-elastic-surge-enabled?`: `#t` by default (can be disabled via `KONTINUUM_OEH_SURGE=0`)
;;   - `current-oeh-intent-demand-bps`: `0..10000` active reasoning intent surge demand (`0` = quiescent floor)
(def current-oeh-elastic-surge-enabled? (make-parameter #t))
(def current-oeh-intent-demand-bps (make-parameter 0))

;; Pure Yuanxu POO Prototype refining `LumiBoundedResidencyContract.` -> `ShannonSourceChannelContractMixin.`.
(.def (AdaptiveElasticResidencyPolicy. self [LumiBoundedResidencyContract.])
  feature-name:                   'wavefront-adaptive-elastic-hotload-residency
  implementation-name:            'machine-adaptive-base-floor-and-ontology-intent-elastic-surge
  hw-safe-ram-pct:                65
  quiescent-base-floor-ram-pct:   11
  avail-surge-share-pct:          35
  tier2-ring-budget-kib:          131072
  tier2-ring-max-slots:           64
  ontology-min-preload-q16:       4096
  zero-hardcoded-ram-floor?:      #t
  instant-pressure-contraction?:  #t
  zero-nvme-t2-blit-promotion?:   #t)

(force-object AdaptiveElasticResidencyPolicy.)

(defstruct oeh-adaptive-envelope-plan
  ((base-floor-mib  : :fixnum)
   (surge-extra-mib : :fixnum)
   (base-t1-cap     : :fixnum)
   (surge-t1-cap    : :fixnum)
   (t2-slots        : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#oeh-adaptive-envelope-plan)

;; ── OEH-1: Hardware-Adaptive Base Floor & Elastic Intent Surge Conservation ─

(def (oeh-ceil-mib-from-kib (kib : :integer)) => :fixnum
  (let ((k (if (> kib 0) kib 0)))
    (:- (quotient (+ k 1023) 1024) :fixnum)))

(def (oeh-base-floor-mib
       (total-ram-mib : :fixnum) (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-experts : :fixnum) (top-k : :fixnum) (slice-kib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (let* ((tram      (max 0 total-ram-mib))
         (dm        (max 0 dense-mib))
         (km        (max 0 kv-base-mib))
         (ne        (max 0 n-experts))
         (tk        (max 0 top-k))
         (sk        (max 0 slice-kib))
         (hw-safe   (quotient (* tram 65) 100))
         (min-stage (min ne (max 1 tk)))
         (min-viab  (+ dm km (oeh-ceil-mib-from-kib (* min-stage sk))))
         (raw-fl    (quotient (* tram 11) 100))
         (calm-fl   (min hw-safe (max min-viab raw-fl))))
    (:- (if (or (fx>= pressure-level 2) (fx> swapout-pps 0))
          (min calm-fl (quotient (* hw-safe 60) 100))
          calm-fl)
        :fixnum)))

(def (oeh-t2-slots
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-experts : :fixnum) (top-k : :fixnum) (slice-kib : :fixnum)
       (base-floor : :fixnum)) => :fixnum
  (let* ((dm        (max 0 dense-mib))
         (km        (max 0 kv-base-mib))
         (ne        (max 0 n-experts))
         (tk        (max 0 top-k))
         (sk        (max 0 slice-kib))
         (bf        (max 0 base-floor))
         (min-stage (min ne (max 1 tk)))
         (want-st   (if (= sk 0) 0
                      (min ne (max min-stage (min 64 (quotient 131072 sk)))))))
    (:- (if (<= (+ dm km (oeh-ceil-mib-from-kib (* want-st sk))) bf)
          want-st
          min-stage)
        :fixnum)))

(def (oeh-base-t1-cap
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (slice-kib : :fixnum)
       (base-floor : :fixnum) (t2-slots : :fixnum)) => :fixnum
  (let* ((dm        (max 0 dense-mib))
         (km        (max 0 kv-base-mib))
         (nl        (max 0 n-layers))
         (ne        (max 0 n-experts))
         (sk        (max 0 slice-kib))
         (bf        (max 0 base-floor))
         (t2        (max 0 t2-slots))
         (fixed-mib (+ dm km (oeh-ceil-mib-from-kib (* t2 sk))))
         (base-rem  (if (> bf fixed-mib) (- bf fixed-mib) 0))
         (layer-kib (* nl sk)))
    (:- (if (= layer-kib 0)
          0
          (min ne (quotient (* base-rem 1024) layer-kib)))
        :fixnum)))

(def (oeh-adaptive-envelope
       (total-ram-mib : :fixnum) (avail-mib : :fixnum)
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (slice-kib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (intent-demand-bps : :fixnum)) => oeh-adaptive-envelope-plan
  (let* ((tram      (max 0 total-ram-mib))
         (av        (max 0 avail-mib))
         (nl        (max 0 n-layers))
         (ne        (max 0 n-experts))
         (sk        (max 0 slice-kib))
         (dem       (max 0 intent-demand-bps))
         (hw-safe   (quotient (* tram 65) 100))
         (base-fl   (oeh-base-floor-mib total-ram-mib dense-mib kv-base-mib n-experts top-k slice-kib pressure-level swapout-pps))
         (t2-slots  (oeh-t2-slots dense-mib kv-base-mib n-experts top-k slice-kib base-fl))
         (base-cap  (oeh-base-t1-cap dense-mib kv-base-mib n-layers n-experts slice-kib base-fl t2-slots))
         (layer-kib (* nl sk)))
    (if (or (fx> pressure-level 0) (fx> swapout-pps 0) (= dem 0)
            (= nl 0) (= ne 0) (= sk 0) (>= base-cap ne))
      (make-oeh-adaptive-envelope-plan base-fl 0 base-cap 0 t2-slots)
      (let* ((avail-cap   (quotient (* av 35) 100))
             (hw-room     (if (> hw-safe base-fl) (- hw-safe base-fl) 0))
             (raw-surge   (min avail-cap hw-room))
             (dem-surge   (quotient (* raw-surge (min 10000 dem)) 10000))
             (rem-exp     (- ne base-cap))
             (max-need    (oeh-ceil-mib-from-kib (* nl rem-exp sk)))
             (surge-extra (min dem-surge max-need))
             (surge-cap   (min rem-exp (quotient (* surge-extra 1024) layer-kib))))
        (make-oeh-adaptive-envelope-plan
          base-fl (:- surge-extra :fixnum) base-cap (:- surge-cap :fixnum) t2-slots)))))

(def (oeh-adaptive-envelope-pack
       (total-ram-mib : :fixnum) (avail-mib : :fixnum)
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (slice-kib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (intent-demand-bps : :fixnum)) => :integer
  (let ((e (oeh-adaptive-envelope
             total-ram-mib avail-mib dense-mib kv-base-mib
             n-layers n-experts top-k slice-kib
             pressure-level swapout-pps intent-demand-bps)))
    (+ (min 65535 (oeh-adaptive-envelope-plan-base-floor-mib e))
       (* (min 65535 (oeh-adaptive-envelope-plan-surge-extra-mib e)) 65536)
       (* (min 1023 (oeh-adaptive-envelope-plan-base-t1-cap e)) 4294967296)
       (* (min 1023 (oeh-adaptive-envelope-plan-surge-t1-cap e)) 4398046511104)
       (* (min 1023 (oeh-adaptive-envelope-plan-t2-slots e)) 4503599627370496))))

;; ── OEH-2: Ontology-Memory 3-Plane Residency Action & Zero-Zombie Unload ────

(def (oeh-ontology-residency-action
       (is-base-core? : :boolean)
       (role-plane : :fixnum) (gql-hop : :fixnum)
       (dred-defeated? : :boolean) (clause-closed? : :boolean)
       (inflight-pins : :fixnum) (affinity-q16 : :fixnum) (min-preload-q16 : :fixnum)) => :fixnum
  (cond
    (is-base-core? 0)
    ((or dred-defeated? clause-closed?)
     (if (fx> inflight-pins 0) 2 1))
    ((and (fx= gql-hop 0) (fx>= affinity-q16 min-preload-q16)) 3)
    ((and (fx= gql-hop 1) (or (fx= role-plane 1) (fx= role-plane 2))
          (fx>= affinity-q16 min-preload-q16))
     4)
    (else 0)))

;; ── OEH-3: Prefill-Squatter-Free Continuous Hot-Reload & Zero-NVMe Blit ─────

(def (oeh-continuous-hotreload-decision
       (slot-pinned? : :boolean) (is-prefill? : :boolean)
       (victim-decode-touched? : :boolean) (is-ontology-predicted? : :boolean)
       (in-tier2-ring? : :boolean)
       (slot-idx : :fixnum) (base-core-cap : :fixnum)
       (slot-gpu-epoch : :fixnum) (completed-epoch : :fixnum)
       (cand-hits : :fixnum) (victim-freq : :fixnum) (hyst : :fixnum)) => :fixnum
  (cond
    ((or slot-pinned? (fx< slot-idx base-core-cap) (fx< completed-epoch slot-gpu-epoch)) 0)
    ((and is-prefill? victim-decode-touched?) 0)
    (else
     (let ((admit? (if (and (not is-prefill?) (not victim-decode-touched?))
                     (or is-ontology-predicted? (fx>= cand-hits 1))
                     (or is-ontology-predicted? (fx>= cand-hits (fx+ victim-freq hyst))))))
       (cond
         ((not admit?) 0)
         (in-tier2-ring? 2)
         (else 1))))))

;; ── OEH-4: Async Overlap & Wave-Union Amortization ──────────────────────────

(def (oeh-effective-wave-latency-us (t-gpu-us : :fixnum) (t-async-io-us : :fixnum)) => :fixnum
  (fxmax (fxmax 0 t-gpu-us) (fxmax 0 t-async-io-us)))

(def (oeh-cold-nvme-kib-per-token
       (batch-width : :fixnum) (unique-cold-experts : :fixnum) (slice-kib : :fixnum)
       (ring-hit? : :boolean)) => :integer
  (if (or ring-hit? (fx<= batch-width 0))
    0
    (quotient (* (max 0 unique-cold-experts) (max 0 slice-kib)) batch-width)))

(def (oeh-overlap-amortization-pack
       (t-gpu-us : :fixnum) (t-async-io-us : :fixnum)
       (batch-width : :fixnum) (unique-cold-experts : :fixnum) (slice-kib : :fixnum)
       (ring-hit? : :boolean)) => :integer
  (let ((eff-lat (oeh-effective-wave-latency-us t-gpu-us t-async-io-us))
        (kib-tok (oeh-cold-nvme-kib-per-token batch-width unique-cold-experts slice-kib ring-hit?)))
    (+ (min 1073741823 eff-lat)
       (* (min 1073741823 kib-tok) 1073741824))))

;; ── Live Host-Adaptive Resolver (Zero Hardcoded 4G Ceiling) ─────────────────

(def (%surge-enabled-live?) => :boolean
  (and (current-oeh-elastic-surge-enabled?)
       (let ((ev (getenv "KONTINUUM_OEH_SURGE" #f)))
         (not (and (string? ev) (or (string=? ev "0") (string=? ev "off") (string=? ev "false")))))))

(def (resolve-live-oeh-adaptive-envelope
       (dense-mib : :fixnum) (kv-base-mib : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (slice-kib : :fixnum)
       intent-demand-bps: (demand-opt : :t := #f)
       reclaimable-surge-mib: (reclaim-mib : :fixnum := 0)) => oeh-adaptive-envelope-plan
  (let* ((tel   (host-os-detailed-memory-telemetry))
         (tram  (host-memory-telemetry-total-ram-mib tel))
         (raw-a (host-memory-telemetry-effective-avail-mib tel))
         (prs   (host-memory-telemetry-kernel-pressure-level tel))
         (swp   (host-memory-telemetry-swapout-pages-per-s tel))
         (avail (if (and (fx= prs 0) (fx= swp 0) (fx> reclaim-mib 0))
                  (fxmin tram (fx+ raw-a reclaim-mib))
                  raw-a))
         (dem   (if (not (%surge-enabled-live?))
                  0
                  (let ((d (if (fixnum? demand-opt) (:- demand-opt :fixnum) (current-oeh-intent-demand-bps))))
                    (fxmax 0 (fxmin 10000 d))))))
    (oeh-adaptive-envelope
      tram avail dense-mib kv-base-mib n-layers n-experts top-k slice-kib prs swp dem)))
