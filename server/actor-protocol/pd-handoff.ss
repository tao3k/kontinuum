;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D5 Disaggregated Prefill/Decode (`PrefillActor -> DecodeActor`)
;;; `Delta-KV` Handoff, 4D `Stock` Credit Backpressure & `TimeoutHomeTakeover`
;;; Disconnect Recovery (`server/actor-protocol/pd-handoff.ss`).
;;;
;;; Attached to `cluster-state` via an `eq?` `ConcurrentTable` sidecar so
;;; `make-cluster-state` ABI remains 100% unchanged. Zero umbrella FFI imports
;;; (Lever E compliant), zero JSON/HTTP inter-node hops, zero `thread-sleep!`.

(import :std/actor
        :std/error
        :std/sync/atomic
        :std/sync/concurrent
        :std/sync/mutex-guard
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-prime+)
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/shm-slab-lane
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/server/actor-protocol/offheap-session
        :tao3k/kontinuum/server/actor-protocol/cluster-placement)

(export cluster-credit-ledger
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
        pd-delta-stream
        pd-delta-stream?
        open-pd-delta-stream!
        pd-delta-stream-push-chunk!
        pd-delta-stream-push-shm-raw!
        pd-delta-stream-count
        pd-delta-stream-shm-count
        pd-delta-stream-offheap-count
        pd-delta-stream-bytes
        pd-delta-stream-transport
        pd-delta-stream-descriptor
        pd-delta-stream-abort!
        dispatch-pd-pipelined-handoff!
        dispatch-pd-handoff!
        cluster-pd-stats)

(defstruct cluster-pd-state
  ((ledger               : credit-ledger)
   (roles-ct             : :object)   ;; ConcurrentTable[node-id -> 'prefill|'decode|'hybrid]
   (warm-kv-ct           : :object)   ;; ConcurrentTable[node-id -> list-of-block-hashes]
   (peer-shm-ct          : :object)   ;; ConcurrentTable[peer-did -> shm-slab-ring] (same-host H5c)
   (tracker              : takeover-tracker)
   (next-flight-b        : :object)
   (next-stream-id-b     : :object)
   (stat-handoffs-b      : :object)
   (stat-delta-saved-b   : :object)
   (stat-delta-sent-b    : :object)
   (stat-raw-slabs-b     : :object)
   (stat-raw-bytes-b     : :object)
   (stat-shm-slabs-b     : :object)
   (stat-shm-bytes-b     : :object)
   (stat-zero-copy-hits-b : :object)
   (stat-takeover-runs-b : :object)
   (stat-takeover-recs-b : :object)
   (stat-last-takeovers  :~ box?)     ;; box holding latest claimed list
   (stat-credit-rejects-b : :object))
  final: #t)

(def %cluster-pd-ct (new-eq-concurrent-table 32))
(def %cluster-oh-ct (new-eq-concurrent-table 32))

(def (cluster-register-peer-offheap-session! (cs : cluster-state) (peer-did : :string) sess) => :void
  (let ((t (:- (eq-ct-get-or-create! %cluster-oh-ct cs (lambda () (make-concurrent-table 32 equal? equal?-hash))) :object)))
    (if sess (concurrent-table-set! t peer-did sess) (concurrent-table-delete! t peer-did)) (void)))
(def (cluster-peer-offheap-session (cs : cluster-state) (peer-did : :string))
  (let ((t (concurrent-table-ref %cluster-oh-ct cs #f))) (and t (concurrent-table-ref (:- t :object) peer-did #f))))

(def (%get-pd (cs : cluster-state)) => cluster-pd-state
  (:- (eq-ct-get-or-create! %cluster-pd-ct cs
        (lambda ()
          (make-cluster-pd-state
            (new-credit-ledger 64)
            (make-concurrent-table 64 equal? equal?-hash)
            (make-concurrent-table 64 equal? equal?-hash)
            (make-concurrent-table 32 equal? equal?-hash)
            (new-takeover-tracker 128)
            (make-fx-counter 1)
            (make-fx-counter 1)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (make-fx-counter 0)
            (box '())
            (make-fx-counter 0))))
      cluster-pd-state))

(def (cluster-credit-ledger (cs : cluster-state)) => credit-ledger
  (cluster-pd-state-ledger (%get-pd cs)))

(def (cluster-takeover-tracker (cs : cluster-state)) => takeover-tracker
  (cluster-pd-state-tracker (%get-pd cs)))

;; Register (or clear with `#f`) a same-host `MAP_SHARED` `shm-slab-ring` for `peer-did`
;; so `open-pd-delta-stream!` automatically upgrades P/D `Delta-KV` to zero-copy SHM (`H5c`).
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

(def (cluster-set-worker-role! (cs : cluster-state) (node-id : :string) (role : :symbol))
  => :symbol
  (let ((r (%valid-role role)))
    (concurrent-table-update! (cluster-pd-state-roles-ct (%get-pd cs)) node-id
      (lambda (_f _o) r))
    r))

(def (cluster-worker-role (cs : cluster-state) (node-id : :string)) => :symbol
  (let ((r (concurrent-table-ref (cluster-pd-state-roles-ct (%get-pd cs)) node-id #f)))
    (if (symbol? r) r 'hybrid)))

(def (%role-matches? (worker-role : :symbol) (want : :symbol)) => :boolean
  (or (eq? worker-role 'hybrid) (eq? want 'hybrid) (eq? worker-role want)))

(def (cluster-set-worker-credit! (cs : cluster-state) (node-id : :string) cap) => :boolean
  (credit-ledger-set-capacity! (cluster-credit-ledger cs) node-id (alist->stock-4d cap)))

(def (cluster-set-worker-warm-blocks! (cs : cluster-state) (node-id : :string) (hashes : :list))
  => :fixnum
  (concurrent-table-update! (cluster-pd-state-warm-kv-ct (%get-pd cs)) node-id
    (lambda (_f _o) hashes))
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

(def (cluster-credit-acquire! (cs : cluster-state)
                              (node-id : :string)
                              (req-id : :string)
                              need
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
      (lp (cdr xs) (fxand (fx* (fxxor acc (equal?-hash (car xs))) +fnv32-prime+) #x1FFFFFFFFFFFFF)))))

(def (%insert-scored entry sorted) => :list
  (if (null? sorted)
    (list entry)
    (if (< (car entry) (car (car sorted)))
      (cons entry sorted)
      (cons (car sorted) (%insert-scored entry (cdr sorted))))))

;; Select an admitted worker matching `role` (`'prefill | 'decode | 'hybrid`),
;; minimizing `missing-kv-blocks` (`Delta-KV` locality) + MoE cold-expert misses + inflight,
;; and atomically debit its 4D `Stock` (offloading lower-priority `WARM-PINNED` waiters to
;; `COLD-HIBERNATED` when `auto-hibernate? = #t` and capacity is saturated).
;; Returns `(values worker lease-or-#f hibernated-tids delta-plan ce cold-misses)`.
(def (select-pd-worker! (cs : cluster-state)
                        (role : :symbol)
                        (req-id : :string)
                        need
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
                    (do-with-lock s.mu
                      (let* ((ep (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                             (ws (filter
                                   (lambda (w)
                                     (let ((nid (cluster-worker-node-id w)))
                                       (and (worker-admitted? ep require-0ulp? w)
                                            (%role-matches? (cluster-worker-role cs nid) role)
                                            (or (not exclude-node) (not (equal? nid exclude-node))))))
                                   s.workers)))
                        (when (and (null? ws) require-0ulp?)
                          (atomic-fxbox-fetch-add! s.audit-rejects-b 1 (memory-order relaxed)))
                        (values ep ws)))))
        (if (null? eligible)
          (values #f #f '() #f ce 0)
          ;; Score candidates: `missing_blocks * 1.0 + cold_experts * cold_expert_ms + inflight * 0.25`.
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
                                      (if wbm
                                        (expert-bitmap-cold-misses req-bm wbm)
                                        (expert-bitmap-popcount req-bm)))
                                    0))
                            (infl (atomic-fxbox-ref (cluster-worker-inflight-b w) (memory-order acquire)))
                            ;; Prefer dedicated role slightly over `'hybrid` when tied.
                            (role-tie (if (eq? (cluster-worker-role cs nid) role) 0.0 0.05))
                            (sc (+ (exact->inexact (delta-kv-plan-missing-count plan))
                                   (* (exact->inexact cold) cold-expert-ms)
                                   (* (exact->inexact infl) 0.25)
                                   role-tie)))
                       (lp (cdr ws) (%insert-scored (list sc w plan cold) acc)))))))
            ;; Pass 1: try direct fit without waking/hibernating waiters across all ranked nodes.
            (let try-pass ((pass 0))
              (let scan ((xs ranked))
                (cond
                 ((null? xs)
                  (if (and (fx= pass 0) auto-hibernate?)
                    (try-pass 1)
                    (begin
                      (fx-counter-add! (cluster-pd-state-stat-credit-rejects-b pd) 1)
                      (values #f #f '() #f ce 0))))
                 (else
                  (let* ((item (car xs))
                         (w    (:- (list-ref item 1) cluster-worker))
                         (plan (:- (list-ref item 2) delta-kv-plan))
                         (cold (:- (list-ref item 3) :fixnum))
                         (nid  (cluster-worker-node-id w)))
                    (if (not (credit-ledger-has-node? ledger nid))
                      ;; Worker without explicit credit cap: admitted directly.
                      (values w #f '() plan ce cold)
                      (let-values (((ls tids)
                                    (credit-lease-acquire!
                                      ledger nid req-id nstock
                                      priority: priority
                                      auto-hibernate?: (fx= pass 1))))
                        (if ls
                          (values w ls tids plan ce cold)
                          (scan (cdr xs))))))))))))))))

;; `TimeoutHomeTakeover` disconnect handler (`REQ-ANIP-6`, `CreditBackpressurePdSafety.lean` Thm 4):
;; Atomically claims every still-active flight on `dead-node-id` via single-winner CAS and
;; assigns each compact checkpoint descriptor to a surviving admitted worker (zero `thread-sleep!`).
(def (takeover-disconnected-node! (cs : cluster-state)
                                  (dead-node-id : :string)
                                  require-0ulp?: (require-0ulp? : :boolean := #f))
  => :list
  (using (s cs :- cluster-state)
    (let* ((pd (%get-pd cs))
           (tr (cluster-pd-state-tracker pd)))
      (let-values (((ce survivors dead-did)
                    (do-with-lock s.mu
                      (let ((ep (atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                            (dw (find-worker-by-id s.workers dead-node-id)))
                        (values ep
                                (filter
                                  (lambda (w)
                                    (and (worker-admitted? ep require-0ulp? w)
                                         (not (equal? (cluster-worker-node-id w) dead-node-id))))
                                  s.workers)
                                (and dw (cluster-worker-did (:- dw cluster-worker))))))))
        (let* ((purged-slabs
                (fx+ (pd-slab-stage-purge-peer! dead-node-id)
                     (if (and dead-did (not (equal? dead-did dead-node-id)))
                       (pd-slab-stage-purge-peer! (:- dead-did :string))
                       0)))
               (rr (make-fx-counter 0))
               (svec (list->vector survivors))
               (sn (vector-length svec))
               (pick-target
                (lambda (_fr)
                  (if (fx= sn 0)
                    #f
                    (let ((i (fxmodulo (fx-counter-add! rr 1) sn)))
                      (cluster-worker-node-id (:- (vector-ref svec i) cluster-worker)))))))
          (let-values (((claimed skipped)
                        (flight-claim-node-disconnect! tr dead-node-id pick-target ce)))
            (fx-counter-add! (cluster-pd-state-stat-takeover-runs-b pd) 1)
            (fx-counter-add! (cluster-pd-state-stat-takeover-recs-b pd) (length claimed))
            (when (pair? claimed)
              (set-box! (cluster-pd-state-stat-last-takeovers pd) claimed))
            `((dead-node . ,dead-node-id)
              (cluster-epoch . ,ce)
              (surviving-workers . ,sn)
              (claimed-count . ,(length claimed))
              (skipped-count . ,skipped)
              (purged-raw-slabs . ,purged-slabs)
              (claimed . ,claimed))))))))

(def (cluster-install-takeover-hook! (cs : cluster-state)) => :void
  (cluster-set-worker-down-hook! cs
    (lambda (st dead-id _new-ep)
      (takeover-disconnected-node! st dead-id))))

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

;; Full disaggregated `PrefillActor -> DecodeActor` binary `:std/actor` handoff
;; (`REQ-ANIP-2` data plane + `REQ-ANIP-5` MoE affinity + `REQ-ANIP-6` 4D `Stock` credit
;;  + `REQ-ANIP-7` `COLD-HIBERNATED` tier offload + `TimeoutHomeTakeover` recovery).
(def (dispatch-pd-handoff! (cs : cluster-state)
                           (req-id : :string)
                           (prompt-hashes : :list)
                           need-prefill
                           need-decode
                           (max-toks : :fixnum)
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
      ;; Phase 1: Admitted PrefillActor with 4D Stock debit + single-winner flight recovery.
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
              (phase . prefill)
              (req-id . ,req-id)
              (cluster-epoch . ,pce)
              (all-conserved . ,(credit-ledger-all-conserved? ledger)))
            (let* ((pnode (cluster-worker-node-id pw))
                   (pfid  (string-append req-id ":pf:" (number->string (fx-counter-add! (cluster-pd-state-next-flight-b pd) 1))))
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
                         (lambda (e)
                           (mark-worker-down! cs pnode)
                           (cons 'err (error-message e)))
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
                  ;; Phase 2: Admitted DecodeActor minimizing Delta-KV + MoE cold experts.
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
                          (phase . decode)
                          (prefill-node . ,pnode)
                          (req-id . ,req-id)
                          (cluster-epoch . ,dce)
                          (hibernated-tickets . ,hib-all)
                          (all-conserved . ,(credit-ledger-all-conserved? ledger)))
                        (let* ((dnode (cluster-worker-node-id dw))
                               (dfid  (string-append req-id ":dc:" (number->string (fx-counter-add! (cluster-pd-state-next-flight-b pd) 1))))
                               (plan  (:- dplan delta-kv-plan))
                               (miss  (delta-kv-plan-missing-blocks plan))
                               (base-ddesc (let* ((pr (cdr pout))
                                                  (cp (and (list? pr) (assq 'portable-desc pr))))
                                             (if (and cp (list? (cdr cp)))
                                               (cons cp pdesc)
                                               pdesc)))
                               (eff-ehost (or ehost-opt s.ehost))
                               (dpeer (cluster-worker-peer dw))
                               (raw-sid 0)
                               (raw-cnt 0)
                               (raw-bytes 0)
                               (d-stage-id #f))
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
                                              (if (and (pair? miss) (pair? delta-slabs)
                                                       (ensemble-actor-host? eff-ehost) (Handle? dpeer))
                                                (let ((resolved (%resolve-delta-slabs miss delta-slabs)))
                                                  (if (null? resolved)
                                                    base-ddesc
                                                    (let* ((eh (:- eff-ehost ensemble-actor-host))
                                                           (dh (:- dpeer Handle))
                                                           (d-did (Handle-host dh))
                                                           (d-aname (Handle-actor dh))
                                                           (kv-aname (string-append d-aname "/kv"))
                                                           (sid (fx-counter-add! (cluster-pd-state-next-stream-id-b pd) 1)))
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
                                                              base-ddesc))))
                                                base-ddesc)))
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
                                               (cons 'err "taken-over-before-decode-complete")))))))
                                   (begin
                                     (atomic-fxbox-fetch-add! (cluster-worker-inflight-b dw) -1 (memory-order acquire-release))
                                     (when dls (credit-lease-release! ledger dls))))))
                            (if (not (eq? (car dout) 'ok))
                              (if (fx< dtry 1)
                                (begin (set! recovered? #t) (set! failed-from dnode) (decode-try (fx+ dtry 1)))
                                `((error . decode-rpc-failed) (prefill-node . ,pnode) (decode-node . ,dnode)
                                  (detail . ,(cdr dout)) (all-conserved . ,(credit-ledger-all-conserved? ledger))))
                              (begin
                                (fx-counter-add! (cluster-pd-state-stat-handoffs-b pd) 1)
                                (fx-counter-add! (cluster-pd-state-stat-delta-saved-b pd) (delta-kv-plan-bytes-saved plan))
                                (fx-counter-add! (cluster-pd-state-stat-delta-sent-b pd) (delta-kv-plan-bytes-to-stream plan))
                                (when (fx> raw-cnt 0)
                                  (fx-counter-add! (cluster-pd-state-stat-raw-slabs-b pd) raw-cnt)
                                  (fx-counter-add! (cluster-pd-state-stat-raw-bytes-b pd) raw-bytes))
                                (when (fx= (delta-kv-plan-missing-count plan) 0)
                                  (fx-counter-add! (cluster-pd-state-stat-zero-copy-hits-b pd) 1))
                                `((status . ok)
                                  (req-id . ,req-id)
                                  (prefill-node . ,pnode)
                                  (decode-node . ,dnode)
                                  (prefill-role . ,(cluster-worker-role cs pnode))
                                  (decode-role . ,(cluster-worker-role cs dnode))
                                  (cluster-epoch . ,(atomic-fxbox-ref s.epoch-b (memory-order acquire)))
                                  (descriptor . ,pdesc)
                                  (delta-kv . ,(delta-kv-plan->alist plan))
                                  (raw-slabs-streamed . ,raw-cnt)
                                  (raw-slab-bytes-streamed . ,raw-bytes)
                                  (cold-expert-misses . ,dcold)
                                  (hibernated-tickets . ,hib-all)
                                  (recovered-takeover . ,recovered?)
                                  (failed-over-from . ,failed-from)
                                  (all-conserved . ,(credit-ledger-all-conserved? ledger))
                                  (prefill-reply . ,(cdr pout))
                                  (decode-reply . ,(cdr dout)))))))))))))))))))

(def (cluster-pd-stats (cs : cluster-state)) => :list
  (let ((pd (%get-pd cs)))
    (using (p pd :- cluster-pd-state)
      `((pd-handoffs . ,(fx-counter-ref p.stat-handoffs-b))
        (delta-bytes-saved . ,(fx-counter-ref p.stat-delta-saved-b))
        (delta-bytes-streamed . ,(fx-counter-ref p.stat-delta-sent-b))
        (raw-slabs-streamed . ,(fx-counter-ref p.stat-raw-slabs-b))
        (raw-slab-bytes-streamed . ,(fx-counter-ref p.stat-raw-bytes-b))
        (shm-slabs-streamed . ,(fx-counter-ref p.stat-shm-slabs-b))
        (shm-slab-bytes-streamed . ,(fx-counter-ref p.stat-shm-bytes-b))
        (zero-byte-prefix-hits . ,(fx-counter-ref p.stat-zero-copy-hits-b))
        (credit-rejects . ,(fx-counter-ref p.stat-credit-rejects-b))
        (takeover-runs . ,(fx-counter-ref p.stat-takeover-runs-b))
        (takeover-flights-claimed . ,(fx-counter-ref p.stat-takeover-recs-b))
        (credit-ledger . ,(credit-ledger-stats p.ledger))
        (takeover-tracker . ,(takeover-tracker-stats p.tracker))))))

;; --- Pipelined Chunk-Overlap P/D `Delta-KV` Async Streaming ---
;; Overlaps Bit-31 striped slab emission with ongoing prefill chunk compute:
;; `T_pipe = t_p + (M - 1) * max(t_p, t_x) + t_x` (saves `(M - 1) * min(t_p, t_x)`).
;; Grounded in `ActorZeroGcPoolAndStripedMeshSafety.lean` (Thms 6-8).

(defstruct pd-delta-stream
  ((pd           : cluster-pd-state)
   (ehost        : ensemble-actor-host)
   (d-did        : :string)
   (kv-aname     : :string)
   (stage-id     : :string)
   (stream-id    :- :fixnum)
   (shm-ring     :? shm-slab-ring)
   (audit-0ulp?  : :boolean)
   (sent-cnt-b   : :object)
   (sent-bytes-b : :object)
   (shm-cnt-b    : :object)
   (shm-bytes-b  : :object)
   (oh-sess      :? offheap-peer-session)
   (oh-cnt-b     : :object)
   (closed-b     : AtomicFxBox))
  final: #t)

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
           (sid (fx-counter-add! (cluster-pd-state-next-stream-id-b pd) 1)))
      (make-pd-delta-stream
        pd (:- eh ensemble-actor-host) d-did
        (string-append d-aname "/kv")
        (string-append d-did "/" d-aname)
        sid ring (or audit-0ulp? (cluster-worker-linear-0ulp? dw))
        (make-fx-counter 0) (make-fx-counter 0)
        (make-fx-counter 0) (make-fx-counter 0)
        (let ((os (cluster-peer-offheap-session cs d-did)))
          (and (offheap-peer-session? os) (:- os offheap-peer-session)))
        (make-fx-counter 0)
        (make-atomic-fxbox 0)))))

;; Lossless transport selection (`ActorShmHandoffAndSimdDigestSafety.lean` Thm 4):
;; auto-upgrades to same-host POSIX SHM + 40B Bit-30 descriptor when eligible,
;; falling back seamlessly to Bit-31 striped mTLS if remote / oversized / ring full.
(def (pd-delta-stream-push-chunk! (ds : pd-delta-stream)
                                  (block-idx : :fixnum)
                                  (raw-bytes : :u8vector)
                                  zero-copy?: (zero-copy? : :boolean := #t))
  => :boolean
  (if (not (fx= (atomic-fxbox-ref ds.closed-b (memory-order acquire)) 0))
    #f
    (let* ((blen (u8vector-length raw-bytes)) (ring ds.shm-ring) (osess ds.oh-sess)
           (tier (offheap-select-transport-tier
                   (and ring (fx<= blen (shm-slab-ring-slot-bytes ring)))
                   (and osess (fx<= blen (shm-slab-ring-slot-bytes (offheap-session-src-ring osess))))
                   (and osess (offheap-session-aead? osess)) #t #t blen 1))
           (sent-shm? (and (eq? tier 'shm-batch)
                           (with-catch (lambda (_) #f)
                             (lambda () (and (shm-ring-publish-and-notify! (:- ring shm-slab-ring) ds.ehost ds.d-did ds.kv-aname raw-bytes
                                               stream-id: ds.stream-id block-idx: block-idx audit-0ulp?: ds.audit-0ulp?) #t)))))
           (sent-oh?  (and (not sent-shm?) (eq? tier 'offheap-aead) osess
                           (with-catch (lambda (_) #f)
                             (lambda () (offheap-session-send-u8! (:- osess offheap-peer-session) raw-bytes
                                          stream-id: ds.stream-id block-idx: block-idx))))))
      (cond
       (sent-shm? (fx-counter-add! ds.shm-cnt-b 1) (fx-counter-add! ds.shm-bytes-b blen))
       (sent-oh?  (fx-counter-add! ds.oh-cnt-b 1))
       (else (ensemble-host-send-raw-slab! ds.ehost ds.d-did ds.kv-aname "delta-kv" ds.stream-id block-idx raw-bytes zero-copy?: zero-copy?)))
      (fx-counter-add! ds.sent-cnt-b 1) (fx-counter-add! ds.sent-bytes-b blen) #t)))

;; Literal zero-byte-copy publish for an already-resident off-heap `MAP_SHARED` slot.
(def (pd-delta-stream-push-shm-raw! (ds : pd-delta-stream) (slot-idx : :fixnum) epoch
                                    (byte-len : :fixnum) (block-idx : :fixnum))
  => :boolean
  (and (fx= (atomic-fxbox-ref ds.closed-b (memory-order acquire)) 0)
       ds.shm-ring
       (and (shm-ring-seal-raw-and-notify!
              (:- ds.shm-ring shm-slab-ring) ds.ehost ds.d-did ds.kv-aname
              slot-idx epoch byte-len stream-id: ds.stream-id block-idx: block-idx
              audit-0ulp?: ds.audit-0ulp?)
            (begin
              (fx-counter-add! ds.shm-cnt-b 1) (fx-counter-add! ds.shm-bytes-b byte-len)
              (fx-counter-add! ds.sent-cnt-b 1) (fx-counter-add! ds.sent-bytes-b byte-len)
              #t))))

(def (pd-delta-stream-count (ds : pd-delta-stream)) => :fixnum (fx-counter-ref ds.sent-cnt-b))
(def (pd-delta-stream-shm-count (ds : pd-delta-stream)) => :fixnum (fx-counter-ref ds.shm-cnt-b))
(def (pd-delta-stream-offheap-count (ds : pd-delta-stream)) => :fixnum (fx-counter-ref ds.oh-cnt-b))
(def (pd-delta-stream-bytes (ds : pd-delta-stream)) => :fixnum (fx-counter-ref ds.sent-bytes-b))
(def (pd-delta-stream-transport (ds : pd-delta-stream)) => :symbol
  (let ((tot (fx-counter-ref ds.sent-cnt-b))
        (shm (fx-counter-ref ds.shm-cnt-b))
        (oh  (fx-counter-ref ds.oh-cnt-b)))
    (cond ((and (fx> tot 0) (fx= shm tot)) 'shm-zero-copy)
          ((and (fx> tot 0) (fx= oh tot))  'offheap-aead-zero-gc)
          ((fx> shm 0) 'hybrid-shm-mtls)
          ((fx> oh 0)  'hybrid-offheap-mtls)
          (else 'mtls-raw-slab))))

(def (pd-delta-stream-descriptor (ds : pd-delta-stream) (base-desc : :list)) => :list
  (append `((delta-stream-id . ,ds.stream-id)
            (delta-slab-count . ,(fx-counter-ref ds.sent-cnt-b)))
          base-desc))

(def (pd-delta-stream-abort! (ds : pd-delta-stream)) => :fixnum
  (if (fx= (atomic-fxbox-swap! ds.closed-b 1 (memory-order acquire-release)) 0)
    (pd-slab-stage-purge-stream! ds.stage-id ds.stream-id)
    0))

;; Run `chunk-producer` `(lambda (emit-chunk!) ...)` overlapping prefill compute with
;; async striped Bit-31 `Delta-KV` delivery, then send `pd-decode` on control Lane 0.
(def (dispatch-pd-pipelined-handoff! (cs : cluster-state)
                                     (req-id : :string)
                                     (prompt-hashes : :list)
                                     need-decode
                                     (max-toks : :fixnum)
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
                          (if (pair? extra-desc) (append b extra-desc) b)))
                 (ok? #f))
            (atomic-fxbox-fetch-add! (cluster-worker-inflight-b dw) 1 (memory-order acquire-release))
            (unwind-protect
              (with-catch
                (lambda (e)
                  (pd-delta-stream-abort! ds)
                  `((error . pipelined-handoff-failed) (decode-node . ,dnode)
                    (detail . ,(error-message e))
                    (all-conserved . ,(credit-ledger-all-conserved? ledger))))
                (lambda ()
                  (chunk-producer
                    (lambda ((bidx : :fixnum) (u8 : :u8vector) (zc? : :boolean := #t))
                      (pd-delta-stream-push-chunk! ds bidx u8 zero-copy?: zc?)))
                  (let* ((scnt (pd-delta-stream-count ds))
                         (shmc (pd-delta-stream-shm-count ds))
                         (shmb (fx-counter-ref (pd-delta-stream-shm-bytes-b ds)))
                         (sbts (pd-delta-stream-bytes ds))
                         (xport (pd-delta-stream-transport ds))
                         (ddesc (if (fx> scnt 0) (pd-delta-stream-descriptor ds base) base))
                         (r (%call-engine cs dw ['pd-decode req-id ddesc miss max-toks] timeout-s)))
                    (atomic-fxbox-set! (pd-delta-stream-closed-b ds) 1 (memory-order release))
                    (set! ok? #t)
                    (atomic-fxbox-fetch-add! (cluster-worker-served-b dw) 1 (memory-order relaxed))
                    (%merge-warm-blocks! pd dnode miss)
                    (fx-counter-add! (cluster-pd-state-stat-handoffs-b pd) 1)
                    (fx-counter-add! (cluster-pd-state-stat-raw-slabs-b pd) scnt)
                    (fx-counter-add! (cluster-pd-state-stat-raw-bytes-b pd) sbts)
                    (when (fx> shmc 0)
                      (fx-counter-add! (cluster-pd-state-stat-shm-slabs-b pd) shmc)
                      (fx-counter-add! (cluster-pd-state-stat-shm-bytes-b pd) shmb))
                    `((status . ok)
                      (mode . pipelined-chunk-overlap)
                      (transport . ,xport)
                      (req-id . ,req-id)
                      (decode-node . ,dnode)
                      (raw-slabs-streamed . ,scnt)
                      (raw-slab-bytes-streamed . ,sbts)
                      (shm-slabs-streamed . ,shmc)
                      (shm-slab-bytes-streamed . ,shmb)
                      (cold-expert-misses . ,dcold)
                      (hibernated-tickets . ,dhibs)
                      (all-conserved . ,(credit-ledger-all-conserved? ledger))
                      (decode-reply . ,r)))))
              (begin
                (unless ok? (pd-delta-stream-abort! ds))
                (atomic-fxbox-fetch-add! (cluster-worker-inflight-b dw) -1 (memory-order acquire-release))
                (when dls (credit-lease-release! ledger dls))))))))))
