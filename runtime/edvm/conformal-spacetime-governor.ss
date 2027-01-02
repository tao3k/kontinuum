;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/conformal-spacetime-governor
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Conformal Risk-Governed Spacetime & Physical Elastic MoE Engine Closure:
;;;   Unifies lossy rate-distortion tiers (spine-preserving MoE sub-depth,
;;;   Adaptive-K tail pruning, physical `Q4_Hot -> Q2_EoRA -> Q2_Warm` slabs)
;;;   with zero-risk lossless Shannon operators (`0-ULP` Vocab-Quotient,
;;;   `gdnRoMode = 1` COW latent priming, `DRed`-fenced `L0` Morphism TLB)
;;;   under one conserved Conformal Risk Ledger (`admitted + remaining == tau_cert`).
;;;   Strictly `< 400 LOC`, ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?
                 shannon-conformal-risk-ledger-admit)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset vocab-bitset?)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./latent-loop-controller.ss"
        "./intent-moe-residency.ss"
        "./uma-coexistent-moe-governor.ss"
        "./physical-elastic-moe-slab.ss"
        "./two-sided-spacetime.ss")

(export
  EdvmConformalSpacetimeGovernorProto.
  (struct-out conformal-spacetime-governor)
  (struct-out conformal-spacetime-wave-receipt)
  default-conformal-spacetime-telemetry-sink
  conformal-spacetime-metrics
  reset-conformal-spacetime-metrics!
  create-conformal-spacetime-governor
  conformal-spacetime-reset-ledger!
  conformal-spacetime-ledger-conserved?
  conformal-spacetime-audit-base-core-invariance
  conformal-spacetime-admit-lossy-stage!
  conformal-spacetime-step-wave!
  conformal-spacetime-recertify-policy!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Open POO Extension Contract Over `Std.Contracts` ──────────────────────

(.def (EdvmConformalSpacetimeGovernorProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.])
  feature-name:                'edvm-conformal-spacetime-elastic-moe-governor
  implementation-name:         'shannon-conformal-risk-ledger-spacetime-moe-engine
  zero-ulp-exact?:             #t
  default-tau-cert-mnats:      105
  subdepth-stage-risk-mnats:   28
  adaptive-k-stage-risk-mnats: 22
  q2-eora-stage-risk-mnats:    18
  q2-warm-stage-risk-mnats:    34
  subdepth-entropy-cap-mbits:  950
  subdepth-margin-floor-milli: 700
  default-exit-ratio-num:      1
  default-exit-ratio-den:      2
  proof-full-mask:             #b11111
  proof-tau-cert-touch:        #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible?
                  (m (prototype EdvmConformalSpacetimeGovernorProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-tau-cert-mnats) :fixnum) 0)
           (fx>= (:- (.@ m subdepth-stage-risk-mnats) :fixnum) 0)
           (fx>= (:- (.@ m q2-eora-stage-risk-mnats) :fixnum) 0)
           (fx<= (:- (.@ m q2-eora-stage-risk-mnats) :fixnum)
                 (:- (.@ m q2-warm-stage-risk-mnats) :fixnum))))

    (.defmethod (engine-capabilities
                  (m (prototype EdvmConformalSpacetimeGovernorProto.)))
      (qualifier (policy-append))
      '(shannon-conformal-risk-conservation
        fail-closed-lossy-tier-downgrade
        zero-risk-lossless-quotient-and-latent-probe
        os-coexistent-physical-elastic-spacetime-coupling))))

(force-object EdvmConformalSpacetimeGovernorProto.)

;; ── 2. Lock-Free 128B `still` Telemetry Sink ─────────────────────────────────

(def default-conformal-spacetime-telemetry-sink
  (make-still-telemetry-sink
    8 '(csg-waves-executed csg-lossy-elastic-moe-admitted csg-lossy-subdepth-admitted
        csg-fail-closed-downgrades csg-lossless-vq-active-waves
        csg-conformal-risk-overruns csg-base-core-eviction-faults csg-selective-policy-recerts)))

(def (%csg-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-conformal-spacetime-telemetry-sink slot delta))
  (void))

(def (%csg-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-conformal-spacetime-telemetry-sink slot)))
    s))

(def (reset-conformal-spacetime-metrics!) => :void
  (telemetry-sink-reset! default-conformal-spacetime-telemetry-sink) (void))

(def (conformal-spacetime-metrics) => :list
  (list (cons 'waves-executed             (%csg-tel-ref 0))
        (cons 'lossy-elastic-moe-admitted (%csg-tel-ref 1))
        (cons 'lossy-subdepth-admitted    (%csg-tel-ref 2))
        (cons 'fail-closed-downgrades     (%csg-tel-ref 3))
        (cons 'lossless-vq-active-waves   (%csg-tel-ref 4))
        (cons 'conformal-risk-overruns    (%csg-tel-ref 5))
        (cons 'base-core-eviction-faults  (%csg-tel-ref 6))
        (cons 'selective-policy-recerts   (%csg-tel-ref 7))))

;; ── 3. Typed Governor & Wave Receipt ─────────────────────────────────────────

(defstruct conformal-spacetime-governor
  ((proto                       : :t)
   (tau-cert-mnats              : :fixnum)
   (admitted-risk-mnats         : :fixnum)
   (remaining-budget-mnats      : :fixnum)
   (subdepth-risk-mnats         : :fixnum)
   (adaptive-k-risk-mnats       : :fixnum)
   (q2-eora-risk-mnats          : :fixnum)
   (q2-warm-risk-mnats          : :fixnum)
   (subdepth-entropy-cap-mbits  : :fixnum)
   (subdepth-margin-floor-milli : :fixnum)
   (moe-bank                    : :t)
   (uma-governor                : :t)
   (slab-store                  : :t)
   (latent-controller           : :t)
   (waves-executed              : :fixnum)
   (fail-closed-downgrades      : :fixnum)
   (risk-overrun-faults         : :fixnum)
   (base-core-eviction-faults   : :fixnum))
  transparent: #t
  final: #t)

(defstruct conformal-spacetime-wave-receipt
  ((winner-token             : :fixnum)
   (logits-fnv64             : :integer)
   (logits-f32               : :t)
   (exact-0ulp-mode?         : :boolean)
   (elastic-moe-admitted?    : :boolean)
   (subdepth-admitted?       : :boolean)
   (effective-exit-layer     : :fixnum)
   (wave-risk-admitted-mnats : :fixnum)
   (total-admitted-mnats     : :fixnum)
   (remaining-budget-mnats   : :fixnum)
   (ledger-conserved?        : :boolean)
   (coexist-regime           : :symbol)
   (base-core-intact?        : :boolean)
   (logical-dense-bytes      : :fixnum)
   (physical-shannon-bytes   : :fixnum)
   (shannon-engine-gain      : :flonum))
  transparent: #t
  final: #t)

(def (%opt-fx opt fallback) => :fixnum
  (fxmax 0 (if (fixnum? opt) (:- opt :fixnum) (:- fallback :fixnum))))

(def (create-conformal-spacetime-governor
       tau-cert-mnats:        (tau-opt #f)
       subdepth-risk-mnats:   (sub-opt #f)
       adaptive-k-risk-mnats: (ak-opt #f)
       q2-eora-risk-mnats:    (eora-opt #f)
       q2-warm-risk-mnats:    (warm-opt #f)
       moe-bank:              (bank #f)
       uma-governor:          (ugov #f)
       slab-store:            (pstore #f)
       latent-controller:     (lctrl #f)
       proto:                 (proto EdvmConformalSpacetimeGovernorProto.))
  => conformal-spacetime-governor
  (let ((tau (%opt-fx tau-opt (.@ proto default-tau-cert-mnats))))
    (make-conformal-spacetime-governor
      proto tau 0 tau
      (%opt-fx sub-opt  (.@ proto subdepth-stage-risk-mnats))
      (%opt-fx ak-opt   (.@ proto adaptive-k-stage-risk-mnats))
      (%opt-fx eora-opt (.@ proto q2-eora-stage-risk-mnats))
      (%opt-fx warm-opt (.@ proto q2-warm-stage-risk-mnats))
      (:- (.@ proto subdepth-entropy-cap-mbits) :fixnum)
      (:- (.@ proto subdepth-margin-floor-milli) :fixnum)
      bank ugov pstore lctrl 0 0 0 0)))

(def (conformal-spacetime-reset-ledger! (gov : conformal-spacetime-governor)
                                        tau-cert-mnats: (new-tau #f)) => :void
  (using (g gov :- conformal-spacetime-governor)
    (let ((tau (if (and (fixnum? new-tau) (fx>= (:- new-tau :fixnum) 0))
                 (:- new-tau :fixnum) g.tau-cert-mnats)))
      (set! g.tau-cert-mnats tau)
      (set! g.admitted-risk-mnats 0)
      (set! g.remaining-budget-mnats tau)))
  (void))

(def (conformal-spacetime-ledger-conserved? (gov : conformal-spacetime-governor)) => :boolean
  (using (g gov :- conformal-spacetime-governor)
    (and (fx>= g.admitted-risk-mnats 0)
         (fx>= g.remaining-budget-mnats 0)
         (fx= (fx+ g.admitted-risk-mnats g.remaining-budget-mnats) g.tau-cert-mnats)
         (fx= g.risk-overrun-faults 0))))

(def (conformal-spacetime-audit-base-core-invariance (gov : conformal-spacetime-governor)) => :boolean
  (using (g gov :- conformal-spacetime-governor)
    (if (not (intent-moe-bank? g.moe-bank))
      #t
      (using (b g.moe-bank :- intent-moe-bank)
        (let llp ((l 0))
          (if (fx>= l b.n-layers) #t
            (let ((row (:- (vector-ref b.layers l) :vector)))
              (let elp ((e 0))
                (cond
                  ((fx>= e b.base-core-cap) (llp (fx+ l 1)))
                  ((eq? (intent-moe-slot-tier (:- (vector-ref row e) intent-moe-slot)) 'base-core)
                   (elp (fx+ e 1)))
                  (else
                   (set! g.base-core-eviction-faults (fx+ g.base-core-eviction-faults 1))
                   (%csg-tel! 6 1)
                   #f))))))))))

(def (%mask-constrained? mask-or-u64) => :boolean
  (or (vocab-bitset? mask-or-u64)
      (and (integer? mask-or-u64) (not (= mask-or-u64 0)))))

(def (%bank-lossy-stage-risk (gov : conformal-spacetime-governor) (bank : intent-moe-bank)) => :fixnum
  (using ((g gov :- conformal-spacetime-governor) (b bank :- intent-moe-bank))
    (let ((ak-risk (if (fx> b.tau-tail-bps 0) g.adaptive-k-risk-mnats 0)))
      (let llp ((l 0) (saw-warm? #f) (saw-eora? #f))
        (if (fx>= l b.n-layers)
          (fx+ ak-risk (cond (saw-warm? g.q2-warm-risk-mnats)
                             (saw-eora? g.q2-eora-risk-mnats)
                             (else 0)))
          (let ((row (:- (vector-ref b.layers l) :vector)))
            (let elp ((e b.base-core-cap) (sw saw-warm?) (se saw-eora?))
              (if (fx>= e b.n-experts)
                (llp (fx+ l 1) sw se)
                (let ((tr (intent-moe-slot-tier (:- (vector-ref row e) intent-moe-slot))))
                  (elp (fx+ e 1) (or sw (eq? tr 'q2-warm)) (or se (eq? tr 'q2-eora))))))))))))

(def (conformal-spacetime-admit-lossy-stage!
       (gov : conformal-spacetime-governor)
       (requested-risk-mnats : :fixnum)
       (exact-lossless? : :boolean)
       (grammar-constrained? : :boolean))
  => :boolean
  (using (g gov :- conformal-spacetime-governor)
    (cond
      ((or exact-lossless? grammar-constrained?)
       (set! g.fail-closed-downgrades (fx+ g.fail-closed-downgrades 1)) (%csg-tel! 3 1) #f)
      ((fx<= requested-risk-mnats 0) #t)
      ((fx< g.remaining-budget-mnats requested-risk-mnats)
       (set! g.fail-closed-downgrades (fx+ g.fail-closed-downgrades 1)) (%csg-tel! 3 1) #f)
      (else
       (let-values (((adm rem)
                     (shannon-conformal-risk-ledger-admit
                       g.tau-cert-mnats (list g.admitted-risk-mnats requested-risk-mnats))))
         (if (or (fx> adm g.tau-cert-mnats) (fx< rem 0)
                 (not (fx= (fx+ adm rem) g.tau-cert-mnats)))
           (begin (set! g.risk-overrun-faults (fx+ g.risk-overrun-faults 1)) (%csg-tel! 5 1) #f)
           (begin (set! g.admitted-risk-mnats adm) (set! g.remaining-budget-mnats rem) #t)))))))

;; ── 4. Live Conformal-Governed Spacetime + Elastic MoE Forward Wave ──────────

(def (conformal-spacetime-step-wave!
       (gov : conformal-spacetime-governor) m seq (pos : :fixnum) (tok : :fixnum)
       mask-or-u64:         (mask 0)
       want-logits?:        (want-logits #f)
       exact-lossless?:     (exact? #f)
       allow-subdepth?:     (allow-sub? #t)
       moe-exit-layer:      (exit-opt #f)
       hint-entropy-mbits:  (hint-ent 300)
       hint-margin-milli:   (hint-mrg 1400)
       host-telemetry:      (tel-opt #f)
       poll-live-host-os?:  (poll-os? #f)
       run-latent-priming?: (prime? #f))
  => conformal-spacetime-wave-receipt
  (using (g gov :- conformal-spacetime-governor)
    (let* ((nl     (model-n-layers m))
           (vsz    (model-vocab-size m))
           (hdim   (model-hidden-dim m))
           (wl?    (and want-logits (not (eqv? want-logits 0)) #t))
           (gram?  (%mask-constrained? mask))
           (bank   g.moe-bank)
           (ugov   g.uma-governor)
           (pstore g.slab-store)
           (regime (cond
                     ((and (uma-coexist-governor? ugov) (intent-moe-bank? bank)
                           (or tel-opt poll-os?))
                      (let-values (((rg _tm _rec)
                                    (uma-coexist-sync-telemetry! ugov bank telemetry: tel-opt)))
                        rg))
                     ((uma-coexist-governor? ugov)
                      (uma-coexist-governor-current-regime ugov))
                     (else 'nominal)))
           (bc-ok? (conformal-spacetime-audit-base-core-invariance gov)))
      (when (and prime? (latent-loop-controller? g.latent-controller)
                 (eq? (model-state-kind m) 'hybrid-ssm))
        (edvm-run-neural-latent-loop! m seq g.latent-controller pos tok))
      (let* ((before-adm g.admitted-risk-mnats)
             (moe-req    (if (intent-moe-bank? bank) (%bank-lossy-stage-risk gov bank) 0))
             (moe-adm?   (if (intent-moe-bank? bank)
                           (and (not (intent-moe-bank-exact-lossless? bank))
                                (conformal-spacetime-admit-lossy-stage! gov moe-req exact? gram?))
                           #f))
             (cand-exit  (if (fixnum? exit-opt) (:- exit-opt :fixnum)
                           (fxmax 1 (fxquotient
                                      (fx* nl (:- (.@ g.proto default-exit-ratio-num) :fixnum))
                                      (fxmax 1 (:- (.@ g.proto default-exit-ratio-den) :fixnum))))))
             (sub-conf?  (and allow-sub? (fx> nl 1) (fx>= cand-exit 1) (fx< cand-exit nl)
                              (fx<= hint-ent g.subdepth-entropy-cap-mbits)
                              (fx>= hint-mrg g.subdepth-margin-floor-milli)))
             (sub-adm?   (if (and allow-sub? (fx> nl 1))
                           (if (or exact? gram? (not sub-conf?))
                             (begin (set! g.fail-closed-downgrades (fx+ g.fail-closed-downgrades 1))
                                    (%csg-tel! 3 1) #f)
                             (conformal-spacetime-admit-lossy-stage!
                               gov g.subdepth-risk-mnats exact? gram?))
                           #f))
             (eff-exit   (if sub-adm? cand-exit nl))
             (vq-r0      (model-prop m 'vq-dram-bytes-read 0))
             (vq-f0      (model-prop m 'vq-full-lmhead-bytes 0))
             (orig-ex?   (and (intent-moe-bank? bank) (intent-moe-bank-exact-lossless? bank))))
        (when (and moe-adm? (fx> moe-req 0)) (%csg-tel! 1 1))
        (when sub-adm? (%csg-tel! 2 1))
        (let-values (((win logits fnv)
                      (with-cleanup
                        (lambda ()
                          (when (intent-moe-bank? bank)
                            (set! (intent-moe-bank-exact-lossless? bank) orig-ex?)))
                        (lambda ()
                          (when (intent-moe-bank? bank)
                            (set! (intent-moe-bank-exact-lossless? bank) (not moe-adm?)))
                          (forward-row-step!
                            m seq pos tok mask wl? 0 nl #f #f (and sub-adm? eff-exit))))))
          (set! g.waves-executed (fx+ g.waves-executed 1))
          (%csg-tel! 0 1)
          (let* ((dvq-f    (fx- (model-prop m 'vq-full-lmhead-bytes 0) vq-f0))
                 (dvq-r    (fx- (model-prop m 'vq-dram-bytes-read 0) vq-r0))
                 (vq-full  (if (fx> dvq-f 0) dvq-f (fx* vsz (fx* hdim 4))))
                 (vq-read  (if (fx> dvq-r 0) dvq-r vq-full))
                 (_vq-tel  (when (fx< vq-read vq-full) (%csg-tel! 4 1)))
                 (moe-dns  (if (intent-moe-bank? bank)
                             (using (b bank :- intent-moe-bank)
                               (* b.n-layers b.n-experts b.expert-bytes))
                             (fx* nl 4096)))
                 (moe-res  (cond
                             ((and moe-adm? (physical-elastic-moe-store? pstore))
                              (fxmax 64 (physical-elastic-moe-store-live-bytes pstore)))
                             ((and moe-adm? (intent-moe-bank? bank))
                              (fxmax 64 (uma-coexist-bank-resident-bytes bank)))
                             (else moe-dns)))
                 (moe-phy  (fxmax 64 (quotient (* moe-res eff-exit) (fxmax 1 nl))))
                 (log-b    (+ vq-full moe-dns))
                 (phy-b    (max 64 (+ vq-read moe-phy)))
                 (gain     (exact->inexact (.call g.proto shannon-compression-gain log-b phy-b)))
                 (w-risk   (fx- g.admitted-risk-mnats before-adm)))
            (make-conformal-spacetime-wave-receipt
              win fnv logits (and (not moe-adm?) (not sub-adm?))
              moe-adm? sub-adm? eff-exit w-risk
              g.admitted-risk-mnats g.remaining-budget-mnats
              (conformal-spacetime-ledger-conserved? gov)
              regime bc-ok? log-b phy-b gain)))))))

(def (conformal-spacetime-recertify-policy!
       (obl-table-5 : :t) (new-tau-cert-mnats : :fixnum)
       (proto EdvmConformalSpacetimeGovernorProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-tau-cert-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (disch   (if (fx> new-tau-cert-mnats 0) pend-m 0))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m disch))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%csg-tel! 7 1))
    (values ok? pend-m cert)))
