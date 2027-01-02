;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for `ND-2a..2e` Unified Hole-DAG x `M-Cone` x Quotient-DFA
;;; Zero-Serial No-Decode Closure (`std/lease/holedag-mcone-nodecode-closure.ss`).

(import :std/test
        :tao3k/kontinuum/std/lease/holedag-mcone-nodecode-closure)

(export holedag-mcone-nodecode-closure-pbt-test)

(def holedag-mcone-nodecode-closure-pbt-test
  (test-suite "ND-2a..2e Hole-DAG x M-Cone x Quotient-DFA No-Decode Closure PBT"
    (test-case "ND-2a: heterogeneous hole partition & think-trap causal order gate"
      ;; Skeleton (deg=1) -> 0-GPU stage
      (check (nd2-hole-dispatch-stage
               +nd2-kind-skeleton+ 1 #f #t 0 0 0 105 #f #t #f #t 0)
             => +nd2-stage-zero-gpu-skeleton+)
      ;; Closed-set (deg=4, stale=0, risk 0+35<=105) -> shortlist stage
      (check (nd2-hole-dispatch-stage
               +nd2-kind-closed-set+ 4 #f #t 0 0 35 105 #f #t #f #t 0)
             => +nd2-stage-closed-shortlist+)
      ;; Grounded open -> Cold/Warm FPV stage
      (check (nd2-hole-dispatch-stage
               +nd2-kind-grounded-open+ 0 #t #t 0 0 0 105 #f #t #f #t 0)
             => +nd2-stage-grounded-fpv+)
      ;; RED-NEG-ND2-1: unresolved upstream dep OR unresolved defeater -> fail-closed blocked!
      (check (nd2-hole-dispatch-stage
               +nd2-kind-closed-set+ 4 #f #t 0 0 10 105 #f #t #t #f 0)
             => +nd2-stage-blocked+)
      (check (nd2-hole-dispatch-stage
               +nd2-kind-grounded-open+ 0 #t #t 0 0 0 105 #f #t #t #t 1)
             => +nd2-stage-blocked+)
      (check (nd2-hole-dispatch-stage
               +nd2-kind-skeleton+ 1 #f #f 0 0 0 105 #f #t #f #t 0)
             => +nd2-stage-blocked+))

    (test-case "ND-2c & RED-NEG-ND2-2: joint additive turn risk conservation (<= 105 mnats)"
      (check (nd2-joint-turn-risk-admissible? 0 60 105 0) => #t)
      (check (nd2-joint-risk-next 0 60 105 0) => 60)
      ;; Second hole also 60 -> 60 + 60 = 120 > 105 -> MUST reject & escalate!
      (check (nd2-joint-turn-risk-admissible? 60 60 105 0) => #f)
      (check (nd2-joint-risk-next 60 60 105 0) => 60)
      (check (nd2-hole-dispatch-stage
               +nd2-kind-closed-set+ 4 #f #t 0 60 60 105 #f #t #f #t 0)
             => +nd2-stage-mcone-open+)
      ;; Adversarial stale_in_cut > 0 -> Fano escape to M-Cone
      (check (nd2-joint-turn-risk-admissible? 0 10 105 1) => #f)
      (check (nd2-hole-dispatch-stage
               +nd2-kind-closed-set+ 4 #f #t 1 0 10 105 #f #t #f #t 0)
             => +nd2-stage-mcone-open+))

    (test-case "ND-2b & RED-NEG-ND2-3/4: Quotient-DFA open-span speculative mode & exact KV rewind"
      ;; Pure-Attention / Sparse-MoE admits speculative tree-spec + exact KV rewind!
      (check (nd2-dfa-open-span-mode #f #f) => +nd2-open-mode-spec-kv-rewind+)
      (check (nd2-dfa-open-span-strategy-name #f #f) => "tree-spec")
      ;; GDN with rollback slot admits speculative linear rewind
      (check (nd2-dfa-open-span-mode #t #t) => +nd2-open-mode-spec-gdn-rewind+)
      (check (nd2-dfa-open-span-strategy-name #t #t) => "lossless-spec")
      ;; RED-NEG-ND2-3: GDN without rollback slot forbids speculative overshoot!
      (check (nd2-dfa-open-span-mode #t #f) => +nd2-open-mode-serial-safe+)
      (check (nd2-dfa-open-span-strategy-name #t #f) => "b1-baseline")
      ;; RED-NEG-ND2-4: Speculative overshoot (100 -> 105 with 1 body tok) rewinds strictly to 102
      (check (nd2-kv-rewind-pos 100 105 1) => 102)
      (check (nd2-kv-rewind-in-bounds? 100 105 1) => #t)
      (check (nd2-kv-rewind-pos 100 100 0) => 100)
      (check (nd2-kv-rewind-in-bounds? 100 100 0) => #t))

    (test-case "ND-2d & RED-NEG-ND2-5/6: zero-re-prefill cut isolation across mixed stages"
      (check (nd2-cut-isolation-preserved? 256 256 0 #f #f #f) => #t)
      (check (nd2-cut-isolation-preserved? 256 256 0 #t #t #t) => #t)
      ;; RED-NEG-ND2-5: KV drift or repeated cut prefill
      (check (nd2-cut-isolation-preserved? 256 260 0 #f #t #t) => #f)
      (check (nd2-cut-isolation-preserved? 256 256 1 #f #t #t) => #f)
      ;; RED-NEG-ND2-6: missing GDN restore on recurrent model
      (check (nd2-cut-isolation-preserved? 256 256 0 #t #t #f) => #f)
      (check (nd2-cut-isolation-preserved? 256 256 0 #t #f #t) => #f))

    (test-case "ND-2e & RED-NEG-ND2-7/8: wave savings dominance, zero-tax & topological stratification"
      (check (nd2-strict-wave-savings? 2 1 1 4 8 12 4) => #t)
      (check (nd2-strict-wave-savings? 5 4 4 0 4 4 4) => #f)
      (check (nd2-zero-tax-overhead? 0 0 0 0) => #t)
      (check (nd2-zero-tax-overhead? 0 0 0 1) => #f)
      ;; Topological stratification: Tier 0 independent -> Tier 1 dependent
      (let* ((h0 (nd2-make-skeleton-hole 'hdr "REPORT:"))
             (h1 (nd2-make-closed-set-hole 'status "Status?" '("Nominal" "Critical")))
             (h2 (nd2-make-grounded-open-hole 'metrics "Report voltage."))
             (h3 (nd2-make-open-mcone-hole 'summary "Status={{status}}; Metrics={{metrics}}" deps: '(status metrics))))
        (let-values (((ok? tiers blocked) (nd2-stratify-hole-dag (list h0 h1 h2 h3))))
          (check ok? => #t)
          (check (length tiers) => 2)
          (check (length (car tiers)) => 3)
          (check (length (cadr tiers)) => 1)
          (check blocked => '())
          (check (nd2-substitute-upstream-bindings
                   (nd2-hole-spec-prompt-text h3) '(status metrics)
                   '((status . "Nominal") (metrics . "340 V")))
                 => "Status=Nominal; Metrics=340 V")))
      ;; Cycle & unresolved defeater fail closed cleanly!
      (let* ((ha (nd2-make-open-mcone-hole 'a "A" deps: '(b)))
             (hb (nd2-make-open-mcone-hole 'b "B" deps: '(a))))
        (let-values (((ok? _tiers blocked) (nd2-stratify-hole-dag (list ha hb))))
          (check ok? => #f)
          (check (length blocked) => 2)))
      (let* ((h0 (nd2-make-closed-set-hole 's "S" '("A" "B")))
             (h1 (nd2-make-open-mcone-hole 'd "D" deps: '(s) upstream-defeaters: 1)))
        (let-values (((ok? tiers blocked) (nd2-stratify-hole-dag (list h0 h1))))
          (check ok? => #f)
          (check (length tiers) => 1)
          (check (length blocked) => 1))))))
