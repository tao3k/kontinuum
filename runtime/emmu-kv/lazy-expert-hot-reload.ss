;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generation-Fenced, Borrow-Safe, Digest-Verified MoE Expert Hot-Reload
;;; (`runtime/emmu-kv/lazy-expert-hot-reload.ss`, `REQ-DELC-27`, `RT-73`).
;;;
;;; Guarantees:
;;;   1. Fail-closed on closed `lazy-overclock-ctx`, out-of-bounds `(layer, expert)`,
;;;      invalid length / size mismatch against indexed extent, or FNV-64 digest
;;;      mismatch BEFORE acquiring or mutating any live slot.
;;;   2. Strictly FORBIDS swapping any currently GPU-pinned (`+lazy-pinned-active+`
;;;      or `pins > 0`) or `+lazy-draining+` expert slab (zero torn reads / UAF).
;;;   3. Preserves exact `oc-lane-bytes[0]` hot-pool byte budget and headroom cap
;;;      when hot-reloading into an unpopulated hot-pool slot.
;;;   4. Atomically copies caller bytes into an owned fresh `u8vector` (zero caller
;;;      buffer aliasing), advances a monotonic per-slot reload generation, and
;;;      records the authoritative FNV-64 digest for 0-ULP pool verification.
;;; Strictly ZERO direct C/FFI imports, ZERO unguarded mutex locks, `RUNTIME_IMPORTS_SERVER=0`.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector-range)
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock)

(export lazy-model-hot-reload-expert-slab!
        lazy-model-expert-reload-gen
        lazy-model-expert-override-digest
        lazy-model-clear-override-digest!)

;; Weak-keyed side metadata table `ctx -> (cons gen-u64vec digest-vec)` keeping
;; `lazy-overclock-ctx` struct ABI 100% invariant.
(def %hr-meta-mu  (make-completion-fifo-gate 'lazy-expert-hot-reload-meta))
(def %hr-meta-tbl (make-table weak-keys: #t test: eq?))

(def (%hr-meta-get-or-create! (ctx : lazy-overclock-ctx))
  (with-completion-fifo-gate %hr-meta-mu
    (let ((cur (table-ref %hr-meta-tbl ctx #f)))
      (or cur
          (let* ((tot  (fxmax 1 (fx* (lazy-overclock-ctx-n-layers ctx)
                                     (lazy-overclock-ctx-n-experts ctx))))
                 (pair (cons (make-u64vector tot 0) (make-vector tot #f))))
            (table-set! %hr-meta-tbl ctx pair)
            pair)))))

(def (%hr-meta-get (ctx : lazy-overclock-ctx))
  (with-completion-fifo-gate %hr-meta-mu
    (table-ref %hr-meta-tbl ctx #f)))

(def (lazy-model-expert-reload-gen ctx (layer : :fixnum) (expert : :fixnum)) => :integer
  (if (not (lazy-overclock-ctx? ctx))
    0
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx)))
      (if (or (fx< layer 0) (fx>= layer nl) (fx< expert 0) (fx>= expert ne))
        0
        (let ((meta (%hr-meta-get ctx)))
          (if meta
            (lazy-overclock-with-lock ctx
              (lambda () (u64vector-ref (car meta) (fx+ (fx* layer ne) expert))))
            0))))))

(def (lazy-model-expert-override-digest ctx (layer : :fixnum) (expert : :fixnum))
  (if (not (lazy-overclock-ctx? ctx))
    #f
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx)))
      (if (or (fx< layer 0) (fx>= layer nl) (fx< expert 0) (fx>= expert ne))
        #f
        (let ((meta (%hr-meta-get ctx)))
          (and meta
               (lazy-overclock-with-lock ctx
                 (lambda () (vector-ref (cdr meta) (fx+ (fx* layer ne) expert))))))))))

(def (lazy-model-clear-override-digest! ctx (layer : :fixnum) (expert : :fixnum)) => :void
  (when (lazy-overclock-ctx? ctx)
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx)))
      (when (and (fx>= layer 0) (fx< layer nl) (fx>= expert 0) (fx< expert ne))
        (let ((meta (%hr-meta-get ctx)))
          (when meta
            (lazy-overclock-with-lock ctx
              (lambda ()
                (vector-set! (cdr meta) (fx+ (fx* layer ne) expert) #f))))))))
  (void))

;; Atomically hot-reload an updated expert weight slab into `(layer, expert)`.
;; When the hot-pool is full and `evict-c4-weak?` is `#t`, consults the C4
;; linearization precedence queue (`rank 255 -> 1`, strictly skipping `rank == 0`
;; floor experts and `pins > 0` / `+lazy-pinned-active+` active experts) to evict
;; the weakest unpinned leaf slab before installing the reloaded expert.
(def (%evict-one-c4-weak-hot-slab-locked! (ctx : lazy-overclock-ctx) (skip-idx : :fixnum)) => :boolean
  (let* ((nl    (lazy-overclock-ctx-n-layers ctx))
         (ne    (lazy-overclock-ctx-n-experts ctx))
         (tot   (fx* nl ne))
         (eb    (lazy-overclock-ctx-expert-bytes ctx))
         (ents  (lazy-overclock-ctx-entries ctx))
         (hits  (lazy-overclock-ctx-slot-hits ctx))
         (slabs (lazy-overclock-ctx-hot-pool-slabs ctx)))
    (let ((vic -1) (best-r 0) (worst-h #xFFFFFFFFFFFFFFFF))
      (let lp ((i 0 :- :fixnum))
        (when (fx< i tot)
          (when (and (not (fx= i skip-idx)) (vector-ref slabs i))
            (let* ((w    (u64vector-ref ents i))
                   (st   (lazy-unpack-state w))
                   (pins (lazy-unpack-pins w))
                   (r    (lazy-unpack-c4-rank w)))
              (when (and (fx> r 0) (not (fx= st 3)) (fx= pins 0))
                (let ((h (u64vector-ref hits i)))
                  (when (or (fx< vic 0)
                            (fx> r best-r)
                            (and (fx= r best-r) (< h worst-h)))
                    (set! vic i) (set! best-r r) (set! worst-h h))))))
          (lp (fx+ i 1))))
      (if (fx< vic 0)
        #f
        (begin
          (vector-set! slabs vic #f)
          (lazy-overclock-ctx-hot-pool-slots-set! ctx
            (fxmax 0 (fx- (lazy-overclock-ctx-hot-pool-slots ctx) 1)))
          (lazy-overclock-ctx-hot-pool-bytes-set! ctx
            (max 0 (- (lazy-overclock-ctx-hot-pool-bytes ctx) eb)))
          (lazy-overclock-ctx-hot-pool-evictions-set! ctx
            (+ (lazy-overclock-ctx-hot-pool-evictions ctx) 1))
          #t)))))

(def (lazy-model-hot-reload-expert-slab! ctx
                                         (layer : :fixnum)
                                         (expert : :fixnum)
                                         (new-u8 : :u8vector)
                                         (new-len : :integer)
                                         (expected-digest : :integer)
                                         (evict-c4-weak? : :boolean := #t))
  (cond
    ((or (not (lazy-overclock-ctx? ctx)) (lazy-overclock-closed? ctx))
     (values 'closed 0))
    ((or (fx< layer 0) (fx>= layer (lazy-overclock-ctx-n-layers ctx))
         (fx< expert 0) (fx>= expert (lazy-overclock-ctx-n-experts ctx))
         (<= new-len 0) (> new-len (u8vector-length new-u8)))
     (values 'bad-args 0))
    (else
     (let* ((bk         (lazy-overclock-ctx-backing ctx))
            (expect-len (if bk (.call bk .slab-bytes layer expert) 0)))
       (if (and (> expect-len 0) (not (= new-len expect-len)))
         (values 'size-mismatch 0)
         (let ((actual-dg (fnv64-u8vector-range new-u8 0 new-len)))
           (if (not (= actual-dg expected-digest))
             (values 'digest-mismatch 0)
             ;; Pre-allocate owned immutable copy before taking ctx lock to prevent caller aliasing
             (let* ((owned (make-u8vector new-len 0))
                    (meta  (%hr-meta-get-or-create! ctx))
                    (w0    (lazy-slot-word ctx layer expert))
                    (st0   (lazy-unpack-state w0))
                    (pins0 (lazy-unpack-pins w0)))
               (subu8vector-move! new-u8 0 new-len owned 0)
               (cond
                 ((or (fx= st0 3) (fx> pins0 0))
                  (values 'pinned-active (lazy-model-expert-reload-gen ctx layer expert)))
                 ((fx= st0 4)
                  (values 'draining (lazy-model-expert-reload-gen ctx layer expert)))
                 ((and (or (fx= st0 0) (fx= st0 5))
                       (not (fx= (lazy-load-expert! ctx layer expert) 1)))
                  (values 'over-budget (lazy-model-expert-reload-gen ctx layer expert)))
                 (else
                  (lazy-overclock-with-lock ctx
                    (lambda ()
                      (if (lazy-overclock-closed? ctx)
                        (values 'closed 0)
                        (let* ((ne      (lazy-overclock-ctx-n-experts ctx))
                               (idx     (fx+ (fx* layer ne) expert))
                               (entries (lazy-overclock-ctx-entries ctx))
                               (w       (u64vector-ref entries idx))
                               (st      (lazy-unpack-state w))
                               (pins    (lazy-unpack-pins w))
                               (slabs   (lazy-overclock-ctx-hot-pool-slabs ctx))
                               (had-hp? (u8vector? (vector-ref slabs idx)))
                               (eb      (lazy-overclock-ctx-expert-bytes ctx))
                               (oc0     (u64vector-ref (lazy-overclock-ctx-oc-lane-bytes ctx) 0))
                               (hpb     (lazy-overclock-ctx-hot-pool-bytes ctx)))
                          (cond
                            ((or (fx= st 3) (fx> pins 0))
                             (values 'pinned-active (u64vector-ref (car meta) idx)))
                            ((fx= st 4)
                             (values 'draining (u64vector-ref (car meta) idx)))
                            ((not (fx= st 2))
                             (values 'over-budget (u64vector-ref (car meta) idx)))
                            ((and (not had-hp?)
                                  (> (+ hpb eb) oc0)
                                  (not (and evict-c4-weak?
                                            (>= oc0 eb)
                                            (%evict-one-c4-weak-hot-slab-locked! ctx idx)
                                            (<= (+ (lazy-overclock-ctx-hot-pool-bytes ctx) eb) oc0))))
                             (values 'over-budget (u64vector-ref (car meta) idx)))
                            (else
                             (let ((hpb2 (lazy-overclock-ctx-hot-pool-bytes ctx)))
                               (vector-set! slabs idx owned)
                               (unless had-hp?
                                 (lazy-overclock-ctx-hot-pool-slots-set! ctx
                                   (fx+ (lazy-overclock-ctx-hot-pool-slots ctx) 1))
                                 (lazy-overclock-ctx-hot-pool-bytes-set! ctx (+ hpb2 eb))
                                 (lazy-overclock-ctx-hot-pool-promotions-set! ctx
                                   (+ (lazy-overclock-ctx-hot-pool-promotions ctx) 1)))
                               (let ((ng (+ (u64vector-ref (car meta) idx) 1)))
                                 (u64vector-set! (car meta) idx ng)
                                 (vector-set! (cdr meta) idx actual-dg)
                                 (values 'reloaded ng)))))))))))))))))))
