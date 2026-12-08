;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Whole-System Multi-Platform & 3-Suite Golden PLAS-CJK Regression Tests
;;; (`t/yanxu/Runtime/decode/plas-cjk-test.ss`, ADR-0154, REQ-MPLAT-1..7).

(import :std/test
        (only-in :std/encoding/utf8 utf8-encode)
        (only-in :clan/poo/object .o .@ .+ .call)
        :tao3k/kontinuum/std/algorithms/spec-roofline
        :tao3k/kontinuum/std/algorithms/plas-tree-reshaper
        :tao3k/kontinuum/runtime/decode/types
        :tao3k/kontinuum/runtime/decode/platform-profile
        :tao3k/kontinuum/runtime/decode/continuation-batch
        :tao3k/kontinuum/runtime/decode/utf8-bpe-normalizer
        :tao3k/kontinuum/runtime/decode/engram-prior)

(export plas-cjk-test)

(def (expect-raises thunk)
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

;; Helper: deterministic non-Metal mock WaveActuator with optional async DMA ticks.
(def (make-mock-actuator profile (dma-polls-before-done 0) (policy-bits-override 0))
  (let* ((bid       (.@ profile backend-id))
         (dma-cnt   (box 0))
         (dma-done? (box (= (.@ profile dma-h2d-us) 0)))
         (op-sub    (box 0))
         (pos-box   (box 0))
         (act       (make-custom-wave-actuator
                      profile
                      (.o
                        policy-bits: policy-bits-override
                        .op-count: (lambda () 4)
                        .op-kind:  (lambda (i) (if (= i 3) 7 1))
                        .pos:      (lambda () (unbox pos-box))
                        .set-pos!: (lambda (np) (set-box! pos-box np) 0)
                        .max-seq:  (lambda () 4096)
                        .has-recurrent?: (lambda () #f)
                        .begin-wave!:
                        (lambda (_toks _n _sr _plan _ep)
                          (if (unbox dma-done?) 0 -20)) ; fail if DMA fence not finished!
                        .stage-h2d!:
                        (lambda (_toks _n _plan ep)
                          (set-box! dma-cnt 0)
                          (set-box! dma-done? (= dma-polls-before-done 0))
                          (make-wave-ticket bid 7 ep))
                        .poll-dma:
                        (lambda (tk ep)
                          (let ((v (ticket-matches-actuator? tk bid ep)))
                            (if (not (= v +ticket-completed+))
                              v
                              (let ((c (unbox dma-cnt)))
                                (if (>= c dma-polls-before-done)
                                  (begin (set-box! dma-done? #t) +ticket-completed+)
                                  (begin (set-box! dma-cnt (+ c 1)) +ticket-pending+))))))
                        .wait-dma!:
                        (lambda (tk ep)
                          (let ((v (ticket-matches-actuator? tk bid ep)))
                            (if (= v +ticket-completed+)
                              (begin (set-box! dma-done? #t) 0)
                              v)))
                        .submit-op-range!:
                        (lambda (_lo _hi _bn _bp _lm _akb ep)
                          (set-box! op-sub (+ (unbox op-sub) 1))
                          (make-wave-ticket bid (unbox op-sub) ep))
                        .poll-ticket:
                        (lambda (tk ep) (ticket-matches-actuator? tk bid ep))
                        .wait-ticket!:
                        (lambda (tk ep)
                          (let ((v (ticket-matches-actuator? tk bid ep)))
                            (if (= v +ticket-completed+) 0 v)))
                        .release-tickets!: (lambda () (void))
                        .end-wave!:
                        (lambda (bn _lm adv out-preds _meta4)
                          (when (and out-preds (> bn 0))
                            (do ((i 0 (+ i 1))) ((= i bn))
                              (s32vector-set! out-preds i (+ 100 i))))
                          (when (not (= adv 0))
                            (set-box! pos-box (+ (unbox pos-box) bn)))
                          0)
                        .step!: (lambda (_tok _temp _seed _meta4) 0)))))
    (values act dma-cnt dma-done? op-sub)))

(def plas-cjk-test
  (test-suite "ADR-0154 Whole-System Multi-Platform & PLAS-CJK Control Plane"

    (test-case "1. All 6 capability-named JSON platform profiles load cleanly"
      (check (length (registered-accelerator-profiles)) => 6)
      (check (.@ (resolve-accelerator-profile "unified-amx") backend-id) => "metal")
      (check (.@ (resolve-accelerator-profile "unified-amx") memory-topology) => "unified")
      (check (.@ (resolve-accelerator-profile "unified-amx") dma-h2d-us) => 0)
      (check (.@ (resolve-accelerator-profile "discrete-tensor") backend-id) => "cuda")
      (check (.@ (resolve-accelerator-profile "discrete-tensor") memory-topology) => "discrete")
      (check (.@ (resolve-accelerator-profile "discrete-tensor") dma-h2d-us) => 120)
      (check (.@ (resolve-accelerator-profile "discrete-matrix") backend-id) => "rocm")
      (check (.@ (resolve-accelerator-profile "discrete-matrix") fast-cache-mib) => 256)
      (check (.@ (resolve-accelerator-profile "discrete-cube") backend-id) => "ascend")
      (check (.@ (resolve-accelerator-profile "discrete-cube") zero-ulp-qualified?) => #f)
      (check (.@ (resolve-accelerator-profile "vulkan-compute") backend-id) => "vulkan")
      (check (.@ (resolve-accelerator-profile "cpu-simd") backend-id) => "cpu")
      (check (expect-raises (lambda () (resolve-accelerator-profile "no-such-profile"))) => #t))

    (test-case "2. Dual-topology memory admission (UMA vs discrete HBM isolation)"
      ;; Unified Metal: Gemma-4 14 GiB + 32 MiB Engram fits
      (let ((r1 (check-platform-memory-budget UnifiedAmxProfile. 14336 2048 512 512 32)))
        (check (memory-admission-report-admitted? r1) => #t)
        (check (memory-admission-report-reason r1) => 'admitted))
      ;; Unified Metal: 31 GiB Qwen4 + runtime exceeds 32 GiB shared RAM
      (let ((r2 (check-platform-memory-budget UnifiedAmxProfile. 31744 2048 512 512 32)))
        (check (memory-admission-report-admitted? r2) => #f)
        (check (memory-admission-report-reason r2) => 'unified-memory-exceeded))
      ;; Unified Metal: sync-mmap strictly forbidden (prevents page-fault thrashing)
      (let ((r3 (check-platform-memory-budget UnifiedAmxProfile. 14336 2048 512 512 32 "sync-mmap")))
        (check (memory-admission-report-admitted? r3) => #f)
        (check (memory-admission-report-reason r3) => 'forbidden-sync-mmap))
      ;; Discrete CUDA: 80 GiB HBM is 100% full, yet host-pinned 128 MiB Engram STILL fits!
      (let ((r4 (check-platform-memory-budget DiscreteTensorProfile. 76800 4096 1024 2048 128)))
        (check (memory-admission-report-admitted? r4) => #t)
        (check (memory-admission-report-dev-headroom-mb r4) => 0))
      ;; Discrete CUDA: 90 GiB model rejected fail-closed despite 256 GiB host RAM!
      (let ((r5 (check-platform-memory-budget DiscreteTensorProfile. 92160 1024 512 2048 32)))
        (check (memory-admission-report-admitted? r5) => #f)
        (check (memory-admission-report-reason r5) => 'device-hbm-exceeded))
      ;; Engram > profile cap rejected
      (let ((r6 (check-platform-memory-budget UnifiedAmxProfile. 10000 1000 500 500 64)))
        (check (memory-admission-report-admitted? r6) => #f)
        (check (memory-admission-report-reason r6) => 'resident-ngram-cap-exceeded)))

    (test-case "3. Vendor-neutral fast-cache GDN delta-log guard across all 6 backends"
      (check (fast-cache-report-fits? (check-fast-cache-working-set UnifiedAmxProfile. 15 9 1)) => #t)
      (check (fast-cache-report-fits? (check-fast-cache-working-set UnifiedAmxProfile. 15 10 1)) => #f)
      (check (fast-cache-report-fits? (check-fast-cache-working-set DiscreteTensorProfile. 15 32 1)) => #t)
      (check (fast-cache-report-fits? (check-fast-cache-working-set DiscreteCubeProfile. 15 48 1)) => #t)
      (check (fast-cache-report-fits? (check-fast-cache-working-set DiscreteCubeProfile. 15 55 1)) => #f)
      (check (fast-cache-report-fits? (check-fast-cache-working-set DiscreteMatrixProfile. 15 128 1)) => #t)
      (check (fast-cache-report-fits? (check-fast-cache-working-set CpuSimdProfile. 15 16 1)) => #t))

    (test-case "4. Ticket backend isolation, 6-tuple kernel lookup & fail-closed Ascend 0-ULP"
      (let ((cuda-tk (make-wave-ticket "cuda" 0 3)))
        (check (ticket-matches-actuator? cuda-tk "cuda" 3) => +ticket-completed+)
        (check (ticket-matches-actuator? cuda-tk "ascend" 3) => +ticket-wrong-backend+)
        (check (ticket-matches-actuator? cuda-tk "cuda" 4) => +ticket-stale-epoch+))
      (let ((req-asc (make-kernel-six-tuple "ascend" 'gemm 'q4_0 'f16 'f16 #t))
            (cnd-asc (make-kernel-six-tuple "ascend" 'gemm 'q4_0 'f16 'f16 #t))
            (cnd-cud (make-kernel-six-tuple "cuda"   'gemm 'q4_0 'f16 'f16 #t))
            (asc-ok  (.+ DiscreteCubeProfile. (.o zero-ulp-qualified?: #t))))
        ;; Unqualified Ascend fails closed under require-0ulp? = #t
        (check (kernel-six-tuple-admitted? req-asc cnd-asc #t DiscreteCubeProfile.) => #f)
        (check (mesh-node-eligible? DiscreteCubeProfile. 0 #t) => #f)
        (check (mesh-node-eligible? DiscreteCubeProfile. 0 #f) => #t)
        ;; Certified kernel + qualified backend passes; mismatched backend fails
        (check (kernel-six-tuple-admitted? req-asc cnd-asc #t asc-ok) => #t)
        (check (kernel-six-tuple-admitted? req-asc cnd-asc #f asc-ok) => #f)
        (check (kernel-six-tuple-admitted? req-asc cnd-cud #t asc-ok) => #f)
        ;; Non-zero C actuator policy bits always rejected
        (check (mesh-node-eligible? DiscreteTensorProfile. 1 #f) => #f)))

    (test-case "5. Generic make-continuation-forward-fn on CUDA/Ascend/CPU mock WaveActuators"
      ;; Discrete CUDA: verifies async H2D DMA polls to completion before begin-wave!
      (let-values (((cuda-act dma-cnt dma-done? op-sub)
                    (make-mock-actuator DiscreteTensorProfile. 3 0)))
        (let-values (((fwd st _sched) (make-continuation-forward-fn cuda-act #f #f #t)))
          (let ((toks (make-s32vector 4 1))
                (out  (make-s32vector 4 0))
                (meta (make-u32vector 4 0)))
            (check (fwd toks 4 1 0 #f out meta) => 0)
            (check (unbox dma-done?) => #t)
            (check (unbox dma-cnt) => 3)
            (check (unbox op-sub) => 1)
            (check (s32vector-ref out 2) => 102)
            (check (wave-scheduler-epoch st) => 2))))
      ;; Discrete Ascend: fail-closed (-12) when require-0ulp?=#t on unqualified profile
      (let-values (((asc-act _dc _dd _os) (make-mock-actuator DiscreteCubeProfile. 1 0)))
        (let-values (((fwd-strict _s1 _sc1) (make-continuation-forward-fn asc-act #f #f #t))
                     ((fwd-fast   _s2 _sc2) (make-continuation-forward-fn asc-act #f #f #f)))
          (let ((toks (make-s32vector 2 5))
                (out  (make-s32vector 2 0))
                (meta (make-u32vector 4 0)))
            (check (fwd-strict toks 2 1 0 #f out meta) => -12)
            (check (fwd-fast   toks 2 1 0 #f out meta) => 0))))
      ;; Non-zero C actuator policy_bits throws immediately
      (let-values (((bad-act _dc _dd _os) (make-mock-actuator CpuSimdProfile. 0 1)))
        (check (expect-raises (lambda () (make-continuation-forward-fn bad-act))) => #t)))

    (test-case "6. Multi-platform profile roofline (overlap vs serial + DMA)"
      (let ((e-uma-ov  (estimate-platform-roofline UnifiedAmxProfile. +hw-spec-gemma4-26b+ 8 0.8 2.0 0 #t))
            (e-uma-ser (estimate-platform-roofline UnifiedAmxProfile. +hw-spec-gemma4-26b+ 8 0.8 2.0 0 #f))
            (e-cuda-ov (estimate-platform-roofline DiscreteTensorProfile. +hw-spec-qwen4-35b+ 8 0.8 1.5 0 #t))
            (e-asc-ov  (estimate-platform-roofline DiscreteCubeProfile. +hw-spec-qwen4-35b+ 8 0.8 1.5 0 #t)))
        (check (> (roofline-estimate-effective-tps e-uma-ov)
                  (roofline-estimate-effective-tps e-uma-ser)) => #t)
        (check (> (roofline-estimate-effective-tps e-cuda-ov)
                  (roofline-estimate-effective-tps e-asc-ov)) => #t)
        (let-values (((bg best) (select-platform-optimal-gamma DiscreteTensorProfile. +hw-spec-qwen4-35b+ 0.78 0.4 16)))
          (check (>= bg 1) => #t)
          (check (> (roofline-estimate-effective-tps best) 0.0) => #t))))

    (test-case "7. Golden Suite 1: Cold CJK Q&A dual-hypothesis BPE + zero-alloc Engram"
      (let* ((v (vector (utf8-encode "并")     ; 0
                        (utf8-encode "发")     ; 1
                        (utf8-encode "调")     ; 2
                        (utf8-encode "度")     ; 3
                        (utf8-encode "并发")   ; 4 (6-byte CJK compound)
                        (utf8-encode "调度")   ; 5 (6-byte CJK compound)
                        (utf8-encode "计算"))) ; 6
             (norm (make-utf8-bpe-normalizer v))
             (plan (.call norm .fork-dual-hypothesis
                     (list (utf8-encode "并") (utf8-encode "发")
                           (utf8-encode "调") (utf8-encode "度")))))
        (check (dual-hypothesis-plan-byte-roundtrip-ok? plan) => #t)
        (check (dual-hypothesis-plan-canonical-toks plan) => '(4 5))
        (check (dual-hypothesis-plan-freed-slots plan) => 2)
        (check (dual-hypothesis-plan-split-branches plan) => '((0 1 2 3))))
      ;; Zero-eviction Engram admitted on both UMA and full-HBM discrete CUDA
      (let-values (((eng rep) (make-engram-prior DiscreteTensorProfile. 4096 76800 4096 1024 2048)))
        (check (memory-admission-report-admitted? rep) => #t)
        (.call eng .seed-sequence! (s32vector 10 20 30 40) 800)
        (.call eng .seed-sequence! (s32vector 10 20 30 41) 760)
        (let* ((ot (make-u32vector 4 0))
               (os (make-u16vector 4 0))
               (k  (.call eng .query-into! (s32vector 10 20 30) 3 ot os 4)))
          (check k => 2)
          (check (u32vector-ref ot 0) => 40)
          (check (u32vector-ref ot 1) => 41)))
      ;; Fail-closed Engram refusal under sync-mmap
      (let-values (((eng-bad rep-bad)
                    (make-engram-prior UnifiedAmxProfile. 4096 14336 2048 512 512 4 3 "sync-mmap")))
        (check eng-bad => #f)
        (check (memory-admission-report-reason rep-bad) => 'forbidden-sync-mmap)))

    (test-case "8. Golden Suite 2: Mixed CJK+ASCII+code & 0-ULP canonical slot invariance"
      (let* ((n0 (make-draft-candidate 1 0 -1 0 1000 (utf8-encode "def") #f 'root))
             (n1 (make-draft-candidate 2 1  0 1  850 (utf8-encode "并发") #f 'mtp))
             (n2 (make-draft-candidate 3 2  0 1  850 (utf8-encode "abc") #f 'engram))
             (n3 (make-draft-candidate 4 3  1 2  700 (utf8-encode "()") #f 'mtp))
             (n4 (make-draft-candidate 5 4  2 2  700 (utf8-encode "_x") #f 'suffix)))
        (let-values (((sA pA) (canonical-sort-tree-nodes (list n0 n1 n2 n3 n4)))
                     ((sB pB) (canonical-sort-tree-nodes (list n4 n2 n3 n0 n1)))
                     ((sC pC) (canonical-sort-tree-nodes (list n1 n4 n0 n2 n3))))
          (check (map draft-candidate-token-id sA) => '(1 3 2 5 4)) ; "abc" < "并发"
          (check (map draft-candidate-token-id sB) => '(1 3 2 5 4))
          (check (map draft-candidate-token-id sC) => '(1 3 2 5 4))
          (check (s32vector->list pA) => '(-1 0 0 1 2))
          (check (s32vector->list pB) => '(-1 0 0 1 2))
          (check (s32vector->list pC) => '(-1 0 0 1 2)))))

    (test-case "9. Golden Suite 3: 4-byte UTF-8 emoji/Ext-B mid-cont split & illegal bigram guard"
      (let* ((v (vector (u8vector #xF0)          ; 0: 4-byte lead (debt=3)
                        (u8vector #x9F)          ; 1: cont byte (all-cont, need=1)
                        (u8vector #x98)          ; 2: cont byte (all-cont, need=1)
                        (u8vector #x80)          ; 3: cont byte (all-cont, need=1)
                        (u8vector #xE4)          ; 4: 3-byte CJK lead (debt=2)
                        (u8vector #xB8 #xE5)     ; 5: need=1 + starter (debt=2) — illegal after #xE4!
                        (u8vector #xC0 #xAF)     ; 6: overlong ASCII '/' (INVALID)
                        (u8vector #xED #xA0 #x80); 7: UTF-16 surrogate (INVALID)
                        (utf8-encode "中")))   ; 8: valid 3-byte CJK (need=0, debt=0)
             (tbl (build-utf8-phase-table v)))
        (check (u8vector-length tbl) => 9)
        ;; 4-byte emoji split across 4 single-byte tokens closes 0 -> 3 -> 2 -> 1 -> 0!
        (check (utf8-phase-run-tokens tbl 0 '(0 1 2 3)) => 0)
        ;; Orphaned continuation byte at aligned boundary rejected
        (check (utf8-phase-valid-token? tbl 0 1) => #f)
        ;; Improbable Bigram: #xE4 (debt=2) followed by [#xB8, #xE5] (need=1, not all-cont) rejected!
        (check (utf8-phase-run-tokens tbl 0 '(4 5)) => #f)
        ;; Overlong & UTF-16 surrogate tokens strictly rejected
        (check (utf8-phase-invalid? (u8vector-ref tbl 6)) => #t)
        (check (utf8-phase-invalid? (u8vector-ref tbl 7)) => #t)
        (check (utf8-phase-valid-token? tbl 0 6) => #f)
        (check (utf8-phase-valid-token? tbl 0 7) => #f)
        ;; Premature starter '中' while debt=3 rejected
        (check (utf8-phase-valid-token? tbl 3 8) => #f)))

    (test-case "10. Hard UTF-8 draft masking preserves exact 0-KL under Leviathan-Chen temp=1.0"
      (let* ((v   (vector (utf8-encode "量")   ; 0: valid at debt=0
                          (utf8-encode "子")   ; 1: valid at debt=0
                          (u8vector #x98)        ; 2: invalid orphaned cont at debt=0
                          (u8vector #xC0 #xAF))) ; 3: invalid overlong
             (tbl (build-utf8-phase-table v))
             ;; Target p NEVER touched (even if non-zero tiny mass on token 2)
             (p   (vector 500 420 50 30))
             (q   (vector 300 200 400 100)))
        (let-values (((q-mask n-masked) (mask-draft-probs-utf8 q tbl 0)))
          (check n-masked => 2)
          (check (vector-ref q-mask 2) => 0)
          (check (vector-ref q-mask 3) => 0)
          ;; Target p unchanged; Leviathan-Chen acc + res == sum(p) == 1000 exactly!
          (let-values (((_acc _tok sum-acc sum-res)
                        (leviathan-chen-verify-step p q-mask 0 0.1 0.5)))
            (check (+ sum-acc sum-res) => 1000)
            (check (vector-ref p 2) => 50)
            (check (vector-ref p 3) => 30)))))

    (test-case "11. Continuous tenant-regime DSpark reshaper + PLAS expert sketch + 512-expert extensibility"
      (let* ((hot  (make-plas-sketch 8))
             (free (make-plas-sketch 8))
             (cold (make-plas-sketch 8)))
        (do ((e 0 (+ e 1))) ((= e 8))
          (plas-sketch-set! hot e)
          (plas-sketch-set! free e)
          (plas-sketch-set! cold (+ 64 e)))
        (check (plas-sketch-popcnt hot) => 8)
        (check (plas-sketch-marginal-popcnt free hot) => 0)
        (check (plas-sketch-marginal-popcnt cold hot) => 8)
        (let* ((r0 (make-draft-candidate 10 0 -1 0 1000 (utf8-encode "a") hot  'root))
               (c1 (make-draft-candidate 11 1  0 1  600 (utf8-encode "b") cold 'mtp))
               (c2 (make-draft-candidate 12 2  0 1  600 (utf8-encode "c") free 'engram)) ; equal survival, 0 marginal!
               (c3 (make-draft-candidate 13 3  2 2  180 (utf8-encode "d") free 'dspark)) ; low survival tail
               (cands (list r0 c1 c2 c3)))
          ;; Single-user spare-reshape (1 * 4 <= 16 on Metal): keeps ALL 4 slots (DeepInfer inversion!)
          (let ((b-edge (reshape-speculative-wave UnifiedAmxProfile. cands 4 1 7 hot 2)))
            (check (predraft-bundle-regime b-edge) => 'spare-reshape)
            (check (length (predraft-bundle-nodes b-edge)) => 4)
            (check (predraft-bundle-freed-slots b-edge) => 2)
            (check (predraft-bundle-fresh? b-edge 7 "metal") => #t)
            (check (predraft-bundle-fresh? b-edge 8 "metal") => #f)  ; stale epoch blocked!
            (check (predraft-bundle-fresh? b-edge 7 "cuda") => #f)) ; wrong backend blocked!
          ;; With budget W=2, Free-Rider c2 (marg=0) beats equal-survival cold c1 (marg=8)!
          (let ((b-tight (reshape-speculative-wave UnifiedAmxProfile. cands 2 1 7 hot 0)))
            (check (map draft-candidate-token-id (predraft-bundle-nodes b-tight)) => '(10 12))
            (check (predraft-bundle-union-popcnt b-tight) => 8))
          ;; Saturated cloud (32 * 4 = 128 > ridge=64 on CUDA): trims low-survival tail c3 (180 < 470)!
          (let ((b-cloud (reshape-speculative-wave DiscreteTensorProfile. cands 4 32 9 hot 0)))
            (check (predraft-bundle-regime b-cloud) => 'saturated-truncate)
            (check (length (predraft-bundle-nodes b-cloud)) => 3)
            (check (predraft-bundle-truncated-count b-cloud) => 1)))
        ;; 512-expert sketch (16 x u32 words) works without hardcoded 256 limit!
        (let ((sk512 (make-plas-sketch 16)))
          (plas-sketch-set! sk512 417)
          (check (plas-sketch-popcnt sk512) => 1))))

    (test-case "12. Real Qwen4/OpenJEV 248K tokenizer.json dynamic UTF-8 phase & BPE check"
      (let ((tok-path ".cache/models/openjev-4b/tokenizer/tokenizer.json"))
        (when (file-exists? tok-path)
          (let* ((vb    (load-hf-tokenizer-vocab-bytes tok-path 248320))
                 (tbl   (build-utf8-phase-table vb))
                 (stats (analyze-vocab-phase-stats vb tbl)))
            (check (u8vector-length tbl) => 248320)
            (check (> (vocab-phase-stats-incomplete-count stats) 500) => #t)
            (check (> (vocab-phase-stats-cjk-2plus-count stats)
                      (* 5 (vocab-phase-stats-cjk-1char-count stats))) => #t)
            ;; Verify real cold CJK Q&A phrase coalesces with exact byte roundtrip!
            (let* ((idx    (build-bpe-coalesce-index vb 32))
                   (phrase "请用两句话简要介绍量子计算的基本原理")
                   (chars  (map (lambda (ch) (utf8-encode (string ch)))
                                (string->list phrase)))
                   (plan   (bpe-dual-hypothesis-fork idx chars)))
              (check (dual-hypothesis-plan-byte-roundtrip-ok? plan) => #t)
              (check (< (length (dual-hypothesis-plan-canonical-toks plan))
                        (length chars)) => #t)
              (check (> (dual-hypothesis-plan-freed-slots plan) 0) => #t))))))))
