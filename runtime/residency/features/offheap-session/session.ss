;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/residency
;;; Feature:   ActorProtocolZeroMutexClosure
;;;
;;; Authenticated Lane-0 `HKDF-SHA256` Off-Heap Session Negotiation & Zero-GC
;;; Bulk Slab Streamer (`runtime/residency/features/offheap-session/session.ss`):
;;;   - Zero raw mutexes: single-owner `spawn-actor` acceptor lifecycle +
;;;     wait-free `ConcurrentTable` peer-servers + atomic CAS `%oh-sess-snap`
;;;     rekey-vs-close client ownership (zero leaked sockets, zero double-close).
;;;   - Enforces strict per-peer monotonic `rekey-epoch` (replay/stale rejection)
;;;     and domain-separated RFC 5869 `HKDF-SHA256` derivation.
;;;
;;; Zero direct FFI imports (layers cleanly over `offheap-data-lane` + `shm-slab-lane`).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address))

(export +oh-hello-flag-aead+
        +oh-hello-flag-0ulp+
        offheap-session-acceptor
        offheap-session-acceptor?
        spawn-offheap-session-acceptor!
        offheap-acceptor-server
        offheap-acceptor-epoch
        offheap-acceptor-stats
        stop-offheap-session-acceptor!
        offheap-peer-session
        offheap-peer-session?
        offheap-session-epoch
        offheap-session-aead?
        offheap-session-client
        offheap-session-src-ring
        offheap-negotiate-peer-session!
        offheap-session-rekey!
        offheap-session-send-u8!
        offheap-session-send-addr!
        offheap-session-flush!
        offheap-session-stats
        close-offheap-peer-session!
        offheap-session-pressure-suppressions
        offheap-session-teardown-fault-count
        reset-offheap-session-teardown-fault-count!)

(defrule (%oh-fx-add! type obj slot delta)
  (let lp ()
    (let* ((cur (:- (struct-atomic-ref type obj slot acquire) :fixnum))
           (nxt (fx+ cur delta)))
      (unless (fx= (:- (struct-atomic-cas! type obj slot cur nxt acquire-release) :fixnum) cur)
        (lp)))))

(def +oh-hello-flag-aead+ 1)
(def %offheap-session-teardown-faults (make-atomic-fxbox 0))
(def (offheap-session-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %offheap-session-teardown-faults (memory-order acquire)))
(def (reset-offheap-session-teardown-fault-count!) => :void
  (atomic-fxbox-set! %offheap-session-teardown-faults 0 (memory-order release)) (void))
(def (%offheap-session-teardown-step! thunk) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %offheap-session-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda () (thunk) (void))))
(def +oh-hello-flag-0ulp+ 2)
(def +u64-max+ #xffffffffffffffff)
(def *oh-pressure-suppressions* (make-atomic-fxbox 0))

(def (offheap-session-pressure-suppressions) => :fixnum
  (atomic-fxbox-ref *oh-pressure-suppressions* (memory-order acquire)))

(defstruct offheap-session-acceptor
  ((ehost         : ensemble-actor-host)
   (actor-name    : :string)
   (dst-ring      : shm-slab-ring)
   (shared-secret : :u8vector)
   (bind-ip       : :string)
   (max-lanes     : :fixnum)
   (require-aead? : :boolean)
   (require-0ulp? : :boolean)
   (auto-recycle? : :boolean)
   (peer-epochs   : :t)     ;; ConcurrentTable[peer-did -> last-accepted-epoch]
   (peer-servers  : :t)     ;; ConcurrentTable[peer-did -> offheap-data-server] (wait-free read)
   (server-list   :- :t)    ;; inline atomic list of `(peer-did . server)` for exact-once close
   (accepted-slot :- :fixnum)
   (rejected-slot :- :fixnum)
   (rekeys-slot   :- :fixnum)
   (thread        : :t)
   (closed-slot   :- :fixnum))
  final: #t)

(def (%acc-close-all-servers! (acc : offheap-session-acceptor)) => :void
  (let ((pairs (:- (struct-atomic-swap! offheap-session-acceptor acc server-list '() acquire-release) :list)))
    (for-each
      (lambda (p)
        (concurrent-table-delete! acc.peer-servers (car p))
        (%offheap-session-teardown-step! (lambda () (close-offheap-data-server! (cdr p)))))
      pairs))
  (void))

(def (%acc-register-server! (acc : offheap-session-acceptor) (pdid : :string) srv) => :void
  ;; Single-owner Actor thread updates `peer-servers` + `server-list` via atomic CAS.
  (concurrent-table-set! acc.peer-servers pdid srv)
  (let cas ()
    (let* ((cur (:- (struct-atomic-ref offheap-session-acceptor acc server-list acquire) :list))
           (kept (let lp ((xs cur) (a '()))
                   (if (null? xs) (reverse a)
                       (if (equal? (caar xs) pdid)
                         (lp (cdr xs) a)
                         (lp (cdr xs) (cons (car xs) a))))))
           (nxt (cons (cons pdid srv) kept)))
      (unless (eq? (struct-atomic-cas! offheap-session-acceptor acc server-list cur nxt acquire-release) cur)
        (cas))))
  (void))

(def (spawn-offheap-session-acceptor! (ehost : ensemble-actor-host)
                                      (dst-ring : shm-slab-ring)
                                      (shared-secret : :u8vector)
                                      actor-name: (aname : :string := "kontinuum-offheap/hello")
                                      bind-ip: (bind-ip : :string := (host-default-loopback-address))
                                      max-lanes: (max-lanes : :fixnum := 8)
                                      require-aead?: (req-aead? : :boolean := #t)
                                      require-0ulp?: (req-0ulp? : :boolean := #t)
                                      auto-recycle-rx?: (auto-rec? : :boolean := #t))
  => offheap-session-acceptor
  (when (< (u8vector-length shared-secret) 16)
    (error "offheap shared-secret must be >= 16 bytes" (u8vector-length shared-secret)))
  (let* ((acc (make-offheap-session-acceptor
                ehost aname dst-ring shared-secret bind-ip max-lanes
                req-aead? req-0ulp? auto-rec?
                (make-concurrent-table 32 equal? equal?-hash)
                (make-concurrent-table 32 equal? equal?-hash)
                '()
                0 0 0
                #f 0))
         (ah (ensemble-host-actor-host ehost))
         (ldid (ensemble-host-did ehost))
         (rdy (make-completion 'oh-acc-rdy))
         (th (spawn-actor
               (lambda ()
                 (actor-local-state)
                 (parameterize ((current-actor-host ah))
                   (ActorHost-register! ah aname)
                   (completion-try-post! rdy #t)
                   (unwind-protect
                     (let ((handle-msg!
                            (lambda (msg)
                              (when (and (fast-rpc-message? msg)
                                         (fx= (fast-rpc-opcode msg) +frpc-op-offheap-lane-hello+)
                                         (fx= (fast-rpc-flags msg) +frpc-flag-req+))
                                (%handle-hello-req! acc ldid msg)))))
                       (let lp ()
                         (let ((msg (mailbox-take-deadline! #f)))
                           (unless (eq? msg 'stop)
                             (handle-msg! msg)
                             (let burst ()
                               (let ((m2 (mailbox-take-nonblocking!)))
                                 (cond
                                  ((eq? m2 mailbox-empty) (lp))
                                  ((eq? m2 'stop) (void))
                                  (else
                                   (handle-msg! m2)
                                   (burst)))))))))
                     (%acc-close-all-servers! acc))))
               '() (list 'kont-oh-hello aname) #f)))
    (completion-wait! rdy)
    (set! (offheap-session-acceptor-thread acc) th)
    acc))

(def (%handle-hello-req! (acc : offheap-session-acceptor) (local-did : :string) (msg : :vector))
  (let-values (((adm? madm? plvl) (mesh-residency-state)))
    (let* ((pdid (fast-rpc-peer-did msg))
           (seq  (fast-rpc-seqno msg))
           (pl   (:- (fast-rpc-payload msg) :vector))
           (ep   (oh-hello-epoch pl))
           (hf   (oh-hello-flags pl))
           (want-nl (oh-hello-n-lanes pl))
           (c-nonce (oh-hello-nonce pl))
           (want-aead? (not (fx= (fxand hf +oh-hello-flag-aead+) 0)))
           (use-aead? (or acc.require-aead? want-aead?))
           (use-0ulp? (or acc.require-0ulp? (not (fx= (fxand hf +oh-hello-flag-0ulp+) 0))))
           (nl (mesh-residency-effective-offheap-lanes want-nl acc.max-lanes adm? madm? plvl)))
      (cond
       ((or (not (mesh-residency-offheap-admissible? adm? madm? plvl)) (fx<= nl 0))
        (%oh-fx-add! offheap-session-acceptor acc rejected-slot 1)
        (atomic-fxbox-fetch-add! *oh-pressure-suppressions* 1 (memory-order relaxed))
        (mesh-residency-governor-record-offheap-suppression!)
        (ensemble-host-reply-fast-rpc!
          acc.ehost msg (encode-fast-rpc-reply-err seq 503 "residency-breaker-open")))
       ((and acc.require-aead? (not want-aead?))
        (%oh-fx-add! offheap-session-acceptor acc rejected-slot 1)
        (ensemble-host-reply-fast-rpc!
          acc.ehost msg (encode-fast-rpc-reply-err seq 403 "aead-required")))
       ((and use-aead? (not (offheap-aead-available?)))
        (%oh-fx-add! offheap-session-acceptor acc rejected-slot 1)
        (ensemble-host-reply-fast-rpc!
          acc.ehost msg (encode-fast-rpc-reply-err seq 503 "aead-unavailable")))
       (else
        ;; Single-owner Actor thread: zero mutex required!
        (let-values (((ok? why srv s-nonce)
                      (let ((cur (concurrent-table-ref acc.peer-epochs pdid 0)))
                        (if (or (<= ep cur) (>= ep +u64-max+))
                          (values #f "stale-rekey-epoch" #f #f)
                          (let* ((sn (offheap-random-bytes 32))
                                 (k32 (if use-aead?
                                        (offheap-derive-session-key
                                          acc.shared-secret ep pdid local-did c-nonce sn)
                                        (make-u8vector 0)))
                                 (old (concurrent-table-ref acc.peer-servers pdid #f))
                                 (bind-err #f)
                                 (nsrv (with-catch
                                         (lambda (e)
                                           (set! bind-err (if (error? e) (error-message e) "bind-exception"))
                                           #f)
                                         (lambda ()
                                           (open-offheap-data-server!
                                             acc.dst-ring bind-ip: acc.bind-ip lanes: nl
                                             key32: k32 require-aead?: use-aead?
                                             require-0ulp?: use-0ulp?
                                             auto-recycle-rx?: acc.auto-recycle?)))))
                            (u8vector-fill! k32 0)
                            (if (not nsrv)
                              (values #f (if (string? bind-err)
                                           (string-append "server-bind-failed: " bind-err)
                                           "server-bind-failed")
                                      #f #f)
                              (begin
                                (when old
                                  (%offheap-session-teardown-step! (lambda () (close-offheap-data-server! old)))
                                  (%oh-fx-add! offheap-session-acceptor acc rekeys-slot 1))
                                (concurrent-table-set! acc.peer-epochs pdid ep)
                                (%acc-register-server! acc pdid nsrv)
                                (values #t "" nsrv sn))))))))
          (if (not ok?)
            (begin
              (%oh-fx-add! offheap-session-acceptor acc rejected-slot 1)
              (ensemble-host-reply-fast-rpc!
                acc.ehost msg (encode-fast-rpc-reply-err seq 409 why)))
            (let* ((rflags (fxior (if use-aead? +oh-hello-flag-aead+ 0)
                                  (if use-0ulp? +oh-hello-flag-0ulp+ 0)))
                   (ports (offheap-server-ports (:- srv offheap-data-server))))
              (%oh-fx-add! offheap-session-acceptor acc accepted-slot 1)
              (ensemble-host-reply-fast-rpc!
                acc.ehost msg
                (encode-fast-rpc-offheap-hello "" ep rflags nl (:- s-nonce :u8vector)
                                               ports acc.bind-ip seq +frpc-flag-reply+))))))))))

(def (offheap-acceptor-server (acc : offheap-session-acceptor) (peer-did : :string))
  (concurrent-table-ref acc.peer-servers peer-did #f))

(def (offheap-acceptor-epoch (acc : offheap-session-acceptor) (peer-did : :string))
  (concurrent-table-ref acc.peer-epochs peer-did 0))

(def (offheap-acceptor-stats (acc : offheap-session-acceptor)) => :list
  `((accepted . ,(:- (struct-atomic-ref offheap-session-acceptor acc accepted-slot acquire) :fixnum))
    (rejected . ,(:- (struct-atomic-ref offheap-session-acceptor acc rejected-slot acquire) :fixnum))
    (rekeys . ,(:- (struct-atomic-ref offheap-session-acceptor acc rekeys-slot acquire) :fixnum))))

(def (stop-offheap-session-acceptor! (acc : offheap-session-acceptor)) => :void
  (when (fx= (:- (struct-atomic-swap! offheap-session-acceptor acc closed-slot 1 acquire-release) :fixnum) 0)
    (when acc.thread
      (%offheap-session-teardown-step! (lambda () (thread-send-fast! acc.thread 'stop)))
      (%offheap-session-teardown-step! (lambda () (host-thread-join! acc.thread 1.0))))
    (%acc-close-all-servers! acc))
  (void))

;; --- Client-Side Negotiated Session Handle (Lock-Free Atomic CAS Snapshot) ---

(defstruct %oh-sess-snap
  ((epoch       : :t)
   (client      : :t)
   (aead?       : :boolean)
   (audit-0ulp? : :boolean))
  final: #t)

(defstruct offheap-peer-session
  ((ehost           : ensemble-actor-host)
   (peer-did        : :string)
   (actor-name      : :string)
   (src-ring        : shm-slab-ring)
   (shared-secret   : :u8vector)
   (n-lanes         : :fixnum)
   (snap            :- :t)       ;; inline atomic `#f | %oh-sess-snap`
   (last-epoch-slot :- :t)
   (last-aead-slot  :- :t)
   (last-0ulp-slot  :- :t)
   (slabs-sent-slot :- :fixnum)
   (bytes-sent-slot :- :fixnum)
   (closed-slot     :- :fixnum))
  final: #t)

(def (offheap-session-epoch (s : offheap-peer-session))
  (let ((sn (struct-atomic-ref offheap-peer-session s snap acquire)))
    (if (%oh-sess-snap? sn)
      (%oh-sess-snap-epoch (:- sn %oh-sess-snap))
      (struct-atomic-ref offheap-peer-session s last-epoch-slot acquire))))

(def (offheap-session-aead? (s : offheap-peer-session)) => :boolean
  (let ((sn (struct-atomic-ref offheap-peer-session s snap acquire)))
    (if (%oh-sess-snap? sn)
      (%oh-sess-snap-aead? (:- sn %oh-sess-snap))
      (and (struct-atomic-ref offheap-peer-session s last-aead-slot acquire) #t))))

(def (offheap-session-client (s : offheap-peer-session))
  (let ((sn (struct-atomic-ref offheap-peer-session s snap acquire)))
    (and (%oh-sess-snap? sn) (%oh-sess-snap-client (:- sn %oh-sess-snap)))))

(def (offheap-session-src-ring (s : offheap-peer-session)) => shm-slab-ring s.src-ring)

(def (%dial-negotiated! (ehost : ensemble-actor-host) (peer-did : :string) (aname : :string)
                        (src-ring : shm-slab-ring) (shared-secret : :u8vector)
                        rekey-epoch (n-lanes : :fixnum)
                        (use-aead? : :boolean) (audit-0ulp? : :boolean))
  (let* ((ldid (ensemble-host-did ehost))
         (c-nonce (offheap-random-bytes 32))
         (hf (fxior (if use-aead? +oh-hello-flag-aead+ 0)
                    (if audit-0ulp? +oh-hello-flag-0ulp+ 0)))
         (rep (ensemble-host-call-fast-rpc!
                ehost peer-did
                (lambda (sq)
                  (encode-fast-rpc-offheap-hello aname rekey-epoch hf n-lanes
                                                 c-nonce '() "" sq +frpc-flag-req+)))))
    (unless (fast-rpc-message? rep)
      (error "offheap-hello transport failure" peer-did rep))
    (when (fx= (fast-rpc-opcode rep) +frpc-op-reply-err+)
      (error "offheap-hello rejected by peer" peer-did (fast-rpc-payload rep)))
    (unless (fx= (fast-rpc-opcode rep) +frpc-op-offheap-lane-hello+)
      (error "unexpected offheap-hello reply opcode" (fast-rpc-opcode rep)))
    (let* ((pl (:- (fast-rpc-payload rep) :vector))
           (s-nonce (oh-hello-nonce pl))
           (ports (oh-hello-ports pl))
           (host (oh-hello-host pl))
           (rf (oh-hello-flags pl))
           (raead? (not (fx= (fxand rf +oh-hello-flag-aead+) 0)))
           (r0ulp? (not (fx= (fxand rf +oh-hello-flag-0ulp+) 0))))
      (when (and use-aead? (not raead?))
        (error "peer attempted plaintext downgrade on offheap-hello" peer-did))
      (let ((k32 (if raead?
                   (offheap-derive-session-key
                     shared-secret rekey-epoch ldid peer-did c-nonce s-nonce)
                   (make-u8vector 0))))
        (dynamic-wind void
          (lambda ()
            (values (connect-offheap-data-client!
                      src-ring ports host-ip: (if (fx> (string-length host) 0) host (host-default-loopback-address))
                      key32: k32 use-aead?: raead? compute-0ulp?: r0ulp?)
                    raead? r0ulp?))
          (lambda () (u8vector-fill! k32 0)))))))

(def (offheap-negotiate-peer-session! (ehost : ensemble-actor-host) (peer-did : :string)
                                      (src-ring : shm-slab-ring) (shared-secret : :u8vector)
                                      actor-name: (aname : :string := "kontinuum-offheap/hello")
                                      rekey-epoch: (epoch : :integer := 1)
                                      lanes: (n-lanes : :fixnum := 4)
                                      require-aead?: (use-aead? : :boolean := #t)
                                      audit-0ulp?: (audit-0ulp? : :boolean := #t))
  => offheap-peer-session
  (let-values (((cli raead? r0ulp?)
                (%dial-negotiated! ehost peer-did aname src-ring shared-secret
                                   epoch n-lanes use-aead? audit-0ulp?)))
    (make-offheap-peer-session
      ehost peer-did aname src-ring shared-secret n-lanes
      (make-%oh-sess-snap epoch cli raead? r0ulp?)
      epoch raead? r0ulp?
      0 0 0)))

;; Rotate ephemeral AES-256-GCM session key via lock-free atomic CAS snapshot.
(def (offheap-session-rekey! (s : offheap-peer-session) new-epoch) => :boolean
  (let ((cur (struct-atomic-ref offheap-peer-session s snap acquire)))
    (unless (%oh-sess-snap? cur)
      (error "offheap session closed" s.peer-did))
    (let* ((csn (:- cur %oh-sess-snap))
           (cur-ep (%oh-sess-snap-epoch csn)))
      (when (or (<= new-epoch cur-ep) (>= new-epoch +u64-max+))
        (error "new rekey epoch must be strictly greater than current" cur-ep new-epoch))
      (let-values (((ncli raead? r0ulp?)
                    (%dial-negotiated! s.ehost s.peer-did s.actor-name s.src-ring
                                       s.shared-secret new-epoch s.n-lanes
                                       (%oh-sess-snap-aead? csn)
                                       (%oh-sess-snap-audit-0ulp? csn))))
        (let ((nxt (make-%oh-sess-snap new-epoch ncli raead? r0ulp?)))
          (if (eq? (struct-atomic-cas! offheap-peer-session s snap cur nxt acquire-release) cur)
            (begin
              (struct-atomic-set! offheap-peer-session s last-epoch-slot new-epoch release)
              (struct-atomic-set! offheap-peer-session s last-aead-slot raead? release)
              (struct-atomic-set! offheap-peer-session s last-0ulp-slot r0ulp? release)
              (let ((old (%oh-sess-snap-client csn)))
                (when old (%offheap-session-teardown-step! (lambda () (close-offheap-data-client! old)))))
              #t)
            (begin
              ;; Session closed or concurrently rekeyed mid-dial: immediately close candidate (0 leak).
              (%offheap-session-teardown-step! (lambda () (close-offheap-data-client! ncli)))
              (error "offheap session closed or concurrently rekeyed" s.peer-did new-epoch))))))))

(def (offheap-session-send-u8! (s : offheap-peer-session) (u8 : :u8vector)
                               stream-id: (stream-id : :fixnum := 1)
                               block-idx: (block-idx : :fixnum := 0)) => :boolean
  (let-values (((adm? madm? plvl) (mesh-residency-state)))
    (if (not (mesh-residency-offheap-admissible? adm? madm? plvl))
      (begin
        (atomic-fxbox-fetch-add! *oh-pressure-suppressions* 1 (memory-order relaxed))
        (mesh-residency-governor-record-offheap-suppression!)
        #f)
      (let ((raw-sn (struct-atomic-ref offheap-peer-session s snap acquire)))
        (and (fx= (:- (struct-atomic-ref offheap-peer-session s closed-slot acquire) :fixnum) 0)
             (%oh-sess-snap? raw-sn)
             (let* ((sn (:- raw-sn %oh-sess-snap))
                    (blen (u8vector-length u8)))
               (and (fx<= blen (shm-slab-ring-slot-bytes s.src-ring))
                    (let ((d (shm-ring-publish-bytes! s.src-ring u8 stream-id: stream-id
                                                      block-idx: block-idx
                                                      audit-0ulp?: (%oh-sess-snap-audit-0ulp? sn))))
                      (and (vector? d)
                           (let ((rec (make-u64vector 4))
                                 (sl (shm-desc-slot-idx d)))
                             (u64vector-set! rec 0 (shm-desc-epoch d))
                             (u64vector-set! rec 1 (bitwise-ior (arithmetic-shift sl 32) blen))
                             (u64vector-set! rec 2 (shm-desc-digest64 d))
                             (u64vector-set! rec 3 block-idx)
                             (let ((ok? (fx= (offheap-client-send-batch!
                                               (:- (%oh-sess-snap-client sn) offheap-data-client) 1 rec
                                               stream-id: stream-id auto-recycle?: #t) 1)))
                               (if ok?
                                 (begin
                                   (%oh-fx-add! offheap-peer-session s slabs-sent-slot 1)
                                   (%oh-fx-add! offheap-peer-session s bytes-sent-slot blen)
                                   #t)
                                 (begin (shm-ring-try-recycle! s.src-ring sl) #f)))))))))))))

(def (offheap-session-send-addr! (s : offheap-peer-session) src-addr (total-bytes : :fixnum)
                                 stream-id: (stream-id : :fixnum := 1)
                                 base-block-idx: (b0 : :fixnum := 0)) => :fixnum
  (let-values (((adm? madm? plvl) (mesh-residency-state)))
    (let ((raw-sn (struct-atomic-ref offheap-peer-session s snap acquire)))
      (cond
       ((not (mesh-residency-offheap-admissible? adm? madm? plvl))
        (atomic-fxbox-fetch-add! *oh-pressure-suppressions* 1 (memory-order relaxed))
        (mesh-residency-governor-record-offheap-suppression!)
        0)
       ((or (not (fx= (:- (struct-atomic-ref offheap-peer-session s closed-slot acquire) :fixnum) 0))
            (not (%oh-sess-snap? raw-sn))
            (fx<= total-bytes 0))
        0)
       (else
        (let* ((sn  (:- raw-sn %oh-sess-snap))
               (cap (shm-slab-ring-slot-bytes s.src-ring))
               (nch (quotient (+ total-bytes cap -1) cap))
               (rec (make-u64vector (fx* nch 4)))
               (scr (make-u64vector 2)))
          (let ((recycle-prior!
                 (lambda (count)
                   (do ((j 0 (fx+ j 1))) ((fx= j count))
                     (shm-ring-try-recycle! s.src-ring
                       (:- (bitwise-and (arithmetic-shift (u64vector-ref rec (fx+ (fx* j 4) 1)) -32) #xffffffff) :fixnum))))))
            (:-
              (let lp ((i 0) (off 0))
                (if (fx>= i nch)
                  (let ((sent (offheap-client-send-batch!
                                (:- (%oh-sess-snap-client sn) offheap-data-client) nch rec
                                stream-id: stream-id auto-recycle?: #t)))
                    (when (fx> sent 0)
                      (%oh-fx-add! offheap-peer-session s slabs-sent-slot sent)
                      (%oh-fx-add! offheap-peer-session s bytes-sent-slot total-bytes))
                    sent)
                  (let-values (((sl ep) (shm-ring-acquire-write! s.src-ring scr)))
                    (if (not sl)
                      (begin (recycle-prior! i) 0)
                      (let* ((clen (min cap (fx- total-bytes off)))
                             (bidx (fx+ b0 i))
                             (dig (shm-ring-copy-from-addr-seal!
                                    s.src-ring (:- sl :fixnum) ep (+ src-addr off) clen
                                    stream-id: stream-id block-idx: bidx
                                    audit-0ulp?: (%oh-sess-snap-audit-0ulp? sn) scratch: scr)))
                        (if (not dig)
                          (begin
                            (shm-ring-abort-write! s.src-ring (:- sl :fixnum) ep)
                            (recycle-prior! i)
                            0)
                          (let ((k (fx* i 4)))
                            (u64vector-set! rec k ep)
                            (u64vector-set! rec (fx+ k 1) (bitwise-ior (arithmetic-shift (:- sl :fixnum) 32) clen))
                            (u64vector-set! rec (fx+ k 2) dig)
                            (u64vector-set! rec (fx+ k 3) bidx)
                            (lp (fx+ i 1) (fx+ off clen)))))))))
              :fixnum))))))))

(def (offheap-session-flush! (s : offheap-peer-session)
                             timeout-ms: (timeout-ms : :fixnum := 10000)) => :boolean
  (let ((raw-sn (struct-atomic-ref offheap-peer-session s snap acquire)))
    (and (fx= (:- (struct-atomic-ref offheap-peer-session s closed-slot acquire) :fixnum) 0)
         (%oh-sess-snap? raw-sn)
         (offheap-client-flush!
           (:- (%oh-sess-snap-client (:- raw-sn %oh-sess-snap)) offheap-data-client)
           timeout-ms: timeout-ms))))

(def (offheap-session-stats (s : offheap-peer-session)) => :list
  (let ((raw-sn (struct-atomic-ref offheap-peer-session s snap acquire)))
    `((epoch . ,(offheap-session-epoch s))
      (aead . ,(offheap-session-aead? s))
      (audit-0ulp . ,(if (%oh-sess-snap? raw-sn)
                       (%oh-sess-snap-audit-0ulp? (:- raw-sn %oh-sess-snap))
                       (and (struct-atomic-ref offheap-peer-session s last-0ulp-slot acquire) #t)))
      (slabs-sent . ,(:- (struct-atomic-ref offheap-peer-session s slabs-sent-slot acquire) :fixnum))
      (bytes-sent . ,(:- (struct-atomic-ref offheap-peer-session s bytes-sent-slot acquire) :fixnum))
      (client . ,(if (and (%oh-sess-snap? raw-sn)
                          (fx= (:- (struct-atomic-ref offheap-peer-session s closed-slot acquire) :fixnum) 0))
                   (offheap-client-stats
                     (:- (%oh-sess-snap-client (:- raw-sn %oh-sess-snap)) offheap-data-client))
                   '())))))

(def (close-offheap-peer-session! (s : offheap-peer-session)) => :void
  (struct-atomic-fx-set! offheap-peer-session s closed-slot 1 release)
  (let ((old (struct-atomic-swap! offheap-peer-session s snap #f acquire-release)))
    (when (%oh-sess-snap? old)
      (let ((cli (%oh-sess-snap-client (:- old %oh-sess-snap))))
        (when cli
          (%offheap-session-teardown-step! (lambda () (close-offheap-data-client! cli)))))))
  (void))
