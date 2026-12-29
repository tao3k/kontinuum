;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for Online White-Box
;;; Thinking Serving Ingress (`server/http-plane/features/mcone-serving/ingress.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/types
        (prefix-in :tao3k/kontinuum/models/mtl-graph/interface mg.)
        (except-in :tao3k/kontinuum/models/mtl-graph/features/mcone/interface Feature)
        (except-in :tao3k/kontinuum/server/http-plane/features/mcone-serving/interface Feature))

(export whitebox-thinking-ingress-pbt-test)

(def whitebox-thinking-ingress-pbt-test
  (test-suite "server/http-plane/features/mcone-serving/ingress-pbt"

    (test-case "automatic L0 short-circuit, warm cache hit, DRed anti-zombie retraction, and zero-mutation miss"
      (reset-whitebox-thinking-ingress-metrics!)
      (reset-whitebox-thinking-sessions!)
      (let ((q-req (hash ("session_id" "sess-l0-audit")
                         ("messages" (list (hash ("role" "user")
                                                 ("content" "A train at 50 km/h leaves 3 hours earlier; a second train at 80 km/h chases it. In how many hours will it catch up?"))))
                         ("whitebox_thinking" (hash ("action" "l0_distill"))))))
        ;; Cold automatic L0 distillation: 0 GPU wakes, 0 risk, exact DFA-bound answer = 5
        (let-values (((h1 txt1 fin1 w1 r1 s1 m1)
                      (execute-http-whitebox-thinking-request! q-req)))
          (check h1 => #t)
          (check txt1 => "FINAL_ANSWER: 5")
          (check fin1 => "zero_gpu_l0_crystal")
          (check w1 => 0)
          (check r1 => 0)
          (check (> s1 0) => #t)
          (check (hash-ref m1 "cache_hit") => #f)
          (check (hash-ref m1 "dfa_bound") => #t))
        ;; Warm cache hit
        (let-values (((h2 txt2 _f2 w2 r2 _s2 m2)
                      (execute-http-whitebox-thinking-request! q-req)))
          (check h2 => #t)
          (check txt2 => "FINAL_ANSWER: 5")
          (check w2 => 0)
          (check r2 => 0)
          (check (hash-ref m2 "cache_hit") => #t))
        ;; Monotonic DRed retraction invalidates stale epoch (0 zombies)
        (let ((ret-req (hash ("session_id" "sess-l0-audit")
                             ("whitebox_thinking" (hash ("action" "retract_epoch"))))))
          (let-values (((hr _tr finr wr rr _sr mr)
                        (execute-http-whitebox-thinking-request! ret-req)))
            (check hr => #t)
            (check finr => "retracted")
            (check wr => 0)
            (check rr => 0)
            (check (hash-ref mr "new_dred_epoch") => 2)))
        ;; Re-querying after retraction must re-distill cleanly (cache_hit = #f)
        (let-values (((h3 txt3 _f3 w3 _r3 _s3 m3)
                      (execute-http-whitebox-thinking-request! q-req)))
          (check h3 => #t)
          (check txt3 => "FINAL_ANSWER: 5")
          (check w3 => 0)
          (check (hash-ref m3 "cache_hit") => #f)))
      ;; Non-symbolic prompt must miss cleanly with zero mutation and admit neural fallback
      (let* ((miss-req (hash ("session_id" "sess-l0-audit")
                             ("prompt" "Explain the philosophical implications of Gödel's theorem.")
                             ("auto_l0_distill" #t)))
             (dist     (whitebox-thinking-session-distiller "sess-l0-audit"))
             (ep0      (hash-ref (let-values (((_h _t _f _w _r _s m)
                                               (execute-http-whitebox-thinking-request! miss-req)))
                                   m)
                                 "live_dred_epoch")))
        (let-values (((hm _tm finm wm rm _sm mm)
                      (execute-http-whitebox-thinking-request! miss-req)))
          (check hm => #f)
          (check finm => "l0_miss_neural_fallback")
          (check wm => 0)
          (check rm => 0)
          (check (hash-ref mm "fallback_to_neural") => #t)
          (check (hash-ref mm "state_mutated") => #f)
          (check (hash-ref mm "live_dred_epoch") => ep0))))

    (test-case "online UMA task-circuit admission enforces budget and zero Base-Core evictions"
      (let ((ok-req  (hash ("session_id" "sess-uma")
                           ("whitebox_thinking"
                             (hash ("action" "compile_uma_circuit")
                                   ("n_experts" 128)
                                   ("spine_mib" 2200.0)
                                   ("q4_expert_mib" 2.5)
                                   ("q2_expert_mib" 1.25)
                                   ("uma_budget_mib" 4608.0)
                                   ("layer_histograms"
                                     '(((0 . 60) (1 . 25) (2 . 10) (3 . 5))
                                       ((4 . 70) (5 . 20) (6 . 10))))))))
            (bad-req (hash ("session_id" "sess-uma")
                           ("whitebox_thinking"
                             (hash ("action" "compile_uma_circuit")
                                   ("n_experts" 128)
                                   ("spine_mib" 5000.0)
                                   ("q4_expert_mib" 2.5)
                                   ("q2_expert_mib" 1.25)
                                   ("uma_budget_mib" 4608.0))))))
        (let-values (((h1 t1 f1 w1 r1 _s1 m1)
                      (execute-http-whitebox-thinking-request! ok-req)))
          (check h1 => #t)
          (check t1 => "uma_task_circuit_admitted")
          (check f1 => "stop")
          (check w1 => 0)
          (check r1 => 0)
          (check (hash-ref m1 "admitted") => #t)
          (check (hash-ref m1 "base_core_evictions") => 0)
          (check (<= (hash-ref m1 "active_circuit_mib") 4608.0) => #t))
        (let-values (((h2 t2 f2 w2 _r2 _s2 m2)
                      (execute-http-whitebox-thinking-request! bad-req)))
          (check h2 => #t)
          (check t2 => "uma_task_circuit_rejected")
          (check f2 => "uma_budget_exceeded")
          (check w2 => 0)
          (check (hash-ref m2 "admitted") => #f))))

    (test-case "bounded orthogonal repulsion enforces retry cap, zero extra tokens, and 105 mnat gate"
      (let ((rep-req (hash ("session_id" "sess-rep")
                           ("whitebox_thinking"
                             (hash ("action" "bounded_repulsion")
                                   ("max_retries" 99)
                                   ("base_alpha" 1.5)
                                   ("conformal_risk_mnats" 22)
                                   ("dfa_bound" #t)))))
            (hi-risk (hash ("session_id" "sess-rep")
                           ("whitebox_thinking"
                             (hash ("action" "bounded_repulsion")
                                   ("conformal_risk_mnats" 140)
                                   ("dfa_bound" #t))))))
        ;; Clamps requested max_retries=99 down to constitutional cap=4
        (let-values (((h1 txt1 fin1 w1 r1 _s1 m1)
                      (execute-http-whitebox-thinking-request!
                        rep-req
                        repulsion-fn: (lambda (cap a0)
                                        (check cap => 4)
                                        (check a0 => 1.5)
                                        (values #t 2 1.85 "FINAL_ANSWER: 42" -4.8 2.9 43)))))
          (check h1 => #t)
          (check txt1 => "FINAL_ANSWER: 42")
          (check fin1 => "repulsion_escaped")
          (check w1 => 2)
          (check (<= r1 105) => #t)
          (check (hash-ref m1 "extra_prompt_toks") => 0)
          (check (hash-ref m1 "restored_pos") => 43))
        ;; Rejects conformal risk > 105 mnats before executing any GPU wave
        (let-values (((h2 _t2 fin2 w2 r2 _s2 m2)
                      (execute-http-whitebox-thinking-request! hi-risk)))
          (check h2 => #t)
          (check fin2 => "conformal_risk_rejected")
          (check w2 => 0)
          (check r2 => 140)
          (check (hash-ref m2 "admitted") => #f))))

    (test-case "single-wave M-Cone multi-branch probe conserves lineage and dominates serial cost"
      (let ((mc-req (hash ("session_id" "sess-mcone")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_probe")
                                  ("candidate_tokens" '(101 202 303 404 505 606 707 808))
                                  ("unit_wave_ms" 22.62))))))
        (let-values (((h txt fin w r s m)
                      (execute-http-whitebox-thinking-request!
                        mc-req
                        mcone-eval-fn: (lambda (cands)
                                         (check (length cands) => 8)
                                         (values 0 '(11 22 33 44 55 66 77 88)
                                                 '(1.2 4.9 2.1 0.8 3.3 1.9 2.4 0.5)
                                                 1 45.64 43 43)))))
          (check h => #t)
          (check txt => "22")
          (check fin => "mcone_single_wave_ok")
          (check w => 1)
          (check r => 0)
          (check (> s 0) => #t)
          (check (hash-ref m "lineage_conserved") => #t)
          (check (> (hash-ref m "effective_speedup") 3.5) => #t))))

    (test-case "OpenAI JSON response and zero-gpu-only memory-pressure rescue wiring"
      (let ((captured #f)
            (req (hash ("session_id" "sess-openai-wire")
                       ("prompt" "What is the remainder when 3^13 is divided by 11?")
                       ("whitebox_thinking" (hash ("action" "l0_distill"))))))
        (check (probe-http-whitebox-thinking-zero-gpu-ready? req) => #t)
        (let ((ok? (try-serve-openai-whitebox-thinking-request!
                     'mock-resp req #t #f "chatcmpl-wb-1" "openjev-4b"
                     zero-gpu-only?: #t
                     write-json-fn: (lambda (_r status body)
                                      (set! captured (cons status body))))))
          (check ok? => #t)
          (check (pair? captured) => #t)
          (let* ((body (cdr captured))
                 (meta (hash-ref body "kontinuum_whitebox_thinking")))
            (check (hash-ref meta "l0_hit") => #t)
            (check (hash-ref meta "gpu_wakes") => 0)
            (check (hash-ref meta "risk_mnats") => 0))))
      ;; Zero-GPU-only mode must reject GPU-requiring M-Cone probes without mutating response
      (let ((gpu-req (hash ("session_id" "sess-openai-wire")
                           ("whitebox_thinking"
                             (hash ("action" "mcone_probe")
                                   ("candidate_tokens" '(10 20)))))))
        (check (probe-http-whitebox-thinking-zero-gpu-ready? gpu-req) => #f)
        (check (try-serve-openai-whitebox-thinking-request!
                 'mock-resp gpu-req #t #f "chatcmpl-wb-2" "openjev-4b"
                 zero-gpu-only?: #t)
               => #f)))

    (test-case "EMUU-KV 1120B tree-masked M-Cone builder enforces sibling isolation, GDN B<=8 cap, and HTTP ingress wiring"
      ;; Valid 7-node multi-step tree (root + 3 independent 2-step branches) on Hybrid GDN
      (let-values (((ok? st tot b-idx xb)
                    (mtl-graph-build-mcone-tree-plan 42 '((10 11) (20 21) (30 31)) 43 512 #t)))
        (check ok? => #t)
        (check tot => 7)
        (check xb => 0)
        (check b-idx => '((1 2) (3 4) (5 6)))
        (let ((plan-u8 (emmu-kv-tree-state-plan-u8 st)))
          (check (u8vector-length plan-u8) => +emmu-kv-plan-bytes+)
          (check (u8vector-ref plan-u8 +emmu-kv-off-is-tree+) => 1)))
      ;; Fail-closed Hybrid GDN width cap: 9 nodes (> 8) MUST be rejected on recurrent models
      (let-values (((ok-gdn? _s1 tot1 _b1 _x1)
                    (mtl-graph-build-mcone-tree-plan 42 '((1 2) (3 4) (5 6) (7 8)) 43 512 #t)))
        (check ok-gdn? => #f)
        (check tot1 => 9))
      ;; Same 9-node tree IS admissible on pure-attention models (<= 16) with 0 sibling cross-bits
      (let-values (((ok-att? _s2 tot2 _b2 xb2)
                    (mtl-graph-build-mcone-tree-plan 42 '((1 2) (3 4) (5 6) (7 8)) 43 512 #f)))
        (check ok-att? => #t)
        (check tot2 => 9)
        (check xb2 => 0))
      ;; HTTP mcone_tree_probe action: admitted when xb=0, ro-mode=2, lineage conserved
      (let ((tree-req (hash ("session_id" "sess-mcone-tree")
                            ("whitebox_thinking"
                              (hash ("action" "mcone_tree_probe")
                                    ("branch_token_lists" '((10 11) (20 21) (30 31)))
                                    ("unit_wave_ms" 19.11))))))
        (let-values (((h txt fin w r s m)
                      (execute-http-whitebox-thinking-request!
                        tree-req
                        mcone-tree-fn: (lambda (bls)
                                         (check (length bls) => 3)
                                         (values 0 7 2 0 '((1 2) (3 4) (5 6))
                                                 '(100 101 102 201 202 301 302)
                                                 '(1.0 2.0 3.1 2.2 5.4 1.8 2.9)
                                                 1 33.4 43 43)))))
          (check h => #t)
          (check txt => "202")
          (check fin => "mcone_tree_single_wave_ok")
          (check w => 1)
          (check r => 0)
          (check (> s 0) => #t)
          (check (hash-ref m "tree_masked") => #t)
          (check (hash-ref m "gdn_ro_mode") => 2)
          (check (hash-ref m "sibling_cross_bits") => 0)
          (check (hash-ref m "lineage_conserved") => #t)))
      ;; Fail-closed HTTP rejection if sibling_cross_bits > 0
      (let ((bad-tree-req (hash ("session_id" "sess-mcone-tree")
                                ("whitebox_thinking"
                                  (hash ("action" "mcone_tree_probe")
                                        ("branch_token_lists" '((10 11) (20 21))))))))
        (let-values (((h2 _t2 fin2 _w2 _r2 _s2 m2)
                      (execute-http-whitebox-thinking-request!
                        bad-tree-req
                        mcone-tree-fn: (lambda (_bls)
                                         (values 0 5 2 2 '((1 2) (3 4))
                                                 '(1 2 3 4 5) '(1.0 1.0 1.0 1.0 1.0)
                                                 0 30.0 43 43)))))
          (check h2 => #t)
          (check fin2 => "mcone_tree_probe_failed")
          (check (hash-ref m2 "admitted") => #f))))

    (test-case "HTTP mcone_tree_promote and mcone_forest_probe enforce lockstep advance and wide-forest chunking"
      ;; Admitted non-contiguous Branch 2 promotion (`post_promote_pos == pre + committed_len`)
      (let ((prom-req (hash ("session_id" "sess-mcone-promote")
                            ("whitebox_thinking"
                              (hash ("action" "mcone_tree_promote")
                                    ("branch_token_lists" '((10 11) (20 21) (30 31)))
                                    ("select_branch_index" 2)
                                    ("unit_wave_ms" 19.11))))))
        (let-values (((h txt fin w r _s m)
                      (execute-http-whitebox-thinking-request!
                        prom-req
                        mcone-promote-fn: (lambda (bls sel)
                                            (check (length bls) => 3)
                                            (check sel => 2)
                                            (values 0 7 2 0 2 3 #t 902
                                                    '((1 2) (3 4) (5 6))
                                                    '(100 101 102 201 202 301 902)
                                                    '(1.0 2.0 3.1 2.2 4.1 2.8 6.4)
                                                    42.0 3.2 43 46)))))
          (check h => #t)
          (check txt => "902")
          (check fin => "mcone_tree_promoted_ok")
          (check w => 1)
          (check r => 0)
          (check (hash-ref m "promoted") => #t)
          (check (hash-ref m "winning_branch_index") => 2)
          (check (hash-ref m "committed_len") => 3)
          (check (hash-ref m "needs_compact") => #t)
          (check (hash-ref m "lockstep_advanced") => #t)))
      ;; Fail-closed out-of-range select_branch_index
      (let ((bad-sel (hash ("session_id" "sess-mcone-promote")
                           ("whitebox_thinking"
                             (hash ("action" "mcone_tree_promote")
                                   ("branch_token_lists" '((10 11) (20 21)))
                                   ("select_branch_index" 5))))))
        (let-values (((hb _tb finb _wb _rb _sb mb)
                      (execute-http-whitebox-thinking-request! bad-sel)))
          (check hb => #t)
          (check finb => "invalid_select_branch_index")
          (check (hash-ref mb "admitted") => #f)))
      ;; Admitted 6-branch 2-chunk wide Hybrid-GDN forest probe
      (let ((for-req (hash ("session_id" "sess-mcone-forest")
                           ("whitebox_thinking"
                             (hash ("action" "mcone_forest_probe")
                                   ("branch_token_lists"
                                     '((1 2) (3 4) (5 6) (7 8) (9 10) (11 12)))
                                   ("unit_wave_ms" 19.11))))))
        (let-values (((hf txtf finf wf rf _sf mf)
                      (execute-http-whitebox-thinking-request!
                        for-req
                        mcone-forest-fn: (lambda (bls)
                                           (check (length bls) => 6)
                                           (values 0 2 7 2 0
                                                   '((0 102 3.1 (101 102) (2.1 3.1))
                                                     (1 202 4.2 (201 202) (2.2 4.2))
                                                     (2 302 2.9 (301 302) (1.9 2.9))
                                                     (3 402 6.8 (401 402) (3.0 6.8))
                                                     (4 502 3.5 (501 502) (2.0 3.5))
                                                     (5 602 2.4 (601 602) (1.5 2.4)))
                                                   3 84.0 43 43)))))
          (check hf => #t)
          (check txtf => "402")
          (check finf => "mcone_forest_chunked_ok")
          (check wf => 2)
          (check rf => 0)
          (check (hash-ref mf "chunked_forest") => #t)
          (check (hash-ref mf "chunk_count") => 2)
          (check (hash-ref mf "max_chunk_nodes") => 7)
          (check (hash-ref mf "min_gdn_ro_mode") => 2)
          (check (hash-ref mf "total_cross_bits") => 0)
          (check (hash-ref mf "covered_branches") => 6)
          (check (hash-ref mf "lineage_conserved") => #t))))

    (test-case "HTTP mcone_forest_promote and mcone_beam_rollout enforce fast-path, digest chain, and fail-closed rollback"
      ;; 1. Admitted wide 6-branch fast-path forest promotion (winner in final chunk -> 0 extra forward waves)
      (let ((fp-req (hash ("session_id" "sess-forest-promote")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_forest_promote")
                                  ("branch_token_lists"
                                    '((1 2) (3 4) (5 6) (7 8) (9 10) (11 12)))
                                  ("select_branch_index" 4)
                                  ("unit_wave_ms" 19.11))))))
        (let-values (((h txt fin w r _s m)
                      (execute-http-whitebox-thinking-request!
                        fp-req
                        mcone-forest-promote-fn:
                          (lambda (bls sel)
                            (check (length bls) => 6)
                            (check sel => 4)
                            (values 0 2 7 2 0 4 1 #t 0 3 502
                                    '((0 102 3.1 (101 102) (2.1 3.1) 0 0)
                                      (1 202 4.2 (201 202) (2.2 4.2) 0 1)
                                      (2 302 2.9 (301 302) (1.9 2.9) 0 2)
                                      (3 402 4.8 (401 402) (3.0 4.8) 1 0)
                                      (4 502 6.5 (501 502) (2.5 6.5) 1 1)
                                      (5 602 2.4 (601 602) (1.5 2.4) 1 2))
                                    96.0 2.8 23 26 255 "lean-dig-fp")))))
          (check h => #t)
          (check txt => "502")
          (check fin => "mcone_forest_promoted_ok")
          (check w => 2)
          (check r => 0)
          (check (hash-ref m "admitted") => #t)
          (check (hash-ref m "fast_path") => #t)
          (check (hash-ref m "extra_forward_waves") => 0)
          (check (hash-ref m "cert_mask") => 255)
          (check (hash-ref m "lockstep_advanced") => #t)))
      ;; 2. Admitted 2-round certified beam-tree rollout (`pos: 23 -> 29`, 2 chained digests)
      (let ((br-req (hash ("session_id" "sess-beam-rollout")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_beam_rollout")
                                  ("rounds"
                                    (list (hash ("branch_token_lists" '((10 11) (20 21) (30 31)))
                                                ("select_branch_index" 2))
                                          (hash ("branch_token_lists" '((40 41) (50 51) (60 61)))
                                                ("select_branch_index" 1))))
                                  ("unit_wave_ms" 19.11))))))
        (let-values (((hb txtb finb wb rb _sb mb)
                      (execute-http-whitebox-thinking-request!
                        br-req
                        mcone-beam-rollout-fn:
                          (lambda (specs)
                            (check (length specs) => 2)
                            (values 0 2 2 23 29 6 777 #f
                                    '("lean-dig-r0" "lean-dig-r1")
                                    (list (hash ("round" 0) ("post_pos" 26))
                                          (hash ("round" 1) ("post_pos" 29)))
                                    110.0)))))
          (check hb => #t)
          (check txtb => "777")
          (check finb => "mcone_beam_rollout_ok")
          (check wb => 2)
          (check rb => 0)
          (check (hash-ref mb "admitted") => #t)
          (check (hash-ref mb "certified_rounds") => 2)
          (check (hash-ref mb "rolled_back") => #f)
          (check (hash-ref mb "lockstep_monotonic") => #t)
          (check (length (hash-ref mb "digest_chain")) => 2)))
      ;; 3. Fail-closed rollback when a round fails
      (let ((rb-req (hash ("session_id" "sess-beam-rollback")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_beam_rollout")
                                  ("rounds" (list (hash ("branch_token_lists" '((10 11) (20 21))))
                                                  (hash ("branch_token_lists" '((30 31) (40 41)))))))))))
        (let-values (((hr _tr finr _wr _rr _sr mr)
                      (execute-http-whitebox-thinking-request!
                        rb-req
                        mcone-beam-rollout-fn:
                          (lambda (_specs)
                            (values -7 1 1 23 26 3 202 #t '("lean-dig-r0") '() 60.0)))))
          (check hr => #t)
          (check finr => "mcone_beam_rollout_rolled_back")
          (check (hash-ref mr "admitted") => #f)
          (check (hash-ref mr "rolled_back") => #t)
          (check (hash-ref mr "final_pos") => 26))))

    (test-case "HTTP mcone_autonomous_search drives self-expanding Top-K beam search with bounded repulsion and atomic rollback"
      ;; 1. Admitted 2-round autonomous search with 1 bounded repulsion & 0 prompt bloat
      (let ((auto-req (hash ("session_id" "sess-auto-search")
                            ("whitebox_thinking"
                              (hash ("action" "mcone_autonomous_search")
                                    ("rounds" 2)
                                    ("beam_width" 6)
                                    ("lookahead_depth" 1)
                                    ("max_repulsions" 2)
                                    ("repulsion_alpha" 1.5)
                                    ("unit_wave_ms" 19.11))))))
        (let-values (((h txt fin w r _s m)
                      (execute-http-whitebox-thinking-request!
                        auto-req
                        mcone-autonomous-search-fn:
                          (lambda (nr bw depth mrep alpha)
                            (check nr => 2)
                            (check bw => 6)
                            (check depth => 1)
                            (check mrep => 2)
                            (check alpha => 1.5)
                            (values 0 2 2 23 29 6 '(10 11 12 13 14 15) 777 1 0 #f
                                    '("lean-auto-r0" "lean-auto-r1")
                                    (list (hash ("round" 0) ("repulsed" #f))
                                          (hash ("round" 1) ("repulsed" #t)))
                                    135.0)))))
          (check h => #t)
          (check txt => "777")
          (check fin => "mcone_autonomous_search_ok")
          (check w => 2)
          (check r => 0)
          (check (hash-ref m "admitted") => #t)
          (check (hash-ref m "autonomous_search") => #t)
          (check (hash-ref m "repulsions_used") => 1)
          (check (hash-ref m "added_prompt_tokens") => 0)
          (check (hash-ref m "lockstep_monotonic") => #t)
          (check (length (hash-ref m "digest_chain")) => 2)))
      ;; 2. Fail-closed parameter rejection (beam_width < 2)
      (let ((bad-req (hash ("session_id" "sess-auto-bad")
                           ("whitebox_thinking"
                             (hash ("action" "mcone_autonomous_search")
                                   ("rounds" 2) ("beam_width" 1))))))
        (let-values (((hb _tb finb wb _rb _sb mb)
                      (execute-http-whitebox-thinking-request! bad-req)))
          (check hb => #t)
          (check finb => "invalid_autonomous_search_params")
          (check wb => 0)
          (check (hash-ref mb "admitted") => #f)))
      ;; 3. Fail-closed rollback when autonomous round fails certification
      (let ((rb-req (hash ("session_id" "sess-auto-rb")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_autonomous_search")
                                  ("rounds" 2) ("beam_width" 4))))))
        (let-values (((hr _tr finr _wr _rr _sr mr)
                      (execute-http-whitebox-thinking-request!
                        rb-req
                        mcone-autonomous-search-fn:
                          (lambda (_nr _bw _d _mr _a)
                            (values -7 1 1 23 25 2 '(10 11) 12 0 0 #t
                                    '("lean-auto-r0") '() 70.0)))))
          (check hr => #t)
          (check finr => "mcone_autonomous_search_rolled_back")
          (check (hash-ref mr "admitted") => #f)
          (check (hash-ref mr "rolled_back") => #t)
          (check (hash-ref mr "final_pos") => 25))))

    (test-case "HTTP mcone_zero_seed_search drives zero-seed multi-root frontier forwarding and atomic rollback"
      ;; 1. Admitted warm-entry 2-round zero-seed search (0 seed waves, 8/8 roots, 0 prompt bloat)
      (let ((zs-req (hash ("session_id" "sess-zseed-search")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_zero_seed_search")
                                  ("rounds" 2)
                                  ("beam_width" 8)
                                  ("max_repulsions" 2)
                                  ("repulsion_alpha" 1.5)
                                  ("allow_warm_entry" #t)
                                  ("unit_wave_ms" 20.17))))))
        (let-values (((h txt fin w r _s m)
                      (execute-http-whitebox-thinking-request!
                        zs-req
                        mcone-zero-seed-search-fn:
                          (lambda (nr bw mrep alpha awarm?)
                            (check nr => 2)
                            (check bw => 8)
                            (check mrep => 2)
                            (check alpha => 1.5)
                            (check awarm? => #t)
                            (values 0 2 2 #t 0 0 0 23 25 2 '(198 8160) 579 0 0 #f
                                    '("lean-zs-r0" "lean-zs-r1")
                                    (list (hash ("round" 0) ("seed_waves" 0))
                                          (hash ("round" 1) ("seed_waves" 0)))
                                    108.0)))))
          (check h => #t)
          (check txt => "579")
          (check fin => "mcone_zero_seed_search_ok")
          (check w => 2)
          (check r => 0)
          (check (hash-ref m "admitted") => #t)
          (check (hash-ref m "zero_seed_multi_root") => #t)
          (check (hash-ref m "warm_entry") => #t)
          (check (hash-ref m "total_seed_waves") => 0)
          (check (hash-ref m "forwarded_seed_waves") => 0)
          (check (hash-ref m "added_prompt_tokens") => 0)
          (check (hash-ref m "lockstep_monotonic") => #t)
          (check (length (hash-ref m "digest_chain")) => 2)))
      ;; 2. Fail-closed parameter rejection (beam_width < 2)
      (let ((bad-req (hash ("session_id" "sess-zseed-bad")
                           ("whitebox_thinking"
                             (hash ("action" "mcone_zero_seed_search")
                                   ("rounds" 2) ("beam_width" 1))))))
        (let-values (((hb _tb finb wb _rb _sb mb)
                      (execute-http-whitebox-thinking-request! bad-req)))
          (check hb => #t)
          (check finb => "invalid_zero_seed_search_params")
          (check wb => 0)
          (check (hash-ref mb "admitted") => #f)))
      ;; 3. Fail-closed rollback when a round fails certification
      (let ((rb-req (hash ("session_id" "sess-zseed-rb")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_zero_seed_search")
                                  ("rounds" 2) ("beam_width" 8))))))
        (let-values (((hr _tr finr _wr _rr _sr mr)
                      (execute-http-whitebox-thinking-request!
                        rb-req
                        mcone-zero-seed-search-fn:
                          (lambda (_nr _bw _mr _a _w)
                            (values -7 1 1 #t 0 0 0 23 24 1 '(198) 8160 0 0 #t
                                    '("lean-zs-r0") '() 55.0)))))
          (check hr => #t)
          (check finr => "mcone_zero_seed_search_rolled_back")
          (check (hash-ref mr "admitted") => #f)
          (check (hash-ref mr "rolled_back") => #t)
          (check (hash-ref mr "final_pos") => 24))))

    (test-case "HTTP mcone_speculative_multi_root enforces lazy checkpoint, PSO prewarm, dual-commit, and fail-closed rollback"
      ;; 1. Admitted warm 2-round K=4 depth-2 speculative search (2 hits -> 4 committed tokens, 0 blits, 0 seeds)
      (let ((sp-req (hash ("session_id" "sess-spec-mroot")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_speculative_multi_root")
                                  ("rounds" 2) ("root_width" 4)
                                  ("max_repulsions" 2) ("repulsion_alpha" 1.5)
                                  ("lazy_checkpoint" #t) ("prewarm_compaction" #t)
                                  ("unit_wave_ms" 20.17))))))
        (let-values (((h txt fin w r _s m)
                      (execute-http-whitebox-thinking-request!
                        sp-req
                        mcone-speculative-multi-root-fn:
                          (lambda (policy)
                            (check (.@ policy rounds) => 2)
                            (check (.@ policy root-width) => 4)
                            (check (.@ policy max-repulsions) => 2)
                            (check (.@ policy repulsion-alpha) => 1.5)
                            (check (.@ policy lazy-checkpoint?) => #t)
                            (check (.@ policy prewarm-compaction?) => #t)
                            (make-mcone-spec-search-outcome
                              0 2 2 #t #t 7 0 0 0 2 0 23 27 4 '(198 8160 579 310) 999 0 0 #f
                              '("lean-sp-r0" "lean-sp-r1")
                              (list (hash ("round" 0) ("spec_hit" #t) ("committed_len" 2))
                                    (hash ("round" 1) ("spec_hit" #t) ("committed_len" 2)))
                              91.0)))))
          (check h => #t)
          (check txt => "999")
          (check fin => "mcone_speculative_multi_root_ok")
          (check w => 2) (check r => 0)
          (check (hash-ref m "admitted") => #t)
          (check (hash-ref m "speculative_multi_root") => #t)
          (check (hash-ref m "neural_spine_resyncs") => 0)
          (check (hash-ref m "neural_spine_fork_proposals") => 0)
          (check (hash-ref m "lazy_checkpoint") => #t)
          (check (hash-ref m "prewarmed_pso_count") => 7)
          (check (hash-ref m "healthy_inter_blits") => 0)
          (check (hash-ref m "spec_hits") => 2)
          (check (hash-ref m "total_committed_tokens") => 4)
          (check (hash-ref m "lockstep_monotonic") => #t)
          (check (length (hash-ref m "digest_chain")) => 2)))
      ;; 2. Fail-closed parameter rejection (root_width < 2)
      (let ((bad-req (hash ("session_id" "sess-spec-bad")
                           ("whitebox_thinking"
                             (hash ("action" "mcone_speculative_multi_root")
                                   ("rounds" 2) ("root_width" 1))))))
        (let-values (((hb _tb finb wb _rb _sb mb)
                      (execute-http-whitebox-thinking-request! bad-req)))
          (check hb => #t)
          (check finb => "invalid_speculative_multi_root_params")
          (check wb => 0)
          (check (hash-ref mb "admitted") => #f)))
      ;; 3. Fail-closed rollback when a round fails
      (let ((rb-req (hash ("session_id" "sess-spec-rb")
                          ("whitebox_thinking"
                            (hash ("action" "mcone_speculative_multi_root")
                                  ("rounds" 2) ("root_width" 4))))))
        (let-values (((hr _tr finr _wr _rr _sr mr)
                      (execute-http-whitebox-thinking-request!
                        rb-req
                        mcone-speculative-multi-root-fn:
                          (lambda (_policy)
                            (make-mcone-spec-search-outcome
                              -7 1 1 #t #t 7 0 0 0 1 0 23 23 0 '() 198 0 0 #t
                              '("lean-sp-r0") '() 48.0)))))
          (check hr => #t)
          (check finr => "mcone_speculative_multi_root_rolled_back")
          (check (hash-ref mr "admitted") => #f)
          (check (hash-ref mr "rolled_back") => #t)
          (check (hash-ref mr "final_pos") => 23))))))
