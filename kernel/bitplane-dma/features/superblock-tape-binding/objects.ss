;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/objects
;;; Feature:   `(bitplane-dma +superblock-tape-binding)` — Zero-Copy Descriptor-to-`1-CB`
;;;            `GpuTapeOps.` Superblock Command-Tape Compiler (`< 400 LOC`,
;;;            `KERNEL_IMPORTS_HIGHER == 0`, canonical POO objects directly in `objects.ss`).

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
        (prefix-in "../wavefront-epilogue-lowering/types.ss" wfl-t.)
        (prefix-in "../wavefront-epilogue-lowering/wavefront-lowering.ss" wfl.)
        (prefix-in "../spec-tree-wave-lowering/types.ss" stw-t.)
        (prefix-in "../spec-tree-wave-lowering/objects.ss" stw.)
        "./types.ss")

(export
  SuperblockTapeBridgeProto.
  default-superblock-tape-binding-telemetry-sink
  superblock-tape-binding-metrics
  reset-superblock-tape-binding-metrics!
  compile-superblock-command-tape!
  verify-superblock-command-tape
  recertify-superblock-tape-policy!
  make-superblock-tape-binding-iface
  SuperblockTapeBridgeFeatureExports
  EnableSuperblockTapeBridgeFeature)

(declare (block) (standard-bindings) (extended-bindings))

(def +stb-magic-u32+        #x53425442) ;; 'SBTB'
(def +stb-mask-u60+         #x0FFFFFFFFFFFFFFF)
(def +stb-seed-u60+         #x053425442544150) ;; 'SBTBTAP'
(def +stb-descriptor-words+ 32)
(def +stb-descriptor-bytes+ 256)
(def +stb-tape-records+     3)
(def +stb-record-bytes+     256)
(def +stb-tape-bytes+       768)

(.def (SuperblockTapeBridgeProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:                'kernel-superblock-command-tape-bridge
  implementation-name:         'zero-barrier-1cb-superblock-gpu-tape-bridge
  zero-ulp-exact?:             #t
  descriptor-words:            32
  descriptor-bytes:            256
  command-buffers-cap:         1
  max-host-sync-barriers:      0
  max-interstage-spill-bytes:  0
  default-sram-cap-bytes:      262144
  min-sram-headroom-bytes:     4096
  single-cb-commit-us:         18
  per-stage-kernel-us:         14
  per-op-cb-launch-tax-us:     36
  uncoalesced-ops-per-layer:   8
  proof-full-mask:             #b11111
  proof-stb-touch:             #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype SuperblockTapeBridgeProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m descriptor-words) :fixnum) +stb-descriptor-words+)
           (fx= (:- (.@ m descriptor-bytes) :fixnum) +stb-descriptor-bytes+)
           (fx= (:- (.@ m command-buffers-cap) :fixnum) 1)
           (fx= (:- (.@ m max-host-sync-barriers) :fixnum) 0)
           (fx= (:- (.@ m max-interstage-spill-bytes) :fixnum) 0)))))

(force-object SuperblockTapeBridgeProto.)

(def +stb-tel-slots+
  '((tapes-compiled . 0) (dispatch-records-packed . 1) (multi-cb-rejects . 2)
    (barrier-leak-rejects . 3) (source-frame-rejects . 4)
    (verifications-ok . 5) (fail-closed-rejects . 6) (selective-policy-recerts . 7)))

(def default-superblock-tape-binding-telemetry-sink
  (make-still-telemetry-sink
    8 '(stb-compiled stb-recs stb-mcb-rej stb-bar-rej
        stb-src-rej stb-ver-ok stb-rej stb-recert)))

(def (%stb-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-superblock-tape-binding-telemetry-sink slot delta))
  (void))

(def (%stb-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-superblock-tape-binding-telemetry-sink slot))) s))

(def (reset-superblock-tape-binding-metrics!) => :void
  (telemetry-sink-reset! default-superblock-tape-binding-telemetry-sink) (void))

(def (superblock-tape-binding-metrics) => :list
  (map (lambda (p) (cons (car p) (%stb-tel-ref (cdr p)))) +stb-tel-slots+))

(def (%stb-rotl60 (x : :integer) (k : :fixnum)) => :integer
  (let ((v (bitwise-and x +stb-mask-u60+)))
    (bitwise-and
      (bitwise-ior (arithmetic-shift v k) (arithmetic-shift v (fx- k 60)))
      +stb-mask-u60+)))

(def (%stb-compute-seal-u60 (buf : :u64vector)) => :integer
  (let lp ((i 0) (acc +stb-seed-u60+))
    (if (fx>= i 31)
      (bitwise-and acc +stb-mask-u60+)
      (let* ((w   (bitwise-and (u64vector-ref buf i) +stb-mask-u60+))
             (rot (%stb-rotl60 acc (fx+ 1 (fxmodulo i 17))))
             (mix (bitwise-xor rot w (bitwise-and (fx* (fx+ i 7) 2654435761) +stb-mask-u60+))))
        (lp (fx+ i 1) (bitwise-and mix +stb-mask-u60+))))))

(def (%stb-digest-tape-u60 (tape : :u8vector)) => :integer
  (let ((n (u8vector-length tape)))
    (let lp ((i 0) (acc #x0243F6A8885A308))
      (if (fx>= i n)
        (bitwise-and acc +stb-mask-u60+)
        (let* ((b   (u8vector-ref tape i))
               (rot (%stb-rotl60 acc (fx+ 1 (fxmodulo i 13))))
               (mix (bitwise-xor rot (fx+ (fx* b 1315423911) i))))
          (lp (fx+ i 1) (bitwise-and mix +stb-mask-u60+)))))))

(def (%stb-tape-zero-barriers? (tape : :u8vector)) => :boolean
  (and (fx= (u8vector-length tape) +stb-tape-bytes+)
       (let lp ((r 0))
         (if (fx>= r +stb-tape-records+) #t
           ;; Kind == 0 is direct compute dispatch; barrier opcode (> 0) is forbidden in 1-CB resident tape.
           (and (fx= (u8-ref-u32-le tape (fx* r +stb-record-bytes+)) 0)
                (fx= (u8-ref-u32-le tape (fx+ (fx* r +stb-record-bytes+) 4)) (fx+ 101 r))
                (lp (fx+ r 1)))))))

(def (%backend->code (b : :symbol)) => :fixnum
  (case b ((metal apple-uma) 1) ((ascend npu-ascend) 3) (else 2)))

(def (%rejected-tape (verdict : :symbol) (backend : :symbol) (wdom : :fixnum)
                     (re : :fixnum) (dep : :fixnum) (cap-b : :fixnum))
  (%stb-tel! 6 1)
  (make-superblock-command-tape-plan
    #f verdict backend 'rejected-substrate wdom re dep
    0 0 0 0 0 0 0 cap-b #f #f 0 0 0 0 0 1.0
    (make-u8vector 0 0) (make-u64vector +stb-descriptor-words+ 0) 0))

(def (compile-superblock-command-tape!
       (ring : command-ring)
       (backend : :symbol)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       (wf-frame : :t)
       (stw-frame-opt : :t)
       hardware-sram-cap-bytes: (sram-cap #f)
       requested-command-buffers: (req-cbs : :fixnum := 1)
       requested-sync-barriers: (req-bars : :fixnum := 0)
       requested-interstage-spill-bytes: (req-spill : :fixnum := 0)
       zero-ulp-batch-invariant?: (batch-inv? : :boolean := #t)
       proto: (proto SuperblockTapeBridgeProto.))
  => superblock-command-tape-plan
  (let* ((re     (ring-current-epoch ring))
         (cap-b  (if (and (fixnum? sram-cap) (fx> sram-cap 0))
                   (:- sram-cap :fixnum)
                   (:- (.@ proto default-sram-cap-bytes) :fixnum)))
         (hdrm   (:- (.@ proto min-sram-headroom-bytes) :fixnum))
         (ch     (resolve-backend-shannon-channel backend))
         (sub-id (:- (.@ ch substrate-id) :symbol))
         (wf-ok? (and (wfl-t.wavefront-epilogue-frame? wf-frame)
                      (eq? (wfl-t.wavefront-epilogue-frame-backend wf-frame) backend)
                      (wfl.verify-wavefront-epilogue-frame
                        wf-frame ring wave-domain min-dred-epoch)))
         (stw-ok? (if (not stw-frame-opt) #t
                    (and (stw-t.spec-tree-wave-frame? stw-frame-opt)
                         (eq? (stw-t.spec-tree-wave-frame-backend stw-frame-opt) backend)
                         (stw.verify-spec-tree-wave-frame
                           stw-frame-opt ring wave-domain min-dred-epoch)))))
    (cond
      ((or (not wf-ok?) (not stw-ok?))
       (%stb-tel! 4 1)
       (%rejected-tape 'rejected-unverified-source-frame backend wave-domain re min-dred-epoch cap-b))
      ((not (fx= req-cbs 1))
       (%stb-tel! 2 1)
       (%rejected-tape 'rejected-multi-cb-split backend wave-domain re min-dred-epoch cap-b))
      ((not (fx= req-bars 0))
       (%stb-tel! 3 1)
       (%rejected-tape 'rejected-host-sync-barrier-leak backend wave-domain re min-dred-epoch cap-b))
      ((not (fx= req-spill 0))
       (%rejected-tape 'rejected-interstage-hbm-spill backend wave-domain re min-dred-epoch cap-b))
      ((not batch-inv?)
       (%rejected-tape 'rejected-batch-reduction-drift backend wave-domain re min-dred-epoch cap-b))
      (else
       (let* ((rows    (if stw-frame-opt
                         (stw-t.spec-tree-wave-frame-emitted-branches stw-frame-opt)
                         (fxmax 1 (wfl-t.wavefront-epilogue-frame-active-m-rows wf-frame))))
              (req-sr  (if stw-frame-opt
                         (stw-t.spec-tree-wave-frame-required-sram-bytes stw-frame-opt)
                         (wfl-t.wavefront-epilogue-frame-required-sram-bytes wf-frame)))
              (dep     (if stw-frame-opt
                         (stw-t.spec-tree-wave-frame-dred-epoch stw-frame-opt)
                         (wfl-t.wavefront-epilogue-frame-dred-epoch wf-frame)))
              (wfl-sl  (wfl-t.wavefront-epilogue-frame-seal-u60 wf-frame))
              (stw-sl  (if stw-frame-opt (stw-t.spec-tree-wave-frame-seal-u60 stw-frame-opt) 0)))
         (if (fx> (fx+ req-sr hdrm) cap-b)
           (%rejected-tape 'rejected-sram-budget-overflow backend wave-domain re dep cap-b)
           (let ((tape (make-u8vector +stb-tape-bytes+ 0)))
             ;; Stage 0: Super32 MSB-First Bitplane Scatter-Gather & PreNorm QKV into UMA/SRAM slot
             (tape-pack-dispatch! GpuTapeOps. tape 0 0 101 rows 1 1 32 1 1
               '((0 1 0) (1 2 0) (2 3 0))
               (list (list 3 (u32s->u8v-le (list rows wave-domain dep 1)))))
             ;; Stage 1: Weight-Shared Resident Trunk Superblock Wave (0 host barriers, 0B spill)
             (tape-pack-dispatch! GpuTapeOps. tape 1 0 102 rows 4 1 32 4 1
               '((0 3 0) (1 4 0) (2 5 0))
               (list (list 3 (u32s->u8v-le (list rows req-sr 0 1)))))
             ;; Stage 2: VocabQuotient Centroid Prune + Exact Hot-Residual Epilogue
             (tape-pack-dispatch! GpuTapeOps. tape 2 0 103 rows 1 1 128 1 1
               '((0 5 0) (1 6 0) (2 7 0))
               (list (list 3 (u32s->u8v-le (list rows 128 8 16)))))
             (let* ((tdig    (%stb-digest-tape-u60 tape))
                    (cb1-us  (fx+ (:- (.@ proto single-cb-commit-us) :fixnum)
                                  (fx* +stb-tape-records+ (:- (.@ proto per-stage-kernel-us) :fixnum))))
                    (n-ops   (:- (.@ proto uncoalesced-ops-per-layer) :fixnum))
                    (mcb-us  (fx* n-ops (fx+ (:- (.@ proto per-op-cb-launch-tax-us) :fixnum)
                                             (:- (.@ proto per-stage-kernel-us) :fixnum))))
                    (gain    (fl/ (exact->inexact mcb-us) (exact->inexact (fxmax 1 cb1-us))))
                    (buf     (make-u64vector +stb-descriptor-words+ 0)))
               (u64vector-set! buf 0 +stb-magic-u32+)
               (u64vector-set! buf 1 (%backend->code backend))
               (u64vector-set! buf 2 wave-domain)
               (u64vector-set! buf 3 re)
               (u64vector-set! buf 4 dep)
               (u64vector-set! buf 5 rows)
               (u64vector-set! buf 6 1) ;; command-buffers-emitted == 1
               (u64vector-set! buf 7 0) ;; host-sync-barriers == 0
               (u64vector-set! buf 8 0) ;; interstage-hbm-spill-bytes == 0
               (u64vector-set! buf 9 +stb-tape-records+)
               (u64vector-set! buf 10 +stb-tape-bytes+)
               (u64vector-set! buf 11 req-sr)
               (u64vector-set! buf 12 cap-b)
               (u64vector-set! buf 13 wfl-sl)
               (u64vector-set! buf 14 stw-sl)
               (u64vector-set! buf 15 tdig)
               (u64vector-set! buf 16 cb1-us)
               (u64vector-set! buf 17 mcb-us)
               (u64vector-set! buf 18 1) ;; zero-ulp-batch-invariant? == #t
               (let ((seal (%stb-compute-seal-u60 buf)))
                 (u64vector-set! buf 31 seal)
                 (ring-enqueue! ring +stb-magic-u32+ wave-domain (fxand seal #xFFFFFF))
                 (%stb-tel! 0 1)
                 (%stb-tel! 1 +stb-tape-records+)
                 (make-superblock-command-tape-plan
                   #t 'admitted-1cb-superblock-command-tape
                   backend sub-id wave-domain re dep rows
                   1 0 0 +stb-tape-records+ +stb-tape-bytes+
                   req-sr cap-b #t #t wfl-sl stw-sl tdig
                   cb1-us mcb-us gain tape buf seal))))))))))

(def (verify-superblock-command-tape (plan : superblock-command-tape-plan)
                                     (ring : command-ring)
                                     (expected-domain : :fixnum)
                                     (min-dred-epoch : :fixnum)) => :boolean
  (let* ((buf  (superblock-command-tape-plan-descriptor-u64 plan))
         (tape (superblock-command-tape-plan-tape-u8 plan))
         (ok?  (and (superblock-command-tape-plan-admitted? plan)
                    (u64vector? buf)
                    (fx= (u64vector-length buf) +stb-descriptor-words+)
                    (u8vector? tape)
                    (%stb-tape-zero-barriers? tape)
                    (fx= (u64vector-ref buf 0) +stb-magic-u32+)
                    (fx= (u64vector-ref buf 2) expected-domain)
                    (fx= (superblock-command-tape-plan-wave-domain plan) expected-domain)
                    (fx= (u64vector-ref buf 3) (ring-current-epoch ring))
                    (fx= (superblock-command-tape-plan-ring-epoch plan) (ring-current-epoch ring))
                    (fx>= (u64vector-ref buf 4) min-dred-epoch)
                    (fx>= (superblock-command-tape-plan-dred-epoch plan) min-dred-epoch)
                    (fx= (u64vector-ref buf 6) 1)
                    (fx= (superblock-command-tape-plan-command-buffers-emitted plan) 1)
                    (fx= (u64vector-ref buf 7) 0)
                    (fx= (superblock-command-tape-plan-host-sync-barriers plan) 0)
                    (fx= (u64vector-ref buf 8) 0)
                    (fx= (superblock-command-tape-plan-interstage-hbm-spill-bytes plan) 0)
                    (superblock-command-tape-plan-sram-within-budget? plan)
                    (fx<= (u64vector-ref buf 11) (u64vector-ref buf 12))
                    (fx= (u64vector-ref buf 18) 1)
                    (superblock-command-tape-plan-zero-ulp-batch-invariant? plan)
                    (fx< (superblock-command-tape-plan-coalesced-cb-cost-us plan)
                         (superblock-command-tape-plan-per-op-multi-cb-cost-us plan))
                    (= (u64vector-ref buf 15) (superblock-command-tape-plan-tape-digest-u60 plan))
                    (= (%stb-digest-tape-u60 tape) (superblock-command-tape-plan-tape-digest-u60 plan))
                    (= (u64vector-ref buf 31) (superblock-command-tape-plan-seal-u60 plan))
                    (= (%stb-compute-seal-u60 buf) (superblock-command-tape-plan-seal-u60 plan)))))
    (if ok? (%stb-tel! 5 1) (%stb-tel! 6 1))
    ok?))

(def (recertify-superblock-tape-policy! obl-handle
                                        (new-sram-cap-bytes : :fixnum)
                                        (new-max-cbs : :fixnum)
                                        (new-max-barriers : :fixnum)
                                        proto: (proto SuperblockTapeBridgeProto.))
  (let* ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
         (touch     (:- (.@ proto proof-stb-touch) :fixnum))
         (safe?     (and (fx>= new-sram-cap-bytes 32768)
                         (fx= new-max-cbs 1)
                         (fx= new-max-barriers 0))))
    (if (not safe?)
      (begin (%stb-tel! 6 1) (values #f 0 0))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending)))))
        (%stb-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))

(defstruct superblock-tape-binding-feature-impl () transparent: #t final: #t)

(defmethod {compile-superblock-command-tape! superblock-tape-binding-feature-impl}
  (lambda (_self ring backend wave-domain min-dred-epoch wf-frame stw-frame-opt)
    (compile-superblock-command-tape! ring backend wave-domain min-dred-epoch wf-frame stw-frame-opt)))

(defmethod {verify-superblock-command-tape superblock-tape-binding-feature-impl}
  (lambda (_self plan ring expected-domain min-dred-epoch)
    (verify-superblock-command-tape plan ring expected-domain min-dred-epoch)))

(defmethod {recertify-superblock-tape-policy! superblock-tape-binding-feature-impl}
  (lambda (_self obl-handle new-sram-cap-bytes new-max-cbs new-max-barriers)
    (recertify-superblock-tape-policy! obl-handle new-sram-cap-bytes new-max-cbs new-max-barriers)))

(def (make-superblock-tape-binding-iface)
  (SuperblockTapeBridgeFeatureIface (make-superblock-tape-binding-feature-impl)))

(def SuperblockTapeBridgeFeatureExports
  (.o (feature := 'superblock-tape-binding-feature)
      (implementation := 'zero-barrier-1cb-superblock-gpu-tape-bridge)
      (library := 'tao3k/kontinuum/kernel/bitplane-dma/features/superblock-tape-binding/interface)
      (superblock-tape-binding-iface := (make-superblock-tape-binding-iface))
      (SuperblockTapeBridgeProto. := SuperblockTapeBridgeProto.)
      (compile-superblock-command-tape! := compile-superblock-command-tape!)
      (verify-superblock-command-tape := verify-superblock-command-tape)
      (recertify-superblock-tape-policy! := recertify-superblock-tape-policy!)))

(def (EnableSuperblockTapeBridgeFeature (inherited :~ object?))
  (.o (:: self inherited)
      (superblock-tape-binding := SuperblockTapeBridgeFeatureExports)))
