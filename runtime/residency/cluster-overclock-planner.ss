;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: Cluster Host-Yield Offload Planner &
;;; Federated Unified-Memory Overclock Pool (`runtime/residency/cluster-overclock-planner.ss`).
;;;
;;; Pure domain module (ZERO `server/` imports, ZERO HTTP/socket coupling):
;;;   - Uses live `:gerbil-ascent` Semi-Naive Datalog with stratified negation (`not`)
;;;     to combine local bi-temporal `safe_evict` / `trigger_prefetch` plans with
;;;     peer host-safe headroom (`H_safe_peer`) and anti-negative-ROI pull eligibility.
;;;   - Backed by Lean 4 Theorems 17–18 (`C4LazyExpertOverclockSafety.lean`) and
;;;     CBMC-verified C11 overflow-safe admission & federated headroom primitives.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :gerbil-ascent/program/api
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime)

(export (struct-out cluster-peer-capacity)
        (struct-out cluster-offload-plan)
        peer-can-accept-offload?
        compute-cluster-safe-headroom
        ascent-plan-cluster-offload)

;;; =========================================================================
;;; 1. Pure Cluster Peer Capacity & Federated Overclock Headroom Primitives
;;; =========================================================================

(defstruct cluster-peer-capacity
  ((node-id             : :string)
   (safe-headroom-bytes : :integer)
   (vm-pressure-level   : :fixnum))
  final: #t
  id: tao3k/kontinuum#cluster-peer-capacity)

(defstruct cluster-offload-plan
  ((offload-to-peer             : :list)   ;; list of `(expert-id . peer-node-id)`
   (pull-from-warm-peer         : :list)   ;; list of `(expert-id . peer-node-id)`
   (reclaim-cold-local          : :list)   ;; list of `expert-id`
   (cluster-safe-headroom-bytes : :integer)
   (healthy-peer-count          : :fixnum)
   (edb-row-count               : :fixnum))
  final: #t
  id: tao3k/kontinuum#cluster-offload-plan)

;; CBMC-verified admission gate (Lean 4 Theorem 17):
;; Peer accepts offload iff `vm-pressure == 0`, `expert-bytes > 0`, and `peer-safe >= expert-bytes`.
(def (peer-can-accept-offload? (peer-safe-headroom : :integer)
                               (peer-vm-pressure : :fixnum)
                               (expert-bytes : :integer))
  => :boolean
  (and (>= peer-safe-headroom 0)
       (>= expert-bytes 0)
       (fx= (:- (lazy-cluster-peer-can-accept-offload
                  peer-safe-headroom peer-vm-pressure expert-bytes)
                :fixnum)
            1)))

;; Fail-closed peer deduplication by `node-id` (`RT-82`): merges duplicate gossip entries
;; conservatively via `max(vm-pressure)` and `min(safe-headroom)` so duplicate healthy
;; reports NEVER inflate cluster headroom and any critical report disqualifies the peer.
(def (%dedup-peers-fail-closed (peers : :list)) => :list
  (let ((order '())
        (tbl   (make-hash-table)))
    (for-each
      (lambda (raw)
        (let* ((p   (:- raw cluster-peer-capacity))
               (nid (cluster-peer-capacity-node-id p))
               (hs  (max 0 (cluster-peer-capacity-safe-headroom-bytes p)))
               (pr  (cluster-peer-capacity-vm-pressure-level p))
               (cur (hash-get tbl nid)))
          (if cur
            (hash-put! tbl nid
                       (make-cluster-peer-capacity
                         nid
                         (min (cluster-peer-capacity-safe-headroom-bytes cur) hs)
                         (fxmax (cluster-peer-capacity-vm-pressure-level cur) pr)))
            (begin
              (hash-put! tbl nid (make-cluster-peer-capacity nid hs pr))
              (set! order (cons nid order))))))
      peers)
    (map (lambda (nid) (hash-get tbl nid)) (reverse order))))

;; Overflow-safe federated unified-memory overclock pool (Lean 4 Theorem 18):
;; Sums local safe headroom with deduplicated healthy (`vm-pressure == 0`) peer safe headrooms.
(def (compute-cluster-safe-headroom (local-safe-headroom : :integer)
                                    (peers : :list))
  => :integer
  (let lp ((rest (%dedup-peers-fail-closed peers)) (acc (max 0 local-safe-headroom)))
    (if (null? rest)
      acc
      (let ((p (:- (car rest) cluster-peer-capacity)))
        (lp (cdr rest)
            (if (and (fx= (cluster-peer-capacity-vm-pressure-level p) 0)
                     (> (cluster-peer-capacity-safe-headroom-bytes p) 0))
              (:- (lazy-cluster-total-safe-headroom
                    acc (cluster-peer-capacity-safe-headroom-bytes p))
                  :integer)
              acc))))))

;;; =========================================================================
;;; 2. Live `:gerbil-ascent` Semi-Naive Datalog Cluster Offload Program
;;; =========================================================================

(def (%make-cluster-offload-program)
  (relational-program
   ;; Base EDB relations
   (relation safe_evict_expert (exp) '())
   (relation prefetch_expert (exp) '())
   (relation must_pin_expert (exp) '())
   (relation healthy_peer (peer) '())
   (relation critical_peer (peer) '())
   (relation peer_warm_expert (exp peer) '())
   (relation peer_pull_roi_ok (exp peer) '())

   ;; Derived IDB relations (stratified negation enforces Lean 4 Thm 17)
   (relation offload_candidate (exp peer))
   (relation has_offload_peer (exp))
   (relation reclaim_cold_local (exp))
   (relation pull_candidate (exp peer))

   ;; 1. Yielding non-pinned experts eligible for offload to any healthy peer
   (rule (offload_candidate ?e ?p)
     (safe_evict_expert ?e)
     (healthy_peer ?p)
     (not (must_pin_expert ?e)))

   (rule (has_offload_peer ?e)
     (offload_candidate ?e ?p))

   ;; 2. Yielding experts with NO healthy peer fall back to local 3-segment MADV_DONTNEED
   (rule (reclaim_cold_local ?e)
     (safe_evict_expert ?e)
     (not (must_pin_expert ?e))
     (not (has_offload_peer ?e)))

   ;; 3. Prefetch experts already warm on a non-critical peer AND passing anti-negative-ROI gate
   (rule (pull_candidate ?e ?p)
     (prefetch_expert ?e)
     (peer_warm_expert ?e ?p)
     (peer_pull_roi_ok ?e ?p)
     (not (critical_peer ?p)))

   (limits 2048 16384 65536)))

(def %cluster-ascent-mu (make-completion-fifo-gate 'kont-cluster-offload-ascent))
(def %cluster-ascent-prog-b (make-atomic-box #f))

(def (%get-cluster-offload-program)
  (or (atomic-box-ref %cluster-ascent-prog-b 'acquire)
      (with-completion-fifo-gate %cluster-ascent-mu
        (or (atomic-box-ref %cluster-ascent-prog-b 'acquire)
            (let ((prog (%make-cluster-offload-program)))
              (atomic-box-set! %cluster-ascent-prog-b prog 'release)
              prog)))))

(def (%dedup-list xs)
  (let ((seen (make-hash-table)))
    (let lp ((rest xs) (acc '()))
      (if (null? rest)
        (reverse acc)
        (let ((x (car rest)))
          (if (or (not x) (hash-key? seen x))
            (lp (cdr rest) acc)
            (begin
              (hash-put! seen x #t)
              (lp (cdr rest) (cons x acc)))))))))

;; Select the peer with the largest remaining safe headroom (`>= expert-bytes`).
(def (%pick-best-peer (peer-ids : :list) (rem-tbl : :t) (expert-bytes : :integer))
  (let lp ((rest peer-ids) (best-id #f) (best-rem -1))
    (if (null? rest)
      best-id
      (let* ((pid (car rest))
             (rem (or (hash-get rem-tbl pid) 0)))
        (if (and (>= rem expert-bytes) (> rem best-rem))
          (lp (cdr rest) pid rem)
          (lp (cdr rest) best-id best-rem))))))

;; Plan cluster host-yield offload and warm-peer pulls using live `:gerbil-ascent`
;; Datalog + capacity-preserving peer headroom packing (Lean 4 Theorems 17–18).
;;
;; Arguments:
;;   - `local-safe-headroom`: local `H_safe(t)` in bytes
;;   - `expert-bytes`:        per-expert physical byte footprint
;;   - `safe-evict-ids`:      yielding expert symbols from `causal-expert-trigger-report`
;;   - `trigger-prefetch-ids`: causally active non-floor expert symbols to prefetch
;;   - `must-pin-ids`:        immutable `AnchorFloor ∪ pinned` symbols (defense-in-depth)
;;   - `peers`:               list of `cluster-peer-capacity` structs
;;   - `peer-warm-pairs`:     ordered list of `(expert-id . peer-node-id)` already warm on peers
;;   - `roi-ok-pairs`:        list of `(expert-id . peer-node-id)` passing anti-negative-ROI check
(def (ascent-plan-cluster-offload (local-safe-headroom : :integer)
                                  (expert-bytes : :integer)
                                  (safe-evict-ids : :list)
                                  (trigger-prefetch-ids : :list)
                                  (must-pin-ids : :list)
                                  (peers : :list)
                                  (peer-warm-pairs : :list := '())
                                  (roi-ok-pairs : :list := '()))
  => cluster-offload-plan
  (let* ((key->num (make-hash-table))
         (num->key (make-hash-table))
         (next-id  1)
         (intern!
          (lambda (k)
            (or (hash-get key->num k)
                (let ((n next-id))
                  (set! next-id (fx+ n 1))
                  (hash-put! key->num k n)
                  (hash-put! num->key n k)
                  n))))
         (rem-tbl  (make-hash-table))
         (dedup-peers (%dedup-peers-fail-closed peers))
         (critical-peers
          (let lp ((ps dedup-peers) (acc '()))
            (if (null? ps)
              (reverse acc)
              (let ((p (:- (car ps) cluster-peer-capacity)))
                (if (fx>= (cluster-peer-capacity-vm-pressure-level p) 2)
                  (lp (cdr ps) (cons (cluster-peer-capacity-node-id p) acc))
                  (lp (cdr ps) acc))))))
         (healthy-peers
          (let lp ((ps dedup-peers) (acc '()))
            (if (null? ps)
              (reverse acc)
              (let* ((p   (:- (car ps) cluster-peer-capacity))
                     (nid (cluster-peer-capacity-node-id p))
                     (hs  (cluster-peer-capacity-safe-headroom-bytes p))
                     (pr  (cluster-peer-capacity-vm-pressure-level p)))
                (if (peer-can-accept-offload? hs pr expert-bytes)
                  (begin
                    (hash-put! rem-tbl nid hs)
                    (lp (cdr ps) (cons nid acc)))
                  (lp (cdr ps) acc))))))
         (evict-rows   (map (lambda (s) (list (intern! s))) safe-evict-ids))
         (pref-rows    (map (lambda (s) (list (intern! s))) trigger-prefetch-ids))
         (pin-rows     (map (lambda (s) (list (intern! s))) must-pin-ids))
         (peer-rows    (map (lambda (nid) (list (intern! nid))) healthy-peers))
         (crit-rows    (map (lambda (nid) (list (intern! nid))) critical-peers))
         (warm-rows    (map (lambda (pr) (list (intern! (car pr)) (intern! (cdr pr)))) peer-warm-pairs))
         (roi-rows     (map (lambda (pr) (list (intern! (car pr)) (intern! (cdr pr)))) roi-ok-pairs))
         (edb-cnt      (fx+ (length evict-rows) (length pref-rows) (length pin-rows)
                            (length peer-rows) (length crit-rows) (length warm-rows) (length roi-rows)))
         (prog         (%get-cluster-offload-program))
         (sess         (relational-open-program-session prog)))
    (relational-program-transaction!
      sess
      `((safe_evict_expert . ,evict-rows)
        (prefetch_expert   . ,pref-rows)
        (must_pin_expert   . ,pin-rows)
        (healthy_peer      . ,peer-rows)
        (critical_peer     . ,crit-rows)
        (peer_warm_expert  . ,warm-rows)
        (peer_pull_roi_ok  . ,roi-rows)))
    (let* ((res       (relational-program-session-run sess))
           (off-rows  (relational-program-query res 'offload_candidate))
           (cold-rows (relational-program-query res 'reclaim_cold_local))
           (pull-rows (relational-program-query res 'pull_candidate))
           ;; Map each expert -> list of Datalog-approved offload peer IDs
           (cand-map  (make-hash-table-eq))
           (pull-set  (make-hash-table))
           (cold-list (%dedup-list
                        (map (lambda (r) (hash-get num->key (:- (car r) :fixnum))) cold-rows)))
           (off-assign '())
           (extra-cold '()))
      (for-each
        (lambda (r)
          (let ((e (hash-get num->key (:- (car r) :fixnum)))
                (p (hash-get num->key (:- (cadr r) :fixnum))))
            (when (and e p)
              (hash-put! cand-map e (cons p (or (hash-get cand-map e) '()))))))
        off-rows)
      (for-each
        (lambda (r)
          (let ((e (hash-get num->key (:- (car r) :fixnum)))
                (p (hash-get num->key (:- (cadr r) :fixnum))))
            (when (and e p)
              (hash-put! pull-set (cons e p) #t))))
        pull-rows)
      ;; Deterministic capacity-checked offload packing in caller `safe-evict-ids` order
      (for-each
        (lambda (eid)
          (let ((cands (hash-get cand-map eid)))
            (when cands
              (let ((chosen (%pick-best-peer cands rem-tbl expert-bytes)))
                (if chosen
                  (begin
                    (hash-put! rem-tbl chosen (- (hash-get rem-tbl chosen) expert-bytes))
                    (set! off-assign (cons (cons eid chosen) off-assign)))
                  (set! extra-cold (cons eid extra-cold)))))))
        (%dedup-list safe-evict-ids))
      ;; Preserve caller preference order (`EXPORTED_WARM` before `HOT_RESIDENT`) for warm pulls
      (let ((pull-seen   (make-hash-table-eq))
            (pull-assign '()))
        (for-each
          (lambda (pr)
            (when (and (hash-key? pull-set pr)
                       (not (hash-key? pull-seen (car pr))))
              (hash-put! pull-seen (car pr) #t)
              (set! pull-assign (cons pr pull-assign))))
          peer-warm-pairs)
        (make-cluster-offload-plan
          (reverse off-assign)
          (reverse pull-assign)
          (%dedup-list (append cold-list (reverse extra-cold)))
          (compute-cluster-safe-headroom local-safe-headroom peers)
          (length healthy-peers)
          edb-cnt)))))
