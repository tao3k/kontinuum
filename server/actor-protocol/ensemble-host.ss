;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Gerbil `ActorHost` over `:std/ensemble/network` + `:std/actor/serde`
;;; (`server/actor-protocol/ensemble-host.ss`, `KontinuumDistributedActorCluster`):
;;;   - Implements Gerbil's official `interface ActorHost` (`name`, `register!`,
;;;     `lookup`, `send!`, `send-reply!`, `broadcast!`) directly over
;;;     `:std/ensemble/network` (Ed25519 DID + UCAN capability chains + Mutual TLS
;;;     + persistent full-duplex framed streams).
;;;   - Carries binary DAG-marshaled `:std/actor` `Envelope` frames
;;;     (`[4-byte big-endian len][marshal-envelope bytes]`) with ZERO JSON,
;;;     ZERO HTTP inter-node hops, and ZERO `thread-sleep!` polling.
;;;   - Ephemeral caller threads calling `actor-call` / `->>` on a remote `Handle`
;;;     automatically receive replies back into their native Gambit mailbox via
;;;     ephemeral `"__reply/<seq>"` reply handles.

(import :std/actor
        :std/actor/serde
        :std/error
        :std/interface
        :std/io
        :std/net/address
        :std/sync/atomic
        :std/sync/mutex-guard
        :std/sync/threads
        :std/time/timeout
        :std/ensemble/network
        :std/ensemble/ucan/interface)

(export proto:/kontinuum-actor-wire
        ensemble-actor-host
        ensemble-actor-host?
        open-ensemble-actor-host
        ensemble-host-actor-host
        ensemble-host-did
        ensemble-host-listen!
        ensemble-host-connect!
        ensemble-host-disconnect-peer!
        ensemble-host-register-peer-addrs!
        ensemble-host-set-disconnect-hook!
        ensemble-host-stats
        ensemble-host-close!
        peer-disconnected-reply?
        peer-disconnected-did)

(def proto:/kontinuum-actor-wire "/tao3k/kontinuum/actor-envelope/v1")
(def max-wire-frame-bytes 16777216) ;; 16 MiB safety cap per binary Envelope

(defstruct peer-channel
  ((peer-did : :string)
   (stream   : Stream)
   (reader   : Reader)
   (writer   : Writer)
   (write-mu : :mutex)
   (closed-b : :t)) ;; atomic-fxbox 0=open, 1=closed
  final: #t)

(defstruct ensemble-actor-host
  ((did             : :string)
   (network         : Network)
   (mu              : :mutex)
   (local-actors       :~ hash-table?) ;; actor-name -> thread
   (reply-waiters      :~ hash-table?) ;; "__reply/<seq>" -> #(thread peer-did seqno protocol dest-handle)
   (peer-channels      :~ hash-table?) ;; peer-did -> peer-channel
   (peer-addrs         :~ hash-table?) ;; peer-did -> (list Address ...)
   (reply-seq          : :t)           ;; atomic-fxbox
   (frames-sent        : :t)           ;; atomic-fxbox
   (frames-recv        : :t)           ;; atomic-fxbox
   (bytes-sent         : :t)           ;; atomic-fxbox
   (bytes-recv         : :t)           ;; atomic-fxbox
   (disconnect-wakeups : :t)           ;; atomic-fxbox: blocked RPC waiters woken on peer crash/EOF
   (disconnect-hook    : :t)           ;; #f or (lambda (peer-did) ...)
   (closed-b           : :t)           ;; atomic-fxbox
   (host-iface         : :t))          ;; cached ActorHost interface instance
  final: #t)

(def (peer-disconnected-reply? msg)
  => :boolean
  (and (pair? msg) (eq? (car msg) '__kont_peer_disconnected) (pair? (cdr msg))))

(def (peer-disconnected-did msg)
  => :string
  (let ((d (and (pair? msg) (pair? (cdr msg)) (cadr msg))))
    (if (string? d) (:- d :string) "")))

;; Lossless proper-list codec for dotted pairs (alists) over `:std/actor/serde`:
;; Gerbil `:std/serde/unmarshal` parses proper lists, vectors, symbols, strings,
;; numbers, booleans, and u8vectors natively, while dotted pairs (`(a . b)`) emit
;; an unregistered tag. Encode dotted pairs cleanly as `(__kont_pair a b)` on wire.
(def (proper-list? x)
  (let lp ((cur x))
    (cond
     ((null? cur) #t)
     ((pair? cur) (lp (cdr cur)))
     (else #f))))

(def (wire-encode-value v)
  (cond
   ((null? v) '())
   ((pair? v)
    (if (proper-list? v)
      (map wire-encode-value v)
      (list '__kont_pair (wire-encode-value (car v)) (wire-encode-value (cdr v)))))
   ((vector? v)
    (let* ((n (vector-length v))
           (out (make-vector n)))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! out i (wire-encode-value (vector-ref v i)))
          (lp (fx+ i 1))))
      out))
   (else v)))

(def (wire-decode-value v)
  (cond
   ((null? v) '())
   ((pair? v)
    (if (and (eq? (car v) '__kont_pair)
             (pair? (cdr v))
             (pair? (cddr v))
             (null? (cdddr v)))
      (cons (wire-decode-value (cadr v))
            (wire-decode-value (caddr v)))
      (map wire-decode-value v)))
   ((vector? v)
    (let* ((n (vector-length v))
           (out (make-vector n)))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! out i (wire-decode-value (vector-ref v i)))
          (lp (fx+ i 1))))
      out))
   (else v)))

;; Encode `[4-byte big-endian length][payload]` into one contiguous u8vector.
(def (encode-framed-envelope (env : Envelope))
  => :u8vector
  (let* ((safe-env (Envelope source:   env.source
                             dest:     env.dest
                             message:  (wire-encode-value env.message)
                             protocol: env.protocol
                             continue: env.continue
                             options:  env.options))
         (payload (marshal-envelope safe-env))
         (len (u8vector-length payload)))
    (when (or (fx<= len 0) (fx> len max-wire-frame-bytes))
      (error "wire envelope length out of bounds" len))
    (let ((frame (make-u8vector (fx+ 4 len))))
      (u8vector-set! frame 0 (fxand (fxarithmetic-shift-right len 24) #xff))
      (u8vector-set! frame 1 (fxand (fxarithmetic-shift-right len 16) #xff))
      (u8vector-set! frame 2 (fxand (fxarithmetic-shift-right len 8) #xff))
      (u8vector-set! frame 3 (fxand len #xff))
      (subu8vector-move! payload 0 len frame 4)
      frame)))

;; Read exact `len` bytes from `reader`, returning `#f` on clean EOF at boundary.
(def (read-exact-or-eof (reader : Reader) (buf : :u8vector) (len : :fixnum))
  => :boolean
  (let ((n0 (Reader-read reader buf 0 len 0)))
    (cond
     ((fx= n0 0) #f)
     ((fx= n0 len) #t)
     (else
      (let ((rem (fx- len n0)))
        (Reader-read reader buf n0 len rem)
        #t)))))

(def (decode-u32-be (hdr : :u8vector))
  => :fixnum
  (fxior (fxarithmetic-shift-left (u8vector-ref hdr 0) 24)
         (fxarithmetic-shift-left (u8vector-ref hdr 1) 16)
         (fxarithmetic-shift-left (u8vector-ref hdr 2) 8)
         (u8vector-ref hdr 3)))

(def (dispatch-inbound-envelope! (self : ensemble-actor-host) (env : Envelope))
  => :void
  (using (h self :- ensemble-actor-host)
    (let ((dest env.dest))
      (when (Handle? dest)
        (using (dh dest :- Handle)
          (let ((target-th
                 (do-with-lock h.mu
                   (or (hash-get h.local-actors dh.actor)
                       (let ((entry (hash-get h.reply-waiters dh.actor)))
                         (when entry
                           ;; Consume one-shot ephemeral reply route unless continuation continues
                           (unless (and env.options (Options-continue env.options))
                             (hash-remove! h.reply-waiters dh.actor)))
                         (and entry (vector-ref entry 0)))))))
            (when target-th
              (thread-send-fast! target-th env))))))))

;; Event-driven peer disconnect wakeup (`CrashResilientDistributedRace.lean::disconnect_wakes_all_blocked_peer_waiters`):
;; Immediately wake every blocked `actor-call` waiter targeting `peer-did` (or all
;; waiters when `peer-did` is `#f` on host shutdown) so a `SIGKILL`'d worker fails
;; fast in sub-milliseconds rather than hanging until the 30s RPC timeout.
(def (wake-peer-waiters-on-disconnect! (self : ensemble-actor-host) (peer-did :? :string))
  => :void
  (using (h self :- ensemble-actor-host)
    (let ((woken
           (do-with-lock h.mu
             (let ((acc '()))
               (hash-for-each
                 (lambda (rname entry)
                   (when (or (not peer-did) (equal? (vector-ref entry 1) peer-did))
                     (set! acc (cons (cons rname entry) acc))))
                 h.reply-waiters)
               (for-each (lambda (p) (hash-remove! h.reply-waiters (car p))) acc)
               acc))))
      (for-each
        (lambda (p)
          (let* ((rname     (car p))
                 (entry     (cdr p))
                 (target-th (vector-ref entry 0))
                 (dead-did  (vector-ref entry 1))
                 (req-seqno (vector-ref entry 2))
                 (proto     (vector-ref entry 3))
                 (dest-h    (vector-ref entry 4)))
            (when (and target-th req-seqno)
              (atomic-fxbox-fetch-add! h.disconnect-wakeups 1 (memory-order relaxed))
              (with-catch void
                (lambda ()
                  (thread-send-fast! target-th
                    (Envelope source:   dest-h
                              dest:     (Handle h.did rname)
                              message:  (list '__kont_peer_disconnected dead-did)
                              protocol: proto
                              continue: req-seqno
                              options:  #f)))))))
        woken))))

(def (remove-peer-channel! (self : ensemble-actor-host) (ch : peer-channel))
  => :void
  (using ((h self :- ensemble-actor-host)
          (c ch :- peer-channel))
    (let ((hook #f)
          (removed? #f))
      (do-with-lock h.mu
        (when (eq? (hash-get h.peer-channels c.peer-did) c)
          (hash-remove! h.peer-channels c.peer-did)
          (set! removed? #t)
          (set! hook h.disconnect-hook)))
      (atomic-fxbox-set! c.closed-b 1 (memory-order release))
      (when removed?
        (wake-peer-waiters-on-disconnect! h c.peer-did))
      (when (and removed? hook (fx= (atomic-fxbox-ref h.closed-b (memory-order acquire)) 0))
        (spawn/name (list 'kont-peer-down c.peer-did)
          (lambda () (with-catch void (lambda () (hook c.peer-did)))))))))

(def (install-peer-stream! (self : ensemble-actor-host) (peer-did : :string) (stream : Stream))
  => peer-channel
  (using (h self :- ensemble-actor-host)
    (let* ((ch (make-peer-channel peer-did
                                  stream
                                  (Stream-reader stream)
                                  (Stream-writer stream)
                                  (make-mutex (list 'kont-wire-w peer-did))
                                  (make-atomic-fxbox 0))))
      (do-with-lock h.mu
        (hash-put! h.peer-channels peer-did ch))
      (spawn/name (list 'kont-wire-rx peer-did)
        (lambda ()
          (let ((hdr (make-u8vector 4)))
            (with-catch
             (lambda (_e)
               (remove-peer-channel! h ch)
               (with-catch void (lambda () (Stream-close stream))))
             (lambda ()
               (let loop ()
                 (when (read-exact-or-eof (peer-channel-reader ch) hdr 4)
                   (let ((len (decode-u32-be hdr)))
                     (when (or (fx<= len 0) (fx> len max-wire-frame-bytes))
                       (error "invalid inbound actor frame length" len))
                     (let ((buf (make-u8vector len)))
                       (when (read-exact-or-eof (peer-channel-reader ch) buf len)
                         (atomic-fxbox-fetch-add! h.frames-recv 1 (memory-order relaxed))
                         (atomic-fxbox-fetch-add! h.bytes-recv (fx+ 4 len) (memory-order relaxed))
                         (let* ((raw-env (unmarshal-envelope buf))
                                (env (Envelope source:   (Envelope-source raw-env)
                                               dest:     (Envelope-dest raw-env)
                                               message:  (wire-decode-value (Envelope-message raw-env))
                                               protocol: (Envelope-protocol raw-env)
                                               continue: (Envelope-continue raw-env)
                                               options:  (Envelope-options raw-env))))
                           (dispatch-inbound-envelope! h env))
                         (loop))))))
               (remove-peer-channel! h ch))))))
      ch)))

(def (write-envelope-to-channel! (self : ensemble-actor-host)
                                 (ch : peer-channel)
                                 (env : Envelope))
  => :void
  (using ((h self :- ensemble-actor-host)
          (c ch :- peer-channel))
    (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
      (error "peer channel closed" c.peer-did))
    (let ((frame (encode-framed-envelope env)))
      (with-catch
       (lambda (e)
         (remove-peer-channel! h c)
         (raise e))
       (lambda ()
         (do-with-lock c.write-mu
           (Writer-write c.writer frame 0 (u8vector-length frame)))
         (atomic-fxbox-fetch-add! h.frames-sent 1 (memory-order relaxed))
         (atomic-fxbox-fetch-add! h.bytes-sent (u8vector-length frame) (memory-order relaxed)))))))

(def (ensure-peer-channel! (self : ensemble-actor-host) (peer-did : :string))
  => peer-channel
  (using (h self :- ensemble-actor-host)
    (let ((existing (do-with-lock h.mu (hash-get h.peer-channels peer-did))))
      (if (and existing (fx= (atomic-fxbox-ref (peer-channel-closed-b existing) (memory-order acquire)) 0))
        existing
        (let ((addrs (or (do-with-lock h.mu (hash-get h.peer-addrs peer-did)) '())))
          (let* ((conn (Network-connect! h.network peer-did addrs #f))
                 (stream (Connection-open-stream! conn proto:/kontinuum-actor-wire #f)))
            (install-peer-stream! h peer-did stream)))))))

;; --- `NetworkMonitor` adapter for `:std/ensemble/network` ---
(defstruct ensemble-host-monitor
  ((host-box : :vector)) ;; 1-element box populated immediately after `new-network`
  final: #t)

(implement NetworkMonitor ensemble-host-monitor
  (allow-connection? (lambda (_self _peer _dir) #t))
  (allow-stream?
   (lambda (_self _peer protocol direction)
     (or (fx= direction DIRECTION-OUT)
         (equal? protocol proto:/kontinuum-actor-wire))))
  (on-open-connection (lambda (_self _conn) (void)))
  (on-close-connection
   (lambda (self conn)
     (let ((h (vector-ref (ensemble-host-monitor-host-box self) 0)))
       (when h
         (let* ((peer-did (Connection-peer conn))
                (ch (do-with-lock (ensemble-actor-host-mu h)
                      (hash-get (ensemble-actor-host-peer-channels h) peer-did))))
           (when ch
             (remove-peer-channel! h ch)))))))
  (on-open-stream
   (lambda (self stream)
     (when (fx= (Stream-direction stream) DIRECTION-IN)
       (let ((h (vector-ref (ensemble-host-monitor-host-box self) 0)))
         (when h
           (install-peer-stream! h (Connection-peer (Stream-connection stream)) stream))))))
  (on-close-stream (lambda (_self _stream) (void))))

;; --- Native Gerbil `ActorHost` interface implementation ---
(def (ensemble-host-name (self : ensemble-actor-host))
  => :string
  (ensemble-actor-host-did self))

(def (ensemble-host-register! (self : ensemble-actor-host) (aname : :string))
  => Handle
  (using (h self :- ensemble-actor-host)
    (do-with-lock h.mu
      (hash-put! h.local-actors aname (current-thread)))
    (Handle h.did aname)))

(def (ensemble-host-lookup (self : ensemble-actor-host) (aname : :string))
  => (Maybe Handle)
  (using (h self :- ensemble-actor-host)
    (if (do-with-lock h.mu (hash-key? h.local-actors aname))
      (Handle h.did aname)
      #f)))

(def (ensemble-host-send! (self : ensemble-actor-host) (env : Envelope))
  => :void
  (using (h self :- ensemble-actor-host)
    (let ((dest env.dest))
      (unless (Handle? dest)
        (raise-bad-argument ensemble-host-send! "expected Handle destination" dest))
      (using (dh dest :- Handle)
        (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
          ;; Zero-copy local delivery (no network serialization)
          (dispatch-inbound-envelope! h env)
          ;; Remote delivery: rewrite LocalActor source to ephemeral reply Handle
          ;; indexed by `(peer-did, req-seqno, protocol)` for instant crash wake-up.
          (let* ((registered-rname #f)
                 (wire-source
                  (cond
                   ((Handle? env.source) env.source)
                   ((LocalActor? env.source)
                    (let* ((seq (atomic-fxbox-fetch-add! h.reply-seq 1 (memory-order relaxed)))
                           (rname (string-append "__reply/" (number->string seq)))
                           (rep-opt (and env.options (Options-continue env.options)))
                           (req-seqno (and rep-opt (ReplyOption-seqno rep-opt)))
                           (entry (vector (LocalActor-thread env.source)
                                          dh.host req-seqno env.protocol dh)))
                      (set! registered-rname rname)
                      (do-with-lock h.mu
                        (hash-put! h.reply-waiters rname entry))
                      (Handle h.did rname)))
                   (else (Handle h.did "__anon"))))
                 (wire-env (Envelope source:   wire-source
                                     dest:     dh
                                     message:  env.message
                                     protocol: env.protocol
                                     continue: env.continue
                                     options:  env.options)))
            (with-catch
             (lambda (e)
               (when registered-rname
                 (do-with-lock h.mu (hash-remove! h.reply-waiters registered-rname)))
               (raise e))
             (lambda ()
               (let ((ch (ensure-peer-channel! h dh.host)))
                 (write-envelope-to-channel! h ch wire-env))))))))))

(def (ensemble-host-send-reply! (self : ensemble-actor-host)
                                (msg : :t)
                                (in-reply : Envelope)
                                (continue :? ReplyOption))
  => :void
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
                                               (Options expire: exp continue: continue)
                                               #f))))
          (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
            (dispatch-inbound-envelope! h reply-env)
            (let ((ch (ensure-peer-channel! h dh.host)))
              (write-envelope-to-channel! h ch reply-env))))))))

(def (ensemble-host-broadcast! (self : ensemble-actor-host) (env : Envelope))
  => :void
  (using (h self :- ensemble-actor-host)
    (let ((chs (do-with-lock h.mu (hash-values h.peer-channels))))
      (for-each
        (lambda (ch)
          (with-catch void (lambda () (write-envelope-to-channel! h ch env))))
        chs))))

(implement ActorHost ensemble-actor-host
  (name ensemble-host-name)
  (register! ensemble-host-register!)
  (lookup ensemble-host-lookup)
  (send! ensemble-host-send!)
  (send-reply! ensemble-host-send-reply!)
  (broadcast! ensemble-host-broadcast!))

(def (open-ensemble-actor-host (did : :string)
                               (cap-ctx : CapabilityContext)
                               config: (cfg :? NetworkConfig := #f))
  => ensemble-actor-host
  (let* ((box (vector #f))
         (mon (ensemble-host-monitor box))
         (net-cfg (or cfg
                      (NetworkConfig
                        connection-ttl: 600
                        stream-ttl: 600
                        handshake-timeout: 15
                        stream-open-timeout: 15
                        stream-input-timeout: (IOTimeout 120)
                        stream-output-timeout: (IOTimeout 30))))
         (net (new-network did cap-ctx (NetworkMonitor mon) config: net-cfg))
         (h (make-ensemble-actor-host
              did net (make-mutex 'kont-ehost)
              (make-hash-table) (make-hash-table) (make-hash-table) (make-hash-table)
              (make-atomic-fxbox 1)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0)
              #f (make-atomic-fxbox 0) #f)))
    (using (s h :- ensemble-actor-host)
      (set! s.host-iface (ActorHost h)))
    (vector-set! box 0 h)
    h))

(def (ensemble-host-actor-host (h : ensemble-actor-host))
  => ActorHost
  (:- (ensemble-actor-host-host-iface h) ActorHost))

(def (ensemble-host-did (h : ensemble-actor-host))
  => :string
  (ensemble-actor-host-did h))

(def (ensemble-host-listen! (h : ensemble-actor-host) (addr : Address))
  => Address
  (Network-listen! (ensemble-actor-host-network h) addr))

(def (ensemble-host-register-peer-addrs! (h : ensemble-actor-host)
                                         (peer-did : :string)
                                         (addrs : :list))
  => :void
  (do-with-lock (ensemble-actor-host-mu h)
    (hash-put! (ensemble-actor-host-peer-addrs h) peer-did addrs)))

(def (ensemble-host-connect! (h : ensemble-actor-host)
                             (peer-did : :string)
                             (addrs : :list))
  => peer-channel
  (ensemble-host-register-peer-addrs! h peer-did addrs)
  (ensure-peer-channel! h peer-did))

(def (ensemble-host-disconnect-peer! (h : ensemble-actor-host)
                                     (peer-did : :string))
  => :void
  (using (s h :- ensemble-actor-host)
    (let ((ch (do-with-lock s.mu (hash-get s.peer-channels peer-did))))
      (when ch
        (remove-peer-channel! s ch)
        (with-catch void (lambda () (Writer-close (peer-channel-writer ch))))
        (with-catch void (lambda () (Connection-close (Stream-connection (peer-channel-stream ch)))))))))

(def (ensemble-host-set-disconnect-hook! (h : ensemble-actor-host) hook)
  => :void
  (using (s h :- ensemble-actor-host)
    (do-with-lock s.mu
      (set! s.disconnect-hook hook))))

(def (ensemble-host-stats (h : ensemble-actor-host))
  => :list
  (using (s h :- ensemble-actor-host)
    `((did . ,s.did)
      (frames-sent . ,(atomic-fxbox-ref s.frames-sent (memory-order acquire)))
      (frames-recv . ,(atomic-fxbox-ref s.frames-recv (memory-order acquire)))
      (bytes-sent . ,(atomic-fxbox-ref s.bytes-sent (memory-order acquire)))
      (bytes-recv . ,(atomic-fxbox-ref s.bytes-recv (memory-order acquire)))
      (disconnect-wakeups . ,(atomic-fxbox-ref s.disconnect-wakeups (memory-order acquire)))
      (connected-peers . ,(do-with-lock s.mu (hash-length s.peer-channels))))))

(def (ensemble-host-close! (h : ensemble-actor-host))
  => :void
  (using (s h :- ensemble-actor-host)
    (when (fx= (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release)) 0)
      (wake-peer-waiters-on-disconnect! s #f)
      (let ((chs (do-with-lock s.mu
                   (let ((vals (hash-values s.peer-channels)))
                     (hash-clear! s.peer-channels)
                     vals))))
        (for-each
          (lambda (ch)
            (atomic-fxbox-set! (peer-channel-closed-b ch) 1 (memory-order release))
            ;; Graceful Writer-close drains queued DATA frames + FIN before tearing down network.
            (with-catch void (lambda () (Writer-close (peer-channel-writer ch)))))
          chs))
      (with-catch void (lambda () (Network-close s.network))))))
