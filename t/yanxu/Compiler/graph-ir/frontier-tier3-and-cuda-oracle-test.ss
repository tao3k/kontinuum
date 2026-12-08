;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases):
;;;   1. Block-Aligned C11 FIPS 180-4 SHA-256 == Pure-Scheme Oracle Parity (40 cases).
;;;   2. Frontier OCP MXFP4 Paired Span Bounds C11 == Pure-Scheme Oracle Parity (40 cases).
;;;   3. Frontier 2D FP8 `weight_block_size` Strict Parser C11 == Pure-Scheme Oracle Parity (40 cases).
;;;   4. Tier-3 Speculative Parallel Hydrate Contiguous Prefix & Zero-Leak Trailing Release (40 cases).
;;;   5. CUDA Split-8 Bounded-SMEM Flash-MLA Partition + Split-SoA `Q8_0` GDN State +
;;;      Scheme DAG Bits 25--26 & Unknown Bit 27 Rejection (40 cases).

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/frontier-tiered-and-cuda-oracles
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/init)
(export frontier-tier3-and-cuda-oracle-test)

(def (%u8vec-eq? a b)
  (and (= (u8vector-length a) (u8vector-length b))
       (let lp ((i 0))
         (cond
           ((>= i (u8vector-length a)) #t)
           ((= (u8vector-ref a i) (u8vector-ref b i)) (lp (+ i 1)))
           (else #f)))))

(def (%tuple-spec len)
  (pbt.make-specification
    (lambda (v) (and (list? v) (= (length v) len)))
    (lambda (v) (car v))))

(def frontier-tier3-and-cuda-oracle-test
  (test-suite "Frontier Loaders, Tier-3 SHA-256 Disk KV & CUDA Split-8 MLA / Q8_0 GDN PBT (200 cases)"

    (test-case "PBT: C11 64B block-aligned SHA-256 == pure-Scheme FIPS 180-4 oracle (40 cases)"
      (let* ((gen-sha
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 320)
                      (gen.generator-integer-range 0 255)
                      (gen.generator-integer-range 1 251))))
             (rep
              (pbt.check-property gen-sha
                (lambda (tc)
                  (let* ((len (car tc))
                         (seed (cadr tc))
                         (step (caddr tc))
                         (buf (make-u8vector len 0))
                         (c-out (make-u8vector 32 0)))
                    (let lp ((i 0))
                      (when (< i len)
                        (u8vector-set! buf i (modulo (+ seed (* i step)) 256))
                        (lp (+ i 1))))
                    (and (= (sha256-hash-u8! buf len c-out) 1)
                         (%u8vec-eq? c-out (oracle-sha256-u8vector buf len)))))
                (%tuple-spec 3) name: 'sha256-c11-vs-scheme-oracle cases: 40 seed: 20260901)))
        (require-passed rep)))

    (test-case "PBT: Frontier MXFP4 paired span bounds C11 == pure-Scheme oracle (40 cases)"
      (let* ((gen-mxfp4
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 5)     ;; kind: 0 valid, 1 inv b, 2 OOB b, 3 OOB s, 4 bad cols, 5 trunc s
                      (gen.generator-integer-range 1 32)    ;; rows
                      (gen.generator-integer-range 1 16)    ;; col blocks (*32)
                      (gen.generator-integer-range 0 128)))) ;; base offset
             (rep
              (pbt.check-property gen-mxfp4
                (lambda (tc)
                  (let* ((kind (car tc))
                         (rows (cadr tc))
                         (cblks (caddr tc))
                         (off (cadddr tc))
                         (cols (if (= kind 4) (+ (* cblks 32) 1) (* cblks 32)))
                         (exp-b (* rows (quotient cols 2)))
                         (exp-s (* rows (quotient cols 32)))
                         (b0 (if (= kind 1) (+ off exp-b) off))
                         (b1 (if (= kind 1) off (+ off exp-b)))
                         (b-sz (if (= kind 2) (- (+ off exp-b) 1) (+ off exp-b 64)))
                         (s0 off)
                         (s1 (if (= kind 5) (+ off (max 0 (- exp-s 1))) (+ off exp-s)))
                         (s-sz (if (= kind 3) (- (+ off exp-s) 1) (+ off exp-s 32)))
                         (c-ok (= (container-check-mxfp4-pair b0 b1 b-sz s0 s1 s-sz rows cols) 1))
                         (s-ok (oracle-mxfp4-pair-valid? b0 b1 b-sz s0 s1 s-sz rows cols)))
                    (eq? c-ok s-ok)))
                (%tuple-spec 4) name: 'mxfp4-pair-span-bounds cases: 40 seed: 20260902)))
        (require-passed rep)))

    (test-case "PBT: Frontier 2D FP8 weight_block_size parser C11 == pure-Scheme oracle (40 cases)"
      (let* ((gen-fp8
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 6)      ;; kind
                      (gen.generator-integer-range 1 1024)   ;; br
                      (gen.generator-integer-range 1 1024)))) ;; bc
             (rep
              (pbt.check-property gen-fp8
                (lambda (tc)
                  (let* ((kind (car tc))
                         (br (cadr tc))
                         (bc (caddr tc))
                         (cfg
                          (case kind
                            ((0) (string-append "{\"weight_block_size\": [" (number->string br) ", " (number->string bc) "]}"))
                            ((1) (string-append "{\"weight_block_size\": [-" (number->string br) ", " (number->string bc) "]}"))
                            ((2) (string-append "{\"weight_block_size\": [0, " (number->string bc) "]}"))
                            ((3) (string-append "{\"weight_block_size\": [" (number->string (+ 65537 br)) ", " (number->string bc) "]}"))
                            ((4) (string-append "{\"weight_block_size\": [" (number->string br) "x, " (number->string bc) "]}"))
                            ((5) (string-append "{\"weight_block_size\": [" (number->string br) ", " (number->string bc) "}"))
                            (else "{\"other\": [64, 64]}")))
                         (out (make-u32vector 2 0))
                         (c-ok (= (container-check-fp8-block-size cfg out) 1))
                         (s-res (oracle-parse-fp8-block-size cfg)))
                    (if s-res
                      (and c-ok
                           (= (u32vector-ref out 0) (car s-res))
                           (= (u32vector-ref out 1) (cdr s-res)))
                      (and (not c-ok)
                           (= (u32vector-ref out 0) 0)
                           (= (u32vector-ref out 1) 0)))))
                (%tuple-spec 3) name: 'fp8-2d-block-size-parser cases: 40 seed: 20260903)))
        (require-passed rep)))

    (test-case "PBT: Tier-3 speculative hydrate contiguous prefix & zero-leak trailing release (40 cases)"
      (let* ((gen-t3
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 24)    ;; n-blocks
                      (gen.generator-integer-range 0 255)   ;; bitmask seed for miss/corrupt slots
                      (gen.generator-integer-range 1 24)))) ;; max-blocks cap
             (rep
              (pbt.check-property gen-t3
                (lambda (tc)
                  (let* ((n (car tc))
                         (mask (cadr tc))
                         (max-b (caddr tc))
                         (arena (emmu-arena-create 64 256))
                         (bids-s32 (make-s32vector n -1))
                         (bids-vec (make-vector n -1)))
                    (let lp ((i 0))
                      (when (< i n)
                        (let ((hit? (not (= (modulo (+ mask (* i 7)) 4) 0))))
                          (if hit?
                            (let ((bid (emmu-slab-alloc! arena)))
                              (s32vector-set! bids-s32 i bid)
                              (vector-set! bids-vec i bid))
                            (let ((neg (if (= (modulo i 2) 0) -1 -2)))
                              (s32vector-set! bids-s32 i neg)
                              (vector-set! bids-vec i neg))))
                        (lp (+ i 1))))
                    (let-values (((exp-pref exp-rel exp-tot)
                                  (oracle-tier3-assemble-prefix-and-leaks bids-vec max-b)))
                      (let* ((seq (emmu-seq-assemble-from-blocks arena max-b bids-s32 n))
                             (live-after-asm (emmu-arena-live-blocks arena))
                             (got-pref (if seq (emmu-seq-block-count seq) 0)))
                        (when seq (emmu-seq-release-all! seq))
                        (let ((live-after-rel (emmu-arena-live-blocks arena)))
                          (emmu-arena-destroy! arena)
                          (and (= (+ exp-pref exp-rel) exp-tot)
                               (= got-pref exp-pref)
                               (= live-after-asm exp-pref)
                               (= live-after-rel 0)))))))
                (%tuple-spec 3) name: 'tier3-speculative-zero-leak-assemble cases: 40 seed: 20260904)))
        (require-passed rep)))

    (test-case "PBT: CUDA Split-8 Flash-MLA partition/SMEM, Q8_0 GDN 17/64 footprint & DAG bits 25-26/27 (40 cases)"
      (let* ((gen-cu
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 2048)  ;; kv-len
                      (gen.generator-integer-range 1 8)     ;; d_k/32
                      (gen.generator-integer-range 1 8)     ;; d_v/32
                      (gen.generator-integer-range 0 1)     ;; audit?
                      (gen.generator-integer-range 0 2))))  ;; regime idx
             (rep
              (pbt.check-property gen-cu
                (lambda (tc)
                  (let* ((kv-len (car tc))
                         (dk (* (cadr tc) 32))
                         (dv (* (caddr tc) 32))
                         (audit? (= (list-ref tc 3) 1))
                         (regime (list-ref '(decode mixed prefill) (list-ref tc 4)))
                         (parts (oracle-cuda-splitk-mla-partition kv-len))
                         (covered
                          (let lp ((s 0) (prev-end 0) (tot 0))
                            (if (>= s +oracle-cu-mla-splits+)
                              (and (= tot kv-len) (= prev-end kv-len))
                              (let* ((iv (vector-ref parts s))
                                     (a (car iv))
                                     (b (cdr iv)))
                                (if (or (< a prev-end) (> a b) (> b kv-len))
                                  #f
                                  (lp (+ s 1) (max prev-end b) (+ tot (- b a))))))))
                         (q8-b (oracle-cuda-gdn-q8-head-bytes dk dv))
                         (f32-b (* dk dv 4))
                         (ov (if audit? '() '((cuda-gdn-state-q8? . #t))))
                         (dag (compile-scheme-dag 'cuda-sm90 audit? 16 1 regime 'mla-moe 4 #f ov))
                         (flags (lowered-dag-flags dag))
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
                    (and covered
                         (<= +oracle-cu-splitk-mla-smem-bytes+ +oracle-cuda-smem-limit-bytes+)
                         (= (* q8-b 64) (* f32-b 17))
                         (eq? (validate-lowered-dag dag audit?) 'ok)
                         (eq? (oracle-cuda-gdn-q8-allowed? flags audit? +dag-require-0ulp+ +dag-cuda-gdn-state-q8+)
                              (not audit?))
                         (eq? (validate-lowered-dag unk-dag audit?) 'unknown-flag-bit))))
                (%tuple-spec 5) name: 'cuda-splitk-mla-q8-gdn-and-dag-bits25-26 cases: 40 seed: 20260905)))
        (require-passed rep)))))
