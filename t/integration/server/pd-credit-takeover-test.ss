;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Actor-Fanout P/D `Delta-KV` Handoff, 4D `Stock` Credit
;;; Backpressure, `COLD-HIBERNATED` Tier Offload & `TimeoutHomeTakeover` Suite
;;; (`REQ-ANIP-2` data plane, `REQ-ANIP-6`, `REQ-ANIP-7`):
;;;   1. 4D `Stock` conservation, overdraft rejection & idempotent double-release.
;;;   2. `COLD-HIBERNATED` offload wired to live `continuation-registry`
;;;      (QSBR `min-parked-epoch` advances, inverted `demand watch` stays active,
;;;       oversized impossible request triggers zero useless hibernation, rehydrate!).
;;;   3. `Delta-KV` manifest completeness, minimality, zero-byte exact hit & `<= 512 B` descriptor.
;;;   4. Live 4-node binary `:std/actor` `PrefillActor -> DecodeActor` handoff,
;;;      MoE hot-expert locality, zero-byte repeat hit & `Audit0ULP` fail-closed.
;;;   5. `TimeoutHomeTakeover` disconnect hook, zero-sleep mailbox wakeup, stale late-reply
;;;      rejection, and live crashing decode worker automatic failover.
;;;   6. 8-thread Actor-Fanout concurrent 4D conservation + 50×8-thread single-owner CAS stress.

(import :std/test
        :std/actor
        :std/sync/threads
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export pd-credit-takeover-test)

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%mk-demand (keys : :list)) => frame-demand-descriptor
  (make-frame-demand-descriptor
    keys #f 0 0 0 "d5-test" 1 '()
    (map (lambda (k) (cons k 4)) keys)))

(def (%mk-stub-fns)
  (let ((st (make-fx-counter +CONT-STATE-PENDING+))
        (dt (make-fx-counter 0)))
    (values (lambda () (fx-counter-ref st))
            (lambda ()
              (if (fx= (fx-counter-ref st) +CONT-STATE-PENDING+)
                (begin (fx-counter-set! dt 1) #t) #f))
            (lambda ()
              (fx= (fx-counter-cas! st +CONT-STATE-PENDING+ +CONT-STATE-ABORTED+)
                   +CONT-STATE-PENDING+))
            dt)))

(def (%mk-hashes (from : :fixnum) (count : :fixnum)) => :list
  (let lp ((i 0) (acc '()))
    => :list
    (if (fx>= i count) (reverse acc)
      (lp (fx+ i 1) (cons (string-append "blk-" (number->string (fx+ from i))) acc)))))

(def (%spawn-pd-worker (nid : :string) prefill-cnt-b decode-cnt-b delta-rx-b
                       (crash-decode? : :boolean := #f))
  (let ((th (spawn/name (string->symbol (string-append "pd-" nid))
              (lambda ()
                (let loop ()
                  (<- protocol: proto:/kontinuum-engine
                      (['pd-prefill req-id hashes desc]
                       (fx-counter-add! prefill-cnt-b 1)
                       (--> `((status . prefilled) (worker . ,nid) (req-id . ,req-id)
                              (blocks . ,(length hashes)) (descriptor . ,desc)))
                       (loop))
                      (['pd-decode req-id desc missing-blocks max-toks]
                       (if crash-decode?
                         (begin
                           ;; Emit exact `ensemble-host.ss::peer-disconnected-reply?` EOF frame
                           ;; so `engine-actor-call` raises immediately without a 15s LocalActor wait.
                           (--> (list '__kont_peer_disconnected (string-append "did:" nid))))
                         (begin
                           (fx-counter-add! decode-cnt-b 1)
                           (fx-counter-add! delta-rx-b (length missing-blocks))
                           (--> `((status . decoded) (worker . ,nid) (req-id . ,req-id)
                                  (received-delta . ,(length missing-blocks))
                                  (missing-blocks . ,missing-blocks)
                                  (max-toks . ,max-toks) (descriptor . ,desc)))
                           (loop))))
                      ('stop (--> 'stopped))))))))
    (LocalActor th)))

(def pd-credit-takeover-test
  (test-suite "P/D Delta-KV Handoff, 4D Credit Backpressure & TimeoutHomeTakeover"

    ;; ------------------------------------------------------------------------
    (test-case "1. 4D Stock conservation, overdraft reject & idempotent double-release"
      (check +CREDIT-STOCK-CONCURRENT-TABLE+ => 1)
      (let ((lg (new-credit-ledger 32))
            (cap (make-stock-4d 4096 16384 32 1024)))
        (check (credit-ledger-set-capacity! lg "n1" cap) => #t)
        ;; Matches SysML `rejectedLaw6OverdraftDeviceCredit` (20000 > 16384).
        (let-values (((bad hibs) (credit-lease-acquire! lg "n1" "over"
                                   (make-stock-4d 512 20000 4 64) auto-hibernate?: #f)))
          (check bad => #f)
          (check hibs => '())
          (check (credit-ledger-node-conserved? lg "n1") => #t)
          (check (stock-4d-equal? (credit-ledger-node-free lg "n1") cap) => #t))
        ;; Valid debit + triple release (idempotent single credit!).
        (let-values (((ls _) (credit-lease-acquire! lg "n1" "ok1"
                               (make-stock-4d 512 2048 4 64))))
          (check (credit-lease? ls) => #t)
          (check (credit-ledger-node-conserved? lg "n1") => #t)
          (check (stock-4d-device-mb (credit-ledger-node-free lg "n1")) => 14336)
          (check (stock-4d-kv-pages (credit-ledger-node-leased lg "n1")) => 64)
          (check (credit-lease-release! lg ls) => #t)
          (check (credit-lease-release! lg ls) => #f)
          (check (credit-lease-release! lg ls) => #f)
          (check (credit-lease-state ls) => +LEASE-RELEASED+)
          (check (stock-4d-equal? (credit-ledger-node-free lg "n1") cap) => #t)
          (check (stock-4d-equal? (credit-ledger-node-leased lg "n1") stock-4d-zero) => #t)
          (let ((ns (credit-ledger-node-stats lg "n1")))
            (check (%al ns 'double-releases-blocked) => 2)
            (check (%al ns 'conserved) => #t)))))

    ;; ------------------------------------------------------------------------
    (test-case "2. COLD-HIBERNATED offload detaches QSBR pin, preserves watch & rehydrates"
      (let ((lg (new-credit-ledger 32))
            (reg (make-parked-continuation-registry))
            (cap (make-stock-4d 1024 8192 8 128)))
        (credit-ledger-set-capacity! lg "gpu0" cap)
        (let-values (((sf1 if1 af1 dt1) (%mk-stub-fns))
                     ((sf2 if2 af2 _dt2) (%mk-stub-fns))
                     ((sf3 if3 af3 _dt3) (%mk-stub-fns)))
          (let* ((e1 (registry-register! reg 'w1 10 (%mk-demand '("FACT-ALPHA")) sf1 if1 af1))
                 (e2 (registry-register! reg 'w2 11 (%mk-demand '("FACT-BETA")) sf2 if2 af2))
                 (e3 (registry-register! reg 'w3 25 (%mk-demand '("FACT-IMMUNE")) sf3 if3 af3))
                 (id1 (parked-cont-entry-id e1))
                 (id2 (parked-cont-entry-id e2))
                 (id3 (parked-cont-entry-id e3)))
            (check (registry-min-parked-epoch reg) => 10)
            (check (qsbr-tri-domain-reclaimable? 15 30 30 (registry-min-parked-epoch reg)) => #f)
            (let-values (((l1 _h1) (credit-lease-acquire! lg "gpu0" "r-w1"
                                     (make-stock-4d 64 4096 4 64) priority: 1 hibernatable?: #t
                                     cont-id: id1 reg: reg))
                         ((l2 _h2) (credit-lease-acquire! lg "gpu0" "r-w2"
                                     (make-stock-4d 64 4096 4 64) priority: 2 hibernatable?: #t
                                     cont-id: id2 reg: reg)))
              (check (stock-4d-device-mb (credit-ledger-node-free lg "gpu0")) => 0)
              ;; Impossible request MUST NOT disturb warm waiters!
              (let-values (((imp imp-h) (credit-lease-acquire! lg "gpu0" "r-imp"
                                          (make-stock-4d 64 16384 1 1) priority: 50 auto-hibernate?: #t)))
                (check imp => #f)
                (check imp-h => '())
                (check (credit-lease-state l1) => +LEASE-ACTIVE+)
                (check (credit-lease-state l2) => +LEASE-ACTIVE+))
              ;; High-priority feasible request offloads BOTH waiters to COLD-HIBERNATED!
              (let-values (((lhi hids) (credit-lease-acquire! lg "gpu0" "r-hi"
                                         (make-stock-4d 128 7000 6 100) priority: 20 auto-hibernate?: #t)))
                (check (credit-lease? lhi) => #t)
                (check (length hids) => 2)
                (check (credit-lease-state l1) => +LEASE-HIBERNATED+)
                (check (credit-lease-state l2) => +LEASE-HIBERNATED+)
                (check (credit-ledger-node-conserved? lg "gpu0") => #t)
                ;; QSBR epoch pin detached: min-parked-epoch jumped 10 -> 25!
                (check (registry-min-parked-epoch reg) => 25)
                (check (qsbr-tri-domain-reclaimable? 15 30 30 (registry-min-parked-epoch reg)) => #t)
                ;; Inverted demand watch MUST remain live while hibernated!
                (check (registry-watches-fact? reg "FACT-ALPHA") => #t)
                (check (registry-watches-fact? reg "FACT-BETA") => #t)
                (let-values (((decs imm mode) (registry-invalidate-facts-fast! reg '("FACT-ALPHA"))))
                  (check mode => 'dred)
                  (check (length decs) => 1)
                  (check (fx-counter-ref dt1) => 1)
                  (check imm => 2))
                ;; Release high-priority, rehydrate l2 at fresh epoch 30, then release all.
                (check (credit-lease-release! lg lhi) => #t)
                (check (credit-lease-rehydrate! lg l2 30) => #t)
                (check (credit-lease-state l2) => +LEASE-ACTIVE+)
                (check (credit-ledger-node-conserved? lg "gpu0") => #t)
                (check (credit-lease-release! lg l1) => #t)
                (check (credit-lease-release! lg l2) => #t)
                (check (stock-4d-equal? (credit-ledger-node-free lg "gpu0") cap) => #t)
                (check (credit-ledger-all-conserved? lg) => #t))
              (registry-unregister! reg id1)
              (registry-unregister! reg id2)
              (registry-unregister! reg id3))))))

    ;; ------------------------------------------------------------------------
    (test-case "3. Delta-KV completeness, minimality, zero-byte hit & <= 512 B descriptor"
      (let* ((src (%mk-hashes 0 16))
             (p-full (compute-delta-kv-plan src src 65536))
             (p-part (compute-delta-kv-plan src (%mk-hashes 0 12) 65536))
             (p-cold (compute-delta-kv-plan src '() 65536))
             (desc (make-compact-pd-descriptor "req-1" "p1" 4 16 123456789 'audit-0ulp 7 12))
             (wire-bytes (u8vector-length (object->u8vector desc))))
        (check (delta-kv-plan-missing-count p-full) => 0)
        (check (delta-kv-plan-bytes-to-stream p-full) => 0)
        (check (delta-kv-plan-transfer-ratio p-full) => 0.0)
        (check (delta-kv-plan-warm-hit-blocks p-part) => 12)
        (check (delta-kv-plan-missing-count p-part) => 4)
        (check (delta-kv-plan-missing-blocks p-part) => '("blk-12" "blk-13" "blk-14" "blk-15"))
        (check (delta-kv-plan-bytes-saved p-part) => (fx* 12 65536))
        (check (delta-kv-plan-bytes-to-stream p-part) => (fx* 4 65536))
        (check (delta-kv-plan-missing-count p-cold) => 16)
        (check (<= wire-bytes 512) => #t)))

    ;; ------------------------------------------------------------------------
    (test-case "4. Live 4-node binary :std/actor P/D handoff, MoE affinity & Audit0ULP fail-closed"
      (let* ((router (start-cluster-router!))
             (pf-cnt (make-fx-counter 0))
             (dc-cnt (make-fx-counter 0))
             (drx    (make-fx-counter 0))
             (p1 (%spawn-pd-worker "p1" pf-cnt dc-cnt drx))
             (p2 (%spawn-pd-worker "p2" pf-cnt dc-cnt drx))
             (d1 (%spawn-pd-worker "d1" pf-cnt dc-cnt drx))
             (d2 (%spawn-pd-worker "d2" pf-cnt dc-cnt drx))
             (src (%mk-hashes 0 16)))
        (unwind-protect
          (begin
            (cluster-call router ['register-worker "p1" "did:p1" p1 "fast" #f])
            (cluster-call router ['register-worker "p2" "did:p2" p2 "audit" #t])
            (cluster-call router ['register-worker "d1" "did:d1" d1 "fast" #f])
            (cluster-call router ['register-worker "d2" "did:d2" d2 "fast" #f])
            (cluster-call router ['set-worker-role "p1" 'prefill])
            (cluster-call router ['set-worker-role "p2" 'prefill])
            (cluster-call router ['set-worker-role "d1" 'decode])
            (cluster-call router ['set-worker-role "d2" 'decode])
            (for-each (lambda (n) (cluster-call router ['set-worker-credit n 4096 16384 16 512]))
                      '("p1" "p2" "d1" "d2"))
            (cluster-call router ['set-worker-warm-blocks "d1" (%mk-hashes 0 12)])
            (cluster-call router ['set-worker-warm-blocks "d2" (%mk-hashes 0 4)])
            (cluster-call router ['publish-expert-bitmap "d1" '(1 2 3 4)])
            (cluster-call router ['publish-expert-bitmap "d2" '(20 21 22 23)])
            ;; First handoff: picks d1, streams strictly 4 missing blocks (75% saved!).
            (let* ((r1 (cluster-call router ['pd-handoff "pd-1" src '(128 1024 1 16) '(128 512 1 16)
                                             32 '(1 2 3 4) 1.0 65536 #f #t 10]))
                   (dk (%al r1 'delta-kv)))
              (check (%al r1 'status) => 'ok)
              (check (%al r1 'prefill-role) => 'prefill)
              (check (%al r1 'decode-node) => "d1")
              (check (%al r1 'decode-role) => 'decode)
              (check (%al r1 'cold-expert-misses) => 0)
              (check (%al dk 'missing-count) => 4)
              (check (%al dk 'bytes-saved) => (fx* 12 65536))
              (check (%al r1 'all-conserved) => #t)
              (check (fx-counter-ref drx) => 4))
            ;; Second handoff with same prefix: 0 missing blocks (0 bytes streamed!).
            (let* ((r2 (cluster-call router ['pd-handoff "pd-2" src '(128 1024 1 16) '(128 512 1 16)
                                             32 '(1 2 3 4) 1.0 65536 #f #t 10]))
                   (dk (%al r2 'delta-kv)))
              (check (%al r2 'status) => 'ok)
              (check (%al r2 'decode-node) => "d1")
              (check (%al dk 'missing-count) => 0)
              (check (%al dk 'bytes-to-stream) => 0)
              (check (fx-counter-ref drx) => 4))
            ;; Audit0ULP fail-closed on decode (no audit decode worker exists!).
            (let ((ra (cluster-call router ['pd-handoff "pd-audit" src '(128 1024 1 16) '(128 512 1 16)
                                            8 '() 0.5 65536 #t #t 10])))
              (check (%al ra 'error) => 'audit-0ulp-or-credit-exhausted)
              (check (%al ra 'phase) => 'decode)
              (check (%al ra 'prefill-node) => "p2")
              (check (%al ra 'all-conserved) => #t))
            (let ((cs (cluster-call router ['credit-stats])))
              (check (%al cs 'pd-handoffs) => 2)
              (check (%al cs 'zero-byte-prefix-hits) => 1)
              (check (%al (%al cs 'credit-ledger) 'all-conserved) => #t)))
          (begin
            (for-each (lambda (p) (with-catch void (lambda () (engine-actor-call p 'stop timeout: 2.0))))
                      (list p1 p2 d1 d2))
            (with-catch void (lambda () (cluster-call router 'stop timeout: 2.0)))))))

    ;; ------------------------------------------------------------------------
    (test-case "5. TimeoutHomeTakeover zero-sleep wakeup, late-reply block & crash failover"
      ;; Direct tracker zero-sleep waiter wakeup + stale late reply blocked.
      (let* ((tr (new-takeover-tracker 32))
             (got-box (box #f))
             (wth (spawn/name 'd5-waiter (lambda () (set-box! got-box (thread-receive 2.0 #f))))))
        (flight-register! tr "fl-1" "dead-d" 3 '((schema . pd-ckpt-v1)))
        (flight-register-waiter! tr "fl-1" wth)
        (let-values (((claimed skipped)
                      (flight-claim-node-disconnect! tr "dead-d" (lambda (_) "healthy-d") 4)))
          (check (length claimed) => 1)
          (check skipped => 0)
          (check (flight-state tr "fl-1") => +FLIGHT-TAKEN-OVER+)
          (check (flight-owner tr "fl-1") => "healthy-d")
          ;; Late reply from dead home MUST be blocked (zero split-brain!).
          (check (flight-try-complete! tr "fl-1" "dead-d") => #f)
          (thread-join! wth)
          (let ((msg (unbox got-box)))
            (check (pair? msg) => #t)
            (check (car msg) => 'flight-takeover)
            (check (list-ref msg 3) => "healthy-d"))))
      ;; Live crashing decode worker fails over transparently via router!
      (let* ((router (start-cluster-router!))
             (pf (make-fx-counter 0)) (dc (make-fx-counter 0)) (rx (make-fx-counter 0))
             (p1 (%spawn-pd-worker "pf1" pf dc rx))
             (d-bad (%spawn-pd-worker "d-crash" pf dc rx #t))
             (d-ok  (%spawn-pd-worker "d-ok" pf dc rx #f))
             (src (%mk-hashes 0 8)))
        (unwind-protect
          (begin
            (cluster-call router ['register-worker "pf1" "did:pf1" p1 "fast" #f])
            (cluster-call router ['register-worker "d-crash" "did:dc" d-bad "fast" #f])
            (cluster-call router ['register-worker "d-ok" "did:do" d-ok "fast" #f])
            (cluster-call router ['set-worker-role "pf1" 'prefill])
            (cluster-call router ['set-worker-role "d-crash" 'decode])
            (cluster-call router ['set-worker-role "d-ok" 'decode])
            (for-each (lambda (n) (cluster-call router ['set-worker-credit n 1024 4096 8 128]))
                      '("pf1" "d-crash" "d-ok"))
            ;; Give d-crash all 8 warm blocks so router picks it FIRST, then crashes into d-ok!
            (cluster-call router ['set-worker-warm-blocks "d-crash" src])
            (let ((res (cluster-call router ['pd-handoff "pd-failover" src '(64 256 1 8) '(64 256 1 8)
                                             16 '() 0.5 65536 #f #t 10] timeout: 10.0)))
              (check (%al res 'status) => 'ok)
              (check (%al res 'decode-node) => "d-ok")
              (check (%al res 'recovered-takeover) => #t)
              (check (%al res 'failed-over-from) => "d-crash")
              (check (%al res 'all-conserved) => #t))
            (let ((st (cluster-call router ['credit-stats])))
              (check (>= (%al st 'takeover-runs) 1) => #t)
              (check (>= (%al st 'takeover-flights-claimed) 1) => #t)))
          (begin
            (for-each (lambda (p) (with-catch void (lambda () (engine-actor-call p 'stop timeout: 1.0))))
                      (list p1 d-bad d-ok))
            (with-catch void (lambda () (cluster-call router 'stop timeout: 2.0)))))))

    ;; ------------------------------------------------------------------------
    (test-case "6. 8-thread Actor-Fanout 4D conservation + 50x8 single-owner takeover stress"
      (let ((lg (new-credit-ledger 32))
            (cap (make-stock-4d 2048 8192 16 256))
            (bad-cons (make-fx-counter 0)))
        (credit-ledger-set-capacity! lg "fanout0" cap)
        (let ((ths
               (let mk ((t 0) (acc '()))
                 (if (fx>= t 8) acc
                   (let ((tid t))
                     (mk (fx+ t 1)
                         (cons (spawn/name (list 'd5-c tid)
                                 (lambda ()
                                   (let lp ((i 0))
                                     (when (fx< i 80)
                                       (let-values (((ls _h)
                                                     (credit-lease-acquire!
                                                       lg "fanout0" "s" (make-stock-4d 64 512 1 16)
                                                       priority: (fxmodulo (fx+ tid i) 4)
                                                       hibernatable?: (fx= (fxmodulo tid 2) 0)
                                                       auto-hibernate?: #t)))
                                         (unless (credit-ledger-node-conserved? lg "fanout0")
                                           (fx-counter-add! bad-cons 1))
                                         (when ls
                                           (credit-lease-release! lg ls)
                                           ;; Deliberate duplicate release under fan-out contention.
                                           (credit-lease-release! lg ls)))
                                       (lp (fx+ i 1))))))
                               acc)))))))
          (for-each thread-join! ths))
        (check (fx-counter-ref bad-cons) => 0)
        (check (credit-ledger-all-conserved? lg) => #t)
        (check (stock-4d-equal? (credit-ledger-node-free lg "fanout0") cap) => #t))
      ;; 50 rounds × 8 threads racing `flight-try-complete!` vs `flight-try-takeover!`.
      (let ((tr (new-takeover-tracker 64))
            (total-wins (make-fx-counter 0))
            (split-brains (make-fx-counter 0)))
        (let rlp ((r 0))
          (when (fx< r 50)
            (let* ((fid (string-append "race-" (number->string r)))
                   (rwins (make-fx-counter 0)))
              (flight-register! tr fid "home" r #f)
              (let ((ths
                     (let mk ((t 0) (acc '()))
                       (if (fx>= t 8) acc
                         (let ((tid t))
                           (mk (fx+ t 1)
                               (cons (spawn/name (list 'd5-tk r tid)
                                       (lambda ()
                                         (let ((won? (if (fx= (fxmodulo tid 2) 0)
                                                       (flight-try-complete! tr fid "home")
                                                       (flight-try-takeover!
                                                         tr fid "home"
                                                         (string-append "peer-" (number->string tid))
                                                         (fx+ r 1)))))
                                           (when won?
                                             (fx-counter-add! rwins 1)
                                             (fx-counter-add! total-wins 1)))))
                                     acc)))))))
                (for-each thread-join! ths))
              (unless (fx= (fx-counter-ref rwins) 1)
                (fx-counter-add! split-brains 1)))
            (rlp (fx+ r 1))))
        (check (fx-counter-ref split-brains) => 0)
        (check (fx-counter-ref total-wins) => 50)))

    ;; ------------------------------------------------------------------------
    (test-case "6. Takeover waiter notification separates wakeup faults from successful wakeups"
      (let ((tr (new-takeover-tracker 16)))
        (flight-register! tr "wf-1" "node-a" 1 #f)
        (check (flight-register-waiter! tr "wf-1" (current-thread)) => #t)
        ;; Register an invalid waiter target so `host-thread-send` faults during completion.
        (check (flight-register-waiter! tr "wf-1" 'not-a-thread) => #t)
        (check (flight-try-complete! tr "wf-1" "node-a") => #t)
        (let ((msg (thread-receive 1.0 #f)))
          (check (and (pair? msg) (eq? (car msg) 'flight-completed)) => #t))
        (let ((st (takeover-tracker-stats tr)))
          (check (%al st 'zero-sleep-wakeups) => 1)
          (check (%al st 'wakeup-faults) => 1))))))
