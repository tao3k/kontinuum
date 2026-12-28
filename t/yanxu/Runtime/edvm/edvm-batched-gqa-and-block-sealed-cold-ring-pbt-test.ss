;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Integration Test Suite for Cache-Line-Aligned Weight-Shared
;;; Batched GQA Q/K/V/O Projections and 1024B-Block Chunk-Invariant 8-Lane
;;; Unboxed Cold-Ring Sealing (`0-ULP` Parity & Fail-Closed Integrity).

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u8-put-f32-le!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-delete-file)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-block-device-open host-block-device-seek
                 host-block-device-write host-block-device-close!)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create emmu-seq-create)
        (only-in :tao3k/kontinuum/runtime/edvm/elastic-slab-codec
                 elastic-slab-word-seal-lanes elastic-slab-word-seal-u8)
        (only-in :tao3k/kontinuum/runtime/edvm/manifold-state
                 create-edvm-seq-manifold attach-edvm-manifold!
                 edvm-seq-manifold-moe-residency-bank-set!)
        (only-in :tao3k/kontinuum/runtime/edvm/intent-moe-residency
                 create-intent-moe-bank
                 intent-moe-bank-exact-lossless?-set!
                 intent-moe-bank-auto-coact-lookahead?-set!)
        (only-in :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
                 create-physical-elastic-moe-store physical-elastic-moe-store-close!
                 physical-elastic-moe-slab-ref physical-elastic-moe-bind-model-weights!
                 physical-elastic-write-cold-backing! physical-elastic-read-cold-into!
                 physical-expert-slab-cold-offset
                 physical-elastic-moe-store-stats)
        (only-in :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
                 +layer-linear-ssm+)
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create model-create-gqa-moe model-prop model-set-prop!
                 model-n-layers model-vocab-size
                 layer-weights-q-norm-set! layer-weights-k-norm-set!
                 layer-weights-v-norm-set! layer-weights-post-attn-norm-set!
                 layer-weights-wv-set! layer-weights-kind-set!
                 layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
        (only-in :tao3k/kontinuum/runtime/inference-engine/forward-kernels
                 forward-row-step!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/batch-gqa-attention
                 batch-layer-gqa-eligible?)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
                 batch-ctx-create batch-ctx-destroy! batch-reset!
                 batch-push-unmasked-ex! batch-exec! batch-result-token
                 batch-context-logits-rows batch-context-logits-fnv64
                 batch-set-smp-workers!))

(export edvm-batched-gqa-and-block-sealed-cold-ring-pbt-test)

(def (%mk-tmp-path tag)
  (string-append "/tmp/edvm_batched_gqa_block_seal_" tag ".bin"))

(def (%cleanup-file! path)
  (with-catch (lambda (_) (void)) (lambda () (host-storage-delete-file path))))

(def (%slice-f32 (src : :f32vector) (off : :fixnum) (len : :fixnum))
  (let ((dst (make-f32vector len 0.0)))
    (let lp ((i 0))
      (when (fx< i len)
        (f32vector-set! dst i (f32vector-ref src (fx+ off i)))
        (lp (fx+ i 1))))
    dst))

(def (%fill-norm-vec (n : :fixnum) (seed : :fixnum))
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (fl+ 0.85 (fl* 0.02 (exact->inexact (fxmodulo (fx+ i seed) 13)))))
        (lp (fx+ i 1))))
    v))

(def (%verify-batch-vs-oracle! model b-sz steps workers use-edvm? (k-eq-v? #f))
  (let* ((nl     (model-n-layers model))
         (vsz    (model-vocab-size model))
         (mseq   16)
         (arena1 (emmu-arena-create 256 32768))
         (arena2 (emmu-arena-create 256 32768))
         (seqs-b (make-vector b-sz #f))
         (seqs-r (make-vector b-sz #f))
         (bc     (batch-ctx-create model b-sz mseq)))
    (batch-set-smp-workers! bc workers)
    (let lp ((i 0))
      (when (fx< i b-sz)
        (let ((sb (emmu-seq-create arena1 mseq))
              (sr (emmu-seq-create arena2 mseq)))
          (when use-edvm?
            (attach-edvm-manifold! sb (create-edvm-seq-manifold mseq nl))
            (attach-edvm-manifold! sr (create-edvm-seq-manifold mseq nl)))
          (vector-set! seqs-b i sb)
          (vector-set! seqs-r i sr))
        (lp (fx+ i 1))))
    (try
      (let slp ((step 0))
        (when (fx< step steps)
          (batch-reset! bc)
          (let plp ((i 0))
            (when (fx< i b-sz)
              (batch-push-unmasked-ex! bc (vector-ref seqs-b i) step (fxmodulo (fx+ (fx* i 7) (fx* step 5) 3) vsz) #t)
              (plp (fx+ i 1))))
          (batch-exec! model bc 1)
          (let clp ((i 0))
            (when (fx< i b-sz)
              (let ((tok (fxmodulo (fx+ (fx* i 7) (fx* step 5) 3) vsz)))
                (let-values (((rtok rlog rfnv)
                              (forward-row-step! model (vector-ref seqs-r i) step tok #f #t 0 nl #f)))
                  (check (batch-result-token bc i) => rtok)
                  (check (u64vector-ref (batch-context-logits-fnv64 bc) i) => rfnv)
                  (check (f32-bit-equal? (vector-ref (batch-context-logits-rows bc) i) rlog) => #t)))
              (clp (fx+ i 1))))
          (slp (fx+ step 1))))
      (finally
        (batch-ctx-destroy! bc)))))

(def edvm-batched-gqa-and-block-sealed-cold-ring-pbt-test
  (test-suite "EDVM Batched Weight-Shared GQA & 1024B-Block Sealed Cold-Ring PBT"

    (test-case "1024B-block 8-lane seal is chunk-size invariant across arbitrary aligned splits and detects every 1-bit flip"
      (let ((u32-sc (make-u32vector 4096 0)))
        (for-each
          (lambda (total-len)
            (let ((buf (make-u8vector total-len 0)))
              (let init ((i 0))
                (when (fx< i total-len)
                  (u8vector-set! buf i (fxand (fx+ (fx* i 31) 17) 255))
                  (init (fx+ i 1))))
              (let-values (((rlo rhi) (elastic-slab-word-seal-lanes 12345 67890 buf 0 total-len))
                           ((slo shi) (elastic-slab-word-seal-lanes 12345 67890 buf 0 total-len u32-sc)))
                (check (= rlo slo) => #t)
                (check (= rhi shi) => #t)
                ;; Streaming over any 1024B-aligned chunk cap matches single-shot bit-exact.
                (for-each
                  (lambda (csz)
                    (let lp ((pos 0) (lo 12345) (hi 67890))
                      (if (fx>= pos total-len)
                        (begin (check (= lo rlo) => #t) (check (= hi rhi) => #t))
                        (let ((end (fxmin total-len (fx+ pos csz))))
                          (let-values (((lo1 hi1) (elastic-slab-word-seal-lanes lo hi buf pos end u32-sc)))
                            (lp end lo1 hi1))))))
                  '(1024 2048 4096 8192)))))
          '(0 7 512 1024 2500 4099 12345))
        ;; Single-bit flip sensitivity across every word lane in a 1024B block + 4B/1B tail.
        (let* ((len 1031)
               (buf (make-u8vector len 0)))
          (let init ((i 0))
            (when (fx< i len)
              (u8vector-set! buf i (fxand (fx+ (fx* i 19) 5) 255))
              (init (fx+ i 1))))
          (let ((base (elastic-slab-word-seal-u8 7 13 buf 0 len)))
            (for-each
              (lambda (bpos)
                (let ((orig (u8vector-ref buf bpos)))
                  (u8vector-set! buf bpos (fxxor orig 1))
                  (check (not (= (elastic-slab-word-seal-u8 7 13 buf 0 len) base)) => #t)
                  (u8vector-set! buf bpos orig)))
              '(0 4 8 12 16 20 24 28 32 60 124 252 508 1020 1024 1028 1030))))))

    (test-case "Cold-ring write/read preserves exact seal across non-aligned ring caps and fails closed on disk tamper"
      (let ((path (%mk-tmp-path "tamper")))
        (%cleanup-file! path)
        (try
          (for-each
            (lambda (rcap)
              (%cleanup-file! path)
              (let* ((hdim 48) (moed 32) (n1 (fx* hdim moed))
                     (store (create-physical-elastic-moe-store 1 2 hdim moed ring-cap-bytes: rcap backing-path: path))
                     (sl (physical-elastic-moe-slab-ref store 0 1))
                     (wg (make-f32vector n1 0.0)) (wu (make-f32vector n1 0.0)) (wd (make-f32vector n1 0.0))
                     (rg (make-f32vector n1 0.0)) (ru (make-f32vector n1 0.0)) (rd (make-f32vector n1 0.0)))
                (let init ((i 0))
                  (when (fx< i n1)
                    (f32vector-set! wg i (fl* 0.01 (exact->inexact (fx- (fxmodulo i 29) 14))))
                    (f32vector-set! wu i (fl* -0.02 (exact->inexact (fx- (fxmodulo i 23) 11))))
                    (f32vector-set! wd i (fl* 0.015 (exact->inexact (fx- (fxmodulo i 31) 15))))
                    (init (fx+ i 1))))
                (physical-elastic-write-cold-backing! store sl wg wu wd)
                (check (physical-elastic-read-cold-into! store sl rg ru rd) => #t)
                (check (f32-bit-equal? wg rg) => #t)
                (check (f32-bit-equal? wu ru) => #t)
                (check (f32-bit-equal? wd rd) => #t)
                ;; Corrupt 1 byte on disk and verify fail-closed rejection
                (let ((dev (host-block-device-open path #f))
                      (bad (make-u8vector 1 #xFF)))
                  (host-block-device-seek dev (+ (physical-expert-slab-cold-offset sl) 137) 'set)
                  (host-block-device-write dev bad 0 1)
                  (host-block-device-close! dev))
                (check (physical-elastic-read-cold-into! store sl rg ru rd) => #f)
                (physical-elastic-moe-store-close! store)))
            '(1024 1036 1536 4096))
          (finally (%cleanup-file! path)))))

    (test-case "Weight-shared batched GQA achieves 0-ULP parity across Dense, MoE+EDVM, QK-Norm/V-Norm/k-eq-v/Post-Attn-Norm, and eligibility guards"
      ;; 1. Standard GQA+MoE+Shared-FFN with EDVM manifold (qdim != kvdim, B=8, 4 workers & 1 worker)
      (let ((m-moe (model-create-gqa-moe 2 64 8 2 1 8 2 64 32 64 16 7001)))
        (check (batch-layer-gqa-eligible? m-moe (vector-ref (model-prop m-moe 'layers) 0) 8) => #t)
        (check (batch-layer-gqa-eligible? m-moe (vector-ref (model-prop m-moe 'layers) 0) 1) => #t)
        (check (batch-layer-gqa-eligible? m-moe (vector-ref (model-prop m-moe 'layers) 0) 0) => #f)
        (%verify-batch-vs-oracle! m-moe 8 3 4 #t)
        (%verify-batch-vs-oracle! m-moe 5 2 1 #f))
      ;; 2. GQA with k-eq-v=1 (wv=#f) + QK-Norm + V-Norm + Post-Attn-Norm + Softcap
      (let* ((m-keqv (model-create 2 64 4 2 128 64 16 7002))
             (lvec   (model-prop m-keqv 'layers))
             (hd     16))
        (model-set-prop! m-keqv 'attention-k-eq-v 1)
        (model-set-prop! m-keqv 'attn-logit-softcap 30.0)
        (let lp ((l 0))
          (when (fx< l 2)
            (let ((lw (vector-ref lvec l)))
              (layer-weights-wv-set! lw #f)
              (layer-weights-q-norm-set! lw (%fill-norm-vec hd (fx+ l 1)))
              (layer-weights-k-norm-set! lw (%fill-norm-vec hd (fx+ l 3)))
              (layer-weights-v-norm-set! lw (%fill-norm-vec hd (fx+ l 5)))
              (layer-weights-post-attn-norm-set! lw (%fill-norm-vec 64 (fx+ l 7))))
            (lp (fx+ l 1))))
        (%verify-batch-vs-oracle! m-keqv 8 3 4 #t #t)
        (%verify-batch-vs-oracle! m-keqv 4 2 4 #f #t))
      ;; 3. Eligibility guard rejects linear SSM layers cleanly
      (let* ((m-ssm (model-create 2 64 4 2 128 64 16 7003))
             (lw0   (vector-ref (model-prop m-ssm 'layers) 0)))
        (layer-weights-kind-set! lw0 +layer-linear-ssm+)
        (check (batch-layer-gqa-eligible? m-ssm lw0 8) => #f)))

    (test-case "STRICT-LOWRAM (81.25% cold) with 1024B-block seal & worker mv-cell reuse matches Dense 0-ULP bit-exact"
      (let ((path (%mk-tmp-path "strict_lowram")))
        (%cleanup-file! path)
        (try
          (let* ((nl 2) (hdim 64) (nexp 8) (topk 2) (moed 64) (shd 32) (vsz 64) (mseq 16) (b-sz 8)
                 (m-dense (model-create-gqa-moe nl hdim 4 2 1 nexp topk moed shd vsz mseq 8081))
                 (m-strict (model-create-gqa-moe nl hdim 4 2 1 nexp topk moed shd vsz mseq 8081))
                 (store (create-physical-elastic-moe-store
                          nl nexp hdim moed eora-rank: 2 ring-cap-bytes: 4096
                          backing-path: path exact-window-cap: 4 async-stage-cap: 4))
                 (bank  (create-intent-moe-bank nl nexp))
                 (lvec  (model-prop m-strict 'layers))
                 (arena-d (emmu-arena-create 256 32768))
                 (arena-s (emmu-arena-create 256 32768))
                 (bc-d (batch-ctx-create m-dense b-sz mseq))
                 (bc-s (batch-ctx-create m-strict b-sz mseq))
                 (seqs-d (make-vector b-sz #f))
                 (seqs-s (make-vector b-sz #f)))
            (intent-moe-bank-exact-lossless?-set! bank #t)
            (intent-moe-bank-auto-coact-lookahead?-set! bank #t)
            (physical-elastic-moe-bind-model-weights!
              store bank lvec
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (batch-set-smp-workers! bc-d 4)
            (batch-set-smp-workers! bc-s 4)
            (let ilp ((i 0))
              (when (fx< i b-sz)
                (let ((sd (emmu-seq-create arena-d mseq))
                      (ss (emmu-seq-create arena-s mseq))
                      (mfd (create-edvm-seq-manifold mseq nl))
                      (mfs (create-edvm-seq-manifold mseq nl)))
                  (edvm-seq-manifold-moe-residency-bank-set! mfs bank)
                  (attach-edvm-manifold! sd mfd)
                  (attach-edvm-manifold! ss mfs)
                  (vector-set! seqs-d i sd)
                  (vector-set! seqs-s i ss))
                (ilp (fx+ i 1))))
            (try
              (let slp ((step 0))
                (when (fx< step 4)
                  (batch-reset! bc-d)
                  (batch-reset! bc-s)
                  (let plp ((i 0))
                    (when (fx< i b-sz)
                      (let ((tok (fxmodulo (fx+ (fx* i 5) (fx* step 3) 1) vsz)))
                        (batch-push-unmasked-ex! bc-d (vector-ref seqs-d i) step tok #t)
                        (batch-push-unmasked-ex! bc-s (vector-ref seqs-s i) step tok #t))
                      (plp (fx+ i 1))))
                  (batch-exec! m-dense bc-d 1)
                  (batch-exec! m-strict bc-s 1)
                  (let clp ((i 0))
                    (when (fx< i b-sz)
                      (check (batch-result-token bc-s i) => (batch-result-token bc-d i))
                      (check (u64vector-ref (batch-context-logits-fnv64 bc-s) i)
                             => (u64vector-ref (batch-context-logits-fnv64 bc-d) i))
                      (check (f32-bit-equal? (vector-ref (batch-context-logits-rows bc-s) i)
                                             (vector-ref (batch-context-logits-rows bc-d) i))
                             => #t)
                      (clp (fx+ i 1))))
                  (slp (fx+ step 1))))
              (let ((st (physical-elastic-moe-store-stats store)))
                (check (cdr (assq 'seal-rejects st)) => 0)
                (check (> (cdr (assq 'exact-window-hits st)) 0) => #t))
              (finally
                (batch-ctx-destroy! bc-d)
                (batch-ctx-destroy! bc-s)
                (physical-elastic-moe-store-close! store))))
          (finally (%cleanup-file! path)))))))
