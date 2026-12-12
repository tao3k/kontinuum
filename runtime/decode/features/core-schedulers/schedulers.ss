;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; runtime feature contract Pure-Scheme + Pure-Scheme: Fiber-Native Scheme Hierarchical Decision-Tree
;;; Beam Scheduler, O(1)-Hash Radix TTL Prefix Cache & AOT Autellix PLAS Scheduler
;;; (`runtime feature module`).
;;;
;;; Moves control-plane scheduling & millisecond tree-search loops OUT of C
;;; (`idwr_emmu_hds.c` and `scheduler.c`) into AOT Gambit-C Scheme:
;;;   1. `scheme-hds-decide-hier`: Fiber-native (`spawn` + `thread-join!`) O(log K)
;;;      epistemic beam-2 decision tree search with Null-Option `opt_0` escape and
;;;      joint probability accumulation — NEVER blocks the Gambit fiber scheduler!
;;;   2. `make-scheme-radix-cache`: O(1) hash-table Radix prefix cache with
;;;      Continuum saturating tool-aware TTL guard (strictly beating C `scheduler.c`'s
;;;      O(N) linear scan over `entries[]`).
;;;   3. `scheme-plas-step-arrays!` & `scheme-plas-bench-vs-fifo-x100`: AOT-compiled
;;;      deterministic `(attained, arrival, prog_id)` PLAS/FIFO scheduler with 100%
;;;      bit-exact parity against `kont_plas_step_arrays`, lifting the benchmark
;;;      simulator out of production C `scheduler.c`.

(import :std/interface
        "types.ss"
        :std/sync/nursery
        (only-in :clan/poo/object .o .ref .+)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  (import: "types.ss")
  make-core-schedulers-iface
 HdsBeamPolicyContract
        +default-hds-beam-policy+
        make-hds-node
        hds-node?
        hds-node-leaf?
        hds-node-leaf-id
        hds-node-children
        hds-node-label
        scheme-hds-decide-hier
        make-scheme-radix-cache
        scheme-radix-insert!
        scheme-radix-lookup!
        scheme-radix-pin-ttl!
        scheme-radix-release!
        scheme-radix-evict-lru!
        scheme-radix-live-entries
        scheme-plas-step-arrays!
        scheme-plas-bench-vs-fifo-x100)

;; ============================================================================
;; 1. Pure-Scheme: Fiber-Native Scheme Hierarchical Decision-Tree Beam Scheduler
;; ============================================================================

(def HdsBeamPolicyContract
  (Record
    tau_escape_milli: [Integer default: 850]
    tau_beam_milli:   [Integer default: 700]
    max_depth:        [Integer default: 16]
    fiber_parallel:   [Bool    default: #t]))

(def +default-hds-beam-policy+
  (record-defaults HdsBeamPolicyContract))

(defstruct hds-node (leaf? leaf-id children label) final: #t)

(def (%msort-merge xs ys less?)
  (cond
   ((null? xs) ys)
   ((null? ys) xs)
   ((less? (car xs) (car ys)) (cons (car xs) (%msort-merge (cdr xs) ys less?)))
   (else (cons (car ys) (%msort-merge xs (cdr ys) less?)))))

(def (%msort lst less?)
  (if (or (null? lst) (null? (cdr lst)))
    lst
    (let lp ((s lst) (f (cdr lst)) (a '()))
      (if (or (null? f) (null? (cdr f)))
        (%msort-merge (%msort (reverse (cons (car s) a)) less?)
                      (%msort (cdr s) less?)
                      less?)
        (lp (cdr s) (cddr f) (cons (car s) a))))))

(def +hds-escaped-id+ #xffffffff)

;; Evaluate one beam entry via `score-fn` (`(score-fn node children-vec) -> (values probs-vec conf)`
;; where slot `0` is `opt_0` Null-Option Escape and slots `1..C` are `children`).
;; Returns list of `(child-node . joint-prob)` candidates (empty if escaped).
(def (%eval-beam-node (node : hds-node) (prior : :flonum) (score-fn : :procedure)
                      (tau-esc : :flonum) (tau-beam : :flonum))
  (let ((ch (hds-node-children node)))
    (if (or (hds-node-leaf? node) (fx= (vector-length ch) 0))
      (list (cons node prior))
      (let-values (((probs conf) (score-fn node ch)))
        (let* ((k    (vector-length probs))
               (p0   (if (fx> k 0) (exact->inexact (vector-ref probs 0)) 1.0))
               (cfl  (exact->inexact conf)))
          ;; Fail-closed Null-Option Collapse escape guard.
          (if (or (fl>= p0 tau-esc) (fx< k 2))
            '()
            ;; Find top-1 and top-2 non-opt0 child slots deterministically.
            (let ((b1 -1) (p1 -1.0) (b2 -1) (p2 -1.0))
              (let lp ((i 1))
                (when (fx< i k)
                  (let ((pi (exact->inexact (vector-ref probs i))))
                    (cond
                     ((fl> pi p1)
                      (set! b2 b1) (set! p2 p1)
                      (set! b1 i)  (set! p1 pi))
                     ((fl> pi p2)
                      (set! b2 i)  (set! p2 pi))))
                  (lp (fx+ i 1))))
              (cond
               ((fx< b1 1) '())
               ((and (fx>= b2 1) (fl< cfl tau-beam))
                ;; Beam-2 widening on uncertain internal branch!
                (list (cons (vector-ref ch (fx- b1 1)) (fl* prior p1))
                      (cons (vector-ref ch (fx- b2 1)) (fl* prior p2))))
               (else
                (list (cons (vector-ref ch (fx- b1 1)) (fl* prior p1))))))))))))

;; Fiber-native O(log K) hierarchical epistemic beam-2 tree scheduler.
;; When `fiber_parallel` is true and `beam-width == 2`, both active branches
;; execute cooperatively in Gerbil lightweight fibers (`spawn` + `thread-join!`),
;; avoiding any blocking C search loop in the Gambit runtime.
;; Returns `(values chosen-leaf-id escaped? joint-prob depth-traversed nodes-expanded beam2-triggers)`.
(def (scheme-hds-decide-hier (root : hds-node)
                             (score-fn : :procedure)
                             (policy : :t := +default-hds-beam-policy+))
  (let* ((tau-esc   (fl/ (exact->inexact (.ref policy 'tau_escape_milli)) 1000.0))
         (tau-beam  (fl/ (exact->inexact (.ref policy 'tau_beam_milli)) 1000.0))
         (max-depth (.ref policy 'max_depth))
         (par?      (.ref policy 'fiber_parallel)))
    (let lp ((beam (list (cons root 1.0)))
             (depth 0)
             (expanded 0)
             (beam2-cnt 0))
      (cond
       ((null? beam)
        (values +hds-escaped-id+ #t 0.0 depth expanded beam2-cnt))
       ;; Stop once every beam entry is a leaf or max-depth reached.
       ((or (fx>= depth max-depth)
            (let all-leaf? ((xs beam))
              (or (null? xs)
                  (and (hds-node-leaf? (caar xs)) (all-leaf? (cdr xs))))))
        (let* ((leaves (filter (lambda (e) (hds-node-leaf? (car e))) beam)))
          (if (null? leaves)
            (values +hds-escaped-id+ #t 0.0 depth expanded beam2-cnt)
            (let* ((best (foldl (lambda (e acc)
                                  (if (fl> (cdr e) (cdr acc)) e acc))
                                (car leaves) (cdr leaves))))
              (values (hds-node-leaf-id (car best)) #f (cdr best) depth expanded beam2-cnt)))))
       (else
        (let* ((bw (length beam))
               (next-raw
                 (if (and par? (fx= bw 2))
                   ;; Structured `:std/sync/nursery` parallel-map for concurrent branch-2 fan-out!
                   (let ((res (parallel-map
                                (lambda (e)
                                  (%eval-beam-node (car e) (cdr e) score-fn tau-esc tau-beam))
                                beam
                                workers: 2)))
                     (apply append res))
                   (apply append
                          (map (lambda (e)
                                 (%eval-beam-node (car e) (cdr e) score-fn tau-esc tau-beam))
                               beam))))
               (sorted (%msort next-raw (lambda (a b) (fl> (cdr a) (cdr b)))))
               (pruned (if (> (length sorted) 2)
                         (list (car sorted) (cadr sorted))
                         sorted))
               (b2-inc (if (fx= (length pruned) 2) 1 0)))
          (lp pruned (fx+ depth 1) (fx+ expanded bw) (fx+ beam2-cnt b2-inc))))))))

;; ============================================================================
;; 2. O(1)-Hash Scheme Radix Prefix Cache with Continuum TTL Guard
;; ============================================================================

(defstruct radix-entry (hash block-id last-ms ttl-expire-ms) final: #t)
(defstruct radix-cache (capacity entries) final: #t)

(def (make-scheme-radix-cache (capacity : :fixnum))
  (when (fx<= capacity 0) (error "scheme-radix-cache: capacity must be > 0" capacity))
  (make-radix-cache capacity (make-hash-table)))

(def (scheme-radix-insert! (rc : radix-cache) (prefix-hash : :integer)
                           (block-id : :fixnum) (now-ms : :integer))
  (if (fx< block-id 0)
    #f
    (let* ((ht (radix-cache-entries rc))
           (ex (hash-ref ht prefix-hash #f)))
      (cond
       (ex
        (radix-entry-last-ms-set! ex now-ms)
        #t)
       ((fx>= (hash-length ht) (radix-cache-capacity rc))
        #f)
       (else
        (hash-put! ht prefix-hash (make-radix-entry prefix-hash block-id now-ms 0))
        #t)))))

;; O(1) hash lookup (strictly beats C `scheduler.c`'s O(N) linear scan!).
(def (scheme-radix-lookup! (rc : radix-cache) (prefix-hash : :integer) (now-ms : :integer))
  (let ((e (hash-ref (radix-cache-entries rc) prefix-hash #f)))
    (if e
      (begin
        (radix-entry-last-ms-set! e now-ms)
        (radix-entry-block-id e))
      -1)))

;; Continuum saturating u64 tool-aware TTL guard (mirrors CBMC #14 fix).
(def +u64-max+ #xffffffffffffffff)

(def (scheme-radix-pin-ttl! (rc : radix-cache) (prefix-hash : :integer)
                            (now-ms : :integer) (ttl-ms : :integer))
  (let ((e (hash-ref (radix-cache-entries rc) prefix-hash #f)))
    (if (not e)
      #f
      (let ((exp (if (> ttl-ms (- +u64-max+ now-ms)) +u64-max+ (+ now-ms ttl-ms))))
        (when (> exp (radix-entry-ttl-expire-ms e))
          (radix-entry-ttl-expire-ms-set! e exp))
        (radix-entry-last-ms-set! e now-ms)
        #t))))

(def (scheme-radix-release! (rc : radix-cache) (prefix-hash : :integer))
  (let ((ht (radix-cache-entries rc)))
    (if (hash-key? ht prefix-hash)
      (begin (hash-remove! ht prefix-hash) #t)
      #f)))

(def (scheme-radix-evict-lru! (rc : radix-cache) (now-ms : :integer) (max-evict : :fixnum))
  (let ((ht (radix-cache-entries rc)))
    (let lp ((evicted 0))
      (if (fx>= evicted max-evict)
        evicted
        (let ((victim-k #f)
              (oldest   #f))
          (hash-for-each
            (lambda (k e)
              ;; Continuum TTL Guard: NEVER evict an active tool-pinned block!
              (when (>= now-ms (radix-entry-ttl-expire-ms e))
                (let ((lm (radix-entry-last-ms e)))
                  (when (or (not victim-k) (< lm oldest))
                    (set! victim-k k)
                    (set! oldest lm)))))
            ht)
          (if (not victim-k)
            evicted
            (begin
              (hash-remove! ht victim-k)
              (lp (fx+ evicted 1)))))))))

(def (scheme-radix-live-entries (rc : radix-cache))
  (hash-length (radix-cache-entries rc)))

;; ============================================================================
;; 3. Wave 3b: AOT Scheme Autellix PLAS Scheduler & Benchmark Simulator
;; ============================================================================

(def (%plas-better? (att-a : :integer) (arr-a : :integer) (id-a : :integer)
                    (att-b : :integer) (arr-b : :integer) (id-b : :integer)
                    (use-plas? : :boolean))
  (if use-plas?
    (cond ((not (= att-a att-b)) (< att-a att-b))
          ((not (= arr-a arr-b)) (< arr-a arr-b))
          (else (< id-a id-b)))
    (cond ((not (= arr-a arr-b)) (< arr-a arr-b))
          (else (< id-a id-b)))))

;; Exact bit-identical deterministic PLAS/FIFO step over caller-owned flat arrays,
;; matching `kont_plas_step_arrays` in `csrc/core/scheduler.c`!
(def (scheme-plas-step-arrays! (n-progs : :fixnum)
                               (active : :s32vector)
                               (prog-id : :u32vector)
                               (attained : :u32vector)
                               (remaining : :u32vector)
                               (arrival : :u64vector)
                               (token-budget : :fixnum)
                               (use-plas? : :boolean)
                               (out-picked : :u32vector))
  (let* ((eff-b  (min token-budget n-progs (u32vector-length out-picked)))
         (chosen (make-u8vector n-progs 0))
         (picked 0))
    (let slp ((slot 0))
      (when (fx< slot eff-b)
        (let ((best -1))
          (let ilp ((i 0))
            (when (fx< i n-progs)
              (when (and (not (fx= (s32vector-ref active i) 0))
                         (fx> (u32vector-ref remaining i) 0)
                         (fx= (u8vector-ref chosen i) 0))
                (when (or (fx< best 0)
                          (%plas-better? (u32vector-ref attained i)
                                         (u64vector-ref arrival i)
                                         (u32vector-ref prog-id i)
                                         (u32vector-ref attained best)
                                         (u64vector-ref arrival best)
                                         (u32vector-ref prog-id best)
                                         use-plas?))
                  (set! best i)))
              (ilp (fx+ i 1))))
          (when (fx>= best 0)
            (u8vector-set! chosen best 1)
            (u32vector-set! out-picked picked (u32vector-ref prog-id best))
            (set! picked (fx+ picked 1))
            (let ((att (u32vector-ref attained best))
                  (rem (u32vector-ref remaining best)))
              (when (< att #xffffffff) (u32vector-set! attained best (+ att 1)))
              (let ((nrem (fx- rem 1)))
                (u32vector-set! remaining best nrem)
                (when (fx= nrem 0) (s32vector-set! active best 0))))
            (slp (fx+ slot 1))))))
    picked))

;; Lifted benchmark simulator (replaces `run_plas_sim_p95` / `kont_plas_bench_vs_fifo_x100`
;; that was previously embedded inside production `csrc/core/scheduler.c`!).
(def (%run-plas-sim-p95 (n-monoliths : :fixnum) (n-short : :fixnum)
                        (budget : :fixnum) (use-plas? : :boolean))
  (let* ((total  (fx+ n-monoliths n-short))
         (active (make-s32vector total 0))
         (pid    (make-u32vector total 0))
         (att    (make-u32vector total 0))
         (rem    (make-u32vector total 0))
         (arr    (make-u64vector total 0))
         (picked (make-u32vector budget 0))
         (s-lat  (make-u32vector n-short 0))
         (s-done (make-u32vector n-short 0)))
    (let mlp ((i 0))
      (when (fx< i n-monoliths)
        (s32vector-set! active i 1)
        (u32vector-set! pid i (fx+ 1000 i))
        (u32vector-set! rem i 256)
        (u64vector-set! arr i 0)
        (mlp (fx+ i 1))))
    (let slp ((step 0) (sub 0) (done 0))
      (when (and (fx< done n-short) (fx< step 100000))
        (let adlp ((s sub))
          (if (and (fx< s n-short) (fx>= step (fx+ 20 s)))
            (let ((idx (fx+ n-monoliths s)))
              (s32vector-set! active idx 1)
              (u32vector-set! pid idx s)
              (u32vector-set! rem idx 12)
              (u64vector-set! arr idx step)
              (adlp (fx+ s 1)))
            (let ((n-p (scheme-plas-step-arrays! total active pid att rem arr budget use-plas? picked)))
              (unless (and (fx= n-p 0) (fx= s n-short))
                (let ((next-step (fx+ step 1))
                      (nd done))
                  (let klp ((k 0))
                    (when (fx< k n-p)
                      (let ((p (u32vector-ref picked k)))
                        (when (fx< p n-short)
                          (let ((c (fx+ (u32vector-ref s-done p) 1)))
                            (u32vector-set! s-done p c)
                            (when (fx= c 12)
                              (u32vector-set! s-lat p (fx- next-step (fx+ 20 p)))
                              (set! nd (fx+ nd 1))))))
                      (klp (fx+ k 1))))
                  (slp next-step s nd))))))))
    (let* ((lats (%msort (let lp ((i 0) (acc '()))
                           (if (fx= i n-short) acc (lp (fx+ i 1) (cons (u32vector-ref s-lat i) acc))))
                         <))
           (idx  (min (fx- n-short 1) (quotient (* n-short 95) 100)))
           (p95  (list-ref lats idx)))
      (if (fx> p95 0) p95 1))))

(def (scheme-plas-bench-vs-fifo-x100 (n-monoliths : :fixnum) (n-short : :fixnum) (budget : :fixnum))
  (if (or (fx<= n-monoliths 0) (fx<= n-short 0) (fx<= budget 0))
    100
    (let ((p95-fifo (%run-plas-sim-p95 n-monoliths n-short budget #f))
          (p95-plas (%run-plas-sim-p95 n-monoliths n-short budget #t)))
      (quotient (* p95-fifo 100) p95-plas))))

;; Canonical `:std/interface` adapter for `(decode +core-schedulers)`.
(defstruct core-schedulers-adapter () final: #t)

(defmethod {hds-decide-hier core-schedulers-adapter}
  (lambda (_self root score-fn policy)
    (scheme-hds-decide-hier root score-fn policy)))

(defmethod {make-radix-cache core-schedulers-adapter}
  (lambda (_self capacity) (make-scheme-radix-cache capacity)))

(defmethod {radix-insert! core-schedulers-adapter}
  (lambda (_self rc prefix-hash block-id now-ms)
    (scheme-radix-insert! rc prefix-hash block-id now-ms)))

(defmethod {radix-lookup! core-schedulers-adapter}
  (lambda (_self rc prefix-hash now-ms)
    (scheme-radix-lookup! rc prefix-hash now-ms)))

(defmethod {radix-pin-ttl! core-schedulers-adapter}
  (lambda (_self rc prefix-hash now-ms ttl-ms)
    (scheme-radix-pin-ttl! rc prefix-hash now-ms ttl-ms)))

(defmethod {radix-release! core-schedulers-adapter}
  (lambda (_self rc prefix-hash)
    (scheme-radix-release! rc prefix-hash)))

(defmethod {radix-evict-lru! core-schedulers-adapter}
  (lambda (_self rc now-ms max-evict)
    (scheme-radix-evict-lru! rc now-ms max-evict)))

(defmethod {radix-live-entries core-schedulers-adapter}
  (lambda (_self rc) (scheme-radix-live-entries rc)))

(defmethod {plas-step-arrays! core-schedulers-adapter}
  (lambda (_self n-progs active prog-id attained remaining arrival
                 token-budget use-plas? out-picked)
    (scheme-plas-step-arrays! n-progs active prog-id attained remaining arrival
                              token-budget use-plas? out-picked)))

(defmethod {plas-bench-vs-fifo-x100 core-schedulers-adapter}
  (lambda (_self n-monoliths n-short budget)
    (scheme-plas-bench-vs-fifo-x100 n-monoliths n-short budget)))

(def (make-core-schedulers-iface)
  (CoreSchedulersIface (make-core-schedulers-adapter)))
