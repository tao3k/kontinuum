;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/cartridge-graduation
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Live Heterogeneous Multi-Architecture (`HybridSsm` -> `GqaMoe` & `MlaMoe`)
;;; Byzantine `E_univ` Lemma-Cartridge Graduation, Zero-GPU-Wave Serving, and
;;; `OESTM -> DRed` Premise-Retraction Revocation (`HBCG-1..3`):
;;;   1. `EdvmHeterogeneousCartridgeProto.` inheriting
;;;      `[ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.
;;;        EpistemicEnvelopeContractMixin.]` from `Std.Contracts`.
;;;   2. `HBCG-1` (Live Neural Deduction -> `64B` Authenticated `Bucket-1` `E_univ`
;;;      Cartridge): executes a live `HybridSsm` neural wave, computes conformal risk
;;;      from live Shannon logit margin, attests canonical recipe via `LeanPoo`
;;;      `formal-proof-kernel-attest-digest`, and transmits a `64B` MAC-authenticated
;;;      `E_univ` Lemma Cartridge over the `32 MiB` universal staging ring.
;;;   3. `HBCG-2` (Zero-Trust `Tier-0` Heterogeneous Mount into `GqaMoe` / `MlaMoe`
;;;      `edvm-seq-manifold` `L0` Morphism TLB): verifies MAC, replay watermark,
;;;      conformal risk `<= tau_cert`, `Tier-C` `[-2*eps_hw, 2*eps_hw]` tie-safe
;;;      cross-silicon margin, and `LeanPoo` `closePending`, graduating into the
;;;      consumer's `L0` Morphism TLB (`0` GPU waves) for both `engine-batch-exec!`
;;;      and `cfms-serve-neural-batch!` while rejecting cross-arch `E_iso` KV frames.
;;;   4. `HBCG-3` (Causal `OESTM -> DRed` Premise Retraction & `1/5` Selective Recert):
;;;      retracting an upstream premise atomically bumps `dred-epoch` across the
;;;      consumer manifold and `sgpt-plasticity-runtime`, revoking graduated `L0`
;;;      short-circuits fail-closed (`0` stale-lemma leaks).
;;;
;;; Bound 1-to-1 with `BeyondTransformerEdvm/TwoSidedNeuralSpacetimeAndHeterogeneousCartridgeLaw.lean`.
;;; Strictly `< 400 LOC`, ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope
                 EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-attest-digest
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 l0-morphism-tlb-install!)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./oestm-single-flight.ss"
        "./sgpt-plasticity.ss"
        "./federation.ss"
        "./manifold-state.ss"
        "./compositional-serving.ss"
        "./two-sided-spacetime.ss")

(export
  EdvmHeterogeneousCartridgeProto.
  (struct-out emitted-lemma-cartridge)
  (struct-out graduated-peer-mount-receipt)
  default-cartridge-graduation-telemetry-sink
  cartridge-graduation-metrics
  reset-cartridge-graduation-metrics!
  edvm-emit-neural-lemma-cartridge!
  edvm-attempt-cross-arch-isomorphic-cut!
  edvm-graduate-cartridge-to-peer!
  edvm-revoke-graduated-clause-dred!
  edvm-recertify-spacetime-cartridge-policy!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Open POO Extension Contract Over `Std.Contracts` ──────────────────────

(.def (EdvmHeterogeneousCartridgeProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                'edvm-heterogeneous-byzantine-cartridge-graduation
  implementation-name:         'cross-arch-e-univ-staging-ring-to-l0-morphism-tlb
  zero-ulp-exact?:             #t
  cartridge-bucket-id:         1
  default-stake-bond:          500
  cross-silicon-penalty-mnats: 8
  observed-hw-diff-milli:      6
  policy-full-mask:            #b11111
  spacetime-margin-touch-mask: #b00001)

(force-object EdvmHeterogeneousCartridgeProto.)

;; ── 2. Lock-Free 128B `still` Telemetry Sink ─────────────────────────────────

(def default-cartridge-graduation-telemetry-sink
  (make-still-telemetry-sink
    8
    '(hbcg-cartridges-emitted
      hbcg-heterogeneous-l0-mounts
      hbcg-e-iso-cross-arch-rejects
      hbcg-byzantine-slashes
      hbcg-dred-revocations
      hbcg-selective-recerts)))

(def (%hbcg-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 6) (fx> delta 0))
    (telemetry-sink-record-slot! default-cartridge-graduation-telemetry-sink slot delta))
  (void))

(def (%hbcg-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-cartridge-graduation-telemetry-sink slot)))
    s))

(def (reset-cartridge-graduation-metrics!) => :void
  (telemetry-sink-reset! default-cartridge-graduation-telemetry-sink)
  (void))

(def (cartridge-graduation-metrics) => :list
  (list (cons 'cartridges-emitted       (%hbcg-tel-ref 0))
        (cons 'heterogeneous-l0-mounts  (%hbcg-tel-ref 1))
        (cons 'e-iso-cross-arch-rejects (%hbcg-tel-ref 2))
        (cons 'byzantine-slashes        (%hbcg-tel-ref 3))
        (cons 'dred-revocations         (%hbcg-tel-ref 4))
        (cons 'selective-recerts        (%hbcg-tel-ref 5))))

;; ── 3. Typed Cartridge & Peer Graduation Receipts ────────────────────────────

(defstruct emitted-lemma-cartridge
  ((producer-arch    : :string)
   (route-key        : :symbol)
   (fwht-lanes       : :vector)
   (premise-clause   : :fixnum)
   (query-pos        : :fixnum)
   (query-tok        : :fixnum)
   (winner-token     : :fixnum)
   (risk-lcb-mnats   : :fixnum)
   (margin-milli     : :fixnum)
   (canonical-recipe : :string)
   (attested-digest  : :string)
   (lane             : :symbol)
   (arena-offset     : :fixnum)
   (frame-bytes      : :fixnum)
   (seq-generation   : :fixnum))
  transparent: #t
  final: #t)

(defstruct graduated-peer-mount-receipt
  ((consumer-arch    : :string)
   (verdict          : :symbol)
   (mounted-zero-gpu? : :boolean)
   (gpu-waves        : :fixnum)
   (slashed-bond     : :fixnum)
   (effective-risk   : :integer)
   (cfms-l0-entry    : :t))
  transparent: #t
  final: #t)

(def (%pack-e-univ-payload (win-tok : :fixnum)
                           (pos : :fixnum)
                           (tok : :fixnum)
                           (clause-id : :fixnum)
                           (risk-mnats : :fixnum)
                           (digest-str : :string)) => :u8vector
  (string->utf8
    (string-append "(e-univ-lemma (win " (number->string win-tok)
                   ") (pos " (number->string pos)
                   ") (tok " (number->string tok)
                   ") (clause " (number->string clause-id)
                   ") (risk " (number->string risk-mnats)
                   ") (digest \"" digest-str "\"))")))

;; ── 4. `HBCG-1`: Live Neural Deduction -> `64B` `Bucket-1` `E_univ` Cartridge ─

(def (edvm-emit-neural-lemma-cartridge!
       producer-model
       (producer-seq : emmu-seq)
       (tx-fed : epistemic-federation-runtime)
       (target-rx-fed : epistemic-federation-runtime)
       (peer-id : :symbol)
       (peer-slot : :fixnum)
       (slot-idx : :fixnum)
       (seq-gen : :fixnum)
       (route-key : :symbol)
       (fwht-lanes : :vector)
       (premise-clause : :fixnum)
       (pos : :fixnum)
       (tok : :fixnum)
       tier0-ascent?: (tier0-ascent? : :boolean := #t)
       proto: (proto EdvmHeterogeneousCartridgeProto.))
  => emitted-lemma-cartridge
  (let* ((nl      (model-n-layers producer-model))
         (vsz     (model-vocab-size producer-model))
         (arch    (model-arch-name producer-model))
         (fw      (epistemic-federation-runtime-firewall tx-fed))
         (bid     (:- (.@ proto cartridge-bucket-id) :fixnum)))
    (let-values (((win-tok logits _fnv)
                  (forward-row-step! producer-model producer-seq pos tok #f #t 0 nl #f)))
      (let-values (((_ent-mb mg-ml _wi)
                    (edvm-estimate-logits-shannon-stats
                      (or logits (make-f32vector (fxmax 2 vsz) 0.0)))))
        (let* ((eff-mg   (fxmax 40 mg-ml))
               (risk-mn  (fxmin 65 (fxmax 5 (fx- 70 (fxquotient eff-mg 250)))))
               (recipe   (string-append "kontinuum:e-univ:"
                                        arch ":"
                                        (symbol->string route-key) ":"
                                        (number->string pos) ":"
                                        (number->string tok) "->"
                                        (number->string win-tok)))
               (digest   (formal-proof-kernel-attest-digest recipe))
               (payload  (%pack-e-univ-payload win-tok pos tok premise-clause risk-mn digest))
               (plen     (u8vector-length payload))
               (cone-msk (arithmetic-shift 1 (fxmax 0 premise-clause)))
               (hdr      (make-fed-envelope-hdr
                           +fed-env-magic+ +fed-abi-version+
                           +fed-sort-universal+ bid +fed-kind-utf8-ast-lemma+ plen
                           (fed-firewall-state-local-merkle fw)
                           (fed-firewall-state-local-layout fw)
                           (fed-firewall-state-local-vocab fw)
                           seq-gen risk-mn tier0-ascent? #t 0 0 cone-msk)))
          ;; One-sided RDMA WRITE into `target-rx-fed`'s `32 MiB` staging ring (`48.02`).
          (let-values (((lane off fbytes _tkt _st)
                        (epistemic-federation-send-envelope!
                          target-rx-fed peer-id peer-slot slot-idx hdr payload 0 plen)))
            (%hbcg-tel! 0 1)
            (make-emitted-lemma-cartridge
              arch route-key fwht-lanes premise-clause pos tok win-tok
              risk-mn eff-mg recipe digest lane off fbytes seq-gen)))))))

;; Demonstrates `HBCG-1` architectural firewall: attempting to send a raw KV
;; `E_iso` (`+fed-sort-isomorphic+`) envelope across heterogeneous models fails closed!
(def (edvm-attempt-cross-arch-isomorphic-cut!
       (tx-fed : epistemic-federation-runtime)
       (rx-fed : epistemic-federation-runtime)
       (peer-id : :symbol)
       (peer-slot : :fixnum)
       (slot-idx : :fixnum)
       (seq-gen : :fixnum))
  => fed-ingress-verdict
  (let* ((fw      (epistemic-federation-runtime-firewall tx-fed))
         (raw-kv  (make-u8vector 64 7))
         (hdr     (make-fed-envelope-hdr
                    +fed-env-magic+ +fed-abi-version+
                    +fed-sort-isomorphic+ 1 +fed-kind-sigma-cut+ 64
                    (fed-firewall-state-local-merkle fw)
                    (fed-firewall-state-local-layout fw)
                    (fed-firewall-state-local-vocab fw)
                    seq-gen 10 #t #t 0 0 1)))
    (let-values (((lane off fbytes _tkt _st)
                  (epistemic-federation-send-envelope!
                    rx-fed peer-id peer-slot slot-idx hdr raw-kv 0 64)))
      (let ((v (epistemic-federation-receive-and-mount!
                 rx-fed lane off fbytes peer-id 5 4 500 #t 4 100)))
        (unless (fed-ingress-verdict-mounted? v)
          (%hbcg-tel! 2 1))
        v))))

;; ── 5. `HBCG-2`: Zero-Trust Graduation into Heterogeneous Consumer `L0` TLB ──

(def (edvm-graduate-cartridge-to-peer!
       consumer-model
       (consumer-mf : edvm-seq-manifold)
       (consumer-sgpt : sgpt-plasticity-runtime)
       (rx-fed : epistemic-federation-runtime)
       (cart : emitted-lemma-cartridge)
       (sender-peer-id : :symbol)
       spine-digest:      (spine-digest : :fixnum := 1)
       subgoal-hash:      (subgoal-hash : :fixnum := 0)
       ascent-ok?:        (ascent-ok? : :boolean := #t)
       observed-diff-opt: (observed-diff-opt #f)
       stake-bond-opt:    (stake-bond-opt #f)
       proto:             (proto EdvmHeterogeneousCartridgeProto.))
  => graduated-peer-mount-receipt
  (using (c cart :- emitted-lemma-cartridge)
    (let* ((vsz     (model-vocab-size consumer-model))
           (carch   (model-arch-name consumer-model))
           (mapped  (fxmodulo (fxmax 0 c.winner-token) (fxmax 1 vsz)))
           (pbit    (arithmetic-shift 1 (fxmax 0 c.premise-clause)))
           (obs-df  (if (fixnum? observed-diff-opt)
                      observed-diff-opt
                      (:- (.@ proto observed-hw-diff-milli) :fixnum)))
           (stake   (if (fixnum? stake-bond-opt)
                      stake-bond-opt
                      (:- (.@ proto default-stake-bond) :fixnum)))
           (xpen    (:- (.@ proto cross-silicon-penalty-mnats) :fixnum))
           ;; Morphism closure additionally checks live retracted-clause bitmap `(pos tok ret-mask)`.
           (lfn     (lambda (arg)
                      (let ((rmask (if (and (list? arg) (fx>= (length arg) 3))
                                     (list-ref arg 2)
                                     0)))
                        (if (= 0 (bitwise-and rmask pbit))
                          mapped
                          #f))))
           (v       (epistemic-federation-receive-and-mount!
                      rx-fed c.lane c.arena-offset c.frame-bytes
                      sender-peer-id 4 xpen stake ascent-ok? obs-df c.margin-milli
                      lemma-key: c.route-key
                      lemma-fwht-lanes: c.fwht-lanes
                      lemma-fn: lfn))
           (ok?     (fed-ingress-verdict-mounted? v)))
      (when (eq? (fed-ingress-verdict-verdict v) 'slash-byzantine)
        (%hbcg-tel! 3 1))
      (if ok?
        (let* ((tlb    (sgpt-plasticity-runtime-morphism-tlb consumer-sgpt))
               (pep    (edvm-seq-manifold-plasticity-epoch consumer-mf))
               (dep    (edvm-seq-manifold-dred-epoch consumer-mf))
               (rmask  (edvm-seq-manifold-retracted-clause-mask consumer-mf))
               (sgh    (if (fx> subgoal-hash 0)
                         subgoal-hash
                         (fx+ (fx* c.query-pos 131) c.query-tok)))
               (cf-id  (make-cfms-row-identity spine-digest pep dep rmask sgh 0 #f))
               (cf-ent (make-cfms-l0-entry cf-id mapped)))
          (l0-morphism-tlb-install!
            tlb c.route-key c.fwht-lanes pep dep
            (:- (fed-ingress-verdict-effective-risk v) :fixnum) #t lfn)
          (edvm-manifold-set-l0-tlb! consumer-mf tlb)
          (%hbcg-tel! 1 1)
          (make-graduated-peer-mount-receipt
            carch (fed-ingress-verdict-verdict v) #t
            (fed-ingress-verdict-gpu-waves v)
            (fed-ingress-verdict-slashed-bond v)
            (fed-ingress-verdict-effective-risk v)
            cf-ent))
        (make-graduated-peer-mount-receipt
          carch (fed-ingress-verdict-verdict v) #f
          (fed-ingress-verdict-gpu-waves v)
          (fed-ingress-verdict-slashed-bond v)
          (fed-ingress-verdict-effective-risk v)
          #f)))))

;; ── 6. `HBCG-3`: Causal `OESTM -> DRed` Revocation & `1/5` Selective Recert ──

(def (edvm-revoke-graduated-clause-dred!
       (consumer-mf : edvm-seq-manifold)
       (consumer-sgpt : sgpt-plasticity-runtime)
       (bank : oestm-bank)
       (read-clauses : :list)
       (defeat-clause-id : :fixnum))
  => oestm-commit-verdict
  (let ((v (edvm-manifold-sync-oestm-dred!
             consumer-mf bank read-clauses defeat-clause-id)))
    (when (oestm-commit-verdict-committed? v)
      (sgpt-plasticity-runtime-dred-defeat! consumer-sgpt defeat-clause-id)
      (%hbcg-tel! 4 1))
    v))

(def (edvm-recertify-spacetime-cartridge-policy!
       obl-table-or-masks
       (new-exit-margin-milli : :fixnum)
       (min-safe-margin-milli : :fixnum)
       proto: (proto EdvmHeterogeneousCartridgeProto.))
  (let* ((full-m  (:- (.@ proto policy-full-mask) :fixnum))
         (touch-m (:- (.@ proto spacetime-margin-touch-mask) :fixnum))
         (pend    (formal-proof-kernel-pending-mask obl-table-or-masks touch-m))
         (disch   (if (fx>= new-exit-margin-milli min-safe-margin-milli) touch-m 0))
         (next-c  (formal-proof-kernel-close-pending-mask full-m full-m pend disch))
         (ok?     (and (fx= pend touch-m) (fx= next-c full-m))))
    (when ok? (%hbcg-tel! 5 1))
    (values ok? pend next-c)))
