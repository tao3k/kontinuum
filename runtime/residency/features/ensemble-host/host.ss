;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/residency
;;; Feature:   ActorProtocolZeroMutexClosure
;;;
;;; Zero-Mutex Symmetric Coalescing Gerbil `ActorHost` over
;;; `:std/ensemble/network` + `:std/actor/serde` (`runtime/residency/features/ensemble-host/host.ss`):
;;;   - Wait-free-read `ConcurrentTable` dispatch & address tables (`local-actors`,
;;;     `reply-waiters`, `fast-rpc-waiters`, `peer-channels`, `peer-data-lanes`, `peer-addrs`).
;;;   - Lock-free inline `struct-atomic-cas!` immutable list slots (`peer-list`,
;;;     `data-nets`, `data-chs`) and exact-once CAS disconnect hook/pool lifecycle (0 mutexes).
;;;   - Per-peer lock-free `LFQueue` TX coalescing writer Actor (`ensemble-peer-tx.ss`)
;;;     and symmetric `spawn-actor` RX reader Actor (`ensemble-peer-rx.ss`).
;;;   - Remote `Handle` wire `DirectReplyPeer` registration, exact-once
;;;     callback delivery, sub-millisecond crash wakeup, and timeout reclamation.
;;;   - Hardware-adaptive Drain-Before-Stop disconnect-hook `actor-dispatch-pool`
;;;     and structured `:std/sync/nursery` parallel data-lane dial with rollback.

(import :std/actor
        :std/actor/serde
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :std/time/timeout
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 Network NetworkConfig NetworkLimits ConnectionLimits StreamLimits
                 NetworkMonitor Connection Stream DIRECTION-IN DIRECTION-OUT
                 CapabilityContext
                 host-ensemble-new-network
                 host-ensemble-network-listen!
                 host-ensemble-network-connect!
                 host-ensemble-network-close!
                 host-ensemble-connection-open-stream!
                 host-ensemble-connection-peer
                 host-ensemble-connection-close!
                 host-ensemble-stream-direction
                 host-ensemble-stream-connection)
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-tx/tx
        :tao3k/kontinuum/runtime/residency/features/ensemble-peer-rx/rx
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability Address host-transport-writer-close!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-current))

(export proto:/kontinuum-actor-wire
        ensemble-actor-host ensemble-actor-host? open-ensemble-actor-host
        ensemble-host-actor-host ensemble-host-did
        ensemble-host-listen! ensemble-host-listen-data!
        ensemble-host-connect! ensemble-host-connect-data!
        ensemble-host-disconnect-peer! ensemble-host-register-peer-addrs!
        ensemble-host-set-disconnect-hook! ensemble-host-send-raw-slab!
        ensemble-host-send-direct-tracked! ensemble-host-cancel-reply-waiter!
        ensemble-host-send-if-connected!
        ensemble-host-next-seqno! ensemble-host-send-fast-rpc!
        ensemble-host-call-fast-rpc! ensemble-host-reply-fast-rpc!
        ensemble-host-tx-pool ensemble-host-rx-pool ensemble-host-recycle-rx-slab!
        ensemble-host-connected-peer-dids
        ensemble-host-stats ensemble-host-close!
        ensemble-host-teardown-fault-count reset-ensemble-host-teardown-fault-count!
        peer-disconnected-reply? peer-disconnected-did
        raw-slab-message? raw-slab-peer-did raw-slab-tag
        raw-slab-stream-id raw-slab-block-idx raw-slab-bytes
        fast-rpc-message? fast-rpc-peer-did fast-rpc-opcode
        fast-rpc-flags fast-rpc-seqno fast-rpc-payload
        wire-encode-value wire-decode-value
        tx-item-framed-bytes coalesce-wire-payloads-into!
        recycle-tx-item! recycle-tx-batch-items!
        encode-raw-slab-header encode-raw-slab-framed encode-raw-slab-framed-into!
        rx-read-raw-slab-direct!
        slab-pool-stats new-slab-lease slab-lease-release!)

(def proto:/kontinuum-actor-wire "/tao3k/kontinuum/actor-envelope/v1")
(def +rx-buf-cap-bytes+        524288)  ;; 512 KiB symmetric RX burst buffer
(def +net-data-payload-bytes+  524288)  ;; 512 KiB mux DATA frame (32x over 16 KiB default)
(def +net-stream-window-bytes+ 8388608) ;; 8 MiB stream flow-control window (32x over 256 KiB default)
(def +default-tx-slab-bytes+   65664)   ;; 64 KiB payload + up to 128B Bit-31 frame header
(def +default-rx-slab-bytes+   65536)   ;; exact 64 KiB KV-slab RX pool size
(def +default-slab-pool-cap+   512)     ;; bounded 32 MiB max pooled slabs per direction

(def %ensemble-host-teardown-faults (make-atomic-fxbox 0))

(def (ensemble-host-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %ensemble-host-teardown-faults (memory-order acquire)))

(def (reset-ensemble-host-teardown-fault-count!) => :void
  (atomic-fxbox-set! %ensemble-host-teardown-faults 0 (memory-order release))
  (void))

(def (%ensemble-host-teardown-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %ensemble-host-teardown-faults 1 (memory-order acquire-release))
      (display (string-append "[ensemble-host] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

(defstruct ensemble-actor-host
  ((did                 : :string)
   (cap-ctx             : :t)
   (net-cfg             : NetworkConfig)
   (net-lim             : NetworkLimits)
   (network             : :t)
   (local-actors        : ConcurrentTable)  ;; actor-name -> thread (wait-free read)
   (reply-waiters       : ConcurrentTable)  ;; "__reply/<seq>" -> #(th did seqno proto dest claimed ch)
   (fast-rpc-waiters    : ConcurrentTable)  ;; fixnum seqno -> #(comp did claimed ch)
   (peer-channels       : ConcurrentTable)  ;; peer-did -> control peer-channel (Lane 0)
   (peer-data-lanes     : ConcurrentTable)  ;; peer-did -> #(ch_0 .. ch_{K-1}) striped Bit-31 data lanes
   (peer-addrs          : ConcurrentTable)  ;; peer-did -> (list Address ...) (wait-free)
   (peer-list           :- :t)              ;; inline atomic COW list of open control peer-channels
   (data-nets           :- :t)              ;; inline atomic list of owned parallel data-lane Networks
   (data-chs            :- :t)              ;; inline atomic list of open data-lane peer-channels
   (tx-slab-pool        : slab-buffer-pool) ;; zero-GC bounded TX pre-framed slab pool
   (rx-slab-pool        : slab-buffer-pool) ;; zero-GC bounded RX 64 KiB payload slab pool
   (tx-counters         : :vector)          ;; shared counter vector for `ensemble-peer-tx`
   (rx-counters         : :vector)          ;; shared counter vector for `ensemble-peer-rx`
   (reply-seq : :t) (frames-sent : :t) (frames-recv : :t) (bytes-sent : :t)
   (bytes-recv : :t) (tx-batches : :t) (tx-flushed-frames : :t) (tx-coalesced-frames : :t)
   (tx-wake-signals : :t) (tx-wake-skipped : :t) (rx-reads : :t) (tx-raw-slabs : :t)
   (rx-raw-slabs : :t) (tx-fast-rpc : :t) (rx-fast-rpc : :t) (tx-scratch-reuses : :t)
   (tx-direct-writes : :t) (rx-raw-direct : :t) (data-lane-sends : :t)
   (wire-fastpath-skips : :t) (disconnect-wakeups : :t)
   (disconnect-hook :- :t) (disconnect-pool :- :t) (closed-b : :t) (host-iface : :t))
  final: #t)

(def (%eh-cas-remove-peer! (h : ensemble-actor-host) (c : peer-channel)) => :boolean
  (:- (let cas ()
        (let ((cur (:- (struct-atomic-ref ensemble-actor-host h peer-list acquire) :list)))
          (if (not (memq c cur)) #f
            (if (eq? (struct-atomic-cas! ensemble-actor-host h peer-list cur (remove-eq-item c cur) acquire-release) cur)
              #t (cas)))))
      :boolean))

(def (%eh-cas-remove-data-net! (h : ensemble-actor-host) dn) => :void
  (let cas ()
    (let ((cur (:- (struct-atomic-ref ensemble-actor-host h data-nets acquire) :list)))
      (when (memq dn cur)
        (unless (eq? (struct-atomic-cas! ensemble-actor-host h data-nets cur (remove-eq-item dn cur) acquire-release) cur)
          (cas)))))
  (void))

(def (%marshal-safe-envelope (h : ensemble-actor-host) (env : Envelope)) => :u8vector
  (let* ((msg env.message)
         (safe-env (if (wire-clean-for-encode? msg)
                     (begin
                       (atomic-fxbox-fetch-add! h.wire-fastpath-skips 1 (memory-order relaxed))
                       env)
                     (Envelope source:   env.source
                               dest:     env.dest
                               message:  (wire-encode-slow msg)
                               protocol: env.protocol
                               continue: env.continue
                               options:  env.options)))
         (payload (marshal-envelope safe-env))
         (len (u8vector-length payload)))
    (when (or (fx<= len 0) (fx> len max-wire-frame-bytes))
      (error "wire envelope length out of bounds" len))
    payload))

;; Wait-free inbound envelope & fast-rpc dispatch delegated to `ensemble-peer-rx.ss`.
(def (dispatch-inbound-envelope! (self : ensemble-actor-host) (env : Envelope)) => :void
  (using (h self :- ensemble-actor-host)
    (dispatch-inbound-envelope-tables! h.local-actors h.reply-waiters env)))

(def (%dispatch-inbound-fast-rpc! (h : ensemble-actor-host) (aname : :string) (msg-vec : :vector)) => :void
  (dispatch-inbound-fast-rpc-tables! h.local-actors h.fast-rpc-waiters aname msg-vec))

(def (%wake-channel-waiters! (h : ensemble-actor-host) (c : peer-channel)) => :void
  (wake-channel-waiters! h.reply-waiters h.fast-rpc-waiters h.disconnect-wakeups h.did c))

(def (%maybe-trim-channel-waiters! (h : ensemble-actor-host) (c : peer-channel)) => :void
  (maybe-trim-channel-waiters! h.reply-waiters h.fast-rpc-waiters h.disconnect-wakeups h.did c))

(def (remove-peer-channel! (self : ensemble-actor-host) (ch : peer-channel) (abort? : :boolean := #t)) => :void
  (using ((h self :- ensemble-actor-host)
          (c ch :- peer-channel))
    (when abort? (peer-channel-mark-abort! c))
    (peer-channel-mark-closed! c)
    (signal-channel-tx! c)
    (let ((removed? (%eh-cas-remove-peer! h c)))
      (when (eq? (concurrent-table-ref h.peer-channels c.peer-did #f) c)
        (concurrent-table-delete! h.peer-channels c.peer-did))
      (%wake-channel-waiters! h c)
      (when (and removed?
                 (fx= (atomic-fxbox-ref h.closed-b (memory-order acquire)) 0))
        (let ((hook (struct-atomic-ref ensemble-actor-host h disconnect-hook acquire))
              (dp   (struct-atomic-ref ensemble-actor-host h disconnect-pool acquire)))
          (when (and (procedure? hook) (actor-dispatch-pool? dp))
            (actor-dispatch-pool-submit-reply!
              (:- dp actor-dispatch-pool)
              #f
              (lambda ()
                (with-catch
                  (lambda (e)
                    (display (string-append "[ensemble-host] disconnect-hook fault ("
                                            c.peer-did "): " (error-message e) "\n")
                             (host-console-error-port)))
                  (lambda () (hook c.peer-did)))))))))))

(def (%enqueue-tx-item! (h : ensemble-actor-host) (c : peer-channel) item (fbytes : :fixnum)) => :void
  (enqueue-tx-item! h.tx-counters c item fbytes))

(def (install-peer-stream! (self : ensemble-actor-host) (peer-did : :string) stream
                           (data-lane? : :boolean := #f))
  => peer-channel
  (using (h self :- ensemble-actor-host)
    (let ((ch (new-peer-channel peer-did stream)))
      (if data-lane?
        (let cas ()
          (let* ((cur (:- (struct-atomic-ref ensemble-actor-host h data-chs acquire) :list))
                 (nxt (cons ch cur)))
            (unless (eq? (struct-atomic-cas! ensemble-actor-host h data-chs cur nxt acquire-release) cur)
              (cas))))
        (let ((prev (concurrent-table-ref h.peer-channels peer-did #f)))
          (concurrent-table-set! h.peer-channels peer-did ch)
          (let cas ()
            (let* ((cur  (:- (struct-atomic-ref ensemble-actor-host h peer-list acquire) :list))
                   (base (if (peer-channel? prev) (remove-eq-item prev cur) cur))
                   (nxt  (cons ch base)))
              (unless (eq? (struct-atomic-cas! ensemble-actor-host h peer-list cur nxt acquire-release) cur)
                (cas))))))
      (spawn-channel-tx-actor! h.tx-counters ch (lambda (cc) (remove-peer-channel! h cc #t)) data-lane?)
      (spawn-channel-rx-actor! h.local-actors h.reply-waiters h.fast-rpc-waiters
                               h.rx-slab-pool h.rx-counters +rx-buf-cap-bytes+
                               peer-did ch stream
                               (lambda (cc) (remove-peer-channel! h cc #t))
                               data-lane?)
      ch)))

(def (write-envelope-to-channel! (self : ensemble-actor-host) (ch : peer-channel) (env : Envelope)) => :void
  (using ((h self :- ensemble-actor-host)
          (c ch :- peer-channel))
    (when (peer-channel-closed? c)
      (error "peer channel closed" c.peer-did))
    (let ((payload (%marshal-safe-envelope h env)))
      (%enqueue-tx-item! h c payload (fx+ 4 (u8vector-length payload))))))

(def (ensure-peer-channel! (self : ensemble-actor-host) (peer-did : :string)) => peer-channel
  (using (h self :- ensemble-actor-host)
    (let ((existing (concurrent-table-ref h.peer-channels peer-did #f)))
      (if (and (peer-channel? existing)
               (not (peer-channel-closed? (:- existing peer-channel))))
        (:- existing peer-channel)
        (let ((addrs (or (concurrent-table-ref h.peer-addrs peer-did #f) '())))
          (let* ((conn (host-ensemble-network-connect! h.network peer-did addrs #f))
                 (stream (host-ensemble-connection-open-stream! conn proto:/kontinuum-actor-wire #f)))
            (install-peer-stream! h peer-did stream)))))))

(def (%select-raw-slab-channel! (h : ensemble-actor-host) (peer-did : :string) (block-idx : :fixnum))
  => peer-channel
  (let ((dv (concurrent-table-ref h.peer-data-lanes peer-did #f)))
    (if (and (vector? dv) (fx> (vector-length (:- dv :vector)) 0))
      (let* ((v    (:- dv :vector))
             (cand (:- (vector-ref v (fxmodulo (fxand block-idx #x7fffffff) (vector-length v)))
                       peer-channel)))
        (if (not (peer-channel-closed? cand))
          (begin
            (atomic-fxbox-fetch-add! h.data-lane-sends 1 (memory-order relaxed))
            cand)
          (ensure-peer-channel! h peer-did)))
      (ensure-peer-channel! h peer-did))))

;; Zero-serde raw binary KV-slab fast lane (local zero-copy; remote striped Bit-31 mTLS).
;; `zero-copy?: #t` sends `#(raw-parts hdr raw-bytes)` (single copy into `tx-scratch`);
;; default `zero-copy?: #f` copies into lock-free `tx-slab-pool` (auto-recycled post-write, 0 GC!).
(def (ensemble-host-send-raw-slab! (self : ensemble-actor-host)
                                   (peer-did : :string)
                                   (actor-name : :string)
                                   (tag : :string)
                                   (stream-id : :fixnum)
                                   (block-idx : :fixnum)
                                   (raw-bytes : :u8vector)
                                   zero-copy?: (zero-copy? : :boolean := #f))
  => :void
  (using (h self :- ensemble-actor-host)
    (send-raw-slab-on-tables!
      h.did h.local-actors h.tx-slab-pool h.tx-counters h.tx-raw-slabs h.rx-raw-slabs
      peer-did actor-name tag stream-id block-idx raw-bytes zero-copy?
      (lambda (pd bidx) (%select-raw-slab-channel! h pd bidx)))))

;; Bit-30 typed binary fast-lane control RPC (always pinned to Lane 0, zero serde, zero HoL!).
(def (ensemble-host-next-seqno! (h : ensemble-actor-host)) => :fixnum
  (let ((s (fxand (atomic-fxbox-fetch-add! (ensemble-actor-host-reply-seq h) 1 (memory-order relaxed)) #x7fffffff)))
    (if (fx= s 0) (ensemble-host-next-seqno! h) s)))

(def (ensemble-host-send-fast-rpc! (self : ensemble-actor-host) (peer-did : :string) framed-item) => :void
  (using (h self :- ensemble-actor-host)
    (let ((buf (:- (cdr (:- framed-item :pair)) :u8vector)))
      (if (or (fx= (string-length peer-did) 0) (equal? peer-did h.did))
        (let-values (((aname msg-vec) (decode-fast-rpc-body h.did buf (fx- (u8vector-length buf) 4) 4)))
          (atomic-fxbox-fetch-add! h.tx-fast-rpc 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! h.rx-fast-rpc 1 (memory-order relaxed))
          (%dispatch-inbound-fast-rpc! h (:- aname :string) (:- msg-vec :vector)))
        (let ((ch (ensure-peer-channel! h peer-did)))
          (atomic-fxbox-fetch-add! h.tx-fast-rpc 1 (memory-order relaxed))
          (%enqueue-tx-item! h ch framed-item (u8vector-length buf)))))))

(def (ensemble-host-call-fast-rpc! (self : ensemble-actor-host) (peer-did : :string) make-framed-fn)
  (using (h self :- ensemble-actor-host)
    (let* ((local? (or (fx= (string-length peer-did) 0) (equal? peer-did h.did)))
           (ch-opt (if local? #f (ensure-peer-channel! h peer-did))))
      (call-fast-rpc-on-tables!
        h.did h.local-actors h.fast-rpc-waiters h.tx-fast-rpc h.rx-fast-rpc h.tx-counters
        (ensemble-host-next-seqno! h) peer-did ch-opt make-framed-fn
        (lambda (c) (%maybe-trim-channel-waiters! h c))))))

(def (ensemble-host-reply-fast-rpc! (h : ensemble-actor-host) (req-msg : :vector) reply-item) => :void
  (ensemble-host-send-fast-rpc! h (fast-rpc-peer-did req-msg) reply-item))

;; --- `NetworkMonitor` adapter for `:std/ensemble/network` (control + data lanes) ---
(defstruct ensemble-host-monitor ((host-box : :vector) (data-lane? : :boolean)) final: #t)

(implement NetworkMonitor ensemble-host-monitor
  (allow-connection? (lambda (_self _peer _dir) #t))
  (allow-stream?
   (lambda (_self _peer protocol direction)
     (or (fx= direction DIRECTION-OUT) (equal? protocol proto:/kontinuum-actor-wire))))
  (on-open-connection (lambda (_self _conn) (void)))
  (on-close-connection
   (lambda (self conn)
     (unless (ensemble-host-monitor-data-lane? self)
       (let ((h (vector-ref (ensemble-host-monitor-host-box self) 0)))
         (when h
           (let* ((eh (:- h ensemble-actor-host))
                  (ch (concurrent-table-ref (ensemble-actor-host-peer-channels eh)
                                            (host-ensemble-connection-peer conn) #f)))
             (when (peer-channel? ch)
               (remove-peer-channel! eh (:- ch peer-channel) #t))))))))
  (on-open-stream
   (lambda (self stream)
     (when (fx= (host-ensemble-stream-direction stream) DIRECTION-IN)
       (let ((h (vector-ref (ensemble-host-monitor-host-box self) 0)))
         (when h
           (install-peer-stream! (:- h ensemble-actor-host)
                                 (host-ensemble-connection-peer (host-ensemble-stream-connection stream))
                                 stream
                                 (ensemble-host-monitor-data-lane? self)))))))
  (on-close-stream (lambda (_self _stream) (void))))

;; --- Native Gerbil `ActorHost` interface implementation ---
(def (ensemble-host-name (self : ensemble-actor-host)) => :string (ensemble-actor-host-did self))

(def (ensemble-host-register! (self : ensemble-actor-host) (aname : :string)) => Handle
  (using (h self :- ensemble-actor-host)
    (concurrent-table-set! h.local-actors aname (host-thread-current))
    (Handle h.did aname)))

(def (ensemble-host-lookup (self : ensemble-actor-host) (aname : :string)) => (Maybe Handle)
  (using (h self :- ensemble-actor-host)
    (if (concurrent-table-ref h.local-actors aname #f) (Handle h.did aname) #f)))

(def (%ensemble-host-send-core! (self : ensemble-actor-host) (env : Envelope))
  (using (h self :- ensemble-actor-host)
    (let ((dest env.dest))
      (unless (Handle? dest)
        (raise-bad-argument ensemble-host-send! "expected Handle destination" dest))
      (using (dh dest :- Handle)
        (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
          (begin
            (dispatch-inbound-envelope! h env)
            #f)
          (let* ((ch (ensure-peer-channel! h dh.host))
                 (registered-rname #f)
                 (registered-entry #f)
                 (wire-source
                  (cond
                   ((Handle? env.source) env.source)
                   ((or (LocalActor? env.source)
                        (and (DirectReplyPeer? env.source)
                             env.options
                             (Options-continue env.options)))
                    (let* ((seq (atomic-fxbox-fetch-add! h.reply-seq 1 (memory-order relaxed)))
                           (rname (string-append "__reply/" (number->string seq)))
                           (rep-opt (and env.options (Options-continue env.options)))
                           (req-seqno (and rep-opt (ReplyOption-seqno rep-opt)))
                           (claimed (make-atomic-fxbox 0))
                           (slot0 (if (LocalActor? env.source)
                                    (LocalActor-thread env.source)
                                    env.source))
                           (entry (vector slot0 dh.host req-seqno env.protocol dh claimed ch)))
                      (set! registered-rname rname)
                      (set! registered-entry entry)
                      (concurrent-table-set! h.reply-waiters rname entry)
                      (peer-channel-waiter-live-add! ch 1)
                      (peer-channel-waiter-enq-add! ch 1)
                      (lf-queue-enqueue! (peer-channel-waiter-q ch) rname)
                      (when (peer-channel-closed? ch)
                        (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
                          (concurrent-table-delete! h.reply-waiters rname)
                          (peer-channel-waiter-live-add! ch -1))
                        (error "peer channel closed" dh.host))
                      (%maybe-trim-channel-waiters! h ch)
                      (Handle h.did rname)))
                   (else (Handle h.did "__anon"))))
                 (wire-env (Envelope source: wire-source dest: dh message: env.message
                                     protocol: env.protocol continue: env.continue options: env.options)))
            (with-catch
             (lambda (e)
               (when (and registered-rname registered-entry)
                 (let ((claimed (vector-ref (:- registered-entry :vector) 5)))
                   (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
                     (concurrent-table-delete! h.reply-waiters (:- registered-rname :string))
                     (peer-channel-waiter-live-add! ch -1))))
               (raise e))
             (lambda () (write-envelope-to-channel! h ch wire-env)))
            registered-rname))))))

(def (ensemble-host-send! (self : ensemble-actor-host) (env : Envelope)) => :void
  (%ensemble-host-send-core! self env)
  (void))

;; Sends an envelope (including remote `DirectReplyPeer` source) and returns the
;; registered `__reply/<seq>` waiter key for deterministic timeout/early-return
;; reclamation via `ensemble-host-cancel-reply-waiter!`, or `#f` for local delivery.
(def (ensemble-host-send-direct-tracked! (self : ensemble-actor-host) (env : Envelope))
  (%ensemble-host-send-core! self env))

;; Atomically cancels an unclaimed wire reply waiter (`0 -> 1`).
(def (ensemble-host-cancel-reply-waiter! (self : ensemble-actor-host) (rname : :string)) => :boolean
  (using (h self :- ensemble-actor-host)
    (cancel-reply-waiter-entry! h.reply-waiters rname)))

;; Non-blocking wait-free send over an already-connected peer channel (never dials TCP).
(def (ensemble-host-send-if-connected! (self : ensemble-actor-host) (env : Envelope)) => :boolean
  (using (h self :- ensemble-actor-host)
    (let ((dest env.dest))
      (if (not (Handle? dest))
        #f
        (using (dh dest :- Handle)
          (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
            (begin (dispatch-inbound-envelope! h env) #t)
            (let ((ch (concurrent-table-ref h.peer-channels dh.host #f)))
              (if (and (peer-channel? ch)
                       (not (peer-channel-closed? (:- ch peer-channel))))
                (with-catch
                  (lambda (e) (display-exception e (host-console-error-port)) #f)
                  (lambda ()
                    (write-envelope-to-channel! h (:- ch peer-channel) env)
                    #t))
                #f))))))))

(def (ensemble-host-send-reply! (self : ensemble-actor-host) (msg : :t)
                                (in-reply : Envelope) (continue :? ReplyOption)) => :void
  (using (h self :- ensemble-actor-host)
    (let* ((opts in-reply.options)
           (rep (and opts (Options-continue opts)))
           (exp (and opts (Options-expire opts)))
           (dest in-reply.source))
      (unless (and rep (Handle? dest))
        (raise-bad-argument ensemble-host-send-reply! "reply handle missing" in-reply))
      (using (dh dest :- Handle)
        (let ((reply-env (Envelope source:   (if (Handle? in-reply.dest)
                                               in-reply.dest
                                               (Handle h.did "kontinuum-engine"))
                                   dest:     dh
                                   message:  msg
                                   protocol: in-reply.protocol
                                   continue: (ReplyOption-seqno rep)
                                   options:  (if (or continue exp)
                                               (Options expire: exp continue: continue) #f))))
          (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
            (dispatch-inbound-envelope! h reply-env)
            (write-envelope-to-channel! h (ensure-peer-channel! h dh.host) reply-env)))))))

(def (ensemble-host-broadcast! (self : ensemble-actor-host) (env : Envelope)) => :void
  (using (h self :- ensemble-actor-host)
    (for-each
      (lambda (ch)
        (with-catch
          (lambda (e)
            (display (string-append "[ensemble-host] broadcast channel write fault: "
                                    (error-message e) "\n")
                     (host-console-error-port)))
          (lambda () (write-envelope-to-channel! h (:- ch peer-channel) env))))
      (:- (struct-atomic-ref ensemble-actor-host h peer-list acquire) :list))))

(implement ActorHost ensemble-actor-host
  (name ensemble-host-name)
  (register! ensemble-host-register!)
  (lookup ensemble-host-lookup)
  (send! ensemble-host-send!)
  (send-reply! ensemble-host-send-reply!)
  (broadcast! ensemble-host-broadcast!))

(def (open-ensemble-actor-host (did : :string) cap-ctx
                               config: (cfg :? NetworkConfig := #f)
                               limits: (lim :? NetworkLimits := #f)
                               slab-pool-cap: (pool-cap : :fixnum := +default-slab-pool-cap+))
  => ensemble-actor-host
  (let* ((hbox (vector #f))
         (mon (ensemble-host-monitor hbox #f))
         (net-cfg (or cfg
                      (NetworkConfig connection-ttl: 600 stream-ttl: 600
                                     handshake-timeout: 15 stream-open-timeout: 15
                                     stream-input-timeout: (IOTimeout 120)
                                     stream-output-timeout: (IOTimeout 30))))
         (net-lim (or lim
                      (NetworkLimits
                        connection-limits:
                          (ConnectionLimits
                            data-payload: +net-data-payload-bytes+
                            stream-limits:
                              (StreamLimits recv-window: +net-stream-window-bytes+
                                            outbound-buffer: +net-stream-window-bytes+)))))
         (net (host-ensemble-new-network did cap-ctx (NetworkMonitor mon) limits: net-lim config: net-cfg))
         (fs (make-atomic-fxbox 0)) (fr (make-atomic-fxbox 0))
         (bs (make-atomic-fxbox 0)) (br (make-atomic-fxbox 0))
         (tb (make-atomic-fxbox 0)) (tf (make-atomic-fxbox 0))
         (tc (make-atomic-fxbox 0)) (ws (make-atomic-fxbox 0))
         (wk (make-atomic-fxbox 0)) (rr (make-atomic-fxbox 0))
         (rrs (make-atomic-fxbox 0)) (rfr (make-atomic-fxbox 0))
         (sr (make-atomic-fxbox 0)) (dw (make-atomic-fxbox 0))
         (rrd (make-atomic-fxbox 0)) (wsk (make-atomic-fxbox 0))
         (tx-ctrs (vector fs bs tb tf tc ws wk sr dw))
         (rx-ctrs (vector fr br rr rrs rrd rfr wsk))
         (h (make-ensemble-actor-host
              did cap-ctx net-cfg net-lim net
              (make-concurrent-table 64 equal? equal?-hash)
              (make-concurrent-table 1024 equal? equal?-hash)
              (make-concurrent-table 1024 eq? eq?-hash)
              (make-concurrent-table 64 equal? equal?-hash)
              (make-concurrent-table 64 equal? equal?-hash)
              (make-concurrent-table 64 equal? equal?-hash)
              '() '() '()
              (make-slab-pool +default-tx-slab-bytes+ pool-cap)
              (make-slab-pool +default-rx-slab-bytes+ pool-cap)
              tx-ctrs rx-ctrs (make-atomic-fxbox 1)
              fs fr bs br
              tb tf tc ws wk rr
              (make-atomic-fxbox 0) rrs
              (make-atomic-fxbox 0) rfr
              sr dw rrd (make-atomic-fxbox 0)
              wsk (make-atomic-fxbox 0)
              #f #f (make-atomic-fxbox 0) #f)))
    (using (s h :- ensemble-actor-host) (set! s.host-iface (ActorHost h)))
    (vector-set! hbox 0 h)
    h))

(def (%spawn-data-network! (h : ensemble-actor-host))
  (let* ((dmon (ensemble-host-monitor (vector h) #t))
         (dnet (host-ensemble-new-network h.did h.cap-ctx (NetworkMonitor dmon)
                                          limits: h.net-lim config: h.net-cfg)))
    (let cas ()
      (let* ((cur (:- (struct-atomic-ref ensemble-actor-host h data-nets acquire) :list))
             (nxt (cons dnet cur)))
        (unless (eq? (struct-atomic-cas! ensemble-actor-host h data-nets cur nxt acquire-release) cur)
          (cas))))
    dnet))

(def (ensemble-host-listen-data! (h : ensemble-actor-host) (addr : Address)
                                 (lanes : :fixnum := 4)) => :list
  (let lp ((i 0) (acc '()))
    (if (fx>= i (fxmax 1 lanes))
      (reverse acc)
      (lp (fx+ i 1) (cons (host-ensemble-network-listen! (%spawn-data-network! h) addr) acc)))))

(def (ensemble-host-connect-data! (h : ensemble-actor-host) (peer-did : :string)
                                  (lane-addrs : :list)) => :vector
  (dial-parallel-data-lanes-nursery!
    (lambda (dn) (%eh-cas-remove-data-net! h dn))
    h.peer-data-lanes proto:/kontinuum-actor-wire
    peer-did lane-addrs
    (lambda () (%spawn-data-network! h))
    (lambda (pid st) (install-peer-stream! h pid st #t))))

(def (ensemble-host-actor-host (h : ensemble-actor-host)) => ActorHost (:- (ensemble-actor-host-host-iface h) ActorHost))
(def (ensemble-host-did (h : ensemble-actor-host)) => :string (ensemble-actor-host-did h))
(def (ensemble-host-tx-pool (h : ensemble-actor-host)) => slab-buffer-pool (ensemble-actor-host-tx-slab-pool h))
(def (ensemble-host-rx-pool (h : ensemble-actor-host)) => slab-buffer-pool (ensemble-actor-host-rx-slab-pool h))
(def (ensemble-host-recycle-rx-slab! (h : ensemble-actor-host) (buf : :u8vector)) => :boolean (slab-pool-release! (ensemble-actor-host-rx-slab-pool h) buf))
(def (ensemble-host-listen! (h : ensemble-actor-host) (addr : Address)) => Address (:- (host-ensemble-network-listen! (ensemble-actor-host-network h) addr) Address))
(def (ensemble-host-register-peer-addrs! (h : ensemble-actor-host) (peer-did : :string) (addrs : :list)) => :void
  (concurrent-table-set! (ensemble-actor-host-peer-addrs h) peer-did addrs) (void))
(def (ensemble-host-connect! (h : ensemble-actor-host) (peer-did : :string) (addrs : :list)) => peer-channel
  (ensemble-host-register-peer-addrs! h peer-did addrs) (ensure-peer-channel! h peer-did))
(def (ensemble-host-set-disconnect-hook! (h : ensemble-actor-host) hook) => :void
  (using (s h :- ensemble-actor-host)
    (struct-atomic-set! ensemble-actor-host s disconnect-hook hook release)
    (when (and (procedure? hook)
               (not (struct-atomic-ref ensemble-actor-host s disconnect-pool acquire))
               (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0))
      (let ((cand (start-actor-dispatch-pool!
                    'kont-peer-down-pool
                    workers: (resolve-adaptive-disconnect-workers))))
        (unless (and (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0)
                     (eq? (struct-atomic-cas! ensemble-actor-host s disconnect-pool #f cand acquire-release) #f))
          (actor-dispatch-pool-close! cand))
        (when (not (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0))
          (let ((dp (struct-atomic-swap! ensemble-actor-host s disconnect-pool #f acquire-release)))
            (when (actor-dispatch-pool? dp)
              (actor-dispatch-pool-close! (:- dp actor-dispatch-pool)))))))))
(def (ensemble-host-disconnect-peer! (h : ensemble-actor-host) (peer-did : :string)) => :void
  (using (s h :- ensemble-actor-host)
    (let ((dv (concurrent-table-ref s.peer-data-lanes peer-did #f)))
      (when (vector? dv)
        (concurrent-table-delete! s.peer-data-lanes peer-did)
        (let* ((v (:- dv :vector)) (n (vector-length v)))
          (let lp ((i 0))
            (when (fx< i n) (close-data-channel! (:- (vector-ref v i) peer-channel) #t) (lp (fx+ i 1)))))))
    (let ((ch (concurrent-table-ref s.peer-channels peer-did #f)))
      (when (peer-channel? ch)
        (using (c ch :- peer-channel)
          (remove-peer-channel! s c #t)
          (%ensemble-host-teardown-step! "disconnect-writer-close" (lambda () (host-transport-writer-close! c.writer)))
          (%ensemble-host-teardown-step! "disconnect-conn-close" (lambda () (host-ensemble-connection-close! (host-ensemble-stream-connection c.stream)))))))))

(def (%ensemble-host-send-raw-slab-default! (h : ensemble-actor-host) (peer-did : :string)
                                            (actor-name : :string) (tag : :string)
                                            (stream-id : :fixnum) (block-idx : :fixnum) (raw-bytes : :u8vector)) => :void
  (ensemble-host-send-raw-slab! h peer-did actor-name tag stream-id block-idx raw-bytes))

(implement EnsembleWireTransport ensemble-actor-host
  (did ensemble-host-did) (actor-host ensemble-host-actor-host)
  (listen! ensemble-host-listen!) (connect! ensemble-host-connect!)
  (disconnect-peer! ensemble-host-disconnect-peer!) (set-disconnect-hook! ensemble-host-set-disconnect-hook!)
  (listen-data! ensemble-host-listen-data!) (connect-data! ensemble-host-connect-data!)
  (send-raw-slab! %ensemble-host-send-raw-slab-default!) (recycle-rx-slab! ensemble-host-recycle-rx-slab!))

(def (ensemble-host-connected-peer-dids (h : ensemble-actor-host)) => :list
  (using (s h :- ensemble-actor-host)
    (let lp ((chs (:- (struct-atomic-ref ensemble-actor-host s peer-list acquire) :list))
             (acc '() :- :list))
      => :list
      (if (null? chs)
        (reverse acc)
        (using (c (car chs) :- peer-channel)
          (if (not (peer-channel-closed? c))
            (lp (cdr chs) (cons c.peer-did acc))
            (lp (cdr chs) acc)))))))

(def (ensemble-host-stats (h : ensemble-actor-host)) => :list
  (using (s h :- ensemble-actor-host)
    (let ((r (lambda (b) (atomic-fxbox-ref b (memory-order acquire)))))
      `((did . ,s.did) (frames-sent . ,(r s.frames-sent)) (frames-recv . ,(r s.frames-recv))
        (bytes-sent . ,(r s.bytes-sent)) (bytes-recv . ,(r s.bytes-recv))
        (tx-batches . ,(r s.tx-batches)) (tx-flushed-frames . ,(r s.tx-flushed-frames))
        (tx-coalesced-frames . ,(r s.tx-coalesced-frames)) (tx-wake-signals . ,(r s.tx-wake-signals))
        (tx-wake-skipped . ,(r s.tx-wake-skipped)) (rx-reads . ,(r s.rx-reads))
        (tx-raw-slabs . ,(r s.tx-raw-slabs)) (rx-raw-slabs . ,(r s.rx-raw-slabs))
        (tx-fast-rpc . ,(r s.tx-fast-rpc)) (rx-fast-rpc . ,(r s.rx-fast-rpc))
        (tx-scratch-reuses . ,(r s.tx-scratch-reuses)) (tx-direct-writes . ,(r s.tx-direct-writes))
        (rx-raw-direct . ,(r s.rx-raw-direct)) (data-lane-sends . ,(r s.data-lane-sends))
        (wire-fastpath-skips . ,(r s.wire-fastpath-skips))
        (disconnect-wakeups . ,(r s.disconnect-wakeups))
        (teardown-faults . ,(ensemble-host-teardown-fault-count))
        (connected-peers . ,(concurrent-table-size s.peer-channels))
        (data-networks . ,(length (:- (struct-atomic-ref ensemble-actor-host s data-nets acquire) :list)))
        (tx-pool . ,(slab-pool-stats s.tx-slab-pool))
        (rx-pool . ,(slab-pool-stats s.rx-slab-pool))))))

(def (ensemble-host-close! (h : ensemble-actor-host)) => :void
  (using (s h :- ensemble-actor-host)
    (when (fx= (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release)) 0)
      (struct-atomic-set! ensemble-actor-host s disconnect-hook #f release)
      (let ((chs   (:- (struct-atomic-swap! ensemble-actor-host s peer-list '() acquire-release) :list))
            (dchs  (:- (struct-atomic-swap! ensemble-actor-host s data-chs '() acquire-release) :list))
            (dnets (:- (struct-atomic-swap! ensemble-actor-host s data-nets '() acquire-release) :list))
            (dp    (struct-atomic-swap! ensemble-actor-host s disconnect-pool #f acquire-release)))
        (for-each
          (lambda (ch)
            (let ((pid (peer-channel-peer-did (:- ch peer-channel))))
              (concurrent-table-delete! s.peer-channels pid)
              (concurrent-table-delete! s.peer-data-lanes pid)))
          chs)
        (for-each (lambda (dc) (close-data-channel! (:- dc peer-channel) #f)) dchs)
        (for-each
          (lambda (ch)
            (using (c ch :- peer-channel)
              (peer-channel-mark-closed! c)
              (signal-channel-tx! c)
              (%ensemble-host-teardown-step! "close-tx-done-wait" (lambda () (completion-wait! c.tx-done)))
              (%wake-channel-waiters! s c)
              (%ensemble-host-teardown-step! "close-writer" (lambda () (host-transport-writer-close! c.writer)))))
          chs)
        (for-each (lambda (dn) (%ensemble-host-teardown-step! "close-data-net" (lambda () (host-ensemble-network-close! dn)))) dnets)
        (%ensemble-host-teardown-step! "close-ctrl-net" (lambda () (host-ensemble-network-close! s.network)))
        (when (actor-dispatch-pool? dp)
          (actor-dispatch-pool-close! (:- dp actor-dispatch-pool)))))))
