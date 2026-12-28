;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/whitebox-thinking-ingress
;;; Plane:     Server.HttpPlane (Pure-Scheme Online Serving Ingress for
;;;            Automatic Self-Checked `L0` Distillation, `DRed` Anti-Zombie
;;;            Epoch Retraction, UMA Task-Circuit Compilation, Bounded
;;;            Orthogonal Dead-Basin Repulsion, and Single-Wave `M-Cone`
;;;            Multi-Branch Probing; `< 360 LOC`, zero C/FFI, zero OS mutexes).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler
        :tao3k/kontinuum/runtime/edvm/l0-motif-distiller
        :tao3k/kontinuum/models/mtl-graph/session-lineage
        :tao3k/kontinuum/models/mtl-graph/whitebox-repulsion-session
        :tao3k/kontinuum/server/wire/http-json)

(export
  whitebox-thinking-ingress-metrics
  reset-whitebox-thinking-ingress-metrics!
  whitebox-thinking-session-distiller
  reset-whitebox-thinking-sessions!
  whitebox-thinking-request-enabled?
  probe-http-whitebox-thinking-zero-gpu-ready?
  execute-http-whitebox-thinking-request!
  try-serve-openai-whitebox-thinking-request!)

(declare (block) (standard-bindings) (extended-bindings))

(def +wti-max-risk-mnats+ 105)
(def +wti-max-retries+     4)
(def +wti-max-mcone-width+ 16)

;; 0=l0-hits 1=l0-cache-hits 2=l0-fallbacks 3=dred-retracts
;; 4=uma-admissions 5=repulsion-escapes 6=mcone-probes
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

;; Lock-free atomic copy-on-write registry: session-id -> edvm-l0-distiller.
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

(def (%hg tbl (k : :string) (default #f))
  (if (hash-table? tbl) (hash-ref tbl k default) default))

(def (%put*! ht kvs)
  (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) kvs))

(def (%str v (fb : :string)) => :string (if (string? v) v fb))
(def (%fx  v (fb : :fixnum)) => :fixnum (if (fixnum? v) v fb))
(def (%flo v (fb : :flonum)) => :flonum (if (real? v) (exact->inexact v) fb))

(def (%extract-prompt-text req-obj pl) => :string
  (let ((p1 (%hg pl "prompt"))
        (p2 (%hg req-obj "prompt")))
    (cond
     ((string? p1) p1)
     ((string? p2) p2)
     (else
      (let ((msgs (%hg req-obj "messages")))
        (if (and (list? msgs) (pair? msgs))
          (:- (let lp ((xs (reverse msgs)))
                (if (null? xs) ""
                  (let ((m (car xs)))
                    (if (and (hash-table? m) (string? (%hg m "content")))
                      (%hg m "content")
                      (lp (cdr xs))))))
              :string)
          ""))))))

(def (%whitebox-payload req-obj)
  (cond
   ((not (hash-table? req-obj)) #f)
   ((hash-table? (%hg req-obj "whitebox_thinking")) (%hg req-obj "whitebox_thinking"))
   ((eq? (%hg req-obj "auto_l0_distill") #t) (hash ("action" "l0_distill")))
   (else #f)))

(def (whitebox-thinking-request-enabled? req-obj) => :boolean
  (if (%whitebox-payload req-obj) #t #f))

;; Strictly non-mutating zero-GPU readiness probe for memory-pressure rescue.
(def (probe-http-whitebox-thinking-zero-gpu-ready? req-obj) => :boolean
  (let ((pl (%whitebox-payload req-obj)))
    (if (not pl)
      #f
      (let ((act (%str (%hg pl "action") "l0_distill")))
        (cond
         ((or (string=? act "retract_epoch") (string=? act "compile_uma_circuit")) #t)
         ((or (string=? act "l0_distill") (string=? act "solve"))
          (let* ((sid  (%str (or (%hg pl "session_id") (%hg req-obj "session_id")) "default-whitebox"))
                 (dist (let ((hit (assoc sid (atomic-box-ref %wti-session-box))))
                         (and hit (cdr hit))))
                 (ptxt (%extract-prompt-text req-obj pl)))
            (if (and dist (edvm-l0-distiller-lookup dist ptxt))
              #t
              (fx> (string-length ptxt) 0))))
         (else #f))))))

(def (%compile-inline-or-sediment-uma pl)
  (let ((spath (%hg pl "sediment_path"))
        (ubud  (%flo (%hg pl "uma_budget_mib") 4608.0))
        (mtgt  (%flo (%hg pl "mass_target") 0.90))
        (alp   (%flo (%hg pl "repulsion_alpha") 1.5))
        (bw    (%fx  (%hg pl "mcone_batch_width") 8)))
    (if (and (string? spath) (fx> (string-length spath) 0))
      (mtl-graph-session-compile-uma-circuit
        spath (%flo (%hg pl "full_mib") 22528.0) (%flo (%hg pl "spine_frac") 0.14)
        uma-budget-mib: ubud mass-target: mtgt repulsion-alpha: alp mcone-batch-width: bw)
      (let* ((raw-h (%hg pl "layer_histograms"))
             (lvec  (if (and (list? raw-h) (pair? raw-h))
                      (list->vector raw-h)
                      (vector '((0 . 80) (1 . 15) (2 . 5)))))
             (ne    (fxmax 1 (%fx (%hg pl "n_experts") 128)))
             (sm    (%flo (%hg pl "spine_mib") 2200.0))
             (q4m   (%flo (%hg pl "q4_expert_mib") 2.5))
             (q2m   (%flo (%hg pl "q2_expert_mib") 1.25))
             (plan  (edvm-compile-intent-task-circuit
                      lvec ne sm q4m q2m uma-budget-mib: ubud mass-target: mtgt))
             (cfg   (edvm-synthesize-whitebox-dynamic-config
                      plan repulsion-alpha: alp mcone-batch-width: bw)))
        (values plan cfg)))))

;; Execute online white-box thinking governance.
;; Returns `(values handled? out-text finish-reason gpu-wakes risk-mnats saved-bytes meta-hash)`.
(def (execute-http-whitebox-thinking-request!
       req-obj
       live-session: (sess #f)
       mcone-eval-fn: (mcone-fn #f)
       mcone-tree-fn: (mcone-tree-fn #f)
       repulsion-fn: (repel-fn #f))
  (let ((pl (%whitebox-payload req-obj)))
    (if (not pl)
      (values #f "" "not_enabled" 0 0 0 (hash))
      (let* ((sid  (%str (or (%hg pl "session_id") (%hg req-obj "session_id")) "default-whitebox"))
             (act  (%str (%hg pl "action") "l0_distill"))
             (dist (whitebox-thinking-session-distiller sid))
             (meta (hash ("session_id" sid) ("action" act)
                         ("live_dred_epoch" (edvm-l0-distiller-live-dred-epoch dist)))))
        (cond
         ((string=? act "retract_epoch")
          (let ((nep (edvm-l0-distiller-retract-epoch! dist)))
            (%wti-tel! 3 1)
            (%put*! meta `(("new_dred_epoch" . ,nep) ("gpu_wakes" . 0)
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
              (%put*! meta `(("admitted" . ,adm?)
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
                (pfx  (%str (%hg pl "prefix_template") "FINAL_ANSWER: ")))
            (let-values (((em cached?) (edvm-l0-distiller-resolve-or-distill! dist ptxt prefix-template: pfx)))
              (if (whitebox-l0-dfa-emission? em)
                (begin
                  (%wti-tel! 0 1)
                  (when cached? (%wti-tel! 1 1))
                  (%put*! meta `(("l0_hit" . #t) ("cache_hit" . ,cached?)
                                 ("motif_tag" . ,(symbol->string (whitebox-l0-dfa-emission-motif-tag em)))
                                 ("dfa_bound" . ,(whitebox-l0-dfa-emission-dfa-bound? em))
                                 ("gpu_wakes" . 0) ("risk_mnats" . 0)))
                  (values #t (whitebox-l0-dfa-emission-dfa-forced-text em)
                          "zero_gpu_l0_crystal" 0 0 65536 meta))
                (begin
                  (%wti-tel! 2 1)
                  (%put*! meta '(("l0_hit" . #f) ("fallback_to_neural" . #t)
                                 ("state_mutated" . #f) ("gpu_wakes" . 0)))
                  (values #f "" "l0_miss_neural_fallback" 0 0 0 meta))))))

         ((string=? act "bounded_repulsion")
          (let* ((max-r  (fxmax 1 (fxmin +wti-max-retries+ (%fx (%hg pl "max_retries") 3))))
                 (a0     (flmax 1.0 (flmin 2.5 (%flo (%hg pl "base_alpha") 1.5))))
                 (risk-m (%fx (%hg pl "conformal_risk_mnats") 18))
                 (dfa?   (not (eq? (%hg pl "dfa_bound") #f))))
            (let-values (((g-ok? _rk g-reason)
                          (edvm-evaluate-compound-thinking-gate #t #f #f dfa? 0 risk-m)))
              (cond
               ((or (not g-ok?) (fx> risk-m +wti-max-risk-mnats+))
                (%put*! meta `(("admitted" . #f) ("gate_reason" . ,(symbol->string g-reason))
                               ("risk_mnats" . ,risk-m) ("gpu_wakes" . 0)))
                (values #t "" "conformal_risk_rejected" 0 risk-m 0 meta))
               ((procedure? repel-fn)
                (let-values (((esc? retries alpha-used out-txt pre-p post-p rpos)
                              (repel-fn max-r a0)))
                  (when esc? (%wti-tel! 5 1))
                  (%put*! meta `(("admitted" . ,esc?) ("retries_used" . ,retries)
                                 ("max_retries" . ,max-r) ("alpha_used" . ,alpha-used)
                                 ("extra_prompt_toks" . 0) ("restored_pos" . ,rpos)
                                 ("pre_proj" . ,pre-p) ("post_proj" . ,post-p)
                                 ("risk_mnats" . ,risk-m) ("gpu_wakes" . ,retries)))
                  (values #t out-txt (if esc? "repulsion_escaped" "repulsion_budget_exhausted")
                          retries risk-m (if esc? 32768 0) meta)))
               (else
                (%put*! meta '(("admitted" . #f) ("reason" . "no_repulsion_session_mounted")))
                (values #t "" "session_unmounted" 0 0 0 meta))))))

         ((string=? act "mcone_probe")
          (let* ((cands  (let ((c (%hg pl "candidate_tokens"))) (if (list? c) c '())))
                 (B      (length cands))
                 (t-unit (%flo (%hg pl "unit_wave_ms") 22.62)))
            (cond
             ((not (and (fx>= B 2) (fx<= B +wti-max-mcone-width+)))
              (%put*! meta `(("admitted" . #f) ("batch_width" . ,B) ("reason" . "invalid_mcone_width")))
              (values #t "" "invalid_mcone_width" 0 0 0 meta))
             ((or (procedure? mcone-fn) (mtl-graph-session-vector? sess))
              (let-values (((rc ptoks tvals bi wms pre-p post-p)
                            (if (procedure? mcone-fn)
                              (mcone-fn cands)
                              (mtl-graph-session-eval-mcone-batch!
                                sess (%fx (%hg pl "slot_id") 0)
                                (%fx (%hg pl "unified_floor") 1) cands))))
                (let-values (((dom? gain)
                              (edvm-plan-single-wave-batch-leverage
                                B t-unit (flmax 0.001 wms))))
                  (let ((lin-ok? (and (fx= rc 0) (fx= pre-p post-p))))
                    (when lin-ok? (%wti-tel! 6 1))
                    (%put*! meta `(("admitted" . ,lin-ok?) ("batch_width" . ,B)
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
              (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
              (values #t "" "session_unmounted" 0 0 0 meta)))))

         ((string=? act "mcone_tree_probe")
          (let* ((blists (let ((b (%hg pl "branch_token_lists"))) (if (list? b) b '())))
                 (nb     (length blists))
                 (t-unit (%flo (%hg pl "unit_wave_ms") 19.11)))
            (cond
             ((fx< nb 2)
              (%put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_tree_branches")))
              (values #t "" "invalid_mcone_tree_branches" 0 0 0 meta))
             ((or (procedure? mcone-tree-fn) (mtl-graph-session-vector? sess))
              (let-values (((rc tot ro-m xb b-idx ptoks tvals bi wms pre-p post-p)
                            (if (procedure? mcone-tree-fn)
                              (mcone-tree-fn blists)
                              (mtl-graph-session-eval-mcone-tree!
                                sess (%fx (%hg pl "slot_id") 0)
                                (%fx (%hg pl "unified_floor") 0) blists))))
                (let-values (((dom? gain)
                              (edvm-plan-single-wave-batch-leverage tot t-unit (flmax 0.001 wms))))
                  (let ((ok? (and (fx= rc 0) (fx= xb 0) (fx= pre-p post-p))))
                    (when ok? (%wti-tel! 6 1))
                    (%put*! meta `(("admitted" . ,ok?) ("tree_masked" . #t)
                                   ("node_count" . ,tot) ("branch_count" . ,nb)
                                   ("gdn_ro_mode" . ,ro-m) ("sibling_cross_bits" . ,xb)
                                   ("gpu_wakes" . 1) ("wave_ms" . ,wms)
                                   ("single_wave_dominates" . ,dom?) ("effective_speedup" . ,gain)
                                   ("best_branch_index" . ,bi) ("branch_node_indices" . ,b-idx)
                                   ("predicted_tokens" . ,ptoks) ("top_logits" . ,tvals)
                                   ("pre_probe_pos" . ,pre-p) ("post_probe_pos" . ,post-p)
                                   ("lineage_conserved" . ,(fx= pre-p post-p))))
                    (values #t
                            (if (and ok? (fx>= bi 0) (fx< bi (length b-idx)))
                              (number->string (list-ref ptoks (car (reverse (list-ref b-idx bi)))))
                              "")
                            (if ok? "mcone_tree_single_wave_ok" "mcone_tree_probe_failed")
                            1 0 (if ok? (fx* (fx- tot 1) 16384) 0) meta)))))
             (else
              (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
              (values #t "" "session_unmounted" 0 0 0 meta)))))

         (else
          (%put*! meta '(("admitted" . #f) ("reason" . "unknown_action")))
          (values #f "" "unknown_action" 0 0 0 meta)))))))

;; OpenAI `/v1/chat/completions` JSON & SSE wire wrapper.
(def (try-serve-openai-whitebox-thinking-request!
       resp req-obj (is-chat? : :boolean) (stream? : :boolean)
       (req-id : :string) (model-name : :string)
       zero-gpu-only?: (zero-gpu-only? : :boolean := #f)
       live-session: (sess #f)
       mcone-eval-fn: (mcone-fn #f)
       mcone-tree-fn: (mcone-tree-fn #f)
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
                      mcone-tree-fn: mcone-tree-fn repulsion-fn: repel-fn)))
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
