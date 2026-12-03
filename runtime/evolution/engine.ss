;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Modules.self-evolution` (`engine.ss`)
;;;
;;; Owns Kontinuum's Four-Plane Live Evolution Engine:
;;;   - Atomic `evolution-epoch-handle` & `evolution-engine` (`runtime/concurrency/atomic.ss`)
;;;   - Closed Dusa admissible route solver (`admissible-evolution-routes`)
;;;   - Fail-closed `CandidateEnvelope` admission (`evolution-engine-admit!`)
;;;   - Isolated OS-subprocess Apple Metal 0-ULP qualification (`rmsnorm_f32`,
;;;     `gemm_q4_0`, `flash_gqa_s8_merge`) with C11 fail-closed latch control.
;;;
;;; Pure domain module — zero HTTP or JSON-library coupling.
;;;
;;; Formally aligned with:
;;;   - `dev/proofs/lean/LiveEvolutionChoice.lean`
;;;   - `dev/proofs/lean/LiveEvolutionActorHandoff.lean`
;;;   - `dev/proofs/quint/transactional-plan-rollback/live_evolution.qnt`

(import (only-in :clan/poo/object .ref)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/evidence/calibration
                 agentic-ai-lab-evidence-calibration-spec
                 agentic-ai-lab-evidence-calibrate)
        "./atomic.ss"
        "../evidence/store.ss"
        :tao3k/kontinuum/csrc/ffi)

(export (struct-out evolution-epoch-handle)
        (struct-out evolution-engine)
        make-live-evolution-engine
        admissible-evolution-routes
        run-isolated-metal-eval
        evolution-engine-epoch-snapshot
        evolution-engine-reset-worker!
        evolution-engine-admit!)

(def (%as-fx v (d : :fixnum)) => :fixnum (if (fixnum? v) v d))
(def (%as-bool v (d : :boolean)) => :boolean (cond ((eq? v #t) #t) ((eq? v #f) #f) (else d)))
(def (%as-str v (d : :string)) => :string (if (string? v) v d))
(def (%as-sym v (d : :symbol)) => :symbol (cond ((symbol? v) v) ((string? v) (string->symbol v)) (else d)))
(def (%hget obj key) (and (hash-table? obj) (hash-get obj key)))

(def (%hget-bool obj key (d : :boolean))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (cond ((eq? v #t) #t) ((eq? v #f) #f) (else d)))
    d))

(def (%producer-digest->key (pd : producer-digest))
  => :string
  (string-append
    (number->string (producer-digest-weights-id pd)) ":"
    (number->string (producer-digest-prefix-layer pd)) ":"
    (number->string (producer-digest-numeric-mode pd)) ":"
    (number->string (producer-digest-kv-layout pd))))

(def (%run-evolution-calibration obj
                                 (sha : :string)
                                 (prod-key : :string)
                                 (cur-ep : :fixnum)
                                 (live-hw-ok? : :boolean))
  (let* ((cal-obj     (let ((c (%hget obj "calibration"))) (if (hash-table? c) c obj)))
         (eff-sha     (if (fx> (string-length sha) 0) sha (string-append "cand-ep-" (number->string cur-ep))))
         (rec-sha-raw (%hget cal-obj "receipt_artifact_sha256"))
         (rec-sha     (if (and (string? rec-sha-raw) (fx> (string-length rec-sha-raw) 0))
                        rec-sha-raw
                        eff-sha))
         (rec-pd-raw  (%hget cal-obj "receipt_producer_digest"))
         (rec-prod    (cond
                        ((and (string? rec-pd-raw) (fx> (string-length rec-pd-raw) 0)) rec-pd-raw)
                        ((hash-table? rec-pd-raw) (%producer-digest->key (hash->producer-digest rec-pd-raw)))
                        (else prod-key)))
         (cmd-ok?     (%hget-bool cal-obj "command_receipt_verified" #t))
         (hw-in-ok?   (%hget-bool cal-obj "hardware_receipt_verified" #t))
         (hw-ok?      (and hw-in-ok? live-hw-ok?))
         (spec-ok?    (%hget-bool cal-obj "specification_verified" #t))
         (bt-ok?      (%hget-bool cal-obj "bitemporal_cone_clean" #t))
         (taint-ok?   (%hget-bool cal-obj "taint_clean" #t))
         (llm-claim?  (or (%hget-bool cal-obj "llm_claimed_pass" #f)
                          (%hget-bool obj "llm_claimed_pass" #f)))
         (raw-score   (fxmax 0 (%as-fx (%hget cal-obj "raw_score") 100)))
         (cid         (string-append "evo:" eff-sha ":e" (number->string cur-ep)))
         (spec        (agentic-ai-lab-evidence-calibration-spec
                        (string-append "spec:" cid) cid
                        eff-sha rec-sha prod-key rec-prod
                        cmd-ok? hw-ok? spec-ok? bt-ok? taint-ok?))
         (rcpt        (agentic-ai-lab-evidence-calibrate
                        (string-append "cal:" cid) spec llm-claim? raw-score))
         (verdict     (.ref rcpt 'verdict))
         (admissible  (.ref rcpt 'admissible-verdicts))
         (halluc?     (if (.ref rcpt 'hallucination-caught?) #t #f))
         (edges       (.ref rcpt 'broken-edges))
         (eff-score   (.ref rcpt 'effective-score))
         (prov        (.ref rcpt 'dusa-provenance))
         (audit       (.ref rcpt 'lineage-audit))
         (audit-dig   (.ref audit 'semantic-digest))
         (cal-dig     (.ref rcpt 'semantic-digest)))
    (values
      verdict
      halluc?
      (hash ("verdict" (symbol->string verdict))
            ("admissible_verdicts" (map symbol->string admissible))
            ("hallucination_caught" halluc?)
            ("broken_edges" (map symbol->string edges))
            ("effective_score" eff-score)
            ("dusa_provenance_steps" (if (list? prov) (length prov) 0))
            ("lineage_audit_digest" audit-dig)
            ("calibration_digest" cal-dig)
            ("llm_claimed_pass" llm-claim?)))))

(defstruct evolution-epoch-handle
  ((epoch-id        : :fixnum)
   (revision-digest : :string)
   (parser-rev      : :fixnum)
   (producer        : producer-digest)
   (trust-domain    : :symbol)
   (certified?      : :boolean)
   (workspace-cells : :fixnum))
  final: #t)

(defstruct evolution-engine
  ((epoch-counter   : :t)
   (health-flag     : :t)
   (peer-b-reserve  : :fixnum)
   (free-cells      : :fixnum)
   (current-handle  : evolution-epoch-handle)
   (eval-active-sha : :t)
   (publish-mutex   : :t))
  final: #t)

;;; Zero-dependency parser for the flat JSON object emitted by
;;; `kontinuum-metal-eval-worker` on stdout (`{"k":v,...}`).
(def (%parse-flat-json-object (s : :string))
  (let ((n (string-length s))
        (ht (make-hash-table)))
    (def (skip-ws i)
      (if (and (fx< i n) (char-whitespace? (string-ref s i)))
        (skip-ws (fx+ i 1))
        i))
    (def (read-str i)
      (and (fx< i n) (char=? (string-ref s i) #\")
           (let lp ((j (fx+ i 1)) (chars '()))
             (cond
              ((fx>= j n) #f)
              ((char=? (string-ref s j) #\\)
               (if (fx< (fx+ j 1) n)
                 (lp (fx+ j 2) (cons (string-ref s (fx+ j 1)) chars))
                 #f))
              ((char=? (string-ref s j) #\")
               (cons (list->string (reverse chars)) (fx+ j 1)))
              (else (lp (fx+ j 1) (cons (string-ref s j) chars)))))))
    (def (read-val i)
      (let ((i (skip-ws i)))
        (cond
         ((fx>= i n) #f)
         ((char=? (string-ref s i) #\") (read-str i))
         (else
          (let lp ((j i))
            (if (and (fx< j n)
                     (not (memv (string-ref s j) '(#\, #\} #\space #\tab #\return #\newline))))
              (lp (fx+ j 1))
              (let ((tok (substring s i j)))
                (cond
                 ((string=? tok "true")  (cons #t j))
                 ((string=? tok "false") (cons #f j))
                 ((string=? tok "null")  (cons #f j))
                 (else
                  (let ((num (string->number tok)))
                    (if num (cons num j) #f)))))))))))
    (let ((i0 (skip-ws 0)))
      (if (and (fx< i0 n) (char=? (string-ref s i0) #\{))
        (let lp ((i (skip-ws (fx+ i0 1))))
          (cond
           ((fx>= i n) #f)
           ((char=? (string-ref s i) #\}) ht)
           (else
            (let ((kp (read-str i)))
              (if (not kp)
                #f
                (let ((ic (skip-ws (cdr kp))))
                  (if (and (fx< ic n) (char=? (string-ref s ic) #\:))
                    (let ((vp (read-val (fx+ ic 1))))
                      (if (not vp)
                        #f
                        (begin
                          (hash-put! ht (car kp) (car vp))
                          (let ((inext (skip-ws (cdr vp))))
                            (cond
                             ((and (fx< inext n) (char=? (string-ref s inext) #\,))
                              (lp (skip-ws (fx+ inext 1))))
                             ((and (fx< inext n) (char=? (string-ref s inext) #\}))
                              ht)
                             (else #f))))))
                    #f)))))))
        #f))))

;;; Exact mirror of `Kontinuum.LiveEvolutionChoice.admissibleActions`.
(def (admissible-evolution-routes (domain : :symbol)
                                  (certified? : :boolean)
                                  (worker-healthy? : :boolean)
                                  (kv-ok? : :boolean)
                                  (budget-ok? : :boolean)
                                  (quiescent? : :boolean))
  => :list
  (cond
    ((not worker-healthy?) '(decline))
    ((eq? domain 'native-eval) '(decline isolated-eval))
    ((and (eq? domain 'native-prod) (not certified?)) '(decline))
    ((or (eq? domain 'managed-logic) (and (eq? domain 'native-prod) certified?))
     (let* ((acc '(decline))
            (acc (if budget-ok?
                   (if kv-ok?
                     (append acc '(live-reuse-kv live-recompute-kv))
                     (append acc '(live-recompute-kv)))
                   acc))
            (acc (if (and quiescent? kv-ok?)
                   (append acc '(quiescent-reuse-kv))
                   acc)))
       acc))
    (else '(decline))))

(def (%find-eval-worker-bin)
  (let ((env-path (getenv "KONTINUUM_METAL_EVAL_WORKER" #f))
        (default-path ".gerbil/runtime/kontinuum-metal-eval-worker"))
    (cond
      ((and (string? env-path) (file-exists? env-path)) env-path)
      ((file-exists? default-path) default-path)
      (else #f))))

(def (run-isolated-metal-eval (op : :string) (msl-src : :string) (msl-fn : :string)
                              (dim : :fixnum) (batch : :fixnum) (timeout-s : :fixnum))
  (let ((worker-bin (%find-eval-worker-bin)))
    (if worker-bin
      (with-catch
        (lambda (_e)
          (hash ("status" "subprocess-spawn-fault")
                ("exact_0ulp" #f)
                ("weight_intact" #f)
                ("worker_healthy" #f)
                ("compile_us" 0)
                ("baseline_us" 0)
                ("candidate_us" 0)
                ("isolated_subprocess" #t)))
        (lambda ()
          (let* ((p (open-process
                      (list path: worker-bin
                            arguments: (list op msl-fn
                                             (number->string dim)
                                             (number->string batch)
                                             (number->string timeout-s))
                            stdin-redirection: #t
                            stdout-redirection: #t
                            stderr-redirection: #f)))
                 (_ (begin
                      (display msl-src p)
                      (force-output p)
                      (close-output-port p)))
                 (line (read-line p))
                 (_ (close-input-port p))
                 (st (process-status p))
                 (exit-code (arithmetic-shift st -8)))
            (cond
              ((and (fx= st 0) (string? line))
               (let ((parsed (%parse-flat-json-object line)))
                 (if (hash-table? parsed)
                   parsed
                   (hash ("status" "subprocess-parse-fault")
                         ("exact_0ulp" #f)
                         ("weight_intact" #f)
                         ("worker_healthy" #f)
                         ("compile_us" 0)
                         ("baseline_us" 0)
                         ("candidate_us" 0)
                         ("isolated_subprocess" #t)))))
              ((fx= exit-code 124)
               (hash ("status" "timeout-fault")
                     ("exact_0ulp" #f)
                     ("weight_intact" #f)
                     ("worker_healthy" #f)
                     ("compile_us" 0)
                     ("baseline_us" 0)
                     ("candidate_us" 0)
                     ("isolated_subprocess" #t)))
              (else
               (hash ("status" "subprocess-crash-fault")
                     ("exact_0ulp" #f)
                     ("weight_intact" #f)
                     ("worker_healthy" #f)
                     ("compile_us" 0)
                     ("baseline_us" 0)
                     ("candidate_us" 0)
                     ("isolated_subprocess" #t)))))))
      ;; In-process FFI fallback only when subprocess binary is absent
      (let* ((rc     (cond
                       ((string=? op "residual_rmsnorm_f32")
                        (c-kont-metal-eval-residual-rmsnorm-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "head_rmsnorm_f32")
                        (c-kont-metal-eval-head-rmsnorm-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "rmsnorm_fwht_f32")
                        (c-kont-metal-eval-rmsnorm-fwht-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "residual_rmsnorm_fwht_f32")
                        (c-kont-metal-eval-residual-rmsnorm-fwht-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "gdn_v_perm_fwht_f32")
                        (c-kont-metal-eval-gdn-v-perm-fwht-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "sigmoid_gate_fwht_f32")
                        (c-kont-metal-eval-sigmoid-gate-fwht-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "fwht_f32")
                        (c-kont-metal-eval-fwht-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "gemm_q4_0")
                        (c-kont-metal-eval-q4-gemm-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "flash_gqa_s8_merge")
                        (c-kont-metal-eval-flash-gqa-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "q2t_gemm_bm_0ulp")
                        (c-kont-metal-eval-q2t-gemm-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "q2t_fused_swiglu_bm_0ulp")
                        (c-kont-metal-eval-q2t-swiglu-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "ptq1_gemm_bm_0ulp")
                        (c-kont-metal-eval-ptq1-gemm-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "ptq1_fused_swiglu_bm_0ulp")
                        (c-kont-metal-eval-ptq1-swiglu-candidate-0ulp msl-src msl-fn dim batch))
                       ((string=? op "ptq1_fused_multi_bm_0ulp")
                        (c-kont-metal-eval-ptq1-multi-candidate-0ulp msl-src msl-fn dim batch))
                       (else
                        (c-kont-metal-eval-rmsnorm-candidate-0ulp msl-src msl-fn dim batch))))
             (m-ok?  (fx= (c-kont-metal-eval-is-healthy) 1))
             (m-stat (cond
                       ((fx= rc 1)  "qualified-0ulp")
                       ((fx= rc 0)  "diff-mismatch")
                       ((fx= rc -1) "compile-failed")
                       ((fx= rc -2) "worker-broken")
                       ((fx= rc -3) "weight-mutated-fault")
                       (else        "gpu-fault"))))
        (hash ("status" m-stat)
              ("exact_0ulp" (fx= rc 1))
              ("weight_intact" (not (fx= rc -3)))
              ("worker_healthy" m-ok?)
              ("compile_us" (c-kont-metal-eval-last-compile-us))
              ("baseline_us" (c-kont-metal-eval-last-baseline-us))
              ("candidate_us" (c-kont-metal-eval-last-candidate-us))
              ("isolated_subprocess" #f))))))

(def (make-live-evolution-engine (total-cells : :fixnum := 16)
                                 (peer-b-reserve : :fixnum := 4))
  => evolution-engine
  (let* ((init-prod (make-producer-digest 1 0 1 16))
         (init-h    (make-evolution-epoch-handle
                      1 "epoch-0-genesis" 1 init-prod 'managed-logic #t 1)))
    (make-evolution-engine
      (make-fx-counter 1)
      (make-fx-counter 1)
      peer-b-reserve
      (fxmax 0 (fx- total-cells 1))
      init-h
      #f
      (make-mutex 'kont-evolution-engine))))

(def (evolution-engine-epoch-snapshot (eng : evolution-engine))
  (using (s eng :- evolution-engine)
    (let* ((_ep (fx-counter-ref s.epoch-counter))
           (h   s.current-handle)
           (p   (evolution-epoch-handle-producer h)))
      (hash ("epoch_id" (evolution-epoch-handle-epoch-id h))
            ("revision_digest" (evolution-epoch-handle-revision-digest h))
            ("parser_rev" (evolution-epoch-handle-parser-rev h))
            ("trust_domain" (symbol->string (evolution-epoch-handle-trust-domain h)))
            ("certified" (evolution-epoch-handle-certified? h))
            ("workspace_cells" (evolution-epoch-handle-workspace-cells h))
            ("worker_healthy" (fx= (fx-counter-ref s.health-flag) 1))
            ("metal_pso_generation" (c-kont-metal-pso-generation))
            ("producer_digest" (producer-digest->hash p))))))

(def (evolution-engine-reset-worker! (eng : evolution-engine))
  (using (s eng :- evolution-engine)
    (mutex-lock! s.publish-mutex)
    (set! s.eval-active-sha #f)
    (c-kont-metal-rollback-psos)
    (c-kont-metal-eval-reset-worker)
    (fx-counter-cas! s.health-flag 0 1)
    (mutex-unlock! s.publish-mutex)
    (hash ("worker_healthy" (fx= (fx-counter-ref s.health-flag) 1))
          ("metal_pso_generation" (c-kont-metal-pso-generation))
          ("status" "reset-ok"))))

(def (evolution-engine-admit! (eng : evolution-engine) obj)
  (using (s eng :- evolution-engine)
    (let* ((sha         (%as-str (%hget obj "artifact_sha256") ""))
           (domain      (%as-sym (%hget obj "trust_domain") 'native-eval))
           (cert?       (%as-bool (%hget obj "certified") #f))
           (parser-rev  (%as-fx (%hget obj "parser_rev") 1))
           (extra-ws    (%as-fx (%hget obj "extra_workspace_cells") 0))
           (prod        (hash->producer-digest (%hget obj "producer_digest")))
           (root-obj    (%hget obj "kv_root"))
           (root-prod   (if (hash-table? root-obj)
                          (hash->producer-digest (%hget root-obj "producer_digest"))
                          prod))
           (root-toks   (if (hash-table? root-obj) (%as-fx (%hget root-obj "token_count") 4096) 4096))
           (root-read?  (if (hash-table? root-obj) (%as-bool (%hget root-obj "readable") #t) #t))
           (peer-prot?  (%as-bool (%hget obj "peer_b_protected") #t))
           (quiescent?  (%as-bool (%hget obj "quiescent") #f))
           (msl-src     (%hget obj "msl_source"))
           (msl-fn      (%hget obj "msl_fn_name"))
           (eval-op     (%as-str (%hget obj "eval_op") "rmsnorm_f32"))
           (eval-dim    (%as-fx (%hget obj "eval_dim") 512))
           (eval-bs     (%as-fx (%hget obj "eval_batch") 8))
           (timeout-s   (%as-fx (%hget obj "eval_timeout_s") 5))
           (has-msl?    (and (string? msl-src) (string? msl-fn) (fx= (c-kont-metal-available) 1)))
           ;; For certified `native-prod` with MSL payload, qualify in the isolated OS subprocess
           ;; BEFORE taking `publish-mutex` or touching the live GPU PSO table!
           (pre-mq      (if (and (eq? domain 'native-prod) cert? has-msl?
                                 (fx= (fx-counter-ref s.health-flag) 1))
                          (run-isolated-metal-eval eval-op msl-src msl-fn eval-dim eval-bs timeout-s)
                          #f))
           (pre-unhealthy? (and (hash-table? pre-mq) (not (eq? (%hget pre-mq "worker_healthy") #t)))))
      (when pre-unhealthy?
        (fx-counter-cas! s.health-flag 1 0))
      (mutex-lock! s.publish-mutex)
      (let* ((cur-ep      (fx-counter-ref s.epoch-counter))
             (expected-ep (%as-fx (%hget obj "expected_epoch") cur-ep))
             (healthy?    (fx= (fx-counter-ref s.health-flag) 1))
             (budget-ok?  (and (fx>= extra-ws 0)
                               (if peer-prot?
                                 (fx>= (fx- s.free-cells extra-ws) s.peer-b-reserve)
                                 (fx>= (fx- s.free-cells extra-ws) 0))))
             (kv-ok?      (and root-read? (fx> root-toks 0) (producer-digest-equal? root-prod prod)))
             (pre-hw-ok?  (if (and (eq? domain 'native-prod) has-msl?)
                            (and (hash-table? pre-mq)
                                 (eq? (%hget pre-mq "exact_0ulp") #t)
                                 (eq? (%hget pre-mq "weight_intact") #t)
                                 (eq? (%hget pre-mq "worker_healthy") #t))
                            #t))
             (prod-key    (%producer-digest->key prod))
             (routes      (admissible-evolution-routes domain cert? healthy? kv-ok? budget-ok? quiescent?))
             (chosen      (cond
                            ((memq 'quiescent-reuse-kv routes) 'quiescent-reuse-kv)
                            ((memq 'live-reuse-kv routes)      'live-reuse-kv)
                            ((memq 'live-recompute-kv routes)  'live-recompute-kv)
                            ((memq 'isolated-eval routes)      'isolated-eval)
                            (else                              'decline)))
             (final-ep    cur-ep)
             (status-sym  'declined)
             (pso-promoted? #f))
        (let-values (((cal-verdict cal-halluc? cal-receipt)
                      (%run-evolution-calibration obj sha prod-key cur-ep pre-hw-ok?)))
          (cond
            ((or (not (fx= cur-ep expected-ep)) (eq? chosen 'decline))
             (set! chosen 'decline)
             (set! status-sym 'declined))
            ((eq? chosen 'isolated-eval)
             (set! s.eval-active-sha sha)
             (set! status-sym 'sandboxed))
            ((not (eq? cal-verdict 'promote))
             (set! chosen 'decline)
             (set! status-sym (if cal-halluc? 'calibrated-rejected 'declined)))
            (else
             ;; If promoting a `native-prod` Metal kernel, require BOTH isolated subprocess 0-ULP pass
             ;; AND atomic live Metal PSO swap before bumping the epoch handle.
             (let ((gpu-ok?
                    (if (and (eq? domain 'native-prod) has-msl?)
                      (and pre-hw-ok?
                           (let ((prc (c-kont-metal-promote-certified-pso
                                        eval-op msl-src msl-fn eval-dim eval-bs)))
                             (if (fx= prc 1)
                               (begin (set! pso-promoted? #t) #t)
                               (begin
                                 (when (or (fx= prc -2) (fx= prc -3) (fx= prc -4))
                                   (fx-counter-cas! s.health-flag 1 0))
                                 #f))))
                      #t)))
               (if (not gpu-ok?)
                 (begin
                   (set! chosen 'decline)
                   (set! status-sym 'declined))
                 (let* ((next-ep (fx+ cur-ep 1))
                        (next-ws (fx+ (evolution-epoch-handle-workspace-cells s.current-handle) extra-ws))
                        (next-h  (make-evolution-epoch-handle next-ep sha parser-rev prod domain cert? next-ws))
                        (prev    (fx-counter-cas! s.epoch-counter cur-ep next-ep)))
                   (when (fx= prev cur-ep)
                     (set! s.free-cells (fx- s.free-cells extra-ws))
                     (set! s.current-handle next-h)
                     (set! final-ep next-ep)
                     (set! status-sym 'published)))))))
          (mutex-unlock! s.publish-mutex)
          (let ((res (hash ("artifact_sha256" sha)
                           ("selected_route" (symbol->string chosen))
                           ("admissible_routes" (map symbol->string routes))
                           ("published_epoch" final-ep)
                           ("kv_reusable" kv-ok?)
                           ("peer_budget_ok" budget-ok?)
                           ("worker_healthy" (fx= (fx-counter-ref s.health-flag) 1))
                           ("metal_pso_promoted" pso-promoted?)
                           ("metal_pso_generation" (c-kont-metal-pso-generation))
                           ("evidence_calibration" cal-receipt)
                           ("status" (symbol->string status-sym)))))
            (when pre-mq
              (hash-put! res "metal_qualification" pre-mq))
            (when (and (eq? chosen 'isolated-eval) has-msl?)
              (let* ((mq    (run-isolated-metal-eval
                              eval-op msl-src msl-fn eval-dim eval-bs timeout-s))
                     (m-ok? (eq? (%hget mq "worker_healthy") #t)))
                (unless m-ok?
                  (fx-counter-cas! s.health-flag 1 0)
                  (hash-put! res "worker_healthy" #f))
                (hash-put! res "metal_qualification" mq)))
            res))))))
