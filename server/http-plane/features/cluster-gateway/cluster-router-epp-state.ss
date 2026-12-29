;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-state
;;; Feature:   Native `:std/sync/atomic` hot-path telemetry & RR cursor,
;;;            four-state exact-once CAS start/stop lifecycle, torn-free
;;;            immutable `(policy . policy-version)` snapshots, bounded FIFO
;;;            `owner-map` under `:std/sync/mutex-guard`, and eager POO slot
;;;            materialization for Actor-Fanout `GAMBOPT=p4` Cluster Router EPP.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`.

(export +router-lifecycle-stopped+
        +router-lifecycle-starting+
        +router-lifecycle-running+
        +router-lifecycle-stopping+
        +default-owner-map-capacity+
        cluster-router-bump-counter!
        cluster-router-counter-ref
        cluster-router-lifecycle-state
        cluster-router-try-begin-start!
        cluster-router-finish-start!
        cluster-router-abort-start!
        cluster-router-try-begin-stop!
        cluster-router-finish-stop!
        cluster-router-enter-handler!
        cluster-router-leave-handler!
        cluster-router-next-rr-cursor!
        cluster-router-peek-rr-cursor
        cluster-router-update-health-snapshot!
        cluster-router-policy-snapshot
        cluster-router-record-owner!
        cluster-router-lookup-owner
        cluster-router-forget-owner!
        cluster-router-owner-count
        cluster-router-reload-policy!
        make-cluster-router-epp
        cluster-router-stats-alist)

(import (only-in :clan/poo/object .o .@ .ref)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-rollout-orchestrator
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-state-snapshot
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-scoring
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(def +router-lifecycle-stopped+  0)
(def +router-lifecycle-starting+ 1)
(def +router-lifecycle-running+  2)
(def +router-lifecycle-stopping+ 3)
(def +default-owner-map-capacity+ 4096)

;; Wait-free native `:std/sync/atomic` telemetry counter increment.
(def (cluster-router-bump-counter! r slot delta)
  (let ((ab (.ref r slot)))
    (atomic-fxbox-fetch-add! ab delta 'acquire-release)))

(def (cluster-router-counter-ref r slot)
  (atomic-fxbox-ref (.ref r slot) 'acquire))

(def (%fxbox-cas? ab expected desired)
  (fx= (atomic-fxbox-compare-and-swap! ab expected desired 'acquire-release)
       expected))

;; Four-state exact-once CAS lifecycle transitions (`0 -> 1 -> 2 -> 3 -> 0`).
(def (cluster-router-lifecycle-state r)
  (atomic-fxbox-ref (.@ r lifecycle-atomic) 'acquire))

(def (cluster-router-try-begin-start! r)
  (%fxbox-cas? (.@ r lifecycle-atomic)
               +router-lifecycle-stopped+
               +router-lifecycle-starting+))

(def (cluster-router-finish-start! r)
  (let ((ok? (%fxbox-cas? (.@ r lifecycle-atomic)
                          +router-lifecycle-starting+
                          +router-lifecycle-running+)))
    (when ok?
      (atomic-fxbox-fetch-add! (.@ r start-epochs-atomic) 1 'acquire-release))
    ok?))

(def (cluster-router-abort-start! r)
  (%fxbox-cas? (.@ r lifecycle-atomic)
               +router-lifecycle-starting+
               +router-lifecycle-stopped+))

(def (cluster-router-try-begin-stop! r)
  (let ((ok? (%fxbox-cas? (.@ r lifecycle-atomic)
                          +router-lifecycle-running+
                          +router-lifecycle-stopping+)))
    (when ok?
      (atomic-fxbox-fetch-add! (.@ r stop-hooks-atomic) 1 'acquire-release))
    ok?))

(def (cluster-router-finish-stop! r)
  (%fxbox-cas? (.@ r lifecycle-atomic)
               +router-lifecycle-stopping+
               +router-lifecycle-stopped+))

(def (cluster-router-enter-handler! r)
  (atomic-fxbox-fetch-add! (.@ r active-handlers-atomic) 1 'acquire-release))

(def (cluster-router-leave-handler! r)
  (let ((ab (.@ r active-handlers-atomic)))
    (let lp ()
      (let* ((cur (atomic-fxbox-ref ab 'acquire))
             (nxt (if (fx> cur 0) (fx- cur 1) 0)))
        (if (%fxbox-cas? ab cur nxt)
          nxt
          (lp))))))

;; Wait-free CAS round-robin cursor advance modulo current backend count.
(def (cluster-router-next-rr-cursor! r)
  (let ((ab (.@ r rr-cursor-atomic))
        (nb (max 1 (length (cluster-router-backends r)))))
    (let lp ()
      (let* ((cur (atomic-fxbox-ref ab 'acquire))
             (cur-mod (modulo cur nb))
             (nxt (modulo (fx+ cur-mod 1) nb)))
        (if (%fxbox-cas? ab cur nxt)
          cur-mod
          (lp))))))

(def (cluster-router-peek-rr-cursor r)
  (let ((nb (max 1 (length (cluster-router-backends r)))))
    (modulo (atomic-fxbox-ref (.@ r rr-cursor-atomic) 'acquire) nb)))

;; Wait-free tear-free atomic health publication on sole immutable `(healthy . sleeping)` pair
;; plus backwards-compatible individual atomic counters.
(def (cluster-router-update-health-snapshot! r probes)
  (let-values (((healthy sleeping) (cluster-router-count-probe-health probes)))
    (atomic-box-set! (.@ r health-snapshot-atomic) (cons healthy sleeping) 'release)
    (atomic-fxbox-set! (.@ r last-healthy-atomic) healthy 'release)
    (atomic-fxbox-set! (.@ r last-sleeping-atomic) sleeping 'release)
    (values healthy sleeping)))

;; Wait-free tear-free read of sole immutable `(policy . policy-version)` snapshot.
(def (cluster-router-policy-snapshot r)
  (let ((snap (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire)))
    (values (car snap) (cdr snap))))

;; Two-list amortized O(1) generation-tagged FIFO queue with bounded compaction
;; for `owner-map` eviction. Generation tagging prevents a stale tombstone left
;; by `forget-owner!` from prematurely evicting a later re-insertion of the same
;; key, and compaction at `> 2 * cap` prevents unbounded tombstone growth.
(def (%fifo-push! qbox lenbox item)
  (atomic-box-update! qbox (lambda (q) (cons (car q) (cons item (cdr q)))))
  (atomic-box-update! lenbox (lambda (cur) (fx+ cur 1))))

(def (%fifo-pop! qbox lenbox)
  (let lp ()
    (let* ((q    (atomic-box-ref qbox (memory-order acquire)))
           (head (car q))
           (tail (cdr q)))
      (cond
       ((pair? head)
        (let ((nxt (cons (cdr head) tail)))
          (if (eq? (atomic-box-compare-and-swap! qbox q nxt (memory-order acquire-release)) q)
            (begin
              (atomic-box-update! lenbox (lambda (cur) (fxmax 0 (fx- cur 1))))
              (car head))
            (lp))))
       ((pair? tail)
        (let* ((rev (reverse tail))
               (nxt (cons (cdr rev) '())))
          (if (eq? (atomic-box-compare-and-swap! qbox q nxt (memory-order acquire-release)) q)
            (begin
              (atomic-box-update! lenbox (lambda (cur) (fxmax 0 (fx- cur 1))))
              (car rev))
            (lp))))
       (else #f)))))

(def (%owner-fifo-entry-live? omap gmap item)
  (and (pair? item)
       (let* ((k   (car item))
              (gen (cdr item))
              (cur (hash-get gmap k)))
         (and cur (fx= cur gen) (hash-key? omap k)))))

(def (%compact-owner-fifo! omap gmap qbox lenbox)
  (let* ((q   (atomic-box-ref qbox))
         (all (append (car q) (reverse (cdr q))))
         (live
          (let lp ((xs all) (acc '()))
            (if (null? xs)
              (reverse acc)
              (let ((it (car xs)))
                (lp (cdr xs)
                    (if (%owner-fifo-entry-live? omap gmap it)
                      (cons it acc)
                      acc)))))))
    (atomic-box-update! qbox (lambda (_cur) (cons live '())))
    (atomic-box-set! lenbox (length live))))

(def (%maybe-compact-owner-fifo! omap gmap qbox lenbox cap)
  (when (fx> (atomic-box-ref lenbox) (fx* 2 cap))
    (%compact-owner-fifo! omap gmap qbox lenbox)))

(def (%evict-one-owner! omap gmap qbox lenbox evict-atomic)
  (let lp ()
    (let ((cand (%fifo-pop! qbox lenbox)))
      (cond
       ((%owner-fifo-entry-live? omap gmap cand)
        (let ((ck (car cand)))
          (hash-remove! omap ck)
          (hash-remove! gmap ck)
          (atomic-fxbox-fetch-add! evict-atomic 1 'acquire-release)
          #t))
       (cand (lp))
       (else
        (let ((ks (hash-keys omap)))
          (if (pair? ks)
            (let ((ck (car ks)))
              (hash-remove! omap ck)
              (hash-remove! gmap ck)
              (atomic-fxbox-fetch-add! evict-atomic 1 'acquire-release)
              #t)
            #f)))))))

;; Native `:std/sync/mutex-guard` bounded FIFO `owner-map` operations.
(def (cluster-router-record-owner! r bearer-tok resp-id bidx)
  (when (and (string? resp-id) (fx> (string-length resp-id) 0))
    (let ((k      (cluster-router-owner-key bearer-tok resp-id))
          (omap   (.@ r owner-map))
          (gmap   (.@ r owner-gen-map))
          (gbox   (.@ r owner-gen-box))
          (qbox   (.@ r owner-fifo-box))
          (lenbox (.@ r owner-fifo-len-box))
          (cap    (.@ r owner-map-capacity))
          (ev     (.@ r owner-evictions-atomic)))
      (with-completion-fifo-gate (.@ r mtx)
        (if (hash-key? omap k)
          (hash-put! omap k bidx)
          (begin
            (let ev-lp ()
              (when (and (fx>= (hash-length omap) cap)
                         (%evict-one-owner! omap gmap qbox lenbox ev))
                (ev-lp)))
            (let ((gen (fx+ (atomic-box-ref gbox) 1)))
              (atomic-box-set! gbox gen)
              (hash-put! omap k bidx)
              (hash-put! gmap k gen)
              (%fifo-push! qbox lenbox (cons k gen))
              (%maybe-compact-owner-fifo! omap gmap qbox lenbox cap))))))))

(def (cluster-router-lookup-owner r bearer-tok resp-id)
  (if (and (string? resp-id) (fx> (string-length resp-id) 0))
    (let ((k (cluster-router-owner-key bearer-tok resp-id)))
      (with-completion-fifo-gate (.@ r mtx)
        (hash-get (.@ r owner-map) k)))
    #f))

(def (cluster-router-forget-owner! r bearer-tok resp-id)
  (when (and (string? resp-id) (fx> (string-length resp-id) 0))
    (let ((k      (cluster-router-owner-key bearer-tok resp-id))
          (omap   (.@ r owner-map))
          (gmap   (.@ r owner-gen-map))
          (qbox   (.@ r owner-fifo-box))
          (lenbox (.@ r owner-fifo-len-box))
          (cap    (.@ r owner-map-capacity)))
      (with-completion-fifo-gate (.@ r mtx)
        (hash-remove! omap k)
        (hash-remove! gmap k)
        (%maybe-compact-owner-fifo! omap gmap qbox lenbox cap)))))

(def (cluster-router-owner-count r)
  (with-completion-fifo-gate (.@ r mtx)
    (hash-length (.@ r owner-map))))

;; Serialized torn-free policy reload under native `:std/sync/mutex-guard`.
(def (cluster-router-reload-policy! r path: (p #f) datum: (d #f))
  (with-completion-fifo-gate (.@ r mtx)
    (with-exception-catcher
      (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((snap (atomic-box-ref (.@ r policy-snapshot-atomic) 'acquire))
               (base (car snap))
               (curv (cdr snap))
               (nxt  (cond
                      ((and (string? p) (fx> (string-length p) 0))
                       (cluster-router-policy-load-file p base))
                      ((hash-table? d)
                       (cluster-router-policy-load-datum d base source: "admin-http"))
                      (else (error "missing_path_or_spec"))))
               (ver  (fx+ curv 1)))
          (atomic-box-set! (.@ r policy-snapshot-atomic) (cons nxt ver) 'release)
          `((ok . #t) (status . 200)
            (policy-id . ,(.ref nxt 'policy-id))
            (policy-version . ,ver)
            (policy-json . ,(cluster-router-policy->json nxt))))))))

;; Eagerly touch every POO slot inside the constructor so concurrent `GAMBOPT=p4`
;; worker actors never race on `:clan/poo/object` lazy slot materialization.
(def (%materialize-router-slots! r)
  (for-each
    (lambda (s) (.ref r s))
    '(host port backends-box next-bidx-box pool-version-box membership-proto-box
      health-rebalance-state traffic-gov-state rollout-state snapshot-state
      draining-map drained-map evacuations-box registrations-box deregistrations-box
      admin-token mtx running-box srv-port-box srv-thread-box
      policy-snapshot-atomic
      handoff-proto-box rr-cursor-atomic
      owner-map owner-gen-map owner-gen-box owner-fifo-box owner-fifo-len-box owner-map-capacity owner-evictions-atomic
      lifecycle-atomic start-epochs-atomic stop-hooks-atomic active-handlers-atomic
      requests-atomic affinity-hits-atomic spectral-routes-atomic
      sse-streams-atomic sse-deltas-atomic sse-done-atomic
      failovers-atomic xtenant-rejects-atomic
      state-migrations-atomic state-migration-failures-atomic
      health-snapshot-atomic last-healthy-atomic last-sleeping-atomic))
  r)

(def (make-cluster-router-epp
       port:           (p-port 19590)
       host:           (p-host (host-default-loopback-address))
       backends:       (p-backends '())
       policy-file:    (p-policy-file #f)
       admin-token:    (p-admin-token #f)
       state-file:     (p-state-file #f)
       owner-capacity: (p-owner-cap +default-owner-map-capacity+))
  (let* ((base   (cluster-router-policy-default))
         (policy (if (and (string? p-policy-file) (fx> (string-length p-policy-file) 0))
                   (cluster-router-policy-load-file p-policy-file base)
                   base))
         (parsed (let lp ((xs p-backends) (i 0) (out '()))
                   (if (null? xs) (reverse out)
                     (lp (cdr xs) (fx+ i 1) (cons (router-parse-backend-spec (car xs) i) out)))))
         (nb     (length parsed))
         (ocap   (if (and (fixnum? p-owner-cap) (fx>= p-owner-cap 1)) p-owner-cap 1))
         (r      (.o host:                          p-host
                     port:                          p-port
                     backends-box:                  (make-atomic-box parsed)
                     next-bidx-box:                 (make-atomic-box nb)
                     pool-version-box:              (make-atomic-box 1)
                     membership-proto-box:          (make-atomic-box (cluster-membership-proto-default))
                     health-rebalance-state:        (make-cluster-health-rebalance-state)
                     traffic-gov-state:             (make-cluster-traffic-governance-state)
                     rollout-state:                 (make-cluster-rollout-orchestrator-state)
                     snapshot-state:                (make-cluster-state-snapshot-state p-state-file)
                     draining-map:                  (make-hash-table)
                     drained-map:                   (make-hash-table)
                     evacuations-box:               (make-atomic-box 0)
                     registrations-box:             (make-atomic-box 0)
                     deregistrations-box:           (make-atomic-box 0)
                     admin-token:                   p-admin-token
                     mtx:                           (make-completion-fifo-gate 'cluster-router-epp)
                     running-box:                   (make-atomic-box #f)
                     srv-port-box:                  (make-atomic-box #f)
                     srv-thread-box:                (make-atomic-box #f)
                     policy-snapshot-atomic:        (make-atomic-box (cons policy 1))
                     handoff-proto-box:             (make-atomic-box (state-handoff-proto-default))
                     rr-cursor-atomic:              (make-atomic-fxbox 0)
                     owner-map:                     (make-hash-table)
                     owner-gen-map:                 (make-hash-table)
                     owner-gen-box:                 (make-atomic-box 0)
                     owner-fifo-box:                (make-atomic-box (cons '() '()))
                     owner-fifo-len-box:            (make-atomic-box 0)
                     owner-map-capacity:            ocap
                     owner-evictions-atomic:        (make-atomic-fxbox 0)
                     lifecycle-atomic:              (make-atomic-fxbox +router-lifecycle-stopped+)
                     start-epochs-atomic:           (make-atomic-fxbox 0)
                     stop-hooks-atomic:             (make-atomic-fxbox 0)
                     active-handlers-atomic:        (make-atomic-fxbox 0)
                     requests-atomic:               (make-atomic-fxbox 0)
                     affinity-hits-atomic:          (make-atomic-fxbox 0)
                     spectral-routes-atomic:        (make-atomic-fxbox 0)
                     sse-streams-atomic:            (make-atomic-fxbox 0)
                     sse-deltas-atomic:             (make-atomic-fxbox 0)
                     sse-done-atomic:               (make-atomic-fxbox 0)
                     failovers-atomic:              (make-atomic-fxbox 0)
                     xtenant-rejects-atomic:        (make-atomic-fxbox 0)
                     state-migrations-atomic:       (make-atomic-fxbox 0)
                     state-migration-failures-atomic: (make-atomic-fxbox 0)
                     health-snapshot-atomic:        (make-atomic-box (cons nb 0))
                     last-healthy-atomic:           (make-atomic-fxbox nb)
                     last-sleeping-atomic:          (make-atomic-fxbox 0))))
    (%materialize-router-slots! r)))

(def (cluster-router-stats-alist r)
  (let-values (((policy pver) (cluster-router-policy-snapshot r)))
    (let* ((hsnap (atomic-box-ref (.@ r health-snapshot-atomic) 'acquire))
           (msnap (with-completion-fifo-gate (.@ r mtx)
                    (vector (hash-length (.@ r draining-map))
                            (atomic-box-ref (.@ r pool-version-box))
                            (atomic-box-ref (.@ r evacuations-box))
                            (atomic-box-ref (.@ r registrations-box))
                            (atomic-box-ref (.@ r deregistrations-box))))))
      `((requests                 . ,(cluster-router-counter-ref r 'requests-atomic))
        (affinity-hits            . ,(cluster-router-counter-ref r 'affinity-hits-atomic))
        (spectral-routes          . ,(cluster-router-counter-ref r 'spectral-routes-atomic))
        (sse-streams              . ,(cluster-router-counter-ref r 'sse-streams-atomic))
        (sse-deltas               . ,(cluster-router-counter-ref r 'sse-deltas-atomic))
        (sse-done                 . ,(cluster-router-counter-ref r 'sse-done-atomic))
        (failovers                . ,(cluster-router-counter-ref r 'failovers-atomic))
        (xtenant-rejects          . ,(cluster-router-counter-ref r 'xtenant-rejects-atomic))
        (state-migrations         . ,(cluster-router-counter-ref r 'state-migrations-atomic))
        (state-migration-failures . ,(cluster-router-counter-ref r 'state-migration-failures-atomic))
        (owner-evictions          . ,(cluster-router-counter-ref r 'owner-evictions-atomic))
        (start-epochs             . ,(cluster-router-counter-ref r 'start-epochs-atomic))
        (stop-hooks               . ,(cluster-router-counter-ref r 'stop-hooks-atomic))
        (active-handlers          . ,(cluster-router-counter-ref r 'active-handlers-atomic))
        (healthy-backends         . ,(car hsnap))
        (sleeping-backends        . ,(cdr hsnap))
        (draining-backends        . ,(vector-ref msnap 0))
        (pool-version             . ,(vector-ref msnap 1))
        (proactive-evacuations    . ,(vector-ref msnap 2))
        (node-registrations       . ,(vector-ref msnap 3))
        (node-deregistrations     . ,(vector-ref msnap 4))
        (policy-version           . ,pver)
        (policy-id                . ,(.ref policy 'policy-id))))))
