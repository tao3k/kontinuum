;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceEngine
;;;
;;; Engine Runtime State Records, Lock-Free POO-Slot State Index, Logits &
;;; GPU Timeline Accessors, Lineage Counters, & Mmap Residency Accounting
;;; (`runtime/inference-engine/execution-engine-state.ss`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/telemetry/objects telemetry-sink-record-slot!)
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/engine-state-index/interface
                 create-engine-state-index engine-state-index-lookup))

(export
  (struct-out exec-plan)
  (struct-out exec-ticket)
  (struct-out engine-runtime-state)
  *next-plan-id-b*
  *mincore-last-probed-b*
  *mincore-last-total-b*
  *engine-state-index*
  %try-eng-st
  engine-instance?
  engine-model
  engine-ticket-slot
  engine-ticket-plan
  engine-ticket-status
  engine-inflight-slots
  engine-set-wake-fd!
  engine-copy-batch-logits-f32!
  engine-batch-logits-fnv64
  engine-gpu-timeline-reset!
  engine-gpu-cmd-count
  engine-gpu-active-ms-total
  engine-gpu-union-active-ms-total
  engine-gpu-overlap-ms-total
  engine-gpu-window-ms-total
  engine-gpu-gap-ms-total
  engine-gpu-host-wait-ms-total
  engine-lineage-gqa-batches
  engine-lineage-slabs-saved
  engine-lineage-kv-bytes-saved
  engine-reclaim-idle-gpu-mem!
  engine-q2t-mmap-bytes
  engine-mmap-extent-kb
  engine-mmap-resident-kb
  engine-mmap-resident-bounded-kb
  engine-advise-cold-weights!
  engine-looped-zero-copy-bytes
  mincore-last-chunks-probed
  mincore-last-chunks-total)

(defstruct exec-plan
  (plan-id backend-name state-kind weight-dtype regime require-0ulp
   dag plan-bytecode refcount-box reclaimed-box)
  transparent: #t
  final: #t)

(defstruct exec-ticket
  (slot-id plan-id status-box result-box thread-or-f plan-ref owner-est)
  transparent: #t
  final: #t)

;; Typed runtime state backed by SRFI-230 atomics and scoped completion gates.
(defstruct engine-runtime-state
  (model arena max-batch max-seq
   plan-mu active-plan active-plan-box
   destroyed-box inflight-box next-slot-box
   plans-created-box plans-reclaimed-box
   telemetry-sink ts-batch ts-hotswap ts-async ts-reclaim
   wake-fd-box
   logits-mu logits-rows logits-fnv64
   timeline-mu
   gpu-cmds-box gpu-active-ms gpu-union-ms gpu-overlap-ms gpu-window-ms gpu-gap-ms gpu-wait-ms
   lin-batches-box lin-slabs-box lin-bytes-box reclaimed-kb-box)
  final: #t)

(def *next-plan-id-b* (make-atomic-fxbox 1))
(def *mincore-last-probed-b* (make-atomic-fxbox 0))
(def *mincore-last-total-b*  (make-atomic-fxbox 0))

;; Lock-free POO-slot-first + atomic COW fallback engine state index.
(def *engine-state-index* (create-engine-state-index))

;; Wait-free POO-slot-first lookup for `engine-runtime-state`.
(def (%try-eng-st x)
  (engine-state-index-lookup *engine-state-index* x engine-runtime-state?))

(def (engine-instance? x)
  (if (%try-eng-st x) #t #f))

(def (engine-model eng)
  (let ((est (%try-eng-st eng))) (and est (engine-runtime-state-model est))))

(def (engine-ticket-slot t) (if (exec-ticket? t) (exec-ticket-slot-id t) -1))
(def (engine-ticket-plan t) (if (exec-ticket? t) (exec-ticket-plan-id t) 0))
(def (engine-ticket-status _e t)
  (if (exec-ticket? t) (atomic-fxbox-ref (exec-ticket-status-box t) (memory-order acquire)) -1))

(def (engine-inflight-slots eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-inflight-box est) (memory-order acquire)) 0)))

(def (engine-set-wake-fd! eng fd)
  (let ((est (%try-eng-st eng)))
    (when est (atomic-fxbox-set! (engine-runtime-state-wake-fd-box est) fd (memory-order release))))
  (void))

(def (engine-copy-batch-logits-f32! eng row dst-f32)
  (let ((est (%try-eng-st eng)))
    (if (or (not est) (not (f32vector? dst-f32)))
      0
      (let* ((lrows (engine-runtime-state-logits-rows est))
             (src   (with-completion-fifo-gate (engine-runtime-state-logits-mu est)
                      (and (fx>= row 0) (fx< row (vector-length lrows)) (vector-ref lrows row)))))
        (if (not (f32vector? src))
          0
          (let ((n (fxmin (f32vector-length src) (f32vector-length dst-f32))))
            (do ((i 0 (fx+ i 1))) ((fx>= i n) n)
              (f32vector-set! dst-f32 i (f32vector-ref src i)))))))))

(def (engine-batch-logits-fnv64 eng row)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (let ((v (engine-runtime-state-logits-fnv64 est)))
        (if (and (fx>= row 0) (fx< row (u64vector-length v)))
          (with-completion-fifo-gate (engine-runtime-state-logits-mu est)
            (u64vector-ref v row))
          0)))))

;; ── Wait-Free Atomic Telemetry, Timeline & Mmap Residency Accounting ─────────

(def (engine-gpu-timeline-reset! eng)
  (let ((est (%try-eng-st eng)))
    (when est
      (atomic-fxbox-set! (engine-runtime-state-gpu-cmds-box est) 0 (memory-order release))
      (with-completion-fifo-gate (engine-runtime-state-timeline-mu est)
        (set! (engine-runtime-state-gpu-active-ms est) 0.0)
        (set! (engine-runtime-state-gpu-union-ms est)  0.0)
        (set! (engine-runtime-state-gpu-overlap-ms est) 0.0)
        (set! (engine-runtime-state-gpu-window-ms est) 0.0)
        (set! (engine-runtime-state-gpu-gap-ms est)    0.0)
        (set! (engine-runtime-state-gpu-wait-ms est)   0.0))))
  (void))

(def (engine-gpu-cmd-count eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-gpu-cmds-box est) (memory-order acquire)) 0)))

(def (%read-timeline-field eng getter)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0.0
      (with-completion-fifo-gate (engine-runtime-state-timeline-mu est)
        (getter est)))))

(def (engine-gpu-active-ms-total eng)       (%read-timeline-field eng engine-runtime-state-gpu-active-ms))
(def (engine-gpu-union-active-ms-total eng) (%read-timeline-field eng engine-runtime-state-gpu-union-ms))
(def (engine-gpu-overlap-ms-total eng)      (%read-timeline-field eng engine-runtime-state-gpu-overlap-ms))
(def (engine-gpu-window-ms-total eng)       (%read-timeline-field eng engine-runtime-state-gpu-window-ms))
(def (engine-gpu-gap-ms-total eng)          (%read-timeline-field eng engine-runtime-state-gpu-gap-ms))
(def (engine-gpu-host-wait-ms-total eng)    (%read-timeline-field eng engine-runtime-state-gpu-wait-ms))

(def (engine-lineage-gqa-batches eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-lin-batches-box est) (memory-order acquire)) 0)))

(def (engine-lineage-slabs-saved eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-lin-slabs-box est) (memory-order acquire)) 0)))

(def (engine-lineage-kv-bytes-saved eng)
  (let ((est (%try-eng-st eng)))
    (if est (atomic-fxbox-ref (engine-runtime-state-lin-bytes-box est) (memory-order acquire)) 0)))

(def (engine-reclaim-idle-gpu-mem! eng)
  (let ((est (%try-eng-st eng)))
    (when est
      (metal-resident-reclaim-owner! est)
      (let ((ext (quotient (model-mmap-bytes (engine-runtime-state-model est)) 1024)))
        (atomic-fxbox-set! (engine-runtime-state-reclaimed-kb-box est) ext (memory-order release))
        (telemetry-sink-record-slot! (engine-runtime-state-telemetry-sink est)
                                     (engine-runtime-state-ts-reclaim est) ext))))
  (void))

(def (engine-q2t-mmap-bytes eng)
  (let ((m (engine-model eng)))
    (if (and m (fx= (model-weight-dtype m) +dtype-ptq1-0+)) (model-mmap-bytes m) 0)))

(def (engine-mmap-extent-kb eng)
  (let ((m (engine-model eng))) (if m (quotient (+ (model-mmap-bytes m) 1023) 1024) 0)))

(def (engine-mmap-resident-kb eng)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (max 0 (- (engine-mmap-extent-kb eng)
                (atomic-fxbox-ref (engine-runtime-state-reclaimed-kb-box est) (memory-order acquire)))))))

(def (%band tot soft hard crit)
  (cond ((and (> crit 0) (>= tot crit)) 3)
        ((and (> hard 0) (>= tot hard)) 2)
        ((and (> soft 0) (>= tot soft)) 1)
        (else 0)))

(def (engine-mmap-resident-bounded-kb eng other-kb reclaim-kb soft-kb hard-kb crit-kb)
  (def ext  (engine-mmap-extent-kb eng))
  (def res  (engine-mmap-resident-kb eng))
  (def chks (max 1 (quotient (+ ext 65535) 65536)))
  (def eff  (max 0 (- ext reclaim-kb)))
  (atomic-fxbox-set! *mincore-last-total-b* chks (memory-order release))
  (if (and (or (> soft-kb 0) (> hard-kb 0) (> crit-kb 0))
           (fx= (%band other-kb soft-kb hard-kb crit-kb)
                (%band (+ other-kb eff) soft-kb hard-kb crit-kb)))
    (begin (atomic-fxbox-set! *mincore-last-probed-b* 0 (memory-order release)) ext)
    (begin (atomic-fxbox-set! *mincore-last-probed-b* chks (memory-order release)) res)))

(def (engine-advise-cold-weights! eng level)
  (let ((est (%try-eng-st eng)))
    (if (not est)
      0
      (let* ((ext (engine-mmap-extent-kb eng))
             (adv (if (> level 0) (* ext 1024) 0)))
        (when (> level 0)
          (atomic-fxbox-set! (engine-runtime-state-reclaimed-kb-box est) ext (memory-order release)))
        adv))))

(def (engine-looped-zero-copy-bytes eng)
  (let* ((m  (engine-model eng))
         (ad (and m (model-prop m 'loop-adapter #f))))
    (if ad (looped-adapter-zero-copy-bytes ad) 0)))

(def (mincore-last-chunks-probed) (atomic-fxbox-ref *mincore-last-probed-b* (memory-order acquire)))
(def (mincore-last-chunks-total)  (atomic-fxbox-ref *mincore-last-total-b* (memory-order acquire)))
