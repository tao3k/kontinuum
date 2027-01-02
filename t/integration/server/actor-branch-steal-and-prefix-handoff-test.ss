;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests for Round 10:
;;;   - Lever H15: Cross-process `WSDeque` speculative branch stealing via
;;;     wait-free 64-bit atomic lease CAS (`[state:3 | dirty:1 | gen:16 | epoch:44]`),
;;;     Bit-30 opcode-13 (`STEAL_BRANCH`, fixed 96-byte envelope), local QSBR pin
;;;     detachment on steal, disconnect-mid-steal lease expiry rejecting late
;;;     thief results, monotonic `race_epoch` cancellation, and 8-thread Actor-Fanout
;;;     simultaneous CAS race proving exact single-winner exclusion.
;;;   - Lever H14b: Automatic Merkle pre-probe (`merkle-kv-plan-delta-handoff!`)
;;;     and live 3-node mTLS prefix-affinity peer routing (`merkle-kv-probe-best-peer!`),
;;;     plus composed `steal-branch-with-prefix-plan!`.
;;;
;;; Grounded in `ActorBranchStealAndPrefixHandoffSafety.lean` (10/10, 0 sorryAx)
;;; and CBMC `branch-steal-and-prefix-handoff-c11/harness.c` (`0/112`, `8/8` mutants).

(import :std/test
        :std/actor
        :std/net/address
        :std/string/utf8
        :std/sync/atomic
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
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-session/merkle-kv-prefix
        :tao3k/kontinuum/runtime/residency/features/offheap-session/branch-steal-mesh)

(export actor-branch-steal-and-prefix-handoff-test)

(def %pass (string->utf8 "kont-r10-bs-test-pass"))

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

(def (%make-chain (n : :fixnum) (seed : :fixnum) (zone-fn : :procedure))
  (let ((z (make-u32vector n))
        (d (make-u64vector n))
        (k (make-u64vector n)))
    (do ((i 0 (fx+ i 1))) ((fx= i n))
      (u32vector-set! z i (zone-fn i))
      (u64vector-set! d i (bitwise-and (+ (* (+ i 1) #x9e3779b97f4a7c15) (* seed #x10001))
                                       #xffffffffffffffff))
      (u64vector-set! k i (+ 100 i)))
    (values z d k (merkle-kv-compute-chain #x00c0ffee12345678 4 z d count: n))))

(def actor-branch-steal-and-prefix-handoff-test
  (test-suite "H15 Cross-Process 96B Branch Steal & H14b Prefix-Affinity Delta Handoff"

    (test-case "H15 8-thread Actor-Fanout simultaneous CAS race proves exact 1 winner per slot"
      (let* ((n 128)
             (tbl (open-branch-lease-table! n))
             (r32 (make-u8vector 32 #x5a))
             (per-slot (let ((v (make-vector n)))
                         (do ((i 0 (fx+ i 1))) ((fx= i n) v)
                           (vector-set! v i (make-atomic-fxbox 0)))))
             (steal-wins (make-atomic-fxbox 0))
             (local-wins (make-atomic-fxbox 0))
             (go-b (make-atomic-fxbox 0)))
        (dynamic-wind void
          (lambda ()
            (do ((i 0 (fx+ i 1))) ((fx= i n))
              (let-values (((rc _w) (branch-lease-park! tbl i (+ 1000 i) 10 500 8 64 r32)))
                (check rc => +bs-st-ok+)))
            (check (%al (branch-lease-stats tbl) 'local-qsbr-pins -1) => n)
            ;; 4 thief threads + 4 local-resume threads race across ALL 128 slots simultaneously!
            (let ((ths
                   (let lp ((t 0) (acc '()))
                     (if (fx= t 8) acc
                         (let ((thief? (fx< t 4)))
                           (lp (fx+ t 1)
                               (cons (spawn/name (list 'cas-racer t)
                                       (lambda ()
                                         (let spin ()
                                           (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                             (thread-yield!)
                                             (spin)))
                                         (do ((i 0 (fx+ i 1))) ((fx= i n))
                                           (if thief?
                                             (let-values (((rc _w _b _k _m _c _r)
                                                           (branch-lease-try-steal! tbl i 10 #xffffffffffff)))
                                               (when (fx= rc +bs-st-ok+)
                                                 (atomic-fxbox-fetch-add! (vector-ref per-slot i) 1 (memory-order relaxed))
                                                 (atomic-fxbox-fetch-add! steal-wins 1 (memory-order relaxed))))
                                             (let-values (((rc _w) (branch-lease-try-local-resume! tbl i 10)))
                                               (when (fx= rc +bs-st-ok+)
                                                 (atomic-fxbox-fetch-add! (vector-ref per-slot i) 1 (memory-order relaxed))
                                                 (atomic-fxbox-fetch-add! local-wins 1 (memory-order relaxed))))))))
                                     acc)))))))
              (atomic-fxbox-set! go-b 1 (memory-order release))
              (for-each thread-join! ths))
            ;; Every single slot MUST have strictly 1 winner (zero double execution, zero missed)!
            (do ((i 0 (fx+ i 1))) ((fx= i n))
              (check (atomic-fxbox-ref (vector-ref per-slot i) (memory-order acquire)) => 1))
            (check (fx+ (atomic-fxbox-ref steal-wins (memory-order acquire))
                        (atomic-fxbox-ref local-wins (memory-order acquire))) => n)
            ;; Every stolen or locally-resumed slot released its local 4-domain QSBR pin!
            (check (%al (branch-lease-stats tbl) 'local-qsbr-pins -1) => 0))
          (lambda () (close-branch-lease-table! tbl)))))

    (test-case "H15 Bit-30 opcode-13 STEAL_BRANCH exact 96-byte codec roundtrip"
      (let* ((root (make-u8vector 32 #xcd))
             (word (bitwise-ior (arithmetic-shift 3 61) (arithmetic-shift 7 44) #x12345))
             (framed (cdr (encode-fast-rpc-steal-branch
                            "bs/v" #x100200300 99 77777 word 7 40 256 2500
                            +bs-verb-steal+ +bs-st-ok+ 42 root #xdeadbeefcafebabe
                            17 +frpc-flag-reply+)))
             (body-len (fxand (decode-u32-be framed 0) #x3fffffff)))
        (check body-len => (fx+ 10 4 96))
        (let-values (((aname msg) (decode-fast-rpc-body "did:peer:x" framed body-len 4)))
          (check aname => "bs/v")
          (check (fast-rpc-opcode msg) => +frpc-op-steal-branch+)
          (check (fast-rpc-flags msg) => +frpc-flag-reply+)
          (check (fast-rpc-seqno msg) => 17)
          (let ((pl (fast-rpc-payload msg)))
            (check (bs-frame-branch-id pl) => #x100200300)
            (check (bs-frame-race-epoch pl) => 99)
            (check (bs-frame-park-kt pl) => 77777)
            (check (bs-frame-lease-word pl) => word)
            (check (bs-frame-gen pl) => 7)
            (check (bs-frame-min-cut-pos pl) => 40)
            (check (bs-frame-block-count pl) => 256)
            (check (bs-frame-lease-ms pl) => 2500)
            (check (bs-frame-verb pl) => +bs-verb-steal+)
            (check (bs-frame-status pl) => +bs-st-ok+)
            (check (bs-frame-result-val pl) => 42)
            (check (equal? (bs-frame-root32 pl) root) => #t)
            (check (bs-frame-result-digest pl) => #xdeadbeefcafebabe)))))

    (test-case "H15 live mTLS steal, QSBR pin detach, expiry reclaim, cancel fence & H14b prefix compose"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (cb-hits (make-atomic-fxbox 0))
             (last-rval (make-atomic-fxbox 0))
             (victim #f))
        (let-values (((_tdid thost) (%make-node-host rcap rdid expire))
                     ((vdid vhost) (%make-node-host rcap rdid expire))
                     ((z d k chain) (%make-chain 256 1 (lambda (_i) 0))))
          ;; Thief already holds [0..191] (192/256 blocks = 75%) in its local Merkle KV index!
          (let ((thief-idx (new-merkle-kv-index))
                (root (merkle-kv-chain-root chain 256)))
            (merkle-kv-register-chain! thief-idx "shared-192" chain z k count: 192)
            (dynamic-wind void
              (lambda ()
                (let ((vaddr (ensemble-host-listen! vhost (InetAddress localhost4 0))))
                  (set! victim (spawn-branch-steal-actor!
                                 vhost actor-name: "bs/v" n-slots: 32 initial-race-epoch: 5
                                 on-result: (lambda (_sl _g rv _rd)
                                              (atomic-fxbox-fetch-add! cb-hits 1 (memory-order relaxed))
                                              (atomic-fxbox-set! last-rval rv (memory-order release)))))
                  (ensemble-host-connect! thost vdid (list vaddr))
                  ;; 1. Park slot 0 -> steal with prefix plan -> 192 hit, only 64 suffix missing!
                  (let-values (((rc _w) (victim-park-branch! victim 0 9000 5 1234 16 256 root)))
                    (check rc => +bs-st-ok+))
                  (check (victim-local-qsbr-pins victim) => 1)
                  (let-values (((st lease pst start miss)
                                (steal-branch-with-prefix-plan!
                                  thost vdid 0 thief-idx chain actor-name: "bs/v")))
                    (check st => +bs-st-ok+)
                    (check (stolen-lease-branch-id lease) => 9000)
                    (check (stolen-lease-gen lease) => 1)
                    (check (equal? (stolen-lease-root32 lease) root) => #t)
                    (check pst => 'partial-hit)
                    (check start => 192)
                    (check miss => 64)
                    ;; Local QSBR pin detached immediately (`1 -> 0`) on remote steal!
                    (check (victim-local-qsbr-pins victim) => 0)
                    ;; Second steal & local resume both rejected!
                    (let-values (((st2 _l2) (steal-branch-from-peer! thost vdid 0 actor-name: "bs/v")))
                      (check st2 => +bs-st-already-claimed+))
                    (let-values (((lrc _lw) (victim-try-local-resume! victim 0)))
                      (check lrc => +bs-st-already-claimed+))
                    ;; Thief reports result -> accepted once, callback fires once, duplicate rejected!
                    (check (report-stolen-branch-result! thost vdid lease 777 #xabc123 actor-name: "bs/v")
                           => +bs-st-ok+)
                    (check (atomic-fxbox-ref cb-hits (memory-order acquire)) => 1)
                    (check (atomic-fxbox-ref last-rval (memory-order acquire)) => 777)
                    (check (report-stolen-branch-result! thost vdid lease 777 #xabc123 actor-name: "bs/v")
                           => +bs-st-already-claimed+))

                  ;; 2. Disconnect-mid-steal lease expiry reclaim permanently blocks late thief result!
                  (victim-park-branch! victim 1 9001 5 1235 0 64 root)
                  (let-values (((st l1) (steal-branch-from-peer! thost vdid 1 actor-name: "bs/v" lease-ms: 10)))
                    (check st => +bs-st-ok+)
                    (let ((future-ns (+ (inexact->exact (floor (* (time->seconds (current-time)) 1e9)))
                                        1000000000)))
                      (check (victim-reclaim-expired! victim future-ns) => 1))
                    (check (report-stolen-branch-result! thost vdid l1 888 #xdef456 actor-name: "bs/v")
                           => +bs-st-lease-expired+)
                    (check (atomic-fxbox-ref cb-hits (memory-order acquire)) => 1))

                  ;; 3. Dirty retracted branch cannot be stolen!
                  (victim-park-branch! victim 2 9002 5 1236 0 64 root)
                  (check (victim-mark-branch-dirty! victim 2) => +bs-st-ok+)
                  (let-values (((st _l) (steal-branch-from-peer! thost vdid 2 actor-name: "bs/v")))
                    (check st => +bs-st-dirty+))

                  ;; 4. Stale race_epoch rejected & remote CANCEL_FENCE kills in-flight stolen branch!
                  (victim-park-branch! victim 3 9003 5 1237 0 64 root)
                  (let-values (((st _l) (steal-branch-from-peer! thost vdid 3 actor-name: "bs/v" min-race-epoch: 9)))
                    (check st => +bs-st-stale-epoch+))
                  (let-values (((st l3) (steal-branch-from-peer! thost vdid 3 actor-name: "bs/v" min-race-epoch: 5)))
                    (check st => +bs-st-ok+)
                    (check (cancel-peer-branch-race! thost vdid 3 12 actor-name: "bs/v") => +bs-st-ok+)
                    (check (report-stolen-branch-result! thost vdid l3 999 #x111 actor-name: "bs/v")
                           => +bs-st-lease-expired+))))
              (lambda ()
                (when victim (stop-branch-steal-actor! victim))
                (with-catch void (lambda () (ensemble-host-close! thost)))
                (with-catch void (lambda () (ensemble-host-close! vhost)))))))))

    (test-case "H14b pure selector & live 3-node mTLS prefix-affinity routing with retraction failover"
      ;; Pure CBMC-verified selector never picks dead or retracted peers
      (let ((w1 (merkle-kv-select-best-peer
                  (list (vector "dead-full" #f #f 256)
                        (vector "retr-full" #t #t 256)
                        (vector "live-low"  #t #f 64)
                        (vector "live-hi"   #t #f 192)))))
        (check (vector-ref w1 0) => "live-hi"))
      (check (merkle-kv-select-best-peer (list (vector "d" #f #f 256) (vector "r" #t #t 128))) => #f)

      ;; Live 3-node mTLS routing: Peer A = 0/256, Peer B = 256/256 (zone 5 @ 40), Peer C = 192/256 (immune)
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
             (rcap (open-capability-context ":memory:" rks))
             (n 256)
             (idx-a (new-merkle-kv-index))
             (idx-b (new-merkle-kv-index))
             (idx-c (new-merkle-kv-index))
             (pa #f) (pb #f) (pc #f))
        (let-values (((_rd rhost) (%make-node-host rcap rdid expire))
                     ((da ha) (%make-node-host rcap rdid expire))
                     ((db hb) (%make-node-host rcap rdid expire))
                     ((dc hc) (%make-node-host rcap rdid expire))
                     ((z _d k chain) (%make-chain n 7 (lambda (i) (if (fx< i 40) 0 5)))))
          (merkle-kv-register-chain! idx-b "full" chain z k count: 256)
          (merkle-kv-register-chain! idx-c "part192" chain z k count: 192)
          (dynamic-wind void
            (lambda ()
              (let ((aa (ensemble-host-listen! ha (InetAddress localhost4 0)))
                    (ab (ensemble-host-listen! hb (InetAddress localhost4 0)))
                    (ac (ensemble-host-listen! hc (InetAddress localhost4 0))))
                (set! pa (spawn-merkle-kv-probe-actor! ha idx-a actor-name: "kv/p"))
                (set! pb (spawn-merkle-kv-probe-actor! hb idx-b actor-name: "kv/p"))
                (set! pc (spawn-merkle-kv-probe-actor! hc idx-c actor-name: "kv/p"))
                (ensemble-host-connect! rhost da (list aa))
                (ensemble-host-connect! rhost db (list ab))
                (ensemble-host-connect! rhost dc (list ac))
                ;; 1. Single-peer plan skips short prompt (< 512 tokens -> 0 B, 0 RTT)
                (let-values (((st start miss wb rtts saved)
                              (merkle-kv-plan-delta-handoff!
                                rhost db chain actor-name: "kv/p" prompt-tokens: 256)))
                  (check st => 'skip-short-prompt)
                  (check start => 0) (check miss => 256) (check wb => 0) (check rtts => 0) (check saved => 0))
                ;; 2. Single-peer plan on Peer B saves full 64 MiB with 48 B wire!
                (let-values (((st start miss wb rtts saved)
                              (merkle-kv-plan-delta-handoff!
                                rhost db chain actor-name: "kv/p" prompt-tokens: 131072)))
                  (check st => 'full-hit)
                  (check start => 256) (check miss => 0) (check wb => 48) (check rtts => 1)
                  (check saved => (* 256 262144)))
                ;; 3. 3-node prefix-affinity selects Peer B (256/256) via root-first short-circuit
                ;;    (Peer A 48B miss + Peer B 48B full-hit = 96B / 2 RTTs, skips Peer C!)
                (let-values (((win wst start miss wb rtts)
                              (merkle-kv-probe-best-peer!
                                rhost (list da db dc) chain default-actor: "kv/p" prompt-tokens: 131072)))
                  (check win => db) (check wst => 'full-hit) (check start => 256) (check miss => 0)
                  (check wb => 96) (check rtts => 2))
                ;; 4. Retract zone 5 on Peer B (cuts B 256 -> 40) -> automatically fails over to Peer C (192/256)!
                (check (merkle-kv-retract-zones! idx-b (arithmetic-shift 1 5)) => 216)
                (let-values (((win wst start miss _wb _rtts)
                              (merkle-kv-probe-best-peer!
                                rhost (list da db dc) chain default-actor: "kv/p" prompt-tokens: 131072)))
                  (check win => dc) (check wst => 'partial-hit) (check start => 192) (check miss => 64))))
            (lambda ()
              (when pa (stop-merkle-kv-probe-actor! pa))
              (when pb (stop-merkle-kv-probe-actor! pb))
              (when pc (stop-merkle-kv-probe-actor! pc))
              (with-catch void (lambda () (ensemble-host-close! rhost)))
              (with-catch void (lambda () (ensemble-host-close! ha)))
              (with-catch void (lambda () (ensemble-host-close! hb)))
              (with-catch void (lambda () (ensemble-host-close! hc))))))))))
