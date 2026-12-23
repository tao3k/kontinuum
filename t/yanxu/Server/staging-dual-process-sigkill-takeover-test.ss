;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial E2E Suite:
;;;   1. Real dual-process POSIX `file-shm` + genuine `SIGKILL` (`kill -9`) Bucket-3
;;;      8 MiB `Sigma_c` Ping-Pong hot-takeover, byte-for-byte `memcmp == 0` verification,
;;;      revocation epoch fencing, and multi-generation takeover continuity.
;;;   2. Authenticated tri-backend zero-pinned-carrier SRFI-226 async P/D KV dispatch
;;;      across Apple TB5, Linux RoCEv2, and Huawei Ascend HIXL.
;;;   3. Authenticated Federated Tree-Race speculative quorum rejecting unauthenticated
;;;      and UCAN-revoked candidate peers before touching the 32 MiB Universal Staging Ring.

(import :std/test
        :std/actor
        :std/sync/atomic
        :std/os/signal
        :std/os/pid
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
        :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/plane-bridge
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/nm-async-scheduler
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-stream
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-tree-race
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/cluster-staging-rx-bridge)

(export staging-dual-process-sigkill-takeover-test)

(def (%aget al k)
  (let ((p (assq k al))) (if p (cdr p) #f)))

(def (%make-sigma-pattern (len : :fixnum) (gen : :fixnum)) => :u8vector
  (let ((v (make-u8vector len 0)))
    (let lp ((i 0))
      (when (fx< i len)
        (u8vector-set! v i (fxand (fx+ (fx* gen 131) i) #xFF))
        (lp (fx+ i 1))))
    v))

(def (%u8vector-memcmp-zero? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((la (u8vector-length a)))
    (and (fx= la (u8vector-length b))
         (let lp ((i 0))
           (cond
             ((fx>= i la) #t)
             ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
             (else #f))))))

(def (%build-child-sigma-worker-expr (shm-path : :string) (sigma-len : :fixnum)) => :string
  (string-append
    "(import :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability "
    "        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter "
    "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects) "
    "(dock-blind-interconnect-port-capability! #t) "
    "(let* ((ep (create-staging-transport-endpoint +interconnect-prov-file-shm+ "
    (object->string shm-path)
    " 10)) "
    "       (len " (number->string sigma-len) ") "
    "       (buf (make-u8vector len 0))) "
    "  (let lp ((g 1)) "
    "    (let fill ((i 0)) "
    "      (when (fx< i len) "
    "        (u8vector-set! buf i (fxand (fx+ (fx* g 131) i) #xFF)) "
    "        (fill (fx+ i 1)))) "
    "    (let ((cg (staging-transport-publish-sigma-cut! ep 1 7 (fx+ 5000 g) 25 buf len 0 0))) "
    "      (when (fx= cg 3) (display \"READY\\n\") (force-output)) "
    "      (when (fx< g 200) (lp (fx+ g 1))))))"))

(def (%make-f32-kv-slab (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector 4096 0)))
    (let lp ((i 0))
      (when (fx< i 1024)
        (let* ((sgn (if (fx= (fxand (fx+ i seed) 1) 0) 1.0 -1.0))
               (val (fl* sgn (fl+ 0.5 (fl* 0.125 (exact->inexact (fxmodulo (fx+ i seed) 16)))))))
          (u8-put-u32-le! u (fx* i 4) (fxand (##flonum->ieee754-32 val) #xFFFFFFFF)))
        (lp (fx+ i 1))))
    u))

(def (%build-child-batch-and-sigma-worker-expr (shm-path : :string) (sigma-len : :fixnum)) => :string
  (string-append
    "(import :tao3k/kontinuum/std/ops/binary-cursor-ops "
    "        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability "
    "        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter "
    "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects "
    "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy "
    "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter "
    "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-stream) "
    "(dock-blind-interconnect-port-capability! #t) "
    "(let* ((tr (create-staging-ensemble-wire-transport "
    "             \"did:kont:prefill-a\" +interconnect-prov-file-shm+ " (object->string shm-path)
    "             10 #f StagingLocalShmPolicy.)) "
    "       (ep (staging-ensemble-wire-transport-staging-ep tr)) "
    "       (mk (lambda (seed) "
    "             (let ((u (make-u8vector 4096 0))) "
    "               (let lp ((i 0)) "
    "                 (when (fx< i 1024) "
    "                   (let* ((sgn (if (fx= (fxand (fx+ i seed) 1) 0) 1.0 -1.0)) "
    "                          (val (fl* sgn (fl+ 0.5 (fl* 0.125 (exact->inexact (fxmodulo (fx+ i seed) 16))))))) "
    "                     (u8-put-u32-le! u (fx* i 4) (fxand (##flonum->ieee754-32 val) #xFFFFFFFF))) "
    "                   (lp (fx+ i 1)))) u))) "
    "       (ex16 (let ((v (make-vector 16 #f))) (let lp ((i 0)) (when (fx< i 16) (vector-set! v i (mk i)) (lp (fx+ i 1)))) v)) "
    "       (cm16 (let ((v (make-vector 16 #f))) (let lp ((i 0)) (when (fx< i 16) (vector-set! v i (mk (fx+ 100 i))) (lp (fx+ i 1)))) v)) "
    "       (bx (staging-wire-transport-send-encoded-kv-batch! tr \"did:kont:decode-b\" \"dec/kv\" \"kv\" 11 0 'zero-ulp-exact ex16 12 #f 16 #t)) "
    "       (bc (staging-wire-transport-send-encoded-kv-batch! tr \"did:kont:decode-b\" \"dec/kv\" \"kv\" 12 0 'calm cm16 12 #f 16 #t)) "
    "       (ext (lambda (br) "
    "              (let* ((rs (staging-batch-tx-receipt-receipts br)) (n (vector-length rs))) "
    "                (let lp ((i 0) (os '()) (ls '())) "
    "                  (if (fx>= i n) (list (reverse os) (reverse ls)) "
    "                    (let ((r (vector-ref rs i))) "
    "                      (lp (fx+ i 1) (cons (staging-tx-receipt-arena-offset r) os) "
    "                          (cons (staging-tx-receipt-frame-bytes r) ls)))))))) "
    "       (meta (list (ext bx) (ext bc))) "
    "       (len " (number->string sigma-len) ") "
    "       (sbuf (make-u8vector len 0))) "
    "  (write meta) (newline) (force-output) "
    "  (let lp ((g 1)) "
    "    (let fill ((i 0)) "
    "      (when (fx< i len) "
    "        (u8vector-set! sbuf i (fxand (fx+ (fx* g 131) i) #xFF)) "
    "        (fill (fx+ i 1)))) "
    "    (let ((cg (staging-transport-publish-sigma-cut! ep 1 77 (fx+ 8000 g) 20 sbuf len 0 0))) "
    "      (when (fx= cg 3) (display \"BATCH_AND_SIGMA_READY\\n\") (force-output)) "
    "      (when (fx< g 200) (lp (fx+ g 1))))))"))

(def (%list->s32vector (xs : :list)) => :s32vector
  (let* ((n (length xs))
         (v (make-s32vector n 0)))
    (let lp ((i 0) (rest xs))
      (when (fx< i n)
        (s32vector-set! v i (:- (car rest) :fixnum))
        (lp (fx+ i 1) (cdr rest))))
    v))

(def (%admit-peer!
       (fsess : staging-federation-session)
       (did : :string) (backend : :symbol) (iface : :string)
       (qpn : :fixnum) (ucan-slot : :fixnum) (epoch : :fixnum)
       (plane : :symbol := 'none) (die-id : :fixnum := 0))
  (let* ((offs (make-canonical-staging-bucket-offsets))
         (offer (make-staging-handshake-offer
                  did backend iface qpn 0 offs ucan-slot 1 epoch plane die-id #f)))
    (federation-admit-peer-offer! fsess offer)))

(def staging-dual-process-sigkill-takeover-test
  (test-suite "Dual-Process POSIX file-shm SIGKILL Takeover & Authenticated Async Tree-Race"
    (test-case "1. Real child gxi process killed with SIGKILL -> standby recovers Bucket-3 Sigma_c memcmp==0 & preserves multi-generation monotonicity"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((shm-path (string-append "/tmp/kontinuum-sigkill-e2e-"
                                      (number->string (getpid)) ".shm"))
             (sigma-len 1572864) ;; 1.5 MiB -> Bucket 3 (8 MiB Ping-Pong slots)
             (child-expr (%build-child-sigma-worker-expr shm-path sigma-len)))
        (when (file-exists? shm-path) (delete-file shm-path))
        (with-cleanup-fast
          (when (file-exists? shm-path) (delete-file shm-path))
          (let* ((proc (open-process
                         (list path: "gxi"
                               arguments: (list "-e" child-expr)
                               stdin-redirection: #f
                               stdout-redirection: #t
                               stderr-redirection: #f)))
                 (child-pid (process-pid proc))
                 (ready-line (read-line proc)))
            (check ready-line => "READY")
            ;; Send genuine POSIX SIGKILL (`kill -9`) mid-flight while child writes checkpoints.
            (kill child-pid SIGKILL)
            (let ((exit-st (process-status proc)))
              (close-port proc)
              ;; POSIX wait status for signal 9 is 9 (WTERMSIG == 9).
              (check (fxand exit-st #x7F) => SIGKILL))
            ;; Standby Process B attaches non-destructively (no O_TRUNC) to the same `file-shm`.
            (let* ((tr-b   (create-staging-ensemble-wire-transport
                             "did:kont:standby-b" +interconnect-prov-file-shm+ shm-path 10 #f StagingLocalShmPolicy.))
                   (mesh-b (byzantine-mesh-create "did:kont:standby-b" #b0111 1 256))
                   (gs-b   (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh-b) 1))
                   (coord-b (create-pd-staging-handoff-coordinator tr-b gossip-state: gs-b epistemic-mesh: mesh-b))
                   (fsess-b (create-staging-federation-session "did:kont:standby-b" coord-b #f 1)))
              (with-cleanup-fast
                (close-pd-staging-handoff-coordinator! coord-b)
                (%admit-peer! fsess-b "did:kont:worker-a" 'local-shm "shm0" 1001 7 2)
                (let* ((rep  (federation-failover-and-revoke-cascade!
                               fsess-b "did:kont:worker-a" 5 '()))
                       (rec  (staging-failover-cascade-report-sigma-recovery rep))
                       (rgen (staging-sigma-recovery-commit-gen rec))
                       (rslot (staging-sigma-recovery-slot-bit rec))
                       (rpay (staging-sigma-recovery-payload-u8 rec)))
                  (check (staging-sigma-recovery-status rec) => 'recovered)
                  (check (>= rgen 3) => #t)
                  (check (u8vector-length rpay) => sigma-len)
                  ;; Exact byte-for-byte `memcmp == 0` over full 1.5 MiB Sigma_c cut!
                  (check (%u8vector-memcmp-zero? rpay (%make-sigma-pattern sigma-len rgen)) => #t)
                  ;; Unified revocation fence blocks stale-epoch zombie frames from dead Worker A.
                  (check (>= (staging-failover-cascade-report-effective-epoch rep) 5) => #t)
                  (check (federation-peer-authenticated? fsess-b "did:kont:worker-a") => #f)
                  (let ((zombie (make-u8vector 4096 0))
                        (zmesh  (byzantine-mesh-create "did:kont:worker-a" #b0111 1 256)))
                    (bucket-zero-pack-mesh-bitset-frame! zombie 0 zmesh 1 7 9001 20 1)
                    (check (pd-staging-admit-gossip-frame! coord-b zombie 0 0) => 'revoked-epoch))
                  ;; Multi-generation continuity: Standby B takes over leadership and publishes P_{rgen+1}.
                  ;; Must write into `1 - rslot` with strictly higher `commit-gen == rgen + 1`!
                  (let* ((next-expected-gen (fx+ rgen 1))
                         (other-slot (fxxor rslot 1))
                         (p-next (%make-sigma-pattern sigma-len next-expected-gen))
                         (pub-gen (federation-checkpoint-peer-sigma!
                                    fsess-b "did:kont:standby-b" 7001 20 p-next sigma-len)))
                    (check pub-gen => next-expected-gen)
                    ;; Simulate mid-write SIGKILL tearing `other-slot` payload -> Standby C MUST still
                    ;; recover Worker A's untouched `rslot` (`commit-gen == rgen`, `memcmp == 0`)!
                    (let* ((b-fast-ep (staging-transport-endpoint-fast-ep
                                        (staging-ensemble-wire-transport-staging-ep tr-b)))
                           (tear-off  (fx+ (staging-bucket3-pingpong-offset other-slot)
                                           +staging-envelope-bytes+ 64))
                           (corrupt   (make-u8vector 32 #xAA)))
                      (check (interconnect-ep-write-slice! b-fast-ep tear-off corrupt 0 32) => 0))
                    (let* ((tr-c1 (create-staging-ensemble-wire-transport
                                    "did:kont:standby-c1" +interconnect-prov-file-shm+ shm-path 10 #f StagingLocalShmPolicy.))
                           (coord-c1 (create-pd-staging-handoff-coordinator tr-c1)))
                      (with-cleanup-fast
                        (close-pd-staging-handoff-coordinator! coord-c1)
                        (let ((rec-c1 (pd-staging-takeover-peer-sigma! coord-c1 6)))
                          (check (staging-sigma-recovery-status rec-c1) => 'recovered)
                          (check (staging-sigma-recovery-slot-bit rec-c1) => rslot)
                          (check (staging-sigma-recovery-commit-gen rec-c1) => rgen)
                          (check (%u8vector-memcmp-zero?
                                   (staging-sigma-recovery-payload-u8 rec-c1)
                                   (%make-sigma-pattern sigma-len rgen)) => #t))))
                    ;; Re-publish clean `P_{rgen+2}` from Standby B -> Standby C2 MUST recover `rgen + 2`
                    ;; (proving zero regression to dead Worker A!).
                    (let* ((gen2 (fx+ rgen 2))
                           (p-next2 (%make-sigma-pattern sigma-len gen2))
                           (pub-gen2 (federation-checkpoint-peer-sigma!
                                       fsess-b "did:kont:standby-b" 7002 20 p-next2 sigma-len)))
                      (check pub-gen2 => gen2)
                      (let* ((tr-c2 (create-staging-ensemble-wire-transport
                                      "did:kont:standby-c2" +interconnect-prov-file-shm+ shm-path 10 #f StagingLocalShmPolicy.))
                             (coord-c2 (create-pd-staging-handoff-coordinator tr-c2)))
                        (with-cleanup-fast
                          (close-pd-staging-handoff-coordinator! coord-c2)
                          (let ((rec-c2 (pd-staging-takeover-peer-sigma! coord-c2 7)))
                            (check (staging-sigma-recovery-status rec-c2) => 'recovered)
                            (check (staging-sigma-recovery-commit-gen rec-c2) => gen2)
                            (check (%u8vector-memcmp-zero?
                                     (staging-sigma-recovery-payload-u8 rec-c2) p-next2) => #t)))))))))))))

    (test-case "2. Authenticated tri-backend zero-pinned-carrier async P/D dispatch (TB5 / RoCEv2 / Ascend)"
      (dock-blind-interconnect-port-capability! #t)
      (let ((slab (make-u8vector 8192 #x5A)))
        ;; (a) Apple TB5: 10 UC peers + 11th IP-deflect + bridge0 downgrade + unauth/revoked reject.
        (let* ((tr    (create-staging-ensemble-wire-transport
                        "did:kont:tb5-local" +interconnect-prov-still-loopback+ #f 10 #f StagingAppleTb5Policy.))
               (coord (create-pd-staging-handoff-coordinator tr))
               (ctrl  (create-tri-backend-controller 'apple-tb5 10))
               (cp    (create-staging-control-plane-registry ctrl))
               (fsess (create-staging-federation-session "did:kont:tb5-local" coord cp 1))
               (sched (pd-staging-handoff-scheduler coord))
               (res-vec (make-vector 14 #f)))
          (with-cleanup-fast
            (close-pd-staging-handoff-coordinator! coord)
            (let lp ((i 0))
              (when (fx< i 11)
                (%admit-peer! fsess (string-append "did:kont:tb5-p" (number->string i))
                              'apple-tb5 "rdma_en0" (fx+ 2000 i) (fx+ 10 i) 2)
                (lp (fx+ i 1))))
            (%admit-peer! fsess "did:kont:tb5-bridge" 'apple-tb5 "bridge0" 2099 30 2)
            (%admit-peer! fsess "did:kont:tb5-revoked" 'apple-tb5 "rdma_en0" 2100 31 2)
            (staging-handshake-revoke-ucan! cp 31 3 #f #f)
            ;; Launch 14 concurrent SRFI-226 fibers (11 rdma_en0 + bridge0 + unauth + revoked).
            (let lp ((i 0))
              (when (fx< i 11)
                (let ((idx i) (pdid (string-append "did:kont:tb5-p" (number->string i))))
                  (staging-nm-scheduler-run-actor! sched
                    (lambda ()
                      (vector-set! res-vec idx
                        (federation-authenticated-pd-dispatch-async!
                          fsess pdid "decode" idx slab 32768 #t 400 500 20)))))
                (lp (fx+ i 1))))
            (staging-nm-scheduler-run-actor! sched
              (lambda ()
                (vector-set! res-vec 11
                  (federation-authenticated-pd-dispatch-async!
                    fsess "did:kont:tb5-bridge" "decode" 11 slab 32768 #t 400 500 20))))
            (staging-nm-scheduler-run-actor! sched
              (lambda ()
                (vector-set! res-vec 12
                  (federation-authenticated-pd-dispatch-async!
                    fsess "did:kont:tb5-unknown" "decode" 12 slab 32768 #t 400 500 20))))
            (staging-nm-scheduler-run-actor! sched
              (lambda ()
                (vector-set! res-vec 13
                  (federation-authenticated-pd-dispatch-async!
                    fsess "did:kont:tb5-revoked" "decode" 13 slab 32768 #t 400 500 20))))
            (staging-nm-scheduler-drain-until-idle! sched #f 64)
            (check (staging-federation-dispatch-result-status (vector-ref res-vec 0)) => 'ok)
            (check (staging-federation-dispatch-result-hardware-route (vector-ref res-vec 0)) => 'uc-direct)
            (check (staging-federation-dispatch-result-status (vector-ref res-vec 10)) => 'ok-ip-escape)
            (check (staging-federation-dispatch-result-hardware-route (vector-ref res-vec 10)) => 'ip-deflect)
            (check (staging-federation-dispatch-result-status (vector-ref res-vec 11)) => 'ok-ip-escape)
            (check (staging-federation-dispatch-result-hardware-route (vector-ref res-vec 11)) => 'downgrade-ip-bypass)
            (check (staging-federation-dispatch-result-status (vector-ref res-vec 12)) => 'fail-closed-unauthenticated-peer)
            (check (staging-federation-dispatch-result-status (vector-ref res-vec 13)) => 'fail-closed-revoked-peer)
            (let* ((wstats (staging-wire-transport-stats tr))
                   (pool   (%aget wstats 'tx-scratch-pool)))
              (check (%aget pool 'inflight) => 0)
              (check (%aget wstats 'inflight-arena-slots) => 0))))

        ;; (b) Linux RoCEv2 (normal batched -> PFC escape) & Huawei Ascend (Plane-F -> strided/quarantined fail-closed).
        (let* ((tr    (create-staging-ensemble-wire-transport
                        "did:kont:roce-local" +interconnect-prov-still-loopback+ #f 10 #f StagingLinuxRocev2Policy.))
               (coord (create-pd-staging-handoff-coordinator tr))
               (ctrl  (create-tri-backend-controller 'linux-rocev2 10))
               (cp    (create-staging-control-plane-registry ctrl))
               (fsess (create-staging-federation-session "did:kont:roce-local" coord cp 1))
               (sched (pd-staging-handoff-scheduler coord))
               (r1-ab (make-atomic-box #f))
               (r2-ab (make-atomic-box #f)))
          (with-cleanup-fast
            (close-pd-staging-handoff-coordinator! coord)
            (%admit-peer! fsess "did:kont:roce-p0" 'linux-rocev2 "mlx5_0" 3001 40 2)
            (staging-nm-scheduler-run-actor! sched
              (lambda ()
                (atomic-box-set! r1-ab
                  (federation-authenticated-pd-dispatch-async!
                    fsess "did:kont:roce-p0" "decode" 0 slab 32768 #t 400 500 20 batch-wrs: 4)
                  (memory-order release))))
            (staging-nm-scheduler-drain-until-idle! sched #f 32)
            (check (staging-federation-dispatch-result-status (atomic-box-ref r1-ab (memory-order acquire))) => 'ok)
            (check (staging-federation-dispatch-result-hardware-route (atomic-box-ref r1-ab (memory-order acquire))) => 'roce-batched)
            ;; Inject RoCEv2 PFC pause -> forces zero-deadlock IP escape on next async dispatch.
            (check (roce-record-telemetry! ctrl 140.0 #t 250) => 'ip-escape-deflect)
            (staging-nm-scheduler-run-actor! sched
              (lambda ()
                (atomic-box-set! r2-ab
                  (federation-authenticated-pd-dispatch-async!
                    fsess "did:kont:roce-p0" "decode" 1 slab 32768 #t 400 500 20)
                  (memory-order release))))
            (staging-nm-scheduler-drain-until-idle! sched #f 32)
            (check (staging-federation-dispatch-result-status (atomic-box-ref r2-ab (memory-order acquire))) => 'ok-ip-escape)
            (check (%aget (tri-backend-controller-snapshot ctrl) 'roce-pfc-deadlocks) => 0)
            (check (%aget (%aget (staging-wire-transport-stats tr) 'tx-scratch-pool) 'inflight) => 0)))

        (let* ((tr    (create-staging-ensemble-wire-transport
                        "did:kont:ascend-local" +interconnect-prov-still-loopback+ #f 10 #f StagingAscendHixlPolicy.))
               (coord (create-pd-staging-handoff-coordinator tr))
               (ctrl  (create-tri-backend-controller 'ascend-hixl 10))
               (cp    (create-staging-control-plane-registry ctrl))
               (fsess (create-staging-federation-session "did:kont:ascend-local" coord cp 1))
               (sched (pd-staging-handoff-scheduler coord))
               (ok-ab (make-atomic-box #f))
               (s2-ab (make-atomic-box #f))
               (q-ab  (make-atomic-box #f)))
          (with-cleanup-fast
            (close-pd-staging-handoff-coordinator! coord)
            (%admit-peer! fsess "did:kont:ascend-d2" 'ascend-hixl "hixl0" 4002 50 2 'hixl-plane-f 2)
            (staging-nm-scheduler-run-actor! sched
              (lambda ()
                (atomic-box-set! ok-ab
                  (federation-authenticated-pd-dispatch-async!
                    fsess "did:kont:ascend-d2" "decode" 0 slab 32768 #t 400 500 20 aligned-offset: 512)
                  (memory-order release))))
            (staging-nm-scheduler-run-actor! sched
              (lambda ()
                (atomic-box-set! s2-ab
                  (federation-authenticated-pd-dispatch-async!
                    fsess "did:kont:ascend-d2" "decode" 1 slab 32768 #t 400 500 20 strided-2d?: #t)
                  (memory-order release))))
            (staging-nm-scheduler-drain-until-idle! sched #f 32)
            (check (staging-federation-dispatch-result-status (atomic-box-ref ok-ab (memory-order acquire))) => 'ok)
            (check (staging-federation-dispatch-result-hardware-route (atomic-box-ref ok-ab (memory-order acquire))) => 'hixl-plane-f)
            (check (staging-federation-dispatch-result-status (atomic-box-ref s2-ab (memory-order acquire))) => 'fail-closed-hardware)
            ;; Quarantine die 2 (`ACL 507015`) -> subsequent async dispatch fail-closes before staging ring.
            (ascend-report-die-fault! ctrl 2 +ascend-acl-die-poison-code+ #f 2)
            (staging-nm-scheduler-run-actor! sched
              (lambda ()
                (atomic-box-set! q-ab
                  (federation-authenticated-pd-dispatch-async!
                    fsess "did:kont:ascend-d2" "decode" 2 slab 32768 #t 400 500 20 aligned-offset: 512)
                  (memory-order release))))
            (staging-nm-scheduler-drain-until-idle! sched #f 32)
            (check (staging-federation-dispatch-result-status (atomic-box-ref q-ab (memory-order acquire))) => 'fail-closed-hardware)
            (check (>= (%aget (federation-session-snapshot fsess) 'auth-dispatch-reject-hw) 2) => #t)
            (check (%aget (%aget (staging-wire-transport-stats tr) 'tx-scratch-pool) 'inflight) => 0)))))

    (test-case "3. Authenticated Federated Tree-Race rejects unauth/revoked peers before ring touch & recycles all slabs"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((tr    (create-staging-ensemble-wire-transport
                      "did:kont:race-leader" +interconnect-prov-still-loopback+ #f 10 #f StagingLocalShmPolicy.))
             (coord (create-pd-staging-handoff-coordinator tr))
             (fsess (create-staging-federation-session "did:kont:race-leader" coord #f 1))
             (cp    (staging-federation-session-control-plane fsess))
             (slab  (make-u8vector 4096 #x7C)))
        (with-cleanup-fast
          (close-pd-staging-handoff-coordinator! coord)
          (%admit-peer! fsess "did:kont:race-p0" 'local-shm "shm0" 5000 60 2)
          (%admit-peer! fsess "did:kont:race-p1" 'local-shm "shm0" 5001 61 2)
          (%admit-peer! fsess "did:kont:race-p2" 'local-shm "shm0" 5002 62 2)
          (%admit-peer! fsess "did:kont:race-p3" 'local-shm "shm0" 5003 63 2)
          (%admit-peer! fsess "did:kont:race-revoked" 'local-shm "shm0" 5004 64 2)
          (staging-handshake-revoke-ucan! cp 64 3 #f #f)
          ;; All-unauthorized cohort must fail-closed with 0 fibers launched and 0 ring bytes.
          (let ((bad-res (federation-authenticated-tree-race!
                           fsess '("did:kont:race-unknown" "did:kont:race-revoked")
                           "decode" 0 slab 32768 #t 400 500 20)))
            (check (pd-tree-race-result-status bad-res) => 'fail-closed-unauthenticated)
            (check (pd-tree-race-result-launched-branches bad-res) => 0)
            (check (%aget (staging-wire-transport-stats tr) 'fast-tx) => 0))
          ;; Mixed cohort: 2 rejected fail-closed, 4 authenticated fibers race, 1 wins, 3 cancel cleanly.
          (let ((ok-res (federation-authenticated-tree-race!
                          fsess
                          '("did:kont:race-unknown" "did:kont:race-revoked"
                            "did:kont:race-p0" "did:kont:race-p1"
                            "did:kont:race-p2" "did:kont:race-p3")
                          "decode" 1 slab 32768 #t 400 500 20)))
            (check (pd-tree-race-result-status ok-res) => 'ok)
            (check (pd-tree-race-result-launched-branches ok-res) => 4)
            (check (pd-tree-race-result-cancelled-losers ok-res) => 3)
            (check (and (member (pd-tree-race-result-winner-peer-did ok-res)
                                '("did:kont:race-p0" "did:kont:race-p1"
                                  "did:kont:race-p2" "did:kont:race-p3")) #t) => #t)
            (let* ((snap   (federation-session-snapshot fsess))
                   (wstats (staging-wire-transport-stats tr))
                   (pool   (%aget wstats 'tx-scratch-pool)))
              (check (%aget snap 'auth-dispatch-reject-unauth) => 2)
              (check (%aget snap 'auth-dispatch-reject-revoked) => 2)
              (check (%aget snap 'auth-dispatch-ok) => 1)
              (check (%aget pool 'inflight) => 0)
              (check (%aget wstats 'inflight-arena-slots) => 0)))
          (let ((geom (create-staging-arena-geometry)))
            (check (staging-arena-bucket3-sync-recovered! geom 1 5) => 5)
            (check (staging-arena-bucket3-next-write-slot geom) => 0)
            (check (staging-arena-bucket3-sync-recovered! geom 1 2) => 5)))))

    (test-case "4. True dual-process POSIX file-shm 32:1 EMUU-KV TX -> Cluster RX zero-copy emmu-seq + real SIGKILL failover"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((shm-path  (string-append "/tmp/kontinuum-dual-batch-sigkill-"
                                       (number->string (getpid)) ".shm"))
             (sigma-len 1572864)
             (child-expr (%build-child-batch-and-sigma-worker-expr shm-path sigma-len)))
        (when (file-exists? shm-path) (delete-file shm-path))
        (with-cleanup-fast
          (when (file-exists? shm-path) (delete-file shm-path))
          (let* ((proc       (open-process
                               (list path: "gxi"
                                     arguments: (list "-e" child-expr)
                                     stdin-redirection: #f
                                     stdout-redirection: #t
                                     stderr-redirection: #f)))
                 (child-pid  (process-pid proc))
                 (meta       (read proc))
                 (_nl        (read-line proc))
                 (ready-line (read-line proc)))
            (check ready-line => "BATCH_AND_SIGMA_READY")
            (let* ((ex-pair  (car meta))
                   (cm-pair  (cadr meta))
                   (ex-offs  (%list->s32vector (car ex-pair)))
                   (ex-flens (%list->s32vector (cadr ex-pair)))
                   (cm-offs  (%list->s32vector (car cm-pair)))
                   (cm-flens (%list->s32vector (cadr cm-pair)))
                   ;; Process B attaches non-destructively to the SAME POSIX `file-shm` 32 MiB ring.
                   (tr-b     (create-staging-ensemble-wire-transport
                               "did:kont:decode-b" +interconnect-prov-file-shm+ shm-path 10 #f StagingLocalShmPolicy.))
                   (coord-b  (create-pd-staging-handoff-coordinator tr-b))
                   (fsess-b  (create-staging-federation-session "did:kont:decode-b" coord-b #f 1))
                   (cs-b     (make-cluster-state
                               #f #f #f #f '()
                               (make-atomic-fxbox 1)
                               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                               (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
                   (ledger-b (cluster-credit-ledger cs-b))
                   (arena-b  (emmu-arena-create 64 4096))
                   (need     '((host-mb . 64) (device-mb . 128) (batch-slots . 1) (kv-pages . 16)))
                   (cap      '((host-mb . 512) (device-mb . 1024) (batch-slots . 8) (kv-pages . 64))))
              (with-cleanup-fast
                (begin (emmu-arena-destroy! arena-b)
                       (close-pd-staging-handoff-coordinator! coord-b))
                (cluster-register-staging-federation-session! cs-b fsess-b)
                (let ((w-a (make-cluster-worker
                             "n-prefill-a" "did:kont:prefill-a" (Handle "did:kont:prefill-a" "n-prefill-a")
                             "audit" #t
                             (make-atomic-fxbox 1) (make-atomic-fxbox 1)
                             (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                             (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
                  (cluster-state-register-worker! cs-b w-a)
                  (cluster-set-worker-role! cs-b "n-prefill-a" 'hybrid)
                  (cluster-set-worker-credit! cs-b "n-prefill-a" cap))
                (%admit-peer! fsess-b "did:kont:prefill-a" 'local-shm "shm0" 7001 77 2)
                ;; 1. Cross-process MAP_SHARED rehydration of 16 `zero-ulp-exact` blocks into live `emmu-seq` (`memcmp == 0`).
                (let* ((r-ex  (cluster-rehydrate-staging-pd-batch!
                                cs-b "dual-ex" need arena-b ex-offs ex-flens
                                target-node-id: "n-prefill-a" count: 16 dedup?: #t assemble-seq?: #t require-0ulp?: #t))
                       (seq-ex (cluster-staging-pd-rx-result-assembled-seq r-ex))
                       (r-cm  (cluster-rehydrate-staging-pd-batch!
                                cs-b "dual-cm" need arena-b cm-offs cm-flens
                                target-node-id: "n-prefill-a" count: 16 dedup?: #t assemble-seq?: #t require-0ulp?: #t))
                       (seq-cm (cluster-staging-pd-rx-result-assembled-seq r-cm))
                       (chk    (make-u8vector 4096 0)))
                  (check (cluster-staging-pd-rx-result-status r-ex) => 'ok-rehydrated)
                  (check (cluster-staging-pd-rx-result-blocks-admitted r-ex) => 16)
                  (check (cluster-staging-pd-rx-result-all-conserved? r-ex) => #t)
                  (check (emmu-seq? seq-ex) => #t)
                  (check (emmu-seq-block-count seq-ex) => 16)
                  (check (cluster-staging-pd-rx-result-status r-cm) => 'ok-rehydrated)
                  (check (cluster-staging-pd-rx-result-blocks-admitted r-cm) => 16)
                  (check (cluster-staging-pd-rx-result-all-conserved? r-cm) => #t)
                  (check (emmu-seq? seq-cm) => #t)
                  (check (emmu-seq-block-count seq-cm) => 16)
                  (check (emmu-arena-live-blocks arena-b) => 32)
                  ;; Verify exact bit-for-bit `memcmp == 0` across all 16 `zero-ulp-exact` slabs!
                  (let vlp ((i 0))
                    (when (fx< i 16)
                      (check (emmu-slab-read-bytes! arena-b (emmu-seq-block-at seq-ex i) chk 0 4096) => 0)
                      (check (%u8vector-memcmp-zero? chk (%make-f32-kv-slab i)) => #t)
                      (vlp (fx+ i 1))))
                  ;; Verify bounded MXFP4 float reconstruction across all 16 `calm` slabs!
                  (let clp ((i 0))
                    (when (fx< i 16)
                      (check (emmu-slab-read-bytes! arena-b (emmu-seq-block-at seq-cm i) chk 0 4096) => 0)
                      (let* ((ref (%make-f32-kv-slab (fx+ 100 i)))
                             (v-got (##ieee754-32->flonum (u8-ref-u32-le chk 0)))
                             (v-ref (##ieee754-32->flonum (u8-ref-u32-le ref 0))))
                        ;; OCP MXFP4 E2M1 grid over [-2.375, 2.375] has exact max rounding error <= 0.5.
                        (check (fl> (fl* v-got v-ref) 0.0) => #t)
                        (check (fl<= (flabs (fl- v-got v-ref)) 0.51) => #t))
                      (clp (fx+ i 1))))
                  ;; 2. Genuine POSIX `SIGKILL` (`kill -9`) on Child Process A -> Bucket-3 `Sigma_c` takeover + UCAN fence!
                  (kill child-pid SIGKILL)
                  (let ((exit-st (process-status proc)))
                    (close-port proc)
                    (check (fxand exit-st #x7F) => SIGKILL))
                  (let* ((rep  (federation-failover-and-revoke-cascade! fsess-b "did:kont:prefill-a" 5 '()))
                         (rec  (staging-failover-cascade-report-sigma-recovery rep))
                         (rgen (staging-sigma-recovery-commit-gen rec))
                         (rpay (staging-sigma-recovery-payload-u8 rec)))
                    (check (staging-sigma-recovery-status rec) => 'recovered)
                    (check (>= rgen 3) => #t)
                    (check (%u8vector-memcmp-zero? rpay (%make-sigma-pattern sigma-len rgen)) => #t))
                  ;; 3. Post-SIGKILL revocation fences any subsequent RX rehydration pre-credit (`0` credit churn)!
                  (let* ((acq-before (%aget (credit-ledger-stats ledger-b) 'total-acquires))
                         (r-dead (cluster-rehydrate-staging-pd-batch!
                                   cs-b "dual-dead" need arena-b ex-offs ex-flens
                                   target-node-id: "n-prefill-a" count: 16 dedup?: #f assemble-seq?: #t)))
                    (check (cluster-staging-pd-rx-result-status r-dead) => 'fail-closed-unauthenticated)
                    (check (cluster-staging-pd-rx-result-credit-acquired? r-dead) => #f)
                    (check (%aget (credit-ledger-stats ledger-b) 'total-acquires) => acq-before))
                  ;; 4. Clean release of both zero-copy assembled `emmu-seq`s -> `0` live Plane-A slabs, `100%` credits conserved!
                  (emmu-seq-release-all! seq-ex)
                  (emmu-seq-release-all! seq-cm)
                  (check (emmu-arena-live-blocks arena-b) => 0)
                  (check (credit-ledger-all-conserved? ledger-b) => #t))))))))))
