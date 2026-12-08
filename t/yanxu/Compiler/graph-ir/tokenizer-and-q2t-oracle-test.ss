;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases, 1,880 -> 2,080):
;;;   1. Byte-Level BPE 256-Byte Unicode Bijection, Strict RFC 3629 UTF-8
;;;      Fallback & Non-'<' Special-Token Preservation (`[INST]`, `[/INST]`, `<s>`)
;;;      vs C11 `c-kont-tok-create-synthetic-bpe` (50 cases).
;;;   2. Exact IEEE-754 `0x6400` FP16 Magic Unpack & Lossless `PTQ1_0 -> Q2T`
;;;      Split-SoA Repack Bijection vs C11 `c-kont-ptq1-quantize-dequant-f32` (50 cases).
;;;   3. 64B-Aligned Hybrid Gated DeltaNet Slab Layout & FP16 State Compaction
;;;      vs C11 `c-kont-model-create-hybrid-ssm` (50 cases).
;;;   4. Compute DAG Bits 20-21 (`+dag-cuda-ptq1-q2t+`, `+dag-cuda-gdn-state-f16+`)
;;;      Fail-Closed `Audit0ULP` Custody, Scheme==C11 FNV-64 Digest & Sliced
;;;      Prefix-Block Merkle Hash Parity (50 cases).

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/platform-catalog
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/std/algorithms/quant-codecs
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/models/oracles/tokenizer-and-ternary-oracles
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/init)
(export tokenizer-and-q2t-oracle-test)

(def (%has-decoded-piece? tok buf n target)
  (let lp ((i 0))
    (cond
      ((>= i n) #f)
      ((string=? (c-kont-tok-decode-piece tok (s32vector-ref buf i)) target) #t)
      (else (lp (+ i 1))))))

(def tokenizer-and-q2t-oracle-test
  (test-suite "Compiler.graph-ir.tokenizer-and-q2t-oracle"
    (test-case "PBT: BPE 256-byte bijection, strict UTF-8 fallback & non-'<' special-token C11 parity (50 cases)"
      (let* ((tok (c-kont-tok-create-synthetic-bpe))
             (specials '("<s>" "</s>" "[INST]" "[/INST]" "[BOS]" "[EOS]" "<|im_start|>" "<|im_end|>"))
             (gen-tok
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 255)      ;; byte b
                      (gen.generator-integer-range 0 7)        ;; special idx a
                      (gen.generator-integer-range 0 7)        ;; special idx b
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-tok
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-tok
                (lambda (tup)
                  (let* ((b   (list-ref tup 0))
                         (sa  (list-ref specials (list-ref tup 1)))
                         (sb  (list-ref specials (list-ref tup 2)))
                         (sd  (list-ref tup 3))
                         (cp  (oracle-bpe-byte-to-cp b))
                         (inv (oracle-bpe-cp-to-byte cp))
                         ;; Build malformed UTF-8 prefix bytes (overlong/orphan/truncated)
                         (bad-u8 (u8vector (list-ref '(#xC0 #xC1 #x80 #xE0 #xED #xF5) (modulo sd 6))
                                           #x80 #x5B #x49))
                         (dec (oracle-utf8-decode-step bad-u8 0))
                         ;; Special splitter over `[sa] payload [sb]`
                         (payload (string-append "req_" (number->string (modulo sd 997)) " alpha"))
                         (txt (string-append sa payload sb))
                         (segs (oracle-bpe-split-specials (string->utf8 txt) specials))
                         (seg-bytes
                          (let lp ((xs segs) (acc 0))
                            (if (null? xs) acc
                              (let ((it (car xs)))
                                (lp (cdr xs)
                                    (+ acc (if (eq? (car it) 'special)
                                             (u8vector-length (string->utf8 (cdr it)))
                                             (cdr it))))))))
                         (buf (make-s32vector 128 0))
                         (n (c-kont-tok-encode-into-slice tok txt buf 0 128)))
                    (and (= inv b)
                         (= (cdr dec) 1)
                         (= (car dec) (u8vector-ref bad-u8 0))
                         (= seg-bytes (u8vector-length (string->utf8 txt)))
                         (>= n 3)
                         (string=? (c-kont-tok-decode-piece tok (s32vector-ref buf 0)) sa)
                         (string=? (c-kont-tok-decode-piece tok (s32vector-ref buf (- n 1))) sb)
                         (%has-decoded-piece? tok buf n sa)
                         (%has-decoded-piece? tok buf n sb))))
                spec-tok name: 'bpe-bijection-utf8-specials cases: 50 seed: 20260701)))
        (c-kont-tok-destroy tok)
        (require-passed rep)))

    (test-case "PBT: exact 0x6400 Q2T magic unpack & PTQ1_0->Q2T repack parity vs C11 dequant (50 cases)"
      (let* ((gen-q2t
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 4)        ;; n_blocks
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-q2t
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 2)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-q2t
                (lambda (tup)
                  (let* ((nblks (list-ref tup 0))
                         (sd    (list-ref tup 1))
                         (K     (* nblks 128))
                         (src   (make-f32vector K 0.0))
                         (pkt   (make-u8vector (* nblks 28) 0))
                         (deq   (make-f32vector K 0.0))
                         (xvec  (make-vector K 0.0)))
                    (let lp ((i 0))
                      (when (< i K)
                        (f32vector-set! src i (* 0.7 (sin (* 0.13 (exact->inexact (+ i sd))))))
                        (vector-set! xvec i (* 0.5 (cos (* 0.17 (exact->inexact (+ i sd))))))
                        (lp (+ i 1))))
                    (let ((rc (ptq1-quantize-dequant-f32! src pkt deq K))
                          (magic-ok? (and (= (oracle-q2t-code-to-f32-magic 0) -1.0)
                                          (= (oracle-q2t-code-to-f32-magic 1)  0.0)
                                          (= (oracle-q2t-code-to-f32-magic 2)  1.0))))
                      (and (= rc 1)
                           magic-ok?
                           (= (oracle-q2t-total-bytes nblks) (* nblks 34))
                           (let blk-lp ((b 0) (q2t-dot 0.0) (c-dot 0.0))
                             (if (= b nblks)
                               (< (abs (- q2t-dot c-dot)) 1e-3)
                               (let ((bp (make-u8vector 28 0))
                                     (xb (make-vector 128 0.0)))
                                 (let cp ((k 0))
                                   (when (< k 28)
                                     (u8vector-set! bp k (u8vector-ref pkt (+ (* b 28) k)))
                                     (cp (+ k 1))))
                                 (let cx ((k 0) (acc 0.0))
                                   (if (= k 128)
                                     (let* ((repacked (oracle-ptq1-to-q2t-repack-block bp))
                                            (bd (oracle-q2t-block-dot-f32 (car repacked) (cdr repacked) xb)))
                                       (blk-lp (+ b 1) (+ q2t-dot bd) (+ c-dot acc)))
                                     (let ((xi (vector-ref xvec (+ (* b 128) k)))
                                           (wi (f32vector-ref deq (+ (* b 128) k))))
                                       (vector-set! xb k xi)
                                       (cx (+ k 1) (+ acc (* wi xi)))))))))))))
                spec-q2t name: 'q2t-magic-unpack-ptq1-bijection cases: 50 seed: 20260702)))
        (require-passed rep)))

    (test-case "PBT: 64B-aligned Hybrid GDN slab layout & FP16 state halving vs C11 model factory (50 cases)"
      (let* ((gen-ssm
              (gen.generator-sequence
                (list (gen.generator-integer-range 2 4)        ;; n_layers
                      (gen.generator-integer-range 0 2)        ;; ssm_n_heads idx -> {2, 4, 8}
                      (gen.generator-integer-range 0 1)        ;; head_k idx -> {8, 16}
                      (gen.generator-integer-range 0 1)        ;; head_v idx -> {8, 16}
                      (gen.generator-integer-range 2 4)        ;; conv_k
                      (gen.generator-integer-range 0 2))))     ;; tpb idx -> {8, 16, 32}
             (spec-ssm
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-ssm
                (lambda (tup)
                  (let* ((nl  (list-ref tup 0))
                         (sh  (list-ref '(2 4 8) (list-ref tup 1)))
                         (hk  (list-ref '(8 16)  (list-ref tup 2)))
                         (hv  (list-ref '(8 16)  (list-ref tup 3)))
                         (ck  (list-ref tup 4))
                         (tpb (list-ref '(8 16 32) (list-ref tup 5)))
                         (m   (c-kont-model-create-hybrid-ssm
                                nl 64 4 2 1 sh hk hv ck "" 0 0 0 0 32 tpb 77))
                         (c-snap (c-kont-model-ssm-snapshot-bytes m))
                         (c-slab (c-kont-model-kv-block-bytes m))
                         (c-ns   (c-kont-model-ssm-n-layers m))
                         (c-ng   (- nl c-ns))
                         (kv-dt  (c-kont-model-kv-dtype m))
                         (kv-sb  (kv-slot-bytes 32 kv-dt))
                         (o-snap (oracle-hybrid-ssm-snapshot-bytes sh sh hk hv ck))
                         (o-slab (oracle-hybrid-ssm-slab-bytes c-ns o-snap c-ng tpb kv-sb))
                         (f16-b  (oracle-gdn-state-f16-bytes sh hk hv))
                         (f32-b  (* sh hk hv 4)))
                    (c-kont-model-destroy m)
                    (and (= c-snap o-snap)
                         (= (modulo c-snap 64) 0)
                         (= c-slab o-slab)
                         (= (modulo c-slab 64) 0)
                         (= (* f16-b 2) f32-b))))
                spec-ssm name: 'hybrid-ssm-64b-slab-and-fp16-state cases: 50 seed: 20260703)))
        (require-passed rep)))

    (test-case "PBT: CUDA DAG bits 20-21 fail-closed custody, FNV-64 digest & sliced prefix-hash parity (50 cases)"
      (let* ((gen-dag
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 1)        ;; audit-0ulp?
                      (gen.generator-integer-range 0 1)        ;; cuda-ptq1-q2t?
                      (gen.generator-integer-range 0 1)        ;; cuda-gdn-state-f16?
                      (gen.generator-integer-range 4 32)       ;; n_toks
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-dag
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 5)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-dag
                (lambda (tup)
                  (let* ((audit? (= (list-ref tup 0) 1))
                         (q2t?   (= (list-ref tup 1) 1))
                         (gdn16? (= (list-ref tup 2) 1))
                         (ntoks  (list-ref tup 3))
                         (sd     (list-ref tup 4))
                         (dag    (compile-scheme-dag 'cuda audit? 16 1 'decode 'hybrid-ssm-moe 4 #f
                                   (list (cons 'cuda-ptq1-q2t? q2t?)
                                         (cons 'cuda-gdn-state-f16? gdn16?))))
                         (flags  (lowered-dag-flags dag))
                         (c-dig  (dag-desc-compute-digest-fields
                                   flags
                                   (lowered-dag-cpu-gqa-min-ops dag)
                                   (lowered-dag-cpu-mla-min-ops dag)
                                   (lowered-dag-cpu-ssm-min-ops dag)
                                   (lowered-dag-metal-moe-4sg-min-batch dag)
                                   (lowered-dag-metal-moe-4sg-min-dim dag)
                                   (lowered-dag-metal-moe-rms-min-batch dag)
                                   (lowered-dag-metal-fused-swiglu-max-b dag)
                                   (lowered-dag-metal-multi-proj-max-b dag)
                                   (lowered-dag-cuda-graph-max-batch dag)))
                         (forged-flags (bitwise-ior flags +dag-cuda-gdn-state-f16+))
                         (forged-dig (scheme-dag-digest-fnv64
                                       forged-flags
                                       (lowered-dag-cpu-gqa-min-ops dag)
                                       (lowered-dag-cpu-mla-min-ops dag)
                                       (lowered-dag-cpu-ssm-min-ops dag)
                                       (lowered-dag-metal-moe-4sg-min-batch dag)
                                       (lowered-dag-metal-moe-4sg-min-dim dag)
                                       (lowered-dag-metal-moe-rms-min-batch dag)
                                       (lowered-dag-metal-fused-swiglu-max-b dag)
                                       (lowered-dag-metal-multi-proj-max-b dag)
                                       (lowered-dag-cuda-graph-max-batch dag)))
                         (forged-dag (make-lowered-dag
                                       forged-dig forged-flags
                                       (lowered-dag-cpu-gqa-min-ops dag)
                                       (lowered-dag-cpu-mla-min-ops dag)
                                       (lowered-dag-cpu-ssm-min-ops dag)
                                       (lowered-dag-metal-moe-4sg-min-batch dag)
                                       (lowered-dag-metal-moe-4sg-min-dim dag)
                                       (lowered-dag-metal-moe-rms-min-batch dag)
                                       (lowered-dag-metal-fused-swiglu-max-b dag)
                                       (lowered-dag-metal-multi-proj-max-b dag)
                                       (lowered-dag-cuda-graph-max-batch dag)
                                       2 'cuda-sm90 'hybrid-ssm-moe 'decode audit?
                                       (lowered-dag-unfused-nodes dag)
                                       (lowered-dag-fused-nodes dag)
                                       (lowered-dag-saved-dispatches dag)
                                       (lowered-dag-nodes dag)))
                         ;; Sliced prefix-block hash parity vs pure-Scheme oracle
                         (tpb 4)
                         (off (+ 3 (modulo sd 5)))
                         (tok-s32 (make-s32vector (+ off ntoks 2) 0))
                         (tok-vec (make-vector ntoks 0))
                         (salt (+ 1000 (* sd 17)))
                         (out-h (make-u64vector 16 0)))
                    (let lp ((i 0))
                      (when (< i ntoks)
                        (let ((tid (modulo (+ (* i 13) sd) 512)))
                          (s32vector-set! tok-s32 (+ off i) tid)
                          (vector-set! tok-vec i tid))
                        (lp (+ i 1))))
                    (let* ((nb (prefix-block-hashes-s32-slice! tok-s32 off ntoks tpb salt out-h 2))
                           (oh (oracle-prefix-block-hashes tok-vec tpb salt)))
                      (and (eq? (validate-lowered-dag dag audit?) 'ok)
                           (= (lowered-dag-digest dag) c-dig)
                           (eq? (oracle-cuda-ptq1-q2t-allowed? flags 11 256) q2t?)
                           (eq? (oracle-cuda-gdn-state-f16-allowed? flags audit?)
                                (and (not audit?) gdn16?))
                           (or (not audit?)
                               (eq? (validate-lowered-dag forged-dag #t) 'audit-forbids-fast-only-flag))
                           (= nb (vector-length oh))
                           (let chk ((k 0))
                             (if (>= k nb) #t
                               (and (= (u64vector-ref out-h (+ 2 k)) (vector-ref oh k))
                                    (chk (+ k 1)))))))))
                spec-dag name: 'cuda-dag-bits-20-21-and-sliced-prefix-hash cases: 50 seed: 20260704)))
        (require-passed rep)))))
