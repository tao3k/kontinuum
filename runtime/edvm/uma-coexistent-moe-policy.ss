;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-policy
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; OS-Coexistent Elastic Precision MoE Contract Prototype, Lock-Free 128B `still`
;;; Telemetry, Formally Verified `OCM-1..4` Regime/Budget Guards, and Bank Tier
;;; Footprint Accounting (< 400 LOC, zero C/FFI, zero mutexes).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        :tao3k/kontinuum/std/telemetry/objects
        "./intent-moe-residency.ss")

(export
  OsCoexistentElasticMoeProto.
  default-uma-coexist-telemetry-sink
  ocm-record-telemetry!
  uma-coexistent-moe-metrics
  reset-uma-coexistent-moe-metrics!
  uma-coexist-precision-lattice-valid?
  uma-coexist-admit-lossy-precision?
  uma-coexist-regime-rank
  uma-coexist-classify-regime
  uma-coexist-foreground-floor-mib
  uma-coexist-target-budget-mib
  uma-coexist-contraction-priority
  uma-coexist-bank-resident-bytes
  uma-coexist-bank-tier-counts)

(declare (block) (standard-bindings) (extended-bindings))

(.def (OsCoexistentElasticMoeProto. self
       [IntentMoeResidencyProto. ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:              'edvm-os-coexistent-elastic-moe-governor
  implementation-name:       'shannon-four-tier-uma-coexistent-elastic-moe
  zero-ulp-exact?:           #t
  direct-io-bypass-cache?:   #t
  default-fg-reserve-mib:    4096
  mobile-fg-reserve-mib:     2048
  default-cushion-mib:       1024
  decompress-warn-ps:        200
  decompress-crit-ps:        1000
  compressor-warn-mib:       3072
  direct-io-ring-cap-bytes:  33554432
  nominal-lookahead-horizon: 3)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype OsCoexistentElasticMoeProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (eq? (.@ m direct-io-bypass-cache?) #t)
           (fx> (:- (.@ m default-fg-reserve-mib) :fixnum) 0)
           (fx> (:- (.@ m direct-io-ring-cap-bytes) :fixnum) 0)
           (fx< (:- (.@ m decompress-warn-ps) :fixnum)
                (:- (.@ m decompress-crit-ps) :fixnum))))
    (.defmethod (engine-capabilities (m (prototype OsCoexistentElasticMoeProto.)))
      (qualifier (policy-append))
      '(proactive-foreground-headroom-conservation
        zero-swapout-early-yield-governor
        four-tier-shannon-elastic-precision-demotion
        page-cache-neutral-direct-io-ring))))

(force-object OsCoexistentElasticMoeProto.)

(def +ocm-tel-slots+
  '((sync-calls . 0) (proactive-yields . 1) (pressure-contracts . 2) (critical-survivals . 3)
    (inplace-demotions . 4) (pressure-unloads . 5) (deferred-demotions . 6)
    (direct-streams . 7) (bytes-reclaimed-kib . 8)))

(def default-uma-coexist-telemetry-sink
  (make-still-telemetry-sink
    10
    '(ocm-sync-calls ocm-proactive-yields ocm-pressure-contracts ocm-critical-survivals
      ocm-inplace-demotions ocm-pressure-unloads ocm-deferred-demotions
      ocm-direct-streams ocm-bytes-reclaimed-kib ocm-reserved)))

(def (ocm-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0)
    (telemetry-sink-record-slot! default-uma-coexist-telemetry-sink slot delta))
  (void))

(def (%ocm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-uma-coexist-telemetry-sink slot))) s))

(def (uma-coexistent-moe-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%ocm-tel-ref (cdr kv)))) +ocm-tel-slots+))

(def (reset-uma-coexistent-moe-metrics!) => :void
  (telemetry-sink-reset! default-uma-coexist-telemetry-sink) (void))

(def (uma-coexist-precision-lattice-valid? (q4-bytes : :fixnum) (q2-bytes : :fixnum) (eora-bytes : :fixnum)) => :boolean
  (and (fx> q2-bytes 0) (fx> eora-bytes 0) (fx< (fx+ q2-bytes eora-bytes) q4-bytes)))

(def (uma-coexist-admit-lossy-precision? (exact-lossless? : :boolean) (grammar-constrained? : :boolean) (tier : :symbol)) => :boolean
  (if (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
    (and (not exact-lossless?) (not grammar-constrained?))
    #t))

(def (uma-coexist-regime-rank (regime : :symbol)) => :fixnum
  (cond ((eq? regime 'nominal) 0) ((eq? regime 'coexist-trim) 1)
        ((eq? regime 'pressure-contract) 2) (else 3)))

(def (uma-coexist-foreground-floor-mib (total-ram-mib : :fixnum)
                                       proto: (proto OsCoexistentElasticMoeProto.)) => :fixnum
  (let ((desktop-fl (:- (.@ proto default-fg-reserve-mib) :fixnum))
        (mobile-fl  (:- (.@ proto mobile-fg-reserve-mib) :fixnum)))
    (cond
      ((fx<= total-ram-mib 0)    desktop-fl)
      ((fx< total-ram-mib 16384) (fxmin mobile-fl (fxmax 1024 (fxquotient total-ram-mib 4))))
      (else                      (fxmax desktop-fl (fxquotient total-ram-mib 5))))))

(def (uma-coexist-classify-regime (avail-mib : :fixnum) (compressor-mib : :fixnum)
                                  (swapout-ps : :fixnum) (decompress-ps : :fixnum)
                                  (avail-burn-mib-ps : :fixnum) (kernel-pressure : :fixnum)
                                  (fg-reserve-mib : :fixnum)
                                  cushion-mib: (cushion-mib 1024) decompress-warn-ps: (dwarn 200)
                                  decompress-crit-ps: (dcrit 1000) compressor-warn-mib: (cwarn 3072)) => :symbol
  (cond
    ((or (fx>= kernel-pressure 2) (fx> swapout-ps 0) (fx<= (fx* avail-mib 2) fg-reserve-mib)) 'critical-survival)
    ((or (fx= kernel-pressure 1) (fx< avail-mib fg-reserve-mib) (fx>= decompress-ps dcrit))  'pressure-contract)
    ((or (fx> avail-burn-mib-ps 0) (fx>= decompress-ps dwarn) (fx>= compressor-mib cwarn)
         (fx< avail-mib (fx+ fg-reserve-mib cushion-mib)))                                    'coexist-trim)
    (else                                                                                     'nominal)))

(def (uma-coexist-target-budget-mib (base-core-mib : :fixnum) (cur-moe-mib : :fixnum)
                                    (max-moe-mib : :fixnum) (fg-reserve-mib : :fixnum)
                                    (avail-mib : :fixnum) (regime : :symbol)) => :fixnum
  (let* ((total-pool (fx+ (fxmax 0 avail-mib) (fxmax 0 cur-moe-mib)))
         (fg-safe    (if (fx>= total-pool fg-reserve-mib) (fx- total-pool fg-reserve-mib) 0))
         (clamped    (fxmax base-core-mib (fxmin max-moe-mib fg-safe))))
    (cond
      ((eq? regime 'nominal)           clamped)
      ((eq? regime 'coexist-trim)      (fxmax base-core-mib (fxmin clamped (fxquotient (fx* clamped 3) 4))))
      ((eq? regime 'pressure-contract) (fxmax base-core-mib (fxmin clamped (fxquotient clamped 2))))
      (else                            base-core-mib))))

(def (uma-coexist-contraction-priority (base-core-cap : :fixnum) (active-intent : :fixnum)
                                       (active-clause : :fixnum) (slot : intent-moe-slot)) => :fixnum
  (using (s slot :- intent-moe-slot)
    (cond
      ((or (fx< s.eid base-core-cap) (eq? s.tier 'base-core) (fx> s.inflight-pins 0)) 3)
      ((not (fx= s.owner-intent active-intent)) 0)
      ((and (fx> active-clause 0) (fx= s.owner-clause active-clause)) 2)
      (else 1))))

(def (uma-coexist-bank-resident-bytes (bank : intent-moe-bank)) => :integer
  (using (b bank :- intent-moe-bank)
    (let llp ((l 0) (total 0))
      (if (fx>= l b.n-layers) total
        (let ((svec (vector-ref b.layers l)))
          (let elp ((e 0) (acc total))
            (if (fx>= e b.n-experts) (llp (fx+ l 1) acc)
              (elp (fx+ e 1) (+ acc (intent-moe-tier-bytes bank (intent-moe-slot-tier (vector-ref svec e))))))))))))

(def (uma-coexist-bank-tier-counts (bank : intent-moe-bank)) => :list
  (using (b bank :- intent-moe-bank)
    (let ((n-core 0) (n-q4 0) (n-q2e 0) (n-q2w 0) (n-cold 0))
      (let llp ((l 0))
        (when (fx< l b.n-layers)
          (let ((svec (vector-ref b.layers l)))
            (let elp ((e 0))
              (when (fx< e b.n-experts)
                (let ((t (intent-moe-slot-tier (vector-ref svec e))))
                  (cond ((eq? t 'base-core)    (set! n-core (fx+ n-core 1)))
                        ((eq? t 'hot-resident) (set! n-q4   (fx+ n-q4 1)))
                        ((eq? t 'q2-eora)      (set! n-q2e  (fx+ n-q2e 1)))
                        ((eq? t 'q2-warm)      (set! n-q2w  (fx+ n-q2w 1)))
                        (else                  (set! n-cold (fx+ n-cold 1)))))
                (elp (fx+ e 1)))))
          (llp (fx+ l 1))))
      (list (cons 'base-core n-core) (cons 'hot-resident n-q4)
            (cons 'q2-eora n-q2e) (cons 'q2-warm n-q2w) (cons 'cold-unloaded n-cold)))))
