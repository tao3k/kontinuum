;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Real-Model Verification Test for Beyond-Transformer
;;; Long-Thinking Causal Clause Sessions & Real-GGUF Submodel Hydration
;;; (`t/yanxu/Runtime/edvm/edvm-long-thinking-real-model-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/thinking-session
        :tao3k/kontinuum/runtime/edvm/gguf-real-submodel)

(export edvm-long-thinking-real-model-pbt-test)

(def %gemma4-gguf-path
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def %qwen4-gguf-path
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B-Uncensored-GGUF/Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf")
(def %qwen4-sediment-path
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B-Uncensored-GGUF/nd13-topic-sediment.sexp")

(def (%make-test-pol (canon? #t))
  (let ((p (make-edvm-manifold-policy-from-proto)))
    (edvm-manifold-policy-canonical-pre-rope?-set! p canon?)
    (edvm-manifold-policy-require-proof-gate?-set! p #f)
    p))

(def edvm-long-thinking-real-model-pbt-test
  (test-suite "Beyond-Transformer Long-Thinking Causal Clause Session & Real-Model PBT"

    (test-case "Non-chronological dead-branch DRed excision preserves independent surviving branch to 0-ULP"
      (let* ((nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 0 4 2 16 0 vsz 8 20262101))
             (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (pol (%make-test-pol #t))
             (seq-edvm (emmu-seq-create akv 16))
             (seq-ref  (emmu-seq-create akv 16))
             (mf-edvm  (create-edvm-seq-manifold 64 nl policy: pol))
             (mf-ref   (create-edvm-seq-manifold 64 nl policy: pol))
             (sc-edvm  (make-empty-forward-row-scratch))
             (sc-ref   (make-empty-forward-row-scratch))
             (sess     (create-edvm-thinking-session mf-edvm)))
        (try
          (attach-edvm-manifold! seq-edvm mf-edvm)
          (attach-edvm-manifold! seq-ref  mf-ref)
          ;; Shared root prompt [0..2]: tokens (5 7)
          (for-each (lambda (pt)
                      (forward-row-step! m seq-edvm (car pt) (cdr pt) #f #f 0 nl sc-edvm)
                      (forward-row-step! m seq-ref  (car pt) (cdr pt) #f #f 0 nl sc-ref))
                    '((0 . 5) (1 . 7)))
          ;; Open two causally independent thought branches under root clause 0:
          ;;   Branch A (dead hypothesis): tokens (11 13 17) at pos 2..4
          ;;   Branch B (valid sub-goal):  tokens (23 29 31) at pos 5..7
          (let* ((cid-a (edvm-thinking-open-clause! sess 0 phase: 'thinking))
                 (_     (for-each (lambda (pt)
                                    (forward-row-step! m seq-edvm (car pt) (cdr pt) #f #f 0 nl sc-edvm))
                                  '((2 . 11) (3 . 13) (4 . 17))))
                 (cid-b (edvm-thinking-open-clause! sess 0 phase: 'thinking)))
            (for-each (lambda (pt)
                        (forward-row-step! m seq-edvm (car pt) (cdr pt) #f #f 0 nl sc-edvm))
                      '((5 . 23) (6 . 29) (7 . 31)))
            ;; Reference sequence NEVER saw Branch A; it only has Root(5 7) + Branch B(23 29 31) at pos 0..4!
            (for-each (lambda (pt)
                        (forward-row-step! m seq-ref (car pt) (cdr pt) #f #f 0 nl sc-ref))
                      '((2 . 23) (3 . 29) (4 . 31)))
            ;; Refute Branch A non-chronologically while keeping Branch B active!
            (check (edvm-thinking-refute-clause! sess cid-a resume-clause: cid-b) => #t)
            (check (edvm-manifold-clause-retracted? mf-edvm cid-a) => #t)
            (check (edvm-manifold-clause-retracted? mf-edvm cid-b) => #f)
            ;; Next query token=41 at physical pos=8 (compacted logical pos=5) MUST match seq-ref at pos=5 to 0-ULP!
            (let-values (((t-e _le fnv-e) (forward-row-step! m seq-edvm 8 41 #f #t 0 nl sc-edvm))
                         ((t-r _lr fnv-r) (forward-row-step! m seq-ref  5 41 #f #t 0 nl sc-ref)))
              (check t-e => t-r)
              (check fnv-e => fnv-r)
              (check (> (edvm-seq-manifold-dred-excised-tokens mf-edvm) 0) => #t)))
          (finally
            (emmu-seq-release-all! seq-edvm)
            (emmu-seq-release-all! seq-ref)
            (emmu-arena-destroy! akv)))))

    (test-case "Exact-lossless firewall, unboxed spin-loop breaker, ephemeral fold & clause MoE unload"
      (let* ((nl 2)
             (mf-l (create-edvm-seq-manifold 64 nl policy: (%make-test-pol #t)))
             (mf-c (create-edvm-seq-manifold 64 nl policy: (%make-test-pol #t)))
             (bk   (create-intent-moe-bank nl 8 base-core-cap: 1 cap-per-layer: 4))
             (bi   (create-block-isolated-kv-layout 2 '() audit-view?: #f))
             (s-l  (create-edvm-thinking-session mf-l
                     policy: (create-edvm-thinking-policy mode: 'exact-lossless min-think-budget: 8 max-think-budget: 16)))
             (s-c  (create-edvm-thinking-session mf-c
                     policy: (create-edvm-thinking-policy mode: 'certified-shortcircuit min-think-budget: 8 max-think-budget: 64 spin-threshold: 3 boundary-grace: 2)
                     bi-layout: bi)))
        (edvm-manifold-set-moe-residency-bank! mf-c bk)
        (edvm-thinking-enter-think! s-l 2)
        (let lp ((i 0))
          (when (fx< i 24)
            (let ((d (edvm-thinking-observe-step! s-l (vector-ref #(10 20 30) (fxmodulo i 3))
                                                  goal-certified?: #t sentence-boundary?: #t)))
              (check (edvm-thinking-step-decision-force-close? d) => #f)
              (check (edvm-thinking-step-decision-action d) => 'keep-thinking))
            (lp (fx+ i 1))))
        ;; Certified session: spin detection + boundary close + ephemeral fold + dual-view audit
        (let* ((rc (edvm-thinking-enter-think! s-c 2 predicted-experts: '(2 3)))
               (c2 (edvm-thinking-open-clause! s-c rc phase: 'thinking predicted-experts: '(4 5)))
               (closed-spin? #f))
          (let lp ((i 0))
            (when (and (fx< i 20) (not closed-spin?))
              (let ((d (edvm-thinking-observe-step! s-c (vector-ref #(7 9) (fxmodulo i 2))
                                                    goal-certified?: #f sentence-boundary?: #t)))
                (when (edvm-thinking-step-decision-force-close? d)
                  (check (edvm-thinking-step-decision-action d) => 'force-close-spin)
                  (check (fx>= (edvm-thinking-step-decision-think-tokens d) 8) => #t)
                  (set! closed-spin? #t)))
              (lp (fx+ i 1))))
          (check closed-spin? => #t)
          (check (edvm-thinking-refute-clause! s-c c2) => #t)
          (edvm-thinking-close-and-fold! s-c 14 reason: 'spin-loop)
          (check (block-isolated-think-span-retracted? bi) => #t)
          (check (block-isolated-allows-key? bi 15 4) => #f)
          (check (edvm-thinking-set-audit-view! s-c #t) => #t)
          (check (block-isolated-allows-key? bi 15 4) => #t))))

    (test-case "GGUF slice bounds safety & live real-model Gemma-4-26B + Qwen4-35B verification"
      (check (gguf-tensor-slice-admissible? 0 512 1024) => #t)
      (check (gguf-tensor-slice-admissible? 800 400 1000) => #f)
      (check (gguf-tensor-slice-admissible? -1 16 1000) => #f)
      (when (host-storage-file-exists? %gemma4-gguf-path)
        (let ((st (gguf-mmap-store-open %gemma4-gguf-path)))
          (try
            (let* ((tri (gguf-read-real-expert-triad st 0 0))
                   (x   (make-f32vector (real-gguf-expert-triad-hdim tri) 0.05))
                   (fid (gguf-measure-real-expert-elastic-fidelity tri x rank: 2 iters: 3)))
              (check (real-gguf-expert-triad-hdim tri) => 2816)
              (check (real-gguf-expert-triad-moed tri) => 704)
              (check (> (real-gguf-expert-fidelity-ram-saved-pct fid) 80.0) => #t)
              (check (> (real-gguf-expert-fidelity-cos-sim fid) 0.85) => #t))
            (finally (gguf-mmap-store-close! st))))
        ;; Hydrate executable real-weight Gemma-4-26B submodel and verify 0-ULP DRed dead-branch excision
        (let* ((rm  (gguf-hydrate-real-gqa-moe-submodel %gemma4-gguf-path
                      layer-indices: '(0 3) expert-ids: '(0 1 2 3)
                      sub-hdim: 128 sub-moed: 128 n-heads: 4 n-kv-heads: 2 topk: 2 vocab-rows: 128 tokens-per-blk: 8))
               (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes rm))))
               (pol (%make-test-pol #t))
               (s1  (emmu-seq-create akv 16)) (s2 (emmu-seq-create akv 16))
               (m1  (create-edvm-seq-manifold 64 2 policy: pol)) (m2 (create-edvm-seq-manifold 64 2 policy: pol))
               (sc1 (make-empty-forward-row-scratch)) (sc2 (make-empty-forward-row-scratch))
               (ts  (create-edvm-thinking-session m1)))
          (try
            (attach-edvm-manifold! s1 m1)
            (attach-edvm-manifold! s2 m2)
            (forward-row-step! rm s1 0 10 #f #f 0 2 sc1)
            (forward-row-step! rm s2 0 10 #f #f 0 2 sc2)
            (let ((dead-c (edvm-thinking-open-clause! ts 0 phase: 'thinking)))
              (forward-row-step! rm s1 1 21 #f #f 0 2 sc1)
              (forward-row-step! rm s1 2 22 #f #f 0 2 sc1)
              (let ((live-c (edvm-thinking-open-clause! ts 0 phase: 'thinking)))
                (forward-row-step! rm s1 3 33 #f #f 0 2 sc1)
                (forward-row-step! rm s2 1 33 #f #f 0 2 sc2)
                (edvm-thinking-refute-clause! ts dead-c resume-clause: live-c)
                (let-values (((t1 _l1 f1) (forward-row-step! rm s1 4 44 #f #t 0 2 sc1))
                             ((t2 _l2 f2) (forward-row-step! rm s2 2 44 #f #t 0 2 sc2)))
                  (check t1 => t2)
                  (check f1 => f2))))
            (finally
              (emmu-seq-release-all! s1) (emmu-seq-release-all! s2) (emmu-arena-destroy! akv)))))
      (when (host-storage-file-exists? %qwen4-gguf-path)
        (let ((st (gguf-mmap-store-open %qwen4-gguf-path)))
          (try
            (let* ((tri (gguf-read-real-expert-triad st 0 25))
                   (x   (make-f32vector (real-gguf-expert-triad-hdim tri) 0.05))
                   (fid (gguf-measure-real-expert-elastic-fidelity tri x rank: 2 iters: 3)))
              (check (real-gguf-expert-triad-hdim tri) => 2048)
              (check (real-gguf-expert-triad-moed tri) => 512)
              (check (> (real-gguf-expert-fidelity-ram-saved-pct fid) 80.0) => #t)
              (check (> (real-gguf-expert-fidelity-cos-sim fid) 0.85) => #t))
            (finally (gguf-mmap-store-close! st)))))
      (when (host-storage-file-exists? %qwen4-sediment-path)
        (let ((sed (gguf-load-real-routing-sediment %qwen4-sediment-path)))
          (check (>= (length sed) 2) => #t))))))
