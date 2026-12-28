;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma
;;; Feature:   `(bitplane-dma +super32-scatter-gather)` — Sealed `256B` (`32 x u64`)
;;;            `Super32` Progressive `MSB/LSB` Scatter-Gather DMA Ring & Tri-Silicon
;;;            Post-Shannon Asymmetric Wave Descriptor Synthesis (`< 400 LOC`).
;;;
;;; Strictly pure `Kernel` plane (`KERNEL_IMPORTS_HIGHER == 0`, zero C/FFI, zero OS mutexes).
;;; Exports clean unprefixed names so downstream modules consume it via `prefix-in`.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/kernel/ring-buffer/objects
        "../../objects.ss"
        "./types.ss")

(export
  (import: "./types.ss")
  Super32ScatterGatherProto.
  default-bitplane-dma-telemetry-sink
  bitplane-dma-metrics
  reset-bitplane-dma-metrics!
  make-page-request
  compute-descriptor-seal-u60
  pack-scatter-gather-descriptor!
  verify-sealed-dma-pack
  recertify-bitplane-dma-policy!
  make-super32-scatter-gather-iface)

(declare (block) (standard-bindings) (extended-bindings))

(def +kbdma-magic-u60+        #x053324250444D41) ;; 'S32BPDMA' 60-bit tag
(def +kbdma-mask-u60+         #x0FFFFFFFFFFFFFFF)
(def +kbdma-max-inline-segs+  12)

(.def (Super32ScatterGatherProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:                'kernel-super32-progressive-bitplane-scatter-gather-dma
  implementation-name:         'sealed-256b-fnv60-super32-msb-lsb-scatter-gather
  zero-ulp-exact?:             #t
  descriptor-words:            32
  descriptor-bytes:            256
  default-head-dim:            64
  default-tokens-per-page:     32
  default-superwave-stages:    3
  default-base-sram-bytes:     32768
  default-stage-sram-bytes:    49152
  default-act-bytes:           16384
  proof-full-mask:             #b11111
  proof-scatter-gather-touch:  #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype Super32ScatterGatherProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m descriptor-words) :fixnum) 32)
           (fx= (:- (.@ m descriptor-bytes) :fixnum) 256)
           (fx> (:- (.@ m default-tokens-per-page) :fixnum) 0)))))

(force-object Super32ScatterGatherProto.)

(def +kbdma-tel-slots+
  '((descriptors-packed . 0) (narrow-vector-descriptors . 1) (wide-pingpong-descriptors . 2)
    (dred-zombies-excluded . 3) (lsb-escalated-segments . 4)
    (seal-verifications-ok . 5) (seal-or-epoch-rejects . 6) (selective-policy-recerts . 7)))

(def default-bitplane-dma-telemetry-sink
  (make-still-telemetry-sink
    8 '(kbdma-packed kbdma-narrow kbdma-wide kbdma-zombies
        kbdma-lsb-esc kbdma-verify-ok kbdma-rejects kbdma-recerts)))

(def (%kbdma-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-bitplane-dma-telemetry-sink slot delta))
  (void))

(def (%kbdma-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-bitplane-dma-telemetry-sink slot))) s))

(def (reset-bitplane-dma-metrics!) => :void
  (telemetry-sink-reset! default-bitplane-dma-telemetry-sink) (void))

(def (bitplane-dma-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%kbdma-tel-ref (cdr kv)))) +kbdma-tel-slots+))

(def (make-page-request
       (page-id : :fixnum)
       (zone0-anchor? : :boolean)
       (dred-retracted? : :boolean)
       (msb-bytes : :fixnum)
       (lsb-bytes : :fixnum)
       (margin-certified? : :boolean)
       (slab-offset : :fixnum := 0))
  => super32-page-dma-request
  (make-super32-page-dma-request
    (fxmax 0 page-id) zone0-anchor? dred-retracted?
    (fxmax 2 msb-bytes) (fxmax 2 lsb-bytes) margin-certified? (fxmax 0 slab-offset)))

(def (%backend-code (b : :symbol)) => :fixnum
  (case b ((metal apple-uma) 1) ((cuda) 2) ((ascend npu-ascend) 3) ((rocm) 4) ((vulkan) 5) (else 2)))

;; Deterministic 60-bit non-allocating GF(2) cyclic-rotation XOR seal over words `0..30`
;; (`rotl60(acc, 7) ^ word ^ ((i + 1) * 0x9E3779B1)`, bit-identical to C11 CBMC harness).
(def (compute-descriptor-seal-u60 (desc : :u64vector)) => :integer
  (if (not (fx= (u64vector-length desc) 32))
    0
    (let lp ((i 0) (acc #x0CBF29CE4842223))
      (if (fx>= i 31)
        (bitwise-and (if (= acc 0) 1 acc) +kbdma-mask-u60+)
        (let* ((w   (bitwise-and (u64vector-ref desc i) +kbdma-mask-u60+))
               (rot (bitwise-and (bitwise-ior (arithmetic-shift acc 7)
                                              (arithmetic-shift acc -53))
                                 +kbdma-mask-u60+))
               (cst (bitwise-and (* (+ i 1) #x9E3779B1) +kbdma-mask-u60+))
               (nxt (bitwise-and (bitwise-xor rot w cst) +kbdma-mask-u60+)))
          (lp (fx+ i 1) nxt))))))

(def (%order-zone0-first (reqs : :list)) => :list
  (let lp ((xs reqs) (z0 '()) (rest '()))
    (if (null? xs)
      (append (reverse z0) (reverse rest))
      (let ((r (:- (car xs) super32-page-dma-request)))
        (if (super32-page-dma-request-zone0-anchor? r)
          (lp (cdr xs) (cons r z0) rest)
          (lp (cdr xs) z0 (cons r rest)))))))

(def (pack-scatter-gather-descriptor!
       (ring : command-ring)
       (backend : :symbol)
       (wave-domain : :fixnum)
       (dred-epoch : :fixnum)
       (plasticity-epoch : :fixnum)
       (active-m-rows : :fixnum)
       (page-requests : :list)
       total-context-pages: (total-pages-opt #f)
       framing-bytes:       (framing-b : :fixnum := 64)
       require-exact-0ulp?: (exact-0ulp? : :boolean := #f)
       proto:               (proto Super32ScatterGatherProto.))
  => super32-sealed-dma-pack
  (let* ((chan-proto (resolve-backend-shannon-channel backend))
         (sub-id     (:- (.@ chan-proto substrate-id) :symbol))
         (desc       (make-u64vector 32 0))
         (rep        (ring-current-epoch ring)))
    (let-values (((wpath _cc _vc _mc)
                  (.call chan-proto route-post-shannon-compute-path (fxmax 1 active-m-rows)))
                 ((pp-0hbm? _pps _uncs _swh _unfh)
                  (.call chan-proto plan-pingpong-superwave-sram
                    (:- (.@ proto default-superwave-stages) :fixnum)
                    (:- (.@ proto default-base-sram-bytes) :fixnum)
                    (:- (.@ proto default-stage-sram-bytes) :fixnum)
                    (:- (.@ proto default-act-bytes) :fixnum))))
      (if (or (fx<= wave-domain 0) (fx< dred-epoch 0) (fx< plasticity-epoch 0))
        (begin
          (%kbdma-tel! 6 1)
          (make-super32-sealed-dma-pack
            #f backend sub-id wpath 256 desc 0 rep #f wave-domain dred-epoch plasticity-epoch
            #f 0 0 0 0 0 0 1.0 pp-0hbm? #f))
        (let lp ((xs (%order-zone0-first page-requests))
                 (zombies 0) (msb-c 0) (lsb-c 0) (sg-b 0) (page-max-b 0)
                 (saw-z0? #f) (expect-z0? #f) (segs '()))
          (if (null? xs)
            (let* ((live-n   (fx+ msb-c lsb-c))
                   (per-pg   (if (fx> page-max-b 0) page-max-b
                               (fx* (:- (.@ proto default-tokens-per-page) :fixnum)
                                    (fx* (:- (.@ proto default-head-dim) :fixnum) 4))))
                   (tot-pgs  (fxmax (fxmax 1 (length page-requests))
                                    (if (fixnum? total-pages-opt) total-pages-opt 1)))
                   (dense-b  (fxmax 1 (fx* tot-pgs per-pg)))
                   (eff-sg-b (fxmax 4 sg-b))
                   (z0-ok?   (or (not expect-z0?) saw-z0?))
                   (gain     (exact->inexact (.call chan-proto shannon-compression-gain dense-b eff-sg-b)))
                   (sub-rf?  (.call chan-proto shannon-subsumes-degenerate-roofline?
                               dense-b eff-sg-b (fxmax 0 framing-b)))
                   (wcode    (if (eq? wpath 'asymmetric-vector-or-amx) 1 2))
                   (w0       (+ (arithmetic-shift (%backend-code backend) 52)
                                (arithmetic-shift wcode 48)
                                (bitwise-and +kbdma-magic-u60+ #x0FFFFFFFFFFFF)))
                   (w1       (+ (bitwise-and rep #xFFFF)
                                (arithmetic-shift (bitwise-and dred-epoch #xFFFF) 16)
                                (arithmetic-shift (bitwise-and plasticity-epoch #xFFFF) 32)))
                   (w3       (+ (bitwise-and live-n #xFFFF)
                                (arithmetic-shift (bitwise-and msb-c #xFFFF) 16)
                                (arithmetic-shift (bitwise-and lsb-c #xFFFF) 32)
                                (if z0-ok? (arithmetic-shift 1 48) 0))))
              (u64vector-set! desc 0 w0)
              (u64vector-set! desc 1 w1)
              (u64vector-set! desc 2 wave-domain)
              (u64vector-set! desc 3 w3)
              (u64vector-set! desc 4 eff-sg-b)
              (u64vector-set! desc 5 dense-b)
              (let slp ((ss (reverse segs)) (idx 0) (ovf-cnt 0))
                (if (null? ss)
                  (u64vector-set! desc 30 ovf-cnt)
                  (let ((sg (:- (car ss) :vector)))
                    (if (fx< idx +kbdma-max-inline-segs+)
                      (let ((base (fx+ 6 (fx* idx 2))))
                        (u64vector-set! desc base (vector-ref sg 0))
                        (u64vector-set! desc (fx+ base 1) (vector-ref sg 1))
                        (slp (cdr ss) (fx+ idx 1) ovf-cnt))
                      (slp (cdr ss) idx (fx+ ovf-cnt 1))))))
              (let* ((seal (compute-descriptor-seal-u60 desc))
                     (enq? (and (fx> live-n 0)
                                (ring-enqueue! ring +op-kv-prefetch+ wave-domain seal))))
                (u64vector-set! desc 31 seal)
                (%kbdma-tel! 0 1)
                (%kbdma-tel! (if (fx= wcode 1) 1 2) 1)
                (when (fx> zombies 0) (%kbdma-tel! 3 zombies))
                (when (fx> lsb-c 0) (%kbdma-tel! 4 lsb-c))
                (make-super32-sealed-dma-pack
                  (and enq? z0-ok? (> seal 0))
                  backend sub-id wpath 256 desc seal rep enq?
                  wave-domain dred-epoch plasticity-epoch
                  z0-ok? zombies msb-c lsb-c live-n eff-sg-b dense-b gain pp-0hbm? sub-rf?)))
            (using (r (:- (car xs) super32-page-dma-request) :- super32-page-dma-request)
              (let ((full-pg (fx+ r.msb-bytes r.lsb-bytes)))
                (if r.dred-retracted?
                  (lp (cdr xs) (fx+ zombies 1) msb-c lsb-c sg-b (fxmax page-max-b full-pg)
                      saw-z0? expect-z0? segs)
                  (let* ((msb-only? (and (not exact-0ulp?) r.margin-certified-msb-only?))
                         (xfer-b    (if msb-only? r.msb-bytes full-pg))
                         (meta-w    (+ (bitwise-and r.page-id #xFFFFFFFF)
                                       (if r.zone0-anchor? (arithmetic-shift 1 32) 0)
                                       (if msb-only? (arithmetic-shift 1 33) (arithmetic-shift 3 33))))
                         (addr-w    (+ (arithmetic-shift (bitwise-and r.slab-offset #xFFFFFFF) 24)
                                       (bitwise-and xfer-b #xFFFFFF))))
                    (lp (cdr xs) zombies
                        (if msb-only? (fx+ msb-c 1) msb-c)
                        (if msb-only? lsb-c (fx+ lsb-c 1))
                        (fx+ sg-b xfer-b)
                        (fxmax page-max-b full-pg)
                        (or saw-z0? r.zone0-anchor?)
                        (or expect-z0? r.zone0-anchor?)
                        (cons (vector meta-w addr-w) segs))))))))))))

(def (verify-sealed-dma-pack
       (pack : super32-sealed-dma-pack)
       (ring : command-ring)
       (expected-domain : :fixnum)
       (min-dred-epoch : :fixnum := 0)) => :boolean
  (using (p pack :- super32-sealed-dma-pack)
    (let* ((d    p.descriptor-u64)
           (ok?  (and p.admitted?
                      (fx= p.descriptor-bytes 256)
                      (fx= (u64vector-length d) 32)
                      (fx> expected-domain 0)
                      (fx= p.wave-domain expected-domain)
                      (= (u64vector-ref d 2) expected-domain)
                      (fx= p.ring-epoch (ring-current-epoch ring))
                      (fx= (bitwise-and (u64vector-ref d 1) #xFFFF) (ring-current-epoch ring))
                      (fx>= p.dred-epoch min-dred-epoch)
                      (> p.seal-digest-u64 0)
                      (= (u64vector-ref d 31) p.seal-digest-u64)
                      (= (compute-descriptor-seal-u60 d) p.seal-digest-u64))))
      (if ok?
        (begin (%kbdma-tel! 5 1) #t)
        (begin (%kbdma-tel! 6 1) #f)))))

(def (recertify-bitplane-dma-policy!
       dep-table
       (tuned-framing-bytes : :fixnum)
       (proto Super32ScatterGatherProto.))
  (let* ((full-mask  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-mask (:- (.@ proto proof-scatter-gather-touch) :fixnum))
         (valid?     (and (engine-contract-admissible? proto 'bitplane-dma-recert)
                          (fx>= tuned-framing-bytes 32)
                          (fx<= tuned-framing-bytes 512)))
         (pend       (if valid? (formal-proof-kernel-pending-mask dep-table touch-mask) full-mask))
         (closed     (if valid? (formal-proof-kernel-close-pending-mask full-mask full-mask pend pend) 0))
         (cached     (if valid? (fx- 5 (bit-count pend)) 0)))
    (when (and valid? (= closed full-mask)) (%kbdma-tel! 7 1))
    (values (and valid? (= closed full-mask)) pend closed cached)))

(defstruct super32-sg-adapter () final: #t)
(defmethod {make-page-request super32-sg-adapter}
  (lambda (_s pid z0? ret? mb lb mc? off) (make-page-request pid z0? ret? mb lb mc? off)))
(defmethod {pack-scatter-gather-descriptor! super32-sg-adapter}
  (lambda (_s r bk wd de pe mr reqs) (pack-scatter-gather-descriptor! r bk wd de pe mr reqs)))
(defmethod {verify-sealed-dma-pack super32-sg-adapter}
  (lambda (_s pk r dom mde) (verify-sealed-dma-pack pk r dom mde)))

(def (make-super32-scatter-gather-iface)
  (Super32ScatterGatherFeatureIface (make-super32-sg-adapter)))
