;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering
;;; Feature:   `(bitplane-dma +wavefront-epilogue-lowering)` — Unified Persistent Tri-Silicon
;;;            (`Metal 3 / CUDA / Ascend`) Wavefront Descriptor Lowering fusing `Super32`
;;;            Scatter-Gather DMA, optional Optical `CXL/UB` Chain, and Outward Cauchy-Schwarz
;;;            `LM-Head` Epilogue into one GF(2) `rotl60`-sealed `256B` frame (`< 400 LOC`,
;;;            `KERNEL_IMPORTS_HIGHER == 0`).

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
        (prefix-in "../super32-scatter-gather/scatter-gather-dma.ss" sg.)
        (prefix-in "../cxl-ub-chained-dma/chained-dma.ss" cxl.)
        (prefix-in "../vocab-centroid-epilogue/centroid-epilogue.ss" vce.)
        "./types.ss")

(export
  (import: "./types.ss")
  WavefrontEpilogueLoweringProto.
  default-wavefront-epilogue-lowering-telemetry-sink
  wavefront-epilogue-lowering-metrics
  reset-wavefront-epilogue-lowering-metrics!
  lower-persistent-wavefront-epilogue-frame!
  verify-wavefront-epilogue-frame
  recertify-wavefront-lowering-policy!
  make-wavefront-epilogue-lowering-iface)

(declare (block) (standard-bindings) (extended-bindings))

(def +wfl-magic-u32+        #x57464C50) ;; 'WFLP'
(def +wfl-mask-u60+         #x0FFFFFFFFFFFFFFF)
(def +wfl-seed-u60+         #x057464C4F574552) ;; 'WFLOWER'
(def +wfl-descriptor-words+ 32)
(def +wfl-descriptor-bytes+ 256)

(.def (WavefrontEpilogueLoweringProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:              'kernel-persistent-wavefront-epilogue-lowering
  implementation-name:       'persistent-tri-silicon-wavefront-epilogue-lowering
  zero-ulp-exact?:           #t
  descriptor-words:          32
  descriptor-bytes:          256
  max-interstage-spill-bytes: 0
  default-base-sram-bytes:   32768
  default-per-row-sram-bytes: 2048
  default-epilogue-sram-bytes: 16384
  default-sram-cap-bytes:    262144
  min-sram-headroom-bytes:   4096
  default-hidden-bytes:      8192
  proof-full-mask:           #b11111
  proof-wfl-touch:           #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype WavefrontEpilogueLoweringProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m descriptor-words) :fixnum) +wfl-descriptor-words+)
           (fx= (:- (.@ m descriptor-bytes) :fixnum) +wfl-descriptor-bytes+)
           (fx= (:- (.@ m max-interstage-spill-bytes) :fixnum) 0)
           (fx>= (:- (.@ m default-sram-cap-bytes) :fixnum) 32768)
           (fx>= (:- (.@ m min-sram-headroom-bytes) :fixnum) 1024)))))

(force-object WavefrontEpilogueLoweringProto.)

(def +wfl-tel-slots+
  '((frames-lowered . 0) (metal-frames . 1) (cuda-frames . 2) (ascend-frames . 3)
    (optical-coupled-frames . 4) (verifications-ok . 5) (fail-closed-rejects . 6)
    (selective-policy-recerts . 7)))

(def default-wavefront-epilogue-lowering-telemetry-sink
  (make-still-telemetry-sink
    8 '(wfl-lowered wfl-metal wfl-cuda wfl-ascend
        wfl-optical wfl-ver-ok wfl-rej wfl-recerts)))

(def (%wfl-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-wavefront-epilogue-lowering-telemetry-sink slot delta))
  (void))

(def (%wfl-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-wavefront-epilogue-lowering-telemetry-sink slot))) s))

(def (reset-wavefront-epilogue-lowering-metrics!) => :void
  (telemetry-sink-reset! default-wavefront-epilogue-lowering-telemetry-sink) (void))

(def (wavefront-epilogue-lowering-metrics) => :list
  (map (lambda (p) (cons (car p) (%wfl-tel-ref (cdr p)))) +wfl-tel-slots+))

(def (%wfl-rotl60 (x : :integer) (k : :fixnum)) => :integer
  (let ((v (bitwise-and x +wfl-mask-u60+)))
    (bitwise-and
      (bitwise-ior (arithmetic-shift v k) (arithmetic-shift v (fx- k 60)))
      +wfl-mask-u60+)))

(def (%wfl-compute-seal-u60 (buf : :u64vector)) => :integer
  (let lp ((i 0) (acc +wfl-seed-u60+))
    (if (fx>= i 31)
      (bitwise-and acc +wfl-mask-u60+)
      (let* ((w   (bitwise-and (u64vector-ref buf i) +wfl-mask-u60+))
             (rot (%wfl-rotl60 acc (fx+ 1 (fxmodulo i 17))))
             (mix (bitwise-xor rot w (bitwise-and (fx* (fx+ i 3) 2654435761) +wfl-mask-u60+))))
        (lp (fx+ i 1) (bitwise-and mix +wfl-mask-u60+))))))

(def (%backend->code (b : :symbol)) => :fixnum
  (case b
    ((metal apple-uma) 1)
    ((ascend npu-ascend) 3)
    (else 2)))

(def (%wave-path->code (wp : :symbol)) => :fixnum
  (if (eq? wp 'asymmetric-vector-or-amx) 1 2))

(def (%epilogue-mode->code (m : :symbol)) => :fixnum
  (case m
    ((hot-hit) 1)
    ((cold-cluster-escape) 2)
    ((dfa-zero-lmhead-coalesced) 3)
    (else 0)))

(def (%rejected-frame (verdict : :symbol) (backend : :symbol) (substrate : :symbol)
                      (wdom : :fixnum) (re : :fixnum) (de : :fixnum) (m : :fixnum)
                      (spill : :fixnum) (req-sram : :fixnum) (cap-sram : :fixnum))
  (%wfl-tel! 6 1)
  (make-wavefront-epilogue-frame
    #f verdict backend substrate 'rejected wdom re de m
    spill req-sram cap-sram (fx<= req-sram cap-sram)
    0 0 0 #f -1 'rejected 0 0 0 1.0 (make-u64vector +wfl-descriptor-words+ 0) 0))

(def (lower-persistent-wavefront-epilogue-frame!
       (ring : command-ring)
       (backend : :symbol)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       (active-m-rows : :fixnum)
       sg-pack
       vce-pack
       cxl-pack: (cxl-pack #f)
       cxl-pool-epoch-alist: (cxl-pool-epoch-alist '())
       hardware-sram-cap-bytes: (sram-cap #f)
       base-sram-bytes: (base-sram #f)
       per-row-sram-bytes: (per-row-sram #f)
       epilogue-sram-bytes: (epi-sram #f)
       min-headroom-bytes: (min-headroom #f)
       hidden-bytes: (hidden-bytes #f)
       requested-interstage-spill-bytes: (req-spill 0)
       proto: (proto WavefrontEpilogueLoweringProto.))
  (let* ((chan      (resolve-backend-shannon-channel backend))
         (sub-id    (:- (.@ chan substrate-id) :symbol))
         (re        (ring-current-epoch ring))
         (cap-b     (if (and (fixnum? sram-cap) (fx> sram-cap 0))
                      sram-cap (:- (.@ proto default-sram-cap-bytes) :fixnum)))
         (base-b    (if (and (fixnum? base-sram) (fx>= base-sram 0))
                      base-sram (:- (.@ proto default-base-sram-bytes) :fixnum)))
         (row-b     (if (and (fixnum? per-row-sram) (fx>= per-row-sram 0))
                      per-row-sram (:- (.@ proto default-per-row-sram-bytes) :fixnum)))
         (epi-b     (if (and (fixnum? epi-sram) (fx>= epi-sram 0))
                      epi-sram (:- (.@ proto default-epilogue-sram-bytes) :fixnum)))
         (head-b    (if (and (fixnum? min-headroom) (fx>= min-headroom 0))
                      min-headroom (:- (.@ proto min-sram-headroom-bytes) :fixnum)))
         (hid-b     (if (and (fixnum? hidden-bytes) (fx> hidden-bytes 0))
                      hidden-bytes (:- (.@ proto default-hidden-bytes) :fixnum)))
         (m-pos     (fxmax 1 active-m-rows))
         (req-sram  (fx+ base-b (fx* m-pos row-b) epi-b))
         (eff-cap   (fxmax 0 (fx- cap-b head-b)))
         (max-spill (:- (.@ proto max-interstage-spill-bytes) :fixnum)))
    (cond
      ((not (engine-contract-admissible? proto 'wavefront-epilogue-lowering))
       (%rejected-frame 'rejected-contract-inadmissible backend sub-id wave-domain re min-dred-epoch m-pos req-spill req-sram cap-b))
      ((or (not (fixnum? req-spill)) (fx> req-spill max-spill) (fx< req-spill 0))
       (%rejected-frame 'rejected-interstage-hbm-spill backend sub-id wave-domain re min-dred-epoch m-pos (if (fixnum? req-spill) req-spill -1) req-sram cap-b))
      ((fx> req-sram eff-cap)
       (%rejected-frame 'rejected-sram-budget-overflow backend sub-id wave-domain re min-dred-epoch m-pos 0 req-sram cap-b))
      ((or (not (sg.super32-sealed-dma-pack? sg-pack))
           (not (vce.vocab-epilogue-descriptor-pack? vce-pack))
           (not (sg.verify-sealed-dma-pack sg-pack ring wave-domain min-dred-epoch))
           (not (vce.verify-vocab-centroid-epilogue-pack vce-pack ring wave-domain min-dred-epoch)))
       (%rejected-frame 'rejected-unverified-source-descriptor backend sub-id wave-domain re min-dred-epoch m-pos 0 req-sram cap-b))
      ((or (not (eq? (sg.super32-sealed-dma-pack-backend sg-pack) backend))
           (not (eq? (vce.vocab-epilogue-descriptor-pack-backend vce-pack) backend))
           (and cxl-pack
                (or (not (cxl.cxl-ub-chained-dma-pack? cxl-pack))
                    (not (eq? (cxl.cxl-ub-chained-dma-pack-backend cxl-pack) backend)))))
       (%rejected-frame 'rejected-backend-mismatch backend sub-id wave-domain re min-dred-epoch m-pos 0 req-sram cap-b))
      ((and cxl-pack
            (not (cxl.verify-chained-cxl-ub-pack cxl-pack ring wave-domain min-dred-epoch cxl-pool-epoch-alist)))
       (%rejected-frame 'rejected-unverified-optical-chain backend sub-id wave-domain re min-dred-epoch m-pos 0 req-sram cap-b))
      ((not (and (sg.super32-sealed-dma-pack-zone0-pinned-preserved? sg-pack)
                 (vce.vocab-epilogue-descriptor-pack-zero-ulp-argmax-verified? vce-pack)))
       (%rejected-frame 'rejected-zero-ulp-or-zone0-violated backend sub-id wave-domain re min-dred-epoch m-pos 0 req-sram cap-b))
      (else
       (let* ((wpath     (let-values (((wp _cc _vc _mc)
                                         (.call chan route-post-shannon-compute-path m-pos)))
                           wp))
              (dred-ep   (fxmin (sg.super32-sealed-dma-pack-dred-epoch sg-pack)
                                (vce.vocab-epilogue-descriptor-pack-dred-epoch vce-pack)))
              (sg-seal   (bitwise-and (sg.super32-sealed-dma-pack-seal-digest-u64 sg-pack) +wfl-mask-u60+))
              (vce-seal  (bitwise-and (vce.vocab-epilogue-descriptor-pack-seal-u60 vce-pack) +wfl-mask-u60+))
              (cxl-seal  (if cxl-pack
                           (bitwise-and (cxl.cxl-ub-chained-dma-pack-terminal-chain-seal-u60 cxl-pack) +wfl-mask-u60+)
                           0))
              (sg-wire   (sg.super32-sealed-dma-pack-scatter-gather-dma-bytes sg-pack))
              (sg-dense  (sg.super32-sealed-dma-pack-dense-full-dma-bytes sg-pack))
              (cxl-wire  (if cxl-pack (cxl.cxl-ub-chained-dma-pack-chained-sg-bytes cxl-pack) 0))
              (cxl-dense (if cxl-pack (cxl.cxl-ub-chained-dma-pack-dense-remote-bytes cxl-pack) 0))
              (vce-wire  (vce.vocab-epilogue-descriptor-pack-epilogue-dram-bytes vce-pack))
              (vce-dense (vce.vocab-epilogue-descriptor-pack-dense-lmhead-bytes vce-pack))
              (spill-pen (fx* m-pos hid-b 2))
              (wf-bytes  (fx+ sg-wire cxl-wire vce-wire))
              (unf-bytes (fx+ sg-dense cxl-dense vce-dense spill-pen))
              (gain      (if (fx> wf-bytes 0)
                           (fl/ (exact->inexact unf-bytes) (exact->inexact wf-bytes))
                           (flmax 100.0 (exact->inexact unf-bytes))))
              (winner    (vce.vocab-epilogue-descriptor-pack-winner-id vce-pack))
              (emode     (vce.vocab-epilogue-descriptor-pack-mode vce-pack))
              (dfa-span  (vce.vocab-epilogue-descriptor-pack-dfa-span-tokens vce-pack))
              (buf       (make-u64vector +wfl-descriptor-words+ 0)))
         (u64vector-set! buf 0 +wfl-magic-u32+)
         (u64vector-set! buf 1 (%backend->code backend))
         (u64vector-set! buf 2 (%wave-path->code wpath))
         (u64vector-set! buf 3 wave-domain)
         (u64vector-set! buf 4 re)
         (u64vector-set! buf 5 dred-ep)
         (u64vector-set! buf 6 m-pos)
         (u64vector-set! buf 7 0) ;; interstage-hbm-spill-bytes == 0
         (u64vector-set! buf 8 req-sram)
         (u64vector-set! buf 9 cap-b)
         (u64vector-set! buf 10 sg-seal)
         (u64vector-set! buf 11 vce-seal)
         (u64vector-set! buf 12 cxl-seal)
         (u64vector-set! buf 13 (fxmax 0 winner))
         (u64vector-set! buf 14 (%epilogue-mode->code emode))
         (u64vector-set! buf 15 dfa-span)
         (u64vector-set! buf 16 wf-bytes)
         (u64vector-set! buf 17 unf-bytes)
         (u64vector-set! buf 18 1) ;; zero-ulp-parity-certified
         (let ((seal (%wfl-compute-seal-u60 buf)))
           (u64vector-set! buf 31 seal)
           (ring-enqueue! ring +wfl-magic-u32+ wave-domain (fxand seal #xFFFFFF))
           (%wfl-tel! 0 1)
           (case (%backend->code backend)
             ((1) (%wfl-tel! 1 1))
             ((3) (%wfl-tel! 3 1))
             (else (%wfl-tel! 2 1)))
           (when cxl-pack (%wfl-tel! 4 1))
           (make-wavefront-epilogue-frame
             #t 'admitted-persistent-wavefront-epilogue-frame
             backend sub-id wpath wave-domain re dred-ep m-pos
             0 req-sram cap-b #t sg-seal vce-seal cxl-seal
             #t winner emode dfa-span wf-bytes unf-bytes gain buf seal)))))))

(def (verify-wavefront-epilogue-frame (frame : wavefront-epilogue-frame)
                                      (ring : command-ring)
                                      (expected-domain : :fixnum)
                                      (min-dred-epoch : :fixnum)) => :boolean
  (let* ((buf  (wavefront-epilogue-frame-descriptor-u64 frame))
         (ok?  (and (wavefront-epilogue-frame-admitted? frame)
                    (u64vector? buf)
                    (fx= (u64vector-length buf) +wfl-descriptor-words+)
                    (fx= (u64vector-ref buf 0) +wfl-magic-u32+)
                    (fx= (u64vector-ref buf 3) expected-domain)
                    (fx= (wavefront-epilogue-frame-wave-domain frame) expected-domain)
                    (fx= (u64vector-ref buf 4) (ring-current-epoch ring))
                    (fx= (wavefront-epilogue-frame-ring-epoch frame) (ring-current-epoch ring))
                    (fx>= (u64vector-ref buf 5) min-dred-epoch)
                    (fx>= (wavefront-epilogue-frame-dred-epoch frame) min-dred-epoch)
                    (fx= (u64vector-ref buf 7) 0)
                    (fx= (wavefront-epilogue-frame-interstage-hbm-spill-bytes frame) 0)
                    (wavefront-epilogue-frame-sram-within-budget? frame)
                    (fx<= (u64vector-ref buf 8) (u64vector-ref buf 9))
                    (fx= (u64vector-ref buf 18) 1)
                    (wavefront-epilogue-frame-zero-ulp-parity-certified? frame)
                    (fx< (wavefront-epilogue-frame-wavefront-dram-bytes frame)
                         (wavefront-epilogue-frame-unfused-host-loop-bytes frame))
                    (= (u64vector-ref buf 31) (wavefront-epilogue-frame-seal-u60 frame))
                    (= (%wfl-compute-seal-u60 buf) (wavefront-epilogue-frame-seal-u60 frame)))))
    (if ok? (%wfl-tel! 5 1) (%wfl-tel! 6 1))
    ok?))

(def (recertify-wavefront-lowering-policy! obl-handle
                                           (new-sram-cap-bytes : :fixnum)
                                           (new-min-headroom-bytes : :fixnum)
                                           (new-max-spill-bytes : :fixnum)
                                           proto: (proto WavefrontEpilogueLoweringProto.))
  (let* ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
         (touch     (:- (.@ proto proof-wfl-touch) :fixnum))
         (safe?     (and (fx>= new-sram-cap-bytes 32768)
                         (fx>= new-min-headroom-bytes 1024)
                         (fx< new-min-headroom-bytes new-sram-cap-bytes)
                         (fx= new-max-spill-bytes 0))))
    (if (not safe?)
      (begin (%wfl-tel! 6 1) (values #f 0 0))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending)))))
        (%wfl-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))

(defstruct wavefront-epilogue-lowering-feature-impl () transparent: #t final: #t)

(defmethod {lower-persistent-wavefront-epilogue-frame! wavefront-epilogue-lowering-feature-impl}
  (lambda (_self ring backend wave-domain min-dred-epoch active-m-rows sg-pack vce-pack)
    (lower-persistent-wavefront-epilogue-frame! ring backend wave-domain min-dred-epoch active-m-rows sg-pack vce-pack)))

(defmethod {verify-wavefront-epilogue-frame wavefront-epilogue-lowering-feature-impl}
  (lambda (_self frame ring expected-domain min-dred-epoch)
    (verify-wavefront-epilogue-frame frame ring expected-domain min-dred-epoch)))

(defmethod {recertify-wavefront-lowering-policy! wavefront-epilogue-lowering-feature-impl}
  (lambda (_self obl-handle new-sram-cap-bytes new-min-headroom-bytes new-max-spill-bytes)
    (recertify-wavefront-lowering-policy! obl-handle new-sram-cap-bytes new-min-headroom-bytes new-max-spill-bytes)))

(def (make-wavefront-epilogue-lowering-iface)
  (WavefrontEpilogueLoweringFeatureIface (make-wavefront-epilogue-lowering-feature-impl)))
