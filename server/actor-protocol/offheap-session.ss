;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Authenticated Lane-0 `HKDF-SHA256` Off-Heap Session Negotiation & Zero-GC
;;; Bulk Slab Streamer (`server/actor-protocol/offheap-session.ss`, Lever H8b).
;;;
;;; Negotiates ephemeral 32-byte `AES-256-GCM` keys via 1-RTT Bit-30 opcode-11
;;; (`OFFHEAP_LANE_HELLO`) over authenticated Ed25519 DID/UCAN mTLS Lane 0,
;;; enforcing strict per-peer monotonic `rekey-epoch` (replay/stale rejection)
;;; and domain-separated RFC 5869 `HKDF-SHA256` derivation bound to
;;; `(shared-secret, epoch, client-did, server-did, client-nonce, server-nonce)`.
;;;
;;; Zero direct FFI imports (layers cleanly over `offheap-data-lane` + `shm-slab-lane`).
;;; Grounded in `ActorOffheapSessionAndParallelAuditSafety.lean` (10/10) & CBMC (7/7).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/mutex-guard
        :std/sync/threads
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/server/actor-protocol/fast-rpc-codec
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/shm-slab-lane
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane)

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
        offheap-session-pressure-suppressions)

(def +oh-hello-flag-aead+ 1)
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
   (mu            : :mutex)
   (peer-epochs   : :t)     ;; ConcurrentTable[peer-did -> last-accepted-epoch]
   (peer-servers  : :t)     ;; hash[peer-did -> offheap-data-server]
   (accepted-b    : :t)
   (rejected-b    : :t)
   (rekeys-b      : :t)
   (thread        : :t)
   (closed-b      : :t))
  final: #t)

(def (spawn-offheap-session-acceptor! (ehost : ensemble-actor-host)
                                      (dst-ring : shm-slab-ring)
                                      (shared-secret : :u8vector)
                                      actor-name: (aname : :string := "kontinuum-offheap/hello")
                                      bind-ip: (bind-ip : :string := "127.0.0.1")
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
                (make-mutex 'kont-oh-acceptor)
                (make-concurrent-table 32 equal? equal?-hash)
                (make-hash-table)
                (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                #f (make-atomic-fxbox 0)))
         (ah (ensemble-host-actor-host ehost))
         (ldid (ensemble-host-did ehost))
         (rdy (make-completion 'oh-acc-rdy))
         (th (spawn-actor
               (lambda ()
                 (actor-local-state)
                 (parameterize ((current-actor-host ah))
                   (ActorHost-register! ah aname)
                   (completion-try-post! rdy #t)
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
                                 (burst)))))))))))
               '() (list 'kont-oh-hello aname) #f)))
    (completion-wait! rdy)
    (set! (offheap-session-acceptor-thread acc) th)
    acc))

(def (%handle-hello-req! (acc : offheap-session-acceptor) (local-did : :string) (msg : :vector))
  (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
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
        (atomic-fxbox-fetch-add! acc.rejected-b 1 (memory-order relaxed))
        (atomic-fxbox-fetch-add! *oh-pressure-suppressions* 1 (memory-order relaxed))
        (mesh-residency-governor-record-offheap-suppression!)
        (ensemble-host-reply-fast-rpc!
          acc.ehost msg (encode-fast-rpc-reply-err seq 503 "residency-breaker-open")))
       ((and acc.require-aead? (not want-aead?))
        (atomic-fxbox-fetch-add! acc.rejected-b 1 (memory-order relaxed))
        (ensemble-host-reply-fast-rpc!
          acc.ehost msg (encode-fast-rpc-reply-err seq 403 "aead-required")))
       ((and use-aead? (not (offheap-aead-available?)))
        (atomic-fxbox-fetch-add! acc.rejected-b 1 (memory-order relaxed))
        (ensemble-host-reply-fast-rpc!
          acc.ehost msg (encode-fast-rpc-reply-err seq 503 "aead-unavailable")))
       (else
        (let-values (((ok? why srv s-nonce)
                      (do-with-lock acc.mu
                        (let ((cur (concurrent-table-ref acc.peer-epochs pdid 0)))
                          (if (or (<= ep cur) (>= ep +u64-max+))
                            (values #f "stale-rekey-epoch" #f #f)
                            (let* ((sn (offheap-random-bytes 32))
                                   (k32 (if use-aead?
                                          (offheap-derive-session-key
                                            acc.shared-secret ep pdid local-did c-nonce sn)
                                          (make-u8vector 0)))
                                   (old (hash-get acc.peer-servers pdid))
                                   (nsrv (with-catch (lambda (_) #f)
                                           (lambda ()
                                             (open-offheap-data-server!
                                               acc.dst-ring bind-ip: acc.bind-ip lanes: nl
                                               key32: k32 require-aead?: use-aead?
                                               require-0ulp?: use-0ulp?
                                               auto-recycle-rx?: acc.auto-recycle?)))))
                              ;; Zero derived stack key vector immediately after C11 copies it.
                              (u8vector-fill! k32 0)
                              (if (not nsrv)
                                (values #f "server-bind-failed" #f #f)
                                (begin
                                  (when old
                                    (with-catch void (lambda () (close-offheap-data-server! old)))
                                    (atomic-fxbox-fetch-add! acc.rekeys-b 1 (memory-order relaxed)))
                                  (concurrent-table-set! acc.peer-epochs pdid ep)
                                  (hash-put! acc.peer-servers pdid nsrv)
                                  (values #t "" nsrv sn)))))))))
          (if (not ok?)
            (begin
              (atomic-fxbox-fetch-add! acc.rejected-b 1 (memory-order relaxed))
              (ensemble-host-reply-fast-rpc!
                acc.ehost msg (encode-fast-rpc-reply-err seq 409 why)))
            (let* ((rflags (fxior (if use-aead? +oh-hello-flag-aead+ 0)
                                  (if use-0ulp? +oh-hello-flag-0ulp+ 0)))
                   (ports (offheap-server-ports (:- srv offheap-data-server))))
              (atomic-fxbox-fetch-add! acc.accepted-b 1 (memory-order relaxed))
              (ensemble-host-reply-fast-rpc!
                acc.ehost msg
                (encode-fast-rpc-offheap-hello "" ep rflags nl (:- s-nonce :u8vector)
                                               ports acc.bind-ip seq +frpc-flag-reply+))))))))))

(def (offheap-acceptor-server (acc : offheap-session-acceptor) (peer-did : :string))
  (do-with-lock acc.mu (hash-get acc.peer-servers peer-did)))

(def (offheap-acceptor-epoch (acc : offheap-session-acceptor) (peer-did : :string))
  (concurrent-table-ref acc.peer-epochs peer-did 0))

(def (offheap-acceptor-stats (acc : offheap-session-acceptor)) => :list
  `((accepted . ,(atomic-fxbox-ref acc.accepted-b (memory-order acquire)))
    (rejected . ,(atomic-fxbox-ref acc.rejected-b (memory-order acquire)))
    (rekeys . ,(atomic-fxbox-ref acc.rekeys-b (memory-order acquire)))))

(def (stop-offheap-session-acceptor! (acc : offheap-session-acceptor)) => :void
  (when (fx= (atomic-fxbox-swap! acc.closed-b 1 (memory-order acquire-release)) 0)
    (when acc.thread
      (with-catch void (lambda () (thread-send-fast! acc.thread 'stop)))
      (with-catch void (lambda () (thread-join! acc.thread 1.0))))
    (do-with-lock acc.mu
      (hash-for-each
        (lambda (_k s) (with-catch void (lambda () (close-offheap-data-server! s))))
        acc.peer-servers)
      (hash-clear! acc.peer-servers)))
  (void))

;; --- Client-Side Negotiated Session Handle ---

(defstruct offheap-peer-session
  ((ehost         : ensemble-actor-host)
   (peer-did      : :string)
   (actor-name    : :string)
   (src-ring      : shm-slab-ring)
   (shared-secret : :u8vector)
   (n-lanes       : :fixnum)
   (aead?         : :boolean)
   (audit-0ulp?   : :boolean)
   (epoch         : :t)
   (client        : :t)
   (mu            : :mutex)
   (slabs-sent-b  : :t)
   (bytes-sent-b  : :t)
   (closed-b      : :t))
  final: #t)

(def (offheap-session-epoch (s : offheap-peer-session)) s.epoch)
(def (offheap-session-aead? (s : offheap-peer-session)) => :boolean s.aead?)
(def (offheap-session-client (s : offheap-peer-session)) s.client)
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
                      src-ring ports host-ip: (if (fx> (string-length host) 0) host "127.0.0.1")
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
      ehost peer-did aname src-ring shared-secret n-lanes raead? r0ulp? epoch cli
      (make-mutex 'kont-oh-cli-sess)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

;; Rotate ephemeral AES-256-GCM session key under a strictly higher `new-epoch`.
(def (offheap-session-rekey! (s : offheap-peer-session) new-epoch) => :boolean
  (do-with-lock s.mu
    (when (or (<= new-epoch s.epoch) (>= new-epoch +u64-max+))
      (error "new rekey epoch must be strictly greater than current" s.epoch new-epoch))
    (let-values (((ncli raead? r0ulp?)
                  (%dial-negotiated! s.ehost s.peer-did s.actor-name s.src-ring
                                     s.shared-secret new-epoch s.n-lanes s.aead? s.audit-0ulp?)))
      (let ((old s.client))
        (set! s.client ncli)
        (set! s.epoch new-epoch)
        (set! s.aead? raead?)
        (set! s.audit-0ulp? r0ulp?)
        (when old (with-catch void (lambda () (close-offheap-data-client! old)))))
      #t)))

(def (offheap-session-send-u8! (s : offheap-peer-session) (u8 : :u8vector)
                               stream-id: (stream-id : :fixnum := 1)
                               block-idx: (block-idx : :fixnum := 0)) => :boolean
  (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
    (if (not (mesh-residency-offheap-admissible? adm? madm? plvl))
      (begin
        (atomic-fxbox-fetch-add! *oh-pressure-suppressions* 1 (memory-order relaxed))
        (mesh-residency-governor-record-offheap-suppression!)
        #f)
      (and (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0)
           (let ((blen (u8vector-length u8)))
             (and (fx<= blen (shm-slab-ring-slot-bytes s.src-ring))
                  (let ((d (shm-ring-publish-bytes! s.src-ring u8 stream-id: stream-id
                                                    block-idx: block-idx audit-0ulp?: s.audit-0ulp?)))
                    (and (vector? d)
                         (let ((rec (make-u64vector 4))
                               (sl (shm-desc-slot-idx d)))
                           (u64vector-set! rec 0 (shm-desc-epoch d))
                           (u64vector-set! rec 1 (bitwise-ior (arithmetic-shift sl 32) blen))
                           (u64vector-set! rec 2 (shm-desc-digest64 d))
                           (u64vector-set! rec 3 block-idx)
                           (let ((ok? (fx= (offheap-client-send-batch!
                                             (:- s.client offheap-data-client) 1 rec
                                             stream-id: stream-id auto-recycle?: #t) 1)))
                             (if ok?
                               (begin
                                 (atomic-fxbox-fetch-add! s.slabs-sent-b 1 (memory-order relaxed))
                                 (atomic-fxbox-fetch-add! s.bytes-sent-b blen (memory-order relaxed))
                                 #t)
                               (begin (shm-ring-try-recycle! s.src-ring sl) #f))))))))))))

;; Literal 0-B Gambit GC heap multi-slab streamer from raw off-heap address
;; (e.g. contiguous `ADR-0074` `(gate|up|down)` expert slab or Metal staging ptr!).
;; Enforces fail-closed breaker gating AND complete `0..i-1` slot recycling on
;; mid-loop `shm-ring-copy-from-addr-seal!` failure (`RT-185`).
(def (offheap-session-send-addr! (s : offheap-peer-session) src-addr (total-bytes : :fixnum)
                                 stream-id: (stream-id : :fixnum := 1)
                                 base-block-idx: (b0 : :fixnum := 0)) => :fixnum
  (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
    (cond
     ((not (mesh-residency-offheap-admissible? adm? madm? plvl))
      (atomic-fxbox-fetch-add! *oh-pressure-suppressions* 1 (memory-order relaxed))
      (mesh-residency-governor-record-offheap-suppression!)
      0)
     ((or (not (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0))
          (fx<= total-bytes 0))
      0)
     (else
      (let* ((cap (shm-slab-ring-slot-bytes s.src-ring))
             (nch (quotient (+ total-bytes cap -1) cap))
             (rec (make-u64vector (fx* nch 4)))
             (scr (make-u64vector 2)))
        (let ((recycle-prior!
               (lambda (count)
                 (do ((j 0 (fx+ j 1))) ((fx= j count))
                   (shm-ring-try-recycle! s.src-ring
                     (:- (bitwise-and (arithmetic-shift (u64vector-ref rec (fx+ (fx* j 4) 1)) -32) #xffffffff) :fixnum))))))
          (let lp ((i 0) (off 0))
            (if (fx>= i nch)
              (let ((sent (offheap-client-send-batch!
                            (:- s.client offheap-data-client) nch rec
                            stream-id: stream-id auto-recycle?: #t)))
                (when (fx> sent 0)
                  (atomic-fxbox-fetch-add! s.slabs-sent-b sent (memory-order relaxed))
                  (atomic-fxbox-fetch-add! s.bytes-sent-b total-bytes (memory-order relaxed)))
                sent)
              (let-values (((sl ep) (shm-ring-acquire-write! s.src-ring scr)))
                (if (not sl)
                  (begin (recycle-prior! i) 0)
                  (let* ((clen (min cap (fx- total-bytes off)))
                         (bidx (fx+ b0 i))
                         (dig (shm-ring-copy-from-addr-seal!
                                s.src-ring (:- sl :fixnum) ep (+ src-addr off) clen
                                stream-id: stream-id block-idx: bidx
                                audit-0ulp?: s.audit-0ulp? scratch: scr)))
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
                        (lp (fx+ i 1) (fx+ off clen)))))))))))))))

(def (offheap-session-flush! (s : offheap-peer-session)
                             timeout-ms: (timeout-ms : :fixnum := 10000)) => :boolean
  (and (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0)
       (offheap-client-flush! (:- s.client offheap-data-client) timeout-ms: timeout-ms)))

(def (offheap-session-stats (s : offheap-peer-session)) => :list
  `((epoch . ,s.epoch)
    (aead . ,s.aead?)
    (audit-0ulp . ,s.audit-0ulp?)
    (slabs-sent . ,(atomic-fxbox-ref s.slabs-sent-b (memory-order acquire)))
    (bytes-sent . ,(atomic-fxbox-ref s.bytes-sent-b (memory-order acquire)))
    (client . ,(if (and s.client (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0))
                 (offheap-client-stats (:- s.client offheap-data-client))
                 '()))))

(def (close-offheap-peer-session! (s : offheap-peer-session)) => :void
  (when (fx= (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release)) 0)
    (do-with-lock s.mu
      (when s.client
        (with-catch void (lambda () (close-offheap-data-client! s.client)))
        (set! s.client #f))))
  (void))
