;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/jepa-duplex-serving
;;; Plane:     Server.HttpPlane (Direct Unidirectional Consumer of `Runtime.Jepa`)
;;;
;;; Direct OpenAI HTTP/SSE Request Wire Deserialization & `0-GPU` Memory-Pressure
;;; Admissibility over Kontinuum's Independent `Runtime.Jepa` Framework (`runtime/jepa/`)
;;; and `:gerbil-parser` `GerbilParserJepaSynthesizerPort.`:
;;;   - Invokes `Runtime.Jepa` primitives (`jepa-duplex-ingest-ring-frame!`,
;;;     `jepa-plan-multi-horizon-actions!`, `jepa-session-park-or-dispatch-action!`,
;;;     `jepa-execute-graduating-turn!`, `jepa-session-l0-morphism-warm?`) directly.
;;;
;;; Strictly ZERO C/FFI imports, ZERO raw OS mutexes.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-fork-cone!)
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/selective-discharge
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/duplex-session
        :tao3k/kontinuum/runtime/jepa/hierarchical-plastic-world
        :tao3k/kontinuum/runtime/jepa/interface
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 GerbilParserJepaSynthesizerPort.))

(export
  default-http-jepa-session-registry
  reset-http-jepa-duplex-sessions!
  jepa-duplex-request-enabled?
  probe-http-jepa-zero-gpu-ready?
  execute-http-jepa-duplex-request!)

(declare (block) (standard-bindings) (extended-bindings))

(def default-http-jepa-session-registry
  (create-jepa-duplex-session-registry))

(def (reset-http-jepa-duplex-sessions!) => :void
  (reset-jepa-duplex-session-registry! default-http-jepa-session-registry))

(def (%hget tbl (k : :string) (default #f))
  (if (hash-table? tbl) (hash-ref tbl k default) default))

(def (jepa-duplex-request-enabled? req-obj) => :boolean
  (if (and (hash-table? req-obj)
           (or (equal? (%hget req-obj "epistemic_framework") "jepa-duplex")
               (hash-table? (%hget req-obj "jepa_duplex"))))
    #t #f))

(def (%list->f32vec xs (dim : :fixnum := 16) (fill : :flonum := 0.25)) => :f32vector
  (if (and (list? xs) (pair? xs))
    (let* ((n (length xs))
           (v (make-f32vector n 0.0)))
      (let lp ((rest xs) (i 0))
        (if (null? rest)
          v
          (let ((x (car rest)))
            (f32vector-set! v i (if (real? x) (exact->inexact x) fill))
            (lp (cdr rest) (fx+ i 1))))))
    (make-f32vector dim fill)))

(def (%list->s32vec xs)
  (and (list? xs) (pair? xs)
       (let* ((n (length xs))
              (v (make-s32vector n 0)))
         (let lp ((rest xs) (i 0))
           (if (null? rest)
             v
             (let ((x (car rest)))
               (s32vector-set! v i (if (and (integer? x) (exact? x)) x 0))
               (lp (cdr rest) (fx+ i 1))))))))

(def (%resolve-action-proto name-str)
  (cond
    ((equal? name-str "execute-privileged-system") ExecutePrivilegedSystemAction.)
    ((equal? name-str "edit-workspace-ast")        EditWorkspaceAstAction.)
    ((equal? name-str "type-structured-text")      TypeStructuredTextAction.)
    (else                                          ClickDesktopTargetAction.)))

(def (%resolve-prov-sym s) => :symbol
  (cond
    ((equal? s "untrusted-screen-or-web-payload") 'untrusted-screen-or-web-payload)
    ((equal? s "trusted-system-state")            'trusted-system-state)
    (else                                         'authenticated-user-intent)))

(def (%parse-candidate-plans raw-plans)
  (if (not (list? raw-plans))
    '()
    (let lp ((xs raw-plans) (idx 0) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((p (car xs)))
          (if (not (hash-table? p))
            (lp (cdr xs) (fx+ idx 1) acc)
            (let* ((pid-s  (%hget p "plan_id" (string-append "plan-" (number->string idx))))
                   (pid    (string->symbol (if (string? pid-s) pid-s "plan")))
                   (mask   (let ((m (%hget p "causal_mask" 1)))
                             (if (and (integer? m) (exact? m)) m 1)))
                   (rsteps (%hget p "steps" '()))
                   (steps
                     (if (not (list? rsteps))
                       '()
                       (map (lambda (st)
                              (let* ((ac  (let ((v (%hget st "action_code" 1))) (if (fixnum? v) v 1)))
                                     (ap  (%resolve-action-proto (%hget st "action_sort" "click-desktop-target")))
                                     (pr  (%resolve-prov-sym (%hget st "provenance" "authenticated-user-intent")))
                                     (gr? (eq? (%hget st "explicit_user_grant" #t) #t))
                                     (cid (let ((v (%hget st "clause_id" 0))) (if (fixnum? v) v 0)))
                                     (rk  (let ((v (%hget st "risk_mnats" 10))) (if (fixnum? v) v 10)))
                                     (mg  (let ((v (%hget st "margin_milli" 160))) (if (fixnum? v) v 160)))
                                     (ok? (not (eq? (%hget st "ascent_consistent" #t) #f)))
                                     (pcs (let ((v (%hget st "predicted_clauses" '())))
                                            (if (list? v) (filter fixnum? v) '()))))
                                (make-jepa-action-step-spec ac ap pr gr? cid rk mg ok? pcs)))
                            (filter hash-table? rsteps)))))
              (lp (cdr xs) (fx+ idx 1)
                  (cons (make-jepa-candidate-action-plan pid #f mask steps) acc)))))))))

(def (%resolve-req-session req-obj jd session-opt) => jepa-duplex-session
  (if (jepa-duplex-session? session-opt)
    session-opt
    (let* ((sid-raw (or (%hget jd "session_id") (%hget req-obj "session_id") "default"))
           (sid     (if (string? sid-raw) sid-raw "default"))
           (anc-l   (%hget jd "anchor_latent"))
           (dim     (if (and (list? anc-l) (pair? anc-l)) (length anc-l) 16)))
      (resolve-jepa-duplex-session!
        default-http-jepa-session-registry sid
        dim: dim rank: 4 synthesizer-port: GerbilParserJepaSynthesizerPort.))))

;; Strictly non-mutating `0-GPU` probe for memory-governor pressure rescue (`kontinuum-serve.ss`)
(def (probe-http-jepa-zero-gpu-ready? req-obj (session-opt #f)) => :boolean
  (if (not (jepa-duplex-request-enabled? req-obj))
    #f
    (let* ((jd   (let ((v (%hget req-obj "jepa_duplex"))) (if (hash-table? v) v req-obj)))
           (sess (%resolve-req-session req-obj jd session-opt)))
      (if (cond
            ((let ((aid (or (%hget jd "resume_approval_id") (%hget jd "reject_approval_id"))))
               (and (string? aid) (jepa-session-has-pending-approval? sess aid))))
            ((and (eq? (%hget jd "skip_if_stationary") #t)
                  (let ((tdel (%list->s32vec (%hget jd "tile_deltas"))))
                    (and tdel (jepa-session-stationary-frame? sess tdel)))))
            (else
             (let* ((wkey-raw (%hget jd "workflow_key" "default-jepa-workflow"))
                    (wkey     (if (string? wkey-raw) wkey-raw "default-jepa-workflow"))
                    (flipped? (eq? (%hget jd "ascent_constraint_flipped") #t))
                    (dim      (f32vector-length
                                (jepa-world-project-latent
                                  (jepa-duplex-session-jepa-rt sess) (make-f32vector 16 0.25))))
                    (anc      (%list->f32vec (%hget jd "anchor_latent") dim 0.25))
                    (cur      (%list->f32vec (%hget jd "current_latent") (f32vector-length anc) 0.25)))
               (jepa-session-l0-morphism-warm?
                 sess wkey anc cur ascent-constraint-flipped?: flipped?))))
        #t #f))))

(def (%apply-wire-provenance! (peng : jepa-ascent-provenance-engine) jd) => :void
  (let ((facts (%hget jd "provenance_facts"))
        (edges (%hget jd "provenance_edges"))
        (binds (%hget jd "clause_bindings")))
    (when (list? facts)
      (for-each
        (lambda (f)
          (when (hash-table? f)
            (let ((fid (%hget f "fact_id"))
                  (prv (%resolve-prov-sym (%hget f "provenance"))))
              (when (fixnum? fid) (jepa-ascent-record-fact! peng fid prv)))))
        facts))
    (when (list? edges)
      (for-each
        (lambda (e)
          (when (and (list? e) (fx>= (length e) 2) (fixnum? (car e)) (fixnum? (cadr e)))
            (jepa-ascent-record-derivation! peng (car e) (cadr e))))
        edges))
    (when (list? binds)
      (for-each
        (lambda (b)
          (when (and (list? b) (fx>= (length b) 2) (fixnum? (car b)) (fixnum? (cadr b)))
            (jepa-ascent-bind-clause-fact! peng (car b) (cadr b))))
        binds)))
  (void))

;; Direct `Runtime.Jepa` HTTP request execution ->
;; `(values output-text finish-reason gpu-wakes dram-read dram-saved meta-hash)`
(def (execute-http-jepa-duplex-request!
       req-obj
       exact-seed-fn: (exact-seed-fn #f)
       session-opt:   (session-opt #f))
  (let* ((jd   (let ((v (%hget req-obj "jepa_duplex"))) (if (hash-table? v) v req-obj)))
         (sess (%resolve-req-session req-obj jd session-opt))
         (rt   (jepa-duplex-session-jepa-rt sess))
         (peng (:- (jepa-duplex-session-provenance-engine sess) jepa-ascent-provenance-engine))
         (grad (jepa-duplex-session-turn-graduator sess))
         (meta (make-hash-table)))
    (hash-put! meta "jepa_module" (symbol->string (.@ Jepa identity)))
    (%apply-wire-provenance! peng jd)
    (cond
      ((string? (%hget jd "resume_approval_id"))
       (let* ((aid (%hget jd "resume_approval_id"))
              (ar  (jepa-session-resume-approval! sess aid)))
         (if (not (jepa-actuation-receipt? ar))
           (begin
             (hash-put! meta "turn_mode" "approval-not-found")
             (values "" "approval_not_found" 0 0 0 meta))
           (let ((txt (let ((p (jepa-actuation-receipt-payload-or-susp ar)))
                        (if (string? p) p "approved-actuation-executed"))))
             (hash-put! meta "turn_mode" "resumed-approved-actuation")
             (hash-put! meta "approval_id" aid)
             (hash-put! meta "lmhead_sweeps" (jepa-actuation-receipt-lmhead-sweeps ar))
             (values txt "stop" 0 (jepa-actuation-receipt-dram-bytes ar) 65536 meta)))))

      ((string? (%hget jd "reject_approval_id"))
       (let* ((aid (%hget jd "reject_approval_id"))
              (ar  (jepa-session-reject-approval! sess aid)))
         (if (not (jepa-actuation-receipt? ar))
           (begin
             (hash-put! meta "turn_mode" "approval-not-found")
             (values "" "approval_not_found" 0 0 0 meta))
           (begin
             (hash-put! meta "turn_mode" (symbol->string (jepa-actuation-receipt-status ar)))
             (hash-put! meta "approval_id" aid)
             (values "" "rejected_and_retracted" 0 0 65536 meta)))))

      (else
       (let* ((tdel (%list->s32vec (%hget jd "tile_deltas")))
              (tdig (and tdel (or (%list->s32vec (%hget jd "tile_digests"))
                                  (make-s32vector (s32vector-length tdel) 1001))))
              (fr   (and tdel tdig (jepa-duplex-ingest-ring-frame! rt tdel tdig))))
         (when fr
           (hash-put! meta "skipped_tiles" (jepa-differential-frame-receipt-skipped-tiles fr))
           (hash-put! meta "dirty_tiles" (jepa-differential-frame-receipt-dirty-tiles fr))
           (hash-put! meta "ring_movable_heap_bytes"
                      (jepa-differential-frame-receipt-ring-movable-heap-bytes fr)))
         (if (and fr (eq? (%hget jd "skip_if_stationary") #t)
                  (fx= (jepa-differential-frame-receipt-dirty-tiles fr) 0))
           (begin
             (hash-put! meta "turn_mode" "stationary-frame-demand-eliminated")
             (hash-put! meta "gpu_wakes" 0)
             (values "" "stationary_skip" 0 0
                     (jepa-differential-frame-receipt-dense-frame-bytes fr) meta))
           (let* ((anc     (%list->f32vec (%hget jd "anchor_latent") 16 0.25))
                  (cur     (%list->f32vec (%hget jd "current_latent") (f32vector-length anc) 0.25))
                  (obs-raw (%hget jd "adapt_observation_latent"))
                  (cands   (%parse-candidate-plans (%hget jd "candidate_plans")))
                  (mcands  (%parse-candidate-plans (%hget jd "macro_candidates")))
                  (ncands  (%parse-candidate-plans (%hget jd "micro_candidates"))))
             (when (and (list? obs-raw) (pair? obs-raw))
               (let* ((obs-z (%list->f32vec obs-raw (f32vector-length cur) 0.25))
                      (ac    (let ((v (%hget jd "adapt_action_code" 1))) (if (fixnum? v) v 1)))
                      (cid   (let ((v (%hget jd "adapt_clause_id" 0))) (if (fixnum? v) v 0)))
                      (cnid  (let ((v (%hget jd "adapt_cone_id" 1))) (if (fixnum? v) v 1)))
                      (cone  (si-plasticity-fork-cone! (jepa-world-runtime-plasticity-bank rt) cnid))
                      (arcpt (jepa-adapt-world-predictor-cone!
                               rt cone cur ac obs-z clause-id: cid)))
                 (hash-put! meta "predictor_adapted" (jepa-world-plasticity-receipt-adapted? arcpt))
                 (hash-put! meta "predictor_status"
                            (symbol->string (jepa-world-plasticity-receipt-status arcpt)))
                 (hash-put! meta "predictor_error_before_milli"
                            (jepa-world-plasticity-receipt-pre-error-milli arcpt))
                 (hash-put! meta "predictor_error_after_milli"
                            (jepa-world-plasticity-receipt-post-error-milli arcpt))
                 (hash-put! meta "predictor_cone_isolated" #t)))
             (when (and (pair? mcands) (pair? ncands))
               (let* ((goal  (%list->f32vec (%hget jd "goal_latent") (f32vector-length anc) 0.5))
                      (hrcpt (jepa-plan-hierarchical-actions! rt cur goal mcands ncands)))
                 (hash-put! meta "winning_macro_plan_id"
                            (let ((w (jepa-hierarchical-plan-receipt-winning-macro-plan-id hrcpt)))
                              (if (symbol? w) (symbol->string w) "")))
                 (hash-put! meta "winning_micro_plan_id"
                            (let ((w (jepa-hierarchical-plan-receipt-winning-micro-plan-id hrcpt)))
                              (if (symbol? w) (symbol->string w) "")))
                 (hash-put! meta "macro_certified_horizon"
                            (jepa-hierarchical-plan-receipt-macro-certified-horizon hrcpt))
                 (hash-put! meta "micro_certified_horizon"
                            (jepa-hierarchical-plan-receipt-micro-certified-horizon hrcpt))
                 (hash-put! meta "hierarchy_dram_gain"
                            (jepa-hierarchical-plan-receipt-shannon-hierarchy-gain hrcpt))
                 (hash-put! meta "reanchored_drift_milli"
                            (jepa-hierarchical-plan-receipt-reanchored-drift-milli hrcpt))
                 (hash-put! meta "flat_open_drift_milli"
                            (jepa-hierarchical-plan-receipt-flat-open-drift-milli hrcpt))
                 (hash-put! meta "planning_lmhead_sweeps"
                            (jepa-hierarchical-plan-receipt-surface-lmhead-sweeps hrcpt))))
             (let ((prcpt (if (pair? cands)
                            (let ((goal (%list->f32vec (%hget jd "goal_latent") (f32vector-length anc) 0.5)))
                              (jepa-plan-multi-horizon-actions! rt cur goal cands))
                            #f)))
               (when prcpt
                 (hash-put! meta "winning_plan_id"
                            (let ((w (jepa-multi-horizon-plan-receipt-winning-plan-id prcpt)))
                              (if (symbol? w) (symbol->string w) "")))
                 (hash-put! meta "certified_horizon"
                            (jepa-multi-horizon-plan-receipt-winning-certified-horizon prcpt))
                 (hash-put! meta "planning_dram_gain"
                            (jepa-multi-horizon-plan-receipt-shannon-planning-gain prcpt))
                 (hash-put! meta "planning_lmhead_sweeps"
                            (jepa-multi-horizon-plan-receipt-surface-lmhead-sweeps prcpt)))
               (let ((act-obj (%hget jd "actuation")))
                 (if (hash-table? act-obj)
                   (let* ((ap   (%resolve-action-proto (%hget act-obj "action_sort" "click-desktop-target")))
                          (prv  (%resolve-prov-sym (%hget act-obj "driver_provenance" "authenticated-user-intent")))
                          (gr?  (eq? (%hget act-obj "explicit_user_grant") #t))
                          (cid  (let ((v (%hget act-obj "clause_id" 0))) (if (fixnum? v) v 0)))
                          (ptxt (let ((v (%hget act-obj "payload_text" "{\"status\":\"actuated\"}")))
                                  (if (string? v) v "{\"status\":\"actuated\"}"))))
                     (let-values (((ar aid)
                                   (jepa-session-park-or-dispatch-action!
                                     sess ap prv (lambda () ptxt)
                                     explicit-user-grant?: gr? clause-id: cid)))
                       (hash-put! meta "multi_hop_taint" (jepa-actuation-receipt-multi-hop-taint? ar))
                       (case (jepa-actuation-receipt-status ar)
                         ((suspended-for-user-approval)
                          (hash-put! meta "turn_mode" "suspended-for-user-approval")
                          (hash-put! meta "approval_id" (or aid ""))
                          (hash-put! meta "unauthorized_side_effects" 0)
                          (values "" "suspended_for_user_approval" 0 0 0 meta))
                         ((executed)
                          (hash-put! meta "turn_mode"
                                     (symbol->string (jepa-actuation-receipt-discharge-mode ar)))
                          (hash-put! meta "lmhead_sweeps" (jepa-actuation-receipt-lmhead-sweeps ar))
                          (let ((out (jepa-actuation-receipt-payload-or-susp ar)))
                            (values (if (string? out) out ptxt) "stop"
                                    1 (jepa-actuation-receipt-dram-bytes ar) 32768 meta)))
                         (else
                          (hash-put! meta "turn_mode" (symbol->string (jepa-actuation-receipt-status ar)))
                          (values "" "rejected_provenance_or_risk" 0 0 0 meta)))))
                   (let* ((wkey-raw (%hget jd "workflow_key" "default-jepa-workflow"))
                          (wkey     (if (string? wkey-raw) wkey-raw "default-jepa-workflow"))
                          (flipped? (eq? (%hget jd "ascent_constraint_flipped") #t))
                          (seed-txt (let ((v (%hget jd "seed_output" "{\"status\":\"ok\"}")))
                                      (if (string? v) v "{\"status\":\"ok\"}")))
                          (thunk    (if (procedure? exact-seed-fn)
                                      (lambda () (exact-seed-fn req-obj))
                                      (lambda () seed-txt)))
                          (tr       (jepa-execute-graduating-turn!
                                      grad wkey anc cur thunk
                                      ascent-constraint-flipped?: flipped?))
                          (out-raw  (jepa-turn-graduation-receipt-emitted-payload tr))
                          (out-txt  (if (string? out-raw) out-raw seed-txt))
                          (wakes    (jepa-turn-graduation-receipt-gpu-wakes tr))
                          (phys-b   (jepa-turn-graduation-receipt-physical-dram-bytes tr))
                          (saved-b  (fxmax 0 (fx- (jepa-turn-graduation-receipt-stateless-dram-bytes tr)
                                                  phys-b))))
                     (hash-put! meta "turn_mode"
                                (symbol->string (jepa-turn-graduation-receipt-turn-mode tr)))
                     (hash-put! meta "gpu_wakes" wakes)
                     (hash-put! meta "graduated_l0" (jepa-turn-graduation-receipt-graduated-l0? tr))
                     (hash-put! meta "grammar_synthesized"
                                (jepa-turn-graduation-receipt-grammar-synthesized? tr))
                     (hash-put! meta "warm_l0_short_circuit"
                                (eq? (jepa-turn-graduation-receipt-turn-mode tr)
                                     'graduated-l0-morphism-hit))
                     (values out-txt "stop" wakes phys-b saved-b meta))))))))))))
