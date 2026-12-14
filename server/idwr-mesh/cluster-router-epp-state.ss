;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/idwr-mesh/cluster-router-epp-state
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
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-protocol
        :tao3k/kontinuum/server/idwr-mesh/cluster-membership-drain
        :tao3k/kontinuum/server/idwr-mesh/cluster-health-rebalance
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance
        :tao3k/kontinuum/server/idwr-mesh/cluster-rollout-orchestrator
        :tao3k/kontinuum/server/idwr-mesh/cluster-state-snapshot
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-epp-scoring
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address))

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
  (atomic-fxbox-fetch-add! (.@ r active-handlers-atomic) -1 'acquire-release))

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

;; Wait-free atomic health publication synced to legacy compatibility boxes.
(def (cluster-router-update-health-snapshot! r probes)
  (let-values (((healthy sleeping) (cluster-router-count-probe-health probes)))
    (atomic-fxbox-set! (.@ r last-healthy-atomic) healthy 'release)
    (atomic-fxbox-set! (.@ r last-sleeping-atomic) sleeping 'release)
    (set-box! (.@ r last-healthy-box) healthy)
    (set-box! (.@ r last-sleeping-box) sleeping)
    (values healthy sleeping)))

;; Torn-free read of immutable `(policy . policy-version)` snapshot, reconciled
;; with any snapshot restore written to legacy `policy-version-box`.
(def (cluster-router-policy-snapshot r)
  (let* ((snap (unbox (.@ r policy-snapshot-box)))
         (pol  (car snap))
         (ver  (cdr snap))
         (lver (unbox (.@ r policy-version-box))))
    (values pol (if (and (fixnum? lver) (fx> lver ver)) lver ver))))

;; Two-list amortized O(1) FIFO queue helpers for bounded `owner-map` eviction.
(def (%fifo-push! qbox key)
  (let ((q (unbox qbox)))
    (set-box! qbox (cons (car q) (cons key (cdr q))))))

(def (%fifo-pop! qbox)
  (let* ((q    (unbox qbox))
         (head (car q))
         (tail (cdr q)))
    (cond
     ((pair? head)
      (set-box! qbox (cons (cdr head) tail))
      (car head))
     ((pair? tail)
      (let ((rev (reverse tail)))
        (set-box! qbox (cons (cdr rev) '()))
        (car rev)))
     (else #f))))

(def (%evict-one-owner! omap qbox evict-atomic)
  (let lp ()
    (let ((cand (%fifo-pop! qbox)))
      (cond
       ((and cand (hash-key? omap cand))
        (hash-remove! omap cand)
        (atomic-fxbox-fetch-add! evict-atomic 1 'acquire-release)
        #t)
       (cand (lp))
       (else
        (let ((ks (hash-keys omap)))
          (if (pair? ks)
            (begin
              (hash-remove! omap (car ks))
              (atomic-fxbox-fetch-add! evict-atomic 1 'acquire-release)
              #t)
            #f)))))))

;; Native `:std/sync/mutex-guard` bounded FIFO `owner-map` operations.
(def (cluster-router-record-owner! r bearer-tok resp-id bidx)
  (when (and (string? resp-id) (fx> (string-length resp-id) 0))
    (let ((k    (cluster-router-owner-key bearer-tok resp-id))
          (omap (.@ r owner-map))
          (qbox (.@ r owner-fifo-box))
          (cap  (.@ r owner-map-capacity))
          (ev   (.@ r owner-evictions-atomic)))
      (with-completion-fifo-gate (.@ r mtx)
        (if (hash-key? omap k)
          (hash-put! omap k bidx)
          (begin
            (let ev-lp ()
              (when (and (fx>= (hash-length omap) cap)
                         (%evict-one-owner! omap qbox ev))
                (ev-lp)))
            (hash-put! omap k bidx)
            (%fifo-push! qbox k)))))))

(def (cluster-router-lookup-owner r bearer-tok resp-id)
  (if (and (string? resp-id) (fx> (string-length resp-id) 0))
    (let ((k (cluster-router-owner-key bearer-tok resp-id)))
      (with-completion-fifo-gate (.@ r mtx)
        (hash-get (.@ r owner-map) k)))
    #f))

(def (cluster-router-forget-owner! r bearer-tok resp-id)
  (when (and (string? resp-id) (fx> (string-length resp-id) 0))
    (let ((k (cluster-router-owner-key bearer-tok resp-id)))
      (with-completion-fifo-gate (.@ r mtx)
        (hash-remove! (.@ r owner-map) k)))))

(def (cluster-router-owner-count r)
  (with-completion-fifo-gate (.@ r mtx)
    (hash-length (.@ r owner-map))))

;; Serialized torn-free policy reload under native `:std/sync/mutex-guard`.
(def (cluster-router-reload-policy! r path: (p #f) datum: (d #f))
  (with-completion-fifo-gate (.@ r mtx)
    (with-exception-catcher
      (lambda (e) `((ok . #f) (status . 400) (error . ,(with-output-to-string (lambda () (display e))))))
      (lambda ()
        (let* ((snap (unbox (.@ r policy-snapshot-box)))
               (base (car snap))
               (lver (unbox (.@ r policy-version-box)))
               (curv (if (and (fixnum? lver) (fx> lver (cdr snap))) lver (cdr snap)))
               (nxt  (cond
                      ((and (string? p) (fx> (string-length p) 0))
                       (cluster-router-policy-load-file p base))
                      ((hash-table? d)
                       (cluster-router-policy-load-datum d base source: "admin-http"))
                      (else (error "missing_path_or_spec"))))
               (ver  (fx+ curv 1)))
          (set-box! (.@ r policy-snapshot-box) (cons nxt ver))
          (atomic-fxbox-set! (.@ r policy-version-atomic) ver 'release)
          (set-box! (.@ r policy-box) nxt)
          (set-box! (.@ r policy-version-box) ver)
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
      policy-box policy-version-box policy-snapshot-box policy-version-atomic
      handoff-proto-box rr-cursor-box rr-cursor-atomic
      owner-map owner-fifo-box owner-map-capacity owner-evictions-atomic
      lifecycle-atomic start-epochs-atomic stop-hooks-atomic active-handlers-atomic
      requests-atomic affinity-hits-atomic spectral-routes-atomic
      sse-streams-atomic sse-deltas-atomic sse-done-atomic
      failovers-atomic xtenant-rejects-atomic
      state-migrations-atomic state-migration-failures-atomic
      last-healthy-atomic last-sleeping-atomic
      last-healthy-box last-sleeping-box))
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
                     backends-box:                  (box parsed)
                     next-bidx-box:                 (box nb)
                     pool-version-box:              (box 1)
                     membership-proto-box:          (box (cluster-membership-proto-default))
                     health-rebalance-state:        (make-cluster-health-rebalance-state)
                     traffic-gov-state:             (make-cluster-traffic-governance-state)
                     rollout-state:                 (make-cluster-rollout-orchestrator-state)
                     snapshot-state:                (make-cluster-state-snapshot-state p-state-file)
                     draining-map:                  (make-hash-table)
                     drained-map:                   (make-hash-table)
                     evacuations-box:               (box 0)
                     registrations-box:             (box 0)
                     deregistrations-box:           (box 0)
                     admin-token:                   p-admin-token
                     mtx:                           (make-completion-fifo-gate 'cluster-router-epp)
                     running-box:                   (box #f)
                     srv-port-box:                  (box #f)
                     srv-thread-box:                (box #f)
                     policy-box:                    (box policy)
                     policy-version-box:            (box 1)
                     policy-snapshot-box:           (box (cons policy 1))
                     policy-version-atomic:         (make-atomic-fxbox 1)
                     handoff-proto-box:             (box (state-handoff-proto-default))
                     rr-cursor-box:                 (box 0)
                     rr-cursor-atomic:              (make-atomic-fxbox 0)
                     owner-map:                     (make-hash-table)
                     owner-fifo-box:                (box (cons '() '()))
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
                     last-healthy-atomic:           (make-atomic-fxbox nb)
                     last-sleeping-atomic:          (make-atomic-fxbox 0)
                     last-healthy-box:              (box nb)
                     last-sleeping-box:             (box 0))))
    (%materialize-router-slots! r)))

(def (cluster-router-stats-alist r)
  (let-values (((policy pver) (cluster-router-policy-snapshot r)))
    (let* ((ha (atomic-fxbox-ref (.@ r last-healthy-atomic) 'acquire))
           (hb (unbox (.@ r last-healthy-box)))
           (healthy (if (and (fixnum? hb) (not (fx= ha hb))) hb ha)))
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
        (healthy-backends         . ,healthy)
        (sleeping-backends        . ,(cluster-router-counter-ref r 'last-sleeping-atomic))
        (draining-backends        . ,(cluster-router-draining-count r))
        (pool-version             . ,(unbox (.@ r pool-version-box)))
        (proactive-evacuations    . ,(unbox (.@ r evacuations-box)))
        (node-registrations       . ,(unbox (.@ r registrations-box)))
        (node-deregistrations     . ,(unbox (.@ r deregistrations-box)))
        (policy-version           . ,pver)
        (policy-id                . ,(.ref policy 'policy-id))))))
