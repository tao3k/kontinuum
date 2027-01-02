;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP route adapter for `/v1/timelines/audit` & `/v1/timelines/dirty-cone`
;;; (`server/http-plane/features/microkernel-gateway/proof-audit.ss`).
;;; Core Merkle DAG auditor and dirty-cone engine live in
;;; `Runtime.residency` `(residency +policy-proof-audit)`.

(import :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/audit)

(export dispatch-policy-proof-audit-route)

(def (%json-audit-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (make-hash-table)))
    (for-each (lambda (k)
                (unless (or (equal? k "witness_tree") (equal? k "compact_graph"))
                  (let ((v (hash-get ht k)))
                    (hash-put! out k (if (vector? v) (vector->list v) v)))))
              (hash-keys ht))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

;; Composable read-only IoC HTTP router for `/v1/timelines/audit` & `/v1/timelines/dirty-cone`.
(def (dispatch-policy-proof-audit-route tl (method : :string) (path : :string) (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/timelines/audit"))
    (let-values (((ok? code rep) (audit-policy-timeline-merkle-dag tl)))
      (%json-audit-resp ok? code rep)))
   ((and (equal? method "POST") (equal? path "/v1/timelines/dirty-cone"))
    (let ((j (tl-parse-json body)))
      (if (not j)
        (%json-audit-resp #f 400 (hash ("error" "invalid-json-body")))
        (let* ((bid  (rc-opt-string j "bundle_id" #f))
               (ndig (rc-opt-string j "new_content_fnv64" #f))
               (ops  (rc-opt-string j "old_policy_seal" #f))
               (dtag (rc-opt-exact-int j "domain_tag" #f 1 +rc-max-u32+)))
          (if (rc-any-invalid? (list bid ndig ops dtag))
            (%json-audit-resp #f 400 (hash ("error" "invalid-dirty-cone-parameter")))
            (let-values (((ok? code rep)
                          (compute-policy-swap-dirty-cone
                            tl
                            bundle-id: bid
                            new-content-fnv64: ndig
                            old-policy-seal: ops
                            domain-tag: dtag)))
              (%json-audit-resp ok? code rep)))))))
   (else #f)))
