;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True Gambit-SMP Concurrent Host Preparation Pipeline (ADR-0040 &
;;; `REQ-TRUE-SMP-CONCURRENT-COMPUTE`). Typed AOT module compiling cleanly into
;;; BOTH Yuanxu test suites AND AOT True-SMP `gsc -O` binaries. Re-exports core
;;; parallel map, draft/bitset staging & host batch sampling from `server/compute-plane/batch-prep-core.ss`.

(import :tao3k/kontinuum/std/ops/hash-ops
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-prime+)
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/residency/fabric-residency-governor
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/server/compute-plane/worker-pool
        :tao3k/kontinuum/server/compute-plane/batch-prep-lanes
        :tao3k/kontinuum/server/compute-plane/batch-prep-core
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime)

(export smp-prep-runtime-kind
        smp-adaptive-worker-count
        smp-parallel-map-vector
        smp-parallel-propose-drafts
        smp-parallel-propose-drafts-c11
        smp-parallel-stage-spec-drafts!
        smp-parallel-stage-step-bitsets!
        smp-parallel-bitset-waves-count
        smp-parallel-sample-batch!
        smp-parallel-sample-logits-f32!
        smp-parallel-sample-waves-count
        smp-pool-hash-prefix-blocks!
        smp-parallel-hash-prefix-batch!
        smp-parallel-hash-prefix-packed!
        smp-parallel-h21-compact-batch!
        smp-parallel-sample-packed-f32!
        smp-parallel-sample-penalized-f32!
        smp-parallel-compile-dfa-states!
        smp-parallel-tokenize-packed-u8!
        smp-parallel-prefix-hash-waves-count
        smp-parallel-tokenize-batch!
        smp-parallel-tokenize-u8-batch!
        smp-parallel-tokenize-waves-count
        smp-parallel-tokenize-and-hash-batch!
        smp-tokenize-waves-count
        smp-parallel-hash-tensor-spans!
        smp-parallel-span-hash-waves-count
        smp-parallel-compile-c4-dags!
        smp-c4-compile-waves-count
        smp-parallel-plas-schedule-shards!
        smp-parallel-plas-waves-count
        smp-parallel-propose-and-plan
        smp-parallel-compile-bitsets
        smp-parallel-eval-oracles
        smp-prep-result-checksum)

(def (smp-parallel-tokenize-and-hash-batch! tok
                                            (prompts : :vector)
                                            (salts : :u64vector)
                                            (tpb : :fixnum)
                                            (tok-stride : :fixnum)
                                            (blk-stride : :fixnum)
                                            (out-toks : :s32vector)
                                            (out-tok-lens : :s32vector)
                                            (out-hashes : :u64vector)
                                            (out-blk-cnts : :s32vector)
                                            (min-parallel : :fixnum)
                                            (max-workers : :fixnum))
  => :fixnum
  (let* ((n (vector-length prompts))
         (n-salts (u64vector-length salts))
         (w (smp-adaptive-worker-count n min-parallel max-workers))
         (run-one!
          (lambda (idx)
            (let ((text (vector-ref prompts idx)))
              (if (not (string? text))
                (begin
                  (s32vector-set! out-tok-lens idx 0)
                  (s32vector-set! out-blk-cnts idx 0))
                (let* ((tok-off (fx* idx tok-stride))
                       (nt-raw (c-kont-tok-encode-into-slice tok text out-toks tok-off tok-stride))
                       (nt (cond ((fx< nt-raw 0) 0)
                                 ((fx> nt-raw tok-stride) tok-stride)
                                 (else nt-raw))))
                  (s32vector-set! out-tok-lens idx nt)
                  (if (and (fx> tpb 0) (fx> blk-stride 0) (fx> nt 0))
                    (let* ((salt (if (fx< idx n-salts) (u64vector-ref salts idx) 0))
                           (max-hash-toks (fx* blk-stride tpb))
                           (eff-nt (if (fx> nt max-hash-toks) max-hash-toks nt))
                           (nb (prefix-block-hashes-s32-slice!
                                 out-toks tok-off eff-nt tpb salt out-hashes (fx* idx blk-stride))))
                      (s32vector-set! out-blk-cnts idx (if (fx< nb 0) 0 nb)))
                    (s32vector-set! out-blk-cnts idx 0))))))))
    (if (fx= w 1)
      (let lp ((idx 0))
        (when (fx< idx n)
          (run-one! idx)
          (lp (fx+ idx 1))))
      (default-actor-pool-for-each-range!
        w n
        (lambda (_tid _sbuf lo hi)
          (let lp ((idx lo))
            (when (fx< idx hi)
              (run-one! idx)
              (lp (fx+ idx 1)))))))
    (when (fx> w 1)
      (fx-counter-add! *smp-parallel-tokenize-waves* 1))
    w))

;; Concurrent speculative draft proposal + pure-Scheme Compute DAG lowering
;; (`compile-scheme-dag` from `compiler/graph-ir/dag-lowerer.ss`).
;; Each item in `req-vec` is
;; `(vector history-vec attn-kind ffn-kind n-layers hidden-dim weight-dtype backend-name require-0ulp? hw-b-ridge regime epoch)`.
;; Returns vector of `(cons draft-vec lowered-dag)`.
(def (smp-parallel-propose-and-plan (req-vec : :vector)
                                    (max-w : :fixnum)
                                    (min-ngram : :fixnum)
                                    (workers : :fixnum))
  => :vector
  (smp-parallel-map-vector
   (lambda (_idx req)
     (let* ((hist (vector-ref req 0))
            (attn-kind (vector-ref req 1))
            (ffn-kind (vector-ref req 2))
            (n-layers (vector-ref req 3))
            (_hidden-dim (vector-ref req 4))
            (_weight-dtype (vector-ref req 5))
            (backend-name (vector-ref req 6))
            (require-0ulp? (vector-ref req 7))
            (hw-b-ridge (vector-ref req 8))
            (regime-code (vector-ref req 9))
            (epoch (vector-ref req 10))
            (arch-kind (cond
                         ((fx= attn-kind 1) 'mla-moe)
                         ((fx= attn-kind 2) 'hybrid-ssm-moe)
                         ((fx= ffn-kind 1)  'gqa-moe)
                         (else              'gqa-dense)))
            (regime-sym (cond
                          ((fx= regime-code 0) 'decode)
                          ((fx= regime-code 2) 'prefill)
                          (else                'mixed)))
            (draft (oracle-spec-propose-ngram hist max-w min-ngram))
            (dag (compile-scheme-dag backend-name require-0ulp? hw-b-ridge
                                     epoch regime-sym arch-kind n-layers #f '())))
       (cons draft dag)))
   req-vec
   workers))

;; Concurrent 152k-vocab off-heap `kont_bitset_t` compilation + intersection
;; across `N` requests. Each entry in `masks-spec-vec` is `(cons allow-list ban-list)`.
;; Returns vector of exact allowed-token popcounts (after `allow ∩ ~ban`).
(def (%bp-governed-workers (req-w : :fixnum)) => :fixnum
  (let-values (((adm? madm? plvl) (fabric-residency-live-state)))
    (let ((w (fabric-residency-effective-workers req-w adm? madm? plvl)))
      (when (and (fx> req-w 1) (fx< w req-w))
        (fabric-residency-governor-record-worker-throttle!))
      w)))

(def (smp-parallel-compile-bitsets (vocab-size : :fixnum)
                                   (masks-spec-vec : :vector)
                                   (workers : :fixnum))
  => :vector
  (let ((eff-w (%bp-governed-workers workers)))
    (smp-parallel-map-vector
     (lambda (_idx spec)
       (let* ((allows (car spec))
              (bans (cdr spec))
              (bs-a #f)
              (bs-b #f)
              (bs-out #f))
         ;; RT-177: Unwind-safe off-heap C bitset teardown (`0` leaks on abort).
         (try
           (set! bs-a (emmu-bitset-create vocab-size))
           (set! bs-b (emmu-bitset-create vocab-size))
           (set! bs-out (emmu-bitset-create vocab-size))
           (emmu-bitset-clear-all! bs-a)
           (for-each (lambda (tok)
                       (when (and (fx>= tok 0) (fx< tok vocab-size))
                         (emmu-bitset-allow! bs-a tok)))
                     allows)
           (emmu-bitset-set-all! bs-b)
           (for-each (lambda (tok)
                       (when (and (fx>= tok 0) (fx< tok vocab-size))
                         (emmu-bitset-ban! bs-b tok)))
                     bans)
           (emmu-bitset-intersect! bs-out bs-a bs-b)
           (emmu-bitset-popcount bs-out)
           (finally
             (when bs-out (emmu-bitset-destroy! bs-out))
             (when bs-b (emmu-bitset-destroy! bs-b))
             (when bs-a (emmu-bitset-destroy! bs-a))))))
     masks-spec-vec
     eff-w)))

;; Pure-Scheme concurrent numerical + MXFP4 reference oracle evaluation.
;; Each job in `jobs-vec` is `(vector x-vec w-vec gate-vec up-vec b17-vec pos)`.
;; Returns exact quantized integer signature per job (100% bit-exact across
;; worker counts `p1 == p4 == p8`).
(def (smp-parallel-eval-oracles (jobs-vec : :vector) (workers : :fixnum))
  => :vector
  (smp-parallel-map-vector
   (lambda (_idx job)
     (let* ((x (vector-ref job 0))
            (w (vector-ref job 1))
            (g (vector-ref job 2))
            (u (vector-ref job 3))
            (b17 (vector-ref job 4))
            (pos (vector-ref job 5))
            (rn (oracle-rmsnorm-f32 x w 1e-5))
            (rp (oracle-rope-neox-f32 rn (vector-length rn) pos 10000.0))
            (sw (oracle-swiglu-f32 g u))
            (sm (oracle-softmax-f32 rp))
            (mx (oracle-mxfp4-dequant-block b17))
            (sum-v (lambda (v)
                     (let ((n (vector-length v)))
                       (let lp ((i 0) (acc 0.0))
                         (if (fx= i n) acc
                           (lp (fx+ i 1) (+ acc (* (exact->inexact (fx+ i 1))
                                                   (vector-ref v i)))))))))
            (total (+ (sum-v rp) (sum-v sw) (sum-v sm) (sum-v mx))))
       (inexact->exact (round (* total 1000000.0)))))
   jobs-vec
   workers))

;; Adaptive persistent-pool Gambit-SMP batch prefix-block Merkle hashing (ADR-0046):
;; Each entry in `jobs` is `#(tok-s32vec n-toks scope-salt)` or `#f`.
;; Writes chained 64-bit FNV-1a block hashes directly into caller-supplied flat
;; `out-hashes-u64` (stride `blk-stride`) and per-request block counts into
;; `out-counts-s32`. Uses persistent `ensure-default-smp-pool!` when `R >= 2`
;; Zero-allocation multi-request chained FNV-64 prefix-block Merkle hashing
;; over a persistent Gambit-SMP worker pool (ADR-0045; housed in `smp-prep.ss`
;; so `smp-pool.ss` stays decoupled from `:tao3k/kontinuum/csrc/ffi-verify`).
(def (smp-pool-hash-prefix-blocks! (pool : actor-worker-pool)
                                   (jobs : :vector)
                                   (tpb : :fixnum)
                                   (out-hashes : :u64vector)
                                   (out-counts : :s32vector)
                                   (blk-stride : :fixnum))
  => :fixnum
  (let ((n (vector-length jobs)))
    (smp-pool-for-each-range!
     pool n
     (lambda (_tid _sbuf lo hi)
       (let lp ((idx lo))
         (when (fx< idx hi)
           (let ((job (vector-ref jobs idx)))
             (if (not job)
               (s32vector-set! out-counts idx 0)
               (let* ((toks (vector-ref job 0))
                      (ntoks (vector-ref job 1))
                      (salt (vector-ref job 2))
                      (max-toks (fx* blk-stride tpb))
                      (eff-toks (if (fx> ntoks max-toks) max-toks ntoks))
                      (nb (prefix-block-hashes-s32!
                            toks eff-toks tpb salt out-hashes (fx* idx blk-stride))))
                 (s32vector-set! out-counts idx (if (fx< nb 0) 0 nb)))))
           (lp (fx+ idx 1))))))))

;; and total prompt tokens >= 2048; runs inline C11 leaf for tiny bursts.
(def (smp-parallel-hash-prefix-batch! (jobs : :vector)
                                      (tpb : :fixnum)
                                      (out-hashes-u64 : :u64vector)
                                      (out-counts-s32 : :s32vector)
                                      (blk-stride : :fixnum)
                                      (workers : :fixnum := 4)) => :fixnum
  (let* ((n (vector-length jobs))
         (total-toks
          (let lp ((i 0) (acc 0))
            (if (fx>= i n) acc
              (let ((j (vector-ref jobs i)))
                (lp (fx+ i 1) (if j (fx+ acc (vector-ref j 1)) acc)))))))
    (cond
     ((fx<= n 0) 0)
     ((and (fx>= n 2) (fx>= total-toks 2048) (fx> workers 1))
      (fx-counter-add! *smp-parallel-prefix-hash-waves* 1)
      (with-default-actor-pool
        workers
        (lambda (pool)
          (smp-pool-hash-prefix-blocks!
            pool jobs tpb out-hashes-u64 out-counts-s32 blk-stride))))
     (else
      (let lp ((i 0))
        (when (fx< i n)
          (let ((job (vector-ref jobs i)))
            (if (not job)
              (s32vector-set! out-counts-s32 i 0)
              (let* ((toks (vector-ref job 0))
                     (ntoks (vector-ref job 1))
                     (salt (vector-ref job 2))
                     (max-toks (fx* blk-stride tpb))
                     (eff-toks (if (fx> ntoks max-toks) max-toks ntoks))
                     (nb (prefix-block-hashes-s32!
                           toks eff-toks tpb salt out-hashes-u64 (fx* i blk-stride))))
                (s32vector-set! out-counts-s32 i (if (fx< nb 0) 0 nb)))))
          (lp (fx+ i 1))))
      n))))

;; Unified Gerbil-thread parallel canonical FNV-1a 64-bit prefix-block hashing
;; over packed `s32vector` prompts (`std/ops/hash-ops.ss` + `smp-pool.ss`, ZERO C pools!).
(def (smp-parallel-hash-prefix-packed! all-toks-s32 req-offs-u32 req-lens-u32 req-salts-u64
                                       (n-reqs : :fixnum) (tpb : :fixnum) (blk-stride : :fixnum)
                                       out-hashes-u64 out-counts-s32
                                       active-w: (aw : :fixnum := 0)) => :fixnum
  (let ((nt (s32vector-length all-toks-s32)))
    (if (or (fx<= n-reqs 0) (fx<= tpb 0) (fx<= blk-stride 0)
            (fx< (u32vector-length req-offs-u32) n-reqs)
            (fx< (u32vector-length req-lens-u32) n-reqs)
            (fx< (u64vector-length req-salts-u64) n-reqs)
            (fx< (u64vector-length out-hashes-u64) (fx* n-reqs blk-stride))
            (fx< (s32vector-length out-counts-s32) n-reqs))
      0
      (let ((valid?
             (let vlp ((i 0))
               (if (fx>= i n-reqs) #t
                 (let ((off (u32vector-ref req-offs-u32 i))
                       (len (u32vector-ref req-lens-u32 i)))
                   (if (or (> off nt) (> len (- nt off)))
                     #f
                     (vlp (fx+ i 1))))))))
        (if (not valid?)
          0
          (let* ((eff-w (if (fx> aw 0) aw (m10-select-active-workers n-reqs 500 4 8)))
                 (target-w (fxmax 8 eff-w)))
            (fx-counter-add! *smp-parallel-prefix-hash-waves* 1)
            (default-actor-pool-for-each-range!
              target-w n-reqs
              (lambda (_tid _sbuf lo hi)
                (let rlp ((i lo))
                  (when (fx< i hi)
                    (let ((nb (fnv64-prefix-blocks-s32!
                                all-toks-s32
                                (:- (u32vector-ref req-offs-u32 i) :fixnum)
                                (:- (u32vector-ref req-lens-u32 i) :fixnum)
                                tpb
                                (u64vector-ref req-salts-u64 i)
                                out-hashes-u64
                                (fx* i blk-stride)
                                blk-stride)))
                      (s32vector-set! out-counts-s32 i nb))
                    (rlp (fx+ i 1)))))
              active-w: eff-w)
            n-reqs))))))

;; Native True-SMP parallel fused H19 Boehm-seqlock + H21 Byte-DFA compaction.
(def (smp-parallel-h21-compact-batch! (idx : spec-memo-index)
                                      model-digest (quant-mode : :fixnum)
                                      tails-4b-u32 forced-toks-u32 forced-lens-u32
                                      (forced-stride : :fixnum) (batch-size : :fixnum)
                                      (max-w : :fixnum) out-toks-u32 out-lens-u32 out-masks-u64
                                      active-w: (aw : :fixnum := 0)) => :fixnum
  (let ((mw (fxmin (fxmax 0 max-w) +smt-max-draft+)))
    (if (or (fx<= batch-size 0) (fx<= mw 0)) 0
      (let* ((eff-w (if (fx> aw 0) aw (m10-select-active-workers batch-size 400 4 8)))
             (total (make-fx-counter 0)))
        (default-actor-pool-for-each-range!
          (fxmax 8 eff-w) batch-size
          (lambda (_tid _sbuf lo hi)
            (let ((t4 (make-u32vector 4 0))
                  (m-buf (make-u32vector mw 0))
                  (f-buf (make-u32vector (fxmax 1 forced-stride) 0))
                  (w-buf (make-u32vector mw 0))
                  (meta4 (make-u64vector 4 0))
                  (local-sum 0))
              (let lp ((i lo))
                (when (fx< i hi)
                  (let ((tb (fx* i 4)))
                    (u32vector-set! t4 0 (u32vector-ref tails-4b-u32 tb))
                    (u32vector-set! t4 1 (u32vector-ref tails-4b-u32 (fx+ tb 1)))
                    (u32vector-set! t4 2 (u32vector-ref tails-4b-u32 (fx+ tb 2)))
                    (u32vector-set! t4 3 (u32vector-ref tails-4b-u32 (fx+ tb 3))))
                  (let* ((nm (spec-memo-graft-into! idx model-digest quant-mode t4 mw m-buf))
                         (fl-raw (:- (u32vector-ref forced-lens-u32 i) :fixnum))
                         (fl (fxmin (fxmax 0 fl-raw) forced-stride))
                         (fb (fx* i forced-stride)))
                    (let flp ((j 0))
                      (when (fx< j fl)
                        (u32vector-set! f-buf j (u32vector-ref forced-toks-u32 (fx+ fb j)))
                        (flp (fx+ j 1))))
                    (let ((wl (h21-compact-into! f-buf fl m-buf nm mw w-buf meta4))
                          (ob (fx* i mw)))
                      (u32vector-set! out-lens-u32 i wl)
                      (u64vector-set! out-masks-u64 i (u64vector-ref meta4 3))
                      (let olp ((j 0))
                        (when (fx< j wl)
                          (u32vector-set! out-toks-u32 (fx+ ob j) (u32vector-ref w-buf j))
                          (olp (fx+ j 1))))
                      (set! local-sum (fx+ local-sum wl))))
                  (lp (fx+ i 1))))
              (when (fx> local-sum 0)
                (fx-counter-add! total local-sum))))
          active-w: eff-w)
        (fx-counter-ref total)))))

;; Native True-SMP parallel NEON batch logits sampling over packed `all-logits-f32`.
(def (smp-parallel-sample-packed-f32! all-logits-f32 (n-reqs : :fixnum) (vocab-size : :fixnum)
                                      temps-f64 top-ps-f64 min-ps-f64 top-ks-s32
                                      seeds-u64 steps-u32 out-toks-s32
                                      active-w: (aw : :fixnum := 0)) => :fixnum
  (if (or (fx<= n-reqs 0) (fx<= vocab-size 0)
          (< (f32vector-length all-logits-f32) (* n-reqs vocab-size))
          (< (s32vector-length out-toks-s32) n-reqs))
    0
    (let* ((eff-w (if (fx> aw 0) aw (m10-select-active-workers n-reqs 40000 4 8)))
           (target-w (fxmax 8 eff-w)))
      (fx-counter-add! *smp-parallel-sample-waves* 1)
      (default-actor-pool-for-each-range!
        target-w n-reqs
        (lambda (_tid _sbuf lo hi)
          (let ((row (make-f32vector vocab-size 0.0))
                (h0  (make-s32vector 1 0))
                (fp  (make-f64vector 6 0.0))
                (b0  (make-s32vector 1 0))
                (bv  (make-f64vector 1 0.0))
                (mf  (make-f64vector 2 0.0))
                (ti  (make-s32vector 1 0))
                (tl  (make-f64vector 1 0.0)))
            (f64vector-set! fp 3 1.0)
            (let lp ((r lo))
              (when (fx< r hi)
                (let ((src-off (fx* r vocab-size)))
                  (subf32vector-move! all-logits-f32 src-off (fx+ src-off vocab-size) row 0))
                (f64vector-set! fp 0 (f64vector-ref temps-f64 r))
                (f64vector-set! fp 1 (f64vector-ref top-ps-f64 r))
                (f64vector-set! fp 2 (f64vector-ref min-ps-f64 r))
                (let ((tok (sample-logits-ex-f32
                             row vocab-size #f h0 0 fp
                             (s32vector-ref top-ks-s32 r)
                             (u64vector-ref seeds-u64 r)
                             (u32vector-ref steps-u32 r)
                             -1 b0 bv 0 mf ti tl)))
                  (s32vector-set! out-toks-s32 r tok))
                (lp (fx+ r 1))))))
        active-w: eff-w)
      n-reqs)))

;; Native True-SMP parallel sparse-NEON penalized & logit-biased packed batch sampling.
(def (smp-parallel-sample-penalized-f32! all-logits-f32 (n-reqs : :fixnum) (vocab-size : :fixnum)
                                         params-f64 top-ks-s32 seeds-u64 steps-u32
                                         hist-ids-s32 bias-ids-s32 bias-vals-f64 spans-u32
                                         out-toks-s32
                                         active-w: (aw : :fixnum := 0)) => :fixnum
  (if (or (fx<= n-reqs 0) (fx<= vocab-size 0)
          (< (f32vector-length all-logits-f32) (* n-reqs vocab-size))
          (< (f64vector-length params-f64) (fx* n-reqs 6))
          (< (u32vector-length spans-u32) (fx* n-reqs 4))
          (< (s32vector-length out-toks-s32) n-reqs))
    0
    (let* ((hsz (s32vector-length hist-ids-s32))
           (bsz (s32vector-length bias-ids-s32))
           (bvsz (f64vector-length bias-vals-f64))
           (spans-ok?
            (let vlp ((i 0))
              (if (fx>= i n-reqs) #t
                (let* ((sb (fx* i 4))
                       (ho (u32vector-ref spans-u32 sb))
                       (hl (u32vector-ref spans-u32 (fx+ sb 1)))
                       (bo (u32vector-ref spans-u32 (fx+ sb 2)))
                       (bl (u32vector-ref spans-u32 (fx+ sb 3))))
                  (if (or (and (> hl 0) (or (> ho hsz) (> hl (- hsz ho))))
                          (and (> bl 0) (or (> bo bsz) (> bl (- bsz bo))
                                            (> bo bvsz) (> bl (- bvsz bo)))))
                    #f
                    (vlp (fx+ i 1))))))))
      (if (not spans-ok?)
        0
        (let* ((raw-w (if (fx> aw 0) aw (m10-select-active-workers n-reqs 40000 4 8)))
               (eff-w (%bp-governed-workers raw-w))
               (target-w (if (fx<= eff-w 1) 1 (fxmax 8 eff-w))))
          (fx-counter-add! *smp-parallel-sample-waves* 1)
          (default-actor-pool-for-each-range!
            target-w n-reqs
            (lambda (_tid _sbuf lo hi)
              (let ((row (make-f32vector vocab-size 0.0))
                    (fp  (make-f64vector 6 0.0))
                    (mf  (make-f64vector 2 0.0))
                    (ti  (make-s32vector 1 0))
                    (tl  (make-f64vector 1 0.0))
                    (h-empty (make-s32vector 1 0))
                    (b-empty (make-s32vector 1 0))
                    (bv-empty (make-f64vector 1 0.0)))
                (let lp ((r lo))
                  (when (fx< r hi)
                    (let* ((src-off (fx* r vocab-size))
                           (pb (fx* r 6))
                           (sb (fx* r 4))
                           (ho (:- (u32vector-ref spans-u32 sb) :fixnum))
                           (hl (:- (u32vector-ref spans-u32 (fx+ sb 1)) :fixnum))
                           (bo (:- (u32vector-ref spans-u32 (fx+ sb 2)) :fixnum))
                           (bl (:- (u32vector-ref spans-u32 (fx+ sb 3)) :fixnum)))
                      (subf32vector-move! all-logits-f32 src-off (fx+ src-off vocab-size) row 0)
                      (subf64vector-move! params-f64 pb (fx+ pb 6) fp 0)
                      (let ((hbuf (if (fx> hl 0)
                                    (let ((v (make-s32vector hl 0)))
                                      (subs32vector-move! hist-ids-s32 ho (fx+ ho hl) v 0)
                                      v)
                                    h-empty))
                            (bbuf (if (fx> bl 0)
                                    (let ((v (make-s32vector bl 0)))
                                      (subs32vector-move! bias-ids-s32 bo (fx+ bo bl) v 0)
                                      v)
                                    b-empty))
                            (bvbuf (if (fx> bl 0)
                                     (let ((v (make-f64vector bl 0.0)))
                                       (subf64vector-move! bias-vals-f64 bo (fx+ bo bl) v 0)
                                       v)
                                     bv-empty)))
                        (let ((tok (sample-logits-ex-f32
                                     row vocab-size #f hbuf hl fp
                                     (s32vector-ref top-ks-s32 r)
                                     (u64vector-ref seeds-u64 r)
                                     (u32vector-ref steps-u32 r)
                                     -1 bbuf bvbuf bl mf ti tl)))
                          (s32vector-set! out-toks-s32 r tok))))
                    (lp (fx+ r 1))))))
            active-w: eff-w)
          n-reqs)))))

;; Native True-SMP parallel First-Byte CSR cold Byte-DFA state mask compilation.
(def (smp-parallel-compile-dfa-states! dfa tok (vocab-size : :fixnum)
                                       states-s32 (n-states : :fixnum)
                                       out-pop-u32
                                       active-w: (aw : :fixnum := 0)) => :fixnum
  (if (or (fx<= n-states 0) (fx<= vocab-size 0) (not dfa) (not tok)
          (< (s32vector-length states-s32) n-states)
          (< (u32vector-length out-pop-u32) n-states))
    0
    (let* ((num-states (:- (byte-dfa-num-states dfa) :fixnum))
           (raw-w (if (fx> aw 0) aw (m10-select-active-workers n-states 15000 4 8)))
           (eff-w (%bp-governed-workers raw-w))
           (target-w (if (fx<= eff-w 1) 1 (fxmax 8 eff-w))))
      (fx-counter-add! *smp-parallel-bitset-waves* 1)
      (default-actor-pool-for-each-range!
        target-w n-states
        (lambda (_tid _sbuf lo hi)
          (let lp ((i lo))
            (when (fx< i hi)
              (let ((st (s32vector-ref states-s32 i)))
                (if (and (fx>= st 0) (fx< st num-states))
                  (let ((bs (emmu-dfa-get-state-mask dfa tok vocab-size st)))
                    (u32vector-set! out-pop-u32 i (if bs (emmu-bitset-popcount bs) 0)))
                  (u32vector-set! out-pop-u32 i 0)))
              (lp (fx+ i 1)))))
        active-w: eff-w)
      n-states)))

;; Native True-SMP parallel O(N log N) Byte-Level BPE tokenization over packed UTF-8 `u8vector`.
(def (smp-parallel-tokenize-packed-u8! tok
                                       (utf8-buf : :u8vector)
                                       (src-offs-u32 : :u32vector)
                                       (src-lens-u32 : :u32vector)
                                       (n-reqs : :fixnum)
                                       (tok-stride : :fixnum)
                                       (out-ids-s32 : :s32vector)
                                       (out-lens-s32 : :s32vector)
                                       active-w: (aw : :fixnum := 0)) => :fixnum
  (let ((blen (u8vector-length utf8-buf)))
    (if (or (fx<= n-reqs 0) (fx<= tok-stride 0)
            (< (u32vector-length src-offs-u32) n-reqs)
            (< (u32vector-length src-lens-u32) n-reqs)
            (< (s32vector-length out-ids-s32) (* n-reqs tok-stride))
            (< (s32vector-length out-lens-s32) n-reqs))
      0
      (let* ((raw-w (if (fx> aw 0) aw (m10-select-active-workers n-reqs 20000 4 8)))
             (eff-w (%bp-governed-workers raw-w))
             (target-w (if (fx<= eff-w 1) 1 (fxmax 8 eff-w))))
        (fx-counter-add! *smp-parallel-tokenize-waves* 1)
        (default-actor-pool-for-each-range!
          target-w n-reqs
          (lambda (_tid _sbuf lo hi)
            (let lp ((i lo))
              (when (fx< i hi)
                (let ((off (u32vector-ref src-offs-u32 i))
                      (len (u32vector-ref src-lens-u32 i)))
                  (if (and (> len 0) (<= off blen) (<= len (- blen off)))
                    (let ((cnt (c-kont-tok-encode-u8-into-s32-off
                                 tok utf8-buf off len out-ids-s32 (fx* i tok-stride) tok-stride)))
                      (s32vector-set! out-lens-s32 i (if (fx< cnt 0) 0 cnt)))
                    (s32vector-set! out-lens-s32 i 0)))
                (lp (fx+ i 1)))))
          active-w: eff-w)
        n-reqs))))

;; Adaptive persistent-pool Gambit-SMP lock-free batch BPE tokenization (ADR-0047):
;; Encodes `R` independent prompt strings in `texts-vec` directly into caller-owned
;; disjoint slices `[r * tok-stride, (r + 1) * tok-stride)` of `out-ids-s32`,
;; recording each request's token count into `out-lens-s32[r]`.
;; Uses persistent `ensure-default-smp-pool!` when `R >= 2` and total UTF-8 bytes
;; >= 1024; runs inline with zero wakeup overhead for tiny bursts.
(def (smp-parallel-tokenize-batch! tok
                                   (texts-vec : :vector)
                                   (out-ids-s32 : :s32vector)
                                   (out-lens-s32 : :s32vector)
                                   (tok-stride : :fixnum)
                                   (workers : :fixnum := 4)) => :fixnum
  (let ((n (vector-length texts-vec)))
    (if (or (fx<= n 0) (fx<= tok-stride 0))
      0
      (let* ((total-bytes
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((s (vector-ref texts-vec i)))
                    (lp (fx+ i 1)
                        (if (string? s) (fx+ acc (string-length s)) acc))))))
             (encode-one!
              (lambda (idx)
                (let ((s (vector-ref texts-vec idx)))
                  (if (not (string? s))
                    (s32vector-set! out-lens-s32 idx 0)
                    (let ((cnt (c-kont-tok-encode-into-s32-off
                                 tok s out-ids-s32 (fx* idx tok-stride) tok-stride)))
                      (s32vector-set! out-lens-s32 idx (if (fx< cnt 0) 0 cnt))))))))
        (let ((eff-w (%bp-governed-workers workers)))
          (if (and (fx>= n 2) (fx>= total-bytes 1024) (fx> eff-w 1))
            (begin
              (fx-counter-add! *smp-parallel-tokenize-waves* 1)
              (default-actor-pool-for-each-range!
                eff-w n
                (lambda (_tid _sbuf lo hi)
                  (let lp ((idx lo))
                    (when (fx< idx hi)
                      (encode-one! idx)
                      (lp (fx+ idx 1)))))))
            (let lp ((idx 0))
              (when (fx< idx n)
                (encode-one! idx)
                (lp (fx+ idx 1))))))
        n))))

;; Zero-copy `u8vector` persistent-pool Gambit-SMP batch BPE tokenization (ADR-0048):
;; Eliminates per-call Gambit `nonnull-char-string` UTF-8 marshaling copies on
;; SMP workers by slicing `(off . len)` views directly out of a shared UTF-8
;; `u8vector` into disjoint `[r * tok-stride, (r + 1) * tok-stride)` slices.
(def (smp-parallel-tokenize-u8-batch! tok
                                      (utf8-buf : :u8vector)
                                      (spans-vec : :vector)
                                      (out-ids-s32 : :s32vector)
                                      (out-lens-s32 : :s32vector)
                                      (tok-stride : :fixnum)
                                      (workers : :fixnum := 4)) => :fixnum
  (let ((n (vector-length spans-vec)))
    (if (or (fx<= n 0) (fx<= tok-stride 0))
      0
      (let* ((total-bytes
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((sp (vector-ref spans-vec i)))
                    (lp (fx+ i 1) (if (pair? sp) (fx+ acc (cdr sp)) acc))))))
             (encode-one!
              (lambda (idx)
                (let ((sp (vector-ref spans-vec idx)))
                  (if (not (pair? sp))
                    (s32vector-set! out-lens-s32 idx 0)
                    (let ((cnt (c-kont-tok-encode-u8-into-s32-off
                                 tok utf8-buf (car sp) (cdr sp)
                                 out-ids-s32 (fx* idx tok-stride) tok-stride)))
                      (s32vector-set! out-lens-s32 idx (if (fx< cnt 0) 0 cnt))))))))
        (let ((eff-w (%bp-governed-workers workers)))
          (if (and (fx>= n 2) (fx>= total-bytes 1024) (fx> eff-w 1))
            (begin
              (fx-counter-add! *smp-parallel-tokenize-waves* 1)
              (default-actor-pool-for-each-range!
                eff-w n
                (lambda (_tid _sbuf lo hi)
                  (let lp ((idx lo))
                    (when (fx< idx hi)
                      (encode-one! idx)
                      (lp (fx+ idx 1)))))))
            (let lp ((idx 0))
              (when (fx< idx n)
                (encode-one! idx)
                (lp (fx+ idx 1))))))
        n))))

;; Deterministic FNV-like mixing checksum over an integer result vector to
;; verify bit-exact parity across `p1`, `p4`, and `p8` runs.
(def (smp-prep-result-checksum (vals : :vector)) => :fixnum
  (let ((n (vector-length vals)))
    (let lp ((i 0) (h 216613626))
      (if (fx= i n)
        h
        (let* ((v (vector-ref vals i))
               (iv (cond
                    ((fixnum? v) v)
                    ((integer? v) (modulo v 1000000007))
                    ((vector? v) (vector-length v))
                    ((pair? v) (vector-length (car v)))
                    (else 0)))
               (h2 (fxand (fx* (fxxor h (fxand iv #x3fffffff)) +fnv32-prime+) #x3fffffff)))
          (lp (fx+ i 1) h2))))))
