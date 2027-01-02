;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Lock-Free Cached RoPE Trigonometric Tables,
;;; Unboxed Cell Dot Product (`dot-f32/cell`), Flat Zero-Cons `EdvmGQA`
;;; Anchor/Interior Partitioning & Zero-Copy Scratch, and Reusable Worker
;;; `seal-u32` Buffer Equivalence (`0-ULP` parity + fail-closed tamper).

(import :std/test
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/ops/tensor-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/elastic-slab-lut-core
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab)

(export edvm-cached-rope-flat-partition-and-seal-reuse-pbt-test)

(def (%temp-path tag)
  (string-append "/tmp/kontinuum-rope-flat-seal-" tag "-"
                 (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000))))
                 ".bin"))

(def (%unlink-if-exists p)
  (when (file-exists? p) (delete-file p)))

(def (%f32-bits-exact? (a : :f32vector) (b : :f32vector))
  (and (fx= (f32vector-length a) (f32vector-length b))
       (let ((n (f32vector-length a)))
         (let lp ((i 0))
           (or (fx>= i n)
               (and (fl= (f32vector-ref a i) (f32vector-ref b i))
                    (lp (fx+ i 1))))))))

(def (%ref-rope-neox-f32! x x-off out out-off hd pos theta)
  (let* ((half (fxquotient hd 2))
         (fdim (exact->inexact hd))
         (fpos (exact->inexact pos)))
    (let lp ((i 0))
      (when (fx< i half)
        (let* ((inv (fl/ 1.0 (flexpt theta (fl/ (exact->inexact (fx* 2 i)) fdim))))
               (ang (fl* fpos inv))
               (c   (flcos ang))
               (s   (flsin ang))
               (x0  (f32vector-ref x (fx+ x-off i)))
               (x1  (f32vector-ref x (fx+ (fx+ x-off half) i))))
          (f32vector-set! out (fx+ out-off i) (fl- (fl* x0 c) (fl* x1 s)))
          (f32vector-set! out (fx+ (fx+ out-off half) i) (fl+ (fl* x0 s) (fl* x1 c))))
        (lp (fx+ i 1))))))

(def (%fill-det-f32! fv seed scale)
  (let ((n (f32vector-length fv)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! fv i (fl* scale (flsin (exact->inexact (fx+ seed (fx* i 17))))))
        (lp (fx+ i 1))))
    fv))

(def (%make-skewed-moe-model nl hdim nh nkv nexp topk moed shd vsz mseq seed hot-k)
  (let ((m (model-create-gqa-moe nl hdim nh nkv 1 nexp topk moed shd vsz mseq seed)))
    (model-set-moe-routing-kind! m 1)
    (let ((lvec (model-prop m 'layers)))
      (let llp ((l 0))
        (when (fx< l nl)
          (let ((lw (vector-ref lvec l))
                (bv (make-f32vector nexp -6.0)))
            (let elp ((e 0))
              (when (fx< e (fxmin hot-k nexp))
                (f32vector-set! bv e (fl- 10.0 (fl* 0.1 (exact->inexact e))))
                (elp (fx+ e 1))))
            (layer-weights-moe-router-bias-set! lw bv))
          (llp (fx+ l 1)))))
    m))

(def (%build-q2-eora-store m tag)
  (let* ((nl    (model-n-layers m))
         (nexp  (model-n-routed-experts m))
         (hdim  (model-hidden-dim m))
         (moed  (model-prop m 'moe-ffn-dim))
         (lvec  (model-prop m 'layers))
         (eb    (fx* (fx+ (fx* 2 moed hdim) (fx* hdim moed)) 4))
         (q2b   (fx+ (fx* 2 (elastic-slab-q2-bytes (fxquotient (fx* moed hdim) 32)))
                     (elastic-slab-q2-bytes (fxquotient (fx* hdim moed) 32))))
         (eorab (fx+ (fx* 2 (elastic-slab-eora-factor-bytes moed hdim 2))
                     (elastic-slab-eora-factor-bytes hdim moed 2)))
         (bank  (create-intent-moe-bank nl nexp base-core-cap: 0 cap-per-layer: nexp
                                        expert-bytes: eb q2-bytes: q2b eora-bytes: eorab
                                        exact-lossless?: #f))
         (gov   (create-uma-coexistent-moe-governor fg-reserve-mib: 4096))
         (path  (%temp-path tag))
         (store (create-physical-elastic-moe-store nl nexp hdim moed
                                                   eora-rank: 2 power-iters: 2
                                                   ring-cap-bytes: 4096 backing-path: path
                                                   async-eora-demote?: #f
                                                   exact-window-cap: 0)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let elp ((e 0))
          (when (fx< e nexp)
            (set! (intent-moe-slot-tier (intent-moe-slot-ref bank l e)) 'hot-resident)
            (elp (fx+ e 1))))
        (llp (fx+ l 1))))
    (physical-elastic-moe-bind-model-weights!
      store bank lvec layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
    (uma-coexist-attach-bank! gov bank auto-prewave-sync?: #f)
    (let ((burst (make-host-memory-telemetry 32768 4500 4500 4096 4096 2048 8192 0 0 0 15 24576 0 0 350 400 12 8 4 #t))
          (tgt-b (* nl nexp (fx+ q2b eorab))))
      (uma-coexist-sync-telemetry! gov bank telemetry: burst target-bytes-override: tgt-b))
    (values bank store path)))

(def edvm-cached-rope-flat-partition-and-seal-reuse-pbt-test
  (test-suite "Cached RoPE trig tables, dot-f32/cell, flat EdvmGQA partition, and worker seal-u32 reuse"

    (test-case "cached RoPE trig table is 0-ULP bit-exact across geometric growth, DRed shifts, and out-of-range fallback"
      (for-each
        (lambda (theta)
          (for-each
            (lambda (hd)
              (for-each
                (lambda (pos)
                  (let* ((src (%fill-det-f32! (make-f32vector (fx* 4 hd) 0.0) (fx+ hd (abs pos)) 1.3))
                         (got (f32vector-copy src))
                         (ref (f32vector-copy src)))
                    (rope-neox-f32! got 0 got 0 hd pos theta)
                    (%ref-rope-neox-f32! ref 0 ref 0 hd pos theta)
                    (check (%f32-bits-exact? got ref) => #t)
                    (let ((mh-got (f32vector-copy src))
                          (mh-ref (f32vector-copy src)))
                      (rope-neox-multi-head-f32! mh-got 0 4 hd pos theta)
                      (let hlp ((h 0))
                        (when (fx< h 4)
                          (%ref-rope-neox-f32! mh-ref (fx* h hd) mh-ref (fx* h hd) hd pos theta)
                          (hlp (fx+ h 1))))
                      (check (%f32-bits-exact? mh-got mh-ref) => #t))))
                '(0 1 15 16 17 31 32 63 64 127 128 255 256 511 512 1024 42 7 -1 70000)))
            '(16 32 64)))
        '(10000.0 500000.0)))

    (test-case "dot-f32/cell is 0-ULP bit-exact with dot-f32 and immune to dirty cell contents"
      (let ((cell (make-f64vector 2 0.0)))
        (for-each
          (lambda (n)
            (let ((a (%fill-det-f32! (make-f32vector (fx+ n 7) 0.0) (fx+ n 13) 1.7))
                  (b (%fill-det-f32! (make-f32vector (fx+ n 9) 0.0) (fx+ n 29) 1.9)))
              (for-each
                (lambda (poison)
                  (f64vector-set! cell 0 poison)
                  (let ((got (dot-f32/cell a 3 b 5 n cell))
                        (ref (dot-f32 a 3 b 5 n)))
                    (check (fl= got ref) => #t)))
                '(0.0 123456.789 -987654.321 +inf.0 -inf.0 +nan.0))))
          '(0 1 2 3 4 5 7 8 15 16 31 32 64 127))))

    (test-case "flat-array EdvmGQA partition and zero-copy scratch match fresh no-scratch 0-ULP across SGPT, CEGAR, and DRed"
      (for-each
        (lambda (canon-pre-rope?)
          (let* ((nl 2) (hdim 64) (nh 4) (nkv 2) (vsz 48) (mseq 64)
                 (m   (model-create-gqa-moe nl hdim nh nkv 1 0 0 0 64 vsz mseq 303))
                 (tpb (model-tokens-per-block m))
                 (bpb (model-kv-block-bytes m))
                 (ar1 (emmu-arena-create 64 bpb))
                 (ar2 (emmu-arena-create 64 bpb))
                 (ar3 (emmu-arena-create 64 bpb))
                 (pol (make-edvm-manifold-policy-from-proto)))
            (set! (edvm-manifold-policy-sink-blocks pol) 1)
            (set! (edvm-manifold-policy-local-blocks pol) 1)
            (set! (edvm-manifold-policy-canonical-pre-rope? pol) canon-pre-rope?)
            (set! (edvm-manifold-policy-cegar-enabled? pol) #t)
            (set! (edvm-manifold-policy-require-proof-gate? pol) #f)
            (with-cleanup
              (lambda ()
                (emmu-arena-destroy! ar1)
                (emmu-arena-destroy! ar2)
                (emmu-arena-destroy! ar3))
              (lambda ()
                (let* ((s2  (emmu-seq-create ar2 32))
                       (s3  (emmu-seq-create ar3 32))
                       (s3b (emmu-seq-create ar3 32))
                       (mf2 (create-edvm-seq-manifold mseq nl policy: pol))
                       (mf3 (create-edvm-seq-manifold mseq nl policy: pol))
                       (mf3b (create-edvm-seq-manifold mseq nl policy: pol))
                       (bc  (batch-ctx-create m 2 mseq)))
                  (batch-context-smp-workers-set! bc 2)
                  (attach-edvm-manifold! s2 mf2)
                  (attach-edvm-manifold! s3 mf3)
                  (attach-edvm-manifold! s3b mf3b)
                  (with-cleanup
                    (lambda () (batch-ctx-destroy! bc))
                    (lambda ()
                      (let lp ((p 0))
                        (when (fx< p 48)
                          (when (fx= p 12)
                            (edvm-manifold-set-active-clause! mf2 1 1)
                            (edvm-manifold-set-active-clause! mf3 1 1)
                            (edvm-manifold-set-active-clause! mf3b 1 1))
                          (when (fx= p 28)
                            (edvm-manifold-set-active-clause! mf2 0 1)
                            (edvm-manifold-set-active-clause! mf3 0 1)
                            (edvm-manifold-set-active-clause! mf3b 0 1)
                            (edvm-manifold-dred-retract-clause! mf2 1)
                            (edvm-manifold-dred-retract-clause! mf3 1)
                            (edvm-manifold-dred-retract-clause! mf3b 1))
                          (let ((tok (fxmodulo (fx+ (fx* p 5) 3) vsz)))
                            (let-values (((w2 l2 f2) (forward-row-step! m s2 p tok 0 #t 0 nl #f)))
                              (batch-reset! bc)
                              (batch-push-unmasked! bc s3 p tok)
                              (batch-push-unmasked! bc s3b p tok)
                              (batch-exec! m bc 1)
                              (check (s32vector-ref (batch-context-results bc) 0) => w2)
                              (check (u64vector-ref (batch-context-logits-fnv64 bc) 0) => f2)
                              (check (%f32-bits-exact? (vector-ref (batch-context-logits-rows bc) 0) l2) => #t)
                              (check (%f32-bits-exact? (vector-ref (batch-context-logits-rows bc) 1) l2) => #t)))
                          (lp (fx+ p 1))))
                      (check (edvm-seq-manifold-sgpt-blocks-skipped mf3)
                             => (edvm-seq-manifold-sgpt-blocks-skipped mf2))
                      (check (edvm-seq-manifold-cegar-msb-certified mf3)
                             => (edvm-seq-manifold-cegar-msb-certified mf2))
                      (check (edvm-seq-manifold-dred-excised-tokens mf3)
                             => (edvm-seq-manifold-dred-excised-tokens mf2))
                      (check (fx> (edvm-seq-manifold-dred-excised-tokens mf3) 0) => #t)
                      (check (fx> (batch-smp-scratch-reuse-hits bc) 0) => #t))))))))
        '(#t #f)))

    (test-case "reused worker seal-u32 is immune to prior dirty buffer contents and enforces fail-closed tamper rejection"
      (let ((su32 (make-u32vector 256 #xDEADBEEF)))
        (for-each
          (lambda (rows)
            (let* ((cols 64)
                   (w    (%fill-det-f32! (make-f32vector (fx* rows cols) 0.0) (fx+ rows 31) 0.5))
                   (qm   (pack-matrix-q2-0-emmu w 0 rows cols)))
              (let plp ((i 0))
                (when (fx< i 256)
                  (u32vector-set! su32 i (if (even? i) #xCAFEBABE #xDEADBEEF))
                  (plp (fx+ i 1))))
              (check (verify-q2-eora-matrix-seal? qm su32) => #t)
              (check (= (elastic-slab-q2-u8-seal
                          (q2-eora-matrix-rows qm) (q2-eora-matrix-cols qm)
                          (q2-eora-matrix-n-blocks qm) (q2-eora-matrix-q2-u8 qm) su32)
                        (q2-eora-matrix-seal-u64 qm))
                     => #t)
              (let ((buf (q2-eora-matrix-q2-u8 qm)))
                (u8vector-set! buf 0 (fxxor (u8vector-ref buf 0) 1))
                (check (verify-q2-eora-matrix-seal? qm su32) => #f))))
          '(32 64 96)))
      ;; End-to-end batched skewed MoE wave with reused worker seal-u32 + tamper rejection
      (let ((m (%make-skewed-moe-model 2 64 4 2 4 2 64 0 32 32 404 2)))
        (let-values (((bank store path) (%build-q2-eora-store m "skewed2hot")))
          (let* ((arena (emmu-arena-create 64 (model-kv-block-bytes m)))
                 (bc    (batch-ctx-create m 4 32))
                 (seqs  (make-vector 4 #f)))
            (batch-context-smp-workers-set! bc 4)
            (with-cleanup
              (lambda ()
                (batch-ctx-destroy! bc)
                (emmu-arena-destroy! arena)
                (%unlink-if-exists path))
              (lambda ()
                (let slp ((i 0))
                  (when (fx< i 4)
                    (let ((sq (emmu-seq-create arena 16))
                          (mf (create-edvm-seq-manifold 32 2)))
                      (edvm-manifold-set-moe-residency-bank! mf bank)
                      (attach-edvm-manifold! sq mf)
                      (vector-set! seqs i sq))
                    (slp (fx+ i 1))))
                (batch-reset! bc)
                (let plp ((i 0))
                  (when (fx< i 4)
                    (batch-push-unmasked! bc (vector-ref seqs i) 0 (fx+ i 1))
                    (plp (fx+ i 1))))
                (batch-exec! m bc 1)
                (check (fx> (physical-elastic-moe-store-fused-q2-eora-execs store) 0) => #t)
                ;; Flip 1 bit in expert 0 layer 0 q2-gate -> fail closed under worker seal-u32 reuse
                (let* ((sl0 (physical-elastic-moe-slab-ref store 0 0))
                       (buf (q2-eora-matrix-q2-u8 (physical-expert-slab-q2-gate sl0))))
                  (u8vector-set! buf 3 (fxxor (u8vector-ref buf 3) 1))
                  (batch-reset! bc)
                  (let plp ((i 0))
                    (when (fx< i 4)
                      (batch-push-unmasked! bc (vector-ref seqs i) 1 (fx+ i 2))
                      (plp (fx+ i 1))))
                  (check-exception (batch-exec! m bc 1) (lambda (e) (and (error? e) #t))))))))))))
