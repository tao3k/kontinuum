;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Encrypted mTLS Staging Control-Plane Actor Suite
;;; (`t/yanxu/Server/staging-ensemble-control-actor-test.ss`,
;;;  `48.04`..`48.07`).
;;;
;;; Focused, lightweight (low-RSS, zero `engine-actor`/`s-tile-lang` bloat)
;;; adversarial oracle for `ensemble-control-actor.ss`:
;;;   1. Canonical JSON wire codec round-trips across all 4 backends & 3 planes,
;;;      plus fail-closed rejection of corrupt JSON, invalid backend/plane enums,
;;;      non-4-element/non-fixnum offsets, empty DIDs, non-positive epochs, and
;;;      invalid optional `acl_code`/`die_id` types.
;;;   2. Real dual-node Ed25519/UCAN encrypted mTLS `ensemble-actor-host` control
;;;      plane (`spawn-staging-control-actor!`, `ensemble-publish-staging-offer!`,
;;;      `ensemble-publish-staging-revoke!`):
;;;        - Pre-handshake `federation-authenticated-pd-dispatch!` fails closed.
;;;        - Live mTLS `"staging-offer-v1"` authenticates peer (`sent-n == 1`,
;;;          empty peer-did filtered out) -> authenticated P/D dispatch & `Sigma_c`
;;;          checkpoint succeed.
;;;        - Policy-violating offer rejected live (`offers-rejected == 1`).
;;;        - Corrupt offer & revoke JSON rejected fail-closed (`malformed-rejected == 2`).
;;;        - Unknown raw-slab tag ignored fail-closed (`unknown-tag-ignored == 1`).
;;;        - Live mTLS `"staging-revoke-v1"` with Ascend `ACL 507015` quarantines
;;;          die 3, cuts off peer (`'fail-closed-revoked-peer`), advances epoch,
;;;          and increments `revokes-applied == 1`.
;;;        - Idempotent double-stop on `stop-staging-control-actor!`.

(import :std/test
        :std/string/utf8
        :std/time/time
        :std/sync/atomic
        :std/sync/threads
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-capability-context-close!
                 host-ensemble-keystore-close!)
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-control-actor)

(export staging-ensemble-control-actor-test)

(def %ctrl-test-pass (string->utf8 "kontinuum-staging-ctrl-mtls-pass"))

(def (%alist-ref al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%make-pattern-u8 (n : :fixnum) (seed : :fixnum))
  (let* ((u    (make-u8vector n 0))
         (tile (fxmin n 4096)))
    (let lp ((i 0))
      (when (fx< i tile)
        (u8vector-set! u i (fxand (fx+ seed (fx* i 31)) 255))
        (lp (fx+ i 1))))
    (let dup ((filled tile))
      (when (fx< filled n)
        (let ((chunk (fxmin filled (fx- n filled))))
          (subu8vector-move! u 0 chunk u filled)
          (dup (fx+ filled chunk)))))
    u))

(def (%make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %ctrl-test-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (%wait-until pred (max-iters : :fixnum := 200))
  (let lp ((i 0))
    (cond
      ((pred) #t)
      ((fx>= i max-iters) #f)
      (else
       (thread-sleep! 0.01)
       (lp (fx+ i 1))))))

(def staging-ensemble-control-actor-test
  (test-suite "Encrypted mTLS Staging Control-Plane Actor"

    (test-case "1. Canonical JSON wire codec round-trip & fail-closed validation boundaries"
      (let ((offs (make-canonical-staging-bucket-offsets)))
        (for-each
          (lambda (spec)
            (let* ((bk   (car spec))
                   (psym (cadr spec))
                   (imm? (caddr spec))
                   (off  (make-staging-handshake-offer
                           "did:peer:codec" bk "rdma_en0" 1024 3 offs 11 1 5 psym 2 imm?))
                   (raw  (staging-offer->json-bytes off))
                   (dec  (json-bytes->staging-offer raw)))
              (check (staging-handshake-offer? dec) => #t)
              (check (staging-handshake-offer-peer-did dec) => "did:peer:codec")
              (check (staging-handshake-offer-backend-kind dec) => bk)
              (check (staging-handshake-offer-iface-name dec) => "rdma_en0")
              (check (staging-handshake-offer-qpn dec) => 1024)
              (check (staging-handshake-offer-gid-index dec) => 3)
              (check (staging-handshake-offer-bucket-offsets dec) => offs)
              (check (staging-handshake-offer-ucan-cap-slot dec) => 11)
              (check (staging-handshake-offer-mr-count dec) => 1)
              (check (staging-handshake-offer-session-epoch dec) => 5)
              (check (staging-handshake-offer-plane-sym dec) => psym)
              (check (staging-handshake-offer-die-id dec) => 2)
              (check (staging-handshake-offer-ib-imm-capable? dec) => imm?)))
          '((apple-tb5 none #f)
            (linux-rocev2 none #t)
            (ascend-hixl hixl-plane-f #f)
            (local-shm ub-moe #t)))

        ;; Fail-closed invalid offers.
        (check (json-bytes->staging-offer (string->bytes "{not-json")) => #f)
        (check (json-bytes->staging-offer (string->bytes "[]")) => #f)
        (check (json-bytes->staging-offer
                 (string->bytes "{\"peer_did\":\"\",\"backend_kind\":\"apple-tb5\",\"iface_name\":\"rdma_en0\",\"qpn\":1,\"gid_index\":0,\"bucket_offsets\":[1048576,2097152,10485760,16777216],\"ucan_cap_slot\":1,\"mr_count\":1,\"session_epoch\":2,\"plane_sym\":\"none\",\"die_id\":0,\"ib_imm_capable\":false}"))
               => #f)
        (check (json-bytes->staging-offer
                 (string->bytes "{\"peer_did\":\"did:x\",\"backend_kind\":\"bogus-net\",\"iface_name\":\"rdma_en0\",\"qpn\":1,\"gid_index\":0,\"bucket_offsets\":[1048576,2097152,10485760,16777216],\"ucan_cap_slot\":1,\"mr_count\":1,\"session_epoch\":2,\"plane_sym\":\"none\",\"die_id\":0,\"ib_imm_capable\":false}"))
               => #f)
        (check (json-bytes->staging-offer
                 (string->bytes "{\"peer_did\":\"did:x\",\"backend_kind\":\"apple-tb5\",\"iface_name\":\"rdma_en0\",\"qpn\":1,\"gid_index\":0,\"bucket_offsets\":[1048576,2097152,10485760,16777216],\"ucan_cap_slot\":1,\"mr_count\":1,\"session_epoch\":2,\"plane_sym\":\"bad-plane\",\"die_id\":0,\"ib_imm_capable\":false}"))
               => #f)
        (check (json-bytes->staging-offer
                 (string->bytes "{\"peer_did\":\"did:x\",\"backend_kind\":\"apple-tb5\",\"iface_name\":\"rdma_en0\",\"qpn\":1,\"gid_index\":0,\"bucket_offsets\":[1048576,2097152,10485760],\"ucan_cap_slot\":1,\"mr_count\":1,\"session_epoch\":2,\"plane_sym\":\"none\",\"die_id\":0,\"ib_imm_capable\":false}"))
               => #f)
        (check (json-bytes->staging-offer
                 (string->bytes "{\"peer_did\":\"did:x\",\"backend_kind\":\"apple-tb5\",\"iface_name\":\"rdma_en0\",\"qpn\":1,\"gid_index\":0,\"bucket_offsets\":[1048576,\"bad\",10485760,16777216],\"ucan_cap_slot\":1,\"mr_count\":1,\"session_epoch\":2,\"plane_sym\":\"none\",\"die_id\":0,\"ib_imm_capable\":false}"))
               => #f)

        ;; Revoke codec round-trip + fail-closed epoch <= 0 / empty DID / bad optional fields.
        (let* ((r1 (json-bytes->staging-revoke
                     (staging-revoke->json-bytes "did:peer:dead" 9 acl-code: 507015 die-id: 3)))
               (r2 (json-bytes->staging-revoke
                     (staging-revoke->json-bytes "did:peer:dead2" 1))))
          (check (staging-revoke-notice? r1) => #t)
          (check (staging-revoke-notice-failed-peer-did r1) => "did:peer:dead")
          (check (staging-revoke-notice-new-epoch r1) => 9)
          (check (staging-revoke-notice-acl-code r1) => 507015)
          (check (staging-revoke-notice-die-id r1) => 3)
          (check (staging-revoke-notice? r2) => #t)
          (check (staging-revoke-notice-acl-code r2) => #f)
          (check (staging-revoke-notice-die-id r2) => #f))
        (check (json-bytes->staging-revoke (string->bytes "{bad")) => #f)
        (check (json-bytes->staging-revoke (string->bytes "{\"failed_peer_did\":\"\",\"new_epoch\":2}")) => #f)
        (check (json-bytes->staging-revoke (string->bytes "{\"failed_peer_did\":\"did:x\",\"new_epoch\":0}")) => #f)
        (check (json-bytes->staging-revoke (string->bytes "{\"failed_peer_did\":\"did:x\",\"new_epoch\":-3}")) => #f)
        (check (json-bytes->staging-revoke (string->bytes "{\"failed_peer_did\":\"did:x\",\"new_epoch\":2,\"acl_code\":\"bad\"}")) => #f)
        (check (json-bytes->staging-revoke (string->bytes "{\"failed_peer_did\":\"did:x\",\"new_epoch\":2,\"die_id\":\"bad\"}")) => #f)))

    (test-case "2. Live dual-node encrypted mTLS control-plane actor admission, fault handling & revocation"
      (let* ((root-ks  (make-memory-keystore %ctrl-test-pass))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire   (+ (inexact->exact (floor (time->seconds (current-time)))) 3600))
             (events-b (make-atomic-fxbox 0)))
        (CapabilityContext-add-root! root-cap root-did)
        (let-values (((ks-a cap-a did-a ehost-a) (%make-mtls-host root-cap root-did expire))
                     ((ks-b cap-b did-b ehost-b) (%make-mtls-host root-cap root-did expire)))
          (let* ((addr-a (ensemble-host-listen! ehost-a (host-transport-string->address "inet4:127.0.0.1:0")))
                 (addr-b (ensemble-host-listen! ehost-b (host-transport-string->address "inet4:127.0.0.1:0")))
                 (_c1    (ensemble-host-connect! ehost-b did-a (list addr-a)))
                 (_c2    (ensemble-host-connect! ehost-a did-b (list addr-b)))
                 (mesh   (byzantine-mesh-create did-a #b0111 1 256))
                 (gs     (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh) 1))
                 (tr     (create-staging-ensemble-wire-transport
                           did-a +interconnect-prov-still-loopback+ #f
                           +interconnect-max-uc-qps+ #f StagingAscendHixlPolicy.))
                 (coord  (create-pd-staging-handoff-coordinator tr gossip-state: gs epistemic-mesh: mesh))
                 (cp     (create-staging-control-plane-registry
                           (create-tri-backend-controller 'ascend-hixl +interconnect-max-uc-qps+)))
                 (fsess  (create-staging-federation-session did-a coord cp 1))
                 (cact   (spawn-staging-control-actor!
                           ehost-a fsess
                           on-event!: (lambda (_kind _val)
                                        (atomic-fxbox-fetch-add! events-b 1 (memory-order acquire-release)))))
                 (offs   (make-canonical-staging-bucket-offsets))
                 (slab   (%make-pattern-u8 8192 41))
                 (sigma  (%make-pattern-u8 1052672 73)))
            (unwind-protect
              (begin
                ;; (A) Pre-handshake dispatch fails closed before touching ring.
                (let ((r0 (federation-authenticated-pd-dispatch!
                            fsess did-b "decode/kv" 0 slab 32768 #t 400 500 10)))
                  (check (staging-federation-dispatch-result-status r0) => 'fail-closed-unauthenticated-peer))

                ;; (B) Live mTLS `"staging-offer-v1"` from Node B -> Node A (filters empty DID!).
                (let* ((offer-ok (make-staging-handshake-offer
                                   did-b 'ascend-hixl "hixl_plane_f0" 4096 0 offs 77 1 3 'hixl-plane-f 3 #f))
                       (sent-n   (ensemble-publish-staging-offer! ehost-b (list "" did-a) offer-ok)))
                  (check sent-n => 1)
                  (check (%wait-until (lambda () (federation-peer-authenticated? fsess did-b))) => #t))

                ;; (C) Policy-violating offer + corrupt offer/revoke + unknown tag over live mTLS.
                (let ((offer-bad (make-staging-handshake-offer
                                   "did:peer:bad-plane" 'ascend-hixl "ub_0" 4097 0 offs 78 1 3 'ub-moe 4 #f)))
                  (ensemble-publish-staging-offer! ehost-b (list did-a) offer-bad)
                  (ensemble-host-send-raw-slab! ehost-b did-a +staging-control-actor-default-name+
                                                +staging-offer-wire-tag+ 0 0 (string->bytes "{corrupt"))
                  (ensemble-host-send-raw-slab! ehost-b did-a +staging-control-actor-default-name+
                                                +staging-revoke-wire-tag+ 0 0 (string->bytes "{\"failed_peer_did\":\"x\",\"new_epoch\":0}"))
                  (ensemble-host-send-raw-slab! ehost-b did-a +staging-control-actor-default-name+
                                                "unknown-staging-tag-v99" 0 0 (string->bytes "{}"))
                  (check (%wait-until
                           (lambda ()
                             (let ((sn (staging-control-actor-snapshot cact)))
                               (and (fx>= (%alist-ref sn 'offers-rejected 0) 1)
                                    (fx>= (%alist-ref sn 'malformed-rejected 0) 2)
                                    (fx>= (%alist-ref sn 'unknown-tag-ignored 0) 1)))))
                         => #t))

                ;; (D) Post-handshake authenticated P/D dispatch & Bucket-3 Sigma_c checkpoint succeed!
                (let ((r1 (federation-authenticated-pd-dispatch!
                            fsess did-b "decode/kv" 1 slab 32768 #t 400 500 10)))
                  (check (staging-federation-dispatch-result-status r1) => 'ok)
                  (check (staging-federation-dispatch-result-hardware-route r1) => 'hixl-plane-f))
                (check (>= (federation-checkpoint-peer-sigma! fsess did-b 501 10 sigma) 1) => #t)

                ;; (E) Live mTLS `"staging-revoke-v1"` with Ascend ACL 507015 quarantines die 3 & cuts off `did-b`!
                (let ((rsent (ensemble-publish-staging-revoke!
                               ehost-b (list "" did-a) did-b 7 acl-code: 507015 die-id: 3)))
                  (check rsent => 1)
                  (check (%wait-until
                           (lambda ()
                             (and (not (federation-peer-authenticated? fsess did-b))
                                  (fx>= (%alist-ref (staging-control-actor-snapshot cact) 'revokes-applied 0) 1)
                                  (fx>= (atomic-fxbox-ref events-b (memory-order acquire)) 3))))
                         => #t)
                  (check (ascend-die-quarantined? (staging-control-plane-registry-controller cp) 3) => #t))

                ;; Post-revocation dispatch fails closed with `'fail-closed-revoked-peer`!
                (let ((r2 (federation-authenticated-pd-dispatch!
                            fsess did-b "decode/kv" 2 slab 32768 #t 400 500 10)))
                  (check (staging-federation-dispatch-result-status r2) => 'fail-closed-revoked-peer))

                ;; Verify exact telemetry counters & idempotent double-stop.
                (let ((csn (staging-control-actor-snapshot cact)))
                  (check (%alist-ref csn 'actor-name) => +staging-control-actor-default-name+)
                  (check (%alist-ref csn 'stopped) => #f)
                  (check (%alist-ref csn 'offers-received) => 3)
                  (check (%alist-ref csn 'offers-admitted) => 1)
                  (check (%alist-ref csn 'offers-rejected) => 1)
                  (check (%alist-ref csn 'revokes-applied) => 1)
                  (check (%alist-ref csn 'malformed-rejected) => 2)
                  (check (%alist-ref csn 'unknown-tag-ignored) => 1)
                  (check (>= (atomic-fxbox-ref events-b (memory-order acquire)) 3) => #t))
                (stop-staging-control-actor! cact)
                (stop-staging-control-actor! cact)
                (check (%alist-ref (staging-control-actor-snapshot cact) 'stopped) => #t))
              (begin
                (stop-staging-control-actor! cact)
                (close-pd-staging-handoff-coordinator! coord)
                (ensemble-host-close! ehost-a)
                (ensemble-host-close! ehost-b)
                (host-ensemble-capability-context-close! cap-a)
                (host-ensemble-capability-context-close! cap-b)
                (host-ensemble-capability-context-close! root-cap)
                (host-ensemble-keystore-close! ks-a)
                (host-ensemble-keystore-close! ks-b)
                (host-ensemble-keystore-close! root-ks)
                (##gc)))))))))
