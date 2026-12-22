;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Cluster P/D Authenticated Staging Federation & Serve-Ensemble Runtime Test
;;; (`t/yanxu/Server/staging-pd-handoff-federation-runtime-test.ss`,
;;;  `48.02`..`48.07`).
;;;
;;; Verifies end-to-end integration of `staging-federation-session` +
;;; `staging-control-actor` inside `pd-handoff.ss` and `serve-ensemble.ss`:
;;;   1. Pre-handshake `dispatch-pd-handoff!` fails closed (`'fail-closed-unauthenticated-peer`),
;;;      touches 0 bytes in staging ring, never calls decode engine, conserves 4D credits.
;;;   2. Post-mTLS-handshake `dispatch-pd-handoff!` succeeds (`'ok`,
;;;      `staging-authenticated = #t`, `staging-hardware-route = 'hixl-plane-f`,
;;;      `staging-bytes-saved > 0`, `all-conserved = #t`).
;;;   3. Live mTLS `"staging-revoke-v1"` cuts off subsequent `dispatch-pd-handoff!`
;;;      with `'fail-closed-revoked-peer` while conserving 4D credits.
;;;   4. `takeover-disconnected-node!` executes `federation-failover-and-revoke-cascade!`,
;;;      recovers intact Bucket-3 `Sigma_c` (`'recovered`), advances monotonic epoch,
;;;      and surfaces live `staging-federation` stats in `cluster-pd-stats`.
;;;   5. `serve-ensemble.ss` sidecar accessors (`serve-ensemble-handle-staging-federation-session`,
;;;      `serve-ensemble-handle-staging-control-actor`) are live and bound cleanly.

(import :std/test
        :std/actor
        :std/string/utf8
        :std/time/time
        :std/sync/atomic
        :std/sync/threads
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-capability-context-close!
                 host-ensemble-keystore-close!)
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-control-actor)

(export staging-pd-handoff-federation-runtime-test)

(def %pd-rt-pass (string->utf8 "kontinuum-staging-pd-rt-pass"))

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
  (let* ((ks  (make-memory-keystore %pd-rt-pass))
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

(def (%make-test-cluster-state)
  (make-cluster-state
    #f #f #f #f '()
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (%make-test-cluster-worker (nid : :string) (did : :string) peer)
  (make-cluster-worker
    nid did peer "fast" #f
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (%spawn-mock-pd-worker (nid : :string) pf-cnt dc-cnt)
  (let ((th (spawn/name (string->symbol (string-append "staging-pd-rt-" nid))
              (lambda ()
                (let loop ()
                  (<- protocol: proto:/kontinuum-engine
                      (['pd-prefill req-id hashes desc]
                       (fx-counter-add! pf-cnt 1)
                       (--> `((status . prefilled) (worker . ,nid) (req-id . ,req-id)
                              (blocks . ,(length hashes)) (descriptor . ,desc)))
                       (loop))
                      (['pd-decode req-id desc missing-blocks max-toks]
                       (fx-counter-add! dc-cnt 1)
                       (--> `((status . decoded) (worker . ,nid) (req-id . ,req-id)
                              (received-delta . ,(length missing-blocks))
                              (max-toks . ,max-toks) (descriptor . ,desc)))
                       (loop))
                      ('stop (--> 'stopped))))))))
    (LocalActor th)))

(def staging-pd-handoff-federation-runtime-test
  (test-suite "Cluster P/D Authenticated Staging Federation & Serve-Ensemble Runtime"

    (test-case "1. Live cluster-state authenticated P/D dispatch, mTLS revoke cutoff & takeover cascade"
      (check (procedure? serve-ensemble-handle-staging-federation-session) => #t)
      (check (procedure? serve-ensemble-handle-staging-control-actor) => #t)
      (let* ((root-ks  (make-memory-keystore %pd-rt-pass))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire   (+ (inexact->exact (floor (time->seconds (current-time)))) 3600)))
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
                 (cact   (spawn-staging-control-actor! ehost-a fsess))
                 (cs     (%make-test-cluster-state))
                 (pf-cnt (make-fx-counter 0))
                 (dc-cnt (make-fx-counter 0))
                 (w-p1   (%spawn-mock-pd-worker "prefill-1" pf-cnt dc-cnt))
                 (w-d1   (%spawn-mock-pd-worker "decode-1" pf-cnt dc-cnt))
                 (offs   (make-canonical-staging-bucket-offsets))
                 (slab   (%make-pattern-u8 8192 41))
                 (sigma  (%make-pattern-u8 1052672 73)))
            (unwind-protect
              (begin
                (cluster-register-staging-federation-session! cs fsess)
                (check (eq? (cluster-staging-federation-session cs) fsess) => #t)
                (cluster-state-register-worker! cs (%make-test-cluster-worker "prefill-1" did-a w-p1))
                (cluster-state-register-worker! cs (%make-test-cluster-worker "decode-1"  did-b w-d1))
                (cluster-set-worker-role! cs "prefill-1" 'prefill)
                (cluster-set-worker-role! cs "decode-1"  'decode)
                (cluster-set-worker-credit! cs "prefill-1" '(4096 16384 16 512))
                (cluster-set-worker-credit! cs "decode-1"  '(4096 16384 16 512))

                ;; (A) Pre-handshake P/D dispatch fails closed BEFORE ring or decode RPC.
                (let ((r-unauth (dispatch-pd-handoff!
                                  cs "req-unauth" '("b0" "b1")
                                  '(64 512 1 16) '(64 512 1 16) 8
                                  delta-slabs: (list slab slab))))
                  (check (%alist-ref r-unauth 'status) => 'fail-closed)
                  (check (%alist-ref r-unauth 'reason) => 'fail-closed-unauthenticated-peer)
                  (check (%alist-ref r-unauth 'staging-authenticated) => #f)
                  (check (%alist-ref r-unauth 'all-conserved) => #t)
                  (check (fx-counter-ref dc-cnt) => 0))

                ;; (B) Live mTLS handshake admits decode worker `did-b`.
                (let ((offer-ok (make-staging-handshake-offer
                                  did-b 'ascend-hixl "hixl_plane_f0" 4096 0 offs 77 1 3 'hixl-plane-f 3 #f)))
                  (check (ensemble-publish-staging-offer! ehost-b (list did-a) offer-ok) => 1)
                  (check (%wait-until (lambda () (federation-peer-authenticated? fsess did-b))) => #t))

                ;; (C) Post-handshake authenticated P/D dispatch succeeds with Shannon collapse.
                (let ((r-ok (dispatch-pd-handoff!
                              cs "req-auth-ok" '("b0" "b1")
                              '(64 512 1 16) '(64 512 1 16) 8
                              delta-slabs: (list slab slab))))
                  (check (%alist-ref r-ok 'status) => 'ok)
                  (check (%alist-ref r-ok 'staging-authenticated) => #t)
                  (check (%alist-ref r-ok 'staging-hardware-route) => 'hixl-plane-f)
                  (check (> (%alist-ref r-ok 'staging-bytes-saved 0) 0) => #t)
                  (check (%alist-ref r-ok 'all-conserved) => #t)
                  (check (fx-counter-ref dc-cnt) => 1))

                ;; Checkpoint Bucket-3 Sigma_c cut on behalf of `did-b`.
                (check (>= (federation-checkpoint-peer-sigma! fsess did-b 501 10 sigma) 1) => #t)

                ;; (D) Live mTLS revoke cuts off subsequent P/D dispatch immediately!
                (check (ensemble-publish-staging-revoke!
                         ehost-b (list did-a) did-b 7 acl-code: 507015 die-id: 3) => 1)
                (check (%wait-until (lambda () (not (federation-peer-authenticated? fsess did-b)))) => #t)
                (let ((r-rev (dispatch-pd-handoff!
                               cs "req-after-revoke" '("b2")
                               '(64 512 1 16) '(64 512 1 16) 8
                               delta-slabs: (list slab))))
                  (check (%alist-ref r-rev 'status) => 'fail-closed)
                  (check (%alist-ref r-rev 'reason) => 'fail-closed-revoked-peer)
                  (check (%alist-ref r-rev 'all-conserved) => #t)
                  (check (fx-counter-ref dc-cnt) => 1))

                ;; (E) Disconnect takeover recovers Bucket-3 Sigma_c & surfaces federation stats.
                (let* ((tk (takeover-disconnected-node! cs "decode-1"))
                       (st (cluster-pd-stats cs)))
                  (check (%alist-ref tk 'staging-sigma-status) => 'recovered)
                  (check (>= (%alist-ref tk 'staging-failover-epoch 0) 7) => #t)
                  (check (pair? (%alist-ref st 'staging-federation)) => #t))

                (cluster-register-staging-federation-session! cs #f)
                (check (cluster-staging-federation-session cs) => #f))
              (begin
                (stop-staging-control-actor! cact)
                (with-catch void (lambda () (engine-actor-call w-p1 'stop timeout: 1.0)))
                (with-catch void (lambda () (engine-actor-call w-d1 'stop timeout: 1.0)))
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
