;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Extracted Pure Plane-3 Lookahead Predict Effect Handler & IoC HTTP Slack-Plan
;;; Router (`server/delta-strata/lookahead-http.ss`, ADR-0123 x ADR-0125 Audit F11).
;;;
;;; Extracted from `server/delta-strata/lookahead-plane.ss` with zero circular
;;; imports and zero API breakage, bringing every authored module well under 700L.

(import :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export +emmu-effect-lookahead-predict+
        +emmu-effect-lookahead-dispatch+
        make-lookahead-predict-effect-handler
        dispatch-lookahead-route-with-callbacks)

(def +emmu-effect-lookahead-predict+  'emmu/lookahead-predict-experts)
(def +emmu-effect-lookahead-dispatch+ 'emmu/lookahead-prefetch-dispatch)

;; Koka-style zero-capture tail-resumptive handler (`ADR-0129`).
;; Payload: `(list probe h-f32 k-pre domain-tag policy-seal model-id [min-conf-bps])`
(def (make-lookahead-predict-effect-handler)
  (cons +emmu-effect-lookahead-predict+
        (make-tail-effect-handler
          (lambda (payload)
            (let ((probe (list-ref payload 0))
                  (h-f32 (list-ref payload 1))
                  (k-pre (list-ref payload 2))
                  (dt    (list-ref payload 3))
                  (ps    (list-ref payload 4))
                  (mi    (list-ref payload 5))
                  (mconf (if (fx> (length payload) 6) (list-ref payload 6) 0)))
              (let-values (((ok? code res)
                            (predict-lookahead-experts
                              probe h-f32 k-pre dt ps mi min-conf-bps: mconf)))
                (hash ("ok" ok?) ("status" code) ("result" res))))))))

(def (%lookahead-json-resp ok? status ht)
  (list ok? status (tl-to-json ht)))

;; Parameterized IoC HTTP router (preserves exact legacy `(list ok? status json)`
;; return contract for direct callers; normalized to 3 values by `ADR-0124`).
(def (dispatch-lookahead-route-with-callbacks (telemetry-fn : :procedure)
                                              (reset-fn : :procedure)
                                              (method : :string)
                                              (path : :string)
                                              (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/lookahead/telemetry"))
    (%lookahead-json-resp #t 200 (telemetry-fn)))
   ((and (equal? method "POST") (equal? path "/v1/lookahead/cooldown-reset"))
    (%lookahead-json-resp #t 200 (reset-fn)))
   ((and (equal? method "POST") (equal? path "/v1/lookahead/slack-plan"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%lookahead-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((pu  (or (hash-get j "probe_us") 1800))
              (wu  (or (hash-get j "warmup_us") 14200))
              (eu  (or (hash-get j "ep_issue_us") 600))
              (gu  (or (hash-get j "gpu_wave_us") +lookahead-gpu-wave-us+))
              (cu  (or (hash-get j "cpu_stage0_us") +lookahead-cpu-stage0-us+))
              (nl  (or (hash-get j "n_layers") 40))
              (dl  (or (hash-get j "horizon_delta") 2))
              (lc  (or (hash-get j "layer_compute_us") 4459))
              (xf  (or (hash-get j "ep_xfer_us") 6400))
              (hd  (or (hash-get j "hidden_dim") 2048))
              (ne  (or (hash-get j "num_experts") 256))
              (rk  (or (hash-get j "rank") 16)))
          (if (not (and (integer? pu) (>= pu 0)
                        (integer? wu) (>= wu 0)
                        (integer? eu) (>= eu 0)
                        (integer? gu) (> gu 0)
                        (integer? cu) (>= cu 0)
                        (integer? nl) (> nl 1)
                        (integer? dl) (>= dl 1) (<= dl +lookahead-max-horizon+) (< dl nl)
                        (integer? hd) (> hd 0)
                        (integer? ne) (> ne 0)
                        (integer? rk) (> rk 0) (<= rk hd) (<= rk ne)))
            (%lookahead-json-resp #f 400 (hash ("error" "invalid-slack-plan-params")))
            (%lookahead-json-resp
              #t 200
              (hash ("slack_budget"
                     (compute-lookahead-slack-budget pu wu eu gpu-wave-us: gu cpu-stage0-us: cu))
                    ("ep_overlap"
                     (compute-ep-barrier-overlap nl dl lc xf))
                    ("probe_compression"
                     (compute-lowrank-probe-compression hd ne rk)))))))))
   (else #f)))
