;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Auto-Topology Mesh Bootstrap & Bucket-0 Epidemic Gossip Cadence Stage
;;; (`server/actor-protocol/features/staging-transport/federation-gossip-cadence.ss`,
;;;  `48.04`, `48.05`, `48.06`, `48.07`).
;;;
;;; Composes directly with `CadenceOrchestratorProto.` / `CadenceStageProto.`
;;; (zero polling sleeps, zero OS mutexes, zero C/FFI, `final: #t` structs):
;;;   1. Auto-Topology Handshake Bootstrap: discovers newly connected or
;;;      configured mTLS peers (`KONTINUUM_ENSEMBLE_FEDERATED_PEERS` union
;;;      `ensemble-host-connected-peer-dids`) not yet admitted into the
;;;      `staging-federation-session` and dispatches `ensemble-bootstrap-staging-peer!`
;;;      at most once per control-plane epoch per peer (zero offer storms).
;;;   2. Live Bucket-0 4 KiB CRDT Epidemic Gossip over mTLS (`"staging-gossip-v1"`):
;;;      packs the local `byzantine-epistemic-mesh` / `bucket-zero-gossip-state`
;;;      bitset + monotonic revocation epoch into the exact canonical 4 KiB
;;;      `KWAV` Bucket-0 frame and broadcasts it exclusively to authenticated
;;;      connected peers (Law-3 Fail-Closed + Super-Byzantine zero-authority).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .mix .o)
        (only-in :tao3k/kontinuum/std/protocols/objects CadenceStageProto.)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 staging-bucket-frame-bytes)
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-epistemic-mesh
                 byzantine-epistemic-mesh?
                 byzantine-mesh-revocation-epoch)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
                 bucket-zero-gossip-state
                 bucket-zero-gossip-state?
                 bucket-zero-gossip-state-bitset-u32
                 bucket-zero-gossip-state-word-count
                 bucket-zero-gossip-state-rev-epoch-af
                 bucket-zero-pack-crdt-frame!)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/plane-bridge
                 bucket-zero-pack-mesh-bitset-frame!)
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        "./nm-async-scheduler.ss"
        "./pd-staging-handoff.ss"
        "./tri-backend-controller.ss"
        "./control-plane-handshake.ss"
        "./federation-session.ss"
        "./hardware-capability-probe.ss"
        "./ensemble-control-actor.ss")

(export
  (struct-out staging-federation-cadence-state)
  pack-federation-bucket-zero-gossip-frame
  ensemble-publish-staging-gossip!
  create-staging-federation-cadence-state
  staging-federation-cadence-tick!
  make-staging-federation-cadence-stage
  staging-federation-cadence-snapshot)

(defstruct staging-federation-cadence-state
  ((ehost                : ensemble-actor-host)
   (federation-session   : staging-federation-session)
   (local-hw-cap         : :t)              ; `staging-hardware-capability` or `#f`
   (static-peers         : :list)           ; list of configured peer DID strings
   (actor-name           : :string)
   (local-ucan-slot      : :fixnum)
   (gossip-risk-mnats    : :fixnum)
   (bootstrap-attempt-ct : ConcurrentTable) ; peer-did -> max attempted offer epoch
   (ticks-af             : AtomicFxBox)
   (bootstraps-sent-af   : AtomicFxBox)
   (gossip-rounds-af     : AtomicFxBox)
   (gossip-frames-af     : AtomicFxBox)
   (send-faults-af       : AtomicFxBox)
   (epoch-seq-af         : AtomicFxBox)
   (async-harvested-af   : AtomicFxBox))
  id: tao3k/kontinuum#staging-federation-cadence-state
  final: #t)

(def (%dedup-nonempty-dids (xs : :list) (exclude-did : :string)) => :list
  (let ((seen (make-hash-table)))
    (let lp ((rest xs) (acc '() :- :list))
      => :list
      (if (null? rest)
        (reverse acc)
        (let ((d (car rest)))
          (if (and (string? d)
                   (fx> (string-length d) 0)
                   (not (string=? d exclude-did))
                   (not (hash-key? seen d)))
            (begin
              (hash-put! seen d #t)
              (lp (cdr rest) (cons d acc)))
            (lp (cdr rest) acc)))))))

(def (%effective-federation-epoch (fsess : staging-federation-session)) => :fixnum
  (let* ((cp    (staging-federation-session-control-plane fsess))
         (coord (staging-federation-session-coordinator fsess))
         (cp-ep (atomic-fxbox-ref
                  (staging-control-plane-registry-min-rev-epoch-af cp)
                  (memory-order acquire)))
         (gs    (pd-staging-handoff-coordinator-gossip-state coord))
         (mesh  (pd-staging-handoff-coordinator-epistemic-mesh coord))
         (gs-ep (if (bucket-zero-gossip-state? gs)
                  (atomic-fxbox-ref
                    (bucket-zero-gossip-state-rev-epoch-af (:- gs bucket-zero-gossip-state))
                    (memory-order acquire))
                  0))
         (m-ep  (if (byzantine-epistemic-mesh? mesh)
                  (byzantine-mesh-revocation-epoch (:- mesh byzantine-epistemic-mesh))
                  0)))
    (fxmax 1 (fxmax cp-ep (fxmax gs-ep m-ep)))))

;; Pack a fresh 4 KiB Bucket-0 `KWAV` CRDT gossip frame from `fsess`'s coordinator
;; (`byzantine-epistemic-mesh` preferred, fallback to `bucket-zero-gossip-state`).
;; Returns the 4096-byte `u8vector` on success, or `#f` if no gossip state is attached.
(def (pack-federation-bucket-zero-gossip-frame
       (fsess : staging-federation-session)
       (epoch-seq : :integer)
       risk-mnats: (risk-mnats : :integer := 10)
       ucan-slot: (ucan-slot : :fixnum := 1)
       peer-slot: (peer-slot : :fixnum := 0)
       peer-votes-field: (peer-votes-field : :fixnum := 0)
       merkle-spine-lo: (merkle-spine-lo : :integer := 0)
       merkle-dirty-lo: (merkle-dirty-lo : :integer := 0))
  (let* ((coord  (staging-federation-session-coordinator fsess))
         (mesh   (pd-staging-handoff-coordinator-epistemic-mesh coord))
         (gs     (pd-staging-handoff-coordinator-gossip-state coord))
         (eff-ep (%effective-federation-epoch fsess)))
    (cond
      ((byzantine-epistemic-mesh? mesh)
       (let* ((buf (make-u8vector (staging-bucket-frame-bytes 0) 0))
              (len (bucket-zero-pack-mesh-bitset-frame!
                     buf 0 (:- mesh byzantine-epistemic-mesh)
                     peer-slot ucan-slot epoch-seq risk-mnats eff-ep
                     peer-votes-field merkle-spine-lo merkle-dirty-lo)))
         (and (fx> len 0) buf)))
      ((bucket-zero-gossip-state? gs)
       (let* ((g   (:- gs bucket-zero-gossip-state))
              (buf (make-u8vector (staging-bucket-frame-bytes 0) 0))
              (len (bucket-zero-pack-crdt-frame!
                     buf 0
                     (bucket-zero-gossip-state-bitset-u32 g)
                     (bucket-zero-gossip-state-word-count g)
                     eff-ep peer-slot ucan-slot epoch-seq risk-mnats
                     peer-votes-field merkle-spine-lo merkle-dirty-lo)))
         (and (fx> len 0) buf)))
      (else #f))))

;; Broadcast a canonical 4 KiB Bucket-0 `KWAV` CRDT gossip frame over encrypted mTLS
;; (`"staging-gossip-v1"`). By default (`require-auth?: #t`) sends ONLY to peers
;; that are actively authenticated in `fsess`.
(def (ensemble-publish-staging-gossip!
       (ehost : ensemble-actor-host)
       (fsess : staging-federation-session)
       peer-dids: (peer-dids : :t := #f)
       epoch-seq: (epoch-seq : :integer := 1)
       risk-mnats: (risk-mnats : :integer := 10)
       ucan-slot: (ucan-slot : :fixnum := 1)
       peer-votes-field: (peer-votes-field : :fixnum := 0)
       require-auth?: (require-auth? : :boolean := #t)
       actor-name: (actor-name : :string := +staging-control-actor-default-name+)) => :fixnum
  (let* ((ldid       (staging-federation-session-local-did fsess))
         (raw-peers  (if (list? peer-dids)
                       peer-dids
                       (ensemble-host-connected-peer-dids ehost)))
         (candidates (%dedup-nonempty-dids raw-peers ldid))
         (targets    (if require-auth?
                       (filter (lambda (d) (federation-peer-authenticated? fsess d))
                               candidates)
                       candidates)))
    (if (null? targets)
      0
      (let ((frame (pack-federation-bucket-zero-gossip-frame
                     fsess epoch-seq
                     risk-mnats: risk-mnats
                     ucan-slot: ucan-slot
                     peer-votes-field: peer-votes-field)))
        (if (not (u8vector? frame))
          0
          (let ((sent 0))
            (for-each
              (lambda (pdid)
                (ensemble-host-send-raw-slab!
                  ehost pdid actor-name +staging-gossip-wire-tag+ 0 0 frame)
                (set! sent (fx+ sent 1)))
              targets)
            sent))))))

(def (create-staging-federation-cadence-state
       (ehost : ensemble-actor-host)
       (fsess : staging-federation-session)
       local-hw-cap: (local-hw-cap : :t := #f)
       static-peers: (static-peers : :list := '())
       actor-name: (actor-name : :string := +staging-control-actor-default-name+)
       local-ucan-slot: (local-ucan-slot : :fixnum := 1)
       gossip-risk-mnats: (gossip-risk-mnats : :fixnum := 10)) => staging-federation-cadence-state
  (make-staging-federation-cadence-state
    ehost
    fsess
    local-hw-cap
    static-peers
    actor-name
    local-ucan-slot
    gossip-risk-mnats
    (make-concurrent-table 64 equal? equal?-hash)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 0)))

;; Execute one non-blocking auto-topology bootstrap + Bucket-0 epidemic gossip tick.
;; Returns `(values bootstraps-sent gossip-frames-sent)`.
(def (staging-federation-cadence-tick!
       (st : staging-federation-cadence-state))
  (using (s st :- staging-federation-cadence-state)
    (atomic-fxbox-fetch-add! s.ticks-af 1 (memory-order acquire-release))
    (let* ((ldid       (staging-federation-session-local-did s.federation-session))
           (eff-ep     (%effective-federation-epoch s.federation-session))
           (offer-ep   (fx+ eff-ep 1))
           (connected  (ensemble-host-connected-peer-dids s.ehost))
           (candidates (%dedup-nonempty-dids (append s.static-peers connected) ldid))
           (boot-sent  0)
           (goss-sent  0))
      ;; 1. Auto-topology mTLS Offer bootstrap (at most once per peer per offer-ep)
      (when (staging-hardware-capability? s.local-hw-cap)
        (let ((to-bootstrap
               (filter
                 (lambda (pdid)
                   (and (not (federation-peer-authenticated? s.federation-session pdid))
                        (fx< (concurrent-table-ref s.bootstrap-attempt-ct pdid 0) offer-ep)))
                 candidates)))
          (for-each
            (lambda (pdid)
              (concurrent-table-set! s.bootstrap-attempt-ct pdid offer-ep)
              (with-catch
                (lambda (_e)
                  (atomic-fxbox-fetch-add! s.send-faults-af 1 (memory-order acquire-release))
                  (void))
                (lambda ()
                  (let-values (((sent _offer)
                                (ensemble-bootstrap-staging-peer!
                                  s.ehost (list pdid) ldid
                                  (:- s.local-hw-cap staging-hardware-capability)
                                  ucan-cap-slot: s.local-ucan-slot
                                  session-epoch: offer-ep
                                  actor-name: s.actor-name)))
                    (when (fx> sent 0)
                      (set! boot-sent (fx+ boot-sent sent)))))))
            to-bootstrap)))
      (when (fx> boot-sent 0)
        (atomic-fxbox-fetch-add! s.bootstraps-sent-af boot-sent (memory-order acquire-release)))
      ;; 2. Live Bucket-0 4 KiB CRDT epidemic gossip to authenticated connected peers
      (let ((auth-peers
             (filter (lambda (d) (federation-peer-authenticated? s.federation-session d))
                     (%dedup-nonempty-dids connected ldid))))
        (when (pair? auth-peers)
          (let ((seq (atomic-fxbox-fetch-add! s.epoch-seq-af 1 (memory-order acquire-release))))
            (with-catch
              (lambda (_e)
                (atomic-fxbox-fetch-add! s.send-faults-af 1 (memory-order acquire-release))
                (void))
              (lambda ()
                (let ((sent (ensemble-publish-staging-gossip!
                              s.ehost s.federation-session
                              peer-dids: auth-peers
                              epoch-seq: seq
                              risk-mnats: s.gossip-risk-mnats
                              ucan-slot: s.local-ucan-slot
                              require-auth?: #t
                              actor-name: s.actor-name)))
                  (when (fx> sent 0)
                    (set! goss-sent sent)
                    (atomic-fxbox-fetch-add! s.gossip-rounds-af 1 (memory-order acquire-release))
                    (atomic-fxbox-fetch-add! s.gossip-frames-af sent (memory-order acquire-release)))))))))
      ;; 3. Flush any pending Roofline-coalesced RoCEv2 WRs + bounded 120Hz VSync harvest
      (let* ((cp    (staging-federation-session-control-plane s.federation-session))
             (coord (staging-federation-session-coordinator s.federation-session))
             (sched (pd-staging-handoff-scheduler coord))
             (vguard (pd-staging-handoff-coordinator-vsync-guard coord)))
        (roce-flush-pending-doorbell! (staging-control-plane-registry-controller cp))
        (let ((harv (staging-nm-scheduler-harvest-quantum! sched vguard)))
          (when (fx> harv 0)
            (atomic-fxbox-fetch-add! s.async-harvested-af harv (memory-order acquire-release)))))
      (values boot-sent goss-sent))))

(def (staging-federation-cadence-snapshot
       (st : staging-federation-cadence-state)) => :list
  (using (s st :- staging-federation-cadence-state)
    `((ticks              . ,(atomic-fxbox-ref s.ticks-af (memory-order acquire)))
      (bootstraps-sent    . ,(atomic-fxbox-ref s.bootstraps-sent-af (memory-order acquire)))
      (gossip-rounds      . ,(atomic-fxbox-ref s.gossip-rounds-af (memory-order acquire)))
      (gossip-frames-sent . ,(atomic-fxbox-ref s.gossip-frames-af (memory-order acquire)))
      (send-faults        . ,(atomic-fxbox-ref s.send-faults-af (memory-order acquire)))
      (async-harvested    . ,(atomic-fxbox-ref s.async-harvested-af (memory-order acquire)))
      (static-peer-count  . ,(length s.static-peers)))))

;; Build a composable `CadenceStageProto.` stage backed by `st` (zero polling sleeps).
(def (make-staging-federation-cadence-stage
       (st : staging-federation-cadence-state)
       stage-name: (stage-name : :symbol := 'staging-federation-cadence)
       trigger-every: (trigger-every : :fixnum := 1))
  (.mix (.o name: stage-name
            trigger-every: trigger-every
            state: st
            .on-fire!: (lambda (_ctx)
                         (staging-federation-cadence-tick! st)
                         (void))
            .snapshot: (lambda ()
                         (staging-federation-cadence-snapshot st))
            .shutdown!: (lambda () (void)))
        CadenceStageProto.))
