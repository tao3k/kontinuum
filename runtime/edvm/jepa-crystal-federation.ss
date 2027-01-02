;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/jepa-crystal-federation
;;; Module:    Runtime.Edvm (Direct Unidirectional Consumer of `Runtime.Jepa`)
;;;
;;; Zero-Bridge `H-JEPA` Self-Accelerating Epistemic Session & Heterogeneous
;;; Cross-Architecture (`Hybrid-SSM` -> `GQA-MoE` / `MLA-MoE`) Zero-Wave Crystal
;;; Federation (`< 400` LOC, `BRIDGE_REFS = 0`, zero C/FFI, zero OS mutexes):
;;;   1. `edvm-step-hjepa-self-accelerating-session!`: Derives hidden-dimension-free
;;;      barycentric 64-ray `E_univ` `fwht-lanes` directly from `H-JEPA` certified
;;;      waypoints (`0` manual caller digest wiring), pre-stages `H-JEPA` lookahead
;;;      clauses into `intent-moe-residency`, steps `self-accelerating-session`, and
;;;      exports a `64`-byte `Bucket-1` `jepa-universal-subgoal-capsule` on commit.
;;;   2. `edvm-federate-jepa-subgoal-crystal-to-peer!`: Adjudicates cross-silicon
;;;      capsules through `:gerbil-ascent` multi-hop provenance + Tri-Silicon
;;;      Byzantine `EpistemicFederation` envelopes:
;;;        - Honest wide margin -> seeds heterogeneous peer crystal at `0` warmup waves
;;;          (Turn-1 `'zero-wave-l0-hit`, `0` neural layers woken);
;;;        - Honest cross-silicon tie (`[-2*eps_hw, 2*eps_hw]`) -> `0` false slashes,
;;;          `1`-wave exact `0-ULP` local neural re-anchor;
;;;        - `:gerbil-ascent` tainted / `DRed` retracted -> fail-closed block (`0` mounts);
;;;        - Byzantine diff (`> margin + 2*eps_hw`) -> stake bond slashed (`0` mounts).

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        :tao3k/kontinuum/runtime/jepa/speculative-causal-contracts
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-attest-digest
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/algorithms/epistemic-federation
                 fed-firewall-state-eps-hw-milli)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism si-plasticity-bank-epoch)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table sgpt-page-table-rectification-epoch)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/hierarchical-plastic-world
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        "./sgpt-plasticity.ss" "./federation.ss" "./intent-moe-residency.ss"
        "./manifold-state.ss" "./cartridge-graduation.ss" "./conformal-spacetime-governor.ss"
        "./duplex-epistemic-director.ss" "./self-accelerating-session.ss")

(export
  EdvmJepaCrystalFederationProto.
  default-jepa-crystal-federation-telemetry-sink
  jepa-crystal-federation-metrics reset-jepa-crystal-federation-metrics!
  (struct-out hjepa-self-accelerating-turn-receipt)
  (struct-out jepa-peer-crystal-federation-receipt)
  edvm-step-hjepa-self-accelerating-session!
  edvm-federate-jepa-subgoal-crystal-to-peer!
  edvm-recertify-jepa-crystal-federation-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EdvmJepaCrystalFederationProto. self
        [JepaSpeculativeCascadeContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name: 'edvm-hjepa-zero-wave-crystal-federation
  implementation-name: 'hjepa-universal-subgoal-capsule-to-heterogeneous-zero-wave-crystal
  zero-ulp-exact?: #t
  bucket-one-ceiling-bytes: 65536
  default-certified-margin-milli: 40
  default-honest-wide-diff-milli: 6
  default-stake-bond: 500
  proof-full-mask: #b11111
  proof-crystal-touch: #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmJepaCrystalFederationProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (jepa-speculative-cascade-contract-valid? m)
           (fx> (:- (.@ m default-stake-bond) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype EdvmJepaCrystalFederationProto.)))
      (qualifier (policy-append))
      '(hjepa-universal-fwht-self-accelerating-session
        heterogeneous-zero-warmup-wave-crystal-seeding
        tri-silicon-tie-safe-and-taint-immune-crystal-adjudication))))

(force-object EdvmJepaCrystalFederationProto.)

(def +jcf-tel-slots+
  '((hjepa-session-turns . 0) (capsules-exported . 1) (zero-wave-peer-mounts . 2)
    (tie-one-wave-reanchors . 3) (taint-or-dred-blocks . 4) (byzantine-slashes . 5)
    (prestaged-moe-reloads . 6) (selective-policy-recerts . 7)))

(def default-jepa-crystal-federation-telemetry-sink
  (make-still-telemetry-sink
    8 '(jcf-hjepa-turns jcf-capsules-exported jcf-zero-wave-mounts
        jcf-tie-reanchors jcf-taint-blocks jcf-byzantine-slashes
        jcf-moe-reloads jcf-selective-recerts)))

(def (%jcf-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-jepa-crystal-federation-telemetry-sink slot delta))
  (void))

(def (%jcf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-jepa-crystal-federation-telemetry-sink slot)))
    s))

(def (reset-jepa-crystal-federation-metrics!) => :void
  (telemetry-sink-reset! default-jepa-crystal-federation-telemetry-sink) (void))

(def (jepa-crystal-federation-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%jcf-tel-ref (cdr kv)))) +jcf-tel-slots+))

(defstruct hjepa-self-accelerating-turn-receipt
  ((hierarchical-receipt : jepa-hierarchical-plan-receipt)
   (session-receipt      : self-accelerating-turn-receipt)
   (universal-fwht-lanes : :vector)
   (prestaged-clauses    : :list)
   (prestaged-reloads    : :fixnum)
   (exported-capsule     : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#hjepa-self-accelerating-turn-receipt)

(defstruct jepa-peer-crystal-federation-receipt
  ((adjudication-verdict : :symbol)
   (mounted-zero-wave?   : :boolean)
   (tie-reanchored?      : :boolean)
   (taint-or-dred-block? : :boolean)
   (byzantine-slashed?   : :boolean)
   (slashed-bond         : :fixnum)
   (honest-false-slashes : :fixnum)
   (peer-warmup-wakes    : :fixnum)
   (seeded-winner-token  : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#jepa-peer-crystal-federation-receipt)

(def (%token-probe-rms m (tok : :fixnum)) => :flonum
  (let* ((hdim (fxmax 1 (model-hidden-dim m)))
         (emb  (model-prop m 'tok-embed))
         (vsz  (fxmax 1 (model-vocab-size m)))
         (ti   (fxmodulo (fxmax 0 tok) vsz)))
    (if (not (f32vector? emb))
      (flsqrt (fl/ 1.0 (fixnum->flonum hdim)))
      (let lp ((i 0) (ss 0.0))
        (if (fx>= i hdim)
          (let ((r (flsqrt (fl/ ss (fixnum->flonum hdim)))))
            (if (fl> r 1.0e-6) r 1.0e-3))
          (let ((x (f32vector-ref emb (fx+ (fx* ti hdim) i))))
            (lp (fx+ i 1) (fl+ ss (fl* x x)))))))))

(def (%clause-bad-prov? (jrt : jepa-world-runtime) (mf : edvm-seq-manifold) (cid : :fixnum)) => :boolean
  (let ((peng (jepa-world-runtime-provenance-engine jrt)))
    (or (and (fx> cid 0) (edvm-manifold-clause-retracted? mf cid))
        (and (jepa-ascent-provenance-engine? peng) (fx> cid 0)
             (or (jepa-ascent-clause-unendorsed-tainted? peng cid)
                 (jepa-ascent-clause-dred-retracted? peng cid))))))

;; ── 1. Zero-Bridge `H-JEPA` -> Self-Accelerating Session + Capsule Export ────

(def (edvm-step-hjepa-self-accelerating-session!
       (sess : self-accelerating-epistemic-session)
       m (seq : emmu-seq) (pos : :fixnum) (tok : :fixnum) (route-key : :symbol)
       (initial-fvec : :f32vector) (goal-fvec : :f32vector)
       (macro-candidates : :list) micro-candidates-or-fn
       clause-experts-alist: (clause-experts : :list := '())
       premise-clause:       (premise-cid : :fixnum := 1)
       mask-or-u64:          (mask 0)
       want-logits?:         (want-logits #f)
       exact-lossless?:      (exact? #f))
  => hjepa-self-accelerating-turn-receipt
  (using (s sess :- self-accelerating-epistemic-session)
    (using (d s.director :- duplex-epistemic-director)
      (let* ((jrt     d.jepa-rt)
             (mf      d.seq-manifold)
             (hrcpt   (jepa-plan-hierarchical-actions!
                        jrt initial-fvec goal-fvec macro-candidates micro-candidates-or-fn))
             (waypt   (jepa-hierarchical-plan-receipt-certified-waypoint hrcpt))
             (lanes   (jepa-world-compute-universal-fwht-lanes waypt))
             (clauses (jepa-hierarchical-plan-receipt-predicted-clause-ids hrcpt))
             (mbank   (conformal-spacetime-governor-moe-bank d.conformal-gov))
             (reloads (if (not (intent-moe-bank? mbank))
                        0
                        (let lp ((cids clauses) (acc 0))
                          (if (null? cids)
                            acc
                            (let* ((cid (:- (car cids) :fixnum))
                                   (kv  (assv cid clause-experts)))
                              (if (and kv (not (%clause-bad-prov? jrt mf cid)))
                                (lp (cdr cids)
                                    (fx+ acc (intent-moe-enter-reasoning-phase!
                                               mbank cid 'hjepa-lookahead (cdr kv))))
                                (lp (cdr cids) acc)))))))
             (s-rcpt  (self-accelerating-session-step!
                        sess m seq pos tok route-key lanes
                        premise-clause: premise-cid
                        mask-or-u64: mask want-logits?: want-logits exact-lossless?: exact?))
             (capsule (if (and (self-accelerating-turn-receipt-crystallized-l0? s-rcpt)
                               (not (self-accelerating-turn-receipt-taint-blocked? s-rcpt)))
                        (jepa-export-universal-subgoal-capsule
                          jrt route-key waypt
                          (self-accelerating-turn-receipt-winner-token s-rcpt)
                          source-arch-family: (string->symbol (model-arch-name m))
                          macro-certified-horizon: (jepa-hierarchical-plan-receipt-macro-certified-horizon hrcpt)
                          micro-certified-horizon: (jepa-hierarchical-plan-receipt-micro-certified-horizon hrcpt)
                          premise-clause-id: premise-cid)
                        #f)))
        (%jcf-tel! 0 1)
        (when (fx> reloads 0) (%jcf-tel! 6 reloads))
        (when (jepa-universal-subgoal-capsule? capsule) (%jcf-tel! 1 1))
        (make-hjepa-self-accelerating-turn-receipt
          hrcpt s-rcpt lanes clauses reloads capsule)))))

;; ── 2. Heterogeneous Cross-Architecture `0`-Warmup-Wave Crystal Federation ───

(def (edvm-federate-jepa-subgoal-crystal-to-peer!
       producer-model (producer-seq : emmu-seq) (producer-jrt : jepa-world-runtime)
       (tx-fed : epistemic-federation-runtime) capsule-opt
       (peer-sess : self-accelerating-epistemic-session)
       peer-model (peer-seq : emmu-seq) (rx-fed : epistemic-federation-runtime)
       (sender-peer-id : :symbol)
       peer-slot:              (peer-slot : :fixnum := 1)
       slot-idx:               (slot-idx : :fixnum := 1)
       seq-gen:                (seq-gen : :fixnum := 1)
       pos:                    (pos : :fixnum := 0)
       tok:                    (tok : :fixnum := 1)
       observed-diff-milli:    (obs-diff-opt #f)
       certified-margin-milli: (cert-margin-opt #f)
       stake-bond:             (stake-opt #f)
       proto:                  (proto EdvmJepaCrystalFederationProto.))
  => jepa-peer-crystal-federation-receipt
  (using (ps peer-sess :- self-accelerating-epistemic-session)
    (using (pd ps.director :- duplex-epistemic-director)
      (if (not (jepa-universal-subgoal-capsule? capsule-opt))
        (begin
          (%jcf-tel! 4 1)
          (make-jepa-peer-crystal-federation-receipt
            'block-ascent-or-dred #f #f #t #f 0 0 0 -1))
        (using (cap (:- capsule-opt jepa-universal-subgoal-capsule) :- jepa-universal-subgoal-capsule)
          (let* ((peer-jrt  pd.jepa-rt)
                 (peer-mf   pd.seq-manifold)
                 (cid       cap.premise-clause-id)
                 (tainted?  (or (%clause-bad-prov? producer-jrt peer-mf cid)
                                (%clause-bad-prov? peer-jrt peer-mf cid)))
                 (retract?  (and (fx> cid 0) (edvm-manifold-clause-retracted? peer-mf cid)))
                 (obs-diff  (if (fixnum? obs-diff-opt) (:- obs-diff-opt :fixnum)
                              (:- (.@ proto default-honest-wide-diff-milli) :fixnum)))
                 (margin    (if (fixnum? cert-margin-opt) (:- cert-margin-opt :fixnum)
                              (:- (.@ proto default-certified-margin-milli) :fixnum)))
                 (stake     (if (fixnum? stake-opt) (:- stake-opt :fixnum)
                              (:- (.@ proto default-stake-bond) :fixnum)))
                 (rx-fw     (epistemic-federation-runtime-firewall rx-fed))
                 (two-eps   (fxmax 2 (fx* 2 (fed-firewall-state-eps-hw-milli rx-fw))))
                 (tau-cert  (:- (.@ (jepa-world-runtime-proto peer-jrt) tau-cert-mnats-ceiling) :fixnum))
                 (bceil     (:- (.@ proto bucket-one-ceiling-bytes) :fixnum))
                 (verdict   (jepa-crystal-federation-adjudication-verdict
                              cap.wire-bytes bceil obs-diff margin two-eps
                              cap.conformal-risk-mnats tau-cert tainted? retract?)))
            (if (eq? verdict 'block-ascent-or-dred)
              (begin
                (%jcf-tel! 4 1)
                (make-jepa-peer-crystal-federation-receipt
                  'block-ascent-or-dred #f #f #t #f 0 0 0 -1))
              (let* ((raw-c  (edvm-emit-neural-lemma-cartridge!
                               producer-model producer-seq tx-fed rx-fed
                               sender-peer-id peer-slot slot-idx seq-gen
                               cap.capsule-id cap.waypoint-fwht-lanes cid pos tok
                               tier0-ascent?: #f))
                     (adj-c  (using (rc raw-c :- emitted-lemma-cartridge)
                               (make-emitted-lemma-cartridge
                                 rc.producer-arch rc.route-key rc.fwht-lanes rc.premise-clause
                                 rc.query-pos rc.query-tok cap.recommended-action-code
                                 cap.conformal-risk-mnats margin rc.canonical-recipe
                                 rc.attested-digest rc.lane rc.arena-offset
                                 rc.frame-bytes rc.seq-generation)))
                     (mnt    (edvm-graduate-cartridge-to-peer!
                               peer-model peer-mf ps.sgpt-rt rx-fed adj-c sender-peer-id
                               ascent-ok?: (not tainted?)
                               observed-diff-opt: obs-diff
                               stake-bond-opt: stake))
                     (vsz    (fxmax 1 (model-vocab-size peer-model)))
                     (mapped (fxmodulo (fxmax 0 cap.recommended-action-code) vsz)))
                (cond
                  ((and (eq? verdict 'mount-zero-wave-crystal)
                        (graduated-peer-mount-receipt-mounted-zero-gpu? mnt)
                        (jepa-import-universal-subgoal-capsule! peer-jrt cap))
                   (let* ((p-ep   (si-plasticity-bank-epoch
                                    (sgpt-plasticity-runtime-plasticity-bank ps.sgpt-rt)))
                          (d-ep   (sgpt-page-table-rectification-epoch
                                    (sgpt-plasticity-runtime-page-table ps.sgpt-rt)))
                          (pbit   (arithmetic-shift 1 (fxmax 0 cid)))
                          (lfn    (lambda (arg)
                                    (let ((rm (if (and (list? arg) (fx>= (length arg) 3))
                                                (list-ref arg 2) 0)))
                                      (if (= 0 (bitwise-and rm pbit)) mapped #f))))
                          (rms0   (%token-probe-rms peer-model tok))
                          (base-b (fx* (fxmax 1 (model-n-layers peer-model)) 65536))
                          (digest (formal-proof-kernel-attest-digest
                                    (string-append "kontinuum:jcf:" (symbol->string cap.capsule-id)
                                                   "->" (number->string mapped)))))
                     (sgpt-plasticity-runtime-install-morphism!
                       ps.sgpt-rt cap.capsule-id cap.waypoint-fwht-lanes
                       cap.conformal-risk-mnats lfn graduated?: #t)
                     (edvm-manifold-set-l0-tlb!
                       peer-mf (sgpt-plasticity-runtime-morphism-tlb ps.sgpt-rt))
                     (set! ps.crystals
                       (cons (make-epistemic-subgoal-crystal
                               cap.capsule-id cap.waypoint-fwht-lanes cid mapped
                               ps.confirm-turns p-ep d-ep rms0 base-b 64 digest #t)
                             (filter (lambda (cr)
                                       (not (eq? (epistemic-subgoal-crystal-route-key cr)
                                                 cap.capsule-id)))
                                     ps.crystals)))
                     (set! ps.peer-graduations (fx+ ps.peer-graduations 1))
                     (%jcf-tel! 2 1)
                     (make-jepa-peer-crystal-federation-receipt
                       'mount-zero-wave-crystal #t #f #f #f 0 0 0 mapped)))
                  ((eq? verdict 'tie-reanchor-one-wave)
                   (let* ((tr     (duplex-director-step-turn!
                                    pd peer-model peer-seq pos tok exact-lossless?: #t))
                          (wakes  (conformal-spacetime-wave-receipt-effective-exit-layer
                                    (duplex-director-turn-receipt-conformal-receipt tr)))
                          (fslash (if (fx> (graduated-peer-mount-receipt-slashed-bond mnt) 0) 1 0)))
                     (%jcf-tel! 3 1)
                     (make-jepa-peer-crystal-federation-receipt
                       'tie-reanchor-one-wave #f #t #f #f 0 fslash wakes
                       (duplex-director-turn-receipt-winner-token tr))))
                  (else
                   (%jcf-tel! 5 1)
                   (make-jepa-peer-crystal-federation-receipt
                     'slash-byzantine-capsule #f #f #f #t
                     (fxmax stake (graduated-peer-mount-receipt-slashed-bond mnt))
                     0 0 -1)))))))))))

(def (edvm-recertify-jepa-crystal-federation-policy!
       (obl-table-5 : :t) (new-prune-ceiling-milli : :fixnum)
       (proto EdvmJepaCrystalFederationProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-crystal-touch) :fixnum))
         (floor-m (:- (.@ proto draft-prune-energy-floor-milli) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (disch   (if (fx>= new-prune-ceiling-milli floor-m) pend-m 0))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m disch))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%jcf-tel! 7 1))
    (values ok? pend-m cert)))
