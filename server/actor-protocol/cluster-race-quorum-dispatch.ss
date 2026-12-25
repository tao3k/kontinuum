;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   ActorRaceQuorumStreamProtocol
;;;
;;; Zero-Thread Native `DirectReplyPeer` Distributed Tree-Race & CALM `k-of-n`
;;; Quorum Dispatcher (`server/actor-protocol/cluster-race-quorum-dispatch.ss`).
;;;
;;; Companion to `cluster-router.ss`:
;;;   - Dispatches `LocalActor` worker shards in `dispatch-distributed-tree-race!`,
;;;     `dispatch-calm-quorum!`, and `%dispatch-cancel-race-epoch!` via zero-thread
;;;     `DirectReplyPeer` callbacks + `thread-send-fast!` with exact-once inline
;;;     settlement guards (`stream-race-record-shard-done-once!`).
;;;   - Dispatches BOTH `LocalActor` AND remote `ensemble-actor-host` `Handle`
;;;     worker shards in `dispatch-distributed-tree-race!`, `dispatch-calm-quorum!`,
;;;     and `%dispatch-cancel-race-epoch!` via zero-thread `DirectReplyPeer`
;;;     callbacks + deterministic timeout waiter reclamation (and lazy persistent
;;;     `actor-dispatch-pool` fallback for mock `ActorHost`s, ZERO `spawn/name`).

(import :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/error
        :std/sync/atomic
        :std/sync/concurrent
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-alive?))

(export cluster-set-fast-ctrl!
        cluster-fast-ctrl?
        cluster-fast-ctrl-sends
        cluster-waiter-cancel-fault-count
        reset-cluster-waiter-cancel-fault-count!
        dispatch-distributed-tree-race!
        dispatch-calm-quorum!)

(def (%alist-get/rqd al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def %cluster-fast-ctrl-ct (new-eq-concurrent-table 32))
(def %cluster-fallback-pool-ct (new-eq-concurrent-table 32))
(def *cluster-fast-ctrl-sends* (make-atomic-fxbox 0))
(def *cluster-waiter-cancel-faults* (make-atomic-fxbox 0))

(def (cluster-waiter-cancel-fault-count) => :fixnum
  (:- (atomic-fxbox-ref *cluster-waiter-cancel-faults* (memory-order acquire)) :fixnum))

(def (reset-cluster-waiter-cancel-fault-count!) => :void
  (atomic-fxbox-set! *cluster-waiter-cancel-faults* 0 (memory-order release))
  (void))

;; Lazy persistent `actor-dispatch-pool` installed via lock-free inline CAS
;; on `cluster-state.fallback-pool` (zero raw mutexes, exact-once winner).
(def (%cluster-fallback-pool! (s : cluster-state)) => actor-dispatch-pool
  (let ((cur (struct-atomic-ref cluster-state s fallback-pool acquire)))
    (if (actor-dispatch-pool? cur)
      (:- cur actor-dispatch-pool)
      (let ((cand (start-actor-dispatch-pool!
                    'kont-cluster-remote-fallback
                    actor-host: s.actor-host)))
        (if (eq? (struct-atomic-cas! cluster-state s fallback-pool cur cand acquire-release) cur)
          cand
          (let ((again (struct-atomic-ref cluster-state s fallback-pool acquire)))
            (actor-dispatch-pool-close! cand)
            (:- again actor-dispatch-pool)))))))

(def (%cancel-tracked-waiters! (eh : ensemble-actor-host) (rnames : :vector)) => :void
  (let ((n (vector-length rnames)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((rn (vector-ref rnames i)))
          (when (string? rn)
            (vector-set! rnames i #f)
            (with-catch
              (lambda (_e)
                (atomic-fxbox-fetch-add! *cluster-waiter-cancel-faults* 1 (memory-order relaxed))
                (void))
              (lambda () (ensemble-host-cancel-reply-waiter! eh (:- rn :string))))))
        (lp (fx+ i 1)))))
  (void))

;; Enable Bit-30 zero-serde Lane-0 `CANCEL_RACE_EPOCH` broadcasts for remote
;; `EngineActor` workers exposing `<aname>/ctrl` (zero temp thread, 45-55 B).
(def (cluster-set-fast-ctrl! (cs : cluster-state) (enabled? : :boolean)) => :void
  (concurrent-table-set! %cluster-fast-ctrl-ct cs enabled?)
  (void))
(def (cluster-fast-ctrl? (cs : cluster-state)) => :boolean
  (and (concurrent-table-ref %cluster-fast-ctrl-ct cs #f) #t))
(def (cluster-fast-ctrl-sends) => :fixnum
  (atomic-fxbox-ref *cluster-fast-ctrl-sends* (memory-order acquire)))

;; Zero-thread static `DirectReplyPeer` callbacks (zero per-call closure alloc).
(def (%discard-direct-reply-cb _target _seqno _msg)
  (void))

(def (%local-actor-alive? (pr : LocalActor)) => :boolean
  (host-thread-alive? (LocalActor-thread pr)))

(def (%expiry-epoch-s (timeo : :real)) => :integer
  (inexact->exact (ceiling (+ (host-clock-now-s) (exact->inexact timeo)))))

(defstruct %race-direct-target
  ((arb         : stream-race-arbiter)
   (results     : :vector)
   (idx         : :fixnum)
   (worker      : cluster-worker)
   (launch-ep   : :fixnum)
   win-node-box
   win-json-box
   (dead-box    : AtomicFxBox)
   (state       : cluster-state)
   (handled     :- :fixnum)) ;; exact-once inline CAS guard against duplicate DirectReplyPeer replies
  final: #t)

(def (%race-record-shard-outcome! (arb : stream-race-arbiter)
                                  (results : :vector)
                                  (idx : :fixnum)
                                  (w : cluster-worker)
                                  (launch-ep : :fixnum)
                                  win-node-box
                                  win-json-box
                                  (res : :list))
  => :void
  (vector-set! results idx
    (append `((shard-idx . ,idx) (node-id . ,(cluster-worker-node-id w))) res))
  (let ((widx (%alist-get/rqd res 'winner-idx -1)))
    (when (and (fixnum? widx) (fx>= widx 0))
      (let* ((brs (%alist-get/rqd res 'branches '()))
             (wbr (and (pair? brs) (fx< widx (length brs)) (list-ref brs widx)))
             (wtxt (if wbr (%alist-get/rqd wbr 'full-text "") "")))
        (when (stream-race-propose! arb idx launch-ep (cons (cluster-worker-node-id w) wtxt))
          (atomic-box-set! win-node-box (cluster-worker-node-id w) (memory-order release))
          (atomic-box-set! win-json-box wtxt (memory-order release))))))
  (void))

(def (%race-direct-reply-cb (tgt : %race-direct-target) _seqno msg) => :void
  (using (t tgt :- %race-direct-target)
    (when (fx= (:- (struct-atomic-cas! %race-direct-target t handled 0 1 acquire-release) :fixnum) 0)
      (unwind-protect
        (let ((res
               (if (peer-disconnected-reply? msg)
                 (begin
                   (mark-worker-down! t.state (cluster-worker-node-id t.worker))
                   (atomic-fxbox-fetch-add! t.dead-box 1 (memory-order relaxed))
                   `((error . worker-crashed)
                     (crashed . #t)
                     (detail . "local worker disconnected")))
                 (begin
                   (atomic-fxbox-fetch-add! (cluster-worker-served-b t.worker) 1 (memory-order relaxed))
                   (if (list? msg) msg `((result . ,msg)))))))
          (%race-record-shard-outcome!
            t.arb t.results t.idx t.worker t.launch-ep t.win-node-box t.win-json-box res))
        (stream-race-record-shard-done-once! t.arb t.idx))))
  (void))

(defstruct %calm-direct-target
  ((col     : calm-quorum-collector)
   (node-id : :string))
  final: #t)

(def (%calm-direct-reply-cb (tgt : %calm-direct-target) _seqno msg) => :void
  (using (t tgt :- %calm-direct-target)
    (if (peer-disconnected-reply? msg)
      (calm-quorum-record-error! t.col t.node-id "peer-disconnected")
      (calm-quorum-submit! t.col t.node-id msg)))
  (void))

(def (%dispatch-cancel-race-epoch! (s : cluster-state) (w : cluster-worker)
                                   (race-id : :string) (launch-ep : :fixnum)
                                   (tname : :t) (mark-down? : :boolean)) => :void
  (let ((pr (cluster-worker-peer w)))
    (cond
     ((and (cluster-fast-ctrl? s) (ensemble-actor-host? s.ehost) (Handle? pr))
      (let ((dh (:- pr Handle)))
        (with-catch
          (lambda (_ce) (atomic-fxbox-fetch-add! *cluster-waiter-cancel-faults* 1 (memory-order relaxed)) (when mark-down? (mark-worker-down! s (cluster-worker-node-id w))))
          (lambda ()
            (atomic-fxbox-fetch-add! *cluster-fast-ctrl-sends* 1 (memory-order relaxed))
            (engine-actor-fast-cancel-race!
              (:- s.ehost ensemble-actor-host) (Handle-host dh) race-id launch-ep
              actor-name: (Handle-actor dh) sync?: #f)))))
     ((LocalActor? pr)
      ;; Zero-thread fire-and-forget `DirectReplyPeer` cancel delivery via `thread-send-fast!`.
      (let ((la (:- pr LocalActor)))
        (if (%local-actor-alive? la)
          (with-catch
            (lambda (_ce) (atomic-fxbox-fetch-add! *cluster-waiter-cancel-faults* 1 (memory-order relaxed)) (when mark-down? (mark-worker-down! s (cluster-worker-node-id w))))
            (lambda ()
              (let* ((rp  (DirectReplyPeer %discard-direct-reply-cb #f proto:/kontinuum-engine 1))
                     (env (Envelope source: rp
                                    dest: la
                                    message: ['cancel-tree-race-epoch race-id launch-ep]
                                    protocol: proto:/kontinuum-engine
                                    options: (Options expire: (%expiry-epoch-s 5.0)
                                                      continue: (ReplyOption seqno: 1)))))
                (thread-send-fast! (LocalActor-thread la) env))))
          (when mark-down? (mark-worker-down! s (cluster-worker-node-id w))))))
     ((and (ensemble-actor-host? s.ehost) (Handle? pr))
      ;; Zero-thread non-blocking fire-and-forget wire cancel over already-connected channel.
      (let* ((eh  (:- s.ehost ensemble-actor-host))
             (dh  (:- pr Handle))
             (env (Envelope source:   (Handle (ensemble-host-did eh) "__anon")
                            dest:     dh
                            message:  ['cancel-tree-race-epoch race-id launch-ep]
                            protocol: proto:/kontinuum-engine
                            options:  (Options expire: (%expiry-epoch-s 5.0)
                                               continue: (ReplyOption seqno: 1)))))
        (unless (ensemble-host-send-if-connected! eh env)
          (when mark-down? (mark-worker-down! s (cluster-worker-node-id w))))))
     (else
      (actor-dispatch-pool-submit-reply!
        (%cluster-fallback-pool! s)
        #f
        (lambda ()
          (with-catch
            (lambda (_ce) (atomic-fxbox-fetch-add! *cluster-waiter-cancel-faults* 1 (memory-order relaxed)) (when mark-down? (mark-worker-down! s (cluster-worker-node-id w))))
            (lambda ()
              (engine-actor-call pr ['cancel-tree-race-epoch race-id launch-ep] timeout: 5.0)))))))))

(def (dispatch-distributed-tree-race! (cs : cluster-state)
                                      (race-id : :string)
                                      (prompt-str : :string)
                                      (dfa-regex : :string)
                                      (ckpt-delim :? :string)
                                      (prefix-max-steps : :fixnum)
                                      (shard-configs : :list)
                                      (max-repairs : :fixnum)
                                      (require-0ulp? : :boolean)
                                      stream-early-return?: (early-return? : :boolean := #f))
  => :list
  (using (s cs :- cluster-state)
    (let* ((ctx-audit? (equal? (actor-context-ref 'linear-mode) "audit"))
           (eff-req-0ulp? (or require-0ulp? ctx-audit?)))
      (let-values (((admitted excluded-fast-n launch-ep)
                    (let* ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                           (healthy (filter worker-healthy? (cluster-state-workers-atomic s)))
                           (ok-ws (filter (lambda (w) (worker-admitted? ce eff-req-0ulp? w)) healthy))
                           (excl (fx- (length healthy) (length ok-ws))))
                      (when (and (null? ok-ws) eff-req-0ulp?)
                        (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
                      (values ok-ws excl ce))))
        (if (null? admitted)
          `((error . ,(if eff-req-0ulp? 'audit-0ulp-fail-closed 'cluster-unavailable))
            (require-0ulp . ,eff-req-0ulp?)
            (excluded-fast-shards . ,excluded-fast-n))
          (let* ((wvec (list->vector admitted))
                 (nw (vector-length wvec))
                 (n-shards (fxmin nw (length shard-configs)))
                 (assignments
                  (let lp ((i 0) (cfgs shard-configs) (acc '()))
                    (if (or (fx>= i n-shards) (null? cfgs))
                      (reverse acc)
                      (lp (fx+ i 1) (cdr cfgs) (cons (cons (vector-ref wvec i) (car cfgs)) acc)))))
                 (results (make-vector n-shards #f))
                 (tracked-rnames (make-vector n-shards #f))
                 (win-node-box (make-atomic-box #f))
                 (win-json-box (make-atomic-box ""))
                 (cancel-bcast-box (make-atomic-fxbox 0))
                 (dead-shards-box (make-atomic-fxbox 0))
                 (bcast-cancel!
                  (lambda (win-idx _payload)
                    (bump-cluster-epoch-locked! s #f)
                    (let clp ((ys assignments) (j 0))
                      (when (pair? ys)
                        (unless (fx= j win-idx)
                          (let ((lw (car (car ys))))
                            (when (worker-healthy? lw)
                              (atomic-fxbox-fetch-add! cancel-bcast-box 1 (memory-order relaxed))
                              (%dispatch-cancel-race-epoch!
                                s lw race-id launch-ep (list 'kont-dist-cancel race-id j) #t))))
                        (clp (cdr ys) (fx+ j 1))))))
                 (arb (new-stream-race-arbiter race-id launch-ep n-shards bcast-cancel!))
                 (spawn-shards!
                  (lambda ()
                    (let ((exp (%expiry-epoch-s 30.0)))
                      (let lp ((xs assignments) (k 0))
                        (when (pair? xs)
                          (let* ((pair (car xs))
                                 (w (car pair))
                                 (cfg (cdr pair))
                                 (sh-max-toks (list-ref cfg 0))
                                 (sh-branches (list-ref cfg 1))
                                 (idx k)
                                 (pr (cluster-worker-peer w))
                                 (msg ['tree-repair-race-shard-epoch race-id launch-ep
                                        (string-append race-id "-sh" (number->string idx))
                                        prompt-str sh-max-toks dfa-regex ckpt-delim
                                        prefix-max-steps sh-branches 'race-first-valid max-repairs]))
                            (cond
                             ((LocalActor? pr)
                              (let ((la (:- pr LocalActor)))
                                (if (%local-actor-alive? la)
                                  (let* ((tgt (make-%race-direct-target
                                                arb results idx w launch-ep
                                                win-node-box win-json-box dead-shards-box s 0))
                                         (rp  (DirectReplyPeer %race-direct-reply-cb tgt proto:/kontinuum-engine idx))
                                         (env (Envelope source: rp
                                                        dest: la
                                                        message: msg
                                                        protocol: proto:/kontinuum-engine
                                                        options: (Options expire: exp
                                                                          continue: (ReplyOption seqno: idx)))))
                                    (thread-send-fast! (LocalActor-thread la) env))
                                  (begin
                                    (mark-worker-down! s (cluster-worker-node-id w))
                                    (atomic-fxbox-fetch-add! dead-shards-box 1 (memory-order relaxed))
                                    (vector-set! results idx
                                      `((shard-idx . ,idx) (node-id . ,(cluster-worker-node-id w))
                                        (error . worker-crashed) (crashed . #t)
                                        (detail . "local worker terminated")))
                                    (stream-race-record-shard-done-once! arb idx)))))
                             ((and (ensemble-actor-host? s.ehost) (Handle? pr))
                              ;; Zero-thread remote wire `DirectReplyPeer` dispatch with tracked waiter.
                              (let* ((eh  (:- s.ehost ensemble-actor-host))
                                     (dh  (:- pr Handle))
                                     (tgt (make-%race-direct-target
                                            arb results idx w launch-ep
                                            win-node-box win-json-box dead-shards-box s 0))
                                     (rp  (DirectReplyPeer %race-direct-reply-cb tgt proto:/kontinuum-engine idx))
                                     (env (Envelope source: rp
                                                    dest: dh
                                                    message: msg
                                                    protocol: proto:/kontinuum-engine
                                                    options: (Options expire: exp
                                                                      continue: (ReplyOption seqno: idx)))))
                                (with-catch
                                  (lambda (e)
                                    (when (fx= (:- (struct-atomic-cas! %race-direct-target tgt handled 0 1 acquire-release)
                                                   :fixnum)
                                               0)
                                      (mark-worker-down! s (cluster-worker-node-id w))
                                      (atomic-fxbox-fetch-add! dead-shards-box 1 (memory-order relaxed))
                                      (%race-record-shard-outcome!
                                        arb results idx w launch-ep win-node-box win-json-box
                                        `((error . worker-crashed)
                                          (crashed . #t)
                                          (detail . ,(error-message e))))
                                      (stream-race-record-shard-done-once! arb idx)))
                                  (lambda ()
                                    (let ((rn (ensemble-host-send-direct-tracked! eh env)))
                                      (when (string? rn)
                                        (vector-set! tracked-rnames idx rn)))))))
                             (else
                              (actor-dispatch-pool-submit-reply!
                                (%cluster-fallback-pool! s)
                                #f
                                (lambda ()
                                  (unwind-protect
                                    (let ((res
                                           (with-catch
                                             (lambda (e)
                                               (mark-worker-down! s (cluster-worker-node-id w))
                                               (atomic-fxbox-fetch-add! dead-shards-box 1 (memory-order relaxed))
                                               `((error . worker-crashed)
                                                 (crashed . #t)
                                                 (detail . ,(error-message e))))
                                             (lambda ()
                                               (let ((r (engine-actor-call pr msg timeout: 30.0)))
                                                 (atomic-fxbox-fetch-add! (cluster-worker-served-b w) 1 (memory-order relaxed))
                                                 r)))))
                                      (%race-record-shard-outcome!
                                        arb results idx w launch-ep win-node-box win-json-box res))
                                    (stream-race-record-shard-done-once! arb idx)))))))
                          (lp (cdr xs) (fx+ k 1))))))))
            (spawn-shards!)
            (unwind-protect
              (let-values (((_wstat win-idx wpl _wep) (stream-race-await-winner! arb 30.0)))
                (unless early-return?
                  (stream-race-await-drained! arb 30.0))
                (let* ((res-list (filter list? (vector->list results)))
                       (win-node (if (pair? wpl) (car wpl) (atomic-box-ref win-node-box (memory-order acquire))))
                       (win-json (if (pair? wpl) (cdr wpl) (atomic-box-ref win-json-box (memory-order acquire))))
                       (dead-n  (atomic-fxbox-ref dead-shards-box (memory-order acquire)))
                       (cancelled-n
                        (length (filter (lambda (r) (eq? (%alist-get/rqd r 'cancelled-by-coordinator #f) #t))
                                        res-list))))
                  `((race-id . ,race-id)
                    (race-epoch . ,launch-ep)
                    (stream-early-return . ,early-return?)
                    (require-0ulp . ,eff-req-0ulp?)
                    (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                    (admitted-shards . ,n-shards)
                    (excluded-fast-shards . ,excluded-fast-n)
                    (dead-shards . ,dead-n)
                    (failover-events . ,(atomic-fxbox-ref s.failover-events-b (memory-order acquire)))
                    (fail-closed . ,(and eff-req-0ulp? (fx< win-idx 0)))
                    (winner-shard-idx . ,win-idx)
                    (winner-node-id . ,win-node)
                    (winner-json . ,win-json)
                    (cancel-broadcasts-sent . ,(atomic-fxbox-ref cancel-bcast-box (memory-order acquire)))
                    (remote-cancelled-shards . ,cancelled-n)
                    (settled-shards . ,(let ((p (assq 'settled_shards (stream-race-stats arb))))
                                         (if p (cdr p) 0)))
                    (shard-results . ,res-list))))
              (when (ensemble-actor-host? s.ehost)
                (%cancel-tracked-waiters! (:- s.ehost ensemble-actor-host) tracked-rnames)))))))))

;; CALM `k-of-n` distributed quorum dispatcher (`REQ-ANIP-3`, `REQ-NARQS-5`):
;; Zero-thread `DirectReplyPeer` callback dispatch for `LocalActor` workers;
;; monotone wakes as soon as `k` distinct workers reply; non-monotone holds until
;; all `n` admitted workers settle (`frontier-closed = #t`).
(def (dispatch-calm-quorum! (cs : cluster-state)
                            (required-k : :fixnum)
                            (monotone? : :boolean)
                            (worker-msg-list : :list)
                            (timeout-s : :real := 15.0)
                            (require-0ulp? : :boolean := #f)
                            (cancel-race-id :? :string := #f))
  => :list
  (using (s cs :- cluster-state)
    (let-values (((admitted launch-ep)
                  (let ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire))))
                    (values (filter (lambda (w) (worker-admitted? ce require-0ulp? w))
                                    (cluster-state-workers-atomic s))
                            ce))))
      (let* ((wvec (list->vector admitted))
             (nw   (vector-length wvec))
             (n    (fxmin nw (length worker-msg-list))))
        (if (fx= n 0)
          `((status . quorum-impossible) (frontier-closed . #t) (required-k . ,required-k)
            (total-n . 0) (monotone . ,monotone?) (results . ()))
          (let* ((pairs
                  (let lp ((i 0) (ms worker-msg-list) (acc '()))
                    (if (or (fx>= i n) (null? ms))
                      (reverse acc)
                      (lp (fx+ i 1) (cdr ms) (cons (cons (vector-ref wvec i) (car ms)) acc)))))
                 (cancel-sent (make-atomic-fxbox 0))
                 (tracked-rnames (make-vector n #f))
                 (col
                  (new-calm-quorum-collector
                    required-k n monotone?
                    (lambda (_hint)
                      (when cancel-race-id
                        (for-each
                          (lambda (pr)
                            (let ((w (car pr)))
                              (when (worker-healthy? w)
                                (atomic-fxbox-fetch-add! cancel-sent 1 (memory-order relaxed))
                                (%dispatch-cancel-race-epoch!
                                  s w cancel-race-id launch-ep
                                  (list 'kont-calm-cancel (cluster-worker-node-id w)) #f))))
                          pairs))))))
            (let ((exp (%expiry-epoch-s timeout-s)))
              (let lp ((xs pairs) (i 0))
                (when (pair? xs)
                  (let* ((pr  (car xs))
                         (w   (car pr))
                         (msg (cdr pr))
                         (wp  (cluster-worker-peer w))
                         (nid (cluster-worker-node-id w)))
                    (cond
                     ((LocalActor? wp)
                      (let ((la (:- wp LocalActor)))
                        (if (%local-actor-alive? la)
                          (let* ((tgt (make-%calm-direct-target col nid))
                                 (rp  (DirectReplyPeer %calm-direct-reply-cb tgt proto:/kontinuum-engine i))
                                 (env (Envelope source: rp
                                                dest: la
                                                message: msg
                                                protocol: proto:/kontinuum-engine
                                                options: (Options expire: exp
                                                                  continue: (ReplyOption seqno: i)))))
                            (thread-send-fast! (LocalActor-thread la) env))
                          (calm-quorum-record-error! col nid "local-worker-terminated"))))
                     ((and (ensemble-actor-host? s.ehost) (Handle? wp))
                      ;; Zero-thread remote wire `DirectReplyPeer` dispatch with tracked waiter.
                      (let* ((eh  (:- s.ehost ensemble-actor-host))
                             (dh  (:- wp Handle))
                             (tgt (make-%calm-direct-target col nid))
                             (rp  (DirectReplyPeer %calm-direct-reply-cb tgt proto:/kontinuum-engine i))
                             (env (Envelope source: rp
                                            dest: dh
                                            message: msg
                                            protocol: proto:/kontinuum-engine
                                            options: (Options expire: exp
                                                              continue: (ReplyOption seqno: i)))))
                        (with-catch
                          (lambda (e) (calm-quorum-record-error! col nid (error-message e)))
                          (lambda ()
                            (let ((rn (ensemble-host-send-direct-tracked! eh env)))
                              (when (string? rn)
                                (vector-set! tracked-rnames i rn)))))))
                     (else
                      (actor-dispatch-pool-submit-reply!
                        (%cluster-fallback-pool! s)
                        #f
                        (lambda ()
                          (with-catch
                            (lambda (e) (calm-quorum-record-error! col nid (error-message e)))
                            (lambda ()
                              (let ((r (engine-actor-call wp msg timeout: timeout-s)))
                                (calm-quorum-submit! col nid r))))))))
                  (lp (cdr xs) (fx+ i 1)))))
            (unwind-protect
              (let-values (((status res closed?) (calm-quorum-await! col timeout-s)))
                `((status . ,status)
                  (monotone . ,monotone?)
                  (required-k . ,required-k)
                  (total-n . ,n)
                  (frontier-closed . ,closed?)
                  (race-epoch . ,launch-ep)
                  (cancel-broadcasts-sent . ,(atomic-fxbox-ref cancel-sent (memory-order acquire)))
                  (stats . ,(calm-quorum-stats col))
                  (results . ,res)))
              (when (ensemble-actor-host? s.ehost)
                (%cancel-tracked-waiters! (:- s.ehost ensemble-actor-host) tracked-rnames))))))))))
