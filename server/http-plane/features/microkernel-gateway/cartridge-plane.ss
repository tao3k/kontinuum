;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `/v1/cartridges/telemetry` & `/v1/cartridges/compose`
;;; (`server/http-plane/features/microkernel-gateway/cartridge-plane.ss`).
;;; Core GDN algebraic cartridge bank and persistence engine live in
;;; `Runtime.residency` `(residency +cartridge-plane)`.

(import :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank)

(export dispatch-gdn-cartridge-route)

(def (%cart-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

;; Composable IoC HTTP routes:
;;   - `GET /v1/cartridges/telemetry`
;;   - `POST /v1/cartridges/compose`
(def (dispatch-gdn-cartridge-route (bank : gdn-cartridge-bank-rec)
                                   (method : :string) (path : :string) (body : :string)
                                   slab-pool: (slab-pool #f))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/cartridges/telemetry"))
    (%cart-json-resp #t 200 (bank-telemetry-snapshot bank)))
   ((and (equal? method "POST") (equal? path "/v1/cartridges/compose"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%cart-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let* ((mids (hash-get j "module_ids"))
               (dt   (hash-get j "domain_tag"))
               (ps   (hash-get j "policy_seal"))
               (sraw (rc-opt-string j "strategy" "tree"))
               (strat (cond ((equal? sraw "tree") 'tree)
                            ((equal? sraw "linear") 'linear)
                            (else 'invalid))))
          (let-values (((ok? code c-or-e meta)
                        (bank-compose-order! bank mids dt ps
                                             strategy: strat slab-pool: slab-pool)))
            (if ok?
              (%cart-json-resp #t code meta)
              (%cart-json-resp #f code c-or-e)))))))
   (else #f)))
