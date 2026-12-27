;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Integration Test Suite for Zero-Allocation Per-Worker SMP
;;; Forward Scratch Arenas, Hermetic Virtual-Thread Dispatch Safety, and Bulk
;;; Endian-Safe Cold-Ring FP32 Stream Codec.

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 host-little-endian?
                 f32vector-blit-to-u8-le! u8-le-blit-to-f32vector!
                 u8-put-f32-le! u8-ref-f32-le f32-bit-equal?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-delete-file)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 make-hermetic-host-thread-capability with-host-thread-capability)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create emmu-seq-create)
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state
                 create-edvm-seq-manifold attach-edvm-manifold!)
        (only-in :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
                 create-physical-elastic-moe-store physical-elastic-moe-store-close!
                 physical-elastic-moe-slab-ref
                 physical-elastic-write-cold-backing! physical-elastic-read-cold-into!
                 physical-expert-slab-cold-seal-u64)
        (only-in :tao3k/kontinuum/runtime/edvm/elastic-slab-codec
                 elastic-slab-word-seal-lanes)
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create-gqa-moe model-create)
        (only-in :tao3k/kontinuum/runtime/inference-engine/forward-kernels
                 forward-row-step!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
                 batch-ctx-create batch-ctx-destroy! batch-reset!
                 batch-push-unmasked! batch-push-unmasked-ex!
                 batch-exec! batch-exec-rows-core! batch-result-token
                 batch-context-logits-rows batch-context-logits-fnv64
                 batch-set-smp-workers! batch-smp-pool-spawn-count
                 batch-smp-pool-dispatch-count batch-smp-scratch-reuse-hits))

(export edvm-zero-alloc-smp-scratch-and-bulk-cold-ring-pbt-test)

(def (%mk-tmp-path tag)
  (string-append "/tmp/edvm_bulk_cold_ring_" tag ".bin"))

(def (%cleanup-file! path)
  (with-catch (lambda (_) (void)) (lambda () (host-storage-delete-file path))))

(def (%scalar-seal layer eid wg wu wd)
  (let* ((n1 (f32vector-length wg)) (n2 (f32vector-length wu)) (n3 (f32vector-length wd))
         (tot-f (fx+ n1 (fx+ n2 n3)))
         (u8 (make-u8vector (fx* tot-f 4) 0))
         (lo0 (fxand (fx* (fxxor (fxand (fx* (fxxor 2166136261 layer) 16777619) #xFFFFFFFF) eid) 16777619) #xFFFFFFFF))
         (hi0 (fxand (fx* (fxxor (fxand (fx* (fxxor 331804471 eid) 16777619) #xFFFFFFFF) layer) 16777619) #xFFFFFFFF)))
    (let lp ((i 0))
      (when (fx< i tot-f)
        (let ((v (cond ((fx< i n1) (f32vector-ref wg i))
                       ((fx< i (fx+ n1 n2)) (f32vector-ref wu (fx- i n1)))
                       (else (f32vector-ref wd (fx- i (fx+ n1 n2)))))))
          (u8-put-f32-le! u8 (fx* i 4) v))
        (lp (fx+ i 1))))
    (let-values (((lo1 hi1) (elastic-slab-word-seal-lanes lo0 hi0 u8 0 (u8vector-length u8))))
      (bitwise-ior (arithmetic-shift hi1 32) lo1))))

(def edvm-zero-alloc-smp-scratch-and-bulk-cold-ring-pbt-test
  (test-suite "EDVM Zero-Alloc SMP Forward Scratch & Bulk Cold-Ring Stream Codec PBT"

    (test-case "Std.Ops bulk f32 <-> u8 LE blit matches scalar bit-exact across offsets and IEEE-754 extrema"
      (let* ((vals (f32vector 0.0 -0.0 1.0 -1.0 3.1415927 -1.25e-20 65504.0 -65504.0
                              1.1754944e-38 3.4028235e38 0.5 -0.25 42.75 -99.125 7.0 -8.0))
             (n    (f32vector-length vals))
             (u-bulk (make-u8vector (fx+ 12 (fx* n 4)) #xA5))
             (u-scal (make-u8vector (fx+ 12 (fx* n 4)) #xA5))
             (out    (make-f32vector (fx+ n 4) -7.5)))
        (f32vector-blit-to-u8-le! vals 2 u-bulk 8 (fx- n 3))
        (let lp ((k 0))
          (when (fx< k (fx- n 3))
            (u8-put-f32-le! u-scal (fx+ 8 (fx* k 4)) (f32vector-ref vals (fx+ 2 k)))
            (lp (fx+ k 1))))
        (check (equal? u-bulk u-scal) => #t)
        (u8-le-blit-to-f32vector! u-bulk 8 out 3 (fx- n 3))
        (let lp ((k 0))
          (when (fx< k (fx- n 3))
            (check (= (##flonum->ieee754-32 (f32vector-ref out (fx+ 3 k)))
                      (##flonum->ieee754-32 (f32vector-ref vals (fx+ 2 k))))
                   => #t)
            (lp (fx+ k 1))))
        ;; Sentinel flanking elements untouched
        (check (= (##flonum->ieee754-32 (f32vector-ref out 0)) (##flonum->ieee754-32 -7.5)) => #t)
        (check (= (##flonum->ieee754-32 (f32vector-ref out 2)) (##flonum->ieee754-32 -7.5)) => #t)
        ;; Out-of-bounds guard raises deterministically
        (check (with-catch (lambda (_) #t)
                           (lambda () (f32vector-blit-to-u8-le! vals 0 u-bulk 16 n) #f))
               => #t)
        (check (with-catch (lambda (_) #t)
                           (lambda () (u8-le-blit-to-f32vector! u-bulk 0 out 5 n) #f))
               => #t)))

    (test-case "Segmented bulk cold-ring write/read preserves 0-ULP roundtrip and exact 64-bit seal across small ring sizes"
      (let* ((path (%mk-tmp-path "seg_roundtrip")))
        (%cleanup-file! path)
        (try
          (for-each
            (lambda (rcap)
              (%cleanup-file! path)
              (let* ((hdim 32) (moed 24)
                     (n1 (fx* moed hdim)) (n3 (fx* hdim moed))
                     (store (create-physical-elastic-moe-store
                              2 4 hdim moed ring-cap-bytes: rcap backing-path: path))
                     (sl (physical-elastic-moe-slab-ref store 1 2))
                     (wg (make-f32vector n1 0.0))
                     (wu (make-f32vector n1 0.0))
                     (wd (make-f32vector n3 0.0))
                     (rg (make-f32vector n1 0.0))
                     (ru (make-f32vector n1 0.0))
                     (rd (make-f32vector n3 0.0)))
                (let lp ((i 0))
                  (when (fx< i n1)
                    (f32vector-set! wg i (exact->inexact (* 0.01 (- (fxmodulo i 37) 18))))
                    (f32vector-set! wu i (exact->inexact (* -0.02 (- (fxmodulo i 29) 14))))
                    (f32vector-set! wd i (exact->inexact (* 0.03 (- (fxmodulo i 41) 20))))
                    (lp (fx+ i 1))))
                (f32vector-set! wg 0 -0.0)
                (f32vector-set! wu (fx- n1 1) 1.1754944e-38)
                (f32vector-set! wd 7 -65504.0)
                (physical-elastic-write-cold-backing! store sl wg wu wd)
                (check (= (physical-expert-slab-cold-seal-u64 sl)
                          (%scalar-seal 1 2 wg wu wd))
                       => #t)
                (check (physical-elastic-read-cold-into! store sl rg ru rd) => #t)
                (check (f32-bit-equal? wg rg) => #t)
                (check (f32-bit-equal? wu ru) => #t)
                (check (f32-bit-equal? wd rd) => #t)
                (physical-elastic-moe-store-close! store)))
            '(1024 1036 2048 4096 65536))
          (finally (%cleanup-file! path)))))

    (test-case "Zero-alloc per-worker scratch achieves 0-ULP parity vs fresh single-row oracle across GQA+MoE+Dense and argmax-only mode"
      (let* ((nl 2) (hdim 64) (nexp 8) (topk 2) (moed 64) (shd 32) (vsz 64) (mseq 16)
             (m-moe   (model-create-gqa-moe nl hdim 2 2 1 nexp topk moed shd vsz mseq 4242))
             (m-dense (model-create nl hdim 2 2 128 vsz mseq 5252))
             (arena1  (emmu-arena-create 128 16384))
             (arena2  (emmu-arena-create 128 16384))
             (arena3  (emmu-arena-create 128 16384))
             (arena4  (emmu-arena-create 128 16384))
             (b-sz    4)
             (seqs-p  (let lp ((i 0) (acc '()))
                        (if (fx>= i b-sz) (list->vector (reverse acc))
                          (let* ((s  (emmu-seq-create arena1 16))
                                 (mf (create-edvm-seq-manifold mseq nl)))
                            (attach-edvm-manifold! s mf)
                            (lp (fx+ i 1) (cons s acc))))))
             (seqs-r  (let lp ((i 0) (acc '()))
                        (if (fx>= i b-sz) (list->vector (reverse acc))
                          (let* ((s  (emmu-seq-create arena2 16))
                                 (mf (create-edvm-seq-manifold mseq nl)))
                            (attach-edvm-manifold! s mf)
                            (lp (fx+ i 1) (cons s acc))))))
             (dseqs-p (let lp ((i 0) (acc '()))
                        (if (fx>= i b-sz) (list->vector (reverse acc))
                          (lp (fx+ i 1) (cons (emmu-seq-create arena3 16) acc)))))
             (dseqs-r (let lp ((i 0) (acc '()))
                        (if (fx>= i b-sz) (list->vector (reverse acc))
                          (lp (fx+ i 1) (cons (emmu-seq-create arena4 16) acc)))))
             (bc-moe   (batch-ctx-create m-moe b-sz mseq))
             (bc-dense (batch-ctx-create m-dense b-sz mseq)))
        (try
          (batch-set-smp-workers! bc-moe 4)
          (batch-set-smp-workers! bc-dense 4)
          ;; Run 4 waves on GQA+MoE+EDVM: first 2 waves want-logits=#t, next 2 waves argmax-only (#f)
          (let wlp ((pos 0))
            (when (fx< pos 4)
              (let ((wl? (fx< pos 2)))
                (batch-reset! bc-moe)
                (let plp ((i 0))
                  (when (fx< i b-sz)
                    (batch-push-unmasked-ex! bc-moe (vector-ref seqs-p i) pos (fxmodulo (fx+ 3 (fx* pos 7) i) vsz) (if wl? 1 0))
                    (plp (fx+ i 1))))
                (batch-exec-rows-core! m-moe bc-moe (if wl? 1 0) #f)
                (let clp ((i 0))
                  (when (fx< i b-sz)
                    (let-values (((ref-tok ref-lg ref-fnv)
                                  (forward-row-step! m-moe (vector-ref seqs-r i) pos
                                                     (fxmodulo (fx+ 3 (fx* pos 7) i) vsz) #f wl? 0 nl #f)))
                      (check (batch-result-token bc-moe i) => ref-tok)
                      (check (u64vector-ref (batch-context-logits-fnv64 bc-moe) i) => ref-fnv)
                      (if wl?
                        (check (f32-bit-equal? (vector-ref (batch-context-logits-rows bc-moe) i) ref-lg) => #t)
                        (check (vector-ref (batch-context-logits-rows bc-moe) i) => #f)))
                    (clp (fx+ i 1)))))
              (wlp (fx+ pos 1))))
          (check (batch-smp-pool-spawn-count bc-moe) => 3)
          (check (fx> (batch-smp-scratch-reuse-hits bc-moe) 0) => #t)
          ;; Run 3 waves on GQA+Dense FFN (argmax-only) verifying 0-ULP parity and FFN scratch reuse
          (let wlp ((pos 0))
            (when (fx< pos 3)
              (batch-reset! bc-dense)
              (let plp ((i 0))
                (when (fx< i b-sz)
                  (batch-push-unmasked-ex! bc-dense (vector-ref dseqs-p i) pos (fxmodulo (fx+ 5 (fx* pos 11) i) vsz) 0)
                  (plp (fx+ i 1))))
              (batch-exec-rows-core! m-dense bc-dense 0 #f)
              (let clp ((i 0))
                (when (fx< i b-sz)
                  (let-values (((ref-tok _ref-lg ref-fnv)
                                (forward-row-step! m-dense (vector-ref dseqs-r i) pos
                                                   (fxmodulo (fx+ 5 (fx* pos 11) i) vsz) #f #f 0 nl #f)))
                    (check (batch-result-token bc-dense i) => ref-tok)
                    (check (u64vector-ref (batch-context-logits-fnv64 bc-dense) i) => ref-fnv))
                  (clp (fx+ i 1))))
              (wlp (fx+ pos 1))))
          (check (batch-smp-pool-spawn-count bc-dense) => 3)
          (check (fx> (batch-smp-scratch-reuse-hits bc-dense) 0) => #t)
          (finally
            (batch-ctx-destroy! bc-moe)
            (batch-ctx-destroy! bc-dense)))))

    (test-case "Hermetic virtual-thread capability executes batch-exec! deadlock-free with zero helper spawns and 0-ULP parity"
      (let* ((nl 2) (hdim 64) (nexp 4) (topk 2) (moed 32) (shd 16) (vsz 32) (mseq 8)
             (m      (model-create-gqa-moe nl hdim 2 2 1 nexp topk moed shd vsz mseq 7373))
             (arena1 (emmu-arena-create 64 16384))
             (arena2 (emmu-arena-create 64 16384))
             (s0     (emmu-seq-create arena1 8)) (s1 (emmu-seq-create arena1 8))
             (r0     (emmu-seq-create arena2 8)) (r1 (emmu-seq-create arena2 8))
             (bc     (batch-ctx-create m 2 mseq))
             (hcap   (make-hermetic-host-thread-capability)))
        (try
          (batch-set-smp-workers! bc 4)
          (with-host-thread-capability hcap
            (lambda ()
              (batch-reset! bc)
              (batch-push-unmasked! bc s0 0 2)
              (batch-push-unmasked! bc s1 0 5)
              (check (batch-exec! m bc 1) => 2)
              (check (batch-smp-pool-spawn-count bc) => 0)
              (check (batch-smp-pool-dispatch-count bc) => 0)))
          (let-values (((t0 lg0 f0) (forward-row-step! m r0 0 2 #f #t 0 nl #f))
                       ((t1 lg1 f1) (forward-row-step! m r1 0 5 #f #t 0 nl #f)))
            (check (batch-result-token bc 0) => t0)
            (check (batch-result-token bc 1) => t1)
            (check (u64vector-ref (batch-context-logits-fnv64 bc) 0) => f0)
            (check (u64vector-ref (batch-context-logits-fnv64 bc) 1) => f1)
            (check (f32-bit-equal? (vector-ref (batch-context-logits-rows bc) 0) lg0) => #t)
            (check (f32-bit-equal? (vector-ref (batch-context-logits-rows bc) 1) lg1) => #t))
          (finally (batch-ctx-destroy! bc)))))))
