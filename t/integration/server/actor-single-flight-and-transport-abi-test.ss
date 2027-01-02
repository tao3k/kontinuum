;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests for Round 11:
;;;   - Lever H17: Single-Flight Continuation Forest & Cross-Tenant `<think>`
;;;     Sub-Tree Memoization (32-thread Actor-Fanout simultaneous fan-in -> exact 1
;;;     execution, leader exception wake-all with 0 deadlocks + fresh retry,
;;;     `C4 x C2` Audit0ULP vs FastCommodity mode separation, `opaque-top?` and
;;;     non-det bypass, bi-temporal retraction poisoning live flight & evicting
;;;     dirty memo while keeping immune branch 100% intact, Bit-30 opcode-14
;;;     64B codec roundtrip, and live cross-node mTLS single-flight coalescing).
;;;   - Lever H16a: Pluggable kernel-bypass off-heap transport ABI
;;;     (`kont_oh_transport_ops_t`) — mandatory provenance, KAT, AEAD, `< 64 KiB`
;;;     anti-negative-ROI bypass, strict 5-tier priority, and live host probe.
;;;
;;; Grounded in `ActorSingleFlightAndTransportAbiSafety.lean` (10/10, 0 sorryAx)
;;; and CBMC `single-flight-and-transport-abi-c11/harness.c` (`0/47`, `8/8` mutants).

(import :std/test
        :std/actor
        :std/net/address
        :std/string/utf8
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/request-cascade/single-flight-forest)

(export actor-single-flight-and-transport-abi-test)

(def %pass (string->utf8 "kont-r11-sf-test-pass"))

(def (%al al k (d #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values did (open-ensemble-actor-host did cap))))

(def actor-single-flight-and-transport-abi-test
  (test-suite "H17 Single-Flight Continuation Forest & H16a Pluggable Transport ABI"

    (test-case "H17 32-thread Actor-Fanout fan-in executes once, mode isolation, bypass & abort wake-all"
      (let* ((zr (make-u8vector 32 #x42))
             (k-audit (single-flight-compute-key zr #x111 #x222 4 audit-0ulp?: #t deterministic?: #t seed: 7 fact-kt: 100))
             (k-dup   (single-flight-compute-key zr #x111 #x222 4 audit-0ulp?: #t deterministic?: #t seed: 7 fact-kt: 100))
             (k-fast  (single-flight-compute-key zr #x111 #x222 4 audit-0ulp?: #f deterministic?: #t seed: 7 fact-kt: 100))
             (k-edb   (single-flight-compute-key zr #x999 #x222 4 audit-0ulp?: #t deterministic?: #t seed: 7 fact-kt: 100))
             (k-seed  (single-flight-compute-key zr #x111 #x222 4 audit-0ulp?: #t deterministic?: #t seed: 8 fact-kt: 100))
             (f (new-single-flight-forest max-memo: 64)))
        ;; Determinism & strict C4 x C2 mode / EDB / seed separation
        (check (equal? k-audit k-dup) => #t)
        (check (equal? k-audit k-fast) => #f)
        (check (equal? k-audit k-edb) => #f)
        (check (equal? k-audit k-seed) => #f)
        ;; Eligibility gate
        (check (single-flight-eligible? #f #t) => #t)
        (check (single-flight-eligible? #t #t) => #f)
        (check (single-flight-eligible? #f #f) => #f)

        ;; Opaque & non-det requests bypass forest completely (never cached)
        (let ((bp-cnt (make-atomic-fxbox 0)))
          (let-values (((r1 v1) (single-flight-run! f k-audit 1 100
                                  (lambda () (atomic-fxbox-fetch-add! bp-cnt 1 (memory-order relaxed)))
                                  opaque-top?: #t))
                       ((r2 v2) (single-flight-run! f k-audit 1 100
                                  (lambda () (atomic-fxbox-fetch-add! bp-cnt 1 (memory-order relaxed)))
                                  deterministic?: #f)))
            (check r1 => 'bypass) (check v1 => 0)
            (check r2 => 'bypass) (check v2 => 1)
            (check (atomic-fxbox-ref bp-cnt (memory-order acquire)) => 2)))

        ;; 32 concurrent Actor-Fanout threads coalesce onto EXACTLY 1 leader execution!
        (let* ((n 32)
               (execs (make-atomic-fxbox 0))
               (leaders (make-atomic-fxbox 0))
               (followers (make-atomic-fxbox 0))
               (started (make-completion 'sf-start))
               (release (make-completion 'sf-rel))
               (vals (make-vector n #f))
               (ths (let lp ((i 0) (acc '()))
                      (if (fx= i n) acc
                          (lp (fx+ i 1)
                              (cons (spawn/name (list 'sf-fanin i)
                                      (lambda ()
                                        (let-values (((role val)
                                                      (single-flight-run! f k-audit 1 100
                                                        (lambda ()
                                                          (atomic-fxbox-fetch-add! execs 1 (memory-order relaxed))
                                                          (completion-try-post! started #t)
                                                          (completion-wait! release)
                                                          '(think-ok 12345)))))
                                          (vector-set! vals i val)
                                          (cond
                                           ((eq? role 'leader) (atomic-fxbox-fetch-add! leaders 1 (memory-order relaxed)))
                                           ((eq? role 'follower) (atomic-fxbox-fetch-add! followers 1 (memory-order relaxed)))))))
                                    acc))))))
          (completion-wait! started)
          ;; Release once followers have queued (wait briefly via spin-yield until >= 16 wait)
          (let spin ((tries 0))
            (when (and (fx< tries 2000)
                       (fx< (%al (single-flight-stats f) 'followers 0) (fx- n 1)))
              (thread-yield!)
              (spin (fx+ tries 1))))
          (completion-try-post! release #t)
          (for-each thread-join! ths)
          (check (atomic-fxbox-ref execs (memory-order acquire)) => 1)
          (check (atomic-fxbox-ref leaders (memory-order acquire)) => 1)
          (check (> (atomic-fxbox-ref followers (memory-order acquire)) 0) => #t)
          (do ((i 0 (fx+ i 1))) ((fx= i n))
            (check (equal? (vector-ref vals i) '(think-ok 12345)) => #t))
          ;; Subsequent arrival hits wait-free memo directly without calling thunk!
          (let-values (((r v) (single-flight-run! f k-audit 1 100 (lambda () (error "must not run")))))
            (check r => 'memo-hit)
            (check (equal? v '(think-ok 12345)) => #t)))

        ;; Leader abort / exception wakes ALL 15 waiting followers (zero deadlock!) & allows clean retry
        (let* ((k-fail (single-flight-compute-key zr #x555 #x222 4 fact-kt: 100))
               (n 16)
               (started (make-completion 'sf-fstart))
               (release (make-completion 'sf-frel))
               (aborted (make-atomic-fxbox 0))
               (ths (let lp ((i 0) (acc '()))
                      (if (fx= i n) acc
                          (lp (fx+ i 1)
                              (cons (spawn/name (list 'sf-fail i)
                                      (lambda ()
                                        (let-values (((role _v)
                                                      (single-flight-run! f k-fail 1 100
                                                        (lambda ()
                                                          (completion-try-post! started #t)
                                                          (completion-wait! release)
                                                          (error "simulated leader failure")))))
                                          (when (eq? role 'leader-aborted)
                                            (atomic-fxbox-fetch-add! aborted 1 (memory-order relaxed))))))
                                    acc))))))
          (completion-wait! started)
          (let spin ((t 0)) (when (fx< t 500) (thread-yield!) (spin (fx+ t 1))))
          (completion-try-post! release #t)
          (for-each thread-join! ths)
          (check (atomic-fxbox-ref aborted (memory-order acquire)) => n)
          ;; Fresh retry elects a clean leader and succeeds!
          (let-values (((r v) (single-flight-run! f k-fail 1 100 (lambda () 'recovered))))
            (check r => 'leader) (check v => 'recovered)))))

    (test-case "H17 bi-temporal retraction poisons live flight & evicts dirty memo, immune intact"
      (let* ((zr (make-u8vector 32 #x77))
             (k-dirty-memo (single-flight-compute-key zr 1 1 4 fact-kt: 50))
             (k-immune     (single-flight-compute-key zr 2 1 4 fact-kt: 50))
             (k-live-dirty (single-flight-compute-key zr 3 1 4 fact-kt: 50))
             (f (new-single-flight-forest))
             (started (make-completion 'sf-pstart))
             (release (make-completion 'sf-prel)))
        ;; Populate dirty (zone bit 3 = 8) & immune (zone bit 6 = 64) memos
        (single-flight-run! f k-dirty-memo 8 50 (lambda () 'old-dirty))
        (single-flight-run! f k-immune 64 50 (lambda () 'safe-immune))
        ;; Launch an in-flight computation touching zone bit 3 (= 8)
        (let ((lth (spawn/name 'sf-live-dirty
                     (lambda ()
                       (let-values (((r _v) (single-flight-run! f k-live-dirty 8 50
                                              (lambda ()
                                                (completion-try-post! started #t)
                                                (completion-wait! release)
                                                'should-be-poisoned))))
                         r)))))
          (completion-wait! started)
          ;; Retract zone 3 (mask = 8): evicts 1 memo + poisons 1 live flight!
          (let-values (((ev po) (single-flight-retract-zones! f 8)))
            (check ev => 1) (check po => 1))
          (completion-try-post! release #t)
          (check (thread-join! lth) => 'poisoned)
          ;; Dirty memo evicted; poisoned flight was NEVER cached
          (let-values (((h1 _v1) (single-flight-lookup-memo f k-dirty-memo))
                       ((h2 _v2) (single-flight-lookup-memo f k-live-dirty))
                       ((h3 v3)  (single-flight-lookup-memo f k-immune)))
            (check h1 => #f)
            (check h2 => #f)
            (check h3 => #t)
            (check v3 => 'safe-immune)))))

    (test-case "H17 Bit-30 opcode-14 (64B) codec roundtrip & live cross-node non-blocking fan-in"
      (let* ((k32 (make-u8vector 32 #xef))
             (framed (cdr (encode-fast-rpc-flight-join "sf/j" k32 777 #x18 #x1234567890abcdef
                                                       +sf-verb-publish+ +sf-wire-hit+ 42 19 +frpc-flag-req+)))
             (body-len (fxand (decode-u32-be framed 0) #x3fffffff)))
        (check body-len => (fx+ 10 4 64))
        (let-values (((an msg) (decode-fast-rpc-body "did:p" framed body-len 4)))
          (check an => "sf/j")
          (check (fast-rpc-opcode msg) => +frpc-op-flight-join+)
          (let ((pl (fast-rpc-payload msg)))
            (check (equal? (fj-frame-key32 pl) k32) => #t)
            (check (fj-frame-fact-kt pl) => 777)
            (check (fj-frame-zone-mask pl) => #x18)
            (check (fj-frame-result-digest pl) => #x1234567890abcdef)
            (check (fj-frame-verb pl) => +sf-verb-publish+)
            (check (fj-frame-status pl) => +sf-wire-hit+)
            (check (fj-frame-result-val pl) => 42))))

      ;; Live 2-node mTLS non-blocking fan-in: 1 remote leader + 6 deferred followers!
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (k32 (single-flight-compute-key (make-u8vector 32 #x12) 10 20 4 fact-kt: 500))
             (sfa #f))
        (let-values (((_cd chost) (%make-node-host rcap rdid expire))
                     ((sd shost) (%make-node-host rcap rdid expire)))
          (dynamic-wind void
            (lambda ()
              (let ((saddr (ensemble-host-listen! shost (InetAddress localhost4 0))))
                (set! sfa (spawn-single-flight-actor! shost actor-name: "sf/j"))
                (ensemble-host-connect! chost sd (list saddr))
                ;; First caller wins leader role
                (let-values (((st0 _rv0 _rd0) (remote-flight-join! chost sd k32 4 500 actor-name: "sf/j")))
                  (check st0 => +sf-wire-leader+))
                ;; Spawn 6 concurrent remote followers (must block until leader publishes, ZERO deadlock!)
                (let ((fths (let lp ((i 0) (acc '()))
                              (if (fx= i 6) acc
                                  (lp (fx+ i 1)
                                      (cons (spawn/name (list 'rf i)
                                              (lambda ()
                                                (let-values (((st rv rd) (remote-flight-join! chost sd k32 4 500 actor-name: "sf/j")))
                                                  (vector st rv rd))))
                                            acc))))))
                  ;; Publish once -> server wakes all 6 deferred followers + caches memo!
                  (check (remote-flight-publish! chost sd k32 4 500 9001 #xcafebabe actor-name: "sf/j")
                         => +sf-wire-hit+)
                  (for-each
                    (lambda (th)
                      (let ((v (thread-join! th)))
                        (check (vector-ref v 0) => +sf-wire-hit+)
                        (check (vector-ref v 1) => 9001)
                        (check (vector-ref v 2) => #xcafebabe)))
                    fths))
                ;; Retract zone bit 2 (= 4) remotely -> evicts 1 memo; next join elects fresh leader!
                (check (remote-flight-retract! chost sd 4 actor-name: "sf/j") => 1)
                (let-values (((st2 _rv2 _rd2) (remote-flight-join! chost sd k32 8 500 actor-name: "sf/j")))
                  (check st2 => +sf-wire-leader+))))
            (lambda ()
              (when sfa (stop-single-flight-actor! sfa))
              (with-catch void (lambda () (ensemble-host-close! chost)))
              (with-catch void (lambda () (ensemble-host-close! shost))))))))

    (test-case "H16a pluggable transport ABI provenance, KAT, AEAD, 64KiB ROI & live host probe"
      ;; Helper vector: [rdma(present,prov,kat,aead), iou(4), tcp(4)]
      (let ((all-ok   (s32vector 1 1 1 1  1 1 1 1  1 1 1 1))
            (bad-prov (s32vector 1 0 1 1  1 1 1 1  1 1 1 1))
            (bad-kat  (s32vector 1 1 0 1  1 1 0 1  1 1 1 1))
            (no-aead  (s32vector 1 1 1 0  1 1 1 0  1 1 1 1)))
        ;; Strict priority: SHM > RDMA_TB5 > IO_URING_KTLS > POSIX_TCP_AEAD > MTLS_BIT31
        (check (offheap-select-transport-driver #t #t all-ok #t 262144 1) => +tp-shm-batch+)
        (check (offheap-select-transport-driver #f #t all-ok #t 262144 1) => +tp-rdma-tb5+)
        (check (offheap-select-transport-driver #f #t bad-prov #t 262144 1) => +tp-io-uring-ktls+)
        (check (offheap-select-transport-driver #f #t bad-kat #t 262144 1) => +tp-posix-tcp-aead+)
        (check (offheap-select-transport-driver #f #t no-aead #t 262144 1) => +tp-posix-tcp-aead+)
        ;; Anti-negative-ROI: < 64 KiB never engages RDMA/io_uring; < 16 KiB single slab uses Bit-31 mTLS
        (check (offheap-select-transport-driver #f #t all-ok #t 32768 1) => +tp-posix-tcp-aead+)
        (check (offheap-select-transport-driver #f #t all-ok #t 4096 1) => +tp-mtls-bit31+)
        ;; No eligible encrypted transport -> fail-closed reject
        (check (offheap-select-transport-driver #f #t (make-s32vector 12 0) #f 262144 1)
               => +tp-reject-no-aead+)
        ;; Driver names
        (check (offheap-transport-driver-name +tp-rdma-tb5+) => "rdma-tb5")
        (check (offheap-transport-driver-name +tp-io-uring-ktls+) => "io-uring-ktls")
        (check (offheap-transport-driver-name +tp-posix-tcp-aead+) => "posix-striped-tcp-aes256gcm"))
      ;; Live host probe: RDMA/io_uring unconfigured (0), POSIX TCP AEAD verified via OpenSSL 3!
      (let ((hc (offheap-probe-transport-caps)))
        (check (s32vector-ref hc 0) => 0)
        (check (s32vector-ref hc 4) => 0)
        (check (s32vector-ref hc 8) => 1)
        (check (s32vector-ref hc 9) => (if (offheap-aead-available?) 1 0))
        (check (s32vector-ref hc 10) => (if (offheap-aead-available?) 1 0))
        (when (offheap-aead-available?)
          (check (offheap-select-transport-driver #f #t hc #t 262144 1) => +tp-posix-tcp-aead+))))))
