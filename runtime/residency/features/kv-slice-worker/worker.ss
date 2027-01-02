;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0013 Stage 3A (Quint Spec #23 & Lean 4 Thms 75--77):
;;;   Bounded-Slice Actor-Fanout Background HBM<->DRAM Copy Worker, Copy-Rate EWMA,
;;;   and Victim-Aware Slice Budget Configuration.
;;; Strictly ZERO `Any` / `:t` types.

(import :std/interface
        :std/sync/atomic
        :std/sync/atom
        :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        :tao3k/kontinuum/std/lease/slice-residency-governor
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get)
        (only-in :tao3k/kontinuum/std/ops/clock now-s)
        "./types.ss"
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor)

(export kv-pf-channel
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
        *kv-sliced-pressure-denials*
        *kv-dram-shadow-redrops*
        *kv-dram-shadow-sheds*
        kv-slice-completion-post-fault-count
        reset-kv-slice-completion-post-fault-count!
        *kv-pf-bg-copy-ms*
        *kv-scan-needed*
        *kv-scan-gen*
        *kv-pending-hints*
        kv-mark-scan-needed!
        refresh-kv-tiering-env-cache!
        kv-tiering-enabled?
        kv-dram-pool-enabled?
        kv-dram-cow-dedup-enabled?
        kv-dram-shadow-retain-enabled?
        kv-async-prefetch-enabled?
        kv-prefetch-gate-mode
        kv-slice-slabs-config
        set-kv-slice-slabs-cap!
        active-has-victim?
        current-copy-ms-per-blk
        record-copy-rate-obs!
        start-kv-prefetch-worker!
        reset-kv-slice-worker-stats!
        make-kv-slice-worker-iface)

(def *kv-pf-chan-box*           (make-atomic-box #f))
(def (kv-pf-channel)
  (atomic-box-ref *kv-pf-chan-box* (memory-order acquire)))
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
(def *kv-sliced-pressure-denials* (make-atomic-fxbox 0))
(def *kv-dram-shadow-redrops*   (make-atomic-fxbox 0))
(def *kv-dram-shadow-sheds*     (make-atomic-fxbox 0))
(def *kv-slice-completion-post-faults* (make-atomic-fxbox 0))
(def (kv-slice-completion-post-fault-count) => :fixnum
  (atomic-fxbox-ref *kv-slice-completion-post-faults* (memory-order acquire)))
(def (reset-kv-slice-completion-post-fault-count!) => :void
  (atomic-fxbox-set! *kv-slice-completion-post-faults* 0 (memory-order release)) (void))
(def (%kv-slice-post-completion! (comp : Completion) (next-st : :fixnum)) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! *kv-slice-completion-post-faults* 1 (memory-order relaxed))
      (void))
    (lambda () (completion-post! comp next-st) (void))))
(def *kv-pf-bg-copy-ms*         (atom 0.0))
(def *kv-copy-rate-state*       (atom (cons 0.03 0))) ;; (ewma-ms-per-slab . sample-count)
(def *kv-scan-needed*           (make-atomic-fxbox 0))
(def *kv-scan-gen*              (make-atomic-fxbox 0))
(def *kv-pending-hints*         (make-atomic-fxbox 0))

(def (kv-mark-scan-needed!) => :void
  (atomic-fxbox-fetch-add! *kv-scan-gen* 1 (memory-order release))
  (atomic-fxbox-set! *kv-scan-needed* 1 (memory-order release))
  (void))

;; Process-startup cached `KONTINUUM_KV_*` flags: zero POSIX `getenv()` scans
;; on the GPU wave thread (`refresh-kv-tiering-env-cache!` re-reads if mutated).
(def (%env-enabled? (name : :string)) => :boolean
  (let ((v (host-env-get name #f)))
    (not (and v (or (string=? v "0") (string=? v "false") (string=? v "off"))))))

(def *kv-prefetch-gate-mode* (make-parameter "cost"))

(def (%read-kv-gate-mode) => :string
  (let ((v (*kv-prefetch-gate-mode*)))
    (cond
     ((and (string? v) (or (string=? v "always") (string=? v "blind"))) "always")
     ((and (string? v) (or (string=? v "hint") (string=? v "hint-only"))) "hint")
     (else "cost"))))

(def (%build-kv-cfg-snapshot) => :vector
  (let* ((off (%env-enabled? "KONTINUUM_KV_OFFLOAD"))
         (dp  (and off (%env-enabled? "KONTINUUM_KV_DRAM_POOL")))
         (cd  (and dp (%env-enabled? "KONTINUUM_KV_DRAM_COW_DEDUP")))
         (sr  (and dp (%env-enabled? "KONTINUUM_KV_DRAM_SHADOW_RETAIN")))
         (apf (and off (%env-enabled? "KONTINUUM_KV_ASYNC_PREFETCH"))))
    (vector off dp cd sr apf
            (%read-kv-gate-mode)
            (fxmax 0 (env-int "KONTINUUM_KV_SLICE_SLABS" 192)))))

;; Lock-free immutable config snapshot eliminates bare-mutable fan-out races.
(def *kv-cfg-snapshot* (make-atomic-box (%build-kv-cfg-snapshot)))
(def *kv-cfg-slice-slabs-override* (make-atomic-fxbox 0))

(def (%kv-cfg) => :vector
  (:- (atomic-box-ref *kv-cfg-snapshot* (memory-order acquire)) :vector))

(def (set-kv-slice-slabs-cap! (slabs : :fixnum)) => :void
  (atomic-fxbox-set! *kv-cfg-slice-slabs-override*
                     (if (fx> slabs 0) slabs 0)
                     (memory-order release))
  (void))

(def (refresh-kv-tiering-env-cache!) => :void
  (atomic-box-set! *kv-cfg-snapshot* (%build-kv-cfg-snapshot) (memory-order release))
  (void))

(def (kv-tiering-enabled?) => :boolean (and (vector-ref (%kv-cfg) 0) #t))
(def (kv-dram-pool-enabled?) => :boolean (and (vector-ref (%kv-cfg) 1) #t))
(def (kv-dram-cow-dedup-enabled?) => :boolean (and (vector-ref (%kv-cfg) 2) #t))
(def (kv-dram-shadow-retain-enabled?) => :boolean (and (vector-ref (%kv-cfg) 3) #t))
(def (kv-async-prefetch-enabled?) => :boolean (and (vector-ref (%kv-cfg) 4) #t))
(def (kv-prefetch-gate-mode) => :string (:- (vector-ref (%kv-cfg) 5) :string))

;; Maximum slabs copied per interleaved wave while an SSE/SLA streaming victim is active.
;; Pressure-adaptive contraction via `SliceResidencyGovernor` (192 -> 96 -> 32 -> 0).
(def (kv-slice-slabs-config)
  => :fixnum
  (let* ((ov (atomic-fxbox-ref *kv-cfg-slice-slabs-override* (memory-order acquire)))
         (base (cond
                ((fx> ov 0) ov)
                ((actor-exec-policy-installed?) (actor-exec-kv-slice-slabs))
                (else (:- (vector-ref (%kv-cfg) 6) :fixnum)))))
    (:- (let-values (((adm? plvl madm?) (slice-residency-state)))
          (slice-residency-kv-slice-cap base adm? plvl madm?))
        :fixnum)))

(def (active-has-victim? (active : :list) (now : :integer))
  => :boolean
  (:- (let-values (((adm? plvl _madm?) (slice-residency-state)))
        (let ((horizon-ms (slice-residency-victim-horizon-ms 2000 adm? plvl)))
          (let vlp ((xs active :- :list))
            => :boolean
            (cond
             ((null? xs) #f)
             ((using (a (car xs) :- gen-req)
                (or a.stream?
                    (and a.deadline-ms (< (- a.deadline-ms now) horizon-ms))))
              #t)
             (else (vlp (cdr xs)))))))
      :boolean))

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

;; Unified Lane B background worker handlers executing bounded `'restore-slice`
;; (DRAM->HBM) and `'offload-slice` (HBM->DRAM) transfers over disjoint slabs.
;; Unwind-safe fail-closed exception handling guarantees `p.pf-state`/`p.off-state`
;; transitions to `3` and `(completion-post! comp next-st)` ALWAYS executes, preventing
;; permanent scheduler deadlock in `await-pinned-prefetch!` / `abort-pinned-offload!`.
(def (%handle-restore-slice-msg! msg)
  => :void
  (let* ((ps (:- (vector-ref msg 1) pinned-session))
         (dst-seq (vector-ref msg 2))
         (off (vector-ref msg 3))
         (start-blk (:- (vector-ref msg 4) :fixnum))
         (cnt (:- (vector-ref msg 5) :fixnum))
         (tot (:- (vector-ref msg 6) :fixnum))
         (comp (:- (vector-ref msg 7) Completion))
         (t0 (now-s))
         (end-blk start-blk)
         (next-st 3))
    (unwind-protect
      (with-catch
        (lambda (_e) (atomic-fxbox-fetch-add! *kv-slice-completion-post-faults* 1 (memory-order relaxed)) (set! next-st 3))
        (lambda ()
          ;; Abort DRAM->HBM restore slice fail-closed if breaker tripped OPEN
          ;; or MemoryGovernor denied GPU admission (never copies into HBM under critical!).
          (let-values (((adm? plvl madm?) (slice-residency-state)))
            (if (not (slice-residency-kv-restore-admissible? adm? plvl madm?))
              (begin
                (atomic-fxbox-fetch-add! *kv-sliced-pressure-denials* 1 (memory-order relaxed))
                (.call (default-slice-residency-governor) record-kv-restore-deny!)
                (set! next-st 3))
              (let ((rc (emmu-seq-copy-dram-slice! dst-seq off start-blk cnt)))
                (set! end-blk (emmu-dram-slice-cursor-advance start-blk cnt tot))
                (set! next-st (if (fx= rc 1)
                                (if (fx>= end-blk tot) 2 4)
                                3)))))))
      (let ((dt (* (- (now-s) t0) 1000.0)))
        (atom-swap! *kv-pf-bg-copy-ms*
          (lambda ((cur :- :flonum)) (fl+ cur dt)))
        (atomic-fxbox-fetch-add! *kv-sliced-restore-slices* 1 (memory-order relaxed))
        (using (p ps :- pinned-session)
          (set! p.pf-cursor end-blk)
          (atomic-fxbox-set! p.pf-state next-st (memory-order release))
          (%kv-slice-post-completion! comp next-st)))))
  (void))

(def (%handle-offload-slice-msg! msg)
  => :void
  (let* ((ps (:- (vector-ref msg 1) pinned-session))
         (off (vector-ref msg 2))
         (src-seq (vector-ref msg 3))
         (start-blk (:- (vector-ref msg 4) :fixnum))
         (cnt (:- (vector-ref msg 5) :fixnum))
         (tot (:- (vector-ref msg 6) :fixnum))
         (comp (:- (vector-ref msg 7) Completion))
         (t0 (now-s))
         (end-blk start-blk)
         (next-st 3))
    (unwind-protect
      (with-catch
        (lambda (_e) (atomic-fxbox-fetch-add! *kv-slice-completion-post-faults* 1 (memory-order relaxed)) (set! next-st 3))
        (lambda ()
          (let ((rc (emmu-seq-offload-copy-slice! off src-seq start-blk cnt)))
            (set! end-blk (emmu-dram-slice-cursor-advance start-blk cnt tot))
            (set! next-st (if (fx>= rc 0)
                            (if (fx>= end-blk tot) 2 4)
                            3)))))
      (let ((dt (* (- (now-s) t0) 1000.0)))
        (atom-swap! *kv-pf-bg-copy-ms*
          (lambda ((cur :- :flonum)) (fl+ cur dt)))
        (atomic-fxbox-fetch-add! *kv-sliced-offload-slices* 1 (memory-order relaxed))
        (using (p ps :- pinned-session)
          (set! p.off-cursor end-blk)
          (atomic-fxbox-set! p.off-state next-st (memory-order release))
          (%kv-slice-post-completion! comp next-st)))))
  (void))

(def (start-kv-prefetch-worker!)
  => :void
  (delc-kv-transfer-reopen!)
  (actor-exec-io-register-handler! 'restore-slice %handle-restore-slice-msg!)
  (actor-exec-io-register-handler! 'offload-slice %handle-offload-slice-msg!)
  (actor-exec-start-io-lanes!)
  (atomic-box-set! *kv-pf-chan-box* (actor-exec-io-channel) (memory-order release))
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
  (atomic-fxbox-set! *kv-sliced-pressure-denials* 0 (memory-order release))
  (atomic-fxbox-set! *kv-dram-shadow-redrops* 0 (memory-order release))
  (atomic-fxbox-set! *kv-dram-shadow-sheds* 0 (memory-order release))
  (reset-kv-slice-completion-post-fault-count!)
  (atomic-fxbox-set! *kv-scan-needed* 0 (memory-order release))
  (atomic-fxbox-set! *kv-pending-hints* 0 (memory-order release))
  (atom-reset! *kv-pf-bg-copy-ms* 0.0)
  (atom-reset! *kv-copy-rate-state* (cons 0.03 0))
  (let drain ()
    (when (channel-try-get *kv-pf-hint-ch*)
      (drain)))
  (void))

(defstruct kv-slice-worker-adapter () final: #t)
(defmethod {tiering-enabled? kv-slice-worker-adapter} (lambda (_self) (kv-tiering-enabled?)))
(defmethod {dram-pool-enabled? kv-slice-worker-adapter} (lambda (_self) (kv-dram-pool-enabled?)))
(defmethod {async-prefetch-enabled? kv-slice-worker-adapter} (lambda (_self) (kv-async-prefetch-enabled?)))
(defmethod {prefetch-gate-mode kv-slice-worker-adapter} (lambda (_self) (kv-prefetch-gate-mode)))
(defmethod {slice-slabs-config kv-slice-worker-adapter} (lambda (_self) (kv-slice-slabs-config)))
(defmethod {set-slice-slabs-cap! kv-slice-worker-adapter} (lambda (_self cap) (set-kv-slice-slabs-cap! cap)))
(defmethod {copy-ms-per-blk kv-slice-worker-adapter} (lambda (_self) (current-copy-ms-per-blk)))
(defmethod {record-copy-rate! kv-slice-worker-adapter} (lambda (_self blocks dt-ms) (record-copy-rate-obs! blocks dt-ms)))
(defmethod {mark-scan-needed! kv-slice-worker-adapter} (lambda (_self) (kv-mark-scan-needed!)))
(defmethod {reset-stats! kv-slice-worker-adapter} (lambda (_self) (reset-kv-slice-worker-stats!)))

(def (make-kv-slice-worker-iface)
  (KvSliceWorkerIface (make-kv-slice-worker-adapter)))
