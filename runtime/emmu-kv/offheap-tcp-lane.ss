;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane`
;;; Feature:   ActorOffheapLanePipelineProtocol
;;;
;;; Pure-Scheme Actor-Fanout Striped TCP + OpenSSL 3 Encrypt-then-MAC AEAD Bulk
;;; KV-Slab Client & Public Transport Facade:
;;;   - Zero condition variables (`fl-mu`/`fl-cv` eliminated); lock-free packed
;;;     `(closed-bit | in-flight)` inline MOP atomic admission word and
;;;     multi-waiter broadcast `Completion` flush/drain gate (`fl-wake-slot`).
;;;   - Persistent native `spawn-actor` striped TX lane Actors exclusively
;;;     owning `(sock, seq)` via `thread-send-fast!` and single-`Completion`
;;;     batch barriers (zero per-batch `spawn`/`thread-join!`, zero `lane-mus`),
;;;     with strict 4-step Drain-Before-Stop close ordering.
;;;   - Re-exports `tcp-data-server` and wire capabilities from
;;;     `offheap-tcp-server.ss` & `offheap-tcp-wire.ss`, plus tracked CLOS-MOP
;;;     prototype `OffheapTcpLaneEngine.`.

(import :gerbil/runtime/thread
        :std/actor
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-aes-256-ctr-encrypt)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/lease/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-wire
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-server
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-transport-tcp-connect)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-entropy-bytes host-transport-inet-address host-transport-socket-close! host-transport-socket-writer)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-receive))

(export tcp-aead-available?
        tcp-aead-version-num
        (struct-out tcp-data-server)
        open-tcp-data-server!
        tcp-data-server-closed?
        tcp-server-ports
        tcp-server-wait-recv!
        tcp-server-stats
        close-tcp-data-server!
        (struct-out tcp-data-client)
        connect-tcp-data-client!
        tcp-data-client-closed?
        tcp-client-in-flight
        tcp-client-send-batch!
        tcp-client-flush!
        tcp-client-stats
        close-tcp-data-client!
        OffheapTcpLaneEngine. offheap-tcp-lane-fault-count reset-offheap-tcp-lane-fault-count!)

(def *offheap-tcp-lane-fault-count* (make-atomic-fxbox 0))
(def (offheap-tcp-lane-fault-count) => :fixnum (atomic-fxbox-ref *offheap-tcp-lane-fault-count* (memory-order acquire)))
(def (reset-offheap-tcp-lane-fault-count!) => :void (atomic-fxbox-set! *offheap-tcp-lane-fault-count* 0 (memory-order release)) (void))
(def (%offheap-tcp-lane-record-fault! _e) (atomic-fxbox-fetch-add! *offheap-tcp-lane-fault-count* 1 (memory-order relaxed)) (void))

;; Packed client admission word: bit 30 = closed, bits 0..29 = active batches.
(def +cli-closed-bit+    #x40000000)
(def +cli-inflight-mask+ #x3FFFFFFF)

(def (%cli-deadline-from-ms (timeout-ms : :fixnum))
  (let ((eff-ms (fxmax 0 timeout-ms)))
    (##fl+ (host-clock-now-s)
           (##fl/ (##fixnum->flonum eff-ms) 1000.0))))

;; --- Single-Completion Countdown Batch Barrier ---

(defstruct tx-batch-barrier
  ((done-comp : Completion)
   (p0 : :fixnum) (p1 : :fixnum) (p2 : :fixnum) (p3 : :fixnum)
   (p4 : :fixnum) (p5 : :fixnum) (p6 : :fixnum) (p7 : :fixnum)
   (p8 : :fixnum) (p9 : :fixnum) (p10 : :fixnum) (p11 : :fixnum)
   (p12 : :fixnum) (p13 : :fixnum) (p14 : :fixnum) (p15 : :fixnum)
   (remaining : :fixnum))
  final: #t)

(def (%tx-batch-barrier-arrive! (b : tx-batch-barrier)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref tx-batch-barrier b remaining sequentially-consistent) :fixnum))
           (prev (:- (struct-atomic-cas! tx-batch-barrier b remaining cur (fx- cur 1) sequentially-consistent) :fixnum)))
      (if (fx= prev cur)
        (when (fx<= cur 1)
          (completion-try-post! b.done-comp #t))
        (lp))))
  (void))

(defstruct tx-lane-batch-req
  ((barrier     : tx-batch-barrier)
   (entries-u64 : :t)
   (start-w     : :fixnum)
   (stride      : :fixnum)
   (count       : :fixnum)
   (stream-id   : :fixnum)
   (unpin-mode  : :fixnum))
  final: #t)

;; --- Striped TCP + AEAD Client (Zero Condvars, Persistent spawn-actor TX Lanes) ---

(defstruct tcp-data-client
  ((src-ring      : shm-ring-handle)
   (n-lanes       : :fixnum)
   (aead?         : :boolean)
   (compute-0ulp? : :boolean)
   (session-salt  : :u8vector)
   (k-enc         :? :u8vector)
   (k-mac         :? :u8vector)
   (socks         : :vector)
   (lane-seqs     : :vector)
   (lane-actors   : :vector)
   ;; 128B cache-line isolation between cold config and hot inline atomics.
   (p0 : :fixnum) (p1 : :fixnum) (p2 : :fixnum) (p3 : :fixnum)
   (p4 : :fixnum) (p5 : :fixnum) (p6 : :fixnum) (p7 : :fixnum)
   (p8 : :fixnum) (p9 : :fixnum) (p10 : :fixnum) (p11 : :fixnum)
   (p12 : :fixnum) (p13 : :fixnum) (p14 : :fixnum) (p15 : :fixnum)
   (admission-state : :fixnum)
   (fl-wake-slot    : :t)
   (rr-cursor       : :fixnum)
   (sent-slabs      : :fixnum)
   (sent-bytes      : :fixnum)
   (tx-errors       : :fixnum)
   (unpinned        : :fixnum))
  final: #t)

(defrules %cli-atomic-add! ()
  ((_ c fld delta)
   (let lp ()
     (let* ((cur  (:- (struct-atomic-ref tcp-data-client c fld relaxed) :fixnum))
            (prev (:- (struct-atomic-cas! tcp-data-client c fld cur (fx+ cur delta) relaxed) :fixnum)))
       (if (fx= prev cur) cur (lp))))))

(def (%client-closed-inline? (c : tcp-data-client)) => :boolean
  (not (fx= (fxand (:- (struct-atomic-ref tcp-data-client c admission-state acquire) :fixnum)
                   +cli-closed-bit+)
            0)))

(def (%client-in-flight-inline (c : tcp-data-client)) => :fixnum
  (fxand (:- (struct-atomic-ref tcp-data-client c admission-state acquire) :fixnum)
         +cli-inflight-mask+))

(def (tcp-data-client-closed? c) => :boolean
  (or (not (tcp-data-client? c))
      (%client-closed-inline? (:- c tcp-data-client))))

(def (tcp-client-in-flight c) => :fixnum
  (if (not (tcp-data-client? c))
    0
    (%client-in-flight-inline (:- c tcp-data-client))))

(def (%client-wake-fl-waiters! (c : tcp-data-client)) => :void
  (when (struct-atomic-ref tcp-data-client c fl-wake-slot sequentially-consistent)
    (let ((comp (struct-atomic-swap! tcp-data-client c fl-wake-slot #f sequentially-consistent)))
      (when (Completion? comp)
        (completion-try-post! (:- comp Completion) #t))))
  (void))

(def (%client-arm-fl-wait! (c : tcp-data-client)) => Completion
  (let ((existing (struct-atomic-ref tcp-data-client c fl-wake-slot sequentially-consistent)))
    (if (Completion? existing)
      (:- existing Completion)
      (let* ((fresh (:- (make-completion 'kont-tcp-fl-wake) Completion))
             (prev  (struct-atomic-cas! tcp-data-client c fl-wake-slot #f fresh sequentially-consistent)))
        (if (Completion? prev)
          (:- prev Completion)
          fresh)))))

(def (%client-try-admit! (c : tcp-data-client)) => :boolean
  (let lp ()
    (let ((st (:- (struct-atomic-ref tcp-data-client c admission-state sequentially-consistent) :fixnum)))
      (if (not (fx= (fxand st +cli-closed-bit+) 0))
        #f
        (let ((next (fx+ st 1)))
          (if (fx= (:- (struct-atomic-cas! tcp-data-client c admission-state st next sequentially-consistent) :fixnum) st)
            #t
            (lp)))))))

(def (%client-release-admit! (c : tcp-data-client)) => :void
  (let lp ()
    (let* ((st   (:- (struct-atomic-ref tcp-data-client c admission-state sequentially-consistent) :fixnum))
           (next (fx- st 1)))
      (if (fx= (:- (struct-atomic-cas! tcp-data-client c admission-state st next sequentially-consistent) :fixnum) st)
        (when (fx<= (fxand next +cli-inflight-mask+) 0)
          (%client-wake-fl-waiters! c))
        (lp))))
  (void))

(def (%client-mark-closed-once! (c : tcp-data-client)) => :boolean
  (let lp ()
    (let ((st (:- (struct-atomic-ref tcp-data-client c admission-state sequentially-consistent) :fixnum)))
      (if (not (fx= (fxand st +cli-closed-bit+) 0))
        #f
        (let ((next (fxior st +cli-closed-bit+)))
          (if (fx= (:- (struct-atomic-cas! tcp-data-client c admission-state st next sequentially-consistent) :fixnum) st)
            #t
            (lp)))))))

(def (%client-send-one! (c : tcp-data-client) (lane : :fixnum)
                        ep (sl : :fixnum) (blen : :fixnum) dig
                        (stream-id : :fixnum) (bidx : :fixnum)
                        (unpin-mode : :fixnum)) => :void
  (let ((slot-cap (shm-engine-slot-bytes c.src-ring)))
    (if (or (%client-closed-inline? c)
            (fx< blen 0)
            (fx> blen slot-cap))
      (%cli-atomic-add! c tx-errors 1)
      (let ((buf (make-u8vector blen 0))
            (got -1))
        (when (shm-engine-try-pin! c.src-ring sl ep)
          (unwind-protect
            (set! got (shm-engine-read-copy! c.src-ring sl ep buf blen))
            (begin
              (shm-engine-unpin! c.src-ring sl unpin-mode)
              (%cli-atomic-add! c unpinned 1))))
        (if (fx< got 0)
          (%cli-atomic-add! c tx-errors 1)
          (let* ((payload (if (fx= got blen) buf (subu8vector buf 0 got)))
                 (eff-dig (if (and c.compute-0ulp? (= dig 0))
                            (crc32c-4lane-digest64 payload got)
                            dig))
                 (flags (fxior (if c.aead? +tcp-flag-aead+ 0)
                               (if c.compute-0ulp? +tcp-flag-digest+ 0)))
                 (hdr (make-u8vector +tcp-hdr-bytes+ 0)))
            (tcp-put-word-be! hdr 0 +tcp-frame-magic+)
            (tcp-put-word-be! hdr 4 flags)
            (tcp-put-word-be! hdr 8 stream-id)
            (tcp-put-word-be! hdr 12 bidx)
            (tcp-put-word-be! hdr 16 got)
            (tcp-put-word-be! hdr 20 0)
            (tcp-put-wide-be! hdr 24 eff-dig)
            (with-catch
              (lambda (_)
                (%cli-atomic-add! c tx-errors 1))
              (lambda ()
                ;; Single-owner persistent TX lane Actor exclusively owns (socks[lane], lane-seqs[lane]).
                (let ((sk  (vector-ref c.socks lane))
                      (seq (vector-ref c.lane-seqs lane)))
                  (if (or (not sk)
                          (%client-closed-inline? c)
                          (>= seq +tcp-max-seq+))
                    (%cli-atomic-add! c tx-errors 1)
                    (let ((wr (host-transport-socket-writer sk)))
                      (vector-set! c.lane-seqs lane (+ seq 1))
                      (tcp-put-wide-be! hdr 32 seq)
                      (if c.aead?
                        (let* ((iv  (tcp-make-frame-iv c.session-salt lane seq))
                               (ct  (if (fx= got 0) payload
                                      (host-crypto-aes-256-ctr-encrypt c.k-enc iv payload)))
                               (tag (tcp-compute-frame-tag c.k-mac hdr iv ct)))
                          (tcp-write-all! wr hdr +tcp-hdr-bytes+)
                          (tcp-write-all! wr iv +tcp-iv-bytes+)
                          (when (fx> got 0) (tcp-write-all! wr ct got))
                          (tcp-write-all! wr tag +tcp-tag-bytes+))
                        (begin
                          (tcp-write-all! wr hdr +tcp-hdr-bytes+)
                          (when (fx> got 0) (tcp-write-all! wr payload got))))
                      (%cli-atomic-add! c sent-slabs 1)
                      (%cli-atomic-add! c sent-bytes got)))))))))))
  (void))

(def (%spawn-tx-lane-actor! (c : tcp-data-client) (lane : :fixnum))
  (spawn-actor
    (lambda ()
      (actor-local-state)
      (let lp ()
        (let ((msg (host-thread-receive)))
          (cond
            ((eq? msg 'stop)
             (void))
            ((tx-lane-batch-req? msg)
             (using (req msg :- tx-lane-batch-req)
               (unwind-protect
                 (let ((entries req.entries-u64)
                       (count   req.count)
                       (stride  req.stride)
                       (sid     req.stream-id)
                       (umode   req.unpin-mode))
                   (let ilp ((i req.start-w))
                     (when (fx< i count)
                       (with-catch
                         (lambda (_)
                           (%cli-atomic-add! c tx-errors 1))
                         (lambda ()
                           (let* ((k    (fx* i 4))
                                  (ep   (u64vector-ref entries k))
                                  (slbl (u64vector-ref entries (fx+ k 1)))
                                  (sl   (:- (bitwise-and (arithmetic-shift slbl -32) #xffffffff) :fixnum))
                                  (blen (:- (bitwise-and slbl #xffffffff) :fixnum))
                                  (dig  (u64vector-ref entries (fx+ k 2)))
                                  (bidx (:- (bitwise-and (u64vector-ref entries (fx+ k 3)) #xffffffff) :fixnum)))
                             (%client-send-one! c lane ep sl blen dig sid bidx umode))))
                       (ilp (fx+ i stride)))))
                 (%tx-batch-barrier-arrive! req.barrier)))
             (lp))
            (else
             (lp))))))
    '()
    (list 'kont-tcp-tx-lane lane)
    #f))

(def (connect-tcp-data-client! (src-ring : shm-ring-handle) (ports : :list)
                               (host-ip : :string) (key32 : :u8vector)
                               (use-aead? : :boolean) (cmp-0ulp? : :boolean))
  => tcp-data-client
  (unless (tcp-ring-open-valid? src-ring)
    (error "offheap client requires an open valid shm-ring-handle"))
  (let ((nl (length ports)))
    (when (or (fx<= nl 0) (fx> nl 32))
      (error "invalid offheap client lanes" nl))
    (for-each
      (lambda (p)
        (unless (and (fixnum? p) (fx>= p 1) (fx<= p 65535))
          (error "invalid offheap client port" p)))
      ports)
    (when (and use-aead? (not (fx= (u8vector-length key32) 32)))
      (error "offheap client requires 32-byte key when use-aead? is #t" (u8vector-length key32)))
    (let-values (((ke km) (if (fx= (u8vector-length key32) 32)
                            (tcp-derive-subkeys key32)
                            (values #f #f))))
      (let* ((ip-addr (tcp-parse-ipv-addr host-ip))
             (salt4 (host-entropy-bytes 4))
             (socks (make-vector nl #f))
             (seqs (make-vector nl 0))
             (actors (make-vector nl #f))
             (opened 0))
        (with-exception-catcher
          (lambda (e)
            (tcp-close-vector-prefix! socks opened)
            (raise e))
          (lambda ()
            (let lp ((i 0) (ps ports))
              (unless (null? ps)
                (vector-set! socks i (host-transport-tcp-connect (host-transport-inet-address ip-addr (:- (car ps) :fixnum))))
                (set! opened (fx+ i 1))
                (lp (fx+ i 1) (cdr ps))))))
        (let ((c (make-tcp-data-client
                   src-ring nl use-aead? cmp-0ulp? salt4 ke km socks seqs actors
                   0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
                   0 #f 0 0 0 0 0)))
          (let lp ((i 0))
            (when (fx< i nl)
              (vector-set! actors i (%spawn-tx-lane-actor! c i))
              (lp (fx+ i 1))))
          c)))))

(def (tcp-client-send-batch! (c : tcp-data-client) (count : :fixnum) entries-u64
                             (stream-id : :fixnum) (unpin-mode : :fixnum)) => :fixnum
  (if (or (not (tcp-data-client? c))
          (fx<= count 0)
          (not (u64vector? entries-u64))
          (< (u64vector-length entries-u64) (fx* count 4)))
    0
    (if (not (%client-try-admit! c))
      0
      (unwind-protect
        (let* ((n-workers (fxmin c.n-lanes count))
               (base-lane (fxand (%cli-atomic-add! c rr-cursor count) #x3FFFFFFF))
               (comp      (:- (make-completion 'kont-tcp-tx-batch) Completion))
               (barrier   (make-tx-batch-barrier comp 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 n-workers)))
          (let lp ((w 0))
            (when (fx< w n-workers)
              (let* ((lane (fxmodulo (fx+ base-lane w) c.n-lanes))
                     (act  (vector-ref c.lane-actors lane))
                     (req  (make-tx-lane-batch-req barrier entries-u64 w n-workers count stream-id unpin-mode)))
                (thread-send-fast! act req))
              (lp (fx+ w 1))))
          (completion-wait! comp)
          count)
        (%client-release-admit! c)))))

(def (tcp-client-flush! (c : tcp-data-client) (timeout-ms : :fixnum)) => :boolean
  (if (tcp-data-client-closed? c)
    #f
    (let ((dl-fl (%cli-deadline-from-ms timeout-ms)))
      (let lp ()
        (cond
          ((%client-closed-inline? c) #f)
          ((fx<= (%client-in-flight-inline c) 0) #t)
          ((##fl>= (host-clock-now-s) dl-fl) #f)
          (else
           (let ((comp (%client-arm-fl-wait! c)))
             ;; Dekker re-check after publishing Completion in fl-wake-slot.
             (cond
               ((%client-closed-inline? c) #f)
               ((fx<= (%client-in-flight-inline c) 0) #t)
               (else
                (let ((res (%completion-wait-deadline! comp dl-fl +tcp-wait-timeout+)))
                  (if (eq? res +tcp-wait-timeout+)
                    (and (not (%client-closed-inline? c))
                         (fx<= (%client-in-flight-inline c) 0))
                    (lp))))))))))))

(def (tcp-client-stats (c : tcp-data-client)) => :list
  `((n-lanes . ,c.n-lanes)
    (aead . ,c.aead?)
    (closed . ,(tcp-data-client-closed? c))
    (in-flight . ,(%client-in-flight-inline c))
    (sent-slabs . ,(struct-atomic-ref tcp-data-client c sent-slabs acquire))
    (sent-bytes . ,(struct-atomic-ref tcp-data-client c sent-bytes acquire))
    (tx-errors . ,(struct-atomic-ref tcp-data-client c tx-errors acquire))
    (unpinned-slabs . ,(struct-atomic-ref tcp-data-client c unpinned acquire))))

(def (close-tcp-data-client! (c : tcp-data-client)) => :void
  ;; 4-step Drain-Before-Stop close protocol:
  ;;   1. Atomically set closed bit (rejects all future admissions).
  ;;   2. Wake flush waiters immediately and close sockets (unblocking writes).
  ;;   3. Drain in-flight == 0 via fl-wake-slot while TX lane Actors stay alive.
  ;;   4. Only after drain completes, dispatch 'stop to TX lane Actors & join.
  (when (and (tcp-data-client? c)
             (%client-mark-closed-once! c))
    (%client-wake-fl-waiters! c)
    (let lp ((i 0))
      (when (fx< i c.n-lanes)
        (let ((sk (vector-ref c.socks i)))
          (when sk (with-catch %offheap-tcp-lane-record-fault! (lambda () (host-transport-socket-close! sk)))))
        (lp (fx+ i 1))))
    (let ((dl-fl (##fl+ (host-clock-now-s) 2.0)))
      (let wlp ()
        (when (and (fx> (%client-in-flight-inline c) 0)
                   (##fl< (host-clock-now-s) dl-fl))
          (let ((comp (%client-arm-fl-wait! c)))
            (when (fx> (%client-in-flight-inline c) 0)
              (let ((res (%completion-wait-deadline! comp dl-fl +tcp-wait-timeout+)))
                (unless (eq? res +tcp-wait-timeout+)
                  (wlp))))))))
    (let lp ((i 0))
      (when (fx< i c.n-lanes)
        (let ((act (vector-ref c.lane-actors i)))
          (when act
            (with-catch %offheap-tcp-lane-record-fault! (lambda () (thread-send-fast! act 'stop)))))
        (lp (fx+ i 1))))
    (let lp ((i 0))
      (when (fx< i c.n-lanes)
        (let ((act (vector-ref c.lane-actors i)))
          (vector-set! c.lane-actors i #f)
          (when act
            (with-catch %offheap-tcp-lane-record-fault! (lambda () (host-thread-join! act 2.0)))))
        (vector-set! c.socks i #f)
        (lp (fx+ i 1)))))
  (void))

;; --- Tracked CLOS-MOP Prototype & Regime Specialization ---

(.def (OffheapTcpLaneEngine. self [AlgorithmEngineBase.])
  feature-name: 'emmu-kv-offheap-tcp-lane
  implementation-name: 'pure-scheme-striped-tcp-aead-bulk-kv-transport
  zero-ffi?: #t
  zero-ulp-exact?: #t
  frame-magic: #x4B4F4831
  header-bytes: 40)

(def (%tcp-lane-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype OffheapTcpLaneEngine.)) ctx)
  (qualifier contract-and)
  (let ((lanes (%tcp-lane-ctx-get ctx 'lanes 4))
        (aead? (%tcp-lane-ctx-get ctx 'require-aead? #t))
        (klen  (%tcp-lane-ctx-get ctx 'key-bytes 32))
        (open? (%tcp-lane-ctx-get ctx 'ring-open? #t))
        (anti-replay? (%tcp-lane-ctx-get ctx 'anti-replay? #t)))
    (and (fixnum? lanes) (fx>= lanes 1) (fx<= lanes 32)
         (boolean? aead?)
         (or (not aead?) (and (fixnum? klen) (fx= klen 32)))
         (boolean? open?) open?
         (boolean? anti-replay?) anti-replay?)))

(defmethod/tracked (engine-capabilities (eng (prototype OffheapTcpLaneEngine.)))
  (qualifier policy-append)
  '(salted-zero-counter-aes-ctr-iv
    per-connection-monotonic-anti-replay
    constant-time-encrypt-then-mac-hmac-sha
    synchronized-accept-close-and-rollback
    lock-free-packed-client-admission-drain-before-stop
    persistent-native-actor-striped-lanes
    zero-condvar-completion-broadcast-gates))

(defmethod/tracked (engine-specialize (eng (prototype OffheapTcpLaneEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . striped-aead-bulk-kv-transfer)
    (anti-replay? . #t)
    (audit-crc32c? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype OffheapTcpLaneEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . striped-aead-bulk-kv-transfer)
    (anti-replay? . #t)
    (audit-crc32c? . #t)))
