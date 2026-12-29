;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Industry LLM CoT Pathology Resolution (`< 145` LOC):
;;;   - CP-1: Turn-Boundary `<think>` Retraction + Turn-2 COW Prefix Continuity
;;;           (Turn-1 body attends to `<think>`; Turn-2 fork gets 0-ULP zero bleed +
;;;           100% audit recall without re-prefill).
;;;   - CP-2: Mid-`<think>` Dead-Branch KV Tombstoning via live Ascent contradiction
;;;           (`0-ULP` zero attention anchoring; orthogonal branch 100% preserved).
;;;   - CP-3: Paraphrased semantic overthinking closure (`0` extra GPU waves) vs.
;;;           `exact-lossless` firewall.
;;;   - CP-4: Selective `1/5` `LeanPoo.FFI` `closePending` recertification.

(import :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/dual-view-mask emuu-kv.)
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane)

(export run-live-cot-pathology-resolution-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%verify-turn-boundary-and-dead-branch-0ulp!)
  (reset-thinking-convergence-plane-metrics!)
  (let* ((nl 2) (hdim 32) (vsz 64)
         (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261911))
         (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
         (seq1 (emmu-seq-create akv 16))
         (seq2 (emmu-seq-create akv 16))
         (sc1  (make-empty-forward-row-scratch))
         (sc2  (make-empty-forward-row-scratch))
         (obj  (hash ("thinking_retract_policy" "turn-boundary")
                     ("thinking_mode" "certified-shortcircuit")
                     ("reasoning_spec"
                      (hash ("known_facts" '(("svc" "state" "down")))
                            ("contradictions" '(("state" "healthy")))
                            ("goals" '(("svc" "fixed" "yes")))))))
         (r1 "crucible-cp-1")
         (r2 "crucible-cp-2"))
    (try
      (attach-req-thinking-governance! r1 (resolve-req-thinking-governance obj #t 256) #f)
      (attach-req-thinking-governance! r2 (resolve-req-thinking-governance obj #t 256) #f)
      ;; Shared prompt [0..2)
      (for-each (lambda (pt)
                  (forward-row-step! m seq1 (car pt) (cdr pt) #f #f 0 nl sc1)
                  (forward-row-step! m seq2 (car pt) (cdr pt) #f #f 0 nl sc2))
                '((0 . 5) (1 . 7)))
      (req-thinking-governance-begin-span! r1 seq1 2)
      (req-thinking-governance-begin-span! r2 seq2 2)
      ;; Shared orthogonal think branch [2..4)
      (for-each (lambda (pt)
                  (forward-row-step! m seq1 (car pt) (cdr pt) #f #f 0 nl sc1)
                  (forward-row-step! m seq2 (car pt) (cdr pt) #f #f 0 nl sc2))
                '((2 . 11) (3 . 13)))
      (req-thinking-governance-observe-token! r1 11 "<think> step." #f #f 3 -1)
      (req-thinking-governance-observe-token! r2 11 "<think> step." #f #f 3 -1)
      ;; Divergent dead branch [4..6) refuted via live Ascent contradiction
      (forward-row-step! m seq1 4 29 #f #f 0 nl sc1)
      (forward-row-step! m seq1 5 31 #f #f 0 nl sc1)
      (forward-row-step! m seq2 4 3 #f #f 0 nl sc2)
      (forward-row-step! m seq2 5 3 #f #f 0 nl sc2)
      (req-thinking-governance-observe-token! r1 31 "fact(svc, healthy, down)." #f #f 6 -1)
      (req-thinking-governance-observe-token! r2 3  "fact(svc, healthy, down)." #f #f 6 -1)
      ;; CP-2: next think token at pos=6 sees 0-ULP zero dead-branch anchoring!
      (let-values (((t6a _l6a fnv6a) (forward-row-step! m seq1 6 37 #f #t 0 nl sc1))
                   ((t6b _l6b fnv6b) (forward-row-step! m seq2 6 37 #f #t 0 nl sc2)))
        (let ((cp2-ok? (and (fx= t6a t6b) (= fnv6a fnv6b)
                            (fx>= (emuu-kv.dead-branch-count (emuu-kv.seq-layout seq1)) 1))))
          ;; Divergent surviving think token at pos=7 so Turn-1 body distinguishes seq1 vs seq2
          (forward-row-step! m seq1 7 41 #f #f 0 nl sc1)
          (forward-row-step! m seq2 7 2  #f #f 0 nl sc2)
          (req-thinking-governance-on-closed! r1 8 #f)
          (req-thinking-governance-on-closed! r2 8 #f)
          (let-values (((_t8a _l8a fnv-t1a) (forward-row-step! m seq1 8 47 #f #t 0 nl sc1))
                       ((_t8b _l8b fnv-t1b) (forward-row-step! m seq2 8 47 #f #t 0 nl sc2)))
            (let ((pin1 (emmu-seq-fork seq1))
                  (pin2 (emmu-seq-fork seq2)))
              (try
                (req-thinking-governance-prepare-session-pin! r1 pin1)
                (req-thinking-governance-prepare-session-pin! r2 pin2)
                ;; CP-1: Turn-2 COW fork sees 0-ULP zero Turn-1 `<think>` bleed + exact audit recall!
                (let-values (((t2a _l2a fnv-t2a) (forward-row-step! m pin1 8 47 #f #t 0 nl sc1))
                             ((t2b _l2b fnv-t2b) (forward-row-step! m pin2 8 47 #f #t 0 nl sc2)))
                  (emuu-kv.set-audit-view! (emuu-kv.seq-layout pin1) #t)
                  (let-values (((_ta _la fnv-aud) (forward-row-step! m pin1 8 47 #f #t 0 nl sc1)))
                    (and cp2-ok?
                         (not (= fnv-t1a fnv-t1b))
                         (fx= t2a t2b)
                         (= fnv-t2a fnv-t2b)
                         (not (= fnv-aud fnv-t2a)))))
                (finally
                  (emuu-kv.detach-seq-layout! pin1)
                  (emuu-kv.detach-seq-layout! pin2)
                  (emmu-seq-release-all! pin1)
                  (emmu-seq-release-all! pin2)))))))
      (finally
        (detach-req-thinking-governance! r1 seq1)
        (detach-req-thinking-governance! r2 seq2)
        (emmu-seq-release-all! seq1)
        (emmu-seq-release-all! seq2)
        (emmu-arena-destroy! akv)))))

(def (%verify-paraphrased-stagnation-and-lossless-boundary!)
  (let* ((rc "crucible-cp-stag-cert")
         (rl "crucible-cp-stag-loss")
         (oc (hash ("thinking_mode" "certified-shortcircuit")
                   ("thinking_stagnation_window" 3)
                   ("thinking_max_backtrack_thrash" 3)))
         (ol (hash ("thinking_mode" "exact-lossless")
                   ("thinking_stagnation_window" 2)
                   ("thinking_max_backtrack_thrash" 2)))
         (closed-at 256)
         (lossless-ok? #t))
    (try
      (attach-req-thinking-governance! rc (resolve-req-thinking-governance oc #t 256) #f)
      (attach-req-thinking-governance! rl (resolve-req-thinking-governance ol #t 256) #f)
      (let lp ((i 0))
        (when (fx< i 30)
          (let ((pc (string-append " term" (number->string i) (if (fx= (fxmodulo i 6) 5) "." ""))))
            (req-thinking-governance-observe-token! rc (fx+ 500 i) pc #f #f i -1)
            (when (req-thinking-governance-observe-token! rl (fx+ 500 i) pc #f #f i -1)
              (set! lossless-ok? #f)))
          (lp (fx+ i 1))))
      (let lp ((xs '(" Wait, let me check that again."
                     " Actually, let me double-check the same result."
                     " Hold on, verify again if anything changed."
                     " Let me re-check one more time."))
               (n 30))
        (unless (null? xs)
          (when (req-thinking-governance-observe-token! rl 901 (car xs) #f #f n 40)
            (set! lossless-ok? #f))
          (when (and (fx= closed-at 256)
                     (req-thinking-governance-observe-token! rc 901 (car xs) #f #f n 40))
            (set! closed-at (fx+ n 1)))
          (lp (cdr xs) (fx+ n 1))))
      (values (and lossless-ok? (fx>= closed-at 32) (fx<= closed-at 36))
              (/ 256.0 (exact->inexact (fxmax 1 closed-at))))
      (finally
        (detach-req-thinking-governance! rc #f)
        (detach-req-thinking-governance! rl #f)))))

(def (run-live-cot-pathology-resolution-crucible!)
  (let* ((kv-ok? (%verify-turn-boundary-and-dead-branch-0ulp!)))
    (let-values (((stag-ok? gain) (%verify-paraphrased-stagnation-and-lossless-boundary!)))
      (let* ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
             (pmask (formal-proof-kernel-pending-mask obl5 #b01000))
             (cmask (formal-proof-kernel-close-pending-mask #b11111 #b11111 pmask pmask))
             (recert-ok? (and (fx= pmask #b01000) (fx= cmask #b11111))))
        (values (and kv-ok? stag-ok? recert-ok?) gain pmask)))))
