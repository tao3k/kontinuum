;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Credit-Conserved Zero-Pinned-Carrier Cluster Staging P/D & Tree-Race Bridge
;;; (`server/actor-protocol/features/staging-transport/cluster-staging-bridge.ss`).
;;;
;;; Bridges `cluster-state` 4D `credit-ledger` conservation with Layer-4 zero-pinned-carrier
;;; SRFI-226 authenticated staging P/D and speculative Federated Tree-Race quorum:
;;;   1. Pre-Credit Fail-Closed Auth Gate: unauthenticated, UCAN-revoked, unhealthy,
;;;      or non-0ULP (under `require-0ulp?`) workers are rejected BEFORE acquiring
;;;      any 4D credit lease (`0` credit churn, `0` spurious `COLD-HIBERNATED` evictions,
;;;      `0` bytes on the 32 MiB Universal Staging Ring).
;;;   2. Linearizable Exact-Once 4D Credit + Inflight Release (`with-cleanup-fast` +
;;;      1-bit CAS guard, ZERO `try/finally`/`dynamic-wind` around SRFI-226 shifts):
;;;      every acquired credit lease (winner + all `K-1` cancelled losers + any
;;;      mid-flight revoked branch) is released strictly once (`all-conserved? == #t`).
;;;   3. Mid-Flight Revocation Fencing: post-resume `federation-peer-authenticated?`
;;;      check prevents a peer revoked while parked from winning or updating `served-b`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, `final: #t` structs.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
                 ensemble-actor-host)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-law3-risk-cap-mnats+)
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff
        "./nm-async-scheduler.ss"
        "./pd-staging-handoff.ss"
        "./batch-stream.ss"
        "./pd-tree-race.ss"
        "./federation-session.ss"
        "./ensemble-control-actor.ss")

(export
  (struct-out cluster-staging-pd-result)
  (struct-out cluster-staging-pd-batch-result)
  (struct-out cluster-staging-treerace-result)
  attach-cluster-staging-failover-bridge!
  cluster-dispatch-staging-pd-async!
  cluster-dispatch-staging-pd-batch!
  cluster-dispatch-staging-tree-race!
  cluster-staging-bridge-stats)

(defstruct cluster-staging-pd-result
  ((status           : :symbol)  ; 'ok | 'ok-ip-escape | 'fail-closed-no-federation | 'fail-closed-unauthenticated | 'fail-closed-credit-unavailable | 'fail-closed-revoked-midflight | ...
   (node-id          : :t)
   (peer-did         : :t)
   (dispatch-result  : :t)       ; `staging-federation-dispatch-result` or `#f`
   (credit-acquired? : :boolean)
   (credit-released? : :boolean)
   (all-conserved?   : :boolean))
  id: tao3k/kontinuum#cluster-staging-pd-result
  final: #t)

(defstruct cluster-staging-pd-batch-result
  ((status              : :symbol)
   (node-id             : :t)
   (peer-did            : :t)
   (batch-receipt       : :t)
   (doorbells-rung      : :fixnum)
   (wrs-posted          : :fixnum)
   (shannon-bytes-saved : :fixnum)
   (credit-acquired?    : :boolean)
   (credit-released?    : :boolean)
   (all-conserved?      : :boolean))
  id: tao3k/kontinuum#cluster-staging-pd-batch-result
  final: #t)

(defstruct cluster-staging-treerace-result
  ((status               : :symbol) ; 'ok | 'fail-closed-no-federation | 'fail-closed-unauthenticated | 'fail-closed-credit-unavailable | 'fail-closed-revoked-midflight | 'fail-closed-exhausted
   (winner-node-id       : :t)
   (winner-peer-did      : :t)
   (treerace-result      : :t)      ; `pd-tree-race-result` or `#f`
   (credit-acquired-n    : :fixnum)
   (credit-released-n    : :fixnum)
   (rejected-unauth-n    : :fixnum)
   (skipped-credit-n     : :fixnum)
   (all-conserved?       : :boolean))
  id: tao3k/kontinuum#cluster-staging-treerace-result
  final: #t)

(def (%need->stock-4d need) => stock-4d
  (if (stock-4d? need) (:- need stock-4d) (alist->stock-4d need)))

(def (%decode-role-compatible? (cs : cluster-state) (node-id : :string)) => :boolean
  (let ((r (cluster-worker-role cs node-id)))
    (or (eq? r 'decode) (eq? r 'hybrid))))

(def (%worker-eff-did (w : cluster-worker)) => :string
  (let ((d (cluster-worker-did w)))
    (if (and (string? d) (fx> (string-length d) 0))
      d
      (cluster-worker-node-id w))))

(def (%merge-worker-warm-hashes! (cs : cluster-state) (node-id : :string) (added : :list)) => :void
  (when (pair? added)
    (let* ((cur (cluster-worker-warm-blocks cs node-id))
           (ht  (make-hash-table)))
      (for-each (lambda (h) (hash-put! ht h #t)) cur)
      (let lp ((xs added) (acc (reverse cur)))
        (if (null? xs)
          (cluster-set-worker-warm-blocks! cs node-id (reverse acc))
          (let ((h (car xs)))
            (if (hash-get ht h)
              (lp (cdr xs) acc)
              (begin (hash-put! ht h #t) (lp (cdr xs) (cons h acc)))))))))
  (void))

;; Exact-once linearizable 4D credit lease + worker inflight release closure (`0` double-release).
(def (%make-credit-release-once!
       (ledger : credit-ledger)
       (w : cluster-worker)
       (lease : credit-lease)
       (counter-af : :t := #f)) => :procedure
  (let ((rel-af (make-atomic-fxbox 0)))
    (lambda ()
      (when (fx= (atomic-fxbox-compare-and-swap! rel-af 0 1 (memory-order acquire-release)) 0)
        (atomic-fxbox-fetch-add! (cluster-worker-inflight-b w) -1 (memory-order acquire-release))
        (credit-lease-release! ledger lease)
        (when (atomic-fxbox? counter-af)
          (atomic-fxbox-fetch-add! (:- counter-af AtomicFxBox) 1 (memory-order acquire-release))))
      (void))))

;; Scan healthy, epoch-admitted, role-compatible workers; partition into pre-authenticated vs rejected
;; BEFORE acquiring any 4D credit lease so unauthorized peers cause zero credit churn.
(def (%select-authenticated-decode-workers
       (cs : cluster-state)
       (fsess : staging-federation-session)
       (require-0ulp? : :boolean)
       (max-count : :fixnum))
  (let* ((ce (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
         (ws (cluster-state-workers-atomic cs)))
    (let lp ((rest ws) (admitted '()) (rej-unauth 0))
      (if (null? rest)
        (values (reverse admitted) rej-unauth)
        (let* ((w   (:- (car rest) cluster-worker))
               (nid (cluster-worker-node-id w)))
          (if (and (worker-admitted? ce require-0ulp? w)
                   (%decode-role-compatible? cs nid))
            (let ((wdid (%worker-eff-did w)))
              (if (federation-peer-authenticated? fsess wdid)
                (if (fx< (length admitted) max-count)
                  (lp (cdr rest) (cons w admitted) rej-unauth)
                  (lp (cdr rest) admitted rej-unauth))
                (lp (cdr rest) admitted (fx+ rej-unauth 1))))
            (lp (cdr rest) admitted rej-unauth)))))))

;; Credit-conserved zero-pinned-carrier single-worker async staging P/D dispatch.
(def (cluster-dispatch-staging-pd-async!
       (cs : cluster-state)
       (req-id : :string)
       need-decode
       (block-idx : :fixnum)
       (slab-u8 : :u8vector)
       (raw-floor-q16 : :fixnum)
       (fresh? : :boolean)
       (live-h-mbits : :fixnum)
       (margin-milli : :fixnum)
       (risk-mnats : :integer)
       target-node-id: (target-node-id : :t := #f)
       prompt-hashes: (prompt-hashes : :list := '())
       require-0ulp?: (require-0ulp? : :boolean := #f)
       priority: (priority : :fixnum := 10)
       aligned-offset: (aligned-offset : :fixnum := 0)
       max-quanta: (max-quanta : :fixnum := 64)) => cluster-staging-pd-result
  (let ((fsess  (cluster-staging-federation-session cs))
        (ledger (cluster-credit-ledger cs)))
    (if (not (staging-federation-session? fsess))
      (make-cluster-staging-pd-result
        'fail-closed-no-federation #f #f #f #f #f (credit-ledger-all-conserved? ledger))
      (let* ((fs  (:- fsess staging-federation-session))
             (ce  (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
             (w   (if (and (string? target-node-id) (fx> (string-length target-node-id) 0))
                    (let ((cand (find-worker-by-id (cluster-state-workers-atomic cs) target-node-id)))
                      (and (cluster-worker? cand)
                           (worker-admitted? ce require-0ulp? (:- cand cluster-worker))
                           (%decode-role-compatible? cs target-node-id)
                           (federation-peer-authenticated? fs (%worker-eff-did (:- cand cluster-worker)))
                           cand))
                    (let-values (((admitted _rej)
                                  (%select-authenticated-decode-workers cs fs require-0ulp? 1)))
                      (and (pair? admitted) (car admitted))))))
        (if (not (cluster-worker? w))
          (make-cluster-staging-pd-result
            'fail-closed-unauthenticated target-node-id #f #f #f #f (credit-ledger-all-conserved? ledger))
          (let* ((wk   (:- w cluster-worker))
                 (nid  (cluster-worker-node-id wk))
                 (wdid (%worker-eff-did wk)))
            (let-values (((lease _hibs)
                          (credit-lease-acquire!
                            ledger nid (string-append req-id ":staging-pd")
                            (%need->stock-4d need-decode)
                            priority: priority auto-hibernate?: #t)))
              (if (not (credit-lease? lease))
                (make-cluster-staging-pd-result
                  'fail-closed-credit-unavailable nid wdid #f #f #f (credit-ledger-all-conserved? ledger))
                (let* ((rel-cnt-af (make-atomic-fxbox 0))
                       (release!   (%make-credit-release-once! ledger wk (:- lease credit-lease) rel-cnt-af))
                       (coord      (staging-federation-session-coordinator fs))
                       (sched      (pd-staging-handoff-scheduler coord))
                       (vguard     (pd-staging-handoff-coordinator-vsync-guard coord))
                       (res-ab     (make-atomic-box #f)))
                  (atomic-fxbox-fetch-add! (cluster-worker-inflight-b wk) 1 (memory-order acquire-release))
                  (with-cleanup-fast
                    (release!)
                    (let ((run-dispatch
                            (lambda ()
                              (let ((fres (federation-authenticated-pd-dispatch-async!
                                            fs wdid (string-append nid "/kv") block-idx slab-u8
                                            raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                                            aligned-offset: aligned-offset)))
                                (atomic-box-set! res-ab fres (memory-order release))))))
                      (if (staging-nm-scheduler-active? sched)
                        (run-dispatch)
                        (begin
                          (staging-nm-scheduler-run-actor! sched run-dispatch)
                          (staging-nm-scheduler-drain-until-idle! sched vguard max-quanta))))
                    (release!)
                    (let* ((fres (atomic-box-ref res-ab (memory-order acquire)))
                           (fst  (if (staging-federation-dispatch-result? fres)
                                   (staging-federation-dispatch-result-status fres)
                                   'fail-closed-exhausted))
                           (ok?  (and (or (eq? fst 'ok) (eq? fst 'ok-ip-escape))
                                      (federation-peer-authenticated? fs wdid)))
                           (final-st (cond
                                       (ok? fst)
                                       ((or (eq? fst 'ok) (eq? fst 'ok-ip-escape))
                                        'fail-closed-revoked-midflight)
                                       (else fst))))
                      (when ok?
                        (atomic-fxbox-fetch-add! (cluster-worker-served-b wk) 1 (memory-order relaxed))
                        (%merge-worker-warm-hashes! cs nid prompt-hashes))
                      (make-cluster-staging-pd-result
                        final-st nid wdid fres #t
                        (fx= (atomic-fxbox-ref rel-cnt-af (memory-order acquire)) 1)
                        (credit-ledger-all-conserved? ledger)))))))))))))

;; Credit-conserved pre-authenticated 32:1 chained-WR multi-block P/D KV batch dispatch.
;; Enforces Pre-Credit Auth + Law-3 pre-gates (`0` credit churn, `0` phantom doorbells on reject).
(def (cluster-dispatch-staging-pd-batch!
       (cs : cluster-state) (req-id : :string) need-decode
       (block-idx-base : :fixnum) (slabs-vec : :vector)
       (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       target-node-id: (target-node-id : :t := #f)
       prompt-hashes: (prompt-hashes : :list := '())
       require-0ulp?: (require-0ulp? : :boolean := #f)
       priority: (priority : :fixnum := 10)
       flops: (flops : :integer := 1000)
       latency-us: (latency-us : :flonum := 10.0)
       achieved-gb-s: (achieved-gb-s : :flonum := 135.0)
       max-batch-wrs: (max-batch-wrs : :fixnum := +staging-batch-max-wrs+)
       count: (count-opt : :fixnum := -1)
       collect-receipts?: (collect-receipts? : :boolean := #f)
       out-offs: (out-offs : :t := #f)
       out-flens: (out-flens : :t := #f))
  => cluster-staging-pd-batch-result
  (let ((fsess  (cluster-staging-federation-session cs))
        (ledger (cluster-credit-ledger cs))
        (n      (if (fx>= count-opt 0) (fxmin count-opt (vector-length slabs-vec)) (vector-length slabs-vec))))
    (cond
      ((not (staging-federation-session? fsess))
       (make-cluster-staging-pd-batch-result
         'fail-closed-no-federation #f #f #f 0 0 0 #f #f (credit-ledger-all-conserved? ledger)))
      ((fx<= n 0)
       (make-cluster-staging-pd-batch-result
         'fail-closed-empty target-node-id #f #f 0 0 0 #f #f (credit-ledger-all-conserved? ledger)))
      ((> risk-mnats +staging-law3-risk-cap-mnats+)
       (make-cluster-staging-pd-batch-result
         'fail-closed-law3 target-node-id #f #f 0 0 0 #f #f (credit-ledger-all-conserved? ledger)))
      (else
       (let* ((fs (:- fsess staging-federation-session))
              (ce (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
              (w  (if (and (string? target-node-id) (fx> (string-length target-node-id) 0))
                    (let ((cand (find-worker-by-id (cluster-state-workers-atomic cs) target-node-id)))
                      (and (cluster-worker? cand)
                           (worker-admitted? ce require-0ulp? (:- cand cluster-worker))
                           (%decode-role-compatible? cs target-node-id)
                           (federation-peer-authenticated? fs (%worker-eff-did (:- cand cluster-worker)))
                           cand))
                    (let-values (((admitted _rej)
                                  (%select-authenticated-decode-workers cs fs require-0ulp? 1)))
                      (and (pair? admitted) (car admitted))))))
         (if (not (cluster-worker? w))
           (make-cluster-staging-pd-batch-result
             'fail-closed-unauthenticated target-node-id #f #f 0 0 0 #f #f (credit-ledger-all-conserved? ledger))
           (let* ((wk   (:- w cluster-worker))
                  (nid  (cluster-worker-node-id wk))
                  (wdid (%worker-eff-did wk)))
             (let-values (((lease _hibs)
                           (credit-lease-acquire!
                             ledger nid (string-append req-id ":staging-pd-batch")
                             (%need->stock-4d need-decode) priority: priority auto-hibernate?: #t)))
               (if (not (credit-lease? lease))
                 (make-cluster-staging-pd-batch-result
                   'fail-closed-credit-unavailable nid wdid #f 0 0 0 #f #f (credit-ledger-all-conserved? ledger))
                 (let* ((rel-cnt-af (make-atomic-fxbox 0))
                        (release!   (%make-credit-release-once! ledger wk (:- lease credit-lease) rel-cnt-af)))
                   (atomic-fxbox-fetch-add! (cluster-worker-inflight-b wk) 1 (memory-order acquire-release))
                   (with-cleanup-fast
                     (release!)
                     (let* ((fres (federation-authenticated-pd-batch-dispatch!
                                    fs wdid (string-append nid "/kv") block-idx-base slabs-vec
                                    raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                                    flops: flops latency-us: latency-us achieved-gb-s: achieved-gb-s
                                    max-batch-wrs: max-batch-wrs count: n
                                    collect-receipts?: collect-receipts? out-offs: out-offs out-flens: out-flens))
                            (fst0 (staging-federation-dispatch-result-status fres))
                            (br0  (staging-federation-dispatch-result-backend-result fres))
                            (has? (staging-batch-tx-receipt? br0))
                            (br   (and has? (:- br0 staging-batch-tx-receipt)))
                            (ok?  (and has? (or (eq? fst0 'ok) (eq? fst0 'ok-ip-escape))))
                            (fst  (cond
                                    ((and has? (eq? fst0 'ok)) (staging-batch-tx-receipt-status br))
                                    ((and has? (eq? fst0 'ok-ip-escape))
                                     (let ((bst (staging-batch-tx-receipt-status br)))
                                       (if (eq? bst 'ok-mixed-escape) 'ok-mixed-escape 'ok-ip-escape)))
                                    (else fst0))))
                       (release!)
                       (when ok?
                         (atomic-fxbox-fetch-add! (cluster-worker-served-b wk) 1 (memory-order relaxed))
                         (%merge-worker-warm-hashes! cs nid prompt-hashes))
                       (make-cluster-staging-pd-batch-result
                         fst nid wdid br0
                         (if has? (staging-batch-tx-receipt-doorbells-rung br) 0)
                         (if has? (staging-batch-tx-receipt-wrs-posted br) 0)
                         (if has? (staging-batch-tx-receipt-shannon-bytes-saved br) 0)
                         #t (fx= (atomic-fxbox-ref rel-cnt-af (memory-order acquire)) 1)
                         (credit-ledger-all-conserved? ledger))))))))))))))

;; Credit-conserved zero-pinned-carrier Federated Tree-Race speculative quorum across
;; pre-authenticated decode workers in `cluster-state` (`0` leaked credits, `0` leaked slabs/slots).
(def (cluster-dispatch-staging-tree-race!
       (cs : cluster-state)
       (req-id : :string)
       need-decode
       (block-idx : :fixnum)
       (slab-u8 : :u8vector)
       (raw-floor-q16 : :fixnum)
       (fresh? : :boolean)
       (live-h-mbits : :fixnum)
       (margin-milli : :fixnum)
       (risk-mnats : :integer)
       max-branches: (max-branches : :fixnum := 4)
       prompt-hashes: (prompt-hashes : :list := '())
       require-0ulp?: (require-0ulp? : :boolean := #f)
       priority: (priority : :fixnum := 10)
       aligned-offset: (aligned-offset : :fixnum := 0)
       max-quanta: (max-quanta : :fixnum := 64)
       on-branch-armed: (on-branch-armed : :t := #f)) => cluster-staging-treerace-result
  (let ((fsess  (cluster-staging-federation-session cs))
        (ledger (cluster-credit-ledger cs)))
    (if (not (staging-federation-session? fsess))
      (make-cluster-staging-treerace-result
        'fail-closed-no-federation #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger))
      (let ((fs (:- fsess staging-federation-session)))
        (let-values (((admitted-ws rej-unauth)
                      (%select-authenticated-decode-workers cs fs require-0ulp? (fxmax 1 max-branches))))
          (if (null? admitted-ws)
            (make-cluster-staging-treerace-result
              'fail-closed-unauthenticated #f #f #f 0 0 rej-unauth 0
              (credit-ledger-all-conserved? ledger))
            (let ((nstock     (%need->stock-4d need-decode))
                  (rel-cnt-af (make-atomic-fxbox 0)))
              (let-values (((backed-ws backed-dids releasers skipped-credit)
                            (let lp ((ws admitted-ws) (idx 0) (wacc '()) (dacc '()) (racc '()) (skip 0))
                              (if (null? ws)
                                (values (list->vector (reverse wacc))
                                        (reverse dacc)
                                        (reverse racc)
                                        skip)
                                (let* ((w   (:- (car ws) cluster-worker))
                                       (nid (cluster-worker-node-id w)))
                                  (let-values (((lease _hibs)
                                                (credit-lease-acquire!
                                                  ledger nid
                                                  (string-append req-id ":tr:" (number->string idx))
                                                  nstock priority: priority auto-hibernate?: #t)))
                                    (if (credit-lease? lease)
                                      (begin
                                        (atomic-fxbox-fetch-add!
                                          (cluster-worker-inflight-b w) 1 (memory-order acquire-release))
                                        (lp (cdr ws) (fx+ idx 1)
                                            (cons w wacc)
                                            (cons (%worker-eff-did w) dacc)
                                            (cons (%make-credit-release-once!
                                                    ledger w (:- lease credit-lease) rel-cnt-af)
                                                  racc)
                                            skip))
                                      (lp (cdr ws) (fx+ idx 1) wacc dacc racc (fx+ skip 1)))))))))
                (let ((acq-n (vector-length backed-ws))
                      (release-all! (lambda () (for-each (lambda (fn) (fn)) releasers))))
                  (if (fx= acq-n 0)
                    (make-cluster-staging-treerace-result
                      'fail-closed-credit-unavailable #f #f #f 0 0 rej-unauth skipped-credit
                      (credit-ledger-all-conserved? ledger))
                    (with-cleanup-fast
                      (release-all!)
                      (let ((tr-res (federation-authenticated-tree-race!
                                      fs backed-dids "decode/kv" block-idx slab-u8
                                      raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                                      max-quanta
                                      aligned-offset: aligned-offset
                                      on-branch-armed: on-branch-armed)))
                        (release-all!)
                        (let* ((st   (pd-tree-race-result-status tr-res))
                               (widx (pd-tree-race-result-winner-index tr-res))
                               (win? (and (eq? st 'ok) (fx>= widx 0) (fx< widx acq-n)))
                               (ww   (and win? (:- (vector-ref backed-ws widx) cluster-worker)))
                               (wnid (and ww (cluster-worker-node-id ww)))
                               (wdid (and win? (pd-tree-race-result-winner-peer-did tr-res))))
                          (when ww
                            (atomic-fxbox-fetch-add!
                              (cluster-worker-served-b ww) 1 (memory-order relaxed))
                            (%merge-worker-warm-hashes! cs wnid prompt-hashes))
                          (make-cluster-staging-treerace-result
                            st wnid wdid tr-res acq-n
                            (atomic-fxbox-ref rel-cnt-af (memory-order acquire))
                            rej-unauth skipped-credit
                            (credit-ledger-all-conserved? ledger)))))))))))))))

(def (%find-worker-node-id-by-did (cs : cluster-state) (peer-did : :string))
  (let lp ((ws (cluster-state-workers-atomic cs)))
    (if (null? ws)
      #f
      (let ((w (:- (car ws) cluster-worker)))
        (if (or (string=? (%worker-eff-did w) peer-did)
                (string=? (cluster-worker-node-id w) peer-did))
          (cluster-worker-node-id w)
          (lp (cdr ws)))))))

;; Unified live mTLS disconnect bridge coupling `staging-control-actor` (UCAN revocation,
;; Bucket-3 Ping-Pong `Sigma_c` recovery, cluster-wide `"staging-revoke-v1"` broadcast)
;; with `cluster-state` (`mark-worker-down!` + 4D credit-conserved `takeover-disconnected-node!`)
;; without clobbering either disconnect hook.
(def (attach-cluster-staging-failover-bridge!
       (cs : cluster-state)
       (ehost : ensemble-actor-host)
       (ctrl : staging-control-actor)
       broadcast-revokes?: (broadcast-revokes? : :boolean := #t)
       require-0ulp?: (require-0ulp? : :boolean := #f)
       chain-hook: (chain-hook : :t := #f)
       on-staging-failover!: (on-staging-failover! : :t := #f)
       on-cluster-takeover!: (on-cluster-takeover! : :t := #f)) => :void
  (cluster-register-staging-federation-session! cs (staging-control-actor-federation-session ctrl))
  (attach-staging-disconnect-failover-hook!
    ehost ctrl
    broadcast-revokes?: broadcast-revokes?
    on-failover!: on-staging-failover!
    chain-hook:
    (lambda (peer-did)
      (when (and (string? peer-did) (fx> (string-length peer-did) 0))
        (let ((nid (or (%find-worker-node-id-by-did cs peer-did) peer-did)))
          (mark-worker-down! cs nid)
          (let ((tk (takeover-disconnected-node! cs nid require-0ulp?: require-0ulp?)))
            (when (procedure? on-cluster-takeover!)
              (on-cluster-takeover! nid tk)))))
      (when (procedure? chain-hook)
        (chain-hook peer-did))))
  (void))

(def (cluster-staging-bridge-stats (cs : cluster-state)) => :list
  (let ((fsess  (cluster-staging-federation-session cs))
        (ledger (cluster-credit-ledger cs)))
    `((federation-attached . ,(staging-federation-session? fsess))
      (all-credits-conserved . ,(credit-ledger-all-conserved? ledger))
      (credit-ledger . ,(credit-ledger-stats ledger))
      (federation . ,(if (staging-federation-session? fsess)
                       (federation-session-snapshot (:- fsess staging-federation-session))
                       #f)))))
