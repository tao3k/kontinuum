;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Functional Multi-Pool Interval-Graph SRAM Lifetime & Offset Planner
;;; (`kernel/s-tile-lang/sram-lifetime.ss`).
;;;
;;; Mechanically certified by
;;; `dev/proofs/lean/STileLang/SramLifetimeAndTailSplitSoundness.lean`:
;;;   - Theorem 1 (`alignUp_dvd`, `staggerBank_sound`): hardware alignment &
;;;     4-way 256B UB bank-group staggering (`addr >= 1024`, `addr % 256 == 0`).
;;;   - Theorem 2 (`planAll_sound`): every pair of buffers with overlapping live
;;;     intervals `[birth, death]` receives strictly disjoint byte ranges
;;;     `[off, off + size)` within its on-chip SRAM pool (`ub`, `l1`, `l0a`,
;;;     `l0b`, `l0c`, or GPU `shared`).
;;;   - Theorem 3 (`sram_reuse_strictly_dominates_bump`): disjoint prologue /
;;;     mainloop / epilogue buffers reuse identical SRAM offsets, strictly
;;;     beating monotonic bump allocation and preventing 176 KiB UB overflows.
;;;
;;; Strictly ZERO C/FFI, ZERO Python, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .@ .cc .call object?)
        "./receipt-base.ss"
        "./features/ascend/memory.ss"
        "./pipe-session.ss")

(export
  +default-sram-lifetime-caps+
  (struct-out sram-live-buf)
  (struct-out sram-placed-buf)
  make-checked-sram-live-buf
  sram-pool-base-offset
  sram-pool-min-align
  sram-lives-overlap?
  sram-bytes-overlap?
  plan-sram-lifetimes
  sram-lifetime-plan-valid?
  emit-sram-lifetime-decls
  sram-lifetime-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

;; Default single-core on-chip SRAM pool ceilings (bytes):
;;   - `ub`: 176 KiB (`180224` B) safe static Ascend 910B/910C ceiling
;;   - `l1` / `l0a` / `l0b` / `l0c`: DaVinci 910B/910C capacities
;;   - `shared`: conservative 32 KiB GPU threadgroup/shared ceiling
(def +default-sram-lifetime-caps+
  '((ub     . 180224)
    (l1     . 524288)
    (l0a    . 65536)
    (l0b    . 65536)
    (l0c    . 131072)
    (shared . 32768)))

(def (%valid-sram-pool? p) => :boolean
  (if (memq p '(ub l1 l0a l0b l0c shared)) #t #f))

(def (sram-pool-base-offset (pool : :symbol)) => :fixnum
  (if (eq? pool 'ub) +npu-ub-base-offset-bytes+ 0))

(def (sram-pool-min-align (pool : :symbol)) => :fixnum
  (case pool
    ((ub)         256)  ;; 256B bank-group granularity (implies 32B DMA alignment)
    ((l1 l0a l0b) 512)  ;; 512B DaVinci fractal alignment
    ((l0c)        1024) ;; 1024B FP32 L0C fractal accumulator alignment
    ((shared)     128)  ;; 128B GPU shared/threadgroup cacheline alignment
    (else (error "sram-pool-min-align: unknown SRAM pool" pool))))

(def (%pool-c-qualifier (pool : :symbol)) => :symbol
  (case pool
    ((ub)  '__ubuf__)
    ((l1)  '__cbuf__)
    ((l0a) '__ca__)
    ((l0b) '__cb__)
    ((l0c) '__cc__)
    (else  'shared)))

(defstruct sram-live-buf
  ((name          : :symbol)
   (pool          : :symbol)
   (bytes         : :fixnum)
   (align-bytes   : :fixnum)
   (birth         : :fixnum)
   (death         : :fixnum)
   (double-buffer : :fixnum)
   (bank-group    : :fixnum)) ;; -1 = auto-cycle {0..3} for UB; 0..3 = pinned
  transparent: #t
  final: #t
  id: tao3k/kontinuum#sram-live-buf)

(defstruct sram-placed-buf
  ((name        : :symbol)
   (pool        : :symbol)
   (offset      : :fixnum)
   (eff-bytes   : :fixnum)
   (align-bytes : :fixnum)
   (birth       : :fixnum)
   (death       : :fixnum)
   (bank-group  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#sram-placed-buf)

(def (%pow2-pos? (n : :fixnum)) => :boolean
  (and (fx> n 0) (fx= (fxand n (fx- n 1)) 0)))

(def (make-checked-sram-live-buf
       (name : :symbol)
       (pool : :symbol)
       (bytes : :fixnum)
       (birth : :fixnum)
       (death : :fixnum)
       align-bytes: (align-opt #f)
       double-buffer: (db : :fixnum := 1)
       bank-group: (grp : :fixnum := -1))
  => sram-live-buf
  (unless (%valid-sram-pool? pool)
    (error "make-checked-sram-live-buf: unsupported SRAM pool" pool name))
  (unless (and (fixnum? bytes) (fx> bytes 0))
    (error "make-checked-sram-live-buf: bytes must be positive" bytes name))
  (unless (and (fixnum? birth) (fixnum? death) (fx>= birth 0) (fx<= birth death))
    (error "make-checked-sram-live-buf: invalid live range [birth, death]" birth death name))
  (unless (or (fx= db 1) (fx= db 2))
    (error "make-checked-sram-live-buf: double-buffer must be 1 or 2" db name))
  (unless (and (fixnum? grp) (fx>= grp -1) (fx<= grp 3))
    (error "make-checked-sram-live-buf: bank-group must be -1 (auto) or in [0, 3]" grp name))
  (let* ((min-al (sram-pool-min-align pool))
         (al     (if align-opt
                   (begin
                     (unless (and (fixnum? align-opt) (%pow2-pos? align-opt) (fx>= align-opt min-al))
                       (error "make-checked-sram-live-buf: align must be pow2 >= pool min align"
                              align-opt min-al name))
                     align-opt)
                   min-al)))
    (make-sram-live-buf name pool bytes al birth death db grp)))

;; Exact Scheme mirror of Lean 4 `livesOverlap` & `bytesOverlap`
(def (sram-lives-overlap? (b1 : :fixnum) (d1 : :fixnum) (b2 : :fixnum) (d2 : :fixnum)) => :boolean
  (and (fx<= b1 d2) (fx<= b2 d1)))

(def (sram-bytes-overlap? (o1 : :fixnum) (s1 : :fixnum) (o2 : :fixnum) (s2 : :fixnum)) => :boolean
  (and (fx< o1 (fx+ o2 s2)) (fx< o2 (fx+ o1 s1))))

(def (%buf-eff-bytes (b : sram-live-buf)) => :fixnum
  (let* ((raw (fx* (sram-live-buf-bytes b) (sram-live-buf-double-buffer b)))
         (al  (if (eq? (sram-live-buf-pool b) 'ub) 32 (sram-live-buf-align-bytes b))))
    (npu-align-up raw al)))

;; Deterministic insertion sort: earlier birth first, then larger effective size,
;; then lexicographical symbol name (guarantees deterministic canonical packing).
(def (%buf-before? (a : sram-live-buf) (b : sram-live-buf)) => :boolean
  (let ((ba (sram-live-buf-birth a))
        (bb (sram-live-buf-birth b)))
    (cond
      ((fx< ba bb) #t)
      ((fx> ba bb) #f)
      (else
       (let ((sa (%buf-eff-bytes a))
             (sb (%buf-eff-bytes b)))
         (cond
           ((fx> sa sb) #t)
           ((fx< sa sb) #f)
           (else (string<? (symbol->string (sram-live-buf-name a))
                           (symbol->string (sram-live-buf-name b))))))))))

(def (%sort-bufs (bs : :list))
  (let lp ((rem bs) (acc '()))
    (if (null? rem)
      acc
      (let ((x (car rem)))
        (lp (cdr rem)
            (let ins ((ys acc))
              (if (or (null? ys) (%buf-before? x (car ys)))
                (cons x ys)
                (cons (car ys) (ins (cdr ys))))))))))

(def (%aligned-candidate (cur : :fixnum) (base : :fixnum) (al : :fixnum)
                         (pool : :symbol) (grp : :fixnum))
  => :fixnum
  (let ((start (if (fx< cur base) base cur)))
    (if (and (eq? pool 'ub) (fx>= grp 0))
      (let ((st (npu-stagger-ub-offset start grp)))
        (if (fx= (fxmodulo st al) 0) st (npu-align-up st al)))
      (npu-align-up start al))))

;; Exact constructive mirror of Lean 4 `findFirstFit` + jump-past-conflict optimization:
;; when `[cand, cand + sz)` conflicts with live placed buffer `p`, immediately jump
;; `cur` to `p.offset + p.eff-bytes` (which strictly advances `cand` past `p`).
(def (%find-conflict (cand-off : :fixnum) (sz : :fixnum)
                     (birth : :fixnum) (death : :fixnum)
                     (placed : :list))
  (let lp ((ps placed))
    (if (null? ps)
      #f
      (let ((p (car ps)))
        (if (and (sram-lives-overlap? birth death
                                      (sram-placed-buf-birth p) (sram-placed-buf-death p))
                 (sram-bytes-overlap? cand-off sz
                                      (sram-placed-buf-offset p) (sram-placed-buf-eff-bytes p)))
          p
          (lp (cdr ps)))))))

(def (%find-first-fit (b : sram-live-buf) (placed : :list)
                      (base : :fixnum) (cap : :fixnum) (auto-grp : :fixnum))
  (let* ((pool (sram-live-buf-pool b))
         (al   (sram-live-buf-align-bytes b))
         (sz   (%buf-eff-bytes b))
         (b0   (sram-live-buf-birth b))
         (d0   (sram-live-buf-death b))
         (grp  (if (eq? pool 'ub)
                 (if (fx>= (sram-live-buf-bank-group b) 0)
                   (sram-live-buf-bank-group b)
                   (fxmodulo auto-grp 4))
                 -1)))
    (let lp ((cur base) (steps 0))
      (let ((cand (%aligned-candidate cur base al pool grp)))
        (if (or (fx> (fx+ cand sz) cap) (fx> steps 4096))
          #f
          (let ((hit (%find-conflict cand sz b0 d0 placed)))
            (if (not hit)
              (make-sram-placed-buf
                (sram-live-buf-name b)
                pool
                cand
                sz
                al
                b0
                d0
                (if (eq? pool 'ub) (fxmodulo (fxquotient cand 256) 4) -1))
              (let ((jump (fxmax (fx+ cand al)
                                 (fx+ (sram-placed-buf-offset hit)
                                      (sram-placed-buf-eff-bytes hit)))))
                (lp jump (fx+ steps 1))))))))))

(def (%pool-cap (pool : :symbol) (caps : :list)) => :fixnum
  (let ((p (assq pool caps)))
    (if p (cdr p)
        (let ((d (assq pool +default-sram-lifetime-caps+)))
          (if d (cdr d) 65536)))))

;; Independent post-verifier certifying Lean 4 Theorem 2 invariants on any plan.
(def (sram-lifetime-plan-valid? plan-rcpt) => :boolean
  (if (and (object? plan-rcpt)
           (.@ plan-rcpt admitted?)
           (let ((allocs (.@ plan-rcpt allocations))
                 (caps   (.@ plan-rcpt pool-caps)))
             (let lp ((xs allocs))
               (if (null? xs)
                 #t
                 (let* ((p    (car xs))
                        (pool (sram-placed-buf-pool p))
                        (off  (sram-placed-buf-offset p))
                        (sz   (sram-placed-buf-eff-bytes p))
                        (al   (sram-placed-buf-align-bytes p))
                        (b0   (sram-placed-buf-birth p))
                        (d0   (sram-placed-buf-death p))
                        (base (sram-pool-base-offset pool))
                        (cap  (%pool-cap pool caps)))
                   (if (not (and (fx>= off base)
                                 (fx> sz 0)
                                 (fx> al 0)
                                 (fx= (fxmodulo off al) 0)
                                 (fx<= (fx+ off sz) cap)))
                     #f
                     (let lp2 ((ys (cdr xs)))
                       (if (null? ys)
                         (lp (cdr xs))
                         (let ((q (car ys)))
                           (if (and (eq? pool (sram-placed-buf-pool q))
                                    (sram-lives-overlap? b0 d0
                                                         (sram-placed-buf-birth q)
                                                         (sram-placed-buf-death q))
                                    (sram-bytes-overlap? off sz
                                                         (sram-placed-buf-offset q)
                                                         (sram-placed-buf-eff-bytes q)))
                             #f
                             (lp2 (cdr ys))))))))))))
    #t
    #f))

;; Plan non-overlapping aligned SRAM offsets across all pools for a list of
;; `sram-live-buf` descriptors.
(def (plan-sram-lifetimes
       (bufs : :list)
       pool-caps: (caps : :list := +default-sram-lifetime-caps+))
  (let* ((pools '(ub l1 l0a l0b l0c shared))
         (plan-pool
           (lambda (pool)
             (let* ((pbufs  (%sort-bufs (filter (lambda (b) (eq? (sram-live-buf-pool b) pool)) bufs)))
                    (base   (sram-pool-base-offset pool))
                    (cap    (%pool-cap pool caps))
                    (st-sum (let lp ((xs pbufs) (s base))
                              (if (null? xs) s (lp (cdr xs) (fx+ s (%buf-eff-bytes (car xs))))))))
               (let lp ((rem pbufs) (placed '()) (idx 0) (peak base) (ov #f))
                 (if (null? rem)
                   (let* ((ord   (reverse placed))
                          (ok?   (not ov))
                          (saved (if ok? (fxmax 0 (fx- st-sum peak)) 0)))
                     (list pool ok? ov peak st-sum saved cap ord))
                   (let ((res (%find-first-fit (car rem) placed base cap idx)))
                     (if res
                       (let ((hi (fx+ (sram-placed-buf-offset res)
                                      (sram-placed-buf-eff-bytes res))))
                         (lp (cdr rem) (cons res placed) (fx+ idx 1) (fxmax peak hi) ov))
                       (lp '() placed idx peak (sram-live-buf-name (car rem))))))))))
         (per-pool (map plan-pool pools))
         (non-empty (filter (lambda (r) (pair? (list-ref r 7))) per-pool))
         (all-ok?   (let lp ((rs per-pool))
                      (if (null? rs) #t (and (list-ref (car rs) 1) (lp (cdr rs))))))
         (ov-pools  (map car (filter (lambda (r) (not (list-ref r 1))) per-pool)))
         (allocs    (apply append (map (lambda (r) (list-ref r 7)) per-pool)))
         (tot-st    (let lp ((rs non-empty) (acc 0))
                      (if (null? rs) acc (lp (cdr rs) (fx+ acc (list-ref (car rs) 4))))))
         (tot-pk    (let lp ((rs non-empty) (acc 0))
                      (if (null? rs) acc (lp (cdr rs) (fx+ acc (list-ref (car rs) 3))))))
         (tot-sv    (fxmax 0 (fx- tot-st tot-pk)))
         (ratio     (if (fx> tot-pk 0)
                      (npu-round-3 (fl/ (exact->inexact tot-st) (exact->inexact tot-pk)))
                      1.0))
         (summaries (map (lambda (r)
                           (list (list-ref r 0)
                                 (cons 'admitted?        (list-ref r 1))
                                 (cons 'overflow-buffer  (list-ref r 2))
                                 (cons 'peak-bytes       (list-ref r 3))
                                 (cons 'static-sum-bytes (list-ref r 4))
                                 (cons 'saved-bytes      (list-ref r 5))
                                 (cons 'cap-bytes        (list-ref r 6))))
                         non-empty))
         (rcpt      (.cc ReceiptBase.
                         receipt-kind:       'sram-lifetime-plan
                         admitted?:          all-ok?
                         reason:             (if all-ok? 'admitted 'sram-lifetime-pool-overflow)
                         pool-caps:          caps
                         overflow-pools:     ov-pools
                         pool-summaries:     summaries
                         allocations:        allocs
                         total-static-bytes: tot-st
                         total-peak-bytes:   tot-pk
                         total-saved-bytes:  tot-sv
                         compression-ratio:  ratio)))
    (if (and all-ok? (not (sram-lifetime-plan-valid? rcpt)))
      (error "plan-sram-lifetimes: internal verifier invariant failed" rcpt)
      rcpt)))

;; Single-source CST pointer declaration emitter from a certified lifetime plan.
;;   - For NPU pools (`ub`, `l1`, `l0a`, `l0b`, `l0c`): emits typed bare-CCE
;;     offset pointers `(__ubuf__ T*)((uintptr_t)off)` (0 drift with planner).
;;   - For GPU `shared`: emits one compact `arena[peak]` plus typed sub-slices.
(def (emit-sram-lifetime-decls
       plan-rcpt
       lowering: (L #f)
       elem-type-alist: (et-alist '()))
  => :list
  (unless (sram-lifetime-plan-valid? plan-rcpt)
    (error "emit-sram-lifetime-decls: SRAM lifetime plan not certified valid"
           (and (object? plan-rcpt) (.@ plan-rcpt reason))))
  (let* ((allocs     (.@ plan-rcpt allocations))
         (shared-all (filter (lambda (p) (eq? (sram-placed-buf-pool p) 'shared)) allocs))
         (npu-all    (filter (lambda (p) (not (eq? (sram-placed-buf-pool p) 'shared))) allocs))
         (shared-pk  (let lp ((xs shared-all) (m 0))
                       (if (null? xs) m
                           (lp (cdr xs)
                               (fxmax m (fx+ (sram-placed-buf-offset (car xs))
                                             (sram-placed-buf-eff-bytes (car xs))))))))
         (shared-decls
           (if (null? shared-all)
             '()
             (cons (if (object? L)
                     (.call L .local-arr 'uchar 'kont_smem_arena shared-pk)
                     `(shared-array uchar kont_smem_arena ,shared-pk))
                   (map (lambda (p)
                          (let* ((nm  (sram-placed-buf-name p))
                                 (off (sram-placed-buf-offset p))
                                 (ty  (let ((e (assq nm et-alist))) (if e (cdr e) 'float)))
                                 (pty (if (object? L) (.call L .lptr-rw ty) `(,ty *))))
                            `(decl ,pty ,nm (cast ,pty (+ kont_smem_arena (u ,off))))))
                        shared-all))))
         (npu-decls
           (map (lambda (p)
                  (let* ((nm   (sram-placed-buf-name p))
                         (pool (sram-placed-buf-pool p))
                         (qual (%pool-c-qualifier pool))
                         (off  (sram-placed-buf-offset p))
                         (ty   (let ((e (assq nm et-alist))) (if e (cdr e) 'float))))
                    `(decl (,qual ,ty *) ,nm
                           (cast (,qual ,ty *) (cast uintptr_t (ul ,off))))))
                npu-all)))
    (append shared-decls npu-decls)))

(def (sram-lifetime-receipt->hash rcpt)
  (hash ("admitted"           (.@ rcpt admitted?))
        ("reason"             (symbol->string (.@ rcpt reason)))
        ("overflow_pools"     (map symbol->string (.@ rcpt overflow-pools)))
        ("total_static_bytes" (.@ rcpt total-static-bytes))
        ("total_peak_bytes"   (.@ rcpt total-peak-bytes))
        ("total_saved_bytes"  (.@ rcpt total-saved-bytes))
        ("compression_ratio"  (.@ rcpt compression-ratio))
        ("allocations"
         (map (lambda (p)
                (hash ("name"        (symbol->string (sram-placed-buf-name p)))
                      ("pool"        (symbol->string (sram-placed-buf-pool p)))
                      ("offset"      (sram-placed-buf-offset p))
                      ("eff_bytes"   (sram-placed-buf-eff-bytes p))
                      ("align_bytes" (sram-placed-buf-align-bytes p))
                      ("birth"       (sram-placed-buf-birth p))
                      ("death"       (sram-placed-buf-death p))
                      ("bank_group"  (sram-placed-buf-bank-group p))))
              (.@ rcpt allocations)))))
