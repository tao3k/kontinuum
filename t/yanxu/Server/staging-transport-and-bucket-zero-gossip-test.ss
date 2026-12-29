;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Six-Layer Universal Staging Ring, SRFI-226/230 One-Shot Ticket,
;;; Bucket-0 Byzantine CRDT Gossip & Real Dual-Process SIGKILL Hot-Takeover Suite
;;; (`t/yanxu/Server/staging-transport-and-bucket-zero-gossip-test.ss`).
;;;
;;; Verifies all 4 red-blue single-host acceptance tests from `48.02`..`48.07`:
;;;   1. Apple TB5 10-QP hardware ceiling & zero-error IP overflow deflection
;;;   2. UC 12.5% silent drop chaos & idempotent escape with zero duplicate Plane A commit
;;;   3. Law-3 Fail-Closed firewall (`risk_lcb_mnats = 106` & 1-bit flip -> 0 Plane A bytes)
;;;      + Bucket-0 Super-Byzantine CRDT gossip join (100% peer-votes ignored)
;;;   4. Real dual-process OS `kill -9` (`SIGKILL`) Bucket-3 Ping-Pong hot-takeover (`memcmp == 0`)

(import :std/test
        :std/misc/process
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
        :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects)

(export staging-transport-and-bucket-zero-gossip-test)

(def (make-pattern-u8 (len : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((v (make-u8vector len 0)))
    (let lp ((i 0))
      (when (fx< i len)
        (u8vector-set! v i (fxand (fx+ (fx* i 31) seed) 255))
        (lp (fx+ i 1))))
    v))

(def staging-transport-and-bucket-zero-gossip-test
  (test-suite "Six-layer staging transport, oneshot tickets, Bucket-0 gossip & SIGKILL hot-takeover"

    (test-case "1. BlindInterconnectPortCap sealed surface & zero-shackle direct endpoint"
      (check (blind-interconnect-port-sealed?) => #t)
      (check (blind-interconnect-op-count) => 6)
      (dock-blind-interconnect-port-capability! #t)
      (let ((ep (interconnect-open-endpoint! +interconnect-prov-still-loopback+ #f 10)))
        (check (blind-interconnect-endpoint? ep) => #t)
        (let ((tkts (##still-copy (make-u32vector 32 0)))
              (sts  (##still-copy (make-u32vector 32 0)))
              (off  (staging-bucket-tx-offset 0 0)))
          ;; 1,000 zero-CLOS direct post + harvest roundtrips
          (let lp ((i 0))
            (when (fx< i 1000)
              (check (interconnect-ep-post-doorbell! ep 0 (fxmodulo i 10) off 4096 (fx+ i 1)) => 0)
              (check (interconnect-ep-harvest! ep 32 tkts sts) => 1)
              (check (u32vector-ref tkts 0) => (fx+ i 1))
              (check (u32vector-ref sts 0) => 0)
              (lp (fx+ i 1)))))
        (interconnect-ep-close! ep)
        (##gc))
      ;; Verify custom non-default `qp-limit` propagation in hermetic provider.
      (with-blind-interconnect-port-capability
        (make-hermetic-blind-interconnect-port-capability 'qp-custom-test arena-bytes: 4194304)
        (lambda ()
          (let ((ep4 (interconnect-open-endpoint! +interconnect-prov-still-loopback+ #f 4)))
            (check (blind-interconnect-endpoint-qp-limit ep4) => 4)
            (interconnect-ep-close! ep4)
            (##gc)))))

    (test-case "2. 32 MiB 4-bucket arena geometry, relative offsets & Ping-Pong slots"
      (check (staging-select-bucket-class 256) => 0)
      (check (staging-select-bucket-class 4032) => 0)
      (check (staging-select-bucket-class 4033) => 1)
      (check (staging-select-bucket-class 65472) => 1)
      (check (staging-select-bucket-class 65473) => 2)
      (check (staging-select-bucket-class 1048512) => 2)
      (check (staging-select-bucket-class 1048513) => 3)
      (check (staging-select-bucket-class 8388544) => 3)
      (check (staging-select-bucket-class 8388545) => -1)
      (check (staging-bucket-tx-offset 0 0) => #x0100000)
      (check (staging-bucket-tx-offset 1 0) => #x0200000)
      (check (staging-bucket-tx-offset 2 0) => #x0A00000)
      (check (staging-bucket3-pingpong-offset 0) => #x1000000)
      (check (staging-bucket3-pingpong-offset 1) => #x1800000)
      (check (staging-offset-valid? 0 #x0100000) => #t)
      (check (staging-offset-valid? 3 #x1800000) => #t)
      (check (staging-offset-valid? 3 #x1900000) => #f))

    (test-case "3. SRFI-226 one-shot continuation suspension, linear CAS & stale-epoch ABA rejection"
      (let* ((bank (create-oneshot-io-ticket-bank 64))
             (ptag (make-prompt-token 'io-staging-test))
             (tkt  (oneshot-ticket-acquire! bank))
             (resumed-val #f))
        (check (fx>= tkt 0) => #t)
        ;; Suspend fiber inside control prompt; external harvest completes it linearly.
        (let ((r (call-with-control-prompt
                   ptag
                   (lambda ()
                     (let ((st (oneshot-ticket-suspend-with-prompt! bank ptag tkt)))
                       (set! resumed-val st)
                       (list 'resumed st)))
                   (lambda (v) v))))
          (check r => 'suspended)
          (check resumed-val => #f)
          ;; Complete ticket once -> resumes suspended one-shot continuation with status 0
          ;; and releases+bumps epoch linearly, so second attempt fails with `'stale-epoch`.
          (check (oneshot-ticket-complete! bank tkt 0) => 'completed-resumed)
          (check resumed-val => 0)
          (check (oneshot-ticket-complete! bank tkt 0) => 'stale-epoch))
        ;; Verify double-completion rejection before release (`'already-completed`).
        (let ((t0 (oneshot-ticket-acquire! bank)))
          (check (oneshot-ticket-complete! bank t0 0) => 'completed)
          (check (oneshot-ticket-complete! bank t0 0) => 'already-completed)
          (check (oneshot-ticket-consume-status! bank t0) => 0))
        ;; Verify stale-epoch rejection after slot recycle.
        (let* ((t1 (oneshot-ticket-acquire! bank))
               (_  (oneshot-ticket-cancel! bank t1))
               (t2 (oneshot-ticket-acquire! bank)))
          (check (not (fx= t1 t2)) => #t)
          (check (oneshot-ticket-complete! bank t1 0) => 'stale-epoch)
          (oneshot-ticket-release! bank t2))
        ;; Verify `oneshot-ticket-harvest-batch!` returns exact positive harvested count.
        (let ((th (oneshot-ticket-acquire! bank)))
          (check (oneshot-ticket-harvest-batch!
                   bank
                   (lambda (_lim tkts sts)
                     (u32vector-set! tkts 0 th)
                     (u32vector-set! sts 0 0)
                     1)
                   32)
                 => 1)
          (check (oneshot-ticket-consume-status! bank th) => 0))))

    (test-case "4. Acceptance #1: Apple TB5 10-QP ceiling & peer-slot 0..15 automatic IP deflection"
      (with-blind-interconnect-port-capability
        (make-hermetic-blind-interconnect-port-capability 'tb5-10qp-test)
        (lambda ()
          (let ((ep  (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
                (pay (make-pattern-u8 60000 17)))
            (let lp ((peer 0))
              (when (fx< peer 16)
                (let* ((eseq (staging-encode-epoch-seq 1 (fx+ peer 1)))
                       (rc   (staging-transport-send-capsule!
                               ep +staging-kind-exfold+ peer 3 eseq 42 pay 60000 11 22)))
                  (if (fx< peer 10)
                    (begin
                      (check (staging-tx-receipt-status rc) => 'ok-fast)
                      (check (staging-tx-receipt-route rc) => 'fast-ring))
                    (begin
                      (check (staging-tx-receipt-status rc) => 'ok-ip-deflected)
                      (check (staging-tx-receipt-route rc) => 'ip-escape)))
                  (check (staging-tx-receipt-bucket-class rc) => 1)
                  (check (staging-tx-receipt-epoch-seq rc) => eseq)
                  ;; Verify actual bytes written into fast-ring `still-buf` match `pay` (kills zero-copy elision mutants).
                  (when (fx= peer 0)
                    (let* ((off   (staging-tx-receipt-arena-offset rc))
                           (frame (make-u8vector (fx+ 64 60000) 0))
                           (got   (make-u8vector 60000 0)))
                      (check (interconnect-ep-read-slice! (staging-transport-endpoint-fast-ep ep)
                                                          off frame 0 (fx+ 64 60000))
                             => 0)
                      (check (staging-verify-capsule-frame frame 0) => 'ok)
                      (subu8vector-move! frame 64 (fx+ 64 60000) got 0)
                      (check (equal? got pay) => #t))))
                (lp (fx+ peer 1))))
            (let ((st (staging-transport-stats ep)))
              (check (cdr (assq 'fast-tx st)) => 10)
              (check (cdr (assq 'ip-deflected-qp st)) => 6)
              (check (cdr (assq 'law3-rejected st)) => 0))
            (close-staging-transport-endpoint! ep)
            (##gc)))))

    (test-case "5. Acceptance #2: UC 12.5% silent drop chaos & idempotent dedup escape"
      (let ((drop-count 0))
        (with-blind-interconnect-port-capability
          (make-hermetic-blind-interconnect-port-capability
            'uc-chaos-test
            fault-hook: (lambda (_peer _off _flen ticket)
                          (if (fx= (fxand ticket 7) 1)
                            (begin (set! drop-count (fx+ drop-count 1))
                                   +interconnect-status-uc-dropped+)
                            +interconnect-status-ok+)))
          (lambda ()
            (let ((ep  (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
                  (pay (make-pattern-u8 131072 99))) ; Bucket 2 (1 MiB class)
              (let lp ((i 0))
                (when (fx< i 256)
                  (let* ((eseq (staging-encode-epoch-seq 7 (fx+ i 1)))
                         (rc   (staging-transport-send-capsule!
                                 ep +staging-kind-pd-capsule+ (fxmodulo i 10) 1 eseq 50 pay 131072 1 2)))
                    (check (or (eq? (staging-tx-receipt-status rc) 'ok-fast)
                               (eq? (staging-tx-receipt-status rc) 'ok-ip-escaped))
                           => #t)
                    (check (staging-tx-receipt-bucket-class rc) => 2)
                    (check (staging-tx-receipt-epoch-seq rc) => eseq))
                  (lp (fx+ i 1))))
              (let ((st (staging-transport-stats ep)))
                (check (fx> drop-count 0) => #t)
                (check (cdr (assq 'ip-escaped-uc st)) => drop-count)
                (check (fx+ (cdr (assq 'fast-tx st)) (cdr (assq 'ip-escaped-uc st))) => 256))
              ;; Verify RX idempotent deduplication for retransmitted `epoch_seq`.
              (let* ((frame (make-u8vector 4096 0))
                     (p0    (make-pattern-u8 256 5))
                     (eseq  (staging-encode-epoch-seq 9 42))
                     (fnv   (staging-compute-payload-fnv64 p0 0 256)))
                (subu8vector-move! p0 0 256 frame 64)
                (staging-pack-capsule-header! frame 0 0 0 0 256 1 eseq 40 0 0 fnv 0)
                (check (staging-transport-admit-rx-frame! ep frame 0) => 'admitted)
                (check (staging-transport-admit-rx-frame! ep frame 0) => 'duplicate-deduped)
                (check (cdr (assq 'plane-a-bytes (staging-transport-stats ep))) => 256)
                (check (cdr (assq 'deduped (staging-transport-stats ep))) => 1))
              (close-staging-transport-endpoint! ep)
            (##gc))))))

    (test-case "6. Acceptance #3: Law-3 Fail-Closed firewall (risk=106 & 1-bit flip) + Bucket-0 Byzantine CRDT gossip"
      (with-blind-interconnect-port-capability
        (make-hermetic-blind-interconnect-port-capability 'law3-gossip-test)
        (lambda ()
          (let* ((ep     (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
                 (gstate (create-bucket-zero-gossip-state 16 2))
                 (remote (make-u32vector 16 0))
                 (frame  (make-u8vector 4096 0)))
            (u32vector-set! remote 0 #xA5A50001)
            (u32vector-set! remote 3 #x00FF00FF)
            ;; 6a. Law-3 violation (`risk = 106 > 105`) MUST fail closed on TX and RX with 0 Plane A bytes.
            (let ((tx-bad (staging-transport-send-capsule!
                            ep 0 0 1 (staging-encode-epoch-seq 2 1) 106 (make-pattern-u8 64 1) 64)))
              (check (staging-tx-receipt-status tx-bad) => 'fail-closed-law3))
            (check (fx> (bucket-zero-pack-crdt-frame! frame 0 remote 16 2 0 1 100 106 9999) 0) => #t)
            (check (bucket-zero-admit-crdt-frame! gstate frame 0) => 'law3-risk-exceeded)
            (check (u32vector-ref (bucket-zero-gossip-state-bitset-u32 gstate) 0) => 0)
            ;; 6b. 1-bit payload flip MUST fail closed (`bad-fnv64`) with 0 Plane A bytes.
            (check (fx> (bucket-zero-pack-crdt-frame! frame 0 remote 16 2 0 1 101 80 9999) 0) => #t)
            (u8vector-set! frame 80 (fxxor (u8vector-ref frame 80) 1))
            (check (bucket-zero-admit-crdt-frame! gstate frame 0) => 'bad-fnv64)
            (check (u32vector-ref (bucket-zero-gossip-state-bitset-u32 gstate) 0) => 0)
            ;; 6c. Valid Bucket-0 CRDT frame with fake peer-votes=9999 merges cleanly & ignores votes.
            (check (fx> (bucket-zero-pack-crdt-frame! frame 0 remote 16 2 0 1 102 80 9999) 0) => #t)
            (check (bucket-zero-admit-crdt-frame! gstate frame 0) => 'admitted)
            (check (u32vector-ref (bucket-zero-gossip-state-bitset-u32 gstate) 0) => #xA5A50001)
            (check (u32vector-ref (bucket-zero-gossip-state-bitset-u32 gstate) 3) => #x00FF00FF)
            ;; Idempotent replay produces identical bitset.
            (check (bucket-zero-admit-crdt-frame! gstate frame 0) => 'admitted)
            ;; Revoked epoch (`1 < 2`) rejected.
            (check (fx> (bucket-zero-pack-crdt-frame! frame 0 remote 16 1 0 1 103 80 0) 0) => #t)
            (check (bucket-zero-admit-crdt-frame! gstate frame 0) => 'revoked-epoch)
            (let ((gs (bucket-zero-gossip-stats gstate)))
              (check (cdr (assq 'rejected-law3 gs)) => 1)
              (check (cdr (assq 'rejected-bad gs)) => 2)
              (check (cdr (assq 'votes-ignored gs)) => 2))
            (close-staging-transport-endpoint! ep)
            (##gc)))))

    (test-case "7. Acceptance #4: Dual-valid Ping-Pong commit-gen selection & real dual-process OS kill -9 (SIGKILL) hot-takeover"
      (dock-blind-interconnect-port-capability! #t)
      ;; 7a. Both Ping-Pong slots valid (gen 1 in slot 1, gen 2 in slot 0): MUST recover strictly highest commit-gen (gen 2).
      (let* ((ep-pp (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
             (len-p 1050000)
             (p1    (make-pattern-u8 len-p 11))
             (p2    (make-pattern-u8 len-p 22)))
        (check (staging-transport-publish-sigma-cut! ep-pp 0 1 (staging-encode-epoch-seq 4 1) 30 p1 len-p 1 2) => 1)
        (check (staging-transport-publish-sigma-cut! ep-pp 0 1 (staging-encode-epoch-seq 4 2) 30 p2 len-p 3 4) => 2)
        (let ((rec2 (staging-transport-recover-sigma-cut ep-pp)))
          (check (staging-sigma-recovery-status rec2) => 'recovered)
          (check (staging-sigma-recovery-commit-gen rec2) => 2)
          (check (staging-sigma-recovery-slot-bit rec2) => 0)
          (check (equal? (staging-sigma-recovery-payload-u8 rec2) p2) => #t))
        ;; Also publish gen 3 into slot 1 so slot 1 > slot 0 is verified in both directions,
        ;; AND verify fail-closed out-of-bounds `sigma-len > u8vector-length` rejection vs valid sub-slice!
        (let ((p3 (make-pattern-u8 len-p 33))
              (p4-wide (make-pattern-u8 (fx+ len-p 64) 44)))
          (check (staging-transport-publish-sigma-cut! ep-pp 0 1 (staging-encode-epoch-seq 4 99) 30 p3 (fx+ len-p 1) 5 6) => -1)
          (check (staging-transport-publish-sigma-cut! ep-pp 0 1 (staging-encode-epoch-seq 4 3) 30 p3 len-p 5 6) => 3)
          (let ((rec3 (staging-transport-recover-sigma-cut ep-pp)))
            (check (staging-sigma-recovery-status rec3) => 'recovered)
            (check (staging-sigma-recovery-commit-gen rec3) => 3)
            (check (staging-sigma-recovery-slot-bit rec3) => 1)
            (check (equal? (staging-sigma-recovery-payload-u8 rec3) p3) => #t))
          ;; Valid sub-slice (`sigma-len < u8vector-length`) succeeds cleanly as gen 4.
          (check (staging-transport-publish-sigma-cut! ep-pp 0 1 (staging-encode-epoch-seq 4 4) 30 p4-wide len-p 5 6) => 4))
        (close-staging-transport-endpoint! ep-pp)
        (##gc))
      ;; 7b. Real dual-process OS SIGKILL (`kill -9`) mid-write to inactive slot.
      (let* ((shm-path   (string-append "/tmp/kontinuum-staging-sigkill-"
                                        (number->string (##os-getpid)) ".arena"))
             (sigma-len  1050000) ; > 1 MiB -> Bucket 3 (8 MiB Ping-Pong)
             (expected   (make-pattern-u8 sigma-len 123))
             (child-expr (string-append
                           "(import :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability "
                           "        :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects "
                           "        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter "
                           "        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects) "
                           "(dock-blind-interconnect-port-capability! #t) "
                           "(let* ((ep (create-staging-transport-endpoint +interconnect-prov-file-shm+ "
                           (object->string shm-path) " 10)) "
                           "       (v  (make-u8vector 1050000 0))) "
                           "  (let lp ((i 0)) (when (fx< i 1050000) (u8vector-set! v i (fxand (fx+ (fx* i 31) 123) 255)) (lp (fx+ i 1)))) "
                           "  (let ((gen (staging-transport-publish-sigma-cut! ep 0 1 (staging-encode-epoch-seq 5 1) 45 v 1050000 7 8))) "
                           "    (unless (= gen 1) (exit 2))) "
                           ;; Simulate torn mid-write into the OTHER Ping-Pong slot (slot 0) right before SIGKILL!
                           "  (let ((corrupt (make-u8vector 128 #xEE))) "
                           "    (interconnect-ep-write-slice! (staging-transport-endpoint-fast-ep ep) "
                           "                                  (staging-bucket3-pingpong-offset 0) corrupt 0 128)) "
                           "  (displayln \"READY\") (force-output) "
                           "  (let spin () (thread-sleep! 10) (spin)))"))
             (p (open-process (list path: "gxi"
                                    arguments: (list "-e" child-expr)
                                    stdin-redirection: #f
                                    stdout-redirection: #t
                                    stderr-redirection: #f))))
        (try
          (let ((line (read-line p)))
            (check line => "READY")
            ;; Real OS SIGKILL (`kill -9`) on Process A while it holds the shared arena!
            (let ((pid (process-pid p)))
              (run-process (list "kill" "-9" (number->string pid)) check-status: #f)
              (process-status p))
            ;; Process B opens the same shared 32 MiB arena and recovers intact Sigma_c (memcmp == 0).
            (let* ((ep-b (create-staging-transport-endpoint +interconnect-prov-file-shm+ shm-path 10))
                   (rec  (staging-transport-recover-sigma-cut ep-b)))
              (check (staging-sigma-recovery-status rec) => 'recovered)
              (check (staging-sigma-recovery-commit-gen rec) => 1)
              (check (staging-sigma-recovery-epoch-seq rec) => (staging-encode-epoch-seq 5 1))
              (check (equal? (staging-sigma-recovery-payload-u8 rec) expected) => #t)
              ;; Standby Process B publishing after takeover must advance commit-gen monotonically (`1 -> 2`).
              (check (staging-transport-publish-sigma-cut!
                       ep-b 0 1 (staging-encode-epoch-seq 5 2) 15 expected (u8vector-length expected) 0 0)
                     => 2)
              (close-staging-transport-endpoint! ep-b)))
          (finally
            (close-port p)
            (when (file-exists? shm-path)
              (delete-file shm-path))))))))
