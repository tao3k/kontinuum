;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True Gambit-SMP Concurrent Host Preparation Pipeline (ADR-0040 &
;;; `REQ-TRUE-SMP-CONCURRENT-COMPUTE`). Typed AOT module compiling cleanly into
;;; BOTH Yuanxu test suites AND AOT True-SMP `gsc -O` binaries. Re-exports core
;;; parallel map, draft/bitset staging & host batch sampling from `server/smp-plane/smp-prep-core.ss`.

(import :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/server/smp-plane/smp-pool
        :tao3k/kontinuum/server/smp-plane/smp-prep-batch
        :tao3k/kontinuum/server/smp-plane/smp-prep-core
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-verify)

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
        smp-spsc-hash-prefix-packed!
        smp-spsc-hash-prefix-batch!
        smp-spsc-h21-compact-batch!
        smp-spsc-sample-logits-f32!
        smp-spsc-sample-penalized-f32!
        smp-spsc-compile-dfa-states!
        smp-spsc-tokenize-u8-batch!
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
      (let ((pool (ensure-default-smp-pool! w)))
        (smp-pool-for-each-range!
         pool n
         (lambda (_tid _sbuf lo hi)
           (let lp ((idx lo))
             (when (fx< idx hi)
               (run-one! idx)
               (lp (fx+ idx 1))))))))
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
(def (smp-parallel-compile-bitsets (vocab-size : :fixnum)
                                   (masks-spec-vec : :vector)
                                   (workers : :fixnum))
  => :vector
  (smp-parallel-map-vector
   (lambda (_idx spec)
     (let* ((allows (car spec))
            (bans (cdr spec))
            (bs-a (c-kont-bitset-create vocab-size))
            (bs-b (c-kont-bitset-create vocab-size))
            (bs-out (c-kont-bitset-create vocab-size)))
       (c-kont-bitset-clear-all bs-a)
       (for-each (lambda (tok)
                   (when (and (fx>= tok 0) (fx< tok vocab-size))
                     (c-kont-bitset-allow bs-a tok)))
                 allows)
       (c-kont-bitset-set-all bs-b)
       (for-each (lambda (tok)
                   (when (and (fx>= tok 0) (fx< tok vocab-size))
                     (c-kont-bitset-ban bs-b tok)))
                 bans)
       (c-kont-bitset-intersect bs-out bs-a bs-b)
       (let ((cnt (c-kont-bitset-popcount bs-out)))
         (c-kont-bitset-destroy bs-a)
         (c-kont-bitset-destroy bs-b)
         (c-kont-bitset-destroy bs-out)
         cnt)))
   masks-spec-vec
   workers))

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
(def (smp-pool-hash-prefix-blocks! (pool : smp-worker-pool)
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
      (smp-pool-hash-prefix-blocks!
        (ensure-default-smp-pool! workers)
        jobs tpb out-hashes-u64 out-counts-s32 blk-stride))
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

;; Lever M7b + M10: Zero-GC single-FFI wait-free 16KiB SPSC parallel canonical
;; FNV-64 prefix-block hashing (auto-sizes `active-w` via M10 when `active-w = 0`,
;; bit-exact with `smp-parallel-hash-prefix-batch!`).
(def (smp-spsc-hash-prefix-packed! all-toks-s32 req-offs-u32 req-lens-u32 req-salts-u64
                                   (n-reqs : :fixnum) (tpb : :fixnum) (blk-stride : :fixnum)
                                   out-hashes-u64 out-counts-s32
                                   active-w: (aw : :fixnum := 0)) => :fixnum
  (if (or (fx<= n-reqs 0) (fx<= tpb 0) (fx<= blk-stride 0)) 0
    (begin
      (fx-counter-add! *smp-parallel-prefix-hash-waves* 1)
      (if (spsc-dispatch-prefix-hash-s32!
            (ensure-default-spsc-pool! 8 4096)
            all-toks-s32 req-offs-u32 req-lens-u32 req-salts-u64
            n-reqs tpb blk-stride out-hashes-u64 out-counts-s32 active-w: aw)
        n-reqs
        0))))

;; Convenience adapter accepting the same `#(tok-s32vec n-toks scope-salt)` job
;; vector as `smp-parallel-hash-prefix-batch!`, dispatching via wait-free M7b SPSC.
(def (smp-spsc-hash-prefix-batch! (jobs : :vector)
                                  (tpb : :fixnum)
                                  (out-hashes-u64 : :u64vector)
                                  (out-counts-s32 : :s32vector)
                                  (blk-stride : :fixnum)
                                  active-w: (aw : :fixnum := 0)) => :fixnum
  (let ((n (vector-length jobs)))
    (if (fx<= n 0) 0
      (let* ((offs  (make-u32vector n 0))
             (lens  (make-u32vector n 0))
             (salts (make-u64vector n 0))
             (total
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((j (vector-ref jobs i)))
                    (if (not j)
                      (lp (fx+ i 1) acc)
                      (let ((len (:- (vector-ref j 1) :fixnum)))
                        (u32vector-set! offs i acc)
                        (u32vector-set! lens i len)
                        (u64vector-set! salts i (vector-ref j 2))
                        (lp (fx+ i 1) (fx+ acc len))))))))
             (flat (make-s32vector (fxmax 1 total) 0)))
        (let cp ((i 0))
          (when (fx< i n)
            (let ((j (vector-ref jobs i)))
              (when j
                (let ((src (:- (vector-ref j 0) :s32vector))
                      (len (u32vector-ref lens i))
                      (off (u32vector-ref offs i)))
                  (let k-lp ((k 0))
                    (when (fx< k len)
                      (s32vector-set! flat (fx+ off k) (s32vector-ref src k))
                      (k-lp (fx+ k 1)))))))
            (cp (fx+ i 1))))
        (smp-spsc-hash-prefix-packed! flat offs lens salts n tpb blk-stride
                                      out-hashes-u64 out-counts-s32 active-w: aw)))))

;; Lever M7b + M10: Single-FFI fused parallel `H19` Boehm-seqlock + `H21` Byte-DFA
;; singleton wave compaction across `batch-size <= 256` requests over default SPSC pool.
(def (smp-spsc-h21-compact-batch! (idx : spec-memo-index)
                                  model-digest (quant-mode : :fixnum)
                                  tails-4b-u32 forced-toks-u32 forced-lens-u32
                                  (forced-stride : :fixnum) (batch-size : :fixnum)
                                  (max-w : :fixnum) out-toks-u32 out-lens-u32 out-masks-u64
                                  active-w: (aw : :fixnum := 0)) => :fixnum
  (spsc-dispatch-h21-compact-batch!
    (ensure-default-spsc-pool! 8 4096)
    idx model-digest quant-mode tails-4b-u32 forced-toks-u32 forced-lens-u32
    forced-stride batch-size max-w out-toks-u32 out-lens-u32 out-masks-u64
    active-w: aw))

;; Lever M13: Zero-GC single-FFI wait-free 16KiB SPSC parallel NEON batch logits
;; sampling (`0-ULP` bit-exact with `kont_sample_logits_ex` across w=1/4/8!).
(def (smp-spsc-sample-logits-f32! all-logits-f32 (n-reqs : :fixnum) (vocab-size : :fixnum)
                                  temps-f64 top-ps-f64 min-ps-f64 top-ks-s32
                                  seeds-u64 steps-u32 out-toks-s32
                                  active-w: (aw : :fixnum := 0)) => :fixnum
  (if (or (fx<= n-reqs 0) (fx<= vocab-size 0)) 0
    (begin
      (fx-counter-add! *smp-parallel-sample-waves* 1)
      (if (spsc-dispatch-sample-logits-f32!
            (ensure-default-spsc-pool! 8 4096)
            all-logits-f32 n-reqs vocab-size
            temps-f64 top-ps-f64 min-ps-f64 top-ks-s32
            seeds-u64 steps-u32 out-toks-s32 active-w: aw)
        n-reqs
        0))))

;; Lever M14c: Zero-GC single-FFI wait-free 16KiB SPSC parallel sparse-NEON
;; penalized & logit-biased batch sampling (`params-f64` stride 6, `spans-u32` stride 4).
(def (smp-spsc-sample-penalized-f32! all-logits-f32 (n-reqs : :fixnum) (vocab-size : :fixnum)
                                     params-f64 top-ks-s32 seeds-u64 steps-u32
                                     hist-ids-s32 bias-ids-s32 bias-vals-f64 spans-u32
                                     out-toks-s32
                                     active-w: (aw : :fixnum := 0)) => :fixnum
  (if (or (fx<= n-reqs 0) (fx<= vocab-size 0)) 0
    (begin
      (fx-counter-add! *smp-parallel-sample-waves* 1)
      (if (spsc-dispatch-sample-penalized-f32!
            (ensure-default-spsc-pool! 8 4096)
            all-logits-f32 n-reqs vocab-size
            params-f64 top-ks-s32 seeds-u64 steps-u32
            hist-ids-s32 bias-ids-s32 bias-vals-f64 spans-u32
            out-toks-s32 active-w: aw)
        n-reqs
        0))))

;; Lever M15c: Zero-GC single-FFI wait-free 16KiB SPSC parallel First-Byte CSR
;; cold Byte-DFA state mask compilation (`out-pop-u32[i]` = allowed popcount).
(def (smp-spsc-compile-dfa-states! dfa tok (vocab-size : :fixnum)
                                   states-s32 (n-states : :fixnum)
                                   out-pop-u32
                                   active-w: (aw : :fixnum := 0)) => :fixnum
  (if (or (fx<= n-states 0) (fx<= vocab-size 0)) 0
    (begin
      (fx-counter-add! *smp-parallel-bitset-waves* 1)
      (if (spsc-dispatch-dfa-compile-states!
            (ensure-default-spsc-pool! 8 4096)
            dfa tok vocab-size states-s32 n-states out-pop-u32 active-w: aw)
        n-states
        0))))

;; Lever M16b: Zero-GC single-FFI wait-free 16KiB SPSC parallel O(N log N)
;; Byte-Level BPE tokenization over a packed UTF-8 `u8vector` (`src-offs-u32`,
;; `src-lens-u32` -> `out-ids-s32[i * tok-stride ..]`, `out-lens-s32[i]`).
(def (smp-spsc-tokenize-u8-batch! tok
                                  (utf8-buf : :u8vector)
                                  (src-offs-u32 : :u32vector)
                                  (src-lens-u32 : :u32vector)
                                  (n-reqs : :fixnum)
                                  (tok-stride : :fixnum)
                                  (out-ids-s32 : :s32vector)
                                  (out-lens-s32 : :s32vector)
                                  active-w: (aw : :fixnum := 0)) => :fixnum
  (if (or (fx<= n-reqs 0) (fx<= tok-stride 0)) 0
    (begin
      (fx-counter-add! *smp-parallel-tokenize-waves* 1)
      (if (spsc-dispatch-bpe-encode-batch!
            (ensure-default-spsc-pool! 8 4096)
            tok utf8-buf src-offs-u32 src-lens-u32
            n-reqs tok-stride out-ids-s32 out-lens-s32 active-w: aw)
        n-reqs
        0))))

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
        (if (and (fx>= n 2) (fx>= total-bytes 1024) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-tokenize-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (encode-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (encode-one! idx)
              (lp (fx+ idx 1)))))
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
        (if (and (fx>= n 2) (fx>= total-bytes 1024) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-tokenize-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (encode-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (encode-one! idx)
              (lp (fx+ idx 1)))))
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
               (h2 (fxand (fx* (fxxor h (fxand iv #x3fffffff)) 16777619) #x3fffffff)))
          (lp (fx+ i 1) h2))))))
