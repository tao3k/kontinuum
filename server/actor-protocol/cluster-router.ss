;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Gerbil Distributed KV-Affinity Cluster Router Actor
;;; (`server/actor-protocol/cluster-router.ss`, `KontinuumDistributedActorCluster`):
;;;   - Exposes `proto:/tao3k/kontinuum/cluster/v1` over `:std/actor` and
;;;     `EnsembleActorHost` (`:std/ensemble/network`, binary DAG `Envelope`s).
;;;   - Guarantees deterministic COW KV-affinity routing for pinned sessions so
;;;     shared-prefix tree branches never trigger wasted remote prefill.
;;;   - Enforces fail-closed `Audit0ULP` node custody: an `Audit0ULP` request is
;;;     NEVER silently downgraded to a `FastCommodity`-only worker shard.
;;;   - Advances a monotonic `cluster-epoch` on worker disconnect or cross-node
;;;     reclaim, rejecting stale-epoch route tickets and reclaiming zombie COW
;;;     KV slabs in parallel across remote workers via `with-actor-nursery`.

(import :std/actor
        :std/control
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/mutex-guard
        :std/sync/threads
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/epoch-ledger)

(export proto:/kontinuum-cluster
        cluster-worker
        cluster-worker?
        cluster-state
        cluster-state?
        estimate-worker-placement-ms
        select-worker-cost-aware!
        start-cluster-router!
        cluster-call
        cluster-call-async
        cluster-fanout-branches!)

(def proto:/kontinuum-cluster "/tao3k/kontinuum/cluster/v1")

(defstruct cluster-worker
  ((node-id         : :string)
   (did             : :string)
   (peer            : Peer)         ;; remote Handle OR local LocalActor
   (linear-mode     : :string)      ;; "fast" or "audit"
   (linear-0ulp?    : :boolean)
   (healthy-b       : AtomicFxBox)  ;; 1=healthy, 0=down
   (epoch-b         : AtomicFxBox)  ;; synced to cluster-epoch
   (inflight-b      : AtomicFxBox)
   (served-b        : AtomicFxBox)
   (affinity-b      : AtomicFxBox)
   (queue-hint-ms-b : AtomicFxBox)) ;; calibrated queue wait estimate (ms)
  final: #t)

(defstruct cluster-state
  ((ehost               : :object)      ;; #f or ensemble-actor-host
   (actor-host          : :object)      ;; #f or ActorHost
   (epoch-ledger        :? coordinator-epoch-ledger) ;; #f or POSIX atomic fsync+rename epoch ledger
   (mu                  : :mutex)
   (workers             : :list)        ;; list of cluster-worker
   (affinity            :~ hash-table?) ;; sid -> (cons node-id epoch)
   (epoch-b             : AtomicFxBox)  ;; monotonic clusterEpoch
   (affinity-hits-b     : AtomicFxBox)
   (cost-spills-b       : AtomicFxBox)  ;; cost-aware spills off congested KV-pinned nodes
   (audit-rejects-b     : AtomicFxBox)
   (failover-events-b   : AtomicFxBox)
   (lost-kv-recoveries-b : AtomicFxBox)
   (ckpt-migrations-b   : AtomicFxBox)
   (stale-rejects-b     : AtomicFxBox)
   (reclaims-b          : AtomicFxBox)
   (nursery-fanouts-b   : AtomicFxBox)
   (rpc-calls-b         : AtomicFxBox))
  final: #t)

(def (worker-healthy? (w : cluster-worker))
  => :boolean
  (fx= (atomic-fxbox-ref (cluster-worker-healthy-b w) (memory-order acquire)) 1))

;; Exact formal admission predicate matching `DistributedActorCluster.lean::workerAdmitted`.
(def (worker-admitted? (ce : :fixnum) (require-0ulp? : :boolean) (w : cluster-worker))
  => :boolean
  (using (cw w :- cluster-worker)
    (and (worker-healthy? cw)
         (fx= (atomic-fxbox-ref cw.epoch-b (memory-order acquire)) ce)
         (if require-0ulp?
           (and (equal? cw.linear-mode "audit") cw.linear-0ulp?)
           #t))))

(def (find-worker-by-id (workers : :list) (node-id : :string))
  (let lp ((ws workers))
    (cond
     ((null? ws) #f)
     ((equal? (cluster-worker-node-id (car ws)) node-id) (car ws))
     (else (lp (cdr ws))))))

(def (find-worker-by-did (workers : :list) (did : :string))
  (let lp ((ws workers))
    (cond
     ((null? ws) #f)
     ((equal? (cluster-worker-did (car ws)) did) (car ws))
     (else (lp (cdr ws))))))

;; Advance monotonic clusterEpoch and synchronize surviving healthy workers + affinity entries.
(def (bump-cluster-epoch-locked! (cs : cluster-state) (dead-node-id :? :string))
  => :fixnum
  (using (s cs :- cluster-state)
    (let ((new-ep (fx+ (atomic-fxbox-fetch-add! s.epoch-b 1 (memory-order acquire-release)) 1)))
      (when (coordinator-epoch-ledger? s.epoch-ledger)
        (epoch-ledger-commit! s.epoch-ledger new-ep))
      (for-each
        (lambda (w)
          (when (worker-healthy? w)
            (atomic-fxbox-set! (cluster-worker-epoch-b w) new-ep (memory-order release))))
        s.workers)
      ;; Evict affinity entries owned by dead worker; advance surviving entries to new-ep.
      (let ((to-remove '())
            (to-update '()))
        (hash-for-each
          (lambda (sid entry)
            (let ((owner (car entry)))
              (if (and dead-node-id (equal? owner dead-node-id))
                (set! to-remove (cons sid to-remove))
                (set! to-update (cons (cons sid owner) to-update)))))
          s.affinity)
        (for-each (lambda (sid) (hash-remove! s.affinity sid)) to-remove)
        (for-each (lambda (p) (hash-put! s.affinity (car p) (cons (cdr p) new-ep))) to-update))
      new-ep)))

(def (mark-worker-down! (cs : cluster-state) (node-id-or-did : :string))
  => :fixnum
  (using (s cs :- cluster-state)
    (do-with-lock s.mu
      (let ((w (or (find-worker-by-id s.workers node-id-or-did)
                   (find-worker-by-did s.workers node-id-or-did))))
        (if (and w (fx= (atomic-fxbox-swap! (cluster-worker-healthy-b w) 0 (memory-order acquire-release)) 1))
          (begin
            (atomic-fxbox-fetch-add! s.failover-events-b 1 (memory-order relaxed))
            (bump-cluster-epoch-locked! s (cluster-worker-node-id w)))
          (atomic-fxbox-ref s.epoch-b (memory-order acquire)))))))

(def (select-least-inflight (candidates : :list))
  (let lp ((best (car candidates))
           (best-load (atomic-fxbox-ref (cluster-worker-inflight-b (car candidates)) (memory-order acquire)))
           (best-served (atomic-fxbox-ref (cluster-worker-served-b (car candidates)) (memory-order acquire)))
           (rest (cdr candidates)))
    (if (null? rest)
      best
      (let* ((w (car rest))
             (ld (atomic-fxbox-ref (cluster-worker-inflight-b w) (memory-order acquire)))
             (sv (atomic-fxbox-ref (cluster-worker-served-b w) (memory-order acquire))))
        (if (or (fx< ld best-load)
                (and (fx= ld best-load) (fx< sv best-served)))
          (lp w ld sv (cdr rest))
          (lp best best-load best-served (cdr rest)))))))

;; Returns `(values worker affinity-hit? effective-parent-sid route-epoch)` or `(values #f #f #f ce)`.
(def (select-worker-for-request! (cs : cluster-state)
                                 (session-id :? :string)
                                 (parent-sid :? :string)
                                 (require-0ulp? : :boolean))
  (using (s cs :- cluster-state)
    (do-with-lock s.mu
      (let* ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
             (lookup-sid (or parent-sid session-id))
             (pinned (and lookup-sid (hash-get s.affinity lookup-sid))))
        (if (and pinned (fx= (cdr pinned) ce))
          (let ((owner (find-worker-by-id s.workers (car pinned))))
            (if (and owner (worker-admitted? ce require-0ulp? owner))
              (begin
                (atomic-fxbox-fetch-add! (cluster-worker-affinity-b owner) 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! s.affinity-hits-b 1 (memory-order relaxed))
                (values owner #t parent-sid ce))
              (let ((eligible (filter (lambda (w) (worker-admitted? ce require-0ulp? w)) s.workers)))
                (if (null? eligible)
                  (begin
                    (when require-0ulp?
                      (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
                    (values #f #f #f ce))
                  (values (select-least-inflight eligible) #f #f ce)))))
          (let ((eligible (filter (lambda (w) (worker-admitted? ce require-0ulp? w)) s.workers)))
            (if (null? eligible)
              (begin
                (when require-0ulp?
                  (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
                (values #f #f #f ce))
              (values (select-least-inflight eligible) #f parent-sid ce))))))))

;; Cost-Aware Inference State-Placement estimator (`StatePlacementRouting.lean`):
;; Jointly weighs KV reuse savings (`cold-prefill-ms`), queueing wait (`inflight` +
;; calibrated `queue-hint-ms`), and branch fan-out contention (`branch-count`).
;; Returns `(values total-ms queue-ms prefill-ms branch-ms)`.
(def (estimate-worker-placement-ms (w : cluster-worker)
                                   (kv-hit? : :boolean)
                                   (prefix-tokens : :fixnum)
                                   (branch-count : :fixnum)
                                   (per-slot-queue-ms : :flonum)
                                   (prefill-ms-per-tok : :flonum))
  (using (cw w :- cluster-worker)
    (let* ((infl (atomic-fxbox-ref cw.inflight-b (memory-order acquire)))
           (qhint (exact->inexact (atomic-fxbox-ref cw.queue-hint-ms-b (memory-order acquire))))
           (qwait (max qhint (* (exact->inexact infl) per-slot-queue-ms)))
           (pfill (if kv-hit? 0.0 (* (exact->inexact (fxmax 0 prefix-tokens)) prefill-ms-per-tok)))
           (brpen (* (exact->inexact (fxmax 0 (fx- branch-count 1)))
                     (max (* (exact->inexact infl) 4.0) (* qhint 0.15)))))
      (values (+ qwait pfill brpen) qwait pfill brpen))))

;; Cost-Aware State-Placement selection (`StatePlacementRouting.lean` Thms 1--5):
;; Strictly filters by `worker-admitted?` (`Audit0ULP` custody + `cluster-epoch`) first,
;; then selects the minimum estimated total latency across all admitted workers,
;; Pareto-dominating both naive idle-node routing and blind KV-affinity pinning.
;; Returns `(values worker affinity-hit? spilled? eff-parent ce total-ms q-ms pf-ms)`.
(def (select-worker-cost-aware! (cs : cluster-state)
                                (session-id :? :string)
                                (parent-sid :? :string)
                                (prefix-tokens : :fixnum)
                                (branch-count : :fixnum)
                                (per-slot-queue-ms : :flonum)
                                (prefill-ms-per-tok : :flonum)
                                (require-0ulp? : :boolean)
                                reserve-inflight?: (reserve? : :boolean := #f))
  (using (s cs :- cluster-state)
    (do-with-lock s.mu
      (let* ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
             (lookup-sid (or parent-sid session-id))
             (pinned (and lookup-sid (hash-get s.affinity lookup-sid)))
             (pinned-id (and pinned (fx= (cdr pinned) ce) (car pinned)))
             (eligible (filter (lambda (w) (worker-admitted? ce require-0ulp? w)) s.workers)))
        (if (null? eligible)
          (begin
            (when require-0ulp?
              (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
            (values #f #f #f #f ce 0.0 0.0 0.0))
          (let lp ((ws eligible)
                   (best #f) (best-hit? #f)
                   (best-tot 1e18) (best-q 0.0) (best-pf 0.0))
            (if (null? ws)
              (let ((spilled? (and pinned-id (not best-hit?) #t)))
                (when best-hit?
                  (atomic-fxbox-fetch-add! (cluster-worker-affinity-b best) 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! s.affinity-hits-b 1 (memory-order relaxed)))
                (when spilled?
                  (atomic-fxbox-fetch-add! s.cost-spills-b 1 (memory-order relaxed)))
                (when reserve?
                  (atomic-fxbox-fetch-add! (cluster-worker-inflight-b best) 1 (memory-order acquire-release)))
                (values best best-hit? spilled? (if best-hit? parent-sid #f)
                        ce best-tot best-q best-pf))
              (let* ((w (car ws))
                     (hit? (and pinned-id (equal? (cluster-worker-node-id w) pinned-id) #t)))
                (let-values (((tot q pf _br)
                              (estimate-worker-placement-ms
                                w hit? prefix-tokens branch-count
                                per-slot-queue-ms prefill-ms-per-tok)))
                  (if (or (not best)
                          (< tot best-tot)
                          (and (= tot best-tot) hit? (not best-hit?)))
                    (lp (cdr ws) w hit? tot q pf)
                    (lp (cdr ws) best best-hit? best-tot best-q best-pf)))))))))))

(def (dispatch-generate-placed! (cs : cluster-state)
                                req-id prompt-str max-toks ban-substr
                                session-id tool-ttl-ms timeout-ms contract
                                parent-sid scfg prefix-tokens branch-count
                                per-slot-queue-ms prefill-ms-per-tok require-0ulp?)
  (using (s cs :- cluster-state)
    (let* ((ctx-audit? (equal? (actor-context-ref 'linear-mode) "audit"))
           (eff-require-0ulp? (or require-0ulp? ctx-audit?))
           (max-attempts 2))
      (let attempt ((try-idx 0) (cur-parent parent-sid) (failed-from #f))
        (let-values (((worker aff-hit? spilled? eff-parent _ep est-tot est-q est-pf)
                      (select-worker-cost-aware!
                        s session-id cur-parent prefix-tokens branch-count
                        (exact->inexact per-slot-queue-ms)
                        (exact->inexact prefill-ms-per-tok)
                        eff-require-0ulp?
                        reserve-inflight?: #t)))
          (if (not worker)
            (append
              `((error . ,(if eff-require-0ulp? 'audit-0ulp-fail-closed 'cluster-unavailable))
                (require-0ulp . ,eff-require-0ulp?)
                (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire))))
              (if failed-from `((failed-over-from . ,failed-from)) '()))
            (let* ((wnode (cluster-worker-node-id worker))
                   (run-call
                    (lambda ()
                      (unwind-protect
                        (with-catch
                         (lambda (e)
                           (mark-worker-down! s wnode)
                           (cons 'rpc-failed (error-message e)))
                         (lambda ()
                           (let ((res (engine-actor-call
                                        (cluster-worker-peer worker)
                                        ['generate req-id prompt-str max-toks ban-substr
                                                   session-id tool-ttl-ms timeout-ms contract
                                                   eff-parent scfg]
                                        timeout: (max 5.0 (/ (exact->inexact timeout-ms) 1000.0)))))
                             (atomic-fxbox-fetch-add! (cluster-worker-served-b worker) 1 (memory-order relaxed))
                             (when session-id
                               (do-with-lock s.mu
                                 (when (worker-healthy? worker)
                                   (let ((ep-now (atomic-fxbox-ref s.epoch-b (memory-order acquire))))
                                     (hash-put! s.affinity session-id
                                                (cons wnode ep-now))))))
                             (when failed-from
                               (atomic-fxbox-fetch-add! s.lost-kv-recoveries-b 1 (memory-order relaxed)))
                             (cons 'ok
                                   (append
                                     `((node-id . ,wnode)
                                       (affinity-hit . ,aff-hit?)
                                       (spilled-from-affinity . ,spilled?)
                                       (recovered-from-crash . ,(and failed-from #t))
                                       (failed-over-from . ,failed-from)
                                       (kv-rebuilt-on-failover . ,(and failed-from #t))
                                       (est-total-ms . ,est-tot)
                                       (est-queue-ms . ,est-q)
                                       (est-prefill-ms . ,est-pf)
                                       (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire))))
                                     res)))))
                        (atomic-fxbox-fetch-add! (cluster-worker-inflight-b worker) -1 (memory-order acquire-release)))))
                   (outcome (if s.actor-host
                              (parameterize ((current-actor-host s.actor-host)) (run-call))
                              (run-call))))
              (if (eq? (car outcome) 'ok)
                (cdr outcome)
                ;; Automatic failed-branch lost-KV recovery on crash: drop lost in-memory
                ;; `parent-sid` and retry on a surviving admitted shard (`Audit0ULP` fail-closed).
                (if (fx< (fx+ try-idx 1) max-attempts)
                  (attempt (fx+ try-idx 1) #f wnode)
                  `((error . worker-rpc-failed)
                    (node-id . ,wnode)
                    (failed-over-from . ,failed-from)
                    (detail . ,(cdr outcome))
                    (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire)))))))))))))

(def (dispatch-generate-to-cluster! (cs : cluster-state)
                                    req-id prompt-str max-toks ban-substr
                                    session-id tool-ttl-ms timeout-ms contract
                                    parent-sid scfg require-0ulp?)
  (using (s cs :- cluster-state)
    (let ((ctx-audit? (equal? (actor-context-ref 'linear-mode) "audit")))
      (let ((eff-require-0ulp? (or require-0ulp? ctx-audit?)))
        (let-values (((worker aff-hit? eff-parent _ep)
                      (select-worker-for-request! s session-id parent-sid eff-require-0ulp?)))
          (if (not worker)
            `((error . ,(if eff-require-0ulp? 'audit-0ulp-fail-closed 'cluster-unavailable))
              (require-0ulp . ,eff-require-0ulp?)
              (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire))))
            (let ((run-call
                   (lambda ()
                     (atomic-fxbox-fetch-add! (cluster-worker-inflight-b worker) 1 (memory-order relaxed))
                     (unwind-protect
                       (with-catch
                        (lambda (e)
                          (mark-worker-down! s (cluster-worker-node-id worker))
                          `((error . worker-rpc-failed)
                            (node-id . ,(cluster-worker-node-id worker))
                            (detail . ,(error-message e))))
                        (lambda ()
                          (let ((res (engine-actor-call
                                       (cluster-worker-peer worker)
                                       ['generate req-id prompt-str max-toks ban-substr
                                                  session-id tool-ttl-ms timeout-ms contract
                                                  eff-parent scfg]
                                       timeout: (max 5.0 (/ (exact->inexact timeout-ms) 1000.0)))))
                            (atomic-fxbox-fetch-add! (cluster-worker-served-b worker) 1 (memory-order relaxed))
                            (when session-id
                              (do-with-lock s.mu
                                (when (worker-healthy? worker)
                                  (let ((ep-now (atomic-fxbox-ref s.epoch-b (memory-order acquire))))
                                    (hash-put! s.affinity session-id
                                               (cons (cluster-worker-node-id worker) ep-now))))))
                            (append `((node-id . ,(cluster-worker-node-id worker))
                                      (affinity-hit . ,aff-hit?)
                                      (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire))))
                                    res))))
                       (atomic-fxbox-fetch-add! (cluster-worker-inflight-b worker) -1 (memory-order relaxed))))))
              (if s.actor-host
                (parameterize ((current-actor-host s.actor-host)) (run-call))
                (run-call)))))))))

(def (reclaim-sessions-across-cluster! (cs : cluster-state) (sids : :list))
  => :list
  (using (s cs :- cluster-state)
    (let* ((by-worker (make-hash-table))
           (new-ep
            (do-with-lock s.mu
              (for-each
                (lambda (sid)
                  (let ((entry (hash-get s.affinity sid)))
                    (when entry
                      (let ((w (find-worker-by-id s.workers (car entry))))
                        (when (and w (worker-healthy? w))
                          (hash-put! by-worker (cluster-worker-node-id w)
                                     (cons sid (or (hash-get by-worker (cluster-worker-node-id w)) '()))))))
                    (hash-remove! s.affinity sid)))
                sids)
              (when (and (fx= (hash-length by-worker) 0) (pair? sids))
                (for-each
                  (lambda (w)
                    (when (worker-healthy? w)
                      (hash-put! by-worker (cluster-worker-node-id w) sids)))
                  s.workers))
              (bump-cluster-epoch-locked! s #f)))
           (targets (hash->list by-worker))
           (total-box (make-atomic-fxbox 0)))
      (atomic-fxbox-fetch-add! s.reclaims-b 1 (memory-order relaxed))
      (when (pair? targets)
        (let ((do-reclaim
               (lambda ()
                 (with-actor-nursery
                   (lambda (an)
                     (for-each
                       (lambda (pair)
                         (let* ((nid (car pair))
                                (node-sids (cdr pair))
                                (w (do-with-lock s.mu (find-worker-by-id s.workers nid))))
                           (when (and w (worker-healthy? w))
                             (nursery-spawn-actor/name an (list 'kont-cluster-reclaim nid)
                               (lambda ()
                                 (let ((n (with-catch
                                           (lambda (_) 0)
                                           (lambda ()
                                             (engine-actor-call
                                               (cluster-worker-peer w)
                                               ['release-sessions node-sids]
                                               timeout: 15.0)))))
                                   (when (fixnum? n)
                                     (atomic-fxbox-fetch-add! total-box n (memory-order relaxed)))))))))
                       targets))))))
          (if s.actor-host
            (parameterize ((current-actor-host s.actor-host)) (do-reclaim))
            (do-reclaim))))
      `((reclaimed . ,(atomic-fxbox-ref total-box (memory-order acquire)))
        (cluster-epoch . ,new-ep)))))

;; Cross-Node Distributed Parallel SRFI-226/230 Tree-Race with
;; Fail-Closed Audit0ULP Shard Custody, Unique SRFI-230 Atomic CAS Winner,
;; Monotonic Cluster-Epoch Advance, and Live Remote `['cancel-tree-race ...]` Broadcast.
(def (alist-get/cr al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (dispatch-distributed-tree-race! (cs : cluster-state)
                                      (race-id : :string)
                                      (prompt-str : :string)
                                      (dfa-regex : :string)
                                      (ckpt-delim :? :string)
                                      (prefix-max-steps : :fixnum)
                                      (shard-configs : :list)
                                      (max-repairs : :fixnum)
                                      (require-0ulp? : :boolean))
  => :list
  (using (s cs :- cluster-state)
    (let* ((ctx-audit? (equal? (actor-context-ref 'linear-mode) "audit"))
           (eff-req-0ulp? (or require-0ulp? ctx-audit?)))
      (let-values (((admitted excluded-fast-n)
                    (do-with-lock s.mu
                      (let* ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                             (healthy (filter worker-healthy? s.workers))
                             (ok-ws (filter (lambda (w) (worker-admitted? ce eff-req-0ulp? w)) healthy))
                             (excl (fx- (length healthy) (length ok-ws))))
                        (when (and (null? ok-ws) eff-req-0ulp?)
                          (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
                        (values ok-ws excl)))))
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
                 (win-box (make-atomic-fxbox -1))
                 (win-node-box (box #f))
                 (win-json-box (box ""))
                 (cancel-bcast-box (make-atomic-fxbox 0))
                 (dead-shards-box (make-atomic-fxbox 0))
                 (run-race
                  (lambda ()
                    (with-actor-nursery
                      (lambda (an)
                        (let lp ((xs assignments) (k 0))
                          (when (pair? xs)
                            (let* ((pair (car xs))
                                   (w (car pair))
                                   (cfg (cdr pair))
                                   (sh-max-toks (list-ref cfg 0))
                                   (sh-branches (list-ref cfg 1))
                                   (idx k))
                              (nursery-spawn-actor/name an (list 'kont-dist-race race-id idx)
                                (lambda ()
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
                                                        ['tree-repair-race-shard race-id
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
                                        (when (fx= (atomic-fxbox-compare-and-swap! win-box -1 idx) -1)
                                          (set-box! win-node-box (cluster-worker-node-id w))
                                          (let* ((brs (alist-get/cr res 'branches '()))
                                                 (wbr (and (pair? brs) (fx< widx (length brs)) (list-ref brs widx))))
                                            (when wbr
                                              (set-box! win-json-box (alist-get/cr wbr 'full-text ""))))
                                          (do-with-lock s.mu (bump-cluster-epoch-locked! s #f))
                                          ;; Broadcast live remote cancel ONLY to healthy losing sibling workers
                                          ;; (`CrashResilientDistributedRace.lean::crash_survivor_wins_cas_and_never_cancels_dead`).
                                          (let clp ((ys assignments) (j 0))
                                            (when (pair? ys)
                                              (unless (fx= j idx)
                                                (let ((lw (car (car ys))))
                                                  (when (worker-healthy? lw)
                                                    (atomic-fxbox-fetch-add! cancel-bcast-box 1 (memory-order relaxed))
                                                    (nursery-spawn-actor/name an (list 'kont-dist-cancel race-id j)
                                                      (lambda ()
                                                        (with-catch
                                                          (lambda (_ce) (mark-worker-down! s (cluster-worker-node-id lw)))
                                                          (lambda ()
                                                            (engine-actor-call
                                                              (cluster-worker-peer lw)
                                                              ['cancel-tree-race race-id]
                                                              timeout: 5.0))))))))
                                              (clp (cdr ys) (fx+ j 1)))))))))))
                            (lp (cdr xs) (fx+ k 1)))))))))
            (if s.actor-host
              (parameterize ((current-actor-host s.actor-host)) (run-race))
              (run-race))
            (let* ((res-list (vector->list results))
                   (win-idx (atomic-fxbox-ref win-box (memory-order acquire)))
                   (dead-n  (atomic-fxbox-ref dead-shards-box (memory-order acquire)))
                   (cancelled-n
                    (length (filter (lambda (r) (eq? (alist-get/cr r 'cancelled-by-coordinator #f) #t))
                                    res-list))))
              `((race-id . ,race-id)
                (require-0ulp . ,eff-req-0ulp?)
                (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                (admitted-shards . ,n-shards)
                (excluded-fast-shards . ,excluded-fast-n)
                (dead-shards . ,dead-n)
                (failover-events . ,(atomic-fxbox-ref s.failover-events-b (memory-order acquire)))
                (fail-closed . ,(and eff-req-0ulp? (fx< win-idx 0)))
                (winner-shard-idx . ,win-idx)
                (winner-node-id . ,(unbox win-node-box))
                (winner-json . ,(unbox win-json-box))
                (cancel-broadcasts-sent . ,(atomic-fxbox-ref cancel-bcast-box (memory-order acquire)))
                (remote-cancelled-shards . ,cancelled-n)
                (shard-results . ,res-list)))))))))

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
