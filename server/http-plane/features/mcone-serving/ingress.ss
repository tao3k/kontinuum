;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/mcone-serving/ingress
;;; Feature:   `(http-plane +mcone-serving)` — Online Serving Ingress for
;;;            Automatic Self-Checked `L0` Distillation, `DRed` Anti-Zombie
;;;            Epoch Retraction, UMA Task-Circuit Compilation, Bounded
;;;            Orthogonal Dead-Basin Repulsion & `M-Cone` Tree/Neural-Spine Search
;;;            via `prefix-in` on `Models.MtlGraph` (`< 350 LOC`, zero bypass imports).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler
        :tao3k/kontinuum/runtime/edvm/l0-motif-distiller
        (prefix-in :tao3k/kontinuum/models/mtl-graph/interface mg.)
        :tao3k/kontinuum/server/wire/http-json
        "./func.ss"
        "./mcone-actions.ss")

(export
  whitebox-thinking-ingress-metrics
  reset-whitebox-thinking-ingress-metrics!
  whitebox-thinking-session-distiller
  reset-whitebox-thinking-sessions!
  whitebox-thinking-request-enabled?
  probe-http-whitebox-thinking-zero-gpu-ready?
  execute-http-whitebox-thinking-request!
  try-serve-openai-whitebox-thinking-request!
  reset-http-mcone-streams!)

(declare (block) (standard-bindings) (extended-bindings))

(def +wti-max-risk-mnats+ 105)
(def +wti-max-retries+     4)
(def +wti-max-mcone-width+ 16)

(def %wti-telemetry-sink
  (make-still-telemetry-sink
    7 '(wti-l0-hits wti-l0-cache-hits wti-l0-fallbacks wti-dred-retracts
        wti-uma-admissions wti-repulsion-escapes wti-mcone-probes)))

(def (%wti-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 7) (fx> delta 0))
    (telemetry-sink-record-slot! %wti-telemetry-sink slot delta))
  (void))

(def (%wti-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %wti-telemetry-sink slot))) s))

(def (reset-whitebox-thinking-ingress-metrics!) => :void
  (telemetry-sink-reset! %wti-telemetry-sink) (void))

(def (whitebox-thinking-ingress-metrics) => :list
  (list (cons 'l0-shortcircuit-hits    (%wti-tel-ref 0))
        (cons 'l0-cache-hits           (%wti-tel-ref 1))
        (cons 'l0-neural-fallbacks     (%wti-tel-ref 2))
        (cons 'dred-retractions        (%wti-tel-ref 3))
        (cons 'uma-circuit-admissions  (%wti-tel-ref 4))
        (cons 'bounded-repulsions      (%wti-tel-ref 5))
        (cons 'mcone-single-wave-probes (%wti-tel-ref 6))))

(def %wti-session-box (make-atomic-box '()))

(def (reset-whitebox-thinking-sessions!) => :void
  (atomic-box-set! %wti-session-box '()) (void))

(def (whitebox-thinking-session-distiller (sid : :string)) => edvm-l0-distiller
  (let* ((alist (atomic-box-ref %wti-session-box (memory-order acquire)))
         (hit   (assoc sid alist)))
    (if hit
      (:- (cdr hit) edvm-l0-distiller)
      (let ((fresh (create-edvm-l0-distiller dred-epoch: 1 max-entries: 1024)))
        (atomic-box-update! %wti-session-box
          (lambda (cur) (if (assoc sid cur) cur (cons (cons sid fresh) cur))))
        (:- (cdr (assoc sid (atomic-box-ref %wti-session-box (memory-order acquire))))
            edvm-l0-distiller)))))

(def (%extract-prompt-text req-obj pl) => :string
  (let ((p1 (mcone-srv-ref pl "prompt"))
        (p2 (mcone-srv-ref req-obj "prompt")))
    (cond
     ((string? p1) p1)
     ((string? p2) p2)
     (else
      (let ((msgs (mcone-srv-ref req-obj "messages")))
        (if (and (list? msgs) (pair? msgs))
          (:- (let lp ((xs (reverse msgs)))
                (if (null? xs) ""
                  (let ((m (car xs)))
                    (if (and (hash-table? m) (string? (mcone-srv-ref m "content")))
                      (mcone-srv-ref m "content")
                      (lp (cdr xs))))))
              :string)
          ""))))))

(def (%whitebox-payload req-obj)
  (cond
   ((not (hash-table? req-obj)) #f)
   ((hash-table? (mcone-srv-ref req-obj "whitebox_thinking")) (mcone-srv-ref req-obj "whitebox_thinking"))
   ((eq? (mcone-srv-ref req-obj "auto_l0_distill") #t) (hash ("action" "l0_distill")))
   (else #f)))

(def (whitebox-thinking-request-enabled? req-obj) => :boolean
  (if (%whitebox-payload req-obj) #t #f))

(def (probe-http-whitebox-thinking-zero-gpu-ready? req-obj) => :boolean
  (let ((pl (%whitebox-payload req-obj)))
    (if (not pl)
      #f
      (let ((act (mcone-srv-str (mcone-srv-ref pl "action") "l0_distill")))
        (cond
         ((or (string=? act "retract_epoch") (string=? act "compile_uma_circuit")) #t)
         ((or (string=? act "l0_distill") (string=? act "solve"))
          (let* ((sid  (mcone-srv-str (or (mcone-srv-ref pl "session_id") (mcone-srv-ref req-obj "session_id")) "default-whitebox"))
                 (dist (let ((hit (assoc sid (atomic-box-ref %wti-session-box))))
                         (and hit (cdr hit))))
                 (ptxt (%extract-prompt-text req-obj pl)))
            (if (and dist (edvm-l0-distiller-lookup dist ptxt))
              #t
              (fx> (string-length ptxt) 0))))
         (else #f))))))

(def (%compile-inline-or-sediment-uma pl)
  (let ((spath (mcone-srv-ref pl "sediment_path"))
        (ubud  (mcone-srv-flo (mcone-srv-ref pl "uma_budget_mib") 4608.0))
        (mtgt  (mcone-srv-flo (mcone-srv-ref pl "mass_target") 0.90))
        (alp   (mcone-srv-flo (mcone-srv-ref pl "repulsion_alpha") 1.5))
        (bw    (mcone-srv-fx  (mcone-srv-ref pl "mcone_batch_width") 8)))
    (if (and (string? spath) (fx> (string-length spath) 0))
      (mg.mtl-graph-session-compile-uma-circuit
        spath (mcone-srv-flo (mcone-srv-ref pl "full_mib") 22528.0)
        (mcone-srv-flo (mcone-srv-ref pl "spine_frac") 0.14)
        uma-budget-mib: ubud mass-target: mtgt repulsion-alpha: alp mcone-batch-width: bw)
      (let* ((raw-h (mcone-srv-ref pl "layer_histograms"))
             (lvec  (if (and (list? raw-h) (pair? raw-h))
                      (list->vector raw-h)
                      (vector '((0 . 80) (1 . 15) (2 . 5)))))
             (ne    (fxmax 1 (mcone-srv-fx (mcone-srv-ref pl "n_experts") 128)))
             (sm    (mcone-srv-flo (mcone-srv-ref pl "spine_mib") 2200.0))
             (q4m   (mcone-srv-flo (mcone-srv-ref pl "q4_expert_mib") 2.5))
             (q2m   (mcone-srv-flo (mcone-srv-ref pl "q2_expert_mib") 1.25))
             (plan  (edvm-compile-intent-task-circuit
                      lvec ne sm q4m q2m uma-budget-mib: ubud mass-target: mtgt))
             (cfg   (edvm-synthesize-whitebox-dynamic-config
                      plan repulsion-alpha: alp mcone-batch-width: bw)))
        (values plan cfg)))))

(def (execute-http-whitebox-thinking-request!
       req-obj
       live-session: (sess-in #f)
       mcone-eval-fn: (mcone-fn #f)
       mcone-tree-fn: (mcone-tree-fn #f)
       mcone-promote-fn: (mcone-promote-fn #f)
       mcone-forest-fn: (mcone-forest-fn #f)
       mcone-forest-promote-fn: (mcone-forest-promote-fn #f)
       mcone-beam-rollout-fn: (mcone-beam-rollout-fn #f)
       mcone-autonomous-search-fn: (mcone-auto-fn #f)
       mcone-zero-seed-search-fn: (mcone-zs-fn #f)
       mcone-speculative-multi-root-fn: (mcone-spec-fn #f)
       repulsion-fn: (repel-fn #f))
  (let ((pl   (%whitebox-payload req-obj))
        (sess (mg.unwrap-mtl-graph-session sess-in)))
    (if (not pl)
      (values #f "" "not_enabled" 0 0 0 (hash))
      (let* ((sid  (mcone-srv-str (or (mcone-srv-ref pl "session_id") (mcone-srv-ref req-obj "session_id")) "default-whitebox"))
             (act  (mcone-srv-str (mcone-srv-ref pl "action") "l0_distill"))
             (dist (whitebox-thinking-session-distiller sid))
             (meta (hash ("session_id" sid) ("action" act)
                         ("live_dred_epoch" (edvm-l0-distiller-live-dred-epoch dist)))))
        (cond
         ((string=? act "retract_epoch")
          (let ((nep (edvm-l0-distiller-retract-epoch! dist)))
            (%wti-tel! 3 1)
            (mcone-srv-put*! meta `(("new_dred_epoch" . ,nep) ("gpu_wakes" . 0)
                                    ("risk_mnats" . 0) ("zombies_possible" . 0)))
            (values #t "epoch_retracted" "retracted" 0 0 65536 meta)))

         ((string=? act "compile_uma_circuit")
          (let-values (((plan cfg) (%compile-inline-or-sediment-uma pl)))
            (let* ((act-mib (whitebox-task-circuit-plan-active-resident-mib plan))
                   (bud-mib (whitebox-task-circuit-plan-uma-budget-mib plan))
                   (base-ev (whitebox-task-circuit-plan-base-core-evicted plan))
                   (fit?    (whitebox-task-circuit-plan-admissible? plan))
                   (adm?    (and fit? (fl<= act-mib bud-mib) (fx= base-ev 0))))
              (when adm? (%wti-tel! 4 1))
              (mcone-srv-put*! meta `(("admitted" . ,adm?)
                                      ("active_circuit_mib" . ,act-mib)
                                      ("host_uma_budget_mib" . ,bud-mib)
                                      ("base_core_evictions" . ,base-ev)
                                      ("compression_ratio" . ,(whitebox-task-circuit-plan-ram-collapse-ratio plan))
                                      ("mean_hot_experts" . ,(whitebox-task-circuit-plan-mean-hot-experts plan))
                                      ("mean_cold_cached" . ,(whitebox-task-circuit-plan-mean-cold-cached plan))
                                      ("dynamic_config_active" . ,(not (not cfg)))
                                      ("gpu_wakes" . 0) ("risk_mnats" . 0)))
              (values #t
                      (if adm? "uma_task_circuit_admitted" "uma_task_circuit_rejected")
                      (if adm? "stop" "uma_budget_exceeded")
                      0 0 (if adm? 65536 0) meta))))

         ((or (string=? act "l0_distill") (string=? act "solve"))
          (let ((ptxt (%extract-prompt-text req-obj pl))
                (pfx  (mcone-srv-str (mcone-srv-ref pl "prefix_template") "FINAL_ANSWER: ")))
            (let-values (((em cached?) (edvm-l0-distiller-resolve-or-distill! dist ptxt prefix-template: pfx)))
              (if (whitebox-l0-dfa-emission? em)
                (begin
                  (%wti-tel! 0 1)
                  (when cached? (%wti-tel! 1 1))
                  (mcone-srv-put*! meta `(("l0_hit" . #t) ("cache_hit" . ,cached?)
                                          ("motif_tag" . ,(symbol->string (whitebox-l0-dfa-emission-motif-tag em)))
                                          ("dfa_bound" . ,(whitebox-l0-dfa-emission-dfa-bound? em))
                                          ("gpu_wakes" . 0) ("risk_mnats" . 0)))
                  (values #t (whitebox-l0-dfa-emission-dfa-forced-text em)
                          "zero_gpu_l0_crystal" 0 0 65536 meta))
                (begin
                  (%wti-tel! 2 1)
                  (mcone-srv-put*! meta '(("l0_hit" . #f) ("fallback_to_neural" . #t)
                                          ("state_mutated" . #f) ("gpu_wakes" . 0)))
                  (values #f "" "l0_miss_neural_fallback" 0 0 0 meta))))))

         ((string=? act "bounded_repulsion")
          (let* ((max-r  (fxmax 1 (fxmin +wti-max-retries+ (mcone-srv-fx (mcone-srv-ref pl "max_retries") 3))))
                 (a0     (flmax 1.0 (flmin 2.5 (mcone-srv-flo (mcone-srv-ref pl "base_alpha") 1.5))))
                 (risk-m (mcone-srv-fx (mcone-srv-ref pl "conformal_risk_mnats") 18))
                 (dfa?   (not (eq? (mcone-srv-ref pl "dfa_bound") #f))))
            (let-values (((g-ok? _rk g-reason)
                          (edvm-evaluate-compound-thinking-gate #t #f #f dfa? 0 risk-m)))
              (cond
               ((or (not g-ok?) (fx> risk-m +wti-max-risk-mnats+))
                (mcone-srv-put*! meta `(("admitted" . #f) ("gate_reason" . ,(symbol->string g-reason))
                                        ("risk_mnats" . ,risk-m) ("gpu_wakes" . 0)))
                (values #t "" "conformal_risk_rejected" 0 risk-m 0 meta))
               ((procedure? repel-fn)
                (let-values (((esc? retries alpha-used out-txt pre-p post-p rpos)
                              (repel-fn max-r a0)))
                  (when esc? (%wti-tel! 5 1))
                  (mcone-srv-put*! meta `(("admitted" . ,esc?) ("retries_used" . ,retries)
                                          ("max_retries" . ,max-r) ("alpha_used" . ,alpha-used)
                                          ("extra_prompt_toks" . 0) ("restored_pos" . ,rpos)
                                          ("pre_proj" . ,pre-p) ("post_proj" . ,post-p)
                                          ("risk_mnats" . ,risk-m) ("gpu_wakes" . ,retries)))
                  (values #t out-txt (if esc? "repulsion_escaped" "repulsion_budget_exhausted")
                          retries risk-m (if esc? 32768 0) meta)))
               (else
                (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "no_repulsion_session_mounted")))
                (values #t "" "session_unmounted" 0 0 0 meta))))))

         ((string=? act "mcone_probe")
          (let* ((cands  (let ((c (mcone-srv-ref pl "candidate_tokens"))) (if (list? c) c '())))
                 (B      (length cands))
                 (t-unit (mcone-srv-flo (mcone-srv-ref pl "unit_wave_ms") 22.62)))
            (cond
             ((not (and (fx>= B 2) (fx<= B +wti-max-mcone-width+)))
              (mcone-srv-put*! meta `(("admitted" . #f) ("batch_width" . ,B) ("reason" . "invalid_mcone_width")))
              (values #t "" "invalid_mcone_width" 0 0 0 meta))
             ((or (procedure? mcone-fn) (mg.mtl-graph-session-admitted? sess-in))
              (let-values (((rc ptoks tvals bi wms pre-p post-p)
                            (if (procedure? mcone-fn)
                              (mcone-fn cands)
                              (mg.mtl-graph-session-eval-mcone-batch!
                                sess (mcone-srv-fx (mcone-srv-ref pl "slot_id") 0)
                                (mcone-srv-fx (mcone-srv-ref pl "unified_floor") 1) cands))))
                (let-values (((dom? gain)
                              (edvm-plan-single-wave-batch-leverage B t-unit (flmax 0.001 wms))))
                  (let ((lin-ok? (and (fx= rc 0) (fx= pre-p post-p))))
                    (when lin-ok? (%wti-tel! 6 1))
                    (mcone-srv-put*! meta `(("admitted" . ,lin-ok?) ("batch_width" . ,B)
                                            ("gpu_wakes" . 1) ("wave_ms" . ,wms)
                                            ("single_wave_dominates" . ,dom?)
                                            ("effective_speedup" . ,gain)
                                            ("best_branch_index" . ,bi)
                                            ("predicted_tokens" . ,ptoks)
                                            ("top_logits" . ,tvals)
                                            ("pre_probe_pos" . ,pre-p) ("post_probe_pos" . ,post-p)
                                            ("lineage_conserved" . ,(fx= pre-p post-p))))
                    (values #t
                            (if (and lin-ok? (fx>= bi 0) (fx< bi (length ptoks)))
                              (number->string (list-ref ptoks bi))
                              "")
                            (if lin-ok? "mcone_single_wave_ok" "mcone_probe_failed")
                            1 0 (if lin-ok? (fx* (fx- B 1) 16384) 0) meta)))))
             (else
              (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
              (values #t "" "session_unmounted" 0 0 0 meta)))))

         ((string=? act "mcone_tree_probe")
          (handle-http-mcone-tree-probe! pl meta sess-in mcone-tree-fn (lambda () (%wti-tel! 6 1))))
         ((string=? act "mcone_tree_promote")
          (handle-http-mcone-tree-promote! pl meta sess-in mcone-promote-fn (lambda () (%wti-tel! 6 1))))
         ((string=? act "mcone_forest_probe")
          (handle-http-mcone-forest-probe! pl meta sess-in mcone-forest-fn (lambda () (%wti-tel! 6 1))))
         ((string=? act "mcone_forest_promote")
          (handle-http-mcone-forest-promote! pl meta sess-in mcone-forest-promote-fn (lambda () (%wti-tel! 6 1))))
         ((string=? act "mcone_beam_rollout")
          (handle-http-mcone-beam-rollout! pl meta sess-in mcone-beam-rollout-fn (lambda () (%wti-tel! 6 1))))
         ((string=? act "mcone_autonomous_search")
          (handle-http-mcone-autonomous-search! pl meta sess-in mcone-auto-fn (lambda () (%wti-tel! 6 1))))
         ((string=? act "mcone_zero_seed_search")
          (handle-http-mcone-zero-seed-search! pl meta sess-in mcone-zs-fn (lambda () (%wti-tel! 6 1))))
         ((string=? act "mcone_speculative_multi_root")
          (handle-http-mcone-speculative-multi-root! pl meta sess-in mcone-spec-fn (lambda () (%wti-tel! 6 1))))

         (else
          (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "unknown_action")))
          (values #f "" "unknown_action" 0 0 0 meta)))))))

(def (try-serve-openai-whitebox-thinking-request!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean)
       (req-id : :string) (model-name : :string)
       zero-gpu-only?: (zero-gpu-only? : :boolean := #f)
       live-session: (sess #f)
       mcone-eval-fn: (mcone-fn #f)
       mcone-tree-fn: (mcone-tree-fn #f)
       mcone-promote-fn: (mcone-promote-fn #f)
       mcone-forest-fn: (mcone-forest-fn #f)
       mcone-forest-promote-fn: (mcone-forest-promote-fn #f)
       mcone-beam-rollout-fn: (mcone-beam-rollout-fn #f)
       mcone-autonomous-search-fn: (mcone-auto-fn #f)
       mcone-zero-seed-search-fn: (mcone-zs-fn #f)
       mcone-speculative-multi-root-fn: (mcone-spec-fn #f)
       repulsion-fn: (repel-fn #f)
       begin-sse-fn: (begin-sse-fn : :procedure := begin-sse-stream!)
       write-json-fn: (write-json-fn : :procedure := write-json-response!))
  => :boolean
  (if (not (whitebox-thinking-request-enabled? req-obj))
    #f
    (if (and zero-gpu-only? (not (probe-http-whitebox-thinking-zero-gpu-ready? req-obj)))
      #f
      (let-values (((handled? out-txt fin-reason wakes _risk _saved meta)
                    (execute-http-whitebox-thinking-request!
                      req-obj live-session: sess mcone-eval-fn: mcone-fn
                      mcone-tree-fn: mcone-tree-fn mcone-promote-fn: mcone-promote-fn
                      mcone-forest-fn: mcone-forest-fn
                      mcone-forest-promote-fn: mcone-forest-promote-fn
                      mcone-beam-rollout-fn: mcone-beam-rollout-fn
                      mcone-autonomous-search-fn: mcone-auto-fn
                      mcone-zero-seed-search-fn: mcone-zs-fn
                      mcone-speculative-multi-root-fn: mcone-spec-fn
                      repulsion-fn: repel-fn)))
        (if (or (not handled?) (and zero-gpu-only? (fx> wakes 0)))
          #f
          (begin
            (if stream?
              (let ((writer (begin-sse-fn resp)))
                (when (fx> (string-length out-txt) 0)
                  (write-sse-chunk! writer req-id out-txt model-name 0 is-chat?))
                (write-sse-meta-chunk!
                  writer req-id (string->symbol fin-reason)
                  (hash ("kontinuum_whitebox_thinking" meta))
                  model-name #f 0 is-chat?)
                (write-sse-done! writer))
              (let ((payload
                      (hash ("id" req-id)
                            ("object" (if is-chat? "chat.completion" "text_completion"))
                            ("created" (now-epoch-s))
                            ("model" model-name)
                            ("choices"
                              (list (if is-chat?
                                      (hash ("index" 0)
                                            ("message" (hash ("role" "assistant") ("content" out-txt)))
                                            ("finish_reason" fin-reason))
                                      (hash ("index" 0) ("text" out-txt) ("finish_reason" fin-reason)))))
                            ("kontinuum_whitebox_thinking" meta))))
                (write-json-fn resp OK payload)))
            #t))))))
