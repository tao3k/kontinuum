;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Cross-Layer Residual Speculative Lookahead MoE Routing Probe,
;;; Q2_0_EMMU Cold-Slab Codec & Distributed EP Partitioner
;;; (`runtime/residency/lookahead-moe-routing-probe.ss`, ADR-0123 / REQ-LOOK-1..4).
;;;
;;; Strict Zero-C & Plane Separation Guarantees:
;;;   - ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;   - ZERO new C / Metal / CUDA lines (`C_METAL_CUDA_FILES_CHANGED=0`).
;;;   - Exact integer microsecond P-Core slack budget (`55,890 + 122,470 = 178,360 us`)
;;;     and distributed EP All-to-All barrier folding calculator (`REQ-LOOK-1`).
;;;   - Immutable IEEE-754 FNV-64 weight-sealed rank-`r` cross-layer probe
;;;     `P_{L->L+delta}(h_L) = W_up * (W_down * rmsnorm(h_L)) + b`,
;;;     `delta in [1, 3]`, with exact binary32 finiteness gating (`exp8 == #xFF` -> `422`),
;;;     canonical smaller-expert-id tie-break (`0-ULP`), and softmax confidence gate.
;;;   - Real `Cold-Q2_0_EMMU` (`10 B / 32 weights`: 2B LE FP16 scale + 8B 2-bit codes,
;;;     `1.80x` smaller than `Q4_0` `18 B / 32`) encoder, atomic `f32` warmup dequantizer,
;;;     and row-symmetric `Q8_0` compact repacker reusing `gdn-cartridge-q8-codec.ss`.
;;;   - Exact 64-bit `(domain_tag, policy_seal, model_id)` anti-`u32`-collision sealing (`403`).
;;;   - Fail-closed remote EP peer freshness/pressure filter via `cluster-capacity-gossip.ss`.

(import (only-in :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
                 flonum->f32-bits
                 flonum->f16-bits
                 f16-bits->flonum)
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 fnv64-string)
        (only-in :tao3k/kontinuum/runtime/residency/gdn-cartridge-q8-codec
                 gdn-hex64
                 gdn-fnv64-f32vector
                 gdn-fnv64-u8vector
                 gdn-u32-low
                 quantize-rows-q8)
        (only-in :tao3k/kontinuum/runtime/residency/cluster-capacity-gossip
                 cluster-capacity-directory?
                 cluster-capacity-fresh-peers)
        (only-in :tao3k/kontinuum/runtime/residency/cluster-overclock-planner
                 cluster-peer-capacity-node-id
                 cluster-peer-capacity-safe-headroom-bytes
                 cluster-peer-capacity-vm-pressure-level))

(export +lookahead-gpu-wave-us+
        +lookahead-cpu-stage0-us+
        +lookahead-cpu-slack-us+
        +lookahead-max-horizon+
        +lookahead-bps-scale+
        +emmu-dtype-q4-0+
        +emmu-dtype-q2-0-emmu+
        +emmu-q4-0-block-bytes+
        +emmu-q2-0-block-bytes+
        +emmu-block-weights+
        (struct-out q2-0-emmu-slab)
        (struct-out residual-lookahead-probe)
        compute-lookahead-slack-budget
        compute-ep-barrier-overlap
        compute-lowrank-probe-compression
        lookahead-f32-finite?
        lookahead-f32vector-finite?
        lookahead-auth-valid?
        residual-cosine-similarity
        lookahead-cand-better?
        select-canonical-topk-experts
        pack-expert-q2-0-emmu
        verify-q2-0-emmu-slab
        warmup-dequant-q2-0-emmu->f32!
        warmup-repack-q2-0-emmu->q8
        make-sealed-lookahead-probe
        verify-lookahead-probe-seal
        predict-lookahead-experts
        partition-lookahead-candidates)

;;; =========================================================================
;;; 1. Hardware Pipeline, Horizon & Mixed-Strata Constants
;;; =========================================================================

(def +lookahead-gpu-wave-us+   178360)
(def +lookahead-cpu-stage0-us+  55890)
(def +lookahead-cpu-slack-us+  122470)
(def +lookahead-max-horizon+        3)
(def +lookahead-bps-scale+      10000)

(def +emmu-dtype-q4-0+              0)
(def +emmu-dtype-q2-0-emmu+         1)
(def +emmu-q4-0-block-bytes+       18)
(def +emmu-q2-0-block-bytes+       10)
(def +emmu-block-weights+          32)

(def +fnv64-offset-basis+ #xCBF29CE484222325)
(def +fnv64-prime+        #x100000001B3)
(def +fnv64-mask+         #xFFFFFFFFFFFFFFFF)

(def (%fnv64-mix-u64 (h : :integer) (v : :integer)) => :integer
  (let lp ((i 0) (acc h))
    (if (fx>= i 8)
      acc
      (let ((b (bitwise-and (arithmetic-shift v (fx* -8 i)) #xFF)))
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor acc b) +fnv64-prime+) +fnv64-mask+))))))

(def (%valid-identity-fields? domain-tag policy-seal model-id) => :boolean
  (and (integer? domain-tag)
       (> domain-tag 0)
       (<= domain-tag +fnv64-mask+)
       (string? policy-seal)
       (fx> (string-length policy-seal) 0)
       (string? model-id)
       (fx> (string-length model-id) 0)))

(def (lookahead-auth-valid? exp-domain act-domain exp-policy act-policy exp-model act-model)
  (cond
   ((not (and (%valid-identity-fields? exp-domain exp-policy exp-model)
              (%valid-identity-fields? act-domain act-policy act-model)))
    (values #f "invalid-or-zero-identity"))
   ((not (= exp-domain act-domain))
    (if (= (gdn-u32-low exp-domain) (gdn-u32-low act-domain))
      (values #f "domain-tag-u32-collision-rejected")
      (values #f "domain-tag-mismatch")))
   ((not (equal? exp-policy act-policy))
    (values #f "policy-seal-mismatch"))
   ((not (equal? exp-model act-model))
    (values #f "model-id-mismatch"))
   (else
    (values #t "ok"))))

;; Exact IEEE-754 binary32 exponent check (`exp8 == #xFF` catches NaN and +/-Inf).
(def (lookahead-f32-finite? (v : :flonum)) => :boolean
  (let* ((bits (flonum->f32-bits v))
         (exp8 (bitwise-and (arithmetic-shift bits -23) #xFF)))
    (not (= exp8 #xFF))))

(def (lookahead-f32vector-finite? (vec : :f32vector)) => :boolean
  (let ((n (f32vector-length vec)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) #t)
       ((not (lookahead-f32-finite? (f32vector-ref vec i))) #f)
       (else (lp (fx+ i 1)))))))

(def (%copy-f32vector (src : :f32vector)) => :f32vector
  (let* ((n (f32vector-length src)) (dst (make-f32vector n 0.0)))
    (subf32vector-move! src 0 n dst 0)
    dst))

;;; =========================================================================
;;; 2. Slack-Window Budget, EP Barrier Folding & Compression Calculators
;;; =========================================================================

(def (compute-lookahead-slack-budget (probe-us : :integer)
                                     (warmup-us : :integer)
                                     (ep-issue-us : :integer)
                                     gpu-wave-us: (gpu-us +lookahead-gpu-wave-us+)
                                     cpu-stage0-us: (cpu-us +lookahead-cpu-stage0-us+))
  (let* ((slack-us   (max 0 (- gpu-us cpu-us)))
         (spec-us    (+ (max 0 probe-us) (max 0 warmup-us) (max 0 ep-issue-us)))
         (exposed-us (max 0 (- spec-us slack-us)))
         (headroom   (max 0 (- slack-us spec-us)))
         (util-bps   (if (> slack-us 0)
                       (min +lookahead-bps-scale+ (quotient (* spec-us +lookahead-bps-scale+) slack-us))
                       +lookahead-bps-scale+)))
    (hash ("gpu_wave_us" gpu-us)
          ("cpu_stage0_us" cpu-us)
          ("cpu_slack_us" slack-us)
          ("spec_total_us" spec-us)
          ("probe_us" (max 0 probe-us))
          ("warmup_us" (max 0 warmup-us))
          ("ep_issue_us" (max 0 ep-issue-us))
          ("exposed_wave_stall_us" exposed-us)
          ("remaining_slack_us" headroom)
          ("slack_utilization_bps" util-bps)
          ("zero_wave_stall" (= exposed-us 0)))))

(def (compute-ep-barrier-overlap (n-layers : :integer)
                                 (delta : :integer)
                                 (layer-compute-us : :integer)
                                 (ep-xfer-us : :integer))
  (let* ((d             (max 0 delta))
         (shadow-us     (* d (max 0 layer-compute-us)))
         (xfer          (max 0 ep-xfer-us))
         (exposed-per-l (max 0 (- xfer shadow-us)))
         (overlapped-l  (max 0 (- (max 0 n-layers) d)))
         (reactive-us   (* (max 0 n-layers) xfer))
         (lookahead-us  (+ (* (min (max 0 n-layers) d) xfer)
                           (* overlapped-l exposed-per-l)))
         (saved-us      (max 0 (- reactive-us lookahead-us))))
    (hash ("n_layers" (max 0 n-layers))
          ("horizon_delta" d)
          ("layer_compute_us" (max 0 layer-compute-us))
          ("ep_xfer_us" xfer)
          ("compute_shadow_us" shadow-us)
          ("exposed_ep_stall_per_layer_us" exposed-per-l)
          ("fully_folded" (and (> d 0) (= exposed-per-l 0)))
          ("overlapped_layers" overlapped-l)
          ("reactive_total_barrier_us" reactive-us)
          ("lookahead_total_barrier_us" lookahead-us)
          ("saved_barrier_us" saved-us))))

(def (compute-lowrank-probe-compression (hidden-dim : :integer)
                                        (num-experts : :integer)
                                        (rank : :integer)
                                        with-bias?: (bias? #f))
  (let* ((dense-params (* hidden-dim num-experts))
         (lr-params    (+ (* rank (+ hidden-dim num-experts))
                          (if bias? num-experts 0)))
         (dense-bytes  (* dense-params 4))
         (lr-bytes     (* lr-params 4))
         (ratio-x100   (if (> lr-params 0)
                         (quotient (* dense-params 100) lr-params)
                         0)))
    (hash ("hidden_dim" hidden-dim)
          ("num_experts" num-experts)
          ("rank" rank)
          ("with_bias" (if bias? #t #f))
          ("dense_params" dense-params)
          ("lowrank_params" lr-params)
          ("dense_bytes_f32" dense-bytes)
          ("lowrank_bytes_f32" lr-bytes)
          ("compression_ratio_x100" ratio-x100)
          ("strictly_smaller" (< lr-params dense-params)))))

;;; =========================================================================
;;; 3. Residual Cosine Continuity & Canonical Deterministic Top-K
;;; =========================================================================

(def (residual-cosine-similarity (h-prev : :f32vector) (h-cur : :f32vector))
  (let ((n (f32vector-length h-prev)))
    (cond
     ((or (fx<= n 0) (not (fx= n (f32vector-length h-cur))))
      (values #f 400 "residual-dim-mismatch" 0))
     ((or (not (lookahead-f32vector-finite? h-prev))
          (not (lookahead-f32vector-finite? h-cur)))
      (values #f 422 "non-finite-residual" 0))
     (else
      (let lp ((i 0) (dot 0.0) (n1 0.0) (n2 0.0))
        (if (fx>= i n)
          (let ((denom (sqrt (* n1 n2))))
            (if (or (<= denom 0.0) (not (lookahead-f32-finite? denom)))
              (values #t 200 0.0 0)
              (let* ((raw (/ dot denom))
                     (c   (max -1.0 (min 1.0 raw)))
                     (bps (inexact->exact (round (* c 10000.0)))))
                (values #t 200 c bps))))
          (let ((a (f32vector-ref h-prev i))
                (b (f32vector-ref h-cur i)))
            (lp (fx+ i 1) (+ dot (* a b)) (+ n1 (* a a)) (+ n2 (* b b))))))))))

;; Canonical strict weak order: higher score wins; exact tie goes to smaller expert id.
(def (lookahead-cand-better? (s1 : :flonum) (id1 : :fixnum)
                             (s2 : :flonum) (id2 : :fixnum))
  => :boolean
  (or (> s1 s2)
      (and (= s1 s2) (fx< id1 id2))))

(def (%insert-topk-desc xs item k)
  (let lp ((cur xs) (acc '()) (cnt 0))
    (cond
     ((fx>= cnt k) (reverse acc))
     ((null? cur) (reverse (cons item acc)))
     ((lookahead-cand-better? (cdr item) (car item) (cdar cur) (caar cur))
      (let take-lp ((rem (cons item cur)) (out acc) (c cnt))
        (if (or (null? rem) (fx>= c k))
          (reverse out)
          (take-lp (cdr rem) (cons (car rem) out) (fx+ c 1)))))
     (else
      (lp (cdr cur) (cons (car cur) acc) (fx+ cnt 1))))))

;; Exact deterministic top-`k` over `logits-f32`. Returns `(values ok? code pairs-or-err)`.
;; Each element of `pairs` is `(expert-id . logit)`.
(def (select-canonical-topk-experts (logits-f32 : :f32vector) (k : :fixnum))
  (let ((e (f32vector-length logits-f32)))
    (cond
     ((or (fx<= e 0) (fx< k 0) (fx> k e))
      (values #f 400 "invalid-topk-params"))
     ((not (lookahead-f32vector-finite? logits-f32))
      (values #f 422 "non-finite-router-logits"))
     ((fx= k 0)
      (values #t 200 '()))
     (else
      (let lp ((i 0) (best '()))
        (if (fx>= i e)
          (values #t 200 best)
          (lp (fx+ i 1)
              (%insert-topk-desc best (cons i (f32vector-ref logits-f32 i)) k))))))))

;;; =========================================================================
;;; 4. Real Cold-Q2_0_EMMU (10 B / 32 weights) Codec & Warmup Dequantizer
;;; =========================================================================
;; On-chip `gpu-dtype-code = 1` (`Q2_0_EMMU`) block layout:
;;   - Bytes [0..1]: little-endian IEEE-754 binary16 scale `d = max_abs / 3.0`
;;   - Bytes [2..9]: 8 bytes holding 32 unsigned 2-bit symmetric codes (`4 codes/byte`):
;;       code 0 -> -3*d, code 1 -> -1*d, code 2 -> +1*d, code 3 -> +3*d
;;   Total = `10 B / 32 weights` vs `Q4_0 = 18 B / 32 weights` (`1.80x` smaller).

(defstruct q2-0-emmu-slab
  (layer
   expert-id
   rows
   cols
   n-blocks
   domain-tag
   policy-seal
   model-id
   dtype-code
   bytes-u8
   seal-hex)
  final: #t)

(def (%compute-q2-slab-seal layer expert-id rows cols n-blocks
                            domain-tag policy-seal model-id bytes-u8)
  (let* ((h0 +fnv64-offset-basis+)
         (h1 (%fnv64-mix-u64 h0 layer))
         (h2 (%fnv64-mix-u64 h1 expert-id))
         (h3 (%fnv64-mix-u64 h2 rows))
         (h4 (%fnv64-mix-u64 h3 cols))
         (h5 (%fnv64-mix-u64 h4 n-blocks))
         (h6 (%fnv64-mix-u64 h5 domain-tag))
         (h7 (%fnv64-mix-u64 h6 (fnv64-string policy-seal)))
         (h8 (%fnv64-mix-u64 h7 (fnv64-string model-id)))
         (h9 (%fnv64-mix-u64 h8 +emmu-dtype-q2-0-emmu+))
         (h10 (gdn-fnv64-u8vector h9 bytes-u8)))
    (gdn-hex64 h10)))

(def (%quantize-q2-sym-code (x : :flonum) (inv-d : :flonum)) => :fixnum
  (let ((q (* x inv-d)))
    (cond
     ((< q -2.0) 0)
     ((< q  0.0) 1)
     ((< q  2.0) 2)
     (else       3))))

(def (%dequant-q2-sym-level (code : :fixnum)) => :flonum
  (cond
   ((fx= code 0) -3.0)
   ((fx= code 1) -1.0)
   ((fx= code 2)  1.0)
   (else          3.0)))

(def (pack-expert-q2-0-emmu (layer : :fixnum)
                            (expert-id : :fixnum)
                            (rows : :fixnum)
                            (cols : :fixnum)
                            (weights-f32 : :f32vector)
                            (domain-tag : :integer)
                            (policy-seal : :string)
                            (model-id : :string))
  (let ((total (fx* rows cols)))
    (cond
     ((not (%valid-identity-fields? domain-tag policy-seal model-id))
      (values #f 403 "invalid-identity-fields"))
     ((or (fx< layer 0) (fx< expert-id 0)
          (fx<= rows 0) (fx<= cols 0)
          (not (fx= (f32vector-length weights-f32) total))
          (not (fx= (fxmodulo total +emmu-block-weights+) 0)))
      (values #f 400 "invalid-q2-slab-shape"))
     ((not (lookahead-f32vector-finite? weights-f32))
      (values #f 422 "non-finite-q2-weights"))
     (else
      (let* ((nb  (fxquotient total +emmu-block-weights+))
             (buf (make-u8vector (fx* nb +emmu-q2-0-block-bytes+) 0)))
        (let blk-lp ((b 0))
          (if (fx>= b nb)
            (let ((seal (%compute-q2-slab-seal layer expert-id rows cols nb
                                               domain-tag policy-seal model-id buf)))
              (values #t 200
                      (make-q2-0-emmu-slab
                        layer expert-id rows cols nb
                        domain-tag policy-seal model-id
                        +emmu-dtype-q2-0-emmu+ buf seal)))
            (let* ((wbase (fx* b +emmu-block-weights+))
                   (obase (fx* b +emmu-q2-0-block-bytes+))
                   (mabs  (let m-lp ((j 0) (mx 0.0))
                            (if (fx>= j +emmu-block-weights+)
                              mx
                              (let ((a (abs (f32vector-ref weights-f32 (fx+ wbase j)))))
                                (m-lp (fx+ j 1) (if (> a mx) a mx))))))
                   (d-raw (/ mabs 3.0))
                   (h16   (if (> d-raw 0.0) (flonum->f16-bits d-raw) 0))
                   (d-f16 (f16-bits->flonum h16))
                   (inv-d (if (> d-f16 0.0) (/ 1.0 d-f16) 0.0)))
              (u8vector-set! buf obase (fxand h16 #xFF))
              (u8vector-set! buf (fx+ obase 1) (fxand (fxarithmetic-shift-right h16 8) #xFF))
              (let byte-lp ((k 0))
                (when (fx< k 8)
                  (let* ((j0 (fx+ wbase (fx* k 4)))
                         (c0 (%quantize-q2-sym-code (f32vector-ref weights-f32 j0) inv-d))
                         (c1 (%quantize-q2-sym-code (f32vector-ref weights-f32 (fx+ j0 1)) inv-d))
                         (c2 (%quantize-q2-sym-code (f32vector-ref weights-f32 (fx+ j0 2)) inv-d))
                         (c3 (%quantize-q2-sym-code (f32vector-ref weights-f32 (fx+ j0 3)) inv-d))
                         (packed (fxior c0
                                        (fxarithmetic-shift-left c1 2)
                                        (fxarithmetic-shift-left c2 4)
                                        (fxarithmetic-shift-left c3 6))))
                    (u8vector-set! buf (fx+ obase (fx+ 2 k)) packed)
                    (byte-lp (fx+ k 1)))))
              (blk-lp (fx+ b 1))))))))))

(def (verify-q2-0-emmu-slab slab exp-domain exp-policy exp-model)
  (if (not (q2-0-emmu-slab? slab))
    (values #f 400 "not-a-q2-0-emmu-slab")
    (let-values (((auth-ok? auth-reason)
                  (lookahead-auth-valid?
                    exp-domain (q2-0-emmu-slab-domain-tag slab)
                    exp-policy (q2-0-emmu-slab-policy-seal slab)
                    exp-model  (q2-0-emmu-slab-model-id slab))))
      (if (not auth-ok?)
        (values #f 403 auth-reason)
        (let* ((nb  (q2-0-emmu-slab-n-blocks slab))
               (buf (q2-0-emmu-slab-bytes-u8 slab))
               (exp-len (fx* nb +emmu-q2-0-block-bytes+)))
          (if (not (fx= (u8vector-length buf) exp-len))
            (values #f 422 "q2-slab-length-tampered")
            (let ((re-seal (%compute-q2-slab-seal
                             (q2-0-emmu-slab-layer slab)
                             (q2-0-emmu-slab-expert-id slab)
                             (q2-0-emmu-slab-rows slab)
                             (q2-0-emmu-slab-cols slab)
                             nb
                             (q2-0-emmu-slab-domain-tag slab)
                             (q2-0-emmu-slab-policy-seal slab)
                             (q2-0-emmu-slab-model-id slab)
                             buf)))
              (if (equal? re-seal (q2-0-emmu-slab-seal-hex slab))
                (values #t 200 "ok")
                (values #f 422 "q2-slab-fnv64-seal-mismatch")))))))))

;; Atomic two-stage `Cold-Q2_0_EMMU` -> `f32` decompression warmup:
;; verifies 64-bit identity (`403`) + FNV-64 seal (`422`) + FP16 scale finiteness (`422`)
;; into a staging buffer before moving into `out-f32` (`0` mutation on error!).
(def (warmup-dequant-q2-0-emmu->f32! slab (out-f32 : :f32vector)
                                     exp-domain exp-policy exp-model)
  (let-values (((ok? code reason) (verify-q2-0-emmu-slab slab exp-domain exp-policy exp-model)))
    (if (not ok?)
      (values #f code reason)
      (let* ((nb    (q2-0-emmu-slab-n-blocks slab))
             (total (fx* nb +emmu-block-weights+))
             (buf   (q2-0-emmu-slab-bytes-u8 slab)))
        (if (not (fx= (f32vector-length out-f32) total))
          (values #f 400 "q2-dequant-output-dim-mismatch")
          (let ((stage (make-f32vector total 0.0)))
            (let blk-lp ((b 0))
              (if (fx>= b nb)
                (begin
                  (subf32vector-move! stage 0 total out-f32 0)
                  (values #t 200
                          (hash ("layer" (q2-0-emmu-slab-layer slab))
                                ("expert_id" (q2-0-emmu-slab-expert-id slab))
                                ("n_blocks" nb)
                                ("q2_bytes" (u8vector-length buf))
                                ("q4_equiv_bytes" (fx* nb +emmu-q4-0-block-bytes+))
                                ("warm_f32_bytes" (fx* total 4)))))
                (let* ((obase (fx* b +emmu-q2-0-block-bytes+))
                       (wbase (fx* b +emmu-block-weights+))
                       (h16   (fxior (u8vector-ref buf obase)
                                     (fxarithmetic-shift-left
                                       (u8vector-ref buf (fx+ obase 1)) 8)))
                       (exp5  (fxand (fxarithmetic-shift-right h16 10) #x1F)))
                  (if (fx= exp5 #x1F)
                    (values #f 422 "q2-slab-non-finite-fp16-scale")
                    (let ((d (f16-bits->flonum h16)))
                      (let byte-lp ((k 0))
                        (when (fx< k 8)
                          (let* ((pk (u8vector-ref buf (fx+ obase (fx+ 2 k))))
                                 (j0 (fx+ wbase (fx* k 4))))
                            (f32vector-set! stage j0 (* d (%dequant-q2-sym-level (fxand pk 3))))
                            (f32vector-set! stage (fx+ j0 1)
                                            (* d (%dequant-q2-sym-level (fxand (fxarithmetic-shift-right pk 2) 3))))
                            (f32vector-set! stage (fx+ j0 2)
                                            (* d (%dequant-q2-sym-level (fxand (fxarithmetic-shift-right pk 4) 3))))
                            (f32vector-set! stage (fx+ j0 3)
                                            (* d (%dequant-q2-sym-level (fxand (fxarithmetic-shift-right pk 6) 3))))
                            (byte-lp (fx+ k 1)))))
                      (blk-lp (fx+ b 1)))))))))))))

;; Async P-Core warmup from `Cold-Q2_0_EMMU` directly into compact row-symmetric `Q8_0`
;; staging slot (reusing `quantize-rows-q8` from `gdn-cartridge-q8-codec.ss`).
(def (warmup-repack-q2-0-emmu->q8 slab exp-domain exp-policy exp-model)
  (let-values (((ok? code reason) (verify-q2-0-emmu-slab slab exp-domain exp-policy exp-model)))
    (if (not ok?)
      (values #f code reason)
      (let* ((rows  (q2-0-emmu-slab-rows slab))
             (cols  (q2-0-emmu-slab-cols slab))
             (tmp   (make-f32vector (fx* rows cols) 0.0)))
        (let-values (((dok? dcode drep)
                      (warmup-dequant-q2-0-emmu->f32! slab tmp exp-domain exp-policy exp-model)))
          (if (not dok?)
            (values #f dcode drep)
            (let-values (((q-u8 sc-f32) (quantize-rows-q8 tmp rows cols)))
              (let ((q8-seal (gdn-hex64
                               (gdn-fnv64-f32vector
                                 (gdn-fnv64-u8vector +fnv64-offset-basis+ q-u8)
                                 sc-f32))))
                (values #t 200
                        (hash ("layer" (q2-0-emmu-slab-layer slab))
                              ("expert_id" (q2-0-emmu-slab-expert-id slab))
                              ("rows" rows)
                              ("cols" cols)
                              ("n_blocks" (q2-0-emmu-slab-n-blocks slab))
                              ("q2_bytes" (u8vector-length (q2-0-emmu-slab-bytes-u8 slab)))
                              ("warm_f32_bytes" (fx* rows (fx* cols 4)))
                              ("warm_q8_bytes" (+ (u8vector-length q-u8) (fx* rows 4)))
                              ("q8_u8" q-u8)
                              ("scales_f32" sc-f32)
                              ("f32_ref" tmp)
                              ("q8_seal_hex" q8-seal)))))))))))

;;; =========================================================================
;;; 5. Immutable FNV-64 Sealed Low-Rank Cross-Layer Residual Probe
;;; =========================================================================

(defstruct residual-lookahead-probe
  (src-layer
   delta
   target-layer
   n-layers
   hidden-dim
   num-experts
   rank
   eps
   domain-tag
   policy-seal
   model-id
   w-down-f32   ;; [rank, hidden-dim]
   w-up-f32     ;; [num-experts, rank]
   bias-f32     ;; [num-experts] (or #f)
   seal-hex)
  final: #t)

(def (%compute-probe-seal src-l delta n-l h e r eps domain-tag policy-seal model-id
                          w-down w-up bias)
  (let* ((h0 +fnv64-offset-basis+)
         (h1 (%fnv64-mix-u64 h0 src-l))
         (h2 (%fnv64-mix-u64 h1 delta))
         (h3 (%fnv64-mix-u64 h2 n-l))
         (h4 (%fnv64-mix-u64 h3 h))
         (h5 (%fnv64-mix-u64 h4 e))
         (h6 (%fnv64-mix-u64 h5 r))
         (h7 (%fnv64-mix-u64 h6 (flonum->f32-bits eps)))
         (h8 (%fnv64-mix-u64 h7 domain-tag))
         (h9 (%fnv64-mix-u64 h8 (fnv64-string policy-seal)))
         (h10 (%fnv64-mix-u64 h9 (fnv64-string model-id)))
         (h11 (gdn-fnv64-f32vector h10 w-down))
         (h12 (gdn-fnv64-f32vector h11 w-up))
         (h13 (if bias
                (gdn-fnv64-f32vector (%fnv64-mix-u64 h12 1) bias)
                (%fnv64-mix-u64 h12 0))))
    (gdn-hex64 h13)))

(def (make-sealed-lookahead-probe (src-layer : :fixnum)
                                  (delta : :fixnum)
                                  (n-layers : :fixnum)
                                  (hidden-dim : :fixnum)
                                  (num-experts : :fixnum)
                                  (rank : :fixnum)
                                  (w-down-f32 : :f32vector)
                                  (w-up-f32 : :f32vector)
                                  (domain-tag : :integer)
                                  (policy-seal : :string)
                                  (model-id : :string)
                                  bias-f32: (bias #f)
                                  eps: (eps 1.0e-5))
  (let ((tgt (fx+ src-layer delta)))
    (cond
     ((not (%valid-identity-fields? domain-tag policy-seal model-id))
      (values #f 403 "invalid-identity-fields"))
     ((or (fx< delta 1) (fx> delta +lookahead-max-horizon+)
          (fx< src-layer 0) (fx<= n-layers 1) (fx>= tgt n-layers))
      (values #f 400 "invalid-lookahead-horizon"))
     ((or (fx<= hidden-dim 0) (fx<= num-experts 0) (fx<= rank 0)
          (fx> rank hidden-dim) (fx> rank num-experts)
          (not (fx= (f32vector-length w-down-f32) (fx* rank hidden-dim)))
          (not (fx= (f32vector-length w-up-f32) (fx* num-experts rank)))
          (and bias (not (and (f32vector? bias)
                              (fx= (f32vector-length bias) num-experts)))))
      (values #f 400 "invalid-probe-shape"))
     ((or (not (and (flonum? eps) (> eps 0.0) (lookahead-f32-finite? eps)))
          (not (lookahead-f32vector-finite? w-down-f32))
          (not (lookahead-f32vector-finite? w-up-f32))
          (and bias (not (lookahead-f32vector-finite? bias))))
      (values #f 422 "non-finite-probe-weights"))
     (else
      (let* ((wd   (%copy-f32vector w-down-f32))
             (wu   (%copy-f32vector w-up-f32))
             (bs   (and bias (%copy-f32vector bias)))
             (seal (%compute-probe-seal src-layer delta n-layers hidden-dim num-experts
                                        rank eps domain-tag policy-seal model-id wd wu bs)))
        (values #t 200
                (make-residual-lookahead-probe
                  src-layer delta tgt n-layers hidden-dim num-experts rank eps
                  domain-tag policy-seal model-id wd wu bs seal)))))))

(def (verify-lookahead-probe-seal probe exp-domain exp-policy exp-model)
  (if (not (residual-lookahead-probe? probe))
    (values #f 400 "not-a-lookahead-probe")
    (let-values (((auth-ok? auth-reason)
                  (lookahead-auth-valid?
                    exp-domain (residual-lookahead-probe-domain-tag probe)
                    exp-policy (residual-lookahead-probe-policy-seal probe)
                    exp-model  (residual-lookahead-probe-model-id probe))))
      (if (not auth-ok?)
        (values #f 403 auth-reason)
        (let ((re-seal (%compute-probe-seal
                         (residual-lookahead-probe-src-layer probe)
                         (residual-lookahead-probe-delta probe)
                         (residual-lookahead-probe-n-layers probe)
                         (residual-lookahead-probe-hidden-dim probe)
                         (residual-lookahead-probe-num-experts probe)
                         (residual-lookahead-probe-rank probe)
                         (residual-lookahead-probe-eps probe)
                         (residual-lookahead-probe-domain-tag probe)
                         (residual-lookahead-probe-policy-seal probe)
                         (residual-lookahead-probe-model-id probe)
                         (residual-lookahead-probe-w-down-f32 probe)
                         (residual-lookahead-probe-w-up-f32 probe)
                         (residual-lookahead-probe-bias-f32 probe))))
          (if (equal? re-seal (residual-lookahead-probe-seal-hex probe))
            (values #t 200 "ok")
            (values #f 422 "probe-weight-fnv64-seal-mismatch")))))))

;; Forward pass: `P_{L->L+delta}(h_L) = W_up * (W_down * rmsnorm(h_L)) + b`.
;; Computes numerically stable softmax, filters by `prob_bps >= min-conf-bps`,
;; and returns up to `k-pre` candidates sorted by `lookahead-cand-better?`.
(def (predict-lookahead-experts probe
                                (h-f32 : :f32vector)
                                (k-pre : :fixnum)
                                exp-domain exp-policy exp-model
                                min-conf-bps: (min-conf-bps 0)
                                normalize-input?: (norm? #t))
  (let-values (((ok? code reason) (verify-lookahead-probe-seal probe exp-domain exp-policy exp-model)))
    (if (not ok?)
      (values #f code reason)
      (let ((h (residual-lookahead-probe-hidden-dim probe))
            (e (residual-lookahead-probe-num-experts probe))
            (r (residual-lookahead-probe-rank probe)))
        (cond
         ((or (not (fx= (f32vector-length h-f32) h))
              (fx<= k-pre 0) (fx> k-pre e)
              (fx< min-conf-bps 0) (fx> min-conf-bps +lookahead-bps-scale+))
          (values #f 400 "invalid-predict-params"))
         ((not (lookahead-f32vector-finite? h-f32))
          (values #f 422 "non-finite-residual-input"))
         (else
          (let* ((eps    (residual-lookahead-probe-eps probe))
                 (wd     (residual-lookahead-probe-w-down-f32 probe))
                 (wu     (residual-lookahead-probe-w-up-f32 probe))
                 (bs     (residual-lookahead-probe-bias-f32 probe))
                 (inv-rms (if norm?
                            (let lp ((i 0) (ss 0.0))
                              (if (fx>= i h)
                                (/ 1.0 (sqrt (+ (/ ss (exact->inexact h)) eps)))
                                (let ((v (f32vector-ref h-f32 i)))
                                  (lp (fx+ i 1) (+ ss (* v v))))))
                            1.0))
                 (lat    (make-f32vector r 0.0))
                 (logits (make-f32vector e 0.0)))
            ;; Stage 1: lat[j] = sum_i W_down[j, i] * (h[i] * inv-rms)
            (let j-lp ((j 0))
              (when (fx< j r)
                (let ((row-off (fx* j h)))
                  (let i-lp ((i 0) (acc 0.0))
                    (if (fx>= i h)
                      (begin
                        (f32vector-set! lat j acc)
                        (j-lp (fx+ j 1)))
                      (i-lp (fx+ i 1)
                            (+ acc (* (f32vector-ref wd (fx+ row-off i))
                                      (* (f32vector-ref h-f32 i) inv-rms)))))))))
            ;; Stage 2: logits[k] = sum_j W_up[k, j] * lat[j] + bias[k]
            (let k-lp ((k 0))
              (when (fx< k e)
                (let ((row-off (fx* k r))
                      (b0 (if bs (f32vector-ref bs k) 0.0)))
                  (let j-lp ((j 0) (acc b0))
                    (if (fx>= j r)
                      (begin
                        (f32vector-set! logits k acc)
                        (k-lp (fx+ k 1)))
                      (j-lp (fx+ j 1)
                            (+ acc (* (f32vector-ref wu (fx+ row-off j))
                                      (f32vector-ref lat j)))))))))
            (if (not (lookahead-f32vector-finite? logits))
              (values #f 422 "non-finite-probe-logits")
              ;; Stage 3: stable softmax probability in integer basis points [0, 10000]
              (let* ((mx (let m-lp ((k 1) (m (f32vector-ref logits 0)))
                           (if (fx>= k e) m
                             (let ((v (f32vector-ref logits k)))
                               (m-lp (fx+ k 1) (if (> v m) v m))))))
                     (exps (make-f32vector e 0.0))
                     (sum-e (let e-lp ((k 0) (s 0.0))
                              (if (fx>= k e) s
                                (let ((ev (exp (- (f32vector-ref logits k) mx))))
                                  (f32vector-set! exps k ev)
                                  (e-lp (fx+ k 1) (+ s ev)))))))
                (let-values (((tok? tcode top-pairs) (select-canonical-topk-experts logits k-pre)))
                  (if (not tok?)
                    (values #f tcode top-pairs)
                    (let* ((admitted
                             (let flp ((xs top-pairs) (acc '()))
                               (if (null? xs)
                                 (reverse acc)
                                 (let* ((eid  (caar xs))
                                        (lg   (cdar xs))
                                        (prob (if (> sum-e 0.0) (/ (f32vector-ref exps eid) sum-e) 0.0))
                                        (pbps (inexact->exact (round (* prob 10000.0)))))
                                   (if (fx>= pbps min-conf-bps)
                                     (flp (cdr xs)
                                          (cons (hash ("expert_id" eid)
                                                      ("logit" lg)
                                                      ("prob_bps" pbps))
                                                acc))
                                     (flp (cdr xs) acc))))))
                           (filtered-out (fx- (length top-pairs) (length admitted))))
                      (values #t 200
                              (hash ("src_layer" (residual-lookahead-probe-src-layer probe))
                                    ("delta" (residual-lookahead-probe-delta probe))
                                    ("target_layer" (residual-lookahead-probe-target-layer probe))
                                    ("k_pre" k-pre)
                                    ("min_conf_bps" min-conf-bps)
                                    ("candidates" admitted)
                                    ("filtered_low_conf" filtered-out)
                                    ("logits_f32" logits)
                                    ("probe_seal_hex" (residual-lookahead-probe-seal-hex probe))))))))))))))))

;;; =========================================================================
;;; 6. Local-Hot / Local-Cold-Q2 / Remote-EP Fresh-Peer Partitioner
;;; =========================================================================
;; `hot-set`: list of locally resident hot expert IDs for target layer.
;; `owner-fn`: `(lambda (expert-id) -> string-node-id-or-#f)` (`#f` or `local-node-id` = local).
;; `gossip-dir`: optional `cluster-capacity-directory` from `cluster-capacity-gossip.ss`.
;; Any remote peer missing from `cluster-capacity-fresh-peers`, having `safe-headroom-bytes <= 0`,
;; or having `vm-pressure-level > 0` is fail-closed placed in `stale_peer_skipped`!
(def (partition-lookahead-candidates (candidates : :list)
                                     (local-node-id : :string)
                                     hot-ids: (hot-ids '())
                                     owner-fn: (owner-fn #f)
                                     gossip-dir: (gossip-dir #f)
                                     now-epoch: (now-epoch 0)
                                     max-stale-epochs: (max-stale 5)
                                     min-peer-headroom-bytes: (min-hr 0))
  (let ((hot-ht   (make-hash-table-eq))
        (fresh-ht (make-hash-table)))
    (for-each (lambda (eid) (hash-put! hot-ht eid #t)) hot-ids)
    (when (and gossip-dir (cluster-capacity-directory? gossip-dir))
      (for-each
        (lambda (pc)
          (let ((nid (cluster-peer-capacity-node-id pc))
                (hr  (cluster-peer-capacity-safe-headroom-bytes pc))
                (pr  (cluster-peer-capacity-vm-pressure-level pc)))
            (when (and (fx= pr 0) (> hr min-hr))
              (hash-put! fresh-ht nid hr))))
        (cluster-capacity-fresh-peers gossip-dir now-epoch max-stale exclude-node: local-node-id)))
    (let lp ((xs candidates) (hot '()) (cold '()) (rem '()) (stale '()))
      (if (null? xs)
        (hash ("local_hot_hit" (reverse hot))
              ("local_cold_warmup" (reverse cold))
              ("remote_ep_prefetch" (reverse rem))
              ("stale_peer_skipped" (reverse stale)))
        (let* ((c   (car xs))
               (eid (if (hash-table? c) (hash-get c "expert_id") c))
               (own (and (procedure? owner-fn) (owner-fn eid))))
          (cond
           ((or (not own) (equal? own local-node-id))
            (if (hash-key? hot-ht eid)
              (lp (cdr xs) (cons c hot) cold rem stale)
              (lp (cdr xs) hot (cons c cold) rem stale)))
           ((not gossip-dir)
            ;; No gossip directory provided -> fail-closed: cannot prove remote peer is fresh.
            (lp (cdr xs) hot cold rem
                (cons (hash ("expert_id" eid) ("peer" own) ("reason" "no-gossip-directory")) stale)))
           ((hash-key? fresh-ht own)
            (lp (cdr xs) hot cold
                (cons (hash ("expert_id" eid)
                            ("peer" own)
                            ("prob_bps" (if (hash-table? c) (hash-get c "prob_bps") 10000))
                            ("peer_safe_headroom_bytes" (hash-get fresh-ht own)))
                      rem)
                stale))
           (else
            (lp (cdr xs) hot cold rem
                (cons (hash ("expert_id" eid) ("peer" own) ("reason" "stale-or-pressured-peer"))
                      stale)))))))))
