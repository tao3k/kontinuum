;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   ActorProtocolZeroMutexClosure
;;;
;;; Distributed Cluster Worker Registry, Epoch Admission & Cost-Aware Placement
;;; (`server/actor-protocol/cluster-placement.ss`, zero raw mutexes: inline CAS
;;; COW worker list, wait-free `AffinityDirectory`, monotonic CAS-max epoch sync).

(import :std/actor
        :std/error
        :std/sync/atomic
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/emmu-kv/features/epoch-ledger/ledger
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export proto:/kontinuum-cluster
        (struct-out cluster-worker)
        (struct-out cluster-state)
        cluster-state-workers-atomic
        cluster-state-register-worker!
        worker-healthy?
        worker-admitted?
        find-worker-by-id
        find-worker-by-did
        bump-cluster-epoch-locked!
        cluster-set-worker-down-hook!
        mark-worker-down!
        select-least-inflight
        select-worker-for-request!
        estimate-worker-placement-ms
        select-worker-cost-aware!
        cluster-topic-directory
        cluster-affinity-directory
        cluster-affinity-lookup-fast
        select-worker-expert-aware!
        route-fact-retraction-partitioned!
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
  ((ehost               :? :object)     ;; #f or ensemble-actor-host
   (actor-host          :? :object)     ;; #f or ActorHost
   (epoch-ledger        :? coordinator-epoch-ledger) ;; #f or POSIX atomic fsync+rename epoch ledger
   (fallback-pool       :- :t)          ;; inline atomic lazy fallback dispatch pool (0 mutexes)
   (workers             :- :t)          ;; inline atomic COW list of cluster-worker
   (affinity            : :t)           ;; retained for 17-field ABI compatibility (runtime uses AffinityDirectory)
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

(def (cluster-state-workers-atomic (cs : cluster-state)) => :list
  (:- (struct-atomic-ref cluster-state cs workers acquire) :list))

(def (%cas-max-fxbox! (b : AtomicFxBox) (cand : :fixnum)) => :void
  (let cas ()
    (let ((cur (atomic-fxbox-ref b (memory-order acquire))))
      (when (fx> cand cur)
        (unless (fx= (atomic-fxbox-compare-and-swap! b cur cand (memory-order acquire-release)) cur)
          (cas)))))
  (void))

(def (cluster-state-register-worker! (cs : cluster-state) (w : cluster-worker)) => :fixnum
  (using (s cs :- cluster-state)
    (let cas ()
      (let* ((cur (:- (struct-atomic-ref cluster-state s workers acquire) :list))
             (nxt (append cur (list w))))
        (unless (eq? (struct-atomic-cas! cluster-state s workers cur nxt acquire-release) cur)
          (cas))))
    ;; Re-read epoch after CAS install so concurrent epoch bumps never leave worker stale.
    (let ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire))))
      (%cas-max-fxbox! (cluster-worker-epoch-b w) ce)
      ce)))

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

;; Per-`cluster-state` wait-free TopicDirectory + AffinityDirectory (`REQ-ANIP-2/4/5`),
;; attached via `eq?` `ConcurrentTable` to keep `make-cluster-state` ABI 100% unchanged.
(def %cluster-mesh-ct (new-eq-concurrent-table 32))

(def (%get-cluster-mesh (cs : cluster-state))
  (eq-ct-get-or-create! %cluster-mesh-ct cs
    (lambda () (cons (new-topic-directory 1024) (new-affinity-directory 1024)))))

(def (cluster-topic-directory (cs : cluster-state)) => topic-directory
  (:- (car (%get-cluster-mesh cs)) topic-directory))

(def (cluster-affinity-directory (cs : cluster-state)) => affinity-directory
  (:- (cdr (%get-cluster-mesh cs)) affinity-directory))

;; 100% wait-free prefix/session affinity lookup against current monotonic cluster epoch.
(def (cluster-affinity-lookup-fast (cs : cluster-state) (key : :string))
  (let ((ce (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire))))
    (affinity-lookup (cluster-affinity-directory cs) key ce)))

;; Advance monotonic clusterEpoch and synchronize surviving healthy workers + affinity entries
;; via lock-free monotonic CAS-max (out-of-order concurrent bumps never regress worker epochs).
(def (bump-cluster-epoch-locked! (cs : cluster-state) (dead-node-id :? :string))
  => :fixnum
  (using (s cs :- cluster-state)
    (let ((new-ep (fx+ (atomic-fxbox-fetch-add! s.epoch-b 1 (memory-order acquire-release)) 1)))
      (when (coordinator-epoch-ledger? s.epoch-ledger)
        (epoch-ledger-commit! s.epoch-ledger new-ep))
      (for-each
        (lambda (w)
          (when (worker-healthy? w)
            (%cas-max-fxbox! (cluster-worker-epoch-b w) new-ep)))
        (cluster-state-workers-atomic s))
      (let ((raw (eq-ct-ref %cluster-mesh-ct cs)))
        (when (pair? raw)
          (when dead-node-id
            (topic-directory-remove-node! (:- (car raw) topic-directory) dead-node-id))
          (affinity-advance-epoch! (:- (cdr raw) affinity-directory) new-ep dead-node-id)))
      new-ep)))

;; Per-`cluster-state` disconnect hook invoked whenever a healthy worker transitions `1 -> 0`.
(def %cluster-down-hook-ct (new-eq-concurrent-table 32))

(def (cluster-set-worker-down-hook! (cs : cluster-state) hook) => :void
  (let ((b (eq-ct-get-or-create! %cluster-down-hook-ct cs (lambda () (box #f)))))
    (set-box! b hook)))

(def (mark-worker-down! (cs : cluster-state) (node-id-or-did : :string))
  => :fixnum
  (using (s cs :- cluster-state)
    (let* ((ws (cluster-state-workers-atomic s))
           (w  (or (find-worker-by-id ws node-id-or-did)
                   (find-worker-by-did ws node-id-or-did))))
      (if (and w (fx= (atomic-fxbox-swap! (cluster-worker-healthy-b w) 0 (memory-order acquire-release)) 1))
        (let* ((wid    (cluster-worker-node-id w))
               (_      (atomic-fxbox-fetch-add! s.failover-events-b 1 (memory-order relaxed)))
               (new-ep (bump-cluster-epoch-locked! s wid))
               (b      (eq-ct-ref %cluster-down-hook-ct cs))
               (hook   (and (box? b) (unbox b))))
          (when (procedure? hook)
            (with-catch
              (lambda (e)
                (display (string-append "[cluster-placement] down-hook fault: "
                                        (error-message e) "\n")
                         (host-console-error-port)))
              (lambda () (hook cs wid new-ep))))
          new-ep)
        (atomic-fxbox-ref s.epoch-b (memory-order acquire))))))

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
;; Wait-free hot read path via immutable COW `s.workers` + lock-free `affinity-directory` (`REQ-ANIP-2`).
(def (select-worker-for-request! (cs : cluster-state)
                                 (session-id :? :string)
                                 (parent-sid :? :string)
                                 (require-0ulp? : :boolean))
  (using (s cs :- cluster-state)
    (let* ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
           (ws (cluster-state-workers-atomic s))
           (lookup-sid (or parent-sid session-id))
           (ae (and lookup-sid (affinity-lookup (cluster-affinity-directory s) lookup-sid ce)))
           (pinned-id (and (affinity-entry? ae) (affinity-entry-node-id (:- ae affinity-entry)))))
      (if pinned-id
        (let ((owner (find-worker-by-id ws pinned-id)))
          (if (and owner (worker-admitted? ce require-0ulp? owner))
            (begin
              (atomic-fxbox-fetch-add! (cluster-worker-affinity-b owner) 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.affinity-hits-b 1 (memory-order relaxed))
              (values owner #t parent-sid ce))
            (let ((eligible (filter (lambda (w) (worker-admitted? ce require-0ulp? w)) ws)))
              (if (null? eligible)
                (begin
                  (when require-0ulp?
                    (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
                  (values #f #f #f ce))
                (values (select-least-inflight eligible) #f #f ce)))))
        (let ((eligible (filter (lambda (w) (worker-admitted? ce require-0ulp? w)) ws)))
          (if (null? eligible)
            (begin
              (when require-0ulp?
                (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
              (values #f #f #f ce))
            (values (select-least-inflight eligible) #f parent-sid ce)))))))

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
    (let* ((ce (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
           (ws (cluster-state-workers-atomic s))
           (lookup-sid (or parent-sid session-id))
           (ae (and lookup-sid (affinity-lookup (cluster-affinity-directory s) lookup-sid ce)))
           (pinned-id (and (affinity-entry? ae) (affinity-entry-node-id (:- ae affinity-entry))))
           (eligible (filter (lambda (w) (worker-admitted? ce require-0ulp? w)) ws)))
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
                  (lp (cdr ws) best best-hit? best-tot best-q best-pf))))))))))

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
                             (when (and session-id (worker-healthy? worker))
                               (let ((ep-now (atomic-fxbox-ref s.epoch-b (memory-order acquire))))
                                 (affinity-put! (cluster-affinity-directory s)
                                                session-id wnode ep-now 0 "")))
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
                            (when (and session-id (worker-healthy? worker))
                              (let ((ep-now (atomic-fxbox-ref s.epoch-b (memory-order acquire))))
                                (affinity-put! (cluster-affinity-directory s)
                                               session-id (cluster-worker-node-id worker)
                                               ep-now 0 "")))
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
           (ws        (cluster-state-workers-atomic s))
           (adir      (cluster-affinity-directory s))
           (ce        (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
           (_         (begin
                        (for-each
                          (lambda (sid)
                            (let ((ae (affinity-lookup adir sid ce)))
                              (when (affinity-entry? ae)
                                (let ((w (find-worker-by-id ws (affinity-entry-node-id (:- ae affinity-entry)))))
                                  (when (and w (worker-healthy? w))
                                    (hash-put! by-worker (cluster-worker-node-id w)
                                               (cons sid (or (hash-get by-worker (cluster-worker-node-id w)) '())))))))
                            (affinity-delete! adir sid))
                          sids)
                        (when (and (fx= (hash-length by-worker) 0) (pair? sids))
                          (for-each
                            (lambda (w)
                              (when (worker-healthy? w)
                                (hash-put! by-worker (cluster-worker-node-id w) sids)))
                            ws))))
           (new-ep    (bump-cluster-epoch-locked! s #f))
           (targets   (hash->list by-worker))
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
                                (w (find-worker-by-id (cluster-state-workers-atomic s) nid)))
                           (when (and w (worker-healthy? w))
                             (nursery-spawn-actor/name an (list 'kont-cluster-reclaim nid)
                               (lambda ()
                                 (let ((n (with-catch
                                           (lambda (e) (display-exception e (host-console-error-port)) 0)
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

;; MoE Hot-Expert Affinity + KV Cost-Aware Placement (`REQ-ANIP-5`):
;; Wait-free hot read path over immutable COW `s.workers` + `affinity-directory`.
;; Strictly filters by `worker-admitted?` (`Audit0ULP` fail-closed + `cluster-epoch`),
;; then scores each candidate by `estimate-worker-placement-ms + cold_misses * cold-expert-ms`.
;; Returns `(values worker aff-hit? spilled? eff-parent ce total-ms cold-misses warm-overlap)`.
(def (select-worker-expert-aware! (cs : cluster-state)
                                  (session-id :? :string)
                                  (parent-sid :? :string)
                                  (prefix-tokens : :fixnum)
                                  (branch-count : :fixnum)
                                  (per-slot-queue-ms : :flonum)
                                  (prefill-ms-per-tok : :flonum)
                                  (expert-ids : :list)
                                  (cold-expert-ms : :flonum)
                                  (require-0ulp? : :boolean))
  (using (s cs :- cluster-state)
    (let* ((req-bm    (expert-bitmap-from-ids expert-ids 256))
           (adir      (cluster-affinity-directory s))
           (ce        (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
           (lookup    (or parent-sid session-id))
           (ae        (and lookup (affinity-lookup adir lookup ce)))
           (pinned-id (and (affinity-entry? ae) (affinity-entry-node-id (:- ae affinity-entry))))
           (eligible  (filter (lambda (w) (worker-admitted? ce require-0ulp? w)) s.workers)))
      (if (null? eligible)
        (begin
          (when require-0ulp?
            (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
          (values #f #f #f #f ce 0.0 0 0))
        (let ((base-map (make-hash-table))
              (hit-map  (make-hash-table))
              (w-map    (make-hash-table))
              (nids     '()))
          (for-each
            (lambda (w)
              (let* ((nid  (cluster-worker-node-id w))
                     (hit? (and pinned-id (equal? nid pinned-id) #t)))
                (let-values (((tot _q _pf _br)
                              (estimate-worker-placement-ms
                                w hit? prefix-tokens branch-count
                                per-slot-queue-ms prefill-ms-per-tok)))
                  (hash-put! base-map nid tot)
                  (hash-put! hit-map nid hit?)
                  (hash-put! w-map nid w)
                  (set! nids (cons nid nids)))))
            eligible)
          (let-values (((best-id best-sc best-cold best-ov)
                        (select-expert-affinity-node
                          adir (reverse nids) req-bm cold-expert-ms
                          (lambda (nid) (hash-get base-map nid)))))
            (let* ((bw       (:- (hash-get w-map best-id) cluster-worker))
                   (bhit?    (and (hash-get hit-map best-id) #t))
                   (spilled? (and pinned-id (not bhit?) #t)))
              (when bhit?
                (atomic-fxbox-fetch-add! (cluster-worker-affinity-b bw) 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! s.affinity-hits-b 1 (memory-order relaxed)))
              (when spilled?
                (atomic-fxbox-fetch-add! s.cost-spills-b 1 (memory-order relaxed)))
              (values bw bhit? spilled? (if bhit? parent-sid #f)
                      ce best-sc best-cold best-ov))))))))

;; Partitioned Remote Fact-Retraction Routing (`REQ-ANIP-4`):
;; Wait-free topic lookup + COW `s.workers` read; zero `s.mu` acquisition on fan-out!
;; Routes binary `['fact-retract roots auto-abort?]` frames STRICTLY to healthy
;; nodes subscribed to `roots` (or hosting `opaque-top? = #t` continuations).
;; Unrelated healthy nodes and dead nodes receive ZERO frames!
(def (route-fact-retraction-partitioned! (cs : cluster-state)
                                         (roots : :list)
                                         (auto-abort? : :boolean := #f))
  => :list
  (using (s cs :- cluster-state)
    (let* ((tdir       (cluster-topic-directory s))
           (ws         (filter worker-healthy? s.workers))
           (healthy-n  (length ws))
           (target-ids (if (null? roots) '() (topic-directory-targets tdir roots)))
           (targets    (filter (lambda (w) (member (cluster-worker-node-id w) target-ids)) ws))
           (sent-n     (length targets))
           (sup-n      (fxmax 0 (fx- healthy-n sent-n)))
           (replies    (make-vector sent-n #f)))
      (topic-directory-record-dispatch! tdir sent-n healthy-n)
      (when (fx> sent-n 0)
        (let ((do-send
               (lambda ()
                 (with-actor-nursery
                   (lambda (an)
                     (let lp ((ts targets) (i 0))
                       (when (pair? ts)
                         (let ((w (car ts)) (idx i))
                           (nursery-spawn-actor/name an (list 'kont-fact-retract (cluster-worker-node-id w))
                             (lambda ()
                               (let ((nid (cluster-worker-node-id w)))
                                 (vector-set! replies idx
                                   (with-catch
                                     (lambda (e)
                                       (mark-worker-down! s nid)
                                       `((node-id . ,nid) (error . ,(error-message e))))
                                     (lambda ()
                                       (let ((r (engine-actor-call
                                                  (cluster-worker-peer w)
                                                  ['fact-retract roots auto-abort?]
                                                  timeout: 10.0)))
                                         (cons (cons 'node-id nid) (if (list? r) r `((reply . ,r))))))))))))
                         (lp (cdr ts) (fx+ i 1)))))))))
          (if s.actor-host
            (parameterize ((current-actor-host s.actor-host)) (do-send))
            (do-send))))
      `((roots . ,roots)
        (healthy-workers . ,healthy-n)
        (routed-frames . ,sent-n)
        (suppressed-frames . ,sup-n)
        (target-nodes . ,(map cluster-worker-node-id targets))
        (replies . ,(vector->list replies))))))

;; Cross-Node Distributed Parallel SRFI-226/230 Tree-Race with
;; Fail-Closed Audit0ULP Shard Custody, Unique SRFI-230 Atomic CAS Winner,
;; Monotonic Cluster-Epoch Advance, and Live Remote `['cancel-tree-race ...]` Broadcast.
