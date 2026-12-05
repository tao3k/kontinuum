;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Gerbil Distributed KV-Affinity Cluster Router Actor & Tree-Race Fanout
;;; (`server/actor-protocol/cluster-router.ss`, `KontinuumDistributedActorCluster`).

(import :std/actor
        :std/control
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/mutex-guard
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/epoch-ledger
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff)

(export proto:/kontinuum-cluster
        cluster-worker
        cluster-worker?
        cluster-state
        cluster-state?
        estimate-worker-placement-ms
        select-worker-cost-aware!
        select-worker-expert-aware!
        route-fact-retraction-partitioned!
        dispatch-calm-quorum!
        cluster-topic-directory
        cluster-affinity-directory
        cluster-affinity-lookup-fast
        cluster-credit-ledger
        cluster-takeover-tracker
        cluster-set-worker-role!
        cluster-set-worker-credit!
        cluster-set-worker-warm-blocks!
        select-pd-worker!
        takeover-disconnected-node!
        cluster-set-fast-ctrl!
        cluster-fast-ctrl?
        cluster-fast-ctrl-sends
        cluster-register-peer-shm-ring!
        cluster-peer-shm-ring
        dispatch-pd-handoff!
        cluster-pd-stats
        start-cluster-router!
        cluster-call
        cluster-call-async
        cluster-fanout-branches!)

(def (alist-get/cr al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def %cluster-fast-ctrl-ct (new-eq-concurrent-table 32))
(def *cluster-fast-ctrl-sends* (make-atomic-fxbox 0))

;; Enable Bit-30 zero-serde Lane-0 `CANCEL_RACE_EPOCH` broadcasts for real
;; `EngineActor` workers exposing `<aname>/ctrl` (zero temp thread, 45-55 B).
(def (cluster-set-fast-ctrl! (cs : cluster-state) (enabled? : :boolean)) => :void
  (concurrent-table-set! %cluster-fast-ctrl-ct cs enabled?)
  (void))
(def (cluster-fast-ctrl? (cs : cluster-state)) => :boolean
  (and (concurrent-table-ref %cluster-fast-ctrl-ct cs #f) #t))
(def (cluster-fast-ctrl-sends) => :fixnum
  (atomic-fxbox-ref *cluster-fast-ctrl-sends* (memory-order acquire)))

(def (%dispatch-cancel-race-epoch! (s : cluster-state) (w : cluster-worker)
                                   (race-id : :string) (launch-ep : :fixnum)
                                   (tname : :t) (mark-down? : :boolean)) => :void
  (let ((pr (cluster-worker-peer w)))
    (if (and (cluster-fast-ctrl? s) (ensemble-actor-host? s.ehost) (Handle? pr))
      (let ((dh (:- pr Handle)))
        (with-catch
          (lambda (_ce) (when mark-down? (mark-worker-down! s (cluster-worker-node-id w))))
          (lambda ()
            (atomic-fxbox-fetch-add! *cluster-fast-ctrl-sends* 1 (memory-order relaxed))
            (engine-actor-fast-cancel-race!
              (:- s.ehost ensemble-actor-host) (Handle-host dh) race-id launch-ep
              actor-name: (Handle-actor dh) sync?: #f))))
      (spawn/name tname
        (lambda ()
          (let ((do-c
                 (lambda ()
                   (with-catch
                     (lambda (_ce) (when mark-down? (mark-worker-down! s (cluster-worker-node-id w))))
                     (lambda ()
                       (engine-actor-call pr ['cancel-tree-race-epoch race-id launch-ep] timeout: 5.0))))))
            (if s.actor-host
              (parameterize ((current-actor-host s.actor-host)) (do-c))
              (do-c))))))))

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
                    (do-with-lock s.mu
                      (let* ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                             (healthy (filter worker-healthy? s.workers))
                             (ok-ws (filter (lambda (w) (worker-admitted? ce eff-req-0ulp? w)) healthy))
                             (excl (fx- (length healthy) (length ok-ws))))
                        (when (and (null? ok-ws) eff-req-0ulp?)
                          (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
                        (values ok-ws excl ce)))))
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
                 (win-node-box (box #f))
                 (win-json-box (box ""))
                 (cancel-bcast-box (make-atomic-fxbox 0))
                 (dead-shards-box (make-atomic-fxbox 0))
                 (bcast-cancel!
                  (lambda (win-idx _payload)
                    (do-with-lock s.mu (bump-cluster-epoch-locked! s #f))
                    ;; Broadcast epoch-fenced cancel ONLY to healthy losing sibling workers
                    ;; (`StreamingRaceCalmSafety.lean` Thm 1 + `CrashResilientDistributedRace.lean`).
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
                    (let lp ((xs assignments) (k 0))
                      (when (pair? xs)
                        (let* ((pair (car xs))
                               (w (car pair))
                               (cfg (cdr pair))
                               (sh-max-toks (list-ref cfg 0))
                               (sh-branches (list-ref cfg 1))
                               (idx k))
                          (spawn/name (list 'kont-dist-race race-id idx)
                            (lambda ()
                              (let ((exec-sh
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
                                                    (let ((r (engine-actor-call
                                                               (cluster-worker-peer w)
                                                               ['tree-repair-race-shard-epoch race-id launch-ep
                                                                 (string-append race-id "-sh" (number->string idx))
                                                                 prompt-str sh-max-toks dfa-regex ckpt-delim
                                                                 prefix-max-steps sh-branches 'race-first-valid max-repairs]
                                                               timeout: 30.0)))
                                                      (atomic-fxbox-fetch-add! (cluster-worker-served-b w) 1 (memory-order relaxed))
                                                      r)))))
                                           (vector-set! results idx
                                             (append `((shard-idx . ,idx) (node-id . ,(cluster-worker-node-id w))) res))
                                           (let ((widx (alist-get/cr res 'winner-idx -1)))
                                             (when (and (fixnum? widx) (fx>= widx 0))
                                               (let* ((brs (alist-get/cr res 'branches '()))
                                                      (wbr (and (pair? brs) (fx< widx (length brs)) (list-ref brs widx)))
                                                      (wtxt (if wbr (alist-get/cr wbr 'full-text "") "")))
                                                 (when (stream-race-propose! arb idx launch-ep (cons (cluster-worker-node-id w) wtxt))
                                                   (set-box! win-node-box (cluster-worker-node-id w))
                                                   (set-box! win-json-box wtxt))))))
                                         (stream-race-record-done! arb)))))
                                (if s.actor-host
                                  (parameterize ((current-actor-host s.actor-host)) (exec-sh))
                                  (exec-sh))))))
                        (lp (cdr xs) (fx+ k 1)))))))
            (spawn-shards!)
            (let-values (((_wstat win-idx wpl _wep) (stream-race-await-winner! arb 30.0)))
              (unless early-return?
                (stream-race-await-drained! arb))
              (let* ((res-list (filter list? (vector->list results)))
                     (win-node (if (pair? wpl) (car wpl) (unbox win-node-box)))
                     (win-json (if (pair? wpl) (cdr wpl) (unbox win-json-box)))
                     (dead-n  (atomic-fxbox-ref dead-shards-box (memory-order acquire)))
                     (cancelled-n
                      (length (filter (lambda (r) (eq? (alist-get/cr r 'cancelled-by-coordinator #f) #t))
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
                  (shard-results . ,res-list))))))))))

;; CALM `k-of-n` distributed quorum dispatcher (`REQ-ANIP-3`, `StreamingRaceCalmSafety.lean` Thms 3-4):
;; When `monotone? = #t`, wakes as soon as `k` DISTINCT workers reply and cancels remaining
;; stragglers via optional `cancel-race-id`; when `monotone? = #f` (stratified negation),
;; strictly holds until ALL `n` admitted workers settle (`frontier-closed = #t`)!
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
                  (do-with-lock s.mu
                    (let ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire))))
                      (values (filter (lambda (w) (worker-admitted? ce require-0ulp? w)) s.workers) ce)))))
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
            (for-each
              (lambda (pr)
                (let ((w (car pr)) (msg (cdr pr)))
                  (spawn/name (list 'kont-calm-req (cluster-worker-node-id w))
                    (lambda ()
                      (let ((do-call
                             (lambda ()
                               (with-catch
                                 (lambda (e) (calm-quorum-record-error! col (cluster-worker-node-id w) (error-message e)))
                                 (lambda ()
                                   (let ((r (engine-actor-call (cluster-worker-peer w) msg timeout: timeout-s)))
                                     (calm-quorum-submit! col (cluster-worker-node-id w) r)))))))
                        (if s.actor-host
                          (parameterize ((current-actor-host s.actor-host)) (do-call))
                          (do-call)))))))
              pairs)
            (let-values (((status res closed?) (calm-quorum-await! col timeout-s)))
              `((status . ,status)
                (monotone . ,monotone?)
                (required-k . ,required-k)
                (total-n . ,n)
                (frontier-closed . ,closed?)
                (race-epoch . ,launch-ep)
                (cancel-broadcasts-sent . ,(atomic-fxbox-ref cancel-sent (memory-order acquire)))
                (stats . ,(calm-quorum-stats col))
                (results . ,res)))))))))

;;; Structured cross-node speculative branch fan-out using SRFI-226 `with-actor-context`
;;; + `with-actor-nursery` (zero orphan remote or local actors).
(def (cluster-fanout-branches! (router : Peer)
                               (actor-ctx : :list)
                               (branch-specs : :list)
                               actor-host: (host :? ActorHost := #f))
  => :list
  (let ((n (length branch-specs)))
    (if (fx= n 0)
      '()
      (let* ((results (make-vector n #f))
             (run-fanout
             (lambda ()
               (with-actor-context actor-ctx
                 (lambda ()
                   (with-actor-nursery
                     (lambda (an)
                       (let lp ((xs branch-specs) (i 0))
                         (when (pair? xs)
                           (let ((spec (car xs))
                                 (idx i))
                             (nursery-spawn-actor/name an (list 'kont-cluster-branch idx)
                               (lambda ()
                                 (vector-set! results idx (cluster-call router spec)))))
                           (lp (cdr xs) (fx+ i 1)))))))))))
        (if host
          (parameterize ((current-actor-host host)) (run-fanout))
          (run-fanout))
        (vector->list results)))))

(def (start-cluster-router! ensemble-host: (ehost :? ensemble-actor-host := #f)
                            epoch-ledger-path: (ledger-path :? :string := #f))
  => Peer
  (let* ((ahost (and ehost (ensemble-host-actor-host ehost)))
         (ledger (and ledger-path (fx> (string-length ledger-path) 0)
                      (epoch-ledger-open-and-advance! ledger-path)))
         (boot-ep (if ledger (coordinator-epoch-ledger-boot-epoch ledger) 1))
         (cs (make-cluster-state
               ehost ahost ledger (make-mutex 'kont-cluster) '() (make-hash-table)
               (make-atomic-fxbox boot-ep)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (cluster-install-takeover-hook! cs)
    (when ehost
      (ensemble-host-set-disconnect-hook! ehost
        (lambda (peer-did) (mark-worker-down! cs peer-did))))
    (let ((th (spawn/name 'kontinuum-cluster-router
                (lambda ()
                  (let ((serve-loop
                         (lambda ()
                           (let serve ()
                             (<- protocol: proto:/kontinuum-cluster
                                 (['register-worker node-id did peer linear-mode linear-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((ep (do-with-lock (cluster-state-mu cs)
                                              (let* ((ce (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
                                                     (w (make-cluster-worker
                                                          node-id did peer linear-mode (and linear-0ulp? #t)
                                                          (make-atomic-fxbox 1)
                                                          (make-atomic-fxbox ce)
                                                          (make-atomic-fxbox 0)
                                                          (make-atomic-fxbox 0)
                                                          (make-atomic-fxbox 0)
                                                          (make-atomic-fxbox 0))))
                                                (cluster-state-workers-set! cs
                                                  (append (cluster-state-workers cs) (list w)))
                                                ce))))
                                    (--> `((registered . ,node-id) (cluster-epoch . ,ep))))
                                  (serve))
                                 (['set-worker-queue-hint node-id queue-ms]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((ok? (do-with-lock (cluster-state-mu cs)
                                               (let ((w (find-worker-by-id (cluster-state-workers cs) node-id)))
                                                 (if w
                                                   (begin
                                                     (atomic-fxbox-set! (cluster-worker-queue-hint-ms-b w)
                                                                        (fxmax 0 queue-ms)
                                                                        (memory-order release))
                                                     #t)
                                                   #f)))))
                                    (--> `((node-id . ,node-id) (queue-hint-ms . ,queue-ms) (updated . ,ok?))))
                                  (serve))
                                 (['select-placement session-id parent-sid prefix-tokens branch-count
                                   per-slot-queue-ms prefill-ms-per-tok require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let-values (((w hit? spilled? eff-par ce tot q pf)
                                                (select-worker-cost-aware!
                                                  cs session-id parent-sid prefix-tokens branch-count
                                                  (exact->inexact per-slot-queue-ms)
                                                  (exact->inexact prefill-ms-per-tok)
                                                  (and require-0ulp? #t))))
                                    (--> (if w
                                           `((node-id . ,(cluster-worker-node-id w))
                                             (affinity-hit . ,hit?)
                                             (spilled-from-affinity . ,spilled?)
                                             (effective-parent-sid . ,eff-par)
                                             (cluster-epoch . ,ce)
                                             (est-total-ms . ,tot)
                                             (est-queue-ms . ,q)
                                             (est-prefill-ms . ,pf))
                                           `((error . ,(if require-0ulp? 'audit-0ulp-fail-closed 'cluster-unavailable))
                                             (cluster-epoch . ,ce)))))
                                  (serve))
                                 (['mark-worker-down node-id]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((new-ep (mark-worker-down! cs node-id)))
                                    (--> `((down . ,node-id) (cluster-epoch . ,new-ep))))
                                  (serve))
                                 (['verify-route-epoch ticket-epoch]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let* ((ce (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
                                         (ok? (fx= ticket-epoch ce)))
                                    (unless ok?
                                      (atomic-fxbox-fetch-add! (cluster-state-stale-rejects-b cs) 1 (memory-order relaxed)))
                                    (--> ok?))
                                  (serve))
                                 (['generate req-id prompt-str max-toks ban-substr session-id tool-ttl-ms timeout-ms contract parent-sid scfg require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name (list 'kont-cgen req-id)
                                      (lambda ()
                                        (let ((res (dispatch-generate-to-cluster!
                                                     cs req-id prompt-str max-toks ban-substr
                                                     session-id tool-ttl-ms timeout-ms contract
                                                     parent-sid scfg (and require-0ulp? #t))))
                                          (send-reply! res in-reply)))))
                                  (serve))
                                 (['generate-placed req-id prompt-str max-toks ban-substr session-id tool-ttl-ms
                                   timeout-ms contract parent-sid scfg prefix-tokens branch-count
                                   per-slot-queue-ms prefill-ms-per-tok require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name (list 'kont-cgen-placed req-id)
                                      (lambda ()
                                        (let ((res (dispatch-generate-placed!
                                                     cs req-id prompt-str max-toks ban-substr
                                                     session-id tool-ttl-ms timeout-ms contract
                                                     parent-sid scfg prefix-tokens branch-count
                                                     per-slot-queue-ms prefill-ms-per-tok
                                                     (and require-0ulp? #t))))
                                          (send-reply! res in-reply)))))
                                  (serve))
                                 (['generate-repairable req-id prompt-str max-toks dfa-regex ckpt-delim
                                   prefix-max-steps forbidden-substr retract-first? max-repairs require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name (list 'kont-crep req-id)
                                      (lambda ()
                                        (let-values (((worker _aff _epar _ep)
                                                      (select-worker-for-request! cs #f #f (and require-0ulp? #t))))
                                          (let ((res
                                                 (if (not worker)
                                                   `((error . ,(if require-0ulp? 'audit-0ulp-fail-closed 'cluster-unavailable)))
                                                   (let ((call-it
                                                          (lambda ()
                                                            (let ((r (engine-actor-call
                                                                       (cluster-worker-peer worker)
                                                                       ['generate-repairable req-id prompt-str max-toks
                                                                         dfa-regex ckpt-delim prefix-max-steps
                                                                         forbidden-substr retract-first? max-repairs]
                                                                       timeout: 30.0)))
                                                              (append `((node-id . ,(cluster-worker-node-id worker))) r)))))
                                                     (if ahost
                                                       (parameterize ((current-actor-host ahost)) (call-it))
                                                       (call-it))))))
                                            (send-reply! res in-reply))))))
                                  (serve))
                                 (['tree-repair-race req-id prompt-str max-toks dfa-regex ckpt-delim
                                   prefix-max-steps branch-specs race-mode max-repairs require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name (list 'kont-ctree req-id)
                                      (lambda ()
                                        (let-values (((worker _aff _epar _ep)
                                                      (select-worker-for-request! cs #f #f (and require-0ulp? #t))))
                                          (let ((res
                                                 (if (not worker)
                                                   `((error . ,(if require-0ulp? 'audit-0ulp-fail-closed 'cluster-unavailable)))
                                                   (let ((call-it
                                                          (lambda ()
                                                            (let ((r (engine-actor-call
                                                                       (cluster-worker-peer worker)
                                                                       ['tree-repair-race req-id prompt-str max-toks
                                                                         dfa-regex ckpt-delim prefix-max-steps
                                                                         branch-specs race-mode max-repairs]
                                                                       timeout: 30.0)))
                                                              (append `((node-id . ,(cluster-worker-node-id worker))) r)))))
                                                     (if ahost
                                                       (parameterize ((current-actor-host ahost)) (call-it))
                                                       (call-it))))))
                                            (send-reply! res in-reply))))))
                                  (serve))
                                 (['distributed-tree-race race-id prompt-str dfa-regex ckpt-delim
                                   prefix-max-steps shard-configs max-repairs require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name (list 'kont-cdistrace race-id)
                                      (lambda ()
                                        (let ((res (dispatch-distributed-tree-race!
                                                     cs race-id prompt-str dfa-regex ckpt-delim
                                                     prefix-max-steps shard-configs max-repairs
                                                     (and require-0ulp? #t))))
                                          (send-reply! res in-reply)))))
                                  (serve))
                                 ;; Wave D4 streaming instant first-winner return + CALM k-of-n verb (`REQ-ANIP-3`).
                                 (['distributed-tree-race-streaming race-id prompt-str dfa-regex ckpt-delim
                                   prefix-max-steps shard-configs max-repairs require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name (list 'kont-cstreamrace race-id)
                                      (lambda ()
                                        (let ((res (dispatch-distributed-tree-race!
                                                     cs race-id prompt-str dfa-regex ckpt-delim
                                                     prefix-max-steps shard-configs max-repairs
                                                     (and require-0ulp? #t)
                                                     stream-early-return?: #t)))
                                          (send-reply! res in-reply)))))
                                  (serve))
                                 (['calm-quorum-dispatch required-k monotone? worker-msgs timeout-s require-0ulp? cancel-race-id]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name 'kont-ccalm
                                      (lambda ()
                                        (let ((res (dispatch-calm-quorum!
                                                     cs required-k (and monotone? #t)
                                                     (if (list? worker-msgs) worker-msgs '())
                                                     timeout-s (and require-0ulp? #t) cancel-race-id)))
                                          (send-reply! res in-reply)))))
                                  (serve))
                                 (['migrate-resume-checkpoint desc max-toks forbidden-substr retract-first?
                                   max-repairs cur-fact-rev cur-committed-pos cur-receipts next-gen require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name 'kont-cmigrate-ckpt
                                      (lambda ()
                                        (let ((req-0? (and require-0ulp? #t)))
                                          (let retry ((try-i 0))
                                            (let-values (((worker _aff _epar _ep)
                                                          (select-worker-for-request! cs #f #f req-0?)))
                                              (if (not worker)
                                                (send-reply!
                                                  `((accepted . #f)
                                                    (error . ,(if req-0? 'audit-0ulp-fail-closed 'cluster-unavailable))
                                                    (cluster-epoch . ,(atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire))))
                                                  in-reply)
                                                (let* ((wnode (cluster-worker-node-id worker))
                                                       (call-it
                                                        (lambda ()
                                                          (with-catch
                                                            (lambda (e)
                                                              (mark-worker-down! cs wnode)
                                                              (cons 'rpc-err (error-message e)))
                                                            (lambda ()
                                                              (let ((r (engine-actor-call
                                                                         (cluster-worker-peer worker)
                                                                         ['resume-portable-checkpoint desc max-toks
                                                                           forbidden-substr retract-first? max-repairs
                                                                           cur-fact-rev cur-committed-pos cur-receipts next-gen]
                                                                         timeout: 30.0)))
                                                                (atomic-fxbox-fetch-add! (cluster-worker-served-b worker) 1 (memory-order relaxed))
                                                                (when (alist-get/cr r 'accepted #f)
                                                                  (atomic-fxbox-fetch-add! (cluster-state-ckpt-migrations-b cs) 1 (memory-order relaxed)))
                                                                (cons 'ok
                                                                      (append `((node-id . ,wnode)
                                                                                (cluster-epoch . ,(atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire))))
                                                                              r)))))))
                                                       (out (if ahost
                                                              (parameterize ((current-actor-host ahost)) (call-it))
                                                              (call-it))))
                                                  (if (eq? (car out) 'ok)
                                                    (send-reply! (cdr out) in-reply)
                                                    (if (fx< try-i 1)
                                                      (retry (fx+ try-i 1))
                                                      (send-reply! `((accepted . #f) (error . worker-rpc-failed) (node-id . ,wnode) (detail . ,(cdr out))) in-reply)))))))))))
                                  (serve))
                                 (['release-sessions sids]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name 'kont-creclaim
                                      (lambda ()
                                        (let ((res (reclaim-sessions-across-cluster! cs sids)))
                                          (send-reply! res in-reply)))))
                                  (serve))
                                 ;; Wave D3 binary `:std/actor` topic mesh, wait-free affinity & MoE expert verbs
                                 ;; (`REQ-ANIP-2`, `REQ-ANIP-4`, `REQ-ANIP-5`).
                                 (['topic-subscribe node-id keys opaque?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (topic-directory-subscribe!
                                    (cluster-topic-directory cs) node-id
                                    (if (list? keys) keys '()) (and opaque? #t))
                                  (--> `((subscribed . ,node-id) (opaque . ,(and opaque? #t))))
                                  (serve))
                                 (['topic-unsubscribe node-id keys opaque?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (topic-directory-unsubscribe!
                                    (cluster-topic-directory cs) node-id
                                    (if (list? keys) keys '()) (and opaque? #t))
                                  (--> `((unsubscribed . ,node-id) (opaque . ,(and opaque? #t))))
                                  (serve))
                                 (['publish-expert-bitmap node-id expert-ids]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((bm (if (u32vector? expert-ids)
                                              expert-ids
                                              (expert-bitmap-from-ids (if (list? expert-ids) expert-ids '()) 256))))
                                    (worker-expert-bitmap-set! (cluster-affinity-directory cs) node-id bm)
                                    (--> `((node-id . ,node-id) (hot-experts . ,(expert-bitmap-popcount bm)))))
                                  (serve))
                                 (['select-placement-expert session-id parent-sid prefix-tokens branch-count
                                   per-slot-queue-ms prefill-ms-per-tok expert-ids cold-expert-ms require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let-values (((w hit? spilled? eff-par ce tot cold ov)
                                                (select-worker-expert-aware!
                                                  cs session-id parent-sid prefix-tokens branch-count
                                                  (exact->inexact per-slot-queue-ms)
                                                  (exact->inexact prefill-ms-per-tok)
                                                  (if (list? expert-ids) expert-ids '())
                                                  (exact->inexact cold-expert-ms)
                                                  (and require-0ulp? #t))))
                                    (--> (if w
                                           `((node-id . ,(cluster-worker-node-id w))
                                             (affinity-hit . ,hit?)
                                             (spilled-from-affinity . ,spilled?)
                                             (effective-parent-sid . ,eff-par)
                                             (cluster-epoch . ,ce)
                                             (est-total-ms . ,tot)
                                             (cold-expert-misses . ,cold)
                                             (warm-expert-overlap . ,ov))
                                           `((error . ,(if require-0ulp? 'audit-0ulp-fail-closed 'cluster-unavailable))
                                             (cluster-epoch . ,ce)))))
                                  (serve))
                                 (['route-fact-retract roots auto-abort?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name 'kont-cretract
                                      (lambda ()
                                        (let ((res (route-fact-retraction-partitioned!
                                                     cs (if (list? roots) roots '()) (and auto-abort? #t))))
                                          (send-reply! res in-reply)))))
                                  (serve))
                                 (['affinity-put-fast key node-id warm-blocks]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((ce (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire))))
                                    (affinity-put! (cluster-affinity-directory cs) key node-id ce warm-blocks "")
                                    (--> `((key . ,key) (node-id . ,node-id) (cluster-epoch . ,ce))))
                                  (serve))
                                 (['affinity-lookup-fast key]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((ae (cluster-affinity-lookup-fast cs key)))
                                    (--> (if (affinity-entry? ae)
                                           (using (e (:- ae affinity-entry) :- affinity-entry)
                                             `((hit . #t) (node-id . ,e.node-id)
                                               (epoch . ,e.epoch) (warm-blocks . ,e.warm-blocks)))
                                           `((hit . #f)))))
                                  (serve))
                                 ;; Wave D5 binary P/D handoff, 4D Stock credit backpressure & takeover verbs
                                 ;; (`REQ-ANIP-2` data plane + `REQ-ANIP-6` + `REQ-ANIP-7`).
                                 (['set-worker-role node-id role]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((r (cluster-set-worker-role! cs node-id role)))
                                    (--> `((node-id . ,node-id) (role . ,r))))
                                  (serve))
                                 (['set-worker-credit node-id host-mb device-mb batch-slots kv-pages]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((ok? (cluster-set-worker-credit!
                                               cs node-id (make-stock-4d host-mb device-mb batch-slots kv-pages))))
                                    (--> `((node-id . ,node-id) (updated . ,ok?))))
                                  (serve))
                                 (['set-worker-warm-blocks node-id block-hashes]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((n (cluster-set-worker-warm-blocks!
                                             cs node-id (if (list? block-hashes) block-hashes '()))))
                                    (--> `((node-id . ,node-id) (warm-blocks . ,n))))
                                  (serve))
                                 (['pd-handoff req-id prompt-hashes need-prefill need-decode max-toks
                                   expert-ids cold-expert-ms bytes-per-block require-0ulp? auto-hibernate? priority]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let ((in-reply @envelope))
                                    (spawn/name (list 'kont-cpd req-id)
                                      (lambda ()
                                        (let ((res (dispatch-pd-handoff!
                                                     cs req-id
                                                     (if (list? prompt-hashes) prompt-hashes '())
                                                     need-prefill need-decode max-toks
                                                     expert-ids: (if (list? expert-ids) expert-ids '())
                                                     cold-expert-ms: (exact->inexact cold-expert-ms)
                                                     bytes-per-block: bytes-per-block
                                                     require-0ulp?: (and require-0ulp? #t)
                                                     auto-hibernate?: (and auto-hibernate? #t)
                                                     priority: priority)))
                                          (send-reply! res in-reply)))))
                                  (serve))
                                 (['credit-stats]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (--> (cluster-pd-stats cs))
                                  (serve))
                                 (['trigger-takeover dead-node-id require-0ulp?]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (--> (takeover-disconnected-node! cs dead-node-id require-0ulp?: (and require-0ulp? #t)))
                                  (serve))
                                 (['cluster-stats]
                                  (atomic-fxbox-fetch-add! (cluster-state-rpc-calls-b cs) 1 (memory-order relaxed))
                                  (let* ((ws (do-with-lock (cluster-state-mu cs) (cluster-state-workers cs)))
                                         (healthy-n (length (filter worker-healthy? ws)))
                                         (wstats
                                          (map (lambda (w)
                                                 `((node-id . ,(cluster-worker-node-id w))
                                                   (healthy . ,(worker-healthy? w))
                                                   (linear-mode . ,(cluster-worker-linear-mode w))
                                                   (linear-0ulp . ,(cluster-worker-linear-0ulp? w))
                                                   (served . ,(atomic-fxbox-ref (cluster-worker-served-b w) (memory-order acquire)))
                                                   (affinity-hits . ,(atomic-fxbox-ref (cluster-worker-affinity-b w) (memory-order acquire)))))
                                               ws)))
                                    (--> `((cluster-epoch . ,(atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
                                           (ledger-epoch . ,(let ((lg (cluster-state-epoch-ledger cs)))
                                                              (if (coordinator-epoch-ledger? lg) (epoch-ledger-current lg) 0)))
                                           (healthy-workers . ,healthy-n)
                                           (total-workers . ,(length ws))
                                           (affinity-hits . ,(atomic-fxbox-ref (cluster-state-affinity-hits-b cs) (memory-order acquire)))
                                           (cost-spills . ,(atomic-fxbox-ref (cluster-state-cost-spills-b cs) (memory-order acquire)))
                                           (audit-rejects . ,(atomic-fxbox-ref (cluster-state-audit-rejects-b cs) (memory-order acquire)))
                                           (failover-events . ,(atomic-fxbox-ref (cluster-state-failover-events-b cs) (memory-order acquire)))
                                           (lost-kv-recoveries . ,(atomic-fxbox-ref (cluster-state-lost-kv-recoveries-b cs) (memory-order acquire)))
                                           (checkpoint-migrations . ,(atomic-fxbox-ref (cluster-state-ckpt-migrations-b cs) (memory-order acquire)))
                                           (stale-route-rejects . ,(atomic-fxbox-ref (cluster-state-stale-rejects-b cs) (memory-order acquire)))
                                           (cross-node-reclaims . ,(atomic-fxbox-ref (cluster-state-reclaims-b cs) (memory-order acquire)))
                                           (rpc-calls . ,(atomic-fxbox-ref (cluster-state-rpc-calls-b cs) (memory-order acquire)))
                                           (topic-directory . ,(topic-directory-stats (cluster-topic-directory cs)))
                                           (pd-credit . ,(cluster-pd-stats cs))
                                           (workers . ,wstats))))
                                  (serve))
                                 ('stop
                                  (--> 'stopped)))))))
                    (if ahost
                      (parameterize ((current-actor-host ahost)) (serve-loop))
                      (serve-loop)))))))
      (LocalActor th))))

(def (cluster-call (router : Peer) msg timeout: (timeo : :real := 30.0))
  (let ((res (actor-call router msg proto:/kontinuum-cluster timeout: timeo)))
    (if (peer-disconnected-reply? res)
      (error "remote cluster router disconnected" (peer-disconnected-did res))
      res)))

(def (cluster-call-async (router : Peer) msg timeout: (timeo : :real := 30.0))
  => Completion
  (actor-call-async router msg proto:/kontinuum-cluster timeout: timeo))
