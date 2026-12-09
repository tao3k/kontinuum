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
        :std/actor
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine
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
          (spawn/name 'kont-moe-lookahead-actor
            (lambda ()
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
                     (--> 'stopped))))))))
    (completion-wait! ready)
    (LocalActor th)))

(def (moe-lookahead-prefetch-async (peer : Peer) (layer : :fixnum) (experts : :vector))
  (actor-call-async peer ['prefetch-lookahead layer experts] proto:/kontinuum-moe-lookahead timeout: 5.0))

(def (moe-lookahead-prefetch-notify! (peer : Peer) (layer : :fixnum) (experts : :vector)) => :void
  (send-message!
    (Envelope source:   (LocalActor (current-thread))
              dest:     peer
              message:  ['prefetch-lookahead-notify layer experts]
              protocol: proto:/kontinuum-moe-lookahead
              continue: #f
              options:  #f))
  (void))

(def (stop-moe-lookahead-actor! (peer : Peer))
  (with-catch (lambda (_) 'stopped)
    (lambda () (actor-call peer 'stop proto:/kontinuum-moe-lookahead timeout: 5.0))))

;;; ── Live HTTP Scheduler Leaf Lifecycle Wiring ───────────────────────────

(def *moe-live-mu*          (make-mutex 'kont-moe-strata-live))
(def *moe-live-table*       #f)
(def *moe-live-peer*        #f)
(def *moe-live-top-k*       0)
(def *moe-live-n-experts*   0)
(def *moe-live-n-layers*    0)
(def *moe-live-c-attached?* #f)
(def *moe-live-waves*       (make-atomic-fxbox 0))
(def *moe-live-unwinds*     (make-atomic-fxbox 0))

(def (ensure-default-moe-strata! model (budget-mb : :fixnum := 0))
  (let ((ne (if model (c-kont-model-n-routed-experts model) 0)))
    (if (fx<= ne 0)
      #f
      (with-owned-mutex-wait *moe-live-mu*
        (let ((cur *moe-live-table*))
          (if (and cur (not (moe-strata-closed? (:- cur moe-strata-table))))
            cur
            (let* ((nl   (fxmax 1 (c-kont-model-n-layers model)))
                   (tk   (fxmax 1 (fxmin ne (c-kont-model-n-experts-per-tok model))))
                   (hid  (fxmax 32 (c-kont-model-hidden-dim model)))
                   (eb   (fxmax 4096 (fx* 3 hid (fxmax 16 (fxquotient hid 4)))))
                   (total-slots (fx* nl ne))
                   (hot-slots   (if (fx> budget-mb 0)
                                  (fxmax (fx* nl tk) (fxmin total-slots (fxquotient (fx* budget-mb 262144) (fxmax 1 eb))))
                                  total-slots))
                   (warm-slots  total-slots)
                   (tbl  (create-moe-strata-table nl ne eb (fx* hot-slots eb) (fx* warm-slots eb)))
                   (peer (spawn-moe-lookahead-actor! tbl)))
              (set! *moe-live-table* tbl)
              (set! *moe-live-peer* peer)
              (set! *moe-live-top-k* tk)
              (set! *moe-live-n-experts* ne)
              (set! *moe-live-n-layers* nl)
              (set! *moe-live-c-attached?* #f)
              tbl)))))))

(def (shutdown-default-moe-strata! (model #f)) => :void
  (let-values (((tbl peer)
                (with-owned-mutex-wait *moe-live-mu*
                  (let ((t *moe-live-table*)
                        (p *moe-live-peer*))
                    (set! *moe-live-table* #f)
                    (set! *moe-live-peer* #f)
                    (set! *moe-live-c-attached?* #f)
                    (set! *moe-live-top-k* 0)
                    (set! *moe-live-n-experts* 0)
                    (set! *moe-live-n-layers* 0)
                    (values t p)))))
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
             (k    (fxmax 1 tk)))
        (if (or (fx<= ne 0) (fx<= nl 0))
          #f
          (let ((next (fxmodulo (fx+ (fxmax 0 layer) 1) nl))
                (exps (make-vector k 0)))
            (let lp ((i 0))
              (when (fx< i k)
                (vector-set! exps i (fxmodulo (fx+ active-count i) ne))
                (lp (fx+ i 1))))
            (moe-lookahead-prefetch-async (:- peer Peer) next exps)
            #t)))
      #f)))

(def (shutdown-live-moe-strata-cache!) => :symbol
  (shutdown-default-moe-strata! #f)
  'stopped)

;; Pin predicted active top-K experts and return the exact caller-owned receipt
;; vector (passed directly back to `moe-strata-live-end-wave!`).
(def (moe-strata-live-begin-wave! (tbl : moe-strata-table) (seed : :fixnum))
  (let* ((ne (moe-strata-table-n-experts tbl))
         (nl (moe-strata-table-n-layers tbl)))
    (if (or (moe-strata-closed? tbl) (fx<= ne 0) (fx<= nl 0))
      (vector)
      (let* ((tk (fxmax 1 (fxmin ne (if (fx> *moe-live-top-k* 0) *moe-live-top-k* 1))))
             (ev (make-vector tk 0)))
        (let lp ((i 0))
          (when (fx< i tk)
            (vector-set! ev i (fxmodulo (fx+ (fxabs seed) i) ne))
            (lp (fx+ i 1))))
        (let ((receipt (moe-strata-pin-lookahead-receipt! tbl 0 ev))
              (peer    *moe-live-peer*))
          (when (and peer (fx> nl 1) (not (moe-strata-closed? tbl)))
            (moe-lookahead-prefetch-notify! (:- peer Peer) (fxmodulo (fx+ (fxabs seed) 1) nl) ev))
          receipt)))))

(def (moe-strata-live-end-wave! (tbl : moe-strata-table) (receipt : :vector) (aborted? : :boolean := #f)) => :void
  (if aborted?
    (atomic-fxbox-fetch-add! *moe-live-unwinds* 1 (memory-order relaxed))
    (begin
      (moe-strata-record-wave! tbl 0 receipt)
      (atomic-fxbox-fetch-add! *moe-live-waves* 1 (memory-order relaxed))))
  (moe-strata-unpin-receipt! tbl 0 receipt)
  (void))

(def (moe-strata-live-reclaim-idle! (tbl : moe-strata-table) (_model #f) (reg #f)) => :fixnum
  (moe-strata-reclaim-unpinned! tbl reg))

(def (moe-strata-live-telemetry (_model #f))
  (let* ((tbl (with-owned-mutex-wait *moe-live-mu* *moe-live-table*))
         (base (if tbl
                 (moe-strata-stats (:- tbl moe-strata-table))
                 (hash ("hot_count" 0) ("warm_count" 0) ("pinned_hot" 0)
                       ("lookahead_hits" 0) ("reactive_cold_stalls" 0)
                       ("coalesced_waves" 0)))))
    (hash-put! base "hot_path_wired" #t)
    (hash-put! base "live_wired" (and tbl #t))
    (hash-put! base "attached" (and tbl #t))
    (hash-put! base "c11_attached" #f)
    (hash-put! base "scheduler_waves" (atomic-fxbox-ref *moe-live-waves* (memory-order acquire)))
    (hash-put! base "aborted_unwinds" (atomic-fxbox-ref *moe-live-unwinds* (memory-order acquire)))
    base))

(def (live-moe-strata-telemetry)
  (moe-strata-live-telemetry #f))
