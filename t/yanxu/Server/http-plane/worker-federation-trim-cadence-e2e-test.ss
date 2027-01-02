;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; E2E & Integration Suite: Worker-Hosted `Tier-1` Probe Wire Codec (`WTC-1`),
;;; Monotonic Coordinator `cold_expert_trim` Telemetry Merge (`WTC-2`), and
;;; Live Multi-Turn `Bucket-3` Split-Merkle Cadence Publishing (`WTC-3`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/telemetry/objects
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-transport-open-tcp-server)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address host-port-close!
                 host-port-read-subu8vector! host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker-client
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.))

(export worker-federation-trim-cadence-e2e-test)

(def (%read-n port n)
  (let ((buf (make-u8vector n 0)))
    (let lp ((got 0))
      (if (fx= got n) buf
        (let ((k (host-port-read-subu8vector! buf got n port)))
          (if (or (not (fixnum? k)) (fx<= k 0)) #f (lp (fx+ got k))))))))

(def worker-federation-trim-cadence-e2e-test
  (test-suite "WTC-1..3 Coordinator Worker Probe, Monotonic Trim Telemetry & Bucket-3 Cadence E2E"
    (test-case "WTC-2 monotonic remote cold_expert_trim snapshot merges JSON/alist & rejects rollback"
      (let ((gw (l0gw.create-l0-morphism-gateway)))
        (unwind-protect
          (begin
            (l0gw.detach-and-close-live-federation-peer! gw)
            ;; Initially no local governor and no remote snapshot -> #f
            (check (hash-get (l0gw.l0-morphism-gateway-metrics-hash gw) "cold_expert_trim") => #f)
            ;; Accept first worker-resident snapshot (alist)
            (check (l0gw.update-remote-cold-expert-trim-snapshot!
                     '((is-moe . #t) (expert-span-count . 120) (stride-k . 2)
                       (has-async-actor . #t) (trims-executed . 2)
                       (async-trims . 2) (sync-trims . 0) (urgent-trims . 0)
                       (spans-evicted . 120) (bytes-advised-mib . 3200)))
                   => #t)
            (let* ((mh (l0gw.l0-morphism-gateway-metrics-hash gw))
                   (ct (hash-get mh "cold_expert_trim")))
              (check (hash-table? ct) => #t)
              (check (hash-get ct "trims-executed") => 2)
              (check (hash-get ct "async-trims") => 2)
              (check (hash-get ct "bytes-advised-mib") => 3200)
              (check (hash-get ct "source") => "worker-resident"))
            ;; Out-of-order regressing snapshot MUST be rejected (`WTC-2`)
            (check (l0gw.update-remote-cold-expert-trim-snapshot!
                     '((is-moe . #t) (trims-executed . 1) (async-trims . 1)
                       (sync-trims . 0) (urgent-trims . 0) (spans-evicted . 60)
                       (bytes-advised-mib . 1600)))
                   => #f)
            ;; Progressive JSON acceleration hash accepted via `delimited-gateway-sync-worker-accel-trim!`
            (check (l0gw.delimited-gateway-sync-worker-accel-trim!
                     (hash ("cold_expert_trim"
                            (hash ("is_moe" #t) ("expert_span_count" 120) ("stride_k" 2)
                                  ("has_async_actor" #t) ("trims_executed" 3)
                                  ("async_trims" 2) ("sync_trims" 1) ("urgent_trims" 1)
                                  ("spans_evicted" 240) ("bytes_advised_mib" 6400)))))
                   => #t)
            (let ((ct2 (hash-get (l0gw.l0-morphism-gateway-metrics-hash gw) "cold_expert_trim")))
              (check (hash-get ct2 "trims-executed") => 3)
              (check (hash-get ct2 "urgent-trims") => 1)
              (check (hash-get ct2 "bytes-advised-mib") => 6400)))
          (l0gw.detach-and-close-live-federation-peer! gw))))

    (test-case "WTC-3 live Bucket-3 cadence driver publishes Split-Merkle slabs and stays CHF-3 healthy"
      (let ((shm (string-append "/tmp/kont-wtc3-cadence-" (number->string (random-integer 1000000)) ".shm"))
            (gw  (l0gw.create-l0-morphism-gateway)))
        (unwind-protect
          (begin
            ;; Detached fast-path returns 0 immediately
            (l0gw.detach-and-close-live-federation-peer! gw)
            (check (l0gw.delimited-gateway-record-decoded-tokens! 16 1024 262144 gateway: gw) => 0)
            ;; Boot live federation peer (cut_interval=8, tail_limit=16)
            (l0gw.boot-and-attach-live-federation-peer!
              env-lookup: (lambda (k)
                            (cond ((string=? k "KONTINUUM_FEDERATION_SHM") shm)
                                  ((string=? k "KONTINUUM_BUCKET3_CUT_INTERVAL") "8")
                                  ((string=? k "KONTINUUM_BUCKET3_TAIL_LIMIT") "16")
                                  (else #f)))
              vocab-digest: 262144
              gateway: gw)
            ;; Turn 1 emits 5 tokens (no cut yet), Turn 2 emits 15 tokens -> 20 total -> 2 cuts, rem 4
            (check (l0gw.delimited-gateway-record-decoded-tokens! 5 320 262144 gateway: gw) => 0)
            (check (l0gw.delimited-gateway-record-decoded-tokens! 15 960 262144 gateway: gw) => 2)
            (let* ((mh  (l0gw.l0-morphism-gateway-metrics-hash gw))
                   (b3  (hash-get mh "bucket3_cadence"))
                   (pst (hash-get mh "peer_stats")))
              (check (hash-get mh "bucket3_cadence_healthy") => #t)
              (check (hash-get b3 "cuts-emitted") => 2)
              (check (hash-get b3 "tokens-since-cut") => 4)
              (check (hash-get b3 "max-tail-observed") => 8)
              (check (hash-get pst "b3-slabs-published") => 2)
              (check (hash-get pst "active-slot-torn-reads") => 0)))
          (begin
            (l0gw.detach-and-close-live-federation-peer! gw)
            (when (file-exists? shm) (delete-file shm))))))

    (test-case "WTC-1 loopback TCP +op-idwr-full-tier1-probe+ promotes honest, slashes poisoned & guards busy"
      (let* ((shm   (string-append "/tmp/kont-wtc1-probe-" (number->string (random-integer 1000000)) ".shm"))
             (port  (fx+ 29450 (random-integer 1000)))
             (gw-l0 (l0gw.create-l0-morphism-gateway))
             (srv   (host-transport-open-tcp-server
                      (list port-number: port
                            local-address: (host-default-loopback-address)
                            reuse-address: #t coalesce: #f)))
             (stop? (make-atomic-box #f))
             (trims (make-atomic-fxbox 0))
             (_th   (host-thread-spawn/name 'wtc1-mock-worker
                      (lambda ()
                        (let lp ()
                          (unless (atomic-box-ref stop? (memory-order acquire))
                            (let ((c (with-catch (lambda (_) #f) (lambda () (read srv)))))
                              (when (and c (port? c))
                                (unwind-protect
                                  (let ((hdr (%read-n c 64)))
                                    (when hdr
                                      (let* ((seq  (u8-ref-u32-le hdr 8))
                                             (plen (u8-ref-u32-le hdr 20))
                                             (llen (u8-ref-u32-le hdr 24))
                                             (pay  (%read-n c (fx+ plen llen)))
                                             (lem  (utf8->string (subu8vector pay plen (fx+ plen llen))))
                                             (ok?  (string=? lem "391"))
                                             (tc   (fx+ 1 (atomic-fxbox-fetch-add! trims 1 (memory-order acquire-release))))
                                             (rep  (make-u8vector 64 0))
                                             (w4   (bitwise-ior
                                                     (if ok? 1 3)
                                                     (if ok? 0 16)
                                                     (fxarithmetic-shift-left 3 8)
                                                     2048
                                                     (fxarithmetic-shift-left 2 12)
                                                     (fxarithmetic-shift-left 120 16))))
                                        (u8-put-u32-le! rep 0  +full-rpc-magic+)
                                        (u8-put-u32-le! rep 4  +op-idwr-full-tier1-probe+)
                                        (u8-put-u32-le! rep 8  seq)
                                        (u8-put-u32-le! rep 12 1)
                                        (u8-put-u32-le! rep 16 w4)
                                        (u8-put-u32-le! rep 20 (fx+ 1000000 (if ok? 11866 -18144)))
                                        (u8-put-u32-le! rep 24 3)
                                        (u8-put-u32-le! rep 28 (if ok? 3 1))
                                        (u8-put-u32-le! rep 32 (if ok? 0 2))
                                        (u8-put-u32-le! rep 36 (if ok? 3 1))
                                        (u8-put-u32-le! rep 40 tc)
                                        (u8-put-u32-le! rep 44 tc)
                                        (u8-put-u32-le! rep 48 0)
                                        (u8-put-u32-le! rep 52 0)
                                        (u8-put-u32-le! rep 56 (fx* tc 60))
                                        (u8-put-u32-le! rep 60 (fx* tc 1600))
                                        (host-port-write-subu8vector! rep 0 64 c)
                                        (force-output c))))
                                  (with-catch void (lambda () (host-port-close! c))))
                                (lp)))))))))
        (unwind-protect
          (let* ((client   (make-remote-moe-worker-client port (host-default-loopback-address)))
                 (infl-box (make-atomic-fxbox 0))
                 (vmp-box  (make-atomic-fxbox 0))
                 (fake-gw  (.o in-flight-atomic: infl-box hibernated-atomic: (make-atomic-box #f)))
                 (fake-ss  (.o client-box: (make-atomic-box client) closed-box: (make-atomic-box #f))))
            (l0gw.boot-and-attach-live-federation-peer!
              env-lookup: (lambda (k)
                            (cond ((string=? k "KONTINUUM_FEDERATION_SHM") shm)
                                  ((string=? k "KONTINUUM_BUCKET3_CUT_INTERVAL") "8")
                                  ((string=? k "KONTINUUM_BUCKET3_TAIL_LIMIT") "16")
                                  (else #f)))
              vocab-digest: 262144
              gateway: gw-l0)
            (check (l0gw.live-federation-uses-default-stub-verifier?) => #t)
            (check (l0gw.delimited-gateway-bind-worker-tier1-verifier!
                     fake-gw fake-ss gateway: gw-l0
                     vm-pressure-fn: (lambda () (atomic-fxbox-ref vmp-box (memory-order acquire))))
                   => #t)
            (check (l0gw.live-federation-uses-default-stub-verifier?) => #f)
            ;; Cross-vocab producer sends honest "391" + poisoned "999"
            (let ((tx (efed.epistemic-federation-peer-create
                        "did:kontinuum:tx-openjev" shm-path: shm vocab-digest: 248320)))
              (efed.epistemic-federation-send-bucket1-cartridge!
                tx (efed.make-epistemic-bucket1-cartridge
                     'universal 'canonical-utf8-ast-proof #x11 #x22 248320 1 10 #f 0 1
                     "What is 17 * 23? Answer with just the digits." "391" (make-u8vector 0 0)))
              (efed.epistemic-federation-send-bucket1-cartridge!
                tx (efed.make-epistemic-bucket1-cartridge
                     'universal 'canonical-utf8-ast-proof #x11 #x22 248320 1 5 #f 0 1
                     "What is 17 * 23? poisoned" "999" (make-u8vector 0 0)))
              (efed.epistemic-federation-peer-close! tx))
            ;; Resolve while idle (`in-flight-atomic == 0`): worker RPC promotes "391" & slashes "999"!
            (let-values (((hit? ans mk _ch? _ns)
                          (l0gw.l0-morphism-gateway-try-resolve!
                            gw-l0
                            (hash ("temperature" 0.0)
                                  ("messages" (list (hash ("role" "user")
                                                          ("content" "What is 17 * 23? Answer with just the digits."))))))))
              (check hit? => #t)
              (check ans => "391")
              (check mk => 'bucket1-federated-tier1))
            (let* ((mh  (l0gw.l0-morphism-gateway-metrics-hash gw-l0))
                   (ct  (hash-get mh "cold_expert_trim"))
                   (pst (hash-get mh "peer_stats")))
              (check (hash-get mh "federated_promoted") => 1)
              (check (hash-get mh "federated_rejected") => 1)
              (check (hash-get pst "b1-slashed") => 1)
              (check (hash-table? ct) => #t)
              (check (hash-get ct "trims-executed") => 2)
              (check (hash-get ct "async-trims") => 2)
              (check (hash-get ct "bytes-advised-mib") => 3200))
            ;; Busy foreground guard (`in-flight-atomic == 1`): CHF-2 blocks worker RPC (`trims` stays 2!)
            (atomic-fxbox-set! infl-box 1 (memory-order release))
            (let ((tx2 (efed.epistemic-federation-peer-create
                         "did:kontinuum:tx-openjev-2" shm-path: shm vocab-digest: 248320)))
              (efed.epistemic-federation-send-bucket1-cartridge!
                tx2 (efed.make-epistemic-bucket1-cartridge
                      'universal 'canonical-utf8-ast-proof #x11 #x22 248320 1 10 #f 0 1
                      "Busy prompt test" "391" (make-u8vector 0 0)))
              (efed.epistemic-federation-peer-close! tx2))
            (let-values (((hit2? _a _m _c _n)
                          (l0gw.l0-morphism-gateway-try-resolve!
                            gw-l0
                            (hash ("temperature" 0.0)
                                  ("messages" (list (hash ("role" "user") ("content" "Busy prompt test"))))))))
              (check hit2? => #f)
              (check (atomic-fxbox-ref trims (memory-order acquire)) => 2))
            ;; Elevated VM pressure guard (`infl == 0, vmp == 1`): CHF-2 blocks worker RPC (`trims` stays 2!)
            (atomic-fxbox-set! infl-box 0 (memory-order release))
            (atomic-fxbox-set! vmp-box 1 (memory-order release))
            (let ((tx3 (efed.epistemic-federation-peer-create
                         "did:kontinuum:tx-openjev-3" shm-path: shm vocab-digest: 248320)))
              (efed.epistemic-federation-send-bucket1-cartridge!
                tx3 (efed.make-epistemic-bucket1-cartridge
                      'universal 'canonical-utf8-ast-proof #x11 #x22 248320 1 10 #f 0 1
                      "Pressure prompt test" "391" (make-u8vector 0 0)))
              (efed.epistemic-federation-peer-close! tx3))
            (let-values (((hit3? _a _m _c _n)
                          (l0gw.l0-morphism-gateway-try-resolve!
                            gw-l0
                            (hash ("temperature" 0.0)
                                  ("messages" (list (hash ("role" "user") ("content" "Pressure prompt test"))))))))
              (check hit3? => #f)
              (check (atomic-fxbox-ref trims (memory-order acquire)) => 2)))
          (begin
            (atomic-box-set! stop? #t (memory-order release))
            (with-catch void (lambda () (host-port-close! srv)))
            (l0gw.detach-and-close-live-federation-peer! gw-l0)
            (when (file-exists? shm) (delete-file shm))))))))
