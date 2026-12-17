;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: Graceful Drain, Quorum 2PC, Rollback & Epistemic Guards
;;; (`REQ-DELC-20`, `RT-40..RT-45`).

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/policy)

(export graceful-drain-quorum-rollback-epistemic-guard-test)

(def (%mk-tmp-dir tag)
  (let ((dir (string-append "/tmp/kont-fx-drain-" tag "-" (number->string (##os-getpid)))))
    (when (file-exists? dir)
      (for-each (lambda (f)
                  (with-catch (lambda (_) (void))
                    (lambda () (delete-file (string-append dir "/" f)))))
                (with-catch (lambda (_) '()) (lambda () (directory-files dir)))))
    (dsc-ensure-dir! dir)
    dir))

(def (%rm-tmp-dir dir)
  (when (file-exists? dir)
    (for-each (lambda (f)
                (with-catch (lambda (_) (void))
                  (lambda () (delete-file (string-append dir "/" f)))))
              (with-catch (lambda (_) '()) (lambda () (directory-files dir))))
    (with-catch (lambda (_) (void)) (lambda () (delete-directory dir)))))

(def graceful-drain-quorum-rollback-epistemic-guard-test
  (test-suite "Adversarial Fixture: Graceful Drain, Quorum 2PC, Rollback & Epistemic Guards (REQ-DELC-20)"

    (test-case "RT-40: Staged standby takeover preserves live bank/store on forged/contended ticket & verifies sessions Merkle root"
      (let ((dir (%mk-tmp-dir "rt40")))
        (unwind-protect
          (begin
            (reset-emmu-resumable-silicon-serving! bank: (make-dual-silicon-bank max-slots: 4))
            (reset-emmu-durable-checkpoint-serving! store-dir: dir)
            (reset-emmu-graceful-drain-serving!)
            (let-values (((acq-ok? _ac _c) (acquire-emmu-graceful-drain-serving! dir)))
              (check acq-ok? => #t))
            (let ((live-bank  (current-emmu-resumable-silicon-bank))
                  (live-store (current-emmu-durable-checkpoint-store))
                  (live-coord (current-emmu-graceful-drain-coordinator)))
              ;; 1. Forged handoff ticket with standby_takeover: true MUST fail 422
              ;;    and MUST NOT wipe live bank, live store, or live coordinator!
              (let* ((bad-ticket
                      (GracefulHandoffTicket
                        1234 'sealed 1 2 1 0 0 0 0
                        (graceful-drain-directory-digest dir) 99999
                        "0000000000000000000000000000000000000000000000000000000000000000"))
                     (body (tl-to-json
                             (hash ("handoff_ticket" (handoff-ticket->hash bad-ticket))
                                   ("standby_takeover" #t)
                                   ("max_slots" 2)))))
                (let-values (((code _ct _resp)
                              (dispatch-emmu-graceful-drain-route
                                "POST" "/v1/emmu/sessions/durable-stream/drain/handoff" body)))
                  (check code => 422)
                  (check (eq? (current-emmu-resumable-silicon-bank) live-bank) => #t)
                  (check (eq? (current-emmu-durable-checkpoint-store) live-store) => #t)
                  (check (eq? (current-emmu-graceful-drain-coordinator) live-coord) => #t)))
              ;; 2. Validly sealed ticket targeting an active (still-locked) dir -> 409 contended,
              ;;    live bank/store/coord STILL untouched!
              (let* ((raw-t (GracefulHandoffTicket
                              1234 'sealed 1 2 0 0 0 0 0
                              (graceful-drain-directory-digest dir) 12345 ""))
                     (seal  (graceful-drain-seal-ticket raw-t))
                     (good-t (GracefulHandoffTicket
                               1234 'sealed 1 2 0 0 0 0 0
                               (graceful-drain-directory-digest dir) 12345 seal))
                     (body (tl-to-json
                             (hash ("handoff_ticket" (handoff-ticket->hash good-t))
                                   ("standby_takeover" #t)
                                   ("max_slots" 2)))))
                (let-values (((code _ct _resp)
                              (dispatch-emmu-graceful-drain-route
                                "POST" "/v1/emmu/sessions/durable-stream/drain/handoff" body)))
                  (check code => 409)
                  (check (eq? (current-emmu-resumable-silicon-bank) live-bank) => #t)
                  (check (eq? (current-emmu-durable-checkpoint-store) live-store) => #t)
                  (check (eq? (current-emmu-graceful-drain-coordinator) live-coord) => #t)))
              ;; 3. Merkle root & quarantine mismatch fail closed in pure verifier (RT-40b)
              (let* ((ddig (graceful-drain-directory-digest dir))
                     (raw-m (GracefulHandoffTicket 1 'sealed 1 2 1 1 0 0 0 ddig 777777 ""))
                     (t-m   (GracefulHandoffTicket 1 'sealed 1 2 1 1 0 0 0 ddig 777777
                                                    (graceful-drain-seal-ticket raw-m))))
                (let-values (((ok1 st1 c1)
                              (graceful-drain-verify-ticket-pure
                                t-m #t 2 ddig 1 actual-merkle-root: 888888 actual-quarantined-count: 1)))
                  (check ok1 => #f)
                  (check st1 => 'merkle-mismatch)
                  (check c1 => 409))
                (let-values (((ok2 st2 c2)
                              (graceful-drain-verify-ticket-pure
                                t-m #t 2 ddig 1 actual-merkle-root: 777777 actual-quarantined-count: 0)))
                  (check ok2 => #f)
                  (check st2 => 'quarantine-mismatch)
                  (check c2 => 409))
                (let-values (((ok3 st3 c3)
                              (graceful-drain-verify-ticket-pure
                                t-m #t 2 ddig 1 actual-merkle-root: 777777 actual-quarantined-count: 1)))
                  (check ok3 => #t)
                  (check st3 => 'ok)
                  (check c3 => 200)))
              ;; 4. Legitimate drain/begin -> standby_takeover handoff succeeds atomically!
              (let-values (((bcode _bct bresp)
                            (dispatch-emmu-graceful-drain-route
                              "POST" "/v1/emmu/sessions/durable-stream/drain/begin" "{}")))
                (check bcode => 200)
                (let* ((bj (tl-parse-json bresp))
                       (ht (hash-get bj "handoff_ticket"))
                       (hbody (tl-to-json (hash ("handoff_ticket" ht)
                                                ("standby_takeover" #t)
                                                ("max_slots" 3)))))
                  (let-values (((hcode _hct hresp)
                                (dispatch-emmu-graceful-drain-route
                                  "POST" "/v1/emmu/sessions/durable-stream/drain/handoff" hbody)))
                    (check hcode => 200)
                    (let ((hj (tl-parse-json hresp)))
                      (check (hash-get hj "handoff_status") => "ok")
                      (check (hash-get hj "lock_held") => #t)))))))
          (begin
            (reset-emmu-graceful-drain-serving!)
            (%rm-tmp-dir dir)))))

    (test-case "RT-41: Cross-tenant lease & tx_id hijack blocked + quiescent cluster-quorum-close!"
      (let ((coord (make-cluster-quorum-failover-coordinator "node-a" cluster-size: 3)))
        ;; Tenant 101 acquires lease on sess-shared at term 1
        (let-values (((ok1 c1 _s1 _r1 _rec1 _q1)
                      (cluster-quorum-acquire-lease!
                        coord "sess-shared" 101 "node-b" 2 1 now-ms: 1000)))
          (check ok1 => #t)
          (check c1 => 200))
        ;; Tenant 202 attempts to steal sess-shared at higher term 5 -> 403 tenant-mismatch!
        (let-values (((ok2 c2 s2 r2 _rec2 _q2)
                      (cluster-quorum-acquire-lease!
                        coord "sess-shared" 202 "node-c" 3 5 now-ms: 1005)))
          (check ok2 => #f)
          (check c2 => 403)
          (check s2 => 'forbidden)
          (check r2 => 'tenant-mismatch))
        (let ((active (cluster-quorum-active-lease coord "sess-shared")))
          (check (QuorumLeaseRecord-tenant-domain active) => 101)
          (check (QuorumLeaseRecord-owner-node-id active) => "node-b"))
        ;; Tenant 101 prepares & commits tx-shared
        (let* ((ps1 (cluster-quorum-compute-tx-seal 101 "sess-shared" "node-a" "node-b" 1 111 222 'prepare))
               (cs1 (cluster-quorum-compute-tx-seal 101 "sess-shared" "node-a" "node-b" 1 111 222 'commit)))
          (let-values (((pok pc _pp _pi _pr _prec)
                        (cluster-quorum-step-tx! coord "tx-shared" "sess-shared" 101 "node-a" "node-b"
                                                 'prepare 1 111 222 ps1 now-ms: 1010))
                       ((cok cc _cp _ci _cr _crec)
                        (cluster-quorum-step-tx! coord "tx-shared" "sess-shared" 101 "node-a" "node-b"
                                                 'commit 1 111 222 cs1 now-ms: 1011)))
            (check pok => #t)
            (check pc => 200)
            (check cok => #t)
            (check cc => 200)))
        ;; Tenant 202 attempts commit-replay hijack on tx-shared with same dhi/dlo -> 403 tx-identity-mismatch!
        (let ((cs2 (cluster-quorum-compute-tx-seal 202 "sess-evil" "node-x" "node-y" 1 111 222 'commit)))
          (let-values (((hok hc hp _hi hr _hrec)
                        (cluster-quorum-step-tx! coord "tx-shared" "sess-evil" 202 "node-x" "node-y"
                                                 'commit 1 111 222 cs2 now-ms: 1012)))
            (check hok => #f)
            (check hc => 403)
            (check hp => 'committed)
            (check hr => 'tx-identity-mismatch)))
        ;; Original committed tx record stays 100% owned by Tenant 101!
        (let ((txr (cluster-quorum-tx-record coord "tx-shared")))
          (check (HandoffTxRecord-tenant-domain txr) => 101)
          (check (HandoffTxRecord-session-id txr) => "sess-shared"))
        ;; Exact-once quiescent close fence blocks all post-close transitions
        (check (cluster-quorum-close! coord) => #t)
        (check (cluster-quorum-close! coord) => #f)
        (check (cluster-quorum-closed? coord) => #t)
        (let-values (((lok lc _ls lr _lrec _lq)
                      (cluster-quorum-acquire-lease! coord "sess-new" 101 "node-b" 2 1 now-ms: 1020)))
          (check lok => #f)
          (check lc => 503)
          (check lr => 'coordinator-closed))))

    (test-case "RT-43: Probationary distiller k=1 dedup, zero-cone conservative purge, close fence & 8-thread fan-out stress"
      (let* ((d (probationary-distiller-create 64 1 2))
             (pe0 (probationary-distiller-purge-epoch d)))
        ;; First k=1 observation promotes once
        (let-values (((v1 c1) (probationary-distiller-observe! d 10 20 8 "OK_1" pe0)))
          (check v1 => 'promote)
          (check c1 => 1))
        ;; Repeated identical k=1 observations return 'already-promoted (zero duplicate promotions!)
        (let-values (((v2 c2) (probationary-distiller-observe! d 10 20 8 "OK_1" pe0)))
          (check v2 => 'already-promoted)
          (check c2 => 1))
        (let-values (((v3 c3) (probationary-distiller-observe! d 10 20 8 "OK_1" pe0)))
          (check v3 => 'already-promoted)
          (check c3 => 1))
        (check (cdr (assq 'promotions (probationary-distiller-telemetry d))) => 1)
        ;; Unscoped cone-mask == 0 entry MUST be purged by any non-zero dirty cone!
        (let-values (((v0 _c0) (probationary-distiller-observe! d 99 88 0 "WILD" pe0)))
          (check v0 => 'promote))
        (check (fx>= (probationary-distiller-purge-cone! d 1) 1) => #t)
        ;; Negative expected-purge-epoch rejected fail-closed
        (let-values (((vn cn) (probationary-distiller-observe! d 77 66 2 "NEG" -1)))
          (check vn => 'stale-epoch-rejected)
          (check cn => 0))
        ;; Concurrent 8-thread observe + purge + exact-once close
        (let* ((d2 (probationary-distiller-create 128 2 4))
               (threads
                (map (lambda (tid)
                       (spawn
                         (lambda ()
                           (let lp ((i 0))
                             (when (fx< i 40)
                               (probationary-distiller-observe! d2 (fx+ 100 tid) 1 4 "FANOUT_ANS")
                               (when (fx= (fxmodulo i 10) 0)
                                 (probationary-distiller-purge-cone! d2 4))
                               (lp (fx+ i 1)))))))
                     '(0 1 2 3 4 5 6 7))))
          (for-each thread-join! threads)
          (check (probationary-distiller-close! d2) => #t)
          (check (probationary-distiller-close! d2) => #f)
          (check (probationary-distiller-closed? d2) => #t)
          (check (probationary-distiller-note-promotion-and-check-seal! d2) => #f)
          (let-values (((vc cc) (probationary-distiller-observe! d2 1 1 4 "POST_CLOSE")))
            (check vc => 'closed)
            (check cc => 0)))))

    (test-case "RT-44: M-Cone 32-hole overflow, malformed template fail-closed & sound refinement verifier"
      ;; 1. 35 holes -> holes >= 32 receive wbit = 0 -> non-interfering? MUST be #f (no modulo aliasing!)
      (let* ((tpl35 (let lp ((i 0) (acc ""))
                      (if (fx>= i 35)
                        acc
                        (lp (fx+ i 1)
                            (string-append acc "{{HOLE:h" (number->string i) ":identifier}} ")))))
             (dag35 (parse-template-into-hole-dag tpl35 'coding-edit 1 16)))
        (check (vector-length (mcone-hole-dag-holes dag35)) => 35)
        (check (mcone-hole-dag-non-interfering? dag35) => #f))
      ;; 2. Malformed unterminated {{HOLE: MUST fail closed (non-interfering? = #f) & preserve union-write-cone
      (let ((bad-dag (parse-template-into-hole-dag
                       "a {{HOLE:ok1:identifier}} b {{HOLE:unterminated" 'coding-edit 1 16)))
        (check (mcone-hole-dag-non-interfering? bad-dag) => #f)
        (check (fx> (mcone-hole-dag-union-write-cone bad-dag) 0) => #t))
      ;; 3. Sound verify-mcone-refinement-trace rejects non-interfering wave, stale epoch, & over-claimed resume!
      (let-values (((ok1 _s1 r1)
                    (verify-mcone-refinement-trace
                      (list (make-mcone-trace-event 'start-turn 2 1 #f)
                            (make-mcone-trace-event 'park-hole 0 1 #t)
                            (make-mcone-trace-event 'fire-coalesced-wave 1 1 #t)
                            (make-mcone-trace-event 'merge-close 0 0 #t)))))
        (check ok1 => #f)
        (check r1 => 'non-interfering-wave))
      (let-values (((ok2 _s2 r2)
                    (verify-mcone-refinement-trace
                      (list (make-mcone-trace-event 'start-turn 2 1 #t)
                            (make-mcone-trace-event 'park-hole 0 1 #t)
                            (make-mcone-trace-event 'dred-invalidate 0 2 #t)
                            ;; Runtime illegally claims 1 resumed hole when 0 clean parked holes remain!
                            (make-mcone-trace-event 'fire-coalesced-wave 1 2 #t)
                            (make-mcone-trace-event 'merge-close 0 0 #t)))))
        (check ok2 => #f)
        (check r2 => 'stale-resume))
      (let-values (((ok3 _s3 r3)
                    (verify-mcone-refinement-trace
                      (list (make-mcone-trace-event 'start-turn 2 1 #t)
                            (make-mcone-trace-event 'park-hole 0 1 #t)
                            (make-mcone-trace-event 'park-hole 1 1 #t)
                            (make-mcone-trace-event 'fire-coalesced-wave 2 1 #t)
                            (make-mcone-trace-event 'resolve-det 0 4 #t)
                            (make-mcone-trace-event 'resolve-det 1 4 #t)
                            (make-mcone-trace-event 'merge-close 0 0 #t)))))
        (check ok3 => #t)
        (check r3 => 'ok)))

    (test-case "RT-45: VSync quiescent close fence & lock-free online-cut-policy metrics under 8-thread fan-out"
      (let* ((g (vsync-pre-wave-guard-create))
             (closed-hits (make-atomic-fxbox 0))
             (threads
              (map (lambda (tid)
                     (spawn
                       (lambda ()
                         (let lp ((i 0))
                           (when (fx< i 30)
                             (if (fx= (fxmodulo (fx+ tid i) 5) 0)
                               (vsync-pre-wave-begin-frame! g 1 0)
                               (vsync-pre-wave-admit! g 1000 1000 #t))
                             (online-solver-metrics)
                             (online-solver-health-plan)
                             (lp (fx+ i 1)))))))
                   '(0 1 2 3 4 5 6 7))))
        (let ((close-t (spawn (lambda ()
                                (when (vsync-pre-wave-close! g)
                                  (atomic-fxbox-fetch-add! closed-hits 1 (memory-order release)))))))
          (for-each thread-join! threads)
          (thread-join! close-t))
        (check (atomic-fxbox-ref closed-hits (memory-order acquire)) => 1)
        (check (vsync-pre-wave-close! g) => #f)
        (check (vsync-pre-wave-closed? g) => #t)
        (let-values (((ok? gr _yld no-alloc?) (vsync-pre-wave-admit! g 1000 1000 #t)))
          (check ok? => #f)
          (check gr => 0)
          (check no-alloc? => #t))
        (let ((tel (vsync-pre-wave-telemetry g)))
          (check (cdr (assq 'closed? tel)) => #t)
          (check (cdr (assq 'no-allocate-slc? tel)) => #t))))))
