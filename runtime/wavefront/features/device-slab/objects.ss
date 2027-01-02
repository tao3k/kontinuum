;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/device-slab/objects
;;; Feature:   DeviceSlab (`REQ-DELC-58`)
;;;
;;; Pure-Scheme multi-platform bump sub-allocator over any backing device buffer
;;; handle (`buf_off` addressing), paired with epoch-quiesced reclaim via the
;;; zero-new-FFI `n_bytes == 0` actuator sentinel.
;;;
;;; Matches `DeviceActuatorLifecycleSafety.lean` (`alignUp`,
;;; `bump_slab_slice_disjoint_from_prior`, `stale_handle_rejected_after_k_recycles`).
;;; Strictly ZERO C/FFI imports, ZERO raw `mutex-lock!`, ZERO `thread-sleep!`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ object?)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        "types.ss")

(export
  slab-align-up
  create-device-slab
  device-slab-alloc!
  device-slab-retire-slice!
  device-slab-slice-valid?
  device-slab-reset-if-quiesced!
  device-slab-reclaim-backing!
  device-slab-stats
  device-slab-policy-align
  device-slab-policy-initial-bytes
  DeviceSlabExports
  EnableDeviceSlab)

(declare (block) (standard-bindings) (extended-bindings))

(def *next-slab-id-af* (make-atomic-fxbox 1))

;; Tracked CLOS-MOP generics for multi-platform slab policy refinement
(.defgeneric device-slab-policy-align (pol))
(.defgeneric device-slab-policy-initial-bytes (pol))

(defmethod/tracked (device-slab-policy-align (pol (prototype DeviceSlabPolicyBase.)))
  (.@ pol align-bytes))

(defmethod/tracked (device-slab-policy-initial-bytes (pol (prototype DeviceSlabPolicyBase.)))
  (.@ pol initial-slab-bytes))

;; Exact match to Lean 4 `alignUp`: guarantees `x <= slab-align-up x align`.
(def (slab-align-up (x : :fixnum) (align : :fixnum)) => :fixnum
  (if (fx<= align 1)
    x
    (fx* (fxquotient (fx+ x (fx- align 1)) align) align)))

(def (create-device-slab (backing-buf-id : :fixnum)
                         (capacity : :fixnum)
                         (storage-kind : :fixnum := 1)
                         (policy DeviceSlabPolicyBase.))
  => device-slab
  (let ((sid   (atomic-fxbox-fetch-add! *next-slab-id-af* 1 (memory-order acquire-release)))
        (align (fxmax 16 (:- (device-slab-policy-align policy) :fixnum))))
    (make-device-slab sid backing-buf-id storage-kind
                      (fxmax 0 capacity) align 0 0 0
                      (make-atomic-fxbox 1) #f
                      (make-completion-fifo-gate 'device-slab))))

;; Monotonic aligned bump sub-allocation:
;; Guarantees pairwise disjoint `[offset, offset + size)` slices within `capacity`.
;; Returns `(values slice-or-#f ok?)`.
(def (device-slab-alloc! (slab : device-slab) (req-bytes : :fixnum))
  (if (fx<= req-bytes 0)
    (values #f #f)
    (with-completion-fifo-gate (device-slab-gate slab)
      (if (device-slab-reclaimed? slab)
        (values #f #f)
        (let* ((aligned-off (slab-align-up (device-slab-cursor slab)
                                           (device-slab-align-bytes slab)))
               (end-off     (fx+ aligned-off req-bytes)))
          (if (fx> end-off (device-slab-capacity slab))
            (values #f #f)
            (let* ((gen (atomic-fxbox-ref (device-slab-gen-af slab) (memory-order acquire)))
                   (sl  (make-device-slab-slice
                          (device-slab-slab-id slab)
                          (device-slab-backing-buf-id slab)
                          aligned-off req-bytes gen #t)))
              (set! (device-slab-cursor slab) end-off)
              (set! (device-slab-live-slices slab) (fx+ (device-slab-live-slices slab) 1))
              (values sl #t))))))))

;; Retire a previously allocated slice (idempotent / fail-closed against double-free).
(def (device-slab-retire-slice! (slab : device-slab) (sl : device-slab-slice)) => :boolean
  (with-completion-fifo-gate (device-slab-gate slab)
    (let ((cur-gen (atomic-fxbox-ref (device-slab-gen-af slab) (memory-order acquire))))
      (if (and (not (device-slab-reclaimed? slab))
               (device-slab-slice-live? sl)
               (fx= (device-slab-slice-slab-id sl) (device-slab-slab-id slab))
               (fx= (device-slab-slice-gen sl) cur-gen)
               (fx> (device-slab-live-slices slab) 0))
        (begin
          (set! (device-slab-slice-live? sl) #f)
          (set! (device-slab-live-slices slab) (fx- (device-slab-live-slices slab) 1))
          (set! (device-slab-retired-bytes slab)
                (fx+ (device-slab-retired-bytes slab) (device-slab-slice-size sl)))
          #t)
        #f))))

;; Strict ABA/UAF generation check on any sub-slice handle.
(def (device-slab-slice-valid? (slab : device-slab) (sl : device-slab-slice)) => :boolean
  (with-completion-fifo-gate (device-slab-gate slab)
    (and (not (device-slab-reclaimed? slab))
         (device-slab-slice-live? sl)
         (fx= (device-slab-slice-slab-id sl) (device-slab-slab-id slab))
         (fx= (device-slab-slice-gen sl)
              (atomic-fxbox-ref (device-slab-gen-af slab) (memory-order acquire))))))

;; Reset bump cursor to 0 and bump generation when all slices are retired.
;; Invalidates all prior generation tokens across arbitrary recycle epochs!
(def (device-slab-reset-if-quiesced! (slab : device-slab)) => :boolean
  (with-completion-fifo-gate (device-slab-gate slab)
    (if (and (not (device-slab-reclaimed? slab))
             (fx= (device-slab-live-slices slab) 0))
      (begin
        (set! (device-slab-cursor slab) 0)
        (set! (device-slab-retired-bytes slab) 0)
        (atomic-fxbox-fetch-add! (device-slab-gen-af slab) 1 (memory-order acquire-release))
        #t)
      #f)))

;; Physically reclaim the backing GPU/UMA buffer via caller-supplied reclaim closure
;; (e.g., `(lambda (bid) (gpu-prog-free-buf! prog bid))`) strictly when quiesced.
;; Claims reclamation exclusively under leaf gate and runs `reclaim-fn` outside gate.
(def (device-slab-reclaim-backing! (slab : device-slab) reclaim-fn) => :boolean
  (let ((claimed-bid
         (with-completion-fifo-gate (device-slab-gate slab)
           (if (and (not (device-slab-reclaimed? slab))
                    (fx= (device-slab-live-slices slab) 0))
             (begin
               (atomic-fxbox-fetch-add! (device-slab-gen-af slab) 1 (memory-order acquire-release))
               (set! (device-slab-reclaimed? slab) #t)
               (set! (device-slab-cursor slab) 0)
               (device-slab-backing-buf-id slab))
             #f))))
    (if claimed-bid
      (begin
        (when (and reclaim-fn (fx>= (:- claimed-bid :fixnum) 0))
          (reclaim-fn claimed-bid))
        #t)
      #f)))

(def (device-slab-stats (slab : device-slab)) => :list
  (with-completion-fifo-gate (device-slab-gate slab)
    (list (cons 'slab-id        (device-slab-slab-id slab))
          (cons 'backing-buf-id (device-slab-backing-buf-id slab))
          (cons 'capacity       (device-slab-capacity slab))
          (cons 'cursor         (device-slab-cursor slab))
          (cons 'live-slices    (device-slab-live-slices slab))
          (cons 'retired-bytes  (device-slab-retired-bytes slab))
          (cons 'gen            (atomic-fxbox-ref (device-slab-gen-af slab) (memory-order acquire)))
          (cons 'reclaimed?     (device-slab-reclaimed? slab)))))

(def DeviceSlabExports
  (.o (feature := 'device-slab)
      (implementation := 'epoch-quiesced-device-slab-allocator)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/device-slab/interface)
      (policy-base := DeviceSlabPolicyBase.)
      (align-up := slab-align-up)
      (create-slab := create-device-slab)
      (alloc! := device-slab-alloc!)
      (retire-slice! := device-slab-retire-slice!)
      (slice-valid? := device-slab-slice-valid?)
      (reset-if-quiesced! := device-slab-reset-if-quiesced!)
      (reclaim-backing! := device-slab-reclaim-backing!)
      (stats := device-slab-stats)))

(def (EnableDeviceSlab (inherited :~ object?))
  (.o (:: self inherited)
      (device-slab := DeviceSlabExports)))
