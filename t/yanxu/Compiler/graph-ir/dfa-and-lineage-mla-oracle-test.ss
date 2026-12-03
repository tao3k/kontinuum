;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases across 5
;;; properties) for Lock-Free CAS Byte-DFA Constrained Decoding, CUDA
;;; Bounded-SMEM Lineage-Batched Flash-MLA (DAG Bit 27), and Frontier
;;; Safetensors MLA/SSM/FP8 Checked Span Validation.

(import :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/dfa-and-lineage-mla-oracles
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/init)

(export dfa-and-lineage-mla-oracle-test)

(def (%tuple-spec n)
  (pbt.make-specification
    (lambda (v) (and (list? v) (= (length v) n)))
    (lambda (v) (car v))))

(def dfa-and-lineage-mla-oracle-test
  (test-suite "PBT Oracles: Lock-Free CAS Byte-DFA, CUDA Lineage-MLA (DAG Bit 27) & Frontier Safetensors Spans"

    ;; Property 1 (40 cases): Byte-DFA state cap + 1-to-1 bijection between
    ;; `oracle-dfa-step-token` and `oracle-dfa-state-allowed-tokens` incl. non-EOS specials.
    (test-case "PBT (40 cases): Byte-DFA create bounds and step_token <-> get_state_mask special-token bijection"
      (let* ((gen-dfa
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 16)          ;; num-states
                      (gen.generator-integer-range 0 15)          ;; state-raw
                      (gen.generator-integer-range 0 1)           ;; accept-bit
                      (gen.generator-integer-range 0 7)           ;; eos-id
                      (gen.generator-integer-range 0 1))))        ;; exceed-cap?
             (vocab
              (vector
                (vector '(97) #f)           ;; "a"
                (vector '(98) #f)           ;; "b"
                (vector '(60 124 62) #t)    ;; non-EOS special "<|>"
                (vector '(60) #f)           ;; "<"
                (vector '(97 98) #f)        ;; "ab"
                (vector '(99) #f)           ;; "c"
                (vector '(100 101) #t)      ;; non-EOS special "de"
                (vector '() #f)))           ;; empty piece
             (rep
              (pbt.check-property gen-dfa
                (lambda (tc)
                  (let* ((nst (car tc))
                         (st  (modulo (cadr tc) nst))
                         (acc? (= (caddr tc) 1))
                         (eos (list-ref tc 3))
                         (over? (= (list-ref tc 4) 1))
                         (cap-ok (and (oracle-dfa-valid-create? nst 0)
                                      (not (oracle-dfa-valid-create? 0 0))
                                      (not (oracle-dfa-valid-create? (+ +oracle-dfa-max-states+ 1) 0))
                                      (if over? (not (oracle-dfa-valid-create? nst nst)) #t)))
                         (trans (lambda (s b)
                                  (if (or (= b 97) (= b 98) (= b 60) (= b 124) (= b 62) (= b 100) (= b 101))
                                    (modulo (+ s 1) nst)
                                    -1)))
                         (acc-fn (lambda (s) (and acc? (= s st))))
                         (allowed (oracle-dfa-state-allowed-tokens nst trans acc-fn st eos vocab))
                         (bijection-ok
                          (let lp ((id 0))
                            (if (>= id (vector-length vocab))
                              #t
                              (let* ((ent (vector-ref vocab id))
                                     (ns (oracle-dfa-step-token nst trans acc-fn st id eos
                                                                (vector-ref ent 1) (vector-ref ent 0)))
                                     (in-mask? (and (member id allowed) #t))
                                     (sp-ban? (or (= id eos) (not (vector-ref ent 1)) (not in-mask?))))
                                (and (eq? in-mask? (>= ns 0))
                                     sp-ban?
                                     (lp (+ id 1))))))))
                    (and cap-ok bijection-ok)))
                (%tuple-spec 5) name: 'dfa-create-bounds-and-special-bijection cases: 40 seed: 20261001)))
        (require-passed rep)))

    ;; Property 2 (40 cases): Lock-Free CAS single-winner publication, zero leaks,
    ;; OOM fail-closed & pinned vocab-size mismatch rejection.
    (test-case "PBT (40 cases): Lock-Free CAS publication single-winner, zero leaks & fail-closed mismatch/OOM"
      (let* ((gen-cas
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 2)     ;; pinned mode (0=unpinned, 1=match, 2=mismatch)
                      (gen.generator-integer-range 8 256)   ;; req-vocab
                      (gen.generator-integer-range 0 1)     ;; oom?
                      (gen.generator-integer-range 0 1)     ;; already-cached?
                      (gen.generator-integer-range 1 8))))  ;; racers
             (rep
              (pbt.check-property gen-cas
                (lambda (tc)
                  (let* ((pmode (car tc))
                         (req-v (cadr tc))
                         (pin-v (cond ((= pmode 0) 0) ((= pmode 1) req-v) (else (+ req-v 7))))
                         (oom?  (= (caddr tc) 1))
                         (ex    (if (and (= pmode 1) (= (list-ref tc 3) 1)) 0 -1))
                         (racers (list-ref tc 4)))
                    (let-values (((status winner leaks losses)
                                  (oracle-dfa-cas-publish-sim pin-v req-v oom? ex racers)))
                      (and (= leaks 0)
                           (cond
                             ((= pmode 2) (and (eq? status 'vocab-mismatch) (= winner -1)))
                             ((and (= pmode 0) oom?) (and (eq? status 'oom-fail-closed) (= winner -1)))
                             ((>= ex 0) (and (eq? status 'ok) (= winner ex) (= losses 0)))
                             (else (and (eq? status 'ok) (= winner 0) (= losses (- racers 1)))))))))
                (%tuple-spec 5) name: 'dfa-lockfree-cas-single-winner-zero-leak cases: 40 seed: 20261002)))
        (require-passed rep)))

    ;; Property 3 (40 cases): CUDA Lineage-MLA constant bounded SMEM (`cow4=3136B`, `cow8=4224B <= 48KiB`)
    ;; and exact avoided latent KV slab reads `(cnt - 1) * sh`.
    (test-case "PBT (40 cases): CUDA Lineage-MLA constant bounded SMEM and exact avoided latent KV slab reads"
      (let* ((gen-lin
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 8)     ;; cnt1
                      (gen.generator-integer-range 0 32)    ;; sh1
                      (gen.generator-integer-range 1 8)     ;; cnt2
                      (gen.generator-integer-range 0 32)))) ;; sh2
             (rep
              (pbt.check-property gen-lin
                (lambda (tc)
                  (let* ((c1 (car tc)) (s1 (cadr tc))
                         (c2 (caddr tc)) (s2 (list-ref tc 3))
                         (saved (oracle-cuda-lineage-mla-saved-slabs (list (cons c1 s1) (cons c2 s2))))
                         (exp1 (if (and (>= c1 2) (>= s1 4)) (* (- c1 1) s1) 0))
                         (exp2 (if (and (>= c2 2) (>= s2 4)) (* (- c2 1) s2) 0))
                         (sm4 (oracle-cuda-lineage-mla-smem-bytes 4))
                         (sm8 (oracle-cuda-lineage-mla-smem-bytes 8)))
                    (and (= sm4 +oracle-cu-lin-mla-smem-cow4+)
                         (= sm8 +oracle-cu-lin-mla-smem-cow8+)
                         (<= sm4 +oracle-cuda-smem-limit+)
                         (<= sm8 +oracle-cuda-smem-limit+)
                         (= saved (+ exp1 exp2))
                         (<= saved (+ (* c1 s1) (* c2 s2))))))
                (%tuple-spec 4) name: 'cuda-lineage-mla-smem-and-saved-slabs cases: 40 seed: 20261003)))
        (require-passed rep)))

    ;; Property 4 (40 cases): Scheme Compute DAG Bit 27 (`KONT_DAG_CUDA_LINEAGE_MLA`)
    ;; Audit0ULP custody, DSA sparse gate & unknown bit 28 fail-closed rejection.
    (test-case "PBT (40 cases): Scheme Compute DAG Bit 27 Lineage-MLA gate, Audit0ULP safety & unknown bit 28"
      (let* ((gen-dag
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 1)      ;; audit?
                      (gen.generator-integer-range 0 1)      ;; enable-lin-mla?
                      (gen.generator-integer-range 1 300)    ;; batch-size
                      (gen.generator-integer-range 0 4)      ;; sparse-topk
                      (gen.generator-integer-range 0 2))))   ;; regime
             (rep
              (pbt.check-property gen-dag
                (lambda (tc)
                  (let* ((audit? (= (car tc) 1))
                         (en?    (= (cadr tc) 1))
                         (B      (caddr tc))
                         (topk   (list-ref tc 3))
                         (regime (list-ref '(decode mixed prefill) (list-ref tc 4)))
                         (dag    (compile-scheme-dag 'cuda-sm90 audit? 16 1 regime 'mla-moe 4 #f
                                   (list (cons 'cuda-lineage-mla? en?))))
                         (flags  (lowered-dag-flags dag))
                         (allow? (oracle-cuda-lineage-mla-allowed? flags +dag-cuda-lineage-mla+ B topk))
                         (exp-allow? (and en? (< topk 2) (>= B 2) (<= B 256)))
                         (unk-flags (bitwise-ior flags (arithmetic-shift 1 28)))
                         (unk-dig (scheme-dag-digest-fnv64
                                    unk-flags
                                    (lowered-dag-cpu-gqa-min-ops dag)
                                    (lowered-dag-cpu-mla-min-ops dag)
                                    (lowered-dag-cpu-ssm-min-ops dag)
                                    (lowered-dag-metal-moe-4sg-min-batch dag)
                                    (lowered-dag-metal-moe-4sg-min-dim dag)
                                    (lowered-dag-metal-moe-rms-min-batch dag)
                                    (lowered-dag-metal-fused-swiglu-max-b dag)
                                    (lowered-dag-metal-multi-proj-max-b dag)
                                    (lowered-dag-cuda-graph-max-batch dag)))
                         (unk-dag (make-lowered-dag
                                    unk-dig unk-flags
                                    (lowered-dag-cpu-gqa-min-ops dag)
                                    (lowered-dag-cpu-mla-min-ops dag)
                                    (lowered-dag-cpu-ssm-min-ops dag)
                                    (lowered-dag-metal-moe-4sg-min-batch dag)
                                    (lowered-dag-metal-moe-4sg-min-dim dag)
                                    (lowered-dag-metal-moe-rms-min-batch dag)
                                    (lowered-dag-metal-fused-swiglu-max-b dag)
                                    (lowered-dag-metal-multi-proj-max-b dag)
                                    (lowered-dag-cuda-graph-max-batch dag)
                                    2 'cuda-sm90 'mla-moe regime audit?
                                    (lowered-dag-unfused-nodes dag)
                                    (lowered-dag-fused-nodes dag)
                                    (lowered-dag-saved-dispatches dag)
                                    (lowered-dag-nodes dag))))
                    (and (eq? (validate-lowered-dag dag audit?) 'ok)
                         (eq? allow? exp-allow?)
                         (eq? (validate-lowered-dag unk-dag audit?) 'unknown-flag-bit))))
                (%tuple-spec 5) name: 'cuda-lineage-mla-dag-bit27-and-unknown-bit28 cases: 40 seed: 20261004)))
        (require-passed rep)))

    ;; Property 5 (40 cases): Frontier Safetensors MLA/SSM checked span validators
    ;; accept exact spans and fail closed on inverted/truncated/oversized spans.
    (test-case "PBT (40 cases): Frontier Safetensors MLA kv_a/kv_b & SSM in_proj_qkv checked spans"
      (let* ((gen-st
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 64)    ;; r-kv / d-k
                      (gen.generator-integer-range 1 64)    ;; d-rope / d-v
                      (gen.generator-integer-range 1 16)    ;; n-heads
                      (gen.generator-integer-range 4 128)   ;; row-bytes
                      (gen.generator-integer-range 0 256)))) ;; s0
             (rep
              (pbt.check-property gen-st
                (lambda (tc)
                  (let* ((a (car tc)) (b (cadr tc)) (nh (caddr tc))
                         (rb (list-ref tc 3)) (s0 (list-ref tc 4))
                         (kva-len (* (+ a b) rb))
                         (kvb-len (* (* nh (+ a b)) rb))
                         (qkv-len (* (+ (* 2 a) b) rb)))
                    (and (oracle-st-mla-kva-span-valid? s0 (+ s0 kva-len) (+ s0 kva-len) a b rb)
                         (not (oracle-st-mla-kva-span-valid? s0 (+ s0 kva-len) (+ s0 kva-len -1) a b rb))
                         (not (oracle-st-mla-kva-span-valid? (+ s0 1) s0 (+ s0 kva-len) a b rb))
                         (oracle-st-mla-kvb-span-valid? s0 (+ s0 kvb-len) (+ s0 kvb-len) nh a b rb)
                         (not (oracle-st-mla-kvb-span-valid? s0 (+ s0 kvb-len -1) (+ s0 kvb-len) nh a b rb))
                         (oracle-st-ssm-qkv-span-valid? s0 (+ s0 qkv-len) (+ s0 qkv-len) a b rb)
                         (not (oracle-st-ssm-qkv-span-valid? s0 (+ s0 qkv-len 1) (+ s0 qkv-len 1) a b rb)))))
                (%tuple-spec 5) name: 'frontier-safetensors-mla-ssm-checked-spans cases: 40 seed: 20261005)))
        (require-passed rep)))))
