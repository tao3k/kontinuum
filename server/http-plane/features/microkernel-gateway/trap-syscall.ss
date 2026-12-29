;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `/v1/traps/{telemetry,reap,tax-savings}`
;;; (`server/http-plane/features/microkernel-gateway/trap-syscall.ss`).
;;; Core continuation trap syscall table and GDN latent-grafting orchestrator live in
;;; `Runtime.residency` `(residency +trap-syscall)`.

(import :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table)

(export dispatch-trap-syscall-route)

(def (%trap-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

;; Composable IoC HTTP route dispatcher:
;;   - `GET  /v1/traps/telemetry`
;;   - `POST /v1/traps/reap`
;;   - `POST /v1/traps/tax-savings`
(def (dispatch-trap-syscall-route (tbl : trap-syscall-table)
                                  (method : :string)
                                  (path : :string)
                                  (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/traps/telemetry"))
    (%trap-json-resp #t 200 (trap-table-telemetry tbl)))
   ((and (equal? method "POST") (equal? path "/v1/traps/reap"))
    (let ((j (if (fx> (string-length body) 0) (tl-parse-json body) (hash))))
      (if (not (hash-table? j))
        (%trap-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((nt (rc-opt-exact-int j "now_tick" #f 0 +rc-max-ts-ms+)))
          (if (eq? nt 'invalid)
            (%trap-json-resp #f 400 (hash ("error" "invalid-reap-params")))
            (%trap-json-resp #t 200
                             (trap-table-reap-expired! tbl now-tick: nt)))))))
   ((and (equal? method "POST") (equal? path "/v1/traps/tax-savings"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%trap-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((nt (rc-opt-exact-int j "n_thoughts" 'invalid 1 +rc-max-u32+))
              (ds (rc-opt-exact-int j "d_src" 'invalid 1 +rc-max-u32+))
              (dd (rc-opt-exact-int j "d_dst" 'invalid 1 +rc-max-u32+))
              (r  (rc-opt-exact-int j "rank" 'invalid 1 +rc-max-u32+))
              (jb (rc-opt-exact-int j "baseline_json_bytes" 4096 0 +rc-max-u64+))
              (rt (rc-opt-exact-int j "baseline_reprefill_tokens" 1024 0 +rc-max-u32+))
              (nl (rc-opt-exact-int j "n_layers" 40 1 +rc-max-u32+)))
          (if (or (rc-any-invalid? (list nt ds dd r jb rt nl))
                  (> r ds) (> r dd))
            (%trap-json-resp #f 400 (hash ("error" "invalid-tax-savings-params")))
            (%trap-json-resp #t 200
                             (hash ("handoff_tax"
                                    (compute-handoff-tax-savings nt ds jb rt dd nl))
                                   ("adapter_compression"
                                    (compute-lowrank-adapter-compression ds dd r)))))))))
   (else #f)))
