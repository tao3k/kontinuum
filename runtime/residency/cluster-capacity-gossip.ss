;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: Decentralized Cluster Capacity Heartbeat
;;; Gossip Directory (`runtime/residency/cluster-capacity-gossip.ss`, ADR-0074 Phase 22).
;;;
;;; Pure domain module (ZERO `server/` imports, ZERO socket coupling):
;;;   - Lock-free `ConcurrentTable` storing an immutable COW alist of cluster peers'
;;;     real-time `(h_safe, vm_pressure, heartbeat_epoch)` with monotonic-epoch updates.
;;;   - Enforces Lean 4 Theorem 19 (`cluster_heartbeat_stale_peer_fail_closed`) via
;;;     CBMC-verified `kont_lazy_cluster_peer_heartbeat_fresh` &
;;;     `kont_lazy_cluster_effective_peer_safe_headroom`: stale or pressured peers
;;;     automatically drop to `effective_safe_headroom == 0` (fail-closed crash safety).

(import :tao3k/kontinuum/runtime/emmu-kv/pure-dtype-cluster-sampler
        :std/sync/atomic
        :std/sync/concurrent
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/runtime/residency/cluster-overclock-planner)

(export cluster-capacity-directory
        cluster-capacity-directory?
        new-cluster-capacity-directory
        peer-heartbeat-fresh?
        effective-peer-safe-headroom
        cluster-capacity-update!
        cluster-capacity-update-raw!
        cluster-capacity-fresh-peers
        cluster-capacity-stats)

(def +cap-snapshot-key+ 'peers)

(defstruct cluster-capacity-directory
  ((local-node-id  : :string)
   (entries        : ConcurrentTable) ;; 'peers -> immutable ((node-id . #(h_safe pressure epoch)) ...)
   (updates-ok     : :t)
   (updates-stale  : :t))
  final: #t)

(def (new-cluster-capacity-directory (local-node-id : :string)) => cluster-capacity-directory
  (let ((ct (make-concurrent-table 8 eq? eq?-hash)))
    (concurrent-table-set! ct +cap-snapshot-key+ '())
    (make-cluster-capacity-directory
      local-node-id
      ct
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (%alist-upsert (xs : :list) (nid : :string) new-val) => :list
  (let lp ((cur xs) (acc '()) (found? #f))
    (cond
     ((null? cur)
      (reverse (if found? acc (cons (cons nid new-val) acc))))
     ((equal? (caar cur) nid)
      (lp (cdr cur) (cons (cons nid new-val) acc) #t))
     (else (lp (cdr cur) (cons (car cur) acc) found?)))))

(def (peer-heartbeat-fresh? (now-epoch : :integer)
                            (peer-epoch : :integer)
                            (max-stale-epochs : :integer))
  => :boolean
  (and (>= now-epoch 0) (>= peer-epoch 0) (>= max-stale-epochs 0)
       (fx= (:- (lazy-cluster-peer-heartbeat-fresh-pure
                  now-epoch peer-epoch max-stale-epochs)
                :fixnum)
            1)))

(def (effective-peer-safe-headroom (peer-safe : :integer)
                                   (peer-pressure : :fixnum)
                                   (now-epoch : :integer)
                                   (peer-epoch : :integer)
                                   (max-stale-epochs : :integer))
  => :integer
  (if (or (< peer-safe 0) (< peer-pressure 0) (< now-epoch 0) (< peer-epoch 0) (< max-stale-epochs 0))
    0
    (:- (lazy-cluster-effective-peer-safe-headroom-pure
          peer-safe peer-pressure now-epoch peer-epoch max-stale-epochs)
        :integer)))

;; Monotonic-epoch atomic heartbeat ingest with precomputed `safe-headroom-bytes`.
(def (cluster-capacity-update-raw! (d : cluster-capacity-directory)
                                   (node-id : :string)
                                   (safe-headroom-bytes : :integer)
                                   (vm-pressure-level : :fixnum)
                                   (heartbeat-epoch : :integer))
  => :boolean
  (let ((accepted? #f)
        (clamped   (max 0 safe-headroom-bytes)))
    (concurrent-table-update!
      d.entries +cap-snapshot-key+
      (lambda (found? old)
        (set! accepted? #f)
        (let* ((al   (if (and found? (list? old)) (:- old :list) '()))
               (prev (assoc node-id al))
               (pv   (and prev (:- (cdr prev) :vector))))
          (if (and pv (< heartbeat-epoch (vector-ref pv 2)))
            al
            (begin
              (set! accepted? #t)
              (%alist-upsert al node-id (vector clamped vm-pressure-level heartbeat-epoch)))))))
    (if accepted?
      (begin
        (atomic-fxbox-fetch-add! d.updates-ok 1 (memory-order relaxed))
        #t)
      (begin
        (atomic-fxbox-fetch-add! d.updates-stale 1 (memory-order relaxed))
        #f))))

;; Compute peer `H_safe` directly via CBMC-verified C11 host-safe headroom calculator
;; and ingest monotonically into `cluster-capacity-directory`.
(def (cluster-capacity-update! (d : cluster-capacity-directory)
                               (node-id : :string)
                               (usable-bytes : :integer)
                               (floor-bytes : :integer)
                               (host-avail-bytes : :integer)
                               (host-reserve-bytes : :integer)
                               (vm-pressure-level : :fixnum)
                               (heartbeat-epoch : :integer))
  => :boolean
  (let ((h-safe (:- (lazy-host-safe-headroom-pure
                      (max 0 usable-bytes) (max 0 floor-bytes)
                      (max 0 host-avail-bytes) (max 0 host-reserve-bytes)
                      (max 0 vm-pressure-level))
                    :integer)))
    (cluster-capacity-update-raw! d node-id h-safe vm-pressure-level heartbeat-epoch)))

(def (%snapshot-peers (d : cluster-capacity-directory)) => :list
  (let ((al (concurrent-table-ref d.entries +cap-snapshot-key+ '())))
    (if (list? al) (:- al :list) '())))

;; Extract ONLY fresh, non-stale remote peer capacities as `cluster-peer-capacity` structs
;; (fail-closed: stale peers dropped; Lean 4 Theorem 19).
(def (cluster-capacity-fresh-peers (d : cluster-capacity-directory)
                                   (now-epoch : :integer)
                                   (max-stale-epochs : :integer := 5)
                                   exclude-node: (exclude :? :string := #f))
  => :list
  (let ((skip (or exclude d.local-node-id))
        (out  '()))
    (for-each
      (lambda (kv)
        (let* ((nid (:- (car kv) :string))
               (v   (:- (cdr kv) :vector))
               (hs  (:- (vector-ref v 0) :integer))
               (pr  (:- (vector-ref v 1) :fixnum))
               (ep  (:- (vector-ref v 2) :integer)))
          (when (and (not (equal? nid skip))
                     (peer-heartbeat-fresh? now-epoch ep max-stale-epochs))
            (set! out (cons (make-cluster-peer-capacity
                              nid
                              (effective-peer-safe-headroom hs pr now-epoch ep max-stale-epochs)
                              pr)
                            out)))))
      (%snapshot-peers d))
    (reverse out)))

(def (cluster-capacity-stats (d : cluster-capacity-directory)
                             (now-epoch : :integer)
                             (max-stale-epochs : :integer := 5))
  => :list
  (let ((total 0) (fresh-healthy 0) (stale 0) (eff-sum 0))
    (for-each
      (lambda (kv)
        (let* ((v   (:- (cdr kv) :vector))
               (hs  (:- (vector-ref v 0) :integer))
               (pr  (:- (vector-ref v 1) :fixnum))
               (ep  (:- (vector-ref v 2) :integer))
               (fr? (peer-heartbeat-fresh? now-epoch ep max-stale-epochs))
               (eff (effective-peer-safe-headroom hs pr now-epoch ep max-stale-epochs)))
          (set! total (fx+ total 1))
          (if fr?
            (when (and (fx= pr 0) (> eff 0))
              (set! fresh-healthy (fx+ fresh-healthy 1))
              (set! eff-sum (:- (lazy-cluster-total-safe-headroom-pure eff-sum eff) :integer)))
            (set! stale (fx+ stale 1)))))
      (%snapshot-peers d))
    `((local-node-id . ,d.local-node-id)
      (total-peers . ,total)
      (fresh-healthy-peers . ,fresh-healthy)
      (stale-peers . ,stale)
      (effective-cluster-peer-headroom . ,eff-sum)
      (updates-ok . ,(atomic-fxbox-ref d.updates-ok (memory-order acquire)))
      (updates-stale . ,(atomic-fxbox-ref d.updates-stale (memory-order acquire))))))
