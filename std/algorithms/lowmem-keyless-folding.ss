;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XVI Composable POO Pillar (`std/algorithms/lowmem-keyless-folding.ss`,
;;; Wave-27 ADR-0217, `REQ-KCMS-1..4`):
;;;   - O(1) constant-memory recurrent state folding backed by immortal
;;;     `##still-copy` L1D-resident `s64vector` slabs (`0` GC relocations),
;;;   - Bounded sparse exact-recall anchor bank (`<= 32` slots) with pinned
;;;     causal hash immunity across arbitrary multi-turn horizons,
;;;   - Margin-safe sub-2-bit LUT packing gate (`2 * quantErr < top1Margin`,
;;;     `>= 8x` smaller than FP16, `<= 2048 MiB` RAM, `<= 8000 us` ITL),
;;;   - Sealed POO Pillar Contract (`KeylessFoldingPillarContract`) + composable
;;;     `.mix` mixin (`KeylessFoldingPillar.`) + CLOS-MOP `keyless-fold-policy`.

(declare (not safe) (block))

(import (only-in :clan/poo/object .o .mix .cc)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Bool element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects)

(export
  +KEYLESS-RAM-CAP-KIB+ +KEYLESS-MAX-ANCHORS+ +KEYLESS-ITL-CAP-US+
  (struct-out keyless-chat-state)
  keyless-chat-state-create keyless-chat-turns keyless-chat-total-tokens
  keyless-chat-active-anchors keyless-chat-folded-digest keyless-chat-total-ram-kib
  keyless-chat-fold-turn! keyless-chat-anchor-present?
  lut-quant-margin-safe? lut-weight-footprint-kib keyless-turn-itl-us
  keyless-fold-policy
  LowmemChatStateType KeylessFoldingPillarSchema KeylessFoldingPillarContract
  KeylessFoldingPillar. derive-keyless-folding-pillar)

(def +KEYLESS-RAM-CAP-KIB+ 2097152) ;; 2048 MiB
(def +KEYLESS-MAX-ANCHORS+      32)
(def +KEYLESS-ITL-CAP-US+     8000)

(def (%kf-still-s64 (n : :fixnum)) (##still-copy (make-s64vector n 0)))

(defstruct keyless-chat-state (meta anchors pinned ram-cap-kib)
  final: #t transparent: #t)

(def (keyless-chat-state-create
       (ram-cap-kib +KEYLESS-RAM-CAP-KIB+)
       (runtime-base-kib 131072)
       (lut-weight-kib 1048576)
       (folded-state-kib 65536)
       (anchor-slot-kib 2048)
       (max-anchors +KEYLESS-MAX-ANCHORS+))
  (let* ((cap (if (fx> max-anchors +KEYLESS-MAX-ANCHORS+) +KEYLESS-MAX-ANCHORS+
                (if (fx< max-anchors 1) 1 max-anchors)))
         (meta (%kf-still-s64 10))
         (anchors (%kf-still-s64 cap))
         (pinned (%kf-still-s64 cap)))
    (s64vector-set! meta 3 cap)
    (s64vector-set! meta 6 runtime-base-kib)
    (s64vector-set! meta 7 lut-weight-kib)
    (s64vector-set! meta 8 folded-state-kib)
    (s64vector-set! meta 9 anchor-slot-kib)
    (make-keyless-chat-state meta anchors pinned ram-cap-kib)))

(def (keyless-chat-turns st)          (s64vector-ref (keyless-chat-state-meta st) 0))
(def (keyless-chat-total-tokens st)   (s64vector-ref (keyless-chat-state-meta st) 1))
(def (keyless-chat-active-anchors st) (s64vector-ref (keyless-chat-state-meta st) 2))
(def (keyless-chat-folded-digest st)  (s64vector-ref (keyless-chat-state-meta st) 4))

(def (keyless-chat-total-ram-kib st)
  (let ((m (keyless-chat-state-meta st)))
    (##fx+ (s64vector-ref m 6)
           (##fx+ (s64vector-ref m 7)
                  (##fx+ (s64vector-ref m 8)
                         (##fx* (s64vector-ref m 2) (s64vector-ref m 9)))))))

(def (keyless-chat-anchor-present? st anchor-hash)
  (let* ((m (keyless-chat-state-meta st))
         (n (s64vector-ref m 2))
         (anchors (keyless-chat-state-anchors st)))
    (let lp ((i 0))
      (cond ((##fx>= i n) #f)
            ((##fx= (s64vector-ref anchors i) anchor-hash) #t)
            (else (lp (##fx+ i 1)))))))

(def (keyless-chat-fold-turn! st tokens-added promote-anchor? pin-critical? anchor-hash)
  (let* ((m (keyless-chat-state-meta st))
         (turns (s64vector-ref m 0)) (tot (s64vector-ref m 1))
         (act (s64vector-ref m 2))   (cap (s64vector-ref m 3))
         (dig (s64vector-ref m 4))   (cur (s64vector-ref m 5))
         (ram-cap (keyless-chat-state-ram-cap-kib st))
         (next-act (if (and promote-anchor? (##fx< act cap)) (##fx+ act 1) act))
         (next-ram (##fx+ (s64vector-ref m 6)
                          (##fx+ (s64vector-ref m 7)
                                 (##fx+ (s64vector-ref m 8)
                                        (##fx* next-act (s64vector-ref m 9)))))))
    (if (##fx> next-ram ram-cap)
      #f
      (begin
        (s64vector-set! m 0 (##fx+ turns 1))
        (s64vector-set! m 1 (##fx+ tot tokens-added))
        (s64vector-set! m 4 (##fxand (##fx+ (##fx* (##fxand dig #xffffffffffff) 31)
                                            (##fx+ turns (##fx+ tokens-added anchor-hash)))
                                     #xffffffffffff))
        (when promote-anchor?
          (let ((anchors (keyless-chat-state-anchors st))
                (pinned  (keyless-chat-state-pinned st)))
            (if (##fx< act cap)
              (begin (s64vector-set! anchors act anchor-hash)
                     (s64vector-set! pinned  act (if pin-critical? 1 0))
                     (s64vector-set! m 2 (##fx+ act 1)))
              (let lp ((step 0) (idx cur))
                (when (##fx< step cap)
                  (if (##fx= (s64vector-ref pinned idx) 0)
                    (begin (s64vector-set! anchors idx anchor-hash)
                           (s64vector-set! pinned  idx (if pin-critical? 1 0))
                           (s64vector-set! m 5 (fxremainder (##fx+ idx 1) cap)))
                    (lp (##fx+ step 1) (fxremainder (##fx+ idx 1) cap))))))))
        #t))))

(def (lut-quant-margin-safe? top1-margin quant-err lut-bits)
  (and (##fx>= quant-err 0) (##fx>= lut-bits 1) (##fx<= lut-bits 2)
       (##fx> top1-margin (##fx* 2 quant-err))))

(def (lut-weight-footprint-kib n-kparams lut-bits)
  (fxquotient (##fx+ (##fx* n-kparams lut-bits) 7) 8))

(def (keyless-turn-itl-us fold-us anchor-us lut-gemv-us)
  (##fx+ fold-us (##fx+ anchor-us lut-gemv-us)))

;; Extensible CLOS-MOP folding policy across serving regimes
(.defgeneric keyless-fold-policy (regime active-anchors lut-safe?))

(defmethod/tracked (keyless-fold-policy (r (prototype ServingRegimeBase.)) active-anchors lut-safe?)
  (cond
    ((not lut-safe?) 'reject-unsafe-lut-perturbation)
    ((##fx< active-anchors +KEYLESS-MAX-ANCHORS+) 'fold-and-promote-anchor)
    (else 'fold-and-evict-unpinned)))

(defmethod/tracked (keyless-fold-policy (r (prototype ColdNoveltyServingRegime.)) active-anchors lut-safe?)
  (if (not lut-safe?)
    'reject-cold-lut-flip
    (if (##fx< active-anchors +KEYLESS-MAX-ANCHORS+)
      'cold-fold-pin-anchor 'cold-fold-rotate-unpinned)))

;; Sealed Composable POO Pillar Schema, Contract & Mixin Prototype
(define-type LowmemChatStateType
  (.mix Type. (.o identity: 'std/lowmem-chat-state .element?: keyless-chat-state?)))

(def KeylessFoldingPillarSchema
  (Record ram-cap-kib: [Integer]
          max-anchors: [Integer]
          itl-cap-us: [Integer]
          keyless-chat-state-create: [(.cc Function. inputs: []
                                           optional: [Integer Integer Integer Integer Integer Integer]
                                           outputs: [LowmemChatStateType])]
          keyless-chat-fold-turn!: [(.cc Function. inputs: [LowmemChatStateType Integer Bool Bool Integer]
                                         outputs: [Bool])]
          keyless-chat-anchor-present?: [(.cc Function. inputs: [LowmemChatStateType Integer] outputs: [Bool])]
          keyless-chat-total-ram-kib: [(.cc Function. inputs: [LowmemChatStateType] outputs: [Integer])]
          lut-quant-margin-safe?: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Bool])]
          lut-weight-footprint-kib: [(.cc Function. inputs: [Integer Integer] outputs: [Integer])]
          keyless-turn-itl-us: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Integer])]))

(define-type KeylessFoldingPillarContract
  (.cc KeylessFoldingPillarSchema
       identity: 'std/lowmem-keyless-folding-pillar
       sealed: #t))

(def KeylessFoldingPillar.
  (.o ram-cap-kib: +KEYLESS-RAM-CAP-KIB+
      max-anchors: +KEYLESS-MAX-ANCHORS+
      itl-cap-us: +KEYLESS-ITL-CAP-US+
      (keyless-chat-state-create := keyless-chat-state-create)
      (keyless-chat-fold-turn! := keyless-chat-fold-turn!)
      (keyless-chat-anchor-present? := keyless-chat-anchor-present?)
      (keyless-chat-total-ram-kib := keyless-chat-total-ram-kib)
      (lut-quant-margin-safe? := lut-quant-margin-safe?)
      (lut-weight-footprint-kib := lut-weight-footprint-kib)
      (keyless-turn-itl-us := keyless-turn-itl-us)))

(def (derive-keyless-folding-pillar overlay)
  (let ((derived (.mix overlay KeylessFoldingPillar.)))
    (unless (element? KeylessFoldingPillarContract derived)
      (error "derived keyless-folding pillar violated sealed contract" derived))
    derived))
