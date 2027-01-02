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
        :std/os/pid
        :std/string/utf8
        :std/time/time
        :std/sync/atomic
        :std/sync/threads
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/keystore/persistent
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-open-persistent-keystore
                 host-ensemble-open-capability-context
                 host-ensemble-capability-context-close!
                 host-ensemble-keystore-close!)
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/records
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/wire/metrics-hooks
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-channel-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/hardware-capability-probe
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-control-actor
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-gossip-cadence)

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

    (test-case "0. Fast unit oracle: profile resolution, env-path, KV decode & piggyback peer-slot-override"
      (check (staging-profile-spec-profile-name (resolve-staging-transport-profile "apple-tb5")) => 'apple-tb5)
      (check (staging-profile-spec-provider-kind
               (resolve-staging-transport-profile 'file-shm "/tmp/staging-prof-check"))
             => +interconnect-prov-file-shm+)
      (check (staging-profile-spec-provider-kind
               (resolve-staging-transport-profile 'file-shm ""))
             => +interconnect-prov-still-loopback+)
      ;; `open-staging-transport-from-env` with path-override (non-empty vs empty).
      (let* ((epath (string-append "/tmp/kont-pd-env-path-" (number->string (##os-getpid)) ".arena"))
             (tr-p  (open-staging-transport-from-env "did:pd:path" path-override: epath)))
        (check (staging-ensemble-wire-transport? tr-p) => #t)
        (close-staging-ensemble-wire-transport! tr-p)
        (when (file-exists? epath) (delete-file epath)))
      (check (open-staging-transport-from-env "did:pd:empty" profile-override: "" path-override: "") => #f)
      ;; `pd-staging-decode-kv-capsule!` fail-closed short buffer & valid KVC1 round-trip.
      (let* ((raw  (make-u8vector 128 #x55))
             (wire (make-u8vector 256 0))
             (out  (make-u8vector 128 0))
             (wlen (staging-kv-encode-into! 'zero-ulp-exact raw 0 128 wire +staging-raw-slab-prefix-bytes+)))
        (let-values (((o0 s0 c0) (pd-staging-decode-kv-capsule! wire 0 8 out 0)))
          (check o0 => -1)
          (check s0 => 'reject)
          (check c0 => -1))
        (let-values (((o1 s1 c1) (pd-staging-decode-kv-capsule! wire 0 (fx+ +staging-raw-slab-prefix-bytes+ wlen) out 0)))
          (check o1 => 128)
          (check s1 => 'zero-ulp-exact)
          (check c1 => +kv-codec-audit-0ulp+)
          (check (u8vector-ref out 0) => #x55)))
      (let* ((tr0    (open-staging-transport-from-env "did:fast:unit" profile-override: "apple-tb5"))
             (gs0    (create-bucket-zero-gossip-state 16 1))
             (mesh0  (byzantine-mesh-create "did:fast:unit" #xF 3 64))
             (coord0 (create-pd-staging-handoff-coordinator tr0 gossip-state: gs0 epistemic-mesh: mesh0))
             (slab0  (%make-pattern-u8 2048 11)))
        (check (pd-staging-handoff-result-status
                 (pd-staging-dispatch-kv-handoff!
                   coord0 "did:fast:peer" "decode" 0 slab0 32768 #t 400 500 10
                   1000000 10.0 4.0 #t 10 0))
               => 'ok)
        (let ((st1 (staging-wire-transport-stats tr0)))
          (check (%alist-ref st1 'ip-deflected-qp 0) => 2)
          (check (%alist-ref st1 'fast-tx 0) => 0))
        (check (pd-staging-handoff-result-status
                 (pd-staging-dispatch-kv-handoff!
                   coord0 "did:fast:peer" "decode" 1 slab0 32768 #t 400 500 10
                   1000000 10.0 4.0 #t -1 0))
               => 'ok)
        (check (%alist-ref (staging-wire-transport-stats tr0) 'fast-tx 0) => 2)
        (close-pd-staging-handoff-coordinator! coord0)))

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

                ;; (F) String/path profile resolution, piggyback slot-override, and monotonic epoch `fxmax`.
                (check (staging-profile-spec-profile-name
                         (resolve-staging-transport-profile "apple-tb5"))
                       => 'apple-tb5)
                (check (staging-profile-spec-provider-kind
                         (resolve-staging-transport-profile 'file-shm "/tmp/staging-prof-check"))
                       => +interconnect-prov-file-shm+)
                (check (staging-profile-spec-provider-kind
                         (resolve-staging-transport-profile 'file-shm ""))
                       => +interconnect-prov-still-loopback+)
                (let* ((tr-c      (pd-staging-handoff-coordinator-transport coord))
                       (st-before (staging-wire-transport-stats tr-c))
                       (ip-before (%alist-ref st-before 'ip-deflected-qp 0))
                       (ft-before (%alist-ref st-before 'fast-tx 0)))
                  (check (pd-staging-handoff-result-status
                           (pd-staging-dispatch-kv-handoff!
                             coord did-b "decode" 90 slab 32768 #t 400 500 10
                             1000000 10.0 4.0 #t 10 0))
                         => 'ok)
                  (let ((st-mid (staging-wire-transport-stats tr-c)))
                    (check (%alist-ref st-mid 'ip-deflected-qp 0) => (fx+ ip-before 2))
                    (check (%alist-ref st-mid 'fast-tx 0) => ft-before))
                  (check (pd-staging-handoff-result-status
                           (pd-staging-dispatch-kv-handoff!
                             coord did-b "decode" 91 slab 32768 #t 400 500 10
                             1000000 10.0 4.0 #t -1 0))
                         => 'ok)
                  (let ((st-after (staging-wire-transport-stats tr-c)))
                    (check (fx> (%alist-ref st-after 'fast-tx 0) ft-before) => #t)))
                (let ((tr-str (open-staging-transport-from-env
                                "did:env-str" profile-override: "apple-tb5")))
                  (check (staging-ensemble-wire-transport? tr-str) => #t)
                  (close-staging-ensemble-wire-transport! tr-str))
                (check (>= (pd-staging-checkpoint-sigma! coord 0 1 601 10 sigma) 1) => #t)
                (let ((rec-hi (pd-staging-takeover-peer-sigma! coord 25)))
                  (check (staging-sigma-recovery-status rec-hi) => 'recovered)
                  (check (atomic-fxbox-ref (bucket-zero-gossip-state-rev-epoch-af gs)
                                           (memory-order acquire))
                         => 25))
                ;; Mesh epoch ahead of gossip epoch (`mep > next-ep`): takeover MUST sync `gs` up to `mep`.
                (let lp ()
                  (when (fx< (byzantine-mesh-revocation-epoch mesh) 30)
                    (byzantine-mesh-revoke-epoch! mesh #f)
                    (lp)))
                (let ((rec-mesh (pd-staging-takeover-peer-sigma! coord 0)))
                  (check (staging-sigma-recovery-status rec-mesh) => 'recovered)
                  (check (atomic-fxbox-ref (bucket-zero-gossip-state-rev-epoch-af gs)
                                           (memory-order acquire))
                         => (byzantine-mesh-revocation-epoch mesh)))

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
                (##gc)))))))

    (test-case "2. Live start-serve-ensemble-listener! -> /health -> mTLS auto-offer -> zero-fault reverse-DAG stop"
      (check (procedure? serve-ensemble-handle-staging-hardware-probe) => #t)
      (let* ((tmp-dir  (string-append "/tmp/kont-serve-ens-staging-" (number->string (getpid))))
             (ks-dir   (string-append tmp-dir "/ks"))
             (ucan-db  (string-append tmp-dir "/ucan.db"))
             (pass-str "kontinuum-serve-ens-staging-pass")
             (pass-u8  (string->utf8 pass-str))
             (root-ks  (make-memory-keystore pass-u8))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire   (+ (inexact->exact (floor (time->seconds (current-time)))) 3600))
             (arena    (emmu-arena-create 4 64))
             (radix    (radix-create arena 16))
             (st       (make-server-state
                         "staging-test-model" #f #f '#() arena #f #f #f radix
                         4 64 4 64 16 64
                         (make-hash-table) (make-hash-table)
                         (create-fact-store) (create-graph-kv-store) #f
                         (make-completion-fifo-gate 'staging-rt-q) #f '()
                         (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         "audit" "metal-native" #t 1
                         '() '() (make-atomic-fxbox 0) #f -1 #f
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
        (CapabilityContext-add-root! root-cap root-did)
        (when (file-exists? tmp-dir)
          (delete-file-or-directory tmp-dir #t))
        (create-directory (list path: tmp-dir permissions: #o700))
        (let* ((ks-init (create-persistent-keystore ks-dir pass-u8))
               (srv-did (Keystore-generate-key! ks-init))
               (cap-init (host-ensemble-open-capability-context ucan-db ks-init)))
          (CapabilityContext-add-root! cap-init root-did)
          (CapabilityContext-add-output-anchor!
            cap-init (CapabilityContext-grant! root-cap DELEGATE root-did srv-did "/" expire))
          (host-ensemble-capability-context-close! cap-init)
          (host-ensemble-keystore-close! ks-init))
        (let-values (((ks-peer cap-peer did-peer ehost-peer)
                      (%make-mtls-host root-cap root-did expire)))
          (let ((hdl #f)
                (env-cap (make-hermetic-host-env-capability
                           'serve-ens-staging-env
                           `(("KONTINUUM_ENSEMBLE_LISTEN"       . "127.0.0.1:0")
                             ("KONTINUUM_ENSEMBLE_KEYSTORE_DIR" . ,ks-dir)
                             ("KONTINUUM_ENSEMBLE_UCAN_DB"      . ,ucan-db)
                             ("KONTINUUM_ENSEMBLE_PASSPHRASE"   . ,pass-str)
                             ("KONTINUUM_STAGING_PROFILE"       . "auto")
                             ("KONTINUUM_STAGING_IFACES"        . "bridge0, rdma_en0")
                             ("KONTINUUM_STAGING_GID_INDEX"     . "1"))))
                (os-cap  (make-hermetic-host-os-telemetry-capability
                           'serve-ens-staging-macos os-kind: 'macos)))
            (unwind-protect
              (begin
                (reset-serve-ensemble-teardown-fault-count!)
                (with-host-os-telemetry-capability os-cap
                  (lambda ()
                    (with-host-env-capability env-cap
                      (lambda ()
                        (set! hdl (start-serve-ensemble-listener! st))))))
                (check (serve-ensemble-handle? hdl) => #t)
                (let ((hw  (serve-ensemble-handle-staging-hardware-probe hdl))
                      (cp  (serve-ensemble-handle-staging-control-plane hdl))
                      (fs  (serve-ensemble-handle-staging-federation-session hdl))
                      (ca  (serve-ensemble-handle-staging-control-actor hdl))
                      (cad (serve-ensemble-handle-staging-federation-cadence hdl)))
                  (check (staging-hardware-capability? hw) => #t)
                  (check (staging-hardware-capability-selected-backend hw) => 'apple-tb5)
                  (check (staging-hardware-capability-iface-name hw) => "rdma_en0")
                  (check (staging-control-plane-registry? cp) => #t)
                  (check (staging-federation-session? fs) => #t)
                  (check (staging-control-actor? ca) => #t)
                  (check (staging-federation-cadence-state? cad) => #t)

                  ;; Connect remote mTLS peer and auto-bootstrap canonical offer from hardware probe.
                  (let ((srv-addr (host-transport-string->address (serve-ensemble-handle-listen-addr hdl)))
                        (srv-did  (serve-ensemble-handle-did hdl)))
                    (ensemble-host-connect! ehost-peer srv-did (list srv-addr))
                    (let-values (((sent _off)
                                  (ensemble-bootstrap-staging-peer!
                                    ehost-peer (list srv-did) did-peer hw
                                    ucan-cap-slot: 11 session-epoch: 5)))
                      (check sent => 1)
                      (check (%wait-until (lambda () (federation-peer-authenticated? fs did-peer))) => #t)))

                  ;; Fire federation cadence tick on live serve-ensemble handle -> broadcasts Bucket-0 gossip!
                  (let-values (((b-sent g-sent) (staging-federation-cadence-tick! cad)))
                    (check b-sent => 0)
                    (check g-sent => 1))

                  ;; Verify live `/health` telemetry exposes hardware-probe, control-plane, federation-session, control-actor & federation-cadence.
                  (let* ((health (current-ensemble-health-payload))
                         (st-al  (and (hash-table? health) (hash-get health "staging_transport")))
                         (hw-al  (%alist-ref st-al 'hardware-probe))
                         (cp-al  (%alist-ref st-al 'control-plane))
                         (fs-al  (%alist-ref st-al 'federation-session))
                         (ca-al  (%alist-ref st-al 'control-actor))
                         (cd-al  (%alist-ref st-al 'federation-cadence)))
                    (check (hash-table? health) => #t)
                    (check (pair? st-al) => #t)
                    (check (%alist-ref hw-al 'selected-backend) => 'apple-tb5)
                    (check (%alist-ref hw-al 'iface-name) => "rdma_en0")
                    (check (%alist-ref hw-al 'mr-count) => 1)
                    (check (%alist-ref hw-al 'degraded) => #f)
                    (check (%alist-ref cp-al 'admitted-sessions) => 1)
                    (check (%alist-ref cp-al 'active-sessions) => 1)
                    (check (%alist-ref fs-al 'local-did) => (serve-ensemble-handle-did hdl))
                    (check (%alist-ref ca-al 'offers-admitted) => 1)
                    (check (%alist-ref ca-al 'offers-reciprocated) => 1)
                    (check (%alist-ref ca-al 'disconnect-failovers) => 0)
                    (check (%alist-ref cd-al 'ticks) => 1)
                    (check (%alist-ref cd-al 'gossip-rounds) => 1)
                    (check (%alist-ref cd-al 'gossip-frames-sent) => 1))

                  ;; Live mTLS disconnect fires wired disconnect failover hook automatically on serve-ensemble!
                  (ensemble-host-disconnect-peer! (serve-ensemble-handle-ehost hdl) did-peer)
                  (check (%wait-until
                           (lambda ()
                             (let* ((h  (current-ensemble-health-payload))
                                    (st (and (hash-table? h) (hash-get h "staging_transport")))
                                    (ca (and (list? st) (%alist-ref st 'control-actor))))
                               (and (not (federation-peer-authenticated? fs did-peer))
                                    (list? ca)
                                    (fx>= (%alist-ref ca 'disconnect-failovers) 1)))))
                         => #t)
                  (let* ((health2 (current-ensemble-health-payload))
                         (st-al2  (and (hash-table? health2) (hash-get health2 "staging_transport")))
                         (ca-al2  (%alist-ref st-al2 'control-actor)))
                    (check (%alist-ref ca-al2 'disconnect-failovers) => 1))

                  ;; Strict reverse-DAG teardown: 0 faults, sidecars cleared, health unregistered.
                  (stop-serve-ensemble-listener! hdl)
                  (check (serve-ensemble-teardown-fault-count) => 0)
                  (check (serve-ensemble-handle-staging-hardware-probe hdl) => #f)
                  (check (serve-ensemble-handle-staging-control-plane hdl) => #f)
                  (check (serve-ensemble-handle-staging-federation-session hdl) => #f)
                  (check (serve-ensemble-handle-staging-control-actor hdl) => #f)
                  (check (serve-ensemble-handle-staging-federation-cadence hdl) => #f)
                  (check (hash-get (current-ensemble-health-payload) "enabled") => #f)
                  (set! hdl #f)))
              (begin
                (when (serve-ensemble-handle? hdl)
                  (with-catch void (lambda () (stop-serve-ensemble-listener! hdl))))
                (ensemble-host-close! ehost-peer)
                (host-ensemble-capability-context-close! cap-peer)
                (host-ensemble-capability-context-close! root-cap)
                (host-ensemble-keystore-close! ks-peer)
                (host-ensemble-keystore-close! root-ks)
                (radix-destroy! radix)
                (emmu-arena-destroy! arena)
                (with-catch void (lambda () (delete-file-or-directory tmp-dir #t)))
                (##gc)))))))))
