;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Node `:std/ensemble/network` Binary Mutual-TLS + Ed25519 DID +
;;; UCAN TCP Loopback E2E Verification (`ensemble-mesh-pd-takeover-test.ss`):
;;;   Exercises the full calibrated six-iron-law distributed actor protocol
;;;   over REAL loopback `127.0.0.1:0` encrypted `:std/ensemble/network` sockets
;;;   and binary `:std/actor/serde` DAG envelopes (zero JSON, zero HTTP, zero
;;;   temp files, zero model weights, zero `thread-sleep!`):
;;;     1. `REQ-ANIP-2/5/6`: Disaggregated `PrefillActor -> DecodeActor` binary
;;;        `Delta-KV` handoff (4/16 partial delta, then 0/16 zero-byte repeat),
;;;        256-bit MoE hot-expert locality, `Audit0ULP` fail-closed & 4D `Stock`.
;;;     2. `REQ-ANIP-4`: Partitioned remote binary `['fact-retract ...]` routing
;;;        over mTLS (unsubscribed peers receive strictly 0 frames).
;;;     3. `REQ-ANIP-3`: Epoch-fenced remote streaming tree-race first-winner
;;;        kill (`<= 1` extra token, 0 leaked slabs) & CALM `2-of-3` early wake.
;;;     4. `REQ-ANIP-6`: Genuine mTLS TCP socket close (`ensemble-host-close!`)
;;;        triggering live EOF `wake-peer-waiters-on-disconnect!`,
;;;        `kont-peer-down`, `TimeoutHomeTakeover` single-winner CAS & failover.

(import :std/test
        :std/actor
        :std/io
        :std/net/address
        :std/string/utf8
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export ensemble-mesh-pd-takeover-test)

(def %pass (string->utf8 "kontinuum-mtls-mesh-e2e-pass"))

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%wait-ms (ms : :fixnum))
  (let ((mu (make-mutex 'mtls-w))
        (cv (make-condition-variable 'mtls-w-cv)))
    (mutex-lock! mu)
    (mutex-unlock! mu cv (/ (exact->inexact ms) 1000.0))))

(def (%mk-hashes (from : :fixnum) (count : :fixnum)) => :list
  (let lp ((i 0) (acc '()))
    (if (fx>= i count) (reverse acc)
      (lp (fx+ i 1) (cons (string-append "mtls-blk-" (number->string (fx+ from i))) acc)))))

(def (%make-node-host root-cap root-did expire)
  (let* ((ks (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

;; Remote binary `proto:/kontinuum-engine` actor bound to a real mTLS `EnsembleActorHost`.
(def (%start-remote-worker! nid ehost fence retract-cnt-b delta-rx-b slabs-b
                            win-step step-ms)
  (let* ((ahost (ensemble-host-actor-host ehost))
         (addr  (ensemble-host-listen! ehost (InetAddress localhost4 0)))
         (ready (make-completion (list 'mtls-ready nid)))
         (th
          (spawn/name (string->symbol (string-append "mtls-" nid))
            (lambda ()
              (parameterize ((current-actor-host ahost))
                (ActorHost-register! ahost "kontinuum-engine")
                (completion-try-post! ready #t)
                (let loop ()
                  (<- protocol: proto:/kontinuum-engine
                      (['pd-prefill req-id hashes desc]
                       (--> `((status . prefilled) (worker . ,nid) (req-id . ,req-id)
                              (blocks . ,(length hashes)) (descriptor . ,desc)))
                       (loop))
                      (['pd-decode req-id desc missing-blocks max-toks]
                       (if (and (equal? nid "d1") (equal? req-id "pd-real-tcp-drop"))
                         ;; Abruptly tear down this node's live mTLS TCP host without replying!
                         (spawn/name (list 'drop nid)
                           (lambda () (with-catch void (lambda () (ensemble-host-close! ehost)))))
                         (begin
                           (fx-counter-add! delta-rx-b (length missing-blocks))
                           (--> `((status . decoded) (worker . ,nid) (req-id . ,req-id)
                                  (received-delta . ,(length missing-blocks))
                                  (max-toks . ,max-toks) (descriptor . ,desc)))
                           (loop))))
                      (['fact-retract roots auto-abort?]
                       (fx-counter-add! retract-cnt-b 1)
                       (--> `((mode . dred) (worker . ,nid) (roots . ,roots)
                              (auto-abort . ,auto-abort?) (affected-count . 1) (immune-count . 0)))
                       (loop))
                      (['tree-repair-race-shard-epoch race-id race-epoch _req-id _prompt
                        max-toks _regex _delim _pmax _brs _mode _mrep]
                       (let ((in-reply @envelope))
                         (spawn/name (list 'mtls-race nid)
                           (lambda ()
                             (parameterize ((current-actor-host ahost))
                               (let ((cbox (race-acquire-fence-box! fence race-id))
                                     (cancelled? #f) (emitted 0) (after-c 0) (won? #f))
                                 (fx-counter-add! slabs-b 2)
                                 (unwind-protect
                                   (let slp ((st 0))
                                     (cond
                                      ((race-box-cancelled-at-epoch? cbox race-epoch)
                                       (set! cancelled? #t))
                                      ((fx>= st max-toks) (void))
                                      (else
                                       (let ((pre? (race-box-cancelled-at-epoch? cbox race-epoch)))
                                         (%wait-ms step-ms)
                                         (set! emitted (fx+ emitted 1))
                                         (when pre? (set! after-c (fx+ after-c 1)))
                                         (if (and (fx>= win-step 0) (fx= st win-step))
                                           (set! won? #t)
                                           (slp (fx+ st 1)))))))
                                   (fx-counter-add! slabs-b -2))
                                 (send-reply!
                                   `((winner-idx . ,(if won? 0 -1))
                                     (cancelled-by-coordinator . ,cancelled?)
                                     (tokens-emitted . ,emitted)
                                     (tokens-after-cancel . ,after-c)
                                     (branches . ,(if won?
                                                    (list `((full-text . ,(string-append "ok:" nid))))
                                                    '())))
                                   in-reply))))))
                       (loop))
                      (['cancel-tree-race-epoch race-id cancel-epoch]
                       (let ((ap? (race-cancel-with-epoch! fence race-id cancel-epoch)))
                         (--> `((status . cancelled) (applied . ,ap?) (epoch . ,cancel-epoch))))
                       (loop))
                      (['calm-probe delay-ms val]
                       (let ((in-reply @envelope))
                         (spawn/name (list 'mtls-calm nid)
                           (lambda ()
                             (parameterize ((current-actor-host ahost))
                               (when (fx> delay-ms 0) (%wait-ms delay-ms))
                               (send-reply! val in-reply)))))
                       (loop))
                      ('stop (--> 'stopped)))))))))
    (completion-wait! ready)
    (values addr th)))

(def (%close-node! ks cap eh)
  (with-catch void (lambda () (ensemble-host-close! eh)))
  (with-catch void (lambda () (CapabilityContext-close cap)))
  (with-catch void (lambda () (Closer-close ks))))

(def ensemble-mesh-pd-takeover-test
  (test-suite "Live mTLS/DID/UCAN Ensemble Actor Mesh E2E (P/D, Topics, Race, Takeover)"
    (test-case "4-node loopback mTLS mesh: Delta-KV P/D, topic suppression, streaming race/CALM & real TCP EOF failover"
      (let* ((root-ks (make-memory-keystore %pass))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire (+ (current-time-seconds) 3600)))
        (let-values (((ks-c cap-c _did-c eh-c) (%make-node-host root-cap root-did expire))
                     ((ks-p cap-p did-p eh-p)  (%make-node-host root-cap root-did expire))
                     ((ks-1 cap-1 did-1 eh-1)  (%make-node-host root-cap root-did expire))
                     ((ks-2 cap-2 did-2 eh-2)  (%make-node-host root-cap root-did expire)))
          (let ((ret-p (make-fx-counter 0)) (ret-1 (make-fx-counter 0)) (ret-2 (make-fx-counter 0))
                (rx-p  (make-fx-counter 0)) (rx-1  (make-fx-counter 0)) (rx-2  (make-fx-counter 0))
                (slabs (make-fx-counter 0))
                (fp (new-race-cancel-fence 16))
                (f1 (new-race-cancel-fence 16))
                (f2 (new-race-cancel-fence 16))
                (router #f))
            (unwind-protect
              (let-values (((addr-p _tp) (%start-remote-worker! "p1" eh-p fp ret-p rx-p slabs -1 6))
                           ((addr-1 _t1) (%start-remote-worker! "d1" eh-1 f1 ret-1 rx-1 slabs  1 2))
                           ((addr-2 _t2) (%start-remote-worker! "d2" eh-2 f2 ret-2 rx-2 slabs -1 6)))
                (let ((ah-c (ensemble-host-actor-host eh-c)))
                  (parameterize ((current-actor-host ah-c))
                    (ensemble-host-connect! eh-c did-p (list addr-p))
                    (ensemble-host-connect! eh-c did-1 (list addr-1))
                    (ensemble-host-connect! eh-c did-2 (list addr-2))
                    (set! router (start-cluster-router! ensemble-host: eh-c))
                    (let ((hp (Handle did-p "kontinuum-engine"))
                          (h1 (Handle did-1 "kontinuum-engine"))
                          (h2 (Handle did-2 "kontinuum-engine"))
                          (src (%mk-hashes 0 16)))
                      (cluster-call router ['register-worker "p1" did-p hp "audit" #t])
                      (cluster-call router ['register-worker "d1" did-1 h1 "fast" #f])
                      (cluster-call router ['register-worker "d2" did-2 h2 "fast" #f])
                      (cluster-call router ['set-worker-role "p1" 'prefill])
                      (cluster-call router ['set-worker-role "d1" 'decode])
                      (cluster-call router ['set-worker-role "d2" 'decode])
                      (for-each (lambda (n) (cluster-call router ['set-worker-credit n 2048 8192 16 256]))
                                '("p1" "d1" "d2"))
                      (cluster-call router ['set-worker-warm-blocks "d1" (%mk-hashes 0 12)])
                      (cluster-call router ['set-worker-warm-blocks "d2" (%mk-hashes 0 2)])
                      (cluster-call router ['publish-expert-bitmap "d1" '(3 7 11 15)])
                      (cluster-call router ['publish-expert-bitmap "d2" '(40 41 42 43)])

                      ;; 1. P/D Delta-KV over live mTLS sockets + zero-byte repeat + Audit0ULP fail-closed.
                      (let* ((r1 (cluster-call router ['pd-handoff "pd-mtls-1" src '(64 512 1 16) '(64 512 1 16)
                                                       16 '(3 7 11 15) 1.0 65536 #f #t 10]))
                             (dk1 (%al r1 'delta-kv)))
                        (check (%al r1 'status) => 'ok)
                        (check (%al r1 'prefill-node) => "p1")
                        (check (%al r1 'decode-node) => "d1")
                        (check (%al r1 'cold-expert-misses) => 0)
                        (check (%al dk1 'missing-count) => 4)
                        (check (%al r1 'all-conserved) => #t)
                        (check (fx-counter-ref rx-1) => 4))
                      (let* ((r2 (cluster-call router ['pd-handoff "pd-mtls-2" src '(64 512 1 16) '(64 512 1 16)
                                                       16 '(3 7 11 15) 1.0 65536 #f #t 10]))
                             (dk2 (%al r2 'delta-kv)))
                        (check (%al r2 'status) => 'ok)
                        (check (%al dk2 'missing-count) => 0)
                        (check (%al dk2 'bytes-to-stream) => 0)
                        (check (fx-counter-ref rx-1) => 4))
                      (let ((ra (cluster-call router ['pd-handoff "pd-audit" src '(64 512 1 16) '(64 512 1 16)
                                                      8 '() 0.5 65536 #t #t 10])))
                        (check (%al ra 'error) => 'audit-0ulp-or-credit-exhausted)
                        (check (%al ra 'all-conserved) => #t))

                      ;; 2. Partitioned remote fact-retraction over mTLS (zero blind broadcast!).
                      (cluster-call router ['topic-subscribe "d1" '("FACT-PRICE") #f])
                      (let ((rr (cluster-call router ['route-fact-retract '("FACT-PRICE") #f])))
                        (check (%al rr 'routed-frames) => 1)
                        (check (%al rr 'suppressed-frames) => 2)
                        (check (%al rr 'target-nodes) => '("d1"))
                        (check (fx-counter-ref ret-1) => 1)
                        (check (fx-counter-ref ret-p) => 0)
                        (check (fx-counter-ref ret-2) => 0))

                      ;; 3. Streaming epoch-fenced tree-race & CALM 2-of-3 quorum over mTLS.
                      (let ((tr (cluster-call router ['distributed-tree-race "mtls-race-1" "p" ".*" #f 4
                                                      '((20 1) (20 1) (20 1)) 0 #f])))
                        (check (%al tr 'winner-node-id) => "d1")
                        (check (%al tr 'winner-json) => "ok:d1")
                        (check (%al tr 'cancel-broadcasts-sent) => 2)
                        (check (fx-counter-ref slabs) => 0))
                      (let ((cm (cluster-call router ['calm-quorum-dispatch 2 #t
                                                      '((calm-probe 2 a) (calm-probe 4 b) (calm-probe 80 c))
                                                      5.0 #f #f]))
                            (cn (cluster-call router ['calm-quorum-dispatch 2 #f
                                                      '((calm-probe 2 a) (calm-probe 4 b) (calm-probe 12 c))
                                                      5.0 #f #f])))
                        (check (%al cm 'status) => 'quorum-met)
                        (check (length (%al cm 'results)) => 2)
                        (check (%al cn 'status) => 'quorum-met)
                        (check (%al cn 'frontier-closed) => #t)
                        (check (length (%al cn 'results)) => 3))

                      ;; 4. REAL mTLS TCP socket disconnect -> EOF wakeup -> TimeoutHomeTakeover -> d2!
                      (let ((rf (cluster-call router ['pd-handoff "pd-real-tcp-drop" src
                                                      '(64 512 1 16) '(64 512 1 16)
                                                      16 '(3 7 11 15) 1.0 65536 #f #t 10]
                                              timeout: 10.0)))
                        (check (%al rf 'status) => 'ok)
                        (check (%al rf 'decode-node) => "d2")
                        (check (%al rf 'recovered-takeover) => #t)
                        (check (%al rf 'failed-over-from) => "d1")
                        (check (%al rf 'all-conserved) => #t)
                        (check (fx-counter-ref rx-2) => 14))

                      ;; Verify genuine encrypted binary wire traffic + real EOF wakeup counters!
                      (let ((est (ensemble-host-stats eh-c))
                            (cst (cluster-call router ['credit-stats])))
                        (check (>= (%al est 'frames-sent 0) 18) => #t)
                        (check (>= (%al est 'frames-recv 0) 17) => #t)
                        (check (> (%al est 'bytes-sent 0) 500) => #t)
                        (check (>= (%al est 'disconnect-wakeups 0) 1) => #t)
                        (check (>= (%al cst 'takeover-runs 0) 1) => #t)
                        (check (%al (%al cst 'credit-ledger) 'all-conserved) => #t))))))
              (begin
                (when router (with-catch void (lambda () (cluster-call router 'stop timeout: 2.0))))
                (%close-node! ks-c cap-c eh-c)
                (%close-node! ks-p cap-p eh-p)
                (%close-node! ks-1 cap-1 eh-1)
                (%close-node! ks-2 cap-2 eh-2)
                (with-catch void (lambda () (CapabilityContext-close root-cap)))
                (with-catch void (lambda () (Closer-close root-ks)))))))))))
