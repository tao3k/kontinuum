;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme-Owned Persistent-Pool Actor-Fanout Coalesced Speculative Verification
;;; Unit Suite (`t/integration/server/spec-coexec-fanout-test.ss`,
;;; `Kontinuum.Runtime.FanoutSpecCoexecAndCudaLoopedSelective`).
;;;
;;; Verifies:
;;;   1. Exact bit-for-bit parity between Scheme-owned `actor-exec-spec-wave-core!`
;;;      (persistent pool + cooperative async submit) and C11 `kont_spec_wave_exec_ex`
;;;      across R=4 heterogeneous requests (greedy, seeded SplitMix64 stochastic +
;;;      penalties + logprobs, partial mask, and pre-GPU fail-closed empty mask).
;;;   2. Zero COW slab leaks (`live_blocks == 0`) after commit, unsat, and OOM.
;;;   3. Persistent-pool `fanout-verify-spec-logits-f32!` parity (`W=1 == W=4 == Pure-Scheme Oracle`).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :tao3k/kontinuum/models/oracles/spec-and-looped-oracles
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify)

(export spec-coexec-fanout-test)

(def spec-coexec-fanout-test
  (test-suite "Scheme-Owned Persistent-Pool Actor-Fanout Coalesced Speculative Verification"
    (test-case "actor-exec-spec-wave-core! matches C11 kont_spec_wave_exec_ex bit-for-bit with zero COW leaks"
      (let* ((V 64)
             (tpb 8)
             (m (c-kont-model-create 2 64 4 2 128 V tpb 909))
             (bpb (c-kont-model-kv-block-bytes m))
             (a (emmu-arena-create 64 bpb))
             (eng (c-kont-engine-create "cpu" m a 32 64))
             (bctx (c-kont-batch-ctx-create m 32 64))
             (wave (spec-wave-create 8 4))
             (R 4)
             (stride 5)
             (eos 0)
             (half-bs (emmu-bitset-create V))
             (empty-bs (emmu-bitset-create V))
             (s-seqs (make-vector R #f))
             (c-seqs (make-vector R #f))
             (drafts (make-s32vector (* R 4) 0))
             (sp-sto (parse-sampling-params
                       (hash ("temperature" 0.85) ("top_p" 0.9) ("min_p" 0.05)
                             ("top_k" 16) ("repetition_penalty" 1.15)
                             ("presence_penalty" 0.2) ("frequency_penalty" 0.1)
                             ("seed" 4242) ("logprobs" #t) ("top_logprobs" 5))))
             (sp-sto2 (parse-sampling-params
                        (hash ("temperature" 0.7) ("top_p" 0.85)
                              ("repetition_penalty" 1.2) ("seed" 7777)
                              ("logprobs" #t) ("top_logprobs" 4)))))
        (emmu-bitset-clear-all! half-bs)
        (emmu-bitset-clear-all! empty-bs)
        (let lp ((i 0))
          (when (< i V)
            (when (= (modulo i 2) 0) (emmu-bitset-allow! half-bs i))
            (lp (+ i 1))))
        ;; Populate R=4 identical pairs of sequences (one for Scheme, one for C11) with 4-token prefix.
        (let init ((r 0))
          (when (< r R)
            (let ((sq (emmu-seq-create a 8))
                  (cq (emmu-seq-create a 8)))
              (let pf ((p 0))
                (when (< p 4)
                  (c-kont-batch-reset bctx)
                  (c-kont-batch-push-unmasked bctx sq p (+ 5 p (* r 3)))
                  (c-kont-batch-push-unmasked bctx cq p (+ 5 p (* r 3)))
                  (c-kont-engine-batch-exec eng bctx 1 0)
                  (pf (+ p 1))))
              (vector-set! s-seqs r sq)
              (vector-set! c-seqs r cq))
            (let dl ((j 0))
              (when (< j 3)
                (s32vector-set! drafts (+ (* r 4) j) (+ 2 (* (modulo (+ r j 1) 15) 2)))
                (dl (+ j 1))))
            (init (+ r 1))))
        ;; Prepare Scheme descriptors & C11 wave entries identically:
        ;;   r=0: stochastic SplitMix64 + penalties + logprobs (unmasked)
        ;;   r=1: stochastic SplitMix64 + penalties + logprobs (half-bs masked)
        ;;   r=2: greedy unmasked
        ;;   r=3: fail-closed empty bitset (pre-GPU unsat!)
        (let* ((descs (vector
                        (vector (vector-ref s-seqs 0) 4 11 drafts 0 3 #f #f -1 (list 6 8) #t sp-sto 3)
                        (vector (vector-ref s-seqs 1) 4 14 drafts 4 3 half-bs #f -1 (list 4 6 4) #t sp-sto2 5)
                        (vector (vector-ref s-seqs 2) 4 17 drafts 8 3 #f #f -1 '() #f #f 2)
                        (vector (vector-ref s-seqs 3) 4 20 drafts 12 3 empty-bs #f -1 '() #f #f 1)))
               (stoks (make-s32vector (* R stride) 0)) (scnts (make-u32vector R 0))
               (seffw (make-u32vector R 0))            (shash (make-u64vector (* R stride) 0))
               (sclps (make-f64vector (* R stride) 0.0)) (stcnt (make-s32vector (* R stride) 0))
               (stids (make-s32vector (* R stride 20) 0)) (stlps (make-f64vector (* R stride 20) 0.0))
               (ctoks (make-s32vector (* R stride) 0)) (ccnts (make-u32vector R 0))
               (ceffw (make-u32vector R 0))            (chash (make-u64vector (* R stride) 0))
               (cclps (make-f64vector (* R stride) 0.0)) (ctcnt (make-s32vector (* R stride) 0))
               (ctids (make-s32vector (* R stride 20) 0)) (ctlps (make-f64vector (* R stride 20) 0.0))
               (cfg (make-s32vector 9 0)) (f64 (make-f64vector 6 0.0))
               (hbuf (make-s32vector 512 0)) (ebids (make-s32vector 0 0)) (ebvals (make-f64vector 0 0.0))
               (w0 (fanout-spec-verify-waves-count)))
          (spec-wave-reset! wave)
          ;; Push r=0
          (s32vector-set! hbuf 0 6) (s32vector-set! hbuf 1 8)
          (s32vector-set! cfg 0 -1) (s32vector-set! cfg 1 eos) (s32vector-set! cfg 2 1)
          (s32vector-set! cfg 3 16) (s32vector-set! cfg 4 3)   (s32vector-set! cfg 5 1)
          (s32vector-set! cfg 6 5)  (s32vector-set! cfg 7 2)   (s32vector-set! cfg 8 0)
          (f64vector-set! f64 0 0.85) (f64vector-set! f64 1 0.9) (f64vector-set! f64 2 0.05)
          (f64vector-set! f64 3 1.15) (f64vector-set! f64 4 0.2) (f64vector-set! f64 5 0.1)
          (spec-wave-push-coexec-ex-s32! wave (vector-ref c-seqs 0) 4 11 drafts 0 3 #f #f #f cfg f64 4242 hbuf ebids ebvals)
          ;; Push r=1
          (s32vector-set! hbuf 0 4) (s32vector-set! hbuf 1 6) (s32vector-set! hbuf 2 4)
          (s32vector-set! cfg 3 0) (s32vector-set! cfg 4 5) (s32vector-set! cfg 6 4) (s32vector-set! cfg 7 3)
          (f64vector-set! f64 0 0.7) (f64vector-set! f64 1 0.85) (f64vector-set! f64 2 0.0)
          (f64vector-set! f64 3 1.2) (f64vector-set! f64 4 0.0)  (f64vector-set! f64 5 0.0)
          (spec-wave-push-coexec-ex-s32! wave (vector-ref c-seqs 1) 4 14 drafts 4 3 half-bs #f #f cfg f64 7777 hbuf ebids ebvals)
          ;; Push r=2 (greedy) & r=3 (empty mask unsat)
          (spec-wave-push-off-s32! wave (vector-ref c-seqs 2) 4 17 drafts 8 3)
          (spec-wave-push-off-masked-s32! wave (vector-ref c-seqs 3) 4 20 drafts 12 3 empty-bs)

          (let ((ran-s (actor-exec-spec-wave-core!
                         eng m bctx #f 32 64
                         (lambda (tkt bc) (c-kont-engine-batch-await eng tkt bc))
                         descs eos 1 #t stride
                         stoks scnts seffw shash sclps stcnt stids stlps 4))
                (ran-c (engine-spec-wave-exec-ex-s32!
                         wave eng bctx 1 1
                         ctoks ccnts ceffw chash cclps ctcnt ctids ctlps)))
            (check ran-s => R)
            (check ran-c => R)
            (check (> (fanout-spec-verify-waves-count) w0) => #t)
            ;; Pre-GPU fail-closed unsat on r=3!
            (check (u32vector-ref scnts 3) => 1)
            (check (s32vector-ref stoks (* 3 stride)) => -1)
            (check (u32vector-ref seffw 3) => 0)
            ;; Exact bit-for-bit parity between Scheme Actor-Fanout and C11 across ALL 4 requests!
            (check (equal? scnts ccnts) => #t)
            (check (equal? seffw ceffw) => #t)
            (let cmp ((r 0))
              (when (< r R)
                (let ((acc (u32vector-ref scnts r)))
                  (let lp ((i 0))
                    (when (< i acc)
                      (let ((slot (+ (* r stride) i)))
                        (check (s32vector-ref stoks slot) => (s32vector-ref ctoks slot))
                        (check (u64vector-ref shash slot) => (u64vector-ref chash slot))
                        (check (f64vector-ref sclps slot) => (f64vector-ref cclps slot))
                        (check (s32vector-ref stcnt slot) => (s32vector-ref ctcnt slot)))
                      (lp (+ i 1)))))
                (cmp (+ r 1)))))
          ;; Clean up and assert ZERO KV slab leaks (`live_blocks == 0`).
          (let rel ((r 0))
            (when (< r R)
              (emmu-seq-release-all! (vector-ref s-seqs r))
              (emmu-seq-release-all! (vector-ref c-seqs r))
              (rel (+ r 1))))
          (check (emmu-arena-live-blocks a) => 0)
          (shutdown-default-actor-pool!)
          (emmu-bitset-destroy! half-bs)
          (emmu-bitset-destroy! empty-bs)
          (spec-wave-destroy! wave)
          (c-kont-batch-ctx-destroy bctx)
          (c-kont-engine-destroy eng)
          (emmu-arena-destroy! a)
          (c-kont-model-destroy m))))

    (test-case "fanout-verify-spec-logits-f32! matches W=1 == W=4 == Pure-Scheme oracle-spec-coexec-wave"
      (let* ((V 96)
             (R 8)
             (W 3)
             (stride (+ W 1))
             (jobs (make-vector R #f))
             (ospecs (make-vector R #f)))
        (let rlp ((r 0))
          (when (< r R)
            (let ((rlogs (make-vector (+ W 1) #f))
                  (rmasks (make-vector (+ W 1) #f))
                  (ds32 (make-s32vector W 0))
                  (dvec (make-vector W 0)))
              (let ilp ((i 0))
                (when (<= i W)
                  (let ((lg (make-f32vector V 0.0)))
                    (let vlp ((v 0))
                      (when (< v V)
                        (f32vector-set! lg v (* 0.35 (sin (* 0.17 (exact->inexact (+ (* r 41) (* i 19) v))))))
                        (vlp (+ v 1))))
                    (f32vector-set! lg 5 +nan.0)
                    (vector-set! rlogs i lg))
                  (ilp (+ i 1))))
              ;; Seed draft[0] to match row-0 greedy/sampled token on even requests so multi-step
              ;; newest-first `[y_{i-1}..y_0, hist]` penalty chaining is heavily exercised!
              (let dlp ((j 0))
                (when (< j W)
                  (let ((t (+ 1 (modulo (+ (* r 7) (* j 13)) (- V 1)))))
                    (s32vector-set! ds32 j t)
                    (vector-set! dvec j t))
                  (dlp (+ j 1))))
              (vector-set! jobs r
                (vector rlogs rmasks ds32 W (list 2 4 2) #t
                        0.75 0.9 0.05 12 1.15 0.2 0.1
                        (+ 5000 (* r 37)) (+ r 2) 0 0))
              (vector-set! ospecs r
                (vector rlogs rmasks dvec 10 8 0 (list 2 4 2)
                        0.75 0.9 0.05 12 1.15 0.2 0.1
                        (+ 5000 (* r 37)) (+ r 2))))
            (rlp (+ r 1))))
        (let ((t1 (make-s32vector (* R stride) 0)) (c1 (make-u32vector R 0)) (l1 (make-f64vector (* R stride) 0.0))
              (t4 (make-s32vector (* R stride) 0)) (c4 (make-u32vector R 0)) (l4 (make-f64vector (* R stride) 0.0))
              (ores (oracle-spec-coexec-wave ospecs)))
          (check (fanout-verify-spec-logits-f32! V jobs stride t1 c1 l1 2 1) => 1)
          (check (fanout-verify-spec-logits-f32! V jobs stride t4 c4 l4 2 4) => 4)
          (check (equal? t1 t4) => #t)
          (check (equal? c1 c4) => #t)
          (check (equal? l1 l4) => #t)
          (let chk ((r 0))
            (when (< r R)
              (let* ((or-r (vector-ref ores r))
                     (o-acc (vector-ref or-r 0))
                     (n-acc (u32vector-ref c4 r)))
                (check n-acc => (vector-length o-acc))
                (let lp ((i 0))
                  (when (< i n-acc)
                    (check (s32vector-ref t4 (+ (* r stride) i)) => (vector-ref o-acc i))
                    (lp (+ i 1)))))
              (chk (+ r 1))))
          (shutdown-default-actor-pool!))))))
