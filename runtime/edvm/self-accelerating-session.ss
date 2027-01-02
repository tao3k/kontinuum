;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/self-accelerating-session
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Self-Accelerating Multi-Turn Epistemic Session (< 400 LOC, zero C/FFI, zero mutexes).

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-attest-digest
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset vocab-bitset?)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table sgpt-page-table-rectification-epoch)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-bank-epoch l0-morphism-tlb-lookup-and-run)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        "./latent-loop-controller.ss" "./oestm-single-flight.ss"
        "./sgpt-plasticity.ss" "./manifold-state.ss" "./federation.ss"
        "./cartridge-graduation.ss" "./conformal-spacetime-governor.ss"
        "./duplex-epistemic-director.ss")

(export
  EdvmSelfAcceleratingSessionProto. default-self-accelerating-session-telemetry-sink
  self-accelerating-session-metrics reset-self-accelerating-session-metrics!
  (struct-out epistemic-subgoal-crystal) (struct-out self-accelerating-epistemic-session)
  (struct-out self-accelerating-turn-receipt)
  create-self-accelerating-session self-accelerating-session-lookup-crystal
  self-accelerating-session-step! self-accelerating-session-retract-premise!
  self-accelerating-session-monotonic-staircase? self-accelerating-session-recertify-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EdvmSelfAcceleratingSessionProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin. EpistemicEnvelopeContractMixin.])
  feature-name: 'edvm-self-accelerating-epistemic-session
  implementation-name: 'multi-turn-bellman-crystallizing-zero-wave-session
  zero-ulp-exact?: #t default-confirm-turns: 2
  default-verify-wave-cost: 240 default-sram-step-cost: 24
  default-marginal-token-gain: 2 default-block-width: 8
  default-calm-entropy-mbits: 920 default-explore-ent-mbits: 420
  default-subgoal-risk-mnats: 12 min-fwht-lanes: 5
  zero-wave-metadata-bytes: 64 proof-full-mask: #b11111 proof-session-touch: #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmSelfAcceleratingSessionProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-confirm-turns) :fixnum) 2)
           (fx>  (:- (.@ m zero-wave-metadata-bytes) :fixnum) 0)
           (fx>  (:- (.@ m default-verify-wave-cost) :fixnum)
                 (:- (.@ m default-sram-step-cost) :fixnum))))
    (.defmethod (engine-capabilities (m (prototype EdvmSelfAcceleratingSessionProto.)))
      (qualifier (policy-append))
      '(multi-turn-monotonic-shannon-self-acceleration
        coordinate-frozen-bellman-l0-morphism-crystallization
        instantaneous-dred-and-taint-failclosed-decrystallization
        heterogeneous-e-univ-zero-wave-peer-graduation))))

(force-object EdvmSelfAcceleratingSessionProto.)

(def +self-accel-tel-slots+
  '((session-turns-executed . 0) (exploration-neural-turns . 1) (crystallization-commits . 2)
    (zero-wave-l0-short-circuits . 3) (decrystallized-fallbacks . 4)
    (taint-crystallization-blocks . 5) (exact-0ulp-bypass-turns . 6) (selective-policy-recerts . 7)))

(def default-self-accelerating-session-telemetry-sink
  (make-still-telemetry-sink
    8 '(sas-turns-executed sas-exploration-turns sas-crystallization-commits
        sas-zero-wave-l0-hits sas-decrystallized-fallbacks sas-taint-blocks
        sas-exact-0ulp-bypasses sas-selective-recerts)))

(def (%sas-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-self-accelerating-session-telemetry-sink slot delta))
  (void))

(def (%sas-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-self-accelerating-session-telemetry-sink slot))) s))

(def (reset-self-accelerating-session-metrics!) => :void
  (telemetry-sink-reset! default-self-accelerating-session-telemetry-sink) (void))
(def (self-accelerating-session-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%sas-tel-ref (cdr kv)))) +self-accel-tel-slots+))

(defstruct epistemic-subgoal-crystal
  ((route-key : :symbol) (fwht-lanes : :vector) (premise-clause : :fixnum)
   (candidate-winner : :fixnum) (confirm-count : :fixnum)
   (plasticity-epoch : :fixnum) (dred-epoch : :fixnum) (rms-anchor : :flonum)
   (baseline-dense-bytes : :integer) (last-physical-bytes : :integer)
   (attested-digest : :string) (crystallized? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#epistemic-subgoal-crystal)

(defstruct self-accelerating-epistemic-session
  ((proto : :t) (director : duplex-epistemic-director) (sgpt-rt : sgpt-plasticity-runtime)
   (latent-ctrl : latent-loop-controller) (confirm-turns : :fixnum) (crystals : :list)
   (turns-executed : :fixnum) (explorations : :fixnum) (crystallizations : :fixnum)
   (zero-wave-hits : :fixnum) (decrystallizations : :fixnum) (taint-blocks : :fixnum)
   (stale-l0-faults : :fixnum) (peer-graduations : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#self-accelerating-epistemic-session)

(defstruct self-accelerating-turn-receipt
  ((phase : :symbol) (winner-token : :fixnum) (logits-fnv64 : :integer)
   (neural-layers-woken : :fixnum) (gdn-ro-mode : :fixnum) (coordinates-frozen? : :boolean)
   (crystallized-l0? : :boolean) (exact-0ulp-mode? : :boolean) (ledger-conserved? : :boolean)
   (taint-blocked? : :boolean) (stale-l0-hits : :fixnum)
   (logical-dense-bytes : :integer) (physical-shannon-bytes : :integer)
   (turn-shannon-gain : :flonum) (peer-graduated-mounts : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#self-accelerating-turn-receipt)

(def (create-self-accelerating-session
       (director : duplex-epistemic-director) (sgpt-rt : sgpt-plasticity-runtime)
       latent-controller: (lctrl-opt #f) confirm-turns: (cturns-opt #f)
       max-drift-ratio: (mdrift 1.20) proto: (proto EdvmSelfAcceleratingSessionProto.))
  => self-accelerating-epistemic-session
  (let* ((ct    (fxmax 2 (if (fixnum? cturns-opt) (:- cturns-opt :fixnum)
                           (:- (.@ proto default-confirm-turns) :fixnum))))
         (lctrl (if (latent-loop-controller? lctrl-opt) lctrl-opt
                  (create-latent-loop-controller
                    max-drift-ratio: mdrift
                    calm-floor-mbits: (:- (.@ proto default-calm-entropy-mbits) :fixnum)))))
    (edvm-manifold-set-l0-tlb! (duplex-epistemic-director-seq-manifold director)
                               (sgpt-plasticity-runtime-morphism-tlb sgpt-rt))
    (make-self-accelerating-epistemic-session
      proto director sgpt-rt lctrl ct '() 0 0 0 0 0 0 0 0)))

(def (self-accelerating-session-lookup-crystal
       (sess : self-accelerating-epistemic-session) (route-key : :symbol))
  (let lp ((xs (self-accelerating-epistemic-session-crystals sess)))
    (if (null? xs) #f
      (let ((c (:- (car xs) epistemic-subgoal-crystal)))
        (if (eq? (epistemic-subgoal-crystal-route-key c) route-key) c (lp (cdr xs)))))))

(def (%extract-token-probe-f32 m (tok : :fixnum)) => :f32vector
  (let* ((hdim (model-hidden-dim m)) (emb (model-prop m 'tok-embed))
         (vsz (model-vocab-size m)) (ti (fxmodulo (fxmax 0 tok) (fxmax 1 vsz)))
         (out (make-f32vector hdim 0.0)))
    (if (f32vector? emb)
      (subf32vector-move! emb (fx* ti hdim) (fx* (fx+ ti 1) hdim) out 0)
      (f32vector-set! out 0 1.0))
    out))

(def (%mask-active? mask-or-u64) => :boolean
  (or (vocab-bitset? mask-or-u64) (and (integer? mask-or-u64) (not (= mask-or-u64 0)))))
(def (%reset-latent-anchor! (ctrl : latent-loop-controller)) => :void
  (latent-loop-controller-step-idx-set! ctrl 0)
  (latent-loop-controller-cumulative-latent-cost-set! ctrl 0)
  (latent-loop-controller-rms-anchor-set! ctrl 0.0) (void))

(def (self-accelerating-session-step!
       (sess : self-accelerating-epistemic-session)
       m (seq : emmu-seq) (pos : :fixnum) (tok : :fixnum)
       (route-key : :symbol) (fwht-lanes : :vector)
       premise-clause: (premise-cid 1) hidden-probe-f32: (probe-opt #f)
       mask-or-u64: (mask 0) want-logits?: (want-logits #f) exact-lossless?: (exact? #f)
       tx-federation: (tx-fed #f) peer-specs: (peer-specs '()))
  => self-accelerating-turn-receipt
  (using (s sess :- self-accelerating-epistemic-session)
    (unless (fx>= (vector-length fwht-lanes) (:- (.@ s.proto min-fwht-lanes) :fixnum))
      (error "self-accelerating-session-step!: fwht-lanes below 5-lane 256-bit TLB minimum"
             (vector-length fwht-lanes)))
    (using (d s.director :- duplex-epistemic-director)
      (let* ((nl     (model-n-layers m))
             (mf     d.seq-manifold)
             (peng   d.provenance-engine)
             (snap   (oestm-bank-snapshot d.oestm))
             (wl?    (and want-logits (not (eqv? want-logits 0)) #t))
             (gram?  (%mask-active? mask))
             (probe  (if (f32vector? probe-opt) probe-opt (%extract-token-probe-f32 m tok)))
             (taint? (and (jepa-ascent-provenance-engine? peng) (fx> premise-cid 0)
                          (jepa-ascent-clause-unendorsed-tainted? peng premise-cid)))
             (ret?   (and (fx> premise-cid 0)
                          (or (edvm-manifold-clause-retracted? mf premise-cid)
                              (oestm-vertex-defeated? snap premise-cid)
                              (and (jepa-ascent-provenance-engine? peng)
                                   (jepa-ascent-clause-dred-retracted? peng premise-cid)))))
             (cryst0 (self-accelerating-session-lookup-crystal sess route-key)))
        (when ret?
          (unless (edvm-manifold-clause-retracted? mf premise-cid)
            (edvm-manifold-dred-retract-clause! mf premise-cid))
          (when (epistemic-subgoal-crystal? cryst0)
            (using (c cryst0 :- epistemic-subgoal-crystal)
              (when (and c.crystallized?
                         (fx<= (sgpt-page-table-rectification-epoch
                                 (sgpt-plasticity-runtime-page-table s.sgpt-rt)) c.dred-epoch))
                (sgpt-plasticity-runtime-dred-defeat! s.sgpt-rt premise-cid)))))
        (let* ((p-ep  (si-plasticity-bank-epoch (sgpt-plasticity-runtime-plasticity-bank s.sgpt-rt)))
               (d-ep  (sgpt-page-table-rectification-epoch (sgpt-plasticity-runtime-page-table s.sgpt-rt)))
               (tlb   (sgpt-plasticity-runtime-morphism-tlb s.sgpt-rt))
               (rmask (edvm-seq-manifold-retracted-clause-mask mf))
               (_seed (begin
                        (%reset-latent-anchor! s.latent-ctrl)
                        (when (epistemic-subgoal-crystal? cryst0)
                          (latent-loop-controller-rms-anchor-set!
                            s.latent-ctrl (epistemic-subgoal-crystal-rms-anchor cryst0)))))
               (lout  (latent-loop-controller-step!
                        s.latent-ctrl probe
                        (:- (.@ s.proto default-explore-ent-mbits) :fixnum)
                        (:- (.@ s.proto default-verify-wave-cost) :fixnum)
                        (:- (.@ s.proto default-sram-step-cost) :fixnum)
                        1 (:- (.@ s.proto default-marginal-token-gain) :fixnum)
                        (:- (.@ s.proto default-block-width) :fixnum)))
               (drift? (eq? (latent-step-outcome-verdict lout) 'fallback-discrete-token))
               (ro-m   (latent-step-outcome-gdn-ro-mode lout))
               (frz?   (latent-step-outcome-coordinates-frozen? lout)))
          (set! s.turns-executed (fx+ s.turns-executed 1)) (%sas-tel! 0 1)
          (let-values (((l0-hit? l0-val _wakes)
                        (if (or exact? gram? wl?) (values #f #f 0)
                          (l0-morphism-tlb-lookup-and-run tlb route-key fwht-lanes p-ep d-ep (list pos tok rmask)))))
            (when (and l0-hit? (or ret? taint?)) (set! s.stale-l0-faults (fx+ s.stale-l0-faults 1)))
            (cond
              ((or exact? gram? wl?)
               (%sas-tel! 6 1)
               (let* ((tr   (duplex-director-step-turn! s.director m seq pos tok
                              mask-or-u64: mask want-logits?: wl? exact-lossless?: #t))
                      (cr   (duplex-director-turn-receipt-conformal-receipt tr))
                      (logb (duplex-director-turn-receipt-logical-dense-bytes tr))
                      (phyb (duplex-director-turn-receipt-physical-shannon-bytes tr))
                      (gain (exact->inexact (.call s.proto shannon-compression-gain logb phyb))))
                 (make-self-accelerating-turn-receipt
                   'exact-0ulp-bypass (duplex-director-turn-receipt-winner-token tr)
                   (duplex-director-turn-receipt-logits-fnv64 tr)
                   (conformal-spacetime-wave-receipt-effective-exit-layer cr) ro-m frz? #f
                   (duplex-director-turn-receipt-exact-0ulp-mode? tr)
                   (duplex-director-turn-receipt-ledger-conserved? tr)
                   #f s.stale-l0-faults logb phyb gain 0)))
              (taint?
               (when (epistemic-subgoal-crystal? cryst0)
                 (set! (epistemic-subgoal-crystal-crystallized? cryst0) #f)
                 (set! (epistemic-subgoal-crystal-confirm-count cryst0) 0)
                 (set! (epistemic-subgoal-crystal-rms-anchor cryst0) 0.0))
               (set! s.taint-blocks (fx+ s.taint-blocks 1)) (%sas-tel! 5 1)
               (let* ((tr   (duplex-director-step-turn! s.director m seq pos tok exact-lossless?: #t))
                      (logb (duplex-director-turn-receipt-logical-dense-bytes tr))
                      (phyb (duplex-director-turn-receipt-physical-shannon-bytes tr))
                      (gain (exact->inexact (.call s.proto shannon-compression-gain logb phyb))))
                 (make-self-accelerating-turn-receipt
                   'taint-blocked-exact-fallback (duplex-director-turn-receipt-winner-token tr)
                   (duplex-director-turn-receipt-logits-fnv64 tr) nl ro-m frz? #f #t
                   (duplex-director-turn-receipt-ledger-conserved? tr) #t s.stale-l0-faults logb phyb gain 0)))
              ((or ret? drift?)
               (%reset-latent-anchor! s.latent-ctrl)
               (when (epistemic-subgoal-crystal? cryst0)
                 (set! (epistemic-subgoal-crystal-crystallized? cryst0) #f)
                 (set! (epistemic-subgoal-crystal-confirm-count cryst0) 0)
                 (set! (epistemic-subgoal-crystal-rms-anchor cryst0) 0.0))
               (set! s.decrystallizations (fx+ s.decrystallizations 1)) (%sas-tel! 4 1)
               (let* ((tr   (duplex-director-step-turn! s.director m seq pos tok exact-lossless?: #t))
                      (logb (duplex-director-turn-receipt-logical-dense-bytes tr))
                      (phyb (duplex-director-turn-receipt-physical-shannon-bytes tr))
                      (gain (exact->inexact (.call s.proto shannon-compression-gain logb phyb))))
                 (make-self-accelerating-turn-receipt
                   (if ret? 'decrystallized-dred-fallback 'rms-drift-fallback)
                   (duplex-director-turn-receipt-winner-token tr)
                   (duplex-director-turn-receipt-logits-fnv64 tr) nl ro-m frz? #f #t
                   (duplex-director-turn-receipt-ledger-conserved? tr) #f s.stale-l0-faults logb phyb gain 0)))
              ((and l0-hit? (fixnum? l0-val))
               (set! s.zero-wave-hits (fx+ s.zero-wave-hits 1)) (%sas-tel! 3 1)
               (let* ((base-b (if (epistemic-subgoal-crystal? cryst0)
                                (epistemic-subgoal-crystal-baseline-dense-bytes cryst0) (fx* nl 65536)))
                      (meta-b (:- (.@ s.proto zero-wave-metadata-bytes) :fixnum))
                      (gain   (exact->inexact (.call s.proto shannon-compression-gain base-b meta-b))))
                 (when (epistemic-subgoal-crystal? cryst0)
                   (set! (epistemic-subgoal-crystal-last-physical-bytes cryst0) meta-b))
                 (make-self-accelerating-turn-receipt
                   'zero-wave-l0-hit (:- l0-val :fixnum) 0 0 ro-m frz? #t #f
                   (conformal-spacetime-ledger-conserved? d.conformal-gov)
                   #f s.stale-l0-faults base-b meta-b gain 0)))
              (else
               (let* ((prev-ok? (and (epistemic-subgoal-crystal? cryst0)
                                     (fx= (epistemic-subgoal-crystal-plasticity-epoch cryst0) p-ep)
                                     (fx= (epistemic-subgoal-crystal-dred-epoch cryst0) d-ep)
                                     (fx>= (epistemic-subgoal-crystal-confirm-count cryst0) 1)))
                      (sub-exit (if (and prev-ok? (fx> nl 1)) (fxmax 1 (fxquotient nl 2)) nl))
                      (fork-sq  (and prev-ok? (fx> (fx- nl 1) sub-exit) (emmu-seq-fork seq)))
                      (tr0      (conformal-spacetime-step-wave!
                                  d.conformal-gov m (or fork-sq seq) pos tok
                                  allow-subdepth?: prev-ok? moe-exit-layer: sub-exit))
                      (retry?   (and fork-sq (epistemic-subgoal-crystal? cryst0)
                                     (not (fx= (conformal-spacetime-wave-receipt-winner-token tr0)
                                               (epistemic-subgoal-crystal-candidate-winner cryst0)))))
                      (_rel     (when fork-sq (emmu-seq-release-all! fork-sq)))
                      (tr       (if retry?
                                  (conformal-spacetime-step-wave!
                                    d.conformal-gov m seq pos tok allow-subdepth?: #t moe-exit-layer: (fx- nl 1))
                                  tr0))
                      (win      (conformal-spacetime-wave-receipt-winner-token tr))
                      (fnv      (conformal-spacetime-wave-receipt-logits-fnv64 tr))
                      (woken    (conformal-spacetime-wave-receipt-effective-exit-layer tr))
                      (logb     (conformal-spacetime-wave-receipt-logical-dense-bytes tr))
                      (raw-phy  (conformal-spacetime-wave-receipt-physical-shannon-bytes tr))
                      (phyb     (if (and prev-ok? (epistemic-subgoal-crystal? cryst0))
                                  (min raw-phy (max 128 (- (epistemic-subgoal-crystal-last-physical-bytes cryst0)
                                                           (quotient logb (fxmax 2 nl)))))
                                  raw-phy))
                      (gain     (exact->inexact (.call s.proto shannon-compression-gain logb phyb)))
                      (cnt1     (if (and prev-ok? (epistemic-subgoal-crystal? cryst0)
                                         (fx= win (epistemic-subgoal-crystal-candidate-winner cryst0)))
                                  (fx+ (epistemic-subgoal-crystal-confirm-count cryst0) 1) 1))
                      (cryst-ok? (and (fx>= cnt1 s.confirm-turns)
                                      (conformal-spacetime-wave-receipt-ledger-conserved? tr)))
                      (digest   (formal-proof-kernel-attest-digest
                                  (string-append "kontinuum:sas:" (symbol->string route-key) ":"
                                                 (number->string p-ep) ":" (number->string d-ep) "->"
                                                 (number->string win)))))
                 (if (epistemic-subgoal-crystal? cryst0)
                   (using (c cryst0 :- epistemic-subgoal-crystal)
                     (set! c.candidate-winner win) (set! c.confirm-count cnt1)
                     (set! c.plasticity-epoch p-ep) (set! c.dred-epoch d-ep)
                     (when (fx= cnt1 1)
                       (set! c.rms-anchor (latent-step-outcome-rms-cur lout))
                       (set! c.baseline-dense-bytes logb))
                     (set! c.last-physical-bytes phyb) (set! c.attested-digest digest) (set! c.crystallized? cryst-ok?))
                   (set! s.crystals
                     (cons (make-epistemic-subgoal-crystal
                             route-key fwht-lanes premise-cid win cnt1 p-ep d-ep
                             (latent-step-outcome-rms-cur lout) logb phyb digest cryst-ok?) s.crystals)))
                 (if (not cryst-ok?)
                   (begin
                     (set! s.explorations (fx+ s.explorations 1)) (%sas-tel! 1 1)
                     (make-self-accelerating-turn-receipt
                       'exploration-neural win fnv woken ro-m frz? #f
                       (conformal-spacetime-wave-receipt-exact-0ulp-mode? tr)
                       (conformal-spacetime-wave-receipt-ledger-conserved? tr) #f s.stale-l0-faults logb phyb gain 0))
                   (let* ((pbit (arithmetic-shift 1 (fxmax 0 premise-cid)))
                          (lfn  (lambda (arg)
                                  (let ((rm (if (and (list? arg) (fx>= (length arg) 3)) (list-ref arg 2) 0)))
                                    (if (= 0 (bitwise-and rm pbit)) win #f)))))
                     (sgpt-plasticity-runtime-install-morphism!
                       s.sgpt-rt route-key fwht-lanes (:- (.@ s.proto default-subgoal-risk-mnats) :fixnum) lfn graduated?: #t)
                     (edvm-manifold-set-l0-tlb! mf tlb)
                     (set! s.crystallizations (fx+ s.crystallizations 1)) (%sas-tel! 2 1)
                     (let ((pmounts
                             (if (and (epistemic-federation-runtime? tx-fed) (pair? peer-specs))
                               (let-values (((_cart mnts)
                                             (duplex-director-graduate-untainted-cartridge!
                                               s.director m seq tx-fed peer-specs route-key fwht-lanes premise-cid pos tok)))
                                 (length (filter graduated-peer-mount-receipt-mounted-zero-gpu? mnts))) 0)))
                       (set! s.peer-graduations (fx+ s.peer-graduations pmounts))
                       (make-self-accelerating-turn-receipt
                         'crystallized-commit win fnv woken ro-m frz? #t
                         (conformal-spacetime-wave-receipt-exact-0ulp-mode? tr)
                         (conformal-spacetime-wave-receipt-ledger-conserved? tr)
                         #f s.stale-l0-faults logb phyb gain pmounts)))))))))))))

(def (self-accelerating-session-retract-premise!
       (sess : self-accelerating-epistemic-session) (defeat-clause-id : :fixnum)
       read-clauses: (read-cids '())) => oestm-commit-verdict
  (using (s sess :- self-accelerating-epistemic-session)
    (using (d s.director :- duplex-epistemic-director)
      (%reset-latent-anchor! s.latent-ctrl)
      (for-each
        (lambda (cr)
          (using (c (:- cr epistemic-subgoal-crystal) :- epistemic-subgoal-crystal)
            (when (fx= c.premise-clause defeat-clause-id)
              (set! c.crystallized? #f) (set! c.confirm-count 0) (set! c.rms-anchor 0.0))))
        s.crystals)
      (let ((v (edvm-revoke-graduated-clause-dred! d.seq-manifold s.sgpt-rt d.oestm read-cids defeat-clause-id)))
        (when (oestm-commit-verdict-committed? v)
          (for-each (lambda (hk) (hk defeat-clause-id)) d.peer-revocation-hooks))
        v))))

(def (self-accelerating-session-monotonic-staircase?
       (r-explore : self-accelerating-turn-receipt)
       (r-crystallize : self-accelerating-turn-receipt)
       (r-steady : self-accelerating-turn-receipt)) => :boolean
  (using ((r1 r-explore :- self-accelerating-turn-receipt)
          (r2 r-crystallize :- self-accelerating-turn-receipt)
          (r3 r-steady :- self-accelerating-turn-receipt))
    (and (eq? r1.phase 'exploration-neural) (eq? r2.phase 'crystallized-commit) (eq? r3.phase 'zero-wave-l0-hit)
         (> r1.physical-shannon-bytes r2.physical-shannon-bytes)
         (> r2.physical-shannon-bytes r3.physical-shannon-bytes)
         (fx> r1.neural-layers-woken r2.neural-layers-woken)
         (fx> r2.neural-layers-woken r3.neural-layers-woken)
         (fx= r3.neural-layers-woken 0) (fx= r1.winner-token r3.winner-token) (fx= r3.stale-l0-hits 0))))

(def (self-accelerating-session-recertify-policy!
       (obl-table-5 : :t) (new-confirm-turns : :fixnum) (proto EdvmSelfAcceleratingSessionProto.))
  (let* ((full-m (:- (.@ proto proof-full-mask) :fixnum)) (touch-m (:- (.@ proto proof-session-touch) :fixnum))
         (pend-m (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (cert   (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if (fx>= new-confirm-turns 2) pend-m 0)))
         (ok?    (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%sas-tel! 7 1)) (values ok? pend-m cert)))
