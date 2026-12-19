;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   ClusterTrafficGovernanceState
;;;
;;; Per-state native `:std/sync/atomic` and `:std/sync/mutex-guard` controller
;;; for Cluster Traffic Governance:
;;;   - Wait-free saturating floor-at-zero inflight tracking & O(1) telemetry.
;;;   - Exact-integer milli-token bounded FIFO fairness buckets with lossless
;;;     reclamation of fully refilled oldest entries and shared overflow bucket
;;;     fallback (zero eviction of actively throttled tenants).
;;;   - Zero token burn on HTTP 503 priority load-shedding.
;;;   - Atomic immutable canary snapshots with monotonic epochs and epoch-fenced
;;;     Bresenham accumulator transitions.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO custom fan-out wrappers, ZERO C/FFI, strictly typed.

(export
  make-cluster-traffic-governance-state
  traffic-governance-state-ctrl
  traffic-governance-current-proto
  traffic-governance-canary-snapshot
  traffic-governance-canary-acc
  traffic-governance-bump-counter!
  traffic-governance-bump-firewall-reject!
  cluster-traffic-governance-enter-inflight!
  cluster-traffic-governance-leave-inflight!
  traffic-governance-admit-token!
  traffic-governance-step-canary-bresenham!
  traffic-governance-install-canary!
  traffic-governance-install-proto!
  traffic-governance-update-proto!
  traffic-governance-telemetry-snapshot
  cluster-traffic-governance-stats-alist)

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .o .@ .ref)
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance-codec
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(declare (block) (standard-bindings) (extended-bindings))

(defstruct traffic-governance-ctrl
  (state-mu
   max-buckets
   proto-atom
   canary-snap-atom       ;; immutable #(epoch target weight)
   proto-epoch-atom
   canary-epoch-atom
   canary-acc-atom        ;; atomic exact integer in [0, 99], mutated under state-mu
   buckets-tbl            ;; hash-table: tenant-key -> #(milli-tokens last-ms)
   fifo-head              ;; list (oldest at head)
   fifo-tail              ;; list (newest at head, reversed on drain)
   overflow-milli         ;; exact integer in [0, burst * 1000]
   overflow-last-ms       ;; exact integer monotonic ms
   overflow-rem           ;; exact integer remainder in [0, 59] (zero sub-ms refill loss)
   inflight-atom
   canary-routes-atom
   stable-routes-atom
   affinity-pinned-atom
   canary-fallbacks-atom
   ratelimit-atom
   priority-shed-atom
   critical-admitted-atom
   overflow-hits-atom
   stale-canary-aborts-atom
   firewall-rejects-atom)
  transparent: #f)

(def (%now-ms)
  (inexact->exact (floor (* 1000.0 (host-clock-now-s)))))

(def (%atomic-fx-inc! ab)
  (fx+ (atomic-fxbox-fetch-add! ab 1) 1))

;; Wait-free saturating decrement: guaranteed >= 0 even under spurious leave calls.
(def (%atomic-fx-dec-floor-zero! ab)
  (let lp ()
    (let* ((cur (atomic-fxbox-ref ab))
           (nxt (if (fx> cur 0) (fx- cur 1) 0)))
      (if (fx= (atomic-fxbox-compare-and-swap! ab cur nxt) cur)
        nxt
        (lp)))))

;; Exact integer milli-token refill with zero sub-millisecond remainder loss:
;; max_rpm tokens/min = (max_rpm * 1000) / 60000 milli-tokens/ms = max_rpm / 60 milli-tokens/ms.
;; Preserves monotonic `last-ms` (never moves backwards) and exact mod-60 remainder.
(def (%refill-milli-exact cur-mt last-ms cur-rem now-ms burst-mt max-rpm)
  (if (<= now-ms last-ms)
    (values (if (> cur-mt burst-mt) burst-mt cur-mt) last-ms cur-rem)
    (let* ((dt-ms  (- now-ms last-ms))
           (num    (+ (* dt-ms max-rpm) cur-rem))
           (gain   (quotient num 60))
           (rem    (remainder num 60))
           (sum    (+ cur-mt gain)))
      (if (>= sum burst-mt)
        (values burst-mt now-ms 0)
        (values sum now-ms rem)))))

(def (%refill-milli cur-mt last-ms now-ms burst-mt max-rpm (cur-rem 0))
  (let-values (((val _ms _rem) (%refill-milli-exact cur-mt last-ms cur-rem now-ms burst-mt max-rpm)))
    val))

(def (%entry-rem entry)
  (if (and (vector? entry) (fx>= (vector-length entry) 3))
    (vector-ref entry 2)
    0))

(def (%fifo-push! ctrl key)
  (set! (traffic-governance-ctrl-fifo-tail ctrl)
        (cons key (traffic-governance-ctrl-fifo-tail ctrl))))

(def (%fifo-clear! ctrl)
  (set! (traffic-governance-ctrl-fifo-head ctrl) '())
  (set! (traffic-governance-ctrl-fifo-tail ctrl) '()))

(def (%fifo-pop! ctrl)
  (let ((hd (traffic-governance-ctrl-fifo-head ctrl)))
    (if (pair? hd)
      (begin
        (set! (traffic-governance-ctrl-fifo-head ctrl) (cdr hd))
        (car hd))
      (let ((tl (traffic-governance-ctrl-fifo-tail ctrl)))
        (if (pair? tl)
          (let ((rev (reverse tl)))
            (set! (traffic-governance-ctrl-fifo-tail ctrl) '())
            (set! (traffic-governance-ctrl-fifo-head ctrl) (cdr rev))
            (car rev))
          #f)))))

;; Probes up to `budget` oldest FIFO entries under state-mu and reclaims at most ONE
;; entry ONLY if it has already refilled to >= burst-mt (100% lossless; never evicts
;; an actively throttled tenant).
(def (%reclaim-one-full-bucket-locked! ctrl burst-mt max-rpm now-ms)
  (let ((tbl (traffic-governance-ctrl-buckets-tbl ctrl)))
    (let lp ((remaining 4))
      (if (fx<= remaining 0)
        #f
        (let ((k (%fifo-pop! ctrl)))
          (if (not k)
            #f
            (let ((entry (hash-get tbl k)))
              (if (not (vector? entry))
                ;; Stale queue entry already removed; continue probing.
                (lp (fx- remaining 1))
                (let ((refilled (%refill-milli (vector-ref entry 0)
                                               (vector-ref entry 1)
                                               now-ms burst-mt max-rpm
                                               (%entry-rem entry))))
                  (if (>= refilled burst-mt)
                    (begin
                      (hash-remove! tbl k)
                      #t)
                    (begin
                      ;; Still actively throttled: preserve in table and rotate to FIFO tail.
                      (%fifo-push! ctrl k)
                      (lp (fx- remaining 1)))))))))))))

(def (make-cluster-traffic-governance-state max-buckets: (max-buckets +traffic-governance-default-max-buckets+))
  (let* ((cap       (if (and (fixnum? max-buckets) (fx> max-buckets 0))
                      max-buckets
                      +traffic-governance-default-max-buckets+))
         (def-proto (cluster-traffic-governance-proto-default))
         (def-burst (* (.ref def-proto 'tenant-cluster-burst) +traffic-governance-token-unit-milli+))
         (buckets   (make-hash-table))
         (now-ms    (%now-ms))
         (ctrl      (make-traffic-governance-ctrl
                      (make-completion-fifo-gate 'cluster-traffic-governance-state)
                      cap
                      (make-atomic-box def-proto)
                      (make-atomic-box (vector 1 "" 0))
                      (make-atomic-fxbox 1)
                      (make-atomic-fxbox 1)
                      (make-atomic-fxbox 0)
                      buckets
                      '()
                      '()
                      def-burst
                      now-ms
                      0
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)
                      (make-atomic-fxbox 0)))
         (st        (.o tenant-buckets: buckets
                        gov-ctrl:       ctrl)))
    ;; Eagerly materialize POO slots on the returned state object for lock-free fan-out reads.
    (.@ st tenant-buckets)
    (.@ st gov-ctrl)
    st))

(def (traffic-governance-state-ctrl r)
  (.@ (.@ r traffic-gov-state) gov-ctrl))

(def (traffic-governance-current-proto r)
  (atomic-box-ref (traffic-governance-ctrl-proto-atom (traffic-governance-state-ctrl r))))

(def (traffic-governance-canary-snapshot r)
  (atomic-box-ref (traffic-governance-ctrl-canary-snap-atom (traffic-governance-state-ctrl r))))

(def (traffic-governance-canary-acc r)
  (atomic-fxbox-ref (traffic-governance-ctrl-canary-acc-atom (traffic-governance-state-ctrl r))))

(def (traffic-governance-bump-counter! r slot)
  (let* ((ctrl (traffic-governance-state-ctrl r))
         (ab   (case slot
                 ((canary-routes-box)     (traffic-governance-ctrl-canary-routes-atom ctrl))
                 ((stable-routes-box)     (traffic-governance-ctrl-stable-routes-atom ctrl))
                 ((affinity-pinned-box)   (traffic-governance-ctrl-affinity-pinned-atom ctrl))
                 ((canary-fallbacks-box)  (traffic-governance-ctrl-canary-fallbacks-atom ctrl))
                 ((ratelimit-429-box)     (traffic-governance-ctrl-ratelimit-atom ctrl))
                 ((priority-shed-503-box) (traffic-governance-ctrl-priority-shed-atom ctrl))
                 ((critical-admitted-box) (traffic-governance-ctrl-critical-admitted-atom ctrl))
                 (else                    #f))))
    (when ab
      (%atomic-fx-inc! ab))))

(def (traffic-governance-bump-firewall-reject! r)
  (%atomic-fx-inc! (traffic-governance-ctrl-firewall-rejects-atom (traffic-governance-state-ctrl r))))

;; Wait-free inflight entry returning previous inflight count.
(def (cluster-traffic-governance-enter-inflight! r)
  (atomic-fxbox-fetch-add! (traffic-governance-ctrl-inflight-atom (traffic-governance-state-ctrl r)) 1))

;; Wait-free saturating inflight exit guaranteed >= 0.
(def (cluster-traffic-governance-leave-inflight! r)
  (%atomic-fx-dec-floor-zero! (traffic-governance-ctrl-inflight-atom (traffic-governance-state-ctrl r))))

;; Evaluates per-tenant exact-integer milli-token fairness under per-state mutex-guard:
;;   - Returns 'rate-limited if tenant (or shared overflow bucket) has < 1000 milli-tokens.
;;   - Returns 'priority-shed WITHOUT deducting a token when `would-shed?` is #t.
;;   - Deducts exactly 1000 milli-tokens and returns 'admitted otherwise.
;;   - Never evicts an actively throttled tenant on capacity saturation.
(def (traffic-governance-admit-token! r bearer-tok would-shed? now-ms: (opt-now-ms #f))
  (let* ((ctrl     (traffic-governance-state-ctrl r))
         (tkey     (if (and (string? bearer-tok) (fx> (string-length bearer-tok) 0))
                     bearer-tok
                     "anonymous"))
         (unit     +traffic-governance-token-unit-milli+))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((now-ms   (if (and (integer? opt-now-ms) (exact? opt-now-ms)) opt-now-ms (%now-ms)))
             (proto    (atomic-box-ref (traffic-governance-ctrl-proto-atom ctrl)))
             (burst-mt (* (.ref proto 'tenant-cluster-burst) +traffic-governance-token-unit-milli+))
             (max-rpm  (.ref proto 'tenant-cluster-max-rpm))
             (tbl      (traffic-governance-ctrl-buckets-tbl ctrl))
             (cap      (traffic-governance-ctrl-max-buckets ctrl))
             (cur      (hash-get tbl tkey)))
        (cond
         ((vector? cur)
          (let-values (((refilled next-ms next-rem)
                        (%refill-milli-exact (vector-ref cur 0) (vector-ref cur 1) (%entry-rem cur)
                                             now-ms burst-mt max-rpm)))
            (cond
             ((< refilled unit)
              (hash-put! tbl tkey (vector refilled next-ms next-rem))
              (traffic-governance-bump-counter! r 'ratelimit-429-box)
              'rate-limited)
             (would-shed?
              ;; Zero token burn on 503 priority load-shed!
              (hash-put! tbl tkey (vector refilled next-ms next-rem))
              'priority-shed)
             (else
              (hash-put! tbl tkey (vector (- refilled unit) next-ms next-rem))
              'admitted))))
         (else
          (when (fx>= (hash-length tbl) cap)
            (%reclaim-one-full-bucket-locked! ctrl burst-mt max-rpm now-ms))
          (if (fx< (hash-length tbl) cap)
            (begin
              (%fifo-push! ctrl tkey)
              (if would-shed?
                (begin
                  (hash-put! tbl tkey (vector burst-mt now-ms 0))
                  'priority-shed)
                (begin
                  (hash-put! tbl tkey (vector (- burst-mt unit) now-ms 0))
                  'admitted)))
            ;; Saturated with actively throttled tenants: charge shared overflow bucket.
            (begin
              (%atomic-fx-inc! (traffic-governance-ctrl-overflow-hits-atom ctrl))
              (let-values (((ov-ref ov-ms ov-rem)
                            (%refill-milli-exact (traffic-governance-ctrl-overflow-milli ctrl)
                                                 (traffic-governance-ctrl-overflow-last-ms ctrl)
                                                 (traffic-governance-ctrl-overflow-rem ctrl)
                                                 now-ms burst-mt max-rpm)))
                (set! (traffic-governance-ctrl-overflow-last-ms ctrl) ov-ms)
                (set! (traffic-governance-ctrl-overflow-rem ctrl) ov-rem)
                (cond
                 ((< ov-ref unit)
                  (set! (traffic-governance-ctrl-overflow-milli ctrl) ov-ref)
                  (traffic-governance-bump-counter! r 'ratelimit-429-box)
                  'rate-limited)
                 (would-shed?
                  (set! (traffic-governance-ctrl-overflow-milli ctrl) ov-ref)
                  'priority-shed)
                 (else
                  (set! (traffic-governance-ctrl-overflow-milli ctrl) (- ov-ref unit))
                  'admitted)))))))))))

;; Epoch-fenced Bresenham accumulator step: returns 'canary, 'stable, or 'stale-epoch.
(def (traffic-governance-step-canary-bresenham! r observed-epoch)
  (let ((ctrl (traffic-governance-state-ctrl r)))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((csnap     (atomic-box-ref (traffic-governance-ctrl-canary-snap-atom ctrl)))
             (cur-epoch (vector-ref csnap 0))
             (weight    (vector-ref csnap 2)))
        (if (not (fx= cur-epoch observed-epoch))
          (begin
            (%atomic-fx-inc! (traffic-governance-ctrl-stale-canary-aborts-atom ctrl))
            'stale-epoch)
          (let* ((ab   (traffic-governance-ctrl-canary-acc-atom ctrl))
                 (next (+ (atomic-fxbox-ref ab) weight)))
            (if (>= next +traffic-governance-canary-weight-max+)
              (let ((rem (- next +traffic-governance-canary-weight-max+)))
                (atomic-fxbox-set! ab rem)
                'canary)
              (begin
                (atomic-fxbox-set! ab next)
                'stable))))))))

;; Atomically installs new canary (target, weight), increments canary-epoch, and resets accumulator.
(def (traffic-governance-install-canary! r tgt weight)
  (let ((ctrl (traffic-governance-state-ctrl r)))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((clamped-w (if (fixnum? weight)
                          (fxmax 0 (fxmin +traffic-governance-canary-weight-max+ weight))
                          0))
             (eff-w  (if (and (string? tgt) (fx> (string-length tgt) 0)) clamped-w 0))
             (ne     (%atomic-fx-inc! (traffic-governance-ctrl-canary-epoch-atom ctrl)))
             (nsnap  (vector ne tgt eff-w)))
        (atomic-fxbox-set! (traffic-governance-ctrl-canary-acc-atom ctrl) 0 (memory-order release))
        (atomic-box-set! (traffic-governance-ctrl-canary-snap-atom ctrl) nsnap (memory-order release))
        nsnap))))

(def (%traffic-governance-install-proto-locked! ctrl new-proto reset-buckets? sync-canary-weight?)
  (let* ((new-burst-mt (* (.ref new-proto 'tenant-cluster-burst) +traffic-governance-token-unit-milli+))
         (tbl          (traffic-governance-ctrl-buckets-tbl ctrl))
         (new-pe       (%atomic-fx-inc! (traffic-governance-ctrl-proto-epoch-atom ctrl))))
    (atomic-box-set! (traffic-governance-ctrl-proto-atom ctrl) new-proto)
    (if reset-buckets?
      (begin
        (hash-clear! tbl)
        (%fifo-clear! ctrl)
        (set! (traffic-governance-ctrl-overflow-milli ctrl) new-burst-mt)
        (set! (traffic-governance-ctrl-overflow-last-ms ctrl) (%now-ms))
        (set! (traffic-governance-ctrl-overflow-rem ctrl) 0))
      (begin
        ;; Clamp existing bucket balances to new burst limit without losing throttled state.
        (hash-for-each
          (lambda (k v)
            (when (and (vector? v) (> (vector-ref v 0) new-burst-mt))
              (hash-put! tbl k (vector new-burst-mt (vector-ref v 1) 0))))
          tbl)
        (when (> (traffic-governance-ctrl-overflow-milli ctrl) new-burst-mt)
          (set! (traffic-governance-ctrl-overflow-milli ctrl) new-burst-mt)
          (set! (traffic-governance-ctrl-overflow-rem ctrl) 0))))
    (when sync-canary-weight?
      (let* ((csnap (atomic-box-ref (traffic-governance-ctrl-canary-snap-atom ctrl)))
             (tgt   (vector-ref csnap 1))
             (old-w (vector-ref csnap 2))
             (req-w (.ref new-proto 'canary-weight-percent))
             (clamped-w (if (fixnum? req-w)
                          (fxmax 0 (fxmin +traffic-governance-canary-weight-max+ req-w))
                          0))
             (eff-w (if (and (string? tgt) (fx> (string-length tgt) 0)) clamped-w 0)))
        (when (not (= eff-w old-w))
          (let ((ne (%atomic-fx-inc! (traffic-governance-ctrl-canary-epoch-atom ctrl))))
            (atomic-fxbox-set! (traffic-governance-ctrl-canary-acc-atom ctrl) 0 (memory-order release))
            (atomic-box-set! (traffic-governance-ctrl-canary-snap-atom ctrl) (vector ne tgt eff-w) (memory-order release))))))
    new-pe))

;; Atomically installs validated proto, advances proto-epoch, clamps/resets buckets,
;; and optionally syncs canary weight safely (never activating weight with empty target).
(def (traffic-governance-install-proto! r new-proto
       reset-buckets?: (reset-buckets? #f)
       sync-canary-weight?: (sync-canary-weight? #f))
  (let ((ctrl (traffic-governance-state-ctrl r)))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (%traffic-governance-install-proto-locked! ctrl new-proto reset-buckets? sync-canary-weight?))))

;; Atomic read-modify-install under `state-mu` preventing lost updates across
;; concurrent partial reloads (`datum:` / `path:`) merging against current proto.
(def (traffic-governance-update-proto! r build-next-fn
       reset-buckets?: (reset-buckets? #f)
       sync-canary-weight?: (sync-canary-weight? #f))
  (let ((ctrl (traffic-governance-state-ctrl r)))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((base (atomic-box-ref (traffic-governance-ctrl-proto-atom ctrl)))
             (nxt  (build-next-fn base))
             (ep   (%traffic-governance-install-proto-locked! ctrl nxt reset-buckets? sync-canary-weight?)))
        (values ep nxt)))))

(def (traffic-governance-telemetry-snapshot r)
  (let ((ctrl (traffic-governance-state-ctrl r)))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((csnap (atomic-box-ref (traffic-governance-ctrl-canary-snap-atom ctrl) (memory-order acquire)))
             (bcnt  (hash-length (traffic-governance-ctrl-buckets-tbl ctrl))))
        `((canary-epoch        . ,(vector-ref csnap 0))
          (canary-target       . ,(vector-ref csnap 1))
          (canary-weight-percent . ,(vector-ref csnap 2))
          (proto-epoch         . ,(atomic-fxbox-ref (traffic-governance-ctrl-proto-epoch-atom ctrl) (memory-order acquire)))
          (canary-routes       . ,(atomic-fxbox-ref (traffic-governance-ctrl-canary-routes-atom ctrl) (memory-order acquire)))
          (stable-routes       . ,(atomic-fxbox-ref (traffic-governance-ctrl-stable-routes-atom ctrl) (memory-order acquire)))
          (affinity-pinned     . ,(atomic-fxbox-ref (traffic-governance-ctrl-affinity-pinned-atom ctrl) (memory-order acquire)))
          (canary-fallbacks    . ,(atomic-fxbox-ref (traffic-governance-ctrl-canary-fallbacks-atom ctrl) (memory-order acquire)))
          (ratelimit-429       . ,(atomic-fxbox-ref (traffic-governance-ctrl-ratelimit-atom ctrl) (memory-order acquire)))
          (priority-shed-503   . ,(atomic-fxbox-ref (traffic-governance-ctrl-priority-shed-atom ctrl) (memory-order acquire)))
          (critical-admitted   . ,(atomic-fxbox-ref (traffic-governance-ctrl-critical-admitted-atom ctrl) (memory-order acquire)))
          (active-inflight     . ,(atomic-fxbox-ref (traffic-governance-ctrl-inflight-atom ctrl) (memory-order acquire)))
          (overflow-hits       . ,(atomic-fxbox-ref (traffic-governance-ctrl-overflow-hits-atom ctrl) (memory-order acquire)))
          (stale-canary-aborts . ,(atomic-fxbox-ref (traffic-governance-ctrl-stale-canary-aborts-atom ctrl) (memory-order acquire)))
          (firewall-rejects    . ,(atomic-fxbox-ref (traffic-governance-ctrl-firewall-rejects-atom ctrl) (memory-order acquire)))
          (bucket-count        . ,bcnt)
          (max-buckets         . ,(traffic-governance-ctrl-max-buckets ctrl)))))))

(def (cluster-traffic-governance-stats-alist r)
  (traffic-governance-telemetry-snapshot r))
