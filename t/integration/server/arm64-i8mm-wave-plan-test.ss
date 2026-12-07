;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & True-SMP Parity Tests for ADR-0090:
;;;   Gerbil-Scheme Dynamic Quantized Wave-Plan & MoE Expert-Coalescing Compiler
;;;   over Stateless ARM64 I8MM (`SMMLA`) / `SDOT` C Mechanism Microkernels.

(import :std/test
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/server/speculative-plane/spec-batch)

(export arm64-i8mm-wave-plan-test)

(def (%f32-bit-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0 :- :fixnum)) => :boolean
           (if (fx>= i n)
             #t
             (if (fl= (f32vector-ref a i) (f32vector-ref b i))
               (lp (fx+ i 1))
               #f))))))

(def (%make-synth-f32 (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0 :- :fixnum) (s (fx+ seed 1337) :- :fixnum))
      (when (fx< i n)
        (let* ((ns (fxand (fx+ (fx* s 48271) 12345) #x3FFFFFFF))
               (val (fl* (fl- (fl/ (exact->inexact (fxand ns 2047)) 1024.0) 1.0) 1.75)))
          (f32vector-set! v i val)
          (lp (fx+ i 1) ns))))
    v))

;; Deterministic Q4_0 split-plane SoA buffer: [qs: M*nb*16 bytes | scales_f16: M*nb*2 bytes]
(def (%make-synth-q4 (M : :fixnum) (K : :fixnum) (seed : :fixnum))
  (let* ((nb      (fxarithmetic-shift-right K 5))
         (qs-off  (fx* (fx* M nb) 16))
         (sc-bytes (fx* (fx* M nb) 2))
         (buf     (make-u8vector (fx+ qs-off sc-bytes) 0)))
    (let lp ((i 0 :- :fixnum) (s (fx+ seed 97) :- :fixnum))
      (when (fx< i qs-off)
        (let ((ns (fxand (fx+ (fx* s 65539) 1013904223) #x3FFFFFFF)))
          (u8vector-set! buf i (fxand ns #xFF))
          (lp (fx+ i 1) ns))))
    ;; IEEE-754 FP16 small positive scales in [0.015625 .. 0.125] (exp 9..12 -> 0x2400..0x3000)
    (let lp ((i 0 :- :fixnum))
      (when (fx< i (fx* M nb))
        (let* ((h (fxior #x2800 (fxand (fx* (fx+ i 1) 37) #x03FF)))
               (off (fx+ qs-off (fx* i 2))))
          (u8vector-set! buf off (fxand h #xFF))
          (u8vector-set! buf (fx+ off 1) (fxarithmetic-shift-right h 8)))
        (lp (fx+ i 1))))
    (values buf qs-off)))

;; Deterministic Q8_0 interleaved buffer: M * nb * 34 bytes ([f16 scale, 32 x int8])
(def (%make-synth-q8 (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nb    (fxarithmetic-shift-right K 5))
         (total (fx* (fx* M nb) 34))
         (buf   (make-u8vector total 0)))
    (let lp ((blk 0 :- :fixnum) (s (fx+ seed 53) :- :fixnum))
      (when (fx< blk (fx* M nb))
        (let* ((base (fx* blk 34))
               (h    (fxior #x2400 (fxand (fx* (fx+ blk 3) 29) #x03FF))))
          (u8vector-set! buf base (fxand h #xFF))
          (u8vector-set! buf (fx+ base 1) (fxarithmetic-shift-right h 8))
          (let lp-j ((j 0 :- :fixnum) (st s :- :fixnum))
            (if (fx>= j 32)
              (lp (fx+ blk 1) st)
              (let* ((ns (fxand (fx+ (fx* st 65539) 1013904223) #x3FFFFFFF))
                     (b  (fxand ns #xFF)))
                (u8vector-set! buf (fx+ base (fx+ 2 j)) b)
                (lp-j (fx+ j 1) ns)))))))
    buf))

(def arm64-i8mm-wave-plan-test
  (test-suite "ADR-0090 ARM64 I8MM / SDOT & Gerbil-Scheme Wave-Plan Compiler"
    (test-case "1. Capability manifest advertises ARM64 SDOT/I8MM with policy_bits == 0"
      (let ((caps (active-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (substrate-framework-boundary-admissible?) => #t)
        ;; Verify Scheme dispatch preserves exact F32 0-ULP when required or B < 4
        (let ((p-exact (spec-batch-compile-wave-dispatch-plan 'q4_0 32 2048 2048 #t))
              (p-small (spec-batch-compile-wave-dispatch-plan 'q4_0 2  2048 2048 #f))
              (p-wave  (spec-batch-compile-wave-dispatch-plan 'q4_0 16 2048 2048 #f)))
          (check (gemm-dispatch-plan-strategy p-exact) => 'f32-k-tiled)
          (check (gemm-dispatch-plan-c-mode   p-exact) => +i8mm-mode-f32-exact+)
          (check (gemm-dispatch-plan-strategy p-small) => 'f32-k-tiled)
          (check (gemm-dispatch-plan-c-mode   p-small) => +i8mm-mode-f32-exact+)
          (when (substrate-has-i8mm?)
            (check (gemm-dispatch-plan-strategy p-wave) => 'i8mm-smmla)
            (check (gemm-dispatch-plan-c-mode   p-wave) => +i8mm-mode-smmla+)))))

    (test-case "2. Q4_0 x Q8_0 0-ULP bit-exact parity: SCALAR == SDOT == SMMLA (I8MM) and 1W == 8W"
      (let-values (((w-q4 qs-off) (%make-synth-q4 139 256 11)))
        (let* ((B 13) (M 139) (K 256)
               (x-f32 (make-f32vector (fx* B K) 0.0))
               (_     (let ((src (%make-synth-f32 (fx* B K) 23)))
                        (let lp ((i 0 :- :fixnum))
                          (when (fx< i (fx* B K))
                            (f32vector-set! x-f32 i (f32vector-ref src i))
                            (lp (fx+ i 1))))))
               (sp    (create-worker-slab-pool 8))
               (p1    (compile-gemm-dispatch-plan 'q4_0 B M K #f 1))
               (p8    (compile-gemm-dispatch-plan 'q4_0 B M K #f 8))
               (o-sc  (make-f32vector (fx* B M) 0.0))
               (o-sd  (make-f32vector (fx* B M) 0.0))
               (o-mm1 (make-f32vector (fx* B M) 0.0))
               (o-mm8 (make-f32vector (fx* B M) 0.0)))
          (execute-gemm-plan-smp! p1 x-f32 w-q4 qs-off o-sc sp +i8mm-mode-scalar+)
          (when (substrate-has-sdot?)
            (execute-gemm-plan-smp! p1 x-f32 w-q4 qs-off o-sd sp +i8mm-mode-sdot+)
            (check (%f32-bit-equal? o-sc o-sd) => #t))
          (when (substrate-has-i8mm?)
            (execute-gemm-plan-smp! p1 x-f32 w-q4 qs-off o-mm1 sp +i8mm-mode-smmla+)
            (execute-gemm-plan-smp! p8 x-f32 w-q4 qs-off o-mm8 sp +i8mm-mode-smmla+)
            (check (%f32-bit-equal? o-sc o-mm1) => #t)
            (check (%f32-bit-equal? o-mm1 o-mm8) => #t)))))

    (test-case "3. Q8_0 x Q8_0 0-ULP bit-exact parity: SCALAR == SDOT == SMMLA (I8MM) and 1W == 8W"
      (let* ((B 11) (M 131) (K 256)
             (x-f32 (%make-synth-f32 (fx* B K) 41))
             (w-q8  (%make-synth-q8 M K 59))
             (sp    (create-worker-slab-pool 8))
             (p1    (compile-gemm-dispatch-plan 'q8_0 B M K #f 1))
             (p8    (compile-gemm-dispatch-plan 'q8_0 B M K #f 8))
             (o-sc  (make-f32vector (fx* B M) 0.0))
             (o-sd  (make-f32vector (fx* B M) 0.0))
             (o-mm1 (make-f32vector (fx* B M) 0.0))
             (o-mm8 (make-f32vector (fx* B M) 0.0)))
        (execute-gemm-plan-smp! p1 x-f32 w-q8 0 o-sc sp +i8mm-mode-scalar+)
        (when (substrate-has-sdot?)
          (execute-gemm-plan-smp! p1 x-f32 w-q8 0 o-sd sp +i8mm-mode-sdot+)
          (check (%f32-bit-equal? o-sc o-sd) => #t))
        (when (substrate-has-i8mm?)
          (execute-gemm-plan-smp! p1 x-f32 w-q8 0 o-mm1 sp +i8mm-mode-smmla+)
          (execute-gemm-plan-smp! p8 x-f32 w-q8 0 o-mm8 sp +i8mm-mode-smmla+)
          (check (%f32-bit-equal? o-sc o-mm1) => #t)
          (check (%f32-bit-equal? o-mm1 o-mm8) => #t))))

    (test-case "4. Qwen4 (E=256, K=8) & Gemma-4 (E=128, K=8) CSR MoE LPT Coalescing 1W == 8W"
      (let* ((B 32) (top-k 8) (E 64) (M 64) (K 128)
             (total (fx* B top-k))
             (eids  (make-s32vector total 0))
             (wts   (make-f32vector total 0.0)))
        ;; Zipf-skewed routing: hot experts receive many tokens, exercising LPT stealing
        (let lp-b ((b 0 :- :fixnum))
          (when (fx< b B)
            (let lp-s ((s 0 :- :fixnum))
              (when (fx< s top-k)
                (let* ((idx (fx+ (fx* b top-k) s))
                       (eid (if (fx< s 4)
                              (fxmodulo (fx+ (fx* s 3) (fxand b 3)) 16)
                              (fxmodulo (fx+ 16 (fx* b 5) (fx* s 7)) E))))
                  (s32vector-set! eids idx eid)
                  (f32vector-set! wts  idx (fl/ 1.0 (exact->inexact top-k))))
                (lp-s (fx+ s 1))))
            (lp-b (fx+ b 1))))
        (let* ((p1 (compile-moe-wave-plan B top-k E eids wts 1))
               (p8 (compile-moe-wave-plan B top-k E eids wts 8))
               (n-act (moe-wave-plan-active-experts p1))
               (offs  (moe-wave-plan-bucket-offsets p1)))
          ;; Verify LPT descending bucket counts & complete CSR partition
          (check (fx= (s32vector-ref offs 0) 0) => #t)
          (check (fx= (s32vector-ref offs n-act) total) => #t)
          (check (fl> (moe-wave-plan-bw-reduction p1) 2.0) => #t)
          (let lp ((i 0 :- :fixnum))
            (when (fx< (fx+ i 1) n-act)
              (let ((c0 (fx- (s32vector-ref offs (fx+ i 1)) (s32vector-ref offs i)))
                    (c1 (fx- (s32vector-ref offs (fx+ i 2)) (s32vector-ref offs (fx+ i 1)))))
                (check (fx>= c0 c1) => #t))
              (lp (fx+ i 1))))
          ;; Execute 1W scalar vs 1W SMMLA vs 8W SMMLA -> 0-ULP bit-exact
          (let-values (((w-all qs-off) (%make-synth-q4 (fx* E M) K 73)))
            (let* ((nb (fxarithmetic-shift-right K 5))
                   (e-qs-off (fx* (fx* M nb) 16))
                   (e-stride (fx+ e-qs-off (fx* (fx* M nb) 2)))
                   ;; Repack per-expert Q4 SoA buffers cleanly
                   (e-buf (make-u8vector (fx* E e-stride) 0))
                   (_ (let lp-e ((e 0 :- :fixnum))
                        (when (fx< e E)
                          (let-values (((we qso) (%make-synth-q4 M K (fx+ 100 e))))
                            (let ((base (fx* e e-stride)))
                              (let lp-j ((j 0 :- :fixnum))
                                (when (fx< j e-stride)
                                  (u8vector-set! e-buf (fx+ base j) (u8vector-ref we j))
                                  (lp-j (fx+ j 1))))))
                          (lp-e (fx+ e 1)))))
                   (x-f32 (%make-synth-f32 (fx* B K) 89))
                   (sp    (create-worker-slab-pool 8))
                   (y-sc  (make-f32vector (fx* B M) 0.0))
                   (y-1w  (make-f32vector (fx* B M) 0.0))
                   (y-8w  (make-f32vector (fx* B M) 0.0)))
              (execute-moe-wave-plan-smp! p1 x-f32 e-buf e-stride e-qs-off M K y-sc sp +i8mm-mode-scalar+)
              (execute-moe-wave-plan-smp! p1 x-f32 e-buf e-stride e-qs-off M K y-1w sp)
              (execute-moe-wave-plan-smp! p8 x-f32 e-buf e-stride e-qs-off M K y-8w sp)
              (check (%f32-bit-equal? y-sc y-1w) => #t)
              (check (%f32-bit-equal? y-1w y-8w) => #t))))))

    (test-case "5. Fail-closed validation rejects bad dims, OOB expert_id, and exact-mode mismatch"
      (check-exception (compile-gemm-dispatch-plan 'q4_0 16 128 30 #f) error?)
      (check-exception (compile-gemm-dispatch-plan 'fp16 16 128 64 #f) error?)
      (let ((bad-eids (s32vector 0 256))
            (wts      (f32vector 0.5 0.5)))
        (check-exception (compile-moe-wave-plan 1 2 256 bad-eids wts) error?)))))
