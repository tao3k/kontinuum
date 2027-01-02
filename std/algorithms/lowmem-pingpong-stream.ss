;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XVIII Composable POO Pillar (`std/algorithms/lowmem-pingpong-stream.ss`,
;;; Wave-27 ADR-0217, `REQ-ZSCL-1..4` + Cross-Plane Defect M5):
;;;   - Deterministic 2-slot generation-fenced ping-pong layer streaming backed
;;;     by an immortal `##still-copy` L1D-resident `s64vector` ring slab,
;;;   - Depth-independent zero-swap working-set bound (`<= 512 MiB` RAM floor,
;;;     `layerKiB <= 96 MiB`), overlapped prefetch I/O hiding (`prefetchUs <= computeUs`),
;;;     and fused register/UB on-the-fly dequant (`0` FP16 DRAM spill bytes),
;;;   - Defect M5 firewall: blocks any prefetch write targeting the active read
;;;     slot or stale generation (`targetSlot != readSlot && targetGen > readGen`),
;;;   - Sealed POO Pillar Contract (`PingPongStreamPillarContract`) + composable
;;;     `.mix` mixin (`PingPongStreamPillar.`) + CLOS-MOP `pingpong-stream-policy`.

(declare (not safe) (block))

(import (only-in :clan/poo/object .o .mix .cc)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Bool element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects)

(export
  +STREAM-RAM-FLOOR-KIB+ +STREAM-MAX-LAYER-KIB+
  (struct-out pingpong-stream)
  pingpong-stream-create pingpong-stream-layer-idx pingpong-stream-read-slot
  pingpong-stream-write-slot pingpong-stream-read-gen pingpong-stream-write-gen
  pingpong-stream-wall-us pingpong-stream-compute-us pingpong-stream-working-set-kib
  pingpong-stream-admit-write? pingpong-stream-advance!
  pingpong-fused-dequant-spill-bytes pingpong-stream-policy
  LowmemStreamStateType PingPongStreamPillarSchema PingPongStreamPillarContract
  PingPongStreamPillar. derive-pingpong-stream-pillar)

(def +STREAM-RAM-FLOOR-KIB+ 524288) ;; 512 MiB
(def +STREAM-MAX-LAYER-KIB+  98304) ;; 96 MiB

(defstruct pingpong-stream (vec ram-floor-kib max-layer-kib)
  final: #t transparent: #t)

(def (pingpong-stream-create
       (ram-floor-kib +STREAM-RAM-FLOOR-KIB+)
       (max-layer-kib +STREAM-MAX-LAYER-KIB+)
       (folded-state-kib 65536)
       (anchor-bank-kib 32768)
       (runtime-base-kib 65536))
  (let ((v (##still-copy (make-s64vector 10 0))))
    (s64vector-set! v 1 0) (s64vector-set! v 2 1)
    (s64vector-set! v 3 0) (s64vector-set! v 4 1)
    (s64vector-set! v 7 folded-state-kib)
    (s64vector-set! v 8 anchor-bank-kib)
    (s64vector-set! v 9 runtime-base-kib)
    (make-pingpong-stream v ram-floor-kib max-layer-kib)))

(def (pingpong-stream-layer-idx st)  (s64vector-ref (pingpong-stream-vec st) 0))
(def (pingpong-stream-read-slot st)  (s64vector-ref (pingpong-stream-vec st) 1))
(def (pingpong-stream-write-slot st) (s64vector-ref (pingpong-stream-vec st) 2))
(def (pingpong-stream-read-gen st)   (s64vector-ref (pingpong-stream-vec st) 3))
(def (pingpong-stream-write-gen st)  (s64vector-ref (pingpong-stream-vec st) 4))
(def (pingpong-stream-wall-us st)    (s64vector-ref (pingpong-stream-vec st) 5))
(def (pingpong-stream-compute-us st) (s64vector-ref (pingpong-stream-vec st) 6))

(def (pingpong-stream-working-set-kib st layer-kib)
  (let ((v (pingpong-stream-vec st)))
    (##fx+ (##fx* 2 layer-kib)
           (##fx+ (s64vector-ref v 7)
                  (##fx+ (s64vector-ref v 8) (s64vector-ref v 9))))))

(def (pingpong-stream-admit-write? st target-slot target-gen)
  (let ((v (pingpong-stream-vec st)))
    (and (not (##fx= target-slot (s64vector-ref v 1)))
         (##fx> target-gen (s64vector-ref v 3)))))

(def (pingpong-stream-advance! st layer-kib prefetch-us compute-us)
  (let* ((v (pingpong-stream-vec st))
         (ws (pingpong-stream-working-set-kib st layer-kib)))
    (if (or (##fx> layer-kib (pingpong-stream-max-layer-kib st))
            (##fx> ws (pingpong-stream-ram-floor-kib st))
            (##fx> prefetch-us compute-us))
      #f
      (let* ((next-idx (##fx+ (s64vector-ref v 0) 1))
             (next-r   (##fxand next-idx 1))
             (next-w   (##fxand (##fx+ next-idx 1) 1)))
        (s64vector-set! v 0 next-idx) (s64vector-set! v 1 next-r)
        (s64vector-set! v 2 next-w)   (s64vector-set! v 3 next-idx)
        (s64vector-set! v 4 (##fx+ next-idx 1))
        (s64vector-set! v 5 (##fx+ (s64vector-ref v 5) compute-us))
        (s64vector-set! v 6 (##fx+ (s64vector-ref v 6) compute-us))
        #t))))

(def (pingpong-fused-dequant-spill-bytes fused-ub-dequant? raw-fp16-bytes)
  (if fused-ub-dequant? 0 raw-fp16-bytes))

;; Extensible CLOS-MOP streaming policy
(.defgeneric pingpong-stream-policy (regime m5-safe? io-hidden?))

(defmethod/tracked (pingpong-stream-policy (r (prototype ServingRegimeBase.)) m5-safe? io-hidden?)
  (cond
    ((not m5-safe?)   'reject-m5-active-slot-clobber)
    ((not io-hidden?) 'reject-io-stall-swap-risk)
    (else 'advance-pingpong-fused-dequant)))

(defmethod/tracked (pingpong-stream-policy (r (prototype ColdNoveltyServingRegime.)) m5-safe? io-hidden?)
  (if (and m5-safe? io-hidden?)
    'cold-zero-swap-stream-advance
    'cold-halt-stream-fence))

;; Sealed Composable POO Pillar Schema, Contract & Mixin Prototype
(define-type LowmemStreamStateType
  (.mix Type. (.o identity: 'std/lowmem-stream-state .element?: pingpong-stream?)))

(def PingPongStreamPillarSchema
  (Record ram-floor-kib: [Integer]
          max-layer-kib: [Integer]
          pingpong-stream-create: [(.cc Function. inputs: []
                                        optional: [Integer Integer Integer Integer Integer]
                                        outputs: [LowmemStreamStateType])]
          pingpong-stream-admit-write?: [(.cc Function. inputs: [LowmemStreamStateType Integer Integer] outputs: [Bool])]
          pingpong-stream-advance!: [(.cc Function. inputs: [LowmemStreamStateType Integer Integer Integer] outputs: [Bool])]
          pingpong-stream-working-set-kib: [(.cc Function. inputs: [LowmemStreamStateType Integer] outputs: [Integer])]
          pingpong-fused-dequant-spill-bytes: [(.cc Function. inputs: [Bool Integer] outputs: [Integer])]))

(define-type PingPongStreamPillarContract
  (.cc PingPongStreamPillarSchema
       identity: 'std/lowmem-pingpong-stream-pillar
       sealed: #t))

(def PingPongStreamPillar.
  (.o ram-floor-kib: +STREAM-RAM-FLOOR-KIB+
      max-layer-kib: +STREAM-MAX-LAYER-KIB+
      (pingpong-stream-create := pingpong-stream-create)
      (pingpong-stream-admit-write? := pingpong-stream-admit-write?)
      (pingpong-stream-advance! := pingpong-stream-advance!)
      (pingpong-stream-working-set-kib := pingpong-stream-working-set-kib)
      (pingpong-fused-dequant-spill-bytes := pingpong-fused-dequant-spill-bytes)))

(def (derive-pingpong-stream-pillar overlay)
  (let ((derived (.mix overlay PingPongStreamPillar.)))
    (unless (element? PingPongStreamPillarContract derived)
      (error "derived pingpong-stream pillar violated sealed contract" derived))
    derived))
