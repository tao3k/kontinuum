;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/residency/features/ensemble-peer-rx
;;; Feature:   ActorTransportWireDirectReplyProtocol
;;;
;;; Symmetric Native `:std/actor` Per-Peer RX Lane Actor, Remote Wire
;;; `DirectReplyPeer` Dispatch, and Hardware-Adaptive Disconnect-Pool Policy
;;; (`runtime/residency/features/ensemble-peer-rx/rx.ss`).
;;;
;;; Mirrors `runtime/residency/features/ensemble-peer-tx/tx.ss`:
;;;   - Spawns per-channel RX actors (`kont-wire-rx` / `kont-kv-rx`) via native
;;;     `(spawn-actor thunk '() name #f)` + eager `(actor-local-state)`.
;;;   - Dispatches inbound wire envelopes to local actors, `LocalActor` reply
;;;     waiters, AND remote wire `DirectReplyPeer` waiters with exact-once
;;;     atomic `claimed` (`0 -> 1`, acquire-release) + seqno/protocol validation.
;;;   - Provides POO `TransportDisconnectPolicy.` deriving disconnect-hook
;;;     pool worker cardinality from live hardware telemetry (`probe-adaptive-actor-hardware`),
;;;     bounded by `(##current-vm-processor-count)` and antitone in memory pressure.
;;;   - Strictly 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO raw `spawn/name`,
;;;     ZERO condition variables, ZERO raw mutexes.

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/serde
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/nursery
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 Stream Network
                 host-ensemble-stream-close!
                 host-ensemble-network-close!
                 host-ensemble-network-connect!
                 host-ensemble-connection-open-stream!)
        (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-tx/tx
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability Address))

(export TransportDisconnectPolicy.
        compute-adaptive-disconnect-workers
        resolve-adaptive-disconnect-workers
        remove-eq-item
        direct-reply-callback-fault-count
        reset-direct-reply-callback-fault-count!
        ensemble-peer-rx-teardown-fault-count
        reset-ensemble-peer-rx-teardown-fault-count!
        deliver-inbound-reply-entry!
        dispatch-inbound-envelope-tables!
        dispatch-inbound-fast-rpc-tables!
        call-fast-rpc-on-tables!
        send-raw-slab-on-tables!
        dial-parallel-data-lanes-nursery!
        spawn-channel-rx-actor!)

;; ============================================================================
;; 1. POO Hardware-Adaptive Disconnect-Hook Pool Policy 
;; ============================================================================
;; Matches Lean 4 `adaptiveDisconnectWorkers` (`ActorTransportWireDirectReplyProtocolSafety.lean`).

(.def (TransportDisconnectPolicy. @ ActorDispatchPolicy.)
  normal-max-workers: 4
  warn-max-workers:   2
  critical-workers:   1)
(force-object TransportDisconnectPolicy.)

(def %ensemble-peer-rx-teardown-faults (make-atomic-fxbox 0))

(def (ensemble-peer-rx-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %ensemble-peer-rx-teardown-faults (memory-order acquire)))

(def (reset-ensemble-peer-rx-teardown-fault-count!) => :void
  (atomic-fxbox-set! %ensemble-peer-rx-teardown-faults 0 (memory-order release))
  (void))

(def (%ensemble-rx-teardown-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %ensemble-peer-rx-teardown-faults 1 (memory-order acquire-release))
      (display (string-append "[ensemble-peer-rx] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

(def (compute-adaptive-disconnect-workers (total-cores : :fixnum)
                                          (vm-procs : :fixnum)
                                          (pressure-level : :fixnum)
                                          policy: (pol : :t := TransportDisconnectPolicy.))
  => :fixnum
  (let* ((eff-cores (fxmax 1 (fxmin (fxmax 1 total-cores) (fxmax 1 vm-procs))))
         (crit-w    (fxmax 1 (:- (.@ pol critical-workers) :fixnum)))
         (warn-cap  (fxmax 1 (:- (.@ pol warn-max-workers) :fixnum)))
         (norm-cap  (fxmax 1 (:- (.@ pol normal-max-workers) :fixnum))))
    (cond
     ((fx>= pressure-level 2)
      (fxmin eff-cores crit-w))
     ((fx= pressure-level 1)
      (fxmin eff-cores (fxmax 1 (fxmin warn-cap (fxquotient eff-cores 4)))))
     (else
      (fxmin eff-cores (fxmax 1 (fxmin norm-cap (fxquotient eff-cores 2))))))))

(def (resolve-adaptive-disconnect-workers policy: (pol : :t := TransportDisconnectPolicy.))
  => :fixnum
  (let ((hw (probe-adaptive-actor-hardware)))
    (compute-adaptive-disconnect-workers
      (adaptive-hardware-sample-total-cores hw)
      (fxmax 1 (host-os-port-processor-count))
      (adaptive-hardware-sample-pressure-level hw)
      policy: pol)))

;; ============================================================================
;; 2. Wait-Free Inbound Envelope & Remote Wire `DirectReplyPeer` Dispatch
;; ============================================================================

(def %direct-reply-callback-faults (make-atomic-fxbox 0))

(def (direct-reply-callback-fault-count) => :fixnum
  (atomic-fxbox-ref %direct-reply-callback-faults (memory-order acquire)))

(def (reset-direct-reply-callback-fault-count!) => :void
  (atomic-fxbox-set! %direct-reply-callback-faults 0 (memory-order release))
  (void))

(def (%deliver-reply-slot0! slot0 (env : Envelope)) => :void
  (if (DirectReplyPeer? slot0)
    (using (dp slot0 :- DirectReplyPeer)
      (when (and (##eqv? env.continue dp.seqno)
                 (let ((p1 env.protocol) (p2 dp.protocol))
                   (or (##eq? p1 p2) (##string=? p1 p2))))
        (with-catch
          (lambda (_e)
            (atomic-fxbox-fetch-add! %direct-reply-callback-faults 1 (memory-order acquire-release))
            (void))
          (lambda () (dp.callback dp.target dp.seqno env.message)))))
    (thread-send-fast! slot0 env))
  (void))

;; Exact-once atomic claim (`0 -> 1`, acquire-release) for terminal replies, or
;; non-claiming delivery for streaming continuation replies (`Options-continue`).
(def (deliver-inbound-reply-entry! (reply-waiters : ConcurrentTable)
                                   (rname : :string)
                                   (ev : :vector)
                                   (env : Envelope))
  => :boolean
  (let ((cont? (and env.options (Options-continue env.options))))
    (if cont?
      (if (fx= (atomic-fxbox-ref (vector-ref ev 5) (memory-order acquire)) 0)
        (begin
          (%deliver-reply-slot0! (vector-ref ev 0) env)
          #t)
        #f)
      (if (fx= (atomic-fxbox-swap! (vector-ref ev 5) 1 (memory-order acquire-release)) 0)
        (begin
          (concurrent-table-delete! reply-waiters rname)
          (let ((ch (vector-ref ev 6)))
            (when (peer-channel? ch)
              (peer-channel-waiter-live-add! (:- ch peer-channel) -1)))
          (%deliver-reply-slot0! (vector-ref ev 0) env)
          #t)
        #f))))

;; Wait-free inbound envelope dispatch (ZERO global `h.mu` lock!).
(def (dispatch-inbound-envelope-tables! (local-actors : ConcurrentTable)
                                        (reply-waiters : ConcurrentTable)
                                        (env : Envelope))
  => :void
  (let ((dest env.dest))
    (when (Handle? dest)
      (using (dh dest :- Handle)
        (let ((actor-th (concurrent-table-ref local-actors dh.actor #f)))
          (if actor-th
            (thread-send-fast! actor-th env)
            (let ((entry (concurrent-table-ref reply-waiters dh.actor #f)))
              (when (vector? entry)
                (deliver-inbound-reply-entry!
                  reply-waiters dh.actor (:- entry :vector) env))))))))
  (void))

(def (dispatch-inbound-fast-rpc-tables! (local-actors : ConcurrentTable)
                                        (fast-rpc-waiters : ConcurrentTable)
                                        (aname : :string)
                                        (msg-vec : :vector))
  => :void
  (if (fx= (fast-rpc-flags msg-vec) +frpc-flag-reply+)
    (let* ((seq (fast-rpc-seqno msg-vec))
           (ev  (concurrent-table-ref fast-rpc-waiters seq #f)))
      (when (vector? ev)
        (let ((v (:- ev :vector)))
          (when (fx= (atomic-fxbox-swap! (vector-ref v 2) 1 (memory-order acquire-release)) 0)
            (concurrent-table-delete! fast-rpc-waiters seq)
            (let ((ch (vector-ref v 3)))
              (when (peer-channel? ch)
                (peer-channel-waiter-live-add! (:- ch peer-channel) -1)))
            (completion-try-post! (:- (vector-ref v 0) Completion) msg-vec)))))
    (let ((th (concurrent-table-ref local-actors aname #f)))
      (when th (thread-send-fast! th msg-vec))))
  (void))

;; ============================================================================
;; 3. Native `spawn-actor` Per-Peer RX Lane Actor 
;; ============================================================================
;; `rx-counters` layout:
;;   `#(frames-recv bytes-recv rx-reads rx-raw-slabs rx-raw-direct rx-fast-rpc wire-direct path-skips)`
(def (spawn-channel-rx-actor! (local-actors : ConcurrentTable)
                              (reply-waiters : ConcurrentTable)
                              (fast-rpc-waiters : ConcurrentTable)
                              (rx-slab-pool : slab-buffer-pool)
                              (rx-counters : :vector)
                              (rx-buf-cap-bytes : :fixnum)
                              (peer-did : :string)
                              (ch : peer-channel)
                              stream
                              on-ctrl-close!
                              (data-lane? : :boolean := #f))
  => :thread
  (let* ((frames-recv  (vector-ref rx-counters 0))
         (bytes-recv   (vector-ref rx-counters 1))
         (rx-reads     (vector-ref rx-counters 2))
         (rx-raw-slabs (vector-ref rx-counters 3))
         (rx-raw-dir   (vector-ref rx-counters 4))
         (rx-fast-rpc  (vector-ref rx-counters 5))
         (wire-skips   (vector-ref rx-counters 6))
         (tname        (list (if data-lane? 'kont-kv-rx 'kont-wire-rx) peer-did)))
    (spawn-actor
      (lambda ()
        ;; Eagerly initialize `ActorState` for native Gerbil-Actor actor identity.
        (actor-local-state)
        (let ((hdr         (make-u8vector 4))
              (raw-hdr12   (make-u8vector 12))
              (raw-meta    (make-u8vector 512))
              (rpc-scratch (make-u8vector 4096))
              (rx          (make-rx-buf (peer-channel-reader ch) rx-reads rx-buf-cap-bytes))
              (close-lane!
               (lambda ()
                 (if data-lane?
                   (begin
                     (peer-channel-mark-abort! ch)
                     (peer-channel-mark-closed! ch)
                     (signal-channel-tx! ch))
                   (on-ctrl-close! ch)))))
          (with-catch
            (lambda (_e)
              (close-lane!)
              (%ensemble-rx-teardown-step! "rx-error-stream-close" (lambda () (host-ensemble-stream-close! stream))))
            (lambda ()
              (let loop ()
                (when (rx-buf-read-exact-or-eof! rx hdr 4)
                  (let* ((raw-hdr  (decode-u32-be hdr 0))
                         (is-raw?  (not (fx= (fxand raw-hdr +wire-raw-flag+) 0)))
                         (is-frpc? (not (fx= (fxand raw-hdr +wire-fast-rpc-flag+) 0)))
                         (len      (fxand raw-hdr +wire-len-mask+)))
                    (when (and is-raw? is-frpc?)
                      (error "reserved 2-bit wire header" raw-hdr))
                    (when (or (fx<= len 0) (fx> len max-wire-frame-bytes))
                      (error "invalid inbound actor frame length" len))
                    (cond
                     (is-raw?
                      (let-values (((aname msg-vec)
                                    (rx-read-raw-slab-direct!
                                      rx peer-did len raw-hdr12 raw-meta rx-slab-pool)))
                        (atomic-fxbox-fetch-add! frames-recv 1 (memory-order relaxed))
                        (atomic-fxbox-fetch-add! bytes-recv (fx+ 4 len) (memory-order relaxed))
                        (atomic-fxbox-fetch-add! rx-raw-slabs 1 (memory-order relaxed))
                        (atomic-fxbox-fetch-add! rx-raw-dir 1 (memory-order relaxed))
                        (let ((th (concurrent-table-ref local-actors aname #f)))
                          (if th
                            (thread-send-fast! th msg-vec)
                            (slab-pool-release! rx-slab-pool (raw-slab-bytes msg-vec))))
                        (loop)))
                     (is-frpc?
                      (let-values (((aname msg-vec)
                                    (rx-read-fast-rpc-direct! rx peer-did len rpc-scratch)))
                        (atomic-fxbox-fetch-add! frames-recv 1 (memory-order relaxed))
                        (atomic-fxbox-fetch-add! bytes-recv (fx+ 4 len) (memory-order relaxed))
                        (atomic-fxbox-fetch-add! rx-fast-rpc 1 (memory-order relaxed))
                        (dispatch-inbound-fast-rpc-tables!
                          local-actors fast-rpc-waiters (:- aname :string) (:- msg-vec :vector))
                        (loop)))
                     (else
                      (let ((buf (make-u8vector len)))
                        (when (rx-buf-read-exact-or-eof! rx buf len)
                          (atomic-fxbox-fetch-add! frames-recv 1 (memory-order relaxed))
                          (atomic-fxbox-fetch-add! bytes-recv (fx+ 4 len) (memory-order relaxed))
                          (let* ((raw-env (unmarshal-envelope buf))
                                 (raw-msg (Envelope-message raw-env))
                                 (env (if (wire-clean-for-decode? raw-msg)
                                        (begin
                                          (atomic-fxbox-fetch-add! wire-skips 1 (memory-order relaxed))
                                          raw-env)
                                        (Envelope source:   (Envelope-source raw-env)
                                                  dest:     (Envelope-dest raw-env)
                                                  message:  (wire-decode-slow raw-msg)
                                                  protocol: (Envelope-protocol raw-env)
                                                  continue: (Envelope-continue raw-env)
                                                  options:  (Envelope-options raw-env)))))
                            (dispatch-inbound-envelope-tables! local-actors reply-waiters env))
                          (loop))))))))
              (close-lane!)))))
      '()
      tname
      (make-detached-thread-group tname))))

;; ============================================================================
;; 4. Fast-RPC Call Waiter Lifecycle & Structured Nursery Parallel Dial
;; ============================================================================

(def (remove-eq-item target (xs : :list))
  (let lp ((cur xs) (acc '()))
    (cond ((null? cur) (reverse acc))
          ((eq? (car cur) target) (lp (cdr cur) acc))
          (else (lp (cdr cur) (cons (car cur) acc))))))

(def (send-raw-slab-on-tables! (host-did : :string)
                               (local-actors : ConcurrentTable)
                               (tx-slab-pool : slab-buffer-pool)
                               (tx-counters : :vector)
                               (tx-raw-slabs : :t)
                               (rx-raw-slabs : :t)
                               (peer-did : :string)
                               (actor-name : :string)
                               (tag : :string)
                               (stream-id : :fixnum)
                               (block-idx : :fixnum)
                               (raw-bytes : :u8vector)
                               (zero-copy? : :boolean)
                               select-channel!)
  => :void
  (if (or (fx= (string-length peer-did) 0) (equal? peer-did host-did))
    (let ((th (concurrent-table-ref local-actors actor-name #f)))
      (when th
        (atomic-fxbox-fetch-add! tx-raw-slabs 1 (memory-order relaxed))
        (atomic-fxbox-fetch-add! rx-raw-slabs 1 (memory-order relaxed))
        (thread-send-fast! th (vector 'kont-raw-slab host-did tag stream-id block-idx raw-bytes))))
    (let ((ch (:- (select-channel! peer-did block-idx) peer-channel)))
      (atomic-fxbox-fetch-add! tx-raw-slabs 1 (memory-order relaxed))
      (if zero-copy?
        (let* ((rl  (u8vector-length raw-bytes))
               (hdr (encode-raw-slab-header actor-name tag stream-id block-idx rl)))
          (enqueue-tx-item! tx-counters ch (vector 'raw-parts hdr raw-bytes)
                            (fx+ (u8vector-length hdr) rl)))
        (let-values (((item flen)
                      (encode-raw-slab-framed-into!
                        actor-name tag stream-id block-idx raw-bytes tx-slab-pool)))
          (with-catch
            (lambda (e) (recycle-tx-item! item) (raise e))
            (lambda () (enqueue-tx-item! tx-counters ch item (:- flen :fixnum))))))))
  (void))

(def (call-fast-rpc-on-tables! (host-did : :string)
                               (local-actors : ConcurrentTable)
                               (fast-rpc-waiters : ConcurrentTable)
                               (tx-fast-rpc : :t)
                               (rx-fast-rpc : :t)
                               (tx-counters : :vector)
                               (seq : :fixnum)
                               (peer-did : :string)
                               (ch-opt : :t)
                               make-framed-fn
                               maybe-trim-fn)
  (let* ((comp    (make-completion 'kont-frpc-reply))
         (claimed (make-atomic-fxbox 0))
         (local?  (not ch-opt))
         (entry   (vector comp peer-did claimed ch-opt)))
    (concurrent-table-set! fast-rpc-waiters seq entry)
    (when ch-opt
      (using (c ch-opt :- peer-channel)
        (peer-channel-waiter-live-add! c 1)
        (peer-channel-waiter-enq-add! c 1)
        (lf-queue-enqueue! c.waiter-q seq)
        (when (peer-channel-closed? c)
          (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
            (concurrent-table-delete! fast-rpc-waiters seq)
            (peer-channel-waiter-live-add! c -1))
          (error "peer channel closed" peer-did))
        (maybe-trim-fn c)))
    (with-catch
      (lambda (e)
        (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
          (concurrent-table-delete! fast-rpc-waiters seq)
          (when ch-opt (peer-channel-waiter-live-add! (:- ch-opt peer-channel) -1)))
        (raise e))
      (lambda ()
        (let* ((item (make-framed-fn seq))
               (buf  (:- (cdr (:- item :pair)) :u8vector)))
          (if local?
            (let-values (((aname msg-vec)
                          (decode-fast-rpc-body host-did buf (fx- (u8vector-length buf) 4) 4)))
              (atomic-fxbox-fetch-add! tx-fast-rpc 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! rx-fast-rpc 1 (memory-order relaxed))
              (dispatch-inbound-fast-rpc-tables!
                local-actors fast-rpc-waiters (:- aname :string) (:- msg-vec :vector)))
            (begin
              (atomic-fxbox-fetch-add! tx-fast-rpc 1 (memory-order relaxed))
              (enqueue-tx-item! tx-counters (:- ch-opt peer-channel) item (u8vector-length buf)))))))
    (completion-wait! comp)))

;; Structured `:std/sync/nursery` parallel data-lane dialer with deterministic
;; lock-free partial-failure rollback (zero raw mutexes, zero orphan dials).
(def (dial-parallel-data-lanes-nursery! remove-data-net!
                                        (peer-data-lanes : ConcurrentTable)
                                        (proto-id : :string)
                                        (peer-did : :string)
                                        (lane-addrs : :list)
                                        spawn-data-net!
                                        install-data-stream!)
  => :vector
  (let* ((n         (length lane-addrs))
         (vec       (make-vector n #f))
         (dn-vec    (make-vector n #f))
         (addrs-vec (list->vector lane-addrs)))
    (with-catch
      (lambda (e)
        (let lp ((i 0))
          (when (fx< i n)
            (let ((ch (vector-ref vec i))
                  (dn (vector-ref dn-vec i)))
              (when (peer-channel? ch)
                (%ensemble-rx-teardown-step! "dial-rollback-close-channel" (lambda () (close-data-channel! (:- ch peer-channel) #t))))
              (when dn
                (remove-data-net! dn)
                (%ensemble-rx-teardown-step! "dial-rollback-close-net" (lambda () (host-ensemble-network-close! dn)))))
            (lp (fx+ i 1))))
        (raise e))
      (lambda ()
        (parallel-for 0 n
          (lambda (idx)
            (let ((la (vector-ref addrs-vec idx))
                  (dn (spawn-data-net!)))
              (vector-set! dn-vec idx dn)
              (with-catch
                (lambda (de)
                  (vector-set! dn-vec idx #f)
                  (remove-data-net! dn)
                  (%ensemble-rx-teardown-step! "dial-lane-close-net" (lambda () (host-ensemble-network-close! dn)))
                  (raise de))
                (lambda ()
                  (let* ((cn (host-ensemble-network-connect! dn peer-did (list (:- la Address)) #f))
                         (st (host-ensemble-connection-open-stream! cn proto-id #f))
                         (ch (install-data-stream! peer-did st)))
                    (vector-set! vec idx ch))))))
          workers: (fxmax 1 n))))
    (concurrent-table-set! peer-data-lanes peer-did vec)
    vec))
