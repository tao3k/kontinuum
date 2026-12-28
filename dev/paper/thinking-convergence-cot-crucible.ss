;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Beyond-Transformer Thinking Convergence
;;; (`exact-lossless` Firewall, Ascent Datalog Goal Certification, Periodic
;;; Spin-Loop Breaking) & Ephemeral `<think>` KV Block Isolation (`0-ULP`
;;; Zero Active Bleed + `100%` Dual-View Audit Recall)
;;; (`dev/paper/thinking-convergence-cot-crucible.ss`).

(import :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/reasoning/temporal-causality/think-convergence-governor
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/server/epistemic-plane/think-convergence-plane)

(export run-live-thinking-convergence-cot-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%verify-live-convergence-and-firewall!)
  (reset-thinking-convergence-plane-metrics!)
  ;; 1. Exact-lossless firewall: 0 early closes across 48 cyclic tokens
  (let* ((rid-l "crucible-lossless")
         (gov-l (resolve-req-thinking-governance
                  (hash ("thinking_mode" "exact-lossless")
                        ("reasoning_spec"
                         (hash ("known_facts" '(("x" "p" "y")))
                               ("goals" '(("x" "p" "y"))))))
                  #t 256))
         (lossless-ok? #t))
    (try
      (attach-req-thinking-governance! rid-l gov-l #f)
      (let lp ((i 0))
        (when (fx< i 48)
          (when (req-thinking-governance-observe-token!
                  rid-l (vector-ref #(3 4 5) (fxmodulo i 3)) " fact(x,p,y)." #f #f)
            (set! lossless-ok? #f))
          (lp (fx+ i 1))))
      (finally
        (detach-req-thinking-governance! rid-l #f)))
    ;; 2. Live Ascent goal certification: closes at min-budget=32 vs 256 unbounded (8.0x gain!)
    (let* ((rid-a "crucible-ascent")
           (gov-a (resolve-req-thinking-governance
                    (hash ("reasoning_spec"
                           (hash ("known_facts" '(("tx" "signed" "alice")))
                                 ("implications" '(("signed" "verified")))
                                 ("goals" '(("tx" "verified" "alice"))))))
                    #t 256))
           (closed-at 256))
      (try
        (attach-req-thinking-governance! rid-a gov-a #f)
        (let lp ((i 0))
          (when (and (fx< i 256) (not (req-thinking-governance-should-force-now? rid-a)))
            (let ((pc (cond ((fx= i 0) "<think> ")
                            ((fx= i 31) "fact(tx, signed, alice).")
                            (else " step"))))
              (req-thinking-governance-observe-token! rid-a (fx+ 400 i) pc #f #f))
            (when (req-thinking-governance-should-force-now? rid-a)
              (set! closed-at (fx+ i 1)))
            (lp (fx+ i 1))))
        (let* ((al   (req-thinking-governance-receipt-alist rid-a))
               (rsn  (cdr (assq 'thinking-convergence-reason al)))
               (gain (/ 256.0 (exact->inexact (fxmax 1 closed-at)))))
          (values (and lossless-ok? (string=? rsn "ascent-goal-certified") (fx= closed-at 32))
                  gain))
        (finally
          (detach-req-thinking-governance! rid-a #f))))))

(def (%verify-live-ephemeral-cot-kv-0ulp!)
  (let* ((nl 2) (hdim 32) (vsz 64)
         (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261901))
         (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
         (seq-eph (emmu-seq-create akv 16))
         (seq-ref (emmu-seq-create akv 16))
         (sc-eph (make-empty-forward-row-scratch))
         (sc-ref (make-empty-forward-row-scratch))
         (lay-eph (create-block-isolated-kv-layout 3 '() audit-view?: #f))
         (lay-ref (create-block-isolated-kv-layout 3 '() audit-view?: #f)))
    (try
      (attach-seq-block-isolated-layout! seq-eph lay-eph)
      (attach-seq-block-isolated-layout! seq-ref lay-ref)
      (for-each (lambda (p-tok)
                  (forward-row-step! m seq-eph (car p-tok) (cdr p-tok) #f #f 0 nl sc-eph)
                  (forward-row-step! m seq-ref (car p-tok) (cdr p-tok) #f #f 0 nl sc-ref))
                '((0 . 5) (1 . 7) (2 . 11)))
      (block-isolated-begin-think-span! lay-eph 3)
      (block-isolated-begin-think-span! lay-ref 3)
      (for-each (lambda (p-tok)
                  (forward-row-step! m seq-eph (car p-tok) (cdr p-tok) #f #f 0 nl sc-eph)
                  (forward-row-step! m seq-ref (car p-tok) 2 #f #f 0 nl sc-ref))
                '((3 . 13) (4 . 17) (5 . 19) (6 . 23)))
      (block-isolated-close-think-span! lay-eph 7 retract?: #f)
      (block-isolated-close-think-span! lay-ref 7 retract?: #f)
      (let-values (((_t1 _l1 fnv-vis-e) (forward-row-step! m seq-eph 7 41 #f #t 0 nl sc-eph))
                   ((_t2 _l2 fnv-vis-r) (forward-row-step! m seq-ref 7 41 #f #t 0 nl sc-ref)))
        (block-isolated-retract-think-span! lay-eph)
        (block-isolated-retract-think-span! lay-ref)
        (let-values (((te _le fnv-ret-e) (forward-row-step! m seq-eph 7 41 #f #t 0 nl sc-eph))
                     ((tr _lr fnv-ret-r) (forward-row-step! m seq-ref 7 41 #f #t 0 nl sc-ref)))
          (block-isolated-set-audit-view! lay-eph #t)
          (let-values (((_ta _la fnv-aud-e) (forward-row-step! m seq-eph 7 41 #f #t 0 nl sc-eph)))
            (and (not (= fnv-vis-e fnv-vis-r))
                 (fx= te tr)
                 (= fnv-ret-e fnv-ret-r)
                 (= fnv-aud-e fnv-vis-e)))))
      (finally
        (detach-seq-block-isolated-layout! seq-eph)
        (detach-seq-block-isolated-layout! seq-ref)
        (emmu-seq-release-all! seq-eph)
        (emmu-seq-release-all! seq-ref)
        (emmu-arena-destroy! akv)))))

(def (run-live-thinking-convergence-cot-crucible!)
  (let-values (((conv-ok? gain) (%verify-live-convergence-and-firewall!)))
    (let* ((kv-0ulp? (%verify-live-ephemeral-cot-kv-0ulp!))
           (obl5     (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
           (pm       (formal-proof-kernel-pending-mask obl5 #b00100))
           (cm       (formal-proof-kernel-close-pending-mask #b11111 #b11111 pm pm))
           (ok?      (and conv-ok? kv-0ulp? (> gain 4.0) (fx= pm #b00100) (fx= cm #b11111))))
      (values ok? gain 0))))
