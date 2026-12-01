;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop Self-Evolution Dispatch Coordinator (`server/evolution-dispatch.ss`):
;;; connects Trust Lattice `system-policy` authority, live bi-temporal causal cone
;;; assessment, `runtime/evolution/engine.ss` ASCENT Dusa calibration, and atomic
;;; Marlin `fencing_epoch` floor advancement.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/runtime/evolution/engine
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/trust-governance
        :tao3k/kontinuum/server/marlin-dispatch)

(export evolution-dispatch-res
        evolution-dispatch-res?
        evolution-dispatch-res-admitted?
        evolution-dispatch-res-http-status
        evolution-dispatch-res-error-code
        evolution-dispatch-res-error-message
        evolution-dispatch-res-receipt
        evolution-dispatch-res-published-epoch
        evaluate-evolution-candidate!
        self-evolution-metrics
        reset-self-evolution-metrics!)

(def %evo-admissions-attempted  (make-atomic-fxbox 0))
(def %evo-promotions-published  (make-atomic-fxbox 0))
(def %evo-hallucinations-caught (make-atomic-fxbox 0))
(def %evo-calibrations-declined (make-atomic-fxbox 0))
(def %evo-authority-denied      (make-atomic-fxbox 0))
(def %evo-sandbox-evals         (make-atomic-fxbox 0))
(def %evo-worker-resets         (make-atomic-fxbox 0))

(def (reset-self-evolution-metrics!)
  => :void
  (atomic-fxbox-set! %evo-admissions-attempted 0 (memory-order release))
  (atomic-fxbox-set! %evo-promotions-published 0 (memory-order release))
  (atomic-fxbox-set! %evo-hallucinations-caught 0 (memory-order release))
  (atomic-fxbox-set! %evo-calibrations-declined 0 (memory-order release))
  (atomic-fxbox-set! %evo-authority-denied 0 (memory-order release))
  (atomic-fxbox-set! %evo-sandbox-evals 0 (memory-order release))
  (atomic-fxbox-set! %evo-worker-resets 0 (memory-order release))
  (void))

(def (self-evolution-metrics)
  (hash ("admissions_attempted" (atomic-fxbox-ref %evo-admissions-attempted (memory-order acquire)))
        ("promotions_published" (atomic-fxbox-ref %evo-promotions-published (memory-order acquire)))
        ("hallucinations_caught" (atomic-fxbox-ref %evo-hallucinations-caught (memory-order acquire)))
        ("calibrations_declined" (atomic-fxbox-ref %evo-calibrations-declined (memory-order acquire)))
        ("authority_denied" (atomic-fxbox-ref %evo-authority-denied (memory-order acquire)))
        ("sandbox_evals" (atomic-fxbox-ref %evo-sandbox-evals (memory-order acquire)))
        ("worker_resets" (atomic-fxbox-ref %evo-worker-resets (memory-order acquire)))
        ("marlin_epoch_floor" (marlin-evolution-epoch-floor))))

(defstruct evolution-dispatch-res
  ((admitted?       :- :boolean)
   (http-status     :- :fixnum)
   (error-code      :- :string)
   (error-message   :- :string)
   receipt
   (published-epoch :- :fixnum))
  final: #t)

(def (%copy-hash (ht :~ hash-table?))
  (let ((out (make-hash-table)))
    (hash-for-each (lambda (k v) (hash-put! out k v)) ht)
    out))

(def (%inject-bitemporal-cone-witness! (cand :~ hash-table?) (facts : fact-store))
  (let ((dep-keys (json-get cand "dep_keys"))
        (qcut-obj (json-get cand "query_cut")))
    (if (and (list? dep-keys) (pair? dep-keys) (hash-table? qcut-obj))
      (let* ((qvt (let ((v (json-get qcut-obj "valid_time"))) (if (fixnum? v) v 0)))
             (qkt (let ((v (json-get qcut-obj "knowledge_time"))) (if (fixnum? v) v 0)))
             (scut-obj (json-get cand "sealed_cut"))
             (svt (if (hash-table? scut-obj)
                    (let ((v (json-get scut-obj "valid_time"))) (if (fixnum? v) v 0))
                    0))
             (skt (if (hash-table? scut-obj)
                    (let ((v (json-get scut-obj "knowledge_time"))) (if (fixnum? v) v 0))
                    0))
             (vdom (let ((v (json-get qcut-obj "valid_time_domain"))) (if (string? v) v "monotonic")))
             (kdom (let ((v (json-get qcut-obj "knowledge_time_domain"))) (if (string? v) v "monotonic")))
             (svdom (if (hash-table? scut-obj)
                      (let ((v (json-get scut-obj "valid_time_domain"))) (if (string? v) v vdom))
                      vdom))
             (skdom (if (hash-table? scut-obj)
                      (let ((v (json-get scut-obj "knowledge_time_domain"))) (if (string? v) v kdom))
                      kdom))
             (s-axes (make-live-temporal-axes "evo-sealed" svt skt svdom skdom 'observed 'observed))
             (q-axes (make-live-temporal-axes "evo-query" qvt qkt vdom kdom 'observed 'observed))
             (cone (fact-store-assess-bitemporal-cone facts "evo-cone" dep-keys s-axes q-axes))
             (clean? (and (not (eq? (json-get cone "cone_dirty") #t))
                          (not (eq? (json-get cone "incomparable_or_unknown") #t))))
             (cal-existing (json-get cand "calibration"))
             (cal-next (if (hash-table? cal-existing) (%copy-hash cal-existing) (make-hash-table)))
             (prev-bt (if (hash-key? cal-next "bitemporal_cone_clean")
                        (eq? (hash-get cal-next "bitemporal_cone_clean") #t)
                        #t)))
        (hash-put! cal-next "bitemporal_cone_clean" (and prev-bt clean?))
        (hash-put! cand "calibration" cal-next)
        cone)
      #f)))

;;; Evaluates an optional `"evolution_candidate"` payload on canonical serving routes.
;;; Returns `#f` when the request carries no `"evolution_candidate"`.
(def (evaluate-evolution-candidate! (req-obj :~ hash-table?)
                                    (eng : evolution-engine)
                                    (facts : fact-store)
                                    (gov : kv-isolation-context))
  (let ((raw-cand (json-get req-obj "evolution_candidate")))
    (if (not (hash-table? raw-cand))
      #f
      (using (g gov :- kv-isolation-context)
        (atomic-fxbox-fetch-add! %evo-admissions-attempted 1 (memory-order relaxed))
        ;; Require Trust Lattice `system-policy` (rank 4) authority before touching evolution engine.
        (if (not (eq? g.effective-role 'system-policy))
          (begin
            (atomic-fxbox-fetch-add! %evo-authority-denied 1 (memory-order relaxed))
            (make-evolution-dispatch-res
              #f 403 "evolution_authority_denied"
              (string-append "Self-evolution requires system-policy trust role; got "
                             (symbol->string g.effective-role))
              (hash ("required_role" "system-policy")
                    ("effective_role" (symbol->string g.effective-role)))
              (let ((ep (evolution-engine-epoch-snapshot eng)))
                (let ((v (json-get ep "epoch_id"))) (if (fixnum? v) v 1)))))
          (let ((action-raw (json-get raw-cand "action")))
            (if (and (string? action-raw) (string=? action-raw "reset_worker"))
              (let* ((rst (evolution-engine-reset-worker! eng))
                     (ep (evolution-engine-epoch-snapshot eng))
                     (ep-id (let ((v (json-get ep "epoch_id"))) (if (fixnum? v) v 1))))
                (atomic-fxbox-fetch-add! %evo-worker-resets 1 (memory-order relaxed))
                (hash-put! rst "epoch_id" ep-id)
                (make-evolution-dispatch-res #t 200 "" "" rst ep-id))
              (let* ((cand (%copy-hash raw-cand))
                     (cone-receipt (%inject-bitemporal-cone-witness! cand facts))
                     (res (evolution-engine-admit! eng cand))
                     (st-str (or (json-get res "status") "declined"))
                     (pub-ep (let ((v (json-get res "published_epoch"))) (if (fixnum? v) v 1)))
                     (cal (json-get res "evidence_calibration"))
                     (halluc? (and (hash-table? cal) (eq? (json-get cal "hallucination_caught") #t))))
                (when cone-receipt
                  (hash-put! res "bitemporal_cone" cone-receipt))
                (cond
                 ((string=? st-str "published")
                  (atomic-fxbox-fetch-add! %evo-promotions-published 1 (memory-order relaxed))
                  (advance-marlin-evolution-epoch-floor! pub-ep)
                  (hash-put! res "marlin_epoch_floor" (marlin-evolution-epoch-floor))
                  (make-evolution-dispatch-res #t 200 "" "" res pub-ep))
                 ((string=? st-str "sandboxed")
                  (atomic-fxbox-fetch-add! %evo-sandbox-evals 1 (memory-order relaxed))
                  (make-evolution-dispatch-res #t 200 "" "" res pub-ep))
                 (else
                  (atomic-fxbox-fetch-add! %evo-calibrations-declined 1 (memory-order relaxed))
                  (when halluc?
                    (atomic-fxbox-fetch-add! %evo-hallucinations-caught 1 (memory-order relaxed)))
                  (make-evolution-dispatch-res
                    #f 409
                    (if halluc? "evolution_hallucination_rejected" "evolution_candidate_rejected")
                    (if halluc?
                      "Self-evolution candidate hallucination caught by ASCENT Dusa calibration"
                      (string-append "Self-evolution candidate rejected: status=" st-str))
                    res pub-ep)))))))))))
