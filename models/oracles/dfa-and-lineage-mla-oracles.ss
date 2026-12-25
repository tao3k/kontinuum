;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Reference Oracles for Lock-Free CAS Byte-DFA Constrained
;;; Decoding, CUDA Bounded-SMEM Lineage-Batched Flash-MLA (DAG Bit 27), and
;;; Frontier Safetensors MLA/SSM/FP8 Checked Span Validation.
;;;
;;;   Typed AOT compiled module so it runs uniformly under
;;; Yuanxu host PBT suites and directly into AOT Actor-Fanout `kontinuum-serve`.

(export +oracle-dfa-max-states+
        +oracle-cu-lin-mla-smem-cow4+
        +oracle-cu-lin-mla-smem-cow8+
        +oracle-cuda-smem-limit+
        oracle-dfa-valid-create?
        oracle-dfa-step-token
        oracle-dfa-state-allowed-tokens
        oracle-dfa-cas-publish-sim
        oracle-cuda-lineage-mla-smem-bytes
        oracle-cuda-lineage-mla-allowed?
        oracle-cuda-lineage-mla-saved-slabs
        oracle-st-mla-kva-span-valid?
        oracle-st-mla-kvb-span-valid?
        oracle-st-ssm-qkv-span-valid?)

(def +oracle-dfa-max-states+      65536)
(def +oracle-cu-lin-mla-smem-cow4+ 3136)
(def +oracle-cu-lin-mla-smem-cow8+ 4224)
(def +oracle-cuda-smem-limit+     49152)

;;; Valid Byte-DFA creation predicate matching `kont_dfa_create` (`csrc/core/dfa.c`).
(def (oracle-dfa-valid-create? (num-states : :integer) (start-state : :integer))
  => :boolean
  (and (> num-states 0)
       (<= num-states +oracle-dfa-max-states+)
       (>= start-state 0)
       (< start-state num-states)))

;;; Reference Byte-DFA token step matching `kont_dfa_step_token` (`csrc/core/dfa.c`).
;;; `trans-fn`: `(lambda (state byte) -> next-state-or--1)`
;;; `accept-fn`: `(lambda (state) -> boolean)`
;;; `piece`: `#f` or list of byte integers `0..255`
;;; `non-eos-special?`: `#t` iff `token-id` is a non-EOS special token.
(def (oracle-dfa-step-token (num-states : :fixnum)
                            (trans-fn : :procedure)
                            (accept-fn : :procedure)
                            (state : :fixnum)
                            (token-id : :fixnum)
                            (eos-id : :fixnum)
                            (non-eos-special? : :boolean)
                            piece)
  => :fixnum
  (cond
    ((or (fx<= num-states 0)
         (fx> num-states +oracle-dfa-max-states+)
         (fx< state 0)
         (fx>= state num-states)
         (fx< token-id 0)
         (fx< eos-id 0))
     -1)
    ((fx= token-id eos-id) (if (accept-fn state) state -1))
    (non-eos-special? -1)
    ((not (pair? piece)) -1)
    (else
     (let lp ((s state) (bs piece))
       (cond
         ((null? bs) s)
         ((or (not (pair? bs)) (fx< s 0)) -1)
         (else
          (let ((b (car bs)))
            (if (not (and (fixnum? b) (fx>= b 0) (fx<= b 255)))
              -1
              (let ((ns (:- (trans-fn s b) :fixnum)))
                (if (or (fx< ns 0) (fx>= ns num-states))
                  -1
                  (lp ns (cdr bs))))))))))))

;;; Compute the exact list of allowed token IDs for `state` over `vocab-vec`
;;; (vector of `#(piece-bytes non-eos-special?)`), matching `kont_dfa_get_state_mask`.
(def (oracle-dfa-state-allowed-tokens (num-states : :fixnum)
                                      (trans-fn : :procedure)
                                      (accept-fn : :procedure)
                                      (state : :fixnum)
                                      (eos-id : :fixnum)
                                      (vocab-vec : :vector))
  => :list
  (if (or (fx<= num-states 0)
          (fx> num-states +oracle-dfa-max-states+)
          (fx< state 0)
          (fx>= state num-states)
          (fx< eos-id 0))
    '()
    (let ((n (vector-length vocab-vec)))
      (let lp ((id 0) (acc '()))
        (if (fx>= id n)
          (reverse acc)
          (let ((ent (vector-ref vocab-vec id)))
            (unless (and (vector? ent)
                         (fx>= (vector-length ent) 2)
                         (boolean? (vector-ref ent 1)))
              (error "oracle-dfa-state-allowed-tokens: malformed vocab entry" id ent))
            (let* ((piece (vector-ref ent 0))
                   (sp? (vector-ref ent 1))
                   (ns (oracle-dfa-step-token num-states trans-fn accept-fn
                                              state id eos-id sp? piece)))
              (lp (fx+ id 1) (if (fx>= ns 0) (cons id acc) acc)))))))))

;;; Simulate `k` concurrent lock-free CAS mask publishers racing on the same
;;; cold state `(state, req-vocab)` against a pinned DFA `(pinned-vocab, cur-owner)`.
;;; Returns `(values status winner-id leaked-allocs cas-losses)` where:
;;;   - `status`: `'ok` or `'vocab-mismatch` or `'oom-fail-closed`
;;;   - `leaked-allocs`: ALWAYS 0 (all losing candidates are destroyed).
(def (oracle-dfa-cas-publish-sim (pinned-vocab : :fixnum)
                                 (req-vocab : :fixnum)
                                 (specials-oom? : :boolean)
                                 (existing-owner : :fixnum)
                                 (racers : :fixnum))
  (cond
    ((or (fx< pinned-vocab 0) (fx<= req-vocab 0) (fx<= racers 0))
     (values 'invalid -1 0 0))
    ((and (fx> pinned-vocab 0) (not (fx= pinned-vocab req-vocab)))
     (values 'vocab-mismatch -1 0 0))
    ((and (fx= pinned-vocab 0) specials-oom?)
     (values 'oom-fail-closed -1 0 0))
    ((fx>= existing-owner 0)
     (values 'ok existing-owner 0 0))
    (else
     ;; Racer 0 wins CAS; racers 1..racers-1 lose CAS, destroy local bitset -> 0 leaks.
     (values 'ok 0 0 (fx- racers 1)))))

;;; Constant CTA shared-memory formula matching `KONT_CU_LIN_MLA_SMEM_BYTES(R)`
;;; in `csrc/backends/cuda/cuda_lineage_mla.cuh` (strictly independent of r_kv, d_rope, seq_len).
(def (oracle-cuda-lineage-mla-smem-bytes (rows-per-cta : :fixnum))
  => :fixnum
  (unless (and (fx> rows-per-cta 0) (fx<= rows-per-cta 128))
    (error "oracle-cuda-lineage-mla-smem-bytes: rows-per-cta must be in [1, 128]" rows-per-cta))
  (fx* (fx+ 512 (fx* rows-per-cta 68)) 4))

;;; Pure-Scheme reference predicate matching `kont_dag_cuda_lineage_mla` (`kont_dag_desc.h`).
(def (oracle-cuda-lineage-mla-allowed? (flags : :integer)
                                       (bit-lin-mla : :integer)
                                       (batch-size : :fixnum)
                                       (sparse-topk-blocks : :fixnum))
  => :boolean
  (and (>= flags 0)
       (> bit-lin-mla 0)
       (not (= (bitwise-and flags bit-lin-mla) 0))
       (fx>= sparse-topk-blocks 0)
       (fx< sparse-topk-blocks 2)
       (fx>= batch-size 2)
       (fx<= batch-size 256)))

;;; Exact avoided latent KV slab reads across pure-lineage CTAs:
;;; `sum_{g} (if (and (>= cnt_g 2) (>= sh_g 4)) (* (- cnt_g 1) sh_g) 0)`.
(def (oracle-cuda-lineage-mla-saved-slabs (groups : :list))
  => :integer
  (let lp ((xs groups) (acc 0))
    (cond
      ((null? xs) acc)
      ((not (pair? xs))
       (error "oracle-cuda-lineage-mla-saved-slabs: groups must be a proper list" groups))
      (else
       (let ((g (car xs)))
         (unless (and (pair? g)
                      (integer? (car g)) (>= (car g) 0)
                      (integer? (cdr g)) (>= (cdr g) 0))
           (error "oracle-cuda-lineage-mla-saved-slabs: invalid (cnt . sh) group" g))
         (let ((cnt (car g))
               (sh  (cdr g)))
           (lp (cdr xs)
               (if (and (>= cnt 2) (>= sh 4))
                 (+ acc (* (- cnt 1) sh))
                 acc))))))))

;;; Checked Safetensors span validation for merged MLA `kv_a_proj_with_mqa.weight`.
(def (oracle-st-mla-kva-span-valid? (s0 : :integer)
                                    (s1 : :integer)
                                    (data-size : :integer)
                                    (r-kv : :integer)
                                    (d-rope : :integer)
                                    (row-bytes : :integer))
  => :boolean
  (and (>= s0 0) (>= s1 s0) (<= s1 data-size)
       (> r-kv 0) (> d-rope 0) (> row-bytes 0)
       (<= (+ r-kv d-rope) #xffffffff)
       (= (- s1 s0) (* (+ r-kv d-rope) row-bytes))))

;;; Checked Safetensors span validation for merged MLA `kv_b_proj.weight`.
(def (oracle-st-mla-kvb-span-valid? (s0 : :integer)
                                    (s1 : :integer)
                                    (data-size : :integer)
                                    (n-heads : :integer)
                                    (d-nope : :integer)
                                    (d-v : :integer)
                                    (row-bytes : :integer))
  => :boolean
  (and (>= s0 0) (>= s1 s0) (<= s1 data-size)
       (> n-heads 0) (> d-nope 0) (> d-v 0) (> row-bytes 0)
       (<= (+ d-nope d-v) #xffffffff)
       (<= (* n-heads (+ d-nope d-v)) #xffffffff)
       (= (- s1 s0) (* (* n-heads (+ d-nope d-v)) row-bytes))))

;;; Checked Safetensors span validation for fused Hybrid-SSM `in_proj_qkv.weight`.
(def (oracle-st-ssm-qkv-span-valid? (s0 : :integer)
                                    (s1 : :integer)
                                    (data-size : :integer)
                                    (d-k : :integer)
                                    (d-v : :integer)
                                    (row-bytes : :integer))
  => :boolean
  (and (>= s0 0) (>= s1 s0) (<= s1 data-size)
       (> d-k 0) (> d-v 0) (> row-bytes 0)
       (<= (+ (* 2 d-k) d-v) #xffffffff)
       (= (- s1 s0) (* (+ (* 2 d-k) d-v) row-bytes))))
