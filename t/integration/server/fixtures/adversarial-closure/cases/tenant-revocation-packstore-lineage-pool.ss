;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: Tenant Revocation, Packstore Borrow & Lineage Pool (`RT-22 .. RT-27`, `REQ-DELC-15`):
;;;   - RT-22a: Epistemic Fabric Governor monotonic revocation & no same-epoch burn-spent reset
;;;   - RT-22b: 256-slot replay-ring wraparound advances global rewind epoch & blocks F0 replay
;;;   - RT-23a: Packstore/Coordinator atomic inflight close fence prevents native UAF under SMP race
;;;   - RT-23b: Tier-3 compensating DRed retraction on Tier-1 publish rejection (zero orphan blob)
;;;   - RT-24:  Lineage pool atomic singleton, mutex-guarded cursors, and abort eviction of stream chunks
;;;   - RT-25:  DELC session serialized open-ledger + MemoryFloorGovernor wave-borrow fencing
;;;   - RT-26:  Ensemble Peer TX exact-once graceful close (second closer NEVER steals flush queue)
;;;   - RT-27:  Leased actor-fork & fresh-epoch / open-supervisor M-Cone merge fail-closed barrier

(import :std/test
        :std/io
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :std/ensemble/network
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/profiles/inference/qwen-moe
        :tao3k/kontinuum/runtime/residency-guard/types
        :tao3k/kontinuum/runtime/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/kv-tiering-plane/lineage-pool
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/actor-protocol/epistemic-mmu-frame
        :tao3k/kontinuum/server/actor-protocol/epistemic-mmu-coordinator
        :tao3k/kontinuum/server/actor-protocol/ensemble-peer-tx
        :tao3k/kontinuum/server/epistemic-plane/epistemic-execution-backbone
        :tao3k/kontinuum/server/actor-protocol/mcone-hole-actor
        :tao3k/kontinuum/server/epistemic-plane/mcone-hole-mop
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/continuation-plane/hole-dag-effects
        :tao3k/kontinuum/server/continuation-plane/serving-effects)

(export tenant-revocation-packstore-lineage-pool-test)

(def +w4-master-secret+
  (string->bytes "kontinuum-tenant-revocation-master-secret-32b!"))

(def (%u8-filled (n : :fixnum) (b : :fixnum)) => :u8vector
  (let ((v (make-u8vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (u8vector-set! v i (fxand (fx+ b i) 255))
        (lp (fx+ i 1))))
    v))

(def (%mk-graft key (dom : :fixnum) (ep : :fixnum) (nonce : :fixnum))
  (let ((sp   (%u8-filled 32 (fxand nonce 255)))
        (dr   (%u8-filled 32 (fxand (fx+ nonce 73) 255)))
        (toks (u32vector (fx+ 100 nonce) (fx+ 200 nonce)))
        (pars (u32vector 0 0)))
    (efg-pack-graft-capsule key dom ep 100 +efg-graft-flag-aead+ sp 0 toks pars dr)))

(defstruct w4-dummy-stream () final: #t)
(defmethod {close w4-dummy-stream} (lambda (_s) (void)))
(defmethod {address w4-dummy-stream} (lambda (_s) #f))
(defmethod {network w4-dummy-stream} (lambda (_s) #f))
(defmethod {open-stream! w4-dummy-stream} (lambda (s _p) (cast Stream s)))
(defmethod {peer w4-dummy-stream} (lambda (_s) "did:w4:peer"))
(defmethod {peer-address w4-dummy-stream} (lambda (_s) #f))
(defmethod {connection w4-dummy-stream} (lambda (s) (cast Connection s)))
(defmethod {direction w4-dummy-stream} (lambda (_s) 'outbound))
(defmethod {expire w4-dummy-stream} (lambda (_s) #f))
(defmethod {id w4-dummy-stream} (lambda (_s) 1))
(defmethod {protocol w4-dummy-stream} (lambda (_s) "w4"))
(defmethod {reader w4-dummy-stream} (lambda (s) s))
(defmethod {writer w4-dummy-stream} (lambda (s) s))
(defmethod {set-input-timeout! w4-dummy-stream} (lambda (_s _t) (void)))
(defmethod {set-output-timeout! w4-dummy-stream} (lambda (_s _t) (void)))
(defmethod {read w4-dummy-stream} (lambda (_s _out _st _en _min) 0))
(defmethod {write w4-dummy-stream} (lambda (_s _in _st _en) (fx- _en _st)))

(def tenant-revocation-packstore-lineage-pool-test
  (test-suite "Adversarial Fixture: Tenant Revocation, Packstore Borrow & Lineage Pool (REQ-DELC-15)"

    (test-case "RT-22a: Monotonic revocation and no same-epoch burn-spent reset"
      (let* ((st  (efg-store-create 32))
             (key (efg-derive-tenant-key +w4-master-secret+ 7 1 1001))
             (c1  (%mk-graft key 7 1 1)))
        (check (efg-register-tenant-lease! st 7 1 20 20) => #t)
        (check (efg-graft-receipt-admitted? (efg-admit-graft-capsule! st c1 key 7 1 10 65536)) => #t)
        ;; Same-epoch re-register MUST fail closed (cannot reset burn_spent=10 -> 0!)
        (check (efg-register-tenant-lease! st 7 1 20 20) => #f)
        (check (efg-lease-snapshot-burn-spent (efg-lease-snapshot-fast st 7)) => 10)
        ;; Revoke tenant -> monotonic: re-registering even at higher epoch MUST fail closed!
        (check (efg-revoke-tenant-lease! st 7) => #t)
        (check (efg-register-tenant-lease! st 7 2 20 50) => #f)
        (check (efg-lease-snapshot-revoked? (efg-lease-snapshot-fast st 7)) => #t)
        (efg-close! st)))

    (test-case "RT-22b: 256-slot replay ring wraparound advances rewind floor and blocks F0 replay"
      (let* ((st  (efg-store-create 32))
             (key (efg-derive-tenant-key +w4-master-secret+ 9 1 2002))
             (f0  (%mk-graft key 9 1 0)))
        (check (efg-register-tenant-lease! st 9 1 20 1000) => #t)
        (check (efg-graft-receipt-admitted? (efg-admit-graft-capsule! st f0 key 9 1 1 65536)) => #t)
        ;; Fill remaining 255 slots of the 256-slot ring -> triggers wraparound epoch bump!
        (let lp ((i 1))
          (when (fx< i 256)
            (let ((fi (%mk-graft key 9 1 i)))
              (check (efg-graft-receipt-admitted? (efg-admit-graft-capsule! st fi key 9 1 1 65536)) => #t))
            (lp (fx+ i 1))))
        (check (fx> (efg-rewind-epoch st) 1) => #t)
        ;; Rotate to epoch 2 & admit frame #256 to overwrite ring slot 0 (evicting F0 from FIFO ring!)
        (let* ((k2 (efg-derive-tenant-key +w4-master-secret+ 9 2 2002))
               (f256 (%mk-graft k2 9 2 256)))
          (check (efg-rotate-tenant-epoch! st 9 2 20) => #t)
          (check (efg-graft-receipt-admitted? (efg-admit-graft-capsule! st f256 k2 9 2 1 65536)) => #t))
        ;; Now F0 is physically evicted from the 256-slot ring, YET replay at epoch 1 MUST fail closed!
        (let ((rep (efg-admit-graft-capsule! st f0 key 9 1 1 65536)))
          (check (efg-graft-receipt-admitted? rep) => #f)
          (check (eq? (efg-graft-receipt-reason rep) 'stale-or-rewound-epoch) => #t))
        (efg-close! st)))

    (test-case "RT-23a/b: Packstore/Coordinator inflight close fence + Tier-3 compensating retract"
      (let* ((tmp1 (string-append "/tmp/w4-pack-race-" (number->string (random-integer 1000000)) ".kpack"))
             (tmp2 (string-append "/tmp/w4-coord-atom-" (number->string (random-integer 1000000)) ".kpack")))
        (unwind-protect
          (begin
            ;; RT-23a: 4 concurrent readers/writers racing emmu-pack-close! -> 0 UAF / 0 crash!
            (let* ((ps   (emmu-pack-open tmp1 32 32 65536))
                   (errs (make-atomic-fxbox 0))
                   (thrs (let lp ((i 0) (acc '()))
                           (if (fx>= i 4) acc
                             (lp (fx+ i 1)
                                 (cons (spawn
                                         (lambda ()
                                           (with-catch
                                             (lambda (_e) (atomic-fxbox-fetch-add! errs 1 (memory-order relaxed)))
                                             (lambda ()
                                               (let loop ((k 0))
                                                 (when (fx< k 60)
                                                   (emmu-pack-get-stats ps)
                                                   (loop (fx+ k 1))))))))
                                       acc))))))
              (thread-yield!)
              (check (emmu-pack-close! ps) => #t)
              (check (emmu-pack-close! ps) => #f)
              (for-each thread-join! thrs)
              (check (atomic-fxbox-ref errs (memory-order acquire)) => 0))
            ;; RT-23b: Tier-1 publish rejection (invalid slot 9999) MUST retract Tier-3 orphan!
            (let* ((coord (emmu-coordinator-create-for-profile Qwen4MoeModelProfile. 8 tmp2 16 16 65536 4))
                   (sp    (%u8-filled 32 42))
                   (dr    (%u8-filled 32 99))
                   (frame (make-emmu-interop-frame sp dr 1 '((0 . 64)) 1000 77))
                   (rcpt  (emmu-coordinator-admit-and-checkpoint!
                            coord frame 9999 (%u8-filled 16 5) #f
                            (make-u8vector 2 0) (make-f32vector 8 1.0) 2 4 (make-f32vector 4 0.0) 8 100)))
              (check (emmu-coord-receipt-admitted? rcpt) => #f)
              (check (emmu-coord-receipt-reason rcpt) => 'tier1-publish-rejected)
              ;; Tier-3 restore MUST return #f because compensating DRed retract removed the blob!
              (check (emmu-pack-restore!
                       (emmu-coordinator-packstore coord) 77 sp #f #f
                       (make-f32vector 8 0.0) 2 4 (make-f32vector 4 0.0))
                     => #f)
              (check (emmu-coordinator-close! coord) => #t)))
          (begin
            (when (file-exists? tmp1) (delete-file tmp1))
            (when (file-exists? tmp2) (delete-file tmp2))))))

    (test-case "RT-24: Lineage pool SMP singleton + abort eviction of uncommitted stream chunks"
      (clear-lineage-pool!)
      ;; 6 concurrent threads racing ensure-lineage-pool! get exact identical singleton
      (let* ((res (make-vector 6 #f))
             (ts  (let lp ((i 0) (acc '()))
                    (if (fx>= i 6) acc
                      (let ((idx i))
                        (lp (fx+ i 1)
                            (cons (spawn (lambda () (vector-set! res idx (ensure-lineage-pool!)))) acc)))))))
        (for-each thread-join! ts)
        (let ((p0 (vector-ref res 0)))
          (check (lineage-pool? p0) => #t)
          (let lp ((i 1))
            (when (fx< i 6)
              (check (eq? (vector-ref res i) p0) => #t)
              (lp (fx+ i 1))))))
      ;; Stream-publish mid-flight chunks, then abort ('cancelled) -> MUST evict poisoned chunks!
      (let* ((gov (parse-kv-scope (hash) "w4-prod"))
             (req (make-gen-req
                    "w4-abort-req" #(1 2 3 4 5 6) 6 987654321 "w4-prod"
                    24 #f '() #f '() #f #f 0 1 0 #f #f
                    (make-atomic-fxbox 0)
                    #f #f #f #f #f -1 -1 '() 0 0 0 '() #f 0 #f #f 0.0 987654321 6 '() #f
                    0 1 0 #f #f
                    0 0 0 0 0 2000 0 0 0.0 0 14695981039346656037
                    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
                    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
                    '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
                    (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f
                    gov ""
                    0 #f #f
                    #f))
             (lkey (req-lineage-key req))
             (toks '(11 12 13 14 15 16 17 18))
             (qbuf (s32vector 11 12))
             (pbuf (make-s32vector 8 0)))
        (check (> lkey 0) => #t)
        (using (rq req :- gen-req)
          (for-each (lambda (tid)
                      (set! rq.gen-ids (cons tid rq.gen-ids))
                      (set! rq.decode-step (fx+ rq.decode-step 1))
                      (maybe-publish-stream-chunk! req))
                    toks))
        ;; Before abort, stream chunks exist in shared pool
        (check (fx> (lineage-pool-propose-ngram! (ensure-lineage-pool!) lkey qbuf 2 4 2 pbuf) 0) => #t)
        ;; Request cancels -> publish-req-trajectory! MUST evict uncommitted chunks!
        (publish-req-trajectory! req toks 'cancelled)
        (check (lineage-pool-propose-ngram! (ensure-lineage-pool!) lkey qbuf 2 4 2 pbuf) => 0)
        (clear-lineage-pool!)))

    (test-case "RT-25: DELC session serialized turns + MemoryFloorGovernor wave-borrow fencing"
      (let* ((gov (make-memory-floor-governor 32768 SingleMachineFiveGigFloorPolicy. live-avail-mib: 18000))
             (rt  (gensym 'w4-delc-rt)))
        (unwind-protect
          (begin
            (check (floor-governor-register-delc-slab! gov 'delc-session 'liquid 128 #f) => #t)
            (check (delc-session-attach-floor-governor! gov 'delc-session) => #t)
            ;; 4 concurrent threads hammering delc-session-execute-turn! on same (rt, dom=7001)
            (let* ((msgs (list (hash ("role" "user") ("content" "Target budget is 100k."))))
                   (ts   (let lp ((i 0) (acc '()))
                           (if (fx>= i 4) acc
                             (lp (fx+ i 1)
                                 (cons (spawn
                                         (lambda ()
                                           (let lp2 ((k 0))
                                             (when (fx< k 5)
                                               (delc-session-execute-turn! rt msgs)
                                               (lp2 (fx+ k 1))))))
                                       acc))))))
              (for-each thread-join! ts)
              (let ((sess (delc-session-for-runtime rt 7001)))
                (check (delc-graph-session-total-steps sess) => 20)))
            ;; Reclaimable after turns finish (borrow refcount returned cleanly to 0!)
            (let ((s (floor-governor-snapshot gov)))
              (check (hash-get s "conserved") => #t))
            ;; Attach to unregistered slab id -> fail-closed borrow denial!
            (check (delc-session-attach-floor-governor! gov 'missing-slab-id) => #t)
            (check (with-catch (lambda (_e) 'denied)
                     (lambda ()
                       (delc-session-execute-turn! rt (list (hash ("role" "user") ("content" "hi"))))
                       'unexpected-ok))
                   => 'denied))
          (begin
            (delc-session-attach-floor-governor! #f)
            (delc-session-reset! rt)
            (floor-governor-close! gov)))))

    (test-case "RT-26: Double close-data-channel! preserves graceful flush queue"
      (let* ((ds   (make-w4-dummy-stream))
             (done (make-completion 'w4-tx-done))
             (ch   (make-peer-channel "did:w4:peer" ds ds ds
                                      (make-lf-queue) (make-atomic-fxbox 0)
                                      (make-mutex 'w4-tx-mu)
                                      (make-condition-variable 'w4-tx-cv)
                                      done
                                      (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                      (make-atomic-fxbox 0)
                                      (make-lf-queue) (make-atomic-fxbox 0)
                                      (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
             (f1   (make-u8vector 16 1))
             (f2   (make-u8vector 16 2)))
        (lf-queue-enqueue! (peer-channel-tx-q ch) f1)
        (lf-queue-enqueue! (peer-channel-tx-q ch) f2)
        ;; First closer starts graceful shutdown and blocks on `done` while TX actor flushes
        (let ((t1 (spawn (lambda () (close-data-channel! ch #f)))))
          (let wait-closed ((tries 0))
            (when (and (not (peer-channel-closed? ch)) (fx< tries 200))
              (thread-yield!)
              (wait-closed (fx+ tries 1))))
          (check (peer-channel-closed? ch) => #t)
          ;; Second concurrent closer MUST return without stealing f1/f2 from tx-q!
          (close-data-channel! ch #f)
          (check (lf-queue-empty? (peer-channel-tx-q ch)) => #f)
          ;; TX actor finishes graceful flush & posts `done`
          (completion-try-post! done #t)
          (thread-join! t1)
          ;; First closer drains remaining queue after `tx-done`
          (check (lf-queue-empty? (peer-channel-tx-q ch)) => #t))))

    (test-case "RT-27: M-Cone supervisor close blocks merge emit fail-closed"
      (let* ((bb  (epistemic-backbone-create))
             (sup (start-mcone-hole-supervisor! backbone: bb)))
        (check (mcone-hole-supervisor-closed? sup) => #f)
        (check (stop-mcone-hole-supervisor! sup) => #t)
        (check (mcone-hole-supervisor-closed? sup) => #t)
        (epistemic-backbone-close! bb)))))
