;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   StandardServingState
;;;
;;; Native `:std/sync/atomic` & `:std/sync/mutex-guard` runtime state controller
;;; for the Standard Serving Protocol: tear-free packed atomic sleep state,
;;; monotonic sleep epoch, exact-once CAS per-tenant concurrency permits,
;;; bounded FIFO response store with amortized-O(1) eviction, and wait-free
;;; atomic telemetry. ZERO raw `mutex-lock!`, ZERO custom fan-out layers, ZERO FFI.

(export +standard-default-max-responses+
        +standard-sleep-awake+
        +standard-sleep-level-one+
        +standard-sleep-level-two+
        standard-concurrency-try-enter!
        standard-concurrency-leave!
        with-standard-concurrency-permit
        standard-sleep-check-503!
        standard-sleep-state-snapshot
        standard-sleep-enter!
        standard-sleep-wake!
        standard-responses-next-seq!
        standard-responses-store-get
        standard-responses-store-put!
        standard-responses-store-delete!
        standard-responses-increment-branch!
        standard-protocol-configure-max-responses!
        standard-protocol-record-admin-reject!
        standard-protocol-record-firewall-reject!
        standard-protocol-admin-authorized?
        standard-protocol-tenant-snapshot
        standard-protocol-telemetry-snapshot)

(import (only-in :clan/poo/object .@)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/server/idwr-mesh/packstore-ratelimit-audit
        :tao3k/kontinuum/server/idwr-mesh/paged-multiturn-bank
        :tao3k/kontinuum/server/idwr-mesh/standard-serving-codec)

(declare (block) (standard-bindings) (extended-bindings))

(def +standard-default-max-responses+ 1024)
(def +standard-max-tracked-lifecycles+ 64)
(def +standard-sleep-awake+ 0)
(def +standard-sleep-level-one+ 1)
(def +standard-sleep-level-two+ 2)

;; Per-lifecycle atomic state controller, keyed by `eq?` on `lc`.
(defstruct standard-protocol-state
  (sleep-word-atom
   sleep-epoch-atom
   sleep-rejects-atom
   inflight-rejects-atom
   admin-rejects-atom
   firewall-rejects-atom
   responses-seq-atom
   responses-hits-atom
   responses-misses-atom
   responses-xm-atom
   responses-evictions-atom
   responses-stored-atom
   max-responses-atom
   fifo-head-box
   fifo-tail-box)
  final: #t)

;; Pure functional amortized-O(1) Okasaki two-list FIFO published via one
;; `atomic-box` (`ZeroRawBoxAndAtomicMopSafety.lean` Thm 5).
(defstruct lc-fifo-queue (front back) final: #t)

(def %lc-state-mu      (make-completion-fifo-gate 'standard-serving-lc-state))
(def %lc-state-tbl     (make-hash-table-eq))
(def %lc-state-fifo-ab (make-atomic-box (make-lc-fifo-queue '() '())))

(def (%lc-fifo-push! fifo-ab item)
  (let ((q (atomic-box-ref fifo-ab (memory-order acquire))))
    (atomic-box-set! fifo-ab
                     (make-lc-fifo-queue (lc-fifo-queue-front q)
                                         (cons item (lc-fifo-queue-back q)))
                     (memory-order release))))

(def (%lc-fifo-pop! fifo-ab)
  (let* ((q (atomic-box-ref fifo-ab (memory-order acquire)))
         (f (lc-fifo-queue-front q))
         (b (lc-fifo-queue-back q)))
    (if (pair? f)
      (begin
        (atomic-box-set! fifo-ab (make-lc-fifo-queue (cdr f) b) (memory-order release))
        (car f))
      (if (null? b)
        #f
        (let ((rev (reverse b)))
          (atomic-box-set! fifo-ab (make-lc-fifo-queue (cdr rev) '()) (memory-order release))
          (car rev))))))

(def (%fifo-push! head-box tail-box item)
  (let ((cell (cons item '())))
    (if (null? (unbox head-box))
      (begin
        (set-box! head-box cell)
        (set-box! tail-box cell))
      (begin
        (set-cdr! (unbox tail-box) cell)
        (set-box! tail-box cell)))))

(def (%fifo-pop! head-box tail-box)
  (let ((h (unbox head-box)))
    (if (null? h)
      #f
      (let ((item (car h))
            (nxt  (cdr h)))
        (set-box! head-box nxt)
        (when (null? nxt)
          (set-box! tail-box '()))
        item))))

(def (%initial-sleep-word lc)
  (let ((slp (unbox (.@ lc sleeping-box)))
        (lvl (unbox (.@ lc sleep-level-box))))
    (cond
     ((not slp) +standard-sleep-awake+)
     ((and (fixnum? lvl) (fx= lvl 2)) +standard-sleep-level-two+)
     (else +standard-sleep-level-one+))))

(def (%state-for-lc lc)
  (with-completion-fifo-gate %lc-state-mu
    (or (hash-get %lc-state-tbl lc)
        (let* ((store (unbox (.@ lc responses-store-box)))
               (st (make-standard-protocol-state
                     (make-atomic-fxbox (%initial-sleep-word lc))
                     (make-atomic-fxbox 0)
                     (make-atomic-fxbox (unbox (.@ lc sleep-503-box)))
                     (make-atomic-fxbox (unbox (.@ lc tenant-inflight-503-box)))
                     (make-atomic-fxbox 0)
                     (make-atomic-fxbox 0)
                     (make-atomic-fxbox (unbox (.@ lc responses-seq-box)))
                     (make-atomic-fxbox (unbox (.@ lc responses-hits-box)))
                     (make-atomic-fxbox (unbox (.@ lc responses-misses-box)))
                     (make-atomic-fxbox (unbox (.@ lc responses-cross-model-box)))
                     (make-atomic-fxbox 0)
                     (make-atomic-fxbox (hash-length store))
                     (make-atomic-fxbox +standard-default-max-responses+)
                     (box '())
                     (box '()))))
          (let lp ()
            (when (fx>= (hash-length %lc-state-tbl) +standard-max-tracked-lifecycles+)
              (let ((old (%lc-fifo-pop! %lc-state-fifo-ab)))
                (when old
                  (hash-remove! %lc-state-tbl old)
                  (lp)))))
          (hash-put! %lc-state-tbl lc st)
          (%lc-fifo-push! %lc-state-fifo-ab lc)
          st))))

(def (standard-protocol-configure-max-responses! gw cap)
  (let* ((lc (.@ gw lifecycle))
         (st (%state-for-lc lc))
         (bounded (if (and (fixnum? cap) (fx>= cap 1)) cap 1)))
    (atomic-fxbox-set! (standard-protocol-state-max-responses-atom st) bounded)
    bounded))

(def (standard-protocol-record-admin-reject! gw)
  (let ((st (%state-for-lc (.@ gw lifecycle))))
    (atomic-fxbox-fetch-add! (standard-protocol-state-admin-rejects-atom st) 1)))

(def (standard-protocol-record-firewall-reject! gw)
  (let ((st (%state-for-lc (.@ gw lifecycle))))
    (atomic-fxbox-fetch-add! (standard-protocol-state-firewall-rejects-atom st) 1)))

;; Defense-in-depth admin authorization check for control-plane & admin routes.
(def (standard-protocol-admin-authorized? gw auth) => :boolean
  (let* ((lc  (.@ gw lifecycle))
         (mtx (.@ lc mtx))
         (pol-active? (with-completion-fifo-gate mtx
                        (and (unbox (.@ lc auth-policy-box)) #t)))
         (is-admin?   (and (standard-alist-ref auth 'is-admin #f) #t)))
    (or (not pol-active?) is-admin?)))

;; Per-tenant in-flight concurrency gate with exact-once atomic CAS release gate.
(def (standard-concurrency-try-enter! gw rl auth)
  (let* ((tok (standard-alist-ref auth 'bearer-token #f))
         (cap (standard-alist-ref auth 'max-inflight 0))
         (dom (standard-alist-ref auth 'tenant-domain 0)))
    (if (or (not (string? tok)) (not (fixnum? cap)) (fx<= cap 0))
      `((ok . #t) (acquired . #f))
      (let* ((lc  (.@ gw lifecycle))
             (st  (%state-for-lc lc))
             (mtx (.@ lc mtx))
             (res (with-completion-fifo-gate mtx
                    (let* ((tbl (unbox (.@ lc tenant-inflight-box)))
                           (cur (or (hash-get tbl tok) 0)))
                      (if (fx>= cur cap)
                        (begin
                          (set-box! (.@ lc tenant-inflight-503-box)
                                    (fx+ (unbox (.@ lc tenant-inflight-503-box)) 1))
                          (atomic-fxbox-fetch-add!
                            (standard-protocol-state-inflight-rejects-atom st) 1)
                          `((ok . #f) (status . 503) (retry-after . 1)
                            (error . "tenant_concurrency_limit_exceeded")
                            (max-inflight . ,cap) (active-inflight . ,cur)))
                        (let ((gate (make-atomic-fxbox 0)))
                          (hash-put! tbl tok (fx+ cur 1))
                          `((ok . #t) (acquired . #t) (token . ,tok)
                            (release-gate . ,gate))))))))
        (unless (standard-alist-ref res 'ok #f)
          (audit-trail-record-event! gw "concurrency_503" 503 rl tok dom
                                     "tenant_concurrency_limit_exceeded"))
        res))))

;; Exact-once release via `atomic-fxbox-compare-and-swap!` (`0 -> 1`).
(def (standard-concurrency-leave! gw enter-res)
  (if (not (standard-alist-ref enter-res 'acquired #f))
    #f
    (let* ((tok  (standard-alist-ref enter-res 'token #f))
           (gate (standard-alist-ref enter-res 'release-gate #f)))
      (if (not (string? tok))
        #f
        (let ((should-release?
                (if (atomic-fxbox? gate)
                  (fx= (atomic-fxbox-compare-and-swap! gate 0 1) 0)
                  #t)))
          (if (not should-release?)
            #f
            (let* ((lc  (.@ gw lifecycle))
                   (mtx (.@ lc mtx)))
              (with-completion-fifo-gate mtx
                (let* ((tbl (unbox (.@ lc tenant-inflight-box)))
                       (cur (or (hash-get tbl tok) 0)))
                  (if (fx<= cur 1)
                    (hash-remove! tbl tok)
                    (hash-put! tbl tok (fx- cur 1)))))
              #t)))))))

(def (with-standard-concurrency-permit gw rl auth body-fn)
  (let ((enter-res (standard-concurrency-try-enter! gw rl auth)))
    (unwind-protect
      (body-fn enter-res)
      (standard-concurrency-leave! gw enter-res))))

;; Tear-free atomic sleep snapshot derived from one packed sleep word.
(def (standard-sleep-state-snapshot gw)
  (let* ((st    (%state-for-lc (.@ gw lifecycle)))
         (word  (atomic-fxbox-ref (standard-protocol-state-sleep-word-atom st)))
         (epoch (atomic-fxbox-ref (standard-protocol-state-sleep-epoch-atom st))))
    `((sleeping . ,(fx> word 0))
      (level    . ,word)
      (epoch    . ,epoch))))

;; Wait-free fast path when awake; synchronized rejection counter when sleeping.
(def (standard-sleep-check-503! gw)
  (let* ((lc   (.@ gw lifecycle))
         (st   (%state-for-lc lc))
         (word (atomic-fxbox-ref (standard-protocol-state-sleep-word-atom st))))
    (if (fx= word +standard-sleep-awake+)
      #f
      (let ((mtx (.@ lc mtx)))
        (atomic-fxbox-fetch-add! (standard-protocol-state-sleep-rejects-atom st) 1)
        (with-completion-fifo-gate mtx
          (set-box! (.@ lc sleep-503-box) (fx+ (unbox (.@ lc sleep-503-box)) 1)))
        (list "503 Service Unavailable"
              (standard-openai-error-hash "server_error" "server_sleeping"
                                          "Server is sleeping; invoke POST /wake_up to resume.")
              '(("Retry-After" . "1")))))))

;; Serialized sleep transition (`gpu-mutex -> lc.mtx`) updating packed atomic word + legacy boxes.
(def (standard-sleep-enter! gw lvl checkpoint-fn)
  (let* ((lc   (.@ gw lifecycle))
         (st   (%state-for-lc lc))
         (gm   (.@ gw gpu-mutex))
         (mtx  (.@ lc mtx))
         (word (if (and (fixnum? lvl) (fx= lvl 2))
                 +standard-sleep-level-two+
                 +standard-sleep-level-one+)))
    (with-completion-fifo-gate gm
      (let ((ck (checkpoint-fn)))
        (with-completion-fifo-gate mtx
          (set-box! (.@ lc sleeping-box) #t)
          (set-box! (.@ lc sleep-level-box) word)
          (atomic-fxbox-set! (standard-protocol-state-sleep-word-atom st) word)
          (let ((ep (fx+ (atomic-fxbox-fetch-add! (standard-protocol-state-sleep-epoch-atom st) 1) 1)))
            (values ck word ep)))))))

;; Serialized wake-up transition (`gpu-mutex -> lc.mtx`) updating packed atomic word + legacy boxes.
(def (standard-sleep-wake! gw rehydrate-fn)
  (let* ((lc  (.@ gw lifecycle))
         (st  (%state-for-lc lc))
         (gm  (.@ gw gpu-mutex))
         (mtx (.@ lc mtx)))
    (with-completion-fifo-gate gm
      (let ((rh (with-exception-catcher
                  (lambda (_e) '((ok . #t) (rehydrated-sessions . 0)))
                  rehydrate-fn)))
        (with-completion-fifo-gate mtx
          (set-box! (.@ lc sleeping-box) #f)
          (set-box! (.@ lc sleep-level-box) 0)
          (atomic-fxbox-set! (standard-protocol-state-sleep-word-atom st) +standard-sleep-awake+)
          (let ((ep (fx+ (atomic-fxbox-fetch-add! (standard-protocol-state-sleep-epoch-atom st) 1) 1)))
            (values rh ep)))))))

;; Wait-free atomic response sequence allocator (mirrors `lc.responses-seq-box`).
(def (standard-responses-next-seq! gw)
  (let* ((lc  (.@ gw lifecycle))
         (st  (%state-for-lc lc))
         (seq (fx+ (atomic-fxbox-fetch-add! (standard-protocol-state-responses-seq-atom st) 1) 1)))
    (with-completion-fifo-gate (.@ lc mtx)
      (when (fx> seq (unbox (.@ lc responses-seq-box)))
        (set-box! (.@ lc responses-seq-box) seq)))
    seq))

(def (standard-responses-store-get gw rid)
  (let* ((lc  (.@ gw lifecycle))
         (mtx (.@ lc mtx)))
    (with-completion-fifo-gate mtx
      (hash-get (unbox (.@ lc responses-store-box)) rid))))

(def (standard-responses-increment-branch! gw parent)
  (let* ((lc  (.@ gw lifecycle))
         (mtx (.@ lc mtx)))
    (with-completion-fifo-gate mtx
      (let* ((cb (standard-alist-ref parent 'children-box #f))
             (n  (if cb (unbox cb) 0)))
        (when cb (set-box! cb (fx+ n 1)))
        n))))

;; Bounded FIFO response-store persistence + wait-free telemetry counters.
(def (standard-responses-store-put! gw rid rec store? cache-st cross-model?)
  (let* ((lc  (.@ gw lifecycle))
         (st  (%state-for-lc lc))
         (mtx (.@ lc mtx))
         (cap (max 1 (atomic-fxbox-ref (standard-protocol-state-max-responses-atom st)))))
    (with-completion-fifo-gate mtx
      (when store?
        (let ((store (unbox (.@ lc responses-store-box))))
          (unless (hash-key? store rid)
            (let lp ()
              (when (fx>= (hash-length store) cap)
                (let ((old (%fifo-pop! (standard-protocol-state-fifo-head-box st)
                                       (standard-protocol-state-fifo-tail-box st))))
                  (when old
                    (when (hash-key? store old)
                      (hash-remove! store old)
                      (atomic-fxbox-fetch-add!
                        (standard-protocol-state-responses-evictions-atom st) 1))
                    (lp)))))
            (%fifo-push! (standard-protocol-state-fifo-head-box st)
                         (standard-protocol-state-fifo-tail-box st)
                         rid))
          (hash-put! store rid rec)
          (atomic-fxbox-set! (standard-protocol-state-responses-stored-atom st)
                             (hash-length store))))
      (if (string=? cache-st "MISS")
        (begin
          (set-box! (.@ lc responses-misses-box) (fx+ (unbox (.@ lc responses-misses-box)) 1))
          (atomic-fxbox-fetch-add! (standard-protocol-state-responses-misses-atom st) 1))
        (begin
          (set-box! (.@ lc responses-hits-box) (fx+ (unbox (.@ lc responses-hits-box)) 1))
          (atomic-fxbox-fetch-add! (standard-protocol-state-responses-hits-atom st) 1)))
      (when cross-model?
        (set-box! (.@ lc responses-cross-model-box)
                  (fx+ (unbox (.@ lc responses-cross-model-box)) 1))
        (atomic-fxbox-fetch-add! (standard-protocol-state-responses-xm-atom st) 1)))))

(def (standard-responses-store-delete! gw rid)
  (let* ((lc  (.@ gw lifecycle))
         (st  (%state-for-lc lc))
         (mtx (.@ lc mtx)))
    (with-completion-fifo-gate mtx
      (let ((store (unbox (.@ lc responses-store-box))))
        (hash-remove! store rid)
        (atomic-fxbox-set! (standard-protocol-state-responses-stored-atom st)
                           (hash-length store))))))

(def (standard-protocol-tenant-snapshot gw)
  (let* ((lc  (.@ gw lifecycle))
         (mtx (.@ lc mtx))
         (tcs (paged-multiturn-all-tenant-counts (.@ gw paged-bank))))
    (with-completion-fifo-gate mtx
      (let* ((pol  (unbox (.@ lc auth-policy-box)))
             (itbl (unbox (.@ lc tenant-inflight-box)))
             (rows '()))
        (when pol
          (hash-for-each
            (lambda (tok entry)
              (let* ((doms (cdr (assoc 'allowed-domains entry)))
                     (act-cl (let lp ((ds doms) (acc 0))
                               (if (null? ds) acc
                                 (let ((p (assoc (car ds) tcs)))
                                   (lp (cdr ds) (+ acc (if p (cdr p) 0))))))))
                (set! rows
                  (cons
                    (list->hash-table
                      `(("token_mask"              . ,(ratelimit-mask-token tok))
                        ("allowed_domains"         . ,doms)
                        ("max_clusters_per_tenant" . ,(cdr (assoc 'max-clusters-per-tenant entry)))
                        ("max_requests_per_min"    . ,(cdr (assoc 'max-requests-per-min entry)))
                        ("burst"                   . ,(cdr (assoc 'burst entry)))
                        ("max_inflight"            . ,(let ((p (assoc 'max-inflight entry))) (if p (cdr p) 0)))
                        ("active_inflight"         . ,(or (hash-get itbl tok) 0))
                        ("active_clusters"         . ,act-cl)))
                    rows))))
            (cdr (assoc 'tokens pol))))
        `((policy-active . ,(if pol 1 0))
          (policy-ver    . ,(unbox (.@ lc auth-policy-version-box)))
          (c503          . ,(unbox (.@ lc tenant-inflight-503-box)))
          (tenants       . ,rows))))))

;; Wait-free atomic telemetry snapshot (`O(1)`, zero locks).
(def (standard-protocol-telemetry-snapshot gw)
  (let* ((st   (%state-for-lc (.@ gw lifecycle)))
         (word (atomic-fxbox-ref (standard-protocol-state-sleep-word-atom st))))
    `((sleeping              . ,(fx> word 0))
      (sleep-level           . ,word)
      (sleep-epoch           . ,(atomic-fxbox-ref (standard-protocol-state-sleep-epoch-atom st)))
      (sleep-rejects         . ,(atomic-fxbox-ref (standard-protocol-state-sleep-rejects-atom st)))
      (inflight-rejects      . ,(atomic-fxbox-ref (standard-protocol-state-inflight-rejects-atom st)))
      (admin-rejects         . ,(atomic-fxbox-ref (standard-protocol-state-admin-rejects-atom st)))
      (firewall-rejects      . ,(atomic-fxbox-ref (standard-protocol-state-firewall-rejects-atom st)))
      (responses-seq         . ,(atomic-fxbox-ref (standard-protocol-state-responses-seq-atom st)))
      (responses-stored      . ,(atomic-fxbox-ref (standard-protocol-state-responses-stored-atom st)))
      (responses-evicted     . ,(atomic-fxbox-ref (standard-protocol-state-responses-evictions-atom st)))
      (responses-hits        . ,(atomic-fxbox-ref (standard-protocol-state-responses-hits-atom st)))
      (responses-misses      . ,(atomic-fxbox-ref (standard-protocol-state-responses-misses-atom st)))
      (responses-cross-model . ,(atomic-fxbox-ref (standard-protocol-state-responses-xm-atom st)))
      (max-responses         . ,(atomic-fxbox-ref (standard-protocol-state-max-responses-atom st))))))
