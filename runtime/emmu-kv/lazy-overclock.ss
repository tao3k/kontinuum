;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0162: Pure-Scheme C4-Linearized 6-State Lazy Expert Residency &
;;; Overclock Headroom State-Machine (`runtime/emmu-kv/lazy-overclock.ss`).
;;;
;;; Replaces ALL 15 standalone `c-kont-lazy-*` C FFI bindings in `csrc/ffi-engine.ss`
;;; with a thread-safe, exact 64-bit packed-word Gerbil-Scheme state-machine.
;;; ZERO C FFI imports!

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate))

(export lazy-overclock-ctx
        lazy-overclock-ctx?
        lazy-overclock-create
        lazy-overclock-destroy!
        lazy-overclock-closed?
        lazy-overclock-with-lock
        lazy-overclock-gpu-fence-epoch
        lazy-overclock-ctx-n-layers
        lazy-overclock-ctx-n-experts
        lazy-overclock-ctx-expert-bytes
        lazy-overclock-ctx-entries
        lazy-overclock-ctx-oc-lane-bytes
        lazy-overclock-ctx-slot-hits
        lazy-overclock-ctx-hot-pool-slabs
        lazy-overclock-ctx-backing
        lazy-overclock-ctx-backing-set!
        lazy-overclock-ctx-advised-dontneed-bytes
        lazy-overclock-ctx-advised-dontneed-bytes-set!
        lazy-overclock-ctx-reclaimable-mmap-bytes
        lazy-overclock-ctx-reclaimable-mmap-bytes-set!
        lazy-overclock-ctx-gpu-fence-epoch
        lazy-overclock-ctx-gpu-fence-epoch-set!
        lazy-overclock-ctx-gpu-zero-copy-moe-bytes
        lazy-overclock-ctx-gpu-zero-copy-moe-bytes-set!
        lazy-overclock-ctx-gpu-copied-moe-bytes
        lazy-overclock-ctx-gpu-copied-moe-bytes-set!
        lazy-overclock-ctx-gpu-wave-retires
        lazy-overclock-ctx-gpu-wave-retires-set!
        lazy-overclock-ctx-hot-pool-slots
        lazy-overclock-ctx-hot-pool-slots-set!
        lazy-overclock-ctx-hot-pool-bytes
        lazy-overclock-ctx-hot-pool-bytes-set!
        lazy-overclock-ctx-hot-pool-promotions
        lazy-overclock-ctx-hot-pool-promotions-set!
        lazy-overclock-ctx-hot-pool-evictions
        lazy-overclock-ctx-hot-pool-evictions-set!
        lazy-overclock-ctx-hot-pool-auto-evicts
        lazy-overclock-ctx-hot-pool-auto-evicts-set!
        lazy-overclock-ctx-hot-pool-dispatch-hits
        lazy-overclock-ctx-hot-pool-dispatch-hits-set!
        lazy-pack-word
        lazy-unpack-state
        lazy-unpack-pins
        lazy-unpack-c4-rank
        lazy-unpack-epoch
        lazy-advance-epoch!
        lazy-set-c4-rank!
        lazy-alloc-overclock!
        lazy-shed-overclock!
        lazy-load-expert!
        lazy-pin-expert!
        lazy-unpin-expert!
        lazy-begin-drain-c4-packed!
        lazy-complete-drain-qsbr!
        lazy-slot-word
        lazy-overclock-stat-field
        lazy-set-cooldown-epochs!
        lazy-get-cooldown-epochs)

(def +lazy-cold-mmap+     0)
(def +lazy-prefetching+   1)
(def +lazy-hot-resident+  2)
(def +lazy-pinned-active+ 3)
(def +lazy-draining+      4)
(def +lazy-exported-warm+ 5)

(def +lazy-max-pins+      8191)
(def +lazy-epoch-mask+    #xFFFFFFFFFF)
(def +oc-max-lanes+       16)
(def +oc-default-lanes+   4)

(def (lazy-pack-word state pins c4-rank epoch)
  (bitwise-ior
    (bitwise-and state #x7)
    (arithmetic-shift (bitwise-and pins #x1FFF) 3)
    (arithmetic-shift (bitwise-and c4-rank #xFF) 16)
    (arithmetic-shift (bitwise-and epoch +lazy-epoch-mask+) 24)))

(def (lazy-unpack-state w)   (bitwise-and w #x7))
(def (lazy-unpack-pins w)    (bitwise-and (arithmetic-shift w -3) #x1FFF))
(def (lazy-unpack-c4-rank w) (bitwise-and (arithmetic-shift w -16) #xFF))
(def (lazy-unpack-epoch w)   (bitwise-and (arithmetic-shift w -24) +lazy-epoch-mask+))

(defstruct lazy-overclock-ctx
  (mtx
   (n-layers              : :fixnum)
   (n-experts             : :fixnum)
   expert-bytes
   usable-bytes
   floor-bytes
   headroom-cap-bytes
   cooldown-epochs
   (entries               : :u64vector)
   hot-expert-bytes
   (active-oc-lanes       : :fixnum)
   (oc-lane-bytes         : :u64vector)
   (hot-slots             : :fixnum)
   (pinned-slots          : :fixnum)
   (draining-slots        : :fixnum)
   (exported-warm-slots   : :fixnum)
   epoch-clock
   lazy-loads
   warm-rehydrates
   dynamic-unloads
   exports-to-warm
   hysteresis-skips
   qsbr-deferred
   oc-shed-events
   oc-shed-bytes
   advised-dontneed-bytes
   reclaimable-mmap-bytes
   gpu-fence-epoch
   gpu-zero-copy-moe-bytes
   gpu-copied-moe-bytes
   gpu-wave-retires
   (hot-pool-slots        : :fixnum)
   hot-pool-bytes
   hot-pool-promotions
   hot-pool-evictions
   (hot-pool-auto-evicts   : :fixnum)
   hot-pool-dispatch-hits
   (slot-hits             : :u64vector)
   (hot-pool-slabs        : :vector)
   backing
   closed-b
   pinned-evict-skips)
  final: #t)

(def (lazy-overclock-closed? ctx) => :boolean
  (if (not (lazy-overclock-ctx? ctx))
    #t
    (fx= (atomic-fxbox-ref (lazy-overclock-ctx-closed-b (:- ctx lazy-overclock-ctx))
                           (memory-order acquire))
         1)))

(def (lazy-overclock-with-lock (ctx : lazy-overclock-ctx) thunk)
  (with-ctx-lock ctx thunk))

(def (with-ctx-lock (ctx : lazy-overclock-ctx) thunk)
  (let ((m (lazy-overclock-ctx-mtx ctx)))
    (with-completion-fifo-gate m
      (thunk))))

(def (lazy-overclock-gpu-fence-epoch ctx) => :fixnum
  (if (not (lazy-overclock-ctx? ctx))
    -1
    (let ((ep (with-ctx-lock (:- ctx lazy-overclock-ctx)
                (lambda ()
                  (lazy-overclock-ctx-gpu-fence-epoch (:- ctx lazy-overclock-ctx))))))
      (if (and (fixnum? ep) (fx>= (:- ep :fixnum) 0))
        (:- ep :fixnum)
        0))))

(def (%total-oc-bytes (ctx : lazy-overclock-ctx))
  (let ((n (min (lazy-overclock-ctx-active-oc-lanes ctx) +oc-max-lanes+))
        (lanes (lazy-overclock-ctx-oc-lane-bytes ctx)))
    (let lp ((i 0 :- :fixnum) (sum 0))
      (if (fx>= i n)
        sum
        (lp (fx+ i 1) (+ sum (u64vector-ref lanes i)))))))

(def (%used-headroom (ctx : lazy-overclock-ctx))
  (+ (lazy-overclock-ctx-hot-expert-bytes ctx) (%total-oc-bytes ctx)))

;; Count pinned hot-pool slabs so overclock lane-0 shedding never drops
;; below pinned GPU-active slab bytes and never yanks an in-flight pinned slab.
(def (%pinned-hot-pool-slots-locked (ctx : lazy-overclock-ctx)) => :fixnum
  (let* ((tot   (fx* (lazy-overclock-ctx-n-layers ctx) (lazy-overclock-ctx-n-experts ctx)))
         (ents  (lazy-overclock-ctx-entries ctx))
         (slabs (lazy-overclock-ctx-hot-pool-slabs ctx)))
    (let lp ((i 0 :- :fixnum) (cnt 0 :- :fixnum))
      (if (fx>= i tot)
        cnt
        (let ((next-cnt
               (if (vector-ref slabs i)
                 (let ((w (u64vector-ref ents i)))
                   (if (or (fx= (lazy-unpack-state w) +lazy-pinned-active+)
                           (fx> (lazy-unpack-pins w) 0))
                     (fx+ cnt 1)
                     cnt))
                 cnt)))
          (lp (fx+ i 1) next-cnt))))))

;; Synchronize Tier-1 hot-pool slabs with `oc-lane-bytes[0]`
;; whenever lane 0 is shed so `hot-pool-bytes <= oc-lane-bytes[0]` holds strictly,
;; while strictly preserving GPU-pinned (`pins > 0` / `+lazy-pinned-active+`) slabs.
(def (%evict-excess-hot-pool-locked! (ctx : lazy-overclock-ctx))
  (let* ((eb    (lazy-overclock-ctx-expert-bytes ctx))
         (oc0   (u64vector-ref (lazy-overclock-ctx-oc-lane-bytes ctx) 0))
         (tot   (fx* (lazy-overclock-ctx-n-layers ctx) (lazy-overclock-ctx-n-experts ctx)))
         (cap   (if (> eb 0) (min tot (quotient oc0 eb)) 0))
         (ents  (lazy-overclock-ctx-entries ctx))
         (hits  (lazy-overclock-ctx-slot-hits ctx))
         (slabs (lazy-overclock-ctx-hot-pool-slabs ctx)))
    (let lp-ev ()
      (when (fx> (lazy-overclock-ctx-hot-pool-slots ctx) cap)
        (let ((vic -1) (best-r -1) (worst-h #xFFFFFFFFFFFFFFFF) (saw-pinned? #f))
          (let lp ((i 0 :- :fixnum))
            (when (fx< i tot)
              (when (vector-ref slabs i)
                (let* ((w    (u64vector-ref ents i))
                       (st   (lazy-unpack-state w))
                       (pins (lazy-unpack-pins w)))
                  (if (or (fx= st +lazy-pinned-active+) (fx> pins 0))
                    (set! saw-pinned? #t)
                    (let ((r (lazy-unpack-c4-rank w))
                          (h (u64vector-ref hits i)))
                      (when (or (fx< vic 0)
                                (fx> r best-r)
                                (and (fx= r best-r) (< h worst-h)))
                        (set! vic i) (set! best-r r) (set! worst-h h))))))
              (lp (fx+ i 1))))
          (if (fx>= vic 0)
            (begin
              (vector-set! slabs vic #f)
              (set! (lazy-overclock-ctx-hot-pool-slots ctx)
                (fxmax 0 (fx- (lazy-overclock-ctx-hot-pool-slots ctx) 1)))
              (set! (lazy-overclock-ctx-hot-pool-bytes ctx)
                (max 0 (- (lazy-overclock-ctx-hot-pool-bytes ctx) eb)))
              (set! (lazy-overclock-ctx-hot-pool-evictions ctx)
                (+ (lazy-overclock-ctx-hot-pool-evictions ctx) 1))
              (set! (lazy-overclock-ctx-hot-pool-auto-evicts ctx)
                (fx+ (lazy-overclock-ctx-hot-pool-auto-evicts ctx) 1))
              (lp-ev))
            (when saw-pinned?
              (set! (lazy-overclock-ctx-pinned-evict-skips ctx)
                (+ (lazy-overclock-ctx-pinned-evict-skips ctx) 1)))))))))

(def (%shed-overclock-locked! (ctx : lazy-overclock-ctx) target-bytes)
  (if (<= target-bytes 0)
    0
    (let* ((n (min (lazy-overclock-ctx-active-oc-lanes ctx) +oc-max-lanes+))
           (lanes (lazy-overclock-ctx-oc-lane-bytes ctx))
           (eb    (lazy-overclock-ctx-expert-bytes ctx))
           (min-lane0 (* (%pinned-hot-pool-slots-locked ctx) eb))
           (freed
            (let lp ((lane (fx- n 1) :- :fixnum) (acc 0))
              (if (or (fx< lane 0) (>= acc target-bytes))
                acc
                (let* ((cur   (u64vector-ref lanes lane))
                       (floor (if (fx= lane 0) min-lane0 0))
                       (avail (if (> cur floor) (- cur floor) 0))
                       (need  (- target-bytes acc)))
                  (when (and (fx= lane 0) (> min-lane0 0) (> need avail))
                    (set! (lazy-overclock-ctx-pinned-evict-skips ctx)
                      (+ (lazy-overclock-ctx-pinned-evict-skips ctx) 1)))
                  (if (= avail 0)
                    (lp (fx- lane 1) acc)
                    (let ((take (if (< avail need) avail need)))
                      (u64vector-set! lanes lane (- cur take))
                      (lp (fx- lane 1) (+ acc take)))))))))
      (when (> freed 0)
        (%evict-excess-hot-pool-locked! ctx)
        (set! (lazy-overclock-ctx-oc-shed-events ctx)
          (+ (lazy-overclock-ctx-oc-shed-events ctx) 1))
        (set! (lazy-overclock-ctx-oc-shed-bytes ctx)
          (+ (lazy-overclock-ctx-oc-shed-bytes ctx) freed)))
      freed)))

(def (lazy-overclock-create (n-layers : :fixnum) (n-experts : :fixnum)
                                 expert-bytes usable-bytes floor-bytes cooldown-epochs)
  (if (or (fx<= n-layers 0) (fx<= n-experts 0) (<= expert-bytes 0)
          (< usable-bytes 0) (< floor-bytes 0) (< cooldown-epochs 1)
          (> floor-bytes usable-bytes))
    #f
    (let ((total (* n-layers n-experts)))
      (if (or (<= total 0) (> total 1048576))
        #f
        (let* ((init-word (lazy-pack-word +lazy-cold-mmap+ 0 255 0))
               (entries   (make-u64vector total init-word))
               (lanes     (make-u64vector +oc-max-lanes+ 0)))
          (make-lazy-overclock-ctx
            (make-completion-fifo-gate 'lazy-overclock)
            n-layers n-experts expert-bytes usable-bytes floor-bytes
            (- usable-bytes floor-bytes) cooldown-epochs
            entries 0 +oc-default-lanes+ lanes
            0 0 0 0 1 0 0 0 0 0 0 0 0
            0 0 0 0 0 0 0 0 0 0 0 0
            (make-u64vector total 0)
            (make-vector total #f)
            #f
            (make-atomic-fxbox 0)
            0))))))

;; Exact-once atomic destroy fence; freezes all subsequent mutations fail-closed.
(def (lazy-overclock-destroy! ctx)
  (when (lazy-overclock-ctx? ctx)
    (let ((c (:- ctx lazy-overclock-ctx)))
      (when (fx= (atomic-fxbox-swap! (lazy-overclock-ctx-closed-b c) 1 (memory-order acquire-release)) 0)
        (with-ctx-lock c
          (lambda ()
            (let* ((tot   (fx* (lazy-overclock-ctx-n-layers c) (lazy-overclock-ctx-n-experts c)))
                   (slabs (lazy-overclock-ctx-hot-pool-slabs c)))
              (let lp ((i 0 :- :fixnum))
                (when (fx< i tot)
                  (vector-set! slabs i #f)
                  (lp (fx+ i 1))))
              (set! (lazy-overclock-ctx-hot-pool-slots c) 0)
              (set! (lazy-overclock-ctx-hot-pool-bytes c) 0)
              (set! (lazy-overclock-ctx-backing c) #f)))))))
  (void))

(def (lazy-advance-epoch! ctx)
  (if (or (not (lazy-overclock-ctx? ctx)) (lazy-overclock-closed? ctx))
    0
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          0
          (let* ((prev (lazy-overclock-ctx-epoch-clock ctx))
                 (next (+ prev 1)))
            (set! (lazy-overclock-ctx-epoch-clock ctx) next)
            (bitwise-and (+ (bitwise-and prev +lazy-epoch-mask+) 1) +lazy-epoch-mask+)))))))

(def (lazy-set-c4-rank! ctx (layer : :fixnum) (expert : :fixnum) (c4-rank : :fixnum)) => :fixnum
  (if (or (not (lazy-overclock-ctx? ctx))
          (lazy-overclock-closed? ctx)
          (fx< layer 0) (fx>= layer (lazy-overclock-ctx-n-layers ctx))
          (fx< expert 0) (fx>= expert (lazy-overclock-ctx-n-experts ctx))
          (fx< c4-rank 0) (fx> c4-rank 255))
    -1
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          -1
          (let* ((idx (fx+ (fx* layer (lazy-overclock-ctx-n-experts ctx)) expert))
                 (entries (lazy-overclock-ctx-entries ctx))
                 (w (u64vector-ref entries idx)))
            (u64vector-set! entries idx
              (lazy-pack-word (lazy-unpack-state w) (lazy-unpack-pins w)
                              c4-rank (lazy-unpack-epoch w)))
            0))))))

(def (lazy-alloc-overclock! ctx (lane : :fixnum) delta-bytes) => :fixnum
  (if (or (not (lazy-overclock-ctx? ctx))
          (lazy-overclock-closed? ctx)
          (fx< lane 0) (fx>= lane +oc-max-lanes+)
          (< delta-bytes 0))
    0
    (if (= delta-bytes 0)
      1
      (with-ctx-lock ctx
        (lambda ()
          (if (lazy-overclock-closed? ctx)
            0
            (let ((used (%used-headroom ctx))
                  (cap  (lazy-overclock-ctx-headroom-cap-bytes ctx)))
              (if (or (> delta-bytes cap) (> used (- cap delta-bytes)))
                0
                (let ((req (fx+ lane 1))
                      (lanes (lazy-overclock-ctx-oc-lane-bytes ctx)))
                  (when (fx> req (lazy-overclock-ctx-active-oc-lanes ctx))
                    (set! (lazy-overclock-ctx-active-oc-lanes ctx) req))
                  (u64vector-set! lanes lane (+ (u64vector-ref lanes lane) delta-bytes))
                  1)))))))))

(def (lazy-shed-overclock! ctx target-bytes)
  (if (or (not (lazy-overclock-ctx? ctx)) (lazy-overclock-closed? ctx) (<= target-bytes 0))
    0
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          0
          (%shed-overclock-locked! ctx target-bytes))))))

(def (lazy-load-expert! ctx (layer : :fixnum) (expert : :fixnum)) => :fixnum
  (if (or (not (lazy-overclock-ctx? ctx))
          (lazy-overclock-closed? ctx)
          (fx< layer 0) (fx>= layer (lazy-overclock-ctx-n-layers ctx))
          (fx< expert 0) (fx>= expert (lazy-overclock-ctx-n-experts ctx)))
    0
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          0
          (let* ((idx     (fx+ (fx* layer (lazy-overclock-ctx-n-experts ctx)) expert))
                 (entries (lazy-overclock-ctx-entries ctx))
                 (w       (u64vector-ref entries idx))
                 (st      (lazy-unpack-state w))
                 (rank    (lazy-unpack-c4-rank w)))
            (cond
              ((or (fx= st +lazy-hot-resident+) (fx= st +lazy-pinned-active+)) 1)
              ((and (not (fx= st +lazy-cold-mmap+)) (not (fx= st +lazy-exported-warm+))) 0)
              (else
               (let ((eb  (lazy-overclock-ctx-expert-bytes ctx))
                     (cap (lazy-overclock-ctx-headroom-cap-bytes ctx)))
                 (if (> eb cap)
                   0
                   (begin
                     (let ((used (%used-headroom ctx)))
                       (when (> used (- cap eb))
                         (%shed-overclock-locked! ctx (- used (- cap eb)))))
                     (if (> (%used-headroom ctx) (- cap eb))
                       0
                       (let ((ep (bitwise-and (lazy-overclock-ctx-epoch-clock ctx) +lazy-epoch-mask+)))
                         (if (fx= st +lazy-cold-mmap+)
                           (set! (lazy-overclock-ctx-lazy-loads ctx)
                             (+ (lazy-overclock-ctx-lazy-loads ctx) 1))
                           (begin
                             (set! (lazy-overclock-ctx-exported-warm-slots ctx)
                               (fxmax 0 (fx- (lazy-overclock-ctx-exported-warm-slots ctx) 1)))
                             (set! (lazy-overclock-ctx-warm-rehydrates ctx)
                               (+ (lazy-overclock-ctx-warm-rehydrates ctx) 1))))
                         (u64vector-set! entries idx
                           (lazy-pack-word +lazy-hot-resident+ 0 rank ep))
                         (set! (lazy-overclock-ctx-hot-expert-bytes ctx)
                           (+ (lazy-overclock-ctx-hot-expert-bytes ctx) eb))
                         (set! (lazy-overclock-ctx-hot-slots ctx)
                           (fx+ (lazy-overclock-ctx-hot-slots ctx) 1))
                         (let ((recl (lazy-overclock-ctx-reclaimable-mmap-bytes ctx)))
                           (when (> recl 0)
                             (set! (lazy-overclock-ctx-reclaimable-mmap-bytes ctx)
                               (max 0 (- recl eb)))))
                         1)))))))))))))

(def (lazy-pin-expert! ctx (layer : :fixnum) (expert : :fixnum)) => :fixnum
  (if (or (not (lazy-overclock-ctx? ctx))
          (lazy-overclock-closed? ctx)
          (fx< layer 0) (fx>= layer (lazy-overclock-ctx-n-layers ctx))
          (fx< expert 0) (fx>= expert (lazy-overclock-ctx-n-experts ctx)))
    0
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          0
          (let* ((idx     (fx+ (fx* layer (lazy-overclock-ctx-n-experts ctx)) expert))
                 (entries (lazy-overclock-ctx-entries ctx))
                 (w       (u64vector-ref entries idx))
                 (st      (lazy-unpack-state w))
                 (pins    (lazy-unpack-pins w)))
            (if (or (and (not (fx= st +lazy-hot-resident+))
                         (not (fx= st +lazy-pinned-active+)))
                    (fx>= pins +lazy-max-pins+))
              0
              (begin
                (u64vector-set! entries idx
                  (lazy-pack-word +lazy-pinned-active+ (fx+ pins 1)
                                  (lazy-unpack-c4-rank w) (lazy-unpack-epoch w)))
                (when (fx= pins 0)
                  (set! (lazy-overclock-ctx-pinned-slots ctx)
                    (fx+ (lazy-overclock-ctx-pinned-slots ctx) 1)))
                1))))))))

(def (lazy-unpin-expert! ctx (layer : :fixnum) (expert : :fixnum)) => :fixnum
  (if (or (not (lazy-overclock-ctx? ctx))
          (lazy-overclock-closed? ctx)
          (fx< layer 0) (fx>= layer (lazy-overclock-ctx-n-layers ctx))
          (fx< expert 0) (fx>= expert (lazy-overclock-ctx-n-experts ctx)))
    0
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          0
          (let* ((idx     (fx+ (fx* layer (lazy-overclock-ctx-n-experts ctx)) expert))
                 (entries (lazy-overclock-ctx-entries ctx))
                 (w       (u64vector-ref entries idx))
                 (st      (lazy-unpack-state w))
                 (pins    (lazy-unpack-pins w)))
            (if (or (not (fx= st +lazy-pinned-active+)) (fx= pins 0))
              0
              (let* ((npins (fx- pins 1))
                     (nst   (if (fx= npins 0) +lazy-hot-resident+ +lazy-pinned-active+)))
                (u64vector-set! entries idx
                  (lazy-pack-word nst npins (lazy-unpack-c4-rank w) (lazy-unpack-epoch w)))
                (when (fx= npins 0)
                  (set! (lazy-overclock-ctx-pinned-slots ctx)
                    (fxmax 0 (fx- (lazy-overclock-ctx-pinned-slots ctx) 1))))
                1))))))))

(def (lazy-begin-drain-c4-packed! ctx (emergency-crit : :fixnum))
  (if (or (not (lazy-overclock-ctx? ctx)) (lazy-overclock-closed? ctx))
    -1
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          -1
          (let* ((n-exp   (lazy-overclock-ctx-n-experts ctx))
                 (total   (fx* (lazy-overclock-ctx-n-layers ctx) n-exp))
                 (entries (lazy-overclock-ctx-entries ctx))
                 (cur-ep  (bitwise-and (lazy-overclock-ctx-epoch-clock ctx) +lazy-epoch-mask+))
                 (cd-ep   (lazy-overclock-ctx-cooldown-epochs ctx)))
            (let lp ((i 0 :- :fixnum) (victim -1 :- :fixnum) (best-rank 0 :- :fixnum) (best-ep #xFFFFFFFFFFFFFFFF))
              (if (fx>= i total)
                (if (fx< victim 0)
                  -1
                  (begin
                    (u64vector-set! entries victim
                      (lazy-pack-word +lazy-draining+ 0 best-rank cur-ep))
                    (set! (lazy-overclock-ctx-draining-slots ctx)
                      (fx+ (lazy-overclock-ctx-draining-slots ctx) 1))
                    (let ((l (fxquotient victim n-exp))
                          (e (fxmodulo victim n-exp)))
                      (bitwise-ior (arithmetic-shift l 32) e))))
                (let* ((w    (u64vector-ref entries i))
                       (st   (lazy-unpack-state w))
                       (pins (lazy-unpack-pins w))
                       (rank (lazy-unpack-c4-rank w))
                       (ep   (lazy-unpack-epoch w)))
                  (cond
                    ((or (not (fx= st +lazy-hot-resident+))
                         (not (fx= pins 0))
                         (fx= rank 0))
                     (lp (fx+ i 1) victim best-rank best-ep))
                    ((and (fx= emergency-crit 0)
                          (or (< cur-ep ep) (< (- cur-ep ep) cd-ep)))
                     (set! (lazy-overclock-ctx-hysteresis-skips ctx)
                       (+ (lazy-overclock-ctx-hysteresis-skips ctx) 1))
                     (lp (fx+ i 1) victim best-rank best-ep))
                    ((or (fx< victim 0)
                         (fx> rank best-rank)
                         (and (fx= rank best-rank) (< ep best-ep)))
                     (lp (fx+ i 1) i rank ep))
                    (else
                     (lp (fx+ i 1) victim best-rank best-ep))))))))))))

(def (lazy-complete-drain-qsbr! ctx (layer : :fixnum) (expert : :fixnum)
                                     cpu-safe-epoch gpu-fence-epoch min-parked-epoch
                                     (export-to-warm : :fixnum)) => :fixnum
  (if (or (not (lazy-overclock-ctx? ctx))
          (lazy-overclock-closed? ctx)
          (fx< layer 0) (fx>= layer (lazy-overclock-ctx-n-layers ctx))
          (fx< expert 0) (fx>= expert (lazy-overclock-ctx-n-experts ctx)))
    0
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          0
          (let* ((idx     (fx+ (fx* layer (lazy-overclock-ctx-n-experts ctx)) expert))
                 (entries (lazy-overclock-ctx-entries ctx))
                 (w       (u64vector-ref entries idx))
                 (st      (lazy-unpack-state w))
                 (pins    (lazy-unpack-pins w)))
            (if (or (not (fx= st +lazy-draining+)) (not (fx= pins 0)))
              0
              (let ((retire-ep (lazy-unpack-epoch w)))
                (if (not (and (> cpu-safe-epoch retire-ep)
                              (> gpu-fence-epoch retire-ep)
                              (> min-parked-epoch retire-ep)))
                  (begin
                    (set! (lazy-overclock-ctx-qsbr-deferred ctx)
                      (+ (lazy-overclock-ctx-qsbr-deferred ctx) 1))
                    0)
                  (let ((dst-st (if (not (fx= export-to-warm 0)) +lazy-exported-warm+ +lazy-cold-mmap+))
                        (eb     (lazy-overclock-ctx-expert-bytes ctx))
                        (slabs  (lazy-overclock-ctx-hot-pool-slabs ctx)))
                    (u64vector-set! entries idx
                      (lazy-pack-word dst-st 0 (lazy-unpack-c4-rank w) retire-ep))
                    (set! (lazy-overclock-ctx-draining-slots ctx)
                      (fxmax 0 (fx- (lazy-overclock-ctx-draining-slots ctx) 1)))
                    (set! (lazy-overclock-ctx-hot-slots ctx)
                      (fxmax 0 (fx- (lazy-overclock-ctx-hot-slots ctx) 1)))
                    (set! (lazy-overclock-ctx-hot-expert-bytes ctx)
                      (max 0 (- (lazy-overclock-ctx-hot-expert-bytes ctx) eb)))
                    ;; Release any Tier-1 hot-pool slab on BOTH cold unload and warm export!
                    (when (vector-ref slabs idx)
                      (vector-set! slabs idx #f)
                      (set! (lazy-overclock-ctx-hot-pool-slots ctx)
                        (fxmax 0 (fx- (lazy-overclock-ctx-hot-pool-slots ctx) 1)))
                      (set! (lazy-overclock-ctx-hot-pool-bytes ctx)
                        (max 0 (- (lazy-overclock-ctx-hot-pool-bytes ctx) eb)))
                      (set! (lazy-overclock-ctx-hot-pool-evictions ctx)
                        (+ (lazy-overclock-ctx-hot-pool-evictions ctx) 1)))
                    (if (not (fx= export-to-warm 0))
                      (begin
                        (set! (lazy-overclock-ctx-exported-warm-slots ctx)
                          (fx+ (lazy-overclock-ctx-exported-warm-slots ctx) 1))
                        (set! (lazy-overclock-ctx-exports-to-warm ctx)
                          (+ (lazy-overclock-ctx-exports-to-warm ctx) 1)))
                      (begin
                        (set! (lazy-overclock-ctx-dynamic-unloads ctx)
                          (+ (lazy-overclock-ctx-dynamic-unloads ctx) 1))
                        (set! (lazy-overclock-ctx-advised-dontneed-bytes ctx)
                          (+ (lazy-overclock-ctx-advised-dontneed-bytes ctx) eb))
                        (set! (lazy-overclock-ctx-reclaimable-mmap-bytes ctx)
                          (+ (lazy-overclock-ctx-reclaimable-mmap-bytes ctx) eb))))
                    1))))))))))

(def (lazy-slot-word ctx (layer : :fixnum) (expert : :fixnum))
  (if (or (not (lazy-overclock-ctx? ctx))
          (fx< layer 0) (fx>= layer (lazy-overclock-ctx-n-layers ctx))
          (fx< expert 0) (fx>= expert (lazy-overclock-ctx-n-experts ctx)))
    0
    (with-ctx-lock ctx
      (lambda ()
        (u64vector-ref (lazy-overclock-ctx-entries ctx)
                       (fx+ (fx* layer (lazy-overclock-ctx-n-experts ctx)) expert))))))

(def (lazy-overclock-stat-field ctx (field-id : :fixnum))
  (if (not (lazy-overclock-ctx? ctx))
    0
    (with-ctx-lock ctx
      (lambda ()
        (let ((lanes (lazy-overclock-ctx-oc-lane-bytes ctx)))
          (if (and (fx>= field-id 100) (fx< field-id (fx+ 100 +oc-max-lanes+)))
            (u64vector-ref lanes (fx- field-id 100))
            (let* ((oc-sum (%total-oc-bytes ctx))
                   (hot-b  (lazy-overclock-ctx-hot-expert-bytes ctx))
                   (cap    (lazy-overclock-ctx-headroom-cap-bytes ctx))
                   (used   (+ hot-b oc-sum))
                   (free-b (if (<= used cap) (- cap used) 0)))
              (case field-id
                ((0)  (lazy-overclock-ctx-usable-bytes ctx))
                ((1)  (lazy-overclock-ctx-floor-bytes ctx))
                ((2)  cap)
                ((3)  hot-b)
                ((4)  oc-sum)
                ((5)  (u64vector-ref lanes 0))
                ((6)  (u64vector-ref lanes 1))
                ((7)  (u64vector-ref lanes 2))
                ((8)  (u64vector-ref lanes 3))
                ((9)  free-b)
                ((10) (lazy-overclock-ctx-hot-slots ctx))
                ((11) (lazy-overclock-ctx-pinned-slots ctx))
                ((12) (lazy-overclock-ctx-draining-slots ctx))
                ((13) (lazy-overclock-ctx-exported-warm-slots ctx))
                ((14) (lazy-overclock-ctx-epoch-clock ctx))
                ((15) (lazy-overclock-ctx-lazy-loads ctx))
                ((16) (lazy-overclock-ctx-warm-rehydrates ctx))
                ((17) (lazy-overclock-ctx-dynamic-unloads ctx))
                ((18) (lazy-overclock-ctx-exports-to-warm ctx))
                ((19) (lazy-overclock-ctx-hysteresis-skips ctx))
                ((20) (lazy-overclock-ctx-qsbr-deferred ctx))
                ((21) (lazy-overclock-ctx-oc-shed-events ctx))
                ((22) (lazy-overclock-ctx-oc-shed-bytes ctx))
                ((23) (lazy-overclock-ctx-advised-dontneed-bytes ctx))
                ((24) (lazy-overclock-ctx-reclaimable-mmap-bytes ctx))
                ((25) (lazy-overclock-ctx-gpu-fence-epoch ctx))
                ((26) (lazy-overclock-ctx-gpu-zero-copy-moe-bytes ctx))
                ((27) (lazy-overclock-ctx-gpu-copied-moe-bytes ctx))
                ((28) (lazy-overclock-ctx-gpu-wave-retires ctx))
                ((29) (lazy-overclock-ctx-hot-pool-slots ctx))
                ((30) (lazy-overclock-ctx-hot-pool-bytes ctx))
                ((31) (lazy-overclock-ctx-hot-pool-promotions ctx))
                ((32) (lazy-overclock-ctx-hot-pool-evictions ctx))
                ((33) (let* ((eb (lazy-overclock-ctx-expert-bytes ctx))
                             (tot (fx* (lazy-overclock-ctx-n-layers ctx) (lazy-overclock-ctx-n-experts ctx)))
                             (c64 (if (> eb 0) (quotient (u64vector-ref lanes 0) eb) 0)))
                        (min c64 tot)))
                ((34) (lazy-overclock-ctx-hot-pool-dispatch-hits ctx))
                ((35) (min (lazy-overclock-ctx-active-oc-lanes ctx) +oc-max-lanes+))
                ((36) (lazy-overclock-ctx-pinned-evict-skips ctx))
                (else 0)))))))))

(def (lazy-set-cooldown-epochs! ctx new-cooldown)
  (if (or (not (lazy-overclock-ctx? ctx)) (lazy-overclock-closed? ctx))
    0
    (with-ctx-lock ctx
      (lambda ()
        (if (lazy-overclock-closed? ctx)
          0
          (let ((eff (if (> new-cooldown 0) new-cooldown 1)))
            (set! (lazy-overclock-ctx-cooldown-epochs ctx) eff)
            eff))))))

(def (lazy-get-cooldown-epochs ctx)
  (if (not (lazy-overclock-ctx? ctx))
    0
    (with-ctx-lock ctx
      (lambda () (lazy-overclock-ctx-cooldown-epochs ctx)))))
