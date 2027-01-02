;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Yanxu.Server.ActorTransportWireDirectReplyProtocol
;;; Feature:   ActorTransportWireDirectReplyProtocol
;;;
;;; Fast Zero-GPU `Std.Testing` PBT + Complexity + Microbenchmark + Live mTLS
;;; Adversarial Suite for Zero-Raw-Spawn Transport Convergence, Remote `Handle`
;;; Wire `DirectReplyPeer` Exact-Once Delivery & Crash Wakeup, Drain-Before-Stop
;;; Disconnect-Hook Dispatch Pool, Structured Nursery Parallel Dial Rollback,
;;; and Zero-Thread Remote CALM Quorum Dispatch (`REQ-NATWDRP-1..6`).

(import :gerbil/runtime/thread
        :std/test
        :std/actor
        :std/net/address
        :std/string/utf8
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/nursery
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-tx/tx
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-rx/rx
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/cluster-race-quorum-dispatch)

(export ActorTransportWireDirectReplySpec.
        actor-transport-wire-direct-reply-protocol-pbt-test
        native-actor-transport-wire-direct-reply-unit-test)

(def %natwdrp-pass (string->utf8 "kontinuum-natwdrp-test-pass"))
(def %natwdrp-proto "/tao3k/kontinuum/test-direct-reply/v1")

(def (%make-test-mtls-root)
  (let* ((ks     (make-memory-keystore %natwdrp-pass))
         (did    (Keystore-generate-key! ks))
         (cap    (open-capability-context ":memory:" ks))
         (expire (+ (inexact->exact (floor (time->seconds (current-time)))) 3600)))
    (CapabilityContext-add-root! cap did)
    (values cap did expire)))

(def (%make-test-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %natwdrp-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values did (open-ensemble-actor-host did cap))))

(def (%post-direct-reply-cb comp _seqno msg)
  (completion-try-post! (:- comp Completion) msg)
  (void))

(def (%count-direct-reply-cb box-pair _seqno msg)
  (atomic-fxbox-fetch-add! (car box-pair) 1 (memory-order relaxed))
  (set-box! (cdr box-pair) msg)
  (void))

(def (%expiry-sec (dt : :real)) => :integer
  (fx+ (inexact->exact (floor (+ (time->seconds (current-time)) (exact->inexact dt)))) 1))

;; ============================================================================
;; 1. Declarative `Std.Testing` Specification (PBT + O-const + Microbenches)
;; ============================================================================

(.def (ActorTransportWireDirectReplyEngine. @ [AlgorithmEngineBase.])
  feature-name: 'actor-transport-wire-direct-reply-protocol
  execute: (lambda (_input)
             (compute-adaptive-disconnect-workers 12 12 0)))

(define-algorithm-spec ActorTransportWireDirectReplySpec. [AlgorithmVerificationSpec.]
  (engine: ActorTransportWireDirectReplyEngine.)
  (feature: 'actor-transport-wire-direct-reply-protocol)

  (properties
    (property "adaptive-disconnect-workers-bounds-and-antitonicity"
      (spec)
      (trials: 80)
      (seed: 990)
      ((total-cores (gen-fixnum-range 1 128))
       (vm-procs    (gen-fixnum-range 1 64))
       (p-lo        (gen-fixnum-range 0 2))
       (p-hi        (gen-fixnum-range 0 2)))
      (let* ((p0   (fxmin p-lo p-hi))
             (p1   (fxmax p-lo p-hi))
             (w0   (compute-adaptive-disconnect-workers total-cores vm-procs p0))
             (w1   (compute-adaptive-disconnect-workers total-cores vm-procs p1))
             (wc   (compute-adaptive-disconnect-workers total-cores vm-procs 2))
             (cap  (fxmin total-cores vm-procs)))
        (and (fx>= w0 1) (fx<= w0 cap)
             (fx>= w1 1) (fx<= w1 cap)
             (fx<= w1 w0)
             (fx= wc 1))))

    (property "wire-direct-reply-exact-once-claim-conservation"
      (spec)
      (trials: 60)
      (seed: 991)
      ((seqno (gen-fixnum-range 1 10000))
       (bad-d (gen-fixnum-range 1 50))
       (mode  (gen-fixnum-range 0 5)))
      (let* ((tbl     (make-concurrent-table 16 equal? equal?-hash))
             (wakeups (make-atomic-fxbox 0))
             (cnt     (make-atomic-fxbox 0))
             (last-b  (box #f))
             (dp      (DirectReplyPeer %count-direct-reply-cb (cons cnt last-b) %natwdrp-proto seqno))
             (claimed (make-atomic-fxbox 0))
             (rname   (string-append "__reply/" (number->string seqno)))
             (ev      (vector dp "did:peer:b" seqno %natwdrp-proto (Handle "did:peer:b" "srv") claimed #f))
             (good-env (Envelope source: (Handle "did:peer:b" "srv")
                                 dest: (Handle "did:peer:a" rname)
                                 message: 'ok-reply
                                 protocol: %natwdrp-proto
                                 continue: seqno
                                 options: #f))
             (bad-seq-env (Envelope source: (Handle "did:peer:b" "srv")
                                    dest: (Handle "did:peer:a" rname)
                                    message: 'stale-reply
                                    protocol: %natwdrp-proto
                                    continue: (fx+ seqno bad-d)
                                    options: #f)))
        (concurrent-table-set! tbl rname ev)
        (cond
         ((fx= mode 0)
          (deliver-inbound-reply-entry! tbl rname ev good-env)
          (deliver-disconnect-entry! tbl wakeups "did:peer:a" rname ev)
          (cancel-reply-waiter-entry! tbl rname))
         ((fx= mode 1)
          (deliver-disconnect-entry! tbl wakeups "did:peer:a" rname ev)
          (deliver-inbound-reply-entry! tbl rname ev good-env)
          (cancel-reply-waiter-entry! tbl rname))
         ((fx= mode 2)
          (cancel-reply-waiter-entry! tbl rname)
          (deliver-inbound-reply-entry! tbl rname ev good-env)
          (deliver-disconnect-entry! tbl wakeups "did:peer:a" rname ev))
         ((fx= mode 3)
          (deliver-inbound-reply-entry! tbl rname ev bad-seq-env)
          (deliver-inbound-reply-entry! tbl rname ev good-env))
         ((fx= mode 4)
          (deliver-inbound-reply-entry! tbl rname ev good-env)
          (deliver-inbound-reply-entry! tbl rname ev good-env))
         (else
          (deliver-disconnect-entry! tbl wakeups "did:peer:a" rname ev)
          (deliver-disconnect-entry! tbl wakeups "did:peer:a" rname ev)))
        (let ((fires (atomic-fxbox-ref cnt (memory-order acquire)))
              (gone? (not (concurrent-table-ref tbl rname #f))))
          (and gone?
               (fx= (atomic-fxbox-ref claimed (memory-order acquire)) 1)
               (cond
                ((or (fx= mode 2) (fx= mode 3)) (fx= fires 0))
                (else (fx= fires 1)))))))

    (property "structured-nursery-parallel-map-order-equivalence"
      (spec)
      (trials: 30)
      (seed: 992)
      ((n (gen-fixnum-range 0 24)))
      (let* ((xs  (let lp ((i 0) (acc '()))
                    (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
             (fn  (lambda (x) (fx+ (fx* x 3) 1)))
             (par (parallel-map fn xs))
             (seq (map fn xs)))
        (equal? par seq))))

  (complexity
    (complexity-law "adaptive-disconnect-workers-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n) n)
      (op: (_fx _n)
        (let ((acc 0))
          (let lp ((i 0))
            (if (fx>= i 100)
              acc
              (begin
                (set! acc (fx+ acc (compute-adaptive-disconnect-workers 12 12 (fxmodulo i 3))))
                (lp (fx+ i 1)))))))))

  (benchmarks
    (benchmark "wire-direct-reply-entry-claim-and-callback"
      (spec)
      (warmup: 30)
      (iters: 300)
      (setup: ()
        (let ((tbl (make-concurrent-table 32 equal? equal?-hash))
              (cnt (make-atomic-fxbox 0))
              (lb  (box #f)))
          (list tbl cnt lb)))
      (op: (fx)
        (let* ((tbl     (car fx))
               (cnt     (cadr fx))
               (lb      (caddr fx))
               (dp      (DirectReplyPeer %count-direct-reply-cb (cons cnt lb) %natwdrp-proto 7))
               (claimed (make-atomic-fxbox 0))
               (ev      (vector dp "did:peer:b" 7 %natwdrp-proto (Handle "did:peer:b" "srv") claimed #f))
               (env     (Envelope source: (Handle "did:peer:b" "srv")
                                  dest: (Handle "did:peer:a" "__reply/7")
                                  message: 'pong
                                  protocol: %natwdrp-proto
                                  continue: 7
                                  options: #f)))
          (concurrent-table-set! tbl "__reply/7" ev)
          (deliver-inbound-reply-entry! tbl "__reply/7" ev env))))

    (benchmark "ensemble-host-local-handle-direct-reply-roundtrip"
      (spec)
      (warmup: 15)
      (iters: 150)
      (setup: ()
        (let-values (((rcap rdid exp) (%make-test-mtls-root)))
          (let-values (((did h) (%make-test-mtls-host rcap rdid exp)))
            (let* ((ready (make-completion 'echo-ready))
                   (th
                    (spawn-actor
                      (lambda ()
                        (actor-local-state)
                        (parameterize ((current-actor-host (ensemble-host-actor-host h)))
                          (ActorHost-register! (ensemble-host-actor-host h) "echo")
                          (completion-try-post! ready #t)
                          (let lp ()
                            (<- protocol: %natwdrp-proto
                                ('stop (void))
                                (msg (--> (cons 'echo msg)) (lp))))))
                      '() 'natwdrp-local-echo #f)))
              (completion-wait! ready)
              (list h did th)))))
      (op: (fx)
        (let* ((h    (car fx))
               (did  (cadr fx))
               (comp (make-completion 'direct-reply))
               (dp   (DirectReplyPeer %post-direct-reply-cb comp %natwdrp-proto 42))
               (env  (Envelope source: dp
                               dest: (Handle did "echo")
                               message: 'ping
                               protocol: %natwdrp-proto
                               options: (Options expire: (%expiry-sec 5.0)
                                                 continue: (ReplyOption seqno: 42)))))
          (ActorHost-send! (ensemble-host-actor-host h) env)
          (completion-wait! comp))))))

(define-algorithm-test-suite
  actor-transport-wire-direct-reply-protocol-pbt-test
  "Native Actor Transport Wire DirectReplyPeer & Zero-Raw-Spawn PBT Suite"
  ActorTransportWireDirectReplySpec.)

;; ============================================================================
;; 2. Live Multi-Host mTLS Adversarial Unit Tests (`REQ-NATWDRP-2..6`)
;; ============================================================================

(def native-actor-transport-wire-direct-reply-unit-test
  (test-suite "Native Actor Transport Wire DirectReplyPeer Live mTLS Adversarial Suite"

    (test-case "Live two-host mTLS remote Handle DirectReplyPeer RPC & timeout waiter reclamation (REQ-NATWDRP-2/3)"
      (let-values (((rcap rdid exp) (%make-test-mtls-root)))
        (let-values (((did-a ha) (%make-test-mtls-host rcap rdid exp))
                     ((did-b hb) (%make-test-mtls-host rcap rdid exp)))
          (unwind-protect
            (let* ((addr-b (ensemble-host-listen! hb (InetAddress localhost4 0)))
                   (ready  (make-completion 'remote-echo-ready))
                   (srv-th
                    (spawn-actor
                      (lambda ()
                        (actor-local-state)
                        (parameterize ((current-actor-host (ensemble-host-actor-host hb)))
                          (ActorHost-register! (ensemble-host-actor-host hb) "remote-echo")
                          (completion-try-post! ready #t)
                          (let lp ()
                            (<- protocol: %natwdrp-proto
                                ('stop (void))
                                ('hang (lp))
                                (msg (--> (list 'remote-pong msg)) (lp))))))
                      '() 'natwdrp-remote-echo #f)))
              (completion-wait! ready)
              (ensemble-host-connect! ha did-b (list addr-b))
              ;; 1. Live remote Handle DirectReplyPeer RPC (ZERO extra threads!)
              (let* ((comp  (make-completion 'remote-direct-ok))
                     (dp    (DirectReplyPeer %post-direct-reply-cb comp %natwdrp-proto 101))
                     (env   (Envelope source: dp
                                      dest: (Handle did-b "remote-echo")
                                      message: 'hello-wire
                                      protocol: %natwdrp-proto
                                      options: (Options expire: (%expiry-sec 10.0)
                                                        continue: (ReplyOption seqno: 101))))
                     (rname (ensemble-host-send-direct-tracked! ha env))
                     (reply (completion-wait! comp)))
                (check (string? rname) => #t)
                (check reply => '(remote-pong hello-wire))
                ;; Already claimed by RX actor; late cancel returns #f
                (check (ensemble-host-cancel-reply-waiter! ha (:- rname :string)) => #f))
              ;; 2. Hung remote Handle DirectReplyPeer RPC reclaimed deterministically
              (let* ((comp2  (make-completion 'remote-direct-hang))
                     (dp2    (DirectReplyPeer %post-direct-reply-cb comp2 %natwdrp-proto 102))
                     (env2   (Envelope source: dp2
                                       dest: (Handle did-b "remote-echo")
                                       message: 'hang
                                       protocol: %natwdrp-proto
                                       options: (Options expire: (%expiry-sec 10.0)
                                                         continue: (ReplyOption seqno: 102))))
                     (rname2 (ensemble-host-send-direct-tracked! ha env2)))
                (check (string? rname2) => #t)
                (check (ensemble-host-cancel-reply-waiter! ha (:- rname2 :string)) => #t)
                (check (ensemble-host-cancel-reply-waiter! ha (:- rname2 :string)) => #f))
              (ActorHost-send! (ensemble-host-actor-host ha)
                (Envelope source: (Handle did-a "__anon")
                          dest: (Handle did-b "remote-echo")
                          message: 'stop
                          protocol: %natwdrp-proto))
              (with-catch void (lambda () (thread-join! srv-th 2.0))))
            (begin
              (with-catch void (lambda () (ensemble-host-close! ha)))
              (with-catch void (lambda () (ensemble-host-close! hb))))))))

    (test-case "Remote DirectReplyPeer crash wakeup & Drain-Before-Stop disconnect-hook pool (REQ-NATWDRP-2/4)"
      (let-values (((rcap rdid exp) (%make-test-mtls-root)))
        (let-values (((did-a ha) (%make-test-mtls-host rcap rdid exp))
                     ((did-b hb) (%make-test-mtls-host rcap rdid exp)))
          (let* ((hook-started (make-completion 'hook-started))
                 (hook-done-b  (make-atomic-fxbox 0))
                 (closed-b     (make-atomic-fxbox 0))
                 (post-close-b (make-atomic-fxbox 0)))
            (unwind-protect
              (let ((addr-b (ensemble-host-listen! hb (InetAddress localhost4 0))))
                (ensemble-host-set-disconnect-hook! ha
                  (lambda (_dead-did)
                    (completion-try-post! hook-started #t)
                    (thread-sleep! 0.03)
                    (when (fx= (atomic-fxbox-ref closed-b (memory-order acquire)) 1)
                      (atomic-fxbox-fetch-add! post-close-b 1 (memory-order relaxed)))
                    (atomic-fxbox-fetch-add! hook-done-b 1 (memory-order release))))
                (ensemble-host-connect! ha did-b (list addr-b))
                ;; Register a remote DirectReplyPeer waiting on peer B (no actor answers)
                (let* ((disc-comp (make-completion 'direct-disconnect-wake))
                       (dp        (DirectReplyPeer %post-direct-reply-cb disc-comp %natwdrp-proto 201))
                       (env       (Envelope source: dp
                                            dest: (Handle did-b "silent-actor")
                                            message: 'wait-for-crash
                                            protocol: %natwdrp-proto
                                            options: (Options expire: (%expiry-sec 10.0)
                                                              continue: (ReplyOption seqno: 201)))))
                  (ensemble-host-send-direct-tracked! ha env)
                  ;; Disconnect peer B -> triggers sub-ms DirectReplyPeer crash wakeup + pooled hook!
                  (ensemble-host-disconnect-peer! ha did-b)
                  (let ((wmsg (completion-wait! disc-comp)))
                    (check (peer-disconnected-reply? wmsg) => #t)
                    (check (peer-disconnected-did wmsg) => did-b))
                  (completion-wait! hook-started)
                  ;; Close host A while disconnect hook is mid-sleep: MUST drain before returning!
                  (ensemble-host-close! ha)
                  (atomic-fxbox-set! closed-b 1 (memory-order release))
                  (check (atomic-fxbox-ref hook-done-b (memory-order acquire)) => 1)
                  (check (atomic-fxbox-ref post-close-b (memory-order acquire)) => 0)))
              (begin
                (with-catch void (lambda () (ensemble-host-close! ha)))
                (with-catch void (lambda () (ensemble-host-close! hb)))))))))

    (test-case "Structured nursery parallel data-lane dial success & partial-failure zero-leak rollback (REQ-NATWDRP-5)"
      (let-values (((rcap rdid exp) (%make-test-mtls-root)))
        (let-values (((did-a ha) (%make-test-mtls-host rcap rdid exp))
                     ((did-b hb) (%make-test-mtls-host rcap rdid exp)))
          (unwind-protect
            (let* ((daddrs (ensemble-host-listen-data! hb (InetAddress localhost4 0) 2))
                   (chvec  (ensemble-host-connect-data! ha did-b daddrs)))
              (check (vector? chvec) => #t)
              (check (vector-length chvec) => 2)
              (check (peer-channel? (vector-ref chvec 0)) => #t)
              (check (peer-channel? (vector-ref chvec 1)) => #t)
              ;; Now test partial-failure rollback: 1 valid addr + 1 closed loopback port
              (let* ((before-dnets (cdr (assq 'data-networks (ensemble-host-stats ha))))
                     (bad-addr     (InetAddress localhost4 1))
                     (failed?      #f))
                (with-catch
                  (lambda (_e) (set! failed? #t))
                  (lambda ()
                    (ensemble-host-connect-data! ha did-b (list (car daddrs) bad-addr))))
                (let ((after-dnets (cdr (assq 'data-networks (ensemble-host-stats ha)))))
                  (check failed? => #t)
                  (check after-dnets => before-dnets))))
            (begin
              (with-catch void (lambda () (ensemble-host-close! ha)))
              (with-catch void (lambda () (ensemble-host-close! hb))))))))

    (test-case "Zero-thread remote Handle CALM k-of-n quorum & fire-and-forget cancel (REQ-NATWDRP-6)"
      (let-values (((rcap rdid exp) (%make-test-mtls-root)))
        (let-values (((did-a ha) (%make-test-mtls-host rcap rdid exp))
                     ((did-b hb) (%make-test-mtls-host rcap rdid exp)))
          (unwind-protect
            (let* ((addr-b (ensemble-host-listen! hb (InetAddress localhost4 0)))
                   (rdy1   (make-completion 'w1-rdy))
                   (rdy2   (make-completion 'w2-rdy))
                   (cancels (make-atomic-fxbox 0))
                   (mk-worker
                    (lambda (aname rdy)
                      (spawn-actor
                        (lambda ()
                          (actor-local-state)
                          (parameterize ((current-actor-host (ensemble-host-actor-host hb)))
                            (ActorHost-register! (ensemble-host-actor-host hb) aname)
                            (completion-try-post! rdy #t)
                            (let lp ()
                              (<- protocol: proto:/kontinuum-engine
                                  ('stop (void))
                                  (['cancel-tree-race-epoch _rid _ep]
                                   (atomic-fxbox-fetch-add! cancels 1 (memory-order relaxed))
                                   (--> 'cancelled)
                                   (lp))
                                  (['ping v]
                                   (when (equal? aname "w2")
                                     (thread-sleep! 0.08))
                                   (--> `((worker . ,aname) (val . ,v)))
                                   (lp))))))
                        '() (list 'natwdrp-calm-w aname) #f)))
                   (th1 (mk-worker "w1" rdy1))
                   (th2 (mk-worker "w2" rdy2)))
              (completion-wait! rdy1)
              (completion-wait! rdy2)
              (ensemble-host-connect! ha did-b (list addr-b))
              (let* ((w1 (make-cluster-worker "n1" did-b (Handle did-b "w1") "audit" #t
                           (make-atomic-fxbox 1) (make-atomic-fxbox 1)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
                     (w2 (make-cluster-worker "n2" did-b (Handle did-b "w2") "audit" #t
                           (make-atomic-fxbox 1) (make-atomic-fxbox 1)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
                     (cs (make-cluster-state
                           ha (ensemble-host-actor-host ha) #f (make-mutex 'natwdrp-cs)
                           (list w1 w2)
                           (make-atomic-fxbox 1) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
                     (qres (dispatch-calm-quorum! cs 1 #t '((ping 10) (ping 20)) 5.0 #f "race-cancel-check")))
                (check (cdr (assq 'status qres)) => 'quorum-met)
                (check (cdr (assq 'total-n qres)) => 2)
                (check (fx>= (length (cdr (assq 'results qres))) 1) => #t)
                ;; Wait briefly for fire-and-forget connected cancel delivery
                (let lp ((k 0))
                  (when (and (fx< k 60) (fx< (atomic-fxbox-ref cancels (memory-order acquire)) 1))
                    (thread-sleep! 0.005)
                    (lp (fx+ k 1))))
                (check (fx>= (atomic-fxbox-ref cancels (memory-order acquire)) 1) => #t))
              (ActorHost-send! (ensemble-host-actor-host ha)
                (Envelope source: (Handle did-a "__anon")
                          dest: (Handle did-b "w1")
                          message: 'stop
                          protocol: proto:/kontinuum-engine))
              (ActorHost-send! (ensemble-host-actor-host ha)
                (Envelope source: (Handle did-a "__anon")
                          dest: (Handle did-b "w2")
                          message: 'stop
                          protocol: proto:/kontinuum-engine))
              (with-catch void (lambda () (thread-join! th1 2.0)))
              (with-catch void (lambda () (thread-join! th2 2.0))))
            (begin
              (with-catch void (lambda () (ensemble-host-close! ha)))
              (with-catch void (lambda () (ensemble-host-close! hb))))))))

    (test-case "DirectReplyPeer callback fault isolates receiver and increments observable atomic fault counter"
      (reset-direct-reply-callback-fault-count!)
      (let* ((before   (direct-reply-callback-fault-count))
             (tbl      (make-concurrent-table 16 equal? equal?-hash))
             (ok-cnt   (make-atomic-fxbox 0))
             (ok-box   (box #f))
             (bad-cb   (lambda (_target _seq _msg) (error "direct-reply-callback-injected-fault")))
             (bad-dp   (DirectReplyPeer bad-cb 'bad-target %natwdrp-proto 901))
             (good-dp  (DirectReplyPeer %count-direct-reply-cb (cons ok-cnt ok-box) %natwdrp-proto 902))
             (bad-ev   (vector bad-dp "did:peer:b" 901 %natwdrp-proto (Handle "did:peer:b" "srv") (make-atomic-fxbox 0) #f))
             (good-ev  (vector good-dp "did:peer:b" 902 %natwdrp-proto (Handle "did:peer:b" "srv") (make-atomic-fxbox 0) #f))
             (bad-env  (Envelope source: (Handle "did:peer:b" "srv")
                                 dest: (Handle "did:peer:a" "__reply/901")
                                 message: 'boom
                                 protocol: %natwdrp-proto
                                 continue: 901
                                 options: #f))
             (good-env (Envelope source: (Handle "did:peer:b" "srv")
                                 dest: (Handle "did:peer:a" "__reply/902")
                                 message: 'healthy
                                 protocol: %natwdrp-proto
                                 continue: 902
                                 options: #f)))
        (concurrent-table-set! tbl "__reply/901" bad-ev)
        (concurrent-table-set! tbl "__reply/902" good-ev)
        ;; Faulty callback MUST NOT crash caller and MUST increment fault counter by exact +1
        (check (deliver-inbound-reply-entry! tbl "__reply/901" bad-ev bad-env) => #t)
        (check (direct-reply-callback-fault-count) => (fx+ before 1))
        ;; Subsequent healthy delivery remains completely unaffected
        (check (deliver-inbound-reply-entry! tbl "__reply/902" good-ev good-env) => #t)
        (check (atomic-fxbox-ref ok-cnt (memory-order acquire)) => 1)
        (check (unbox ok-box) => 'healthy)
        (check (direct-reply-callback-fault-count) => (fx+ before 1))))

    (test-case "Disconnect reply send fault increments tx fault counter without phantom wakeup inflation"
      (reset-ensemble-peer-tx-fault-count!)
      (let* ((before   (ensemble-peer-tx-fault-count))
             (tbl      (make-concurrent-table 16 equal? equal?-hash))
             (wakeups  (make-atomic-fxbox 0))
             ;; Non-thread target causes `thread-send-fast!` to raise deterministically
             (bad-ev   (vector 'not-a-thread "did:peer:dead" 777 %natwdrp-proto
                               (Handle "did:peer:dead" "srv") (make-atomic-fxbox 0) #f)))
        (concurrent-table-set! tbl "__reply/777" bad-ev)
        (deliver-disconnect-entry! tbl wakeups "did:peer:a" "__reply/777" bad-ev)
        ;; Truthful accounting: wakeup counter stays 0 on send fault; tx fault counter increments +1
        (check (atomic-fxbox-ref wakeups (memory-order acquire)) => 0)
        (check (ensemble-peer-tx-fault-count) => (fx+ before 1))
        ;; Entry was still reclaimed exact-once from reply-waiters table
        (check (concurrent-table-ref tbl "__reply/777" #f) => #f)
        ;; Static TransportDisconnectPolicy. is eagerly materialized for SMP concurrent reads
        (check (compute-adaptive-disconnect-workers 8 8 0) => 4)))))
