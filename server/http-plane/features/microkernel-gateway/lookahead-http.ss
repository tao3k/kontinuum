;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP Slack-Plan & Telemetry Router for Lookahead Prefetch
;;; (`server/http-plane/features/microkernel-gateway/lookahead-http.ss`).
;;; Core lookahead coordinator and effect handlers live in
;;; `Runtime.residency` `(residency +lookahead-prefetch)`.

(import :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export dispatch-lookahead-route-with-callbacks)

(def (%lookahead-json-resp ok? status ht)
  (list ok? status (tl-to-json ht)))

;; Parameterized IoC HTTP router for `/v1/lookahead/{telemetry,cooldown-reset,slack-plan}`.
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
        (let ((pu  (rc-opt-exact-int j "probe_us" 1800 0 +rc-max-ts-ms+))
              (wu  (rc-opt-exact-int j "warmup_us" 14200 0 +rc-max-ts-ms+))
              (eu  (rc-opt-exact-int j "ep_issue_us" 600 0 +rc-max-ts-ms+))
              (gu  (rc-opt-exact-int j "gpu_wave_us" +lookahead-gpu-wave-us+ 1 +rc-max-ts-ms+))
              (cu  (rc-opt-exact-int j "cpu_stage0_us" +lookahead-cpu-stage0-us+ 0 +rc-max-ts-ms+))
              (nl  (rc-opt-exact-int j "n_layers" 40 2 +rc-max-u32+))
              (dl  (rc-opt-exact-int j "horizon_delta" 2 1 +lookahead-max-horizon+))
              (lc  (rc-opt-exact-int j "layer_compute_us" 4459 0 +rc-max-ts-ms+))
              (xf  (rc-opt-exact-int j "ep_xfer_us" 6400 0 +rc-max-ts-ms+))
              (hd  (rc-opt-exact-int j "hidden_dim" 2048 1 +rc-max-u32+))
              (ne  (rc-opt-exact-int j "num_experts" 256 1 +rc-max-u32+))
              (rk  (rc-opt-exact-int j "rank" 16 1 +rc-max-u32+)))
          (if (or (rc-any-invalid? (list pu wu eu gu cu nl dl lc xf hd ne rk))
                  (>= dl nl) (> rk hd) (> rk ne))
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
