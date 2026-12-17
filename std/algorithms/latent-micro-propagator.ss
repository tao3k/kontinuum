;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Embedding-Free Cache-Resident
;;; Latent Micro-Propagator with Rank-1 Sherman-Morrison RLS, Unboxed Bigram
;;; Transition Prior, Zero-Copy Slice Sketching & Persistent Overlap Actor
;;; (`std/algorithms/latent-micro-propagator.ss`).
;;;
;;; Formal Feature Name:        `latent-micro-propagator`
;;; Formal Implementation Name: `embedding-free-rls-bigram-propagator-with-persistent-actor-overlap`
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward runtime imports.
;;;   - Strictly `0 B` external DRAM weight traffic during drafting: entire RLS state
;;;     (`64 KiB`), active session prototypes (`<= 1 MiB`), flat bigram transition
;;;     table (`64 KiB`), and Engram table (`<= 917 KiB`) stay resident in private L2.
;;;   - Zero per-step heap allocations on `latent-propagator-propose-into!` and
;;;     `latent-propagator-select-prefix-spine` (preallocated scratch buffers + direct
;;;     slice sketching `latent-sketch-hidden-slice-into!`, eliminating per-node row copies).
;;;   - Persistent reusable async P-Core Overlap Actor replaces per-wave thread spawn.
;;;   - Strictly `0-ULP` lossless: drafting NEVER alters target logits or acceptance.

(import :std/sync/atomic :std/error
        :std/sync/channel
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/contracts/objects
        "sherman-morrison-rls.ss"
        "spherical-cone-gumbel.ss"
        "suffix-automaton.ss"
        "ngram-engram.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-make host-thread-start!))

(declare (block) (standard-bindings) (extended-bindings))

(export
  +latent-default-dim+ +latent-default-active-cap+ +latent-bigram-slots+
  (struct-out latent-propagator-state) (struct-out latent-overlap-handle)
  make-latent-propagator-core latent-propagator-memory-bytes latent-propagator-reset!
  latent-sketch-hidden-slice-into! latent-sketch-hidden-into!
  latent-propagator-observe-verified! latent-propagator-propose-into!
  latent-propagator-rank-closed-set latent-propagator-select-prefix-spine
  latent-propagator-launch-overlap! latent-propagator-join-overlap!
  latent-propagator-close-overlap! LatentMicroPropagatorBase.
  latent-micro-propagator-fault-count reset-latent-micro-propagator-fault-count!
  latent-sketch-bounds-valid? latent-propagator-dims-valid? latent-micro-propagator-sealed?)

(def *latent-micro-propagator-fault-count* (make-atomic-fxbox 0))
(def (latent-micro-propagator-fault-count) => :fixnum (atomic-fxbox-ref *latent-micro-propagator-fault-count* (memory-order acquire)))
(def (reset-latent-micro-propagator-fault-count!) => :void (atomic-fxbox-set! *latent-micro-propagator-fault-count* 0 (memory-order release)) (void))
(def (%latent-micro-propagator-record-fault! _e) (atomic-fxbox-fetch-add! *latent-micro-propagator-fault-count* 1 (memory-order relaxed)) (void))

(def +latent-default-dim+        64)
(def +latent-default-active-cap+ 2048)
(def +latent-bigram-slots+       4096) ; power of two: 4096 * 16B = 64 KiB in L2
(def +latent-bigram-mask+        4095)
(def +latent-bigram-probe+       4)
(def +latent-max-tree-nodes+     64)

(defstruct latent-propagator-state
  (latent-dim
   active-cap
   rls                  ;; `rls-projector-state` (`d -> d` closed-form Rank-1 RLS)
   engram               ;; `engram-table` or #f (L2/UMA N-gram prior)
   suffix               ;; `%suffix-drafter` (unboxed s32vector suffix automaton)
   proto-toks           ;; s32vector[active-cap]
   proto-vecs           ;; f64vector[active-cap * d] (unit-norm latent prototypes)
   proto-counts         ;; u32vector[active-cap]
   tok->slot            ;; hash-table: tok-id -> slot in [0..n-active)
   n-active             ;; current active session prototype count
   ctx-ring             ;; s32vector[16] recent verified tokens
   ctx-len              ;; count of tokens in ctx-ring
   has-prev-sketch?     ;; #t once at least one hidden state was observed
   prev-sketch          ;; f64vector[d]
   cur-sketch           ;; f64vector[d]
   pred-sketch          ;; f64vector[d]
   scratch-h            ;; f32vector (lazily grown for UMA mid-layer read)
   ;; Preallocated zero-allocation hot-path scratch buffers
   scratch-ctx          ;; s32vector[32]
   scratch-out-t        ;; u32vector[4]
   scratch-out-s        ;; u16vector[4]
   scratch-draft        ;; s32vector[32]
   scratch-z-cur        ;; f64vector[d]
   scratch-z-nxt        ;; f64vector[d]
   scratch-scores       ;; f64vector[64]
   scratch-chosen       ;; u8vector[64]
   ;; Flat L2 open-addressed bigram transition prior (64 KiB total)
   bg-keys              ;; u64vector[4096] (0 = empty)
   bg-next              ;; s32vector[4096]
   bg-counts            ;; u32vector[4096]
   ;; Persistent reusable async P-Core Overlap Actor (`:std/sync/channel` + `:std/sync/completion`)
   ov-mu                ;; lifecycle mutex guarded solely by `with-completion-fifo-gate`
   ov-req-ch            ;; native lock-free FIFO `:std/sync/channel` (or #f when closed)
   ov-actor             ;; #f or live background Actor thread
   ov-req-seq           ;; monotonic request epoch
   ov-done-seq          ;; monotonic completion epoch
   ov-result            ;; latest result list
   ov-closed?           ;; monotonic once-closed shutdown flag
   ov-spawns            ;; diagnostic counter (stays <= 1 across entire session!)
   ;; Telemetry counters
   total-drafts
   bigram-hits
   total-overlap-ms)
  transparent: #t
  final: #t)

(defstruct latent-overlap-handle
  (seq t0-ms comp)
  transparent: #t
  final: #t)

(def (latent-propagator-dims-valid? latent-dim active-cap) => :boolean
  (if (and (fixnum? latent-dim) (fixnum? active-cap)
           (fx>= latent-dim 16) (fx<= latent-dim 128)
           (fx>= active-cap 64) (fx<= active-cap 8192))
    #t #f))

(def (latent-sketch-bounds-valid? h-len off H out-len d) => :boolean
  (if (and (fixnum? h-len) (fixnum? off) (fixnum? H) (fixnum? out-len) (fixnum? d)
           (fx>= off 0) (fx> H 0) (fx<= H (fx- h-len off))
           (fx> d 0) (fx<= d out-len))
    #t #f))

(def (%push-ctx-ring! (st : latent-propagator-state) (tk : :fixnum)) => :void
  (let ((ring (latent-propagator-state-ctx-ring st))
        (clen (latent-propagator-state-ctx-len st)))
    (if (fx< clen 16)
      (begin
        (s32vector-set! ring clen tk)
        (set! (latent-propagator-state-ctx-len st) (fx+ clen 1)))
      (begin
        (subs32vector-move! ring 1 16 ring 0)
        (s32vector-set! ring 15 tk)))))

(def (%normalize-f64-inplace! (vec : :f64vector) (base : :fixnum) (d : :fixnum)) => :void
  (let ((ss (let slp ((j 0) (a 0.0))
              (if (fx>= j d) a
                (let ((v (f64vector-ref vec (fx+ base j))))
                  (slp (fx+ j 1) (fl+ a (fl* v v))))))))
    (when (fl> ss 1.0e-12)
      (let ((inv (fl/ 1.0 (flsqrt ss))))
        (do ((j 0 (fx+ j 1))) ((fx>= j d))
          (let ((idx (fx+ base j)))
            (f64vector-set! vec idx (fl* (f64vector-ref vec idx) inv))))))))

(def (%now-ms) (* 1000.0 (host-clock-now-s)))

;; Zero-allocation 56-bit fixnum bigram key & probe hash (zero bignum boxing).
(def (%bigram-key (a : :fixnum) (b : :fixnum))
  (let* ((ua (fxand a #x0FFFFFFF))
         (ub (fxand b #x0FFFFFFF))
         (k  (fxior (fxarithmetic-shift-left ua 28) ub)))
    (if (fx= k 0) 1 k)))

(def (%bigram-hash-idx (k : :fixnum))
  (let* ((lo (fxand k #x0FFFFFFF))
         (hi (fxarithmetic-shift-right k 28))
         (h  (fxxor (fx* lo 26544357) (fx* hi 16777619))))
    (fxand (fxxor h (fxarithmetic-shift-right h 16)) +latent-bigram-mask+)))

(def (%bigram-observe! (st : latent-propagator-state) (a : :fixnum) (b : :fixnum) (nxt : :fixnum))
  (let* ((keys (latent-propagator-state-bg-keys st))
         (nxts (latent-propagator-state-bg-next st))
         (cnts (latent-propagator-state-bg-counts st))
         (k    (%bigram-key a b))
         (base (%bigram-hash-idx k)))
    (let lp ((p 0) (weak-idx -1) (weak-c #x7fffffff))
      (if (fx>= p +latent-bigram-probe+)
        (when (fx>= weak-idx 0)
          (u64vector-set! keys weak-idx k)
          (s32vector-set! nxts weak-idx nxt)
          (u32vector-set! cnts weak-idx 1))
        (let* ((idx (fxand (fx+ base p) +latent-bigram-mask+))
               (ek  (u64vector-ref keys idx)))
          (cond
           ((= ek 0)
            (u64vector-set! keys idx k)
            (s32vector-set! nxts idx nxt)
            (u32vector-set! cnts idx 1))
           ((= ek k)
            (let ((cur-n (s32vector-ref nxts idx))
                  (cur-c (u32vector-ref cnts idx)))
              (if (fx= cur-n nxt)
                (u32vector-set! cnts idx (fxmin 65535 (fx+ cur-c 1)))
                (if (fx<= cur-c 1)
                  (begin
                    (s32vector-set! nxts idx nxt)
                    (u32vector-set! cnts idx 1))
                  (u32vector-set! cnts idx (fx- cur-c 1))))))
           (else
            (let ((c (u32vector-ref cnts idx)))
              (if (fx< c weak-c)
                (lp (fx+ p 1) idx c)
                (lp (fx+ p 1) weak-idx weak-c))))))))))

(def (%bigram-query (st : latent-propagator-state) (a : :fixnum) (b : :fixnum) (min-cnt : :fixnum))
  (let* ((keys (latent-propagator-state-bg-keys st))
         (nxts (latent-propagator-state-bg-next st))
         (cnts (latent-propagator-state-bg-counts st))
         (k    (%bigram-key a b))
         (base (%bigram-hash-idx k)))
    (let lp ((p 0))
      (if (fx>= p +latent-bigram-probe+)
        #f
        (let* ((idx (fxand (fx+ base p) +latent-bigram-mask+))
               (ek  (u64vector-ref keys idx)))
          (cond
           ((= ek 0) #f)
           ((= ek k)
            (and (fx>= (u32vector-ref cnts idx) min-cnt)
                 (s32vector-ref nxts idx)))
           (else (lp (fx+ p 1)))))))))

(def (make-latent-propagator-core (latent-dim +latent-default-dim+)
                                  (active-cap +latent-default-active-cap+)
                                  (engram-tbl #f))
  (let* ((d   (fxmax 16 (fxmin 128 latent-dim)))
         (cap (fxmax 64 (fxmin 8192 active-cap)))
         (rls (make-rls-projector d d forgetting: 0.985 reg-lambda: 1.0))
         (eng (or engram-tbl (make-engram-table-raw 65536 4 2 #f)))
         (suf (make-suffix-drafter 2 8 8192)))
    (make-latent-propagator-state
      d cap rls eng suf
      (make-s32vector cap -1)
      (make-f64vector (* cap d) 0.0)
      (make-u32vector cap 0)
      (make-hash-table)
      0
      (make-s32vector 16 0)
      0
      #f
      (make-f64vector d 0.0)
      (make-f64vector d 0.0)
      (make-f64vector d 0.0)
      (make-f32vector 4096 0.0)
      ;; Preallocated scratch buffers
      (make-s32vector 32 0)
      (make-u32vector 4 0)
      (make-u16vector 4 0)
      (make-s32vector 32 0)
      (make-f64vector d 0.0)
      (make-f64vector d 0.0)
      (make-f64vector +latent-max-tree-nodes+ 0.0)
      (make-u8vector  +latent-max-tree-nodes+ 0)
      ;; Flat L2 bigram transition prior (64 KiB)
      (make-u64vector +latent-bigram-slots+ 0)
      (make-s32vector +latent-bigram-slots+ -1)
      (make-u32vector +latent-bigram-slots+ 0)
      ;; Persistent overlap Actor synchronization (`:std/sync/channel` + `:std/sync/completion`)
      (make-completion-fifo-gate 'latent-overlap-mu)
      #f
      #f
      0 0
      '()
      #f
      0
      ;; Telemetry
      0 0 0.0)))

(def (latent-propagator-memory-bytes (st : latent-propagator-state))
  (let ((d   (latent-propagator-state-latent-dim st))
        (cap (latent-propagator-state-active-cap st))
        (eng (latent-propagator-state-engram st)))
    (+ (* d d 8 2)                              ;; RLS P + W (f64)
       (* cap d 8)                              ;; active prototypes (f64)
       (* cap 8)                                ;; proto-toks + proto-counts
       (* +latent-bigram-slots+ 16)             ;; L2 bigram table (64 KiB)
       (if eng (engram-capacity-footprint-bytes (engram-table-capacity eng)) 0))))

(def (latent-propagator-reset! (st : latent-propagator-state) (prompt-toks '()))
  (rls-projector-reset! (latent-propagator-state-rls st))
  (suffix-drafter-reset! (latent-propagator-state-suffix st))
  (let ((eng (latent-propagator-state-engram st)))
    (when eng (engram-reset! eng)))
  (hash-clear! (latent-propagator-state-tok->slot st))
  (s32vector-fill! (latent-propagator-state-proto-toks st) -1)
  (f64vector-fill! (latent-propagator-state-proto-vecs st) 0.0)
  (u32vector-fill! (latent-propagator-state-proto-counts st) 0)
  (u64vector-fill! (latent-propagator-state-bg-keys st) 0)
  (s32vector-fill! (latent-propagator-state-bg-next st) -1)
  (u32vector-fill! (latent-propagator-state-bg-counts st) 0)
  (set! (latent-propagator-state-n-active st) 0)
  (set! (latent-propagator-state-ctx-len st) 0)
  (set! (latent-propagator-state-has-prev-sketch? st) #f)
  (set! (latent-propagator-state-bigram-hits st) 0)
  (let ((eng  (latent-propagator-state-engram st))
        (suf  (latent-propagator-state-suffix st))
        (ring (latent-propagator-state-ctx-ring st)))
    (let lp ((xs prompt-toks) (n 0))
      (when (pair? xs)
        (let ((tk (car xs)))
          (suffix-drafter-ingest! suf tk)
          (let ((clen (latent-propagator-state-ctx-len st)))
            (when (fx>= clen 2)
              (%bigram-observe! st
                                (s32vector-ref ring (fx- clen 2))
                                (s32vector-ref ring (fx- clen 1))
                                tk))
            (when (and eng (fx>= clen 2))
              (let ((ord (fxmin 4 clen)))
                (engram-insert! eng ring (fx- clen ord) ord tk 850)))
            (%push-ctx-ring! st tk))
          (lp (cdr xs) (fx+ n 1))))))
  st)

;; Safe fail-closed bounds guard + zero-copy loop-interchanged signed strided-block
;; orthogonal sketch (`h-f32[off..off+H) -> unit-norm R^d`).
(def (%latent-sketch-hidden-slice-unsafe! (h-f32 : :f32vector) (off : :fixnum) (H : :fixnum)
                                          (out-f64 : :f64vector) (d : :fixnum))
  (declare (not safe))
  (let* ((stride32? (##fx= (##fxand d 31) 0))
         (d2 (##fx+ d d)) (d3 (##fx+ d2 d)) (d4 (##fx+ d2 d2))
         (d5 (##fx+ d4 d)) (d6 (##fx+ d4 d2)) (d7 (##fx+ d4 d3)) (d8 (##fx+ d4 d4))
         (H-unroll (##fx- H d7)))
    (let lp-j ((j 0) (ss 0.0))
      (if (##fx>= j d)
        (let ((inv (if (##fl> ss 1.0e-12) (##fl/ 1.0 (##flsqrt ss)) 0.0)))
          (let lp-n ((k 0))
            (if (##fx>= k d) out-f64
              (begin
                (##f64vector-set! out-f64 k (##fl* (##f64vector-ref out-f64 k) inv))
                (lp-n (##fx+ k 1))))))
        (let ((acc
               (if stride32?
                 (let ((pos-first? (##fx= (##fxand (##fxarithmetic-shift-right j 4) 1) 0)))
                   (let lp-u ((i j) (blk 0) (acc 0.0))
                     (if (##fx< i H-unroll)
                       (let* ((p (##fx+ off i))
                              (delta (##fl- (##fl+ (##fl- (##fl+ (##fl- (##fl+ (##fl- (##f32vector-ref h-f32 p)
                                                                                      (##f32vector-ref h-f32 (##fx+ p d)))
                                                                               (##f32vector-ref h-f32 (##fx+ p d2)))
                                                                        (##f32vector-ref h-f32 (##fx+ p d3)))
                                                                 (##f32vector-ref h-f32 (##fx+ p d4)))
                                                          (##f32vector-ref h-f32 (##fx+ p d5)))
                                                   (##f32vector-ref h-f32 (##fx+ p d6)))
                                            (##f32vector-ref h-f32 (##fx+ p d7)))))
                         (lp-u (##fx+ i d8) (##fx+ blk 8)
                               (if pos-first? (##fl+ acc delta) (##fl- acc delta))))
                       (let lp-rem ((i i) (blk blk) (acc acc))
                         (if (##fx>= i H) acc
                           (let ((v (##f32vector-ref h-f32 (##fx+ off i))))
                             (lp-rem (##fx+ i d) (##fx+ blk 1)
                                     (if (##fx= (##fxand (##fx+ blk (##fxarithmetic-shift-right i 4)) 1) 0)
                                       (##fl+ acc v) (##fl- acc v)))))))))
                 (let lp-i ((i j) (blk 0) (acc 0.0))
                   (if (##fx>= i H) acc
                     (let ((v (##f32vector-ref h-f32 (##fx+ off i))))
                       (lp-i (##fx+ i d) (##fx+ blk 1)
                             (if (##fx= (##fxand (##fx+ blk (##fxarithmetic-shift-right i 4)) 1) 0)
                               (##fl+ acc v) (##fl- acc v)))))))))
          (##f64vector-set! out-f64 j acc)
          (lp-j (##fx+ j 1) (##fl+ ss (##fl* acc acc))))))))

(def (latent-sketch-hidden-slice-into! (h-f32 : :f32vector) (off : :fixnum) (H : :fixnum)
                                       (out-f64 : :f64vector) (d : :fixnum))
  (unless (latent-sketch-bounds-valid? (f32vector-length h-f32) off H (f64vector-length out-f64) d)
    (error "latent-sketch-hidden-slice-into!: out-of-bounds slice"
           off H (f32vector-length h-f32) d (f64vector-length out-f64)))
  (%latent-sketch-hidden-slice-unsafe! h-f32 off H out-f64 d))

(def (latent-sketch-hidden-into! (h-f32 : :f32vector) (H : :fixnum)
                                 (out-f64 : :f64vector) (d : :fixnum))
  (latent-sketch-hidden-slice-into! h-f32 0 H out-f64 d))

(def (%upsert-token-prototype! (st : latent-propagator-state) (tok : :fixnum) (sketch : :f64vector))
  (let* ((d   (latent-propagator-state-latent-dim st))
         (cap (latent-propagator-state-active-cap st))
         (ht  (latent-propagator-state-tok->slot st))
         (hit (hash-get ht tok))
         (slot (or hit
                   (let ((na (latent-propagator-state-n-active st)))
                     (if (fx< na cap)
                       (begin
                         (set! (latent-propagator-state-n-active st) (fx+ na 1))
                         (s32vector-set! (latent-propagator-state-proto-toks st) na tok)
                         (u32vector-set! (latent-propagator-state-proto-counts st) na 0)
                         (hash-put! ht tok na)
                         na)
                       (let* ((ev (fxmodulo (fxabs tok) cap))
                              (old (s32vector-ref (latent-propagator-state-proto-toks st) ev)))
                         (when (fx>= old 0) (hash-remove! ht old))
                         (s32vector-set! (latent-propagator-state-proto-toks st) ev tok)
                         (u32vector-set! (latent-propagator-state-proto-counts st) ev 0)
                         (hash-put! ht tok ev)
                         ev))))))
    (let* ((vecs (latent-propagator-state-proto-vecs st))
           (cnts (latent-propagator-state-proto-counts st))
           (c    (u32vector-ref cnts slot))
           (base (fx* slot d))
           (alpha (if (fx= c 0) 1.0 (max 0.15 (/ 1.0 (exact->inexact (fx+ c 1))))))
           (beta  (- 1.0 alpha)))
      (u32vector-set! cnts slot (fx+ c 1))
      (do ((j 0 (fx+ j 1))) ((fx>= j d))
        (let ((idx (fx+ base j)))
          (f64vector-set! vecs idx
            (fl+ (fl* beta (f64vector-ref vecs idx))
                 (fl* alpha (f64vector-ref sketch j))))))
      (%normalize-f64-inplace! vecs base d))))

;; Observe ONE verified target token (+ optional live UMA hidden state `h-f32`)
;; and update Rank-1 Sherman-Morrison RLS + prototypes + Bigram + Engram + Suffix.
(def (latent-propagator-observe-verified! (st : latent-propagator-state) (tok : :fixnum)
                                          (h-f32 #f) (H 0))
  (let* ((d    (latent-propagator-state-latent-dim st))
         (eng  (latent-propagator-state-engram st))
         (suf  (latent-propagator-state-suffix st))
         (ring (latent-propagator-state-ctx-ring st))
         (clen (latent-propagator-state-ctx-len st)))
    (suffix-drafter-ingest! suf tok)
    (when (fx>= clen 2)
      (%bigram-observe! st
                        (s32vector-ref ring (fx- clen 2))
                        (s32vector-ref ring (fx- clen 1))
                        tok))
    (when (and eng (fx>= clen 2))
      (let ((ord (fxmin 4 clen)))
        (engram-insert! eng ring (fx- clen ord) ord tok 920)))
    (%push-ctx-ring! st tok)
    (when (and h-f32 (fx> H 0))
      (let ((cur  (latent-propagator-state-cur-sketch st))
            (prev (latent-propagator-state-prev-sketch st)))
        (latent-sketch-hidden-slice-into! h-f32 0 H cur d)
        (when (latent-propagator-state-has-prev-sketch? st)
          (rls-projector-update! (latent-propagator-state-rls st) prev cur)
          (%upsert-token-prototype! st tok prev))
        (do ((j 0 (fx+ j 1))) ((fx>= j d))
          (f64vector-set! prev j (f64vector-ref cur j)))
        (set! (latent-propagator-state-has-prev-sketch? st) #t)))
    st))

;; Score active L2 session token prototypes against predicted latent vector `z`
;; (with exact coupled Murmur3-32 Gumbel noise matching GPU Pillar 1).
(def (%best-prototype-token (st : latent-propagator-state) (z : :f64vector)
                            (step : :fixnum) (temp : :flonum) (seed : :fixnum)
                            (forbid-tok -1) (min-cos 0.90)
                            (min-margin 0.08) (min-count 2))
  (let ((na   (latent-propagator-state-n-active st))
        (d    (latent-propagator-state-latent-dim st))
        (toks (latent-propagator-state-proto-toks st))
        (cnts (latent-propagator-state-proto-counts st))
        (vecs (latent-propagator-state-proto-vecs st)))
    (if (fx<= na 0)
      #f
      (let lp ((s 0) (bt -1) (bs -1.0e30) (bcos -1.0e30) (scos 0.0) (bcnt 0))
        (if (fx>= s na)
          (and (fx>= bt 0)
               (fx>= bcnt min-count)
               (fl>= bcos min-cos)
               (fl>= (fl- bcos scos) min-margin)
               bt)
          (let ((tk (s32vector-ref toks s)))
            (if (fx= tk forbid-tok)
              (lp (fx+ s 1) bt bs bcos scos bcnt)
              (let* ((base (fx* s d))
                     (dot  (let dlp ((j 0) (acc 0.0))
                             (if (fx>= j d) acc
                               (dlp (fx+ j 1) (fl+ acc (fl* (f64vector-ref z j)
                                                            (f64vector-ref vecs (fx+ base j))))))))
                     (g    (if (and (flfinite? temp) (fl> temp 0.0))
                             (murmur3-coupled-gumbel-f32 seed step tk temp)
                             0.0))
                     (sc   (fl+ dot g))
                     (cnt  (u32vector-ref cnts s)))
                (if (fl> sc bs)
                  (lp (fx+ s 1) tk sc dot (if (fx>= bt 0) (flmax scos bcos) scos) cnt)
                  (lp (fx+ s 1) bt bs bcos (flmax scos dot) bcnt))))))))))

;; Zero-allocation proposal writing up to `max-k` draft tokens directly into `out-s32[0..n)`.
;;   Tier 1:   Unboxed Suffix Automaton (verbatim/code-edit: up to `max-k`)
;;   Tier 2:   High-confidence Engram N-gram Prior (`>= 880`)
;;   Tier 2.5: L2 Flat Bigram Transition Prior (`count >= 2`)
;;   Tier 3:   Closed-Form Rank-1 RLS Latent Rollout + Coupled Murmur3-32 Gumbel
(def (latent-propagator-propose-into! (st : latent-propagator-state) (max-k : :fixnum)
                                      (out-s32 : :s32vector)
                                      (temp 0.0) (seed 0))
  (set! (latent-propagator-state-total-drafts st)
        (fx+ (latent-propagator-state-total-drafts st) 1))
  (let ((lim (fxmin max-k (s32vector-length out-s32))))
    (if (fx<= lim 0)
      0
      (let ((suf-n (suffix-drafter-propose-into! (latent-propagator-state-suffix st) lim out-s32 0 2)))
        (if (fx> suf-n 0)
          suf-n
          (let* ((d       (latent-propagator-state-latent-dim st))
                 (eng     (latent-propagator-state-engram st))
                 (rls     (latent-propagator-state-rls st))
                 (ring    (latent-propagator-state-ctx-ring st))
                 (clen    (latent-propagator-state-ctx-len st))
                 (rls-ok? (and (latent-propagator-state-has-prev-sketch? st)
                               (fx>= (rls-projector-state-updates rls) 16)))
                 (cap-k   (fxmin lim 4))
                 (tmp-ctx (latent-propagator-state-scratch-ctx st))
                 (out-t   (latent-propagator-state-scratch-out-t st))
                 (out-s   (latent-propagator-state-scratch-out-s st))
                 (z-cur   (latent-propagator-state-scratch-z-cur st))
                 (z-nxt   (latent-propagator-state-scratch-z-nxt st))
                 (temp-f  (exact->inexact temp)))
            (do ((i 0 (fx+ i 1))) ((fx>= i clen))
              (s32vector-set! tmp-ctx i (s32vector-ref ring i)))
            (when rls-ok?
              (let ((prev (latent-propagator-state-prev-sketch st)))
                (do ((j 0 (fx+ j 1))) ((fx>= j d))
                  (f64vector-set! z-cur j (f64vector-ref prev j)))))
            (let lp ((step 0))
              (if (fx>= step cap-k)
                step
                (let* ((cl    (fx+ clen step))
                       (e-hit (and eng (fx>= cl 3)
                                   (fx> (engram-query-into! eng tmp-ctx cl out-t out-s 1) 0)
                                   (fx>= (u16vector-ref out-s 0) 880)
                                   (u32vector-ref out-t 0)))
                       (b-hit (and (not e-hit) (fx>= cl 2)
                                   (let ((bh (%bigram-query st
                                                            (s32vector-ref tmp-ctx (fx- cl 2))
                                                            (s32vector-ref tmp-ctx (fx- cl 1))
                                                            2)))
                                     (when bh
                                       (set! (latent-propagator-state-bigram-hits st)
                                             (fx+ (latent-propagator-state-bigram-hits st) 1)))
                                     bh)))
                       (tok
                         (or e-hit
                             b-hit
                             (and rls-ok?
                                  (begin
                                    (rls-projector-predict! rls z-cur z-nxt)
                                    (%normalize-f64-inplace! z-nxt 0 d)
                                    (%best-prototype-token st z-nxt step temp-f seed -1 0.90 0.08 2))))))
                  (if (not tok)
                    step
                    (begin
                      (s32vector-set! out-s32 step tok)
                      (s32vector-set! tmp-ctx cl tok)
                      (when rls-ok?
                        (do ((j 0 (fx+ j 1))) ((fx>= j d))
                          (f64vector-set! z-cur j (f64vector-ref z-nxt j))))
                      (lp (fx+ step 1)))))))))))))

;; Zero-copy mid-layer prefix-closed spine selector over flat `hbuf` (`[W x live-stride]`).
;; Always returns a strictly `0-ULP` admissible survival set `u32vector[m]` (`1 <= m <= W`).
(def (latent-propagator-select-prefix-spine (st : latent-propagator-state)
                                            hbuf (live-stride : :fixnum)
                                            toks parents (W : :fixnum)
                                            (target-m : :fixnum) (has-rec? : :boolean))
  (unless (and (fx> W 0) (fx> target-m 0))
    (error "latent-propagator-select-prefix-spine: invalid tree dimensions" W target-m))
  (let ((m (fxmax 1 (fxmin W target-m))))
    (if (or has-rec? (not parents) (fx= m W) (not hbuf))
      (let ((v (make-u32vector m 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i m) v) (u32vector-set! v i i)))
      (begin
        (unless (and (fx> live-stride 0)
                     (s32vector? parents) (fx>= (s32vector-length parents) W)
                     (s32vector? toks) (fx>= (s32vector-length toks) W))
          (error "latent-propagator-select-prefix-spine: invalid slice buffers" live-stride W))
        (let* ((d      (latent-propagator-state-latent-dim st))
               (ht     (latent-propagator-state-tok->slot st))
               (vecs   (latent-propagator-state-proto-vecs st))
               (sk     (latent-propagator-state-pred-sketch st))
               (scores (if (fx<= W +latent-max-tree-nodes+)
                         (latent-propagator-state-scratch-scores st)
                         (make-f64vector W 0.0)))
               (chosen (if (fx<= W +latent-max-tree-nodes+)
                         (latent-propagator-state-scratch-chosen st)
                         (make-u8vector W 0))))
          (do ((i 0 (fx+ i 1))) ((fx>= i W))
            (f64vector-set! scores i 0.0)
            (u8vector-set! chosen i 0))
          ;; Direct zero-copy slice sketch for each candidate node `i > 0`
          (do ((i 1 (fx+ i 1))) ((fx>= i W))
            (let* ((par  (s32vector-ref parents i))
                   (slot (hash-get ht (s32vector-ref toks i))))
              (when (and (fx>= par 0) (fx< par W) slot)
                (latent-sketch-hidden-slice-into! hbuf (fx* par live-stride) live-stride sk d)
                (let ((base (fx* slot d)))
                  (f64vector-set! scores i
                    (let dlp ((j 0) (a 0.0))
                      (if (fx>= j d) a
                        (dlp (fx+ j 1) (fl+ a (fl* (f64vector-ref sk j)
                                                   (f64vector-ref vecs (fx+ base j))))))))))))
          ;; Greedily grow prefix-closed subtree of size `m` rooted at 0
          (u8vector-set! chosen 0 1)
          (do ((k 1 (fx+ k 1))) ((fx>= k m))
            (let ((best-i -1) (best-s -1.0e30))
              (do ((i 1 (fx+ i 1))) ((fx>= i W))
                (when (and (fx= (u8vector-ref chosen i) 0)
                           (let ((p (s32vector-ref parents i)))
                             (and (fx>= p 0) (fx= (u8vector-ref chosen p) 1))))
                  (let ((sc (f64vector-ref scores i)))
                    (when (fl> sc best-s) (set! best-s sc) (set! best-i i)))))
              (when (fx>= best-i 0) (u8vector-set! chosen best-i 1))))
          ;; Pack strictly increasing `u32vector` of chosen indices
          (let ((out (make-u32vector m 0)))
            (let lp ((i 0) (j 0))
              (when (and (fx< i W) (fx< j m))
                (if (fx= (u8vector-ref chosen i) 1)
                  (begin (u32vector-set! out j i) (lp (fx+ i 1) (fx+ j 1)))
                  (lp (fx+ i 1) j))))
            out))))))

;; Lazy persistent reusable overlap Actor (spawned at most ONCE per open session;
;; monotonic once-closed latch forbids post-close resurrection).
;; Caller MUST hold `(latent-propagator-state-ov-mu st)` via `with-completion-fifo-gate`.
;; Uses native `:std/sync/channel` FIFO queue + per-handle one-shot `:std/sync/completion`
;; so proposal exceptions or continuation escapes wake joiners cleanly instead of deadlocking,
;; pipelined launches never clobber arguments or alias results, and `close-overlap!` drains
;; all queued handles before EOF exit.
(def (%ensure-overlap-actor! (st : latent-propagator-state))
  (when (and (not (latent-propagator-state-ov-closed? st))
             (not (latent-propagator-state-ov-actor st)))
    (let ((ch (make-channel))
          (mu (latent-propagator-state-ov-mu st)))
      (set! (latent-propagator-state-ov-req-ch st) ch)
      (set! (latent-propagator-state-ov-spawns st)
            (fx+ (latent-propagator-state-ov-spawns st) 1))
      (set! (latent-propagator-state-ov-actor st)
            (host-thread-start!
              (host-thread-make
                (lambda ()
                  (let lp ()
                    (let ((req (channel-get ch)))
                      (unless (eof-object? req)
                        (let ((req-seq (vector-ref req 0))
                              (mk      (vector-ref req 1))
                              (tp      (vector-ref req 2))
                              (sd      (vector-ref req 3))
                              (comp    (vector-ref req 4))
                              (settled? #f))
                          (unwind-protect
                            (with-catch
                              (lambda (e)
                                (set! settled? #t)
                                (completion-try-error! comp e))
                              (lambda ()
                                (let* ((buf (latent-propagator-state-scratch-draft st))
                                       (n   (latent-propagator-propose-into! st (fxmin mk 32) buf tp sd))
                                       (xs  (let lp ((i (fx- n 1)) (acc '()))
                                              (if (fx< i 0) acc
                                                (lp (fx- i 1) (cons (s32vector-ref buf i) acc))))))
                                  (with-completion-fifo-gate mu
                                    (set! (latent-propagator-state-ov-result st) xs)
                                    (set! (latent-propagator-state-ov-done-seq st) req-seq))
                                  (set! settled? #t)
                                  (completion-try-post! comp xs))))
                            (unless settled?
                              (completion-try-error!
                                comp (Error "latent-overlap-proposal-aborted")))))
                        (lp)))))
                'latent-overlap-actor
                (make-detached-thread-group 'latent-overlap-actor)))))))

;; Dispatch async draft proposal on persistent Actor via lock-free `:std/sync/channel`
;; and per-handle one-shot `:std/sync/completion`.
;; Fails closed with sentinel handle (`seq = -1`, pre-posted `'()`) once closed so
;; closed sessions can never resurrect a background actor.
(def (latent-propagator-launch-overlap! (st : latent-propagator-state) (max-k : :fixnum)
                                        (temp 0.0) (seed 0))
  (let ((mu (latent-propagator-state-ov-mu st))
        (t0 (%now-ms)))
    (with-completion-fifo-gate mu
      (if (latent-propagator-state-ov-closed? st)
        (let ((comp (make-completion 'latent-overlap-closed)))
          (completion-try-post! comp '())
          (make-latent-overlap-handle -1 t0 comp))
        (begin
          (%ensure-overlap-actor! st)
          (let* ((seq  (fx+ (latent-propagator-state-ov-req-seq st) 1))
                 (comp (make-completion 'latent-overlap))
                 (ch   (latent-propagator-state-ov-req-ch st)))
            (set! (latent-propagator-state-ov-req-seq st) seq)
            (channel-put ch (vector seq max-k temp seed comp))
            (make-latent-overlap-handle seq t0 comp)))))))

;; Join persistent async draft proposal on its dedicated one-shot `:std/sync/completion`,
;; synchronizing `total-overlap-ms` under `ov-mu`.
(def (latent-propagator-join-overlap! (st : latent-propagator-state) (hdl : latent-overlap-handle))
  (let* ((seq (latent-overlap-handle-seq hdl)))
    (if (fx<= seq 0)
      '()
      (let* ((res (completion-wait! (latent-overlap-handle-comp hdl)))
             (dt  (max 0.0 (- (%now-ms) (latent-overlap-handle-t0-ms hdl)))))
        (with-completion-fifo-gate (latent-propagator-state-ov-mu st)
          (set! (latent-propagator-state-total-overlap-ms st)
                (+ (latent-propagator-state-total-overlap-ms st) dt)))
        res))))

;; Cleanly shut down the persistent overlap Actor: closes `:std/sync/channel` under
;; `ov-mu` so any already-queued requests drain in FIFO order before worker EOF exit,
;; while latching `ov-closed?` monotonically to prevent post-close resurrection.
(def (latent-propagator-close-overlap! (st : latent-propagator-state))
  (let ((act (with-completion-fifo-gate (latent-propagator-state-ov-mu st)
               (let ((a  (latent-propagator-state-ov-actor st))
                     (ch (latent-propagator-state-ov-req-ch st)))
                 (set! (latent-propagator-state-ov-closed? st) #t)
                 (set! (latent-propagator-state-ov-actor st) #f)
                 (set! (latent-propagator-state-ov-req-ch st) #f)
                 (when ch (channel-close ch))
                 a))))
    (when act
      (with-catch %latent-micro-propagator-record-fault!
        (lambda () (host-thread-join! act)))))
  st)

;; Epistemic Tier-2 AST/DFA-Narrowed Closed-Set L2 Ranker (`2 <= |C| <= 16`).
;; Scores strictly inside the DFA/AST legal candidate slice `legal-s32[0..n-legal)`
;; at `0 B` external DRAM weight traffic using Engram + L2 Bigram + Rank-1 Sherman-Morrison RLS.
;; Returns `(values best-tok best-score second-score)` (`best-tok = -1` if `n-legal <= 0`).
(def (latent-propagator-rank-closed-set (st : latent-propagator-state)
                                        (legal-s32 : :s32vector)
                                        (n-legal : :fixnum)
                                        (temp 0.0) (seed 0))
  (let ((n (fxmin n-legal (s32vector-length legal-s32))))
    (if (fx<= n 0)
      (values -1 -inf.0 -inf.0)
      (if (fx= n 1)
        (values (s32vector-ref legal-s32 0) 1.0 -inf.0)
        (let* ((d       (latent-propagator-state-latent-dim st))
               (eng     (latent-propagator-state-engram st))
               (rls     (latent-propagator-state-rls st))
               (ring    (latent-propagator-state-ctx-ring st))
               (clen    (latent-propagator-state-ctx-len st))
               (ht      (latent-propagator-state-tok->slot st))
               (vecs    (latent-propagator-state-proto-vecs st))
               (rls-ok? (and (latent-propagator-state-has-prev-sketch? st)
                             (fx>= (rls-projector-state-updates rls) 4)))
               (out-t   (latent-propagator-state-scratch-out-t st))
               (out-s   (latent-propagator-state-scratch-out-s st))
               (z-nxt   (latent-propagator-state-scratch-z-nxt st))
               (e-hit   (and eng (fx>= clen 3)
                             (fx> (engram-query-into! eng ring clen out-t out-s 1) 0)
                             (u32vector-ref out-t 0)))
               (b-hit   (and (fx>= clen 2)
                             (%bigram-query st
                                            (s32vector-ref ring (fx- clen 2))
                                            (s32vector-ref ring (fx- clen 1))
                                            1)))
               (temp-f  (exact->inexact temp)))
          (when rls-ok?
            (rls-projector-predict! rls (latent-propagator-state-prev-sketch st) z-nxt)
            (%normalize-f64-inplace! z-nxt 0 d))
          (let lp ((i 0) (bt (s32vector-ref legal-s32 0)) (bs -inf.0) (ss2 -inf.0))
            (if (fx>= i n)
              (values bt bs ss2)
              (let* ((tk   (s32vector-ref legal-s32 i))
                     (slot (hash-get ht tk))
                     (cos  (if (and rls-ok? slot)
                             (let ((base (fx* slot d)))
                               (let dp ((j 0) (a 0.0))
                                 (if (fx>= j d) a
                                   (dp (fx+ j 1)
                                       (fl+ a (fl* (f64vector-ref vecs (fx+ base j))
                                                   (f64vector-ref z-nxt j)))))))
                             0.0))
                     (eb   (if (and e-hit (fx= tk e-hit)) 1.25 0.0))
                     (bb   (if (and b-hit (fx= tk b-hit)) 0.75 0.0))
                     (gumb (if (and (flfinite? temp-f) (fl> temp-f 1.0e-6))
                             (let ((u (exact->inexact (fxand (fx+ (fx* tk 26544357) seed) 65535))))
                               (gumbel-sample-max 1 temp-f (fl/ (fl+ u 0.5) 65536.0)))
                             0.0))
                     (sc   (fl+ cos (fl+ eb (fl+ bb gumb)))))
                (cond
                  ((fl> sc bs)  (lp (fx+ i 1) tk sc bs))
                  ((fl> sc ss2) (lp (fx+ i 1) bt bs sc))
                  (else         (lp (fx+ i 1) bt bs ss2)))))))))))

(.def (LatentMicroPropagatorBase. self [AlgorithmEngineBase.])
  feature-name:        'latent-micro-propagator
  implementation-name: 'embedding-free-rls-bigram-propagator-with-persistent-actor-overlap
  zero-ulp-exact?:     #t
  create:              make-latent-propagator-core
  reset!:              latent-propagator-reset!
  observe!:            latent-propagator-observe-verified!
  propose-into!:       latent-propagator-propose-into!
  rank-closed-set:     latent-propagator-rank-closed-set
  select-spine:        latent-propagator-select-prefix-spine
  launch-overlap!:     latent-propagator-launch-overlap!
  join-overlap!:       latent-propagator-join-overlap!
  close-overlap!:      latent-propagator-close-overlap!
  memory-bytes:        latent-propagator-memory-bytes)

(def %latent-micro-propagator-sealed?
  (begin
    (force-object LatentMicroPropagatorBase.)
    #t))

(def (latent-micro-propagator-sealed?) => :boolean
  %latent-micro-propagator-sealed?)
