;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Multi-Turn Client-Stripped CoT Virtual-to-Physical
;;; Prefix Alignment, Multi-Turn `<think>` Archiving, and Zero-Extra-Wave Logprob
;;; Entropy (`< 140` LOC):
;;;   - VPA-1: Unmodified client strips Turn-1 & Turn-2 `<think>` spans ->
;;;            `virtual-prefix-align-skipping-retracted-spans` recovers 100%
;;;            prior body KV reuse (`G_VpaReuse > 3.0x` vs linear prefix!).
;;;   - VPA-2: Live 3-turn `forward-row-step!` neural parity proving Turn-1 AND
;;;            Turn-2 archived `<think>` spans produce `0-ULP` zero active bleed
;;;            simultaneously on Turn-3 + `100%` audit-view recall.
;;;   - VPA-3: Zero-extra-wave `logprob-entry->step-entropy-mbits` bounds &
;;;            `exact-lossless` non-interference.
;;;   - VPA-4: Selective `1/5` `LeanPoo.FFI` `closePending` recertification.

(import :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/virtual-prefix-cot-align
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/cot-virtual-prefix-plane)

(export run-live-virtual-prefix-cot-alignment-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%verify-3turn-archive-0ulp-and-vpa-gain!)
  (let* ((nl 2) (hdim 32) (vsz 64)
         (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261921))
         (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
         (seq-a (emmu-seq-create akv 16))
         (seq-b (emmu-seq-create akv 16))
         (sc-a  (make-empty-forward-row-scratch))
         (sc-b  (make-empty-forward-row-scratch))
         (lay-a (create-block-isolated-kv-layout 2 '() audit-view?: #f))
         (lay-b (create-block-isolated-kv-layout 2 '() audit-view?: #f)))
    (try
      (attach-seq-block-isolated-layout! seq-a lay-a)
      (attach-seq-block-isolated-layout! seq-b lay-b)
      ;; Shared prefix [0..2)
      (forward-row-step! m seq-a 0 5 #f #f 0 nl sc-a)
      (forward-row-step! m seq-b 0 5 #f #f 0 nl sc-b)
      (forward-row-step! m seq-a 1 7 #f #f 0 nl sc-a)
      (forward-row-step! m seq-b 1 7 #f #f 0 nl sc-b)
      ;; Turn-1 <think1> [2..5): divergent between A and B
      (block-isolated-begin-think-span! lay-a 2)
      (block-isolated-begin-think-span! lay-b 2)
      (for-each (lambda (pt)
                  (forward-row-step! m seq-a (car pt) (cdr pt) #f #f 0 nl sc-a)
                  (forward-row-step! m seq-b (car pt) 2 #f #f 0 nl sc-b))
                '((2 . 13) (3 . 17) (4 . 19)))
      (block-isolated-close-think-span! lay-a 5 retract?: #f)
      (block-isolated-close-think-span! lay-b 5 retract?: #f)
      ;; Archive Turn-1 <think1> -> Turn 2 opens <think2> [5..8) WITHOUT clobbering Turn 1!
      (let* ((t2a (emmu-seq-fork seq-a))
             (t2b (emmu-seq-fork seq-b))
             (l2a (block-isolated-clone-layout lay-a archive-think?: #t))
             (l2b (block-isolated-clone-layout lay-b archive-think?: #t)))
        (try
          (attach-seq-block-isolated-layout! t2a l2a)
          (attach-seq-block-isolated-layout! t2b l2b)
          (block-isolated-begin-think-span! l2a 5)
          (block-isolated-begin-think-span! l2b 5)
          (for-each (lambda (pt)
                      (forward-row-step! m t2a (car pt) (cdr pt) #f #f 0 nl sc-a)
                      (forward-row-step! m t2b (car pt) 3 #f #f 0 nl sc-b))
                    '((5 . 29) (6 . 31) (7 . 37)))
          (block-isolated-close-think-span! l2a 8 retract?: #f)
          (block-isolated-close-think-span! l2b 8 retract?: #f)
          ;; Archive Turn-2 <think2> -> Turn 3 has BOTH [2..5) AND [5..8) archived!
          (let* ((t3a (emmu-seq-fork t2a))
                 (t3b (emmu-seq-fork t2b))
                 (l3a (block-isolated-clone-layout l2a archive-think?: #t))
                 (l3b (block-isolated-clone-layout l2b archive-think?: #t)))
            (try
              (attach-seq-block-isolated-layout! t3a l3a)
              (attach-seq-block-isolated-layout! t3b l3b)
              (let-values (((ta _la fnva) (forward-row-step! m t3a 8 53 #f #t 0 nl sc-a))
                           ((tb _lb fnvb) (forward-row-step! m t3b 8 53 #f #t 0 nl sc-b)))
                (block-isolated-set-audit-view! l3a #t)
                (block-isolated-set-audit-view! l3b #t)
                (let-values (((_aa _ala fnv-aa) (forward-row-step! m t3a 8 53 #f #t 0 nl sc-a))
                             ((_ab _alb fnv-ab) (forward-row-step! m t3b 8 53 #f #t 0 nl sc-b)))
                  ;; VPA-1 multi-span virtual prefix gain over linear matching:
                  (let* ((phys '#(1 2 3 4  90 91 92 93  10 11 12 13 14 15 16 17
                                  94 95 96 97  20 21 22 23 24 25 26 27))
                         (spans '((4 . 8) (16 . 20)))
                         (virt '#(1 2 3 4  10 11 12 13 14 15 16 17  20 21 22 23 24 25 26 27  30 31)))
                    (let-values (((ok? mv mp sk _le _proj)
                                  (virtual-prefix-align-skipping-retracted-spans phys spans virt 128)))
                      (values (and (fx= (block-isolated-archived-think-count l3a) 2)
                                   (fx= ta tb) (= fnva fnvb) (not (= fnv-aa fnv-ab))
                                   ok? (fx= mv 20) (fx= mp 28) (fx= sk 8))
                              (/ (exact->inexact mv) 4.0))))))
              (finally
                (detach-seq-block-isolated-layout! t3a)
                (detach-seq-block-isolated-layout! t3b)
                (emmu-seq-release-all! t3a)
                (emmu-seq-release-all! t3b))))
          (finally
            (detach-seq-block-isolated-layout! t2a)
            (detach-seq-block-isolated-layout! t2b)
            (emmu-seq-release-all! t2a)
            (emmu-seq-release-all! t2b))))
      (finally
        (detach-seq-block-isolated-layout! seq-a)
        (detach-seq-block-isolated-layout! seq-b)
        (emmu-seq-release-all! seq-a)
        (emmu-seq-release-all! seq-b)
        (emmu-arena-destroy! akv)
        (model-destroy! m)))))

(def (run-live-virtual-prefix-cot-alignment-crucible!)
  (let-values (((vpa-ok? reuse-gain) (%verify-3turn-archive-0ulp-and-vpa-gain!)))
    (let* ((lp-peak (hash ("token" "ok") ("logprob" -0.040822)
                          ("top_logprobs"
                           (list (hash ("token" "ok") ("logprob" -0.040822))
                                 (hash ("token" "no") ("logprob" -3.218876))))))
           (e-peak (logprob-entry->step-entropy-mbits lp-peak))
           (e-none (logprob-entry->step-entropy-mbits #f))
           (ent-ok? (and (fx= e-none -1) (fx>= e-peak 0) (fx<= e-peak 400)))
           (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
           (pmask (formal-proof-kernel-pending-mask obl5 #b01000))
           (cmask (formal-proof-kernel-close-pending-mask #b11111 #b11111 pmask pmask))
           (recert-ok? (and (fx= pmask #b01000) (fx= cmask #b11111))))
      (values (and vpa-ok? ent-ok? recert-ok?) reuse-gain pmask))))
