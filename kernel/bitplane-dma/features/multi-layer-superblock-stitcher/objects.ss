;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/objects
;;; Feature:   `(bitplane-dma +multi-layer-superblock-stitcher)` — Multi-Layer `bh`-Resident
;;;            `1-CB` `GpuTapeOps.` Superblock Command-Tape Stitcher with Single Slice-Exit
;;;            Epilogue Flush (`< 400 LOC`, `KERNEL_IMPORTS_HIGHER == 0`, canonical POO
;;;            objects directly in `objects.ss`).

(import (only-in :clan/poo/object .def .o .@ object? force-object)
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
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 GpuTapeOps. tape-pack-dispatch! u32s->u8v-le u8-ref-u32-le)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/kernel/ring-buffer/objects
        "../../objects.ss"
        (prefix-in "../superblock-tape-binding/types.ss" stb-t.)
        (prefix-in "../superblock-tape-binding/objects.ss" stb.)
        "./types.ss")

(export
  MultiLayerSuperblockStitcherProto.
  default-multilayer-superblock-stitcher-telemetry-sink
  multilayer-superblock-stitcher-metrics
  reset-multilayer-superblock-stitcher-metrics!
  stitch-multilayer-superblock-tape!
  verify-multilayer-superblock-tape
  recertify-multilayer-superblock-policy!
  make-multilayer-superblock-stitcher-iface
  MultiLayerSuperblockStitcherFeatureExports
  EnableMultiLayerSuperblockStitcherFeature)

(declare (block) (standard-bindings) (extended-bindings))

(def +mls-magic-u32+        #x4D4C5354) ;; 'MLST'
(def +mls-slice-exit-tag+   #x534C4558) ;; 'SLEX'
(def +mls-mask-u60+         #x0FFFFFFFFFFFFFFF)
(def +mls-seed-u60+         #x04D4C5354544150) ;; 'MLSTTAP'
(def +mls-descriptor-words+ 32)
(def +mls-descriptor-bytes+ 256)
(def +mls-record-bytes+     256)

(.def (MultiLayerSuperblockStitcherProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:                  'kernel-multilayer-superblock-command-tape-stitcher
  implementation-name:           'zero-bounce-1cb-multilayer-superblock-gpu-tape-stitcher
  zero-ulp-exact?:               #t
  descriptor-words:              32
  descriptor-bytes:              256
  command-buffers-cap:           1
  max-interlayer-host-bounces:   0
  max-host-sync-barriers:        0
  max-interstage-spill-bytes:    0
  min-stitched-layers:           2
  max-stitched-layers:           32
  default-sram-cap-bytes:        262144
  min-sram-headroom-bytes:       4096
  single-cb-commit-us:           18
  per-stage-kernel-us:           12
  per-op-cb-launch-tax-us:       38
  uncoalesced-ops-per-layer:     8
  proof-full-mask:               #b11111
  proof-mls-touch:               #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype MultiLayerSuperblockStitcherProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m descriptor-words) :fixnum) +mls-descriptor-words+)
           (fx= (:- (.@ m descriptor-bytes) :fixnum) +mls-descriptor-bytes+)
           (fx= (:- (.@ m command-buffers-cap) :fixnum) 1)
           (fx= (:- (.@ m max-interlayer-host-bounces) :fixnum) 0)
           (fx= (:- (.@ m max-host-sync-barriers) :fixnum) 0)
           (fx= (:- (.@ m max-interstage-spill-bytes) :fixnum) 0)))))

(force-object MultiLayerSuperblockStitcherProto.)

(def +mls-tel-slots+
  '((multilayer-tapes-stitched . 0) (stitched-records-packed . 1)
    (interlayer-bounce-rejects . 2) (missing-slice-exit-rejects . 3)
    (unverified-layer-rejects . 4) (verifications-ok . 5)
    (fail-closed-rejects . 6) (selective-policy-recerts . 7)))

(def default-multilayer-superblock-stitcher-telemetry-sink
  (make-still-telemetry-sink
    8 '(mls-stitched mls-recs mls-bnc-rej mls-flsh-rej
        mls-lyr-rej mls-ver-ok mls-rej mls-recert)))

(def (%mls-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-multilayer-superblock-stitcher-telemetry-sink slot delta))
  (void))

(def (%mls-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-multilayer-superblock-stitcher-telemetry-sink slot))) s))

(def (reset-multilayer-superblock-stitcher-metrics!) => :void
  (telemetry-sink-reset! default-multilayer-superblock-stitcher-telemetry-sink) (void))

(def (multilayer-superblock-stitcher-metrics) => :list
  (map (lambda (p) (cons (car p) (%mls-tel-ref (cdr p)))) +mls-tel-slots+))

(def (%mls-rotl60 (x : :integer) (k : :fixnum)) => :integer
  (let ((v (bitwise-and x +mls-mask-u60+)))
    (bitwise-and
      (bitwise-ior (arithmetic-shift v k) (arithmetic-shift v (fx- k 60)))
      +mls-mask-u60+)))

(def (%mls-compute-seal-u60 (buf : :u64vector)) => :integer
  (let lp ((i 0) (acc +mls-seed-u60+))
    (if (fx>= i 31)
      (bitwise-and acc +mls-mask-u60+)
      (let* ((w   (bitwise-and (u64vector-ref buf i) +mls-mask-u60+))
             (rot (%mls-rotl60 acc (fx+ 1 (fxmodulo i 19))))
             (mix (bitwise-xor rot w (bitwise-and (fx* (fx+ i 11) 2654435761) +mls-mask-u60+))))
        (lp (fx+ i 1) (bitwise-and mix +mls-mask-u60+))))))

(def (%mls-digest-tape-u60 (tape : :u8vector)) => :integer
  (let ((n (u8vector-length tape)))
    (let lp ((i 0) (acc #x031415926535897))
      (if (fx>= i n)
        (bitwise-and acc +mls-mask-u60+)
        (let* ((b   (u8vector-ref tape i))
               (rot (%mls-rotl60 acc (fx+ 1 (fxmodulo i 13))))
               (mix (bitwise-xor rot (fx+ (fx* b 1315423911) i))))
          (lp (fx+ i 1) (bitwise-and mix +mls-mask-u60+)))))))

(def (%mls-chain-layers-u60 (plans : :list)) => :integer
  (let lp ((xs plans) (idx 0) (acc #x027182818284590))
    (if (null? xs)
      (bitwise-and acc +mls-mask-u60+)
      (let* ((pl  (:- (car xs) stb-t.superblock-command-tape-plan))
             (s   (stb-t.superblock-command-tape-plan-seal-u60 pl))
             (d   (stb-t.superblock-command-tape-plan-tape-digest-u60 pl))
             (rot (%mls-rotl60 acc (fx+ 1 (fxmodulo idx 17))))
             (mix (bitwise-xor rot s (%mls-rotl60 d 7) (fx* (fx+ idx 3) 40503))))
        (lp (cdr xs) (fx+ idx 1) (bitwise-and mix +mls-mask-u60+))))))

(def (%mls-tape-well-formed? (tape : :u8vector) (n-layers : :fixnum)) => :boolean
  (let ((expected-recs (fx+ (fx* 2 n-layers) 1)))
    (and (fx>= n-layers 2)
         (fx= (u8vector-length tape) (fx* expected-recs +mls-record-bytes+))
         (let lp ((l 0))
           (if (fx>= l n-layers)
             (let ((term-off (fx* (fx* 2 n-layers) +mls-record-bytes+)))
               (and (fx= (u8-ref-u32-le tape term-off) 0)
                    (fx= (u8-ref-u32-le tape (fx+ term-off 4)) 299)))
             (let ((off0 (fx* (fx* 2 l) +mls-record-bytes+))
                   (off1 (fx* (fx+ (fx* 2 l) 1) +mls-record-bytes+)))
               (and (fx= (u8-ref-u32-le tape off0) 0)
                    (fx= (u8-ref-u32-le tape (fx+ off0 4)) 201)
                    (fx= (u8-ref-u32-le tape off1) 0)
                    (fx= (u8-ref-u32-le tape (fx+ off1 4)) 202)
                    (lp (fx+ l 1)))))))))

(def (%backend->code (b : :symbol)) => :fixnum
  (case b ((metal apple-uma) 1) ((ascend npu-ascend) 3) (else 2)))

(def (%rejected-mls (verdict : :symbol) (backend : :symbol) (wdom : :fixnum)
                    (re : :fixnum) (dep : :fixnum) (cap-b : :fixnum))
  (%mls-tel! 6 1)
  (make-multilayer-superblock-tape-plan
    #f verdict backend 'rejected-substrate wdom re dep
    0 0 0 0 0 0 #f 0 0 0 cap-b #f #f 0 0 0 0 1.0
    (make-u8vector 0 0) (make-u64vector +mls-descriptor-words+ 0) 0))

(def (stitch-multilayer-superblock-tape!
       (ring : command-ring)
       (backend : :symbol)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       (layer-plans : :list)
       hardware-sram-cap-bytes: (sram-cap #f)
       requested-command-buffers: (req-cbs : :fixnum := 1)
       requested-interlayer-bounces: (req-bounces : :fixnum := 0)
       requested-sync-barriers: (req-bars : :fixnum := 0)
       requested-interstage-spill-bytes: (req-spill : :fixnum := 0)
       emit-slice-exit-flush?: (slice-flush? : :boolean := #t)
       zero-ulp-batch-invariant?: (batch-inv? : :boolean := #t)
       proto: (proto MultiLayerSuperblockStitcherProto.))
  => multilayer-superblock-tape-plan
  (let* ((re     (ring-current-epoch ring))
         (cap-b  (if (and (fixnum? sram-cap) (fx> sram-cap 0))
                   (:- sram-cap :fixnum)
                   (:- (.@ proto default-sram-cap-bytes) :fixnum)))
         (hdrm   (:- (.@ proto min-sram-headroom-bytes) :fixnum))
         (min-l  (:- (.@ proto min-stitched-layers) :fixnum))
         (max-l  (:- (.@ proto max-stitched-layers) :fixnum))
         (ch     (resolve-backend-shannon-channel backend))
         (sub-id (:- (.@ ch substrate-id) :symbol))
         (nl     (if (list? layer-plans) (length layer-plans) 0))
         (all-ok? (and (list? layer-plans)
                       (fx>= nl min-l)
                       (fx<= nl max-l)
                       (let lp ((xs layer-plans))
                         (if (null? xs) #t
                           (let ((p (car xs)))
                             (and (stb-t.superblock-command-tape-plan? p)
                                  (eq? (stb-t.superblock-command-tape-plan-backend p) backend)
                                  (stb.verify-superblock-command-tape
                                    p ring wave-domain min-dred-epoch)
                                  (lp (cdr xs)))))))))
    (cond
      ((or (not (list? layer-plans)) (fx< nl min-l) (fx> nl max-l))
       (%rejected-mls 'rejected-invalid-layer-count backend wave-domain re min-dred-epoch cap-b))
      ((not all-ok?)
       (%mls-tel! 4 1)
       (%rejected-mls 'rejected-unverified-layer-tape backend wave-domain re min-dred-epoch cap-b))
      ((not (fx= req-cbs 1))
       (%rejected-mls 'rejected-multi-cb-split backend wave-domain re min-dred-epoch cap-b))
      ((not (fx= req-bounces 0))
       (%mls-tel! 2 1)
       (%rejected-mls 'rejected-interlayer-host-bounce backend wave-domain re min-dred-epoch cap-b))
      ((not (fx= req-bars 0))
       (%rejected-mls 'rejected-host-sync-barrier-leak backend wave-domain re min-dred-epoch cap-b))
      ((not (fx= req-spill 0))
       (%rejected-mls 'rejected-interstage-hbm-spill backend wave-domain re min-dred-epoch cap-b))
      ((not slice-flush?)
       (%mls-tel! 3 1)
       (%rejected-mls 'rejected-missing-slice-exit-flush backend wave-domain re min-dred-epoch cap-b))
      ((not batch-inv?)
       (%rejected-mls 'rejected-batch-reduction-drift backend wave-domain re min-dred-epoch cap-b))
      (else
       (let* ((first-p (:- (car layer-plans) stb-t.superblock-command-tape-plan))
              (rows    (stb-t.superblock-command-tape-plan-emitted-rows first-p))
              (dep     (let lp ((xs layer-plans) (acc min-dred-epoch))
                         (if (null? xs) acc
                           (lp (cdr xs)
                               (fxmax acc (stb-t.superblock-command-tape-plan-dred-epoch (car xs)))))))
              (pk-sram (let lp ((xs layer-plans) (mx 0))
                         (if (null? xs) mx
                           (lp (cdr xs)
                               (fxmax mx (stb-t.superblock-command-tape-plan-required-sram-bytes (car xs))))))))
         (if (fx> (fx+ pk-sram hdrm) cap-b)
           (%rejected-mls 'rejected-sram-budget-overflow backend wave-domain re dep cap-b)
           (let* ((n-recs  (fx+ (fx* 2 nl) 1))
                  (n-bytes (fx* n-recs +mls-record-bytes+))
                  (tape    (make-u8vector n-bytes 0)))
             (let lp ((xs layer-plans) (l 0))
               (when (pair? xs)
                 (let* ((pl   (:- (car xs) stb-t.superblock-command-tape-plan))
                        (lsr  (stb-t.superblock-command-tape-plan-required-sram-bytes pl))
                        (lsl  (fxand (stb-t.superblock-command-tape-plan-seal-u60 pl) #xFFFFFFFF)))
                   ;; Layer l Stage A: Super32 MSB-First Layer Bitplane Gather & PreNorm into resident bh slot
                   (tape-pack-dispatch! GpuTapeOps. tape (fx* 2 l) 0 201 rows 1 1 32 1 1
                     '((0 1 0) (1 2 0) (2 3 0))
                     (list (list 3 (u32s->u8v-le (list l rows wave-domain lsl)))))
                   ;; Layer l Stage B: Resident Trunk Superblock Wave (0 host bounces, 0B HBM spill)
                   (tape-pack-dispatch! GpuTapeOps. tape (fx+ (fx* 2 l) 1) 0 202 rows 4 1 32 4 1
                     '((0 3 0) (1 4 0) (2 3 0))
                     (list (list 3 (u32s->u8v-le (list l rows lsr 0)))))
                   (lp (cdr xs) (fx+ l 1)))))
             ;; Single Terminal Slice-Exit VocabQuotient Centroid+Residual Epilogue Flush Record
             (tape-pack-dispatch! GpuTapeOps. tape (fx* 2 nl) 0 299 rows 1 1 128 1 1
               '((0 3 0) (1 6 0) (2 7 0))
               (list (list 3 (u32s->u8v-le (list nl rows +mls-slice-exit-tag+ dep)))))
             (let* ((lcdig   (%mls-chain-layers-u60 layer-plans))
                    (tdig    (%mls-digest-tape-u60 tape))
                    (cb1-us  (fx+ (:- (.@ proto single-cb-commit-us) :fixnum)
                                  (fx* n-recs (:- (.@ proto per-stage-kernel-us) :fixnum))))
                    (n-ops   (:- (.@ proto uncoalesced-ops-per-layer) :fixnum))
                    (mcb-us  (fx* nl n-ops
                                  (fx+ (:- (.@ proto per-op-cb-launch-tax-us) :fixnum)
                                       (:- (.@ proto per-stage-kernel-us) :fixnum))))
                    (gain    (fl/ (exact->inexact mcb-us) (exact->inexact (fxmax 1 cb1-us))))
                    (buf     (make-u64vector +mls-descriptor-words+ 0)))
               (u64vector-set! buf 0 +mls-magic-u32+)
               (u64vector-set! buf 1 (%backend->code backend))
               (u64vector-set! buf 2 wave-domain)
               (u64vector-set! buf 3 re)
               (u64vector-set! buf 4 dep)
               (u64vector-set! buf 5 nl)
               (u64vector-set! buf 6 rows)
               (u64vector-set! buf 7 1) ;; command-buffers-emitted == 1
               (u64vector-set! buf 8 0) ;; interlayer-host-bounces == 0
               (u64vector-set! buf 9 0) ;; host-sync-barriers == 0
               (u64vector-set! buf 10 0) ;; interstage-hbm-spill-bytes == 0
               (u64vector-set! buf 11 1) ;; slice-exit-flush-emitted? == #t
               (u64vector-set! buf 12 n-recs)
               (u64vector-set! buf 13 n-bytes)
               (u64vector-set! buf 14 pk-sram)
               (u64vector-set! buf 15 cap-b)
               (u64vector-set! buf 16 lcdig)
               (u64vector-set! buf 17 tdig)
               (u64vector-set! buf 18 cb1-us)
               (u64vector-set! buf 19 mcb-us)
               (u64vector-set! buf 20 1) ;; zero-ulp-batch-invariant? == #t
               (let ((seal (%mls-compute-seal-u60 buf)))
                 (u64vector-set! buf 31 seal)
                 (ring-enqueue! ring +mls-magic-u32+ wave-domain (fxand seal #xFFFFFF))
                 (%mls-tel! 0 1)
                 (%mls-tel! 1 n-recs)
                 (make-multilayer-superblock-tape-plan
                   #t 'admitted-1cb-multilayer-superblock-tape
                   backend sub-id wave-domain re dep nl rows
                   1 0 0 0 #t n-recs n-bytes
                   pk-sram cap-b #t #t lcdig tdig
                   cb1-us mcb-us gain tape buf seal))))))))))

(def (verify-multilayer-superblock-tape (plan : multilayer-superblock-tape-plan)
                                        (ring : command-ring)
                                        (expected-domain : :fixnum)
                                        (min-dred-epoch : :fixnum)) => :boolean
  (let* ((buf  (multilayer-superblock-tape-plan-descriptor-u64 plan))
         (tape (multilayer-superblock-tape-plan-tape-u8 plan))
         (nl   (multilayer-superblock-tape-plan-stitched-layers plan))
         (re   (ring-current-epoch ring))
         (ok?  (and (multilayer-superblock-tape-plan-admitted? plan)
                    (u64vector? buf) (fx= (u64vector-length buf) +mls-descriptor-words+)
                    (u8vector? tape) (%mls-tape-well-formed? tape nl)
                    (fx= (u64vector-ref buf 0) +mls-magic-u32+)
                    (fx= (u64vector-ref buf 2) expected-domain)
                    (fx= (multilayer-superblock-tape-plan-wave-domain plan) expected-domain)
                    (fx= (u64vector-ref buf 3) re)
                    (fx= (multilayer-superblock-tape-plan-ring-epoch plan) re)
                    (fx>= (u64vector-ref buf 4) min-dred-epoch)
                    (fx>= (multilayer-superblock-tape-plan-dred-epoch plan) min-dred-epoch)
                    (fx= (u64vector-ref buf 5) nl)
                    (fx= (u64vector-ref buf 7) 1)
                    (fx= (multilayer-superblock-tape-plan-command-buffers-emitted plan) 1)
                    (fx= (u64vector-ref buf 8) 0)
                    (fx= (multilayer-superblock-tape-plan-interlayer-host-bounces plan) 0)
                    (fx= (u64vector-ref buf 9) 0)
                    (fx= (multilayer-superblock-tape-plan-host-sync-barriers plan) 0)
                    (fx= (u64vector-ref buf 10) 0)
                    (fx= (multilayer-superblock-tape-plan-interstage-hbm-spill-bytes plan) 0)
                    (fx= (u64vector-ref buf 11) 1)
                    (multilayer-superblock-tape-plan-slice-exit-flush-emitted? plan)
                    (multilayer-superblock-tape-plan-sram-within-budget? plan)
                    (fx<= (u64vector-ref buf 14) (u64vector-ref buf 15))
                    (fx= (u64vector-ref buf 20) 1)
                    (multilayer-superblock-tape-plan-zero-ulp-batch-invariant? plan)
                    (fx< (multilayer-superblock-tape-plan-stitched-1cb-cost-us plan)
                         (multilayer-superblock-tape-plan-per-layer-multi-cb-cost-us plan))
                    (= (u64vector-ref buf 17) (multilayer-superblock-tape-plan-tape-digest-u60 plan))
                    (= (%mls-digest-tape-u60 tape) (multilayer-superblock-tape-plan-tape-digest-u60 plan))
                    (= (u64vector-ref buf 31) (multilayer-superblock-tape-plan-seal-u60 plan))
                    (= (%mls-compute-seal-u60 buf) (multilayer-superblock-tape-plan-seal-u60 plan)))))
    (if ok? (%mls-tel! 5 1) (%mls-tel! 6 1))
    ok?))

(def (recertify-multilayer-superblock-policy!
       obl-handle (new-sram-cap-bytes : :fixnum) (new-max-cbs : :fixnum) (new-max-bounces : :fixnum)
       proto: (proto MultiLayerSuperblockStitcherProto.))
  (let ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
        (touch     (:- (.@ proto proof-mls-touch) :fixnum)))
    (if (not (and (fx>= new-sram-cap-bytes 32768) (fx= new-max-cbs 1) (fx= new-max-bounces 0)))
      (begin (%mls-tel! 6 1) (values #f 0 0))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending)))))
        (%mls-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))

(defstruct multilayer-superblock-stitcher-feature-impl () transparent: #t final: #t)
(defmethod {stitch-multilayer-superblock-tape! multilayer-superblock-stitcher-feature-impl}
  (lambda (_self ring backend wave-domain min-dred-epoch layer-plans)
    (stitch-multilayer-superblock-tape! ring backend wave-domain min-dred-epoch layer-plans)))
(defmethod {verify-multilayer-superblock-tape multilayer-superblock-stitcher-feature-impl}
  (lambda (_self stitched ring expected-domain min-dred-epoch)
    (verify-multilayer-superblock-tape stitched ring expected-domain min-dred-epoch)))
(defmethod {recertify-multilayer-superblock-policy! multilayer-superblock-stitcher-feature-impl}
  (lambda (_self obl-handle new-sram-cap-bytes new-max-cbs new-max-bounces)
    (recertify-multilayer-superblock-policy! obl-handle new-sram-cap-bytes new-max-cbs new-max-bounces)))
(def (make-multilayer-superblock-stitcher-iface)
  (MultiLayerSuperblockStitcherFeatureIface (make-multilayer-superblock-stitcher-feature-impl)))

(def MultiLayerSuperblockStitcherFeatureExports
  (.o (feature := 'multi-layer-superblock-stitcher-feature)
      (implementation := 'zero-bounce-1cb-multilayer-superblock-gpu-tape-stitcher)
      (library := 'tao3k/kontinuum/kernel/bitplane-dma/features/multi-layer-superblock-stitcher/interface)
      (multi-layer-superblock-stitcher-iface := (make-multilayer-superblock-stitcher-iface))
      (MultiLayerSuperblockStitcherProto. := MultiLayerSuperblockStitcherProto.)
      (stitch-multilayer-superblock-tape! := stitch-multilayer-superblock-tape!)
      (verify-multilayer-superblock-tape := verify-multilayer-superblock-tape)
      (recertify-multilayer-superblock-policy! := recertify-multilayer-superblock-policy!)))

(def (EnableMultiLayerSuperblockStitcherFeature (inherited :~ object?))
  (.o (:: self inherited)
      (multi-layer-superblock-stitcher := MultiLayerSuperblockStitcherFeatureExports)))
