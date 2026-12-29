;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Authenticated Federation Session, ACL 507015 Quarantine Cascade,
;;; and Dual-Process OS `SIGKILL` (`kill -9`) `POSIX shm` E2E Test
;;; (`t/yanxu/Server/staging-federation-session-e2e-test.ss`).

(import :std/test
        :std/misc/process
        :std/os/pid
        :std/sync/atomic
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 staging-bucket-frame-bytes)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
                 dock-blind-interconnect-port-capability!)
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-epistemic-mesh
                 byzantine-mesh-create
                 byzantine-epistemic-mesh-word-count
                 byzantine-epistemic-mesh-bitset-u32
                 byzantine-mesh-revocation-epoch)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/objects
                 bucket-zero-gossip-state
                 create-bucket-zero-gossip-state
                 bucket-zero-gossip-state-rev-epoch-af)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/gossip-plane
                 bucket-zero-pack-mesh-bitset-frame!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
                 emmu-arena-create emmu-arena-destroy! emmu-arena-live-blocks
                 emmu-slab-read-bytes! emmu-slab-release-batch!)
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-stream
                 staging-batch-tx-receipt-doorbells-rung
                 staging-batch-tx-receipt-wrs-posted
                 staging-batch-tx-receipt-receipts
                 staging-wire-transport-send-encoded-kv-batch!)
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-rx-stream
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session)

(export staging-federation-session-e2e-test)

(dock-blind-interconnect-port-capability!)

(def (%make-pattern-u8 (n : :fixnum) (seed : :fixnum))
  (let ((v (make-u8vector n 0))
        (tile (fxmin n 4096)))
    (let lp ((i 0))
      (when (fx< i tile)
        (u8vector-set! v i (fxand (fx+ seed (fx* i 17)) 255))
        (lp (fx+ i 1))))
    (let fill ((filled tile))
      (when (fx< filled n)
        (let ((chunk (fxmin filled (fx- n filled))))
          (subu8vector-move! v 0 chunk v filled)
          (fill (fx+ filled chunk)))))
    v))

(def (%alist-ref al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%make-gossip-coord (did : :string) (profile : :symbol) (init-ep : :fixnum) (seed-word : :integer)
                         (shared-tr : :t := #f))
  (let* ((tr    (or shared-tr (open-staging-transport-from-env did profile-override: profile)))
         (mesh  (byzantine-mesh-create did #b0111 init-ep 256))
         (gs    (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh) init-ep))
         (bs    (:- (byzantine-epistemic-mesh-bitset-u32 mesh) :u32vector))
         (coord (create-pd-staging-handoff-coordinator tr gossip-state: gs epistemic-mesh: mesh)))
    (u32vector-set! bs 0 seed-word)
    coord))

(def staging-federation-session-e2e-test
  (test-suite "Unified Authenticated Federation Session & Dual-Process SIGKILL E2E"

    ;; ------------------------------------------------------------------------
    ;; 1. Real Dual-Process OS `SIGKILL` (`kill -9`) `POSIX shm` Federation E2E
    ;;    (Runs first before parent opens any 64 MiB arenas so parent+child
    ;;     process-group RSS stays bounded well under 1 GiB.)
    ;; ------------------------------------------------------------------------
    (test-case "Dual-process OS kill -9 SIGKILL federation worker crash + cascade takeover + cluster-wide zombie fence"
      (let* ((uid        (string-append
                           (number->string (getpid)) "-"
                           (number->string (fxand (inexact->exact (floor (time->seconds (current-time)))) #xFFFFFF))))
             (arena-path (string-append "/tmp/kontinuum-federation-e2e-arena-" uid ".bin"))
             (ready-path (string-append "/tmp/kontinuum-federation-e2e-ready-" uid ".txt"))
             (child-src  (string-append "/tmp/kontinuum-federation-e2e-worker-a-" uid ".ss"))
             (cut-bytes  1052672))
        (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                  (list arena-path ready-path child-src))
        (call-with-output-file child-src
          (lambda (port)
            (display "(import :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter\n" port)
            (display "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff\n" port)
            (display "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session)\n" port)
            (display "(dock-blind-interconnect-port-capability!)\n" port)
            (display "(def (mk-cut n seed)\n" port)
            (display "  (let ((v (make-u8vector n 0)) (tile (fxmin n 4096)))\n" port)
            (display "    (let lp ((i 0)) (when (fx< i tile) (u8vector-set! v i (fxand (fx+ seed (fx* i 17)) 255)) (lp (fx+ i 1))))\n" port)
            (display "    (let fill ((f tile)) (when (fx< f n) (let ((c (fxmin f (fx- n f)))) (subu8vector-move! v 0 c v f) (fill (fx+ f c))))) v))\n" port)
            (display (string-append "(let* ((tr (open-staging-transport-from-env \"did:fed:worker-a\" profile-override: 'file-shm path-override: \"" arena-path "\"))\n") port)
            (display "       (coord (create-pd-staging-handoff-coordinator tr))\n" port)
            (display "       (fsess (create-staging-federation-session \"did:fed:worker-a\" coord))\n" port)
            (display "       (cut1 (mk-cut 1052672 23))\n" port)
            (display "       (cut2 (mk-cut 1052672 89)))\n" port)
            (display "  (federation-checkpoint-peer-sigma! fsess \"did:fed:worker-a\" 9101 25 cut1)\n" port)
            (display "  (federation-checkpoint-peer-sigma! fsess \"did:fed:worker-a\" 9102 30 cut2)\n" port)
            (display (string-append "  (call-with-output-file \"" ready-path "\" (lambda (p) (display \"READY\" p)))\n") port)
            (display "  (let hang () (thread-sleep! 0.05) (hang)))\n" port)))
        (let ((proc (open-process
                      (list path: "gxi"
                            arguments: (list "-:h256000" child-src)
                            stdin-redirection: #f
                            stdout-redirection: #f
                            stderr-redirection: #f))))
          (unwind-protect
            (begin
              (let wait ((tries 0))
                (when (and (not (file-exists? ready-path)) (fx< tries 400))
                  (thread-sleep! 0.05)
                  (wait (fx+ tries 1))))
              (check (file-exists? ready-path) => #t)
              ;; Real OS `SIGKILL` (`kill -9`) killing Worker A mid-flight!
              (let ((pid (process-pid proc)))
                (run-process (list "kill" "-9" (number->string pid)) coprocess: void)
                (process-status proc))

              ;; Surviving Federation Coordinator B attaches to the SAME shared 32 MiB `POSIX shm` file!
              (let* ((expected (%make-pattern-u8 cut-bytes 89))
                     (offs     (make-canonical-staging-bucket-offsets))
                     (tr-b     (open-staging-transport-from-env
                                 "did:fed:coord-b" profile-override: 'file-shm path-override: arena-path))
                     (mesh-b   (byzantine-mesh-create "did:fed:coord-b" #b0111 4 256))
                     (gs-b     (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh-b) 4))
                     (_seed    (u32vector-set! (:- (byzantine-epistemic-mesh-bitset-u32 mesh-b) :u32vector) 0 #x0000A55A))
                     (coord-b  (create-pd-staging-handoff-coordinator tr-b gossip-state: gs-b epistemic-mesh: mesh-b))
                     (fs-b     (create-staging-federation-session "did:fed:coord-b" coord-b #f 4))
                     (coord-p1 (%make-gossip-coord "did:fed:peer-1" 'local-shm 4 #x00000001 tr-b))
                     (coord-p2 (%make-gossip-coord "did:fed:peer-2" 'local-shm 4 #x00000002 tr-b)))
                ;; Register Worker A's pre-crash session so the cascade revokes its UCAN slot 55 cluster-wide.
                (let-values (((st _s)
                              (federation-admit-peer-offer!
                                fs-b (make-staging-handshake-offer
                                       "did:fed:worker-a" 'local-shm "shm0" 501 0 offs 55 1 5 'none 0 #f))))
                  (check st => 'admitted))

                ;; Forge a stale-epoch zombie Bucket-0 frame from dead Worker A (epoch 8 < new-epoch 9).
                (let* ((zmesh  (byzantine-mesh-create "did:fed:worker-a" #b0111 4 256))
                       (zframe (make-u8vector (staging-bucket-frame-bytes 0) 0)))
                  (u32vector-set! (:- (byzantine-epistemic-mesh-bitset-u32 zmesh) :u32vector) 0 #x70000000)
                  (bucket-zero-pack-mesh-bitset-frame! zframe 0 zmesh 0 55 9201 20 8 0)

                  (let* ((rep  (federation-failover-and-revoke-cascade!
                                 fs-b "did:fed:worker-a" 9 (list coord-p1 coord-p2)
                                 epoch-seq: 9300
                                 risk-mnats: 20
                                 adversary-frames: (list zframe)))
                         (rec  (staging-failover-cascade-report-sigma-recovery rep))
                         (wave (staging-failover-cascade-report-gossip-wave-report rep)))
                    ;; 1. Exact `memcmp == 0` Bucket-3 `Sigma_c` hot-takeover from killed Worker A!
                    (check (staging-sigma-recovery-status rec) => 'recovered)
                    (check (staging-sigma-recovery-epoch-seq rec) => 9102)
                    (check (equal? (staging-sigma-recovery-payload-u8 rec) expected) => #t)
                    ;; 2. Dead Worker A revoked & unified epoch >= 9 propagated across Coordinator B + Peers 1 & 2!
                    (check (staging-failover-cascade-report-die-quarantined? rep) => #f)
                    (check (staging-failover-cascade-report-revoked-sessions rep) => 1)
                    (check (fx>= (staging-failover-cascade-report-effective-epoch rep) 9) => #t)
                    (check (federation-peer-authenticated? fs-b "did:fed:worker-a") => #f)
                    ;; 3. Zombie frame rejected on BOTH surviving peers; honest wave converged!
                    (check (staging-gossip-wave-report-frames-admitted wave) => 2)
                    (check (staging-gossip-wave-report-frames-rejected wave) => 2)
                    (let ((gs1-ep (atomic-fxbox-ref
                                    (bucket-zero-gossip-state-rev-epoch-af
                                      (:- (pd-staging-handoff-coordinator-gossip-state coord-p1)
                                          bucket-zero-gossip-state))
                                    (memory-order acquire)))
                          (gs2-ep (atomic-fxbox-ref
                                    (bucket-zero-gossip-state-rev-epoch-af
                                      (:- (pd-staging-handoff-coordinator-gossip-state coord-p2)
                                          bucket-zero-gossip-state))
                                    (memory-order acquire))))
                      (check (fx>= gs1-ep 9) => #t)
                      (check (fx>= gs2-ep 9) => #t))))

                ;; 4. Coordinator B continues checkpointing under `local-did` while revoked Worker A is rejected!
                (check (fx> (federation-checkpoint-peer-sigma! fs-b "did:fed:coord-b" 9103 25 expected cut-bytes) 0) => #t)
                (check (federation-checkpoint-peer-sigma! fs-b "did:fed:worker-a" 9104 25 expected cut-bytes) => -1)

                (let ((snap (federation-session-snapshot fs-b)))
                  (check (%alist-ref snap 'failover-cascades 0) => 1)
                  (check (%alist-ref snap 'revocation-waves 0) => 1)
                  (check (%alist-ref snap 'sigma-checkpoint-reject-auth 0) => 1))
                (close-pd-staging-handoff-coordinator! coord-b)
                (##gc)))
            (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                      (list arena-path ready-path child-src))))))

    ;; ------------------------------------------------------------------------
    ;; 2. Fail-Closed Auth Gate, Tri-Backend Routing & Revoked Peer Cutoff
    ;; ------------------------------------------------------------------------
    (test-case "Authenticated P/D dispatch & Sigma_c checkpoint enforce fail-closed pre-RTR and revocation gates"
      (let* ((offs     (make-canonical-staging-bucket-offsets))
             (coord-tb (%make-gossip-coord "did:fed:tb5-host" 'apple-tb5 1 #x00001111))
             (fs-tb    (create-staging-federation-session "did:fed:tb5-host" coord-tb #f 2))
             (slab-19k (%make-pattern-u8 19000 13))
             (cut-u8   (%make-pattern-u8 1052672 29)))
        ;; 2a. Initial control-plane epoch must advance monotonically to 2 and fence stale epoch-2 offers.
        (check (%alist-ref (staging-control-plane-snapshot (staging-federation-session-control-plane fs-tb))
                           'min-revocation-epoch 0)
               => 2)
        (let-values (((st-stale _s0)
                      (federation-admit-peer-offer!
                        fs-tb (make-staging-handshake-offer
                                "did:peer:stale" 'apple-tb5 "rdma_en0" 100 0 offs 40 1 2 'none 0 #f))))
          (check st-stale => 'reject-stale-epoch))

        ;; 2b. Unauthenticated peer MUST be rejected BEFORE touching the 32 MiB staging ring.
        (check (federation-peer-authenticated? fs-tb "did:peer:unknown") => #f)
        (let ((r-unauth (federation-authenticated-pd-dispatch!
                          fs-tb "did:peer:unknown" "decode/kv" 0 slab-19k
                          32768 #t 400 500 30)))
          (check (staging-federation-dispatch-result-status r-unauth) => 'fail-closed-unauthenticated-peer)
          (check (staging-federation-dispatch-result-hardware-route r-unauth) => 'unauthenticated)
          (check (staging-federation-dispatch-result-backend-result r-unauth) => #f))
        (check (federation-checkpoint-peer-sigma! fs-tb "did:peer:unknown" 1001 25 cut-u8) => -1)
        (check (%alist-ref (pd-staging-coordinator-stats coord-tb) 'handoffs-ok 0) => 0)
        (check (%alist-ref (pd-staging-coordinator-stats coord-tb) 'sigma-checkpoints 0) => 0)

        ;; 2c. Admit raw TB5 `rdma_en0` peer + downgraded `bridge0` peer (`session-epoch = 3 > min-rev-epoch 2`).
        (let-values (((st1 _s1)
                      (federation-admit-peer-offer!
                        fs-tb (make-staging-handshake-offer
                                "did:peer:tb5-fast" 'apple-tb5 "rdma_en0" 101 0 offs 41 1 3 'none 0 #f)))
                     ((st2 _s2)
                      (federation-admit-peer-offer!
                        fs-tb (make-staging-handshake-offer
                                "did:peer:tb5-br0" 'apple-tb5 "bridge0" 102 0 offs 42 1 3 'none 0 #f))))
          (check st1 => 'admitted)
          (check st2 => 'downgraded-ip))
        (check (federation-peer-authenticated? fs-tb "did:peer:tb5-fast") => #t)
        (check (federation-peer-authenticated? fs-tb "did:peer:tb5-br0") => #t)

        ;; 2d. Authenticated direct TB5 dispatch with Shannon 19x collapse + Bucket-0 piggyback.
        (let* ((r-fast (federation-authenticated-pd-dispatch!
                         fs-tb "did:peer:tb5-fast" "decode/kv" 1 slab-19k
                         32768 #t 400 500 35 piggyback-gossip?: #t))
               (bres   (staging-federation-dispatch-result-backend-result r-fast))
               (hres   (tri-backend-dispatch-result-handoff-result bres)))
          (check (staging-federation-dispatch-result-status r-fast) => 'ok)
          (check (staging-federation-dispatch-result-session-epoch r-fast) => 3)
          (check (pd-staging-handoff-result-shannon-bytes-saved hres) => 17892)
          (check (pd-staging-handoff-result-gossip-piggybacked? hres) => #t))

        ;; 2e. Authenticated `bridge0` downgraded peer routes via `'ok-ip-escape` with `tb5-bridge-zero-bound == 0`.
        (let* ((r-br0 (federation-authenticated-pd-dispatch!
                        fs-tb "did:peer:tb5-br0" "decode/kv" 2 slab-19k
                        32768 #t 400 500 35))
               (cp-st (staging-control-plane-snapshot (staging-federation-session-control-plane fs-tb)))
               (tb-st (%alist-ref cp-st 'tri-backend '())))
          (check (staging-federation-dispatch-result-status r-br0) => 'ok-ip-escape)
          (check (staging-federation-dispatch-result-hardware-route r-br0) => 'downgrade-ip-bypass)
          (check (%alist-ref tb-st 'tb5-bridge-zero-bound -1) => 0))

        ;; 2f. Local self-checkpoint and admitted-peer checkpoint succeed.
        (check (fx> (federation-checkpoint-peer-sigma! fs-tb "did:fed:tb5-host" 2001 25 cut-u8) 0) => #t)
        (check (fx> (federation-checkpoint-peer-sigma! fs-tb "did:peer:tb5-fast" 2002 25 cut-u8) 0) => #t)

        ;; 2g. Revoke `did:peer:tb5-fast` UCAN slot 41 -> subsequent P/D dispatch & Sigma_c checkpoint fail closed!
        (let ((killed (staging-handshake-revoke-ucan!
                        (staging-federation-session-control-plane fs-tb)
                        41 5
                        (pd-staging-handoff-coordinator-gossip-state coord-tb)
                        (pd-staging-handoff-coordinator-epistemic-mesh coord-tb))))
          (check killed => 1)
          (check (federation-peer-authenticated? fs-tb "did:peer:tb5-fast") => #f)
          (let ((r-rev (federation-authenticated-pd-dispatch!
                         fs-tb "did:peer:tb5-fast" "decode/kv" 3 slab-19k
                         32768 #t 400 500 35)))
            (check (staging-federation-dispatch-result-status r-rev) => 'fail-closed-revoked-peer)
            (check (staging-federation-dispatch-result-hardware-route r-rev) => 'revoked)
            (check (staging-federation-dispatch-result-backend-result r-rev) => #f))
          (check (federation-checkpoint-peer-sigma! fs-tb "did:peer:tb5-fast" 2003 25 cut-u8) => -1))

        ;; 2h. Verify federation snapshot counters.
        (let ((snap (federation-session-snapshot fs-tb)))
          (check (%alist-ref snap 'local-did "") => "did:fed:tb5-host")
          (check (%alist-ref snap 'auth-dispatch-ok 0) => 2)
          (check (%alist-ref snap 'auth-dispatch-reject-unauth 0) => 1)
          (check (%alist-ref snap 'auth-dispatch-reject-revoked 0) => 1)
          (check (%alist-ref snap 'sigma-checkpoint-reject-auth 0) => 2)
          (check (%alist-ref (%alist-ref snap 'coordinator '()) 'handoffs-ok 0) => 2))
        (close-pd-staging-handoff-coordinator! coord-tb)
        (##gc))

      ;; 2i. Linux RoCEv2 authenticated batched dispatch check.
      (let* ((offs    (make-canonical-staging-bucket-offsets))
             (coord-r (%make-gossip-coord "did:fed:roce-host" 'linux-rocev2 1 #x00002222))
             (fs-r    (create-staging-federation-session "did:fed:roce-host" coord-r))
             (slab    (%make-pattern-u8 8192 41)))
        (let-values (((st _s)
                      (federation-admit-peer-offer!
                        fs-r (make-staging-handshake-offer
                               "did:peer:roce-0" 'linux-rocev2 "mlx5_0" 201 3 offs 51 1 2 'none 0 #t))))
          (check st => 'admitted))
        (let ((r (federation-authenticated-pd-dispatch!
                   fs-r "did:peer:roce-0" "decode/kv" 0 slab 32768 #t 400 500 30 batch-wrs: 8)))
          (check (staging-federation-dispatch-result-status r) => 'ok)
          (check (staging-federation-dispatch-result-hardware-route r) => 'roce-batched))
        (close-pd-staging-handoff-coordinator! coord-r))
      ;; 2j. Local-SHM authenticated multi-block batch dispatch honors `max-batch-wrs: 8` (`2` doorbells for 16 WRs).
      (let* ((offs    (make-canonical-staging-bucket-offsets))
             (coord-b (%make-gossip-coord "did:fed:batch-host" 'local-shm 1 #x00003333))
             (fs-b    (create-staging-federation-session "did:fed:batch-host" coord-b))
             (slabs16 (make-vector 16 (%make-pattern-u8 4096 19))))
        (let-values (((st _s)
                      (federation-admit-peer-offer!
                        fs-b (make-staging-handshake-offer
                               "did:peer:batch-0" 'local-shm "shm0" 211 0 offs 52 1 2 'none 0 #f))))
          (check st => 'admitted))
        (let* ((rb (federation-authenticated-pd-batch-dispatch!
                     fs-b "did:peer:batch-0" "decode/kv" 0 slabs16 32768 #t 400 500 10 max-batch-wrs: 8))
               (br (staging-federation-dispatch-result-backend-result rb)))
          (check (staging-federation-dispatch-result-status rb) => 'ok)
          (check (staging-batch-tx-receipt-doorbells-rung br) => 2)
          (check (staging-batch-tx-receipt-wrs-posted br) => 16))
        (close-pd-staging-handoff-coordinator! coord-b))
      (##gc))

    ;; ------------------------------------------------------------------------
    ;; 3. Ascend ACL 507015 Quarantine + UCAN Revocation + Sigma_c + Gossip Wave
    ;; ------------------------------------------------------------------------
    (test-case "Ascend ACL 507015 failover cascade quarantines die, revokes UCAN, recovers Sigma_c, and fences surviving mesh"
      (let* ((offs     (make-canonical-staging-bucket-offsets))
             (coord-0  (%make-gossip-coord "did:ascend:host" 'ascend-hixl 2 #x0000C00C))
             (tr-0     (pd-staging-handoff-coordinator-transport coord-0))
             (coord-s1 (%make-gossip-coord "did:ascend:s1"   'local-shm   2 #x00001010 tr-0))
             (coord-s2 (%make-gossip-coord "did:ascend:s2"   'local-shm   2 #x00000202 tr-0))
             (fs       (create-staging-federation-session "did:ascend:host" coord-0 #f 2))
             (cp       (staging-federation-session-control-plane fs))
             (ctrl     (staging-control-plane-registry-controller cp))
             (slab     (%make-pattern-u8 16384 53))
             (cut-u8   (%make-pattern-u8 1052672 67)))
        ;; Admit Peer A on die 2, Peer A2 sharing die 2 with distinct UCAN (tests hardware quarantine gate),
        ;; and Peer B on healthy die 3.
        (let-values (((sa _1)
                      (federation-admit-peer-offer!
                        fs (make-staging-handshake-offer
                             "did:ascend:peer-a" 'ascend-hixl "hixl0" 301 0 offs 77 1 3 'hixl-plane-f 2 #f)))
                     ((sa2 _2)
                      (federation-admit-peer-offer!
                        fs (make-staging-handshake-offer
                             "did:ascend:peer-a2" 'ascend-hixl "hixl0" 302 0 offs 78 1 3 'hixl-plane-f 2 #f)))
                     ((sb _3)
                      (federation-admit-peer-offer!
                        fs (make-staging-handshake-offer
                             "did:ascend:peer-b" 'ascend-hixl "hixl0" 303 0 offs 88 1 3 'hixl-plane-f 3 #f))))
          (check sa => 'admitted)
          (check sa2 => 'admitted)
          (check sb => 'admitted))

        ;; Peer A dispatches authenticated P/D slab & commits Bucket-3 `Sigma_c` cut.
        (let ((r-a (federation-authenticated-pd-dispatch!
                     fs "did:ascend:peer-a" "decode/kv" 0 slab 32768 #t 400 500 30)))
          (check (staging-federation-dispatch-result-status r-a) => 'ok)
          (check (staging-federation-dispatch-result-hardware-route r-a) => 'hixl-plane-f))
        (check (fx> (federation-checkpoint-peer-sigma! fs "did:ascend:peer-a" 4001 30 cut-u8) 0) => #t)

        ;; Craft two red-team adversary frames: (1) Law-3 risk=106 poison, (2) stale-epoch zombie at epoch 5.
        (let* ((adv-mesh   (byzantine-mesh-create "did:adv:byz" #b0111 1 256))
               (adv-bs     (:- (byzantine-epistemic-mesh-bitset-u32 adv-mesh) :u32vector))
               (f-law3     (make-u8vector (staging-bucket-frame-bytes 0) 0))
               (f-zombie   (make-u8vector (staging-bucket-frame-bytes 0) 0)))
          (u32vector-set! adv-bs 0 #x0F0F0000)
          (bucket-zero-pack-mesh-bitset-frame! f-law3   0 adv-mesh 1 77 4101 106 8 0)
          (bucket-zero-pack-mesh-bitset-frame! f-zombie 0 adv-mesh 1 77 4102 25  5 0)

          ;; Execute atomic ACL 507015 failover & revocation cascade on Peer A!
          (let* ((rep  (federation-failover-and-revoke-cascade!
                         fs "did:ascend:peer-a" 6 (list coord-s1 coord-s2)
                         acl-code: +ascend-acl-die-poison-code+
                         epoch-seq: 4200
                         risk-mnats: 20
                         adversary-frames: (list f-law3 f-zombie)))
                 (rec  (staging-failover-cascade-report-sigma-recovery rep))
                 (wave (staging-failover-cascade-report-gossip-wave-report rep)))
            (check (staging-failover-cascade-report-failed-peer-did rep) => "did:ascend:peer-a")
            (check (staging-failover-cascade-report-die-quarantined? rep) => #t)
            (check (staging-failover-cascade-report-revoked-sessions rep) => 1)
            (check (fx>= (staging-failover-cascade-report-effective-epoch rep) 6) => #t)
            (check (ascend-die-quarantined? ctrl 2) => #t)
            (check (ascend-die-quarantined? ctrl 3) => #f)
            (check (federation-peer-authenticated? fs "did:ascend:peer-a") => #f)
            (check (federation-peer-authenticated? fs "did:ascend:peer-b") => #t)
            ;; Exact `memcmp == 0` Bucket-3 `Sigma_c` recovery!
            (check (staging-sigma-recovery-status rec) => 'recovered)
            (check (staging-sigma-recovery-epoch-seq rec) => 4001)
            (check (equal? (staging-sigma-recovery-payload-u8 rec) cut-u8) => #t)
            ;; Cluster-wide gossip revocation wave: 2 honest admitted, 4 adversary/zombie rejected!
            (check (staging-gossip-wave-report? wave) => #t)
            (check (staging-gossip-wave-report-frames-admitted wave) => 2)
            (check (staging-gossip-wave-report-frames-rejected wave) => 4)
            ;; Surviving peers advanced to unified epoch (both mesh AND Bucket-0 gossip-state) & absorbed `#x0000C00C` with 0 Byzantine bits.
            (let* ((eff   (staging-failover-cascade-report-effective-epoch rep))
                   (m1    (:- (pd-staging-handoff-coordinator-epistemic-mesh coord-s1) byzantine-epistemic-mesh))
                   (m2    (:- (pd-staging-handoff-coordinator-epistemic-mesh coord-s2) byzantine-epistemic-mesh))
                   (gs1   (:- (pd-staging-handoff-coordinator-gossip-state coord-s1) bucket-zero-gossip-state))
                   (gs2   (:- (pd-staging-handoff-coordinator-gossip-state coord-s2) bucket-zero-gossip-state))
                   (gs1-e (atomic-fxbox-ref (bucket-zero-gossip-state-rev-epoch-af gs1) (memory-order acquire)))
                   (gs2-e (atomic-fxbox-ref (bucket-zero-gossip-state-rev-epoch-af gs2) (memory-order acquire)))
                   (w1    (u32vector-ref (:- (byzantine-epistemic-mesh-bitset-u32 m1) :u32vector) 0))
                   (w2    (u32vector-ref (:- (byzantine-epistemic-mesh-bitset-u32 m2) :u32vector) 0)))
              (check (fx>= (byzantine-mesh-revocation-epoch m1) eff) => #t)
              (check (fx>= (byzantine-mesh-revocation-epoch m2) eff) => #t)
              (check (fx>= gs1-e eff) => #t)
              (check (fx>= gs2-e eff) => #t)
              (check (bitwise-and w1 #x0000C00C) => #x0000C00C)
              (check (bitwise-and w2 #x0000C00C) => #x0000C00C)
              (check (bitwise-and w1 #x0F0F0000) => 0)
              (check (bitwise-and w2 #x0F0F0000) => 0)
              ;; Monotonicity guard: re-running cascade with a stale `new-epoch = 3 < eff` MUST NOT regress epoch!
              (let ((rep-stale (federation-failover-and-revoke-cascade! fs "did:ascend:peer-a" 3 '())))
                (check (fx>= (staging-failover-cascade-report-effective-epoch rep-stale) eff) => #t)
                (check (fx>= (%alist-ref (staging-control-plane-snapshot cp) 'min-revocation-epoch 0) eff) => #t))
              ;; External unregistered peer with explicit positive `acl-code` quarantines `die-id-override = 4`;
              ;; `acl-code: 0` MUST NOT quarantine `die-id-override = 5`!
              (let ((rep-ext-pos (federation-failover-and-revoke-cascade!
                                   fs "did:ascend:ext-4" eff '()
                                   acl-code: +ascend-acl-die-poison-code+
                                   die-id-override: 4))
                    (rep-ext-zero (federation-failover-and-revoke-cascade!
                                    fs "did:ascend:ext-5" eff '()
                                    acl-code: 0
                                    die-id-override: 5)))
                (check (staging-failover-cascade-report-die-quarantined? rep-ext-pos) => #t)
                (check (ascend-die-quarantined? ctrl 4) => #t)
                (check (staging-failover-cascade-report-die-quarantined? rep-ext-zero) => #f)
                (check (ascend-die-quarantined? ctrl 5) => #f)))))

        ;; Peer A2 is still authenticated on UCAN 78, but its `die-id = 2` is QUARANTINED -> hardware fail-closed!
        (let ((r-a2 (federation-authenticated-pd-dispatch!
                      fs "did:ascend:peer-a2" "decode/kv" 1 slab 32768 #t 400 500 30))
              (r-b  (federation-authenticated-pd-dispatch!
                      fs "did:ascend:peer-b"  "decode/kv" 1 slab 32768 #t 400 500 30)))
          (check (staging-federation-dispatch-result-status r-a2) => 'fail-closed-hardware)
          (check (staging-federation-dispatch-result-hardware-route r-a2) => 'reject-quarantined-die)
          (check (staging-federation-dispatch-result-status r-b) => 'ok))

        ;; Snapshot confirms `auth-dispatch-reject-hw == 1`, `failover-cascades == 4`, `revocation-waves == 1`.
        (let ((snap (federation-session-snapshot fs)))
          (check (%alist-ref snap 'auth-dispatch-reject-hw 0) => 1)
          (check (%alist-ref snap 'failover-cascades 0) => 4)
          (check (%alist-ref snap 'revocation-waves 0) => 1))
        (close-pd-staging-handoff-coordinator! coord-0))
      (##gc))

    ;; ------------------------------------------------------------------------
    ;; 4. Authenticated Receive-Side Batch Rehydration + Mid-Flight Revocation Rollback
    ;; ------------------------------------------------------------------------
    (test-case "Authenticated federation RX batch rehydration enforces pre-ring auth, Plane-A commit, and mid-flight revocation slab rollback"
      (let* ((offs    (make-canonical-staging-bucket-offsets))
             (coord   (%make-gossip-coord "did:fed:rx-host" 'local-shm 1 #x00004444))
             (tr      (pd-staging-handoff-coordinator-transport coord))
             (fs      (create-staging-federation-session "did:fed:rx-host" coord #f 1))
             (cp      (staging-federation-session-control-plane fs))
             (arena   (emmu-arena-create 64 4096))
             (slab0   (%make-pattern-u8 4096 73))
             (slabs16 (make-vector 16 slab0))
             (tx-br   (staging-wire-transport-send-encoded-kv-batch!
                        tr "did:peer:rx-ok" "decode/kv" "kv-rx" 1 0 'zero-ulp-exact slabs16 0 #f 16 #t))
             (tx-rcps (staging-batch-tx-receipt-receipts tx-br))
             (rx-offs (make-s32vector 16 0))
             (rx-lens (make-s32vector 16 0)))
        (let lp ((i 0))
          (when (fx< i 16)
            (let ((r (vector-ref tx-rcps i)))
              (s32vector-set! rx-offs i (staging-tx-receipt-arena-offset r))
              (s32vector-set! rx-lens i (staging-tx-receipt-frame-bytes r)))
            (lp (fx+ i 1))))

        ;; 4a. Unauthenticated peer rejected BEFORE reading any frame or allocating Plane-A slabs.
        (let ((r-unauth (federation-authenticated-pd-batch-rehydrate!
                          fs "did:peer:rx-unknown" arena rx-offs rx-lens count: 16 dedup?: #t)))
          (check (staging-federation-dispatch-result-status r-unauth) => 'fail-closed-unauthenticated-peer)
          (check (emmu-arena-live-blocks arena) => 0))

        ;; 4b. Admit peer -> live endpoint RX rehydration commits 16 exact Plane-A slabs; replay dedups; batch release frees all 16.
        (let-values (((st _s)
                      (federation-admit-peer-offer!
                        fs (make-staging-handshake-offer
                             "did:peer:rx-ok" 'local-shm "shm0" 401 0 offs 61 1 2 'none 0 #f))))
          (check st => 'admitted))
        (let* ((r-ok  (federation-authenticated-pd-batch-rehydrate!
                        fs "did:peer:rx-ok" arena rx-offs rx-lens count: 16 dedup?: #t))
               (rx    (staging-federation-dispatch-result-backend-result r-ok))
               (sids  (staging-batch-rx-receipt-slab-ids rx))
               (rd    (make-u8vector 4096 0)))
          (check (staging-federation-dispatch-result-status r-ok) => 'ok-rehydrated)
          (check (staging-batch-rx-receipt-blocks-admitted rx) => 16)
          (check (emmu-arena-live-blocks arena) => 16)
          (check (emmu-slab-read-bytes! arena (s32vector-ref sids 0) rd 0 4096) => 0)
          (check (equal? rd slab0) => #t)
          (check (emmu-slab-read-bytes! arena (s32vector-ref sids 15) rd 0 4096) => 0)
          (check (equal? rd slab0) => #t)
          ;; Replay with same epoch_seq -> idempotent dedup, 0 new slabs!
          (let ((r-dup (federation-authenticated-pd-batch-rehydrate!
                         fs "did:peer:rx-ok" arena rx-offs rx-lens count: 16 dedup?: #t)))
            (check (staging-federation-dispatch-result-status r-dup) => 'ok-deduped)
            (check (emmu-arena-live-blocks arena) => 16))
          (check (emmu-slab-release-batch! arena sids 16 0) => 16)
          (check (emmu-arena-live-blocks arena) => 0))

        ;; 4c. Mid-flight UCAN revocation fence -> rolls back ALL 16 newly committed Plane-A slabs atomically (`live == 0`)!
        (let* ((r-mid (federation-authenticated-pd-batch-rehydrate!
                        fs "did:peer:rx-ok" arena rx-offs rx-lens count: 16 dedup?: #f
                        on-before-fence:
                        (lambda (_rx)
                          (staging-handshake-revoke-ucan!
                            cp 61 5
                            (pd-staging-handoff-coordinator-gossip-state coord)
                            (pd-staging-handoff-coordinator-epistemic-mesh coord)))))
               (rx-m  (staging-federation-dispatch-result-backend-result r-mid))
               (sidsm (staging-batch-rx-receipt-slab-ids rx-m)))
          (check (staging-federation-dispatch-result-status r-mid) => 'fail-closed-revoked-midflight)
          (check (staging-federation-dispatch-result-hardware-route r-mid) => 'revoked)
          (check (emmu-arena-live-blocks arena) => 0)
          (check (s32vector-ref sidsm 0) => -1)
          (check (s32vector-ref sidsm 15) => -1))

        ;; 4d. Subsequent rehydration from the revoked peer fails closed pre-ring (`0` Plane-A slabs).
        (let ((r-rev (federation-authenticated-pd-batch-rehydrate!
                       fs "did:peer:rx-ok" arena rx-offs rx-lens count: 16 dedup?: #f)))
          (check (staging-federation-dispatch-result-status r-rev) => 'fail-closed-revoked-peer)
          (check (emmu-arena-live-blocks arena) => 0))

        (emmu-arena-destroy! arena)
        (close-pd-staging-handoff-coordinator! coord))
      (##gc))))
