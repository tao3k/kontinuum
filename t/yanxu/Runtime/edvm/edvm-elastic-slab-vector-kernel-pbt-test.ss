;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Real Multi-Layer E2E Test Suite for Elastic MoE Slab
;;; Vectorized Quad-LUT Kernels, Zero-Bignum Split-Lane Word-Wide Sealing,
;;; Two-Phase Non-Blocking Generation-Guarded Async EoRA Refinement, and
;;; Tri-Backend (Metal/CUDA/Ascend) 256B Indirect Dispatch Packing.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 make-hermetic-host-block-device-capability
                 with-host-block-device-capability)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f16->f32)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 +gpu-dispatch-record-bytes+ u8-ref-u32-le f32->u32-bits f32-bit-equal?)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create emmu-seq-create)
        (only-in :tao3k/kontinuum/runtime/edvm/interface Edvm)
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create-gqa-moe model-prop
                 layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
        (only-in :tao3k/kontinuum/runtime/inference-engine/forward-kernels
                 forward-row-step!))

(export edvm-elastic-slab-vector-kernel-pbt-test)

(def (%mk-det-f32 (n : :fixnum) (seed : :fixnum))
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((a (sin (* 0.07 (+ i 1 (* 13 seed)))))
               (b (* 0.35 (cos (* 0.19 (+ (* 3 i) seed))))))
          (f32vector-set! v i (+ a b)))
        (lp (fx+ i 1))))
    v))

(def (%l2-diff (a : :f32vector) (b : :f32vector) (n : :fixnum))
  (let lp ((i 0) (s 0.0))
    (if (fx>= i n) (sqrt s)
      (let ((d (- (f32vector-ref a i) (f32vector-ref b i))))
        (lp (fx+ i 1) (+ s (* d d)))))))

(def (%all-f32-bit-equal? (a : :f32vector) (b : :f32vector) (n : :fixnum))
  (f32-bit-equal? a b n))

(def (%copy-expert-gate m (l : :fixnum) (e : :fixnum) (moed : :fixnum) (hdim : :fixnum))
  (let* ((wg  (layer-weights-moe-w-gate (vector-ref (model-prop m 'layers) l)))
         (n   (fx* moed hdim))
         (out (make-f32vector n 0.0)))
    (subf32vector-move! wg (fx* e n) (fx* (fx+ e 1) n) out 0)
    out))

(def edvm-elastic-slab-vector-kernel-pbt-test
  (test-suite "Runtime.Edvm Vectorized Quad-LUT, Async EoRA Refinement & Tri-Backend Dispatch PBT"

    (test-case "Quad-LUT matvec matches scalar reference bit-for-bit across aligned and unaligned shapes"
      (let lp ((h 0))
        (when (fx< h 65536)
          (let ((exp5 (fxand (fxarithmetic-shift-right h 10) #x1F)))
            (when (not (fx= exp5 #x1F))
              (check (= (f32->u32-bits (f32vector-ref +elastic-f16-to-f32-lut+ h))
                        (f32->u32-bits (f16->f32 h))) => #t)))
          (lp (fx+ h 17))))

      (for-each
        (lambda (shape)
          (let* ((rows (car shape)) (cols (cdr shape))
                 (w    (%mk-det-f32 (fx* rows cols) (fx+ rows cols)))
                 (x    (%mk-det-f32 cols (fx+ 3 rows)))
                 (qm   (pack-matrix-q2-0-emmu w 0 rows cols))
                 (o-lut (make-f32vector rows 0.0))
                 (o-ref (make-f32vector rows 0.0))
                 (sc    (make-f32vector 4 0.0)))
            (q2-eora-matvec-f32! qm x o-lut sc)
            (q2-eora-matvec-scalar-ref-f32! qm x o-ref sc)
            (check (%all-f32-bit-equal? o-lut o-ref rows) => #t)
            (let ((rk (fit-eora-residual! qm w 0 2 iters: 2)))
              (check (fx> rk 0) => #t)
              (q2-eora-matvec-f32! qm x o-lut sc)
              (q2-eora-matvec-scalar-ref-f32! qm x o-ref sc)
              (check (%all-f32-bit-equal? o-lut o-ref rows) => #t))))
        '((64 . 64) (96 . 128) (17 . 40))))

    (test-case "Zero-bignum split-lane word-wide seal detects single-bit tampers in words and tail bytes"
      (for-each
        (lambda (len)
          (let* ((buf (make-u8vector len 0)))
            (let lp ((i 0))
              (when (fx< i len) (u8vector-set! buf i (fxand (fx+ (fx* i 37) 11) #xFF)) (lp (fx+ i 1))))
            (let ((s0 (elastic-slab-word-seal-u8 7 13 buf 0 len)))
              (for-each
                (lambda (pos)
                  (let ((orig (u8vector-ref buf pos)))
                    (u8vector-set! buf pos (fxxor orig 1))
                    (check (not (= (elastic-slab-word-seal-u8 7 13 buf 0 len) s0)) => #t)
                    (u8vector-set! buf pos orig)))
                (list 0 (fx- len 1))))))
        '(1 2 3 4 10 11 320 323)))

    (test-case "Two-phase non-blocking demotion frees hot RAM immediately and rejects stale ABA refinements"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 2) (ne 6) (hdim 64) (moed 64) (vsz 32) (mseq 16)
                 (m     (model-create-gqa-moe nl hdim 2 2 1 ne 2 moed 32 vsz mseq 42))
                 (bank  (create-intent-moe-bank nl ne base-core-cap: 1 cap-per-layer: 6))
                 (store (create-physical-elastic-moe-store nl ne hdim moed
                          eora-rank: 2 power-iters: 2 ring-cap-bytes: 4096
                          backing-path: "/hermetic/async-eora-pbt.bin" async-eora-demote?: #t)))
            (let lp ((l 0))
              (when (fx< l nl)
                (let elp ((e 1))
                  (when (fx< e ne)
                    (intent-moe-hot-reload-expert! bank l e)
                    (elp (fx+ e 1))))
                (lp (fx+ l 1))))
            (physical-elastic-moe-bind-model-weights!
              store bank (model-prop m 'layers)
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)

            ;; Demote expert (0, 2) non-blockingly: hot RAM freed immediately, rank provisional = 0.
            (let* ((sl2    (physical-elastic-moe-slab-ref store 0 2))
                   (b-hot  (physical-elastic-moe-slab-live-bytes sl2))
                   (freed  (physical-elastic-moe-transition-slot! store 0 2 'hot-resident 'q2-eora))
                   (b-prov (physical-elastic-moe-slab-live-bytes sl2))
                   (q4-all (fx* 3 (elastic-slab-q4-equiv-bytes (fxquotient (fx* moed hdim) 32)))))
              (check (fx> freed 0) => #t)
              (check (fx< b-prov q4-all) => #t)
              (check (fx< b-prov (fxquotient b-hot 8)) => #t)
              (check (q2-eora-matrix-rank (physical-expert-slab-q2-gate sl2)) => 0)
              (check (physical-elastic-moe-pending-refinements store) => 1)

              (let* ((w-orig (%copy-expert-gate m 0 2 moed hdim))
                     (err-before (%l2-diff w-orig (dequant-q2-eora-matrix-f32 (physical-expert-slab-q2-gate sl2)) (fx* moed hdim))))
                (check (physical-elastic-moe-step-refinement! store) => 'installed)
                (check (fx> (q2-eora-matrix-rank (physical-expert-slab-q2-gate sl2)) 0) => #t)
                (check (fx< (physical-elastic-moe-slab-live-bytes sl2) q4-all) => #t)
                (let ((err-after (%l2-diff w-orig (dequant-q2-eora-matrix-f32 (physical-expert-slab-q2-gate sl2)) (fx* moed hdim))))
                  (check (< err-after err-before) => #t))))

            ;; ABA Red-Team: Demote (0, 3) then evict to cold-unloaded before refinement runs.
            (physical-elastic-moe-transition-slot! store 0 3 'hot-resident 'q2-eora)
            (check (physical-elastic-moe-pending-refinements store) => 1)
            (physical-elastic-moe-transition-slot! store 0 3 'q2-eora 'cold-unloaded)
            (check (physical-elastic-moe-step-refinement! store) => 'stale-rejected)
            (check (physical-elastic-moe-slab-live-bytes (physical-elastic-moe-slab-ref store 0 3)) => 0)

            ;; ABA Red-Team: Demote (0, 4) then promote back to hot-resident before refinement runs.
            (physical-elastic-moe-transition-slot! store 0 4 'hot-resident 'q2-eora)
            (physical-elastic-moe-transition-slot! store 0 4 'q2-eora 'hot-resident)
            (check (physical-elastic-moe-step-refinement! store) => 'stale-rejected)
            (let ((st (physical-elastic-moe-store-stats store)))
              (check (cdr (assq 'refinements-installed st)) => 1)
              (check (cdr (assq 'refinements-stale-rejected st)) => 2))
            (physical-elastic-moe-store-close! store)))))

    (test-case "Tri-backend 256B indirect GPU dispatch plans and tape packing enforce strict invariants"
      (let* ((nl 1) (ne 4) (hdim 64) (moed 80) (vsz 32) (mseq 16)
             (m     (model-create-gqa-moe nl hdim 2 2 1 ne 2 moed 32 vsz mseq 77))
             (bank  (create-intent-moe-bank nl ne base-core-cap: 1 cap-per-layer: 4))
             (store (create-physical-elastic-moe-store nl ne hdim moed eora-rank: 2 power-iters: 2))
             (tape  (make-u8vector (fx* 4 +gpu-dispatch-record-bytes+) 0)))
        (intent-moe-hot-reload-expert! bank 0 1)
        (intent-moe-hot-reload-expert! bank 0 2)
        (physical-elastic-moe-bind-model-weights!
          store bank (model-prop m 'layers)
          layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
        (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank 0 1))
        (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank 0 2))
        (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank 0 2))

        (for-each
          (lambda (spec)
            (let* ((bk (car spec)) (exp-bx (cdr spec))
                   (p-eora (physical-elastic-moe-plan-gpu-dispatch store bank 0 1 bk #f))
                   (p-warm (physical-elastic-moe-plan-gpu-dispatch store bank 0 2 bk #f))
                   (p-gram (physical-elastic-moe-plan-gpu-dispatch store bank 0 1 bk #t)))
              (check (elastic-gpu-dispatch-plan-admitted? p-eora) => #t)
              (check (elastic-gpu-dispatch-plan-block-x p-eora) => exp-bx)
              (check (>= (fx* (elastic-gpu-dispatch-plan-grid-x p-eora) exp-bx) moed) => #t)
              (check (elastic-gpu-dispatch-plan-dtype-code p-eora) => 1)
              (check (elastic-gpu-dispatch-plan-eora-epilogue? p-eora) => #t)
              (check (elastic-gpu-dispatch-plan-dispatch-count p-eora) => 2)
              (check (elastic-gpu-dispatch-plan-dtype-code p-warm) => 1)
              (check (elastic-gpu-dispatch-plan-eora-epilogue? p-warm) => #f)
              (check (elastic-gpu-dispatch-plan-dispatch-count p-warm) => 1)
              (check (elastic-gpu-dispatch-plan-dtype-code p-gram) => 0)
              (check (elastic-gpu-dispatch-plan-eora-epilogue? p-gram) => #f)
              (check (elastic-gpu-dispatch-plan-dispatch-count p-gram) => 1)))
          '((metal . 32) (cuda . 32) (ascend . 16)))

        (let ((emitted (physical-elastic-moe-pack-gpu-dispatch-256b!
                         store bank 0 1 'ascend #f tape 0 77 88 10 11 12 13 14)))
          (check emitted => 2)
          (check (u8-ref-u32-le tape 4) => 77)
          (check (u8-ref-u32-le tape (fx+ +gpu-dispatch-record-bytes+ 4)) => 88))

        (let ((qbuf (q2-eora-matrix-q2-u8 (physical-expert-slab-q2-gate (physical-elastic-moe-slab-ref store 0 1)))))
          (u8vector-set! qbuf 5 (fxxor (u8vector-ref qbuf 5) 1))
          (let ((p-bad (physical-elastic-moe-plan-gpu-dispatch store bank 0 1 'metal #f)))
            (check (elastic-gpu-dispatch-plan-admitted? p-bad) => #f)
            (check (elastic-gpu-dispatch-plan-dispatch-count p-bad) => 0))
          (check (physical-elastic-moe-pack-gpu-dispatch-256b!
                   store bank 0 1 'metal #f tape 2 77 88 10 11 12 13 14) => 0))))

    (test-case "Real 4-layer GQA-MoE E2E forward with async refinement & zero-alloc exact cold-ring parity"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 4) (ne 8) (hdim 64) (moed 64) (vsz 32) (mseq 16)
                 (m      (model-create-gqa-moe nl hdim 2 2 1 ne 2 moed 32 vsz mseq 101))
                 (arena  (emmu-arena-create 64 65536))
                 (s-ref  (emmu-seq-create arena mseq))
                 (s-phys (emmu-seq-create arena mseq))
                 (bank   (create-intent-moe-bank nl ne base-core-cap: 1 cap-per-layer: 8))
                 (store  (create-physical-elastic-moe-store nl ne hdim moed
                           eora-rank: 2 power-iters: 2 ring-cap-bytes: 4096
                           backing-path: "/hermetic/vec-e2e-pbt.bin" async-eora-demote?: #t))
                 (mf     (create-edvm-seq-manifold mseq nl)))
            (let llp ((l 0))
              (when (fx< l nl)
                (let elp ((e 1))
                  (when (fx< e ne)
                    (intent-moe-hot-reload-expert! bank l e)
                    (elp (fx+ e 1))))
                (llp (fx+ l 1))))
            (physical-elastic-moe-bind-model-weights!
              store bank (model-prop m 'layers)
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (edvm-manifold-set-moe-residency-bank! mf bank)
            (attach-edvm-manifold! s-phys mf)

            (let llp ((l 0))
              (when (fx< l nl)
                (let elp ((e 1))
                  (when (fx< e ne)
                    (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank l e))
                    (elp (fx+ e 1))))
                (llp (fx+ l 1))))
            (check (physical-elastic-moe-pending-refinements store) => 28)
            (check (physical-elastic-moe-drain-refinements! store) => 28)
            (check (physical-elastic-moe-pending-refinements store) => 0)

            ;; Strict exact-lossless fail-closed achieves 0-ULP bit-exact parity via zero-alloc scratch cold-ring.
            (set! (intent-moe-bank-exact-lossless? bank) #t)
            (let-values (((t-ref _l1 h-ref) (forward-row-step! m s-ref 0 5 0 #t 0 nl #f))
                         ((t-phy _l2 h-phy) (forward-row-step! m s-phys 0 5 0 #t 0 nl #f)))
              (check t-phy => t-ref)
              (check h-phy => h-ref))

            ;; Fused Quad-LUT + EoRA path executes cleanly when exact-lossless? = #f.
            (set! (intent-moe-bank-exact-lossless? bank) #f)
            (let-values (((t-phy2 _l3 h-phy2) (forward-row-step! m s-phys 1 7 0 #t 0 nl #f)))
              (check (and (fixnum? t-phy2) (fx>= t-phy2 0) (fx< t-phy2 vsz)) => #t)
              (check (integer? h-phy2) => #t)
              (let ((st (physical-elastic-moe-store-stats store)))
                (check (fx> (cdr (assq 'fused-q2-eora-execs st)) 0) => #t)
                (check (cdr (assq 'refinements-installed st)) => 28)))

            ;; Verify unified single-.def Edvm exports new procedures and passes POO contract.
            (let ((ecore (.@ (.@ Edvm core) exports)))
              (check (procedure? (.@ ecore q2-eora-matvec-scalar-ref-f32!)) => #t)
              (check (procedure? (.@ ecore physical-elastic-moe-step-refinement!)) => #t)
              (check (procedure? (.@ ecore physical-elastic-moe-plan-gpu-dispatch)) => #t))
            (check (engine-contract-admissible? PhysicalElasticMoeSlabProto. #f) => #t)
            (physical-elastic-moe-store-close! store)))))))
