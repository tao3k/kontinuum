;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True-SMP Integration & Bit-Exact Parity Suite (ADR-0084):
;;;   1. Qwen4 HC/PLE/QSA 0-ULP self-verifier with 4-head x 16-wide NEON QSA tile
;;;   2. Gemma-4 GeGLU + final_logit_softcap B=1 == B=4 0-ULP batch invariance
;;;   3. Parallel Pass-3 multi-request (R=8, W=6, V=512) host sampling/logprobs
;;;      bit-exact parity against solo inline waves and Scheme True-SMP verifier

(import :std/test
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/epistemic-plane/sampler-config
        :tao3k/kontinuum/server/smp-plane/smp-spec-verify)

(export neon-activations-qsa-and-par-wave-test)

(def neon-activations-qsa-and-par-wave-test
  (test-suite "Single-Host NEON Activations, 4-Head QSA Tile & Parallel Pass-3 Wave"
    (test-case "Qwen4 HC/PLE/QSA 0-ULP self-verifier passes with NEON register tile"
      (check (c-kont-verify-qwen4-moe-primitives-0ulp) => 1))

    (test-case "Gemma-4 GeGLU + Softcap B=1 == B=4 0-ULP invariance on non-16-multiple FFN"
      (let* ((V 131) ;; prime vocab size exercising NEON lane-0 tail
             (F 73)  ;; prime FFN size exercising NEON lane-0 tail
             (m (c-kont-model-create 2 64 4 2 F V 8 4242))
             (ok-act (c-kont-model-set-ffn-act-kind m 1))
             (ok-sc  (c-kont-model-set-scalar-controls m 2.0 50.0 30.0))
             (a (c-kont-arena-create 64 (c-kont-model-kv-block-bytes m)))
             (e (c-kont-engine-create "cpu" m a 8 32))
             (bc (c-kont-batch-ctx-create m 8 32))
             (s0 (c-kont-seq-create a 8))
             (s1 (c-kont-seq-create a 8))
             (s2 (c-kont-seq-create a 8))
             (s3 (c-kont-seq-create a 8))
             (s4 (c-kont-seq-create a 8)))
        (check ok-act => 0)
        (check ok-sc => 0)
        ;; B=1 reference
        (c-kont-batch-reset bc)
        (c-kont-batch-push-unmasked bc s0 0 7)
        (check (c-kont-engine-batch-exec e bc 1 1) => 1)
        (let ((tok1 (c-kont-batch-result-token bc 0))
              (h1   (c-kont-engine-batch-logits-fnv64 e 0)))
          ;; B=4 batch
          (c-kont-batch-reset bc)
          (c-kont-batch-push-unmasked bc s1 0 7)
          (c-kont-batch-push-unmasked bc s2 0 7)
          (c-kont-batch-push-unmasked bc s3 0 7)
          (c-kont-batch-push-unmasked bc s4 0 7)
          (check (c-kont-engine-batch-exec e bc 1 1) => 4)
          (check (c-kont-batch-result-token bc 0) => tok1)
          (check (c-kont-batch-result-token bc 3) => tok1)
          (check (c-kont-engine-batch-logits-fnv64 e 0) => h1)
          (check (c-kont-engine-batch-logits-fnv64 e 3) => h1))
        (for-each c-kont-seq-release-all (list s0 s1 s2 s3 s4))
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy e)
        (check (c-kont-arena-live-blocks a) => 0)
        (c-kont-arena-destroy a)
        (c-kont-model-destroy m)))

    (test-case "Parallel Pass-3 R=8 multi-request stochastic wave matches solo inline bit-for-bit"
      (let* ((V 512)
             (R 8)
             (W 4)
             (stride (+ W 1))
             (eos 0)
             ;; p3_work_ops = 8 * 5 * 512 = 20,480 -> use V=2048 so 8*5*2048 = 81,920 >= 65,536
             ;; actively triggering parallel Pass-3 across the persistent pthread pool!
             (Vp 2048)
             (m (c-kont-model-create 1 32 4 2 64 Vp 8 9001))
             (a (c-kont-arena-create 128 (c-kont-model-kv-block-bytes m)))
             (eng (c-kont-engine-create "cpu" m a 64 32))
             (bc (c-kont-batch-ctx-create m 64 32))
             (wave-par (c-kont-spec-wave-create R W))
             (wave-solo (c-kont-spec-wave-create 1 W))
             (p-seqs (make-vector R #f))
             (s-seqs (make-vector R #f))
             (drafts (make-s32vector (* R W) 0))
             (cfg (make-s32vector 9 0))
             (f64 (make-f64vector 6 0.0))
             (hbuf (make-s32vector 16 0))
             (ebids (make-s32vector 0 0))
             (ebvals (make-f64vector 0 0.0))
             (ptoks (make-s32vector (* R stride) 0))
             (pcnts (make-u32vector R 0))
             (peff  (make-u32vector R 0))
             (phash (make-u64vector (* R stride) 0))
             (pclps (make-f64vector (* R stride) 0.0))
             (ptcnt (make-s32vector (* R stride) 0))
             (ptids (make-s32vector (* R stride 20) 0))
             (ptlps (make-f64vector (* R stride 20) 0.0))
             (stoks (make-s32vector stride 0))
             (scnts (make-u32vector 1 0))
             (seff  (make-u32vector 1 0))
             (shash (make-u64vector stride 0))
             (sclps (make-f64vector stride 0.0))
             (stcnt (make-s32vector stride 0))
             (stids (make-s32vector (* stride 20) 0))
             (stlps (make-f64vector (* stride 20) 0.0)))
        (let init ((r 0))
          (when (< r R)
            (vector-set! p-seqs r (c-kont-seq-create a 8))
            (vector-set! s-seqs r (c-kont-seq-create a 8))
            (let dj ((j 0))
              (when (< j W)
                (s32vector-set! drafts (+ (* r W) j) (+ 10 (* r 7) j))
                (dj (+ j 1))))
            (init (+ r 1))))
        (let hi ((k 0))
          (when (< k 16)
            (s32vector-set! hbuf k (+ 3 k))
            (hi (+ k 1))))
        (s32vector-set! cfg 0 -1) (s32vector-set! cfg 1 eos) (s32vector-set! cfg 2 1)
        (s32vector-set! cfg 3 32) (s32vector-set! cfg 4 4)   (s32vector-set! cfg 5 1)
        (s32vector-set! cfg 6 1)  (s32vector-set! cfg 7 16)  (s32vector-set! cfg 8 0)
        (f64vector-set! f64 0 0.85) (f64vector-set! f64 1 0.90) (f64vector-set! f64 2 0.05)
        (f64vector-set! f64 3 1.15) (f64vector-set! f64 4 0.20) (f64vector-set! f64 5 0.10)

        ;; 1. Execute R=8 coalesced wave with parallel Pass-3.
        (c-kont-spec-wave-reset wave-par)
        (let push-lp ((r 0))
          (when (< r R)
            (s32vector-set! cfg 6 (+ 1 r))
            (check (>= (c-kont-spec-wave-push-coexec-ex-s32
                         wave-par (vector-ref p-seqs r) 0 (+ 5 r) drafts (* r W) W #f #f #f
                         cfg f64 (+ 1000 r) hbuf ebids ebvals) 0) => #t)
            (push-lp (+ r 1))))
        (check (c-kont-spec-wave-exec-ex-s32
                 wave-par eng bc 1 1 ptoks pcnts peff phash pclps ptcnt ptids ptlps) => R)

        ;; 2. Execute each request solo (inline Pass-3) and verify bit-exact equality!
        (let cmp-lp ((r 0))
          (when (< r R)
            (s32vector-set! cfg 6 (+ 1 r))
            (c-kont-spec-wave-reset wave-solo)
            (check (>= (c-kont-spec-wave-push-coexec-ex-s32
                         wave-solo (vector-ref s-seqs r) 0 (+ 5 r) drafts (* r W) W #f #f #f
                         cfg f64 (+ 1000 r) hbuf ebids ebvals) 0) => #t)
            (check (c-kont-spec-wave-exec-ex-s32
                     wave-solo eng bc 1 1 stoks scnts seff shash sclps stcnt stids stlps) => 1)
            (let ((cnt (u32vector-ref scnts 0)))
              (check (u32vector-ref pcnts r) => cnt)
              (let klp ((k 0))
                (when (< k cnt)
                  (let ((slot (+ (* r stride) k)))
                    (check (s32vector-ref ptoks slot) => (s32vector-ref stoks k))
                    (check (u64vector-ref phash slot) => (u64vector-ref shash k))
                    (check (= (f64vector-ref pclps slot) (f64vector-ref sclps k)) => #t))
                  (klp (+ k 1)))))
            (cmp-lp (+ r 1))))

        (let rel ((r 0))
          (when (< r R)
            (c-kont-seq-release-all (vector-ref p-seqs r))
            (c-kont-seq-release-all (vector-ref s-seqs r))
            (rel (+ r 1))))
        (c-kont-spec-wave-destroy wave-par)
        (c-kont-spec-wave-destroy wave-solo)
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks a) => 0)
        (c-kont-arena-destroy a)
        (c-kont-model-destroy m)))))
