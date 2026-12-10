;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   NativeActorRaceQuorumStreamProtocol
;;;
;;; Native Gerbil Distributed KV-Affinity Cluster Router Actor & Zero-Thread
;;; `DirectReplyPeer` Tree-Race / CALM Quorum Fanout
;;; (`server/actor-protocol/cluster-router.ss`, `KontinuumDistributedActorCluster`).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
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
        :tao3k/kontinuum/server/actor-protocol/cluster-race-quorum-dispatch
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

;;; Pipelined zero-thread cross-node speculative branch fan-out using SRFI-226
;;; `with-actor-context` + native `cluster-call-async` `Completion` gather.
(def (cluster-fanout-branches! (router : Peer)
                               (actor-ctx : :list)
                               (branch-specs : :list)
                               actor-host: (host :? ActorHost := #f))
  => :list
  (let ((n (length branch-specs)))
    (if (fx= n 0)
      '()
      (let* ((results (make-vector n #f))
             (compls  (make-vector n #f))
             (run-fanout
              (lambda ()
                (with-actor-context actor-ctx
                  (lambda ()
                    (let flp ((xs branch-specs) (i 0))
                      (when (pair? xs)
                        (vector-set! compls i (cluster-call-async router (car xs)))
                        (flp (cdr xs) (fx+ i 1))))
                    (let glp ((i 0))
                      (when (fx< i n)
                        (let ((res (completion-wait! (:- (vector-ref compls i) Completion))))
                          (when (peer-disconnected-reply? res)
                            (error "remote cluster router disconnected" (peer-disconnected-did res)))
                          (vector-set! results i res))
                        (glp (fx+ i 1)))))))))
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
    (let ((th (spawn-actor
                (lambda ()
                  ;; Eagerly initialize `ActorState` so `thread-send-fast!` bumps `inbox-seq`
                  ;; and `<-` runs Gerbil-SMP's 96-iteration SMP adaptive spin-before-park.
                  (actor-local-state)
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
                                 ;; Streaming instant first-winner return + CALM k-of-n verb (`REQ-ANIP-3`).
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
                                 ;; Binary `:std/actor` topic mesh, wait-free affinity & MoE expert verbs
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
                                 ;; Binary P/D handoff, 4D Stock credit backpressure & takeover verbs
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
                      (serve-loop))))
                '() 'kontinuum-cluster-router #f)))
      (LocalActor th))))

(def (cluster-call (router : Peer) msg timeout: (timeo : :real := 30.0))
  (let ((res (actor-call router msg proto:/kontinuum-cluster timeout: timeo)))
    (if (peer-disconnected-reply? res)
      (error "remote cluster router disconnected" (peer-disconnected-did res))
      res)))

(def (cluster-call-async (router : Peer) msg timeout: (timeo : :real := 30.0))
  => Completion
  (actor-call-async router msg proto:/kontinuum-cluster timeout: timeo))
