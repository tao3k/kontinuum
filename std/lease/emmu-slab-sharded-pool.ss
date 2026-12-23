;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Topology-Sharded Cache-Line-Isolated EMUU Slab Partition Pool
;;; (`std/lease/emmu-slab-sharded-pool.ss`).
;;;
;;; Eliminates the single-`darena.mu` CLH FIFO lock convoy under N:M SMP scaling:
;;;   - Dynamically derives partition count `S = pow2(2 * procs)` clamped to
;;;     `[1 .. min(64, max-blocks)]` and cache-line padding from
;;;     `(host-hw-cacheline-bytes)` (ZERO hardcoded core/shard/cacheline sizes).
;;;   - Each partition `p` owns disjoint slab IDs `{ bid : (bid & (S-1)) == p }`
;;;     with its own 128B-isolated `AtomicFxBox` spin-gate (0 `Completion`,
;;;     0 `dynamic-wind`, 0 GC allocation), per-partition Seqlock `ws-af`,
;;;     O(1) LIFO `free-stack`, and lazy stride sweep cursor.
;;;   - Strict lock hierarchy: `arena.mu < part[p]` with ZERO nested partition
;;;     gates (multi-partition steal/release always releases `part[p]` before
;;;     acquiring `part[q]`), making deadlock mathematically impossible.
;;;   - Exact global `live-af` and read-only-in-steady-state `peak-af`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast))

(export
  (struct-out emmu-slab-part)
  (struct-out emmu-slab-sharded-pool)
  create-emmu-slab-sharded-pool
  slab-pool-part-for
  slab-pool-part-index
  slab-pool-all-same-part?
  slab-pool-drain-all!
  slab-pool-bump-part-ws!
  slab-pool-live-blocks
  slab-pool-peak-live
  slab-pool-reset-peak!
  slab-pool-alloc-one!
  slab-pool-alloc-batch!
  slab-pool-retain-one!
  slab-pool-retain-if-live-gen!
  slab-pool-release-one!
  slab-pool-release-batch!
  slab-pool-refcount-read
  slab-pool-gen-read
  slab-pool-validate-and-trim-assemble!)

(def (%sp-pow2-le (n : :fixnum)) => :fixnum
  (let lp ((p 1))
    (let ((nxt (##fxarithmetic-shift-left p 1)))
      (if (##fx> nxt n) p (lp nxt)))))

(def (%sp-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt))))
    (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))

(def (%make-padded-fxbox (clw : :fixnum) (init : :fixnum := 0)) => AtomicFxBox
  (let* ((cell (##still-copy (make-vector clw init)))
         (b    (##still-copy (make-atomic-fxbox init))))
    (##unchecked-structure-set! b cell 1 #f #f)
    (:- b AtomicFxBox)))

(defstruct emmu-slab-part
  ((idx         : :fixnum)
   (stride      : :fixnum)
   (max-blocks  : :fixnum)
   (gate-af     : AtomicFxBox)
   (ws-af       : AtomicFxBox)
   (free-stack  : :s32vector)
   (free-top    : :fixnum)
   (scan-cursor : :fixnum)
   (live        : :fixnum))
  id: tao3k/kontinuum#emmu-slab-part
  final: #t)

(defstruct emmu-slab-sharded-pool
  ((part-count   : :fixnum)
   (part-mask    : :fixnum)
   (max-blocks   : :fixnum)
   (parts        : :vector)
   (live-af      : AtomicFxBox)
   (peak-af      : AtomicFxBox)
   (global-ws-af : AtomicFxBox))
  id: tao3k/kontinuum#emmu-slab-sharded-pool
  final: #t)

(def (create-emmu-slab-sharded-pool (max-blocks : :fixnum)) => emmu-slab-sharded-pool
  (let* ((clw     (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8)))
         (tgt     (%sp-pow2-cap (fx* 2 (##current-vm-processor-count)) 4 64))
         (pcount  (if (fx<= max-blocks 1) 1 (%sp-pow2-le (fxmin tgt max-blocks))))
         (pmask   (fx- pcount 1))
         (parts   (make-vector pcount #f)))
    (let lp ((p 0))
      (when (fx< p pcount)
        (let ((cap (fx+ (fxquotient (fx- (fx- max-blocks 1) p) pcount) 1)))
          (vector-set! parts p
            (make-emmu-slab-part
              p pcount max-blocks
              (%make-padded-fxbox clw 0)
              (%make-padded-fxbox clw 0)
              (make-s32vector cap -1)
              0 p 0)))
        (lp (fx+ p 1))))
    (make-emmu-slab-sharded-pool
      pcount pmask max-blocks parts
      (%make-padded-fxbox clw 0)
      (%make-padded-fxbox clw 0)
      (%make-padded-fxbox clw 0))))

(def (slab-pool-part-index (pool : emmu-slab-sharded-pool) (bid : :fixnum)) => :fixnum
  (##fxand bid (emmu-slab-sharded-pool-part-mask pool)))

(def (slab-pool-part-for (pool : emmu-slab-sharded-pool) (bid : :fixnum)) => emmu-slab-part
  (:- (##vector-ref (emmu-slab-sharded-pool-parts pool)
                    (##fxand bid (emmu-slab-sharded-pool-part-mask pool)))
      emmu-slab-part))

(def (slab-pool-all-same-part? (pool : emmu-slab-sharded-pool)
                               (bids : :s32vector) (off : :fixnum) (count : :fixnum)) => :fixnum
  ;; Returns the common partition index `>= 0` if all valid (`bid >= 0`) entries in
  ;; `bids[off..off+count-1]` belong to the same partition, or `-1` if multi-partition/empty.
  (let ((pmask (emmu-slab-sharded-pool-part-mask pool)))
    (let lp ((i 0) (p -1))
      (if (##fx>= i count) p
        (let ((bid (s32vector-ref bids (##fx+ off i))))
          (if (##fx< bid 0)
            (lp (##fx+ i 1) p)
            (let ((bp (##fxand bid pmask)))
              (cond
                ((##fx< p 0) (lp (##fx+ i 1) bp))
                ((##fx= p bp) (lp (##fx+ i 1) p))
                (else -1)))))))))

(def (%part-lock! (pt : emmu-slab-part)) => :void
  (let ((g (emmu-slab-part-gate-af pt)))
    (let spin ((n 0))
      (unless (##fx= (atomic-fxbox-compare-and-swap! g 0 1 (memory-order acquire-release)) 0)
        (when (##fx>= n 8) (thread-yield!))
        (spin (##fx+ n 1)))))
  (void))

(def (%part-unlock! (pt : emmu-slab-part)) => :void
  (atomic-fxbox-set! (emmu-slab-part-gate-af pt) 0 (memory-order release))
  (void))

(defrule (with-part-gate pt body ...)
  (let ((%pt pt))
    (%part-lock! %pt)
    (with-cleanup-fast (%part-unlock! %pt)
      body ...)))

(defrule (with-part-write-gate pt body ...)
  (let* ((%pt pt)
         (%ws (emmu-slab-part-ws-af %pt)))
    (%part-lock! %pt)
    (atomic-fxbox-fetch-add! %ws 1 (memory-order acquire-release))
    (with-cleanup-fast
      (begin
        (atomic-fxbox-fetch-add! %ws 1 (memory-order release))
        (%part-unlock! %pt))
      body ...)))

(def (%open-cb? (closed-b : AtomicFxBox)) => :boolean
  (##fx= (atomic-fxbox-ref closed-b (memory-order acquire)) 0))

(def (%record-live-add! (pool : emmu-slab-sharded-pool) (delta : :fixnum)) => :void
  (when (##fx> delta 0)
    (let* ((live (##fx+ (atomic-fxbox-fetch-add! (emmu-slab-sharded-pool-live-af pool) delta (memory-order acquire-release)) delta))
           (paf  (emmu-slab-sharded-pool-peak-af pool)))
      (when (##fx> live (atomic-fxbox-ref paf (memory-order relaxed)))
        (let cas-lp ()
          (let ((cur (atomic-fxbox-ref paf (memory-order acquire))))
            (when (##fx> live cur)
              (unless (##fx= (atomic-fxbox-compare-and-swap! paf cur live (memory-order acquire-release)) cur)
                (cas-lp))))))))
  (void))

(def (%record-live-sub! (pool : emmu-slab-sharded-pool) (delta : :fixnum)) => :void
  (when (##fx> delta 0)
    (atomic-fxbox-fetch-add! (emmu-slab-sharded-pool-live-af pool) (##fx- 0 delta) (memory-order acquire-release)))
  (void))

(def (slab-pool-live-blocks (pool : emmu-slab-sharded-pool)) => :fixnum
  (atomic-fxbox-ref (emmu-slab-sharded-pool-live-af pool) (memory-order acquire)))

(def (slab-pool-peak-live (pool : emmu-slab-sharded-pool)) => :fixnum
  (atomic-fxbox-ref (emmu-slab-sharded-pool-peak-af pool) (memory-order acquire)))

(def (slab-pool-reset-peak! (pool : emmu-slab-sharded-pool)) => :void
  (atomic-fxbox-set! (emmu-slab-sharded-pool-peak-af pool)
                     (atomic-fxbox-ref (emmu-slab-sharded-pool-live-af pool) (memory-order acquire))
                     (memory-order release))
  (void))

;; Fence all partitions in ascending order after `closed-b = 1` (linearizable destroy barrier).
(def (slab-pool-drain-all! (pool : emmu-slab-sharded-pool)) => :void
  (let ((n (emmu-slab-sharded-pool-part-count pool))
        (parts (emmu-slab-sharded-pool-parts pool)))
    (let lp ((p 0))
      (when (##fx< p n)
        (let ((pt (:- (##vector-ref parts p) emmu-slab-part)))
          (with-part-write-gate pt (void)))
        (lp (##fx+ p 1)))))
  (void))

(def (slab-pool-bump-part-ws! (pool : emmu-slab-sharded-pool) (bid : :fixnum)) => :void
  (when (and (##fx>= bid 0) (##fx< bid (emmu-slab-sharded-pool-max-blocks pool)))
    (let ((pt (slab-pool-part-for pool bid)))
      (with-part-write-gate pt (void))))
  (void))

;; Pop one free slab inside partition `pt` (caller holds `pt` write gate).
(def (%part-pop-free-locked! (pt : emmu-slab-part) (rcs : :s32vector)
                             (tiers : :s32vector) (skinds : :s32vector)) => :fixnum
  (let* ((maxb (emmu-slab-part-max-blocks pt))
         (stk  (emmu-slab-part-free-stack pt))
         (idx  (let pop-lp ((t (emmu-slab-part-free-top pt)))
                 (if (##fx> t 0)
                   (let* ((nt (##fx- t 1)) (cand (s32vector-ref stk nt)))
                     (set! (emmu-slab-part-free-top pt) nt)
                     (if (and (##fx>= cand 0) (##fx< cand maxb) (##fx= (s32vector-ref rcs cand) 0))
                       cand (pop-lp nt)))
                   (let* ((stride (emmu-slab-part-stride pt))
                          (base   (emmu-slab-part-idx pt))
                          (cur    (emmu-slab-part-scan-cursor pt)))
                     (let scan ((i cur) (wrapped? #f))
                       (cond
                         ((and wrapped? (##fx>= i cur)) -1)
                         ((##fx>= i maxb) (if wrapped? -1 (scan base #t)))
                         ((##fx= (s32vector-ref rcs i) 0)
                          (let ((nxt (##fx+ i stride)))
                            (set! (emmu-slab-part-scan-cursor pt) (if (##fx>= nxt maxb) base nxt)))
                          i)
                         (else (scan (##fx+ i stride) wrapped?)))))))))
    (if (##fx< idx 0) -1
      (begin
        (s32vector-set! rcs idx 1)
        (s32vector-set! tiers idx 0)
        (s32vector-set! skinds idx 0)
        (set! (emmu-slab-part-live pt) (##fx+ (emmu-slab-part-live pt) 1))
        idx))))

;; Release one slab inside its owning partition `pt` (caller holds `pt` write gate).
;; Returns new refcount (`>= 0`) or `-1` if already free / invalid.
(def (%part-release-one-locked! (pt : emmu-slab-part) (rcs : :s32vector)
                                (gens : :u64vector) (bid : :fixnum)) => :fixnum
  (let ((rc (s32vector-ref rcs bid)))
    (if (##fx<= rc 0) -1
      (let ((nxt (##fx- rc 1)))
        (s32vector-set! rcs bid nxt)
        (when (##fx= nxt 0)
          (u64vector-set! gens bid (+ (u64vector-ref gens bid) 1))
          (let ((top (emmu-slab-part-free-top pt))
                (stk (emmu-slab-part-free-stack pt)))
            (when (##fx< top (s32vector-length stk))
              (s32vector-set! stk top bid)
              (set! (emmu-slab-part-free-top pt) (##fx+ top 1))))
          (set! (emmu-slab-part-live pt) (##fx- (emmu-slab-part-live pt) 1)))
        nxt))))

(def (%home-part-idx (pool : emmu-slab-sharded-pool)) => :fixnum
  (let ((pmask (emmu-slab-sharded-pool-part-mask pool)))
    (if (##fx= pmask 0) 0
      (##fxand (:- (eq?-hash (current-thread)) :fixnum) pmask))))

(def (slab-pool-alloc-one! (pool : emmu-slab-sharded-pool) (closed-b : AtomicFxBox)
                           (rcs : :s32vector) (tiers : :s32vector) (skinds : :s32vector)) => :fixnum
  (if (not (%open-cb? closed-b)) -1
    (let* ((pcount (emmu-slab-sharded-pool-part-count pool))
           (pmask  (emmu-slab-sharded-pool-part-mask pool))
           (parts  (emmu-slab-sharded-pool-parts pool))
           (p0     (%home-part-idx pool)))
      (let try-p ((step 0))
        (if (##fx>= step pcount) -1
          (let* ((pt  (:- (##vector-ref parts (##fxand (##fx+ p0 step) pmask)) emmu-slab-part))
                 (bid (with-part-write-gate pt
                        (if (%open-cb? closed-b) (%part-pop-free-locked! pt rcs tiers skinds) -1))))
            (if (##fx>= bid 0)
              (begin (%record-live-add! pool 1) bid)
              (if (%open-cb? closed-b) (try-p (##fx+ step 1)) -1))))))))

(def (slab-pool-alloc-batch! (pool : emmu-slab-sharded-pool) (closed-b : AtomicFxBox)
                             (rcs : :s32vector) (tiers : :s32vector) (skinds : :s32vector)
                             (gens : :u64vector) (count : :fixnum)
                             (out-bids : :s32vector) (out-off : :fixnum)) => :boolean
  (cond
    ((##fx<= count 0) #t)
    ((or (not (%open-cb? closed-b))
         (##fx> (##fx+ (slab-pool-live-blocks pool) count) (emmu-slab-sharded-pool-max-blocks pool))) #f)
    (else
     (let* ((pcount (emmu-slab-sharded-pool-part-count pool))
            (pmask  (emmu-slab-sharded-pool-part-mask pool))
            (parts  (emmu-slab-sharded-pool-parts pool))
            (p0     (%home-part-idx pool))
            (got    0))
       (let try-p ((step 0))
         (when (and (##fx< got count) (##fx< step pcount) (%open-cb? closed-b))
           (let* ((pt  (:- (##vector-ref parts (##fxand (##fx+ p0 step) pmask)) emmu-slab-part))
                  (add (with-part-write-gate pt
                         (if (not (%open-cb? closed-b)) 0
                           (let pop ((k 0))
                             (if (##fx>= (##fx+ got k) count) k
                               (let ((bid (%part-pop-free-locked! pt rcs tiers skinds)))
                                 (if (##fx< bid 0) k
                                   (begin
                                     (s32vector-set! out-bids (##fx+ out-off (##fx+ got k)) bid)
                                     (pop (##fx+ k 1)))))))))))
             (when (##fx> add 0)
               (%record-live-add! pool add)
               (set! got (##fx+ got add))))
           (try-p (##fx+ step 1))))
       (if (and (##fx= got count) (%open-cb? closed-b))
         #t
         (begin
           (when (##fx> got 0)
             (slab-pool-release-batch! pool rcs gens out-bids out-off got)
             (let clr ((i 0))
               (when (##fx< i got)
                 (s32vector-set! out-bids (##fx+ out-off i) -1)
                 (clr (##fx+ i 1)))))
           #f))))))

(def (slab-pool-retain-one! (pool : emmu-slab-sharded-pool) (closed-b : AtomicFxBox)
                            (rcs : :s32vector) (max-rc : :fixnum) (bid : :fixnum)) => :fixnum
  (if (or (not (%open-cb? closed-b))
          (##fx< bid 0) (##fx>= bid (emmu-slab-sharded-pool-max-blocks pool))) -1
    (let ((pt (slab-pool-part-for pool bid)))
      (with-part-write-gate pt
        (if (not (%open-cb? closed-b)) -1
          (let ((rc (s32vector-ref rcs bid)))
            (if (or (##fx<= rc 0) (##fx>= rc max-rc)) -1
              (let ((nxt (##fx+ rc 1)))
                (s32vector-set! rcs bid nxt) nxt))))))))

(def (slab-pool-retain-if-live-gen! (pool : emmu-slab-sharded-pool) (closed-b : AtomicFxBox)
                                    (rcs : :s32vector) (gens : :u64vector)
                                    (max-rc : :fixnum) (bid : :fixnum) expected-gen) => :fixnum
  (if (or (not (%open-cb? closed-b))
          (##fx< bid 0) (##fx>= bid (emmu-slab-sharded-pool-max-blocks pool))) 0
    (let ((pt (slab-pool-part-for pool bid)))
      (with-part-write-gate pt
        (if (not (%open-cb? closed-b)) 0
          (let ((rc (s32vector-ref rcs bid))
                (g  (u64vector-ref gens bid)))
            (if (and (##fx> rc 0) (##fx< rc max-rc) (= g expected-gen))
              (begin (s32vector-set! rcs bid (##fx+ rc 1)) 1)
              0)))))))

(def (slab-pool-release-one! (pool : emmu-slab-sharded-pool) (rcs : :s32vector)
                             (gens : :u64vector) (bid : :fixnum)) => :fixnum
  (if (or (##fx< bid 0) (##fx>= bid (emmu-slab-sharded-pool-max-blocks pool))) -1
    (let* ((pt  (slab-pool-part-for pool bid))
           (nxt (with-part-write-gate pt (%part-release-one-locked! pt rcs gens bid))))
      (when (##fx= nxt 0) (%record-live-sub! pool 1))
      nxt)))

(def (slab-pool-release-batch! (pool : emmu-slab-sharded-pool) (rcs : :s32vector)
                               (gens : :u64vector) (bids : :s32vector)
                               (off : :fixnum) (count : :fixnum)) => :fixnum
  (if (##fx<= count 0) 0
    (let ((maxb  (emmu-slab-sharded-pool-max-blocks pool))
          (samep (slab-pool-all-same-part? pool bids off count)))
      (if (##fx>= samep 0)
        ;; Fast path: all valid bids live in a single partition -> ONE spin-gate + ONE live-af sub!
        (let ((pt (:- (##vector-ref (emmu-slab-sharded-pool-parts pool) samep) emmu-slab-part))
              (released 0) (freed 0))
          (with-part-write-gate pt
            (let lp ((i 0))
              (when (##fx< i count)
                (let ((bid (s32vector-ref bids (##fx+ off i))))
                  (when (and (##fx>= bid 0) (##fx< bid maxb))
                    (let ((nxt (%part-release-one-locked! pt rcs gens bid)))
                      (when (##fx>= nxt 0)
                        (set! released (##fx+ released 1))
                        (when (##fx= nxt 0) (set! freed (##fx+ freed 1)))))))
                (lp (##fx+ i 1)))))
          (when (##fx> freed 0) (%record-live-sub! pool freed))
          released)
        ;; Multi-partition fallback: release per-bid under its owning partition (NEVER nested).
        (let lp ((i 0) (released 0) (freed 0))
          (if (##fx>= i count)
            (begin (when (##fx> freed 0) (%record-live-sub! pool freed)) released)
            (let ((bid (s32vector-ref bids (##fx+ off i))))
              (if (and (##fx>= bid 0) (##fx< bid maxb))
                (let* ((pt  (slab-pool-part-for pool bid))
                       (nxt (with-part-write-gate pt (%part-release-one-locked! pt rcs gens bid))))
                  (lp (##fx+ i 1)
                      (if (##fx>= nxt 0) (##fx+ released 1) released)
                      (if (##fx= nxt 0) (##fx+ freed 1) freed)))
                (lp (##fx+ i 1) released freed)))))))))

(def (slab-pool-refcount-read (pool : emmu-slab-sharded-pool) (rcs : :s32vector) (bid : :fixnum)) => :fixnum
  (if (or (##fx< bid 0) (##fx>= bid (emmu-slab-sharded-pool-max-blocks pool))) 0
    (let ((pt (slab-pool-part-for pool bid)))
      (with-part-gate pt (s32vector-ref rcs bid)))))

(def (slab-pool-gen-read (pool : emmu-slab-sharded-pool) (gens : :u64vector) (bid : :fixnum))
  (if (or (##fx< bid 0) (##fx>= bid (emmu-slab-sharded-pool-max-blocks pool))) 0
    (let ((pt (slab-pool-part-for pool bid)))
      (with-part-gate pt (u64vector-ref gens bid)))))

(def (%sp-count-bid-in-prefix (bids : :s32vector) (limit : :fixnum) (bid : :fixnum)) => :fixnum
  (let lp ((k 0) (cnt 0))
    (if (##fx>= k limit) cnt
      (lp (##fx+ k 1) (if (##fx= (s32vector-ref bids k) bid) (##fx+ cnt 1) cnt)))))

;; Partition-fenced liveness + duplicate-bid refcount-capacity validation with zero-leak
;; trailing release (`0` global `a.mu` locks, `0` `Completion` allocations).
(def (slab-pool-validate-and-trim-assemble!
       (pool : emmu-slab-sharded-pool) (closed-b : AtomicFxBox)
       (rcs : :s32vector) (gens : :u64vector)
       (bids : :s32vector) (total : :fixnum) (lim : :fixnum)) => :fixnum
  (if (not (%open-cb? closed-b)) 0
    (let ((maxb  (emmu-slab-sharded-pool-max-blocks pool))
          (samep (slab-pool-all-same-part? pool bids 0 total)))
      (if (##fx>= samep 0)
        ;; Fast path: single partition -> ONE spin-gate validates prefix and releases any trailing gap!
        (let ((pt (:- (##vector-ref (emmu-slab-sharded-pool-parts pool) samep) emmu-slab-part))
              (freed 0))
          (let ((plen
                 (with-part-write-gate pt
                   (if (not (%open-cb? closed-b)) 0
                     (let ((p (let lp ((i 0))
                                (if (##fx>= i lim) i
                                  (let ((bid (s32vector-ref bids i)))
                                    (if (and (##fx>= bid 0) (##fx< bid maxb)
                                             (let ((rc (s32vector-ref rcs bid)))
                                               (and (##fx> rc 0)
                                                    (or (##fx> rc i)
                                                        (##fx< (%sp-count-bid-in-prefix bids i bid) rc)))))
                                      (lp (##fx+ i 1)) i))))))
                       (let rel ((j p))
                         (when (##fx< j total)
                           (let ((bid (s32vector-ref bids j)))
                             (when (and (##fx>= bid 0) (##fx< bid maxb))
                               (let ((rc (s32vector-ref rcs bid)))
                                 (when (##fx> rc (%sp-count-bid-in-prefix bids p bid))
                                   (when (##fx= (%part-release-one-locked! pt rcs gens bid) 0)
                                     (set! freed (##fx+ freed 1)))))))
                           (rel (##fx+ j 1))))
                       p)))))
            (when (##fx> freed 0) (%record-live-sub! pool freed))
            plen))
        ;; Multi-partition: each bid's duplicates share the exact same partition `bid & mask`.
        (let* ((p (let lp ((i 0))
                    (if (##fx>= i lim) i
                      (let ((bid (s32vector-ref bids i)))
                        (if (or (##fx< bid 0) (##fx>= bid maxb)) i
                          (let* ((pt (slab-pool-part-for pool bid))
                                 (ok? (with-part-gate pt
                                        (and (%open-cb? closed-b)
                                             (let ((rc (s32vector-ref rcs bid)))
                                               (and (##fx> rc 0)
                                                    (or (##fx> rc i)
                                                        (##fx< (%sp-count-bid-in-prefix bids i bid) rc))))))))
                            (if ok? (lp (##fx+ i 1)) i)))))))
               (freed 0))
          (let rel ((j p))
            (when (##fx< j total)
              (let ((bid (s32vector-ref bids j)))
                (when (and (##fx>= bid 0) (##fx< bid maxb))
                  (let ((pt (slab-pool-part-for pool bid)))
                    (with-part-write-gate pt
                      (let ((rc (s32vector-ref rcs bid)))
                        (when (##fx> rc (%sp-count-bid-in-prefix bids p bid))
                          (when (##fx= (%part-release-one-locked! pt rcs gens bid) 0)
                            (set! freed (##fx+ freed 1)))))))))
              (rel (##fx+ j 1))))
          (when (##fx> freed 0) (%record-live-sub! pool freed))
          p)))))
