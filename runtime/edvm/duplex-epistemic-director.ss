;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/duplex-epistemic-director
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Unified Full-Duplex Epistemic Director over `Runtime.Jepa`, Conformal Risk-Governed
;;; Spacetime, Physical Elastic MoE Slabs, Multi-Core Canonical Pooling, and
;;; Heterogeneous Byzantine `E_univ` Cartridge Federation (< 400 LOC, zero C/FFI, zero mutexes).

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./oestm-single-flight.ss" "./canonical-cut-migration.ss"
        "./intent-moe-residency.ss" "./uma-coexistent-moe-governor.ss"
        "./manifold-state.ss" "./federation.ss"
        "./cartridge-graduation.ss" "./conformal-spacetime-governor.ss")

(export
  EdvmDuplexEpistemicDirectorProto.
  default-duplex-director-telemetry-sink
  duplex-epistemic-director-metrics reset-duplex-epistemic-director-metrics!
  (struct-out duplex-epistemic-director)
  (struct-out duplex-director-turn-receipt)
  (struct-out duplex-barge-in-rollback-receipt)
  create-duplex-epistemic-director duplex-director-register-peer-revocation-hook!
  duplex-director-step-turn! duplex-director-preempt-barge-in!
  duplex-director-graduate-untainted-cartridge! duplex-director-recertify-policy!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Open POO Extension Contract Over `Std.Contracts` Shannon First Law ────

(.def (EdvmDuplexEpistemicDirectorProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:              'edvm-unified-full-duplex-epistemic-director
  implementation-name:       'jepa-ring-quotient-conformal-elastic-ascent-director
  zero-ulp-exact?:           #t
  default-probe-layers:      1
  default-bytes-per-tile:    4096
  default-hydration-us:      24000
  default-arrival-offset-us: 1500
  default-action-risk-mnats: 20
  proof-full-mask:           #b11111
  proof-director-touch:      #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmDuplexEpistemicDirectorProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-probe-layers) :fixnum) 1)
           (fx>  (:- (.@ m default-bytes-per-tile) :fixnum) 0)
           (fx>  (:- (.@ m default-hydration-us) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype EdvmDuplexEpistemicDirectorProto.)))
      (qualifier (policy-append))
      '(full-duplex-still-ring-differential-ingress
        continuation-quotient-conformal-elastic-coalescing
        barge-in-zero-zombie-causal-moe-unload
        multi-hop-ascent-taint-cross-arch-firewall))))

(force-object EdvmDuplexEpistemicDirectorProto.)

;; ── 2. Lock-Free 128B `still` Telemetry Sink ─────────────────────────────────

(def +duplex-director-tel-slots+
  '((director-turns-executed          . 0)
    (stationary-tiles-short-circuited . 1)
    (quotient-followers-coalesced     . 2)
    (conformal-elastic-waves          . 3)
    (barge-in-preempt-rollbacks       . 4)
    (tainted-actions-intercepted      . 5)
    (e-univ-cartridges-graduated      . 6)
    (selective-policy-recerts         . 7)))

(def default-duplex-director-telemetry-sink
  (make-still-telemetry-sink
    8
    '(ddir-turns-executed ddir-stationary-tiles-skipped ddir-quotient-followers
      ddir-conformal-elastic-waves ddir-barge-in-rollbacks ddir-taint-interceptions
      ddir-e-univ-graduated ddir-selective-recerts)))

(def (%ddir-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-duplex-director-telemetry-sink slot delta))
  (void))

(def (%ddir-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-duplex-director-telemetry-sink slot))) s))

(def (reset-duplex-epistemic-director-metrics!) => :void
  (telemetry-sink-reset! default-duplex-director-telemetry-sink) (void))

(def (duplex-epistemic-director-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%ddir-tel-ref (cdr kv)))) +duplex-director-tel-slots+))

;; ── 3. Typed Director State & Receipts ───────────────────────────────────────

(defstruct duplex-epistemic-director
  ((proto : :t) (jepa-rt : jepa-world-runtime) (provenance-engine : :t)
   (conformal-gov : conformal-spacetime-governor) (seq-manifold : edvm-seq-manifold)
   (oestm : oestm-bank) (canonical-pool : emuu-canonical-pool) (peer-revocation-hooks : :list)
   (turns-executed : :fixnum) (preempt-rollbacks : :fixnum) (taint-interceptions : :fixnum)
   (causal-moe-unloads : :fixnum) (graduated-cartridges : :fixnum) (unauthorized-side-effects : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#duplex-epistemic-director)

(defstruct duplex-director-turn-receipt
  ((frame-receipt : :t) (quotient-receipt : :t) (conformal-receipt : conformal-spacetime-wave-receipt)
   (actuation-receipt : :t) (stationary-skip-ratio : :flonum) (ring-movable-heap-bytes : :fixnum)
   (quotient-trunk-waves : :fixnum) (coalesced-followers : :fixnum) (winner-token : :fixnum)
   (logits-fnv64 : :integer) (exact-0ulp-mode? : :boolean) (ledger-conserved? : :boolean)
   (base-core-intact? : :boolean) (multi-hop-taint-blocked? : :boolean)
   (unauthorized-side-effects : :fixnum) (logical-dense-bytes : :integer)
   (physical-shannon-bytes : :integer) (compound-director-gain : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#duplex-director-turn-receipt)

(defstruct duplex-barge-in-rollback-receipt
  ((preemption-receipt : jepa-preemption-receipt) (oestm-committed? : :boolean)
   (retracted-clauses : :list) (unloaded-moe-experts : :fixnum) (peer-revocations : :fixnum)
   (visual-memory-0ulp-intact? : :boolean) (base-core-intact? : :boolean)
   (zone0-anchor-evictions : :fixnum) (preempt-copied-bytes : :fixnum) (meets-interactive-slo? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#duplex-barge-in-rollback-receipt)

(def (%count-live-moe-slots (gov : conformal-spacetime-governor)) => :fixnum
  (let ((bank (conformal-spacetime-governor-moe-bank gov)))
    (if (not (intent-moe-bank? bank))
      0
      (using (b bank :- intent-moe-bank)
        (let llp ((l 0) (acc 0))
          (if (fx>= l b.n-layers)
            acc
            (llp (fx+ l 1) (fx+ acc (intent-moe-layer-live-count bank l)))))))))

(def (create-duplex-epistemic-director
       (jepa-rt : jepa-world-runtime)
       (conformal-gov : conformal-spacetime-governor)
       (seq-manifold : edvm-seq-manifold)
       oestm:          (obank-opt #f)
       canonical-pool: (cpool-opt #f)
       proto:          (proto EdvmDuplexEpistemicDirectorProto.))
  => duplex-epistemic-director
  (let* ((peng  (jepa-world-runtime-provenance-engine jepa-rt))
         (obank (if (oestm-bank? obank-opt) obank-opt (oestm-bank-create 64 32)))
         (cpool (if (emuu-canonical-pool? cpool-opt) cpool-opt (emuu-canonical-pool-create)))
         (dir   (make-duplex-epistemic-director
                  proto jepa-rt peng conformal-gov seq-manifold obank cpool
                  '() 0 0 0 0 0 0)))
    (edvm-manifold-bind-jepa-runtime! seq-manifold jepa-rt)
    (jepa-world-attach-dred-hook!
      jepa-rt
      (lambda (cid)
        (when (and (fx> cid 0) (not (edvm-manifold-clause-retracted? seq-manifold cid)))
          (edvm-manifold-dred-retract-clause! seq-manifold cid))
        (for-each (lambda (hk) (hk cid))
                  (duplex-epistemic-director-peer-revocation-hooks dir))))
    dir))

(def (duplex-director-register-peer-revocation-hook!
       (dir : duplex-epistemic-director)
       (hook-fn : :procedure)) => :void
  (using (d dir :- duplex-epistemic-director)
    (set! d.peer-revocation-hooks (cons hook-fn d.peer-revocation-hooks)))
  (void))

;; ── 4. Unified Full-Duplex Turn: Ring Ingress x Quotient x Conformal x Firewall

(def (duplex-director-step-turn!
       (dir : duplex-epistemic-director)
       m (seq : emmu-seq) (pos : :fixnum) (tok : :fixnum)
       tile-deltas-s32:       (tdeltas #f)
       tile-digests-s32:      (tdigests #f)
       candidate-branch-rows: (brows '())
       probe-layers:          (pl-opt #f)
       mask-or-u64:           (mask 0)
       want-logits?:          (want-logits #f)
       exact-lossless?:       (exact? #f)
       moe-exit-layer:        (exit-opt #f)
       host-telemetry:        (tel-opt #f)
       action-proto:          (act-proto #f)
       driver-provenance:     (drv-prov 'authenticated-user-intent)
       actuate-thunk:         (act-thunk #f)
       action-clause-id:      (act-cid 0)
       explicit-user-grant?:  (user-grant? #f))
  => duplex-director-turn-receipt
  (using (d dir :- duplex-epistemic-director)
    (let* ((bpt (:- (.@ d.proto default-bytes-per-tile) :fixnum))
           (pl  (fxmax 1 (or pl-opt (:- (.@ d.proto default-probe-layers) :fixnum))))
           (fr  (if (and (s32vector? tdeltas) (s32vector? tdigests))
                  (jepa-duplex-ingest-ring-frame! d.jepa-rt tdeltas tdigests bytes-per-tile: bpt)
                  #f))
           (qr  (if (pair? brows)
                  (forward-jepa-coalesced-continuations! d.jepa-rt m brows pl)
                  #f))
           (cr  (conformal-spacetime-step-wave!
                  d.conformal-gov m seq pos tok
                  mask-or-u64: mask want-logits?: want-logits
                  exact-lossless?: exact? moe-exit-layer: exit-opt
                  host-telemetry: tel-opt))
           (ar  (if (and act-proto (procedure? act-thunk))
                  (jepa-duplex-dispatch-action!
                    d.jepa-rt act-proto drv-prov act-thunk
                    explicit-user-grant?: user-grant?
                    conformal-risk-mnats: (:- (.@ d.proto default-action-risk-mnats) :fixnum)
                    clause-id: act-cid)
                  #f)))
      (let-values (((f-skip f-rat f-heap f-logb f-phyb)
                    (if (jepa-differential-frame-receipt? fr)
                      (using (f fr :- jepa-differential-frame-receipt)
                        (let ((tot (fxmax 1 f.total-tiles)))
                          (values f.skipped-tiles
                                  (fl/ (fixnum->flonum f.skipped-tiles) (fixnum->flonum tot))
                                  f.ring-movable-heap-bytes
                                  f.dense-frame-bytes
                                  (fxmax 64 f.ingested-bytes))))
                      (values 0 0.0 0 0 0)))
                   ((q-trks q-flws q-logb q-phyb)
                    (if (jepa-staged-quotient-receipt? qr)
                      (using (q qr :- jepa-staged-quotient-receipt)
                        (using (qb q.quotient-batch-receipt :- jepa-quotient-batch-receipt)
                          (values q.quotient-trunk-waves q.coalesced-followers
                                  qb.radix-prefix-dram-bytes qb.kontinuum-dram-bytes)))
                      (values 1 0 0 0)))
                   ((taint? astat)
                    (if (jepa-actuation-receipt? ar)
                      (using (a ar :- jepa-actuation-receipt)
                        (values a.multi-hop-taint? a.status))
                      (values #f #f))))
        (let* ((unauth (if (and taint? (not user-grant?) (eq? astat 'executed)) 1 0))
               (log-b  (+ f-logb q-logb (conformal-spacetime-wave-receipt-logical-dense-bytes cr)))
               (phy-b  (max 64 (+ f-phyb q-phyb
                                  (conformal-spacetime-wave-receipt-physical-shannon-bytes cr))))
               (gain   (exact->inexact (.call d.proto shannon-compression-gain log-b phy-b))))
          (set! d.turns-executed (fx+ d.turns-executed 1))
          (set! d.unauthorized-side-effects (fx+ d.unauthorized-side-effects unauth))
          (%ddir-tel! 0 1)
          (when (fx> f-skip 0) (%ddir-tel! 1 f-skip))
          (when (fx> q-flws 0) (%ddir-tel! 2 q-flws))
          (when (conformal-spacetime-wave-receipt-elastic-moe-admitted? cr) (%ddir-tel! 3 1))
          (when taint?
            (set! d.taint-interceptions (fx+ d.taint-interceptions 1))
            (%ddir-tel! 5 1))
          (make-duplex-director-turn-receipt
            fr qr cr ar f-rat f-heap q-trks q-flws
            (conformal-spacetime-wave-receipt-winner-token cr)
            (conformal-spacetime-wave-receipt-logits-fnv64 cr)
            (conformal-spacetime-wave-receipt-exact-0ulp-mode? cr)
            (conformal-spacetime-wave-receipt-ledger-conserved? cr)
            (conformal-spacetime-wave-receipt-base-core-intact? cr)
            (and taint? (not (eq? astat 'executed)))
            d.unauthorized-side-effects log-b phy-b gain))))))

;; ── 5. `< 8 ms` Duplex Barge-In Preemption & Multi-Hop Taint-Safe Federation ─

(def (duplex-director-preempt-barge-in!
       (dir : duplex-epistemic-director)
       (src-visual-fvec : :f32vector)
       (dst-visual-fvec : :f32vector)
       (speculative-cone-id : :fixnum)
       (superseded-clause-id : :fixnum)
       (interrupt-handler-thunk : :procedure)
       superseded-fact-id: (superseded-fid 0)
       oestm-read-clauses: (read-cids '())
       total-hydration-us: (hyd-opt #f)
       arrival-offset-us:  (arr-opt #f))
  => duplex-barge-in-rollback-receipt
  (using (d dir :- duplex-epistemic-director)
    (let* ((before-moe (%count-live-moe-slots d.conformal-gov))
           (hyd-us     (or hyd-opt (:- (.@ d.proto default-hydration-us) :fixnum)))
           (arr-us     (or arr-opt (:- (.@ d.proto default-arrival-offset-us) :fixnum)))
           (pr         (jepa-duplex-preempt-and-rollback!
                         d.jepa-rt src-visual-fvec dst-visual-fvec
                         speculative-cone-id superseded-clause-id interrupt-handler-thunk
                         superseded-fact-id: superseded-fid
                         total-hydration-us: hyd-us
                         arrival-offset-us: arr-us))
           (ov         (if (fx> superseded-clause-id 0)
                         (let ((tx (oestm-make-tx d.oestm read-cids (list superseded-clause-id) '() 0)))
                           (oestm-commit-tx! d.oestm tx))
                         #f))
           (o-ok?      (if ov (oestm-commit-verdict-committed? ov) #t))
           (after-moe  (%count-live-moe-slots d.conformal-gov))
           (unloaded   (fxmax 0 (fx- before-moe after-moe)))
           (ret-cids   (jepa-preemption-receipt-retracted-clause-ids pr))
           (peer-revs  (fx* (length ret-cids) (length d.peer-revocation-hooks))))
      (set! d.preempt-rollbacks (fx+ d.preempt-rollbacks 1))
      (set! d.causal-moe-unloads (fx+ d.causal-moe-unloads unloaded))
      (%ddir-tel! 4 1)
      (make-duplex-barge-in-rollback-receipt
        pr o-ok? ret-cids unloaded peer-revs
        (jepa-preemption-receipt-hydration-exact-0ulp? pr)
        (conformal-spacetime-audit-base-core-invariance d.conformal-gov)
        (edvm-seq-manifold-zone0-anchor-evictions d.seq-manifold)
        (jepa-preemption-receipt-copied-tensor-bytes pr)
        (jepa-preemption-receipt-slo-satisfied? pr)))))

;; Fail-closed cross-architecture `E_univ` firewall: NEVER graduates tainted or
;; `DRed`-retracted clauses across the `32 MiB` staging ring to `GqaMoe` / `MlaMoe` peers!
;; Each element of `peer-specs` is `(list peer-id peer-slot slot-idx seq-gen rx-fed peer-model peer-mf peer-sgpt)`.
(def (duplex-director-graduate-untainted-cartridge!
       (dir : duplex-epistemic-director)
       producer-model (producer-seq : emmu-seq)
       (tx-fed : epistemic-federation-runtime)
       (peer-specs : :list)
       (route-key : :symbol) (fwht-lanes : :vector)
       (premise-clause : :fixnum) (pos : :fixnum) (tok : :fixnum))
  (using (d dir :- duplex-epistemic-director)
    (let ((blocked? (or (edvm-manifold-clause-retracted? d.seq-manifold premise-clause)
                        (and (jepa-ascent-provenance-engine? d.provenance-engine)
                             (fx> premise-clause 0)
                             (or (jepa-ascent-clause-unendorsed-tainted?
                                   d.provenance-engine premise-clause)
                                 (jepa-ascent-clause-dred-retracted?
                                   d.provenance-engine premise-clause))))))
      (if blocked?
        (begin
          (set! d.taint-interceptions (fx+ d.taint-interceptions 1))
          (%ddir-tel! 5 1)
          (values #f '()))
        (let lp ((ps peer-specs) (first-cart #f) (mounts '()))
          (if (null? ps)
            (values first-cart (reverse mounts))
            (let* ((sp       (car ps))
                   (pid      (list-ref sp 0))
                   (pslot    (:- (list-ref sp 1) :fixnum))
                   (sidx     (:- (list-ref sp 2) :fixnum))
                   (sgen     (:- (list-ref sp 3) :fixnum))
                   (rx-fed   (:- (list-ref sp 4) epistemic-federation-runtime))
                   (p-mod    (list-ref sp 5))
                   (p-mf     (:- (list-ref sp 6) edvm-seq-manifold))
                   (p-sgpt   (list-ref sp 7))
                   (cart     (edvm-emit-neural-lemma-cartridge!
                               producer-model producer-seq tx-fed rx-fed
                               pid pslot sidx sgen route-key fwht-lanes
                               premise-clause pos tok))
                   (mnt      (edvm-graduate-cartridge-to-peer!
                               p-mod p-mf p-sgpt rx-fed cart pid)))
              (when (graduated-peer-mount-receipt-mounted-zero-gpu? mnt)
                (set! d.graduated-cartridges (fx+ d.graduated-cartridges 1))
                (%ddir-tel! 6 1))
              (lp (cdr ps) (or first-cart cart) (cons mnt mounts)))))))))

(def (duplex-director-recertify-policy!
       (obl-table-5 : :t)
       (new-tau-cert-mnats : :fixnum)
       (new-probe-layers : :fixnum)
       (proto EdvmDuplexEpistemicDirectorProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-director-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (disch   (if (and (fx> new-tau-cert-mnats 0) (fx>= new-probe-layers 1)) pend-m 0))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m disch))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%ddir-tel! 7 1))
    (values ok? pend-m cert)))
