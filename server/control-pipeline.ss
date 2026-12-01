;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sequential Fail-Closed Control-Plane Pipeline (`server/control-pipeline.ss`):
;;; executes post-evolution control planes strictly sequentially in fail-closed
;;; security order (security_gates -> epistemic_consolidation -> graph_frontier
;;; -> convergent_trunk -> fleet_orchestrator -> governed_context), guaranteeing
;;; zero downstream state mutation whenever an earlier gate denies a request.

(import :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/control-envelope
        :tao3k/kontinuum/server/security-gates
        :tao3k/kontinuum/server/epistemic-consolidation
        :tao3k/kontinuum/server/graph-frontier
        :tao3k/kontinuum/server/convergent-trunk
        :tao3k/kontinuum/server/fleet-orchestrator
        :tao3k/kontinuum/server/context-assembly)

(export control-pipeline-outcome
        control-pipeline-outcome?
        control-pipeline-outcome-admitted?
        control-pipeline-outcome-short-circuit?
        control-pipeline-outcome-http-status
        control-pipeline-outcome-error-code
        control-pipeline-outcome-error-message
        control-pipeline-outcome-error-plane-key
        control-pipeline-outcome-error-receipt
        control-pipeline-outcome-finish-reason
        control-pipeline-outcome-context-prefix
        control-pipeline-outcome-envelope
        validate-control-pipeline-request
        evaluate-control-pipeline!)

(defstruct control-pipeline-outcome
  ((admitted?       :- :boolean)
   (short-circuit?  :- :boolean)
   (http-status     :- :fixnum)
   (error-code      :- :string)
   (error-message   :- :string)
   (error-plane-key :- :string)
   error-receipt
   (finish-reason   :- :symbol)
   (context-prefix  :- :string)
   envelope)
  final: #t)

(def (validate-control-pipeline-request obj)
  (or (validate-security-gates-request obj)
      (validate-epistemic-consolidation-request obj)
      (validate-graph-frontier-request obj)
      (validate-convergent-trunk-request obj)
      (validate-fleet-orchestrator-request obj)
      (validate-governed-context-request obj)))

(def (%deny-outcome (status : :fixnum) (code : :string) (msg : :string)
                    (plane-key : :string) receipt)
  (make-control-pipeline-outcome
    #f #t status code msg plane-key receipt 'declined "" #f))

;;; Evaluates post-evolution control planes strictly sequentially.
;;; Halts immediately on the first denial so no subsequent plane mutates state.
(def (evaluate-control-pipeline! (req-obj :~ hash-table?)
                                 (facts : fact-store)
                                 (live-evo-epoch : :fixnum)
                                 (live-prod-key : :string)
                                 evo-receipt)
  (let ((sg-res (evaluate-security-gates! req-obj live-evo-epoch)))
    (if (and sg-res (not (security-gates-res-admitted? sg-res)))
      (%deny-outcome
        (security-gates-res-http-status sg-res)
        (security-gates-res-error-code sg-res)
        (security-gates-res-error-message sg-res)
        "security_gates"
        (security-gates-res-receipt sg-res))
      (let ((ec-res (evaluate-epistemic-consolidation! req-obj facts live-evo-epoch)))
        (if (and ec-res (not (epistemic-consolidation-res-admitted? ec-res)))
          (%deny-outcome
            (epistemic-consolidation-res-http-status ec-res)
            (epistemic-consolidation-res-error-code ec-res)
            (epistemic-consolidation-res-error-message ec-res)
            "epistemic_consolidation"
            (epistemic-consolidation-res-receipt ec-res))
          (let ((gf-res (evaluate-graph-frontier! req-obj facts live-evo-epoch)))
            (if (and gf-res (not (graph-frontier-res-admitted? gf-res)))
              (%deny-outcome
                (graph-frontier-res-http-status gf-res)
                (graph-frontier-res-error-code gf-res)
                (graph-frontier-res-error-message gf-res)
                "graph_frontier"
                (graph-frontier-res-receipt gf-res))
              (let ((ct-res (evaluate-convergent-trunk! req-obj facts live-evo-epoch live-prod-key)))
                (if (and ct-res (not (convergent-trunk-res-admitted? ct-res)))
                  (%deny-outcome
                    (convergent-trunk-res-http-status ct-res)
                    (convergent-trunk-res-error-code ct-res)
                    (convergent-trunk-res-error-message ct-res)
                    "convergent_trunk"
                    (convergent-trunk-res-receipt ct-res))
                  (let ((fl-res (evaluate-fleet-orchestrator! req-obj facts live-evo-epoch live-prod-key)))
                    (if (and fl-res (not (fleet-orch-res-admitted? fl-res)))
                      (%deny-outcome
                        (fleet-orch-res-http-status fl-res)
                        (fleet-orch-res-error-code fl-res)
                        (fleet-orch-res-error-message fl-res)
                        "fleet_orchestrator"
                        (fleet-orch-res-receipt fl-res))
                      (let ((ca-res (evaluate-governed-context! req-obj facts live-evo-epoch)))
                        (if (and ca-res (not (context-assembly-res-admitted? ca-res)))
                          (%deny-outcome
                            (context-assembly-res-http-status ca-res)
                            (context-assembly-res-error-code ca-res)
                            (context-assembly-res-error-message ca-res)
                            "governed_context"
                            (context-assembly-res-receipt ca-res))
                          (let* ((env (make-control-plane-envelope
                                        evo-receipt
                                        (and gf-res (graph-frontier-res-receipt gf-res))
                                        (and ct-res (convergent-trunk-res-receipt ct-res))
                                        (and fl-res (fleet-orch-res-receipt fl-res))
                                        (and ca-res (context-assembly-res-receipt ca-res))
                                        (and sg-res (security-gates-res-receipt sg-res))
                                        (and ec-res (epistemic-consolidation-res-receipt ec-res))))
                                 (ca-prefix (if ca-res (context-assembly-res-assembled-prompt ca-res) ""))
                                 (sc-reason
                                  (cond
                                   ((and gf-res (graph-frontier-res-short-circuit? gf-res))
                                    (graph-frontier-res-finish-reason gf-res))
                                   ((and ct-res (convergent-trunk-res-short-circuit? ct-res))
                                    (convergent-trunk-res-finish-reason ct-res))
                                   ((and fl-res (fleet-orch-res-short-circuit? fl-res))
                                    (fleet-orch-res-finish-reason fl-res))
                                   ((and sg-res (security-gates-res-short-circuit? sg-res))
                                    (security-gates-res-finish-reason sg-res))
                                   ((and ec-res (epistemic-consolidation-res-short-circuit? ec-res))
                                    (epistemic-consolidation-res-finish-reason ec-res))
                                   ((and ca-res (context-assembly-res-short-circuit? ca-res))
                                    (context-assembly-res-finish-reason ca-res))
                                   (else #f))))
                            (make-control-pipeline-outcome
                              #t
                              (if sc-reason #t #f)
                              200 "" "" "" #f
                              (or sc-reason 'stop)
                              ca-prefix
                              env)))))))))))))))
