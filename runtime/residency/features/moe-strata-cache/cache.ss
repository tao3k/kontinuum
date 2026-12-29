;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
;;; Feature:   ServerEmmuKvProjection
;;;
;;; Thin serving-plane adapter over authoritative
;;; `:tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine`
;;; (`(emmu-kv +strata-residency)`).
;;;
;;; Owns ONLY the supervised `:std/actor` lookahead prefetcher and zero-mutex
;;; atomic server singleton lifecycle wiring; delegates 100% of packed atomic
;;; strata state, caller-owned pin receipts, monotonic epochs, Tri-Domain QSBR,
;;; `lazy-overclock-ctx` coupling, route coalescing, speculative traffic gating,
;;; and exact-once close fences to `runtime/emmu-kv/moe-strata-engine`.

(import "./types.ss"
        :gerbil/runtime/thread
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/actor
        (only-in :clan/poo/object .o .call .@ .has? object?)
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/kv-tiering-projection/types
                 register-server-emmu-kv-strata-driver!)
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/mixed-precision-expert-pool
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        :tao3k/kontinuum/std/lease/hybrid-compute-offload-router
        :tao3k/kontinuum/runtime/emmu-kv/fabric-residency-governor
        :tao3k/kontinuum/std/lease/memory-floor-governor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
        (interface-out MoeStrataCacheIface)
        make-moe-strata-cache-iface +strata-cold+ +strata-warm+ +strata-hot+
        +strata-max-pins+ +strata-epoch-mask+
        strata-pack-word strata-word-tier strata-word-pins strata-word-epoch
        moe-strata-dual-epoch-reclaim-ok?
        moe-strata-tri-domain-reclaim-ok?
        moe-strata-attach-continuation-registry!
        moe-strata-attached-continuation-registry
        moe-strata-attach-actor-min-epoch-probe!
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
        install-moe-strata-cache!
        moe-strata-wave-step!
        shutdown-moe-strata-cache!
        ensure-default-moe-strata!
        shutdown-default-moe-strata!
        moe-strata-begin-wave!
        moe-strata-end-wave!
        moe-strata-reclaim-idle!
        moe-strata-shed-and-evict!
        moe-strata-attach-low-memory-stack!
        moe-strata-lazy-handle
        moe-strata-prefetch-suppressions
        moe-strata-telemetry
        moe-strata-lane-release-fault-count
        reset-moe-strata-lane-release-fault-count!)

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
                     (with-catch
                       (lambda (e)
                         (display (string-append "[moe-strata] lookahead prefetch fault: "
                                                 (error-message e) "\n")
                                  (host-console-error-port)))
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
  (with-catch (lambda (_) (atomic-fxbox-fetch-add! *moe-strata-lane-release-faults* 1 (memory-order relaxed)) 'stopped)
    (lambda () (actor-call peer 'stop proto:/kontinuum-moe-lookahead timeout: 5.0))))

;;; ── Zero-Mutex Atomic Snapshot Lifecycle Wiring ────────────────────────

(defstruct %moe-strata-snap
  ((table       : :t)
   (peer        : :t)
   (lazy-handle : :t)
   (mp-pool     : :t)
   (arbitrator  : :t)
   (hybrid-rtr  : :t)
   (top-k       : :fixnum)
   (n-experts   : :fixnum)
   (n-layers    : :fixnum))
  final: #t)

(def (%empty-moe-strata-snap) => %moe-strata-snap
  (make-%moe-strata-snap #f #f #f #f #f #f 0 0 0))

(def *moe-strata-snap-box*              (make-atomic-box (%empty-moe-strata-snap)))
(def *moe-strata-waves*                 (make-atomic-fxbox 0))
(def *moe-strata-unwinds*               (make-atomic-fxbox 0))
;; Lock-free CAS immutable `eq?` alist of `(receipt . (hr . count))` (0 mutexes).
(def *moe-strata-leases-box*            (make-atomic-box '()))
(def *moe-strata-cpu-offloads*          (make-atomic-fxbox 0))
(def *moe-strata-coact-edges*           (make-atomic-fxbox 0))
(def *moe-strata-p1-sheds*              (make-atomic-fxbox 0))
(def *moe-strata-prefetch-suppressions* (make-atomic-fxbox 0))
(def *moe-strata-lane-release-faults*   (make-atomic-fxbox 0))
(def (moe-strata-lane-release-fault-count) => :fixnum
  (atomic-fxbox-ref *moe-strata-lane-release-faults* (memory-order acquire)))
(def (reset-moe-strata-lane-release-fault-count!) => :void
  (atomic-fxbox-set! *moe-strata-lane-release-faults* 0 (memory-order release)) (void))
(def (%moe-release-cpu-lane! hr) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! *moe-strata-lane-release-faults* 1 (memory-order relaxed))
      (void))
    (lambda () (hybrid-router-release-cpu-lane! hr) (void))))

(def (%moe-snap-ref) => %moe-strata-snap
  (:- (atomic-box-ref *moe-strata-snap-box* (memory-order acquire)) %moe-strata-snap))

(def (%moe-leases-put-cas! receipt val) => :void
  (let cas ()
    (let* ((cur (:- (atomic-box-ref *moe-strata-leases-box* (memory-order acquire)) :list))
           (nxt (cons (cons receipt val) cur)))
      (unless (eq? (atomic-box-compare-and-swap! *moe-strata-leases-box* cur nxt (memory-order acquire-release)) cur)
        (cas))))
  (void))

(def (%moe-leases-take-cas! receipt)
  (let cas ()
    (let ((cur (:- (atomic-box-ref *moe-strata-leases-box* (memory-order acquire)) :list)))
      (let lp ((xs cur) (acc '()) (found #f))
        (cond
         ((null? xs)
          (if (not found)
            #f
            (if (eq? (atomic-box-compare-and-swap! *moe-strata-leases-box* cur (reverse acc) (memory-order acquire-release)) cur)
              found
              (cas))))
         ((and (not found) (eq? (caar xs) receipt))
          (lp (cdr xs) acc (cdar xs)))
         (else
          (lp (cdr xs) (cons (car xs) acc) found)))))))

(def (moe-strata-prefetch-suppressions) => :fixnum
  (atomic-fxbox-ref *moe-strata-prefetch-suppressions* (memory-order acquire)))

(def (moe-strata-attach-low-memory-stack! (mp-pool #f) (arbitrator #f) (hybrid-router #f)) => :void
  (let cas ()
    (let* ((cur (%moe-snap-ref))
           (nxt (make-%moe-strata-snap
                  (%moe-strata-snap-table cur)
                  (%moe-strata-snap-peer cur)
                  (%moe-strata-snap-lazy-handle cur)
                  mp-pool arbitrator hybrid-router
                  (%moe-strata-snap-top-k cur)
                  (%moe-strata-snap-n-experts cur)
                  (%moe-strata-snap-n-layers cur))))
      (unless (eq? (atomic-box-compare-and-swap! *moe-strata-snap-box* cur nxt (memory-order acquire-release)) cur)
        (cas))))
  (void))

(def (ensure-default-moe-strata! model (budget-mb : :fixnum := 0) (floor-gov #f) (lazy-handle #f))
  (let ((ne (if model (c-kont-model-n-routed-experts model) 0)))
    (if (fx<= ne 0)
      #f
      (let cas ()
        (let* ((cur-s (%moe-snap-ref))
               (cur   (%moe-strata-snap-table cur-s)))
          (if (and cur (not (moe-strata-closed? (:- cur moe-strata-table))))
            (begin
              (when (and (c4-lazy-handle? lazy-handle) (not (%moe-strata-snap-lazy-handle cur-s)))
                (moe-strata-bind-overclock-ctx! (:- cur moe-strata-table) (c4-lazy-handle-ctx lazy-handle))
                (let ((nxt (make-%moe-strata-snap
                             cur (%moe-strata-snap-peer cur-s) lazy-handle
                             (%moe-strata-snap-mp-pool cur-s) (%moe-strata-snap-arbitrator cur-s)
                             (%moe-strata-snap-hybrid-rtr cur-s) (%moe-strata-snap-top-k cur-s)
                             (%moe-strata-snap-n-experts cur-s) (%moe-strata-snap-n-layers cur-s))))
                  (atomic-box-compare-and-swap! *moe-strata-snap-box* cur-s nxt (memory-order acquire-release))))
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
                   (hot-slots  (fxmax min-hot (fxmin (fxmax min-hot (fxquotient total-slots 4))
                                                     (fxmax min-hot (:- (min total-slots budget-hot) :fixnum)))))
                   (warm-slots (fxmax hot-slots (fxmin total-slots (fx* hot-slots 2))))
                   (tbl  (create-moe-strata-table nl ne eb (fx* hot-slots eb) (fx* warm-slots eb)))
                   (peer (spawn-moe-lookahead-actor! tbl)))
              (when (c4-lazy-handle? lazy-handle)
                (moe-strata-bind-overclock-ctx! tbl (c4-lazy-handle-ctx lazy-handle)))
              (let ((nxt (make-%moe-strata-snap
                           tbl peer (and (c4-lazy-handle? lazy-handle) lazy-handle)
                           (%moe-strata-snap-mp-pool cur-s) (%moe-strata-snap-arbitrator cur-s)
                           (%moe-strata-snap-hybrid-rtr cur-s) tk ne nl)))
                (if (eq? (atomic-box-compare-and-swap! *moe-strata-snap-box* cur-s nxt (memory-order acquire-release)) cur-s)
                  tbl
                  (begin
                    ;; CAS lost: deterministically clean up losing candidate and retry!
                    (moe-strata-close! tbl)
                    (stop-moe-lookahead-actor! peer)
                    (moe-strata-reclaim-unpinned! tbl)
                    (cas)))))))))))

(def (shutdown-default-moe-strata! (model #f)) => :void
  (let* ((old-s  (:- (atomic-box-swap! *moe-strata-snap-box* (%empty-moe-strata-snap) (memory-order acquire-release)) %moe-strata-snap))
         (tbl    (%moe-strata-snap-table old-s))
         (peer   (%moe-strata-snap-peer old-s))
         (leases (map cdr (:- (atomic-box-swap! *moe-strata-leases-box* '() (memory-order acquire-release)) :list))))
    (for-each
      (lambda (lease)
        (when (pair? lease)
          (let ((hr (car lease))
                (n  (cdr lease)))
            (let lp ((i 0))
              (when (and hr (fx< i n))
                (%moe-release-cpu-lane! hr)
                (lp (fx+ i 1)))))))
      leases)
    (when tbl
      (moe-strata-close! (:- tbl moe-strata-table)))
    (when peer
      (stop-moe-lookahead-actor! (:- peer Peer)))
    (when tbl
      (moe-strata-reclaim-unpinned! (:- tbl moe-strata-table))))
  (void))

(def (install-moe-strata-cache! (n-layers : :fixnum) (n-routed-experts : :fixnum)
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
      (let cas ()
        (let* ((cur (%moe-snap-ref))
               (nxt (make-%moe-strata-snap
                      tbl peer (%moe-strata-snap-lazy-handle cur)
                      (%moe-strata-snap-mp-pool cur) (%moe-strata-snap-arbitrator cur)
                      (%moe-strata-snap-hybrid-rtr cur) k n-routed-experts n-layers)))
          (unless (eq? (atomic-box-compare-and-swap! *moe-strata-snap-box* cur nxt (memory-order acquire-release)) cur)
            (cas))))
      tbl)
    #f))

(def (moe-strata-wave-step! (layer : :fixnum) (active-count : :fixnum)) => :boolean
  (let-values (((adm? madm? plvl) (fabric-residency-state)))
    (if (not (fabric-residency-moe-prefetch-admissible? adm? madm? plvl))
      (begin
        (atomic-fxbox-fetch-add! *moe-strata-prefetch-suppressions* 1 (memory-order relaxed))
        (fabric-residency-governor-record-moe-prefetch-suppression!)
        #f)
      (let* ((sn   (%moe-snap-ref))
             (tbl  (%moe-strata-snap-table sn))
             (peer (%moe-strata-snap-peer sn))
             (tk   (%moe-strata-snap-top-k sn)))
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

(def (shutdown-moe-strata-cache!) => :symbol
  (shutdown-default-moe-strata! #f)
  'stopped)

;; Pin predicted active top-K experts and return the exact caller-owned receipt
;; vector (passed directly back to `moe-strata-end-wave!`).
;; Lock-free snapshot read via `%moe-snap-ref`; CPU-NEON lane leases bound
;; exact-once to `receipt` in `*moe-strata-leases-box*` via CAS + 2-phase close re-check.
(def (moe-strata-begin-wave! (tbl : moe-strata-table) (seed : :fixnum)
                             (batch-tokens : :fixnum := 1)
                             (phase : :symbol := 'decode))
  (let* ((ne (moe-strata-table-n-experts tbl))
         (nl (moe-strata-table-n-layers tbl)))
    (if (or (moe-strata-closed? tbl) (fx<= ne 0) (fx<= nl 0))
      (vector)
      (let* ((sn      (%moe-snap-ref))
             (cur-tk  (%moe-strata-snap-top-k sn))
             (peer    (%moe-strata-snap-peer sn))
             (mp      (%moe-strata-snap-mp-pool sn))
             (hr      (%moe-strata-snap-hybrid-rtr sn)))
        (let-values (((adm? madm? plvl) (fabric-residency-state)))
          (let* ((eff-p      (fabric-residency-moe-effective-pressure phase adm? madm? plvl))
                 (prefetch?  (fabric-residency-moe-prefetch-admissible? adm? madm? plvl))
                 (tk-raw     (fxmax 1 (fxmin ne (if (fx> cur-tk 0) cur-tk 1))))
                 (tk         (if prefetch?
                               (fxmax 1 (fabric-residency-moe-lookahead-width tk-raw adm? madm? plvl))
                               1))
                 (bt         (fxmax 1 batch-tokens))
                 (ev         (make-vector tk 0)))
            (let lp ((i 0))
              (when (fx< i tk)
                (vector-set! ev i (fxmodulo (fx+ (fxabs seed) i) ne))
                (lp (fx+ i 1))))
            (when (and (object? mp) (.has? mp .set-phase!))
              (.call mp .set-phase! phase))
            (let ((receipt (moe-strata-pin-lookahead-receipt! tbl 0 ev))
                  (acquired 0))
              (when (object? hr)
                (let ((rn (vector-length receipt)))
                  (let rlp ((i 0))
                    (when (fx< i rn)
                      (let* ((eid (:- (vector-ref receipt i) :fixnum))
                             (dec (hybrid-router-decide-expert
                                    hr 0 eid bt
                                    resident-tier: 'cold-nvme
                                    router-weight-bps: 5000
                                    reuse-hits: 1
                                    pressure: eff-p)))
                        (when (and dec (eq? (.@ dec route) 'cpu-neon-in-place))
                          (when (hybrid-router-acquire-cpu-lane! hr)
                            (set! acquired (fx+ acquired 1))
                            (atomic-fxbox-fetch-add! *moe-strata-cpu-offloads* 1 (memory-order relaxed)))))
                      (rlp (fx+ i 1))))))
              ;; Bind acquired CPU lanes exact-once via CAS; rollback if closed concurrently.
              (when (and hr (fx> acquired 0))
                (if (moe-strata-closed? tbl)
                  (let dlp ((i 0))
                    (when (fx< i acquired)
                      (%moe-release-cpu-lane! hr)
                      (dlp (fx+ i 1))))
                  (begin
                    (%moe-leases-put-cas! receipt (cons hr acquired))
                    ;; 2-phase re-check against concurrent shutdown: claim back & release if closed!
                    (when (moe-strata-closed? tbl)
                      (let ((reclaimed (%moe-leases-take-cas! receipt)))
                        (when (pair? reclaimed)
                          (let dlp ((i 0))
                            (when (fx< i (cdr reclaimed))
                              (%moe-release-cpu-lane! (car reclaimed))
                              (dlp (fx+ i 1))))))))))
              (if prefetch?
                (begin
                  (when (and (object? mp) (.has? mp .speculative-prefetch!) (eq? phase 'decode) (fx> nl 1) (fx> (vector-length receipt) 0))
                    (.call mp .speculative-prefetch! 0 (:- (vector-ref receipt 0) :fixnum)))
                  (when (and peer (fx> nl 1) (not (moe-strata-closed? tbl)))
                    (moe-lookahead-prefetch-notify! (:- peer Peer) (fxmodulo (fx+ (fxabs seed) 1) nl) ev)))
                (begin
                  (atomic-fxbox-fetch-add! *moe-strata-prefetch-suppressions* 1 (memory-order relaxed))
                  (fabric-residency-governor-record-moe-prefetch-suppression!)))
              receipt)))))))

;; Exact-once CPU-NEON lane release on BOTH normal completion AND abort unwind,
;; plus cross-layer co-activation recording into `MixedPrecisionExpertPool`.
(def (moe-strata-end-wave! (tbl : moe-strata-table) (receipt : :vector) (aborted? : :boolean := #f)) => :void
  (let ((lease (%moe-leases-take-cas! receipt))
        (mp    (%moe-strata-snap-mp-pool (%moe-snap-ref))))
    (when (pair? lease)
      (let ((hr (car lease))
            (n  (cdr lease)))
        (let lp ((i 0))
          (when (and hr (fx< i n))
            (%moe-release-cpu-lane! hr)
            (lp (fx+ i 1))))))
    (if aborted?
      (atomic-fxbox-fetch-add! *moe-strata-unwinds* 1 (memory-order relaxed))
      (begin
        (moe-strata-record-wave! tbl 0 receipt)
        (when (and mp (fx> (moe-strata-table-n-layers tbl) 1) (fx> (vector-length receipt) 0))
          (let ((rn (vector-length receipt))
                (ne (fxmax 1 (moe-strata-table-n-experts tbl))))
            (let clp ((i 0))
              (when (fx< i rn)
                (let* ((src (:- (vector-ref receipt i) :fixnum))
                       (dst (fxmodulo (fx+ src 1) ne)))
                  (when (and (object? mp) (.has? mp .record-coactivation!))
                    (.call mp .record-coactivation! 0 src dst))
                  (atomic-fxbox-fetch-add! *moe-strata-coact-edges* 1 (memory-order relaxed)))
                (clp (fx+ i 1))))))
        (atomic-fxbox-fetch-add! *moe-strata-waves* 1 (memory-order relaxed))))
    (moe-strata-unpin-receipt! tbl 0 receipt))
  (void))

(def (moe-strata-reclaim-idle! (tbl : moe-strata-table) (_model #f) (reg #f)) => :fixnum
  (moe-strata-reclaim-unpinned! tbl reg))

(def (moe-strata-lazy-handle)
  (%moe-strata-snap-lazy-handle (%moe-snap-ref)))

(def (moe-strata-shed-and-evict! (take-mib : :fixnum)) => :fixnum
  (if (fx<= take-mib 0)
    0
    (let* ((sn  (%moe-snap-ref))
           (tbl (%moe-strata-snap-table sn))
           (lh  (%moe-strata-snap-lazy-handle sn))
           (mp  (%moe-strata-snap-mp-pool sn))
           (hr  (%moe-strata-snap-hybrid-rtr sn)))
      (let ((target-bytes (* take-mib 1048576))
            (reclaimed-bytes 0))
        ;; In-place mixed-precision Q4 -> Q2 demotion first.
        (when (and (object? mp) (.has? mp .shrink-budget-for-arbitrage!) (< reclaimed-bytes target-bytes))
          (let ((freed (.call mp .shrink-budget-for-arbitrage!
                              (- target-bytes reclaimed-bytes))))
            (when (and (integer? freed) (> freed 0))
              (set! reclaimed-bytes (+ reclaimed-bytes freed)))))
        ;; In-place `.kbp` Plane-1 demotion (keeping Plane-0 resident) before cold eviction.
        (when (and (object? hr) (< reclaimed-bytes target-bytes))
          (let ((freed (hybrid-router-shed-plane1-bytes!
                         hr (- target-bytes reclaimed-bytes))))
            (when (and (integer? freed) (> freed 0))
              (atomic-fxbox-fetch-add! *moe-strata-p1-sheds* 1 (memory-order relaxed))
              (set! reclaimed-bytes (+ reclaimed-bytes freed)))))
        ;; Cold C4-precedence eviction for any remaining shortfall.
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

(def (moe-strata-telemetry (_model #f))
  (let* ((sn  (%moe-snap-ref))
         (tbl (%moe-strata-snap-table sn))
         (lh  (%moe-strata-snap-lazy-handle sn))
         (mp  (%moe-strata-snap-mp-pool sn))
         (arb (%moe-strata-snap-arbitrator sn))
         (hr  (%moe-strata-snap-hybrid-rtr sn)))
    (let ((base (if tbl
                  (moe-strata-stats (:- tbl moe-strata-table))
                  (hash ("hot_count" 0) ("warm_count" 0) ("pinned_hot" 0)
                        ("lookahead_hits" 0) ("reactive_cold_stalls" 0)
                        ("coalesced_waves" 0)))))
      (hash-put! base "hot_path_wired" #t)
      (hash-put! base "wired" (and tbl #t))
      (hash-put! base "attached" (and tbl #t))
      (hash-put! base "c4_lazy_attached" (c4-lazy-handle? lh))
      (hash-put! base "mixed_precision_attached" (and mp #t))
      (hash-put! base "cross_plane_arbitrator_attached" (and arb #t))
      (hash-put! base "hybrid_router_attached" (and hr #t))
      (when (c4-lazy-handle? lh)
        (hash-put! base "c4_lazy_telemetry" (c4-lazy-handle-telemetry lh)))
      (when (and (object? mp) (.has? mp .snapshot))
        (hash-put! base "mixed_precision_telemetry" (.call mp .snapshot)))
      (when (and (object? arb) (.has? arb .snapshot))
        (hash-put! base "arbitrator_telemetry" (.call arb .snapshot)))
      (when (object? hr)
        (hash-put! base "hybrid_router_telemetry" (hybrid-router-telemetry hr)))
      (hash-put! base "c11_attached" #f)
      (hash-put! base "scheduler_waves" (atomic-fxbox-ref *moe-strata-waves* (memory-order acquire)))
      (hash-put! base "aborted_unwinds" (atomic-fxbox-ref *moe-strata-unwinds* (memory-order acquire)))
      (hash-put! base "cpu_offload_leases_total" (atomic-fxbox-ref *moe-strata-cpu-offloads* (memory-order acquire)))
      (hash-put! base "coactivation_edges_total" (atomic-fxbox-ref *moe-strata-coact-edges* (memory-order acquire)))
      (hash-put! base "bitplane_p1_sheds_total" (atomic-fxbox-ref *moe-strata-p1-sheds* (memory-order acquire)))
      (hash-put! base "prefetch_suppressions_total" (moe-strata-prefetch-suppressions))
      (hash-put! base "lane_release_faults" (moe-strata-lane-release-fault-count))
      (hash-put! base "active_wave_leases"
                 (length (:- (atomic-box-ref *moe-strata-leases-box* (memory-order acquire)) :list)))
      base)))

(defstruct %moe-strata-cache-adapter () final: #t)

(defmethod {pack-word %moe-strata-cache-adapter}
  (lambda (_self tier pins epoch) (strata-pack-word tier pins epoch)))
(defmethod {word-tier %moe-strata-cache-adapter}
  (lambda (_self w) (strata-word-tier w)))
(defmethod {word-pins %moe-strata-cache-adapter}
  (lambda (_self w) (strata-word-pins w)))
(defmethod {word-epoch %moe-strata-cache-adapter}
  (lambda (_self w) (strata-word-epoch w)))
(defmethod {current-epoch %moe-strata-cache-adapter}
  (lambda (_self tbl) (moe-strata-current-epoch tbl)))
(defmethod {prefetch-suppressions %moe-strata-cache-adapter}
  (lambda (_self) (moe-strata-prefetch-suppressions)))
(defmethod {install-cache! %moe-strata-cache-adapter}
  (lambda (_self n-layers n-routed-experts n-experts-per-tok expert-bytes)
    (install-moe-strata-cache! n-layers n-routed-experts n-experts-per-tok expert-bytes)))
(defmethod {wave-step! %moe-strata-cache-adapter}
  (lambda (_self layer active-count) (moe-strata-wave-step! layer active-count)))
(defmethod {shutdown-cache! %moe-strata-cache-adapter}
  (lambda (_self) (shutdown-moe-strata-cache!)))
(defmethod {begin-wave! %moe-strata-cache-adapter}
  (lambda (_self tbl seed batch-tokens phase)
    (moe-strata-begin-wave! tbl seed batch-tokens phase)))
(defmethod {end-wave! %moe-strata-cache-adapter}
  (lambda (_self tbl receipt aborted?)
    (moe-strata-end-wave! tbl receipt aborted?)))
(defmethod {reclaim-idle! %moe-strata-cache-adapter}
  (lambda (_self tbl model reg) (moe-strata-reclaim-idle! tbl model reg)))
(defmethod {telemetry %moe-strata-cache-adapter}
  (lambda (_self model) (moe-strata-telemetry model)))

(def (make-moe-strata-cache-iface)
  (MoeStrataCacheIface (make-%moe-strata-cache-adapter)))

(register-server-emmu-kv-strata-driver!
  (.o install!:        install-moe-strata-cache!
      shutdown!:       shutdown-moe-strata-cache!
      ensure-default!: ensure-default-moe-strata!
      begin-wave!:     moe-strata-begin-wave!
      end-wave!:       moe-strata-end-wave!
      wave-step!:      moe-strata-wave-step!
      reclaim-idle!:   moe-strata-reclaim-idle!
      shed-and-evict!: moe-strata-shed-and-evict!
      telemetry:       moe-strata-telemetry))
