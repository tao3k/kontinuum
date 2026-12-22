;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Disaggregated P/D Staging Handoff, `serve-ensemble`
;;; Profile Resolver, and Real Dual-Process OS `kill -9` (`SIGKILL`) Chaos Test
;;; (`t/yanxu/Server/staging-cluster-pd-chaos-test.ss`).

(import :std/test
        :std/misc/process
        :std/os/pid
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+
                 +interconnect-prov-still-loopback+
                 +interconnect-prov-file-shm+
                 +interconnect-prov-ibverbs-uc+
                 +interconnect-prov-ascend-p2p+
                 +interconnect-status-ok+
                 +interconnect-status-uc-dropped+
                 +interconnect-status-integrity+
                 interconnect-open-endpoint!
                 interconnect-ep-post-doorbell!
                 interconnect-ep-close!
                 with-blind-interconnect-port-capability)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-b0-base+
                 +staging-b1-base+
                 staging-bucket-frame-bytes
                 staging-offset-valid?
                 create-staging-arena-geometry
                 staging-arena-acquire-tx-offset!
                 staging-arena-release-tx-offset!
                 staging-arena-inflight-count)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
                 make-native-blind-interconnect-port-capability
                 dock-blind-interconnect-port-capability!)
        (only-in :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
                 vsync-pre-wave-guard-create)
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 make-still-telemetry-sink
                 telemetry-sink-read-slot)
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-mesh-create
                 byzantine-epistemic-mesh-word-count
                 byzantine-epistemic-mesh-bitset-u32
                 byzantine-mesh-revocation-epoch
                 byzantine-mesh-popcount-fast)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
                 create-bucket-zero-gossip-state
                 bucket-zero-gossip-state-rev-epoch-af)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/plane-bridge
                 bucket-zero-pack-mesh-bitset-frame!)
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff)

(export staging-cluster-pd-chaos-test)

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

(def staging-cluster-pd-chaos-test
  (test-suite "Disaggregated P/D Staging Handoff, Profile Resolver & Dual-Process SIGKILL Chaos"

    ;; ------------------------------------------------------------------------
    ;; 1. Profile resolver & opt-in env bootstrap (`serve-ensemble` contract)
    ;; ------------------------------------------------------------------------
    (test-case "resolve-staging-transport-profile & open-staging-transport-from-env opt-in contract"
      ;; Default (no env / no overrides) must return #f with zero overhead.
      (check (open-staging-transport-from-env "did:node:off") => #f)

      (let ((p-local (resolve-staging-transport-profile 'local-shm #f))
            (p-local-f (resolve-staging-transport-profile "local-shm" "/tmp/k-test-arena.bin"))
            (p-fshm  (resolve-staging-transport-profile 'file-shm "/tmp/k-test-arena.bin"))
            (p-fshm0 (resolve-staging-transport-profile "file-shm" ""))
            (p-tb5   (resolve-staging-transport-profile "apple-tb5" #f))
            (p-roce  (resolve-staging-transport-profile 'linux-rocev2 #f))
            (p-hixl  (resolve-staging-transport-profile "ascend-hixl" #f))
            (p-empty (resolve-staging-transport-profile "" #f)))
        (check (staging-profile-spec-profile-name p-local) => 'local-shm)
        (check (staging-profile-spec-provider-kind p-local) => +interconnect-prov-still-loopback+)
        (check (staging-profile-spec-provider-kind p-local-f) => +interconnect-prov-file-shm+)
        (check (staging-profile-spec-profile-name p-fshm) => 'file-shm)
        (check (staging-profile-spec-provider-kind p-fshm) => +interconnect-prov-file-shm+)
        (check (staging-profile-spec-provider-kind p-fshm0) => +interconnect-prov-still-loopback+)
        (check (staging-profile-spec-profile-name p-tb5) => 'apple-tb5)
        (check (staging-profile-spec-provider-kind p-tb5) => +interconnect-prov-ibverbs-uc+)
        (check (staging-profile-spec-qp-limit p-tb5) => +interconnect-max-uc-qps+)
        (check (.@ (staging-profile-spec-policy p-tb5) backend-profile) => 'apple-tb5-librdma-uc)
        (check (staging-profile-spec-profile-name p-roce) => 'linux-rocev2)
        (check (staging-profile-spec-provider-kind p-roce) => +interconnect-prov-ibverbs-uc+)
        (check (.@ (staging-profile-spec-policy p-roce) backend-profile) => 'linux-rocev2-libibverbs-uc)
        (check (staging-profile-spec-profile-name p-hixl) => 'ascend-hixl)
        (check (staging-profile-spec-provider-kind p-hixl) => +interconnect-prov-ascend-p2p+)
        (check (.@ (staging-profile-spec-policy p-hixl) backend-profile) => 'huawei-ascend-davinci-hixl)
        (check (staging-profile-spec-profile-name p-empty) => 'local-shm))

      ;; Live opt-in creation via profile override + clean teardown.
      (let ((tr (open-staging-transport-from-env "did:node:tb5" profile-override: "apple-tb5")))
        (check (staging-ensemble-wire-transport? tr) => #t)
        (check (.@ (staging-ensemble-wire-transport-policy tr) backend-profile)
               => 'apple-tb5-librdma-uc)
        (close-staging-ensemble-wire-transport! tr))
      (##gc))

    ;; ------------------------------------------------------------------------
    ;; 2. Live P/D KV Handoff over EnsembleWireTransport + 10-QP + UC chaos + Gossip
    ;; ------------------------------------------------------------------------
    (test-case "Disaggregated P/D KV handoff: Shannon 19x/5x/1x, 10-QP deflect, UC chaos, Law-3 & Gossip"
      (let* ((doorbell-cnt (make-atomic-fxbox 0))
             ;; Deterministic chaos hook: drop every 4th fast UC doorbell (`peer < 10`) while reliable IP escape stays healthy.
             (chaos-cap
               (make-native-blind-interconnect-port-capability
                 'staging-pd-chaos
                 fault-hook:
                   (lambda (peer _off _flen _ticket)
                     (let ((n (atomic-fxbox-fetch-add! doorbell-cnt 1 (memory-order acquire-release))))
                       (if (and (fx< peer +interconnect-max-uc-qps+) (fx= (fxmodulo n 4) 2))
                         +interconnect-status-uc-dropped+
                         +interconnect-status-ok+))))))
        (with-blind-interconnect-port-capability chaos-cap
          (lambda ()
            (let* ((tr    (open-staging-transport-from-env "did:prefill:0" profile-override: 'apple-tb5))
                   (mesh  (byzantine-mesh-create "node-prefill-0" #b0111 1 256))
                   (gs    (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh) 1))
                   (sink  (make-still-telemetry-sink
                            8
                            '(admit-ok admit-rejected tier-c-l0 tier-c-tie
                              peer-votes-ignored dos-clamps crdt-sync-joins revocations)))
                   (read-slot (lambda (idx)
                                (let-values (((_c sum _mx _l) (telemetry-sink-read-slot sink idx)))
                                  sum)))
                   (guard (vsync-pre-wave-guard-create))
                   (coord (create-pd-staging-handoff-coordinator
                            tr
                            gossip-state: gs
                            epistemic-mesh: mesh
                            telemetry-sink: sink
                            vsync-guard: guard))
                   (bare-coord (create-pd-staging-handoff-coordinator tr))
                   (mesh-bs (:- (byzantine-epistemic-mesh-bitset-u32 mesh) :u32vector)))
              ;; Seed local mesh with verified CRDT bitset word.
              (u32vector-set! mesh-bs 0 #x0000A5A5)
              (check (fx> (byzantine-mesh-popcount-fast mesh) 0) => #t)

              ;; 2a. Dispatch 14 decode peers (`0..9` fast UC ring + UC chaos escape; `10..13` 10-QP IP deflection).
              (let ((slab-19k (%make-pattern-u8 19000 31))
                    (slab-10k (%make-pattern-u8 10000 47))
                    (slab-2k  (%make-pattern-u8 2048 59)))
                (let lp ((i 0))
                  (when (fx< i 14)
                    (let* ((pdid (string-append "did:decode:" (number->string i)))
                           (res
                             (cond
                               ((fx< i 6)
                                (pd-staging-dispatch-kv-handoff!
                                  coord pdid "decode/kv" i slab-19k 32768 #t 400 500 40 2000000 10.0 9.2 #t))
                               ((fx< i 10)
                                (pd-staging-dispatch-kv-handoff!
                                  coord pdid "decode/kv" i slab-10k 32768 #t 200 100 60 500000 10.0 4.0 #f))
                               (else
                                (pd-staging-dispatch-kv-handoff!
                                  coord pdid "decode/kv" i slab-2k 65536 #t 200 600 20 100000 10.0 4.0 #f)))))
                      (check (pd-staging-handoff-result-status res) => 'ok)
                      (check (staging-tx-receipt? (pd-staging-handoff-result-wire-receipt res)) => #t)
                      (cond
                        ((fx< i 6)
                         (check (staging-framing-plan-collapse-ratio
                                  (pd-staging-handoff-result-framing-plan res)) => 19)
                         (check (pd-staging-handoff-result-shannon-bytes-saved res) => 18000)
                         ;; Physical wire verification: 19,000 B -> 1,000 B (+16 B hdr) MUST land in Bucket 0 (4 KiB), NOT Bucket 1 (64 KiB)!
                         (check (staging-tx-receipt-bucket-class
                                  (pd-staging-handoff-result-wire-receipt res)) => 0)
                         (check (staging-tx-receipt-frame-bytes
                                  (pd-staging-handoff-result-wire-receipt res)) => 4096)
                         (check (pd-staging-handoff-result-gossip-piggybacked? res) => #t))
                        ((fx< i 10)
                         (check (staging-framing-plan-collapse-ratio
                                  (pd-staging-handoff-result-framing-plan res)) => 5)
                         (check (pd-staging-handoff-result-shannon-bytes-saved res) => 8000)
                         (check (pd-staging-handoff-result-gossip-piggybacked? res) => #f))
                        (else
                         (check (staging-framing-plan-collapse-ratio
                                  (pd-staging-handoff-result-framing-plan res)) => 1)
                         (check (pd-staging-handoff-result-shannon-bytes-saved res) => 0)
                         (check (staging-tx-receipt-status
                                  (pd-staging-handoff-result-wire-receipt res)) => 'ok-ip-deflected))))
                    (lp (fx+ i 1)))))

              ;; 2b. Law-3 Fail-Closed attack (`risk_lcb_mnats = 106` > 105) must reject BEFORE wire.
              (let* ((poison-slab (%make-pattern-u8 4096 99))
                     (res-law3 (pd-staging-dispatch-kv-handoff!
                                 coord "did:decode:0" "decode/kv" 99 poison-slab 32768 #t 400 500 106)))
                (check (pd-staging-handoff-result-status res-law3) => 'fail-closed-law3)
                (check (pd-staging-handoff-result-wire-receipt res-law3) => #f)
                (check (pd-staging-handoff-result-shannon-bytes-saved res-law3) => 0))

              ;; 2c. Oversize exact slab (`> 8 MiB`) must fail closed with `'fail-closed-oversize`.
              (let ((res-big (pd-staging-dispatch-kv-handoff!
                               coord "did:decode:0" "decode/kv" 100 (make-u8vector 8400000 0) 65536 #t 200 600 10)))
                (check (pd-staging-handoff-result-status res-big) => 'fail-closed-oversize)
                (check (pd-staging-handoff-result-wire-receipt res-big) => #f))
              (##gc)

              ;; 2d. Bucket-0 Byzantine CRDT gossip admission + bare-coordinator fail-closed check.
              (let* ((frame-ok  (make-u8vector (staging-bucket-frame-bytes 0) 0))
                     (frame-bad (make-u8vector (staging-bucket-frame-bytes 0) 0))
                     (src-mesh  (byzantine-mesh-create "node-remote-src" #b0111 1 256))
                     (src-bs    (:- (byzantine-epistemic-mesh-bitset-u32 src-mesh) :u32vector)))
                (u32vector-set! src-bs 1 #x00FF00F0)
                (bucket-zero-pack-mesh-bitset-frame! frame-ok 0 src-mesh 1 1 501 40 1 888888)
                (bucket-zero-pack-mesh-bitset-frame! frame-bad 0 src-mesh 1 1 502 106 1 777777)
                (check (pd-staging-admit-gossip-frame! bare-coord frame-ok 0 1) => 'reject-no-gossip-state)
                (check (pd-staging-admit-gossip-frame! coord frame-bad 0 1) => 'law3-risk-exceeded)
                (check (pd-staging-admit-gossip-frame! coord frame-ok 0 1) => 'admitted)
                (check (u32vector-ref mesh-bs 1) => #x00FF00F0)
                (check (fx> (read-slot 4) 0) => #t)
                (check (fx> (read-slot 6) 0) => #t))

              ;; 2e. Verify aggregated stats (including UC escape + 10-QP deflection + Shannon savings).
              (let* ((st      (pd-staging-coordinator-stats coord))
                     (wst     (%alist-ref st 'wire-transport '()))
                     (bare-st (pd-staging-coordinator-stats bare-coord)))
                (check (%alist-ref st 'handoffs-ok 0) => 14)
                (check (%alist-ref st 'handoffs-law3-reject 0) => 1)
                ;; 6 * 18000 + 4 * 8000 = 108000 + 32000 = 140000 bytes saved by Shannon collapse!
                (check (%alist-ref st 'shannon-bytes-saved 0) => 140000)
                (check (%alist-ref st 'gossip-piggybacks 0) => 6)
                (check (fx>= (%alist-ref wst 'ip-deflected-qp 0) 4) => #t)
                (check (fx>= (%alist-ref wst 'ip-escaped-uc 0) 1) => #t)
                (check (pair? (%alist-ref st 'bucket-zero-gossip #f)) => #t)
                (check (%alist-ref bare-st 'bucket-zero-gossip #f) => #f))

              (close-pd-staging-handoff-coordinator! coord)
              ;; Verify arena offset bounds, Bucket-1 2-slot bitmap leasing, and Ascend 512 B alignment.
              (let ((g (create-staging-arena-geometry)))
                (check (staging-offset-valid? 0 +staging-b0-base+) => #t)
                (check (staging-offset-valid? 0 0) => #f)
                (let* ((b0-0 (staging-arena-acquire-tx-offset! g 0))
                       (b1-0 (staging-arena-acquire-tx-offset! g 1))
                       (b1-1 (staging-arena-acquire-tx-offset! g 1)))
                  (check (fx>= b0-0 +staging-b0-base+) => #t)
                  (check (staging-arena-inflight-count g 0) => 1)
                  (check (staging-arena-release-tx-offset! g 0 b0-0) => #t)
                  (check (staging-arena-inflight-count g 0) => 0)
                  (check (and (fx>= b1-0 +staging-b1-base+) (fx>= b1-1 +staging-b1-base+) (not (fx= b1-0 b1-1))) => #t)
                  (check (staging-arena-inflight-count g 1) => 2)
                  (check (staging-arena-release-tx-offset! g 1 b1-0) => #t)
                  (check (staging-arena-release-tx-offset! g 1 b1-1) => #t)
                  (check (staging-arena-inflight-count g 1) => 0)))
              (let ((aep (interconnect-open-endpoint! +interconnect-prov-ascend-p2p+ #f 10)))
                (check (interconnect-ep-post-doorbell! aep 0 0 +staging-b0-base+ 4096 1) => +interconnect-status-ok+)
                (check (interconnect-ep-post-doorbell! aep 0 0 +staging-b0-base+ 256 2) => +interconnect-status-integrity+)
                (interconnect-ep-close! aep))))))
      (##gc))

    ;; ------------------------------------------------------------------------
    ;; 3. Real Dual-Process OS `kill -9` (`SIGKILL`) + `Sigma_c` Hot-Takeover + Epoch Fencing
    ;; ------------------------------------------------------------------------
    (test-case "Real dual-process OS kill -9 SIGKILL P/D worker crash + Sigma_c takeover + revocation fence"
      (let* ((uid        (string-append
                           (number->string (getpid)) "-"
                           (number->string (fxand (inexact->exact (floor (time->seconds (current-time)))) #xFFFFFF))))
             (arena-path (string-append "/tmp/kontinuum-cluster-pd-sigkill-arena-" uid ".bin"))
             (ready-path (string-append "/tmp/kontinuum-cluster-pd-sigkill-ready-" uid ".txt"))
             (child-src  (string-append "/tmp/kontinuum-cluster-pd-worker-a-" uid ".ss"))
             ;; Real Bucket-3 Sigma_c ternary cut (> 1 MiB = 1,052,672 B -> Bucket 3 8 MiB Ping-Pong).
             (cut-bytes  1052672)
             (expected-cut (%make-pattern-u8 cut-bytes 73)))
        (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                  (list arena-path ready-path child-src))
        (call-with-output-file child-src
          (lambda (port)
            (display "(import :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter\n" port)
            (display "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff)\n" port)
            (display "(dock-blind-interconnect-port-capability!)\n" port)
            (display "(def (mk-cut n seed)\n" port)
            (display "  (let ((v (make-u8vector n 0)) (tile (fxmin n 4096)))\n" port)
            (display "    (let lp ((i 0)) (when (fx< i tile) (u8vector-set! v i (fxand (fx+ seed (fx* i 17)) 255)) (lp (fx+ i 1))))\n" port)
            (display "    (let fill ((f tile)) (when (fx< f n) (let ((c (fxmin f (fx- n f)))) (subu8vector-move! v 0 c v f) (fill (fx+ f c))))) v))\n" port)
            (display (string-append "(let* ((tr (open-staging-transport-from-env \"did:worker:a\" profile-override: 'file-shm path-override: \"" arena-path "\"))\n") port)
            (display "       (coord (create-pd-staging-handoff-coordinator tr))\n" port)
            (display "       (cut1 (mk-cut 1052672 19))\n" port)
            (display "       (cut2 (mk-cut 1052672 73)))\n" port)
            (display "  (pd-staging-checkpoint-sigma! coord 0 1 7001 30 cut1)\n" port)
            (display "  (pd-staging-checkpoint-sigma! coord 0 1 7002 35 cut2)\n" port)
            (display (string-append "  (call-with-output-file \"" ready-path "\" (lambda (p) (display \"READY\" p)))\n") port)
            (display "  (let hang () (thread-sleep! 0.05) (hang)))\n" port)))
        (let ((proc (open-process
                      (list path: "gxi"
                            arguments: (list child-src)
                            stdin-redirection: #f
                            stdout-redirection: #f
                            stderr-redirection: #f))))
          (unwind-protect
            (begin
              ;; Wait up to 20s for Worker A to commit both Bucket-3 Ping-Pong cuts.
              (let wait ((tries 0))
                (when (and (not (file-exists? ready-path)) (fx< tries 400))
                  (thread-sleep! 0.05)
                  (wait (fx+ tries 1))))
              (check (file-exists? ready-path) => #t)
              ;; Real OS `SIGKILL` (`kill -9`) terminating Worker A mid-flight!
              (let ((pid (process-pid proc)))
                (run-process (list "kill" "-9" (number->string pid)) coprocess: void)
                (process-status proc))

              ;; Surviving Peer B attaches to the SAME shared 32 MiB arena file and takes over!
              ;; Seed `mesh-b` at epoch 7 (higher than `gs-b` epoch 1 & `min-revocation-epoch` 5)
              ;; so takeover MUST advance BOTH `mesh-b` and `gs-b` monotonically to epoch 8!
              (let* ((tr-b    (open-staging-transport-from-env
                                "did:worker:b" profile-override: 'file-shm path-override: arena-path))
                     (mesh-b  (byzantine-mesh-create "node-worker-b" #b0111 7 256))
                     (gs-b    (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh-b) 1))
                     (coord-b (create-pd-staging-handoff-coordinator
                                tr-b gossip-state: gs-b epistemic-mesh: mesh-b))
                     (rec     (pd-staging-takeover-peer-sigma! coord-b 5)))
                ;; 1. Exact byte-for-byte `Sigma_c` recovery (`memcmp == 0`) from latest Ping-Pong slot!
                (check (staging-sigma-recovery-status rec) => 'recovered)
                (check (staging-sigma-recovery-epoch-seq rec) => 7002)
                (check (equal? (staging-sigma-recovery-payload-u8 rec) expected-cut) => #t)
                ;; 2. Monotonic revocation epoch fencing across BOTH Bucket-0 state and live mesh (`>= 8`)!
                (let ((gs-ep (atomic-fxbox-ref (bucket-zero-gossip-state-rev-epoch-af gs-b)
                                               (memory-order acquire)))
                      (m-ep  (byzantine-mesh-revocation-epoch mesh-b)))
                  (check (fx>= m-ep 8) => #t)
                  (check (fx>= gs-ep m-ep) => #t)
                  ;; 3. Zombie Bucket-0 frame from dead Worker A (stale epoch 6 < 8) MUST be rejected!
                  (let* ((zombie-frame (make-u8vector (staging-bucket-frame-bytes 0) 0))
                         (fresh-frame  (make-u8vector (staging-bucket-frame-bytes 0) 0))
                         (peer-mesh    (byzantine-mesh-create "node-peer-z" #b0111 1 256))
                         (peer-bs      (:- (byzantine-epistemic-mesh-bitset-u32 peer-mesh) :u32vector)))
                    (u32vector-set! peer-bs 0 #x12345678)
                    (bucket-zero-pack-mesh-bitset-frame! zombie-frame 0 peer-mesh 0 1 8001 25 6 0)
                    (bucket-zero-pack-mesh-bitset-frame!
                      fresh-frame 0 peer-mesh 0 1 8002 25 gs-ep 0)
                    (check (pd-staging-admit-gossip-frame! coord-b zombie-frame 0 0) => 'revoked-epoch)
                    (check (pd-staging-admit-gossip-frame! coord-b fresh-frame 0 0) => 'admitted)))
                ;; 4. Peer B continues checkpointing epoch 7003 seamlessly (plus Law-3 reject check)!
                (let ((gen3 (pd-staging-checkpoint-sigma! coord-b 0 1 7003 28 expected-cut cut-bytes))
                      (gen-bad (pd-staging-checkpoint-sigma! coord-b 0 1 7004 106 expected-cut cut-bytes)))
                  (check (fx> gen3 0) => #t)
                  (check gen-bad => -1))
                (let ((stb (pd-staging-coordinator-stats coord-b)))
                  (check (%alist-ref stb 'sigma-takeovers 0) => 1)
                  (check (%alist-ref stb 'sigma-checkpoints 0) => 1))
                (close-pd-staging-handoff-coordinator! coord-b)
                (##gc)))
            (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                      (list arena-path ready-path child-src))))))))
