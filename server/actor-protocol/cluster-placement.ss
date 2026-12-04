;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Distributed Cluster Worker Registry, Epoch Admission & Cost-Aware Placement
;;; (`server/actor-protocol/cluster-placement.ss`, split from `cluster-router.ss`).

(import :std/actor
        :std/error
        :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/epoch-ledger)

(export proto:/kontinuum-cluster
        (struct-out cluster-worker)
        (struct-out cluster-state)
        worker-healthy?
        worker-admitted?
        find-worker-by-id
        find-worker-by-did
        bump-cluster-epoch-locked!
        mark-worker-down!
        select-least-inflight
        select-worker-for-request!
        estimate-worker-placement-ms
        select-worker-cost-aware!
        dispatch-generate-placed!
        dispatch-generate-to-cluster!
        reclaim-sessions-across-cluster!)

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
