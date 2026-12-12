;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme-First End-to-End Verification & Hardware Benchmark for:
;;;   1. Pure Scheme Executable Reference Oracles (`Models.looped-depth`) vs
;;;      Native C11 SIMD (`PTQ1_0` 1.75 bpw, FWHT Hadamard, `LoopCD-Hidden`)
;;;   2. Native C11 CPU SIMD & Apple M2 Pro Metal AMX 0-ULP Full-Stack Looped
;;;      Recurrent Latent Depth (`WorkspaceEntry`, `CrossPassMixer`, Pass-Gated
;;;      LoRA, Coda LoRA, `LoopCD-Hidden`, Pass-Indexed O(1) Prefix-Segment COW,
;;;      Real `v3.1/ckpt_200.safetensors` Schema Loader)
;;;   3. Actor-Fanout (`-:p4`) Concurrent Multi-Branch SRFI-226 Delimited-Continuation
;;;      Adaptive Depth Escalation (`T=1 -> T=3`) with Fail-Closed Pass-Watermark
;;;      Custody Validation & Zero COW Slab/Segment Leak
;;;   4. Live Apple M2 Pro 4096-wide Hybrid DeltaNet Quantization Comparison
;;;      (`PTQ1_0` 1.75b vs `MXFP4` 4.25b vs `Q4_0` 4.50b vs `F16` 16.0b) +
;;;      `Looped-Qwen3.8-27B` 32GB macOS Memory Budget Accounting.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :std/control
        :tao3k/kontinuum/models/looped-depth/oracles
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol)

(export main)

(def (iota-n (n : :fixnum))
  (let lp ((i (- n 1)) (acc '()))
    (if (< i 0) acc (lp (- i 1) (cons i acc)))))

(def (drop-n lst (k : :fixnum))
  (if (or (<= k 0) (null? lst)) lst (drop-n (cdr lst) (- k 1))))

(def (every-p pred lst)
  (or (null? lst) (and (pred (car lst)) (every-p pred (cdr lst)))))

(def (f32vec-from-vec (v : :vector))
  (let* ((n (vector-length v))
         (fv (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (< i n)
        (f32vector-set! fv i (exact->inexact (vector-ref v i)))
        (lp (+ i 1))))
    fv))

(def (verify-scheme-oracle-vs-c11!)
  (let* (;; 1. PTQ1_0 128-element -> 28-byte exact byte + float parity
         (x128 (list->vector (map (lambda (i) (* 0.017 (- (modulo (* i 43) 113) 56))) (iota-n 128))))
         (sch-b28 (ptq1-quantize-block-oracle x128))
         (sch-deq (ptq1-dequant-block-oracle sch-b28))
         (c-src (f32vec-from-vec x128))
         (c-b28 (make-u8vector 28 0))
         (c-deq (make-f32vector 128 0.0))
         (ok-q (c-kont-ptq1-quantize-dequant-f32 c-src c-b28 c-deq 128))
         (byte-mismatches
          (let lp ((i 0) (m 0))
            (if (= i 28) m
              (lp (+ i 1) (if (= (vector-ref sch-b28 i) (u8vector-ref c-b28 i)) m (+ m 1))))))
         (deq-max-err
          (let lp ((i 0) (e 0.0))
            (if (= i 128) e
              (lp (+ i 1) (max e (abs (- (vector-ref sch-deq i) (f32vector-ref c-deq i))))))))
         ;; 2. FWHT 128-element (block=64) exact parity
         (s128 (list->vector (map (lambda (i) (if (even? (+ i (quotient i 7))) 1.0 -1.0)) (iota-n 128))))
         (sch-rot (fwht-block-oracle x128 s128 64 #f))
         (c-signs (f32vec-from-vec s128))
         (c-rot (make-f32vector 128 0.0))
         (ok-fw (fwht-f32! c-src c-signs c-rot 1 128 64 0))
         (fwht-max-err
          (let lp ((i 0) (e 0.0))
            (if (= i 128) e
              (lp (+ i 1) (max e (abs (- (vector-ref sch-rot i) (f32vector-ref c-rot i))))))))
         ;; 3. LoopCD-Hidden (omega=0.15, rms_match=true) exact parity
         (r128 (list->vector (map (lambda (i) (* 0.013 (- (modulo (* i 29) 97) 48))) (iota-n 128))))
         (sch-cd (loop-cd-hidden-oracle x128 r128 0.15 #t))
         (c-ref (f32vec-from-vec r128))
         (c-cd (make-f32vector 128 0.0))
         (ok-cd (c-kont-looped-cd-hidden-eval-f32 c-src c-ref c-cd 1 128 0.15 1))
         (cd-max-err
          (let lp ((i 0) (e 0.0))
            (if (= i 128) e
              (lp (+ i 1) (max e (abs (- (vector-ref sch-cd i) (f32vector-ref c-cd i))))))))
         ;; 4. Exhaustive 256x5 PTQ1_0 Constant-LUT equivalence + real 27B Qwen3.5 GDN V-perm
         ;;    (n_k=16, n_v=48, d_v=128 -> 6144 elems) & partial RoPE (256/64)
         (lut-ok (ptq1-lut-equivalence-oracle))
         (v6144 (list->vector (map (lambda (i) (* 0.001 (+ i 1))) (iota-n 6144))))
         (v6144-back (qwen35-gdn-v-perm-oracle
                      (qwen35-gdn-v-perm-oracle v6144 16 48 128 #t)
                      16 48 128 #f))
         (perm-max-err
          (let lp ((i 0) (e 0.0))
            (if (= i 6144) e
              (lp (+ i 1) (max e (abs (- (vector-ref v6144 i) (vector-ref v6144-back i))))))))
         (hd256 (list->vector (map (lambda (i) (* 0.01 (+ i 1))) (iota-n 256))))
         (rot256 (qwen35-partial-rope-oracle hd256 256 64 13 10000000.0))
         (rope-tail-err
          (let lp ((i 64) (e 0.0))
            (if (= i 256) e
              (lp (+ i 1) (max e (abs (- (vector-ref hd256 i) (vector-ref rot256 i)))))))))
    (displayln "[ORACLE] Scheme==C11 PTQ1_0: ok=" (= ok-q 1)
               " byte_mismatches=" byte-mismatches "/28 deq_max_err=" deq-max-err)
    (displayln "[ORACLE] Scheme==C11 FWHT64: ok=" (= ok-fw 1) " max_err=" fwht-max-err)
    (displayln "[ORACLE] Scheme==C11 LoopCD: ok=" (= ok-cd 1) " max_err=" cd-max-err)
    (displayln "[ORACLE] Scheme Qwen3.5: ptq1_lut_256x5=" lut-ok
               " gdn_v_perm_6144_err=" perm-max-err
               " partial_rope_256_64_tail_err=" rope-tail-err
               " qwen35_27B_T3_8blk_MB=" (qwen35-hybrid-cow-budget-mb 'ptq1_0 3 8 64))
    (unless (and (= ok-q 1) (= byte-mismatches 0) (< deq-max-err 1e-6)
                 (= ok-fw 1) (< fwht-max-err 1e-5)
                 (= ok-cd 1) (< cd-max-err 1e-5)
                 lut-ok (< perm-max-err 1e-7) (< rope-tail-err 1e-7)
                 (< (qwen35-hybrid-cow-budget-mb 'ptq1_0 3 8 64) 9000))
      (error "Scheme Oracle vs C11 parity failed"))))

(def (verify-fanout-continuation-adaptive-depth-escalation!)
  ;; 4 concurrent Actor-Fanout worker threads running SRFI-226 delimited continuations
  ;; with dynamic per-clause depth escalation (T=1 -> T=3 + LoopCD-Hidden) and
  ;; atomic Pass-Indexed O(1) persistent prefix-segment COW rollback!
  (let* ((m-f32 (c-kont-model-create-hybrid-ssm 6 128 4 2 1 4 32 32 4 "SSASSS" 0 0 0 0 64 4 20260417))
         (gguf-path (string-append "/tmp/kont-fanout-looped-" (number->string (##os-getpid)) ".gguf"))
         (_ (unless (= (c-kont-model-save-gguf m-f32 gguf-path 11) 1)
              (error "failed to save PTQ1_0 GGUF")))
         (m (c-kont-model-load gguf-path "auto" "auto" 4)))
    (c-kont-model-destroy m-f32)
    (when (file-exists? gguf-path) (delete-file gguf-path))
    (unless (= (c-kont-model-attach-synthetic-looped-adapter m 1 4 3 1 16 16 8 16.0 2 0.15 0 9001) 1)
      (error "failed to attach looped adapter"))
    (let* ((slots (c-kont-model-logical-cache-slots m))
           (bpb (c-kont-model-kv-block-bytes m))
           (arena (emmu-arena-create 128 bpb))
           (eng (c-kont-engine-create "metal" m arena 8 32))
           (eng-mx (make-mutex 'looped-engine-mx))
           (prompt '(3 17 42 7 19 55 11 29))
           (run-seq-tokens
            (lambda (seq toks start-pos target-passes)
              (mutex-lock! eng-mx)
              (let ((res
                     (with-exception-catcher
                      (lambda (e) (mutex-unlock! eng-mx) (raise e))
                      (lambda ()
                        (unless (= (c-kont-model-set-loop-passes m target-passes) 1)
                          (error "set-loop-passes failed" target-passes))
                        (let ((bc (c-kont-batch-ctx-create m 4 32)))
                          (let lp ((xs toks) (pos start-pos) (last-tok -1))
                            (if (null? xs)
                              (begin (c-kont-batch-ctx-destroy bc) last-tok)
                              (let ((want (if (null? (cdr xs)) 1 0)))
                                (c-kont-batch-reset bc)
                                (c-kont-batch-push-unmasked bc seq pos (car xs))
                                (unless (= (c-kont-engine-batch-exec eng bc 1 want) 1)
                                  (error "engine exec failed"))
                                (lp (cdr xs) (+ pos 1)
                                    (if (= want 1) (c-kont-batch-result-token bc 0) last-tok))))))))))
                (mutex-unlock! eng-mx)
                res)))
           ;; Spawn 4 Actor-Fanout threads simultaneously exercising SRFI-226
           ;; fast-clause T=1 -> escalated T=3 + warm O(1) COW rollback from pos=4!
           (threads
            (map
             (lambda (wid)
               (thread-start!
                (make-thread
                 (lambda ()
                   (let* ((tag (make-continuation-prompt-tag 'loop-depth-escalate))
                          (root (emmu-seq-create arena 16))
                          (t1-tok (run-seq-tokens root prompt 0 1))
                          (escalated-pair
                           (call-with-continuation-prompt
                            (lambda ()
                              (abort-current-continuation tag 'escalate-to-T3))
                            tag
                            (lambda (reason)
                              (unless (eq? reason 'escalate-to-T3)
                                (error "unexpected abort reason" reason))
                              ;; 1. Escalating T=1 -> T=3 requires re-hydrating extra pass slots
                              (let* ((s3 (emmu-seq-create arena 16))
                                     (tok3-full (run-seq-tokens s3 prompt 0 3))
                                     ;; 2. Warm O(1) COW prefix-segment rollback on T=3 at block 1 (pos=4):
                                     ;;    resumes pos=4..7 with ZERO recompute of pos=0..3!
                                     (rb3 (emmu-seq-fork-prefix s3 1))
                                     (tok3-warm (run-seq-tokens rb3 (drop-n prompt 4) 4 3)))
                                (emmu-seq-release-all! rb3)
                                (emmu-seq-release-all! s3)
                                (cons tok3-full tok3-warm))))))
                     (emmu-seq-release-all! root)
                     (list wid t1-tok (car escalated-pair) (cdr escalated-pair)))))))
             (iota-n 4)))
           (results (map thread-join! threads))
           (live-blks (emmu-arena-live-blocks arena))
           (live-segs (emmu-arena-prefix-seg-live arena)))
      ;; Validate pass-watermark fail-closed guard on Portable Checkpoint Descriptor
      (let* ((desc-ok (make-portable-checkpoint-descriptor
                       branch-id: "looped-b0"
                       materialized-kv-pos: 8
                       pending-input-tok: 12
                       all-materialized-tokens: prompt
                       prompt-len: 8
                       prefix-gen-count: 0
                       prefix-text: "looped"
                       dfa-regex: ".*"
                       dfa-state: 0
                       producer-digest: "sha256:ptq1-27b"
                       kv-scope-key: "scope-looped"
                       loop-passes: 3
                       loop-cd-omega: 0.15
                       pass-watermark: 3))
             (desc-bad (make-portable-checkpoint-descriptor
                        branch-id: "looped-bad"
                        materialized-kv-pos: 8
                        pending-input-tok: 12
                        all-materialized-tokens: prompt
                        prompt-len: 8
                        prefix-gen-count: 0
                        prefix-text: "looped"
                        dfa-regex: ".*"
                        dfa-state: 0
                        producer-digest: "sha256:ptq1-27b"
                        kv-scope-key: "scope-looped"
                        loop-passes: 1
                        loop-cd-omega: 0.0
                        pass-watermark: 3)))
        (let-values (((ok1 r1) (portable-checkpoint-validate desc-ok target-max-passes: 4))
                     ((ok2 r2) (portable-checkpoint-validate desc-bad target-max-passes: 4))
                     ((ok3 r3) (portable-checkpoint-validate desc-ok target-max-passes: 2)))
          (displayln "[FANOUT-SRFI226] logical_slots=" slots " threads=4 results=" results
                     " live_blks=" live-blks " live_segs=" live-segs)
          (displayln "[CUSTODY] valid_T3=(" ok1 "," r1 ") watermark_downgrade=(" ok2 "," r2
                     ") exceeds_max=(" ok3 "," r3 ")")
          (unless (and (= slots 12)
                       (= live-blks 0)
                       (= live-segs 0)
                       ok1 (eq? r1 'ok)
                       (not ok2) (eq? r2 'loop-pass-watermark-violation)
                       (not ok3) (eq? r3 'loop-pass-watermark-violation)
                       ;; All 4 concurrent fan-out threads produce identical deterministic tokens
                       ;; and warm O(1) COW T=3 resume matches full T=3!
                       (every-p (lambda (r)
                                  (and (equal? (cdr r) (cdar results))
                                       (= (caddr r) (cadddr r))))
                                results))
            (error "fan-out SRFI-226 adaptive depth escalation verification failed"))))
      (c-kont-engine-destroy eng)
      (emmu-arena-destroy! arena)
      (c-kont-model-destroy m))))

(def (main . args)
  (displayln "=== Kontinuum Scheme-First Looped-Qwen3.8-27B + PTQ1_0 Verification ===")
  ;; 1. Pure Scheme Reference Oracle vs C11 SIMD
  (verify-scheme-oracle-vs-c11!)
  ;; 2. Full C11 CPU SIMD & Apple Metal AMX 0-ULP Oracles
  (let ((r-cpu (c-kont-verify-looped-ptq1-0ulp "cpu"))
        (r-mtl (c-kont-verify-looped-ptq1-0ulp "metal")))
    (displayln "[0-ULP] CPU=" r-cpu " METAL=" r-mtl)
    (unless (and (= r-cpu 1) (= r-mtl 1))
      (error "Looped PTQ1_0 0-ULP oracle failed" r-cpu r-mtl)))
  ;; 3. Actor-Fanout SRFI-226 Adaptive Depth Escalation + Pass-Watermark Fail-Closed Custody
  (verify-fanout-continuation-adaptive-depth-escalation!)
  ;; 4. Live Apple M2 Pro 4096-wide Hybrid DeltaNet Benchmark + 27B Memory Budget
  (let* ((dts '((11 "PTQ1_0(1.75b)" ptq1_0)
                (10 "MXFP4(4.25b)"  mxfp4)
                (2  "Q4_0(4.50b)"   q4_0)
                (1  "F16(16.0b)"    f16))))
    (for-each
     (lambda (e)
       (let* ((id (car e))
              (lbl (cadr e))
              (sym (caddr e))
              (gbs (c-kont-bench-ptq1-gemm-gbs "metal" id 4096 16 10))
              (mb27 (looped-27b-memory-budget-mb sym 3 256)))
         (displayln "[BENCH-4096-B16] " lbl " metal_eff_bw=" gbs " GB/s  Looped-Qwen3.8-27B(T=3,256blk)="
                    mb27 " MB (" (if (< mb27 28000) "FITS_32GB_MACOS" "EXCEEDS_32GB") ")")))
     dts))
  (displayln "LOOPED_QWEN38_PTQ1_SCHEME_FIRST_VERIFY_ALL_OK"))
