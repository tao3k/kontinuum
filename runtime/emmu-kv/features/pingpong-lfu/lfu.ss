;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Scheme-Foundation Bounded LFU-Zipf L1 Cache +
;;; Gerbil Actor Double-Buffered Metal `bytesNoCopy` Ping-Pong Ring
;;; (`runtime feature module`, runtime feature contract).
;;;   Architecture: `csrc/core/idwr_expert_ring_lfu.c` (402L) has been physically
;;;   deleted! 100% of LFU frequency/LRU-tick eviction, cap enforcement, regime
;;;   prewarming, and Ping-Pong producer/consumer Actor orchestration run natively
;;;   on the Scheme foundation (zero AOT prerequisite), invoking C strictly as a
;;;   stateless atomic `MTLBuffer(bytesNoCopy)` / `F_NOCACHE` sidecar (`idwr_os_sidecar.c`).

(export
  (import: "types.ss")
  make-pingpong-lfu-iface
 scheme-pingpong-lfu-bench! pingpong-lfu-fault-count reset-pingpong-lfu-fault-count!)

(def *pingpong-lfu-fault-count* (make-atomic-fxbox 0))
(def (pingpong-lfu-fault-count) => :fixnum (atomic-fxbox-ref *pingpong-lfu-fault-count* (memory-order acquire)))
(def (reset-pingpong-lfu-fault-count!) => :void (atomic-fxbox-set! *pingpong-lfu-fault-count* 0 (memory-order release)) (void))
(def (%pingpong-lfu-record-fault! _e) (atomic-fxbox-fetch-add! *pingpong-lfu-fault-count* 1 (memory-order relaxed)) (void))

(import :std/sync/atomic :std/interface
        "types.ss"
        :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-gc-collect!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-yield!))

(def +pingpong-slot-bytes+ (* 32 1024 1024))

(def (%sp-now-ms) (* (host-clock-now-s) 1000.0))

(def (%sp-sim-compute-us! sim-us)
  (when (> sim-us 0)
    (let ((target (+ (%sp-now-ms) (/ (exact->inexact sim-us) 1000.0))))
      (let lp ()
        (when (< (%sp-now-ms) target)
          (host-thread-yield!)
          (lp))))))

(def (scheme-pingpong-lfu-bench! exp-pg regime-sym eids
                                 n-layers: (nl 8)
                                 l1-cap-mb: (l1-cap 256)
                                 sim-compute-us: (sim-us 3000)
                                 prewarm-regime?: (prewarm? #t))
  (let* ((ne           (u32vector-length eids))
         (l1-cap-bytes (* l1-cap 1024 1024))
         (u4           (make-u64vector 4 0))
         (pair         (idwr-os-nocopy-pair-open +pingpong-slot-bytes+ l1-cap-bytes u4)))
    (unless pair (error "kont_idwr_os_nocopy_pair_open failed" l1-cap))
    (let* ((gpu0         (u64vector-ref u4 0))
           (gpu1         (u64vector-ref u4 1))
           (l1-used      0)
           (l1-tick      0)
           (l1-evicts    0)
           (l1-next-off  0)
           (l1-free-list '()) ; list of (slab-off . nbytes)
           (l1-tab       (make-hash-table)) ; key: (+ (* ly 1024) eid) -> #(bytes freq tick slab-off)
           (o2           (make-u64vector 2 0))
           (l1-evict-one!
             (lambda ()
               (let ((best-k #f) (best-f 0) (best-t 0))
                 (hash-for-each
                   (lambda (k ent)
                     (let ((f (vector-ref ent 1))
                           (t (vector-ref ent 2)))
                       (when (or (not best-k)
                                 (< f best-f)
                                 (and (= f best-f) (< t best-t)))
                         (set! best-k k) (set! best-f f) (set! best-t t))))
                   l1-tab)
                 (if best-k
                   (let* ((ent (hash-ref l1-tab best-k))
                          (nb  (vector-ref ent 0))
                          (so  (vector-ref ent 3)))
                     (set! l1-used (- l1-used nb))
                     (set! l1-free-list (cons (cons so nb) l1-free-list))
                     (hash-remove! l1-tab best-k)
                     (set! l1-evicts (+ l1-evicts 1))
                     #t)
                   #f))))
           (l1-alloc-off!
             (lambda (nbytes)
               (let lp ((xs l1-free-list) (prev #f))
                 (cond
                  ((null? xs)
                   (if (<= (+ l1-next-off nbytes) l1-cap-bytes)
                     (let ((so l1-next-off))
                       (set! l1-next-off (+ l1-next-off nbytes))
                       so)
                     #f))
                  ((>= (cdar xs) nbytes)
                   (let ((so (caar xs)))
                     (if prev (set-cdr! prev (cdr xs)) (set! l1-free-list (cdr xs)))
                     so))
                  (else (lp (cdr xs) xs))))))
           (l1-insert!
             (lambda (ly eid slot-idx off nbytes)
               (let ((k (+ (* ly 1024) eid)))
                 (cond
                  ((or (<= nbytes 0) (> nbytes l1-cap-bytes)) #f)
                  ((hash-key? l1-tab k)
                   (let ((ent (hash-ref l1-tab k)))
                     (set! l1-tick (+ l1-tick 1))
                     (vector-set! ent 1 (+ (vector-ref ent 1) 1))
                     (vector-set! ent 2 l1-tick)
                     #t))
                  (else
                   (let evlp ()
                     (when (> (+ l1-used nbytes) l1-cap-bytes)
                       (when (l1-evict-one!) (evlp))))
                   (let ((so (let alp ()
                               (or (l1-alloc-off! nbytes)
                                   (and (l1-evict-one!) (alp))))))
                     (if (not so)
                       #f
                       (when (= 1 (idwr-os-nocopy-xfer! exp-pg pair 1 slot-idx off so nbytes o2))
                         (set! l1-tick (+ l1-tick 1))
                         (hash-put! l1-tab k (vector nbytes 1 l1-tick so))
                         (set! l1-used (+ l1-used nbytes))
                         #t))))))))
           (fill-layer!
             (lambda (slot-idx ly use-l1? promote-l1?)
               (let lp ((j 0) (off 0) (hits 0) (misses 0))
                 (if (>= j ne)
                   (values off hits misses)
                   (let* ((eid (u32vector-ref eids j))
                          (k   (+ (* ly 1024) eid))
                          (ent (and use-l1? (hash-get l1-tab k))))
                     (if ent
                       (let ((nb (vector-ref ent 0)))
                         (unless (= 1 (idwr-os-nocopy-xfer! exp-pg pair 2 slot-idx off (vector-ref ent 3) nb o2))
                           (error "os_nocopy_xfer hit failed" ly eid))
                         (set! l1-tick (+ l1-tick 1))
                         (vector-set! ent 1 (+ (vector-ref ent 1) 1))
                         (vector-set! ent 2 l1-tick)
                         (lp (+ j 1) (+ off nb) (+ hits 1) misses))
                       (begin
                         (unless (= 1 (idwr-os-nocopy-xfer! exp-pg pair 0 ly eid slot-idx off o2))
                           (error "os_nocopy_xfer load failed" ly eid))
                         (let ((got (u64vector-ref o2 0)))
                           (when promote-l1? (l1-insert! ly eid slot-idx off got))
                           (lp (+ j 1) (+ off got) hits (+ misses 1))))))))))
           (warmed-cnt 0)
           (prewarm-mb 0))
      (try
        ;; 0. Optional IDWR Regime Prewarm into Scheme LFU-Zipf L1 Cache.
        (when prewarm?
          (let plp ((ly 0))
            (when (< ly nl)
              (let-values (((_off h m) (fill-layer! 0 ly #t #t)))
                (set! warmed-cnt (+ warmed-cnt h m)))
              (plp (+ ly 1))))
          (set! prewarm-mb (quotient l1-used (* 1024 1024))))
        ;; 1. Stage 1: Cold Sequential Baseline (F_NOCACHE + compute, no L1).
        (let* ((t1a (%sp-now-ms))
               (_   (let lp ((ly 0))
                      (when (< ly nl)
                        (fill-layer! 0 ly #f #f)
                        (%sp-sim-compute-us! sim-us)
                        (lp (+ ly 1)))))
               (seq-ms (- (%sp-now-ms) t1a))
               ;; 2. Stage 2: Double-Buffered Ping-Pong Native `:std/actor` Overlap!
               (t2a (%sp-now-ms))
               (prod-ready (make-completion 'kont-pingpong-producer-ready))
               (prod-actor
                 (spawn-actor
                   (lambda ()
                     (actor-local-state)
                     (completion-try-post! prod-ready #t)
                     (let plp ()
                       (let ((msg (mailbox-take-deadline! #f)))
                         (cond
                          ((or (eq? msg mailbox-empty) (eq? msg 'stop))
                           'stopped)
                          ((pair? msg)
                           (let ((done-comp (car msg))
                                 (sidx      (cadr msg))
                                 (ly        (caddr msg)))
                             (with-catch
                               (lambda (ex)
                                 (completion-try-error! done-comp ex))
                               (lambda ()
                                 (let ((lo2 (make-u64vector 2 0)))
                                   (let jlp ((j 0) (off 0))
                                     (when (< j ne)
                                       (idwr-os-nocopy-xfer! exp-pg pair 0 ly (u32vector-ref eids j) sidx off lo2)
                                       (jlp (+ j 1) (+ off (u64vector-ref lo2 0))))))
                                 (completion-try-post! done-comp (cons 'done ly))))
                             (plp)))
                          (else (plp))))))
                   '()
                   'kont-pingpong-producer
                   (make-detached-thread-group 'kont-pingpong-producer)))
               (_ (try
                    (completion-wait! prod-ready)
                    (fill-layer! 0 0 #f #f)
                    (let olp ((ly 0))
                      (when (< ly nl)
                        (let* ((has-nxt (< (+ ly 1) nl))
                               (comp    (and has-nxt (make-completion 'kont-pingpong-layer))))
                          (when comp
                            (thread-send-fast! prod-actor (list comp (bitwise-and (+ ly 1) 1) (+ ly 1))))
                          (%sp-sim-compute-us! sim-us)
                          (when comp (completion-wait! comp)))
                        (olp (+ ly 1))))
                    (finally
                      (with-catch %pingpong-lfu-record-fault! (lambda () (thread-send-fast! prod-actor 'stop)))
                      (with-catch %pingpong-lfu-record-fault! (lambda () (host-thread-join! prod-actor 2.0))))))
               (overlap-ms (- (%sp-now-ms) t2a))
               ;; 3. Stage 3: Scheme Bounded LFU-Zipf L1 Warm Pass (`l1_used <= l1_cap`).
               (tot-hits 0)
               (tot-misses 0)
               (t3a (%sp-now-ms))
               (_   (let wlp ((ly 0))
                      (when (< ly nl)
                        (let-values (((_off h m) (fill-layer! (bitwise-and ly 1) ly #t #t)))
                          (set! tot-hits (+ tot-hits h))
                          (set! tot-misses (+ tot-misses m)))
                        (%sp-sim-compute-us! (quotient sim-us 4))
                        (wlp (+ ly 1)))))
               (lfu-ms      (- (%sp-now-ms) t3a))
               (tot-req     (max 1 (+ tot-hits tot-misses)))
               (hit-pct     (* 100.0 (/ (exact->inexact tot-hits) (exact->inexact tot-req))))
               (ovl-spd     (if (> overlap-ms 1e-6) (/ seq-ms overlap-ms) 1.0))
               (lfu-spd     (if (> lfu-ms 1e-6) (/ seq-ms lfu-ms) 1.0))
               (l1-used-mb  (quotient l1-used (* 1024 1024)))
               (phys-mb     (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
          `((regime             . ,regime-sym)
            (n-layers           . ,nl)
            (prewarmed-experts  . ,warmed-cnt)
            (prewarm-l1-used-mb . ,prewarm-mb)
            (seq-ms             . ,seq-ms)
            (overlap-ms         . ,overlap-ms)
            (lfu-warm-ms        . ,lfu-ms)
            (overlap-speedup    . ,ovl-spd)
            (lfu-speedup        . ,lfu-spd)
            (l1-hit-rate-pct    . ,hit-pct)
            (l1-hits            . ,tot-hits)
            (l1-misses          . ,tot-misses)
            (l1-used-mb         . ,l1-used-mb)
            (l1-cap-mb          . ,l1-cap)
            (l1-evictions       . ,l1-evicts)
            (mtl-gpu-addr-0     . ,gpu0)
            (mtl-gpu-addr-1     . ,gpu1)
            (phys-footprint-mb  . ,phys-mb)))
        (finally
          (hash-clear! l1-tab)
          (idwr-os-nocopy-pair-close! pair)
          (host-os-port-gc-collect!))))))

;; Canonical `:std/interface` adapter for `(emmu-kv +pingpong-lfu)`.
(defstruct pingpong-lfu-adapter () final: #t)

(defmethod {bench! pingpong-lfu-adapter}
  (lambda (_self exp-pg regime-sym eids n-layers l1-cap-mb sim-compute-us prewarm-regime?)
    (scheme-pingpong-lfu-bench! exp-pg regime-sym eids
                                n-layers: n-layers
                                l1-cap-mb: l1-cap-mb
                                sim-compute-us: sim-compute-us
                                prewarm-regime?: prewarm-regime?)))

(def (make-pingpong-lfu-iface)
  (PingpongLfuIface (make-pingpong-lfu-adapter)))
