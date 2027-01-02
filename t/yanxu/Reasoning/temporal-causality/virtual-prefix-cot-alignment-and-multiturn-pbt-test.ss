;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage I Multi-VP (`-:p4`) Adversarial PBT for Multi-Turn Client-Stripped CoT
;;; Virtual-to-Physical Prefix Alignment & Multi-Turn `<think>` Archiving:
;;;   - VPA-1: Client-stripped Turn 2 & Turn 3 prompts skip archived `<think>` spans
;;;            in `virtual-prefix-align-skipping-retracted-spans`, recovering 100%
;;;            prior body KV reuse with exact RoPE physical projection and fail-closed
;;;            guards (`max-seq-len` overflow & zero post-think body match).
;;;   - VPA-2: Live 3-turn `forward-row-step!` neural parity proving that archiving
;;;            Turn 1 `<think>` before opening Turn 2 `<think>` preserves `0-ULP` zero
;;;            bleed from BOTH Turn-1 `<think>` AND Turn-2 `<think>` simultaneously on
;;;            Turn 3, with `100%` forensic `audit-view? = #t` recall across both turns.

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/virtual-prefix-cot-align
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels)

(export virtual-prefix-cot-alignment-and-multiturn-pbt-test)

(def (%max-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n)
        mx
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d mx) d mx)))))))

(def virtual-prefix-cot-alignment-and-multiturn-pbt-test
  (test-suite "Multi-Turn Client-Stripped CoT Virtual Prefix Alignment & Archiving PBT"

    (test-case "VPA-1: Multi-turn client-stripped prompts align across 2 archived <think> spans and fail closed on overflow"
      ;; Physical Turn 1+2 sequence:
      ;;   Prefix [0..3) = #(10 11 12)
      ;;   Turn1 <think> [3..7) = #(90 91 92 93)  [RETRACTED]
      ;;   Turn1 Body+User2 [7..12) = #(20 21 22 23 24)
      ;;   Turn2 <think> [12..15) = #(94 95 96)   [RETRACTED]
      ;;   Turn2 Body [15..19) = #(30 31 32 33)
      (let* ((phys '#(10 11 12  90 91 92 93  20 21 22 23 24  94 95 96  30 31 32 33))
             (spans '((3 . 7) (12 . 15)))
             ;; Unmodified OpenAI/DeepSeek Turn-3 client strips BOTH <think1> and <think2>:
             (virt-t3 '#(10 11 12  20 21 22 23 24  30 31 32 33  40 41))
             ;; Diverged after Turn1 <think> (no Body2 match after Turn2 <think>):
             (virt-t2-div '#(10 11 12  20 21 22 23 24  99 98)))
        (let-values (((ok? mv mp sk le proj)
                      (virtual-prefix-align-skipping-retracted-spans phys spans virt-t3 128)))
          (check ok? => #t)
          (check mv => 12)   ;; Prefix(3) + Body1+User2(5) + Body2(4)
          (check mp => 19)   ;; Full physical length reused!
          (check sk => 7)    ;; 4 + 3 retracted <think> tokens skipped
          (check le => 15)   ;; Last skipped end
          (check (vector-length proj) => 21) ;; 19 + 2 new User3 tokens
          (check (vector-ref proj 19) => 40)
          (check (vector-ref proj 20) => 41)
          (check (virtual-prefix-count-skipped-before spans 19) => 7)
          (check (virtual-prefix-count-skipped-before spans 12) => 4))
        ;; Partial Turn-2 match commits ONLY span 1 (4 skipped), NEVER over-skips span 2!
        (let-values (((ok2? mv2 mp2 sk2 le2 proj2)
                      (virtual-prefix-align-skipping-retracted-spans phys spans virt-t2-div 128)))
          (check ok2? => #t)
          (check mv2 => 8)
          (check mp2 => 12)
          (check sk2 => 4)
          (check le2 => 7)
          (check (vector-length proj2) => 14)
          (check (vector-ref proj2 12) => 99))
        ;; Fail-closed on `max-seq-len` overflow (`14 + 7 = 21 > 20`):
        (let-values (((ok-ov? _mv _mp _sk _le _pr)
                      (virtual-prefix-align-skipping-retracted-spans phys spans virt-t3 20)))
          (check ok-ov? => #f))
        ;; Fail-closed when zero tokens match after span 1:
        (let-values (((ok-zero? _mv _mp _sk _le _pr)
                      (virtual-prefix-align-skipping-retracted-spans phys spans '#(10 11 12 77 78) 128)))
          (check ok-zero? => #f))))

    (test-case "VPA-2: Live 3-turn forward-row-step! archiving yields 0-ULP zero bleed across Turn-1 AND Turn-2 <think> simultaneously + 100% audit recall"
      (let* ((nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261901))
             (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (seq-a (emmu-seq-create akv 16))
             (seq-b (emmu-seq-create akv 16))
             (sc-a (make-empty-forward-row-scratch))
             (sc-b (make-empty-forward-row-scratch))
             ;; Prefix [0..2), Turn-1 <think> [2..5) (DIFFERENT between A & B),
             ;; Turn-2 <think> [5..8) (ALSO DIFFERENT between A & B!),
             ;; Turn-3 active query at pos 8!
             (lay-a (create-block-isolated-kv-layout 2 '() audit-view?: #f))
             (lay-b (create-block-isolated-kv-layout 2 '() audit-view?: #f)))
        (try
          (attach-seq-block-isolated-layout! seq-a lay-a)
          (attach-seq-block-isolated-layout! seq-b lay-b)
          ;; Shared system prefix [0..2)
          (forward-row-step! m seq-a 0 5 #f #f 0 nl sc-a)
          (forward-row-step! m seq-b 0 5 #f #f 0 nl sc-b)
          (forward-row-step! m seq-a 1 7 #f #f 0 nl sc-a)
          (forward-row-step! m seq-b 1 7 #f #f 0 nl sc-b)
          ;; Turn-1 <think> [2..5): completely different tokens in A vs B
          (block-isolated-begin-think-span! lay-a 2)
          (block-isolated-begin-think-span! lay-b 2)
          (let lp1 ((xs '(13 17 19)) (p 2))
            (unless (null? xs)
              (forward-row-step! m seq-a p (car xs) #f #f 0 nl sc-a)
              (forward-row-step! m seq-b p 2 #f #f 0 nl sc-b)
              (lp1 (cdr xs) (fx+ p 1))))
          (block-isolated-close-think-span! lay-a 5 retract?: #f)
          (block-isolated-close-think-span! lay-b 5 retract?: #f)
          ;; Archive Turn-1 <think> via COW clone (`archive-think?: #t`) -> Turn 2 starts!
          (let* ((t2-seq-a (emmu-seq-fork seq-a))
                 (t2-seq-b (emmu-seq-fork seq-b))
                 (t2-lay-a (block-isolated-clone-layout lay-a archive-think?: #t))
                 (t2-lay-b (block-isolated-clone-layout lay-b archive-think?: #t)))
            (try
              (check (block-isolated-archived-think-count t2-lay-a) => 1)
              (check (block-isolated-retracted-think-spans t2-lay-a) => '((2 . 5)))
              (attach-seq-block-isolated-layout! t2-seq-a t2-lay-a)
              (attach-seq-block-isolated-layout! t2-seq-b t2-lay-b)
              ;; Open Turn-2 <think> [5..8): MUST NOT overwrite Turn-1's archived [2..5)!
              ;; Turn-2 <think> itself differs between A & B too!
              (block-isolated-begin-think-span! t2-lay-a 5)
              (block-isolated-begin-think-span! t2-lay-b 5)
              (let lp2 ((xs '(29 31 37)) (p 5))
                (unless (null? xs)
                  (forward-row-step! m t2-seq-a p (car xs) #f #f 0 nl sc-a)
                  (forward-row-step! m t2-seq-b p 3 #f #f 0 nl sc-b)
                  (lp2 (cdr xs) (fx+ p 1))))
              (block-isolated-close-think-span! t2-lay-a 8 retract?: #f)
              (block-isolated-close-think-span! t2-lay-b 8 retract?: #f)
              ;; Capture Turn-2 body logits (sees Turn-2 <think>, NOT Turn-1 <think>)
              (let-values (((_t2ba _l2ba fnv-t2-a) (forward-row-step! m t2-seq-a 8 43 #f #t 0 nl sc-a))
                           ((_t2bb _l2bb fnv-t2-b) (forward-row-step! m t2-seq-b 8 43 #f #t 0 nl sc-b)))
                (check (not (= fnv-t2-a fnv-t2-b)) => #t)
                ;; Archive Turn-2 <think> via COW clone -> Turn 3 has BOTH [2..5) AND [5..8) archived!
                (let* ((t3-seq-a (emmu-seq-fork t2-seq-a))
                       (t3-seq-b (emmu-seq-fork t2-seq-b))
                       (t3-lay-a (block-isolated-clone-layout t2-lay-a archive-think?: #t))
                       (t3-lay-b (block-isolated-clone-layout t2-lay-b archive-think?: #t)))
                  (try
                    (check (block-isolated-archived-think-count t3-lay-a) => 2)
                    (check (block-isolated-retracted-think-spans t3-lay-a) => '((2 . 5) (5 . 8)))
                    (attach-seq-block-isolated-layout! t3-seq-a t3-lay-a)
                    (attach-seq-block-isolated-layout! t3-seq-b t3-lay-b)
                    ;; Turn-3 active query at pos 8 sees 0-ULP ZERO bleed from BOTH
                    ;; Turn-1 <think> [2..5) AND Turn-2 <think> [5..8) simultaneously!
                    (let-values (((t3a lg3a fnv3a) (forward-row-step! m t3-seq-a 8 53 #f #t 0 nl sc-a))
                                 ((t3b lg3b fnv3b) (forward-row-step! m t3-seq-b 8 53 #f #t 0 nl sc-b)))
                      (check t3a => t3b)
                      (check fnv3a => fnv3b)
                      (check (fl= (%max-abs-diff lg3a lg3b) 0.0) => #t))
                    ;; Forensic audit view on Turn-3 restores visibility of BOTH archived <think> spans!
                    (block-isolated-set-audit-view! t3-lay-a #t)
                    (block-isolated-set-audit-view! t3-lay-b #t)
                    (let-values (((_ta _la fnv-aud-a) (forward-row-step! m t3-seq-a 8 53 #f #t 0 nl sc-a))
                                 ((_tb _lb fnv-aud-b) (forward-row-step! m t3-seq-b 8 53 #f #t 0 nl sc-b)))
                      (check (not (= fnv-aud-a fnv-aud-b)) => #t))
                    (finally
                      (detach-seq-block-isolated-layout! t3-seq-a)
                      (detach-seq-block-isolated-layout! t3-seq-b)
                      (emmu-seq-release-all! t3-seq-a)
                      (emmu-seq-release-all! t3-seq-b)))))
              (finally
                (detach-seq-block-isolated-layout! t2-seq-a)
                (detach-seq-block-isolated-layout! t2-seq-b)
                (emmu-seq-release-all! t2-seq-a)
                (emmu-seq-release-all! t2-seq-b))))
          (finally
            (detach-seq-block-isolated-layout! seq-a)
            (detach-seq-block-isolated-layout! seq-b)
            (emmu-seq-release-all! seq-a)
            (emmu-seq-release-all! seq-b)
            (emmu-arena-destroy! akv)
            (model-destroy! m)))))))
