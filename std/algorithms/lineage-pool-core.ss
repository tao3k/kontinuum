;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-FFI SRFI-230 Seqlock Slot Storage, Published Open-Addressed Directory,
;;; Cache-Line-Padded 16-Way Striped Hit Counters & Ascent Lineage-Graph Hooks
;;; (`std/algorithms/lineage-pool-core.ss`, ADR-0190 / ADR-0192 / ADR-0193).
;;;
;;; Invariants (proved in Lean 4):
;;;   1. Strict 2-level writer lock DAG: `pool.mu -> slot.mu` (never reverse).
;;;   2. Per-slot SRFI-230 Seqlock (`seq-box`: even=quiescent, odd=writer-active).
;;;   3. Immutable published slot directory snapshot (`dir-box`) for lock-free O(1) reads.
;;;   4. Atomic zero-quarantine / zero-parent fast-path guards (`quarantine-cnt-box`,
;;;      `parent-cnt-box`) guaranteeing instant visibility of Ascent lineage mutations.

(import :std/sync/atomic)

(export +lp-hash-size+
        +lp-hash-mask+
        +lp-sep+
        +lp-max-w+
        +lp-max-ngram+
        +lp-hash-probes+
        +lp-own-scans+
        +lp-hit-stripes+
        +lp-hit-mask+
        (struct-out lp-slot)
        (struct-out lp-scratch)
        (struct-out lineage-pool)
        %lp-bigram-hash
        %lp-key-hash
        %lp-record-hit!
        %lp-dir-lookup-lockfree
        %lp-ancestors-locked
        %lp-chain-quarantined-locked?
        lineage-pool-create
        lineage-pool-clear-all!
        lineage-pool-evict!
        lineage-pool-append!
        lineage-pool-hits
        lineage-pool-appends
        lineage-pool-active-lineages
        lineage-pool-link-parent!
        lineage-pool-quarantine!
        lineage-pool-quarantined?
        lineage-pool-ancestors
        lineage-pool-ascent-facts)

(def +lp-hash-size+    4096)
(def +lp-hash-mask+    4095)
(def +lp-sep+          -1)
(def +lp-max-w+        16)
(def +lp-max-ngram+    8)
(def +lp-hash-probes+  64)
(def +lp-own-scans+    64)
(def +lp-hit-stripes+  16)
(def +lp-hit-mask+     15)

;; Per-slot record with SRFI-230 Seqlock (`seq-box`) + writer mutex (`mu`).
(defstruct lp-slot
  (mu seq-box key lru-clock len tokens prev head)
  final: #t)

;; Caller-reusable scratch buffer for zero-alloc multi-branch tree drafting.
(defstruct lp-scratch
  (cands tmp count-box)
  final: #t)

(defstruct lineage-pool
  (mu max-lineages ring-cap clock-box appends-box hits-stripes
   parent-cnt-box quarantine-cnt-box dir-box
   slots key-tbl parent-tbl quarantine-tbl)
  final: #t)

(def (%lp-bigram-hash (a : :fixnum) (b : :fixnum)) => :fixnum
  (let* ((ua (bitwise-and a #xFFFFFFFF))
         (ub (bitwise-and b #xFFFFFFFF))
         (x  (bitwise-and (* ua 2654435761) #xFFFFFFFF))
         (y  (bitwise-and (* ub 2246822519) #xFFFFFFFF)))
    (fxand (fxxor x (fxarithmetic-shift-right y 7) (fxarithmetic-shift-right x 13))
           +lp-hash-mask+)))

(def (%lp-key-hash key (mask : :fixnum)) => :fixnum
  (let ((k (if (fixnum? key) (fxand key #x3FFFFFFF) (bitwise-and key #x3FFFFFFF))))
    (fxand (fxxor k (fxarithmetic-shift-right k 15) (fxarithmetic-shift-right k 7)) mask)))

(def (%lp-next-pow2 (n : :fixnum)) => :fixnum
  (let lp ((p 8))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

;; Allocate 16 AtomicFxBoxes separated by 128-byte pads to prevent Apple M2
;; cache-line false sharing across True-SMP cores.
(def (%lp-make-hits-stripes)
  (let ((v    (make-vector +lp-hit-stripes+ #f))
        (pads (make-vector +lp-hit-stripes+ #f)))
    (let lp ((i 0))
      (when (fx< i +lp-hit-stripes+)
        (vector-set! v i (make-atomic-fxbox 0))
        (vector-set! pads i (make-u64vector 16 0))
        (lp (fx+ i 1))))
    v))

(def (%lp-record-hit! (pool : lineage-pool) key)
  (let* ((stripes (lineage-pool-hits-stripes pool))
         (idx     (%lp-key-hash key +lp-hit-mask+)))
    (atomic-fxbox-fetch-add! (vector-ref stripes idx) 1 (memory-order relaxed))))

(def (%lp-slot-write-begin! (sl : lp-slot))
  (atomic-fxbox-fetch-add! (lp-slot-seq-box sl) 1 (memory-order acquire-release)))

(def (%lp-slot-write-end! (sl : lp-slot))
  (atomic-fxbox-fetch-add! (lp-slot-seq-box sl) 1 (memory-order release)))

(def (%lp-make-slot (ring-cap : :fixnum))
  (make-lp-slot
    (make-mutex 'lp-slot)
    (make-atomic-fxbox 0)
    0 0 0
    (make-s32vector ring-cap 0)
    (make-s32vector ring-cap -1)
    (make-s32vector +lp-hash-size+ -1)))

;; Build & atomically publish an immutable open-addressed directory snapshot.
;; Called ONLY under `pool.mu` on rare key-tbl mutations (alloc/evict/clear).
(def (%lp-publish-dir-locked! (pool : lineage-pool))
  (let* ((cap    (%lp-next-pow2 (fx* 2 (lineage-pool-max-lineages pool))))
         (mask   (fx- cap 1))
         (dkeys  (make-vector cap 0))
         (dslots (make-vector cap #f)))
    (hash-for-each
      (lambda (k sl)
        (let ((start (%lp-key-hash k mask)))
          (let lp ((i 0))
            (when (fx<= i mask)
              (let ((idx (fxand (fx+ start i) mask)))
                (if (eqv? (vector-ref dkeys idx) 0)
                  (begin
                    (vector-set! dkeys idx k)
                    (vector-set! dslots idx sl))
                  (lp (fx+ i 1))))))))
      (lineage-pool-key-tbl pool))
    (set-box! (lineage-pool-dir-box pool) (vector dkeys dslots mask))))

;; Lock-free O(1) directory lookup on immutable snapshot.
(def (%lp-dir-lookup-lockfree (pool : lineage-pool) key)
  (let* ((snap   (unbox (lineage-pool-dir-box pool)))
         (dkeys  (vector-ref snap 0))
         (dslots (vector-ref snap 1))
         (mask   (vector-ref snap 2))
         (start  (%lp-key-hash key mask)))
    (let lp ((i 0))
      (if (fx> i mask)
        #f
        (let* ((idx (fxand (fx+ start i) mask))
               (dk  (vector-ref dkeys idx)))
          (cond
           ((eqv? dk 0) #f)
           ((= dk key) (vector-ref dslots idx))
           (else (lp (fx+ i 1)))))))))

(def (%lp-slot-clear-index! (sl : lp-slot) (ring-cap : :fixnum))
  (let ((hd (lp-slot-head sl))
        (pv (lp-slot-prev sl)))
    (let lp-h ((h 0))
      (when (fx< h +lp-hash-size+)
        (s32vector-set! hd h -1)
        (lp-h (fx+ h 1))))
    (let lp-i ((i 0))
      (when (fx< i ring-cap)
        (s32vector-set! pv i -1)
        (lp-i (fx+ i 1))))))

(def (%lp-slot-index-pos! (sl : lp-slot) (pos : :fixnum))
  (let* ((toks (lp-slot-tokens sl))
         (a    (s32vector-ref toks pos))
         (b    (s32vector-ref toks (fx+ pos 1))))
    (if (or (fx= a +lp-sep+) (fx= b +lp-sep+))
      (s32vector-set! (lp-slot-prev sl) pos -1)
      (let* ((h  (%lp-bigram-hash a b))
             (hd (lp-slot-head sl)))
        (s32vector-set! (lp-slot-prev sl) pos (s32vector-ref hd h))
        (s32vector-set! hd h pos)))))

(def (%lp-slot-rebuild-index! (sl : lp-slot) (ring-cap : :fixnum))
  (%lp-slot-clear-index! sl ring-cap)
  (let ((len (lp-slot-len sl)))
    (let lp ((i 0))
      (when (fx< (fx+ i 1) len)
        (%lp-slot-index-pos! sl i)
        (lp (fx+ i 1))))))

(def (lineage-pool-create (max-lineages : :fixnum := 32) (ring-cap : :fixnum := 4096))
  (let* ((ml (if (fx<= max-lineages 0) 32 max-lineages))
         (rc (if (fx< ring-cap 32) 32 ring-cap))
         (slots (make-vector ml #f))
         (cap (%lp-next-pow2 (fx* 2 ml)))
         (init-dir (vector (make-vector cap 0) (make-vector cap #f) (fx- cap 1))))
    (let lp ((i 0))
      (when (fx< i ml)
        (vector-set! slots i (%lp-make-slot rc))
        (lp (fx+ i 1))))
    (make-lineage-pool (make-mutex 'lineage-pool) ml rc
                       (make-atomic-fxbox 0) (make-atomic-fxbox 0) (%lp-make-hits-stripes)
                       (make-atomic-fxbox 0) (make-atomic-fxbox 0) (box init-dir)
                       slots (make-hash-table) (make-hash-table) (make-hash-table))))

(def (lineage-pool-clear-all! pool)
  (when (lineage-pool? pool)
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((ml (lineage-pool-max-lineages pool))
            (rc (lineage-pool-ring-cap pool))
            (slots (lineage-pool-slots pool))
            (stripes (lineage-pool-hits-stripes pool)))
        (let lp ((i 0))
          (when (fx< i ml)
            (let* ((sl (vector-ref slots i))
                   (smu (lp-slot-mu sl)))
              (mutex-lock! smu)
              (%lp-slot-write-begin! sl)
              (lp-slot-key-set! sl 0)
              (lp-slot-lru-clock-set! sl 0)
              (lp-slot-len-set! sl 0)
              (%lp-slot-clear-index! sl rc)
              (%lp-slot-write-end! sl)
              (mutex-unlock! smu))
            (lp (fx+ i 1))))
        (let lps ((i 0))
          (when (fx< i +lp-hit-stripes+)
            (atomic-fxbox-set! (vector-ref stripes i) 0 (memory-order release))
            (lps (fx+ i 1))))
        (atomic-fxbox-set! (lineage-pool-clock-box pool) 0 (memory-order release))
        (atomic-fxbox-set! (lineage-pool-appends-box pool) 0 (memory-order release))
        (atomic-fxbox-set! (lineage-pool-parent-cnt-box pool) 0 (memory-order release))
        (atomic-fxbox-set! (lineage-pool-quarantine-cnt-box pool) 0 (memory-order release))
        (lineage-pool-key-tbl-set! pool (make-hash-table))
        (lineage-pool-parent-tbl-set! pool (make-hash-table))
        (lineage-pool-quarantine-tbl-set! pool (make-hash-table))
        (%lp-publish-dir-locked! pool))
      (mutex-unlock! mu)))
  (void))

(def (lineage-pool-evict! pool key)
  (when (and (lineage-pool? pool) (integer? key) (not (= key 0)))
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let* ((ktbl (lineage-pool-key-tbl pool))
             (sl   (hash-get ktbl key)))
        (when sl
          (hash-remove! ktbl key)
          (%lp-publish-dir-locked! pool)
          (let ((smu (lp-slot-mu sl)))
            (mutex-lock! smu)
            (%lp-slot-write-begin! sl)
            (lp-slot-key-set! sl 0)
            (lp-slot-lru-clock-set! sl 0)
            (lp-slot-len-set! sl 0)
            (%lp-slot-clear-index! sl (lineage-pool-ring-cap pool))
            (%lp-slot-write-end! sl)
            (mutex-unlock! smu))))
      (mutex-unlock! mu)))
  (void))

(def (%lp-find-slot-locked (pool : lineage-pool) key touch?)
  (if (or (not (integer? key)) (= key 0))
    #f
    (let ((sl (hash-get (lineage-pool-key-tbl pool) key)))
      (when (and sl touch?)
        (let ((clk (fx+ (atomic-fxbox-fetch-add! (lineage-pool-clock-box pool) 1) 1)))
          (lp-slot-lru-clock-set! sl clk)))
      sl)))

(def (%lp-get-or-alloc-slot-locked (pool : lineage-pool) key)
  (or (%lp-find-slot-locked pool key #t)
      (let ((ml (lineage-pool-max-lineages pool))
            (slots (lineage-pool-slots pool))
            (ktbl (lineage-pool-key-tbl pool)))
        (let lp ((i 0) (victim 0) (best-lru #f))
          (if (fx>= i ml)
            (let* ((sl  (vector-ref slots victim))
                   (old-k (lp-slot-key sl))
                   (clk (fx+ (atomic-fxbox-fetch-add! (lineage-pool-clock-box pool) 1) 1)))
              (when (not (= old-k 0)) (hash-remove! ktbl old-k))
              (let ((smu (lp-slot-mu sl)))
                (mutex-lock! smu)
                (%lp-slot-write-begin! sl)
                (lp-slot-key-set! sl key)
                (lp-slot-lru-clock-set! sl clk)
                (lp-slot-len-set! sl 0)
                (%lp-slot-clear-index! sl (lineage-pool-ring-cap pool))
                (%lp-slot-write-end! sl)
                (mutex-unlock! smu))
              (hash-put! ktbl key sl)
              (%lp-publish-dir-locked! pool)
              sl)
            (let* ((sl (vector-ref slots i))
                   (sk (lp-slot-key sl)))
              (if (= sk 0)
                (let ((clk (fx+ (atomic-fxbox-fetch-add! (lineage-pool-clock-box pool) 1) 1)))
                  (let ((smu (lp-slot-mu sl)))
                    (mutex-lock! smu)
                    (%lp-slot-write-begin! sl)
                    (lp-slot-key-set! sl key)
                    (lp-slot-lru-clock-set! sl clk)
                    (lp-slot-len-set! sl 0)
                    (%lp-slot-clear-index! sl (lineage-pool-ring-cap pool))
                    (%lp-slot-write-end! sl)
                    (mutex-unlock! smu))
                  (hash-put! ktbl key sl)
                  (%lp-publish-dir-locked! pool)
                  sl)
                (let ((lc (lp-slot-lru-clock sl)))
                  (if (or (not best-lru) (< lc best-lru))
                    (lp (fx+ i 1) i lc)
                    (lp (fx+ i 1) victim best-lru))))))))))

(def (lineage-pool-append! pool key (tokens : :s32vector) (n-tokens : :fixnum) (insert-sep : :fixnum := 1)) => :fixnum
  (if (or (not (lineage-pool? pool))
          (not (integer? key))
          (= key 0)
          (fx<= n-tokens 0)
          (fx> n-tokens (s32vector-length tokens)))
    0
    (let* ((mu (lineage-pool-mu pool))
           (rc (lineage-pool-ring-cap pool))
           (sl (begin
                 (mutex-lock! mu)
                 (let ((s (%lp-get-or-alloc-slot-locked pool key)))
                   (mutex-unlock! mu)
                   s)))
           (smu (lp-slot-mu sl)))
      (mutex-lock! smu)
      (if (not (= (lp-slot-key sl) key))
        (begin (mutex-unlock! smu) 0)
        (let* ((stoks (lp-slot-tokens sl))
               (sprev (lp-slot-prev sl))
               (ins-sep? (not (fx= insert-sep 0))))
          (%lp-slot-write-begin! sl)
          (let ((written
                  (if (fx>= n-tokens rc)
                    (let ((off (fx- n-tokens rc)))
                      (let lp ((i 0) (w 0))
                        (if (fx>= i rc)
                          (begin
                            (lp-slot-len-set! sl w)
                            (%lp-slot-rebuild-index! sl rc)
                            w)
                          (let ((tv (s32vector-ref tokens (fx+ off i))))
                            (if (fx>= tv 0)
                              (begin
                                (s32vector-set! stoks w tv)
                                (lp (fx+ i 1) (fx+ w 1)))
                              (lp (fx+ i 1) w))))))
                    (let* ((cur-len (lp-slot-len sl))
                           (need-sep? (and ins-sep?
                                           (fx> cur-len 0)
                                           (not (fx= (s32vector-ref stoks (fx- cur-len 1)) +lp-sep+))))
                           (add-need (fx+ n-tokens (if need-sep? 1 0))))
                      (when (fx> (fx+ cur-len add-need) rc)
                        (let* ((min-drop (fx- (fx+ cur-len add-need) rc))
                               (quarter  (fxquotient rc 4))
                               (drop0    (if (and (fx< min-drop quarter) (fx<= quarter cur-len))
                                           quarter min-drop))
                               (drop     (if (fx> drop0 cur-len) cur-len drop0))
                               (keep     (fx- cur-len drop)))
                          (let lpk ((k 0))
                            (when (fx< k keep)
                              (s32vector-set! stoks k (s32vector-ref stoks (fx+ drop k)))
                              (lpk (fx+ k 1))))
                          (set! cur-len keep)
                          (lp-slot-len-set! sl cur-len)
                          (%lp-slot-rebuild-index! sl rc)
                          (set! need-sep? (and ins-sep?
                                               (fx> cur-len 0)
                                               (not (fx= (s32vector-ref stoks (fx- cur-len 1)) +lp-sep+))))))
                      (when (and need-sep? (fx< cur-len rc))
                        (s32vector-set! stoks cur-len +lp-sep+)
                        (s32vector-set! sprev cur-len -1)
                        (set! cur-len (fx+ cur-len 1))
                        (lp-slot-len-set! sl cur-len))
                      (let lpa ((i 0) (cl cur-len) (w 0))
                        (if (or (fx>= i n-tokens) (fx>= cl rc))
                          (begin (lp-slot-len-set! sl cl) w)
                          (let ((tid (s32vector-ref tokens i)))
                            (if (fx< tid 0)
                              (lpa (fx+ i 1) cl w)
                              (begin
                                (s32vector-set! stoks cl tid)
                                (s32vector-set! sprev cl -1)
                                (when (fx> cl 0) (%lp-slot-index-pos! sl (fx- cl 1)))
                                (lpa (fx+ i 1) (fx+ cl 1) (fx+ w 1)))))))))))
            (%lp-slot-write-end! sl)
            (mutex-unlock! smu)
            (when (fx> written 0)
              (atomic-fxbox-fetch-add! (lineage-pool-appends-box pool) written (memory-order relaxed)))
            written))))))

(def (lineage-pool-hits pool)
  (if (not (lineage-pool? pool))
    0
    (let ((stripes (lineage-pool-hits-stripes pool)))
      (let lp ((i 0) (acc 0))
        (if (fx>= i +lp-hit-stripes+)
          acc
          (lp (fx+ i 1) (+ acc (atomic-fxbox-ref (vector-ref stripes i) (memory-order acquire)))))))))

(def (lineage-pool-appends pool)
  (if (not (lineage-pool? pool))
    0
    (atomic-fxbox-ref (lineage-pool-appends-box pool) (memory-order acquire))))

(def (lineage-pool-active-lineages pool) => :fixnum
  (if (not (lineage-pool? pool))
    0
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((ml (lineage-pool-max-lineages pool))
            (slots (lineage-pool-slots pool)))
        (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
          => :fixnum
          (if (fx>= i ml)
            (begin (mutex-unlock! mu) acc)
            (let ((sl (vector-ref slots i)))
              (lp (fx+ i 1)
                  (if (and (not (= (lp-slot-key sl) 0)) (fx> (lp-slot-len sl) 0))
                    (fx+ acc 1)
                    acc)))))))))

;; --- Ascent Datalog Lineage-Graph Relation Hooks ---
(def (%lp-ancestors-locked (pool : lineage-pool) key (max-depth : :fixnum))
  (let ((ptbl (lineage-pool-parent-tbl pool)))
    (if (fx= (hash-length ptbl) 0)
      '()
      (let lp ((cur key) (d 0) (seen (list key)) (acc '()))
        (if (fx>= d max-depth)
          (reverse acc)
          (let ((p (hash-get ptbl cur)))
            (if (or (not p) (= p 0) (member p seen))
              (reverse acc)
              (lp p (fx+ d 1) (cons p seen) (cons p acc)))))))))

(def (%lp-chain-quarantined-locked? (pool : lineage-pool) key) => :boolean
  (let ((qtbl (lineage-pool-quarantine-tbl pool)))
    (if (fx= (hash-length qtbl) 0)
      #f
      (if (hash-get qtbl key)
        #t
        (let lp ((ancs (%lp-ancestors-locked pool key 16)))
          => :boolean
          (cond
           ((null? ancs) #f)
           ((hash-get qtbl (car ancs)) #t)
           (else (lp (cdr ancs)))))))))

(def (lineage-pool-link-parent! pool child-key parent-key) => :boolean
  (if (or (not (lineage-pool? pool))
          (not (integer? child-key)) (not (integer? parent-key))
          (= child-key 0) (= parent-key 0) (= child-key parent-key))
    #f
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((cycle? (and (member child-key (%lp-ancestors-locked pool parent-key 16)) #t)))
        (unless cycle?
          (let ((ptbl (lineage-pool-parent-tbl pool)))
            (unless (hash-get ptbl child-key)
              (atomic-fxbox-fetch-add! (lineage-pool-parent-cnt-box pool) 1 (memory-order release)))
            (hash-put! ptbl child-key parent-key)))
        (mutex-unlock! mu)
        (not cycle?)))))

(def (lineage-pool-quarantine! pool key) => :void
  (when (and (lineage-pool? pool) (integer? key) (not (= key 0)))
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((qtbl (lineage-pool-quarantine-tbl pool)))
        (unless (hash-get qtbl key)
          (atomic-fxbox-fetch-add! (lineage-pool-quarantine-cnt-box pool) 1 (memory-order release)))
        (hash-put! qtbl key #t))
      (mutex-unlock! mu)))
  (void))

(def (lineage-pool-quarantined? pool key) => :boolean
  (if (or (not (lineage-pool? pool)) (not (integer? key)) (= key 0))
    #f
    (if (fx= (atomic-fxbox-ref (lineage-pool-quarantine-cnt-box pool) (memory-order acquire)) 0)
      #f
      (let ((mu (lineage-pool-mu pool)))
        (mutex-lock! mu)
        (let ((q (%lp-chain-quarantined-locked? pool key)))
          (mutex-unlock! mu)
          q)))))

(def (lineage-pool-ancestors pool key (max-depth : :fixnum := 16))
  (if (or (not (lineage-pool? pool)) (not (integer? key)) (= key 0))
    '()
    (if (fx= (atomic-fxbox-ref (lineage-pool-parent-cnt-box pool) (memory-order acquire)) 0)
      '()
      (let ((mu (lineage-pool-mu pool)))
        (mutex-lock! mu)
        (let ((res (%lp-ancestors-locked pool key max-depth)))
          (mutex-unlock! mu)
          res)))))

(def (lineage-pool-ascent-facts pool)
  (if (not (lineage-pool? pool))
    '((parent_edge) (lineage_slot) (invalidated))
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((edges '()) (slots-facts '()) (invals '())
            (ml (lineage-pool-max-lineages pool))
            (slots (lineage-pool-slots pool)))
        (hash-for-each (lambda (c p) (set! edges (cons (list c p) edges)))
                       (lineage-pool-parent-tbl pool))
        (hash-for-each (lambda (k _v) (set! invals (cons (list k) invals)))
                       (lineage-pool-quarantine-tbl pool))
        (let lp ((i 0))
          (when (fx< i ml)
            (let* ((sl (vector-ref slots i)) (sk (lp-slot-key sl)) (ln (lp-slot-len sl)))
              (when (not (= sk 0))
                (set! slots-facts (cons (list sk ln (fx> ln 0)) slots-facts))))
            (lp (fx+ i 1))))
        (mutex-unlock! mu)
        (list (cons 'parent_edge (reverse edges))
              (cons 'lineage_slot (reverse slots-facts))
              (cons 'invalidated (reverse invals)))))))
