;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin serving-plane leaf adapter over authoritative
;;; `:tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine`
;;; (`(emmu-kv +strata-residency)`).
;;;
;;; Owns ONLY the supervised `:std/actor` lookahead prefetcher and live HTTP
;;; server singleton lifecycle wiring; delegates 100% of packed atomic strata
;;; state, caller-owned pin receipts, monotonic epochs, Tri-Domain QSBR,
;;; `lazy-overclock-ctx` coupling, route coalescing, speculative traffic
;;; gating, and exact-once close fences to `runtime/emmu-kv/moe-strata-engine`.

(import :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :std/sync/atomic
        :std/sync/completion
        :std/sync/mutex-guard
        :std/sync/threads
        :std/actor
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/mixed-precision-expert-pool
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        :tao3k/kontinuum/runtime/residency/hybrid-compute-offload-router
        :tao3k/kontinuum/runtime/residency/fabric-residency-governor
        :tao3k/kontinuum/runtime/residency-guard/memory-floor-governor
        :tao3k/kontinuum/server/continuation-plane/effect-handlers)

(export +strata-cold+ +strata-warm+ +strata-hot+
        +strata-max-pins+ +strata-epoch-mask+
        strata-pack-word strata-word-tier strata-word-pins strata-word-epoch
        moe-strata-dual-epoch-reclaim-ok?
        moe-strata-tri-domain-reclaim-ok?
        moe-strata-attach-continuation-registry!
        moe-strata-attached-continuation-registry
        moe-strata-attach-fiber-min-epoch-probe!
        moe-strata-current-epoch
        moe-spec-window-admissible?
        (struct-out moe-strata-table)
        (struct-out moe-strata-coalesce-scratch)
        create-moe-strata-table
        make-moe-strata-coalesce-scratch-for
        moe-strata-closed?
        moe-strata-close!
        moe-strata-bind-overclock-ctx!
        moe-strata-set-quiescent-epochs!
        moe-strata-pin-lookahead-receipt!
        moe-strata-pin-lookahead!
        moe-strata-unpin-receipt!
        moe-strata-unpin-lookahead!
        moe-strata-record-wave!
        moe-strata-reclaim-unpinned!
        moe-strata-reclaim-c4-precedence!
        moe-strata-coalesce-routes-into!
        moe-strata-coalesce-routes
        moe-strata-stats
        EmmuKvStrataResidencyEngine.
        proto:/kontinuum-moe-lookahead
        spawn-moe-lookahead-actor!
        stop-moe-lookahead-actor!
        moe-lookahead-prefetch-async
        moe-lookahead-prefetch-notify!
        install-live-moe-strata-cache!
        live-moe-strata-wave-step!
        live-moe-strata-telemetry
        shutdown-live-moe-strata-cache!
        ensure-default-moe-strata!
        shutdown-default-moe-strata!
        moe-strata-live-begin-wave!
        moe-strata-live-end-wave!
        moe-strata-live-reclaim-idle!
        moe-strata-live-shed-and-evict!
        moe-strata-attach-low-memory-stack!
        moe-strata-live-lazy-handle
        moe-strata-live-prefetch-suppressions
        moe-strata-live-telemetry)

;;; ── Supervised Gerbil `:std/actor` Lookahead Prefetcher ─────────────────

;; Register the serving-plane dynamic continuation registry parameter with
;; `runtime/emmu-kv/moe-strata-engine` while preserving `RUNTIME_IMPORTS_SERVER=0`.
(moe-strata-attach-current-registry-probe! current-continuation-registry)

(def proto:/kontinuum-moe-lookahead "/tao3k/kontinuum/moe-lookahead/v1")

(def (%moe-err-reply e)
  (list 'moe-strata-error (if (error? e) (error-message e) "moe-strata actor error")))

(def (spawn-moe-lookahead-actor! (t : moe-strata-table))
  (let* ((ready (make-completion 'moe-lookahead-ready))
         (th
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (completion-try-post! ready #t)
              (let lp ()
                (<- protocol: proto:/kontinuum-moe-lookahead
                    (['prefetch-lookahead layer experts]
                     (with-catch
                       (lambda (e) (--> (%moe-err-reply e)))
                       (lambda ()
                         (let ((pinned (moe-strata-pin-lookahead! t (:- layer :fixnum) (:- experts :vector))))
                           (moe-strata-record-actor-prefetch! t)
                           (try-perform! 'moe-strata-lookahead-pinned (cons layer pinned) (lambda () #f))
                           (--> pinned))))
                     (lp))
                    (['prefetch-lookahead-notify layer experts]
                     ;; Fire-and-forget warm promotion using exact caller-owned receipts
                     ;; so partial reservation failures never unpin another wave's pin.
                     (with-catch void
                       (lambda ()
                         (let* ((l (:- layer :fixnum))
                                (ev (:- experts :vector))
                                (receipt (moe-strata-pin-lookahead-receipt! t l ev)))
                           (moe-strata-record-actor-prefetch! t)
                           (moe-strata-unpin-receipt! t l receipt))))
                     (lp))
                    (['unpin-lookahead layer experts]
                     (with-catch
                       (lambda (e) (--> (%moe-err-reply e)))
                       (lambda ()
                         (moe-strata-unpin-lookahead! t (:- layer :fixnum) (:- experts :vector))
                         (--> 'ok)))
                     (lp))
                    (['reclaim-unpinned]
                     (with-catch
                       (lambda (e) (--> (%moe-err-reply e)))
                       (lambda ()
                         (--> (moe-strata-reclaim-unpinned! t))))
                     (lp))
                    ('stop
                     (--> 'stopped)))))
            '()
            'kont-moe-lookahead-actor
            #f)))
    (completion-wait! ready)
    (LocalActor th)))

(def (moe-lookahead-prefetch-async (peer : Peer) (layer : :fixnum) (experts : :vector))
  (actor-call-async peer ['prefetch-lookahead layer experts] proto:/kontinuum-moe-lookahead timeout: 5.0))

(def (moe-lookahead-prefetch-notify! (peer : Peer) (layer : :fixnum) (experts : :vector)) => :void
  (let ((env (Envelope source:   (actor-local-peer)
                       dest:     peer
                       message:  ['prefetch-lookahead-notify layer experts]
                       protocol: proto:/kontinuum-moe-lookahead
                       continue: #f
                       options:  #f)))
    (if (LocalActor? peer)
      (using (d peer :- LocalActor)
        (thread-send-fast! d.thread env))
      (send-message! env)))
  (void))

(def (stop-moe-lookahead-actor! (peer : Peer))
  (with-catch (lambda (_) 'stopped)
    (lambda () (actor-call peer 'stop proto:/kontinuum-moe-lookahead timeout: 5.0))))

;;; ── Live HTTP Scheduler Leaf Lifecycle Wiring ───────────────────────────

(def *moe-live-mu*          (make-mutex 'kont-moe-strata-live))
(def *moe-live-table*       #f)
(def *moe-live-peer*        #f)
(def *moe-live-lazy-handle* #f)
(def *moe-live-mp-pool*     #f)
(def *moe-live-arbitrator*  #f)
(def *moe-live-hybrid-rtr*  #f)
(def *moe-live-top-k*       0)
(def *moe-live-n-experts*   0)
(def *moe-live-n-layers*    0)
(def *moe-live-c-attached?* #f)
(def *moe-live-waves*       (make-atomic-fxbox 0))
(def *moe-live-unwinds*     (make-atomic-fxbox 0))
;; RT-98 / RT-103: Exact-once per-wave CPU-NEON lane lease table keyed by caller-owned
;; receipt vector (`eq?` identity), unconditionally released on normal end, abort unwind,
;; or `shutdown-default-moe-strata!`.
(def *moe-live-wave-leases* (make-hash-table-eq))
(def *moe-live-cpu-offloads* (make-atomic-fxbox 0))
(def *moe-live-coact-edges*  (make-atomic-fxbox 0))
(def *moe-live-p1-sheds*     (make-atomic-fxbox 0))
(def *moe-live-prefetch-suppressions* (make-atomic-fxbox 0))

(def (moe-strata-live-prefetch-suppressions) => :fixnum
  (atomic-fxbox-ref *moe-live-prefetch-suppressions* (memory-order acquire)))

;; RT-92 / RT-96: Attach the unified low-memory killer stack (`MixedPrecisionExpertPool`,
;; `CrossPlaneMemoryArbitrator`, `HybridComputeOffloadRouter`) to the live MoE strata
;; serving plane so `MemoryFloorGovernor` Stage-3 pressure performs in-place Q4->Q2
;; demotion BEFORE cold NVMe eviction.
(def (moe-strata-attach-low-memory-stack! (mp-pool #f) (arbitrator #f) (hybrid-router #f)) => :void
  (with-owned-mutex-wait *moe-live-mu*
    (set! *moe-live-mp-pool* mp-pool)
    (set! *moe-live-arbitrator* arbitrator)
    (set! *moe-live-hybrid-rtr* hybrid-router))
  (void))

;; RT-71: Never eagerly budget 100% (`total-slots`) of a 35B MoE into hot RAM!
;; Derive bounded hot-slot capacity from `MemoryFloorGovernor` / `budget-mb` +
;; real GGUF per-expert byte size, and bind `c4-lazy-handle`'s `lazy-overclock-ctx`
;; so C4 precedence eviction & Tri-Domain QSBR share one single-authority engine.
(def (ensure-default-moe-strata! model (budget-mb : :fixnum := 0) (floor-gov #f) (lazy-handle #f))
  (let ((ne (if model (c-kont-model-n-routed-experts model) 0)))
    (if (fx<= ne 0)
      #f
      (with-owned-mutex-wait *moe-live-mu*
        (let ((cur *moe-live-table*))
          (if (and cur (not (moe-strata-closed? (:- cur moe-strata-table))))
            (begin
              (when (and (c4-lazy-handle? lazy-handle) (not *moe-live-lazy-handle*))
                (set! *moe-live-lazy-handle* lazy-handle)
                (moe-strata-bind-overclock-ctx! (:- cur moe-strata-table) (c4-lazy-handle-ctx lazy-handle)))
              cur)
            (let* ((nl   (fxmax 1 (c-kont-model-n-layers model)))
                   (tk   (fxmax 1 (fxmin ne (c-kont-model-n-experts-per-tok model))))
                   (hid  (fxmax 32 (c-kont-model-hidden-dim model)))
                   (eb-est (fxmax 4096 (fx* 3 hid (fxmax 16 (fxquotient hid 4)))))
                   (eb   (if (and (c4-lazy-handle? lazy-handle)
                                  (let ((r (c4-model-physical-floor-report model 0 1)))
                                    (and (hash-table? r) (> (or (hash-get r "per_expert_bytes") 0) 0))))
                           (let ((r (c4-model-physical-floor-report model 0 1)))
                             (fxmax 4096 (:- (min 268435456 (hash-get r "per_expert_bytes")) :fixnum)))
                           eb-est))
                   (total-slots (fx* nl ne))
                   (eff-mb (cond
                             ((fx> budget-mb 0) budget-mb)
                             ((memory-floor-gov? floor-gov)
                              (fxmax 128 (fxquotient (memory-floor-gov-effective-floor-mib floor-gov) 4)))
                             (else 256)))
                   (min-hot    (fxmin total-slots (fx* nl tk)))
                   (budget-hot (fxquotient (* eff-mb 1048576) (fxmax 1 eb)))
                   ;; Strictly cap hot slots well below `total-slots` on large MoE models
                   (hot-slots  (fxmax min-hot (fxmin (fxmax min-hot (fxquotient total-slots 4))
                                                     (fxmax min-hot (:- (min total-slots budget-hot) :fixnum)))))
                   (warm-slots (fxmax hot-slots (fxmin total-slots (fx* hot-slots 2))))
                   (tbl  (create-moe-strata-table nl ne eb (fx* hot-slots eb) (fx* warm-slots eb)))
                   (peer (spawn-moe-lookahead-actor! tbl)))
              (when (c4-lazy-handle? lazy-handle)
                (moe-strata-bind-overclock-ctx! tbl (c4-lazy-handle-ctx lazy-handle)))
              (set! *moe-live-table* tbl)
              (set! *moe-live-peer* peer)
              (set! *moe-live-lazy-handle* (and (c4-lazy-handle? lazy-handle) lazy-handle))
              (set! *moe-live-top-k* tk)
              (set! *moe-live-n-experts* ne)
              (set! *moe-live-n-layers* nl)
              (set! *moe-live-c-attached?* #f)
              tbl)))))))

(def (shutdown-default-moe-strata! (model #f)) => :void
  (let-values (((tbl peer leases)
                (with-owned-mutex-wait *moe-live-mu*
                  (let ((t  *moe-live-table*)
                        (p  *moe-live-peer*)
                        (ls (hash-values *moe-live-wave-leases*)))
                    (for-each (lambda (k) (hash-remove! *moe-live-wave-leases* k))
                              (hash-keys *moe-live-wave-leases*))
                    (set! *moe-live-table* #f)
                    (set! *moe-live-peer* #f)
                    (set! *moe-live-lazy-handle* #f)
                    (set! *moe-live-mp-pool* #f)
                    (set! *moe-live-arbitrator* #f)
                    (set! *moe-live-hybrid-rtr* #f)
                    (set! *moe-live-c-attached?* #f)
                    (set! *moe-live-top-k* 0)
                    (set! *moe-live-n-experts* 0)
                    (set! *moe-live-n-layers* 0)
                    (values t p ls)))))
    ;; RT-103: Drain ALL active wave CPU-NEON leases strictly outside `*moe-live-mu*`.
    (for-each
      (lambda (lease)
        (when (pair? lease)
          (let ((hr (car lease))
                (n  (cdr lease)))
            (let lp ((i 0))
              (when (and hr (fx< i n))
                (with-catch void (lambda () (hybrid-router-release-cpu-lane! hr)))
                (lp (fx+ i 1)))))))
      leases)
    (when tbl
      (moe-strata-close! (:- tbl moe-strata-table)))
    (when peer
      (stop-moe-lookahead-actor! (:- peer Peer)))
    (when tbl
      (moe-strata-reclaim-unpinned! (:- tbl moe-strata-table))))
  (void))

(def (install-live-moe-strata-cache! (n-layers : :fixnum) (n-routed-experts : :fixnum)
                                     (n-experts-per-tok : :fixnum)
                                     (expert-bytes : :fixnum := 4194304))
  (shutdown-default-moe-strata! #f)
  (if (and (fx> n-layers 0) (fx> n-routed-experts 0))
    (let* ((eb   (fxmax 1 expert-bytes))
           (k    (fxmax 1 (fxmin n-experts-per-tok n-routed-experts)))
           (hot  (fxmax (fx* k 2) (fxquotient (fx* n-layers n-routed-experts) 4)))
           (warm (fxmax hot (fxquotient (fx* n-layers n-routed-experts) 2)))
           (tbl  (create-moe-strata-table n-layers n-routed-experts eb (fx* hot eb) (fx* warm eb)))
           (peer (spawn-moe-lookahead-actor! tbl)))
      (with-owned-mutex-wait *moe-live-mu*
        (set! *moe-live-table* tbl)
        (set! *moe-live-peer* peer)
        (set! *moe-live-top-k* k)
        (set! *moe-live-n-experts* n-routed-experts)
        (set! *moe-live-n-layers* n-layers)
        (set! *moe-live-c-attached?* #f))
      tbl)
    #f))

(def (live-moe-strata-wave-step! (layer : :fixnum) (active-count : :fixnum)) => :boolean
  (let-values (((adm? madm? plvl) (fabric-residency-live-state)))
    (if (not (fabric-residency-moe-prefetch-admissible? adm? madm? plvl))
      ;; RT-176: Suppress cold-expert lookahead prefetch under high pressure (`lvl >= 2`) / breaker OPEN!
      (begin
        (atomic-fxbox-fetch-add! *moe-live-prefetch-suppressions* 1 (memory-order relaxed))
        (fabric-residency-governor-record-moe-prefetch-suppression!)
        #f)
      (let-values (((tbl peer tk)
                    (with-owned-mutex-wait *moe-live-mu*
                      (values *moe-live-table* *moe-live-peer* *moe-live-top-k*))))
        (if (and (moe-strata-table? tbl)
                 (not (moe-strata-closed? (:- tbl moe-strata-table)))
                 peer
                 (fx> active-count 0))
          (let* ((t    (:- tbl moe-strata-table))
                 (ne   (moe-strata-table-n-experts t))
                 (nl   (moe-strata-table-n-layers t))
                 (k    (fabric-residency-moe-lookahead-width (fxmax 1 tk) adm? madm? plvl)))
            (if (or (fx<= ne 0) (fx<= nl 0) (fx<= k 0))
              #f
              (let ((next (fxmodulo (fx+ (fxmax 0 layer) 1) nl))
                    (exps (make-vector k 0)))
                (let lp ((i 0))
                  (when (fx< i k)
                    (vector-set! exps i (fxmodulo (fx+ active-count i) ne))
                    (lp (fx+ i 1))))
                (moe-lookahead-prefetch-async (:- peer Peer) next exps)
                #t)))
          #f)))))

(def (shutdown-live-moe-strata-cache!) => :symbol
  (shutdown-default-moe-strata! #f)
  'stopped)

;; Pin predicted active top-K experts and return the exact caller-owned receipt
;; vector (passed directly back to `moe-strata-live-end-wave!`).
;; RT-92 / RT-98 / RT-101:
;;   - Snapshot `*moe-live-top-k*`, `*moe-live-peer*`, `*moe-live-mp-pool*`, and
;;     `*moe-live-hybrid-rtr*` under `*moe-live-mu*` and RELEASE before calling
;;     any sub-module (flat depth-1 lock discipline).
;;   - Route wave experts through `HybridComputeOffloadRouter` with phase/batch
;;     awareness (`prefill-batch-gpu-guard` + bounded CPU-NEON lane leases bound
;;     exact-once to `receipt` in `*moe-live-wave-leases*`).
;;   - Trigger speculative decode lookahead prefetch in `MixedPrecisionExpertPool`.
(def (moe-strata-live-begin-wave! (tbl : moe-strata-table) (seed : :fixnum)
                                  (batch-tokens : :fixnum := 1)
                                  (phase : :symbol := 'decode))
  (let* ((ne (moe-strata-table-n-experts tbl))
         (nl (moe-strata-table-n-layers tbl)))
    (if (or (moe-strata-closed? tbl) (fx<= ne 0) (fx<= nl 0))
      (vector)
      (let-values (((live-tk peer mp hr)
                    (with-owned-mutex-wait *moe-live-mu*
                      (values *moe-live-top-k* *moe-live-peer*
                              *moe-live-mp-pool* *moe-live-hybrid-rtr*))))
        (let-values (((adm? madm? plvl) (fabric-residency-live-state)))
          (let* ((live-p     (fabric-residency-moe-effective-pressure phase adm? madm? plvl))
                 (prefetch?  (fabric-residency-moe-prefetch-admissible? adm? madm? plvl))
                 (tk-raw     (fxmax 1 (fxmin ne (if (fx> live-tk 0) live-tk 1))))
                 (tk         (if prefetch?
                               (fxmax 1 (fabric-residency-moe-lookahead-width tk-raw adm? madm? plvl))
                               1))
                 (bt         (fxmax 1 batch-tokens))
                 (ev         (make-vector tk 0)))
            (let lp ((i 0))
              (when (fx< i tk)
                (vector-set! ev i (fxmodulo (fx+ (fxabs seed) i) ne))
                (lp (fx+ i 1))))
            (when mp
              (with-catch void (lambda () (.call mp .set-phase! phase))))
            (let ((receipt (moe-strata-pin-lookahead-receipt! tbl 0 ev))
                  (acquired 0))
              ;; Live hybrid CPU-NEON vs GPU routing for wave experts (`RT-98`, `RT-176`):
              ;; feed real live residency pressure `live-p` instead of hardcoded `decode = 0`!
              (when hr
                (let ((rn (vector-length receipt)))
                  (let rlp ((i 0))
                    (when (fx< i rn)
                      (let* ((eid (:- (vector-ref receipt i) :fixnum))
                             (dec (with-catch (lambda (_e) #f)
                                    (lambda ()
                                      (hybrid-router-decide-expert
                                        hr 0 eid bt
                                        resident-tier: 'cold-nvme
                                        router-weight-bps: 5000
                                        reuse-hits: 1
                                        pressure: live-p)))))
                        (when (and dec (eq? (.@ dec route) 'cpu-neon-in-place))
                          (when (with-catch (lambda (_e) #f)
                                  (lambda () (hybrid-router-acquire-cpu-lane! hr)))
                            (set! acquired (fx+ acquired 1))
                            (atomic-fxbox-fetch-add! *moe-live-cpu-offloads* 1 (memory-order relaxed)))))
                      (rlp (fx+ i 1))))))
              ;; Bind acquired CPU lanes exact-once to `receipt`; rollback if closed concurrently.
              (when (and hr (fx> acquired 0))
                (let ((stored?
                       (with-owned-mutex-wait *moe-live-mu*
                         (if (moe-strata-closed? tbl)
                           #f
                           (begin
                             (hash-put! *moe-live-wave-leases* receipt (cons hr acquired))
                             #t)))))
                  (unless stored?
                    (let dlp ((i 0))
                      (when (fx< i acquired)
                        (with-catch void (lambda () (hybrid-router-release-cpu-lane! hr)))
                        (dlp (fx+ i 1)))))))
              ;; RT-176: Speculative decode lookahead & async prefetch gated by live residency!
              (if prefetch?
                (begin
                  (when (and mp (eq? phase 'decode) (fx> nl 1) (fx> (vector-length receipt) 0))
                    (with-catch void
                      (lambda ()
                        (.call mp .speculative-prefetch! 0 (:- (vector-ref receipt 0) :fixnum)))))
                  (when (and peer (fx> nl 1) (not (moe-strata-closed? tbl)))
                    (moe-lookahead-prefetch-notify! (:- peer Peer) (fxmodulo (fx+ (fxabs seed) 1) nl) ev)))
                (begin
                  (atomic-fxbox-fetch-add! *moe-live-prefetch-suppressions* 1 (memory-order relaxed))
                  (fabric-residency-governor-record-moe-prefetch-suppression!)))
              receipt)))))))

;; RT-98: Exact-once CPU-NEON lane release on BOTH normal completion AND abort unwind,
;; plus live cross-layer co-activation recording into `MixedPrecisionExpertPool`.
(def (moe-strata-live-end-wave! (tbl : moe-strata-table) (receipt : :vector) (aborted? : :boolean := #f)) => :void
  (let-values (((lease mp)
                (with-owned-mutex-wait *moe-live-mu*
                  (let ((ls (hash-get *moe-live-wave-leases* receipt)))
                    (when ls (hash-remove! *moe-live-wave-leases* receipt))
                    (values ls *moe-live-mp-pool*)))))
    ;; Unconditionally release leased CPU-NEON lanes strictly outside `*moe-live-mu*`!
    (when (pair? lease)
      (let ((hr (car lease))
            (n  (cdr lease)))
        (let lp ((i 0))
          (when (and hr (fx< i n))
            (with-catch void (lambda () (hybrid-router-release-cpu-lane! hr)))
            (lp (fx+ i 1))))))
    (if aborted?
      (atomic-fxbox-fetch-add! *moe-live-unwinds* 1 (memory-order relaxed))
      (begin
        (moe-strata-record-wave! tbl 0 receipt)
        ;; Record live cross-layer co-activation edges into `MixedPrecisionExpertPool`.
        (when (and mp (fx> (moe-strata-table-n-layers tbl) 1) (fx> (vector-length receipt) 0))
          (let ((rn (vector-length receipt))
                (ne (fxmax 1 (moe-strata-table-n-experts tbl))))
            (let clp ((i 0))
              (when (fx< i rn)
                (let* ((src (:- (vector-ref receipt i) :fixnum))
                       (dst (fxmodulo (fx+ src 1) ne)))
                  (with-catch void (lambda () (.call mp .record-coactivation! 0 src dst)))
                  (atomic-fxbox-fetch-add! *moe-live-coact-edges* 1 (memory-order relaxed)))
                (clp (fx+ i 1))))))
        (atomic-fxbox-fetch-add! *moe-live-waves* 1 (memory-order relaxed))))
    (moe-strata-unpin-receipt! tbl 0 receipt))
  (void))

(def (moe-strata-live-reclaim-idle! (tbl : moe-strata-table) (_model #f) (reg #f)) => :fixnum
  (moe-strata-reclaim-unpinned! tbl reg))

(def (moe-strata-live-lazy-handle)
  (with-owned-mutex-wait *moe-live-mu* *moe-live-lazy-handle*))

;; Stage-3 MemoryFloorGovernor actuator (`RT-92`, `RT-96`):
;;   Stage A (Preserve Hit Rate!): If `MixedPrecisionExpertPool` is wired, FIRST run
;;     in-place `q4-hot`/`q2-eora` -> `q2-warm` demotion via `.shrink-budget-for-arbitrage!`
;;     (reclaiming 44.4% bytes while keeping experts resident!).
;;   Stage B (Cold Eviction Fallback): ONLY for remaining shortfall, run C4-precedence
;;     weak-expert eviction + overclock lane shedding + lazy-handle QSBR drain.
;; Returns reclaimed MiB.
(def (moe-strata-live-shed-and-evict! (take-mib : :fixnum)) => :fixnum
  (if (fx<= take-mib 0)
    0
    (let-values (((tbl lh mp hr)
                  (with-owned-mutex-wait *moe-live-mu*
                    (values *moe-live-table* *moe-live-lazy-handle*
                            *moe-live-mp-pool* *moe-live-hybrid-rtr*))))
      (let ((target-bytes (* take-mib 1048576))
            (reclaimed-bytes 0))
        ;; Stage A1: In-place mixed-precision Q4 -> Q2 demotion FIRST (lock-free of `*moe-live-mu*`!)
        (when (and mp (< reclaimed-bytes target-bytes))
          (let ((freed (with-catch (lambda (_e) 0)
                         (lambda () (.call mp .shrink-budget-for-arbitrage!
                                           (- target-bytes reclaimed-bytes))))))
            (when (and (integer? freed) (> freed 0))
              (set! reclaimed-bytes (+ reclaimed-bytes freed)))))
        ;; Stage A2: In-place `.kbp` Plane-1 demotion (keeping Plane-0 resident!) BEFORE cold eviction!
        (when (and hr (< reclaimed-bytes target-bytes))
          (let ((freed (with-catch (lambda (_e) 0)
                         (lambda () (hybrid-router-shed-plane1-bytes!
                                      hr (- target-bytes reclaimed-bytes))))))
            (when (and (integer? freed) (> freed 0))
              (atomic-fxbox-fetch-add! *moe-live-p1-sheds* 1 (memory-order relaxed))
              (set! reclaimed-bytes (+ reclaimed-bytes freed)))))
        ;; Stage B: Cold C4-precedence eviction ONLY for any remaining shortfall
        (when (and (< reclaimed-bytes target-bytes)
                   (moe-strata-table? tbl)
                   (not (moe-strata-closed? (:- tbl moe-strata-table))))
          (let* ((t   (:- tbl moe-strata-table))
                 (rem (- target-bytes reclaimed-bytes))
                 (eb  (fxmax 4096 (moe-strata-table-expert-bytes t)))
                 (tgt (fxmax 1 (:- (quotient (+ rem eb -1) eb) :fixnum)))
                 (n   (moe-strata-reclaim-c4-precedence! t tgt #f)))
            (set! reclaimed-bytes (+ reclaimed-bytes (* n eb)))))
        (when (and (< reclaimed-bytes target-bytes) (c4-lazy-handle? lh))
          (let* ((h    (:- lh c4-lazy-handle))
                 (rem  (- target-bytes reclaimed-bytes))
                 (shed (c4-lazy-handle-shed-overclock! h rem)))
            (set! reclaimed-bytes (+ reclaimed-bytes shed))
            (let ((ep (+ (c4-lazy-handle-advance-epoch! h) 1)))
              (let lp ((k 0))
                (when (and (fx< k 16) (< reclaimed-bytes target-bytes))
                  (let ((vid (c4-lazy-handle-begin-drain! h #t)))
                    (when (and vid (c4-lazy-handle-complete-drain! h vid ep ep +lazy-no-parked-epoch+ #f))
                      (let ((sb (if (symbol? vid) (c4-lazy-handle-expert-slab-bytes h vid) 4096)))
                        (set! reclaimed-bytes (+ reclaimed-bytes (max 4096 sb))))
                      (lp (fx+ k 1)))))))))
        (:- (min take-mib (quotient reclaimed-bytes 1048576)) :fixnum)))))

(def (moe-strata-live-telemetry (_model #f))
  (let-values (((tbl lh mp arb hr)
                (with-owned-mutex-wait *moe-live-mu*
                  (values *moe-live-table* *moe-live-lazy-handle*
                          *moe-live-mp-pool* *moe-live-arbitrator* *moe-live-hybrid-rtr*))))
    (let ((base (if tbl
                  (moe-strata-stats (:- tbl moe-strata-table))
                  (hash ("hot_count" 0) ("warm_count" 0) ("pinned_hot" 0)
                        ("lookahead_hits" 0) ("reactive_cold_stalls" 0)
                        ("coalesced_waves" 0)))))
      (hash-put! base "hot_path_wired" #t)
      (hash-put! base "live_wired" (and tbl #t))
      (hash-put! base "attached" (and tbl #t))
      (hash-put! base "c4_lazy_attached" (c4-lazy-handle? lh))
      (hash-put! base "mixed_precision_attached" (and mp #t))
      (hash-put! base "cross_plane_arbitrator_attached" (and arb #t))
      (hash-put! base "hybrid_router_attached" (and hr #t))
      (when (c4-lazy-handle? lh)
        (hash-put! base "c4_lazy_telemetry" (c4-lazy-handle-telemetry lh)))
      (when mp
        (hash-put! base "mixed_precision_telemetry"
                   (with-catch (lambda (_e) #f) (lambda () (.call mp .snapshot)))))
      (when arb
        (hash-put! base "arbitrator_telemetry"
                   (with-catch (lambda (_e) #f) (lambda () (.call arb .snapshot)))))
      (when hr
        (hash-put! base "hybrid_router_telemetry"
                   (with-catch (lambda (_e) #f) (lambda () (hybrid-router-telemetry hr)))))
      (hash-put! base "c11_attached" #f)
      (hash-put! base "scheduler_waves" (atomic-fxbox-ref *moe-live-waves* (memory-order acquire)))
      (hash-put! base "aborted_unwinds" (atomic-fxbox-ref *moe-live-unwinds* (memory-order acquire)))
      (hash-put! base "cpu_offload_leases_total" (atomic-fxbox-ref *moe-live-cpu-offloads* (memory-order acquire)))
      (hash-put! base "coactivation_edges_total" (atomic-fxbox-ref *moe-live-coact-edges* (memory-order acquire)))
      (hash-put! base "bitplane_p1_sheds_total" (atomic-fxbox-ref *moe-live-p1-sheds* (memory-order acquire)))
      (hash-put! base "prefetch_suppressions_total" (moe-strata-live-prefetch-suppressions))
      (hash-put! base "active_wave_leases"
                 (with-owned-mutex-wait *moe-live-mu* (hash-length *moe-live-wave-leases*)))
      base)))

(def (live-moe-strata-telemetry)
  (moe-strata-live-telemetry #f))
