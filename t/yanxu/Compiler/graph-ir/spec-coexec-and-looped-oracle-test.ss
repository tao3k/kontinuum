;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases, 1,680 -> 1,880):
;;;   1. Fail-Closed NaN-Safe Masked Argmax: pure-Scheme `oracle-masked-argmax-f32`
;;;      vs C11 `c-kont-bitset-apply-and-argmax-f32` (50 cases).
;;;   2. Blockwise Signed FWHT Hadamard Rotation: pure-Scheme `oracle-fwht-signed`
;;;      vs C11 `fwht-f32!` + involution `inv(fwd(x)) == x` (50 cases).
;;;   3. `LoopCD-Hidden` Contrastive Exit: pure-Scheme `oracle-looped-cd-hidden`
;;;      vs C11 `c-kont-looped-cd-hidden-eval-f32` (`rms_match=0/1`, 50 cases).
;;;   4. Coalesced Speculative Co-Execution Wave + Selective-Logits Compaction +
;;;      Compute DAG Bits 18 & 19 (`KONT_DAG_CUDA_SELECTIVE_LOGITS`,
;;;      `KONT_DAG_CUDA_LOOPED_DEPTH`) Scheme-vs-C11 FNV-64 Digest Parity (50 cases).

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/platform-catalog
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/std/algorithms/quant-codecs
        :tao3k/kontinuum/models/oracles/spec-and-looped-oracles
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/init)
(export spec-coexec-and-looped-oracle-test)

(def spec-coexec-and-looped-oracle-test
  (test-suite "Compiler.graph-ir.spec-coexec-and-looped-oracle"
    (test-case "PBT: fail-closed NaN-safe masked argmax matches C11 bit-for-bit (50 cases)"
      (let* ((gen-am
              (gen.generator-sequence
                (list (gen.generator-integer-range 8 96)       ;; V
                      (gen.generator-integer-range 0 3)        ;; mask mode (0=none, 1=half, 2=single, 3=empty)
                      (gen.generator-integer-range 0 2)        ;; nan mode (0=none, 1=partial, 2=all)
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-am
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 4)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-am
                (lambda (tup)
                  (let* ((V (list-ref tup 0))
                         (mmode (list-ref tup 1))
                         (nmode (list-ref tup 2))
                         (sd (list-ref tup 3))
                         (lg (make-f32vector V 0.0))
                         (u8m (if (= mmode 0) #f (make-u8vector V 0)))
                         (bs (if (= mmode 0) #f (emmu-bitset-create V))))
                    (when bs (emmu-bitset-clear-all! bs))
                    (let lp ((i 0))
                      (when (< i V)
                        (let ((val (cond
                                    ((= nmode 2) +nan.0)
                                    ((and (= nmode 1) (= (modulo (+ i sd) 3) 0)) +nan.0)
                                    ((and (= mmode 2) (= i (modulo sd V))) -3.4028234e38)
                                    (else (* 0.25 (exact->inexact (- (modulo (+ (* i 11) sd) 29) 14)))))))
                          (f32vector-set! lg i val))
                        (when bs
                          (let ((allow? (cond
                                         ((= mmode 1) (= (modulo (+ i sd) 2) 0))
                                         ((= mmode 2) (= i (modulo sd V)))
                                         (else #f))))
                            (when allow?
                              (u8vector-set! u8m i 1)
                              (emmu-bitset-allow! bs i))))
                        (lp (+ i 1))))
                    (let* ((o-tok (oracle-masked-argmax-f32 lg u8m))
                           (c-tok (emmu-bitset-apply-and-argmax-f32 bs lg V))
                           (allows-ok? (or (not bs)
                                           (< c-tok 0)
                                           (= (emmu-bitset-allows? bs c-tok) 1))))
                      (when bs (emmu-bitset-destroy! bs))
                      (and (= o-tok c-tok)
                           allows-ok?
                           (or (not (= mmode 3)) (= c-tok -1))
                           (or (not (= nmode 2)) (= c-tok -1))))))
                spec-am name: 'fail-closed-nan-safe-masked-argmax cases: 50 seed: 20260601)))
        (require-passed rep)))

    (test-case "PBT: blockwise signed FWHT Hadamard matches C11 kont_fwht_f32 & exact involution (50 cases)"
      (let* ((gen-fw
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 3)        ;; block idx -> {4, 8, 16, 32}
                      (gen.generator-integer-range 1 4)        ;; n_blocks
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-fw
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 3)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-fw
                (lambda (tup)
                  (let* ((blk (list-ref '(4 8 16 32) (list-ref tup 0)))
                         (nblk (list-ref tup 1))
                         (sd (list-ref tup 2))
                         (W (* blk nblk))
                         (x-vec (make-vector W 0.0))
                         (s-vec (make-vector W 1.0))
                         (x-f32 (make-f32vector W 0.0))
                         (s-f32 (make-f32vector W 1.0))
                         (c-fwd (make-f32vector W 0.0))
                         (c-inv (make-f32vector W 0.0)))
                    (let lp ((i 0))
                      (when (< i W)
                        (let ((xv (* 0.4 (sin (* 0.13 (exact->inexact (+ i sd))))))
                              (sv (if (= (modulo (+ (* i 7) sd) 2) 0) 1.0 -1.0)))
                          (vector-set! x-vec i xv)
                          (vector-set! s-vec i sv)
                          (f32vector-set! x-f32 i xv)
                          (f32vector-set! s-f32 i sv))
                        (lp (+ i 1))))
                    (let* ((rc1 (fwht-f32! x-f32 s-f32 c-fwd 1 W blk 0))
                           (rc2 (fwht-f32! c-fwd s-f32 c-inv 1 W blk 1))
                           (o-fwd (oracle-fwht-signed x-vec s-vec blk #f))
                           (o-inv (oracle-fwht-signed o-fwd s-vec blk #t)))
                      (and (= rc1 1) (= rc2 1)
                           (let chk ((i 0))
                             (if (>= i W) #t
                               (and (< (abs (- (f32vector-ref c-fwd i) (vector-ref o-fwd i))) 1e-4)
                                    (< (abs (- (f32vector-ref c-inv i) (f32vector-ref x-f32 i))) 1e-4)
                                    (< (abs (- (vector-ref o-inv i) (vector-ref x-vec i))) 1e-9)
                                    (chk (+ i 1)))))))))
                spec-fw name: 'blockwise-signed-fwht-involution cases: 50 seed: 20260602)))
        (require-passed rep)))

    (test-case "PBT: LoopCD-Hidden contrastive exit matches C11 kont_looped_cd_hidden_eval_f32 (50 cases)"
      (let* ((gen-cd
              (gen.generator-sequence
                (list (gen.generator-integer-range 8 64)       ;; H
                      (gen.generator-integer-range 0 1)        ;; rms_match
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-cd
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 3)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-cd
                (lambda (tup)
                  (let* ((H (list-ref tup 0))
                         (rm (list-ref tup 1))
                         (sd (list-ref tup 2))
                         (omega (* 0.05 (exact->inexact (+ 1 (modulo sd 15)))))
                         (sf-v (make-vector H 0.0))
                         (sr-v (make-vector H 0.0))
                         (sf-f (make-f32vector H 0.0))
                         (sr-f (make-f32vector H 0.0))
                         (c-out (make-f32vector H 0.0)))
                    (let lp ((i 0))
                      (when (< i H)
                        (let ((a (* 0.6 (cos (* 0.11 (exact->inexact (+ i sd))))))
                              (b (* 0.5 (sin (* 0.17 (exact->inexact (+ i sd)))))))
                          (vector-set! sf-v i a)
                          (vector-set! sr-v i b)
                          (f32vector-set! sf-f i a)
                          (f32vector-set! sr-f i b))
                        (lp (+ i 1))))
                    (let* ((rc (looped-cd-hidden-eval-f32! sf-f sr-f c-out 1 H omega rm))
                           (o-out (oracle-looped-cd-hidden sf-v sr-v omega (= rm 1))))
                      (and (= rc 1)
                           (let chk ((i 0))
                             (if (>= i H) #t
                               (and (< (abs (- (f32vector-ref c-out i) (vector-ref o-out i))) 1e-4)
                                    (chk (+ i 1)))))))))
                spec-cd name: 'loopcd-hidden-contrastive-exit cases: 50 seed: 20260603)))
        (require-passed rep)))

    (test-case "PBT: speculative co-exec oracle, selective-logits compaction & DAG bits 18-19 (50 cases)"
      (let* ((gen-sc
              (gen.generator-sequence
                (list (gen.generator-integer-range 12 32)      ;; V
                      (gen.generator-integer-range 1 4)        ;; W draft len
                      (gen.generator-integer-range 0 1)        ;; cuda-selective-logits override
                      (gen.generator-integer-range 0 1)        ;; cuda-looped-depth override
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-sc
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 5)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-sc
                (lambda (tup)
                  (let* ((V (list-ref tup 0))
                         (W (list-ref tup 1))
                         (sel-on? (= (list-ref tup 2) 1))
                         (lp-on?  (= (list-ref tup 3) 1))
                         (sd (list-ref tup 4))
                         ;; 1. Verify DAG lowering bits 15 & 16 and Scheme==C11 FNV-64 digest.
                         (dag (compile-scheme-dag 'cuda #t 16 1 'mixed 'hybrid-ssm-moe 4 #f
                                (list (cons 'cuda-selective-logits? sel-on?)
                                      (cons 'cuda-looped-depth? lp-on?))))
                         (c-dig (dag-desc-compute-digest-fields
                                  (lowered-dag-flags dag)
                                  (lowered-dag-cpu-gqa-min-ops dag)
                                  (lowered-dag-cpu-mla-min-ops dag)
                                  (lowered-dag-cpu-ssm-min-ops dag)
                                  (lowered-dag-metal-moe-4sg-min-batch dag)
                                  (lowered-dag-metal-moe-4sg-min-dim dag)
                                  (lowered-dag-metal-moe-rms-min-batch dag)
                                  (lowered-dag-metal-fused-swiglu-max-b dag)
                                  (lowered-dag-metal-multi-proj-max-b dag)
                                  (lowered-dag-cuda-graph-max-batch dag)))
                         (dag-ok?
                          (and (= (lowered-dag-digest dag) c-dig)
                               (eq? (not (= (bitwise-and (lowered-dag-flags dag) +dag-cuda-selective-logits+) 0)) sel-on?)
                               (eq? (not (= (bitwise-and (lowered-dag-flags dag) +dag-cuda-looped-depth+) 0)) lp-on?)))
                         ;; 2. Selective-logits compaction bijection.
                         (B (+ 4 (modulo sd 5)))
                         (hrows (let ((v (make-vector B #f)))
                                  (let lp ((b 0)) (when (< b B) (vector-set! v b (vector b (* b 10))) (lp (+ b 1))))
                                  v))
                         (wflags (let ((v (make-vector B #f)))
                                   (let lp ((b 0))
                                     (when (< b B)
                                       (vector-set! v b (= (modulo (+ b sd) 3) 0))
                                       (lp (+ b 1))))
                                   v)))
                    (let-values (((sidx crows) (oracle-selective-logits-compact hrows wflags)))
                      (let* ((sel-ok?
                              (and (= (vector-length sidx) (vector-length crows))
                                   (let chk ((k 0))
                                     (if (>= k (vector-length sidx)) #t
                                       (let ((ob (vector-ref sidx k)))
                                         (and (vector-ref wflags ob)
                                              (equal? (vector-ref crows k) (vector-ref hrows ob))
                                              (or (= k 0) (> ob (vector-ref sidx (- k 1))))
                                              (chk (+ k 1))))))))
                             ;; 3. Speculative co-exec oracle pathwise equivalence vs serial w=0 step-by-step.
                             (nrows (+ 1 W))
                             (rlogits (let ((v (make-vector nrows #f)))
                                        (let lp ((i 0))
                                          (when (< i nrows)
                                            (let ((row (make-f32vector V 0.0)))
                                              (let vl ((t 0))
                                                (when (< t V)
                                                  (f32vector-set! row t (* 0.3 (sin (* 0.19 (exact->inexact (+ (* i 31) t sd))))))
                                                  (vl (+ t 1))))
                                              (vector-set! v i row))
                                            (lp (+ i 1))))
                                        v))
                             (rmasks (make-vector nrows #f))
                             (drafts (let ((d (make-vector W 0)))
                                       (let lp ((j 0))
                                         (when (< j W)
                                           (vector-set! d j (modulo (+ sd (* j 3)) V))
                                           (lp (+ j 1))))
                                       d))
                             (res-w (oracle-spec-coexec-req
                                      rlogits rmasks drafts 10 8 0 (list 2 3)
                                      0.75 0.9 0.05 8 1.15 0.2 0.1 sd 5))
                             (acc-w (vector-ref res-w 0))
                             (kb-w  (vector-ref res-w 2))
                             (res-0 (oracle-spec-coexec-req
                                      (vector (vector-ref rlogits 0)) (vector #f) (vector)
                                      10 8 0 (list 2 3)
                                      0.75 0.9 0.05 8 1.15 0.2 0.1 sd 5)))
                        (and dag-ok? sel-ok?
                             (= (vector-ref acc-w 0) (vector-ref (vector-ref res-0 0) 0))
                             (= kb-w (quotient (+ 10 (vector-length acc-w) 7) 8)))))))
                spec-sc name: 'spec-coexec-selective-logits-dag-bits cases: 50 seed: 20260604)))
        (require-passed rep)))))
