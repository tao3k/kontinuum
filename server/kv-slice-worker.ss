;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0013 Stage 3A (Quint Spec #23 & Lean 4 Thms 75--77):
;;;   Bounded-Slice True-SMP Background HBM<->DRAM Copy Worker, Copy-Rate EWMA,
;;;   and Victim-Aware Slice Budget Configuration.
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :std/sync/atom
        :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types)

(export *kv-pf-chan*
        *kv-pf-hint-ch*
        *kv-pf-started*
        *kv-pf-commits*
        *kv-pf-zero-stall-hits*
        *kv-pf-partial-waits*
        *kv-pf-hint-count*
        *kv-pf-cost-defers-victim*
        *kv-pf-cost-defers-heavy*
        *kv-pf-cost-bypasses-fast*
        *kv-sliced-restore-slices*
        *kv-sliced-offload-slices*
        *kv-sliced-offload-commits*
        *kv-sliced-aborts*
        *kv-pf-bg-copy-ms*
        kv-tiering-enabled?
        kv-dram-pool-enabled?
        kv-dram-cow-dedup-enabled?
        kv-async-prefetch-enabled?
        kv-prefetch-gate-mode
        kv-slice-slabs-config
        active-has-victim?
        current-copy-ms-per-blk
        record-copy-rate-obs!
        start-kv-prefetch-worker!
        reset-kv-slice-worker-stats!)

(def *kv-pf-chan*               #f)
(def *kv-pf-hint-ch*            (make-channel 64))
(def *kv-pf-started*            (make-atomic-fxbox 0))
(def *kv-pf-commits*            (make-atomic-fxbox 0))
(def *kv-pf-zero-stall-hits*    (make-atomic-fxbox 0))
(def *kv-pf-partial-waits*      (make-atomic-fxbox 0))
(def *kv-pf-hint-count*         (make-atomic-fxbox 0))
(def *kv-pf-cost-defers-victim* (make-atomic-fxbox 0))
(def *kv-pf-cost-defers-heavy*  (make-atomic-fxbox 0))
(def *kv-pf-cost-bypasses-fast* (make-atomic-fxbox 0))
(def *kv-sliced-restore-slices* (make-atomic-fxbox 0))
(def *kv-sliced-offload-slices* (make-atomic-fxbox 0))
(def *kv-sliced-offload-commits* (make-atomic-fxbox 0))
(def *kv-sliced-aborts*         (make-atomic-fxbox 0))
(def *kv-pf-bg-copy-ms*         (atom 0.0))
(def *kv-copy-rate-state*       (atom (cons 0.03 0))) ;; (ewma-ms-per-slab . sample-count)

(def (kv-tiering-enabled?)
  => :boolean
  (let ((v (getenv "KONTINUUM_KV_OFFLOAD" #f)))
    (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off"))))))

(def (kv-dram-pool-enabled?)
  => :boolean
  (let ((v (getenv "KONTINUUM_KV_DRAM_POOL" #f)))
    (and (kv-tiering-enabled?)
         (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off")))))))

(def (kv-dram-cow-dedup-enabled?)
  => :boolean
  (let ((v (getenv "KONTINUUM_KV_DRAM_COW_DEDUP" #f)))
    (and (kv-dram-pool-enabled?)
         (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off")))))))

(def (kv-async-prefetch-enabled?)
  => :boolean
  (let ((v (getenv "KONTINUUM_KV_ASYNC_PREFETCH" #f)))
    (and (kv-tiering-enabled?)
         (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off")))))))

(def (kv-prefetch-gate-mode)
  => :string
  (let ((v (getenv "KONTINUUM_KV_PREFETCH_GATE" #f)))
    (cond
     ((and v (or (string=? v "always") (string=? v "blind"))) "always")
     ((and v (or (string=? v "hint") (string=? v "hint-only"))) "hint")
     (else "cost"))))

;; Maximum slabs copied per interleaved wave while an SSE/SLA streaming victim is active.
;; Set `KONTINUUM_KV_SLICE_SLABS=0` to disable slicing (monolithic transfer ablation).
(def (kv-slice-slabs-config)
  => :fixnum
  (fxmax 0 (env-int "KONTINUUM_KV_SLICE_SLABS" 192)))

(def (active-has-victim? (active : :list) (now : :integer))
  => :boolean
  (let vlp ((xs active :- :list))
    => :boolean
    (cond
     ((null? xs) #f)
     ((using (a (car xs) :- gen-req)
        (or a.stream?
            (and a.deadline-ms (< (- a.deadline-ms now) 2000))))
      #t)
     (else (vlp (cdr xs))))))

(def (current-copy-ms-per-blk)
  => :flonum
  (:- (car (atom-deref *kv-copy-rate-state*)) :flonum))

;; Phase O1 (Lean Thm 64 & Quint #19): bounded 70/30 EWMA copy-rate estimator in [0.004, 2.0] ms/slab.
(def (record-copy-rate-obs! (nblks : :fixnum) (dt-ms : :flonum))
  => :void
  (when (and (fx> nblks 0) (fl> dt-ms 0.05) (fl< dt-ms 10000.0))
    (let* ((raw (fl/ dt-ms (fixnum->flonum nblks)))
           (clamped (flmax 0.004 (flmin 2.0 raw))))
      (atom-swap! *kv-copy-rate-state*
        (lambda (st)
          (let ((cur (:- (car st) :flonum))
                (n   (:- (cdr st) :fixnum)))
            (cons (if (fx= n 0)
                    clamped
                    (flmax 0.004 (flmin 2.0 (fl+ (fl* 0.70 cur) (fl* 0.30 clamped)))))
                  (fx+ n 1)))))))
  (void))

;; Dedicated SMP background worker executing bounded `'restore-slice` (DRAM->HBM) and
;; `'offload-slice` (HBM->DRAM) transfers over disjoint slabs (Quint Specs #18 & #23).
(def (start-kv-prefetch-worker!)
  => :void
  (unless *kv-pf-chan*
    (let ((ch (make-channel 256)))
      (set! *kv-pf-chan* ch)
      (spawn
        (lambda ()
          (let loop ()
            (let ((msg (channel-get ch)))
              (when (vector? msg)
                (let ((tag (vector-ref msg 0)))
                  (cond
                   ((eq? tag 'restore-slice)
                    (let* ((ps (:- (vector-ref msg 1) pinned-session))
                           (dst-seq (vector-ref msg 2))
                           (off (vector-ref msg 3))
                           (start-blk (:- (vector-ref msg 4) :fixnum))
                           (cnt (:- (vector-ref msg 5) :fixnum))
                           (tot (:- (vector-ref msg 6) :fixnum))
                           (comp (:- (vector-ref msg 7) Completion))
                           (t0 (now-s))
                           (rc (c-kont-seq-copy-dram-slice dst-seq off start-blk cnt))
                           (dt (* (- (now-s) t0) 1000.0))
                           (end-blk (fxmin tot (fx+ start-blk cnt)))
                           (next-st (if (fx= rc 1)
                                      (if (fx>= end-blk tot) 2 4)
                                      3)))
                      (atom-swap! *kv-pf-bg-copy-ms*
                        (lambda ((cur :- :flonum)) (fl+ cur dt)))
                      (atomic-fxbox-fetch-add! *kv-sliced-restore-slices* 1 (memory-order relaxed))
                      (using (p ps :- pinned-session)
                        (set! p.pf-cursor end-blk)
                        (atomic-fxbox-set! p.pf-state next-st (memory-order release))
                        (completion-post! comp next-st))))
                   ((eq? tag 'offload-slice)
                    (let* ((ps (:- (vector-ref msg 1) pinned-session))
                           (off (vector-ref msg 2))
                           (src-seq (vector-ref msg 3))
                           (start-blk (:- (vector-ref msg 4) :fixnum))
                           (cnt (:- (vector-ref msg 5) :fixnum))
                           (tot (:- (vector-ref msg 6) :fixnum))
                           (comp (:- (vector-ref msg 7) Completion))
                           (t0 (now-s))
                           (rc (c-kont-seq-offload-copy-slice off src-seq start-blk cnt))
                           (dt (* (- (now-s) t0) 1000.0))
                           (end-blk (fxmin tot (fx+ start-blk cnt)))
                           (next-st (if (fx>= rc 0)
                                      (if (fx>= end-blk tot) 2 4)
                                      3)))
                      (atom-swap! *kv-pf-bg-copy-ms*
                        (lambda ((cur :- :flonum)) (fl+ cur dt)))
                      (atomic-fxbox-fetch-add! *kv-sliced-offload-slices* 1 (memory-order relaxed))
                      (using (p ps :- pinned-session)
                        (set! p.off-cursor end-blk)
                        (atomic-fxbox-set! p.off-state next-st (memory-order release))
                        (completion-post! comp next-st)))))))
              (loop)))))))
  (void))

(def (reset-kv-slice-worker-stats!)
  => :void
  (atomic-fxbox-set! *kv-pf-started* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-commits* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-zero-stall-hits* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-partial-waits* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-hint-count* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-cost-defers-victim* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-cost-defers-heavy* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pf-cost-bypasses-fast* 0 (memory-order release))
  (atomic-fxbox-set! *kv-sliced-restore-slices* 0 (memory-order release))
  (atomic-fxbox-set! *kv-sliced-offload-slices* 0 (memory-order release))
  (atomic-fxbox-set! *kv-sliced-offload-commits* 0 (memory-order release))
  (atomic-fxbox-set! *kv-sliced-aborts* 0 (memory-order release))
  (atom-reset! *kv-pf-bg-copy-ms* 0.0)
  (atom-reset! *kv-copy-rate-state* (cons 0.03 0))
  (let drain ()
    (when (channel-try-get *kv-pf-hint-ch*)
      (drain)))
  (void))
