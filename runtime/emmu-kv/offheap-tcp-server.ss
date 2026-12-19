;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-server`
;;; Feature:   ActorOffheapLanePipelineProtocol
;;;
;;; Pure-Scheme Actor-Fanout Striped TCP + OpenSSL 3 Encrypt-then-MAC AEAD Bulk
;;; KV-Slab Server:
;;;   - Zero condition variables (`rx-mu`/`rx-cv` eliminated); replaced by a
;;;     128B cache-line-isolated inline MOP atomic `rx-wake-slot` multi-waiter
;;;     broadcast `Completion` gate with Dekker re-check and read-only busy
;;;     fast-skip.
;;;   - Native `spawn-actor` striped RX lane Actors with eager `ActorState`.
;;;   - Fail-closed RX wire gate (magic, reserved word, flag mask, payload
;;;     bound, monotonic anti-replay, IV binding, constant-time HMAC, CRC32C).

(import :gerbil/runtime/thread
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-transport-inet-address host-transport-inet-address-port host-transport-server-socket-accept host-transport-server-socket-address host-transport-socket-close! host-transport-socket-reader)
        :std/actor
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-aes-256-ctr-decrypt)
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/lease/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-wire
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-transport-tcp-listen)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export (struct-out tcp-data-server)
        open-tcp-data-server!
        tcp-data-server-closed?
        tcp-server-ports
        tcp-server-wait-recv!
        tcp-server-stats
        close-tcp-data-server! offheap-tcp-server-fault-count reset-offheap-tcp-server-fault-count!)

(defstruct offheap-tcp-server-fault-cell ((count : :fixnum)) final: #t)
(def *offheap-tcp-server-faults* (offheap-tcp-server-fault-cell 0))
(def (offheap-tcp-server-fault-count) => :fixnum
  (:- (struct-atomic-ref offheap-tcp-server-fault-cell *offheap-tcp-server-faults* count acquire) :fixnum))
(def (reset-offheap-tcp-server-fault-count!) => :void
  (struct-atomic-set! offheap-tcp-server-fault-cell *offheap-tcp-server-faults* count 0 release)
  (void))
(def (%offheap-tcp-server-record-fault! _e)
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref offheap-tcp-server-fault-cell *offheap-tcp-server-faults* count relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! offheap-tcp-server-fault-cell *offheap-tcp-server-faults* count cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))
(def (%offheap-tcp-server-record-fault-false! _e) => :boolean (%offheap-tcp-server-record-fault! _e) #f)

(defrules with-srv-mutex ()
  ((_ mu body ...)
   (with-completion-fifo-gate mu body ...)))

(def (%srv-deadline-from-ms (timeout-ms : :fixnum))
  (let ((eff-ms (fxmax 0 timeout-ms)))
    (##fl+ (host-clock-now-s)
           (##fl/ (##fixnum->flonum eff-ms) 1000.0))))

(defstruct tcp-data-server
  ((dst-ring       : shm-ring-handle)
   (n-lanes        : :fixnum)
   (ports          : :list)
   (aead?          : :boolean)
   (require-0ulp?  : :boolean)
   (auto-rec?      : :boolean)
   (k-enc          :? :u8vector)
   (k-mac          :? :u8vector)
   (listeners      : :vector)
   (active-socks   : :vector)
   (threads        : :vector)
   (sock-mu        : :t)
   ;; 128B cache-line isolation between cold config and hot inline atomics.
   (p0 : :fixnum) (p1 : :fixnum) (p2 : :fixnum) (p3 : :fixnum)
   (p4 : :fixnum) (p5 : :fixnum) (p6 : :fixnum) (p7 : :fixnum)
   (p8 : :fixnum) (p9 : :fixnum) (p10 : :fixnum) (p11 : :fixnum)
   (p12 : :fixnum) (p13 : :fixnum) (p14 : :fixnum) (p15 : :fixnum)
   (closed-state   : :fixnum)
   (rx-wake-slot   : :t)
   (recv-slabs     : :fixnum)
   (recv-bytes     : :fixnum)
   (auth-fails     : :fixnum)
   (replay-rejects : :fixnum)
   (digest-fails   : :fixnum)
   (io-errors      : :fixnum))
  final: #t)

(defrules %srv-atomic-add! ()
  ((_ s fld delta)
   (let lp ()
     (let* ((cur  (:- (struct-atomic-ref tcp-data-server s fld relaxed) :fixnum))
            (prev (:- (struct-atomic-cas! tcp-data-server s fld cur (fx+ cur delta) relaxed) :fixnum)))
       (unless (fx= prev cur) (lp))))))

(defrules %srv-atomic-add-seq-cst! ()
  ((_ s fld delta)
   (let lp ()
     (let* ((cur  (:- (struct-atomic-ref tcp-data-server s fld acquire) :fixnum))
            (prev (:- (struct-atomic-cas! tcp-data-server s fld cur (fx+ cur delta) sequentially-consistent) :fixnum)))
       (unless (fx= prev cur) (lp))))))

(def (%server-closed-inline? (s : tcp-data-server)) => :boolean
  (not (fx= (:- (struct-atomic-ref tcp-data-server s closed-state acquire) :fixnum) 0)))

(def (tcp-data-server-closed? s) => :boolean
  (or (not (tcp-data-server? s))
      (%server-closed-inline? (:- s tcp-data-server))))

(def (%server-wake-rx-waiters! (s : tcp-data-server)) => :void
  ;; Read-only busy fast-skip when no waiter is armed in rx-wake-slot.
  (when (struct-atomic-ref tcp-data-server s rx-wake-slot sequentially-consistent)
    (let ((comp (struct-atomic-swap! tcp-data-server s rx-wake-slot #f sequentially-consistent)))
      (when (Completion? comp)
        (completion-try-post! (:- comp Completion) #t))))
  (void))

(def (%server-arm-rx-wait! (s : tcp-data-server)) => Completion
  (let ((existing (struct-atomic-ref tcp-data-server s rx-wake-slot sequentially-consistent)))
    (if (Completion? existing)
      (:- existing Completion)
      (let* ((fresh (:- (make-completion 'kont-tcp-rx-wake) Completion))
             (prev  (struct-atomic-cas! tcp-data-server s rx-wake-slot #f fresh sequentially-consistent)))
        (if (Completion? prev)
          (:- prev Completion)
          fresh)))))

(def (%server-seal-slab! (s : tcp-data-server) (pt : :u8vector) (plen : :fixnum)
                         (sid : :fixnum) (bidx : :fixnum)) => :boolean
  (if (%server-closed-inline? s)
    #f
    (let-values (((sl ep) (shm-engine-acquire-write! s.dst-ring)))
      (if (not sl)
        (begin
          (%srv-atomic-add! s io-errors 1)
          #f)
        (let ((dig (shm-engine-write-seal! s.dst-ring sl ep pt plen sid bidx s.require-0ulp?)))
          (if (not dig)
            (begin
              (shm-engine-abort-write! s.dst-ring sl ep)
              (%srv-atomic-add! s io-errors 1)
              #f)
            (begin
              (when s.auto-rec?
                (shm-engine-try-recycle! s.dst-ring sl))
              (%srv-atomic-add! s recv-bytes plen)
              (%srv-atomic-add-seq-cst! s recv-slabs 1)
              (%server-wake-rx-waiters! s)
              #t)))))))

(def (%server-handle-conn! (s : tcp-data-server) sock) => :void
  (let* ((rd (host-transport-socket-reader sock))
         (hdr (make-u8vector +tcp-hdr-bytes+ 0))
         (iv  (make-u8vector +tcp-iv-bytes+ 0))
         (tag (make-u8vector +tcp-tag-bytes+ 0))
         (slot-cap (shm-engine-slot-bytes s.dst-ring)))
    (let lp ((expected-min-seq 0))
      (when (and (not (%server-closed-inline? s))
                 (tcp-read-exact! rd hdr +tcp-hdr-bytes+))
        (let* ((magic (tcp-get-word-be hdr 0))
               (flags (tcp-get-word-be hdr 4))
               (sid   (tcp-get-word-be hdr 8))
               (bidx  (tcp-get-word-be hdr 12))
               (plen  (tcp-get-word-be hdr 16))
               (rsvd  (tcp-get-word-be hdr 20))
               (dig   (tcp-get-wide-be hdr 24))
               (seq   (tcp-get-wide-be hdr 32))
               (is-aead? (not (= (bitwise-and flags +tcp-flag-aead+) 0)))
               (bad-flags? (not (= (bitwise-and flags (bitwise-not +tcp-known-flags+)) 0))))
          (cond
            ((or (not (= magic +tcp-frame-magic+))
                 (not (= rsvd 0))
                 bad-flags?
                 (< plen 0)
                 (> plen slot-cap)
                 (>= seq +tcp-max-seq+))
             (%srv-atomic-add! s io-errors 1))
            ((< seq expected-min-seq)
             (%srv-atomic-add! s replay-rejects 1)
             (%srv-atomic-add! s auth-fails 1))
            ((and s.aead? (not is-aead?))
             (%srv-atomic-add! s auth-fails 1))
            (is-aead?
             (if (or (not s.k-mac) (not s.k-enc))
               (%srv-atomic-add! s auth-fails 1)
               (let ((ct (make-u8vector plen 0)))
                 (if (not (and (tcp-read-exact! rd iv +tcp-iv-bytes+)
                               (or (fx= plen 0) (tcp-read-exact! rd ct plen))
                               (tcp-read-exact! rd tag +tcp-tag-bytes+)))
                   (%srv-atomic-add! s io-errors 1)
                   (if (or (not (= (tcp-iv-ctr iv) 0))
                           (not (= (tcp-iv-seq iv) seq))
                           (not (tcp-ct-equal? (tcp-compute-frame-tag s.k-mac hdr iv ct) tag)))
                     (%srv-atomic-add! s auth-fails 1)
                     (let* ((pt (if (fx= plen 0) ct
                                  (host-crypto-aes-256-ctr-decrypt s.k-enc iv ct)))
                            (ok-dig? (or (not s.require-0ulp?)
                                         (= (crc32c-4lane-digest64 pt plen) dig))))
                       (if (not ok-dig?)
                         (%srv-atomic-add! s digest-fails 1)
                         (when (%server-seal-slab! s pt plen sid bidx)
                           (lp (+ seq 1))))))))))
            (else
             (let ((pt (make-u8vector plen 0)))
               (if (not (or (fx= plen 0) (tcp-read-exact! rd pt plen)))
                 (%srv-atomic-add! s io-errors 1)
                 (let ((ok-dig? (or (not s.require-0ulp?)
                                    (= (crc32c-4lane-digest64 pt plen) dig))))
                   (if (not ok-dig?)
                     (%srv-atomic-add! s digest-fails 1)
                     (when (%server-seal-slab! s pt plen sid bidx)
                       (lp (+ seq 1)))))))))))))
  (void))

(def (open-tcp-data-server! (dst-ring : shm-ring-handle)
                            (bind-ip : :string) (n-lanes : :fixnum)
                            (key32 : :u8vector) (req-aead? : :boolean)
                            (req-0ulp? : :boolean) (auto-rec? : :boolean))
  => tcp-data-server
  (unless (tcp-ring-open-valid? dst-ring)
    (error "offheap server requires an open valid shm-ring-handle"))
  (when (or (fx<= n-lanes 0) (fx> n-lanes 32))
    (error "invalid offheap server lanes" n-lanes))
  (when (and req-aead? (not (fx= (u8vector-length key32) 32)))
    (error "offheap server requires 32-byte key when require-aead? is #t" (u8vector-length key32)))
  (let-values (((ke km) (if (fx= (u8vector-length key32) 32)
                          (tcp-derive-subkeys key32)
                          (values #f #f))))
    (let* ((ip-addr (tcp-parse-ipv-addr bind-ip))
           (listeners (make-vector n-lanes #f))
           (active (make-vector n-lanes #f))
           (threads (make-vector n-lanes #f))
           (opened 0)
           (ports
            (with-exception-catcher
              (lambda (e)
                (tcp-close-vector-prefix! listeners opened)
                (raise e))
              (lambda ()
                (let lp ((i 0) (acc '()))
                  (if (fx>= i n-lanes)
                    (reverse acc)
                    (let* ((ls (host-transport-tcp-listen (host-transport-inet-address ip-addr 0)))
                           (pt (host-transport-inet-address-port (host-transport-server-socket-address ls))))
                      (vector-set! listeners i ls)
                      (set! opened (fx+ i 1))
                      (lp (fx+ i 1) (cons pt acc))))))))
           (s (make-tcp-data-server
                dst-ring n-lanes ports req-aead? req-0ulp? auto-rec?
                ke km listeners active threads
                (make-completion-fifo-gate 'kont-tcp-srv-sock)
                0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
                0 #f 0 0 0 0 0 0)))
      (let lp ((i 0))
        (when (fx< i n-lanes)
          (let ((ls (vector-ref listeners i)))
            (vector-set! threads i
              (spawn-actor
                (lambda ()
                  (actor-local-state)
                  (let accept-lp ()
                    (when (not (%server-closed-inline? s))
                      (let ((cli (with-catch %offheap-tcp-server-record-fault-false!
                                   (lambda () (host-transport-server-socket-accept ls)))))
                        (when cli
                          (let ((admitted?
                                 (with-srv-mutex (tcp-data-server-sock-mu s)
                                   (if (not (%server-closed-inline? s))
                                     (begin
                                       (vector-set! active i cli)
                                       #t)
                                     #f))))
                            (if (not admitted?)
                              (with-catch %offheap-tcp-server-record-fault! (lambda () (host-transport-socket-close! cli)))
                              (begin
                                (unwind-protect
                                  (with-catch %offheap-tcp-server-record-fault! (lambda () (%server-handle-conn! s cli)))
                                  (begin
                                    (with-srv-mutex (tcp-data-server-sock-mu s)
                                      (when (eq? (vector-ref active i) cli)
                                        (vector-set! active i #f)))
                                    (with-catch %offheap-tcp-server-record-fault! (lambda () (host-transport-socket-close! cli)))))
                                (accept-lp)))))))))
                '()
                'kont-tcp-rx-lane
                #f)))
          (lp (fx+ i 1))))
      s)))

(def (tcp-server-ports (s : tcp-data-server)) => :list s.ports)

(def (tcp-server-wait-recv! (s : tcp-data-server) target-count (timeout-ms : :fixnum)) => :boolean
  (cond
    ((tcp-data-server-closed? s) #f)
    ((<= target-count 0) #t)
    (else
     (let ((dl-fl (%srv-deadline-from-ms timeout-ms)))
       (let lp ()
         (let ((cur (:- (struct-atomic-ref tcp-data-server s recv-slabs acquire) :fixnum)))
           (cond
             ((>= cur target-count) #t)
             ((%server-closed-inline? s) #f)
             ((##fl>= (host-clock-now-s) dl-fl) #f)
             (else
              (let ((comp (%server-arm-rx-wait! s)))
                ;; Dekker re-check after publishing Completion in rx-wake-slot.
                (let ((cur2 (:- (struct-atomic-ref tcp-data-server s recv-slabs acquire) :fixnum)))
                  (cond
                    ((>= cur2 target-count) #t)
                    ((%server-closed-inline? s) #f)
                    (else
                     (let ((res (%completion-wait-deadline! comp dl-fl +tcp-wait-timeout+)))
                       (if (eq? res +tcp-wait-timeout+)
                         (>= (:- (struct-atomic-ref tcp-data-server s recv-slabs acquire) :fixnum) target-count)
                         (lp)))))))))))))))

(def (tcp-server-stats (s : tcp-data-server)) => :list
  `((n-lanes . ,s.n-lanes)
    (aead . ,s.aead?)
    (closed . ,(tcp-data-server-closed? s))
    (recv-slabs . ,(struct-atomic-ref tcp-data-server s recv-slabs acquire))
    (recv-bytes . ,(struct-atomic-ref tcp-data-server s recv-bytes acquire))
    (auth-failures . ,(struct-atomic-ref tcp-data-server s auth-fails acquire))
    (replay-rejects . ,(struct-atomic-ref tcp-data-server s replay-rejects acquire))
    (digest-failures . ,(struct-atomic-ref tcp-data-server s digest-fails acquire))
    (io-errors . ,(struct-atomic-ref tcp-data-server s io-errors acquire))))

(def (close-tcp-data-server! (s : tcp-data-server)) => :void
  (when (and (tcp-data-server? s)
             (fx= (:- (struct-atomic-swap! tcp-data-server s closed-state 1 sequentially-consistent) :fixnum) 0))
    (%server-wake-rx-waiters! s)
    (let ((to-close
           (with-srv-mutex s.sock-mu
             (let lp ((i 0) (acc '()))
               (if (fx>= i s.n-lanes)
                 acc
                 (let ((ls (vector-ref s.listeners i))
                       (ac (vector-ref s.active-socks i)))
                   (vector-set! s.listeners i #f)
                   (vector-set! s.active-socks i #f)
                   (let* ((a1 (if ls (cons ls acc) acc))
                          (a2 (if ac (cons ac a1) a1)))
                     (lp (fx+ i 1) a2))))))))
      (for-each (lambda (sk) (with-catch %offheap-tcp-server-record-fault! (lambda () (host-transport-socket-close! sk))))
                to-close))
    (let lp ((i 0))
      (when (fx< i s.n-lanes)
        (let ((th (vector-ref s.threads i)))
          (when th (with-catch %offheap-tcp-server-record-fault! (lambda () (host-thread-join! th 2.0)))))
        (lp (fx+ i 1)))))
  (void))
