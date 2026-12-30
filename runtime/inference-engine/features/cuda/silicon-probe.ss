;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Hardcoding Dynamic NVIDIA CUDA Silicon Register Probe & POO Shannon
;;; Channel Realization (`runtime/inference-engine/features/cuda/silicon-probe.ss`).
;;;
;;; Queries physical `cuDeviceGetAttribute` silicon registers through the
;;; hardware-blind 64-byte readback sentinel (`#x7FFFFFFF`, `0` new FFI fns,
;;; `EXPLICIT_GPU_FFI_CAP == 13`) and dynamically derives a checked POO child
;;; prototype of `[SiliconChannelMixin. DiscreteGpuHbmShannonChannelMixin.]`
;;; with ZERO hardcoded GPU SKU tables, SM switch statements, or SRAM constants.

(import :clan/poo/object
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 DiscreteGpuHbmShannonChannelMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/runtime/edvm/silicon-channel
                 SiliconChannelMixin.)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create
                 blind-gpu-dev-close!
                 blind-gpu-dev-read-buf!))

(export
  +cuda-caps-buf-sentinel+
  +cuda-caps-magic+
  +cuda-caps-byte-len+
  (struct-out cuda-silicon-caps)
  encode-cuda-hw-caps-u8
  decode-cuda-hw-caps-u8
  cuda-caps-compute-arch
  cuda-caps-peak-mem-bw-gbps
  probe-cuda-silicon-caps
  derive-cuda-physical-shannon-channel-proto
  probe-live-cuda-shannon-channel-proto)

(declare (block) (standard-bindings) (extended-bindings))

(def +cuda-caps-buf-sentinel+ #x7FFFFFFF)
(def +cuda-caps-magic+        #x4B435544) ;; "KCUD"
(def +cuda-caps-byte-len+     64)

(defstruct cuda-silicon-caps
  ((cc-major                 : :fixnum)
   (cc-minor                 : :fixnum)
   (sm-count                 : :fixnum)
   (max-smem-per-block-optin : :fixnum)
   (max-smem-per-sm          : :fixnum)
   (l2-cache-bytes           : :fixnum)
   (warp-size                : :fixnum)
   (vram-mib                 : :fixnum)
   (mem-bus-width-bits       : :fixnum)
   (mem-clock-khz            : :fixnum)
   (sm-clock-khz             : :fixnum)
   (driver-version           : :fixnum)
   (nvrtc-compiles           : :fixnum)
   (ptx-cache-hits           : :fixnum)
   (tape-submits             : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-engine#cuda-silicon-caps)

(def (%put-u32le! (buf : :u8vector) (word-idx : :fixnum) (val : :integer)) => :void
  (let ((off (fx* word-idx 4)))
    (u8vector-set! buf off          (bitwise-and val #xFF))
    (u8vector-set! buf (fx+ off 1)  (bitwise-and (arithmetic-shift val -8)  #xFF))
    (u8vector-set! buf (fx+ off 2)  (bitwise-and (arithmetic-shift val -16) #xFF))
    (u8vector-set! buf (fx+ off 3)  (bitwise-and (arithmetic-shift val -24) #xFF))
    (void)))

(def (%get-u32le (buf : :u8vector) (word-idx : :fixnum)) => :fixnum
  (let ((off (fx* word-idx 4)))
    (:- (+ (u8vector-ref buf off)
           (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
           (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
           (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24))
        :fixnum)))

(def (encode-cuda-hw-caps-u8 (caps : cuda-silicon-caps)
                             (magic : :integer := +cuda-caps-magic+)) => :u8vector
  (let ((buf (make-u8vector +cuda-caps-byte-len+ 0)))
    (%put-u32le! buf 0  magic)
    (%put-u32le! buf 1  (cuda-silicon-caps-cc-major caps))
    (%put-u32le! buf 2  (cuda-silicon-caps-cc-minor caps))
    (%put-u32le! buf 3  (cuda-silicon-caps-sm-count caps))
    (%put-u32le! buf 4  (cuda-silicon-caps-max-smem-per-block-optin caps))
    (%put-u32le! buf 5  (cuda-silicon-caps-max-smem-per-sm caps))
    (%put-u32le! buf 6  (cuda-silicon-caps-l2-cache-bytes caps))
    (%put-u32le! buf 7  (cuda-silicon-caps-warp-size caps))
    (%put-u32le! buf 8  (cuda-silicon-caps-vram-mib caps))
    (%put-u32le! buf 9  (cuda-silicon-caps-mem-bus-width-bits caps))
    (%put-u32le! buf 10 (cuda-silicon-caps-mem-clock-khz caps))
    (%put-u32le! buf 11 (cuda-silicon-caps-sm-clock-khz caps))
    (%put-u32le! buf 12 (cuda-silicon-caps-driver-version caps))
    (%put-u32le! buf 13 (cuda-silicon-caps-nvrtc-compiles caps))
    (%put-u32le! buf 14 (cuda-silicon-caps-ptx-cache-hits caps))
    (%put-u32le! buf 15 (cuda-silicon-caps-tape-submits caps))
    buf))

(def (decode-cuda-hw-caps-u8 (buf : :u8vector))
  (and (u8vector? buf)
       (fx>= (u8vector-length buf) +cuda-caps-byte-len+)
       (= (%get-u32le buf 0) +cuda-caps-magic+)
       (let ((cc-maj (%get-u32le buf 1))
             (sm-cnt (%get-u32le buf 3))
             (opt-sm (%get-u32le buf 4))
             (sm-sm  (%get-u32le buf 5))
             (warp   (%get-u32le buf 7)))
         (and (fx> cc-maj 0) (fx> sm-cnt 0) (fx> warp 0)
              (or (fx> opt-sm 0) (fx> sm-sm 0))
              (make-cuda-silicon-caps
                cc-maj (%get-u32le buf 2) sm-cnt opt-sm sm-sm
                (%get-u32le buf 6) warp (%get-u32le buf 8)
                (%get-u32le buf 9) (%get-u32le buf 10) (%get-u32le buf 11)
                (%get-u32le buf 12) (%get-u32le buf 13) (%get-u32le buf 14)
                (%get-u32le buf 15))))))

(def (cuda-caps-compute-arch (caps : cuda-silicon-caps)) => :fixnum
  (fx+ (fx* (cuda-silicon-caps-cc-major caps) 10)
       (cuda-silicon-caps-cc-minor caps)))

;; Physical dual-edge GDDR/HBM peak bandwidth in GB/s derived strictly from
;; `(mem-bus-width-bits, mem-clock-khz)` registers (`2 * (bits/8) * khz / 1e6`).
(def (cuda-caps-peak-mem-bw-gbps (caps : cuda-silicon-caps)) => :fixnum
  (let ((bits (cuda-silicon-caps-mem-bus-width-bits caps))
        (khz  (cuda-silicon-caps-mem-clock-khz caps)))
    (if (and (fx> bits 0) (fx> khz 0))
      (:- (max 1 (quotient (* 2 bits khz) 8000000)) :fixnum)
      1)))

(def (probe-cuda-silicon-caps (dev #f))
  (let ((read-from
          (lambda (d)
            (let ((buf (make-u8vector +cuda-caps-byte-len+ 0)))
              (and d
                   (let ((rc (blind-gpu-dev-read-buf!
                               d +cuda-caps-buf-sentinel+ 0 buf +cuda-caps-byte-len+)))
                     (and (fixnum? rc) (fx= rc 0)
                          (decode-cuda-hw-caps-u8 buf))))))))
    (if dev
      (read-from dev)
      (let ((d (blind-gpu-dev-create)))
        (and d
             (unwind-protect
               (read-from d)
               (blind-gpu-dev-close! d)))))))

;; Derive a live POO Shannon channel prototype strictly from physical silicon
;; registers (ZERO hardcoded GPU SKU names, SM lookup tables, or magic budgets).
(def (derive-cuda-physical-shannon-channel-proto (caps : cuda-silicon-caps))
  (let* ((opt-smem  (cuda-silicon-caps-max-smem-per-block-optin caps))
         (sm-smem   (cuda-silicon-caps-max-smem-per-sm caps))
         (sram-b    (if (fx> opt-smem 0) opt-smem (fxmax 16384 sm-smem)))
         (warp      (fxmax 2 (cuda-silicon-caps-warp-size caps)))
         (tile-gran (fxmax 1 (fxquotient warp 2)))
         (sm-cnt    (fxmax 1 (cuda-silicon-caps-sm-count caps)))
         (sm-mhz    (fxmax 1 (fxquotient (fxmax 1000 (cuda-silicon-caps-sm-clock-khz caps)) 1000)))
         (bw-gbps   (cuda-caps-peak-mem-bw-gbps caps))
         (ridge     (:- (max 1 (quotient (* sm-cnt sm-mhz) bw-gbps)) :fixnum))
         (byte-cost (fxmax 1 (fxquotient (fx+ ridge 63) 64)))
         (spill-m   (fxmax 2 (fx+ 2 byte-cost)))
         (vec-cost  (fxmax 1 (fx* 2 byte-cost)))
         (mat-cost  (fxmax 1 (fx+ byte-cost tile-gran)))
         (wakeup    (fxmax warp (fx* sm-cnt 2)))
         (ptag      (string->symbol
                      (string-append "nvidia-cuda-sm"
                                     (number->string (cuda-caps-compute-arch caps))
                                     "-dynamic-probe")))
         (proto     (.o (:: @ [SiliconChannelMixin. DiscreteGpuHbmShannonChannelMixin.])
                      profile-tag:            ptag
                      sram-budget-bytes:      sram-b
                      tile-row-granularity:   tile-gran
                      matrix-wakeup-overhead: wakeup
                      vector-cost-per-row:    vec-cost
                      matrix-cost-per-tile:   mat-cost
                      spill-penalty-mult:     spill-m
                      channel-cost-per-byte:  byte-cost
                      l2-cache-bytes:         (cuda-silicon-caps-l2-cache-bytes caps)
                      vram-capacity-mib:      (cuda-silicon-caps-vram-mib caps)
                      peak-mem-bw-gbps:       bw-gbps
                      physical-sm-count:      sm-cnt
                      compute-arch:           (cuda-caps-compute-arch caps))))
    (force-object proto)
    (.call proto assert-shannon-source-channel-contract!)
    (unless (shannon-source-channel-contract-valid? proto)
      (error "derive-cuda-physical-shannon-channel-proto: failed Shannon contract" proto))
    proto))

(def (probe-live-cuda-shannon-channel-proto (dev #f))
  (let ((caps (probe-cuda-silicon-caps dev)))
    (if caps
      (values caps (derive-cuda-physical-shannon-channel-proto caps))
      (values #f #f))))
