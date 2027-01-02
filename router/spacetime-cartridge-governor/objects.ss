;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/spacetime-cartridge-governor/objects
;;; Module:    Router.spacetime-cartridge-governor (`SCG-1` & `SCG-4`)
;;;
;;; Tenant/Domain/Epoch-Fenced Multi-Turn `L0` Morphism Self-Acceleration,
;;; Heterogeneous (`HybridSsm -> GqaMoe / MlaMoe`) `32 MiB` Ring `Bucket-1` `64B` MAC
;;; `E_univ` Zero-Wave Cartridge Graduation, Multi-Hop Taint Firewall,
;;; Instantaneous `OESTM -> DRed` / Tombstone De-Crystallization, and `1/5` `LeanPoo`
;;; Selective Policy Recertification (`< 400 LOC`, zero C/FFI, zero raw OS mutexes).

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-attest-digest
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 l0-morphism-tlb-lookup-and-run)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/think-convergence-governor
                 +tcg-min-think-budget-floor+)
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/sgpt-plasticity
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/federation
        :tao3k/kontinuum/runtime/edvm/cartridge-graduation
        "./types.ss"
        "./spacetime-think-ops.ss")

(export
  (import: "./types.ss")
  (import: "./spacetime-think-ops.ss")
  create-router-cartridge-governor-hub
  router-lookup-tenant-cartridge-crystal
  router-step-weave-cartridge-self-accel!
  router-serve-graduated-heterogeneous-peer-l0!
  router-retract-weave-cartridge-dred!
  router-recertify-spacetime-cartridge-governor-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%merge-clause-ids (a : :list) (b : :list)) => :list
  (let lp ((xs a) (acc b))
    (cond
      ((null? xs) acc)
      ((memv (car xs) acc) (lp (cdr xs) acc))
      (else (lp (cdr xs) (cons (car xs) acc))))))

(def (%retracted-clause-mask (cids : :list)) => :integer
  (let lp ((xs cids) (msk 0))
    (if (null? xs)
      msk
      (let ((c (car xs)))
        (lp (cdr xs)
            (if (and (fixnum? c) (fx>= c 0) (fx< c 62))
              (bitwise-ior msk (arithmetic-shift 1 c))
              msk))))))

(def (create-router-cartridge-governor-hub
       confirm-turns:    (confirm-opt #f)
       tau-cert-mnats:   (tau-opt #f)
       dred-epoch:       (dred-epoch : :fixnum := 0)
       plasticity-epoch: (plasticity-epoch : :fixnum := 0)
       proto:            (proto RouterSpacetimeCartridgeGovernorProto.))
  => router-cartridge-governor-hub
  (let ((ct  (if (fixnum? confirm-opt)
               (fxmax 1 confirm-opt)
               (:- (.@ proto default-confirm-turns) :fixnum)))
        (tau (if (fixnum? tau-opt)
               (fxmax 1 tau-opt)
               (:- (.@ proto default-tau-cert-mnats) :fixnum))))
    (make-router-cartridge-governor-hub
      proto ct tau (fxmax 0 dred-epoch) (fxmax 0 plasticity-epoch)
      '() '() 0 0 0 0 0 0 0 0)))

;; Synchronizes hub causal watermark with write-ahead session tombstones before lookup,
;; instantaneously de-crystallizing any crystal below the effective `dred-epoch` or
;; depending on a retracted clause (`stale_l0_hits == 0`).
(def (%sync-hub-tombstone-fence!
       (hub : router-cartridge-governor-hub)
       (tombstone-dred-epoch : :fixnum)
       (tombstone-retracted-clauses : :list)) => :void
  (using (h hub :- router-cartridge-governor-hub)
    (let* ((eff-ep   (fxmax h.dred-epoch tombstone-dred-epoch))
           (eff-cids (%merge-clause-ids tombstone-retracted-clauses h.retracted-clause-ids))
           (bumped?  (or (fx> eff-ep h.dred-epoch)
                         (fx> (length eff-cids) (length h.retracted-clause-ids)))))
      (when bumped?
        (set! h.dred-epoch eff-ep)
        (set! h.retracted-clause-ids eff-cids)
        (let lp ((cs h.crystals) (dec 0))
          (if (null? cs)
            (when (fx> dec 0)
              (set! h.dred-decrystallizations (fx+ h.dred-decrystallizations dec))
              (%rscg-tel! 7 dec))
            (let ((c (:- (car cs) router-tenant-cartridge-crystal)))
              (if (and (router-tenant-cartridge-crystal-crystallized? c)
                       (or (not (fx= (router-tenant-cartridge-crystal-dred-epoch c) eff-ep))
                           (memv (router-tenant-cartridge-crystal-premise-clause c) eff-cids)))
                (begin
                  (set! (router-tenant-cartridge-crystal-crystallized? c) #f)
                  (set! (router-tenant-cartridge-crystal-confirm-count c) 0)
                  (lp (cdr cs) (fx+ dec 1)))
                (lp (cdr cs) dec))))))))
  (void))

(def (router-lookup-tenant-cartridge-crystal
       (hub : router-cartridge-governor-hub)
       (weave-tenant-id : :string)
       (weave-domain-u64 : :integer)
       (route-key : :symbol))
  (using (h hub :- router-cartridge-governor-hub)
    (let lp ((cs h.crystals))
      (if (null? cs)
        #f
        (let ((c (:- (car cs) router-tenant-cartridge-crystal)))
          (using (cr c :- router-tenant-cartridge-crystal)
            (if (and (string=? cr.weave-tenant-id weave-tenant-id)
                     (= cr.weave-domain-u64 weave-domain-u64)
                     (eq? cr.route-key route-key))
              (if (and cr.crystallized?
                       (fx= cr.dred-epoch h.dred-epoch)
                       (fx= cr.plasticity-epoch h.plasticity-epoch)
                       (not (memv cr.premise-clause h.retracted-clause-ids)))
                c
                #f)
              (lp (cdr cs)))))))))

(def (%find-mutable-slot
       (crystals : :list)
       (tenant-id : :string)
       (domain-u64 : :integer)
       (route-key : :symbol))
  (let lp ((cs crystals))
    (if (null? cs)
      #f
      (let ((c (:- (car cs) router-tenant-cartridge-crystal)))
        (if (and (string=? (router-tenant-cartridge-crystal-weave-tenant-id c) tenant-id)
                 (= (router-tenant-cartridge-crystal-weave-domain-u64 c) domain-u64)
                 (eq? (router-tenant-cartridge-crystal-route-key c) route-key))
          c
          (lp (cdr cs)))))))

(def (router-step-weave-cartridge-self-accel!
       (hub : router-cartridge-governor-hub)
       producer-model
       (producer-seq : emmu-seq)
       (pos : :fixnum)
       (tok : :fixnum)
       weave-tenant-id:             (tenant-id : :string)
       weave-domain-u64:            (domain-u64 : :integer)
       route-key:                   (route-key : :symbol)
       fwht-lanes:                  (fwht-lanes : :vector := '#(120 -85 64 42 -31 19))
       premise-clause:              (premise-clause : :fixnum := 1)
       expected-tenant-id:          (expected-tenant-id #f)
       expected-domain-u64:         (expected-domain-u64 #f)
       tainted-ancestors?:          (tainted? : :boolean := #f)
       ascent-certified?:           (ascent-cert? : :boolean := #f)
       tombstone-dred-epoch:        (tomb-ep : :fixnum := 0)
       tombstone-retracted-clauses: (tomb-cids : :list := '())
       tx-fed:                      (tx-fed #f)
       rx-fed:                      (rx-fed #f)
       consumer-model:              (consumer-model #f)
       consumer-mf:                 (consumer-mf #f)
       consumer-sgpt:               (consumer-sgpt #f)
       peer-id:                     (peer-id : :symbol := 'weave-peer-primary)
       peer-slot:                   (peer-slot : :fixnum := 0)
       slot-idx:                    (slot-idx : :fixnum := 0))
  => router-cartridge-turn-receipt
  (using (h hub :- router-cartridge-governor-hub)
    (let* ((nl      (model-n-layers producer-model))
           (layer-b (:- (.@ h.proto per-layer-dense-wave-bytes) :fixnum))
           (l0-b    (:- (.@ h.proto zero-wave-l0-metadata-bytes) :fixnum))
           (dense-b (* nl layer-b)))
      (set! h.turns-executed (fx+ h.turns-executed 1))
      (%sync-hub-tombstone-fence! hub tomb-ep tomb-cids)
      ;; 1. Zero-trust `(tenant_id, domain_u64)` firewall.
      (if (or (and (string? expected-tenant-id) (not (string=? tenant-id expected-tenant-id)))
              (and (integer? expected-domain-u64) (not (= domain-u64 expected-domain-u64))))
        (begin
          (set! h.cross-tenant-rejects (fx+ h.cross-tenant-rejects 1))
          (make-router-cartridge-turn-receipt
            'cross-tenant-rejected #f -1 0 #f #f #f #f #f
            h.dred-epoch h.stale-l0-hits dense-b 0 1.0 #f #f))
        ;; 2. `SCG-1`: `Tier-0` `L0` Morphism zero-wave short-circuit probe.
        (let ((hit (router-lookup-tenant-cartridge-crystal hub tenant-id domain-u64 route-key)))
          (if hit
            (using (cr (:- hit router-tenant-cartridge-crystal) :- router-tenant-cartridge-crystal)
              (set! h.l0-zero-wave-hits (fx+ h.l0-zero-wave-hits 1))
              (%rscg-tel! 5 1)
              (let ((gain (/ (exact->inexact dense-b) (exact->inexact (fxmax 1 l0-b)))))
                (make-router-cartridge-turn-receipt
                  'zero-wave-l0-hit #t cr.winner-token 0 #t #f #f #f #f
                  h.dred-epoch h.stale-l0-hits dense-b l0-b gain
                  cr.emitted-cartridge #f)))
            ;; 3. Neural exploration / confirmation & `Bucket-1` `E_univ` graduation.
            (let ((existing (%find-mutable-slot h.crystals tenant-id domain-u64 route-key)))
              (if tainted?
                (let-values (((wt _lg _fn) (forward-row-step! producer-model producer-seq pos tok #f #f 0 nl #f)))
                  (set! h.taint-graduation-blocks (fx+ h.taint-graduation-blocks 1))
                  (make-router-cartridge-turn-receipt
                    'taint-blocked-neural #t wt nl #f #f #f #f #t
                    h.dred-epoch h.stale-l0-hits dense-b dense-b 1.0 #f #f))
                (let* ((prev-cnt (if existing (router-tenant-cartridge-crystal-confirm-count existing) 0))
                       (next-cnt (if (and existing
                                          (fx= (router-tenant-cartridge-crystal-dred-epoch existing) h.dred-epoch)
                                          (fx= (router-tenant-cartridge-crystal-plasticity-epoch existing) h.plasticity-epoch)
                                          (not (memv premise-clause h.retracted-clause-ids)))
                                   (fx+ prev-cnt 1)
                                   1))
                       (cryst-ok? (and (not (memv premise-clause h.retracted-clause-ids))
                                       (or (fx>= next-cnt h.confirm-turns)
                                           (and ascent-cert? (fx<= h.confirm-turns 1))))))
                  (let-values (((wt cart pmount eiso-blk?)
                                (if (and cryst-ok? tx-fed rx-fed consumer-model consumer-mf consumer-sgpt)
                                  (let* ((het? (not (string=? (model-arch-name producer-model)
                                                              (model-arch-name consumer-model))))
                                         (eiv  (and het?
                                                    (edvm-attempt-cross-arch-isomorphic-cut!
                                                      tx-fed rx-fed peer-id peer-slot slot-idx
                                                      (fx+ 100 h.turns-executed))))
                                         (eblk (and het? eiv (not (fed-ingress-verdict-mounted? eiv))))
                                         (_eb  (when eblk
                                                 (set! h.cross-arch-e-iso-rejects
                                                       (fx+ h.cross-arch-e-iso-rejects 1))))
                                         (em   (edvm-emit-neural-lemma-cartridge!
                                                 producer-model producer-seq tx-fed rx-fed
                                                 peer-id peer-slot slot-idx (fx+ 200 h.turns-executed)
                                                 route-key fwht-lanes premise-clause pos tok
                                                 tier0-ascent?: #t))
                                         (pm   (edvm-graduate-cartridge-to-peer!
                                                 consumer-model consumer-mf consumer-sgpt rx-fed em peer-id
                                                 ascent-ok?: #t)))
                                    (when (graduated-peer-mount-receipt-mounted-zero-gpu? pm)
                                      (set! h.peer-e-univ-mounts (fx+ h.peer-e-univ-mounts 1))
                                      (%rscg-tel! 6 1))
                                    (values (emitted-lemma-cartridge-winner-token em) em pm (and eblk #t)))
                                  (let-values (((w0 _l0 _f0)
                                                (forward-row-step! producer-model producer-seq pos tok #f #f 0 nl #f)))
                                    (values w0 #f #f #f)))))
                    (let* ((risk-mn (if cart (emitted-lemma-cartridge-risk-lcb-mnats cart) 18))
                           (admit-c? (and cryst-ok? (fx<= risk-mn h.tau-cert-mnats)))
                           (dig     (if cart
                                      (emitted-lemma-cartridge-attested-digest cart)
                                      (formal-proof-kernel-attest-digest
                                        (string-append "router:l0:" tenant-id ":"
                                                       (symbol->string route-key) ":"
                                                       (number->string wt)))))
                           ;; Confirmation wave saves upper verification re-prefill bytes (`< dense-b`).
                           (phys-b  (if admit-c? (fxmax (fx+ l0-b 1) (fxquotient dense-b 2)) dense-b))
                           (gain    (/ (exact->inexact dense-b) (exact->inexact (fxmax 1 phys-b)))))
                      (if existing
                        (using (ex (:- existing router-tenant-cartridge-crystal) :- router-tenant-cartridge-crystal)
                          (set! ex.fwht-lanes fwht-lanes)
                          (set! ex.premise-clause premise-clause)
                          (set! ex.winner-token wt)
                          (set! ex.confirm-count next-cnt)
                          (set! ex.plasticity-epoch h.plasticity-epoch)
                          (set! ex.dred-epoch h.dred-epoch)
                          (set! ex.conformal-risk-mnats risk-mn)
                          (set! ex.attested-digest dig)
                          (set! ex.emitted-cartridge cart)
                          (set! ex.crystallized? admit-c?))
                        (set! h.crystals
                              (cons (make-router-tenant-cartridge-crystal
                                      tenant-id domain-u64 route-key fwht-lanes premise-clause
                                      wt next-cnt h.plasticity-epoch h.dred-epoch risk-mn dig cart admit-c?)
                                    h.crystals)))
                      (make-router-cartridge-turn-receipt
                        (if admit-c? 'crystallized-confirm 'explore-neural)
                        #t wt nl #f admit-c?
                        (and pmount (graduated-peer-mount-receipt-mounted-zero-gpu? pmount))
                        eiso-blk? #f h.dred-epoch h.stale-l0-hits
                        dense-b phys-b gain cart pmount))))))))))))

;; Serves a query directly on a heterogeneous peer's graduated `L0` Morphism TLB (`0` GPU waves).
(def (router-serve-graduated-heterogeneous-peer-l0!
       (hub : router-cartridge-governor-hub)
       consumer-model
       (consumer-mf : edvm-seq-manifold)
       (consumer-sgpt : sgpt-plasticity-runtime)
       (route-key : :symbol)
       (fwht-lanes : :vector)
       (pos : :fixnum)
       (tok : :fixnum))
  => router-cartridge-turn-receipt
  (using (h hub :- router-cartridge-governor-hub)
    (let* ((nl      (model-n-layers consumer-model))
           (layer-b (:- (.@ h.proto per-layer-dense-wave-bytes) :fixnum))
           (l0-b    (:- (.@ h.proto zero-wave-l0-metadata-bytes) :fixnum))
           (dense-b (* nl layer-b))
           (tlb     (sgpt-plasticity-runtime-morphism-tlb consumer-sgpt))
           (pep     (edvm-seq-manifold-plasticity-epoch consumer-mf))
           (dep     (edvm-seq-manifold-dred-epoch consumer-mf))
           (rmask   (bitwise-ior (edvm-seq-manifold-retracted-clause-mask consumer-mf)
                                 (%retracted-clause-mask h.retracted-clause-ids))))
      (let-values (((hit? out _rsn)
                    (l0-morphism-tlb-lookup-and-run
                      tlb route-key fwht-lanes pep dep
                      (list pos tok rmask))))
        (if (and hit? (fixnum? out))
          (begin
            (set! h.l0-zero-wave-hits (fx+ h.l0-zero-wave-hits 1))
            (%rscg-tel! 5 1)
            (make-router-cartridge-turn-receipt
              'heterogeneous-e-univ-zero-wave #t out 0 #t #f #t #f #f
              dep h.stale-l0-hits dense-b l0-b
              (/ (exact->inexact dense-b) (exact->inexact (fxmax 1 l0-b)))
              #f #f))
          (make-router-cartridge-turn-receipt
            'decrystallized-explore #f -1 0 #f #f #f #f #f
            dep h.stale-l0-hits dense-b dense-b 1.0 #f #f))))))

;; Atomically retracts `defeat-clause-id` across `hub` and optional heterogeneous peer `OESTM -> DRed`.
(def (router-retract-weave-cartridge-dred!
       (hub : router-cartridge-governor-hub)
       (defeat-clause-id : :fixnum)
       consumer-mf:   (consumer-mf #f)
       consumer-sgpt: (consumer-sgpt #f)
       oestm-bank:    (oestm-bank #f)
       read-clauses:  (read-clauses : :list := '()))
  => :fixnum
  (using (h hub :- router-cartridge-governor-hub)
    (%sync-hub-tombstone-fence!
      hub (fx+ h.dred-epoch 1) (list defeat-clause-id))
    (when (and consumer-mf consumer-sgpt oestm-bank)
      (edvm-revoke-graduated-clause-dred!
        consumer-mf consumer-sgpt oestm-bank read-clauses defeat-clause-id))
    h.dred-epoch))

;; `1/5` (`#b00001 -> #b11111`) `LeanPoo` selective policy recertification.
(def (router-recertify-spacetime-cartridge-governor-policy!
       obl-table-or-masks
       (new-min-think-budget : :fixnum)
       (new-tau-cert-mnats : :fixnum)
       proto: (proto RouterSpacetimeCartridgeGovernorProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-spacetime-touch-mask) :fixnum))
         (pend    (formal-proof-kernel-pending-mask obl-table-or-masks touch-m))
         (safe?   (and (fx>= new-min-think-budget +tcg-min-think-budget-floor+)
                       (fx> new-tau-cert-mnats 0)
                       (fx<= new-tau-cert-mnats 250)))
         (disch   (if safe? touch-m 0))
         (next-c  (formal-proof-kernel-close-pending-mask full-m full-m pend disch))
         (ok?     (and (fx= pend touch-m) (fx= next-c full-m))))
    (values ok? pend next-c)))
