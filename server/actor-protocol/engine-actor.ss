;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Gerbil Actor Distributed & Concurrent Protocol Core
;;; (`server/actor-protocol/engine-actor.ss`, `KontinuumActorSmpEngine`,
;;; `KontinuumDistributedActorCluster`):
;;;   - Exposes `proto:/tao3k/kontinuum/engine/v1` via `:std/actor` (`LocalActor`
;;;     zero-hop `DirectReplyPeer` AND remote `:std/ensemble` `Handle`).
;;;   - Propagates active `current-actor-host` across spawned generation/reclaim
;;;     workers so `(send-reply! info in-reply)` transparently streams binary
;;;     `Envelope` replies over `:std/ensemble/network` TLS+UCAN connections.
;;;   - Drives structured multi-branch continuation-tree fan-out natively over
;;;     `with-actor-context` (SRFI-226 continuation marks), `with-actor-nursery`,
;;;     `nursery-spawn-actor/name` (zero orphan actors), lock-free `:std/sync/completion`,
;;;     and SRFI-230 atomic CAS pruning.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/actor
        :std/control
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/sampler-config
        :tao3k/kontinuum/server/epistemic-plane/plan-repair
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/kv-tiering-plane/kv-disk-store
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/scheduler-plane/scheduler-credit
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/shm-slab-lane
        :tao3k/kontinuum/server/actor-protocol/expert-mesh-directory
        :tao3k/kontinuum/server/actor-protocol/engine-fast-lanes
        :tao3k/kontinuum/server/actor-protocol/pd-slab-stage
        :tao3k/kontinuum/server/actor-protocol/slab-buffer-pool
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor
        :tao3k/kontinuum/server/actor-protocol/portable-checkpoint-actor
        :tao3k/kontinuum/server/actor-protocol/tree-repair-actor)

(export proto:/kontinuum-engine
        enrich-continuation-actor-context
        pd-descriptor-exec-mode
        pd-slab-stage-bind-pool!
        pd-slab-stage-bind-release-hook!
        pd-slab-stage-release-slabs!
        pd-slab-stage-put!
        pd-slab-stage-put-item!
        pd-slab-stage-take!
        pd-slab-stage-purge-peer!
        pd-slab-stage-purge-stage!
        pd-slab-stage-purge-stream!
        pd-slab-stage-stats
        engine-shm-audit-rejects
        engine-actor-fast-health!
        engine-actor-fast-cancel-race!
        engine-actor-fast-fact-retract!
        engine-actor-fast-watch-probe!
        engine-actor-fast-expert-hint!
        submit-actor-req-and-await!
        start-engine-actor!
        engine-actor-call
        engine-actor-call-async
        actor-fanout-branches!)

(def proto:/kontinuum-engine "/tao3k/kontinuum/engine/v1")

(def (%ea-al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

;; Classify incoming binary P/D descriptor into its live execution mode (`REQ-ANIP-2/6`).
(def (pd-descriptor-exec-mode desc (phase : :symbol := 'prefill)) => :symbol
  (let ((pr (%ea-al desc 'prompt #f))
        (rx (%ea-al desc 'dfa-regex #f))
        (pd (%ea-al desc 'portable-desc #f))
        (sc (%ea-al desc 'schema #f)))
    (cond
     ((and (eq? phase 'decode)
           (or (list? pd) (eq? sc 'unified-portable-checkpoint-v1)))
      'portable-checkpoint)
     ((and (eq? phase 'prefill)
           (string? pr) (fx> (string-length pr) 0)
           (string? rx) (fx> (string-length rx) 0))
      'portable-checkpoint)
     ((and (string? pr) (fx> (string-length pr) 0))
      'live-generate)
     (else 'descriptor-hash))))

(def (%live-pd-telemetry (st : server-state)) => :list
  (using (s st :- server-state)
    (let* ((live (emmu-arena-live-blocks s.arena))
           (free (fxmax 0 (fx- s.arena-blocks live)))
           (dm   (kv-disk-store-metrics))
           (kt   (registry-kt-epoch (default-continuation-registry))))
      `((arena-live-blocks . ,live)
        (arena-free-blocks . ,free)
        (arena-capacity . ,s.arena-blocks)
        (kt-epoch . ,kt)
        (disk-enabled . ,(kv-disk-store-enabled?))
        (disk-put-blocks . ,(hash-ref dm "put_blocks" 0))
        (disk-hit-blocks . ,(hash-ref dm "hit_blocks" 0))
        (credit-conserved . ,(server-credit-conserved? st))
        (linear-mode . ,s.linear-mode)
        (linear-0ulp . ,s.linear-0ulp?)))))

;; Propagate `(continuation-epoch, kt-epoch, continuation-demand)` automatically across
;; spawned `:std/actor` workers via continuation marks (Wave D3, `REQ-ANIP-2/4`).
(def (enrich-continuation-actor-context (base-ctx : :list)
                                        (reg :? continuation-registry := #f)
                                        (demand #f))
  => :list
  (let* ((eff-reg (or reg (current-continuation-registry) (default-continuation-registry)))
         (ep      (current-continuation-epoch))
         (kt      (registry-kt-epoch eff-reg))
         (eff-dem (or demand (actor-context-ref 'continuation-demand)))
         (ctx1    (if (assq 'continuation-epoch base-ctx)
                    base-ctx
                    (cons (cons 'continuation-epoch ep) base-ctx)))
         (ctx2    (if (assq 'kt-epoch ctx1)
                    ctx1
                    (cons (cons 'kt-epoch kt) ctx1))))
    (if (and eff-dem (not (assq 'continuation-demand ctx2)))
      (cons (cons 'continuation-demand eff-dem) ctx2)
      ctx2)))

;; Submit one native non-streaming inference request into the continuous-batching
;; scheduler and return a wire-clean Scheme alist suitable for `:std/actor/serde`.
(def (submit-actor-req-and-await! (st : server-state)
                                  (req-id : :string)
                                  (prompt-str : :string)
                                  (max-toks : :fixnum)
                                  (ban-substr :? :string)
                                  (session-id :? :string)
                                  (tool-ttl-ms :? :fixnum)
                                  (timeout-ms :? :real)
                                  (contract :? plan-contract)
                                  (parent-sid :? :string)
                                  (sampling #f))
  => :list
  (using (s st :- server-state)
    (let* ((prod-key "1:0:1:16")
           (scope (default-kv-scope prod-key))
           ;; The v1 actor message also accepts (temperature top-p top-k seed stops logprobs?).
           (wire? (and (list? sampling) (>= (length sampling) 6)))
           (stops (if wire? (list-ref sampling 4) '()))
           (eff-sampling
            (cond ((sampling-params? sampling) sampling)
                  (wire? (parse-sampling-params
                            (hash ("temperature" (list-ref sampling 0)) ("top_p" (list-ref sampling 1))
                                  ("top_k" (list-ref sampling 2)) ("seed" (list-ref sampling 3))
                                  ("logprobs" (and (list-ref sampling 5) #t)))))
                  (else #f)))
           (disk-hits-before (hash-ref (kv-disk-store-metrics) "hit_blocks" 0))
           (disk-puts-before (hash-ref (kv-disk-store-metrics) "put_blocks" 0)))
      (let-values (((req plen)
                    (build-gen-req s req-id prompt-str max-toks #f ban-substr session-id
                                   tool-ttl-ms timeout-ms contract #f prod-key
                                   0 1 0 #f #f #f #f stops eff-sampling 0 scope parent-sid)))
        (enqueue-request! s req)
        (let lp ()
          (let ((ev (req-pop-event! req)))
            (cond
             ((not ev)
              `((req-id . ,req-id) (reason . closed) (text . "") (plen . ,plen)
                (n-gen . 0) (ttl-hit? . #f) (ttl-cached . 0)
                (disk-hit-blocks . 0) (disk-put-blocks . 0)))
             ((eq? (car ev) 'done)
              (let* ((info (cdr ev))
                     (dm (kv-disk-store-metrics))
                     (dh-delta (fxmax 0 (fx- (hash-ref dm "hit_blocks" 0) disk-hits-before)))
                     (dp-delta (fxmax 0 (fx- (hash-ref dm "put_blocks" 0) disk-puts-before))))
                (let ((get (lambda (k d) (let ((p (assq k info))) (if p (cdr p) d)))))
                  `((req-id . ,(get 'req-id req-id))
                    (reason . ,(get 'reason 'stop))
                    (text . ,(get 'text ""))
                    (plen . ,(get 'plen plen))
                    (n-gen . ,(get 'n-gen 0))
                    (ttl-hit? . ,(get 'ttl-hit? #f))
                    (ttl-cached . ,(get 'ttl-cached 0))
                    (disk-hit-blocks . ,dh-delta)
                    (disk-put-blocks . ,dp-delta)
                    (prefill-ms . ,(get 'prefill-ms 0.0))
                    (decode-ms . ,(get 'decode-ms 0.0))
                    (gpu-active-ms . ,(get 'gpu-active-ms 0.0))))))
             (else (lp)))))))))

;;; Start the supervised native Gerbil `LocalActor` (and optional `:std/ensemble`
;;; registered `Handle`) service for Kontinuum.
;;; Accepts zero-hop local `actor-call` / `actor-call-async` AND remote
;;; `:std/ensemble` binary `Envelope` calls without any JSON/HTTP hop.
(def (start-engine-actor! (st : server-state)
                          actor-host: (host :? ActorHost := #f)
                          actor-name: (aname : :string := "kontinuum-engine")
                          rx-pool: (rx-pool :? slab-buffer-pool := #f)
                          shm-ring: (shm-ring :? shm-slab-ring := #f)
                          expert-dir: (expert-dir :? expert-mesh-directory := #f)
                          ensemble-host: (ehost-opt :? ensemble-actor-host := #f))
  => Peer
  (using (s st :- server-state)
    (let* ((eff-host (or host (and ehost-opt (ensemble-host-actor-host ehost-opt)) (actor-local-host?)))
           (stage-id (if eff-host (string-append (ActorHost-name eff-host) "/" aname) aname))
           (_ (when rx-pool (pd-slab-stage-bind-pool! stage-id rx-pool)))
           (kv-th   (and eff-host (spawn-engine-kv-sink! eff-host aname stage-id s.linear-0ulp? shm-ring)))
           (ctrl-th (and eff-host (spawn-engine-ctrl-fast-lane! eff-host aname s.actor-rpc-calls ehost-opt expert-dir)))
           (ready-compl (make-completion 'engine-actor-ready))
           (th (spawn/name 'kontinuum-engine-actor
                 (lambda ()
                   (let ((run-loop
                          (lambda ()
                            (when eff-host
                              (ActorHost-register! eff-host aname))
                            (completion-try-post! ready-compl #t)
                            (let serve ()
                              (<- protocol: proto:/kontinuum-engine
                                  (['health]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (--> `((status . "ok")
                                          (engine . "kontinuum")
                                          (protocol . ,proto:/kontinuum-engine)
                                          (backend . ,(c-kont-engine-backend-name s.engine))
                                          (linear-mode . ,s.linear-mode)
                                          (linear-provider . ,s.linear-provider)
                                          (batch-invariant-0ulp . ,s.linear-0ulp?)))
                                   (serve))
                                  (['stats]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((dm (kv-disk-store-metrics)))
                                     (--> `((actor-rpc-calls . ,(atomic-fxbox-ref s.actor-rpc-calls (memory-order acquire)))
                                            (actor-tree-runs . ,(atomic-fxbox-ref s.actor-tree-runs (memory-order acquire)))
                                            (actor-branch-spawns . ,(atomic-fxbox-ref s.actor-branch-spawns (memory-order acquire)))
                                            (io-wake-events . ,(atomic-fxbox-ref s.io-wake-events (memory-order acquire)))
                                            (completion-fastpath-hits . ,(atomic-fxbox-ref s.completion-fastpath-hits (memory-order acquire)))
                                            (zero-sleep-reclaims . ,(atomic-fxbox-ref s.zero-sleep-reclaims (memory-order acquire)))
                                            (ttl-hits . ,(atomic-fxbox-ref s.ttl-hits (memory-order acquire)))
                                            (reqs-served . ,(atomic-fxbox-ref s.reqs-served (memory-order acquire)))
                                            (linear-mode . ,s.linear-mode)
                                            (linear-0ulp . ,s.linear-0ulp?)
                                            (disk-enabled . ,(hash-ref dm "enabled" #f))
                                            (disk-put-blocks . ,(hash-ref dm "put_blocks" 0))
                                            (disk-hit-blocks . ,(hash-ref dm "hit_blocks" 0))
                                            (disk-restore-hits . ,(hash-ref dm "restore_hits" 0))
                                            (disk-corrupt-rejects . ,(hash-ref dm "corrupt_rejects" 0))
                                            (live-cow-slabs . ,(emmu-arena-live-blocks s.arena)))))
                                   (serve))
                                  (['generate req-id prompt-str max-toks ban-substr session-id tool-ttl-ms timeout-ms contract parent-sid scfg]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((in-reply @envelope))
                                     (spawn/name (list 'kont-gen-actor req-id)
                                       (lambda ()
                                         (let ((exec-gen
                                                (lambda ()
                                                  (with-actor-context
                                                    (enrich-continuation-actor-context
                                                      `((req-id . ,req-id)
                                                        (session-id . ,session-id)
                                                        (linear-mode . ,s.linear-mode)))
                                                    (lambda ()
                                                      (with-continuation-registry (default-continuation-registry)
                                                        (lambda ()
                                                          (let ((info (submit-actor-req-and-await!
                                                                        s req-id prompt-str max-toks ban-substr
                                                                        session-id tool-ttl-ms timeout-ms contract
                                                                        parent-sid scfg)))
                                                            (send-reply! info in-reply)))
                                                        req-id))))))
                                           (if eff-host
                                             (parameterize ((current-actor-host eff-host)) (exec-gen))
                                             (exec-gen))))))
                                   (serve))
                                  (['release-sessions sids]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((in-reply @envelope))
                                     (spawn/name 'kont-reclaim-actor
                                       (lambda ()
                                         (let ((exec-rel
                                                (lambda ()
                                                  (release-sessions-and-await! s sids)
                                                  (send-reply! (length sids) in-reply))))
                                           (if eff-host
                                             (parameterize ((current-actor-host eff-host)) (exec-rel))
                                             (exec-rel))))))
                                   (serve))
                                  (['generate-repairable req-id prompt-str max-toks dfa-regex ckpt-delim
                                    prefix-max-steps forbidden-substr retract-first? max-repairs]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((in-reply @envelope))
                                     (spawn/name (list 'kont-repair-actor req-id)
                                       (lambda ()
                                         (let ((exec-rep
                                                (lambda ()
                                                  (with-actor-context `((req-id . ,req-id)
                                                                        (linear-mode . ,s.linear-mode))
                                                    (lambda ()
                                                      (let ((info
                                                             (with-catch
                                                               (lambda (e) `((accepted . #f) (error . ,(error-message e))))
                                                               (lambda ()
                                                                 (run-continuation-dfa-cow-repair!
                                                                   s req-id prompt-str max-toks dfa-regex
                                                                   ckpt-delim prefix-max-steps
                                                                   forbidden-substr (and retract-first? #t)
                                                                   max-repairs)))))
                                                        (send-reply! info in-reply)))))))
                                           (if eff-host
                                             (parameterize ((current-actor-host eff-host)) (exec-rep))
                                             (exec-rep))))))
                                   (serve))
                                  (['capture-portable-checkpoint req-id prompt-str dfa-regex ckpt-delim prefix-max-steps]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((in-reply @envelope))
                                     (spawn/name (list 'kont-cap-ckpt req-id)
                                       (lambda ()
                                         (let ((exec-cap
                                                (lambda ()
                                                  (with-actor-context `((req-id . ,req-id)
                                                                        (linear-mode . ,s.linear-mode))
                                                    (lambda ()
                                                      (let ((info
                                                             (with-catch
                                                               (lambda (e) `((error . ,(error-message e))))
                                                               (lambda ()
                                                                 (capture-portable-checkpoint-actor!
                                                                   s req-id prompt-str dfa-regex
                                                                   ckpt-delim prefix-max-steps)))))
                                                        (send-reply! info in-reply)))))))
                                           (if eff-host
                                             (parameterize ((current-actor-host eff-host)) (exec-cap))
                                             (exec-cap))))))
                                   (serve))
                                  (['resume-portable-checkpoint desc max-toks forbidden-substr retract-first?
                                    max-repairs cur-fact-rev cur-committed-pos cur-receipts next-gen]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((in-reply @envelope))
                                     (spawn/name 'kont-res-ckpt
                                       (lambda ()
                                         (let ((exec-res
                                                (lambda ()
                                                  (with-actor-context `((linear-mode . ,s.linear-mode))
                                                    (lambda ()
                                                      (let ((info
                                                             (with-catch
                                                               (lambda (e) `((accepted . #f) (error . ,(error-message e))))
                                                               (lambda ()
                                                                 (resume-portable-checkpoint-actor!
                                                                   s desc max-toks forbidden-substr
                                                                   (and retract-first? #t) max-repairs
                                                                   cur-fact-rev cur-committed-pos
                                                                   cur-receipts next-gen)))))
                                                        (send-reply! info in-reply)))))))
                                           (if eff-host
                                             (parameterize ((current-actor-host eff-host)) (exec-res))
                                             (exec-res))))))
                                   (serve))
                                  (['tree-repair-race req-id prompt-str max-toks dfa-regex ckpt-delim
                                    prefix-max-steps branch-specs race-mode max-repairs]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((in-reply @envelope))
                                     (spawn/name (list 'kont-tree-repair-actor req-id)
                                       (lambda ()
                                         (let ((exec-tree
                                                (lambda ()
                                                  (with-actor-context `((req-id . ,req-id)
                                                                        (linear-mode . ,s.linear-mode))
                                                    (lambda ()
                                                      (let ((info
                                                             (with-catch
                                                               (lambda (e) `((error . ,(error-message e))))
                                                               (lambda ()
                                                                 (run-batched-tree-continuation-repair!
                                                                   s req-id prompt-str max-toks dfa-regex
                                                                   ckpt-delim prefix-max-steps
                                                                   branch-specs race-mode max-repairs)))))
                                                        (send-reply! info in-reply)))))))
                                           (if eff-host
                                             (parameterize ((current-actor-host eff-host)) (exec-tree))
                                             (exec-tree))))))
                                   (serve))
                                  (['tree-repair-race-shard race-id req-id prompt-str max-toks dfa-regex ckpt-delim
                                    prefix-max-steps branch-specs race-mode max-repairs]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((in-reply @envelope))
                                     (spawn/name (list 'kont-tree-shard race-id req-id)
                                       (lambda ()
                                         (let ((exec-sh
                                                (lambda ()
                                                  (with-actor-context `((race-id . ,race-id)
                                                                        (req-id . ,req-id)
                                                                        (linear-mode . ,s.linear-mode))
                                                    (lambda ()
                                                      (let ((info
                                                             (with-catch
                                                               (lambda (e) `((error . ,(error-message e))))
                                                               (lambda ()
                                                                 (run-batched-tree-continuation-repair!
                                                                   s req-id prompt-str max-toks dfa-regex
                                                                   ckpt-delim prefix-max-steps
                                                                   branch-specs race-mode max-repairs
                                                                   race-id: race-id)))))
                                                        (send-reply! info in-reply)))))))
                                           (if eff-host
                                             (parameterize ((current-actor-host eff-host)) (exec-sh))
                                             (exec-sh))))))
                                   (serve))
                                  (['tree-repair-race-shard-epoch race-id race-epoch req-id prompt-str
                                    max-toks dfa-regex ckpt-delim prefix-max-steps branch-specs race-mode max-repairs]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((in-reply @envelope))
                                     (spawn/name (list 'kont-tree-shard race-id req-id)
                                       (lambda ()
                                         (let ((exec-sh
                                                (lambda ()
                                                  (with-actor-context
                                                    (enrich-continuation-actor-context
                                                      `((race-id . ,race-id)
                                                        (race-epoch . ,race-epoch)
                                                        (req-id . ,req-id)
                                                        (linear-mode . ,s.linear-mode)))
                                                    (lambda ()
                                                      (let ((info
                                                             (with-catch
                                                               (lambda (e) `((error . ,(error-message e))))
                                                               (lambda ()
                                                                 (run-batched-tree-continuation-repair!
                                                                   s req-id prompt-str max-toks dfa-regex
                                                                   ckpt-delim prefix-max-steps
                                                                   branch-specs race-mode max-repairs
                                                                   race-id: race-id
                                                                   race-epoch: (if (fixnum? race-epoch) race-epoch 1))))))
                                                        (send-reply! info in-reply)))))))
                                           (if eff-host
                                             (parameterize ((current-actor-host eff-host)) (exec-sh))
                                             (exec-sh))))))
                                   (serve))
                                  (['cancel-tree-race race-id]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (cancel-tree-race! race-id 0)
                                   (--> 'cancelled)
                                   (serve))
                                  (['cancel-tree-race-epoch race-id cancel-epoch]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((applied? (cancel-tree-race!
                                                     race-id
                                                     (if (fixnum? cancel-epoch) cancel-epoch 0))))
                                     (--> `((status . cancelled) (applied . ,applied?) (epoch . ,cancel-epoch))))
                                   (serve))
                                  ;; Wave D3 binary `:std/actor` partitioned fact-retraction & probe verbs
                                  ;; (zero JSON/HTTP hops, `REQ-ANIP-2` & `REQ-ANIP-4`).
                                  (['fact-retract roots auto-abort?]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((reg (default-continuation-registry))
                                         (rs  (if (list? roots) roots '())))
                                     (let-values (((decs imm-cnt mode)
                                                   (registry-invalidate-facts-fast! reg rs (and auto-abort? #t))))
                                       (--> `((mode . ,mode)
                                              (roots . ,rs)
                                              (affected-count . ,(length decs))
                                              (immune-count . ,imm-cnt)
                                              (kt-epoch . ,(registry-kt-epoch reg))))))
                                   (serve))
                                  (['watch-probe key]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (--> (registry-watches-fact? (default-continuation-registry) key))
                                   (serve))
                                  ;; Binary P/D disaggregated prefill/decode handlers (`REQ-ANIP-2/6`):
                                  ;; routes `'portable-checkpoint` -> capture/resume actor, `'live-generate` ->
                                  ;; continuous-batching scheduler, `'descriptor-hash` -> live arena/disk/kt receipt.
                                  (['pd-prefill req-id prompt-hashes desc]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let ((mode (pd-descriptor-exec-mode desc 'prefill))
                                         (nblk (if (list? prompt-hashes) (length prompt-hashes) 0)))
                                     (if (eq? mode 'descriptor-hash)
                                       (--> (append `((status . prefilled) (exec-mode . descriptor-hash)
                                                      (req-id . ,req-id) (blocks . ,nblk) (descriptor . ,desc))
                                                    (%live-pd-telemetry s)))
                                       (let ((in-reply @envelope))
                                         (spawn/name (list 'kont-pd-pf req-id)
                                           (lambda ()
                                             (let ((run
                                                    (lambda ()
                                                      (with-actor-context
                                                        (enrich-continuation-actor-context
                                                          `((req-id . ,req-id) (linear-mode . ,s.linear-mode)))
                                                        (lambda ()
                                                          (let ((out
                                                                 (with-catch
                                                                   (lambda (e) `((status . error) (exec-mode . ,mode)
                                                                                 (error . ,(error-message e))))
                                                                   (lambda ()
                                                                     (if (eq? mode 'portable-checkpoint)
                                                                       (let ((cap (capture-portable-checkpoint-actor!
                                                                                    s req-id
                                                                                    (%ea-al desc 'prompt "")
                                                                                    (%ea-al desc 'dfa-regex ".*")
                                                                                    (%ea-al desc 'ckpt-delim #f)
                                                                                    (%ea-al desc 'prefix-max-steps 8))))
                                                                         `((status . prefilled) (exec-mode . portable-checkpoint)
                                                                           (req-id . ,req-id) (blocks . ,nblk)
                                                                           (portable-desc . ,cap) (descriptor . ,desc)))
                                                                       (let ((info (submit-actor-req-and-await!
                                                                                     s req-id (%ea-al desc 'prompt "") 1 #f
                                                                                     (%ea-al desc 'session-id #f)
                                                                                     (%ea-al desc 'tool-ttl-ms 30000)
                                                                                     (%ea-al desc 'timeout-ms 15000)
                                                                                     #f (%ea-al desc 'parent-sid #f)
                                                                                     (%ea-al desc 'sampling #f))))
                                                                         `((status . prefilled) (exec-mode . live-generate)
                                                                           (req-id . ,req-id) (blocks . ,nblk)
                                                                           (gen-info . ,info) (descriptor . ,desc))))))))
                                                            (send-reply! (append out (%live-pd-telemetry s)) in-reply)))))))
                                               (if eff-host
                                                 (parameterize ((current-actor-host eff-host)) (run))
                                                 (run))))))))
                                   (serve))
                                  (['pd-decode req-id desc missing-blocks max-toks]
                                   (atomic-fxbox-fetch-add! s.actor-rpc-calls 1 (memory-order relaxed))
                                   (let* ((mode  (pd-descriptor-exec-mode desc 'decode))
                                          (ndel  (if (list? missing-blocks) (length missing-blocks) 0))
                                          (dsid  (let ((v (%ea-al desc 'delta-stream-id 0)))
                                                   (if (fixnum? v) v 0)))
                                          (dexp  (let ((v (%ea-al desc 'delta-slab-count 0)))
                                                   (if (fixnum? v) v 0)))
                                          (in-reply @envelope)
                                          (src-did (let ((src (Envelope-source in-reply)))
                                                     (if (Handle? src) (Handle-host src) ""))))
                                     (if (eq? mode 'descriptor-hash)
                                       (if (and (fx> dsid 0) (fx> dexp 0))
                                         (let-values (((ready? sl rcnt rbytes)
                                                       (pd-slab-stage-try-take-ready! stage-id dsid dexp)))
                                           (if ready?
                                             (begin
                                               (when (pair? sl) (pd-slab-stage-release-slabs! stage-id sl))
                                               (--> (append `((status . decoded) (exec-mode . descriptor-hash)
                                                              (req-id . ,req-id) (received-delta-blocks . ,ndel)
                                                              (raw-slabs-received . ,rcnt) (raw-slab-bytes . ,rbytes)
                                                              (max-toks . ,max-toks) (descriptor . ,desc))
                                                            (%live-pd-telemetry s))))
                                             (spawn/name (list 'kont-pd-dc-raw req-id)
                                               (lambda ()
                                                 (let-values (((s2 c2 b2)
                                                               (pd-slab-stage-take! stage-id dsid dexp
                                                                 timeout-s: 5.0 peer-did: src-did)))
                                                   (when (pair? s2) (pd-slab-stage-release-slabs! stage-id s2))
                                                   (let ((rep (append `((status . decoded) (exec-mode . descriptor-hash)
                                                                        (req-id . ,req-id) (received-delta-blocks . ,ndel)
                                                                        (raw-slabs-received . ,c2) (raw-slab-bytes . ,b2)
                                                                        (max-toks . ,max-toks) (descriptor . ,desc))
                                                                      (%live-pd-telemetry s))))
                                                     (if eff-host
                                                       (parameterize ((current-actor-host eff-host)) (send-reply! rep in-reply))
                                                       (send-reply! rep in-reply))))))))
                                         (--> (append `((status . decoded) (exec-mode . descriptor-hash)
                                                        (req-id . ,req-id) (received-delta-blocks . ,ndel)
                                                        (raw-slabs-received . 0) (raw-slab-bytes . 0)
                                                        (max-toks . ,max-toks) (descriptor . ,desc))
                                                      (%live-pd-telemetry s))))
                                       (spawn/name (list 'kont-pd-dc req-id)
                                         (lambda ()
                                           (let ((run
                                                  (lambda ()
                                                    (let-values (((sl rcnt rbytes)
                                                                  (if (and (fx> dsid 0) (fx> dexp 0))
                                                                    (pd-slab-stage-take! stage-id dsid dexp
                                                                      timeout-s: 5.0 peer-did: src-did)
                                                                    (values '() 0 0))))
                                                      (when (pair? sl) (pd-slab-stage-release-slabs! stage-id sl))
                                                      (with-actor-context
                                                        (enrich-continuation-actor-context
                                                          `((req-id . ,req-id) (linear-mode . ,s.linear-mode)))
                                                        (lambda ()
                                                          (let ((out
                                                                 (with-catch
                                                                   (lambda (e) `((status . error) (exec-mode . ,mode)
                                                                                 (error . ,(error-message e))))
                                                                   (lambda ()
                                                                     (if (eq? mode 'portable-checkpoint)
                                                                       (let* ((pdesc (or (%ea-al desc 'portable-desc #f) desc))
                                                                              (res (resume-portable-checkpoint-actor!
                                                                                     s pdesc max-toks
                                                                                     (%ea-al desc 'forbidden-substr #f)
                                                                                     (and (%ea-al desc 'retract-first? #f) #t)
                                                                                     (%ea-al desc 'max-repairs 0)
                                                                                     (%ea-al desc 'cur-fact-rev 0)
                                                                                     (%ea-al desc 'cur-committed-pos 0)
                                                                                     (%ea-al desc 'cur-receipts 0)
                                                                                     (%ea-al desc 'next-gen 2))))
                                                                         `((status . decoded) (exec-mode . portable-checkpoint)
                                                                           (req-id . ,req-id) (received-delta-blocks . ,ndel)
                                                                           (raw-slabs-received . ,rcnt) (raw-slab-bytes . ,rbytes)
                                                                           (max-toks . ,max-toks) (resume-info . ,res)
                                                                           (descriptor . ,desc)))
                                                                       (let ((info (submit-actor-req-and-await!
                                                                                     s req-id (%ea-al desc 'prompt "") max-toks
                                                                                     (%ea-al desc 'ban-substr #f)
                                                                                     (%ea-al desc 'session-id #f)
                                                                                     (%ea-al desc 'tool-ttl-ms 30000)
                                                                                     (%ea-al desc 'timeout-ms 15000)
                                                                                     #f (%ea-al desc 'parent-sid #f)
                                                                                     (%ea-al desc 'sampling #f))))
                                                                         `((status . decoded) (exec-mode . live-generate)
                                                                           (req-id . ,req-id) (received-delta-blocks . ,ndel)
                                                                           (raw-slabs-received . ,rcnt) (raw-slab-bytes . ,rbytes)
                                                                           (max-toks . ,max-toks) (gen-info . ,info)
                                                                           (descriptor . ,desc))))))))
                                                            (send-reply! (append out (%live-pd-telemetry s)) in-reply))))))))
                                             (if eff-host
                                               (parameterize ((current-actor-host eff-host)) (run))
                                               (run)))))))
                                   (serve))
                                  ('stop
                                   (stop-engine-companion-thread! kv-th)
                                   (stop-engine-companion-thread! ctrl-th)
                                   (pd-slab-stage-purge-stage! stage-id)
                                   (pd-slab-stage-bind-pool! stage-id #f)
                                   (pd-slab-stage-bind-release-hook! stage-id #f)
                                   (--> 'stopped)))))))
                     (if eff-host
                       (parameterize ((current-actor-host eff-host)) (run-loop))
                       (run-loop))))))
           (_ (completion-wait! ready-compl))
           (peer (LocalActor th)))
      (set! s.engine-actor peer)
      peer)))

(def (engine-actor-call (peer : Peer) msg timeout: (timeo : :real := 30.0))
  (let ((res (actor-call peer msg proto:/kontinuum-engine timeout: timeo)))
    (if (peer-disconnected-reply? res)
      (error "remote engine peer disconnected" (peer-disconnected-did res))
      res)))

(def (engine-actor-call-async (peer : Peer) msg timeout: (timeo : :real := 30.0))
  => Completion
  (actor-call-async peer msg proto:/kontinuum-engine timeout: timeo))

;;; Native `:std/actor` structured branch fan-out with SRFI-226 `with-actor-context`
;;; propagation and `with-actor-nursery` zero-orphan supervision.
(def (actor-fanout-branches! (st : server-state)
                             (actor-ctx : :list)
                             (items : :list)
                             (branch-fn : :procedure))
  => :list
  (let ((n (length items)))
    (if (fx= n 0)
      '()
      (using (s st :- server-state)
        (let ((results (make-vector n #f)))
          (atomic-fxbox-fetch-add! s.actor-tree-runs 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! s.actor-branch-spawns n (memory-order relaxed))
          (with-actor-context
            (enrich-continuation-actor-context (cons (cons 'linear-mode s.linear-mode) actor-ctx))
            (lambda ()
              (with-actor-nursery
                (lambda (an)
                  (let lp ((xs items) (i 0))
                    (when (pair? xs)
                      (let ((item (car xs))
                            (idx i))
                        (nursery-spawn-actor/name an (list 'kont-branch idx)
                          (lambda ()
                            (vector-set! results idx (branch-fn item)))))
                      (lp (cdr xs) (fx+ i 1))))))))
          (vector->list results))))))
