;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `librdmacm`-Free Authenticated RDMA/P2P Control-Plane Handshake
;;; & Multi-Peer Bucket-0 Byzantine CRDT Federation Mesh
;;; (`server/actor-protocol/features/staging-transport/control-plane-handshake.ss`,
;;;  `48.04`, `48.05`, `48.06`, `48.07`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, ZERO `librdmacm` daemon:
;;;   - Exchanges `(QPN, GID, bucket_offsets, ucan_cap_slot, mr_count, iface_name,
;;;     plane_sym, die_id, session_epoch)` directly over `:std/ensemble` mTLS/UCAN.
;;;   - Enforces fail-closed pre-RTR admission across all 3 hardware backends:
;;;       * Apple TB5 (`48.05`): `mr-count == 1`, raw `rdma_enX` admission
;;;         (`bridge0` -> `'downgraded-ip`), Hot-10 UC QP pinning / IP deflection.
;;;       * Linux RoCEv2/IB (`48.06`): single-writer `qpMutexes == 0`, valid GID/QPN,
;;;         canonical 4-bucket geometry, and optional `RDMA_WRITE_WITH_IMM`.
;;;       * Huawei Ascend (`48.07`): Plane-F isolation (`'hixl-plane-f`), 512B
;;;         alignment across all 4 bucket offsets, and quarantined-die rejection.
;;;   - Supports live mid-session UCAN revocation (invalidating compromised peer
;;;     sessions + monotonically advancing Bucket-0 & epistemic mesh epochs) and
;;;     multi-peer Bucket-0 4 KiB CRDT epidemic convergence waves.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-b0-base+
                 +staging-b1-base+
                 +staging-b2-base+
                 +staging-b3-base+
                 staging-bucket-frame-bytes)
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-epistemic-mesh
                 byzantine-epistemic-mesh?
                 byzantine-epistemic-mesh-bitset-u32
                 byzantine-epistemic-mesh-word-count
                 byzantine-mesh-revocation-epoch
                 byzantine-mesh-revoke-epoch!)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
                 bucket-zero-gossip-state
                 bucket-zero-gossip-state?
                 bucket-zero-gossip-state-rev-epoch-af
                 bucket-zero-advance-revocation-epoch!)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/plane-bridge
                 bucket-zero-pack-mesh-bitset-frame!)
        "./ensemble-wire-adapter.ss"
        "./pd-staging-handoff.ss"
        "./tri-backend-controller.ss")

(export
  (struct-out staging-handshake-offer)
  (struct-out staging-peer-session)
  (struct-out staging-control-plane-registry)
  (struct-out staging-gossip-wave-report)
  make-canonical-staging-bucket-offsets
  staging-bucket-offsets-canonical?
  staging-profile->backend-kind
  create-staging-control-plane-registry
  create-staging-control-plane-for-transport
  staging-handshake-admit-offer!
  staging-handshake-peer-session
  staging-handshake-revoke-ucan!
  staging-meshes-bitset-equal?
  staging-federation-gossip-sync-round!
  staging-control-plane-snapshot)

(defstruct staging-handshake-offer
  ((peer-did        : :string)
   (backend-kind    : :symbol)   ; 'apple-tb5 | 'linux-rocev2 | 'ascend-hixl | 'local-shm
   (iface-name      : :string)
   (qpn             : :fixnum)
   (gid-index       : :fixnum)
   (bucket-offsets  : :vector)   ; 4-element vector matching canonical arena bases
   (ucan-cap-slot   : :fixnum)
   (mr-count        : :fixnum)
   (session-epoch   : :fixnum)
   (plane-sym       : :symbol)   ; 'hixl-plane-f | 'ub-moe | 'none
   (die-id          : :fixnum)
   (ib-imm-capable? : :boolean))
  id: tao3k/kontinuum#staging-handshake-offer
  final: #t)

(defstruct staging-peer-session
  ((peer-did        : :string)
   (backend-kind    : :symbol)
   (hardware-route  : :symbol)   ; 'uc-direct | 'uc-promoted | 'downgrade-ip-bypass | 'ip-deflect | 'rocev2-uc | 'rocev2-ib-imm | 'ascend-hixl-plane-f | 'local-shm-loopback | 'revoked
   (peer-slot       : :fixnum)
   (qpn             : :fixnum)
   (gid-index       : :fixnum)
   (ucan-cap-slot   : :fixnum)
   (session-epoch   : :fixnum)
   (active?         : :boolean)
   (die-id          : :fixnum)
   (ib-imm-capable? : :boolean))
  id: tao3k/kontinuum#staging-peer-session
  final: #t)

(defstruct staging-control-plane-registry
  ((controller              : tri-backend-controller)
   (peer-sessions-ct        : ConcurrentTable)  ; peer-did -> staging-peer-session
   (peer-dids-ab            : AtomicBox)        ; lock-free list of tracked peer-dids
   (revoked-ucan-ct         : ConcurrentTable)  ; ucan-cap-slot -> #t
   (min-rev-epoch-af        : AtomicFxBox)
   (admitted-af             : AtomicFxBox)
   (downgraded-af           : AtomicFxBox)
   (rejected-af             : AtomicFxBox)
   (revoked-af              : AtomicFxBox)
   (gossip-rounds-af        : AtomicFxBox)
   (gossip-frames-admit-af  : AtomicFxBox)
   (gossip-frames-reject-af : AtomicFxBox))
  id: tao3k/kontinuum#staging-control-plane-registry
  final: #t)

(defstruct staging-gossip-wave-report
  ((rounds-run      : :fixnum)
   (frames-sent     : :fixnum)
   (frames-admitted : :fixnum)
   (frames-rejected : :fixnum)
   (converged?      : :boolean))
  id: tao3k/kontinuum#staging-gossip-wave-report
  final: #t)

;; Canonical 4-bucket offsets derived directly from `staging-arena` (zero duplication).
(def (make-canonical-staging-bucket-offsets) => :vector
  (vector +staging-b0-base+
          +staging-b1-base+
          +staging-b2-base+
          +staging-b3-base+))

(def (staging-bucket-offsets-canonical? (offs : :t)) => :boolean
  (and (vector? offs)
       (fx= (vector-length offs) 4)
       (fixnum? (vector-ref offs 0))
       (fixnum? (vector-ref offs 1))
       (fixnum? (vector-ref offs 2))
       (fixnum? (vector-ref offs 3))
       (fx= (vector-ref offs 0) +staging-b0-base+)
       (fx= (vector-ref offs 1) +staging-b1-base+)
       (fx= (vector-ref offs 2) +staging-b2-base+)
       (fx= (vector-ref offs 3) +staging-b3-base+)))

(def (staging-profile->backend-kind (profile-sym : :symbol)) => :symbol
  (case profile-sym
    ((apple-tb5 apple-tb5-librdma-uc) 'apple-tb5)
    ((linux-rocev2 linux-rocev2-libibverbs-uc) 'linux-rocev2)
    ((ascend-hixl huawei-ascend-davinci-hixl) 'ascend-hixl)
    (else 'local-shm)))

(def (create-staging-control-plane-registry
       (controller : tri-backend-controller)) => staging-control-plane-registry
  (make-staging-control-plane-registry
    controller
    (make-concurrent-table)
    (make-atomic-box '())
    (make-concurrent-table)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (create-staging-control-plane-for-transport
       (tr : staging-ensemble-wire-transport)) => staging-control-plane-registry
  (let* ((pol  (staging-ensemble-wire-transport-policy tr))
         (prof (:- (.@ pol backend-profile) :symbol))
         (qlim (:- (.@ pol qp-limit) :fixnum))
         (kind (staging-profile->backend-kind prof))
         (ctrl (create-tri-backend-controller kind qlim)))
    (create-staging-control-plane-registry ctrl)))

(def (%record-tracked-peer-did! (reg : staging-control-plane-registry) (did : :string)) => :void
  (using (r reg :- staging-control-plane-registry)
    (let lp ()
      (let ((cur (atomic-box-ref r.peer-dids-ab (memory-order acquire))))
        (unless (member did cur)
          (unless (eq? (atomic-box-compare-and-swap! r.peer-dids-ab cur (cons did cur)
                                                     (memory-order acquire-release))
                       cur)
            (lp))))))
  (void))

(def (%advance-min-rev-epoch! (reg : staging-control-plane-registry) (target : :fixnum)) => :fixnum
  (using (r reg :- staging-control-plane-registry)
    (let lp ()
      (let ((cur (atomic-fxbox-ref r.min-rev-epoch-af (memory-order acquire))))
        (if (fx<= target cur)
          cur
          (if (fx= (atomic-fxbox-compare-and-swap! r.min-rev-epoch-af cur target
                                                   (memory-order acquire-release))
                   cur)
            target
            (lp)))))))

(def (%store-peer-session!
       (reg : staging-control-plane-registry)
       (sess : staging-peer-session)) => :void
  (using (r reg :- staging-control-plane-registry)
    (let ((did (staging-peer-session-peer-did sess)))
      (concurrent-table-set! r.peer-sessions-ct did sess)
      (%record-tracked-peer-did! reg did)))
  (void))

(def (%ascend-verify-all-buckets!
       (ctrl : tri-backend-controller)
       (plane-sym : :symbol)
       (offs : :vector)
       (die-id : :fixnum)) => :symbol
  (let lp ((i 0))
    (if (fx>= i 4)
      'admitted
      (let ((rc (ascend-admit-dma-descriptor!
                  ctrl die-id plane-sym (vector-ref offs i)
                  (staging-bucket-frame-bytes i) #f)))
        (if (eq? rc 'admitted)
          (lp (fx+ i 1))
          rc)))))

;; Fail-closed pre-RTR handshake admission across Apple TB5, Linux RoCEv2/IB,
;; Huawei Ascend DaVinci HIXL, and single-machine SHM loopback.
;; Returns `(values status session-or-#f)`.
(def (staging-handshake-admit-offer!
       (reg : staging-control-plane-registry)
       (offer : staging-handshake-offer))
  (using ((r reg :- staging-control-plane-registry)
          (o offer :- staging-handshake-offer))
    (let* ((ctrl     r.controller)
           (qlim     (tri-backend-controller-qp-limit ctrl))
           (min-ep   (atomic-fxbox-ref r.min-rev-epoch-af (memory-order acquire)))
           (prior    (concurrent-table-ref r.peer-sessions-ct o.peer-did #f))
           (prior-ep (if (staging-peer-session? prior)
                       (staging-peer-session-session-epoch (:- prior staging-peer-session))
                       0)))
      (cond
        ((or (not (fx> (string-length o.peer-did) 0))
             (fx<= o.qpn 0)
             (fx< o.gid-index 0))
         (atomic-fxbox-fetch-add! r.rejected-af 1 (memory-order acquire-release))
         (values 'reject-invalid-offer #f))

        ((or (fx<= o.ucan-cap-slot 0)
             (concurrent-table-ref r.revoked-ucan-ct o.ucan-cap-slot #f))
         (atomic-fxbox-fetch-add! r.rejected-af 1 (memory-order acquire-release))
         (values 'reject-revoked-ucan #f))

        ((or (fx<= o.session-epoch min-ep)
             (fx<= o.session-epoch prior-ep))
         (atomic-fxbox-fetch-add! r.rejected-af 1 (memory-order acquire-release))
         (values 'reject-stale-epoch #f))

        ((not (fx= o.mr-count 1))
         (atomic-fxbox-fetch-add! r.rejected-af 1 (memory-order acquire-release))
         (values 'reject-mr-count-mismatch #f))

        ((not (staging-bucket-offsets-canonical? o.bucket-offsets))
         (atomic-fxbox-fetch-add! r.rejected-af 1 (memory-order acquire-release))
         (values 'reject-bucket-geometry-mismatch #f))

        (else
         (case o.backend-kind
           ((apple-tb5)
            (let ((if-rc (tb5-admit-interface! ctrl o.iface-name)))
              (if (eq? if-rc 'downgrade-ip-bypass)
                (let ((sess (make-staging-peer-session
                              o.peer-did 'apple-tb5 'downgrade-ip-bypass qlim
                              o.qpn o.gid-index o.ucan-cap-slot o.session-epoch
                              #t o.die-id #f)))
                  (%store-peer-session! reg sess)
                  (atomic-fxbox-fetch-add! r.downgraded-af 1 (memory-order acquire-release))
                  (values 'downgraded-ip sess))
                (let-values (((route slot) (tb5-resolve-peer-qp! ctrl o.peer-did)))
                  (let ((sess (make-staging-peer-session
                                o.peer-did 'apple-tb5 route slot
                                o.qpn o.gid-index o.ucan-cap-slot o.session-epoch
                                #t o.die-id #f)))
                    (%store-peer-session! reg sess)
                    (if (eq? route 'ip-deflect)
                      (begin
                        (atomic-fxbox-fetch-add! r.downgraded-af 1 (memory-order acquire-release))
                        (values 'downgraded-ip sess))
                      (begin
                        (atomic-fxbox-fetch-add! r.admitted-af 1 (memory-order acquire-release))
                        (values 'admitted sess))))))))

           ((linux-rocev2)
            (if (not (fx> (string-length o.iface-name) 0))
              (begin
                (atomic-fxbox-fetch-add! r.rejected-af 1 (memory-order acquire-release))
                (values 'reject-invalid-interface #f))
              (let* ((route (if o.ib-imm-capable? 'rocev2-ib-imm 'rocev2-uc))
                     (slot  (fxmodulo o.qpn qlim))
                     (sess  (make-staging-peer-session
                              o.peer-did 'linux-rocev2 route slot
                              o.qpn o.gid-index o.ucan-cap-slot o.session-epoch
                              #t o.die-id o.ib-imm-capable?)))
                (%store-peer-session! reg sess)
                (atomic-fxbox-fetch-add! r.admitted-af 1 (memory-order acquire-release))
                (values 'admitted sess))))

           ((ascend-hixl)
            (let ((arc (%ascend-verify-all-buckets! ctrl o.plane-sym o.bucket-offsets o.die-id)))
              (if (not (eq? arc 'admitted))
                (begin
                  (atomic-fxbox-fetch-add! r.rejected-af 1 (memory-order acquire-release))
                  (values arc #f))
                (let* ((slot (fxmodulo (fxmax 0 o.die-id) qlim))
                       (sess (make-staging-peer-session
                               o.peer-did 'ascend-hixl 'ascend-hixl-plane-f slot
                               o.qpn o.gid-index o.ucan-cap-slot o.session-epoch
                               #t o.die-id #f)))
                  (%store-peer-session! reg sess)
                  (atomic-fxbox-fetch-add! r.admitted-af 1 (memory-order acquire-release))
                  (values 'admitted sess)))))

           ((local-shm)
            (let* ((slot (fxmodulo o.qpn qlim))
                   (sess (make-staging-peer-session
                           o.peer-did 'local-shm 'local-shm-loopback slot
                           o.qpn o.gid-index o.ucan-cap-slot o.session-epoch
                           #t o.die-id #f)))
              (%store-peer-session! reg sess)
              (atomic-fxbox-fetch-add! r.admitted-af 1 (memory-order acquire-release))
              (values 'admitted sess)))

           (else
            (atomic-fxbox-fetch-add! r.rejected-af 1 (memory-order acquire-release))
            (values 'reject-unknown-backend #f))))))))

(def (staging-handshake-peer-session
       (reg : staging-control-plane-registry)
       (peer-did : :string))
  (concurrent-table-ref (staging-control-plane-registry-peer-sessions-ct reg) peer-did #f))

;; Live mid-session UCAN revocation: blacklists `ucan-slot`, invalidates all active
;; peer sessions holding it, advances `min-rev-epoch`, and fences Bucket-0 + mesh epochs.
(def (staging-handshake-revoke-ucan!
       (reg : staging-control-plane-registry)
       (ucan-slot : :fixnum)
       (new-epoch : :fixnum)
       (gossip-state-opt : :t := #f)
       (mesh-opt : :t := #f)) => :fixnum
  (using (r reg :- staging-control-plane-registry)
    (concurrent-table-set! r.revoked-ucan-ct ucan-slot #t)
    (let* ((eff-ep (%advance-min-rev-epoch! reg new-epoch))
           (dids   (atomic-box-ref r.peer-dids-ab (memory-order acquire)))
           (killed 0))
      (for-each
        (lambda (did)
          (let ((s (concurrent-table-ref r.peer-sessions-ct did #f)))
            (when (staging-peer-session? s)
              (using (ps s :- staging-peer-session)
                (when (and ps.active? (fx= ps.ucan-cap-slot ucan-slot))
                  (concurrent-table-set!
                    r.peer-sessions-ct did
                    (make-staging-peer-session
                      ps.peer-did ps.backend-kind 'revoked ps.peer-slot
                      ps.qpn ps.gid-index ps.ucan-cap-slot ps.session-epoch
                      #f ps.die-id ps.ib-imm-capable?))
                  (set! killed (fx+ killed 1)))))))
        dids)
      (when (fx> killed 0)
        (atomic-fxbox-fetch-add! r.revoked-af killed (memory-order acquire-release)))
      (let ((tgt eff-ep))
        (when (byzantine-epistemic-mesh? mesh-opt)
          (let* ((m   (:- mesh-opt byzantine-epistemic-mesh))
                 (mep (byzantine-mesh-revoke-epoch! m #f)))
            (set! tgt (fxmax tgt mep))))
        (when (bucket-zero-gossip-state? gossip-state-opt)
          (bucket-zero-advance-revocation-epoch!
            (:- gossip-state-opt bucket-zero-gossip-state) tgt)))
      killed)))

;; Exact word-for-word CRDT bitset equality across two `byzantine-epistemic-mesh` nodes.
(def (staging-meshes-bitset-equal?
       (m1 : byzantine-epistemic-mesh)
       (m2 : byzantine-epistemic-mesh)) => :boolean
  (let ((wc1 (byzantine-epistemic-mesh-word-count m1))
        (wc2 (byzantine-epistemic-mesh-word-count m2)))
    (if (not (fx= wc1 wc2))
      #f
      (let ((b1 (:- (byzantine-epistemic-mesh-bitset-u32 m1) :u32vector))
            (b2 (:- (byzantine-epistemic-mesh-bitset-u32 m2) :u32vector)))
        (let lp ((i 0))
          (cond
            ((fx>= i wc1) #t)
            ((= (u32vector-ref b1 i) (u32vector-ref b2 i)) (lp (fx+ i 1)))
            (else #f)))))))

;; Execute a multi-peer Bucket-0 4 KiB Byzantine CRDT epidemic sync wave from
;; `sender-coord` to every coordinator in `receiver-coords` (plus optional
;; red-team `adversary-frames` verified to be deterministically rejected).
(def (staging-federation-gossip-sync-round!
       (reg : staging-control-plane-registry)
       (sender-coord : pd-staging-handoff-coordinator)
       (sender-peer-did : :t)
       (receiver-coords : :list)
       (epoch-seq : :integer)
       (risk-mnats : :integer)
       (adversary-frames : :list := '())) => staging-gossip-wave-report
  (using ((r reg :- staging-control-plane-registry)
          (sc sender-coord :- pd-staging-handoff-coordinator))
    (let ((sess (and (string? sender-peer-did)
                     (concurrent-table-ref r.peer-sessions-ct sender-peer-did #f))))
      (if (or (not (byzantine-epistemic-mesh? sc.epistemic-mesh))
              (and (staging-peer-session? sess)
                   (not (staging-peer-session-active? (:- sess staging-peer-session)))))
        (begin
          (atomic-fxbox-fetch-add! r.gossip-frames-reject-af 1 (memory-order acquire-release))
          (make-staging-gossip-wave-report 0 0 0 1 #f))
        (let* ((smesh    (:- sc.epistemic-mesh byzantine-epistemic-mesh))
               (pslot    (if (staging-peer-session? sess)
                           (staging-peer-session-peer-slot (:- sess staging-peer-session))
                           0))
               (uslot    (if (staging-peer-session? sess)
                           (staging-peer-session-ucan-cap-slot (:- sess staging-peer-session))
                           1))
               (reg-ep   (atomic-fxbox-ref r.min-rev-epoch-af (memory-order acquire)))
               (sg-ep    (if (bucket-zero-gossip-state? sc.gossip-state)
                           (atomic-fxbox-ref
                             (bucket-zero-gossip-state-rev-epoch-af
                               (:- sc.gossip-state bucket-zero-gossip-state))
                             (memory-order acquire))
                           0))
               (min-ep   (fxmax reg-ep sg-ep))
               (sent     0)
               (admitted 0)
               (rejected 0))
          (let-values (((scratch pooled?) (pd-staging-acquire-gossip-scratch! sender-coord)))
            (try
              (bucket-zero-pack-mesh-bitset-frame!
                scratch 0 smesh pslot uslot epoch-seq risk-mnats min-ep)
              (for-each
                (lambda (rcoord)
                  (let ((rc (pd-staging-admit-gossip-frame! rcoord scratch 0 min-ep)))
                    (set! sent (fx+ sent 1))
                    (if (eq? rc 'admitted)
                      (set! admitted (fx+ admitted 1))
                      (set! rejected (fx+ rejected 1))))
                  (for-each
                    (lambda (adv-frame)
                      (let ((arc (pd-staging-admit-gossip-frame! rcoord adv-frame 0 min-ep)))
                        (set! sent (fx+ sent 1))
                        (if (eq? arc 'admitted)
                          (set! admitted (fx+ admitted 1))
                          (set! rejected (fx+ rejected 1)))))
                    adversary-frames))
                receiver-coords)
              (finally
                (when pooled?
                  (pd-staging-release-gossip-scratch! sender-coord scratch)))))
          (atomic-fxbox-fetch-add! r.gossip-rounds-af 1 (memory-order acquire-release))
          (when (fx> admitted 0)
            (atomic-fxbox-fetch-add! r.gossip-frames-admit-af admitted (memory-order acquire-release)))
          (when (fx> rejected 0)
            (atomic-fxbox-fetch-add! r.gossip-frames-reject-af rejected (memory-order acquire-release)))
          (let ((conv?
                 (let lp ((xs receiver-coords))
                   (if (null? xs)
                     #t
                     (let ((rm (pd-staging-handoff-coordinator-epistemic-mesh (car xs))))
                       (if (and (byzantine-epistemic-mesh? rm)
                                (staging-meshes-bitset-equal? smesh (:- rm byzantine-epistemic-mesh)))
                         (lp (cdr xs))
                         #f))))))
            (make-staging-gossip-wave-report 1 sent admitted rejected conv?)))))))

(def (staging-control-plane-snapshot (reg : staging-control-plane-registry)) => :list
  (using (r reg :- staging-control-plane-registry)
    (let* ((dids   (atomic-box-ref r.peer-dids-ab (memory-order acquire)))
           (active (let lp ((xs dids) (n 0))
                     (if (null? xs)
                       n
                       (let ((s (concurrent-table-ref r.peer-sessions-ct (car xs) #f)))
                         (lp (cdr xs)
                             (if (and (staging-peer-session? s)
                                      (staging-peer-session-active? (:- s staging-peer-session)))
                               (fx+ n 1)
                               n)))))))
      `((admitted-sessions      . ,(atomic-fxbox-ref r.admitted-af (memory-order acquire)))
        (downgraded-sessions    . ,(atomic-fxbox-ref r.downgraded-af (memory-order acquire)))
        (rejected-offers        . ,(atomic-fxbox-ref r.rejected-af (memory-order acquire)))
        (revoked-sessions       . ,(atomic-fxbox-ref r.revoked-af (memory-order acquire)))
        (active-sessions        . ,active)
        (tracked-peers          . ,(length dids))
        (min-revocation-epoch   . ,(atomic-fxbox-ref r.min-rev-epoch-af (memory-order acquire)))
        (gossip-rounds          . ,(atomic-fxbox-ref r.gossip-rounds-af (memory-order acquire)))
        (gossip-frames-admitted . ,(atomic-fxbox-ref r.gossip-frames-admit-af (memory-order acquire)))
        (gossip-frames-rejected . ,(atomic-fxbox-ref r.gossip-frames-reject-af (memory-order acquire)))
        (tri-backend            . ,(tri-backend-controller-snapshot r.controller))))))
