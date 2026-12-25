;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Encrypted mTLS Staging Control-Plane Actor & Wire Codec
;;; (`server/actor-protocol/features/staging-transport/ensemble-control-actor.ss`,
;;;  `48.04`, `48.05`, `48.06`, `48.07`).
;;;
;;; Replaces `librdmacm` / unauthenticated TCP sidebands completely with
;;; Kontinuum's native Ed25519/UCAN mTLS `:std/ensemble/network` raw-slab
;;; event-burst actor (`spawn-event-burst-actor!`, zero polling sleeps):
;;;   - `"staging-offer-v1"`:  Canonical JSON handshake offer decoded fail-closed
;;;     and admitted through `federation-admit-peer-offer!`.
;;;   - `"staging-revoke-v1"`: Canonical JSON revocation/failover trigger decoded
;;;     fail-closed and executed via `federation-failover-and-revoke-cascade!`.
;;;   - Malformed JSON, invalid backend/plane enums, non-4-element offsets,
;;;     non-positive epochs, or unknown slab tags are dropped fail-closed with
;;;     zero mutation to the 32 MiB Universal Staging Ring.
;;;
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, `final: #t` structs.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 staging-bucket-frame-bytes)
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        "./pd-staging-handoff.ss"
        "./control-plane-handshake.ss"
        "./federation-session.ss"
        "./hardware-capability-probe.ss")

(export
  +staging-control-actor-default-name+
  +staging-offer-wire-tag+
  +staging-offer-ack-wire-tag+
  +staging-revoke-wire-tag+
  +staging-gossip-wire-tag+
  (struct-out staging-revoke-notice)
  (struct-out staging-control-actor)
  staging-offer->json-bytes
  json-bytes->staging-offer
  staging-revoke->json-bytes
  json-bytes->staging-revoke
  ensemble-publish-staging-offer!
  ensemble-bootstrap-staging-peer!
  ensemble-publish-staging-revoke!
  spawn-staging-control-actor!
  attach-staging-disconnect-failover-hook!
  stop-staging-control-actor!
  staging-control-actor-snapshot)

(def +staging-control-actor-default-name+ "staging-control-plane")
(def +staging-offer-wire-tag+             "staging-offer-v1")
(def +staging-offer-ack-wire-tag+         "staging-offer-ack-v1")
(def +staging-revoke-wire-tag+            "staging-revoke-v1")
(def +staging-gossip-wire-tag+            "staging-gossip-v1")

(def %staging-ctrl-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(defstruct staging-revoke-notice
  ((failed-peer-did : :string)
   (new-epoch       : :fixnum)
   (acl-code        : :t)       ; fixnum or `#f`
   (die-id          : :t))      ; fixnum or `#f`
  id: tao3k/kontinuum#staging-revoke-notice
  final: #t)

(defstruct staging-control-actor
  ((actor-name              : :string)
   (federation-session      : staging-federation-session)
   (burst-actor             : event-burst-actor)
   (local-hw-cap            : :t)              ; `staging-hardware-capability` or `#f`
   (reciprocated-epoch-ct   : ConcurrentTable) ; peer-did -> max reciprocated epoch
   (stopped-af              : AtomicFxBox)
   (offers-rx-af            : AtomicFxBox)
   (offers-admit-af         : AtomicFxBox)
   (offers-reject-af        : AtomicFxBox)
   (offers-recip-af         : AtomicFxBox)
   (revokes-applied-af      : AtomicFxBox)
   (disconnect-failovers-af : AtomicFxBox)
   (revokes-broadcast-af    : AtomicFxBox)
   (gossip-admitted-af      : AtomicFxBox)
   (gossip-rejected-af      : AtomicFxBox)
   (malformed-af            : AtomicFxBox)
   (unknown-tag-af          : AtomicFxBox))
  id: tao3k/kontinuum#staging-control-actor
  final: #t)

(def (%parse-backend-sym s)
  (and (string? s)
       (cond
         ((string=? s "apple-tb5")    'apple-tb5)
         ((string=? s "linux-rocev2") 'linux-rocev2)
         ((string=? s "ascend-hixl")  'ascend-hixl)
         ((string=? s "local-shm")    'local-shm)
         (else #f))))

(def (%parse-plane-sym s)
  (and (string? s)
       (cond
         ((string=? s "hixl-plane-f") 'hixl-plane-f)
         ((string=? s "ub-moe")       'ub-moe)
         ((string=? s "none")         'none)
         (else #f))))

(def (%list->offset-vec xs)
  (and (list? xs)
       (fx= (length xs) 4)
       (let ((v0 (car xs))
             (v1 (cadr xs))
             (v2 (caddr xs))
             (v3 (cadddr xs)))
         (and (fixnum? v0) (fixnum? v1) (fixnum? v2) (fixnum? v3)
              (vector v0 v1 v2 v3)))))

(def (%json-bytes->hash (raw : :u8vector))
  (with-catch
    (lambda (_e) #f)
    (lambda ()
      (let* ((s  (bytes->string raw))
             (ip (open-input-string s))
             (h  (read-json ip %staging-ctrl-json-opts)))
        (and (hash-table? h) h)))))

(def (staging-offer->json-bytes (offer : staging-handshake-offer)) => :u8vector
  (using (o offer :- staging-handshake-offer)
    (let ((sp (open-output-string)))
      (write-json sp
        (hash ("peer_did"       o.peer-did)
              ("backend_kind"   (symbol->string o.backend-kind))
              ("iface_name"     o.iface-name)
              ("qpn"            o.qpn)
              ("gid_index"      o.gid-index)
              ("bucket_offsets" (vector->list o.bucket-offsets))
              ("ucan_cap_slot"  o.ucan-cap-slot)
              ("mr_count"       o.mr-count)
              ("session_epoch"  o.session-epoch)
              ("plane_sym"      (symbol->string o.plane-sym))
              ("die_id"         o.die-id)
              ("ib_imm_capable" o.ib-imm-capable?)))
      (string->bytes (get-output-string sp)))))

(def (json-bytes->staging-offer (raw : :u8vector))
  (let ((h (%json-bytes->hash raw)))
    (and h
         (let* ((peer-did  (hash-get h "peer_did"))
                (bk        (%parse-backend-sym (hash-get h "backend_kind")))
                (iface     (hash-get h "iface_name"))
                (qpn       (hash-get h "qpn"))
                (gid       (hash-get h "gid_index"))
                (offs      (%list->offset-vec (hash-get h "bucket_offsets")))
                (uslot     (hash-get h "ucan_cap_slot"))
                (mrc       (hash-get h "mr_count"))
                (ep        (hash-get h "session_epoch"))
                (psym      (%parse-plane-sym (hash-get h "plane_sym")))
                (die       (hash-get h "die_id"))
                (ib-imm?   (hash-get h "ib_imm_capable")))
           (and (string? peer-did) (fx> (string-length peer-did) 0)
                bk
                (string? iface)
                (fixnum? qpn)
                (fixnum? gid)
                offs
                (fixnum? uslot)
                (fixnum? mrc)
                (fixnum? ep)
                psym
                (fixnum? die)
                (boolean? ib-imm?)
                (make-staging-handshake-offer
                  peer-did bk iface qpn gid offs uslot mrc ep psym die ib-imm?))))))

(def (staging-revoke->json-bytes
       (failed-peer-did : :string)
       (new-epoch : :fixnum)
       acl-code: (acl-code : :t := #f)
       die-id: (die-id : :t := #f)) => :u8vector
  (let ((sp (open-output-string))
        (h  (hash ("failed_peer_did" failed-peer-did)
                  ("new_epoch"       new-epoch))))
    (when (fixnum? acl-code)
      (hash-put! h "acl_code" acl-code))
    (when (fixnum? die-id)
      (hash-put! h "die_id" die-id))
    (write-json sp h)
    (string->bytes (get-output-string sp))))

(def (json-bytes->staging-revoke (raw : :u8vector))
  (let ((h (%json-bytes->hash raw)))
    (and h
         (let ((peer-did (hash-get h "failed_peer_did"))
               (ep       (hash-get h "new_epoch"))
               (acl      (hash-get h "acl_code"))
               (die      (hash-get h "die_id")))
           (and (string? peer-did) (fx> (string-length peer-did) 0)
                (fixnum? ep) (fx> ep 0)
                (or (not acl) (fixnum? acl))
                (or (not die) (fixnum? die))
                (make-staging-revoke-notice peer-did ep acl die))))))

(def (ensemble-publish-staging-offer!
       (ehost : ensemble-actor-host)
       (peer-dids : :list)
       (offer : staging-handshake-offer)
       actor-name: (actor-name : :string := +staging-control-actor-default-name+)) => :fixnum
  (let ((raw  (staging-offer->json-bytes offer))
        (sent 0))
    (for-each
      (lambda (pdid)
        (when (and (string? pdid) (fx> (string-length pdid) 0))
          (ensemble-host-send-raw-slab! ehost pdid actor-name +staging-offer-wire-tag+ 0 0 raw)
          (set! sent (fx+ sent 1))))
      peer-dids)
    sent))

;; Zero-config mTLS peer bootstrap: synthesize canonical offer from probed hardware
;; capability and broadcast it immediately over encrypted `:std/ensemble/network`.
;; Returns `(values sent-count synthesized-offer)`.
(def (ensemble-bootstrap-staging-peer!
       (ehost : ensemble-actor-host)
       (peer-dids : :list)
       (local-did : :string)
       (hw-cap : staging-hardware-capability)
       ucan-cap-slot: (ucan-cap-slot : :fixnum := 1)
       session-epoch: (session-epoch : :fixnum := 1)
       actor-name: (actor-name : :string := +staging-control-actor-default-name+))
  (let* ((offer (synthesize-local-staging-offer
                  local-did hw-cap
                  ucan-cap-slot: ucan-cap-slot
                  session-epoch: session-epoch))
         (sent  (ensemble-publish-staging-offer!
                  ehost peer-dids offer actor-name: actor-name)))
    (values sent offer)))

(def (ensemble-publish-staging-revoke!
       (ehost : ensemble-actor-host)
       (peer-dids : :list)
       (failed-peer-did : :string)
       (new-epoch : :fixnum)
       acl-code: (acl-code : :t := #f)
       die-id: (die-id : :t := #f)
       actor-name: (actor-name : :string := +staging-control-actor-default-name+)) => :fixnum
  (let ((raw  (staging-revoke->json-bytes
                failed-peer-did new-epoch acl-code: acl-code die-id: die-id))
        (sent 0))
    (for-each
      (lambda (pdid)
        (when (and (string? pdid) (fx> (string-length pdid) 0))
          (ensemble-host-send-raw-slab! ehost pdid actor-name +staging-revoke-wire-tag+ 0 0 raw)
          (set! sent (fx+ sent 1))))
      peer-dids)
    sent))

(def (%maybe-reciprocate-staging-offer!
       (ehost : ensemble-actor-host)
       (fsess : staging-federation-session)
       (actor-name : :string)
       (local-hw-cap : :t)
       (local-ucan-slot : :fixnum)
       (recip-ct : ConcurrentTable)
       (offers-recip-af : AtomicFxBox)
       (sess : staging-peer-session)) => :boolean
  (if (not (staging-hardware-capability? local-hw-cap))
    #f
    (let ((p-did (staging-peer-session-peer-did sess))
          (l-did (staging-federation-session-local-did fsess))
          (s-ep  (staging-peer-session-session-epoch sess)))
      (if (or (string=? p-did l-did)
              (fx>= (concurrent-table-ref recip-ct p-did 0) s-ep))
        #f
        (begin
          (concurrent-table-set! recip-ct p-did s-ep)
          (with-catch
            (lambda (_e) #f)
            (lambda ()
              (let* ((local-offer (synthesize-local-staging-offer
                                    l-did
                                    (:- local-hw-cap staging-hardware-capability)
                                    ucan-cap-slot: local-ucan-slot
                                    session-epoch: s-ep))
                     (raw         (staging-offer->json-bytes local-offer)))
                (ensemble-host-send-raw-slab!
                  ehost p-did actor-name +staging-offer-ack-wire-tag+ 0 0 raw)
                (atomic-fxbox-fetch-add! offers-recip-af 1 (memory-order acquire-release))
                #t))))))))

(def (spawn-staging-control-actor!
       (ehost : ensemble-actor-host)
       (fsess : staging-federation-session)
       actor-name: (actor-name : :string := +staging-control-actor-default-name+)
       local-hw-cap: (local-hw-cap : :t := #f)
       local-ucan-slot: (local-ucan-slot : :fixnum := 1)
       on-event!: (on-event! : :t := #f)) => staging-control-actor
  (let* ((ah          (ensemble-host-actor-host ehost))
         (recip-ct    (make-concurrent-table 64 equal? equal?-hash))
         (stopped-af  (make-atomic-fxbox 0))
         (offers-rx   (make-atomic-fxbox 0))
         (offers-ok   (make-atomic-fxbox 0))
         (offers-rej  (make-atomic-fxbox 0))
         (offers-rec  (make-atomic-fxbox 0))
         (revokes-ok  (make-atomic-fxbox 0))
         (disc-fo     (make-atomic-fxbox 0))
         (rev-bcast   (make-atomic-fxbox 0))
         (gossip-ok   (make-atomic-fxbox 0))
         (gossip-rej  (make-atomic-fxbox 0))
         (malformed   (make-atomic-fxbox 0))
         (unknown-tag (make-atomic-fxbox 0))
         (bact
          (spawn-event-burst-actor!
            'kont-staging-control-plane
            (lambda (msg)
              (when (and msg (raw-slab-message? msg))
                (let ((tag (raw-slab-tag msg))
                      (raw (raw-slab-bytes msg)))
                  (cond
                    ((or (string=? tag +staging-offer-wire-tag+)
                         (string=? tag +staging-offer-ack-wire-tag+))
                     (let ((is-ack? (string=? tag +staging-offer-ack-wire-tag+)))
                       (atomic-fxbox-fetch-add! offers-rx 1 (memory-order acquire-release))
                       (let ((offer (json-bytes->staging-offer raw)))
                         (if (not (staging-handshake-offer? offer))
                           (atomic-fxbox-fetch-add! malformed 1 (memory-order acquire-release))
                           (let-values (((st sess) (federation-admit-peer-offer! fsess offer)))
                             (if (staging-peer-session? sess)
                               (begin
                                 (atomic-fxbox-fetch-add! offers-ok 1 (memory-order acquire-release))
                                 (unless is-ack?
                                   (%maybe-reciprocate-staging-offer!
                                     ehost fsess actor-name local-hw-cap local-ucan-slot
                                     recip-ct offers-rec (:- sess staging-peer-session))))
                               (atomic-fxbox-fetch-add! offers-rej 1 (memory-order acquire-release)))
                             (when (procedure? on-event!)
                               (on-event! (if is-ack? 'offer-ack 'offer) (cons st sess))))))))
                    ((string=? tag +staging-revoke-wire-tag+)
                     (let ((notice (json-bytes->staging-revoke raw)))
                       (if (not (staging-revoke-notice? notice))
                         (atomic-fxbox-fetch-add! malformed 1 (memory-order acquire-release))
                         (using (n notice :- staging-revoke-notice)
                           (let ((rep (federation-failover-and-revoke-cascade!
                                        fsess n.failed-peer-did n.new-epoch '()
                                        acl-code: n.acl-code
                                        die-id-override: n.die-id)))
                             (atomic-fxbox-fetch-add! revokes-ok 1 (memory-order acquire-release))
                             (when (procedure? on-event!)
                               (on-event! 'revoke rep)))))))
                    ((string=? tag +staging-gossip-wire-tag+)
                     (let ((sender-did (raw-slab-peer-did msg)))
                       (cond
                         ((not (and (string? sender-did)
                                    (fx> (string-length sender-did) 0)
                                    (federation-peer-authenticated? fsess sender-did)))
                          (atomic-fxbox-fetch-add! gossip-rej 1 (memory-order acquire-release))
                          (when (procedure? on-event!)
                            (on-event! 'gossip (cons sender-did 'unauthenticated-peer))))
                         ((fx< (u8vector-length raw) (staging-bucket-frame-bytes 0))
                          (atomic-fxbox-fetch-add! malformed 1 (memory-order acquire-release)))
                         (else
                          (let* ((cp     (staging-federation-session-control-plane fsess))
                                 (min-ep (atomic-fxbox-ref
                                           (staging-control-plane-registry-min-rev-epoch-af cp)
                                           (memory-order acquire)))
                                 (rc     (pd-staging-admit-gossip-frame!
                                           (staging-federation-session-coordinator fsess)
                                           raw 0 min-ep)))
                            (if (eq? rc 'admitted)
                              (atomic-fxbox-fetch-add! gossip-ok 1 (memory-order acquire-release))
                              (atomic-fxbox-fetch-add! gossip-rej 1 (memory-order acquire-release)))
                            (when (procedure? on-event!)
                              (on-event! 'gossip (cons sender-did rc))))))))
                    (else
                     (atomic-fxbox-fetch-add! unknown-tag 1 (memory-order acquire-release)))))))
            actor-host: ah
            register-name: actor-name)))
    (make-staging-control-actor
      actor-name fsess bact local-hw-cap recip-ct stopped-af
      offers-rx offers-ok offers-rej offers-rec revokes-ok disc-fo rev-bcast
      gossip-ok gossip-rej malformed unknown-tag)))

;; Attach a live mTLS peer-disconnect failover cascade hook to `ehost`:
;;   1. Fires only while `ctrl` is active and `peer-did` had an authenticated session.
;;   2. Advances monotonic revocation epoch, revokes `peer-did`'s UCAN slot, and
;;      recovers the latest intact Bucket-3 Ping-Pong `Sigma_c` cut (`memcmp == 0`).
;;   3. Optionally broadcasts `"staging-revoke-v1"` to all surviving connected peers
;;      so zombie frames from the disconnected peer are fenced cluster-wide.
;;   4. Chains cleanly into any optional `chain-hook`.
(def (attach-staging-disconnect-failover-hook!
       (ehost : ensemble-actor-host)
       (ctrl : staging-control-actor)
       chain-hook: (chain-hook : :t := #f)
       broadcast-revokes?: (broadcast-revokes? : :boolean := #t)
       on-failover!: (on-failover! : :t := #f)) => :void
  (using (c ctrl :- staging-control-actor)
    (ensemble-host-set-disconnect-hook!
      ehost
      (lambda (peer-did)
        (when (and (fx= (atomic-fxbox-ref c.stopped-af (memory-order acquire)) 0)
                   (string? peer-did)
                   (fx> (string-length peer-did) 0)
                   (federation-peer-authenticated? c.federation-session peer-did))
          (let* ((fs    c.federation-session)
                 (cp    (staging-federation-session-control-plane fs))
                 (ldid  (staging-federation-session-local-did fs))
                 (sess  (staging-handshake-peer-session cp peer-did))
                 (cp-ep (atomic-fxbox-ref
                          (staging-control-plane-registry-min-rev-epoch-af cp)
                          (memory-order acquire)))
                 (p-ep  (if (staging-peer-session? sess)
                          (staging-peer-session-session-epoch (:- sess staging-peer-session))
                          0))
                 (nxt   (fx+ (fxmax cp-ep p-ep) 1))
                 (rep   (federation-failover-and-revoke-cascade! fs peer-did nxt '())))
            (atomic-fxbox-fetch-add! c.disconnect-failovers-af 1 (memory-order acquire-release))
            (when broadcast-revokes?
              (let ((survivors
                     (filter (lambda (d)
                               (and (string? d)
                                    (fx> (string-length d) 0)
                                    (not (string=? d peer-did))
                                    (not (string=? d ldid))))
                             (ensemble-host-connected-peer-dids ehost))))
                (when (pair? survivors)
                  (let ((sent (with-catch
                                (lambda (_e) 0)
                                (lambda ()
                                  (ensemble-publish-staging-revoke!
                                    ehost survivors peer-did
                                    (staging-failover-cascade-report-effective-epoch rep)
                                    actor-name: c.actor-name)))))
                    (when (fx> sent 0)
                      (atomic-fxbox-fetch-add! c.revokes-broadcast-af sent
                                               (memory-order acquire-release)))))))
            (when (procedure? on-failover!)
              (on-failover! peer-did rep))))
        (when (procedure? chain-hook)
          (chain-hook peer-did)))))
  (void))

(def (stop-staging-control-actor! (ctrl : staging-control-actor)) => :void
  (using (c ctrl :- staging-control-actor)
    (when (fx= (atomic-fxbox-compare-and-swap! c.stopped-af 0 1 (memory-order acquire-release)) 0)
      (stop-event-burst-actor! c.burst-actor)))
  (void))

(def (staging-control-actor-snapshot (ctrl : staging-control-actor)) => :list
  (using (c ctrl :- staging-control-actor)
    `((actor-name           . ,c.actor-name)
      (stopped              . ,(fx= (atomic-fxbox-ref c.stopped-af (memory-order acquire)) 1))
      (offers-received      . ,(atomic-fxbox-ref c.offers-rx-af (memory-order acquire)))
      (offers-admitted      . ,(atomic-fxbox-ref c.offers-admit-af (memory-order acquire)))
      (offers-rejected      . ,(atomic-fxbox-ref c.offers-reject-af (memory-order acquire)))
      (offers-reciprocated  . ,(atomic-fxbox-ref c.offers-recip-af (memory-order acquire)))
      (revokes-applied      . ,(atomic-fxbox-ref c.revokes-applied-af (memory-order acquire)))
      (disconnect-failovers . ,(atomic-fxbox-ref c.disconnect-failovers-af (memory-order acquire)))
      (revokes-broadcast    . ,(atomic-fxbox-ref c.revokes-broadcast-af (memory-order acquire)))
      (gossip-admitted      . ,(atomic-fxbox-ref c.gossip-admitted-af (memory-order acquire)))
      (gossip-rejected      . ,(atomic-fxbox-ref c.gossip-rejected-af (memory-order acquire)))
      (malformed-rejected   . ,(atomic-fxbox-ref c.malformed-af (memory-order acquire)))
      (unknown-tag-ignored  . ,(atomic-fxbox-ref c.unknown-tag-af (memory-order acquire))))))
