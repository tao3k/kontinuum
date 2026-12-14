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
  traffic-governance-bump-counter!
  traffic-governance-bump-firewall-reject!
  cluster-traffic-governance-enter-inflight!
  cluster-traffic-governance-leave-inflight!
  traffic-governance-admit-token!
  traffic-governance-step-canary-bresenham!
  traffic-governance-install-canary!
  traffic-governance-install-proto!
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
   canary-acc-box         ;; exact integer in [0, 99], guarded by state-mu
   buckets-tbl            ;; hash-table: tenant-key -> #(milli-tokens last-ms)
   fifo-head              ;; list (oldest at head)
   fifo-tail              ;; list (newest at head, reversed on drain)
   overflow-milli         ;; exact integer in [0, burst * 1000]
   overflow-last-ms       ;; exact integer monotonic ms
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
   firewall-rejects-atom
   legacy-st)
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

;; Exact integer milli-token refill:
;; max_rpm tokens/min = (max_rpm * 1000) / 60000 milli-tokens/ms = max_rpm / 60 milli-tokens/ms.
(def (%refill-milli cur-mt last-ms now-ms burst-mt max-rpm)
  (let* ((dt-ms  (if (> now-ms last-ms) (- now-ms last-ms) 0))
         (gain   (quotient (* dt-ms max-rpm) 60))
         (sum    (+ cur-mt gain)))
    (if (> sum burst-mt) burst-mt sum)))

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
                                               now-ms burst-mt max-rpm)))
                  (if (>= refilled burst-mt)
                    (begin
                      (hash-remove! tbl k)
                      #t)
                    (begin
                      ;; Still actively throttled: preserve in table and rotate to FIFO tail.
                      (%fifo-push! ctrl k)
                      (lp (fx- remaining 1)))))))))))))

(def (%mirror-legacy-boxes! ctrl)
  (let ((st (traffic-governance-ctrl-legacy-st ctrl)))
    (when st
      (let ((proto (atomic-box-ref (traffic-governance-ctrl-proto-atom ctrl)))
            (csnap (atomic-box-ref (traffic-governance-ctrl-canary-snap-atom ctrl))))
        (set-box! (.@ st proto-box) proto)
        (set-box! (.@ st canary-target-box) (vector-ref csnap 1))
        (set-box! (.@ st canary-weight-box) (vector-ref csnap 2))
        (set-box! (.@ st canary-acc-box) (unbox (traffic-governance-ctrl-canary-acc-box ctrl)))
        (set-box! (.@ st inflight-box) (atomic-fxbox-ref (traffic-governance-ctrl-inflight-atom ctrl)))
        (set-box! (.@ st canary-routes-box) (atomic-fxbox-ref (traffic-governance-ctrl-canary-routes-atom ctrl)))
        (set-box! (.@ st stable-routes-box) (atomic-fxbox-ref (traffic-governance-ctrl-stable-routes-atom ctrl)))
        (set-box! (.@ st affinity-pinned-box) (atomic-fxbox-ref (traffic-governance-ctrl-affinity-pinned-atom ctrl)))
        (set-box! (.@ st canary-fallbacks-box) (atomic-fxbox-ref (traffic-governance-ctrl-canary-fallbacks-atom ctrl)))
        (set-box! (.@ st ratelimit-429-box) (atomic-fxbox-ref (traffic-governance-ctrl-ratelimit-atom ctrl)))
        (set-box! (.@ st priority-shed-503-box) (atomic-fxbox-ref (traffic-governance-ctrl-priority-shed-atom ctrl)))
        (set-box! (.@ st critical-admitted-box) (atomic-fxbox-ref (traffic-governance-ctrl-critical-admitted-atom ctrl)))))))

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
                      (box 0)
                      buckets
                      '()
                      '()
                      def-burst
                      now-ms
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
                      (make-atomic-fxbox 0)
                      #f))
         (st        (.o proto-box:            (box def-proto)
                        canary-target-box:    (box "")
                        canary-weight-box:    (box 0)
                        canary-acc-box:       (box 0)
                        tenant-buckets:       buckets
                        inflight-box:         (box 0)
                        canary-routes-box:    (box 0)
                        stable-routes-box:    (box 0)
                        affinity-pinned-box:  (box 0)
                        canary-fallbacks-box: (box 0)
                        ratelimit-429-box:    (box 0)
                        priority-shed-503-box:(box 0)
                        critical-admitted-box:(box 0)
                        gov-ctrl:             ctrl)))
    (set! (traffic-governance-ctrl-legacy-st ctrl) st)
    ;; Eagerly materialize POO slots on the returned state object for lock-free fan-out reads.
    (for-each (lambda (s) (.ref st s))
              '(proto-box canary-target-box canary-weight-box canary-acc-box
                tenant-buckets inflight-box canary-routes-box stable-routes-box
                affinity-pinned-box canary-fallbacks-box ratelimit-429-box
                priority-shed-503-box critical-admitted-box gov-ctrl))
    st))

(def (traffic-governance-state-ctrl r)
  (.@ (.@ r traffic-gov-state) gov-ctrl))

(def (traffic-governance-current-proto r)
  (let* ((st    (.@ r traffic-gov-state))
         (ctrl  (.@ st gov-ctrl))
         (aproto (atomic-box-ref (traffic-governance-ctrl-proto-atom ctrl)))
         (lproto (unbox (.@ st proto-box))))
    ;; Honor external snapshot-restore mutations if legacy proto-box was replaced directly.
    (if (and lproto (not (eq? lproto aproto)))
      (begin
        (atomic-box-set! (traffic-governance-ctrl-proto-atom ctrl) lproto)
        lproto)
      aproto)))

(def (traffic-governance-canary-snapshot r)
  (let* ((st    (.@ r traffic-gov-state))
         (ctrl  (.@ st gov-ctrl))
         (csnap (atomic-box-ref (traffic-governance-ctrl-canary-snap-atom ctrl)))
         (ltgt  (unbox (.@ st canary-target-box)))
         (lw    (unbox (.@ st canary-weight-box))))
    ;; Sync if external cluster-state-snapshot restore replaced legacy canary boxes directly.
    (if (and (string? ltgt) (integer? lw) (exact? lw)
             (or (not (string=? ltgt (vector-ref csnap 1)))
                 (not (= lw (vector-ref csnap 2)))))
      (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
        (let* ((eff-w (if (and (> (string-length ltgt) 0) (>= lw 0) (<= lw +traffic-governance-canary-weight-max+))
                        lw 0))
               (ne    (%atomic-fx-inc! (traffic-governance-ctrl-canary-epoch-atom ctrl)))
               (ns    (vector ne ltgt eff-w)))
          (atomic-box-set! (traffic-governance-ctrl-canary-snap-atom ctrl) ns)
          (set-box! (traffic-governance-ctrl-canary-acc-box ctrl) 0)
          (set-box! (.@ st canary-weight-box) eff-w)
          (set-box! (.@ st canary-acc-box) 0)
          ns))
      csnap)))

(def (traffic-governance-bump-counter! r slot)
  (let ((ctrl (traffic-governance-state-ctrl r))
        (st   (.@ r traffic-gov-state)))
    (let-values (((ab legacy-slot)
                  (case slot
                    ((canary-routes-box)     (values (traffic-governance-ctrl-canary-routes-atom ctrl) 'canary-routes-box))
                    ((stable-routes-box)     (values (traffic-governance-ctrl-stable-routes-atom ctrl) 'stable-routes-box))
                    ((affinity-pinned-box)   (values (traffic-governance-ctrl-affinity-pinned-atom ctrl) 'affinity-pinned-box))
                    ((canary-fallbacks-box)  (values (traffic-governance-ctrl-canary-fallbacks-atom ctrl) 'canary-fallbacks-box))
                    ((ratelimit-429-box)     (values (traffic-governance-ctrl-ratelimit-atom ctrl) 'ratelimit-429-box))
                    ((priority-shed-503-box) (values (traffic-governance-ctrl-priority-shed-atom ctrl) 'priority-shed-503-box))
                    ((critical-admitted-box) (values (traffic-governance-ctrl-critical-admitted-atom ctrl) 'critical-admitted-box))
                    (else                    (values #f #f)))))
      (when ab
        (let ((nv (%atomic-fx-inc! ab)))
          (set-box! (.ref st legacy-slot) nv)
          nv)))))

(def (traffic-governance-bump-firewall-reject! r)
  (%atomic-fx-inc! (traffic-governance-ctrl-firewall-rejects-atom (traffic-governance-state-ctrl r))))

;; Wait-free inflight entry returning previous inflight count.
(def (cluster-traffic-governance-enter-inflight! r)
  (let* ((ctrl (traffic-governance-state-ctrl r))
         (st   (.@ r traffic-gov-state))
         (pre  (atomic-fxbox-fetch-add! (traffic-governance-ctrl-inflight-atom ctrl) 1)))
    (set-box! (.@ st inflight-box) (fx+ pre 1))
    pre))

;; Wait-free saturating inflight exit guaranteed >= 0.
(def (cluster-traffic-governance-leave-inflight! r)
  (let* ((ctrl (traffic-governance-state-ctrl r))
         (st   (.@ r traffic-gov-state))
         (nxt  (%atomic-fx-dec-floor-zero! (traffic-governance-ctrl-inflight-atom ctrl))))
    (set-box! (.@ st inflight-box) nxt)
    nxt))

;; Evaluates per-tenant exact-integer milli-token fairness under per-state mutex-guard:
;;   - Returns 'rate-limited if tenant (or shared overflow bucket) has < 1000 milli-tokens.
;;   - Returns 'priority-shed WITHOUT deducting a token when `would-shed?` is #t.
;;   - Deducts exactly 1000 milli-tokens and returns 'admitted otherwise.
;;   - Never evicts an actively throttled tenant on capacity saturation.
(def (traffic-governance-admit-token! r bearer-tok would-shed? now-ms: (opt-now-ms #f))
  (let* ((ctrl     (traffic-governance-state-ctrl r))
         (proto    (traffic-governance-current-proto r))
         (burst-mt (* (.ref proto 'tenant-cluster-burst) +traffic-governance-token-unit-milli+))
         (max-rpm  (.ref proto 'tenant-cluster-max-rpm))
         (tkey     (if (and (string? bearer-tok) (fx> (string-length bearer-tok) 0))
                     bearer-tok
                     "anonymous"))
         (now-ms   (if (and (integer? opt-now-ms) (exact? opt-now-ms)) opt-now-ms (%now-ms)))
         (unit     +traffic-governance-token-unit-milli+))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((tbl (traffic-governance-ctrl-buckets-tbl ctrl))
             (cap (traffic-governance-ctrl-max-buckets ctrl))
             (cur (hash-get tbl tkey)))
        (cond
         ((vector? cur)
          (let ((refilled (%refill-milli (vector-ref cur 0) (vector-ref cur 1)
                                         now-ms burst-mt max-rpm)))
            (cond
             ((< refilled unit)
              (hash-put! tbl tkey (vector refilled now-ms))
              (traffic-governance-bump-counter! r 'ratelimit-429-box)
              'rate-limited)
             (would-shed?
              ;; Zero token burn on 503 priority load-shed!
              (hash-put! tbl tkey (vector refilled now-ms))
              'priority-shed)
             (else
              (hash-put! tbl tkey (vector (- refilled unit) now-ms))
              'admitted))))
         (else
          (when (fx>= (hash-length tbl) cap)
            (%reclaim-one-full-bucket-locked! ctrl burst-mt max-rpm now-ms))
          (if (fx< (hash-length tbl) cap)
            (begin
              (%fifo-push! ctrl tkey)
              (if would-shed?
                (begin
                  (hash-put! tbl tkey (vector burst-mt now-ms))
                  'priority-shed)
                (begin
                  (hash-put! tbl tkey (vector (- burst-mt unit) now-ms))
                  'admitted)))
            ;; Saturated with actively throttled tenants: charge shared overflow bucket.
            (begin
              (%atomic-fx-inc! (traffic-governance-ctrl-overflow-hits-atom ctrl))
              (let ((ov-ref (%refill-milli (traffic-governance-ctrl-overflow-milli ctrl)
                                           (traffic-governance-ctrl-overflow-last-ms ctrl)
                                           now-ms burst-mt max-rpm)))
                (set! (traffic-governance-ctrl-overflow-last-ms ctrl) now-ms)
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
  (let ((ctrl (traffic-governance-state-ctrl r))
        (st   (.@ r traffic-gov-state)))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((csnap     (atomic-box-ref (traffic-governance-ctrl-canary-snap-atom ctrl)))
             (cur-epoch (vector-ref csnap 0))
             (weight    (vector-ref csnap 2)))
        (if (not (fx= cur-epoch observed-epoch))
          (begin
            (%atomic-fx-inc! (traffic-governance-ctrl-stale-canary-aborts-atom ctrl))
            'stale-epoch)
          (let* ((ab   (traffic-governance-ctrl-canary-acc-box ctrl))
                 (next (+ (unbox ab) weight)))
            (if (>= next +traffic-governance-canary-weight-max+)
              (let ((rem (- next +traffic-governance-canary-weight-max+)))
                (set-box! ab rem)
                (set-box! (.@ st canary-acc-box) rem)
                'canary)
              (begin
                (set-box! ab next)
                (set-box! (.@ st canary-acc-box) next)
                'stable))))))))

;; Atomically installs new canary (target, weight), increments canary-epoch, and resets accumulator.
(def (traffic-governance-install-canary! r tgt weight)
  (let ((ctrl (traffic-governance-state-ctrl r)))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((eff-w  (if (> (string-length tgt) 0) weight 0))
             (ne     (%atomic-fx-inc! (traffic-governance-ctrl-canary-epoch-atom ctrl)))
             (nsnap  (vector ne tgt eff-w)))
        (atomic-box-set! (traffic-governance-ctrl-canary-snap-atom ctrl) nsnap)
        (set-box! (traffic-governance-ctrl-canary-acc-box ctrl) 0)
        (%mirror-legacy-boxes! ctrl)
        nsnap))))

;; Atomically installs validated proto, advances proto-epoch, clamps/resets buckets,
;; and optionally syncs canary weight safely (never activating weight with empty target).
(def (traffic-governance-install-proto! r new-proto
       reset-buckets?: (reset-buckets? #f)
       sync-canary-weight?: (sync-canary-weight? #f))
  (let ((ctrl (traffic-governance-state-ctrl r)))
    (with-completion-fifo-gate (traffic-governance-ctrl-state-mu ctrl)
      (let* ((new-burst-mt (* (.ref new-proto 'tenant-cluster-burst) +traffic-governance-token-unit-milli+))
             (tbl          (traffic-governance-ctrl-buckets-tbl ctrl))
             (new-pe       (%atomic-fx-inc! (traffic-governance-ctrl-proto-epoch-atom ctrl))))
        (atomic-box-set! (traffic-governance-ctrl-proto-atom ctrl) new-proto)
        (if reset-buckets?
          (begin
            (hash-clear! tbl)
            (%fifo-clear! ctrl)
            (set! (traffic-governance-ctrl-overflow-milli ctrl) new-burst-mt)
            (set! (traffic-governance-ctrl-overflow-last-ms ctrl) (%now-ms)))
          (begin
            ;; Clamp existing bucket balances to new burst limit without losing throttled state.
            (hash-for-each
              (lambda (k v)
                (when (and (vector? v) (> (vector-ref v 0) new-burst-mt))
                  (hash-put! tbl k (vector new-burst-mt (vector-ref v 1)))))
              tbl)
            (when (> (traffic-governance-ctrl-overflow-milli ctrl) new-burst-mt)
              (set! (traffic-governance-ctrl-overflow-milli ctrl) new-burst-mt))))
        (when sync-canary-weight?
          (let* ((csnap (atomic-box-ref (traffic-governance-ctrl-canary-snap-atom ctrl)))
                 (tgt   (vector-ref csnap 1))
                 (old-w (vector-ref csnap 2))
                 (req-w (.ref new-proto 'canary-weight-percent))
                 (eff-w (if (> (string-length tgt) 0) req-w 0)))
            (when (not (= eff-w old-w))
              (let ((ne (%atomic-fx-inc! (traffic-governance-ctrl-canary-epoch-atom ctrl))))
                (atomic-box-set! (traffic-governance-ctrl-canary-snap-atom ctrl) (vector ne tgt eff-w))
                (set-box! (traffic-governance-ctrl-canary-acc-box ctrl) 0)))))
        (%mirror-legacy-boxes! ctrl)
        new-pe))))

(def (traffic-governance-telemetry-snapshot r)
  (let* ((ctrl  (traffic-governance-state-ctrl r))
         (csnap (traffic-governance-canary-snapshot r)))
    `((canary-epoch        . ,(vector-ref csnap 0))
      (canary-target       . ,(vector-ref csnap 1))
      (canary-weight-percent . ,(vector-ref csnap 2))
      (proto-epoch         . ,(atomic-fxbox-ref (traffic-governance-ctrl-proto-epoch-atom ctrl)))
      (canary-routes       . ,(atomic-fxbox-ref (traffic-governance-ctrl-canary-routes-atom ctrl)))
      (stable-routes       . ,(atomic-fxbox-ref (traffic-governance-ctrl-stable-routes-atom ctrl)))
      (affinity-pinned     . ,(atomic-fxbox-ref (traffic-governance-ctrl-affinity-pinned-atom ctrl)))
      (canary-fallbacks    . ,(atomic-fxbox-ref (traffic-governance-ctrl-canary-fallbacks-atom ctrl)))
      (ratelimit-429       . ,(atomic-fxbox-ref (traffic-governance-ctrl-ratelimit-atom ctrl)))
      (priority-shed-503   . ,(atomic-fxbox-ref (traffic-governance-ctrl-priority-shed-atom ctrl)))
      (critical-admitted   . ,(atomic-fxbox-ref (traffic-governance-ctrl-critical-admitted-atom ctrl)))
      (active-inflight     . ,(atomic-fxbox-ref (traffic-governance-ctrl-inflight-atom ctrl)))
      (overflow-hits       . ,(atomic-fxbox-ref (traffic-governance-ctrl-overflow-hits-atom ctrl)))
      (stale-canary-aborts . ,(atomic-fxbox-ref (traffic-governance-ctrl-stale-canary-aborts-atom ctrl)))
      (firewall-rejects    . ,(atomic-fxbox-ref (traffic-governance-ctrl-firewall-rejects-atom ctrl)))
      (bucket-count        . ,(hash-length (traffic-governance-ctrl-buckets-tbl ctrl)))
      (max-buckets         . ,(traffic-governance-ctrl-max-buckets ctrl)))))

(def (cluster-traffic-governance-stats-alist r)
  (traffic-governance-telemetry-snapshot r))
