;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D5 Conserved 4D `Stock` Credit Ledger, `COLD-HIBERNATED` Tier Offload,
;;; `Delta-KV` Missing-Block Planner & `TimeoutHomeTakeover` Single-Owner Tracker
;;; (`runtime/concurrency/credit-stock.ss`).
;;;
;;; Implements ADR-0073 §3.9 Law 2 Data Plane (`REQ-ANIP-2`), Law 6 (`REQ-ANIP-6`),
;;; and Tri-State QSBR Lease Anti-Starvation (`REQ-ANIP-7`), grounded in:
;;;   - `dev/proofs/lean/CreditBackpressurePdSafety.lean` (4/4 pure Lean 4 thms).
;;;   - `dev/proofs/lean/PhaseShardAdmission.lean` & `TimeoutHomeTakeover.lean`.
;;;   - Direct native `:std/sync/concurrent` `ConcurrentTable` (zero mutex fallback),
;;;     Lever E compliant (zero `server/` or `csrc/` FFI), zero `thread-sleep!`.

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        "./continuation-registry.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-send))

(export +CREDIT-STOCK-CONCURRENT-TABLE+
        +LEASE-ACTIVE+ +LEASE-RELEASED+ +LEASE-HIBERNATED+
        +FLIGHT-ACTIVE+ +FLIGHT-COMPLETED+ +FLIGHT-TAKEN-OVER+
        (struct-out stock-4d) stock-4d-zero stock-4d-fits? stock-4d-add
        stock-4d-debit stock-4d-equal? stock-4d-conserved?
        stock-4d->alist alist->stock-4d
        (struct-out credit-lease) (struct-out node-credit-slot) (struct-out credit-ledger)
        credit-lease-state new-credit-ledger new-credit-ledger-sharded credit-ledger-set-capacity!
        credit-ledger-has-node? credit-ledger-node-free credit-ledger-node-leased
        credit-ledger-node-conserved? credit-ledger-all-conserved?
        credit-lease-acquire! credit-lease-release!
        credit-plan-hibernation! credit-lease-rehydrate!
        credit-ledger-node-stats credit-ledger-stats
        (struct-out delta-kv-plan) compute-delta-kv-plan delta-kv-plan->alist
        make-compact-pd-descriptor
        (struct-out flight-record) (struct-out takeover-tracker)
        new-takeover-tracker flight-state flight-owner flight-register!
        flight-register-waiter! flight-try-complete! flight-try-takeover!
        flight-claim-node-disconnect! takeover-tracker-stats)

(def +CREDIT-STOCK-CONCURRENT-TABLE+ 1)
(def +LEASE-ACTIVE+ 0)
(def +LEASE-RELEASED+ 1)
(def +LEASE-HIBERNATED+ 2)
(def +FLIGHT-ACTIVE+ 0)
(def +FLIGHT-COMPLETED+ 1)
(def +FLIGHT-TAKEN-OVER+ 2)

;; `fx-counter-cas!` returns the previous fixnum; convert strictly to boolean.
(def (%cas-eq! b (exp : :fixnum) (des : :fixnum)) => :boolean
  (fx= (fx-counter-cas! b exp des) exp))

(def (%ct-get-or-create! ct key ctor)
  (or (concurrent-table-ref ct key #f)
      (let ((fresh (ctor)))
        (concurrent-table-update! ct key (lambda (found? old) (if found? old fresh))))))

;;; --- 1. Conserved 4D `Stock = (hostMB, deviceMB, batchSlots, kvPages)` ---

(defstruct stock-4d
  ((host-mb : :fixnum) (device-mb : :fixnum) (batch-slots : :fixnum) (kv-pages : :fixnum))
  final: #t)

(def stock-4d-zero (make-stock-4d 0 0 0 0))

(def (%nonneg (x : :fixnum)) => :fixnum
  (if (fx< x 0) (begin (error "stock-4d component must be non-negative" x) 0) x))

(def (stock-4d-fits? (need : stock-4d) (free : stock-4d)) => :boolean
  (using ((n need :- stock-4d) (f free :- stock-4d))
    (and (fx>= n.host-mb 0) (fx>= n.device-mb 0) (fx>= n.batch-slots 0) (fx>= n.kv-pages 0)
         (fx<= n.host-mb f.host-mb) (fx<= n.device-mb f.device-mb)
         (fx<= n.batch-slots f.batch-slots) (fx<= n.kv-pages f.kv-pages))))

(def (stock-4d-add (a : stock-4d) (b : stock-4d)) => stock-4d
  (using ((x a :- stock-4d) (y b :- stock-4d))
    (make-stock-4d (fx+ x.host-mb y.host-mb) (fx+ x.device-mb y.device-mb)
                   (fx+ x.batch-slots y.batch-slots) (fx+ x.kv-pages y.kv-pages))))

(def (stock-4d-debit (free : stock-4d) (need : stock-4d)) => stock-4d
  (using ((f free :- stock-4d) (n need :- stock-4d))
    (make-stock-4d (fx- f.host-mb n.host-mb) (fx- f.device-mb n.device-mb)
                   (fx- f.batch-slots n.batch-slots) (fx- f.kv-pages n.kv-pages))))

(def (stock-4d-equal? (a : stock-4d) (b : stock-4d)) => :boolean
  (using ((x a :- stock-4d) (y b :- stock-4d))
    (and (fx= x.host-mb y.host-mb) (fx= x.device-mb y.device-mb)
         (fx= x.batch-slots y.batch-slots) (fx= x.kv-pages y.kv-pages))))

(def (stock-4d-conserved? (total : stock-4d) (free : stock-4d) (leased : stock-4d)) => :boolean
  (using ((f free :- stock-4d) (l leased :- stock-4d))
    (and (fx>= f.host-mb 0) (fx>= f.device-mb 0) (fx>= f.batch-slots 0) (fx>= f.kv-pages 0)
         (fx>= l.host-mb 0) (fx>= l.device-mb 0) (fx>= l.batch-slots 0) (fx>= l.kv-pages 0)
         (stock-4d-equal? (stock-4d-add free leased) total))))

(def (stock-4d->alist (s : stock-4d)) => :list
  (using (x s :- stock-4d)
    `((host-mb . ,x.host-mb) (device-mb . ,x.device-mb)
      (batch-slots . ,x.batch-slots) (kv-pages . ,x.kv-pages))))

(def (alist->stock-4d spec) => stock-4d
  (cond
   ((stock-4d? spec) (:- spec stock-4d))
   ((and (list? spec) (fx= (length spec) 4) (fixnum? (car spec)))
    (make-stock-4d (%nonneg (list-ref spec 0)) (%nonneg (list-ref spec 1))
                   (%nonneg (list-ref spec 2)) (%nonneg (list-ref spec 3))))
   ((list? spec)
    (let ((g (lambda (k) (let ((p (assq k spec))) (if (and p (fixnum? (cdr p))) (%nonneg (cdr p)) 0)))))
      (make-stock-4d (g 'host-mb) (g 'device-mb) (g 'batch-slots) (g 'kv-pages))))
   (else stock-4d-zero)))

(def (%reclaim-on-hibernate (a : stock-4d)) => stock-4d
  (using (x a :- stock-4d) (make-stock-4d 0 x.device-mb x.batch-slots x.kv-pages)))

(def (%host-remainder (a : stock-4d)) => stock-4d
  (make-stock-4d (stock-4d-host-mb a) 0 0 0))

;;; --- 2. Credit Leases, Topology-Sharded Lock-Free Atomic Ledger & `COLD-HIBERNATED` Tier Offload ---

;; Derive power-of-two shard count dynamically from live Gambit SMP processor count (0 hardcoded core count).
(def (%resolve-credit-shard-count (req : :fixnum)) => :fixnum
  (let* ((raw (if (##fx> req 0) req (##current-vm-processor-count)))
         (tgt (fxmax 2 (fxmin 64 raw))))
    (let lp ((p 2)) (if (##fx>= p tgt) p (lp (##fxarithmetic-shift-left p 1))))))

;; Derive cache-line padding words dynamically from Tier-1 hardware probe capability.
(def (%credit-cacheline-words) => :fixnum
  (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8)))

(def (%make-padded-credit-fxbox (init : :fixnum)) => AtomicFxBox
  (let* ((cell (##still-copy (make-vector (%credit-cacheline-words) 0)))
         (b    (##still-copy (make-atomic-fxbox 0))))
    (##vector-set! cell 0 init)
    (##unchecked-structure-set! b cell 1 #f #f)
    (:- b AtomicFxBox)))

(def (%make-padded-credit-box init) => AtomicBox
  (let* ((cell (##still-copy (make-vector (%credit-cacheline-words) #f)))
         (b    (##still-copy (make-atomic-box #f))))
    (##vector-set! cell 0 init)
    (##unchecked-structure-set! b cell 1 #f #f)
    (:- b AtomicBox)))

(defstruct credit-shard-bal
  ((free : stock-4d) (leased : stock-4d))
  final: #t)

;; Cache-line-isolated per-shard state: 0 shared global atomics on fast-path acquire/release!
(defstruct credit-shard
  ((bal-ab     : AtomicBox)
   (ticket-seq : AtomicFxBox)
   (acquires-b : AtomicFxBox)
   (releases-b : AtomicFxBox))
  final: #t)

(defstruct credit-lease
  ((ticket-id : :fixnum) (node-id : :string) (req-id : :string)
   (amount : stock-4d) (priority : :fixnum) (hibernatable? : :boolean)
   (state-b : :object) (cont-id : :fixnum)
   (reg : :t) descriptor (shard-idx : :fixnum))
  final: #t)

(def (credit-lease-state (l : credit-lease)) => :fixnum
  (fx-counter-ref (credit-lease-state-b l)))

(defstruct node-credit-slot
  ((node-id : :string) (mu : :t)
   (total : stock-4d) (free : stock-4d) (leased : stock-4d)
   (warm-leases :~ hash-table?)
   (conserved-b : AtomicFxBox)
   (shard-count : :fixnum)
   (shard-mask  : :fixnum)
   (shards : :vector)
   (stat-acquires : :object) (stat-rejects : :object)
   (stat-releases : :object) (stat-double-rel : :object)
   (stat-hibernations : :object) (stat-rehydrations : :object)
   (stat-freed-dev-mb : :object) (stat-freed-kv-pages : :object))
  final: #t)

(def (%make-credit-shards (init-free : stock-4d) (nsh : :fixnum)) => :vector
  (let ((sh (make-vector nsh #f)))
    (using (f init-free :- stock-4d)
      (let ((qh (fxquotient f.host-mb nsh))     (rh (fxmodulo f.host-mb nsh))
            (qd (fxquotient f.device-mb nsh))   (rd (fxmodulo f.device-mb nsh))
            (qb (fxquotient f.batch-slots nsh)) (rb (fxmodulo f.batch-slots nsh))
            (qk (fxquotient f.kv-pages nsh))    (rk (fxmodulo f.kv-pages nsh)))
        (let lp ((i 0))
          (when (##fx< i nsh)
            (let ((fi (if (##fx= i 0)
                        (make-stock-4d (##fx+ qh rh) (##fx+ qd rd) (##fx+ qb rb) (##fx+ qk rk))
                        (make-stock-4d qh qd qb qk))))
              (##vector-set! sh i
                (make-credit-shard
                  (%make-padded-credit-box (make-credit-shard-bal fi stock-4d-zero))
                  (%make-padded-credit-fxbox 1)
                  (%make-padded-credit-fxbox 0)
                  (%make-padded-credit-fxbox 0))))
            (lp (##fx+ i 1))))))
    sh))

;; Called ONLY inside `with-completion-fifo-gate sl.mu`: atomically swaps every shard
;; to `#f` (frozen) and folds its `(free, leased)` into central `sl.free`/`sl.leased`.
(def (%freeze-shards-locked! (sl : node-credit-slot)) => :void
  (using (s sl :- node-credit-slot)
    (let ((sh s.shards) (nsh s.shard-count) (fr s.free) (ld s.leased))
      (let lp ((i 0) (fr fr) (ld ld))
        (if (##fx>= i nsh)
          (begin (set! s.free fr) (set! s.leased ld))
          (let* ((cs  (:- (##vector-ref sh i) credit-shard))
                 (old (atomic-box-swap! (credit-shard-bal-ab cs) #f (memory-order acquire-release))))
            (if (credit-shard-bal? old)
              (using (b (:- old credit-shard-bal) :- credit-shard-bal)
                (lp (##fx+ i 1) (stock-4d-add fr b.free) (stock-4d-add ld b.leased)))
              (lp (##fx+ i 1) fr ld)))))))
  (void))

;; Called ONLY inside `with-completion-fifo-gate sl.mu` after `%freeze-shards-locked!`:
;; partitions `sl.free` across all `nsh` shards (`sum(free_i) == old sl.free`, `sl.free = 0`).
(def (%unfreeze-shards-locked! (sl : node-credit-slot)) => :void
  (using (s sl :- node-credit-slot)
    (using (f s.free :- stock-4d)
      (let* ((sh s.shards) (nsh s.shard-count)
             (qh (fxquotient f.host-mb nsh))     (rh (fxmodulo f.host-mb nsh))
             (qd (fxquotient f.device-mb nsh))   (rd (fxmodulo f.device-mb nsh))
             (qb (fxquotient f.batch-slots nsh)) (rb (fxmodulo f.batch-slots nsh))
             (qk (fxquotient f.kv-pages nsh))    (rk (fxmodulo f.kv-pages nsh)))
        (set! s.free stock-4d-zero)
        (let lp ((i 0))
          (when (##fx< i nsh)
            (let ((fi (if (##fx= i 0)
                        (make-stock-4d (##fx+ qh rh) (##fx+ qd rd) (##fx+ qb rb) (##fx+ qk rk))
                        (make-stock-4d qh qd qb qk)))
                  (cs (:- (##vector-ref sh i) credit-shard)))
              (atomic-box-set! (credit-shard-bal-ab cs)
                               (make-credit-shard-bal fi stock-4d-zero)
                               (memory-order release)))
            (lp (##fx+ i 1)))))))
  (void))

(def (%slot-total-acquires (sl : node-credit-slot)) => :fixnum
  (using (s sl :- node-credit-slot)
    (let ((sh s.shards) (nsh s.shard-count))
      (let lp ((i 0) (acc (fx-counter-ref s.stat-acquires)))
        (if (##fx>= i nsh) acc
          (lp (##fx+ i 1)
              (##fx+ acc (atomic-fxbox-ref (credit-shard-acquires-b (:- (##vector-ref sh i) credit-shard))
                                           (memory-order acquire)))))))))

(def (%slot-total-releases (sl : node-credit-slot)) => :fixnum
  (using (s sl :- node-credit-slot)
    (let ((sh s.shards) (nsh s.shard-count))
      (let lp ((i 0) (acc (fx-counter-ref s.stat-releases)))
        (if (##fx>= i nsh) acc
          (lp (##fx+ i 1)
              (##fx+ acc (atomic-fxbox-ref (credit-shard-releases-b (:- (##vector-ref sh i) credit-shard))
                                           (memory-order acquire)))))))))

(def (%sync-slot-conserved! (sl : node-credit-slot)) => :void
  (using (s sl :- node-credit-slot)
    (atomic-fxbox-set! s.conserved-b
      (if (stock-4d-conserved? s.total s.free s.leased) 1 0)
      (memory-order release)))
  (void))

(defstruct credit-ledger
  ((slots-ct : :object) (reg-mu : :t) (node-ids : :list) (node-ids-ab : AtomicBox)
   (shard-count-opt : :fixnum)
   (next-ticket-b : :object) (total-acquires-b : :object)
   (total-hibernations-b : :object) (total-rejects-b : :object))
  final: #t)

(def (new-credit-ledger-sharded (min-buckets : :fixnum := 64)
                                shard-count: (shard-count-opt : :fixnum := 0)) => credit-ledger
  (make-credit-ledger
    (make-concurrent-table (fxmax 16 min-buckets) equal? equal?-hash)
    (make-completion-fifo-gate 'kont-credit-reg) '() (make-atomic-box '())
    shard-count-opt
    (make-fx-counter 1) (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)))

(def (new-credit-ledger (min-buckets : :fixnum := 64)) => credit-ledger
  (new-credit-ledger-sharded min-buckets shard-count: 0))

(def (credit-ledger-set-capacity! (ledger : credit-ledger) (node-id : :string) (cap : stock-4d))
  => :boolean
  (using ((lg ledger :- credit-ledger) (c cap :- stock-4d))
    (%nonneg c.host-mb) (%nonneg c.device-mb) (%nonneg c.batch-slots) (%nonneg c.kv-pages)
    (let ((existing (concurrent-table-ref lg.slots-ct node-id #f)))
      (if existing
        (using (sl (:- existing node-credit-slot) :- node-credit-slot)
          (if (with-completion-fifo-gate sl.mu
                (%freeze-shards-locked! sl)
                (let ((ok? (stock-4d-fits? sl.leased cap)))
                  (when ok?
                    (set! sl.total cap)
                    (set! sl.free (stock-4d-debit cap sl.leased))
                    (%sync-slot-conserved! sl))
                  (%unfreeze-shards-locked! sl)
                  ok?))
            #t #f))
        (let* ((nsh   (%resolve-credit-shard-count lg.shard-count-opt))
               (sh    (%make-credit-shards cap nsh))
               (fresh (make-node-credit-slot
                        node-id (make-completion-fifo-gate 'kont-credit)
                        cap stock-4d-zero stock-4d-zero (make-hash-table-eq) (make-atomic-fxbox 1)
                        nsh (##fx- nsh 1) sh
                        (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)
                        (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)))
               (slot (%ct-get-or-create! lg.slots-ct node-id (lambda () fresh))))
          (if (eq? slot fresh)
            (begin
              (with-completion-fifo-gate lg.reg-mu
                (unless (member node-id lg.node-ids)
                  (let ((nxt (cons node-id lg.node-ids)))
                    (set! lg.node-ids nxt)
                    (atomic-box-set! lg.node-ids-ab nxt (memory-order release)))))
              #t)
            (credit-ledger-set-capacity! ledger node-id cap)))))))

(def (credit-ledger-has-node? (ledger : credit-ledger) (node-id : :string)) => :boolean
  (and (concurrent-table-ref (credit-ledger-slots-ct ledger) node-id #f) #t))

(def (credit-ledger-node-free (ledger : credit-ledger) (node-id : :string))
  (let ((raw (concurrent-table-ref (credit-ledger-slots-ct ledger) node-id #f)))
    (and raw (using (sl (:- raw node-credit-slot) :- node-credit-slot)
               (with-completion-fifo-gate sl.mu
                 (%freeze-shards-locked! sl)
                 (let ((fr sl.free))
                   (%unfreeze-shards-locked! sl)
                   fr))))))

(def (credit-ledger-node-leased (ledger : credit-ledger) (node-id : :string))
  (let ((raw (concurrent-table-ref (credit-ledger-slots-ct ledger) node-id #f)))
    (and raw (using (sl (:- raw node-credit-slot) :- node-credit-slot)
               (with-completion-fifo-gate sl.mu
                 (%freeze-shards-locked! sl)
                 (let ((ld sl.leased))
                   (%unfreeze-shards-locked! sl)
                   ld))))))

;; Lock-free linearizable conservation read (`conserved-b` updated atomically inside every `sl.mu` commit).
(def (credit-ledger-node-conserved? (ledger : credit-ledger) (node-id : :string)) => :boolean
  (let ((raw (concurrent-table-ref (credit-ledger-slots-ct ledger) node-id #f)))
    (if (not raw) #t
      (fx= (atomic-fxbox-ref (node-credit-slot-conserved-b (:- raw node-credit-slot)) (memory-order acquire)) 1))))

(def (credit-ledger-all-conserved? (ledger : credit-ledger)) => :boolean
  (using (lg ledger :- credit-ledger)
    (let ((nids (:- (atomic-box-ref lg.node-ids-ab (memory-order acquire)) :list)))
      (let lp ((xs nids)) => :boolean
        (cond ((null? xs) #t)
              ((not (credit-ledger-node-conserved? ledger (car xs))) #f)
              (else (lp (cdr xs))))))))

(def (%insert-victim (l : credit-lease) (sorted : :list)) => :list
  (if (null? sorted) (list l)
    (let* ((hd (:- (car sorted) credit-lease))
           (lp (credit-lease-priority l)) (hp (credit-lease-priority hd)))
      (if (or (fx< lp hp) (and (fx= lp hp) (fx< (credit-lease-ticket-id l) (credit-lease-ticket-id hd))))
        (cons l sorted)
        (cons hd (%insert-victim l (cdr sorted)))))))

;; Simulate first under `sl.mu`: never offload warm waiters for an oversized impossible request!
(def (%select-hibernation-victims-locked (sl : node-credit-slot) (need : stock-4d) (incoming-prio : :fixnum))
  (using (s sl :- node-credit-slot)
    (if (stock-4d-fits? need s.free)
      (values #t '())
      (let ((cands '()))
        (hash-for-each
          (lambda (_tid raw)
            (let ((l (:- raw credit-lease)))
              (when (and (credit-lease-hibernatable? l)
                         (fx= (fx-counter-ref (credit-lease-state-b l)) +LEASE-ACTIVE+)
                         (fx< (credit-lease-priority l) incoming-prio))
                (set! cands (%insert-victim l cands)))))
          s.warm-leases)
        (let lp ((xs cands) (sim-free s.free) (picked '()))
          (cond
           ((stock-4d-fits? need sim-free) (values #t (reverse picked)))
           ((null? xs) (values #f '()))
           (else
            (let ((v (:- (car xs) credit-lease)))
              (lp (cdr xs) (stock-4d-add sim-free (%reclaim-on-hibernate (credit-lease-amount v)))
                  (cons v picked))))))))))

;; Returns `(values ticket-ids detach-pairs)`; caller detaches QSBR pins AFTER unlocking `sl.mu`.
(def (%apply-hibernations-locked! (lg : credit-ledger) (sl : node-credit-slot) (victims : :list))
  (using (s sl :- node-credit-slot)
    (let lp ((xs victims) (tids '()) (detaches '()))
      (if (null? xs)
        (values (reverse tids) (reverse detaches))
        (let ((v (:- (car xs) credit-lease)))
          (if (%cas-eq! (credit-lease-state-b v) +LEASE-ACTIVE+ +LEASE-HIBERNATED+)
            (let ((rec (%reclaim-on-hibernate (credit-lease-amount v)))
                  (reg (credit-lease-reg v)) (cid (credit-lease-cont-id v)))
              (hash-remove! s.warm-leases (credit-lease-ticket-id v))
              (set! s.free (stock-4d-add s.free rec))
              (set! s.leased (stock-4d-debit s.leased rec))
              (%sync-slot-conserved! sl)
              (fx-counter-add! s.stat-hibernations 1)
              (fx-counter-add! s.stat-freed-dev-mb (stock-4d-device-mb rec))
              (fx-counter-add! s.stat-freed-kv-pages (stock-4d-kv-pages rec))
              (fx-counter-add! (credit-ledger-total-hibernations-b lg) 1)
              (lp (cdr xs) (cons (credit-lease-ticket-id v) tids)
                  (if (and reg (fx>= cid 0)) (cons (cons reg cid) detaches) detaches)))
            (lp (cdr xs) tids detaches)))))))

(def (%detach-epoch-pins! (detaches : :list)) => :void
  (for-each (lambda (pr)
              (registry-detach-epoch-pin! (car pr) (:- (cdr pr) :fixnum)))
            detaches))

(def (credit-plan-hibernation! (ledger : credit-ledger) (node-id : :string)
                               (need : stock-4d) (incoming-prio : :fixnum := 100))
  (let ((raw (concurrent-table-ref (credit-ledger-slots-ct ledger) node-id #f)))
    (if (not raw) (values #f '())
      (using (sl (:- raw node-credit-slot) :- node-credit-slot)
        (let-values (((ok? tids detaches)
                      (with-completion-fifo-gate sl.mu
                        (%freeze-shards-locked! sl)
                        (let-values (((feas? victims) (%select-hibernation-victims-locked sl need incoming-prio)))
                          (if feas?
                            (let-values (((ids dts) (%apply-hibernations-locked! ledger sl victims)))
                              (%unfreeze-shards-locked! sl)
                              (values #t ids dts))
                            (begin
                              (%unfreeze-shards-locked! sl)
                              (values #f '() '())))))))
          (%detach-epoch-pins! detaches)
          (values ok? tids))))))

;; Lock-free topology-sharded fast-path acquire for non-hibernatable leases (0 `sl.mu`, 0 global atomics).
(def (%try-shard-acquire! (sl : node-credit-slot) (need : stock-4d)) => :fixnum
  (using (s sl :- node-credit-slot)
    (let* ((sh    s.shards)
           (nsh   s.shard-count)
           (smask s.shard-mask)
           (plim  (fxmin 4 nsh))
           (home  (##fxand (:- (eq?-hash (current-thread)) :fixnum) smask)))
      (let probe ((step 0))
        (if (##fx>= step plim) -1
          (let* ((idx (##fxand (##fx+ home step) smask))
                 (cs  (:- (##vector-ref sh idx) credit-shard))
                 (ab  (credit-shard-bal-ab cs)))
            (let cas ((tries 0))
              (let ((cur (atomic-box-ref ab (memory-order acquire))))
                (cond
                  ((not (credit-shard-bal? cur)) (probe (##fx+ step 1)))
                  ((not (stock-4d-fits? need (credit-shard-bal-free (:- cur credit-shard-bal))))
                   (probe (##fx+ step 1)))
                  (else
                   (using (b (:- cur credit-shard-bal) :- credit-shard-bal)
                     (let ((nxt (make-credit-shard-bal (stock-4d-debit b.free need) (stock-4d-add b.leased need))))
                       (if (eq? (atomic-box-compare-and-swap! ab cur nxt (memory-order acquire-release)) cur)
                         idx
                         (if (##fx< tries 3) (cas (##fx+ tries 1)) (probe (##fx+ step 1))))))))))))))))

;; Lock-free topology-sharded fast-path release return (preserves exact `free + leased == total` and non-negativity).
(def (%try-shard-release! (sl : node-credit-slot) (sidx : :fixnum) (amt : stock-4d)) => :boolean
  (if (or (##fx< sidx 0) (##fx>= sidx (node-credit-slot-shard-count sl))) #f
    (let* ((cs (:- (##vector-ref (node-credit-slot-shards sl) sidx) credit-shard))
           (ab (credit-shard-bal-ab cs)))
      (let cas ((tries 0))
        (let ((cur (atomic-box-ref ab (memory-order acquire))))
          (cond
            ((not (credit-shard-bal? cur)) #f)
            ((not (stock-4d-fits? amt (credit-shard-bal-leased (:- cur credit-shard-bal)))) #f)
            (else
             (using (b (:- cur credit-shard-bal) :- credit-shard-bal)
               (let ((nxt (make-credit-shard-bal (stock-4d-add b.free amt) (stock-4d-debit b.leased amt))))
                 (if (eq? (atomic-box-compare-and-swap! ab cur nxt (memory-order acquire-release)) cur)
                   (begin
                     (atomic-fxbox-fetch-add! (credit-shard-releases-b cs) 1 (memory-order relaxed))
                     #t)
                   (if (##fx< tries 4) (cas (##fx+ tries 1)) #f)))))))))))

(def (credit-lease-acquire! (ledger : credit-ledger) (node-id : :string)
                            (req-id : :string) (need : stock-4d)
                            priority: (priority : :fixnum := 10)
                            hibernatable?: (hibernatable? : :boolean := #f)
                            auto-hibernate?: (auto-hibernate? : :boolean := #t)
                            cont-id: (cont-id : :fixnum := -1)
                            reg: (reg : :t := #f)
                            descriptor: (desc #f))
  (using (lg ledger :- credit-ledger)
    (let ((raw (concurrent-table-ref lg.slots-ct node-id #f)))
      (if (not raw)
        (begin (fx-counter-add! lg.total-rejects-b 1) (values #f '()))
        (using (sl (:- raw node-credit-slot) :- node-credit-slot)
          (let ((fast-sidx (if (and (not hibernatable?) (##fx< cont-id 0))
                             (%try-shard-acquire! sl need) -1)))
            (if (##fx>= fast-sidx 0)
              (let* ((cs  (:- (##vector-ref sl.shards fast-sidx) credit-shard))
                     (seq (atomic-fxbox-fetch-add! (credit-shard-ticket-seq cs) 1 (memory-order relaxed)))
                     (tid (##fxior (##fxarithmetic-shift-left seq 6) fast-sidx))
                     (ls  (make-credit-lease tid node-id req-id need priority #f
                                             (make-fx-counter +LEASE-ACTIVE+) -1 #f desc fast-sidx)))
                (atomic-fxbox-fetch-add! (credit-shard-acquires-b cs) 1 (memory-order relaxed))
                (values ls '()))
              (let-values (((lease tids detaches)
                            (with-completion-fifo-gate sl.mu
                              (%freeze-shards-locked! sl)
                              (let-values (((ok? victims)
                                            (cond ((stock-4d-fits? need sl.free) (values #t '()))
                                                  (auto-hibernate? (%select-hibernation-victims-locked sl need priority))
                                                  (else (values #f '())))))
                                (if (not ok?)
                                  (begin
                                    (%unfreeze-shards-locked! sl)
                                    (fx-counter-add! sl.stat-rejects 1)
                                    (fx-counter-add! lg.total-rejects-b 1)
                                    (values #f '() '()))
                                  (let-values (((ids dts)
                                                (if (null? victims) (values '() '())
                                                  (%apply-hibernations-locked! lg sl victims))))
                                    (let* ((tid (fx-counter-add! lg.next-ticket-b 1))
                                           (ls (make-credit-lease tid node-id req-id need priority hibernatable?
                                                                  (make-fx-counter +LEASE-ACTIVE+) cont-id reg desc -1)))
                                      (set! sl.free (stock-4d-debit sl.free need))
                                      (set! sl.leased (stock-4d-add sl.leased need))
                                      (%sync-slot-conserved! sl)
                                      (%unfreeze-shards-locked! sl)
                                      (when hibernatable? (hash-put! sl.warm-leases tid ls))
                                      (fx-counter-add! sl.stat-acquires 1)
                                      (fx-counter-add! lg.total-acquires-b 1)
                                      (values ls ids dts))))))))
                (%detach-epoch-pins! detaches)
                (values lease tids)))))))))

;; Idempotent single-release CAS: lock-free topology-sharded return for non-hibernatable leases,
;; with linearizable `sl.mu` fallback when frozen/rebalanced/hibernated.
(def (credit-lease-release! (ledger : credit-ledger) (lease : credit-lease)) => :boolean
  (using ((lg ledger :- credit-ledger) (ls lease :- credit-lease))
    (let ((raw (concurrent-table-ref lg.slots-ct ls.node-id #f)))
      (if (not raw) #f
        (using (sl (:- raw node-credit-slot) :- node-credit-slot)
          (if (and (not ls.hibernatable?) (##fx>= ls.shard-idx 0)
                   (%cas-eq! ls.state-b +LEASE-ACTIVE+ +LEASE-RELEASED+))
            (begin
              (unless (%try-shard-release! sl ls.shard-idx ls.amount)
                (with-completion-fifo-gate sl.mu
                  (%freeze-shards-locked! sl)
                  (set! sl.free (stock-4d-add sl.free ls.amount))
                  (set! sl.leased (stock-4d-debit sl.leased ls.amount))
                  (%sync-slot-conserved! sl)
                  (%unfreeze-shards-locked! sl)
                  (fx-counter-add! sl.stat-releases 1)))
              #t)
            (if (with-completion-fifo-gate sl.mu
                  (let ((st (fx-counter-ref ls.state-b)))
                    (cond
                     ((and (fx= st +LEASE-ACTIVE+) (%cas-eq! ls.state-b +LEASE-ACTIVE+ +LEASE-RELEASED+))
                      (%freeze-shards-locked! sl)
                      (when ls.hibernatable? (hash-remove! sl.warm-leases ls.ticket-id))
                      (set! sl.free (stock-4d-add sl.free ls.amount))
                      (set! sl.leased (stock-4d-debit sl.leased ls.amount))
                      (%sync-slot-conserved! sl)
                      (%unfreeze-shards-locked! sl)
                      (fx-counter-add! sl.stat-releases 1)
                      #t)
                     ((and (fx= st +LEASE-HIBERNATED+) (%cas-eq! ls.state-b +LEASE-HIBERNATED+ +LEASE-RELEASED+))
                      (%freeze-shards-locked! sl)
                      (let ((rem (%host-remainder ls.amount)))
                        (set! sl.free (stock-4d-add sl.free rem))
                        (set! sl.leased (stock-4d-debit sl.leased rem))
                        (%sync-slot-conserved! sl)
                        (%unfreeze-shards-locked! sl)
                        (fx-counter-add! sl.stat-releases 1)
                        #t))
                     (else
                      (fx-counter-add! sl.stat-double-rel 1)
                      #f))))
              #t #f)))))))

;; Re-hydrate hibernated lease and re-attach a fresh QSBR epoch pin outside `sl.mu`,
;; compensating with an immediate detach if a concurrent release or re-hibernation
;; transitioned the lease away from `+LEASE-ACTIVE+` (zero orphan epoch pins).
(def (credit-lease-rehydrate! (ledger : credit-ledger) (lease : credit-lease) (new-epoch : :fixnum))
  => :boolean
  (using ((lg ledger :- credit-ledger) (ls lease :- credit-lease))
    (let ((raw (concurrent-table-ref lg.slots-ct ls.node-id #f)))
      (if (not raw) #f
        (using (sl (:- raw node-credit-slot) :- node-credit-slot)
          (let* ((rec (%reclaim-on-hibernate ls.amount))
                 (ok? (with-completion-fifo-gate sl.mu
                        (%freeze-shards-locked! sl)
                        (let ((res (if (and (fx= (fx-counter-ref ls.state-b) +LEASE-HIBERNATED+)
                                            (stock-4d-fits? rec sl.free)
                                            (%cas-eq! ls.state-b +LEASE-HIBERNATED+ +LEASE-ACTIVE+))
                                     (begin
                                       (set! sl.free (stock-4d-debit sl.free rec))
                                       (set! sl.leased (stock-4d-add sl.leased rec))
                                       (%sync-slot-conserved! sl)
                                       (when ls.hibernatable? (hash-put! sl.warm-leases ls.ticket-id ls))
                                       (fx-counter-add! sl.stat-rehydrations 1)
                                       #t)
                                     #f)))
                          (%unfreeze-shards-locked! sl)
                          res))))
            (when (and ok? ls.reg (fx>= ls.cont-id 0))
              (let ((rg ls.reg))
                (when (fx= (fx-counter-ref ls.state-b) +LEASE-ACTIVE+)
                  (registry-reattach-epoch-pin! rg ls.cont-id new-epoch)
                  (unless (fx= (fx-counter-ref ls.state-b) +LEASE-ACTIVE+)
                    (registry-detach-epoch-pin! rg ls.cont-id)))))
            (if ok? #t #f)))))))

(def (credit-ledger-node-stats (ledger : credit-ledger) (node-id : :string))
  (let ((raw (concurrent-table-ref (credit-ledger-slots-ct ledger) node-id #f)))
    (and raw
         (using (sl (:- raw node-credit-slot) :- node-credit-slot)
           (let-values (((tot fr ld wn)
                         (with-completion-fifo-gate sl.mu
                           (%freeze-shards-locked! sl)
                           (let ((t sl.total) (f sl.free) (l sl.leased) (w (hash-length sl.warm-leases)))
                             (%unfreeze-shards-locked! sl)
                             (values t f l w)))))
             `((node-id . ,node-id) (conserved . ,(stock-4d-conserved? tot fr ld))
               (total . ,(stock-4d->alist tot)) (free . ,(stock-4d->alist fr))
               (leased . ,(stock-4d->alist ld)) (warm-hibernatable . ,wn)
               (acquires . ,(%slot-total-acquires sl))
               (rejects . ,(fx-counter-ref sl.stat-rejects))
               (releases . ,(%slot-total-releases sl))
               (shards . ,sl.shard-count)
               (double-releases-blocked . ,(fx-counter-ref sl.stat-double-rel))
               (hibernations . ,(fx-counter-ref sl.stat-hibernations))
               (rehydrations . ,(fx-counter-ref sl.stat-rehydrations))
               (freed-device-mb . ,(fx-counter-ref sl.stat-freed-dev-mb))
               (freed-kv-pages . ,(fx-counter-ref sl.stat-freed-kv-pages))))))))

(def (credit-ledger-stats (ledger : credit-ledger)) => :list
  (using (lg ledger :- credit-ledger)
    (let* ((nids  (:- (with-completion-fifo-gate lg.reg-mu (reverse lg.node-ids)) :list))
           (nstats (filter list? (map (lambda (nid) (credit-ledger-node-stats ledger nid)) nids)))
           (tot-acq (let lp ((xs nstats) (acc 0))
                      (if (null? xs) acc
                        (let ((p (assq 'acquires (car xs))))
                          (lp (cdr xs) (fx+ acc (if (and p (fixnum? (cdr p))) (cdr p) 0))))))))
      `((native-concurrent-table . ,+CREDIT-STOCK-CONCURRENT-TABLE+)
        (all-conserved . ,(credit-ledger-all-conserved? ledger))
        (node-count . ,(length nids))
        (total-acquires . ,tot-acq)
        (total-hibernations . ,(fx-counter-ref lg.total-hibernations-b))
        (total-rejects . ,(fx-counter-ref lg.total-rejects-b))
        (nodes . ,nstats)))))

;;; --- 3. `Delta-KV` Missing-Block Manifest Planner (`REQ-ANIP-2` Data Plane) ---

(defstruct delta-kv-plan
  ((total-src-blocks : :fixnum) (warm-hit-blocks : :fixnum) (missing-blocks : :list)
   (missing-count : :fixnum) (bytes-per-block : :fixnum)
   (bytes-saved : :fixnum) (bytes-to-stream : :fixnum) (transfer-ratio : :flonum))
  final: #t)

(def (compute-delta-kv-plan (src-hashes : :list) (dst-warm-hashes : :list)
                            (bytes-per-block : :fixnum := 65536))
  => delta-kv-plan
  (let ((warm-ht (make-hash-table)))
    (for-each (lambda (h) (hash-put! warm-ht h #t)) dst-warm-hashes)
    (let lp ((xs src-hashes) (tot 0) (hits 0) (miss '()))
      (if (null? xs)
        (let* ((mc (fx- tot hits)) (bpb (fxmax 0 bytes-per-block))
               (ratio (if (fx= tot 0) 0.0 (/ (exact->inexact mc) (exact->inexact tot)))))
          (make-delta-kv-plan tot hits (reverse miss) mc bpb (fx* hits bpb) (fx* mc bpb) ratio))
        (let ((h (car xs)))
          (if (hash-get warm-ht h)
            (lp (cdr xs) (fx+ tot 1) (fx+ hits 1) miss)
            (lp (cdr xs) (fx+ tot 1) hits (cons h miss))))))))

(def (delta-kv-plan->alist (p : delta-kv-plan)) => :list
  (using (x p :- delta-kv-plan)
    `((total-src-blocks . ,x.total-src-blocks) (warm-hit-blocks . ,x.warm-hit-blocks)
      (missing-count . ,x.missing-count) (missing-blocks . ,x.missing-blocks)
      (bytes-per-block . ,x.bytes-per-block) (bytes-saved . ,x.bytes-saved)
      (bytes-to-stream . ,x.bytes-to-stream) (transfer-ratio . ,x.transfer-ratio))))

;; Compact control-plane `PortableCheckpointDescriptor` (`<= 512 B` SysML gate).
(def (make-compact-pd-descriptor (req-id : :string) (prefill-node : :string)
                                 (epoch : :fixnum) (prefix-blocks : :fixnum)
                                 (prefix-digest : :fixnum)
                                 (custody-mode : :symbol := 'fast-commodity)
                                 (dfa-state : :fixnum := 0) (kt-epoch : :fixnum := 0))
  => :list
  `((schema . pd-ckpt-v1) (req-id . ,req-id) (prefill-node . ,prefill-node)
    (epoch . ,epoch) (prefix-blocks . ,prefix-blocks) (prefix-digest . ,prefix-digest)
    (custody . ,custody-mode) (dfa-state . ,dfa-state) (kt-epoch . ,kt-epoch)))

;;; --- 4. `TimeoutHomeTakeover` Single-Owner Disconnect Tracker (`REQ-ANIP-6`) ---

(defstruct flight-record
  ((flight-id : :string) (home-node-id : :string) (epoch : :fixnum)
   (state-b : :object) (mu : :t) (owner-node : :string)
   descriptor (wake-threads : :list))
  final: #t)

(defstruct %node-flight-bucket ((mu : :t) (tbl :~ hash-table?)) final: #t)

(defstruct takeover-tracker
  ((flights-ct : :object) (by-node-ct : :object)
   (stat-registered-b : :object) (stat-completed-b : :object)
   (stat-taken-over-b : :object) (stat-late-blocked-b : :object)
   (stat-wakeups-b : :object) (stat-wakeup-faults-b : :object))
  final: #t)

(def (new-takeover-tracker (min-buckets : :fixnum := 128)) => takeover-tracker
  (make-takeover-tracker
    (make-concurrent-table (fxmax 16 min-buckets) equal? equal?-hash)
    (make-concurrent-table 64 equal? equal?-hash)
    (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)
    (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)))

(def (%unlink-node-flight! (tr : takeover-tracker) (node-id : :string) (fid : :string)) => :void
  (let ((raw (concurrent-table-ref (takeover-tracker-by-node-ct tr) node-id #f)))
    (when raw
      (using (bk (:- raw %node-flight-bucket) :- %node-flight-bucket)
        (with-completion-fifo-gate bk.mu
          (hash-remove! bk.tbl fid))))))

(def (flight-state (tr : takeover-tracker) (flight-id : :string)) => :fixnum
  (let ((raw (concurrent-table-ref (takeover-tracker-flights-ct tr) flight-id #f)))
    (if raw (fx-counter-ref (flight-record-state-b (:- raw flight-record))) -1)))

(def (flight-owner (tr : takeover-tracker) (flight-id : :string))
  (let ((raw (concurrent-table-ref (takeover-tracker-flights-ct tr) flight-id #f)))
    (and raw (using (fr (:- raw flight-record) :- flight-record)
               (with-completion-fifo-gate fr.mu fr.owner-node)))))

(def (flight-register! (tr : takeover-tracker) (flight-id : :string)
                       (home-node-id : :string) (epoch : :fixnum)
                       (descriptor #f))
  => flight-record
  (using (t tr :- takeover-tracker)
    (let ((fr (make-flight-record flight-id home-node-id epoch (make-fx-counter +FLIGHT-ACTIVE+)
                                  (make-completion-fifo-gate 'kont-flight) home-node-id descriptor '()))
          (bk (:- (%ct-get-or-create! t.by-node-ct home-node-id
                    (lambda () (make-%node-flight-bucket (make-completion-fifo-gate 'kont-nf-bk) (make-hash-table))))
                  %node-flight-bucket))
          (prev-rec #f))
      (concurrent-table-update! t.flights-ct flight-id
        (lambda (found? old)
          (when found? (set! prev-rec old))
          fr))
      (when (flight-record? prev-rec)
        (let ((old-home (flight-record-home-node-id (:- prev-rec flight-record))))
          (unless (equal? old-home home-node-id)
            (%unlink-node-flight! t old-home flight-id))))
      (with-completion-fifo-gate (%node-flight-bucket-mu bk)
        (hash-put! (%node-flight-bucket-tbl bk) flight-id fr))
      (fx-counter-add! t.stat-registered-b 1)
      fr)))

(def (%notify-waiters! (tr : takeover-tracker) (ths : :list) msg) => :void
  (for-each (lambda (th)
              (with-catch
                (lambda (_e)
                  (fx-counter-add! (takeover-tracker-stat-wakeup-faults-b tr) 1)
                  (void))
                (lambda ()
                  (host-thread-send th msg)
                  (fx-counter-add! (takeover-tracker-stat-wakeups-b tr) 1)
                  (void))))
            ths))

(def (flight-register-waiter! (tr : takeover-tracker) (flight-id : :string) th) => :boolean
  (let ((raw (concurrent-table-ref (takeover-tracker-flights-ct tr) flight-id #f)))
    (if (not raw) #f
      (using (fr (:- raw flight-record) :- flight-record)
        (let-values (((immediate? msg)
                      (with-completion-fifo-gate fr.mu
                        (let ((st (fx-counter-ref fr.state-b)) (owner fr.owner-node) (ep fr.epoch))
                          (if (fx= st +FLIGHT-ACTIVE+)
                            (begin
                              (set! fr.wake-threads (cons th fr.wake-threads))
                              (values #f #f))
                            (values #t
                                    (if (fx= st +FLIGHT-COMPLETED+)
                                      ['flight-completed flight-id owner]
                                      ['flight-takeover flight-id fr.home-node-id owner ep])))))))
          (when immediate?
            (%notify-waiters! tr (list th) msg))
          #t)))))

;; Shared single-winner CAS transition (`ACTIVE -> target-state`). Zero split-brain.
(def (%flight-transition! (tr : takeover-tracker) (flight-id : :string)
                          (expected-home : :string) (target-state : :fixnum)
                          (new-owner : :string) (new-epoch : :fixnum))
  => :boolean
  (using (t tr :- takeover-tracker)
    (let ((raw (concurrent-table-ref t.flights-ct flight-id #f)))
      (if (not raw) #f
        (using (fr (:- raw flight-record) :- flight-record)
          (if (not (equal? fr.home-node-id expected-home))
            (begin (fx-counter-add! t.stat-late-blocked-b 1) #f)
            (let-values (((won? waiters)
                          (with-completion-fifo-gate fr.mu
                            (if (%cas-eq! fr.state-b +FLIGHT-ACTIVE+ target-state)
                              (let ((ws fr.wake-threads))
                                (set! fr.owner-node new-owner)
                                (when (fx= target-state +FLIGHT-TAKEN-OVER+) (set! fr.epoch new-epoch))
                                (set! fr.wake-threads '())
                                (values #t ws))
                              (values #f '())))))
              (if won?
                (begin
                  (%unlink-node-flight! t expected-home flight-id)
                  (if (fx= target-state +FLIGHT-COMPLETED+)
                    (begin (fx-counter-add! t.stat-completed-b 1)
                           (%notify-waiters! t waiters ['flight-completed flight-id new-owner]))
                    (begin (fx-counter-add! t.stat-taken-over-b 1)
                           (%notify-waiters! t waiters ['flight-takeover flight-id expected-home new-owner new-epoch])))
                  #t)
                (begin (fx-counter-add! t.stat-late-blocked-b 1) #f)))))))))

(def (flight-try-complete! (tr : takeover-tracker) (flight-id : :string) (from-node : :string))
  => :boolean
  (%flight-transition! tr flight-id from-node +FLIGHT-COMPLETED+ from-node 0))

(def (flight-try-takeover! (tr : takeover-tracker) (flight-id : :string)
                           (dead-node : :string) (new-node : :string) (new-epoch : :fixnum))
  => :boolean
  (%flight-transition! tr flight-id dead-node +FLIGHT-TAKEN-OVER+ new-node new-epoch))

;; `O(|flights_on_dead_node|)` single-winner CAS disconnect transfer.
(def (flight-claim-node-disconnect! (tr : takeover-tracker) (dead-node : :string)
                                    (choose-target-fn : :procedure) (new-epoch : :fixnum))
  (let ((raw (concurrent-table-ref (takeover-tracker-by-node-ct tr) dead-node #f)))
    (if (not raw) (values '() 0)
      (let ((snapshot
             (using (bk (:- raw %node-flight-bucket) :- %node-flight-bucket)
               (with-completion-fifo-gate bk.mu
                 (let ((acc '()))
                   (hash-for-each (lambda (_k v) (set! acc (cons v acc))) bk.tbl)
                   acc)))))
        (let lp ((xs snapshot) (claimed '()) (skipped 0))
          (if (null? xs)
            (values (reverse claimed) skipped)
            (let* ((fr (:- (car xs) flight-record))
                   (fid (flight-record-flight-id fr))
                   (tgt (and (fx= (fx-counter-ref (flight-record-state-b fr)) +FLIGHT-ACTIVE+)
                             (choose-target-fn fr))))
              (if (and (string? tgt) (flight-try-takeover! tr fid dead-node tgt new-epoch))
                (lp (cdr xs)
                    (cons `((flight-id . ,fid) (from-node . ,dead-node) (to-node . ,tgt)
                            (epoch . ,new-epoch) (descriptor . ,(flight-record-descriptor fr)))
                          claimed)
                    skipped)
                (lp (cdr xs) claimed (fx+ skipped 1))))))))))

(def (takeover-tracker-stats (tr : takeover-tracker)) => :list
  (using (t tr :- takeover-tracker)
    `((registered . ,(fx-counter-ref t.stat-registered-b))
      (completed . ,(fx-counter-ref t.stat-completed-b))
      (taken-over . ,(fx-counter-ref t.stat-taken-over-b))
      (late-or-duplicate-blocked . ,(fx-counter-ref t.stat-late-blocked-b))
      (zero-sleep-wakeups . ,(fx-counter-ref t.stat-wakeups-b))
      (wakeup-faults . ,(fx-counter-ref t.stat-wakeup-faults-b)))))
