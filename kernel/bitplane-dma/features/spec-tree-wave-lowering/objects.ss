;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/objects
;;; Feature:   `(bitplane-dma +spec-tree-wave-lowering)` — Multi-Branch Speculative Tree
;;;            Persistent `256B` Wavefront Descriptor Lowering (`< 400 LOC`,
;;;            `KERNEL_IMPORTS_HIGHER == 0`, canonical POO objects directly in `objects.ss`).

(import (only-in :clan/poo/object .def .o .@ .call object? force-object)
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
        (prefix-in "../wavefront-epilogue-lowering/types.ss" wfl-t.)
        (prefix-in "../wavefront-epilogue-lowering/wavefront-lowering.ss" wfl.)
        "./types.ss")

(export
  SpecTreeWaveLoweringProto.
  default-spec-tree-wave-lowering-telemetry-sink
  spec-tree-wave-lowering-metrics
  reset-spec-tree-wave-lowering-metrics!
  lower-spec-tree-wave-frame!
  verify-spec-tree-wave-frame
  recertify-spec-tree-lowering-policy!
  make-spec-tree-wave-lowering-iface
  SpecTreeWaveLoweringFeatureExports
  EnableSpecTreeWaveLoweringFeature)

(declare (block) (standard-bindings) (extended-bindings))

(def +stw-magic-u32+        #x5354574C) ;; 'STWL'
(def +stw-mask-u60+         #x0FFFFFFFFFFFFFFF)
(def +stw-seed-u60+         #x05354574C4F5745) ;; 'STWLOWE'
(def +stw-descriptor-words+ 32)
(def +stw-descriptor-bytes+ 256)

(.def (SpecTreeWaveLoweringProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:               'kernel-speculative-tree-wave-lowering
  implementation-name:        'persistent-speculative-tree-wave-lowering
  zero-ulp-exact?:            #t
  descriptor-words:           32
  descriptor-bytes:           256
  max-interstage-spill-bytes: 0
  default-base-sram-bytes:    32768
  default-per-branch-sram:    2048
  default-sram-cap-bytes:     262144
  min-sram-headroom-bytes:    4096
  max-tree-branches:          64
  default-spill-penalty-row:  8192
  proof-full-mask:            #b11111
  proof-stw-touch:            #b00010)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype SpecTreeWaveLoweringProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx= (:- (.@ m descriptor-words) :fixnum) +stw-descriptor-words+)
           (fx= (:- (.@ m descriptor-bytes) :fixnum) +stw-descriptor-bytes+)
           (fx= (:- (.@ m max-interstage-spill-bytes) :fixnum) 0)
           (fx>= (:- (.@ m max-tree-branches) :fixnum) 2)
           (fx>= (:- (.@ m default-sram-cap-bytes) :fixnum) 32768)))))

(force-object SpecTreeWaveLoweringProto.)

(def +stw-tel-slots+
  '((frames-lowered . 0) (branches-emitted . 1) (branches-pruned . 2)
    (topo-violations-rejected . 3) (refuted-leaks-rejected . 4)
    (verifications-ok . 5) (fail-closed-rejects . 6) (selective-policy-recerts . 7)))

(def default-spec-tree-wave-lowering-telemetry-sink
  (make-still-telemetry-sink
    8 '(stw-lowered stw-emit stw-prune stw-topo-rej
        stw-ref-rej stw-ver-ok stw-rej stw-recert)))

(def (%stw-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-spec-tree-wave-lowering-telemetry-sink slot delta))
  (void))

(def (%stw-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-spec-tree-wave-lowering-telemetry-sink slot))) s))

(def (reset-spec-tree-wave-lowering-metrics!) => :void
  (telemetry-sink-reset! default-spec-tree-wave-lowering-telemetry-sink) (void))

(def (spec-tree-wave-lowering-metrics) => :list
  (map (lambda (p) (cons (car p) (%stw-tel-ref (cdr p)))) +stw-tel-slots+))

(def (%stw-rotl60 (x : :integer) (k : :fixnum)) => :integer
  (let ((v (bitwise-and x +stw-mask-u60+)))
    (bitwise-and
      (bitwise-ior (arithmetic-shift v k) (arithmetic-shift v (fx- k 60)))
      +stw-mask-u60+)))

(def (%stw-compute-seal-u60 (buf : :u64vector)) => :integer
  (let lp ((i 0) (acc +stw-seed-u60+))
    (if (fx>= i 31)
      (bitwise-and acc +stw-mask-u60+)
      (let* ((w   (bitwise-and (u64vector-ref buf i) +stw-mask-u60+))
             (rot (%stw-rotl60 acc (fx+ 1 (fxmodulo i 17))))
             (mix (bitwise-xor rot w (bitwise-and (fx* (fx+ i 5) 2654435761) +stw-mask-u60+))))
        (lp (fx+ i 1) (bitwise-and mix +stw-mask-u60+))))))

(def (%backend->code (b : :symbol)) => :fixnum
  (case b ((metal apple-uma) 1) ((ascend npu-ascend) 3) (else 2)))

(def (%wave-path->code (wp : :symbol)) => :fixnum
  (if (eq? wp 'asymmetric-vector-or-amx) 1 2))

(def (%rejected-stw (verdict : :symbol) (backend : :symbol) (sub : :symbol)
                    (wdom : :fixnum) (re : :fixnum) (de : :fixnum)
                    (tot : :fixnum) (pruned : :fixnum) (topo-v : :fixnum)
                    (spill : :fixnum) (req-sram : :fixnum) (cap-sram : :fixnum))
  (%stw-tel! 6 1)
  (make-spec-tree-wave-frame
    #f verdict backend sub 'rejected wdom re de
    tot 0 pruned 0 topo-v '()
    spill req-sram cap-sram (fx<= req-sram cap-sram)
    0 0 #f 0 0 1.0 (make-u64vector +stw-descriptor-words+ 0) 0))

;; Validates unique IDs and strict parent-before-child topological ordering, then prunes
;; any DRed-refuted, stale-epoch, or refuted-ancestor branch BEFORE hardware wave emission.
(def (%validate-and-prune-tree (branches : :list) (min-dred-epoch : :fixnum))
  (let ((seen-all    (make-hash-table))
        (refuted-ids (make-hash-table)))
    (let lp ((rest branches) (emitted '()) (pruned 0) (topo-v 0) (dup? #f) (bad-node? #f))
      (if (null? rest)
        (values (not (or dup? bad-node?)) topo-v pruned (reverse emitted))
        (let ((n (car rest)))
          (if (not (spec-tree-branch-node? n))
            (lp (cdr rest) emitted pruned topo-v dup? #t)
            (let* ((bid   (spec-tree-branch-node-branch-id n))
                   (pid   (spec-tree-branch-node-parent-id n))
                   (dep   (spec-tree-branch-node-dred-epoch n))
                   (dup-n (or (fx< bid 0) (hash-key? seen-all bid)))
                   (bad-p (and (fx>= pid 0) (not (hash-key? seen-all pid))))
                   (p-ref (and (fx>= pid 0) (hash-ref refuted-ids pid #f)))
                   (ref?  (or (spec-tree-branch-node-dred-refuted? n)
                              (fx< dep min-dred-epoch)
                              p-ref)))
              (hash-put! seen-all bid #t)
              (when ref? (hash-put! refuted-ids bid #t))
              (lp (cdr rest)
                  (if ref? emitted (cons n emitted))
                  (if ref? (fx+ pruned 1) pruned)
                  (if bad-p (fx+ topo-v 1) topo-v)
                  (or dup? dup-n)
                  bad-node?))))))))

(def (lower-spec-tree-wave-frame!
       (ring : command-ring)
       (backend : :symbol)
       (wave-domain : :fixnum)
       (min-dred-epoch : :fixnum)
       sg-pack
       wf-frame
       (branches : :list)
       hardware-sram-cap-bytes: (sram-cap #f)
       requested-interstage-spill-bytes: (req-spill 0)
       allow-refuted-branch-emit?: (allow-refuted? #f)
       zero-ulp-lse-certified?: (lse-cert? #t)
       proto: (proto SpecTreeWaveLoweringProto.))
  (let* ((chan      (resolve-backend-shannon-channel backend))
         (sub-id    (:- (.@ chan substrate-id) :symbol))
         (re        (ring-current-epoch ring))
         (tot       (if (list? branches) (length branches) 0))
         (cap-b     (if (and (fixnum? sram-cap) (fx> sram-cap 0))
                      sram-cap (:- (.@ proto default-sram-cap-bytes) :fixnum)))
         (base-b    (:- (.@ proto default-base-sram-bytes) :fixnum))
         (per-b     (:- (.@ proto default-per-branch-sram) :fixnum))
         (head-b    (:- (.@ proto min-sram-headroom-bytes) :fixnum))
         (max-br    (:- (.@ proto max-tree-branches) :fixnum))
         (max-spill (:- (.@ proto max-interstage-spill-bytes) :fixnum))
         (req-sram  (fx+ base-b (fx* (fxmax 1 tot) per-b)))
         (eff-cap   (fxmax 0 (fx- cap-b head-b))))
    (cond
      ((not (engine-contract-admissible? proto 'spec-tree-wave-lowering))
       (%rejected-stw 'rejected-contract-inadmissible backend sub-id wave-domain re min-dred-epoch tot 0 0 req-spill req-sram cap-b))
      (allow-refuted?
       (%stw-tel! 4 1)
       (%rejected-stw 'rejected-refuted-branch-leak backend sub-id wave-domain re min-dred-epoch tot 0 0 0 req-sram cap-b))
      ((not lse-cert?)
       (%rejected-stw 'rejected-lse-parity-uncertified backend sub-id wave-domain re min-dred-epoch tot 0 0 0 req-sram cap-b))
      ((or (not (fixnum? req-spill)) (fx> req-spill max-spill) (fx< req-spill 0))
       (%rejected-stw 'rejected-interstage-hbm-spill backend sub-id wave-domain re min-dred-epoch tot 0 0 (if (fixnum? req-spill) req-spill -1) req-sram cap-b))
      ((or (fx<= tot 0) (fx> tot max-br))
       (%rejected-stw 'rejected-branch-count-out-of-bounds backend sub-id wave-domain re min-dred-epoch tot 0 0 0 req-sram cap-b))
      ((fx> req-sram eff-cap)
       (%rejected-stw 'rejected-sram-budget-overflow backend sub-id wave-domain re min-dred-epoch tot 0 0 0 req-sram cap-b))
      ((or (not (sg.super32-sealed-dma-pack? sg-pack))
           (not (wfl-t.wavefront-epilogue-frame? wf-frame))
           (not (sg.verify-sealed-dma-pack sg-pack ring wave-domain min-dred-epoch))
           (not (wfl.verify-wavefront-epilogue-frame wf-frame ring wave-domain min-dred-epoch)))
       (%rejected-stw 'rejected-unverified-source-frame backend sub-id wave-domain re min-dred-epoch tot 0 0 0 req-sram cap-b))
      ((or (not (eq? (sg.super32-sealed-dma-pack-backend sg-pack) backend))
           (not (eq? (wfl-t.wavefront-epilogue-frame-backend wf-frame) backend)))
       (%rejected-stw 'rejected-backend-mismatch backend sub-id wave-domain re min-dred-epoch tot 0 0 0 req-sram cap-b))
      (else
       (let-values (((struct-ok? topo-v pruned emitted-nodes)
                     (%validate-and-prune-tree branches min-dred-epoch)))
         (cond
           ((not struct-ok?)
            (%rejected-stw 'rejected-malformed-or-duplicate-branch backend sub-id wave-domain re min-dred-epoch tot pruned topo-v 0 req-sram cap-b))
           ((fx> topo-v 0)
            (%stw-tel! 3 1)
            (%rejected-stw 'rejected-topo-order-violation backend sub-id wave-domain re min-dred-epoch tot pruned topo-v 0 req-sram cap-b))
           ((null? emitted-nodes)
            (%rejected-stw 'rejected-empty-active-tree backend sub-id wave-domain re min-dred-epoch tot pruned 0 0 req-sram cap-b))
           (else
            (let* ((em-cnt     (length emitted-nodes))
                   (em-ids     (map spec-tree-branch-node-branch-id emitted-nodes))
                   (em-sram    (fx+ base-b (fx* em-cnt per-b)))
                   (wpath      (let-values (((wp _cc _vc _mc)
                                             (.call chan route-post-shannon-compute-path em-cnt)))
                                 wp))
                   (sg-seal    (bitwise-and (sg.super32-sealed-dma-pack-seal-digest-u64 sg-pack) +stw-mask-u60+))
                   (wfl-seal   (bitwise-and (wfl-t.wavefront-epilogue-frame-seal-u60 wf-frame) +stw-mask-u60+))
                   (dred-ep    (fxmin (sg.super32-sealed-dma-pack-dred-epoch sg-pack)
                                      (wfl-t.wavefront-epilogue-frame-dred-epoch wf-frame)))
                   (shared-w   (apply fxmax 1 (map spec-tree-branch-node-shared-weight-bytes emitted-nodes)))
                   (em-kv-sum  (let lp ((xs emitted-nodes) (s 0))
                                 (if (null? xs) s (lp (cdr xs) (fx+ s (fxmax 0 (spec-tree-branch-node-branch-kv-bytes (car xs))))))))
                   (all-w-sum  (let lp ((xs branches) (s 0))
                                 (if (null? xs) s
                                   (let ((b (car xs)))
                                     (lp (cdr xs)
                                         (fx+ s (fxmax 1 (spec-tree-branch-node-shared-weight-bytes b))
                                                (fx* 2 (fxmax 0 (spec-tree-branch-node-branch-kv-bytes b)))
                                                (:- (.@ proto default-spill-penalty-row) :fixnum)))))))
                   (wf-wire    (wfl-t.wavefront-epilogue-frame-wavefront-dram-bytes wf-frame))
                   (wf-unf     (wfl-t.wavefront-epilogue-frame-unfused-host-loop-bytes wf-frame))
                   (sh-bytes   (fx+ shared-w em-kv-sum wf-wire))
                   (unsh-bytes (fx+ all-w-sum (fx* tot wf-unf)))
                   (gain       (if (fx> sh-bytes 0)
                                 (fl/ (exact->inexact unsh-bytes) (exact->inexact sh-bytes))
                                 (flmax 100.0 (exact->inexact unsh-bytes))))
                   (buf        (make-u64vector +stw-descriptor-words+ 0)))
              (u64vector-set! buf 0 +stw-magic-u32+)
              (u64vector-set! buf 1 (%backend->code backend))
              (u64vector-set! buf 2 (%wave-path->code wpath))
              (u64vector-set! buf 3 wave-domain)
              (u64vector-set! buf 4 re)
              (u64vector-set! buf 5 dred-ep)
              (u64vector-set! buf 6 tot)
              (u64vector-set! buf 7 em-cnt)
              (u64vector-set! buf 8 pruned)
              (u64vector-set! buf 9 0)  ;; refuted-branch-waves-emitted == 0
              (u64vector-set! buf 10 0) ;; topo-order-violations == 0
              (u64vector-set! buf 11 0) ;; interstage-hbm-spill-bytes == 0
              (u64vector-set! buf 12 em-sram)
              (u64vector-set! buf 13 cap-b)
              (u64vector-set! buf 14 sg-seal)
              (u64vector-set! buf 15 wfl-seal)
              (u64vector-set! buf 16 sh-bytes)
              (u64vector-set! buf 17 unsh-bytes)
              (u64vector-set! buf 18 1) ;; zero-ulp-lse-certified
              (let ((seal (%stw-compute-seal-u60 buf)))
                (u64vector-set! buf 31 seal)
                (ring-enqueue! ring +stw-magic-u32+ wave-domain (fxand seal #xFFFFFF))
                (%stw-tel! 0 1)
                (%stw-tel! 1 em-cnt)
                (%stw-tel! 2 pruned)
                (make-spec-tree-wave-frame
                  #t 'admitted-spec-tree-wave-frame
                  backend sub-id wpath wave-domain re dred-ep
                  tot em-cnt pruned 0 0 em-ids
                  0 em-sram cap-b #t sg-seal wfl-seal #t
                  sh-bytes unsh-bytes gain buf seal))))))))))

(def (verify-spec-tree-wave-frame (frame : spec-tree-wave-frame)
                                  (ring : command-ring)
                                  (expected-domain : :fixnum)
                                  (min-dred-epoch : :fixnum)) => :boolean
  (let* ((buf (spec-tree-wave-frame-descriptor-u64 frame))
         (ok? (and (spec-tree-wave-frame-admitted? frame)
                   (u64vector? buf)
                   (fx= (u64vector-length buf) +stw-descriptor-words+)
                   (fx= (u64vector-ref buf 0) +stw-magic-u32+)
                   (fx= (u64vector-ref buf 3) expected-domain)
                   (fx= (spec-tree-wave-frame-wave-domain frame) expected-domain)
                   (fx= (u64vector-ref buf 4) (ring-current-epoch ring))
                   (fx= (spec-tree-wave-frame-ring-epoch frame) (ring-current-epoch ring))
                   (fx>= (u64vector-ref buf 5) min-dred-epoch)
                   (fx>= (spec-tree-wave-frame-dred-epoch frame) min-dred-epoch)
                   (fx> (spec-tree-wave-frame-emitted-branches frame) 0)
                   (fx= (u64vector-ref buf 9) 0)
                   (fx= (spec-tree-wave-frame-refuted-branch-waves-emitted frame) 0)
                   (fx= (u64vector-ref buf 10) 0)
                   (fx= (spec-tree-wave-frame-topo-order-violations frame) 0)
                   (fx= (u64vector-ref buf 11) 0)
                   (fx= (spec-tree-wave-frame-interstage-hbm-spill-bytes frame) 0)
                   (spec-tree-wave-frame-sram-within-budget? frame)
                   (fx<= (u64vector-ref buf 12) (u64vector-ref buf 13))
                   (fx= (u64vector-ref buf 18) 1)
                   (spec-tree-wave-frame-zero-ulp-lse-certified? frame)
                   (fx< (spec-tree-wave-frame-shared-wave-dram-bytes frame)
                        (spec-tree-wave-frame-unshared-branch-dram-bytes frame))
                   (= (u64vector-ref buf 31) (spec-tree-wave-frame-seal-u60 frame))
                   (= (%stw-compute-seal-u60 buf) (spec-tree-wave-frame-seal-u60 frame)))))
    (if ok? (%stw-tel! 5 1) (%stw-tel! 6 1))
    ok?))

(def (recertify-spec-tree-lowering-policy! obl-handle
                                           (new-sram-cap-bytes : :fixnum)
                                           (new-max-branches : :fixnum)
                                           (new-max-spill-bytes : :fixnum)
                                           proto: (proto SpecTreeWaveLoweringProto.))
  (let* ((full-mask (:- (.@ proto proof-full-mask) :fixnum))
         (touch     (:- (.@ proto proof-stw-touch) :fixnum))
         (safe?     (and (fx>= new-sram-cap-bytes 32768)
                         (fx>= new-max-branches 2)
                         (fx<= new-max-branches 256)
                         (fx= new-max-spill-bytes 0))))
    (if (not safe?)
      (begin (%stw-tel! 6 1) (values #f 0 0))
      (let* ((pending (formal-proof-kernel-pending-mask obl-handle touch))
             (closed  (formal-proof-kernel-close-pending-mask full-mask full-mask pending pending))
             (cached  (fxbit-count (fxand full-mask (fxnot pending)))))
        (%stw-tel! 7 1)
        (values (fx= closed full-mask) pending cached)))))

(defstruct spec-tree-wave-lowering-feature-impl () transparent: #t final: #t)

(defmethod {lower-spec-tree-wave-frame! spec-tree-wave-lowering-feature-impl}
  (lambda (_self ring backend wave-domain min-dred-epoch sg-pack wf-frame branches)
    (lower-spec-tree-wave-frame! ring backend wave-domain min-dred-epoch sg-pack wf-frame branches)))

(defmethod {verify-spec-tree-wave-frame spec-tree-wave-lowering-feature-impl}
  (lambda (_self frame ring expected-domain min-dred-epoch)
    (verify-spec-tree-wave-frame frame ring expected-domain min-dred-epoch)))

(defmethod {recertify-spec-tree-lowering-policy! spec-tree-wave-lowering-feature-impl}
  (lambda (_self obl-handle new-sram-cap-bytes new-max-branches new-max-spill-bytes)
    (recertify-spec-tree-lowering-policy! obl-handle new-sram-cap-bytes new-max-branches new-max-spill-bytes)))

(def (make-spec-tree-wave-lowering-iface)
  (SpecTreeWaveLoweringFeatureIface (make-spec-tree-wave-lowering-feature-impl)))

(def SpecTreeWaveLoweringFeatureExports
  (.o (feature := 'spec-tree-wave-lowering-feature)
      (implementation := 'persistent-speculative-tree-wave-lowering)
      (library := 'tao3k/kontinuum/kernel/bitplane-dma/features/spec-tree-wave-lowering/interface)
      (spec-tree-wave-lowering-iface := (make-spec-tree-wave-lowering-iface))
      (SpecTreeWaveLoweringProto. := SpecTreeWaveLoweringProto.)
      (lower-spec-tree-wave-frame! := lower-spec-tree-wave-frame!)
      (verify-spec-tree-wave-frame := verify-spec-tree-wave-frame)
      (recertify-spec-tree-lowering-policy! := recertify-spec-tree-lowering-policy!)))

(def (EnableSpecTreeWaveLoweringFeature (inherited :~ object?))
  (.o (:: self inherited)
      (spec-tree-wave-lowering := SpecTreeWaveLoweringFeatureExports)))
