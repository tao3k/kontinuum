;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   ActorDataPlaneLifecycleProtocol
;;;
;;; Disaggregated Prefill/Decode (`PrefillActor -> DecodeActor`) `Delta-KV`
;;; Handoff, 4D `Stock` Credit Backpressure & `TimeoutHomeTakeover` Disconnect
;;; Recovery (`server/actor-protocol/pd-handoff.ss`, `REQ-NADPLP-1`, `REQ-NADPLP-6`).
;;;
;;; Attached to `cluster-state` via an `eq?` `ConcurrentTable` sidecar so
;;; `make-cluster-state` ABI remains 100% unchanged. All `cluster-pd-state`
;;; counters live inline on the sealed `final: #t` struct (`0` heap-boxed
;;; counters). Pipelined streaming (`pd-delta-stream`) is modularized into
;;; `pd-delta-stream.ss` and re-exported here for 100% public ABI parity.

(import :std/actor
        :std/error
        :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-prime+)
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-session/session
        :tao3k/kontinuum/runtime/residency/features/offheap-session/pd-delta-stream
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
                 staging-sigma-recovery-status)
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-stream
                 staging-batch-tx-receipt?
                 pd-staging-dispatch-kv-batch-handoff!
                 staging-batch-tx-receipt-fast-blocks
                 staging-batch-tx-receipt-ip-escaped-blocks
                 staging-batch-tx-receipt-doorbells-rung
                 staging-batch-tx-receipt-wrs-posted
                 staging-batch-tx-receipt-raw-bytes-total
                 staging-batch-tx-receipt-shannon-bytes-saved)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
                 tri-backend-dispatch-result?
                 tri-backend-dispatch-result-handoff-result)
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/cluster-placement)

(export (import: :tao3k/kontinuum/runtime/residency/features/offheap-session/pd-delta-stream)
        cluster-credit-ledger
        cluster-takeover-tracker
        cluster-install-takeover-hook!
        cluster-set-worker-role!
        cluster-worker-role
        cluster-set-worker-credit!
        cluster-set-worker-warm-blocks!
        cluster-worker-warm-blocks
        cluster-credit-acquire!
        cluster-credit-release!
        select-pd-worker!
        takeover-disconnected-node!
        cluster-register-peer-shm-ring!
        cluster-peer-shm-ring
        cluster-register-peer-offheap-session!
        cluster-peer-offheap-session
        cluster-register-staging-coordinator!
        cluster-staging-coordinator
        cluster-register-staging-federation-session!
        cluster-staging-federation-session
        open-pd-delta-stream!
        dispatch-pd-pipelined-handoff!
        dispatch-pd-handoff!
        cluster-pd-stats)

;; Sealed `cluster-pd-state` with inline `struct-atomic-*` counters (`0` boxed counters).
(defstruct cluster-pd-state
  ((ledger               : credit-ledger)
   (roles-ct             : :object)   ;; ConcurrentTable[node-id -> 'prefill|'decode|'hybrid]
   (warm-kv-ct           : :object)   ;; ConcurrentTable[node-id -> list-of-block-hashes]
   (peer-shm-ct          : :object)   ;; ConcurrentTable[peer-did -> shm-slab-ring]
   (tracker              : takeover-tracker)
   (next-flight          :- :fixnum)
   (next-stream-id       :- :fixnum)
   (stat-handoffs        :- :fixnum)
   (stat-delta-saved     :- :fixnum)
   (stat-delta-sent      :- :fixnum)
   (stat-raw-slabs       :- :fixnum)
   (stat-raw-bytes       :- :fixnum)
   (stat-shm-slabs       :- :fixnum)
   (stat-shm-bytes       :- :fixnum)
   (stat-zero-copy-hits  :- :fixnum)
   (stat-takeover-runs   :- :fixnum)
   (stat-takeover-recs   :- :fixnum)
   (stat-last-takeovers  : :t)        ;; inline atomic immutable latest claimed list
   (stat-credit-rejects  :- :fixnum))
  final: #t)

(defrules %pd-fx-add! ()
  ((_ pd slot delta)
   (let lp ()
     (let* ((cur  (:- (struct-atomic-ref cluster-pd-state pd slot relaxed) :fixnum))
            (nxt  (fx+ cur delta))
            (prev (:- (struct-atomic-cas! cluster-pd-state pd slot cur nxt relaxed) :fixnum)))
       (if (fx= prev cur) nxt (lp))))))

(defrules %pd-fx-ref ()
  ((_ pd slot)
   (:- (struct-atomic-ref cluster-pd-state pd slot acquire) :fixnum)))

(def %cluster-pd-ct (new-eq-concurrent-table 32))
(def %cluster-oh-ct (new-eq-concurrent-table 32))
(def %cluster-staging-ct (new-eq-concurrent-table 32))
(def %cluster-staging-fed-ct (new-eq-concurrent-table 32))

;; Opt-in zero-shackle sidecar attaching a `pd-staging-handoff-coordinator`
;; to `cluster-state` (`make-cluster-state` ABI unchanged; zero overhead when unset).
(def (cluster-register-staging-coordinator! (cs : cluster-state) coord) => :void
  (if (pd-staging-handoff-coordinator? coord)
    (concurrent-table-set! %cluster-staging-ct cs coord)
    (concurrent-table-delete! %cluster-staging-ct cs))
  (void))

(def (cluster-staging-coordinator (cs : cluster-state))
  (let ((c (concurrent-table-ref %cluster-staging-ct cs #f)))
    (and (pd-staging-handoff-coordinator? c) (:- c pd-staging-handoff-coordinator))))

;; Opt-in zero-shackle sidecar attaching an authenticated `staging-federation-session`
;; to `cluster-state` (`make-cluster-state` ABI unchanged; zero overhead when unset).
(def (cluster-register-staging-federation-session! (cs : cluster-state) fsess) => :void
  (if (staging-federation-session? fsess)
    (concurrent-table-set! %cluster-staging-fed-ct cs fsess)
    (concurrent-table-delete! %cluster-staging-fed-ct cs))
  (void))

(def (cluster-staging-federation-session (cs : cluster-state))
  (let ((f (concurrent-table-ref %cluster-staging-fed-ct cs #f)))
    (and (staging-federation-session? f) (:- f staging-federation-session))))

(def (cluster-register-peer-offheap-session! (cs : cluster-state) (peer-did : :string) sess) => :void
  (let ((t (:- (eq-ct-get-or-create! %cluster-oh-ct cs (lambda () (make-concurrent-table 32 equal? equal?-hash))) :object)))
    (if sess (concurrent-table-set! t peer-did sess) (concurrent-table-delete! t peer-did)) (void)))

(def (cluster-peer-offheap-session (cs : cluster-state) (peer-did : :string))
  (let ((t (concurrent-table-ref %cluster-oh-ct cs #f)))
    (and t (concurrent-table-ref (:- t :object) peer-did #f))))

(def (%get-pd (cs : cluster-state)) => cluster-pd-state
  (:- (eq-ct-get-or-create! %cluster-pd-ct cs
        (lambda ()
          (make-cluster-pd-state
            (new-credit-ledger 64)
            (make-concurrent-table 64 equal? equal?-hash)
            (make-concurrent-table 64 equal? equal?-hash)
            (make-concurrent-table 32 equal? equal?-hash)
            (new-takeover-tracker 128)
            1 1 0 0 0 0 0 0 0 0 0 0 '() 0)))
      cluster-pd-state))

(def (cluster-credit-ledger (cs : cluster-state)) => credit-ledger
  (cluster-pd-state-ledger (%get-pd cs)))

(def (cluster-takeover-tracker (cs : cluster-state)) => takeover-tracker
  (cluster-pd-state-tracker (%get-pd cs)))

(def (cluster-register-peer-shm-ring! (cs : cluster-state) (peer-did : :string)
                                      (ring :? shm-slab-ring)) => :void
  (let ((ct (:- (cluster-pd-state-peer-shm-ct (%get-pd cs)) ConcurrentTable)))
    (if ring (concurrent-table-set! ct peer-did ring) (concurrent-table-delete! ct peer-did)))
  (void))

(def (cluster-peer-shm-ring (cs : cluster-state) (peer-did : :string))
  (concurrent-table-ref (:- (cluster-pd-state-peer-shm-ct (%get-pd cs)) ConcurrentTable) peer-did #f))

(def (%valid-role (role : :symbol)) => :symbol
  (case role
    ((prefill decode hybrid) role)
    (else (error "invalid P/D worker role (expected prefill|decode|hybrid)" role) 'hybrid)))

(def (cluster-set-worker-role! (cs : cluster-state) (node-id : :string) (role : :symbol)) => :symbol
  (let ((r (%valid-role role)))
    (concurrent-table-update! (cluster-pd-state-roles-ct (%get-pd cs)) node-id (lambda (_f _o) r))
    r))

(def (cluster-worker-role (cs : cluster-state) (node-id : :string)) => :symbol
  (let ((r (concurrent-table-ref (cluster-pd-state-roles-ct (%get-pd cs)) node-id #f)))
    (if (symbol? r) r 'hybrid)))

(def (%role-matches? (worker-role : :symbol) (want : :symbol)) => :boolean
  (or (eq? worker-role 'hybrid) (eq? want 'hybrid) (eq? worker-role want)))

(def (cluster-set-worker-credit! (cs : cluster-state) (node-id : :string) cap) => :boolean
  (credit-ledger-set-capacity! (cluster-credit-ledger cs) node-id (alist->stock-4d cap)))

(def (cluster-set-worker-warm-blocks! (cs : cluster-state) (node-id : :string) (hashes : :list)) => :fixnum
  (concurrent-table-update! (cluster-pd-state-warm-kv-ct (%get-pd cs)) node-id (lambda (_f _o) hashes))
  (length hashes))

(def (cluster-worker-warm-blocks (cs : cluster-state) (node-id : :string)) => :list
  (let ((v (concurrent-table-ref (cluster-pd-state-warm-kv-ct (%get-pd cs)) node-id #f)))
    (if (list? v) v '())))

(def (%merge-warm-blocks! (pd : cluster-pd-state) (node-id : :string) (added : :list)) => :void
  (when (pair? added)
    (concurrent-table-update! (cluster-pd-state-warm-kv-ct pd) node-id
      (lambda (found? old)
        (let ((ht (make-hash-table))
              (base (if (and found? (list? old)) old '())))
          (for-each (lambda (h) (hash-put! ht h #t)) base)
          (let lp ((xs added) (acc (reverse base)))
            (if (null? xs)
              (reverse acc)
              (let ((h (car xs)))
                (if (hash-get ht h)
                  (lp (cdr xs) acc)
                  (begin (hash-put! ht h #t) (lp (cdr xs) (cons h acc))))))))))))

(def (cluster-credit-acquire! (cs : cluster-state) (node-id : :string) (req-id : :string) need
                              priority: (priority : :fixnum := 10)
                              hibernatable?: (hibernatable? : :boolean := #f)
                              auto-hibernate?: (auto-hibernate? : :boolean := #t)
                              cont-id: (cont-id : :fixnum := -1)
                              reg: (reg :? continuation-registry := #f)
                              descriptor: (desc #f))
  (credit-lease-acquire!
    (cluster-credit-ledger cs) node-id req-id (alist->stock-4d need)
    priority: priority hibernatable?: hibernatable? auto-hibernate?: auto-hibernate?
    cont-id: cont-id reg: reg descriptor: desc))

(def (cluster-credit-release! (cs : cluster-state) (lease : credit-lease)) => :boolean
  (credit-lease-release! (cluster-credit-ledger cs) lease))

(def (%prefix-digest (hashes : :list)) => :fixnum
  (let lp ((xs hashes) (acc 1469598103))
    => :fixnum
    (if (null? xs)
      (fxand acc #x1FFFFFFFFFFFFF)
      (lp (cdr xs) (fxand (fx* (fxand (fxxor acc (equal?-hash (car xs))) #x7FFFFFFF) +fnv32-prime+) #x1FFFFFFFFFFFFF)))))

(def (%insert-scored entry sorted) => :list
  (if (null? sorted)
    (list entry)
    (if (< (car entry) (car (car sorted)))
      (cons entry sorted)
      (cons (car sorted) (%insert-scored entry (cdr sorted))))))

(def (select-pd-worker! (cs : cluster-state) (role : :symbol) (req-id : :string) need
                        prefix-hashes: (prefix-hashes : :list := '())
                        bytes-per-block: (bpb : :fixnum := 65536)
                        expert-ids: (expert-ids : :list := '())
                        cold-expert-ms: (cold-expert-ms : :flonum := 0.5)
                        require-0ulp?: (require-0ulp? : :boolean := #f)
                        auto-hibernate?: (auto-hibernate? : :boolean := #t)
                        priority: (priority : :fixnum := 10)
                        exclude-node: (exclude-node :? :string := #f))
  (using (s cs :- cluster-state)
    (let* ((pd     (%get-pd cs))
           (ledger (cluster-pd-state-ledger pd))
           (adir   (cluster-affinity-directory cs))
           (nstock (alist->stock-4d need))
           (req-bm (and (pair? expert-ids) (expert-bitmap-from-ids expert-ids 256))))
      (let-values (((ce eligible)
                    (let* ((ep (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                           (ws (filter
                                 (lambda (w)
                                   (let ((nid (cluster-worker-node-id w)))
                                     (and (worker-admitted? ep require-0ulp? w)
                                          (%role-matches? (cluster-worker-role cs nid) role)
                                          (or (not exclude-node) (not (equal? nid exclude-node))))))
                                 (cluster-state-workers-atomic s))))
                      (when (and (null? ws) require-0ulp?)
                        (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
                      (values ep ws))))
        (if (null? eligible)
          (values #f #f '() #f ce 0)
          (let ((ranked
                 (let lp ((ws eligible) (acc '()))
                   (if (null? ws)
                     acc
                     (let* ((w    (:- (car ws) cluster-worker))
                            (nid  (cluster-worker-node-id w))
                            (warm (cluster-worker-warm-blocks cs nid))
                            (plan (compute-delta-kv-plan prefix-hashes warm bpb))
                            (cold (if req-bm
                                    (let ((wbm (worker-expert-bitmap-ref adir nid)))
                                      (if wbm (expert-bitmap-cold-misses req-bm wbm)
                                          (expert-bitmap-popcount req-bm)))
                                    0))
                            (infl (atomic-fxbox-ref (cluster-worker-inflight-b w) (memory-order acquire)))
                            (role-tie (if (eq? (cluster-worker-role cs nid) role) 0.0 0.05))
                            (sc (+ (exact->inexact (delta-kv-plan-missing-count plan))
                                   (* (exact->inexact cold) cold-expert-ms)
                                   (* (exact->inexact infl) 0.25)
                                   role-tie)))
                       (lp (cdr ws) (%insert-scored (list sc w plan cold) acc)))))))
            (let try-pass ((pass 0))
              (let scan ((xs ranked))
                (cond
                 ((null? xs)
                  (if (and (fx= pass 0) auto-hibernate?)
                    (try-pass 1)
                    (begin (%pd-fx-add! pd stat-credit-rejects 1) (values #f #f '() #f ce 0))))
                 (else
                  (let* ((item (car xs))
                         (w    (:- (list-ref item 1) cluster-worker))
                         (plan (:- (list-ref item 2) delta-kv-plan))
                         (cold (:- (list-ref item 3) :fixnum))
                         (nid  (cluster-worker-node-id w)))
                    (if (not (credit-ledger-has-node? ledger nid))
                      (values w #f '() plan ce cold)
                      (let-values (((ls tids)
                                    (credit-lease-acquire!
                                      ledger nid req-id nstock priority: priority
                                      auto-hibernate?: (fx= pass 1))))
                        (if ls (values w ls tids plan ce cold) (scan (cdr xs))))))))))))))))

(def (takeover-disconnected-node! (cs : cluster-state) (dead-node-id : :string)
                                  require-0ulp?: (require-0ulp? : :boolean := #f))
  => :list
  (using (s cs :- cluster-state)
    (let* ((pd (%get-pd cs))
           (tr (cluster-pd-state-tracker pd)))
      (let-values (((ce survivors dead-did)
                    (let* ((ep (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                           (ws (cluster-state-workers-atomic s))
                           (dw (find-worker-by-id ws dead-node-id)))
                      (values ep
                              (filter
                                (lambda (w)
                                  (and (worker-admitted? ep require-0ulp? w)
                                       (not (equal? (cluster-worker-node-id w) dead-node-id))))
                                ws)
                              (and dw (cluster-worker-did (:- dw cluster-worker)))))))
        (let* ((purged-slabs
                (fx+ (pd-slab-stage-purge-peer! dead-node-id)
                     (if (and dead-did (not (equal? dead-did dead-node-id)))
                       (pd-slab-stage-purge-peer! (:- dead-did :string))
                       0)))
               (rr 0)
               (svec (list->vector survivors))
               (sn (vector-length svec))
               (pick-target
                (lambda (_fr)
                  (if (fx= sn 0)
                    #f
                    (let ((i (fxmodulo rr sn)))
                      (set! rr (fx+ rr 1))
                      (cluster-worker-node-id (:- (vector-ref svec i) cluster-worker)))))))
          (let-values (((claimed skipped)
                        (flight-claim-node-disconnect! tr dead-node-id pick-target ce)))
            (%pd-fx-add! pd stat-takeover-runs 1)
            (%pd-fx-add! pd stat-takeover-recs (length claimed))
            (when (pair? claimed)
              (struct-atomic-set! cluster-pd-state pd stat-last-takeovers claimed release))
            (let* ((fsess  (cluster-staging-federation-session cs))
                   (scoord (cluster-staging-coordinator cs))
                   (eff-dead-did (or dead-did dead-node-id))
                   (fed-rep (and fsess
                                 (federation-failover-and-revoke-cascade!
                                   fsess eff-dead-did (fx+ ce 1) '())))
                   (sigma-st (cond
                               (fed-rep
                                (staging-sigma-recovery-status
                                  (staging-failover-cascade-report-sigma-recovery fed-rep)))
                               (scoord
                                (staging-sigma-recovery-status
                                  (pd-staging-takeover-peer-sigma! scoord (fx+ ce 1))))
                               (else 'not-attached))))
              (append
                `((dead-node . ,dead-node-id)
                  (cluster-epoch . ,ce)
                  (surviving-workers . ,sn)
                  (claimed-count . ,(length claimed))
                  (skipped-count . ,skipped)
                  (purged-raw-slabs . ,purged-slabs)
                  (staging-sigma-status . ,sigma-st)
                  (claimed . ,claimed))
                (if fed-rep
                  `((staging-failover-epoch . ,(staging-failover-cascade-report-effective-epoch fed-rep))
                    (staging-revoked-sessions . ,(staging-failover-cascade-report-revoked-sessions fed-rep)))
                  '())))))))))

(def (cluster-install-takeover-hook! (cs : cluster-state)) => :void
  (cluster-set-worker-down-hook! cs (lambda (st dead-id _new-ep) (takeover-disconnected-node! st dead-id))))

(def (%call-engine (cs : cluster-state) (w : cluster-worker) msg (timeout-s : :real))
  (let ((ahost (cluster-state-actor-host cs)))
    (if ahost
      (parameterize ((current-actor-host ahost))
        (engine-actor-call (cluster-worker-peer w) msg timeout: timeout-s))
      (engine-actor-call (cluster-worker-peer w) msg timeout: timeout-s))))

(def (%resolve-delta-slabs (miss : :list) (delta-slabs : :list)) => :list
  (let ((alist? (and (pair? delta-slabs) (pair? (car delta-slabs)))))
    (let lp ((ms miss) (ds delta-slabs) (idx 0) (acc '()))
      (if (null? ms)
        (reverse acc)
        (let ((u (if alist?
                   (let ((p (assoc (car ms) delta-slabs))) (and p (cdr p)))
                   (and (pair? ds) (car ds)))))
          (lp (cdr ms) (if (and (not alist?) (pair? ds)) (cdr ds) ds) (fx+ idx 1)
              (if (u8vector? u) (cons (cons idx (:- u :u8vector)) acc) acc)))))))

(def (dispatch-pd-handoff! (cs : cluster-state) (req-id : :string) (prompt-hashes : :list)
                           need-prefill need-decode (max-toks : :fixnum)
                           expert-ids: (expert-ids : :list := '())
                           cold-expert-ms: (cold-expert-ms : :flonum := 0.5)
                           bytes-per-block: (bpb : :fixnum := 65536)
                           require-0ulp?: (require-0ulp? : :boolean := #f)
                           auto-hibernate?: (auto-hibernate? : :boolean := #t)
                           priority: (priority : :fixnum := 10)
                           timeout-s: (timeout-s : :real := 15.0)
                           extra-desc: (extra-desc : :list := '())
                           delta-slabs: (delta-slabs : :list := '())
                           ensemble-host: (ehost-opt #f))
  => :list
  (using (s cs :- cluster-state)
    (let* ((pd     (%get-pd cs))
           (ledger (cluster-pd-state-ledger pd))
           (tr     (cluster-pd-state-tracker pd))
           (ctx-audit? (equal? (actor-context-ref 'linear-mode) "audit"))
           (eff-0ulp? (or require-0ulp? ctx-audit?))
           (digest (%prefix-digest prompt-hashes))
           (hib-all '())
           (recovered? #f)
           (failed-from #f))
      (let prefill-try ((ptry 0))
        => :list
        (let-values (((pw pls phibs _pplan pce _pcold)
                      (select-pd-worker!
                        cs 'prefill (string-append req-id ":p") need-prefill
                        prefix-hashes: prompt-hashes bytes-per-block: bpb
                        require-0ulp?: eff-0ulp? auto-hibernate?: auto-hibernate?
                        priority: priority)))
          (if (not pw)
            `((error . ,(if eff-0ulp? 'audit-0ulp-or-credit-exhausted 'prefill-credit-unavailable))
              (phase . prefill) (req-id . ,req-id) (cluster-epoch . ,pce)
              (all-conserved . ,(credit-ledger-all-conserved? ledger)))
            (let* ((pnode (cluster-worker-node-id pw))
                   (pfid  (string-append req-id ":pf:" (number->string (%pd-fx-add! pd next-flight 1))))
                   (pdesc (let ((base (make-compact-pd-descriptor
                                        req-id pnode pce (length prompt-hashes) digest
                                        (if (cluster-worker-linear-0ulp? pw) 'audit-0ulp 'fast-commodity))))
                            (if (pair? extra-desc) (append base extra-desc) base))))
              (set! hib-all (append hib-all phibs))
              (flight-register! tr pfid pnode pce pdesc)
              (atomic-fxbox-fetch-add! (cluster-worker-inflight-b pw) 1 (memory-order acquire-release))
              (let ((pout
                     (unwind-protect
                       (with-catch
                         (lambda (e) (mark-worker-down! cs pnode) (cons 'err (error-message e)))
                         (lambda ()
                           (let ((r (%call-engine cs pw ['pd-prefill req-id prompt-hashes pdesc] timeout-s)))
                             (if (flight-try-complete! tr pfid pnode)
                               (begin
                                 (atomic-fxbox-fetch-add! (cluster-worker-served-b pw) 1 (memory-order relaxed))
                                 (%merge-warm-blocks! pd pnode prompt-hashes)
                                 (cons 'ok r))
                               (cons 'err "taken-over-before-prefill-complete")))))
                       (begin
                         (atomic-fxbox-fetch-add! (cluster-worker-inflight-b pw) -1 (memory-order acquire-release))
                         (when pls (credit-lease-release! ledger pls))))))
                (if (not (eq? (car pout) 'ok))
                  (if (fx< ptry 1)
                    (begin (set! recovered? #t) (set! failed-from pnode) (prefill-try (fx+ ptry 1)))
                    `((error . prefill-rpc-failed) (node-id . ,pnode) (detail . ,(cdr pout))
                      (all-conserved . ,(credit-ledger-all-conserved? ledger))))
                  (let decode-try ((dtry 0))
                    => :list
                    (let-values (((dw dls dhibs dplan dce dcold)
                                  (select-pd-worker!
                                    cs 'decode (string-append req-id ":d") need-decode
                                    prefix-hashes: prompt-hashes bytes-per-block: bpb
                                    expert-ids: expert-ids cold-expert-ms: cold-expert-ms
                                    require-0ulp?: eff-0ulp? auto-hibernate?: auto-hibernate?
                                    priority: priority)))
                      (if (not dw)
                        `((error . ,(if eff-0ulp? 'audit-0ulp-or-credit-exhausted 'decode-credit-unavailable))
                          (phase . decode) (prefill-node . ,pnode) (req-id . ,req-id)
                          (cluster-epoch . ,dce) (hibernated-tickets . ,hib-all)
                          (all-conserved . ,(credit-ledger-all-conserved? ledger)))
                        (let* ((dnode (cluster-worker-node-id dw))
                               (dfid  (string-append req-id ":dc:" (number->string (%pd-fx-add! pd next-flight 1))))
                               (plan  (:- dplan delta-kv-plan))
                               (miss  (delta-kv-plan-missing-blocks plan))
                               (base-ddesc (let* ((pr (cdr pout))
                                                  (cp (and (list? pr) (assq 'portable-desc pr))))
                                             (if (and cp (list? (cdr cp))) (cons cp pdesc) pdesc)))
                               (eff-ehost (or ehost-opt s.ehost))
                               (fsess  (cluster-staging-federation-session cs))
                               (scoord (cluster-staging-coordinator cs))
                               (dpeer (cluster-worker-peer dw))
                               (raw-sid 0) (raw-cnt 0) (raw-bytes 0) (staging-saved 0)
                               (staging-auth-reject #f) (staging-hw-route #f) (d-stage-id #f))
                          (set! hib-all (append hib-all dhibs))
                          (flight-register! tr dfid dnode dce base-ddesc)
                          (atomic-fxbox-fetch-add! (cluster-worker-inflight-b dw) 1 (memory-order acquire-release))
                          (let ((dout
                                 (unwind-protect
                                   (with-catch
                                     (lambda (e)
                                       (when (and d-stage-id (fx> raw-sid 0))
                                         (pd-slab-stage-purge-stream! d-stage-id raw-sid))
                                       (mark-worker-down! cs dnode)
                                       (cons 'err (error-message e)))
                                     (lambda ()
                                       (let ((ddesc
                                              (cond
                                                ((and fsess (pair? miss) (pair? delta-slabs))
                                                 (let ((resolved (%resolve-delta-slabs miss delta-slabs)))
                                                   (if (null? resolved)
                                                     base-ddesc
                                                     (let* ((d-did (or (cluster-worker-did dw) dnode))
                                                            (kv-aname (string-append dnode "/kv"))
                                                            (sid (%pd-fx-add! pd next-stream-id 1))
                                                            (batch-db 0)
                                                            (batch-wr 0))
                                                       (set! raw-sid sid)
                                                       (if (pair? (cdr resolved))
                                                         (let* ((svec (list->vector (map cdr resolved)))
                                                                (b0   (:- (caar resolved) :fixnum))
                                                                (fres (federation-authenticated-pd-batch-dispatch!
                                                                        fsess d-did kv-aname b0 svec
                                                                        (if eff-0ulp? 65536 32768) #t 400 500 10
                                                                        collect-receipts?: #f))
                                                                (fst  (staging-federation-dispatch-result-status fres))
                                                                (bres (staging-federation-dispatch-result-backend-result fres)))
                                                           (set! staging-hw-route
                                                             (staging-federation-dispatch-result-hardware-route fres))
                                                           (if (and (or (eq? fst 'ok) (eq? fst 'ok-ip-escape))
                                                                    (staging-batch-tx-receipt? bres))
                                                             (begin
                                                               (set! raw-cnt (fx+ (staging-batch-tx-receipt-fast-blocks bres)
                                                                                  (staging-batch-tx-receipt-ip-escaped-blocks bres)))
                                                               (set! raw-bytes (staging-batch-tx-receipt-raw-bytes-total bres))
                                                               (set! staging-saved (staging-batch-tx-receipt-shannon-bytes-saved bres))
                                                               (set! batch-db (staging-batch-tx-receipt-doorbells-rung bres))
                                                               (set! batch-wr (staging-batch-tx-receipt-wrs-posted bres)))
                                                             (set! staging-auth-reject fst)))
                                                         (let* ((bp   (car resolved))
                                                                (bidx (:- (car bp) :fixnum))
                                                                (u8   (:- (cdr bp) :u8vector))
                                                                (fres (federation-authenticated-pd-dispatch!
                                                                        fsess d-did kv-aname bidx u8
                                                                        (if eff-0ulp? 65536 32768) #t 400 500 10))
                                                                (fst  (staging-federation-dispatch-result-status fres)))
                                                           (if (or (eq? fst 'ok) (eq? fst 'ok-ip-escape))
                                                             (let* ((bres (staging-federation-dispatch-result-backend-result fres))
                                                                    (hres (and (tri-backend-dispatch-result? bres)
                                                                               (tri-backend-dispatch-result-handoff-result bres))))
                                                               (set! raw-cnt 1)
                                                               (set! raw-bytes (u8vector-length u8))
                                                               (set! staging-hw-route
                                                                 (staging-federation-dispatch-result-hardware-route fres))
                                                               (when (pd-staging-handoff-result? hres)
                                                                 (set! staging-saved
                                                                   (pd-staging-handoff-result-shannon-bytes-saved hres))))
                                                             (set! staging-auth-reject fst))))
                                                       (append `((delta-stream-id . ,sid)
                                                                 (delta-slab-count . ,raw-cnt)
                                                                 (staging-transport . #t)
                                                                 (staging-authenticated . ,(not staging-auth-reject))
                                                                 (staging-hardware-route . ,staging-hw-route)
                                                                 (staging-bytes-saved . ,staging-saved)
                                                                 (staging-batch-doorbells . ,batch-db)
                                                                 (staging-batch-wrs . ,batch-wr))
                                                               base-ddesc)))))
                                                ((and scoord (pair? miss) (pair? delta-slabs))
                                                 (let ((resolved (%resolve-delta-slabs miss delta-slabs)))
                                                   (if (null? resolved)
                                                     base-ddesc
                                                     (let* ((d-did (or (cluster-worker-did dw) dnode))
                                                            (kv-aname (string-append dnode "/kv"))
                                                            (sid (%pd-fx-add! pd next-stream-id 1))
                                                            (batch-db 0)
                                                            (batch-wr 0))
                                                       (set! raw-sid sid)
                                                       (if (pair? (cdr resolved))
                                                         (let* ((svec (list->vector (map cdr resolved)))
                                                                (b0   (:- (caar resolved) :fixnum))
                                                                (br   (pd-staging-dispatch-kv-batch-handoff!
                                                                        scoord d-did kv-aname b0 svec
                                                                        (if eff-0ulp? 65536 32768) #t 400 500 10
                                                                        1000 10.0 135.0)))
                                                           (set! raw-cnt (fx+ (staging-batch-tx-receipt-fast-blocks br)
                                                                              (staging-batch-tx-receipt-ip-escaped-blocks br)))
                                                           (set! raw-bytes (staging-batch-tx-receipt-raw-bytes-total br))
                                                           (set! staging-saved (staging-batch-tx-receipt-shannon-bytes-saved br))
                                                           (set! batch-db (staging-batch-tx-receipt-doorbells-rung br))
                                                           (set! batch-wr (staging-batch-tx-receipt-wrs-posted br)))
                                                         (let* ((bp   (car resolved))
                                                                (bidx (:- (car bp) :fixnum))
                                                                (u8   (:- (cdr bp) :u8vector))
                                                                (hres (pd-staging-dispatch-kv-handoff!
                                                                        scoord d-did kv-aname bidx u8
                                                                        (if eff-0ulp? 65536 32768) #t 400 500 10)))
                                                           (when (eq? (pd-staging-handoff-result-status hres) 'ok)
                                                             (set! raw-cnt 1)
                                                             (set! raw-bytes (u8vector-length u8))
                                                             (set! staging-saved
                                                               (pd-staging-handoff-result-shannon-bytes-saved hres)))))
                                                       (append `((delta-stream-id . ,sid)
                                                                 (delta-slab-count . ,raw-cnt)
                                                                 (staging-transport . #t)
                                                                 (staging-bytes-saved . ,staging-saved)
                                                                 (staging-batch-doorbells . ,batch-db)
                                                                 (staging-batch-wrs . ,batch-wr))
                                                               base-ddesc)))))
                                                ((and (pair? miss) (pair? delta-slabs)
                                                      (ensemble-actor-host? eff-ehost) (Handle? dpeer))
                                                 (let ((resolved (%resolve-delta-slabs miss delta-slabs)))
                                                   (if (null? resolved)
                                                     base-ddesc
                                                     (let* ((eh (:- eff-ehost ensemble-actor-host))
                                                            (dh (:- dpeer Handle))
                                                            (d-did (Handle-host dh))
                                                            (d-aname (Handle-actor dh))
                                                            (kv-aname (string-append d-aname "/kv"))
                                                            (sid (%pd-fx-add! pd next-stream-id 1)))
                                                       (set! d-stage-id (string-append d-did "/" d-aname))
                                                       (set! raw-sid sid)
                                                       (for-each
                                                         (lambda (bp)
                                                           (let ((bidx (:- (car bp) :fixnum))
                                                                 (u8   (:- (cdr bp) :u8vector)))
                                                             (ensemble-host-send-raw-slab!
                                                               eh d-did kv-aname "delta-kv" sid bidx u8 zero-copy?: #t)
                                                             (set! raw-cnt (fx+ raw-cnt 1))
                                                             (set! raw-bytes (fx+ raw-bytes (u8vector-length u8)))))
                                                         resolved)
                                                       (append `((delta-stream-id . ,sid)
                                                                 (delta-slab-count . ,raw-cnt))
                                                               base-ddesc)))))
                                                (else base-ddesc))))
                                         (if staging-auth-reject
                                           (begin
                                             (flight-try-complete! tr dfid dnode)
                                             (cons 'fail-closed staging-auth-reject))
                                           (let ((r (%call-engine cs dw ['pd-decode req-id ddesc miss max-toks] timeout-s)))
                                             (if (flight-try-complete! tr dfid dnode)
                                               (begin
                                                 (atomic-fxbox-fetch-add! (cluster-worker-served-b dw) 1 (memory-order relaxed))
                                                 (%merge-warm-blocks! pd dnode miss)
                                                 (affinity-put! (cluster-affinity-directory cs)
                                                                req-id dnode dce (length prompt-hashes) "")
                                                 (cons 'ok r))
                                               (begin
                                                 (when (and d-stage-id (fx> raw-sid 0))
                                                   (pd-slab-stage-purge-stream! d-stage-id raw-sid))
                                                 (cons 'err "taken-over-before-decode-complete"))))))))
                                   (begin
                                     (atomic-fxbox-fetch-add! (cluster-worker-inflight-b dw) -1 (memory-order acquire-release))
                                     (when dls (credit-lease-release! ledger dls))))))
                            (cond
                              ((eq? (car dout) 'fail-closed)
                               `((status . fail-closed) (reason . ,(cdr dout))
                                 (req-id . ,req-id) (prefill-node . ,pnode) (decode-node . ,dnode)
                                 (staging-authenticated . #f)
                                 (all-conserved . ,(credit-ledger-all-conserved? ledger))))
                              ((not (eq? (car dout) 'ok))
                               (if (fx< dtry 1)
                                 (begin (set! recovered? #t) (set! failed-from dnode) (decode-try (fx+ dtry 1)))
                                 `((error . decode-rpc-failed) (prefill-node . ,pnode) (decode-node . ,dnode)
                                   (detail . ,(cdr dout)) (all-conserved . ,(credit-ledger-all-conserved? ledger)))))
                              (else
                                (%pd-fx-add! pd stat-handoffs 1)
                                (%pd-fx-add! pd stat-delta-saved (delta-kv-plan-bytes-saved plan))
                                (%pd-fx-add! pd stat-delta-sent (delta-kv-plan-bytes-to-stream plan))
                                (when (fx> raw-cnt 0)
                                  (%pd-fx-add! pd stat-raw-slabs raw-cnt)
                                  (%pd-fx-add! pd stat-raw-bytes raw-bytes))
                                (when (fx= (delta-kv-plan-missing-count plan) 0)
                                  (%pd-fx-add! pd stat-zero-copy-hits 1))
                                `((status . ok) (req-id . ,req-id)
                                  (prefill-node . ,pnode) (decode-node . ,dnode)
                                  (prefill-role . ,(cluster-worker-role cs pnode))
                                  (decode-role . ,(cluster-worker-role cs dnode))
                                  (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                                  (descriptor . ,pdesc)
                                  (delta-kv . ,(delta-kv-plan->alist plan))
                                  (raw-slabs-streamed . ,raw-cnt) (raw-slab-bytes-streamed . ,raw-bytes)
                                  (staging-bytes-saved . ,staging-saved)
                                  (staging-authenticated . ,(and fsess (not staging-auth-reject)))
                                  (staging-hardware-route . ,staging-hw-route)
                                  (cold-expert-misses . ,dcold) (hibernated-tickets . ,hib-all)
                                  (recovered-takeover . ,recovered?) (failed-over-from . ,failed-from)
                                  (all-conserved . ,(credit-ledger-all-conserved? ledger))
                                  (prefill-reply . ,(cdr pout)) (decode-reply . ,(cdr dout)))))))))))))))))))

(def (open-pd-delta-stream! (cs : cluster-state) (dw : cluster-worker)
                            ensemble-host: (ehost-opt #f)
                            shm-ring: (ring-opt :? shm-slab-ring := #f)
                            audit-0ulp?: (audit-0ulp? : :boolean := #t))
  => pd-delta-stream
  (let* ((pd (:- (%get-pd cs) cluster-pd-state))
         (eh (or ehost-opt (cluster-state-ehost cs)))
         (pr (cluster-worker-peer dw)))
    (unless (ensemble-actor-host? eh)
      (error "open-pd-delta-stream! requires ensemble-actor-host" eh))
    (unless (Handle? pr)
      (error "open-pd-delta-stream! requires remote Handle decode worker" pr))
    (let* ((dh (:- pr Handle))
           (d-did (Handle-host dh))
           (d-aname (Handle-actor dh))
           (ring (or ring-opt (let ((r (cluster-peer-shm-ring cs d-did)))
                                (and (shm-slab-ring? r) (:- r shm-slab-ring)))))
           (os   (let ((o (cluster-peer-offheap-session cs d-did)))
                   (and (offheap-peer-session? o) (:- o offheap-peer-session))))
           (sid  (%pd-fx-add! pd next-stream-id 1)))
      (make-pd-delta-stream-lane
        (:- eh ensemble-actor-host) d-did
        (string-append d-aname "/kv") (string-append d-did "/" d-aname)
        sid ring (or audit-0ulp? (cluster-worker-linear-0ulp? dw)) os))))

(def (dispatch-pd-pipelined-handoff! (cs : cluster-state) (req-id : :string)
                                     (prompt-hashes : :list) need-decode (max-toks : :fixnum)
                                     (chunk-producer : :procedure)
                                     bytes-per-block: (bpb : :fixnum := 65536)
                                     priority: (priority : :fixnum := 10)
                                     timeout-s: (timeout-s : :real := 15.0)
                                     extra-desc: (extra-desc : :list := '())
                                     ensemble-host: (ehost-opt #f))
  => :list
  (using (s cs :- cluster-state)
    (let* ((pd (%get-pd cs))
           (ledger (cluster-pd-state-ledger pd))
           (digest (%prefix-digest prompt-hashes)))
      (let-values (((dw dls dhibs dplan dce dcold)
                    (select-pd-worker! cs 'decode (string-append req-id ":dp") need-decode
                      prefix-hashes: prompt-hashes bytes-per-block: bpb priority: priority)))
        (if (not dw)
          `((error . decode-credit-unavailable) (req-id . ,req-id) (cluster-epoch . ,dce))
          (let* ((dnode (cluster-worker-node-id dw))
                 (plan  (:- dplan delta-kv-plan))
                 (miss  (delta-kv-plan-missing-blocks plan))
                 (ds    (open-pd-delta-stream! cs dw ensemble-host: ehost-opt))
                 (base  (let ((b (make-compact-pd-descriptor
                                   req-id dnode dce (length prompt-hashes) digest
                                   (if (cluster-worker-linear-0ulp? dw) 'audit-0ulp 'fast-commodity))))
                          (if (pair? extra-desc) (append b extra-desc) b))))
            (atomic-fxbox-fetch-add! (cluster-worker-inflight-b dw) 1 (memory-order acquire-release))
            (unwind-protect
              (with-catch
                (lambda (e)
                  `((error . pipelined-handoff-failed) (decode-node . ,dnode)
                    (detail . ,(error-message e))
                    (all-conserved . ,(credit-ledger-all-conserved? ledger))))
                (lambda ()
                  (let-values (((scnt shmc shmb sbts xport r)
                                (run-pd-pipelined-delta-stream!
                                  ds base chunk-producer
                                  (lambda (ddesc)
                                    (%call-engine cs dw ['pd-decode req-id ddesc miss max-toks] timeout-s)))))
                    (atomic-fxbox-fetch-add! (cluster-worker-served-b dw) 1 (memory-order relaxed))
                    (%merge-warm-blocks! pd dnode miss)
                    (%pd-fx-add! pd stat-handoffs 1)
                    (%pd-fx-add! pd stat-raw-slabs scnt)
                    (%pd-fx-add! pd stat-raw-bytes sbts)
                    (when (fx> shmc 0)
                      (%pd-fx-add! pd stat-shm-slabs shmc)
                      (%pd-fx-add! pd stat-shm-bytes shmb))
                    `((status . ok) (mode . pipelined-chunk-overlap) (transport . ,xport)
                      (req-id . ,req-id) (decode-node . ,dnode)
                      (raw-slabs-streamed . ,scnt) (raw-slab-bytes-streamed . ,sbts)
                      (shm-slabs-streamed . ,shmc) (shm-slab-bytes-streamed . ,shmb)
                      (cold-expert-misses . ,dcold) (hibernated-tickets . ,dhibs)
                      (all-conserved . ,(credit-ledger-all-conserved? ledger))
                      (decode-reply . ,r)))))
              (begin
                (atomic-fxbox-fetch-add! (cluster-worker-inflight-b dw) -1 (memory-order acquire-release))
                (when dls (credit-lease-release! ledger dls))))))))))

(def (cluster-pd-stats (cs : cluster-state)) => :list
  (let ((pd (%get-pd cs))
        (fsess  (cluster-staging-federation-session cs))
        (scoord (cluster-staging-coordinator cs)))
    (append
      `((pd-handoffs . ,(%pd-fx-ref pd stat-handoffs))
        (delta-bytes-saved . ,(%pd-fx-ref pd stat-delta-saved))
        (delta-bytes-streamed . ,(%pd-fx-ref pd stat-delta-sent))
        (raw-slabs-streamed . ,(%pd-fx-ref pd stat-raw-slabs))
        (raw-slab-bytes-streamed . ,(%pd-fx-ref pd stat-raw-bytes))
        (shm-slabs-streamed . ,(%pd-fx-ref pd stat-shm-slabs))
        (shm-slab-bytes-streamed . ,(%pd-fx-ref pd stat-shm-bytes))
        (zero-byte-prefix-hits . ,(%pd-fx-ref pd stat-zero-copy-hits))
        (credit-rejects . ,(%pd-fx-ref pd stat-credit-rejects))
        (takeover-runs . ,(%pd-fx-ref pd stat-takeover-runs))
        (takeover-flights-claimed . ,(%pd-fx-ref pd stat-takeover-recs))
        (credit-ledger . ,(credit-ledger-stats (cluster-pd-state-ledger pd)))
        (takeover-tracker . ,(takeover-tracker-stats (cluster-pd-state-tracker pd))))
      (if scoord
        `((staging-coordinator . ,(pd-staging-coordinator-stats scoord)))
        '())
      (if fsess
        `((staging-federation . ,(federation-session-snapshot fsess)))
        '()))))
